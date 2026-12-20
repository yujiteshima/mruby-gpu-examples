# Fused neural-network primitives and tiny inference demo

Demonstrates writing float32 neural-network primitives (`silu`, `gelu`, `softmax`, `rms_norm`, `layer_norm`) and two tiny self-contained inference blocks (`TinyMLP` and `MicroTransformerBlock`) in **plain Ruby blocks** using `GPU.fuse`, `mruby-gpu-kernel` reductions, and `mruby-gpu-narray` (`matmul`, `rand_norm`, `keepdims:`) — with zero hand-written CUDA or GLSL.

```ruby
SILU_KERNEL = GPU.fuse { |x| x / (exp(-x) + 1.0) }

GELU_KERNEL = GPU.fuse do |x|
  c = clamp((x + x * x * x * 0.044715) * 0.7978845608, -20.0, 20.0)
  x * 0.5 * (tanh(c) + 1.0)
end

SUM_SQ_LAST_KERNEL = GPU.kernel(reduce: :sum, axis: -1) { |x| x * x }
RMS_APPLY_KERNEL   = GPU.fuse { |x, ss, w, inv_d, eps| x * inversesqrt(ss * inv_d + eps) * w }
```

Every `GPU.fuse` and `GPU.kernel` object is defined once as a constant in [nn_ops.rb](nn_ops.rb) and reused across calls, so hot loops incur zero shader recompilation. All operations stay in a single deferred Vulkan command batch (`1 wait`) until the caller reads data back.

## Primitives and verified dispatch counts

Every count below is verified directly by `GPU.profile` in [demo.rb](demo.rb) (on warm pipelines, `1 wait` each; for `D = 64` so single-pass axis reductions apply in `mruby-gpu-narray`):

| Primitive | Formula / strategy | Fused dispatches | Unfused dispatches | Dispatch sequence (`GPU.profile`) |
|---|---|---:|---:|---|
| `NN.silu(x)` | `GPU.fuse { \|x\| x / (exp(-x) + 1.0) }` | **1** | 4 | `fuse` |
| `NN.gelu(x)` | `GPU.fuse` tanh approximation (`sqrt(2/pi) = 0.7978845608`, `c` clamped to `[-20, 20]`) | **1** | 17 | `fuse` |
| `NN.softmax(x, axis: -1)` | Max-shifted: `max(keepdims: true)` → fused `exp(x - m)` → `sum(keepdims: true)` → `/` | **4** | 5 | `max, fuse, sum, div` |
| `NN.rms_norm(x, w, eps:)` | Fused `GPU.kernel(reduce: :sum, axis: -1) { \|x\| x * x }` → `reshape` → fused `x * inversesqrt(ss * inv_d + eps) * w` | **3** | 6 | `kernel, reshape, fuse` |
| `NN.layer_norm(x, g, b, eps:)` | Two-pass centered: `mean(keepdims: true)` → `x - mu` → fused `sum(c^2)` → `reshape` → fused `c * inversesqrt(ss * inv_d + eps) * g + b` | **5** | 9 | `mean, sub, kernel, reshape, fuse` |

Notes on fusion and device portability:

- **`rms_norm` avoids a full-sized `x * x` temporary buffer** by squaring inside `GPU.kernel(reduce: :sum, axis: -1) { |x| x * x }` and only reshaping the reduced `[..., 1]` vector (`D`× smaller than `x`). `RMS_APPLY_KERNEL` binds 3 input arrays + 1 output = **4 storage buffers** (the Vulkan 1.1 guaranteed minimum).
- **`layer_norm` uses two-pass centered variance** (`sum((x - mean)^2)`) rather than `E[x^2] - E[x]^2` so float32 accuracy holds even on shifted inputs (`+50.0` in `demo.rb`). `LN_AFFINE_KERNEL` binds 4 input arrays + 1 output = **5 storage buffers** (within Raspberry Pi 5's 8, Apple M6's 31, and lavapipe's 1,000,000), with an automatic 6-dispatch 4-buffer fallback if `GPU::Kernel.max_storage_buffers < 5`.
- **`softmax` shifts by the row max before `exp`** (`+100.0` in `demo.rb`), avoiding float32 overflow on large logits on 1-D through 4-D tensors.
- **`mruby-gpu-narray` multi-pass reductions:** for wider reduction axes (`len > 64` with `< 4096` rows), `mruby-gpu-narray`'s `max`/`sum`/`mean` automatically split into 2 passes to saturate GPU workgroups. On the `D = 64` shapes exercised here, each axis reduction runs in 1 pass.

## Inference models

Both models initialize weights reproducibly on the GPU via `GPU::SFloat.rand_norm(..., seed:)` (Philox-4x32-10) and run end-to-end in a single command batch (`1 wait`):

### `NN::TinyMLP` (`[64, 64]` → `d_hidden = 256` → `[64, 64]`)

Pre-LayerNorm residual MLP using 2-D tiled `matmul` plus fused bias+GELU and bias+residual epilogues:

```
x ─▶ NN.layer_norm (5) ─▶ matmul(W1) (1) ─▶ fused bias+GELU (1) ─▶ matmul(W2) (1) ─▶ fused bias+residual (1) ─▶ out
```

- Verified dispatch count: **9 dispatches in 1 wait** (`mean, sub, kernel, reshape, fuse, matmul, fuse, matmul, fuse`).

### `NN::MicroTransformerBlock` (`[B=2, T=32, D=64]`, `d_ff = 128`)

Pre-RMSNorm single-head Transformer block using **8 batched 3-D `matmul` dispatches**, max-shifted `softmax`, and a fused **SwiGLU** feed-forward network (`silu(gate) * up` in 1 dispatch):

```
x ─▶ NN.rms_norm (3) ─▶ Q,K,V = matmul(Wq,Wk,Wv) (3) ─▶ scores = (Q @ K^T)/sqrt(D) (4)
  ─▶ NN.softmax (4) ─▶ probs.matmul(V) (1) ─▶ matmul(Wo) (1) ─▶ + x (1)
  ─▶ NN.rms_norm (3) ─▶ gate,up = matmul(W_gate,W_up) (2) ─▶ NN.swiglu (1)
  ─▶ matmul(W_down) (1) ─▶ + x (1) ─▶ out
```

- Verified dispatch count: **25 dispatches in 1 wait**.
- Because `mruby-gpu-narray` does not yet provide a GPU transpose, `Q @ K^T / sqrt(D)` is written in plain Ruby via a 4-D broadcast `GPU.fuse { |q, k, scale| q * k * scale }` on `[B, T, 1, D]` × `[B, 1, T, D]` followed by `sum(axis: -1)` — keeping the entire demo 100% plain Ruby with no hand-written GLSL.

## The files

| | |
|---|---|
| [nn_ops.rb](nn_ops.rb) | `NN.silu`, `NN.gelu`, `NN.softmax`, `NN.rms_norm`, `NN.layer_norm`, `NN.swiglu`, `NN::Unfused` reference baselines, `NN::TinyMLP`, and `NN::MicroTransformerBlock`. |
| [demo.rb](demo.rb) | Verifies exact dispatch counts with `GPU.profile`, exports `.npy` tensors with `--out DIR`, and runs repeatable `GPU.benchmark(n: 20, warmup: 5)` timings with `--bench`. |
| [compare.py](compare.py) | Independent NumPy `float32` reference checking shape, dtype, finiteness, max abs error, and max rel error (`<= 1e-4`), plus a matching NumPy CPU timing benchmark (`--bench`). |
| [check.sh](check.sh) | Runs `demo.rb --out check_out --bench` and `compare.py check_out --bench`, ending with `ALL CHECKS PASSED`. CI runs it. |
| [build_config.rb](build_config.rb) | Builds mruby with `mruby-gpu-runtime`, `mruby-gpu-narray`, and `mruby-gpu-kernel` (all tracking `main`; supports `MRUBY_GPU_GEMS` local override). |
| [requirements.txt](requirements.txt) | Python dependency (`numpy>=1.26`). |

## Build

Requires mruby 3.4 or 4.0, a Vulkan 1.1+ loader/device, and `glslangValidator` on `PATH` (from `glslang-tools` on Ubuntu/Debian or `brew install glslang` on macOS, required by `mruby-gpu-kernel`):

```sh
git clone https://github.com/yujiteshima/mruby-gpu-examples.git
git clone --depth 1 --branch 4.0.0 https://github.com/mruby/mruby.git
(cd mruby && MRUBY_CONFIG=$PWD/../mruby-gpu-examples/nn_demo/build_config.rb rake -j4)
M=$PWD/mruby/build/host/bin/mruby
```

To build against local checkouts of `mruby-gpu-runtime`, `mruby-gpu-narray`, and `mruby-gpu-kernel`, set `MRUBY_GPU_GEMS=/path/to/checkouts`.

## Run and compare with NumPy

```sh
python3 -m venv .venv && .venv/bin/pip install -r nn_demo/requirements.txt
MRUBY=$M PYTHON=$PWD/.venv/bin/python nn_demo/check.sh
```

Or run `demo.rb` directly (dispatch verification only, or with `--bench`):

```sh
$M nn_demo/demo.rb
$M nn_demo/demo.rb --out nn_demo/check_out --bench --n 20 --warmup 5
.venv/bin/python nn_demo/compare.py nn_demo/check_out --bench
```

To also exercise the runtime's GC-before-every-allocation stress mode:

```sh
GPU_CORE_GC_STRESS=1 MRUBY=$M PYTHON=$PWD/.venv/bin/python nn_demo/check.sh
```

## Measured results (Apple M6, MoltenVK)

Measured locally on **Apple M6** (MoltenVK, Vulkan 1.1.357, `max_storage_buffers=31`, mruby 4.0.0, `mruby-gpu-runtime` `92aec77`, `mruby-gpu-narray` `7be8047`, `mruby-gpu-kernel` `f22ac69`, NumPy `2.5.5`, `n=20, warmup=5`):

### Accuracy vs NumPy `float32` (tolerance `<= 1.0e-4`)

| Case | Shape | Dispatches (fused / unfused) | Max abs error | Max rel error (`max_abs / max\|ref\|`) | RMS error |
|---|---|---:|---:|---:|---:|
| `silu` | `[256, 256]` | 1 / 4 | `9.54e-07` | `8.08e-08` | `8.08e-08` |
| `gelu` | `[256, 256]` | 1 / 17 | `4.77e-07` | `4.04e-08` | `7.13e-08` |
| `softmax_2d` (`+100.0` shift) | `[512, 64]` | 4 / 5 | `2.38e-07` | `2.85e-07` | `6.92e-09` |
| `softmax_3d` | `[4, 32, 64]` | 4 / 5 | `3.58e-07` | `3.92e-07` | `7.89e-09` |
| `rms_norm_2d` | `[512, 64]` | 3 / 6 | `4.77e-07` | `3.25e-07` | `8.92e-08` |
| `rms_norm_3d` | `[4, 32, 64]` | 3 / 6 | `7.15e-07` | `1.55e-07` | `8.82e-08` |
| `layer_norm_2d` (`+50.0` shift) | `[512, 64]` | 5 / 9 | `1.96e-05` | `4.40e-06` | `4.23e-06` |
| `layer_norm_3d` | `[4, 32, 64]` | 5 / 9 | `9.54e-07` | `2.11e-07` | `1.04e-07` |
| `tiny_mlp` | `[64, 64]` | 9 / — | `1.07e-06` | `2.35e-07` | `1.74e-07` |
| `micro_transformer` | `[2, 32, 64]` | 25 / — | `1.19e-06` | `2.54e-07` | `2.63e-07` |

### Timing (`n=20, warmup=5`, median in microseconds)

| Case | Shape | GPU fused (µs) | GPU unfused (µs) | GPU wall fused (µs) | NumPy CPU (µs) |
|---|---|---:|---:|---:|---:|
| `silu` | `[256, 256]` | `9.6` | `29.6` | `388.1` | `85.5` |
| `gelu` | `[256, 256]` | `12.2` | `56.5` | `394.0` | `96.3` |
| `softmax_2d` | `[512, 64]` | `17.8` | `19.4` | `448.0` | `56.5` |
| `softmax_3d` | `[4, 32, 64]` | `17.1` | — | `219.4` | `15.9` |
| `rms_norm_2d` | `[512, 64]` | `12.3` | `17.9` | `212.2` | `21.7` |
| `rms_norm_3d` | `[4, 32, 64]` | `12.0` | — | `176.7` | `8.0` |
| `layer_norm_2d` | `[512, 64]` | `19.5` | `26.3` | `207.0` | `37.6` |
| `layer_norm_3d` | `[4, 32, 64]` | `18.5` | — | `209.3` | `13.6` |
| `tiny_mlp` | `[64, 64]` | `33.9` | — | `335.1` | `52.0` |
| `micro_transformer` | `[2, 32, 64]` | `71.8` | — | `505.0` | `55.8` |

On these compact CI-sized tensors, **GPU timestamp time** shows the kernel fusion wins clearly (`3.1×` faster for `silu`, `4.6×` faster for `gelu`, `1.5×` for `rms_norm_2d`, `1.35×` for `layer_norm_2d`), while **wall time** (~200–500 µs) is dominated by Vulkan command submission and fence synchronization on MoltenVK — a single batch amortizes that overhead across all 25 dispatches of `MicroTransformerBlock`.

## Target devices

| Target | Status |
|---|---|
| **macOS (Apple M6, MoltenVK), mruby 4.0.0** | Measured locally (tables above); passes both normally and with `GPU_CORE_GC_STRESS=1`. |
| **Linux x86_64 and arm64 (Mesa lavapipe), mruby 3.4.0 and 4.0.0** | Verified in CI (`.github/workflows/nn_demo.yml`, 4 matrix jobs, including `GPU_CORE_GC_STRESS=1`). |
| **Raspberry Pi 5 (V3D 7.1, Mesa V3DV)** | Runnable (all kernels fit within V3D's `maxPerStageDescriptorStorageBuffers = 8`); **not measured yet**. |
| **Jetson AGX Orin** | Runnable (standard Vulkan 1.1+ + `glslangValidator`); **not measured yet**. |
