#!/bin/sh
# Builds what the runs of examples#11 need on the Raspberry Pi 5, in W:
# mruby 4.0.0 (W/mruby) with the five gems by path (W/gems, through
# MRUBY_GPU_GEMS and the examples' build_config.rb), and the sampler. Then it
# runs the self-test, writes the frames, and writes pi_info.txt.
#
#   sh setup.sh W
#
# W/examples is this repository's tree, with a file COMMIT that names its
# commit. Writes W/logs/setup.done or W/logs/setup.failed on every exit.
set -eu
W=$1
L=$W/logs
mkdir -p "$L" "$W/bin"
rm -f "$L/setup.done" "$L/setup.failed"
echo $$ > "$L/setup.pid"
finish() {
  s=$?
  if [ "$s" -eq 0 ]; then date > "$L/setup.done"; else echo "failed with status $s" > "$L/setup.failed"; fi
}
trap finish EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
trap 'exit 129' HUP

N=$W/examples/example1/notes/2026-12-13_png-write-stalls
(cd "$W/mruby" && MRUBY_GPU_GEMS="$W/gems" MRUBY_CONFIG="$W/examples/build_config.rb" rake -j4) > "$L/build.log" 2>&1
grep -c 'warning:' "$L/build.log" > "$L/build_warnings.count" || true
M=$W/mruby/build/host/bin/mruby
gcc -O2 -Wall -Wextra -Werror -o "$W/bin/sampler" "$N/sampler.c"
MRUBY=$M PYTHON=python3 CC=gcc sh "$N/selftest.sh" > "$L/selftest.log" 2>&1
if [ ! -f "$W/examples/example1/frames_640x480.yuyv" ]; then
  "$M" "$W/examples/example1/make_frames.rb" 4 > "$L/make_frames.log"
fi
sh "$N/pi_info.sh" "$W" > "$L/pi_info.txt" 2>&1
