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
| [profile_frame.rb](profile_frame.rb) | The loop's frame with the clocks read between its steps: where the time of a frame goes. |
| [profile/](profile) | For `profile_frame.rb`: a small gem with the clocks and a stack sampler, the build that has it, and `report.py`, which reads the samples. |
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

## Where a frame's time goes on the Raspberry Pi 5

Of a frame's 31.9 ms, the GPU works for 5.8 ms. This is where the rest goes, measured on 2026-12-12 with recorded frames.

**In short:** 26.0 ms of a frame are CPU time and 6.1 ms are waiting, nearly all of it for the GPU. Of the CPU time, **0.02 ms is Ruby code (0.06 % of the frame)**, and the rest is C: 20.0 ms the PNG encoder, 4.2 ms creating and freeing device buffers in the kernel, 1.6 ms the colormap's search for its limits. Compiling the Ruby code ahead of time could save at most those 0.02 ms.

### The breakdown

| Step | Wall | CPU | Waiting | Ruby | C | GC |
|---|---|---|---|---|---|---|
| `GPU.profile` starts | 0.01 | 0.01 | | 0.000 | 0.00 | 0.06 |
| `cam.read_gray` | 0.82 | 0.81 | | 0.002 | 0.79 | 0.00 |
| `GPU::SFloat.cast(frame)` | 0.72 | 0.72 | | 0.001 | 0.80 | 0.08 |
| `[112...368, 192...448]` | 0.18 | 0.18 | | 0.001 | 0.16 | 0.09 |
| `img.fft2` | 0.44 | 0.44 | | 0.001 | 0.43 | 0.02 |
| `f.reshape`, twice | 0.14 | 0.14 | | 0.002 | 0.13 | 0.18 |
| `low.(x, y)` | 0.18 | 0.18 | | 0.001 | 0.22 | 0.12 |
| `*` | 0.31 | 0.31 | | 0.001 | 0.38 | 0.00 |
| `.ifft2` | 0.41 | 0.41 | | 0.000 | 0.36 | 0.00 |
| `.real` | 0.17 | 0.17 | | 0.000 | 0.22 | 0.09 |
| `out.colormap` | 6.89 | 2.16 | 4.70 | 0.006 | 2.40 | 0.11 |
| `.write_png("lowpass.png")` | 21.82 | 20.44 | 1.29 | 0.004 | 20.74 | 0.01 |
| `GPU.profile` ends | 0.02 | 0.02 | | 0.001 | 0.01 | 0.04 |
| **A frame** | **32.27** | **26.04** | **6.06** | **0.020** | **26.63** | **0.78** |

All in milliseconds. Wall, CPU and waiting are medians over 199 frames, from clocks read between the steps; waiting is wall time less CPU time. Ruby, C and GC split the CPU time by the stack samples of another run of 2000 frames, and are means, so a column of them adds up to the mean CPU time of a step, not to its median. The mean is larger where a step sometimes runs a GC: a frame's CPU time is 26.0 ms by the median and 27.5 ms by the mean.

- **Ruby** is the interpreter running the program's and the gems' Ruby code, with the C of mruby's own classes that this code calls. A frame has 0.020 ms of it: 0.07 % of its CPU time, and 0.06 % of the 31.9 ms. That number rests on about 160 samples. The loop's own Ruby code between two frames adds 0.01 ms.
- **C** is a gem's C function and everything it calls: mruby's API, libc, the Vulkan driver and the kernel.
- **GC** is a collection, whoever started it. The collector's own code takes 0.01 ms. The rest is `gpu_buffer_free`, which gives device memory back to the kernel, and would be there without the GC.
- **Waiting** is for the GPU, in the driver's `ioctl` (5.65 ms by the samples), and for the file: opening `lowpass.png` for writing blocks for 0.47 ms on average.
- The process's other threads, which are the driver's, use 0.38 ms of CPU time a frame.
- A fifth of the thread's CPU time (20 %) is spent in the kernel.

What the C time is, by the samples (ms a frame, means):

