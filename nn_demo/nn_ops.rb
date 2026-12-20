# Fused neural-network primitives and tiny float32 inference models written in
# plain Ruby using GPU.fuse, mruby-gpu-kernel reductions, and mruby-gpu-narray.
#
# All GPU.fuse / GPU.kernel objects are defined once as module constants and
# reused across calls, so hot loops incur zero shader recompilation.
#
# Conventions:
#   - Every GPU.fuse binary operator keeps a traced expression on the left
#     (mruby has no numeric coercion for traced GPU::Expr objects).
#   - All primitives operate on GPU::SFloat (float32) tensors and stay in a
#     single deferred command batch until the caller reads data back.

module NN
  GELU_SQRT_2_OVER_PI = 0.7978845608
  GELU_COEFF          = 0.044715

  # --- Cached fused GPU kernels (compiled once per call signature) ---

  # SiLU(x) = x / (1 + exp(-x))  -> 1 dispatch
  SILU_KERNEL = GPU.fuse { |x| x / (exp(-x) + 1.0) }

  # GELU(x) = 0.5 * x * (1 + tanh(sqrt(2/pi) * (x + 0.044715 * x^3)))  -> 1 dispatch
  # Clamp the tanh argument to [-20, 20] so drivers that expand tanh(c) via
  # exp(2*c) cannot overflow to NaN on large inputs (tanh(20) == 1.0 in float32).
  GELU_KERNEL = GPU.fuse do |x|
    c = clamp((x + x * x * x * GELU_COEFF) * GELU_SQRT_2_OVER_PI, -20.0, 20.0)
    x * 0.5 * (tanh(c) + 1.0)
  end

  # Max-shifted exp(x - m) for numerically stable softmax  -> 1 dispatch
  EXP_SHIFTED_KERNEL = GPU.fuse { |x, m| exp(x - m) }

  # Sum of squares along the last axis in one fused reduction  -> 1 dispatch
  # Avoids allocating and writing a full-sized x * x intermediate buffer.
  SUM_SQ_LAST_KERNEL = GPU.kernel(reduce: :sum, axis: -1) { |x| x * x }

  # RMSNorm finalize: x * inversesqrt(sum_sq * inv_d + eps) * weight  -> 1 dispatch
  # Binds 3 input arrays + 1 output = 4 storage buffers (Vulkan 1.1 minimum).
  RMS_APPLY_KERNEL = GPU.fuse do |x, ss, weight, inv_d, eps|
    x * inversesqrt(ss * inv_d + eps) * weight
  end

  # LayerNorm finalize: centered * inversesqrt(sum_sq * inv_d + eps) * gamma + beta  -> 1 dispatch
  # Binds 4 input arrays + 1 output = 5 storage buffers (within RPi 5's 8,
  # Apple M6's 31, lavapipe's 1M). LN_NORM_KERNEL is the 4-buffer fallback.
  LN_AFFINE_KERNEL = GPU.fuse do |centered, ss, gamma, beta, inv_d, eps|
    centered * inversesqrt(ss * inv_d + eps) * gamma + beta
  end

  LN_NORM_KERNEL = GPU.fuse do |centered, ss, gamma, inv_d, eps|
    centered * inversesqrt(ss * inv_d + eps) * gamma
  end

  # Fused linear epilogues used by TinyMLP and MicroTransformerBlock (1 dispatch each)
  BIAS_GELU_KERNEL = GPU.fuse do |h, b|
    y = h + b
    c = clamp((y + y * y * y * GELU_COEFF) * GELU_SQRT_2_OVER_PI, -20.0, 20.0)
    y * 0.5 * (tanh(c) + 1.0)
  end

  BIAS_RESIDUAL_KERNEL = GPU.fuse { |h, b, r| h + b + r }

  # SwiGLU activation: silu(gate) * up  -> 1 dispatch
  SWIGLU_KERNEL = GPU.fuse { |gate, up| gate / (exp(-gate) + 1.0) * up }

  # Scaled pairwise product for attention scores Q @ K^T / sqrt(D)  -> 1 dispatch
  SCALED_MUL_KERNEL = GPU.fuse { |q, k, scale| q * k * scale }

  def self.max_storage_buffers
    @max_storage_buffers ||= GPU::Kernel.max_storage_buffers
  end

  def self.check_sfloat!(arr, name)
    unless arr.is_a?(GPU::SFloat)
      raise TypeError, "#{name} must be a GPU::SFloat, got #{arr.class}"
    end
  end

  # SiLU / Swish activation: x * sigmoid(x).
  # Dispatches: 1 (fuse).
  def self.silu(x)
    check_sfloat!(x, "x")
    SILU_KERNEL.call(x)
  end

  # Gaussian Error Linear Unit (tanh approximation).
  # Dispatches: 1 (fuse).
  def self.gelu(x)
    check_sfloat!(x, "x")
    GELU_KERNEL.call(x)
  end

  # Numerically stable max-shifted softmax along `axis` (default: last axis).
  # Supports 1-D through 4-D GPU::SFloat tensors.
  # Dispatches: 4 (max -> fuse exp(x - m) -> sum -> div).
  def self.softmax(x, axis: -1)
    check_sfloat!(x, "x")
    m  = x.max(axis: axis, keepdims: true)
    ex = EXP_SHIFTED_KERNEL.call(x, m)
    s  = ex.sum(axis: axis, keepdims: true)
    ex / s
  end

  # Root Mean Square Layer Normalization along the last axis.
  # Supports 1-D through 4-D GPU::SFloat tensors; `weight` has shape [D].
  # Dispatches: 3 for ndim >= 2 (kernel sum(x^2) -> reshape -> fuse), 2 for 1-D.
  def self.rms_norm(x, weight, eps: 1.0e-5)
    check_sfloat!(x, "x")
    check_sfloat!(weight, "weight")
    d = x.shape[-1]
    inv_d = 1.0 / d
    ss = SUM_SQ_LAST_KERNEL.call(x)
    if x.ndim > 1
      kd_shape = x.shape[0...-1] + [1]
      ss = ss.reshape(*kd_shape)
    end
    RMS_APPLY_KERNEL.call(x, ss, weight, inv_d, eps.to_f)
  end

  # Layer Normalization along the last axis (two-pass centered variance for
  # float32 numerical stability on shifted inputs).
  # Supports 1-D through 4-D GPU::SFloat tensors; `gamma` and `beta` have shape [D].
  # Dispatches: 5 for ndim >= 2 (mean -> sub -> kernel sum(c^2) -> reshape -> fuse),
  #             or 6 on devices with max_storage_buffers < 5.
  def self.layer_norm(x, gamma, beta, eps: 1.0e-5)
    check_sfloat!(x, "x")
    check_sfloat!(gamma, "gamma")
    check_sfloat!(beta, "beta")
    d = x.shape[-1]
    inv_d = 1.0 / d
    mu = x.mean(axis: -1, keepdims: true)
    centered = x - mu
    ss = SUM_SQ_LAST_KERNEL.call(centered)
    if x.ndim > 1
      ss = ss.reshape(*mu.shape)
    end
    if max_storage_buffers >= 5
      LN_AFFINE_KERNEL.call(centered, ss, gamma, beta, inv_d, eps.to_f)
    else
      LN_NORM_KERNEL.call(centered, ss, gamma, inv_d, eps.to_f) + beta
    end
  end

  # SwiGLU gated activation: silu(gate) * up.
  # Dispatches: 1 (fuse).
  def self.swiglu(gate, up)
    check_sfloat!(gate, "gate")
    check_sfloat!(up, "up")
    SWIGLU_KERNEL.call(gate, up)
  end

  # Unfused plain mruby-gpu-narray implementations for dispatch-count and
  # timing comparisons against the fused NN primitives above.
  module Unfused
    def self.silu(x)
      x / ((-x).exp + 1.0)
    end

    def self.gelu(x)
      x3 = x * x * x
      c = (x + x3 * NN::GELU_COEFF) * NN::GELU_SQRT_2_OVER_PI
      abs_c = c.abs
      e = (abs_c * -2.0).exp
      t = (1.0 - e) / (1.0 + e)
      t = GPU.where(c < 0.0, -t, t)
      x * 0.5 * (t + 1.0)
    end

    def self.softmax(x, axis: -1)
      m  = x.max(axis: axis, keepdims: true)
      ex = (x - m).exp
      s  = ex.sum(axis: axis, keepdims: true)
      ex / s
    end

    def self.rms_norm(x, weight, eps: 1.0e-5)
      ms = (x * x).mean(axis: -1, keepdims: true)
      (x / (ms + eps.to_f).sqrt) * weight
    end

    def self.layer_norm(x, gamma, beta, eps: 1.0e-5)
      mu = x.mean(axis: -1, keepdims: true)
      diff = x - mu
      var = (diff * diff).mean(axis: -1, keepdims: true)
      (diff / (var + eps.to_f).sqrt) * gamma + beta
    end
  end

  # Pre-LayerNorm residual MLP block in float32:
  #   x + (GELU(LayerNorm(x) @ W1 + b1) @ W2 + b2)
  # Works on 2-D [N, D] and 3-D [B, T, D] inputs.
  # Dispatches: 9 (5 layer_norm + 2 matmul + 1 fused bias+GELU + 1 fused bias+residual).
  class TinyMLP
    attr_reader :d_model, :d_hidden, :eps
    attr_reader :ln_gamma, :ln_beta, :w1, :b1, :w2, :b2

    def initialize(d_model:, d_hidden:, seed: 100, eps: 1.0e-5)
      @d_model  = d_model
      @d_hidden = d_hidden
      @eps      = eps.to_f

      scale1 = 1.0 / Math.sqrt(d_model.to_f)
      scale2 = 1.0 / Math.sqrt(d_hidden.to_f)

      @ln_gamma = GPU::SFloat.rand_norm(d_model, seed: seed + 1) * 0.1 + 1.0
      @ln_beta  = GPU::SFloat.rand_norm(d_model, seed: seed + 2) * 0.1
      @w1       = GPU::SFloat.rand_norm(d_model, d_hidden, seed: seed + 3) * scale1
      @b1       = GPU::SFloat.rand_norm(d_hidden, seed: seed + 4) * 0.05
      @w2       = GPU::SFloat.rand_norm(d_hidden, d_model, seed: seed + 5) * scale2
      @b2       = GPU::SFloat.rand_norm(d_model, seed: seed + 6) * 0.05
    end

    def forward(x)
      h = NN.layer_norm(x, @ln_gamma, @ln_beta, eps: @eps)
      h = h.matmul(@w1)
      h = NN::BIAS_GELU_KERNEL.call(h, @b1)
      h = h.matmul(@w2)
      NN::BIAS_RESIDUAL_KERNEL.call(h, @b2, x)
    end
    alias call forward

    def save_weights(dir, prefix = "tiny_mlp")
      @ln_gamma.save_npy(File.join(dir, "#{prefix}_ln_gamma.npy"))
      @ln_beta.save_npy(File.join(dir, "#{prefix}_ln_beta.npy"))
      @w1.save_npy(File.join(dir, "#{prefix}_w1.npy"))
      @b1.save_npy(File.join(dir, "#{prefix}_b1.npy"))
      @w2.save_npy(File.join(dir, "#{prefix}_w2.npy"))
      @b2.save_npy(File.join(dir, "#{prefix}_b2.npy"))
    end
  end

  # Pre-RMSNorm Micro-Transformer Block in float32:
  #   1. h1       = RMSNorm(x)
  #   2. Q, K, V  = h1 @ Wq, h1 @ Wk, h1 @ Wv          (batched 3-D matmul)
  #   3. scores   = (Q @ K^T) / sqrt(D)                 (4-D broadcast fuse + axis sum)
  #   4. probs    = softmax(scores, axis: -1)
  #   5. attn_out = (probs @ V) @ Wo                    (batched 3-D matmul)
  #   6. x        = x + attn_out
  #   7. h2       = RMSNorm(x)
  #   8. ffn_out  = (silu(h2 @ W_gate) * (h2 @ W_up)) @ W_down   (SwiGLU FFN)
  #   9. out      = x + ffn_out
  #
  # Input shape: [B, T, D].
  # Dispatches: 25 (2x3 rms_norm + 8 batched 3-D matmul + 4 scores + 4 softmax
  #                 + 1 fused SwiGLU + 2 residual adds).
  #
  # Note on scores: mruby-gpu-narray does not yet provide a GPU transpose, so
  # Q @ K^T / sqrt(D) is computed in plain Ruby via a 4-D broadcast GPU.fuse
  # followed by sum(axis: -1) without any hand-written GLSL.
  class MicroTransformerBlock
    attr_reader :d_model, :d_ff, :eps
    attr_reader :norm1_w, :wq, :wk, :wv, :wo
    attr_reader :norm2_w, :w_gate, :w_up, :w_down

    def initialize(d_model:, d_ff:, seed: 200, eps: 1.0e-5)
      @d_model = d_model
      @d_ff    = d_ff
      @eps     = eps.to_f
      @scale   = 1.0 / Math.sqrt(d_model.to_f)

      s_d  = 1.0 / Math.sqrt(d_model.to_f)
      s_ff = 1.0 / Math.sqrt(d_ff.to_f)

      @norm1_w = GPU::SFloat.rand_norm(d_model, seed: seed + 1) * 0.1 + 1.0
      @wq      = GPU::SFloat.rand_norm(d_model, d_model, seed: seed + 2) * s_d
      @wk      = GPU::SFloat.rand_norm(d_model, d_model, seed: seed + 3) * s_d
      @wv      = GPU::SFloat.rand_norm(d_model, d_model, seed: seed + 4) * s_d
      @wo      = GPU::SFloat.rand_norm(d_model, d_model, seed: seed + 5) * s_d

      @norm2_w = GPU::SFloat.rand_norm(d_model, seed: seed + 6) * 0.1 + 1.0
      @w_gate  = GPU::SFloat.rand_norm(d_model, d_ff, seed: seed + 7) * s_d
      @w_up    = GPU::SFloat.rand_norm(d_model, d_ff, seed: seed + 8) * s_d
      @w_down  = GPU::SFloat.rand_norm(d_ff, d_model, seed: seed + 9) * s_ff
    end

    def forward(x)
      NN.check_sfloat!(x, "x")
      unless x.ndim == 3 && x.shape[2] == @d_model
        raise GPU::ShapeError,
              "MicroTransformerBlock expects [B, T, #{@d_model}], got #{x.shape.inspect}"
      end
      b, t, d = x.shape

      # 1. Pre-RMSNorm + scaled dot-product self-attention
      h = NN.rms_norm(x, @norm1_w, eps: @eps)
      q = h.matmul(@wq)
      k = h.matmul(@wk)
      v = h.matmul(@wv)

      q4 = q.reshape(b, t, 1, d)
      k4 = k.reshape(b, 1, t, d)
      scores = NN::SCALED_MUL_KERNEL.call(q4, k4, @scale).sum(axis: -1)

      probs = NN.softmax(scores, axis: -1)
      ctx = probs.matmul(v)
      attn_out = ctx.matmul(@wo)
      x = x + attn_out

      # 2. Pre-RMSNorm + SwiGLU feed-forward network
      h2 = NN.rms_norm(x, @norm2_w, eps: @eps)
      gate = h2.matmul(@w_gate)
      up   = h2.matmul(@w_up)
      hidden = NN.swiglu(gate, up)
      ffn_out = hidden.matmul(@w_down)
      x + ffn_out
    end
    alias call forward

    def save_weights(dir, prefix = "transformer")
      @norm1_w.save_npy(File.join(dir, "#{prefix}_norm1_w.npy"))
      @wq.save_npy(File.join(dir, "#{prefix}_wq.npy"))
      @wk.save_npy(File.join(dir, "#{prefix}_wk.npy"))
      @wv.save_npy(File.join(dir, "#{prefix}_wv.npy"))
      @wo.save_npy(File.join(dir, "#{prefix}_wo.npy"))
      @norm2_w.save_npy(File.join(dir, "#{prefix}_norm2_w.npy"))
      @w_gate.save_npy(File.join(dir, "#{prefix}_w_gate.npy"))
      @w_up.save_npy(File.join(dir, "#{prefix}_w_up.npy"))
      @w_down.save_npy(File.join(dir, "#{prefix}_w_down.npy"))
    end
  end
end
