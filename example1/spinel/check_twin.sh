#!/bin/sh
# Twin test for Example 1: runs both the mruby scripts and the Spinel binaries
# on the synthetic frames, checks the Spinel binaries run strictly from the AOT
# kernel table with no glslangValidator on PATH, compares out.f32 and PNGs
# bit-for-bit with cmp, and checks the results against NumPy (compare.py).
#
#   MRUBY=/path/to/mruby SPINEL_BIN_DIR=/path/to/build/bin \
#     PYTHON=/path/to/venv/bin/python example1/spinel/check_twin.sh
#
# Set STRICT_MRUBY=1 when MRUBY was built with GPU_KERNEL_TABLE=
# example1/spinel/native/gpu_kernel_aot_table.c to run mruby without
# glslangValidator as well.
#
# The files it writes go to example1/spinel/twin_out, which git ignores.
# The last line is "ALL CHECKS PASSED" when every check passes.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
ex1=$(cd "$here/.." && pwd)
MRUBY=${MRUBY:-mruby}
SPINEL_BIN_DIR=${SPINEL_BIN_DIR:-$here/build/bin}
PYTHON=${PYTHON:-python3}
STRICT_MRUBY=${STRICT_MRUBY:-0}
OUT="$here/twin_out"

rm -rf "$OUT"
mkdir -p "$OUT/mruby_file" "$OUT/spinel_file" \
         "$OUT/mruby_twin" "$OUT/spinel_twin" \
         "$OUT/mruby_loop" "$OUT/spinel_loop"

run_mruby() {
  if [ "$STRICT_MRUBY" = 1 ]; then
    env PATH=/nonexistent GLSLANG=/nonexistent/glslangValidator GPU_KERNEL_AOT=strict "$MRUBY" "$@"
  else
    "$MRUBY" "$@"
  fi
}

run_spinel() {
  bin="$1"
  shift
  env PATH=/nonexistent GLSLANG=/nonexistent/glslangValidator GPU_KERNEL_AOT=strict \
    "$SPINEL_BIN_DIR/$bin" "$@"
}

echo "== 1. Synthetic frames =="
cd "$ex1"
"$MRUBY" make_frames.rb 4
frames="$ex1/frames_640x480.yuyv"

echo "== 2. lowpass_file (frame 0, strict AOT in Spinel) =="
ln -sf "$frames" "$OUT/mruby_file/frames_640x480.yuyv"
ln -sf "$frames" "$OUT/spinel_file/frames_640x480.yuyv"
(cd "$OUT/mruby_file" && run_mruby "$ex1/lowpass_file.rb")
(cd "$OUT/spinel_file" && run_spinel lowpass_file)
cmp "$OUT/mruby_file/lowpass.png" "$OUT/spinel_file/lowpass.png"
echo "lowpass_file lowpass.png: identical bytes (mruby vs Spinel)"
"$PYTHON" compare.py "$frames" --index 0 --png "$OUT/spinel_file/lowpass.png" \
  --reference "$ex1/reference/frame0_lowpass.png"

echo "== 3. twin (frames 0..3, strict AOT in Spinel) =="
run_mruby "$ex1/twin.rb" "$frames" 4 "$OUT/mruby_twin" > "$OUT/mruby_twin.out"
run_spinel twin "$frames" 4 "$OUT/spinel_twin" > "$OUT/spinel_twin.out"
diff -u "$OUT/mruby_twin.out" "$OUT/spinel_twin.out"
cat "$OUT/spinel_twin.out"
echo "twin stdout: identical bytes (mruby vs Spinel)"
for i in 0 1 2 3; do
  cmp "$OUT/mruby_twin/out_${i}.f32" "$OUT/spinel_twin/out_${i}.f32"
  cmp "$OUT/mruby_twin/lowpass_${i}.png" "$OUT/spinel_twin/lowpass_${i}.png"
  echo "frame ${i}: out_${i}.f32 and lowpass_${i}.png identical bytes (mruby vs Spinel)"
  if [ "$i" -eq 0 ]; then
    "$PYTHON" compare.py "$frames" --index "$i" \
      --f32 "$OUT/spinel_twin/out_${i}.f32" \
      --png "$OUT/spinel_twin/lowpass_${i}.png" \
      --reference "$ex1/reference/frame0_lowpass.png"
  else
    "$PYTHON" compare.py "$frames" --index "$i" \
      --f32 "$OUT/spinel_twin/out_${i}.f32" \
      --png "$OUT/spinel_twin/lowpass_${i}.png"
  fi
done

echo "== 4. lowpass_loop (6 frames, last is frame 1, strict AOT in Spinel) =="
(cd "$OUT/mruby_loop" && run_mruby "$ex1/lowpass_loop.rb" "$frames" 6 "$OUT/mruby_loop/last_")
(cd "$OUT/spinel_loop" && run_spinel lowpass_loop "$frames" 6 "$OUT/spinel_loop/last_")
cmp "$OUT/mruby_loop/last_frame.png" "$OUT/spinel_loop/last_frame.png"
cmp "$OUT/mruby_loop/last_out.f32" "$OUT/spinel_loop/last_out.f32"
cmp "$OUT/mruby_loop/lowpass.png" "$OUT/spinel_loop/lowpass.png"
echo "lowpass_loop last_frame.png, last_out.f32, lowpass.png: identical bytes (mruby vs Spinel)"
"$PYTHON" compare.py "$OUT/spinel_loop/last_frame.png" \
  --f32 "$OUT/spinel_loop/last_out.f32" \
  --png "$OUT/spinel_loop/lowpass.png"

echo "ALL CHECKS PASSED"