| | |
|---|---|
| The PNG encoder: matching and coding 13.9, choosing and applying the row filters 5.9, the CRC 0.2 | 20.0 |
| Creating device buffers (`gpu_buffer_create_bytes`, in the kernel) | 2.9 |
| Freeing them (`gpu_buffer_free`, in the kernel, from the GC): 0.74 inside a frame and 0.51 between two | 1.25 |
| The colormap's search for the smallest and largest value, on the host | 1.6 |
| Submitting the two batches (in the kernel) | 0.5 |
| Reading the frame from the file 0.42, and taking its luma 0.11 | 0.5 |
| Opening, writing and closing `lowpass.png` | 0.4 |
| Mapping and unmapping buffers | 0.3 |
| Copying the colours out of the mapped buffer | 0.2 |
| The driver's code outside the kernel | 0.08 |
| mruby's API, called from the gems (arguments, constants, objects) | 0.02 |

### How it was measured

[profile_frame.rb](profile_frame.rb) runs the frame of `lowpass_loop.rb` with each call as a statement of its own, and calls `FrameProfile.mark` between them. A mark reads `CLOCK_MONOTONIC`, the thread's CPU clock and the process's CPU clock. These are in a small gem, [profile/](profile), because mruby has only `Time`. With an mruby that lacks the gem, the script uses `Time.now` and prints wall times only.

The same gem has a sampler, since the Pi has no `perf`. A timer interrupts the thread every 250 µs of wall time, and the handler stores the current step, the two clocks, and the stack: the program counter, the link register, and the return addresses of the frame records. The build has frame pointers for that (`-fno-omit-frame-pointer`), at mruby's usual `-O3`. [profile/report.py](profile/report.py) names each address from the binary's symbols and debug information, and gives each sample an owner by walking from the program counter outwards, up to the first `mrb_vm_exec`: GC if a function of `gc.c` is on the way, else C if a gem's function is, else Ruby. A sample weighs the CPU time since the sample before it, so a sample taken while the thread was blocked weighs nothing. The 2000 frames gave 265,578 samples, none dropped, and every walk reached the interpreter.

```sh
(cd mruby && MRUBY_CONFIG=$PWD/../mruby-gpu-examples/example1/profile/build_config.rb rake -j4)
cd mruby-gpu-examples/example1
$M profile_frame.rb 200                                       # the clocks only
$M profile_frame.rb 2001 samples=long.samples every=250
python3 profile/report.py long.samples $M --frames 2000
```

**The overhead**, as the median wall time of a frame, each the median of five runs of 200 frames that took turns:

| | ms a frame |
|---|---|
| `lowpass_loop.rb`, the plain build (the baseline) | 31.88 (31.74 to 31.91) |
| `lowpass_loop.rb`, the build with the gem and frame pointers | 31.92 |
| `profile_frame.rb` with `Time.now`, the plain build | 32.05 |
| `profile_frame.rb`, the clocks | 32.27 |
| `profile_frame.rb`, the clocks and the sampler | 32.95 |
| `profile_frame.rb noprofile`: the clocks, no `GPU.profile` | 31.82 |

So the clocks add 0.4 ms to a frame (1.2 %), and the sampler 0.7 ms more (2.1 %). The steps of the table add up to 32.27 ms where the loop without them takes 31.88 ms. The baseline is 0.2 ms above the 31.7 ms of the table in "Timing", which was measured with mruby-gpu-kernel 0ee0e1b; the difference is within what two runs differ by. `GPU.profile` itself costs about 0.45 ms a frame.

The load average was 0.3 to 1.1 during the runs, from the runs themselves. No other job ran on the Pi.

**The commits measured:** mruby 4.0.0 (831da26), mruby-gpu-runtime 22a0055, mruby-gpu-narray f23a588, mruby-gpu-kernel fc93893, mruby-gpu-camera 96c0e49, mruby-gpu-image 6539cbe, with GCC 13.3.0 on Ubuntu 24.04 (kernel 6.8.0-1068-raspi) and V3D 7.1.10.2.

Limits of the method:

- The steps are separate statements here and one expression in `lowpass.rb`. The calls and their order are the same.
- libc's functions are named by the nearest exported symbol, which is right for the system calls and a guess for the rest.
- The kernel's time is seen only as the `ioctl` or `read` that entered it.

### What could make a frame faster

