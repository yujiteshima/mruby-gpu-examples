"""Compare the mruby result of Example 1 with NumPy's, on the same frame.

    python compare.py FRAME [--index N] [--f32 out.f32] [--png lowpass.png]
                      [--reference reference/frame0_lowpass.png]

FRAME is what the mruby program read: a file of raw 640x480 YUYV frames
(--index chooses the frame) or a grey 640x480 PNG. See lowpass_numpy.py.

--f32        the filtered 256x256 before the colormap, as lowpass_loop.rb
             writes it (little-endian float32). Its largest difference from
             NumPy's result must be at most TOLERANCE.
--png        the PNG the mruby program wrote. Each pixel must be the viridis
             colour NumPy and matplotlib give, or the colour one entry away
             in the colormap's 256, and at most PNG_FRACTION of the pixels
             may be one entry away.
--reference  a stored PNG, made by `lowpass_numpy.py --png`. It is compared
             with --png in the same way.

It prints what it measured, then "compare.py: passed" and exits 0, or
"compare.py: FAILED" and exits 1.
"""
import argparse
import sys

import numpy as np
from matplotlib import colormaps
from matplotlib.image import imread

from lowpass_numpy import colormap, lowpass, read_gray

# The frame's values are luma, 0 to 255, and so are the result's. The mruby
# gems compute in float32 on the GPU, NumPy in float64. README.md has the
# differences measured on each device; the tolerance leaves room above them
# and is still far below one colormap entry (about 0.4 for a result that
# spans 100 levels).
TOLERANCE = 0.01       # luma levels: the largest absolute difference allowed
PNG_FRACTION = 0.01    # the share of the pixels that may be one colormap entry away

VIRIDIS = colormaps["viridis"](np.arange(256), bytes=True)[:, :3]


def read_rgb(path):
    rgb = np.rint(imread(path)[:, :, :3] * 255).astype(np.uint8)
    if rgb.shape != (256, 256, 3):
        raise SystemExit(f"{path} is {rgb.shape}, not (256, 256, 3)")
    return rgb


def entries(rgb):
    """The viridis entry of each pixel, or -1 where the colour is not in viridis."""
    index = np.full(rgb.shape[:2], -1)
    for i in range(255, -1, -1):
        index[(rgb == VIRIDIS[i]).all(axis=2)] = i
    return index


def check_png(name, got, want):
    """Compare two [256, 256, 3] viridis images by colormap entry."""
    a, b = entries(got), entries(want)
    foreign = int((a < 0).sum()) + int((b < 0).sum())
    steps = np.abs(a - b)
    off = int((steps > 0).sum())
    ok = foreign == 0 and steps.max() <= 1 and off <= PNG_FRACTION * steps.size
    print(f"{name}: {off} of {steps.size} pixels differ"
          + (f", by at most {int(steps.max())} colormap entries" if off else "")
          + (f"; {foreign} pixels are not viridis colours" if foreign else "")
          + f" (allowed: {PNG_FRACTION:.0%} of the pixels, by 1 entry): {'ok' if ok else 'FAILED'}")
    return ok


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("frame")
    parser.add_argument("--index", type=int, default=0)
    parser.add_argument("--f32")
    parser.add_argument("--png")
    parser.add_argument("--reference")
    args = parser.parse_args()
    if not (args.f32 or args.png):
        parser.error("give --f32, --png or both")
    if args.reference and not args.png:
        parser.error("--reference needs --png")

    want = lowpass(read_gray(args.frame, args.index))
    print(f"NumPy: min {want.min():.4f}, max {want.max():.4f}, mean {want.mean():.4f}")
    ok = True

    if args.f32:
        got = np.fromfile(args.f32, dtype="<f4")
        if got.size != 256 * 256:
            raise SystemExit(f"{args.f32} has {got.size} values, not {256 * 256}")
        diff = got.reshape(256, 256).astype(np.float64) - want
        worst = float(np.abs(diff).max())
        good = bool(np.isfinite(diff).all()) and worst <= TOLERANCE
        ok = ok and good
        print(f"{args.f32} against NumPy: largest difference {worst:.3g}, "
              f"root mean square {float(np.sqrt((diff ** 2).mean())):.3g} "
              f"(tolerance {TOLERANCE}): {'ok' if good else 'FAILED'}")

    if args.png:
        got_png = read_rgb(args.png)
        ok = check_png(f"{args.png} against NumPy and matplotlib", got_png, colormap(want)) and ok
        if args.reference:
            ok = check_png(f"{args.png} against {args.reference}", got_png, read_rgb(args.reference)) and ok

    print("compare.py: passed" if ok else "compare.py: FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
