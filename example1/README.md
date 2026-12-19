# Example 1: a low-pass filter on camera frames with a 2-D FFT

A camera frame is cropped to its central 256 × 256 pixels, transformed with `fft2`, multiplied by a mask that keeps only the low frequencies, transformed back with `ifft2`, and saved as a PNG with the viridis colormap. In NumPy this is `ifft2(fft2(img) * mask).real`, with the mask built from `fftfreq`.

```ruby
cam = GPU::Camera.open("/dev/video0", 640, 480)
img = GPU::SFloat.cast(cam.read_gray)[112...368, 192...448]    # the central 256 x 256 (FFT lengths are powers of two)
f   = GPU.fftfreq(256)
low = GPU.fuse { |x, y| where(x * x + y * y < 0.01, 1.0, 0.0) } # one kernel
out = (img.fft2 * low.(f.reshape(1, 256), f.reshape(256, 1))).ifft2.real   # drop the high frequencies and go back
out.colormap.write_png("lowpass.png")
```

This is [lowpass.rb](lowpass.rb), and it is the code of the grant application, unchanged. Everything between the camera and the PNG file runs on the GPU, in 26 dispatches.

| The frame (`make_frames.rb`, frame 0, the central 256 × 256) | `lowpass.png` |
|---|---|
| two soft discs, a rectangle with sharp edges, diagonal stripes 4 pixels apart, and noise | ![The filtered frame in viridis](reference/frame0_lowpass.png) |

The mask keeps the frequencies below 0.1 cycles a pixel (`x * x + y * y < 0.01`), which are 2061 of the 65536. So the stripes (0.25 cycles a pixel) and the noise are gone, the discs are as they were, and the rectangle's edges are soft, with the ripples that a sharp cut in frequency leaves next to an edge. The ripples along the picture's borders have the same cause: the FFT treats the crop as periodic, so its left and right borders, and its top and bottom ones, meet as edges.

## The files

| | |
|---|---|
| [lowpass.rb](lowpass.rb) | The example: one frame from `/dev/video0`. |
| [lowpass_file.rb](lowpass_file.rb) | The same for a machine without a camera. Only the first line differs: `GPU::Camera.open_file("frames_640x480.yuyv", 640, 480)`. |
| [make_frames.rb](make_frames.rb) | Writes `frames_640x480.yuyv`: four synthetic frames, as raw YUYV. |
| [lowpass_loop.rb](lowpass_loop.rb) | The example over many frames, with the time of each frame from `GPU.profile`. It can also write a frame and its result for the comparison. |
| [lowpass_numpy.py](lowpass_numpy.py) | The same steps in NumPy, with matplotlib's viridis. |
| [compare.py](compare.py) | Compares the mruby result with NumPy's. |
| [check.sh](check.sh) | Runs all of this without a camera. CI runs it. |
| [reference/frame0_lowpass.png](reference/frame0_lowpass.png) | What `lowpass_numpy.py` gives for frame 0. `check.sh` compares the mruby PNG with it. |

The programs read and write in the current directory, so run them from `example1/`.

## Build

