# Shared deterministic GPU benchmark runner for both mruby and Spinel.
#
# Uses only Ruby features verified to work identically across mruby 3.4,
# mruby 4.0, and Spinel AOT binaries:
#   - no sprintf, no p, no exit, no Arrays > 131072 elements
#   - File.exist? / File.read / File.open (optional bench.cfg in cwd)
#   - GPU.info, GPU.measure_bandwidth, GPU.profile, GPU.benchmark, GPU.sync
#   - .save_npy for exact float32/int32 output verification against NumPy/SciPy

module BenchRunner
  GELU_SQRT_2_OVER_PI = 0.7978845608
  GELU_COEFF          = 0.044715

  GELU_KERNEL = GPU.fuse do |x|
    c = clamp((x + x * x * x * GELU_COEFF) * GELU_SQRT_2_OVER_PI, -20.0, 20.0)
    x * 0.5 * (tanh(c) + 1.0)
  end

  LOWPASS_MASK_KERNEL = GPU.fuse do |fx, fy|
    where(fx * fx + fy * fy < 0.01, 1.0, 0.0)
  end

  def self.unfused_gelu(x)
    x3 = x * x * x
    c = (x + x3 * GELU_COEFF) * GELU_SQRT_2_OVER_PI
    abs_c = c.abs
    e = (abs_c * -2.0).exp
    t = (1.0 - e) / (1.0 + e)
    t = GPU.where(c < 0.0, -t, t)
    x * 0.5 * (t + 1.0)
  end

  def self.default_opts(prefix)
    {
      mode: "full",
      quick: false,
      out_dir: nil,
      prefix: prefix,
      save_inputs: false,
      bandwidth: true,
      print_glsl: false,
      n: nil,
      warmup: nil,
    }
  end

  def self.load_cfg(opts, path = "bench.cfg")
    return opts unless File.exist?(path)
    text = File.read(path)
    lines = text.split("\n")
    li = 0
    while li < lines.size
      line = lines[li].strip
      li += 1
      next if line == "" || line.start_with?("#")
      eq = line.index("=")
      next if eq.nil?
      key = line[0...eq].strip
      val = line[(eq + 1)..-1].strip
      if key == "mode"
        opts[:mode] = val
        opts[:quick] = true if val == "quick"
      elsif key == "quick"
        opts[:quick] = (val == "1" || val == "true")
      elsif key == "out_dir"
        opts[:out_dir] = val == "" ? nil : val
      elsif key == "prefix"
        opts[:prefix] = val unless val == ""
      elsif key == "save_inputs"
        opts[:save_inputs] = (val == "1" || val == "true")
      elsif key == "bandwidth"
        opts[:bandwidth] = !(val == "0" || val == "false")
      elsif key == "print_glsl"
        opts[:print_glsl] = (val == "1" || val == "true")
      elsif key == "n"
        opts[:n] = val.to_i
      elsif key == "warmup"
        opts[:warmup] = val.to_i
      end
    end
    opts
  end

  def self.join_path(dir, name)
    if dir.end_with?("/")
      "#{dir}#{name}"
    else
      "#{dir}/#{name}"
    end
  end

  def self.save_output(dir, prefix, name, arr)
    return if dir.nil?
    path = join_path(dir, "#{prefix}_#{name}.npy")
    arr.save_npy(path)
    puts "SAVED\t#{name}\t#{path}"
  end

  def self.save_input(dir, name, arr)
    return if dir.nil?
    path = join_path(dir, "input_#{name}.npy")
    arr.save_npy(path)
  end

  def self.profile_case(name, &block)
    out = block.call
    GPU.sync

    prof = GPU.profile do
      out = block.call
    end
    dispatches = prof.dispatches
    labels = []
    di = 0
    while di < dispatches.size
      labels << dispatches[di][:label].to_s
      di += 1
    end
    waits = prof.waits.size
    clock = prof.clock.to_s
    puts "PROFILE\t#{name}\t#{dispatches.size}\t#{waits}\t#{clock}\t#{labels.join(',')}"
    out
  end

  def self.bench_case(name, n, warmup, &block)
    res = GPU.benchmark(n: n, warmup: warmup, timestamps: true, &block)
    wall_times = res[:cpu][:times_us]
    gpu_hash = res[:gpu]
    gpu_samples = gpu_hash ? gpu_hash[:samples] : 0
    puts "BENCH\t#{name}\t#{res[:n]}\t#{res[:warmup]}\t#{res[:clock]}\t#{gpu_samples}"
    puts "SAMPLES\t#{name}\twall\t#{wall_times.join(',')}"
    if gpu_hash && gpu_samples > 0
      puts "SAMPLES\t#{name}\tgpu\t#{gpu_hash[:times_us].join(',')}"
    end
    nil
  end

  def self.build_cases(quick)
    # Deterministic Philox-4x32-10 inputs shared with plain C (same seeds).
    x_256 = GPU::SFloat.rand_norm(256, 256, seed: 10) * 3.0
    x_1024 = quick ? nil : (GPU::SFloat.rand_norm(1024, 1024, seed: 11) * 3.0)

    img_fft = GPU::SFloat.rand_norm(256, 256, seed: 20)
    freqs = GPU::SFloat.fftfreq(256)
    mask_256 = LOWPASS_MASK_KERNEL.call(freqs.reshape(1, 256), freqs.reshape(256, 1))

    a_256 = GPU::SFloat.rand_norm(256, 256, seed: 30)
    b_256 = GPU::SFloat.rand_norm(256, 256, seed: 31)
    ba_8x64 = quick ? nil : GPU::SFloat.rand_norm(8, 64, 64, seed: 32)
    bb_8x64 = quick ? nil : GPU::SFloat.rand_norm(8, 64, 64, seed: 33)

    prim_sort = GPU::SFloat.rand_norm(16384, seed: 40)
    prim_scan = GPU::SFloat.rand_norm(65536, seed: 41)
    prim_hist = GPU::SFloat.rand_norm(65536, seed: 42)

    gauss_side = quick ? 256 : 512
    gauss_name = quick ? "gaussian_256" : "gaussian_512"
    img_gauss = GPU::SFloat.rand_norm(gauss_side, gauss_side, seed: 50)

    # Ensure input generation is outside profiled/timed regions.
    GPU.sync

    inputs = [
      ["x_256", x_256],
      ["img_fft", img_fft],
      ["mask_256", mask_256],
      ["a_256", a_256],
      ["b_256", b_256],
      ["prim_sort", prim_sort],
      ["prim_scan", prim_scan],
      ["prim_hist", prim_hist],
      [gauss_name, img_gauss],
    ]
    unless quick
      inputs << ["x_1024", x_1024]
      inputs << ["ba_8x64", ba_8x64]
      inputs << ["bb_8x64", bb_8x64]
    end

    cases = [
      ["fuse_gelu_256_fused",   :single, proc { GELU_KERNEL.call(x_256) }],
      ["fuse_gelu_256_unfused", :single, proc { unfused_gelu(x_256) }],
    ]
    unless quick
      cases << ["fuse_gelu_1024_fused",   :single, proc { GELU_KERNEL.call(x_1024) }]
      cases << ["fuse_gelu_1024_unfused", :single, proc { unfused_gelu(x_1024) }]
    end
    cases << ["fft2_lowpass", :single, proc { (img_fft.fft2 * mask_256).ifft2.real }]
    cases << ["matmul_256",   :single, proc { a_256.matmul(b_256) }]
    unless quick
      cases << ["matmul_batched_8x64", :single, proc { ba_8x64.matmul(bb_8x64) }]
    end
    cases << ["sort_16384",      :single, proc { prim_sort.sort(axis: -1) }]
    cases << ["cumsum_65536",    :single, proc { prim_scan.cumsum }]
    cases << ["histogram_65536", :hist,   proc { prim_hist.histogram(bins: 64, range: [-4.0, 4.0]) }]
    cases << [gauss_name,        :single, proc { GPU::Image.gaussian_filter(img_gauss, 2.0) }]

    [inputs, cases, x_256, freqs]
  end

  def self.run(opts)
    mode = opts[:mode]
    quick = opts[:quick]
    prefix = opts[:prefix]
    out_dir = opts[:out_dir]
    n = opts[:n] || (quick ? 10 : 30)
    warmup = opts[:warmup] || (quick ? 2 : 5)

    info = GPU.info
    puts "META\truntime\t#{prefix}"
    puts "META\tmode\t#{mode}"
    puts "META\tquick\t#{quick ? 1 : 0}"
    puts "META\tn\t#{n}"
    puts "META\twarmup\t#{warmup}"
    puts "META\truby_engine\t#{RUBY_ENGINE}"
    puts "META\truby_version\t#{RUBY_VERSION}"
    puts "INFO\tdevice\t#{info[:device]}"
    puts "INFO\tbackend\t#{info[:backend]}"
    puts "INFO\tapi_version\t#{info[:api_version]}"
    puts "INFO\tdevice_type\t#{info[:device_type]}"
    puts "INFO\tmax_workgroups\t#{info[:max_workgroups]}"
    puts "INFO\tmax_storage_buffer_size\t#{info[:max_storage_buffer_size]}"
    puts "INFO\tmax_storage_buffers\t#{GPU::Kernel.max_storage_buffers}"
    puts "INFO\ttimestamp_query\t#{info[:features][:timestamp_query] ? 1 : 0}"
    puts "INFO\tsubgroups\t#{info[:features][:subgroups] ? 1 : 0}"
    puts "INFO\tmemory_budget\t#{info[:features][:memory_budget] ? 1 : 0}"

    if mode == "startup"
      puts "DONE\tOK"
      return
    end

    if opts[:bandwidth] && mode != "accuracy"
      bw_bytes = quick ? (1 << 20) : (4 << 20)
      bw_iters = quick ? 3 : 10
      bw = GPU.measure_bandwidth(bytes: bw_bytes, iterations: bw_iters, timestamps: true)
      puts "BW\tbytes\t#{bw[:bytes]}"
      puts "BW\ttransferred_bytes\t#{bw[:transferred_bytes]}"
      puts "BW\titerations\t#{bw[:iterations]}"
      puts "BW\ttime_us\t#{bw[:time_us]}"
      puts "BW\tbandwidth_gb_s\t#{bw[:bandwidth_gb_s].nil? ? '' : bw[:bandwidth_gb_s]}"
      puts "BW\tclock\t#{bw[:clock]}"
    end

    inputs, cases, x_256, freqs = build_cases(quick)

    if opts[:print_glsl]
      puts "=== GELU_KERNEL GLSL ==="
      puts GELU_KERNEL.glsl(x_256)
      puts "=== LOWPASS_MASK_KERNEL GLSL ==="
      puts LOWPASS_MASK_KERNEL.glsl(freqs.reshape(1, 256), freqs.reshape(256, 1))
    end

    if opts[:save_inputs] && out_dir
      ii = 0
      while ii < inputs.size
        save_input(out_dir, inputs[ii][0], inputs[ii][1])
        ii += 1
      end
    end

    # 1. Warmup + dispatch profile + accuracy output export.
    ci = 0
    while ci < cases.size
      name = cases[ci][0]
      kind = cases[ci][1]
      fn = cases[ci][2]
      ci += 1

      out = profile_case(name, &fn)
      if out_dir
        if kind == :hist
          save_output(out_dir, prefix, "#{name}_counts", out[0])
          save_output(out_dir, prefix, "#{name}_edges", out[1])
        else
          save_output(out_dir, prefix, name, out)
        end
      end
    end

    # 2. Repeatable timings via GPU.benchmark (unless accuracy-only).
    if mode != "accuracy"
      ci = 0
      while ci < cases.size
        name = cases[ci][0]
        fn = cases[ci][2]
        ci += 1
        bench_case(name, n, warmup, &fn)
      end
    end

    GPU.sync
    puts "DONE\tOK"
  end

  def self.run_from_config(prefix)
    opts = default_opts(prefix)
    load_cfg(opts)
    run(opts)
  end
end
