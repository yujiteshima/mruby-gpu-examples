#!/bin/sh
# Runs Example 2 on synthetic shifted frame pairs and compares with NumPy and
# ground truth. From anywhere:
#
#   MRUBY=/path/to/mruby/build/host/bin/mruby PYTHON=/path/to/venv/bin/python example2/check.sh
#
# MRUBY is an mruby built with example2/build_config.rb; the default is `mruby`
# on PATH. PYTHON is a Python that has numpy (example2/requirements.txt); the
# default is `python3`. Generated frames go to example2/frames and check
# outputs go to example2/check_out (both ignored by example2/.gitignore).
#
# The last line is "ALL CHECKS PASSED" when every check passes.
set -eu
cd "$(dirname "$0")"
MRUBY=${MRUBY:-mruby}
PYTHON=${PYTHON:-python3}
FRAMES=frames
OUT=check_out
mkdir -p "$FRAMES" "$OUT"
rm -f "$OUT"/*

echo "== 1. Generate synthetic shifted frame pairs =="
"$MRUBY" make_frames.rb "$FRAMES"

run_case() {
  name=$1
  ref=$2
  mov=$3
  truth=$4
  truth_tol=$5
  extra=${6:-}
  echo "== Case: $name (truth $truth) =="
  # shellcheck disable=SC2086
  "$MRUBY" poc.rb "$FRAMES/$ref" "$FRAMES/$mov" --corr "$OUT/${name}_corr.npy" $extra | tee "$OUT/${name}.log"
  "$PYTHON" compare.py "$FRAMES/$ref" "$FRAMES/$mov" \
    --log "$OUT/${name}.log" \
    --corr "$OUT/${name}_corr.npy" \
    --truth "$truth" \
    --truth-tol "$truth_tol"
}

run_case zero  ref.npy       shift_zero.npy  "0.0,0.0"   "0.001"
run_case int   ref.npy       shift_int.npy   "12.0,-7.0" "0.01"  "--profile"
run_case sub   ref.npy       shift_sub.npy   "5.3,-2.7"  "0.15"
run_case noisy noisy_ref.npy noisy_sub.npy   "5.3,-2.7"  "0.25"
run_case flat  flat.npy      flat.npy        "0.0,0.0"   "0.001"

echo "ALL CHECKS PASSED"