The example needs mruby 3.4 or 4.0 with five gems: [mruby-gpu-runtime](https://github.com/yujiteshima/mruby-gpu-runtime), [mruby-gpu-narray](https://github.com/yujiteshima/mruby-gpu-narray), [mruby-gpu-kernel](https://github.com/yujiteshima/mruby-gpu-kernel), [mruby-gpu-camera](https://github.com/yujiteshima/mruby-gpu-camera) and [mruby-gpu-image](https://github.com/yujiteshima/mruby-gpu-image). [build_config.rb](../build_config.rb) at the top of this repository lists them.

```sh
git clone https://github.com/yujiteshima/mruby-gpu-examples.git
git clone --depth 1 --branch 4.0.0 https://github.com/mruby/mruby.git
(cd mruby && MRUBY_CONFIG=$PWD/../mruby-gpu-examples/build_config.rb rake -j4)
M=$PWD/mruby/build/host/bin/mruby
```

To build with your own checkouts of the gems, see the comment in `build_config.rb` (`MRUBY_GPU_GEMS`).

`GPU.fuse` compiles its shader when the program runs, so **`glslangValidator` must be on `PATH` at run time** (`glslang-tools` on Debian, `glslang` in Homebrew).

## On a Raspberry Pi 5 with a USB camera

The camera must be a USB (UVC) camera that gives uncompressed YUYV at 640 × 480. Raspberry Pi camera modules on the CSI connector are not opened by mruby-gpu-camera.

```sh
sudo apt install -y build-essential bison ruby rake git libvulkan-dev mesa-vulkan-drivers glslang-tools v4l-utils python3-venv
v4l2-ctl --list-devices
v4l2-ctl -d /dev/video0 --list-formats-ext | grep -A4 YUYV     # expect 640x480 in the list
```

Build as above, then:

```sh
cd mruby-gpu-examples/example1
$M lowpass.rb                  # one frame from /dev/video0; writes lowpass.png
$M lowpass_loop.rb /dev/video0 100
```

`lowpass.png` is the middle of the camera's picture, blurred, in viridis: dark blue where the picture is dark, yellow where it is bright.

`lowpass.rb` opens `/dev/video0`, as the grant's code does. If the camera is another device, `lowpass_loop.rb` takes its name.

## On a Mac, with recorded frames

macOS has no V4L2, so `GPU::Camera.open` raises there, and `lowpass_file.rb` reads frames from a file instead. Vulkan runs on MoltenVK:

```sh
brew install vulkan-loader vulkan-headers molten-vk glslang
```

Build as above, then:

```sh
cd mruby-gpu-examples/example1
$M make_frames.rb              # writes frames_640x480.yuyv (4 frames, 2.4 MB)
$M lowpass_file.rb             # writes lowpass.png
$M lowpass_loop.rb frames_640x480.yuyv 100
```

The file is raw YUYV: frame after frame, 640 × 480 × 2 bytes each, with no header. A recording from a real camera works the same way (`v4l2-ctl --stream-to`, or `ffmpeg -f rawvideo -pix_fmt yuyv422`; see mruby-gpu-camera's README). This works on Linux too, and it is what CI runs.

## The comparison with NumPy

[lowpass_numpy.py](lowpass_numpy.py) is the same program in NumPy:

```python
img = gray.astype(np.float32)[112:368, 192:448]
f = np.fft.fftfreq(256)
x, y = f.reshape(1, 256), f.reshape(256, 1)
low = np.where(x * x + y * y < 0.01, 1.0, 0.0)
out = np.fft.ifft2(np.fft.fft2(img) * low).real
rgb = colormaps["viridis"](Normalize()(out), bytes=True)[:, :, :3]
```

It needs NumPy and matplotlib, in a virtual environment:

```sh
python3 -m venv .venv && .venv/bin/pip install -r example1/requirements.txt
```

Both programs must read the same frame. With recorded frames that is the same file. With a camera, `lowpass_loop.rb` writes the frame it read: with a third argument, a prefix, it writes the last frame's luma as `<prefix>frame.png` (640 × 480, grey) and the filtered 256 × 256 **before the colormap** as `<prefix>out.f32` (little-endian float32, row after row). `compare.py` reads the frame from either kind of file, runs the NumPy steps on it, and compares:

```sh
$M lowpass_loop.rb /dev/video0 30 cam_          # or frames_640x480.yuyv
python compare.py cam_frame.png --f32 cam_out.f32 --png lowpass.png
```

```
NumPy: min 69.2055, max 174.3822, mean 105.9462
cam_out.f32 against NumPy: largest difference 4.43e-05, root mean square 8.56e-06 (tolerance 0.01): ok
lowpass.png against NumPy and matplotlib: 0 of 65536 pixels differ (allowed: 1% of the pixels, by 1 entry): ok
compare.py: passed
```

### The tolerance

The values are luma, 0 to 255, before and after the filter. Two things are checked:

- **The floats.** The largest absolute difference between the mruby result and NumPy's, over the 65536 values, must be **at most 0.01**, a hundredth of one luma level.
- **The PNG.** Each pixel must have the viridis colour that matplotlib gives for NumPy's result, or the colour one entry away in the colormap's 256. **At most 1 % of the pixels** may be one entry away.

The mruby gems compute in float32 on the GPU, and NumPy's FFT in float64, so the results cannot be equal. What was measured, on the synthetic frames:

| Device | Largest difference | Root mean square | PNG pixels one entry away |
|---|---|---|---|
| Apple M6, MoltenVK (macOS) | 4.4e-05 | 8.6e-06 | 2 of 65536 on frame 0, none on frame 1 |
| lavapipe (LLVM 20.1.2, Ubuntu 24.04, arm64) | 4.2e-05 | 8.6e-06 | none |
| Raspberry Pi 5, V3D, recorded frames | 4.0e-05 | 8.8e-06 | none |

The Raspberry Pi 5 row was measured by the maintainer on 2026-12-12: `lowpass_file.rb` and `lowpass_loop.rb` ran on the Pi, and `compare.py` ran on a Mac on the files they wrote. The PNG of frame 0 also matches the stored reference in every pixel. With a camera it has not been measured yet.

For values near 128, neighbouring float32 numbers are 1.5e-05 apart, so the difference is about three steps of float32. The tolerance is 200 times the measured difference, to leave room for a driver that rounds differently, and still 40 times smaller than one colormap entry (0.4 levels, for a result that spans 100).

A pixel is one entry away when its value lies so close to the border between two colours that the float32 and float64 results fall on different sides. The mask has no such case: `x * x + y * y < 0.01` is `k² + l² < 655.36` for whole numbers `k` and `l`, and no sum of two squares is close to that.

`check.sh` runs these comparisons on frames 0 and 1 of the synthetic file, and also compares the PNG of frame 0 with the stored [reference](reference/frame0_lowpass.png), by the same rule:

```sh
MRUBY=$M PYTHON=$PWD/.venv/bin/python example1/check.sh      # the last line is ALL CHECKS PASSED
```

## Timing

`lowpass_loop.rb` runs the example's lines for each frame inside `GPU.profile`, and prints the number of dispatches, the GPU time (the sum over the dispatches) and the wall time of the frame, the read and the PNG included. The camera, `f` and the fused kernel are made once, before the loop. The first frame also creates the pipelines, so the summary leaves it out. After the frames it prints the profiler's table for the last one.

```
GPU device: Apple M6 (Vulkan)
frame   0:  26 dispatches, 2 waits, GPU     0.236 ms, wall    50.003 ms
frame   1:  26 dispatches, 2 waits, GPU     0.234 ms, wall     7.065 ms
...
frames 1..99: 26 dispatches a frame; GPU median 0.234 ms; wall median 6.969 ms, min 6.646, max 11.875; 143.5 frames/s
dispatch time: GPU time from timestamp queries
```

| Device | Dispatches | GPU time a frame | Wall time a frame | First frame |
|---|---|---|---|---|
| Apple M6, MoltenVK, recorded frames | 26 | 0.23 ms | 7.0 ms (6.6 to 11.9) | 50 ms |
| lavapipe in a container on the same Mac (correctness only) | 26 | 3.3 ms | 10.5 ms (10.0 to 11.1) | 42 ms |
| Raspberry Pi 5, V3D, recorded frames | 26 | 5.7 ms | 31.7 ms (30.5 to 82.7), 31.5 frames a second | |
| Raspberry Pi 5, V3D, USB camera | not measured yet | | | |

GPU and wall times are medians over the frames after the first, with the smallest and largest wall time in brackets: 99 frames on the Mac and on lavapipe, 59 on the Raspberry Pi. The gems were at the commits mruby-gpu-runtime 22a0055, mruby-gpu-narray f23a588, mruby-gpu-kernel 0ee0e1b, mruby-gpu-camera 96c0e49 and mruby-gpu-image 6539cbe.

The Raspberry Pi 5 row was measured by the maintainer on 2026-12-12, with `lowpass_loop.rb frames_640x480.yuyv 60`. In its last frame the GPU spent 1.53 ms on `fft2`, 1.55 ms on `ifft2`, 1.24 ms on the colormap, 0.53 ms on the cast, 0.33 ms on the multiplication, 0.23 ms on the fused mask, 0.16 ms each on the slice and on `real`, and 0.07 ms on the reshapes; the four transfers (768,000 bytes) took 2.26 ms. Before mruby-gpu-runtime#25 and mruby-gpu-narray#30 and #31 were merged, the same run took 42 dispatches, 88.4 ms of GPU time and 117.2 ms of wall time a frame, 8.5 frames a second.

The 26 dispatches are 1 cast, 1 slice, 9 for `fft2`, 2 reshapes, 1 for the fused mask, 1 multiplication, 9 for `ifft2`, 1 for `real` and 1 for the colormap. They run in two batches: `out.colormap` without limits takes them from the data, which reads `out` back, and `write_png` reads the colours.

Most of the wall time is on the host, not on the GPU: reading `out` back to find the colormap's limits, and encoding the PNG. `out.colormap(vmin: 0, vmax: 255)` would leave one batch, and a program that shows frames instead of saving them would not encode. With a camera, a frame also waits for the camera: `read_gray` returns the newest frame, 33 ms apart at 30 frames a second.

**No `GC.start` in the loop.** Every frame makes new arrays, and mruby's GC does not know how much device memory an array holds, so a long loop used to run out of device memory on a Raspberry Pi unless it called `GC.start` after every frame. [mruby-gpu-runtime#25](https://github.com/yujiteshima/mruby-gpu-runtime/pull/25) made that unnecessary: the runtime now frees unreachable buffers before device memory runs out. `lowpass_loop.rb` has no `GC.start`, and 3000 frames run on the Mac with a steady time a frame.

## The Spinel form

[Spinel](https://github.com/matz/spinel) compiles the same Ruby code ahead of time into native binaries with no VM. [`spinel/`](spinel/) packages Example 1 as a Spinel application with a precompiled AOT kernel table ([`spinel/native/gpu_kernel_aot_table.c`](spinel/native/gpu_kernel_aot_table.c)), so the resulting binaries need neither an mruby VM nor `glslangValidator` at run time. The design is mruby-gpu-runtime's [`docs/spinel.md`](https://github.com/yujiteshima/mruby-gpu-runtime/blob/main/docs/spinel.md).

> **Dependency status:** `mruby-gpu-runtime` and `mruby-gpu-narray` are on `main`, while the Spinel bindings for `kernel`, `image`, and `camera` are pinned in [`spinel/spin.toml`](spinel/spin.toml) to their open PR branches until they merge:
> - `mruby-gpu-kernel#29`: `yujiteshima/kernel-spinel-mrbgpu-86` (`7f7812c6e30eda4a89a76ce90e80ba1a6473acd2`)
> - `mruby-gpu-image#15`: `yujiteshima/image-spinel-mrbgpu-87` (`95972d89c1a5f865f7eddae955d4fde2b50e9b8d`)
> - `mruby-gpu-camera#11`: `yujiteshima/camera-spinel-mrbgpu-90` (`3eeb0fe423ab33e45c4741e47b6a73cb4cfcc371`)

### Files and differences from the mruby scripts

| Spinel entry | Ruby code | Differences from the mruby script |
|---|---|---|
| [`spinel/bin/lowpass.rb`](spinel/bin/lowpass.rb) | `require`s the packages, then `require_relative "../../lowpass"` | None: runs the six grant lines in [`lowpass.rb`](lowpass.rb) unchanged. |
| [`spinel/bin/lowpass_file.rb`](spinel/bin/lowpass_file.rb) | `require`s the packages, then `require_relative "../../lowpass_file"` | None: runs [`lowpass_file.rb`](lowpass_file.rb) unchanged. |
| [`spinel/bin/lowpass_loop.rb`](spinel/bin/lowpass_loop.rb) | Standalone copy of the loop | Adds the three `require` lines and measures frame wall time with `GPU::Camera.now` instead of `GPU.profile`, because `mruby-gpu-runtime`'s Spinel binding does not have `GPU.profile` yet. Per-dispatch GPU times, wait counts, and `prof.table` are omitted. |
| [`spinel/bin/twin.rb`](spinel/bin/twin.rb) | `require`s the packages, then `require_relative "../../twin"` | None: runs [`twin.rb`](twin.rb) unchanged. |

### AOT kernel table

Example 1 uses one fused kernel (`2:bb`). [`spinel/native/gpu_kernel_aot_table.c`](spinel/native/gpu_kernel_aot_table.c) holds its SPIR-V, compiled with glslang 16.6.0, and [`spinel/gpu_kernel_aot.h`](spinel/gpu_kernel_aot.h) is the copy of `mruby-gpu-kernel`'s `src/core/gpu_kernel_aot.h` required by `spin` (`spin` compiles package C with `-I` of the package root alone).

To regenerate the table after changing a kernel (with an mruby built with `mruby-gpu-kernel` and Ruby 3.3+ for Prism):

```sh
example1/spinel/make_table.sh /path/to/bin/mruby /path/to/mruby-gpu-kernel
```

The table overrides the kernel core's weak empty default, so the Spinel binaries run with `GPU_KERNEL_AOT=strict` and no `glslangValidator` on `PATH`.

### Build and twin test

With Spinel (pinned at `4aba5e87db417f0a2dfc85a9422798738163a916`, built with Ruby 3.4+ for Prism):

```sh
(cd example1/spinel && spin build)
STRICT_MRUBY=1 MRUBY=$M SPINEL_BIN_DIR=$PWD/example1/spinel/build/bin \
  PYTHON=$PWD/.venv/bin/python example1/spinel/check_twin.sh
```

`check_twin.sh` runs both forms on the synthetic frames with the Spinel binaries under `GPU_KERNEL_AOT=strict` and `PATH=/nonexistent GLSLANG=/nonexistent/glslangValidator`, checks that `out.f32`, the PNGs, `last_frame.png`, and `twin.rb` stdout match byte-for-byte with `cmp`/`diff`, and verifies the outputs against NumPy and `reference/frame0_lowpass.png` with `compare.py`. CI runs this on `ubuntu-24.04` (x86_64) and `ubuntu-24.04-arm` (arm64) on Mesa lavapipe, including a second pass with `GPU_CORE_GC_STRESS=1`, and checks `ldd` and binary sizes.

### When to use which form

- **Use the mruby script** while prototyping, debugging, or iterating on the device: you edit a `.rb` file and run it again immediately with no native recompile, and `GPU.profile` is available for per-dispatch GPU timing and Chrome traces.
- **Use the Spinel binary** when shipping a fixed program: it is a single native executable with no VM and no `glslangValidator` run-time dependency (only the C library, `libm`, and the Vulkan loader `libvulkan`). Changing the Ruby code requires rebuilding (or `spin pack` + `make` on a target such as Raspberry Pi 5 whose system Ruby lacks Prism).

| Metric | mruby script | Spinel binary |
|---|---|---|
| Edit-to-run on device | Edit script and run (no rebuild) | Rebuild (`spin build`, or `spin pack` + `make` on Pi 5) |
| Run-time dependencies | `mruby` binary, `libvulkan`, `glslangValidator` (unless built with `GPU_KERNEL_TABLE` / `GPU_KERNEL_PRECOMPILE`) | Single native binary, `libvulkan` (no VM, no `glslangValidator` with AOT table) |
| `GPU.profile` | Yes | Not yet |
| Frame time (Raspberry Pi 5, V3D) | 31.7 ms wall (5.7 ms GPU), recorded frames (see [Timing](#timing)) | not measured yet |
| Start-up time (Raspberry Pi 5, V3D) | not measured yet | not measured yet |
| Binary size (Raspberry Pi 5, V3D) | not measured yet | not measured yet |
| Edit-to-run time (Raspberry Pi 5) | not measured yet | not measured yet |
| Frame time (Apple M6, MoltenVK) | 7.0 ms wall (0.23 ms GPU), recorded frames (see [Timing](#timing)) | not measured yet |
| Start-up time (Apple M6, MoltenVK) | not measured yet | not measured yet |
| Binary size (Apple M6, MoltenVK) | not measured yet | not measured yet |
| Edit-to-run time (Apple M6) | not measured yet | not measured yet |

## Verified on

- **macOS**, Apple M6 through MoltenVK, mruby 3.4.0 and 4.0.0: `check.sh` passes, with recorded frames.
- **Linux arm64**, Mesa lavapipe, mruby 3.4.0 and 4.0.0: `check.sh` passes, with recorded frames. CI runs this on x64 and arm64.
- **Spinel form (CI, Mesa lavapipe x86_64 and arm64)**: pending CI; Raspberry Pi 5 and Apple M6 measurements are pending.
- **Raspberry Pi 5**, V3D, with recorded frames (the maintainer, 2026-12-12): the result matches NumPy within the tolerance, and the PNG of frame 0 matches the stored reference.
- **With a camera**: not run yet.
