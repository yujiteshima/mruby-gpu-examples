"""Example 2 in NumPy: phase-only correlation using float32 / complex64.

    python poc_numpy.py REF.npy MOVED.npy [--corr out.npy] [--crop Y0,X0,SIZE] [--eps EPS]

The steps mirror poc.rb line by line and compute in float32 / complex64 to
match the GPU implementation. compare.py imports phase_only_correlation().
"""
import argparse

import numpy as np

DEFAULT_SIZE = 256
DEFAULT_EPS = 1.0e-7


def parabolic_offset(vm, v0, vp):
    denom = vm - 2.0 * v0 + vp
    return 0.0 if denom == 0.0 else 0.5 * (vm - vp) / denom


def wrap_signed(index, length):
    return index - length if index >= length // 2 else index


def phase_only_correlation(ref, mov, y0, x0, size, eps=DEFAULT_EPS):
    """Return dict with correlation map (float32), peak index, and shifts."""
    ref_crop = ref[y0:y0 + size, x0:x0 + size].astype(np.float32, copy=False)
    mov_crop = mov[y0:y0 + size, x0:x0 + size].astype(np.float32, copy=False)

    f = np.fft.fft2(mov_crop).astype(np.complex64)
    g = np.fft.fft2(ref_crop).astype(np.complex64)
    cross = f * np.conj(g)
    # Adding eps avoids 0 / 0 -> NaN on zero-magnitude bins (e.g. constant images).
    norm = cross / (np.abs(cross) + np.float32(eps))
    corr = np.fft.ifft2(norm).real.astype(np.float32)

    flat_idx = int(np.argmax(corr))
    py, px = (int(v) for v in np.unravel_index(flat_idx, corr.shape))
    h, w = corr.shape

    v0 = float(corr[py, px])
    ym = float(corr[(py - 1) % h, px])
    yp = float(corr[(py + 1) % h, px])
    xm = float(corr[py, (px - 1) % w])
    xp = float(corr[py, (px + 1) % w])

    iy = wrap_signed(py, h)
    ix = wrap_signed(px, w)
    oy = parabolic_offset(ym, v0, yp)
    ox = parabolic_offset(xm, v0, xp)

    return {
        "corr": corr,
        "flat_idx": flat_idx,
        "peak": (py, px),
        "peak_value": v0,
        "int_shift": (iy, ix),
        "offset": (oy, ox),
        "shift": (iy + oy, ix + ox),
    }


def parse_crop(text, shape):
    h, w = shape
    if text is None:
        size = DEFAULT_SIZE
        y0 = (h - size) // 2
        x0 = (w - size) // 2
    else:
        parts = text.split(",")
        if len(parts) != 3:
            raise SystemExit("--crop must be Y0,X0,SIZE")
        y0, x0, size = (int(p) for p in parts)
    if y0 < 0 or x0 < 0 or size <= 0 or y0 + size > h or x0 + size > w:
        raise SystemExit(f"crop y={y0}..{y0 + size}, x={x0}..{x0 + size} is outside frame {h}x{w}")
    return y0, x0, size


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("ref")
    parser.add_argument("mov")
    parser.add_argument("--corr")
    parser.add_argument("--crop")
    parser.add_argument("--eps", type=float, default=DEFAULT_EPS)
    args = parser.parse_args()

    ref = np.load(args.ref)
    mov = np.load(args.mov)
    if ref.shape != mov.shape or ref.ndim != 2 or np.iscomplexobj(ref):
        raise SystemExit(f"inputs must be matching 2-D real arrays, got {ref.shape} and {mov.shape}")

    y0, x0, size = parse_crop(args.crop, ref.shape)
    res = phase_only_correlation(ref, mov, y0, x0, size, args.eps)
    py, px = res["peak"]
    iy, ix = res["int_shift"]
    oy, ox = res["offset"]
    sy, sx = res["shift"]
    print(f"crop: y={y0}...{y0 + size}, x={x0}...{x0 + size} ({size}x{size})")
    print(f"eps: {args.eps}")
    print(f"peak index: [{py}, {px}] (flat {res['flat_idx']}), value {res['peak_value']:.8f}")
    print(f"integer shift (dy, dx): ({iy}, {ix})")
    print(f"subpixel offset (dy, dx): ({oy:.8f}, {ox:.8f})")
    print(f"subpixel shift (dy, dx): ({sy:.8f}, {sx:.8f})")
    if args.corr:
        np.save(args.corr, res["corr"])
        print(f"wrote {args.corr}")


if __name__ == "__main__":
    main()
