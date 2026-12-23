#!/usr/bin/env python3
"""NumPy/SciPy CPU baseline and strict float32 accuracy checker.

Loads the deterministic input_*.npy files exported by mruby, computes independent
float32 NumPy/SciPy references for all 5 workloads, verifies every runtime's
saved outputs (<runtime>_<case>.npy), optionally benchmarks NumPy/SciPy CPU,
and writes a structured JSON fragment for render_report.py.
"""

import argparse
import json
import os
import sys
import time
import numpy as np
from scipy.ndimage import gaussian_filter

GELU_SQRT_2_OVER_PI = np.float32(0.7978845608)
GELU_COEFF = np.float32(0.044715)


def gelu_ref(x: np.ndarray) -> np.ndarray:
    x = np.asarray(x, dtype=np.float32)
    inner = (x + GELU_COEFF * (x * x * x)) * GELU_SQRT_2_OVER_PI
    inner = np.clip(inner, np.float32(-20.0), np.float32(20.0))
    return (np.float32(0.5) * x * (np.float32(1.0) + np.tanh(inner))).astype(np.float32)


def lowpass_mask_ref(n: int = 256) -> np.ndarray:
    f = np.fft.fftfreq(n).astype(np.float32)
    fx = f[None, :]
    fy = f[:, None]
    return np.where((fx * fx + fy * fy) < np.float32(0.01), np.float32(1.0), np.float32(0.0)).astype(
        np.float32
    )


def summarize_samples(times_us):
    arr = np.asarray(times_us, dtype=np.float64)
    return {
        "samples": int(arr.size),
        "min_us": float(np.min(arr)),
        "median_us": float(np.median(arr)),
        "p95_us": float(np.percentile(arr, 95)),
        "mean_us": float(np.mean(arr)),
        "max_us": float(np.max(arr)),
        "times_us": [float(v) for v in arr],
    }


def bench_cpu(fn, n: int, warmup: int):
    for _ in range(warmup):
        fn()
    times_us = []
    for _ in range(n):
        t0 = time.perf_counter()
        fn()
        t1 = time.perf_counter()
        times_us.append((t1 - t0) * 1e6)
    return summarize_samples(times_us)


def load_npy(out_dir: str, filename: str) -> np.ndarray:
    path = os.path.join(out_dir, filename)
    if not os.path.exists(path):
        raise FileNotFoundError(f"missing tensor: {path}")
    return np.load(path)


def check_array(label: str, got: np.ndarray, ref: np.ndarray, atol: float, rtol: float):
    if got.shape != ref.shape:
        return False, {
            "ok": False,
            "error": f"shape mismatch got={list(got.shape)} ref={list(ref.shape)}",
            "shape": list(got.shape),
            "dtype": str(got.dtype),
        }
    if got.dtype != ref.dtype:
        return False, {
            "ok": False,
            "error": f"dtype mismatch got={got.dtype} ref={ref.dtype}",
            "shape": list(got.shape),
            "dtype": str(got.dtype),
        }
    if np.issubdtype(got.dtype, np.floating):
        if not np.isfinite(got).all():
            return False, {"ok": False, "error": "non-finite values in output", "shape": list(got.shape), "dtype": str(got.dtype)}
        if not np.isfinite(ref).all():
            return False, {"ok": False, "error": "non-finite values in reference", "shape": list(got.shape), "dtype": str(got.dtype)}

    diff = np.abs(got.astype(np.float64) - ref.astype(np.float64))
    max_abs = float(np.max(diff)) if diff.size else 0.0
    rms = float(np.sqrt(np.mean(diff * diff))) if diff.size else 0.0
    peak_ref = float(np.max(np.abs(ref.astype(np.float64)))) if ref.size else 0.0
    max_rel = max_abs / max(peak_ref, 1e-12)
    threshold = atol + rtol * peak_ref
    if np.issubdtype(got.dtype, np.integer):
        ok = max_abs <= atol
    else:
        ok = bool(np.allclose(got, ref, rtol=rtol, atol=atol)) and (max_abs <= threshold)

    rec = {
        "ok": ok,
        "shape": list(got.shape),
        "dtype": str(got.dtype),
        "max_abs": max_abs,
        "max_rel": max_rel,
        "rms": rms,
        "atol": atol,
        "rtol": rtol,
    }
    status = "OK  " if ok else "FAIL"
    print(
        f"accuracy: [{status}] {label:<34s} shape={str(list(got.shape)):<12s} "
        f"max_abs={max_abs:.3e} max_rel={max_rel:.3e} rms={rms:.3e} "
        f"(atol={atol:.1e} rtol={rtol:.1e})"
    )
    return ok, rec


