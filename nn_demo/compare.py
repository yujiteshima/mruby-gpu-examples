#!/usr/bin/env python3
"""Independent NumPy float32 reference check and CPU benchmark for nn_demo.

Usage:
    python3 compare.py OUT_DIR [--bench] [--n 20] [--warmup 5] [--tol 1e-4]

Loads the .npy inputs, weights, and GPU outputs written by `demo.rb --out`,
computes the float32 NumPy reference for every primitive (silu, gelu,
softmax, rms_norm, layer_norm) and both models (TinyMLP, MicroTransformerBlock),
and verifies shape, dtype, finiteness, max absolute error, and max relative
error (<= tol, default 1e-4).
"""

import argparse
import os
import sys
import time
import numpy as np

GELU_SQRT_2_OVER_PI = np.float32(0.7978845608)
GELU_COEFF = np.float32(0.044715)


def silu(x: np.ndarray) -> np.ndarray:
    x = np.asarray(x, dtype=np.float32)
    return (x / (np.exp(-x) + np.float32(1.0))).astype(np.float32)


def gelu(x: np.ndarray) -> np.ndarray:
    x = np.asarray(x, dtype=np.float32)
    inner = (x + GELU_COEFF * (x * x * x)) * GELU_SQRT_2_OVER_PI
    inner = np.clip(inner, np.float32(-20.0), np.float32(20.0))
    return (np.float32(0.5) * x * (np.float32(1.0) + np.tanh(inner))).astype(np.float32)


def softmax(x: np.ndarray, axis: int = -1) -> np.ndarray:
    x = np.asarray(x, dtype=np.float32)
    m = np.max(x, axis=axis, keepdims=True)
    ex = np.exp(x - m)
    s = np.sum(ex, axis=axis, keepdims=True)
    return (ex / s).astype(np.float32)


def rms_norm(x: np.ndarray, weight: np.ndarray, eps: float = 1e-5) -> np.ndarray:
    x = np.asarray(x, dtype=np.float32)
    weight = np.asarray(weight, dtype=np.float32)
    ms = np.mean(x * x, axis=-1, keepdims=True, dtype=np.float32)
    inv_rms = np.float32(1.0) / np.sqrt(ms + np.float32(eps))
    return (x * inv_rms * weight).astype(np.float32)


def layer_norm(
    x: np.ndarray, gamma: np.ndarray, beta: np.ndarray, eps: float = 1e-5
) -> np.ndarray:
    x = np.asarray(x, dtype=np.float32)
    gamma = np.asarray(gamma, dtype=np.float32)
    beta = np.asarray(beta, dtype=np.float32)
    mu = np.mean(x, axis=-1, keepdims=True, dtype=np.float32)
    centered = x - mu
    var = np.mean(centered * centered, axis=-1, keepdims=True, dtype=np.float32)
    inv_std = np.float32(1.0) / np.sqrt(var + np.float32(eps))
    return (centered * inv_std * gamma + beta).astype(np.float32)


def tiny_mlp(
    x: np.ndarray,
    ln_gamma: np.ndarray,
    ln_beta: np.ndarray,
    w1: np.ndarray,
    b1: np.ndarray,
    w2: np.ndarray,
    b2: np.ndarray,
    eps: float = 1e-5,
) -> np.ndarray:
    h = layer_norm(x, ln_gamma, ln_beta, eps=eps)
    h = gelu(np.matmul(h, w1) + b1)
    h = np.matmul(h, w2) + b2 + x
    return h.astype(np.float32)


def micro_transformer(
    x: np.ndarray,
    norm1_w: np.ndarray,
    wq: np.ndarray,
    wk: np.ndarray,
    wv: np.ndarray,
    wo: np.ndarray,
    norm2_w: np.ndarray,
    w_gate: np.ndarray,
    w_up: np.ndarray,
    w_down: np.ndarray,
    eps: float = 1e-5,
) -> np.ndarray:
    d_model = x.shape[-1]
    scale = np.float32(1.0 / np.sqrt(float(d_model)))

    # 1. Pre-RMSNorm + scaled dot-product self-attention
    h = rms_norm(x, norm1_w, eps=eps)
    q = np.matmul(h, wq)
    k = np.matmul(h, wk)
    v = np.matmul(h, wv)
    scores = np.matmul(q, np.swapaxes(k, -1, -2)) * scale
    probs = softmax(scores, axis=-1)
    ctx = np.matmul(probs, v)
    attn_out = np.matmul(ctx, wo)
    x = x + attn_out

    # 2. Pre-RMSNorm + SwiGLU FFN
    h2 = rms_norm(x, norm2_w, eps=eps)
    gate = np.matmul(h2, w_gate)
    up = np.matmul(h2, w_up)
    hidden = silu(gate) * up
    ffn_out = np.matmul(hidden, w_down)
    return (x + ffn_out).astype(np.float32)


def load(out_dir: str, name: str) -> np.ndarray:
    path = os.path.join(out_dir, f"{name}.npy")
    if not os.path.exists(path):
        raise FileNotFoundError(f"missing tensor: {path}")
    arr = np.load(path)
    if arr.dtype != np.float32:
        raise ValueError(f"{path}: expected float32, got {arr.dtype}")
    return arr


