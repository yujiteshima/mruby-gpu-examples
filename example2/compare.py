"""Compare the mruby GPU phase-only correlation result with NumPy's.

    python compare.py REF.npy MOVED.npy --log poc.out --corr gpu_corr.npy
                      [--crop Y0,X0,SIZE] [--eps EPS]
                      [--truth DY,DX] [--truth-tol PX]

Checks:
  1. Correlation map is finite and matches NumPy (float32/complex64) within
     CORR_TOL (largest absolute difference across all elements).
  2. Peak index [py, px] and signed integer shift (iy, ix) match NumPy exactly.
  3. Peak value matches NumPy within CORR_TOL.
  4. Sub-pixel shift (dy, dx) matches NumPy within SUBPIXEL_NP_TOL pixels.
  5. If --truth DY,DX is given, signed integer shift equals (round(DY), round(DX))
     and sub-pixel shift is within --truth-tol (default DEFAULT_TRUTH_TOL) px.
"""
import argparse
import re
import sys

import numpy as np

from poc_numpy import DEFAULT_EPS, parse_crop, phase_only_correlation

CORR_TOL = 1.0e-4
SUBPIXEL_NP_TOL = 1.0e-3
DEFAULT_TRUTH_TOL = 0.25


def parse_log(path):
    with open(path, "r", encoding="utf-8") as file:
        text = file.read()

    m_peak = re.search(
        r"^peak index:\s*\[(\d+),\s*(\d+)\]\s*\(flat\s*(\d+)\),\s*value\s*([-+0-9.eE]+|nan|inf|-inf)",
        text,
        re.MULTILINE,
    )
    m_int = re.search(
        r"^integer shift \(dy, dx\):\s*\(([-+]?\d+),\s*([-+]?\d+)\)",
        text,
        re.MULTILINE,
    )
    m_sub = re.search(
        r"^subpixel shift \(dy, dx\):\s*\(([-+0-9.eE]+|nan|inf|-inf),\s*([-+0-9.eE]+|nan|inf|-inf)\)",
        text,
        re.MULTILINE,
    )
    if not (m_peak and m_int and m_sub):
        raise SystemExit(f"could not parse poc.rb output from {path}")

    return {
        "peak": (int(m_peak.group(1)), int(m_peak.group(2))),
        "flat_idx": int(m_peak.group(3)),
        "peak_value": float(m_peak.group(4)),
        "int_shift": (int(m_int.group(1)), int(m_int.group(2))),
        "shift": (float(m_sub.group(1)), float(m_sub.group(2))),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("ref")
    parser.add_argument("mov")
    parser.add_argument("--log", required=True)
    parser.add_argument("--corr", required=True)
    parser.add_argument("--crop")
    parser.add_argument("--eps", type=float, default=DEFAULT_EPS)
    parser.add_argument("--truth")
    parser.add_argument("--truth-tol", type=float, default=DEFAULT_TRUTH_TOL)
    args = parser.parse_args()

    ref = np.load(args.ref)
    mov = np.load(args.mov)
    y0, x0, size = parse_crop(args.crop, ref.shape)

    want = phase_only_correlation(ref, mov, y0, x0, size, args.eps)
    got_log = parse_log(args.log)
    got_corr = np.load(args.corr)

    if got_corr.shape != want["corr"].shape:
        raise SystemExit(f"{args.corr} has shape {got_corr.shape}, expected {want['corr'].shape}")
    if got_corr.dtype != np.float32:
        raise SystemExit(f"{args.corr} has dtype {got_corr.dtype}, expected float32")

    ok = True

    finite = bool(np.isfinite(got_corr).all()) and bool(np.isfinite(want["corr"]).all())
    diff = got_corr.astype(np.float64) - want["corr"].astype(np.float64)
    worst = float(np.abs(diff).max()) if finite else float("nan")
    rms = float(np.sqrt((diff ** 2).mean())) if finite else float("nan")
    corr_ok = finite and worst <= CORR_TOL
    ok = ok and corr_ok
    print(
        f"correlation map vs NumPy: max abs diff {worst:.3g}, rms {rms:.3g} "
        f"(tolerance {CORR_TOL}): {'ok' if corr_ok else 'FAILED'}"
    )

    peak_ok = got_log["peak"] == want["peak"] and got_log["flat_idx"] == want["flat_idx"]
    val_diff = abs(got_log["peak_value"] - want["peak_value"])
    val_ok = np.isfinite(got_log["peak_value"]) and val_diff <= CORR_TOL
    ok = ok and peak_ok and val_ok
    print(
        f"peak index: GPU {list(got_log['peak'])} (flat {got_log['flat_idx']}), "
        f"NumPy {list(want['peak'])} (flat {want['flat_idx']}): {'ok' if peak_ok else 'FAILED'}"
    )
    print(
        f"peak value: GPU {got_log['peak_value']:.8f}, NumPy {want['peak_value']:.8f} "
        f"(diff {val_diff:.3g}, tolerance {CORR_TOL}): {'ok' if val_ok else 'FAILED'}"
    )

    int_ok = got_log["int_shift"] == want["int_shift"]
    ok = ok and int_ok
    print(
        f"integer shift: GPU {got_log['int_shift']}, NumPy {want['int_shift']}: "
        f"{'ok' if int_ok else 'FAILED'}"
    )

    sub_dy_diff = abs(got_log["shift"][0] - want["shift"][0])
    sub_dx_diff = abs(got_log["shift"][1] - want["shift"][1])
    sub_worst = max(sub_dy_diff, sub_dx_diff)
    sub_ok = np.isfinite(sub_worst) and sub_worst <= SUBPIXEL_NP_TOL
    ok = ok and sub_ok
    print(
        f"subpixel shift vs NumPy: GPU ({got_log['shift'][0]:.6f}, {got_log['shift'][1]:.6f}), "
        f"NumPy ({want['shift'][0]:.6f}, {want['shift'][1]:.6f}), "
        f"diff ({sub_dy_diff:.3g}, {sub_dx_diff:.3g}) px (tolerance {SUBPIXEL_NP_TOL}): "
        f"{'ok' if sub_ok else 'FAILED'}"
    )

    if args.truth is not None:
        ty, tx = (float(p) for p in args.truth.split(","))
        ey_int, ex_int = round(ty), round(tx)
        t_int_ok = got_log["int_shift"] == (ey_int, ex_int)
        err_y = got_log["shift"][0] - ty
        err_x = got_log["shift"][1] - tx
        t_sub_ok = max(abs(err_y), abs(err_x)) <= args.truth_tol
        ok = ok and t_int_ok and t_sub_ok
        print(
            f"against ground truth ({ty:+.2f}, {tx:+.2f}): "
            f"int {got_log['int_shift']} vs ({ey_int}, {ex_int}): {'ok' if t_int_ok else 'FAILED'}; "
            f"sub err ({err_y:+.4f}, {err_x:+.4f}) px (tolerance {args.truth_tol}): "
            f"{'ok' if t_sub_ok else 'FAILED'}"
        )

    print("compare.py: passed" if ok else "compare.py: FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
