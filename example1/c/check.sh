#!/bin/sh
# Runs the plain C Example 1 without a camera, and checks it against NumPy and
# against the stored reference. From anywhere:
#
#   BIN=/path/to/lowpass PYTHON=/path/to/venv/bin/python RUBY=ruby example1/c/check.sh
#
# BIN defaults to example1/c/build/lowpass. RUBY is used only to generate the
# synthetic frames with ../make_frames.rb (CRuby or mruby both work). If
# NOAOT_BIN is set, it is also run on frame 0 and compared byte-for-byte with
# the AOT build. The files it makes go to example1/check_out, which git ignores.
#
# The last line is "ALL CHECKS PASSED" when every check passed, and the exit
# status says the same.
set -eu
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
EXAMPLE_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$EXAMPLE_DIR"

BIN=${BIN:-$SCRIPT_DIR/build/lowpass}
NOAOT_BIN=${NOAOT_BIN:-}
PYTHON=${PYTHON:-python3}
RUBY=${RUBY:-ruby}
OUT=check_out
mkdir -p "$OUT"
rm -f "$OUT"/c_* lowpass.png

echo "== 1. The frames =="
"$RUBY" make_frames.rb 4

echo "== 2. lowpass (plain C, AOT strict, no glslangValidator on PATH), frame 0 =="
# Drop glslangValidator from PATH so the AOT table must satisfy the lookup.
EMPTY_PATH=""
GPU_KERNEL_AOT=strict PATH="$EMPTY_PATH" "$BIN" frames_640x480.yuyv 1 "$OUT/c_f0_"
"$PYTHON" compare.py frames_640x480.yuyv --index 0 --f32 "$OUT/c_f0_out.f32" --png lowpass.png \
  --reference reference/frame0_lowpass.png
cp lowpass.png "$OUT/c_frame0_lowpass.png"

echo "== 3. lowpass (plain C), 6 frames; the last one is frame 1 of the file =="
GPU_KERNEL_AOT=strict PATH="$EMPTY_PATH" "$BIN" frames_640x480.yuyv 6 "$OUT/c_last_"
"$PYTHON" compare.py "$OUT/c_last_frame.png" --f32 "$OUT/c_last_out.f32" --png lowpass.png
"$PYTHON" -c '
import sys
import numpy as np
from lowpass_numpy import read_gray
same = np.array_equal(read_gray(sys.argv[1]), read_gray("frames_640x480.yuyv", 1))
print(sys.argv[1], "is the luma of frame 1:", "ok" if same else "FAILED")
sys.exit(0 if same else 1)' "$OUT/c_last_frame.png"

if [ -n "$NOAOT_BIN" ]; then
  echo "== 4. lowpass (plain C, runtime glslangValidator), frame 0 matches AOT byte-for-byte =="
  "$NOAOT_BIN" frames_640x480.yuyv 1 "$OUT/c_noaot_"
  cmp "$OUT/c_f0_out.f32" "$OUT/c_noaot_out.f32"
  cmp "$OUT/c_frame0_lowpass.png" lowpass.png
  echo "AOT and runtime glslangValidator outputs match byte-for-byte"
fi

echo "ALL CHECKS PASSED"
