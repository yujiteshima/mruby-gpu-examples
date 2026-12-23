# Spinel AOT entry point for the cross-runtime GPU benchmark suite.
# Shares the exact workload runner (benchmarks/bench_runner.rb) with mruby.
require "gpu_runtime"
require "gpu_narray"
require "gpu_kernel"
require "gpu_image"
require_relative "../../bench_runner"

BenchRunner.run_from_config("spinel")
