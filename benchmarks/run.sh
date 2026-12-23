#!/usr/bin/env bash
# Unified orchestrator for the mruby-gpu-examples cross-runtime benchmark suite.
#
# Builds mruby, plain C, and (when `spin` is on PATH) Spinel into an isolated
# directory benchmarks/.build/, runs all 5 workloads, verifies every runtime's
# outputs against NumPy/SciPy float32 references, measures process startup times
# and binary sizes, writes a schema v1 JSON snapshot, and prints a Markdown report.
#
# Usage:
#   benchmarks/run.sh [--quick] [--n N] [--warmup W] [--json PATH] [--md PATH]
#                     [--host-label LABEL] [--skip-spinel] [--gc-stress]
#
# Environment overrides:
#   MRUBY_GPU_GEMS   Directory holding local checkouts of the 4 GPU gems
#   MRUBY            Prebuilt mruby binary (skips cloning/building mruby)
#   MRUBY_VERSION    mruby tag to clone when building (default: 4.0.0)
#   PYTHON           Python interpreter with numpy & scipy (default: auto-detect)
#   XDG_CACHE_HOME   Override Spinel cache dir (default: benchmarks/.build/spin-cache)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$SCRIPT_DIR/.build"
GEMS_DIR="${MRUBY_GPU_GEMS:-$BUILD_DIR/gems}"
OUT_DIR="$BUILD_DIR/out"
LOG_DIR="$BUILD_DIR/logs"
MRUBY_VERSION="${MRUBY_VERSION:-4.0.0}"

MODE="full"
QUICK=0
N_ITERS=""
WARMUP=""
JSON_OUT="$BUILD_DIR/results/latest.json"
MD_OUT="$BUILD_DIR/results/latest.md"
HOST_LABEL=""
SKIP_SPINEL=0
RUN_GC_STRESS=0

while [ $# -gt 0 ]; do
  case "$1" in
    --quick)
      MODE="quick"
      QUICK=1
      shift
      ;;
    --n)
      N_ITERS="$2"
      shift 2
      ;;
    --warmup)
      WARMUP="$2"
      shift 2
      ;;
    --json)
      JSON_OUT="$2"
      shift 2
      ;;
    --md)
      MD_OUT="$2"
      shift 2
      ;;
    --host-label)
      HOST_LABEL="$2"
      shift 2
      ;;
    --skip-spinel)
      SKIP_SPINEL=1
      shift
      ;;
    --gc-stress)
      RUN_GC_STRESS=1
      shift
      ;;
    *)
      echo "unknown option: $1" >&2
      exit 2
      ;;
  esac
done

if [ -z "$N_ITERS" ]; then
  if [ "$QUICK" -eq 1 ]; then N_ITERS=10; else N_ITERS=30; fi
fi
if [ -z "$WARMUP" ]; then
  if [ "$QUICK" -eq 1 ]; then WARMUP=2; else WARMUP=5; fi
fi

