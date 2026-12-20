# Fused neural-network primitives and tiny float32 inference demo.
#
#   mruby nn_demo/demo.rb [--out DIR] [--bench] [--n 20] [--warmup 5]
#
# Demonstrates:
#   - NN.silu, NN.gelu, NN.softmax, NN.rms_norm, NN.layer_norm
#   - NN::TinyMLP ([64, 64] -> 256 -> [64, 64], 2-D matmul)
#   - NN::MicroTransformerBlock ([2, 32, 64], d_ff=128, batched 3-D matmul)
#
# Always verifies exact GPU dispatch counts with GPU.profile (comparing fused
# vs unfused primitives). Pass --out DIR to export .npy tensors for compare.py,
# and --bench to run repeatable GPU.benchmark timings.

unless Object.const_defined?(:NN)
  ops_path = File.join(File.dirname(__FILE__), "nn_ops.rb")
  eval(File.read(ops_path), binding, ops_path, 1)
end

def parse_args(argv)
  opts = { out: nil, bench: false, n: 20, warmup: 5 }
  i = 0
  while i < argv.size
    arg = argv[i]
    if arg == "--out"
      i += 1
      raise "missing value for --out" unless i < argv.size
      opts[:out] = argv[i]
    elsif arg == "--bench"
      opts[:bench] = true
    elsif arg == "--n"
      i += 1
      raise "missing value for --n" unless i < argv.size
      opts[:n] = argv[i].to_i
      raise "--n must be >= 1" unless opts[:n] >= 1
    elsif arg == "--warmup"
      i += 1
      raise "missing value for --warmup" unless i < argv.size
      opts[:warmup] = argv[i].to_i
      raise "--warmup must be >= 0" unless opts[:warmup] >= 0
    else
      raise "unknown option: #{arg}\nusage: mruby demo.rb [--out DIR] [--bench] [--n N] [--warmup W]"
    end
    i += 1
  end
  opts
end

def ensure_dir(dir)
  Dir.mkdir(dir) unless Dir.exist?(dir)
end

def profile_op(name, expected_dispatches, &block)
  # Warm up once so first-use shader/pipeline compilation is outside the profile.
  out = block.call
  GPU.sync

  prof = GPU.profile do
    out = block.call
  end
  actual = prof.dispatches.size
  waits  = prof.waits.size
  labels = prof.dispatches.map { |d| d[:label] }.join(",")

  if expected_dispatches && actual != expected_dispatches
    raise "dispatch mismatch for #{name}: expected #{expected_dispatches}, got #{actual} (#{labels})"
  end
  if waits != 1
    raise "wait mismatch for #{name}: expected 1 wait, got #{waits}"
  end
  [out, prof, labels]
end

def fmt_us(val)
  val.nil? ? "n/a" : sprintf("%.1f", val)
end

opts = parse_args(ARGV)
info = GPU.info
max_sb = NN.max_storage_buffers
puts "GPU device: #{info[:device]} (#{info[:backend]} #{info[:api_version]}, max_storage_buffers=#{max_sb})"

# --- Deterministic float32 inputs & weights (Philox-4x32-10 on GPU) ---
x_act     = GPU::SFloat.rand_norm(256, 256, seed: 10) * 3.0
x_sm2d    = GPU::SFloat.rand_norm(512, 64,  seed: 20) * 2.0 + 100.0
x_sm3d    = GPU::SFloat.rand_norm(4, 32, 64, seed: 21) * 2.0
x_norm2d  = GPU::SFloat.rand_norm(512, 64,  seed: 30) * 1.5 + 50.0
x_norm3d  = GPU::SFloat.rand_norm(4, 32, 64, seed: 31) * 1.5
norm_w64  = GPU::SFloat.rand_norm(64,  seed: 34) * 0.2 + 1.0
norm_b64  = GPU::SFloat.rand_norm(64,  seed: 35) * 0.1

x_mlp = GPU::SFloat.rand_norm(64, 64, seed: 40)
mlp   = NN::TinyMLP.new(d_model: 64, d_hidden: 256, seed: 100)

x_tf = GPU::SFloat.rand_norm(2, 32, 64, seed: 50)
tf   = NN::MicroTransformerBlock.new(d_model: 64, d_ff: 128, seed: 200)

ln_expected = max_sb >= 5 ? 5 : 6
mlp_expected = max_sb >= 5 ? 9 : 10

# --- 1. Dispatch-count verification (GPU.profile) ---
puts ""
puts "== Dispatch verification (GPU.profile, warm pipelines, 1 wait each) =="