def check_tensor(name: str, gpu: np.ndarray, ref: np.ndarray, tol: float) -> bool:
    ok = True
    if gpu.shape != ref.shape:
        print(f"FAIL {name}: shape mismatch gpu={gpu.shape} ref={ref.shape}")
        return False
    if not np.isfinite(gpu).all():
        print(f"FAIL {name}: non-finite values in GPU output")
        return False
    if not np.isfinite(ref).all():
        print(f"FAIL {name}: non-finite values in NumPy reference")
        return False

    diff = np.abs(gpu.astype(np.float64) - ref.astype(np.float64))
    max_abs = float(np.max(diff))
    rms_err = float(np.sqrt(np.mean(diff * diff)))
    peak_ref = float(np.max(np.abs(ref.astype(np.float64))))
    max_rel = max_abs / max(peak_ref, 1e-12)
    allclose = bool(np.allclose(gpu, ref, rtol=tol, atol=tol))

    if max_abs > tol or max_rel > tol or not allclose:
        ok = False
    status = "OK  " if ok else "FAIL"
    print(
        f"compare.py: [{status}] {name:<18s} shape={str(list(gpu.shape)):<11s} "
        f"max_abs={max_abs:.2e}  max_rel={max_rel:.2e}  rms={rms_err:.2e}"
    )
    return ok


def bench_cpu(fn, n: int, warmup: int):
    for _ in range(warmup):
        fn()
    times_us = []
    for _ in range(n):
        t0 = time.perf_counter()
        fn()
        t1 = time.perf_counter()
        times_us.append((t1 - t0) * 1e6)
    arr = np.array(times_us, dtype=np.float64)
    return float(np.median(arr)), float(np.mean(arr))


def main() -> int:
    parser = argparse.ArgumentParser(description="Compare nn_demo GPU outputs with NumPy float32")
    parser.add_argument("out_dir", help="Directory containing exported .npy tensors from demo.rb")
    parser.add_argument("--bench", action="store_true", help="Run matching NumPy CPU timing benchmark")
    parser.add_argument("--n", type=int, default=20, help="Timed iterations for --bench (default: 20)")
    parser.add_argument("--warmup", type=int, default=5, help="Warmup iterations for --bench (default: 5)")
    parser.add_argument("--tol", type=float, default=1e-4, help="Max abs/rel error tolerance (default: 1e-4)")
    args = parser.parse_args()

    d = args.out_dir
    x_act = load(d, "x_act")
    x_sm2d = load(d, "x_sm2d")
    x_sm3d = load(d, "x_sm3d")
    x_norm2d = load(d, "x_norm2d")
    x_norm3d = load(d, "x_norm3d")
    norm_w64 = load(d, "norm_w64")
    norm_b64 = load(d, "norm_b64")
    x_mlp = load(d, "x_mlp")
    x_tf = load(d, "x_tf")

    mlp_weights = [
        load(d, "tiny_mlp_ln_gamma"),
        load(d, "tiny_mlp_ln_beta"),
        load(d, "tiny_mlp_w1"),
        load(d, "tiny_mlp_b1"),
        load(d, "tiny_mlp_w2"),
        load(d, "tiny_mlp_b2"),
    ]
    tf_weights = [
        load(d, "transformer_norm1_w"),
        load(d, "transformer_wq"),
        load(d, "transformer_wk"),
        load(d, "transformer_wv"),
        load(d, "transformer_wo"),
        load(d, "transformer_norm2_w"),
        load(d, "transformer_w_gate"),
        load(d, "transformer_w_up"),
        load(d, "transformer_w_down"),
    ]

    checks = [
        ("silu", lambda: silu(x_act)),
        ("gelu", lambda: gelu(x_act)),
        ("softmax_2d", lambda: softmax(x_sm2d, axis=-1)),
        ("softmax_3d", lambda: softmax(x_sm3d, axis=-1)),
        ("rms_norm_2d", lambda: rms_norm(x_norm2d, norm_w64)),
        ("rms_norm_3d", lambda: rms_norm(x_norm3d, norm_w64)),
        ("layer_norm_2d", lambda: layer_norm(x_norm2d, norm_w64, norm_b64)),
        ("layer_norm_3d", lambda: layer_norm(x_norm3d, norm_w64, norm_b64)),
        ("tiny_mlp", lambda: tiny_mlp(x_mlp, *mlp_weights)),
        ("micro_transformer", lambda: micro_transformer(x_tf, *tf_weights)),
    ]

    print(f"== NumPy {np.__version__} float32 accuracy check (tol={args.tol:.1e}) ==")
    all_ok = True
    for name, ref_fn in checks:
        gpu = load(d, f"out_{name}")
        ref = ref_fn()
        if not check_tensor(name, gpu, ref, args.tol):
            all_ok = False

    if not all_ok:
        print("compare.py: FAILED")
        return 1

    if args.bench:
        print("")
        print(f"== NumPy {np.__version__} CPU benchmark (n={args.n}, warmup={args.warmup}) ==")
        for name, ref_fn in checks:
            med_us, mean_us = bench_cpu(ref_fn, args.n, args.warmup)
            print(
                f"numpy_bench: {name:<18s} cpu_median={med_us:8.1f} us (mean={mean_us:8.1f} us)"
            )

    print("compare.py: all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
