"""Example 1 in NumPy: a low-pass filter on a camera frame with a 2-D FFT.

    python lowpass_numpy.py [frame] [--index N] [--png lowpass_numpy.png] [--npy lowpass_numpy.npy]

frame is what the mruby program read:

- a file of raw 640x480 YUYV frames, such as frames_640x480.yuyv (the
  default); --index chooses the frame, counted from 0
- or a grey 640x480 PNG, such as the <prefix>frame.png that lowpass_loop.rb
  writes

The steps are those of lowpass.rb, line by line. compare.py imports them.
"""
import argparse

import numpy as np
from matplotlib import colormaps
from matplotlib.colors import Normalize
from matplotlib.image import imread, imsave

WIDTH, HEIGHT = 640, 480


def read_gray(path, index=0):
    """The luma of a frame as uint8 [480, 640], as cam.read_gray gives it."""
    if path.endswith(".png"):
        gray = imread(path)                      # float32 in 0..1 for an 8-bit PNG
        if gray.ndim == 3:
            gray = gray[:, :, 0]
        gray = np.rint(gray * 255).astype(np.uint8)
    else:
        size = WIDTH * HEIGHT * 2                # YUYV: Y0 U Y1 V for each pair of pixels
        with open(path, "rb") as file:
            file.seek(index * size)
            data = file.read(size)
        if len(data) != size:
            raise SystemExit(f"{path} has no frame {index}")
        gray = np.frombuffer(data, dtype=np.uint8)[0::2].reshape(HEIGHT, WIDTH)
    if gray.shape != (HEIGHT, WIDTH):
        raise SystemExit(f"{path} is {gray.shape[1]}x{gray.shape[0]}, not {WIDTH}x{HEIGHT}")
    return gray


def lowpass(gray):
    """The filtered central 256 x 256, as float64."""
    img = gray.astype(np.float32)[112:368, 192:448]
    f = np.fft.fftfreq(256)
    x, y = f.reshape(1, 256), f.reshape(256, 1)
    low = np.where(x * x + y * y < 0.01, 1.0, 0.0)
    return np.fft.ifft2(np.fft.fft2(img) * low).real


def colormap(out):
    """out.colormap of mruby-gpu-image: viridis from the smallest value to the largest, uint8 [256, 256, 3]."""
    return colormaps["viridis"](Normalize()(out), bytes=True)[:, :, :3]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("frame", nargs="?", default="frames_640x480.yuyv")
    parser.add_argument("--index", type=int, default=0)
    parser.add_argument("--png", default="lowpass_numpy.png")
    parser.add_argument("--npy")
    args = parser.parse_args()

    out = lowpass(read_gray(args.frame, args.index))
    imsave(args.png, colormap(out))
    print(f"wrote {args.png}: min {out.min():.4f}, max {out.max():.4f}, mean {out.mean():.4f}")
    if args.npy:
        np.save(args.npy, out.astype(np.float32))
        print(f"wrote {args.npy}")
