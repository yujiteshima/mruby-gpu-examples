#!/bin/sh
# Runs Example 3 on synthetic recordings of a fan and compares it with NumPy and
# with the speed the recordings were made for. From anywhere:
#
#   MRUBY=/path/to/mruby/build/host/bin/mruby PYTHON=/path/to/venv/bin/python example3/check.sh
#
# MRUBY is an mruby built with example3/build_config.rb; the default is `mruby`
# on PATH. PYTHON is a Python that has numpy (example3/requirements.txt); the
# default is `python3`. The recordings go to example3/fixtures and the results
# to example3/out (both ignored by example3/.gitignore).
#
# Every case runs twice, the second time with GPU_CORE_GC_STRESS=1: a garbage
# collection then runs before every GPU buffer is made, which shows a buffer
# that is freed while it is in use. Both runs must give the same bytes.
#
# The last line is "ALL CHECKS PASSED" when every check passes.
set -eu
cd "$(dirname "$0")"
MRUBY=${MRUBY:-mruby}
PYTHON=${PYTHON:-python3}
FIXTURES=fixtures
OUT=out
mkdir -p "$FIXTURES" "$OUT"

echo "== Make the synthetic recordings =="
"$MRUBY" make_fixtures.rb "$FIXTURES"
cksum "$FIXTURES"/*/camera.yuyv "$FIXTURES"/*/lidar.bin

# expect STATUS LOG command...: runs the command, and stops when it ends with
# another exit status.
expect() {
  want=$1
  log=$2
  shift 2
  status=0
  "$@" > "$log" 2>&1 || status=$?
  cat "$log"
  if [ "$status" -ne "$want" ]; then
    echo "exit status $status and not $want: $*"
    exit 1
  fi
}

# run_case NAME RECORDING STATUS [options for both programs]: STATUS is what
# fan_rpm.rb must end with: 0, or 1 when it has to refuse the recording.
run_case() {
  name=$1
  recording=$FIXTURES/$2
  must=$3
  shift 3
  mkdir -p "$OUT/$name"
  # So that nothing is compared with what an earlier run left.
  rm -f "$OUT/$name/result.json" "$OUT/${name}_gc_stress/result.json" "$OUT/${name}_numpy/result.json"

  echo "== Case: $name (exit status $must expected) =="
  expect "$must" "$OUT/$name/fan_rpm.log" \
    "$MRUBY" fan_rpm.rb --recording "$recording" --out "$OUT/$name" --profile "$@"
  "$PYTHON" fan_rpm_numpy.py --recording "$recording" --out "$OUT/${name}_numpy" "$@"
  "$PYTHON" compare.py "$OUT/$name" "$OUT/${name}_numpy" --truth "$recording/truth.json"

  echo "-- $name with GPU_CORE_GC_STRESS=1"
  # env, and not an assignment before expect: some shells keep that one set.
  expect "$must" "$OUT/$name/fan_rpm_gc_stress.log" \
    env GPU_CORE_GC_STRESS=1 "$MRUBY" fan_rpm.rb --recording "$recording" --out "$OUT/${name}_gc_stress" "$@"
  "$PYTHON" compare.py "$OUT/${name}_gc_stress" "$OUT/${name}_numpy" --truth "$recording/truth.json"
  for file in camera_series.csv lidar_series.csv aligned.npy spectrum.npy; do
    cmp "$OUT/$name/$file" "$OUT/${name}_gc_stress/$file"
  done
  echo "the same bytes with and without GPU_CORE_GC_STRESS=1: ok"
}

run_case clean_180rpm clean_180rpm 0
run_case noisy_270rpm noisy_270rpm 0
run_case noisy_270rpm_coarse_grid noisy_270rpm 0 --n 256 --rate 50
run_case fast_1600rpm fast_1600rpm 1
run_case fast_1733rpm fast_1733rpm 1

echo "== Case: a region beside the fan (exit status 1 expected) =="
expect 1 "$OUT/beside.log" "$MRUBY" fan_rpm.rb --recording "$FIXTURES/noisy_270rpm" --roi 0,6,54,64
grep -q 'nothing periodic in the brightness' "$OUT/beside.log"

echo "ALL CHECKS PASSED"
