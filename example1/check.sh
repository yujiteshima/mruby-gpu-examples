#!/bin/sh
# Runs Example 1 without a camera, and checks it against NumPy and against
# the stored reference. From anywhere:
#
#   MRUBY=/path/to/mruby/build/host/bin/mruby PYTHON=/path/to/venv/bin/python example1/check.sh
#
# MRUBY is an mruby built with ../build_config.rb; the default is `mruby` on
# PATH. PYTHON is a Python that has the packages of requirements.txt; the
# default is `python3`. The files it makes go to example1/check_out, which git
# ignores.
#
# The last line is "ALL CHECKS PASSED" when every check passed, and the exit
# status says the same.
set -eu
cd "$(dirname "$0")"
MRUBY=${MRUBY:-mruby}
PYTHON=${PYTHON:-python3}
OUT=check_out
mkdir -p "$OUT"
rm -f "$OUT"/* lowpass.png

echo "== 1. lowpass.rb is the code of the grant application =="
cat > "$OUT/grant.rb" <<'EOF'
cam = GPU::Camera.open("/dev/video0", 640, 480)
img = GPU::SFloat.cast(cam.read_gray)[112...368, 192...448]    # the central 256 x 256 (FFT lengths are powers of two)
f   = GPU.fftfreq(256)
low = GPU.fuse { |x, y| where(x * x + y * y < 0.01, 1.0, 0.0) } # one kernel
out = (img.fft2 * low.(f.reshape(1, 256), f.reshape(256, 1))).ifft2.real   # drop the high frequencies and go back
out.colormap.write_png("lowpass.png")
EOF
# The programs without their leading comments and blank lines.
grep -v -e '^#' -e '^$' lowpass.rb > "$OUT/lowpass.rb.code"
grep -v -e '^#' -e '^$' lowpass_file.rb > "$OUT/lowpass_file.rb.code"
diff "$OUT/grant.rb" "$OUT/lowpass.rb.code"
echo "lowpass.rb: the six lines, unchanged"

echo "== 2. lowpass_file.rb differs from it in the first line only =="
tail -n +2 "$OUT/grant.rb" > "$OUT/grant.tail"
tail -n +2 "$OUT/lowpass_file.rb.code" | diff "$OUT/grant.tail" -
head -n 1 "$OUT/lowpass_file.rb.code"

echo "== 3. The frames =="
"$MRUBY" make_frames.rb 4

echo "== 4. lowpass_file.rb, on frame 0 =="
"$MRUBY" lowpass_file.rb
"$PYTHON" compare.py frames_640x480.yuyv --index 0 --png lowpass.png --reference reference/frame0_lowpass.png
cp lowpass.png "$OUT/frame0_lowpass.png"

echo "== 5. lowpass_loop.rb, 6 frames; the last one is frame 1 of the file =="
"$MRUBY" lowpass_loop.rb frames_640x480.yuyv 6 "$OUT/last_"
# The frame is read back from the PNG that the loop wrote, as it is for a
# frame from a camera.
"$PYTHON" compare.py "$OUT/last_frame.png" --f32 "$OUT/last_out.f32" --png lowpass.png
# That PNG must be the luma of frame 1.
"$PYTHON" -c '
import sys
import numpy as np
from lowpass_numpy import read_gray
same = np.array_equal(read_gray(sys.argv[1]), read_gray("frames_640x480.yuyv", 1))
print(sys.argv[1], "is the luma of frame 1:", "ok" if same else "FAILED")
sys.exit(0 if same else 1)' "$OUT/last_frame.png"

echo "ALL CHECKS PASSED"
