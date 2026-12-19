#!/bin/sh
# Regenerate native/gpu_kernel_aot_table.c from Example 1's Ruby programs:
#
#   example1/spinel/make_table.sh /path/to/bin/mruby /path/to/mruby-gpu-kernel
#
# The mruby is any build that has mruby-gpu-kernel: it only traces the blocks,
# which print the same GLSL in mruby as in Spinel (float literals come from
# the core in both). glslangValidator must be on PATH, or named with GLSLANG=.
# The report goes to standard error.
set -eu
mruby=${1:?usage: example1/spinel/make_table.sh /path/to/bin/mruby /path/to/mruby-gpu-kernel}
kernel_dir=${2:?usage: example1/spinel/make_table.sh /path/to/bin/mruby /path/to/mruby-gpu-kernel}
here=$(cd "$(dirname "$0")" && pwd)
cd "$here/.."
"$kernel_dir/tools/aot/gpu-kernel-aot" --mruby "$mruby" --out "$here/native/gpu_kernel_aot_table.c" \
  lowpass.rb lowpass_file.rb lowpass_loop.rb twin.rb