Each estimate is against the 31.9 ms of a frame. The first six were measured, with a variant of `profile_frame.rb` (three runs of 300 frames) or with the encoder alone; the others are read from the table.

| Change | Estimate | How it was found |
|---|---|---|
| Do not encode a PNG for every frame (show the frame, or keep the colours) | **−17.3 ms** (14.7 ms a frame) | Measured: `GPU.sync` in place of `write_png`. It is less than the step's 21.8 ms, because the wait for the GPU then grows from 6.0 to 8.4 ms. |
| The encoder without the trial of five row filters, with the filter None for every row | **about −9 ms** | Measured on the encoder alone, on the colours of frame 0: 17.0 ms becomes 8.2 ms, and the file 58,760 bytes where it was 69,806. For this picture the filter that the trial picks is worse than none. |
| The encoder with a shorter search for matches (8 candidates where it tries 48) | about −6 ms | Measured the same way: 10.7 ms, and a file 12 % larger. With the filter Sub alone as well: 6.8 ms. zlib at level 1 takes 3.2 ms for the same rows, as a mark of what is possible. |
| Reuse device buffers in the runtime where it now creates and frees one for each result | **up to −4.2 ms** | From the samples: 2.9 ms creating and 1.25 ms freeing. It would also remove the slow frames described below. |
| Give the colormap its limits (`out.colormap(vmin: 0, vmax: 255)`), or find them on the GPU | −2.2 ms | Measured without the PNG: 14.7 ms becomes 12.5 ms. With the PNG the frame becomes 5.6 ms faster, but 4 ms of that is the encoder, which has an easier picture when the colours span less. |
| Do host work while the GPU works: submit the next frame's dispatches before encoding this one | up to −6 ms | The thread waits 6.1 ms a frame. It needs a read that does not wait. |
| Run without `GPU.profile` | −0.45 ms | Measured: `noprofile`. |
| Do not write the file (`encode_png`) | −0.4 ms | Measured; −0.8 ms by the mean, as the open sometimes blocks. A file on tmpfs gains 0.1 ms. |
| Compile the Ruby code ahead of time | at most −0.02 ms | The Ruby column of the table. |

The changes to the encoder change the bytes of the file, which mruby-gpu-image's tests compare with stored references.

### What was not expected

- **Ruby is not where the time goes.** A frame runs about 15 calls, and the interpreter needs 20 µs for them.
- **One frame in about 31 takes 40 ms longer.** The runtime starts a GC when enough device memory is held by unreachable buffers, and that GC frees some hundreds of buffers at once, each with a call into the kernel. The time lands in whichever step creates a buffer at that moment. It is why a frame's mean (34.2 ms) is above its median (32.3 ms), and why the slowest frames of a run take 70 ms or more.
- **Creating a buffer costs more than recording dispatches.** `cast` records one dispatch and takes 0.72 ms, because its result is the largest buffer of the frame (640 × 480 floats, 1.2 MB). `fft2` records nine dispatches and takes 0.44 ms.
- **The profiler's "transfers" are mostly not copies.** A transfer runs from mapping a buffer to unmapping it, so the 2.2 ms of the four transfers hold the colormap's search for its limits (1.6 ms), which reads the mapped buffer in place.
- **The trial of the row filters costs 6 ms and makes the file larger**, for this picture.
- **Without the PNG the wait for the GPU grows** from 6.0 to 8.4 ms a frame. The cause was not measured. The CPU's governor is `ondemand`, so a thread that mostly waits may run at a lower clock.
- **Some frames wait for the file**, one of them for 80 ms. By the samples the thread is then blocked in opening `lowpass.png` for writing. Why the open blocks was not measured; the kernel may still be writing the frame before.

## Verified on

- **macOS**, Apple M6 through MoltenVK, mruby 3.4.0 and 4.0.0: `check.sh` passes, with recorded frames.
- **Linux arm64**, Mesa lavapipe, mruby 3.4.0 and 4.0.0: `check.sh` passes, with recorded frames. CI runs this on x64 and arm64.
- **Raspberry Pi 5**, V3D, with recorded frames (the maintainer, 2026-12-12): the result matches NumPy within the tolerance, and the PNG of frame 0 matches the stored reference.
- **With a camera**: not run yet.
