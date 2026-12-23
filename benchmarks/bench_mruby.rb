# mruby entry point for the cross-runtime GPU benchmark suite.
#
# Usage:
#   mruby benchmarks/bench_mruby.rb [--quick] [--mode MODE] [--out DIR]
#                                   [--n N] [--warmup W] [--prefix PFX]
#                                   [--save-inputs] [--no-bandwidth]
#                                   [--print-glsl]
#
# Also reads bench.cfg from the current working directory if present (CLI flags
# override bench.cfg).

unless Object.const_defined?(:BenchRunner)
  runner_path = File.join(File.dirname(__FILE__), "bench_runner.rb")
  eval(File.read(runner_path), binding, runner_path, 1)
end

opts = BenchRunner.default_opts("mruby")
BenchRunner.load_cfg(opts)

if Object.const_defined?(:ARGV) && !ARGV.empty?
  i = 0
  while i < ARGV.size
    arg = ARGV[i]
    if arg == "--quick"
      opts[:mode] = "quick"
      opts[:quick] = true
    elsif arg == "--mode"
      i += 1
      raise "missing value for --mode" unless i < ARGV.size
      opts[:mode] = ARGV[i]
      opts[:quick] = true if opts[:mode] == "quick"
    elsif arg == "--out"
      i += 1
      raise "missing value for --out" unless i < ARGV.size
      opts[:out_dir] = ARGV[i]
    elsif arg == "--prefix"
      i += 1
      raise "missing value for --prefix" unless i < ARGV.size
      opts[:prefix] = ARGV[i]
    elsif arg == "--n"
      i += 1
      raise "missing value for --n" unless i < ARGV.size
      opts[:n] = ARGV[i].to_i
      raise "--n must be >= 1" unless opts[:n] >= 1
    elsif arg == "--warmup"
      i += 1
      raise "missing value for --warmup" unless i < ARGV.size
      opts[:warmup] = ARGV[i].to_i
      raise "--warmup must be >= 0" unless opts[:warmup] >= 0
    elsif arg == "--save-inputs"
      opts[:save_inputs] = true
    elsif arg == "--no-bandwidth"
      opts[:bandwidth] = false
    elsif arg == "--print-glsl"
      opts[:print_glsl] = true
    else
      raise "unknown option: #{arg}"
    end
    i += 1
  end
end

BenchRunner.run(opts)