mkdir -p "$BUILD_DIR" "$OUT_DIR" "$LOG_DIR" "$(dirname "$JSON_OUT")" "$(dirname "$MD_OUT")"
rm -f "$OUT_DIR"/* "$LOG_DIR"/*

# Pick Python with numpy + scipy
if [ -n "${PYTHON:-}" ]; then
  PY_CMD=("$PYTHON")
elif python3 -c "import numpy, scipy" >/dev/null 2>&1; then
  PY_CMD=("python3")
elif [ -x "$HOME/.local/bin/uv" ]; then
  PY_CMD=("$HOME/.local/bin/uv" run --with numpy --with scipy python3)
else
  echo "ERROR: python3 lacks numpy/scipy and ~/.local/bin/uv is not available" >&2
  exit 1
fi

# Fetch latest origin/main of the 4 gems into isolated BUILD_DIR if MRUBY_GPU_GEMS is unset
if [ -z "${MRUBY_GPU_GEMS:-}" ]; then
  mkdir -p "$GEMS_DIR"
  for gem in mruby-gpu-runtime mruby-gpu-narray mruby-gpu-kernel mruby-gpu-image; do
    if [ ! -d "$GEMS_DIR/$gem/.git" ]; then
      echo "== Cloning $gem (main) =="
      git clone --quiet --depth 1 --branch main "https://github.com/yujiteshima/$gem.git" "$GEMS_DIR/$gem"
    fi
  done
fi

# Record exact gem commits
ver_of() {
  local d="$1"
  if [ -d "$d/.git" ]; then
    git -C "$d" rev-parse --short HEAD
  else
    echo "local"
  fi
}
RT_SHA="$(ver_of "$GEMS_DIR/mruby-gpu-runtime")"
NA_SHA="$(ver_of "$GEMS_DIR/mruby-gpu-narray")"
KN_SHA="$(ver_of "$GEMS_DIR/mruby-gpu-kernel")"
IMG_SHA="$(ver_of "$GEMS_DIR/mruby-gpu-image")"
echo "Gems: runtime=$RT_SHA narray=$NA_SHA kernel=$KN_SHA image=$IMG_SHA"

# 1. Build mruby (unless MRUBY is supplied)
if [ -n "${MRUBY:-}" ]; then
  MRUBY_BIN="$MRUBY"
else
  MRUBY_SRC="$BUILD_DIR/mruby-$MRUBY_VERSION"
  MRUBY_OUT="$BUILD_DIR/mruby-build-$MRUBY_VERSION"
  if [ ! -d "$MRUBY_SRC/.git" ]; then
    echo "== Cloning mruby $MRUBY_VERSION =="
    git clone --quiet --depth 1 --branch "$MRUBY_VERSION" https://github.com/mruby/mruby.git "$MRUBY_SRC"
  fi
  MRUBY_BIN="$MRUBY_OUT/bin/mruby"
  echo "== Building mruby $MRUBY_VERSION (isolated build dir) =="
  JOBS="$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc 2>/dev/null || echo 4)"
  (
    cd "$MRUBY_SRC"
    MRUBY_GPU_GEMS="$GEMS_DIR" \
    MRUBY_BUILD_DIR="$MRUBY_OUT" \
    MRUBY_CONFIG="$SCRIPT_DIR/build_config.rb" \
      rake -j"$JOBS"
  )
  if [ ! -x "$MRUBY_BIN" ] && [ -x "$MRUBY_OUT/host/bin/mruby" ]; then
    MRUBY_BIN="$MRUBY_OUT/host/bin/mruby"
  fi
fi

# 2. Build plain C binary (use relative paths so spaces in ancestor dirs do not break make)
C_BUILD_DIR="$BUILD_DIR/c"
C_BIN="$C_BUILD_DIR/bench_c"
MAKE_GEMS_DIR="../.build/gems"
if [ -n "${MRUBY_GPU_GEMS:-}" ]; then
  MAKE_GEMS_DIR="$MRUBY_GPU_GEMS"
fi
echo "== Building plain C runner =="
make -C "$SCRIPT_DIR/c" GEMS_DIR="$MAKE_GEMS_DIR" BUILD_DIR="../.build/c"

# 3. Build Spinel binary if `spin` is installed
SPINEL_BIN=""
SPINEL_VER=""
if [ "$SKIP_SPINEL" -eq 0 ] && command -v spin >/dev/null 2>&1; then
  SPINEL_STAGE="$BUILD_DIR/spinel-app"
  rm -rf "$SPINEL_STAGE"
  mkdir -p "$SPINEL_STAGE/src" "$SPINEL_STAGE/bin"
  cp "$SCRIPT_DIR/spinel/src/main.rb" "$SPINEL_STAGE/src/main.rb"
  cp "$SCRIPT_DIR/spinel/bin/bench_spinel.rb" "$SPINEL_STAGE/bin/bench_spinel.rb"
  cp "$SCRIPT_DIR/bench_runner.rb" "$BUILD_DIR/bench_runner.rb"
  cat > "$SPINEL_STAGE/spin.toml" <<EOF
[package]
name = "bench_spinel"
version = "0.1.0"

[dependencies]
gpu_runtime = { path = "$GEMS_DIR/mruby-gpu-runtime" }
gpu_narray  = { path = "$GEMS_DIR/mruby-gpu-narray" }
gpu_kernel  = { path = "$GEMS_DIR/mruby-gpu-kernel" }
gpu_image   = { path = "$GEMS_DIR/mruby-gpu-image" }
EOF
  export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$BUILD_DIR/spin-cache}"
  mkdir -p "$XDG_CACHE_HOME"
  echo "== Building Spinel runner =="
  (
    cd "$SPINEL_STAGE"
    spin build
  )
  SPINEL_BIN="$SPINEL_STAGE/build/bin/bench_spinel"
  if [ ! -x "$SPINEL_BIN" ]; then
    echo "ERROR: expected Spinel binary at $SPINEL_BIN" >&2
    exit 1
  fi
  SPINEL_VER="$(spinel --version 2>/dev/null | head -n 1 || echo "installed")"
else
  echo "== Skipping Spinel runner (spin not on PATH or --skip-spinel) =="
fi

# 4. Run mruby benchmark + export inputs & outputs
echo "== Running mruby ($MODE, n=$N_ITERS, warmup=$WARMUP) =="
MRUBY_FLAGS=(--mode "$MODE" --out "$OUT_DIR" --prefix mruby --save-inputs --n "$N_ITERS" --warmup "$WARMUP")
"$MRUBY_BIN" "$SCRIPT_DIR/bench_mruby.rb" "${MRUBY_FLAGS[@]}" | tee "$LOG_DIR/mruby.log"

# 5. Run plain C benchmark + export outputs
echo "== Running plain C ($MODE, n=$N_ITERS, warmup=$WARMUP) =="
"$C_BIN" --mode "$MODE" --out "$OUT_DIR" --prefix c --n "$N_ITERS" --warmup "$WARMUP" | tee "$LOG_DIR/c.log"

RUNTIMES="mruby,c"
RUNNER_ARGS=(--runner-log "mruby=$LOG_DIR/mruby.log" --runner-log "c=$LOG_DIR/c.log")

# 6. Run Spinel benchmark + export outputs (when built)
if [ -n "$SPINEL_BIN" ]; then
  echo "== Running Spinel ($MODE, n=$N_ITERS, warmup=$WARMUP) =="
  SPIN_RUN_DIR="$BUILD_DIR/spinel-run"
  rm -rf "$SPIN_RUN_DIR"
  mkdir -p "$SPIN_RUN_DIR"
  cat > "$SPIN_RUN_DIR/bench.cfg" <<EOF
mode=$MODE
quick=$QUICK
out_dir=$OUT_DIR
prefix=spinel
save_inputs=0
bandwidth=1
n=$N_ITERS
warmup=$WARMUP
EOF
  (
    cd "$SPIN_RUN_DIR"
    "$SPINEL_BIN"
  ) | tee "$LOG_DIR/spinel.log"
  RUNTIMES="$RUNTIMES,spinel"
  RUNNER_ARGS+=(--runner-log "spinel=$LOG_DIR/spinel.log")
fi

# 7. Optional GPU_CORE_GC_STRESS=1 accuracy pass on mruby
if [ "$RUN_GC_STRESS" -eq 1 ]; then
  echo "== Running mruby GPU_CORE_GC_STRESS=1 accuracy pass =="
  GC_OUT_DIR="$BUILD_DIR/gc_out"
  rm -rf "$GC_OUT_DIR"
  mkdir -p "$GC_OUT_DIR"
  GC_MRUBY_FLAGS=(--mode accuracy --out "$GC_OUT_DIR" --prefix mruby --save-inputs --no-bandwidth)
  if [ "$QUICK" -eq 1 ]; then GC_MRUBY_FLAGS+=(--quick); fi
  GPU_CORE_GC_STRESS=1 "$MRUBY_BIN" "$SCRIPT_DIR/bench_mruby.rb" "${GC_MRUBY_FLAGS[@]}" \
    | tee "$LOG_DIR/mruby_gc_stress.log"
  GC_ARGS=(--runtimes mruby)
  if [ "$QUICK" -eq 1 ]; then GC_ARGS+=(--quick); fi
  "${PY_CMD[@]}" "$SCRIPT_DIR/bench_numpy.py" "$GC_OUT_DIR" "${GC_ARGS[@]}"
fi

# 8. Measure process startup times (launch -> GPU.info / numpy+scipy import -> exit) & binary sizes
echo "== Measuring startup times & binary sizes =="
META_JSON="$LOG_DIR/meta.json"
STARTUP_DIR="$BUILD_DIR/startup"
rm -rf "$STARTUP_DIR"
mkdir -p "$STARTUP_DIR"
cat > "$STARTUP_DIR/bench.cfg" <<EOF
mode=startup
bandwidth=0
EOF

"${PY_CMD[@]}" - "$META_JSON" "$MRUBY_BIN" "$SCRIPT_DIR/bench_mruby.rb" "$C_BIN" "$SPINEL_BIN" "$STARTUP_DIR" "$HOST_LABEL" "$MRUBY_VERSION" "$RT_SHA" "$NA_SHA" "$KN_SHA" "$IMG_SHA" "$SPINEL_VER" <<'PYEOF'
import json, os, statistics, subprocess, sys, time

(
    meta_path, mruby_bin, mruby_script, c_bin, spinel_bin,
    startup_dir, host_label, mruby_ver, rt_sha, na_sha, kn_sha, img_sha, spinel_ver
) = sys.argv[1:]

def measure_startup(cmd, cwd=None, warmup=1, runs=5):
    for _ in range(warmup):
        subprocess.run(cmd, cwd=cwd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
    times = []
    for _ in range(runs):
        t0 = time.perf_counter()
        subprocess.run(cmd, cwd=cwd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
        t1 = time.perf_counter()
        times.append((t1 - t0) * 1000.0)
    s = sorted(times)
    k = (len(s) - 1) * 0.95
    lo = int(k)
    hi = min(lo + 1, len(s) - 1)
    p95 = s[lo] + (k - lo) * (s[hi] - s[lo])
    return {
        "samples": len(times),
        "min_ms": min(times),
        "median_ms": statistics.median(times),
        "p95_ms": p95,
        "times_ms": times,
    }

runtimes = {
    "c": {
        "binary_size_bytes": os.path.getsize(c_bin),
        "startup_ms": measure_startup([c_bin, "--mode", "startup", "--no-bandwidth"]),
    },
    "mruby": {
        "binary_size_bytes": os.path.getsize(mruby_bin),
        "startup_ms": measure_startup([mruby_bin, mruby_script, "--mode", "startup", "--no-bandwidth"]),
    },
    "numpy": {
        "binary_size_bytes": None,
        "startup_ms": measure_startup([sys.executable, "-c", "import numpy, scipy"]),
    },
}

if spinel_bin:
    runtimes["spinel"] = {
        "binary_size_bytes": os.path.getsize(spinel_bin),
        "startup_ms": measure_startup([spinel_bin], cwd=startup_dir),
    }

doc = {
    "host_label": host_label or None,
    "versions": {
        "mruby": mruby_ver,
        "runtime": rt_sha,
        "narray": na_sha,
        "kernel": kn_sha,
        "image": img_sha,
        "spinel": spinel_ver or None,
    },
    "runtimes": runtimes,
}
with open(meta_path, "w", encoding="utf-8") as f:
    json.dump(doc, f, indent=2)
    f.write("\n")
PYEOF

# 9. Verify accuracy for ALL runtimes & benchmark NumPy/SciPy CPU
NP_JSON="$LOG_DIR/numpy.json"
NP_ARGS=(--runtimes "$RUNTIMES" --bench --n "$N_ITERS" --warmup "$WARMUP" --json-out "$NP_JSON")
if [ "$QUICK" -eq 1 ]; then NP_ARGS+=(--quick); fi
"${PY_CMD[@]}" "$SCRIPT_DIR/bench_numpy.py" "$OUT_DIR" "${NP_ARGS[@]}"

# 10. Combine into schema JSON & render Markdown report
echo ""
python3 "$SCRIPT_DIR/render_report.py" \
  --mode "$MODE" \
  --n "$N_ITERS" \
  --warmup "$WARMUP" \
  "${RUNNER_ARGS[@]}" \
  --numpy-json "$NP_JSON" \
  --meta-json "$META_JSON" \
  --json-out "$JSON_OUT" \
  --md-out "$MD_OUT"

echo "JSON snapshot: $JSON_OUT"
echo "Markdown report: $MD_OUT"
echo "ALL BENCHMARKS PASSED"
