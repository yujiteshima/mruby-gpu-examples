#!/bin/sh
# Runs the fused NN primitives + tiny inference demo, verifies exact GPU
# dispatch counts, benchmarks GPU and NumPy CPU, and checks every output
# tensor against an independent NumPy float32 reference.
#
#   MRUBY=/path/to/mruby/build/host/bin/mruby PYTHON=/path/to/venv/bin/python nn_demo/check.sh
#
# MRUBY is an mruby built with nn_demo/build_config.rb; default is `mruby` on
# PATH. PYTHON is a Python with numpy (nn_demo/requirements.txt); default is
# `python3`. Outputs go to nn_demo/check_out (ignored by nn_demo/.gitignore).
#
# The last line is "ALL CHECKS PASSED" when every check passes.
set -eu
cd "$(dirname "$0")"
MRUBY=${MRUBY:-mruby}
PYTHON=${PYTHON:-python3}
OUT=check_out
mkdir -p "$OUT"
rm -f "$OUT"/*

echo "== 1. Run GPU NN demo (dispatch verification + export + benchmark) =="
"$MRUBY" demo.rb --out "$OUT" --bench

echo ""
echo "== 2. Compare GPU outputs against NumPy float32 & benchmark CPU =="
"$PYTHON" compare.py "$OUT" --bench

echo "ALL CHECKS PASSED"