cases = [
  ["silu",              [256, 256], 1,            4,   proc { NN.silu(x_act) },                            proc { NN::Unfused.silu(x_act) }],
  ["gelu",              [256, 256], 1,            17,  proc { NN.gelu(x_act) },                            proc { NN::Unfused.gelu(x_act) }],
  ["softmax_2d",        [512, 64],  4,            5,   proc { NN.softmax(x_sm2d, axis: -1) },              proc { NN::Unfused.softmax(x_sm2d, axis: -1) }],
  ["softmax_3d",        [4, 32, 64], 4,           5,   proc { NN.softmax(x_sm3d, axis: -1) },              proc { NN::Unfused.softmax(x_sm3d, axis: -1) }],
  ["rms_norm_2d",       [512, 64],  3,            6,   proc { NN.rms_norm(x_norm2d, norm_w64) },           proc { NN::Unfused.rms_norm(x_norm2d, norm_w64) }],
  ["rms_norm_3d",       [4, 32, 64], 3,           6,   proc { NN.rms_norm(x_norm3d, norm_w64) },           proc { NN::Unfused.rms_norm(x_norm3d, norm_w64) }],
  ["layer_norm_2d",     [512, 64],  ln_expected,  9,   proc { NN.layer_norm(x_norm2d, norm_w64, norm_b64) }, proc { NN::Unfused.layer_norm(x_norm2d, norm_w64, norm_b64) }],
  ["layer_norm_3d",     [4, 32, 64], ln_expected, 9,   proc { NN.layer_norm(x_norm3d, norm_w64, norm_b64) }, proc { NN::Unfused.layer_norm(x_norm3d, norm_w64, norm_b64) }],
  ["tiny_mlp",          [64, 64],   mlp_expected, nil, proc { mlp.forward(x_mlp) },                        nil],
  ["micro_transformer", [2, 32, 64], 25,          nil, proc { tf.forward(x_tf) },                          nil],
]

outputs = {}
cases.each do |name, shape, exp_fused, exp_unfused, fn_fused, fn_unfused|
  out, prof, labels = profile_op(name, exp_fused, &fn_fused)
  outputs[name] = out

  unfused_str = "n/a"
  if fn_unfused
    _, uprof, _ = profile_op("#{name} (unfused)", exp_unfused, &fn_unfused)
    unfused_str = uprof.dispatches.size.to_s
  end

  printf "dispatch: %-18s shape=%-11s fused=%2d  unfused=%-3s  waits=%d  ops=[%s]\n",
         name, shape.inspect, prof.dispatches.size, unfused_str, prof.waits.size, labels
end

# --- 2. Optional .npy export for compare.py ---
if opts[:out]
  dir = opts[:out]
  ensure_dir(dir)

  x_act.save_npy(File.join(dir, "x_act.npy"))
  x_sm2d.save_npy(File.join(dir, "x_sm2d.npy"))
  x_sm3d.save_npy(File.join(dir, "x_sm3d.npy"))
  x_norm2d.save_npy(File.join(dir, "x_norm2d.npy"))
  x_norm3d.save_npy(File.join(dir, "x_norm3d.npy"))
  norm_w64.save_npy(File.join(dir, "norm_w64.npy"))
  norm_b64.save_npy(File.join(dir, "norm_b64.npy"))
  x_mlp.save_npy(File.join(dir, "x_mlp.npy"))
  x_tf.save_npy(File.join(dir, "x_tf.npy"))

  mlp.save_weights(dir, "tiny_mlp")
  tf.save_weights(dir, "transformer")

  outputs.each do |name, arr|
    arr.save_npy(File.join(dir, "out_#{name}.npy"))
  end
  puts ""
  puts "exported .npy tensors to #{dir}"
end

# --- 3. Optional repeatable GPU.benchmark ---
if opts[:bench]
  n = opts[:n]
  warmup = opts[:warmup]
  puts ""
  puts "== GPU.benchmark (n=#{n}, warmup=#{warmup}) =="

  bench_cases = [
    ["silu (fused)",              proc { NN.silu(x_act) }],
    ["silu (unfused)",            proc { NN::Unfused.silu(x_act) }],
    ["gelu (fused)",              proc { NN.gelu(x_act) }],
    ["gelu (unfused)",            proc { NN::Unfused.gelu(x_act) }],
    ["softmax_2d (fused)",        proc { NN.softmax(x_sm2d, axis: -1) }],
    ["softmax_2d (unfused)",      proc { NN::Unfused.softmax(x_sm2d, axis: -1) }],
    ["softmax_3d (fused)",        proc { NN.softmax(x_sm3d, axis: -1) }],
    ["rms_norm_2d (fused)",       proc { NN.rms_norm(x_norm2d, norm_w64) }],
    ["rms_norm_2d (unfused)",     proc { NN::Unfused.rms_norm(x_norm2d, norm_w64) }],
    ["rms_norm_3d (fused)",       proc { NN.rms_norm(x_norm3d, norm_w64) }],
    ["layer_norm_2d (fused)",     proc { NN.layer_norm(x_norm2d, norm_w64, norm_b64) }],
    ["layer_norm_2d (unfused)",   proc { NN::Unfused.layer_norm(x_norm2d, norm_w64, norm_b64) }],
    ["layer_norm_3d (fused)",     proc { NN.layer_norm(x_norm3d, norm_w64, norm_b64) }],
    ["tiny_mlp",                  proc { mlp.forward(x_mlp) }],
    ["micro_transformer",         proc { tf.forward(x_tf) }],
  ]

  bench_cases.each do |label, fn|
    b = GPU.benchmark(n: n, warmup: warmup, &fn)
    gpu_med  = b[:gpu] ? b[:gpu][:median_us] : nil
    gpu_mean = b[:gpu] ? b[:gpu][:mean_us]   : nil
    cpu_med  = b[:cpu][:median_us]
    cpu_mean = b[:cpu][:mean_us]
    printf "bench: %-24s gpu_median=%7s us (mean=%7s us)  wall_median=%8s us (mean=%8s us)\n",
           label, fmt_us(gpu_med), fmt_us(gpu_mean), fmt_us(cpu_med), fmt_us(cpu_mean)
  end
end