def main() -> int:
    parser = argparse.ArgumentParser(description="NumPy/SciPy baseline and accuracy verifier")
    parser.add_argument("out_dir", help="Directory containing exported .npy tensors")
    parser.add_argument("--runtimes", default="mruby", help="Comma-separated runtime prefixes to check")
    parser.add_argument("--quick", action="store_true", help="Quick mode workload subset/sizes")
    parser.add_argument("--bench", action="store_true", help="Run NumPy/SciPy CPU timing benchmark")
    parser.add_argument("--n", type=int, default=None, help="Timed iterations (default: 10 quick, 30 full)")
    parser.add_argument("--warmup", type=int, default=None, help="Warmup iterations (default: 2 quick, 5 full)")
    parser.add_argument("--json-out", default=None, help="Optional path to write JSON report fragment")
    args = parser.parse_args()

    n = args.n if args.n is not None else (10 if args.quick else 30)
    warmup = args.warmup if args.warmup is not None else (2 if args.quick else 5)
    runtimes = [r.strip() for r in args.runtimes.split(",") if r.strip()]
    d = args.out_dir

    gauss_name = "gaussian_256" if args.quick else "gaussian_512"

    # Load deterministic inputs exported by mruby
    x_256 = load_npy(d, "input_x_256.npy").astype(np.float32)
    img_fft = load_npy(d, "input_img_fft.npy").astype(np.float32)
    mask_256_in = load_npy(d, "input_mask_256.npy").astype(np.float32)
    a_256 = load_npy(d, "input_a_256.npy").astype(np.float32)
    b_256 = load_npy(d, "input_b_256.npy").astype(np.float32)
    prim_sort = load_npy(d, "input_prim_sort.npy").astype(np.float32)
    prim_scan = load_npy(d, "input_prim_scan.npy").astype(np.float32)
    prim_hist = load_npy(d, "input_prim_hist.npy").astype(np.float32)
    img_gauss = load_npy(d, f"input_{gauss_name}.npy").astype(np.float32)

    x_1024 = None
    ba_8x64 = None
    bb_8x64 = None
    if not args.quick:
        x_1024 = load_npy(d, "input_x_1024.npy").astype(np.float32)
        ba_8x64 = load_npy(d, "input_ba_8x64.npy").astype(np.float32)
        bb_8x64 = load_npy(d, "input_bb_8x64.npy").astype(np.float32)

    # Verify exported mask_256 matches NumPy fftfreq definition
    mask_ref = lowpass_mask_ref(256)
    all_ok = True
    ok, _ = check_array("input:mask_256", mask_256_in, mask_ref, atol=0.0, rtol=0.0)
    if not ok:
        all_ok = False

    # Define workloads: (name, fn, kind, atol, rtol)
    workloads = [
        ("fuse_gelu_256_fused", lambda: gelu_ref(x_256), "single", 1e-4, 1e-4),
        ("fuse_gelu_256_unfused", lambda: gelu_ref(x_256), "single", 1e-4, 1e-4),
    ]
    if not args.quick:
        workloads.extend(
            [
                ("fuse_gelu_1024_fused", lambda: gelu_ref(x_1024), "single", 1e-4, 1e-4),
                ("fuse_gelu_1024_unfused", lambda: gelu_ref(x_1024), "single", 1e-4, 1e-4),
            ]
        )
    workloads.extend(
        [
            (
                "fft2_lowpass",
                lambda: np.fft.ifft2(np.fft.fft2(img_fft) * mask_ref).real.astype(np.float32),
                "single",
                1e-4,
                1e-4,
            ),
            ("matmul_256", lambda: np.matmul(a_256, b_256).astype(np.float32), "single", 1e-4, 1e-4),
        ]
    )
    if not args.quick:
        workloads.append(
            (
                "matmul_batched_8x64",
                lambda: np.matmul(ba_8x64, bb_8x64).astype(np.float32),
                "single",
                1e-4,
                1e-4,
            )
        )
    workloads.extend(
        [
            (
                "sort_16384",
                lambda: np.sort(prim_sort, axis=-1, kind="stable").astype(np.float32),
                "single",
                0.0,
                0.0,
            ),
            (
                "cumsum_65536",
                lambda: np.cumsum(prim_scan, dtype=np.float32),
                "single",
                1e-3,
                1e-4,
            ),
            (
                "histogram_65536",
                lambda: np.histogram(prim_hist, bins=64, range=(-4.0, 4.0)),
                "hist",
                0.0,
                0.0,
            ),
            (
                gauss_name,
                lambda: gaussian_filter(
                    img_gauss, sigma=2.0, order=0, mode="reflect", cval=0.0, truncate=4.0
                ).astype(np.float32),
                "single",
                1e-4,
                1e-4,
            ),
        ]
    )

    import scipy

    print(f"== Accuracy check vs NumPy {np.__version__} / SciPy {scipy.__version__} ==")
    refs = {}
    for name, fn, kind, _, _ in workloads:
        refs[name] = fn()

    accuracy = {}
    for rt in runtimes:
        accuracy[rt] = {}
        for name, _, kind, atol, rtol in workloads:
            if kind == "hist":
                ref_counts, ref_edges = refs[name]
                got_counts = load_npy(d, f"{rt}_{name}_counts.npy")
                got_edges = load_npy(d, f"{rt}_{name}_edges.npy")
                ok_c, rec_c = check_array(
                    f"{rt}:{name}_counts",
                    got_counts,
                    ref_counts.astype(np.int32),
                    atol=0.0,
                    rtol=0.0,
                )
                ok_e, rec_e = check_array(
                    f"{rt}:{name}_edges",
                    got_edges,
                    ref_edges.astype(np.float32),
                    atol=1e-5,
                    rtol=1e-5,
                )
                ok = ok_c and ok_e
                accuracy[rt][name] = {
                    "ok": ok,
                    "max_abs": max(rec_c.get("max_abs", 0.0), rec_e.get("max_abs", 0.0)),
                    "max_rel": max(rec_c.get("max_rel", 0.0), rec_e.get("max_rel", 0.0)),
                    "rms": max(rec_c.get("rms", 0.0), rec_e.get("rms", 0.0)),
                    "counts": rec_c,
                    "edges": rec_e,
                }
                if not ok:
                    all_ok = False
            else:
                got = load_npy(d, f"{rt}_{name}.npy")
                ok, rec = check_array(f"{rt}:{name}", got, refs[name], atol=atol, rtol=rtol)
                accuracy[rt][name] = rec
                if not ok:
                    all_ok = False

    if not all_ok:
        print("bench_numpy.py: ACCURACY CHECK FAILED", file=sys.stderr)
        return 1

    timings = {}
    if args.bench:
        print(f"\n== NumPy {np.__version__} / SciPy {scipy.__version__} CPU benchmark (n={n}, warmup={warmup}) ==")
        # Time each distinct CPU reference once (fused and unfused share the same NumPy ref).
        cached = {}
        for name, fn, _, _, _ in workloads:
            ref_key = name
            if name in ("fuse_gelu_256_fused", "fuse_gelu_256_unfused"):
                ref_key = "gelu_256"
            elif name in ("fuse_gelu_1024_fused", "fuse_gelu_1024_unfused"):
                ref_key = "gelu_1024"
            if ref_key not in cached:
                cached[ref_key] = bench_cpu(fn, n, warmup)
            st = cached[ref_key]
            timings[name] = {
                "wall": st,
                "gpu": None,
                "dispatches": 0,
                "waits": 0,
                "clock": "cpu",
            }
            print(
                f"numpy_bench: {name:<24s} median={st['median_us']:9.1f} us "
                f"p95={st['p95_us']:9.1f} us min={st['min_us']:9.1f} us"
            )

    if args.json_out:
        payload = {
            "numpy_version": np.__version__,
            "scipy_version": scipy.__version__,
            "n": n,
            "warmup": warmup,
            "accuracy": accuracy,
            "timings": timings,
        }
        with open(args.json_out, "w", encoding="utf-8") as f:
            json.dump(payload, f, indent=2)
            f.write("\n")

    print("bench_numpy.py: ALL CHECKS PASSED")
    return 0


if __name__ == "__main__":
    sys.exit(main())
