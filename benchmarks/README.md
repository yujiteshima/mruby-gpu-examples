# Cross-Runtime GPU Benchmark Suite (`mruby-gpu-examples/benchmarks`)

Self-contained, reproducible benchmark suite comparing four runtimes on the exact same 5 deterministic GPU workloads:

- **mruby** (`mruby-gpu-runtime`, `mruby-gpu-narray`, `mruby-gpu-kernel`, `mruby-gpu-image`)
- **Spinel** (native AOT binary sharing [`bench_runner.rb`](bench_runner.rb) with mruby)
- **Plain C** ([`c/bench_c.c`](c/bench_c.c), calling the gems' `src/core/` APIs directly with no Ruby VM)
- **NumPy / SciPy (CPU)** ([`bench_numpy.py`](bench_numpy.py), baseline + strict float32 accuracy checker)

This suite follows the standalone layout of `nn_demo/` and `.github/workflows/nn_demo.yml` and does not touch root `README.md` or `.github/workflows/ci.yml`.

## Workloads (100% deterministic, no hardware/camera required)

All inputs are generated deterministically with Philox-4x32-10 (`GPU::SFloat.rand_norm` / `gpu_na_rand`) using fixed seeds so mruby, Spinel, and plain C produce bit-identical inputs. `mruby` exports `input_*.npy` so NumPy/SciPy evaluates the exact same arrays and verifies every runtime's outputs before reporting.

| Workload | Description | Quick mode (`--quick`) | Full mode (default) | Tolerance |
|---|---|---|---|---|
| `fuse_gelu_*` | Tanh-approx GELU, fused `GPU.fuse` (1 dispatch) vs unfused `narray` ops (17 dispatches) | `SFloat[256, 256]` | `SFloat[256, 256]` and `SFloat[1024, 1024]` | `atol=1e-4, rtol=1e-4` |
| `fft2_lowpass` | 2-D FFT low-pass filter (`fft2 -> mask * spec -> ifft2.real`, mask precomputed) | `SFloat[256, 256]` | `SFloat[256, 256]` | `atol=1e-4, rtol=1e-4` |
| `matmul_*` | Tiled float32 matmul (`mruby-gpu-narray#46`) | `[256, 256] x [256, 256]` | `[256, 256] x [256, 256]` and batched `[8, 64, 64] x [8, 64, 64]` | `atol=1e-4, rtol=1e-4` |
| `sort_16384` | Stable ascending GPU sort (`mruby-gpu-narray#47`) | `SFloat[16384]` | `SFloat[16384]` | exact (`0.0`) |
| `cumsum_65536` | Inclusive prefix sum (`mruby-gpu-narray#47`) | `SFloat[65536]` | `SFloat[65536]` | `atol=1e-3, rtol=1e-4` |
| `histogram_65536` | 64-bin GPU histogram over `[-4.0, 4.0]` (`mruby-gpu-narray#47`) | `SFloat[65536]` | `SFloat[65536]` | counts exact (`0`), edges `1e-5` |
| `gaussian_*` | 2-D separable `gaussian_filter` (`sigma: 2.0, mode: :reflect`) via `mruby-gpu-image` | `SFloat[256, 256]` | `SFloat[512, 512]` | `atol=1e-4, rtol=1e-4` |

## Quick Start

```sh
# Full mode (recommended for real GPUs: Apple Silicon, Raspberry Pi 5, Jetson, AMD)
benchmarks/run.sh --gc-stress --host-label "my-device" \
  --json benchmarks/.build/results/my-device.json

# Quick mode (smaller sizes, fewer iterations; used by CI on Mesa lavapipe)
benchmarks/run.sh --quick --gc-stress
```

All builds and temporary files live inside `benchmarks/.build/` (gitignored). `run.sh` automatically:
1. Clones `main` of all 4 GPU gems into `benchmarks/.build/gems/` (unless `MRUBY_GPU_GEMS` is set).
2. Builds `mruby` (`MRUBY_VERSION`, default `4.0.0`) into `benchmarks/.build/mruby-build-<version>/`.
3. Builds the standalone plain C binary via `benchmarks/c/Makefile`.
4. Stages and compiles `benchmarks/spinel/` via `spin build` whenever `spin` is on `PATH` (pass `--skip-spinel` to disable).
5. Runs all available runtimes, optionally runs a `GPU_CORE_GC_STRESS=1` accuracy pass on mruby, measures startup latency (process launch -> `GPU.info` / `import numpy, scipy` -> exit) and binary sizes, verifies every output against NumPy/SciPy, writes the JSON snapshot, and renders the Markdown report via `render_report.py`.

### Environment Overrides

- `MRUBY_GPU_GEMS`: path to a directory containing local checkouts named `mruby-gpu-runtime`, `mruby-gpu-narray`, `mruby-gpu-kernel`, `mruby-gpu-image`.
- `MRUBY`: path to a prebuilt `mruby` binary.
- `MRUBY_VERSION`: mruby release tag to clone (default `4.0.0`).
- `PYTHON`: Python interpreter with `numpy` and `scipy` installed (`benchmarks/requirements.txt`). Falls back to `~/.local/bin/uv run --with numpy --with scipy python3` if present.
- `XDG_CACHE_HOME`: Spinel cache directory (defaults to `benchmarks/.build/spin-cache`).

### Comparing Devices

```sh
python3 benchmarks/compare_results.py \
  benchmarks/results/apple-m6-moltenvk.json \
  path/to/another-device.json
```

Use `--runtime {mruby,spinel,c,numpy}` and `--metric {wall,gpu}` to slice the comparison table.

## JSON Schema (`mruby-gpu-benchmarks/1`)

```json
{
  "schema": "mruby-gpu-benchmarks/1",
  "timestamp_utc": "ISO-8601 UTC string",
  "mode": "full | quick",
  "n": 30,
  "warmup": 5,
  "environment": { "os": "Darwin", "release": "...", "arch": "arm64", "host_label": "..." },
  "gpu": {
    "device": "Apple M6",
    "backend": "Vulkan",
    "api_version": "1.1.357",
    "device_type": "integrated",
    "max_workgroups": 1073741824,
    "max_storage_buffer_size": 4294967295,
    "max_storage_buffers": 31,
    "timestamp_query": true,
    "subgroups": true,
    "memory_budget": true
  },
  "bandwidth": { "bytes": 4194304, "transferred_bytes": 8388608, "iterations": 10, "time_us": 43.2, "bandwidth_gb_s": 194.05, "clock": "gpu" },
  "versions": { "mruby": "4.0.0", "runtime": "79af89d", "narray": "4bef030", "kernel": "f22ac69", "image": "a021f35", "spinel": null },
  "runtimes": {
    "mruby": { "binary_size_bytes": 2581128, "startup_ms": { "samples": 5, "min_ms": 23.64, "median_ms": 25.85, "p95_ms": 27.41, "times_ms": [] } }
  },
  "workloads": {
    "gaussian_512": {
      "mruby": { "wall": { "samples": 30, "min_us": 0, "median_us": 0, "p95_us": 0, "mean_us": 0, "max_us": 0, "times_us": [] }, "gpu": { "...": "..." }, "dispatches": 2, "waits": 1, "labels": [], "clock": "gpu", "accuracy": { "ok": true, "max_abs": 0, "max_rel": 0, "rms": 0, "atol": 1e-4, "rtol": 1e-4 } }
    }
  }
}
```

## Measured Results

Only real measured numbers from actual hardware or CI runs are recorded here.

### Apple Silicon — Apple M6 / MoltenVK (full mode)

Source snapshot: [`results/apple-m6-moltenvk.json`](results/apple-m6-moltenvk.json)

- **Host**: `Darwin arm64` | **GPU**: `Apple M6` (`Vulkan 1.1.357`, `integrated`, `max_storage_buffers=31`, `timestamp_query=true`)
- **Device Copy Bandwidth**: `194.05 GB/s` (4 MiB x 10, clock=`gpu`)
- **Versions**: `mruby=4.0.0`, `runtime=79af89d`, `narray=4bef030`, `kernel=f22ac69`, `image=a021f35` (`spin` not installed locally on this Mac; Spinel AOT is built and measured in CI)
- **Iterations**: `n=30`, `warmup=5` (`GPU_CORE_GC_STRESS=1` accuracy pass also passed)

#### Binary Sizes & Process Startup (`launch -> GPU.info / import -> exit`)

| Runtime | Binary Size | Startup Median (ms) | Startup Min (ms) | Startup P95 (ms) |
|---|---:|---:|---:|---:|
| `c` | 717.1 KiB | 24.69 | 21.41 | 26.04 |
| `mruby` | 2.46 MiB | 25.85 | 23.64 | 27.41 |
| `numpy` | n/a | 62.13 | 51.26 | 68.23 |

#### Workload Timings (median wall µs / GPU µs / speedup vs NumPy)

| Workload | Dispatches | mruby wall med (µs) | mruby GPU med (µs) | mruby vs NumPy | c wall med (µs) | c GPU med (µs) | c vs NumPy | NumPy CPU med (µs) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `fuse_gelu_256_fused` | 1 | 393.8 | 11.8 | 0.26x | 381.4 | 11.6 | 0.27x | 102.6 |
| `fuse_gelu_256_unfused` | 17 | 769.2 | 116.5 | 0.13x | 577.5 | 116.8 | 0.18x | 102.6 |
| `fuse_gelu_1024_fused` | 1 | 312.8 | 77.6 | 6.79x | 439.7 | 77.4 | 4.83x | 2125.0 |
| `fuse_gelu_1024_unfused` | 17 | 3008.0 | 1000.3 | 0.71x | 1316.2 | 931.9 | 1.61x | 2125.0 |
| `fft2_lowpass` | 20 | 671.1 | 178.4 | 1.17x | 567.9 | 179.0 | 1.39x | 788.5 |
| `matmul_256` | 1 | 419.5 | 155.8 | 0.07x | 329.0 | 155.9 | 0.09x | 28.6 |
| `matmul_batched_8x64` | 1 | 241.1 | 28.0 | 0.03x | 206.2 | 28.0 | 0.04x | 7.9 |
| `sort_16384` | 22 | 683.5 | 191.7 | 1.13x | 525.0 | 190.7 | 1.47x | 772.6 |
| `cumsum_65536` | 3 | 255.5 | 44.8 | 0.20x | 235.9 | 44.9 | 0.22x | 50.9 |
| `histogram_65536` | 1 | 260.2 | 15.3 | 1.34x | 171.7 | 15.3 | 2.03x | 348.0 |
| `gaussian_512` | 2 | 437.6 | 113.3 | 6.99x | 277.4 | 112.9 | 11.02x | 3056.8 |

#### Accuracy vs NumPy / SciPy float32 (`max_abs`)

| Workload | mruby max_abs | c max_abs |
|---|---:|---:|
| `fuse_gelu_256_fused` | 4.77e-07 (OK) | 4.77e-07 (OK) |
| `fuse_gelu_256_unfused` | 4.77e-07 (OK) | 4.77e-07 (OK) |
| `fuse_gelu_1024_fused` | 9.54e-07 (OK) | 9.54e-07 (OK) |
| `fuse_gelu_1024_unfused` | 4.77e-07 (OK) | 4.77e-07 (OK) |
| `fft2_lowpass` | 1.79e-07 (OK) | 1.79e-07 (OK) |
| `matmul_256` | 0.00e+00 (OK) | 0.00e+00 (OK) |
| `matmul_batched_8x64` | 0.00e+00 (OK) | 0.00e+00 (OK) |
| `sort_16384` | 0.00e+00 (OK) | 0.00e+00 (OK) |
| `cumsum_65536` | 3.51e-04 (OK) | 3.51e-04 (OK) |
| `histogram_65536` | 0.00e+00 (OK) | 0.00e+00 (OK) |
| `gaussian_512` | 1.79e-07 (OK) | 1.79e-07 (OK) |

### CI — Mesa lavapipe (`ubuntu-24.04` x86_64 & `ubuntu-24.04-arm` arm64, quick mode, with Spinel)

Measured in `.github/workflows/benchmarks.yml` run `51355037355` (all 4 runtimes verified against NumPy/SciPy, plus `GPU_CORE_GC_STRESS=1` accuracy pass). Source snapshots: [`results/lavapipe-x86_64-mruby4.0.0.json`](results/lavapipe-x86_64-mruby4.0.0.json) and [`results/lavapipe-arm64-mruby4.0.0.json`](results/lavapipe-arm64-mruby4.0.0.json).

#### x86_64 — `llvmpipe (LLVM 20.1.2, 256 bits)` (`Vulkan 1.4.318`, `quick` mode, `n=10`, `warmup=2`)

- **Device Copy Bandwidth**: `28.15 GB/s` (1 MiB x 3, clock=`gpu`)
- **Spinel**: `spinel 2026.11.29+5712 (4aba5e87db) [gcc 13.3.0 (cc)]`
- **Binary Sizes & Startup**: `c` 726.4 KiB (27.08 ms), `spinel` 2.86 MiB (35.82 ms), `mruby` 10.57 MiB (28.90 ms), `numpy` (86.14 ms)

| Workload | Dispatches | mruby wall (µs) | mruby GPU (µs) | spinel wall (µs) | spinel GPU (µs) | c wall (µs) | c GPU (µs) | NumPy CPU (µs) | max_abs (all 3) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `fuse_gelu_256_fused` | 1 | 366.9 | 228.5 | 270.3 | 143.4 | 260.5 | 139.4 | 128.3 | 9.54e-07 (OK) |
| `fuse_gelu_256_unfused` | 17 | 4303.3 | 3881.8 | 4030.0 | 3619.1 | 2942.0 | 2638.6 | 128.3 | 4.77e-07 (OK) |
| `fft2_lowpass` | 20 | 4337.9 | 3969.8 | 4251.7 | 3863.2 | 3692.9 | 3381.0 | 2990.7 | 1.79e-07 (OK) |
| `matmul_256` | 1 | 15086.2 | 14932.6 | 15079.1 | 14929.0 | 15210.3 | 15077.1 | 190.0 | 1.91e-05 (OK) |
| `sort_16384` | 22 | 6175.1 | 5816.5 | 5656.3 | 5310.5 | 6136.8 | 5779.5 | 1002.8 | 0.00e+00 (OK) |
| `cumsum_65536` | 3 | 2182.4 | 2040.6 | 2126.7 | 2001.1 | 2144.2 | 2008.6 | 219.2 | 3.66e-04 (OK) |
| `histogram_65536` | 1 | 685.2 | 552.9 | 681.9 | 548.2 | 1004.9 | 867.8 | 501.6 | 0.00e+00 (OK) |
| `gaussian_256` | 2 | 432.9 | 314.4 | 476.0 | 349.2 | 458.0 | 338.8 | 948.7 | 1.19e-07 (OK) |

#### arm64 — `llvmpipe (LLVM 20.1.2, 128 bits)` (`Vulkan 1.4.318`, `quick` mode, `n=10`, `warmup=2`)

- **Device Copy Bandwidth**: `21.07 GB/s` (1 MiB x 3, clock=`gpu`)
- **Spinel**: `spinel 2026.11.29+5712 (4aba5e87db) [gcc 13.3.0 (cc)]`
- **Binary Sizes & Startup**: `c` 759.1 KiB (26.50 ms), `spinel` 2.77 MiB (26.89 ms), `mruby` 10.56 MiB (28.85 ms), `numpy` (95.77 ms)

| Workload | Dispatches | mruby wall (µs) | mruby GPU (µs) | spinel wall (µs) | spinel GPU (µs) | c wall (µs) | c GPU (µs) | NumPy CPU (µs) | max_abs (all 3) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `fuse_gelu_256_fused` | 1 | 562.5 | 405.9 | 484.0 | 346.3 | 465.8 | 340.2 | 299.5 | 9.54e-07 (OK) |
| `fuse_gelu_256_unfused` | 17 | 4865.4 | 4363.5 | 4808.2 | 4294.8 | 3638.5 | 3259.1 | 299.5 | 4.77e-07 (OK) |
| `fft2_lowpass` | 20 | 5943.9 | 5485.5 | 6107.2 | 5665.2 | 5535.5 | 5143.9 | 2755.2 | 2.38e-07 (OK) |
| `matmul_256` | 1 | 10428.4 | 10228.9 | 10342.8 | 10124.3 | 10252.6 | 10102.9 | 275.4 | 1.91e-05 (OK) |
| `sort_16384` | 22 | 6811.7 | 6388.3 | 6967.8 | 6566.3 | 6816.3 | 6445.0 | 728.0 | 0.00e+00 (OK) |
| `cumsum_65536` | 3 | 1587.0 | 1443.4 | 1529.8 | 1385.4 | 1480.3 | 1371.0 | 140.3 | 3.66e-04 (OK) |
| `histogram_65536` | 1 | 788.4 | 657.0 | 778.6 | 652.6 | 1346.6 | 1232.3 | 562.7 | 0.00e+00 (OK) |
| `gaussian_256` | 2 | 520.9 | 389.2 | 495.5 | 377.8 | 770.8 | 646.1 | 1012.7 | 1.19e-07 (OK) |

Note: the unstripped `mruby` Linux binary is ~10.6 MiB (default debug symbols from `rake`), whereas `spinel` is 2.77–2.86 MiB and plain C is 726–759 KiB.

### Other Devices (Not Yet Measured)

- **Raspberry Pi 5 (V3D)**: not yet measured — run `benchmarks/run.sh --host-label rpi5-v3d --json rpi5.json` on device and pass the JSON to `benchmarks/compare_results.py`.
- **Jetson AGX Orin**: not yet measured — run `benchmarks/run.sh --host-label jetson-orin --json jetson.json` on device and pass the JSON to `benchmarks/compare_results.py`.
- **AMD mini PC**: not yet measured — run `benchmarks/run.sh --host-label amd-minipc --json amd.json` on device and pass the JSON to `benchmarks/compare_results.py`.
