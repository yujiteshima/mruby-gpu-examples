# Example 3: a fan's rotation, by a camera and by a single-point LiDAR

A camera and a PONO TSD20 LiDAR look at the same turning fan. The camera sees a region of the picture get brighter and darker as the blades pass; the LiDAR sees the distance along its beam get shorter and longer. Both are periodic, so each sensor gives the fan's speed on its own, and the two have to agree:

```ruby
frame = cam.read_gray                                    # mruby-gpu-camera: GPU::UInt8 [h, w]
camera.add(cam.timestamp, frame[y0...y1, x0...x1].mean)  # mruby-gpu-narray, on the GPU

tsd.pump                                                 # picoruby-pono_tsd: what the serial port has
while (mm = tsd.parser.pop_distance)
  lidar.add(tsd.parser.last_time, mm)
end

grid = values.interp(512, 0.0, 1 / 100.0, times)         # picoruby-dsp: one time base for both
lag  = camera_grid.lag(lidar_grid, max_lag)

spectra = (x * GPU.hanning(512)).rfft(axis: 1).abs       # mruby-gpu-narray: both at once, on the GPU
```

> **No real camera and no real LiDAR has been used yet.** Everything measured below comes from synthetic recordings. See [Pending hardware verification](#pending-hardware-verification).

## How the gems work together

| Step | Gem | What it does here |
|---|---|---|
| 1. Brightness | [mruby-gpu-camera](https://github.com/yujiteshima/mruby-gpu-camera), [mruby-gpu-narray](https://github.com/yujiteshima/mruby-gpu-narray) | `read_gray` puts the luma of a frame into GPU memory, and `cam.timestamp` says when it was taken. The region is cut out and averaged on the GPU; only the mean comes back. |
| 2. Distance | [picoruby-pono_tsd](https://github.com/yujiteshima/picoruby-pono_tsd) | `TSD::Parser` finds the 4-byte measurements (`5C`, low byte, high byte, `~(low + high) & 0xFF`) in the serial stream, skips garbage, and gives each one a time. One that is out of range (50000) repeats the distance before it. |
| 3. Alignment | [picoruby-dsp](https://github.com/yujiteshima/picoruby-dsp) | `interp` puts both series on one grid of times, `remove_mean!` takes out their means, and `lag` and `xcorr` find how far one is behind the other. |
| 4. Spectra | mruby-gpu-narray | Hann window, FFT, magnitudes and the strongest bin of both series, on the GPU. Then the same for the LiDAR alone, to see whether the fan is too fast for the camera. |
| Below all | [mruby-gpu-runtime](https://github.com/yujiteshima/mruby-gpu-runtime) | Vulkan buffers, batches and `GPU.profile`. |

Neither sensor gem knows the other. What joins them is the clock: `GPU::Camera#timestamp` and `TSD.now` are both seconds on `CLOCK_MONOTONIC`.

## When do the two agree?

**The camera and the LiDAR agree when their frequencies are at most 0.25 Hz apart and their speeds at most 5.0 rpm.** With three blades that is the same thing: `rpm = passes a second / 3 * 60`. Otherwise `fan_rpm.rb` says why, and ends with exit status 1.

0.25 Hz is 1.3 bins of the FFT. On the synthetic recordings below, the two are 0.0003 Hz apart; the rest is room for what a real fan and a real camera do, such as a speed that changes a little during the 5 seconds.

### How fast may the fan turn?

A camera cannot follow blades that pass more often than half its frame rate (the Nyquist limit). It shows a slower speed instead.

| | Limit | 3 blades | 5 blades | 1 pass a turn |
|---|---|---|---|---|
| Camera at 30 fps | 15 passes/s | 300 rpm | 180 rpm | 900 rpm |
| Camera at 60 fps | 30 passes/s | 600 rpm | 360 rpm | 1800 rpm |
| TSD20 at 200 Hz | 100 passes/s | 2000 rpm | 1200 rpm | 6000 rpm |

**The two can also agree on a speed that is wrong.** Above the camera's limit, the LiDAR's series on the grid can show the same false speed: a fan at 1600 rpm looks like 400 rpm to both, within 0.004 Hz. There are three reasons:

- The grid is coarser than the LiDAR: at 100 Hz, 80 passes a second look like 20.
- The serial port is read at the camera's pace, which leaves a trace of the frame rate in the times of the distances.
- The distances have overtones, at two, three and more times the passes a second. Those beyond the LiDAR's own limit show up at a lower frequency, and at some speeds that is exactly the one the camera shows.

So the script asks the LiDAR alone. The distances as they came, without the grid and without their times, are evenly spaced by the sensor's own clock. The script averages the spectra of short stretches of them, and compares the strongest line above the camera's limit with the strongest below it. If the one above is at least 0.8 times as strong, it refuses: `it may be too fast for this camera`.

How well does that work? How long a real TSD20 looks for one distance is not known here, so these sweeps have both: the average of all 5 ms, and only a moment, which leaves far more overtones. All fans were too fast for the camera (30 and 60 fps, 304 to 1985 rpm, noise as in `noisy_270rpm`; the sweeps are not part of `check.sh`):

| One distance is | Blades cover this much of the circle | Recordings | Camera and LiDAR agree on a wrong speed | Accepted by the script |
|---|---|---|---|---|
| an average | 35 % | 76 | 22 | **0** |
| a moment | 20, 35 or 50 % | 315 | 84 | **0** |
| a moment | 5 or 10 % | 210 | 50 | **1** |
| a moment, at the speeds where an overtone meets the camera's false speed | 25, 35 or 50 % | 432 | 188 | **0** |
| the same | 15 or 20 % | 288 | 226 | **9** |

**So both the blades and the gaps between them should cover a quarter of the circle or more.** Narrow ones have overtones almost as strong as the fan's own line. A wrong speed can then slip through, and a fan that is slow enough can be refused.

All this works up to the LiDAR's own limit, the last row of the first table. Beyond it the LiDAR is fooled as well, and nothing is left to notice: 3800 rpm with three blades can be reported as 200.

### The steps in detail

- **Times are made relative before they become float32.** `DSP::Buffer` holds float32. After ten days of uptime a float32 cannot tell times closer than 62 ms apart, so the start of the shared time is subtracted first, in double precision.
- **The grid** is 512 times at 100 Hz, inside the time both sensors were on: 5.12 s, or 0.195 Hz a bin. The bins depend only on those 5.12 s: `--n 256 --rate 50` has the same ones and gives the same rpm. 100 Hz is the default because at 50 Hz a pass at 13.5 Hz is only 3.7 steps long, which makes the lag coarser. Linear interpolation lowers a peak close to the camera's limit (to 84 % at 13.5 Hz and 60 fps, to 49 % at 30 fps) but does not move it.
- **The lag** says how much later a blade reaches the region than the beam. The distance falls when a bright blade raises the brightness, so its sign is turned first (`--blade dark` for blades that are darker than what is behind them). Nothing tells one blade from the next, so the lag is the one within half a pass. The correlation has a peak every pass, and `DSP::Buffer#lag` returns `nil` when the largest is at the end of the range it searches; the range is then widened.
- **The lag is good to 5 ms, one LiDAR period.** The serial port is read once per frame, so a distance waits up to 5 ms before it gets its time, 2.5 ms on average. That is why the lags below are about 2.5 ms too small.
- **The peak** is the strongest bin between 1 Hz (below that, the light of the room changes) and half the frame rate, refined with the parabola through it and its two neighbours. With a Hann window that leaves an error of about 0.01 Hz. A peak less than 5 times the mean of its band is not taken for a fan: noise alone reaches 2 to 3, and stayed below 4.5 in 40,000 tries.
- **The LiDAR alone** is cut into stretches of 256 distances, each from the middle of the one before, and the magnitudes of their FFTs are averaged. One long FFT would be finer, but a lost distance shifts all the ones after it, and that smears the fast lines first.

## The files

| | |
|---|---|
| [fan_rpm.rb](fan_rpm.rb) | The example: from a recording, or from the devices. |
| [make_fixtures.rb](make_fixtures.rb) | Writes the synthetic recordings into `fixtures/` (ignored by git). Runs with mruby or ruby, and gives the same bytes with both. |
| [fan_rpm_numpy.py](fan_rpm_numpy.py) | The same steps in NumPy, from the raw files: its own YUYV and TSD20 reader, none of the gems. |
| [compare.py](compare.py) | Compares the results of the two with each other and with the truth. |
| [check.sh](check.sh) | Runs all of it, also with `GPU_CORE_GC_STRESS=1`, and ends with `ALL CHECKS PASSED`. CI runs it. |
| [build_config.rb](build_config.rb) | Builds mruby with the five gems. |
| [requirements.txt](requirements.txt) | Python dependency (`numpy>=1.26`). |

## Build

Example 3 needs mruby 3.4 or 4.0, the five gems and Vulkan:

```sh
git clone https://github.com/yujiteshima/mruby-gpu-examples.git
git clone --depth 1 --branch 4.0.0 https://github.com/mruby/mruby.git
(cd mruby && MRUBY_CONFIG=$PWD/../mruby-gpu-examples/example3/build_config.rb rake -j4)
M=$PWD/mruby/build/host/bin/mruby
```

All gems track `main`. picoruby-dsp clones CMSIS-DSP during the first build; set `CMSIS_DSP_PATH` to use a checkout you have. To build against local checkouts of the gems, set `MRUBY_GPU_GEMS=/path/to/checkouts`.

## Run and compare with NumPy

```sh
python3 -m venv .venv && .venv/bin/pip install -r mruby-gpu-examples/example3/requirements.txt
MRUBY=$M PYTHON=$PWD/.venv/bin/python mruby-gpu-examples/example3/check.sh
```

Or one recording:

```sh
cd mruby-gpu-examples/example3
$M make_fixtures.rb
$M fan_rpm.rb --recording fixtures/noisy_270rpm --out out/noisy --profile
```

```
camera: 13.4939 Hz = 269.88 rpm (bin 69, 50.9 times the mean of its band)
lidar: 13.4942 Hz = 269.88 rpm (bin 69, 29.3 times the mean of its band)
lidar alone, at its own 199.2 Hz: 13.4556 Hz = 269.11 rpm (bin 17, 18.5 times the mean of its band)
alignment: a blade reaches the region 17.54 ms before the beam (-1.754 grid steps), correlation 0.5004
agreement: 0.0003 Hz, 0.005 rpm apart (tolerance 0.25 Hz and 5.0 rpm): ok
```

`--out` writes `result.json`, both series (`camera_series.csv`, `lidar_series.csv`), the grid (`aligned.npy`) and the spectra (`spectrum.npy`). In the arrays row 0 is the camera and row 1 the LiDAR.

## The synthetic recordings

A recording is what a run with real devices would have left behind: raw YUYV frames, the bytes from the serial port, and a log of when they were read. `recording.csv` says how to read them. `truth.json` has the speed they were made for; only `compare.py` reads that.

| Recording | Fan (3 blades) | LiDAR starts | Lag | What else |
|---|---|---|---|---|
| `clean_180rpm` | 180 rpm, 9.0 Hz | 0.25 s after the camera | +20 ms | nothing |
| `noisy_270rpm` | 270 rpm, 13.5 Hz | 0.18 s before the camera | −15 ms | noise in both, light that changes more than the blades do, 24 distances out of range, 51 garbage bytes, 4 corrupted measurements, one late read, a clock that has run for ten days |
| `fast_1600rpm` | 1600 rpm, 80 Hz | 0.1 s after the camera | | too fast for the camera: must be refused |
| `fast_1733rpm` | 1733 rpm, 86.65 Hz | 0.07 s before the camera | | the same, and an overtone of the distances meets the camera's false speed |

All have 360 frames of 64 × 48 at 60 fps and 1200 measurements at 200 Hz. A distance is the average of 5 ms, and in `fast_1733rpm` a moment. The TSD20's bytes go through the driver exactly as live ones do.

They do not model a rolling shutter, automatic exposure, pitched blades, the width of the beam, uneven frame times, or a fan that changes its speed.

`compare.py` checks:

| | Tolerance |
|---|---|
| Both series against NumPy | same samples, times to 1 µs, values to 10⁻⁶ |
| Common grid against NumPy | 5 × 10⁻⁴ of the range of the series |
| Spectra against NumPy | 10⁻⁴ of the largest magnitude |
| Peaks against NumPy | same bin, 10⁻⁴ Hz |
| Lag and correlation against NumPy | 0.01 ms, 10⁻⁴ |
| Too fast or not, against NumPy | same verdict; the ratio of the two lines to 10⁻⁴ of it |
| **Camera against LiDAR** | **0.25 Hz and 5.0 rpm** |
| Each sensor against the truth | 1.0 rpm |
| Lag against the truth | 5 ms |
| A fan that is too fast | the camera and the LiDAR do agree on a wrong speed, the script refuses it, and the LiDAR alone is within 5 rpm of the truth |
| Frames, distances, out of range, skipped bytes | exact |

## Measured results

With `mruby-gpu-runtime` `5ce773c`, `mruby-gpu-narray` `3713ee7`, `mruby-gpu-camera` `d3b67ec`, `picoruby-dsp` `6a44f47` and `picoruby-pono_tsd` `e9693a9`, on the synthetic recordings. Apple M6 (MoltenVK), mruby 4.0.0:

| Recording | Camera | LiDAR | Apart | Lag (truth) | Verdict |
|---|---|---|---|---|---|
| `clean_180rpm` | 179.924 rpm | 179.930 rpm | 0.0003 Hz, 0.006 rpm | +17.58 ms (+20) | agree |
| `noisy_270rpm` | 269.878 rpm | 269.884 rpm | 0.0003 Hz, 0.005 rpm | −17.54 ms (−15) | agree |
| `noisy_270rpm`, 256 × 50 Hz | 269.880 rpm | 269.877 rpm | 0.0002 Hz, 0.003 rpm | −18.28 ms (−15) | agree |
| `fast_1600rpm` | 399.833 rpm | 399.764 rpm | 0.0035 Hz, 0.070 rpm | | refused: the LiDAR alone gives 1598.4 rpm |
| `fast_1733rpm` | 532.893 rpm | 533.889 rpm | 0.0498 Hz, 0.996 rpm | | refused: the LiDAR alone gives 1732.5 rpm |

mruby 3.4.0 gives the same numbers. In a sweep with the settings of `noisy_270rpm` over 45 speeds, 40 to 280 rpm at 30 fps and 40 to 569 rpm at 60 fps, all 45 were accepted. The two sensors were at most 0.009 Hz apart, and each at most 0.3 rpm from the truth.

Against NumPy, the worst over all cases, and the times with `--profile`. Every recording is the same amount of work. The times are the fastest of 33 runs on the Apple M6, which was busy with other work, and the fastest of four in one CI run on lavapipe:

| Device | Spectra | Peaks | Lag | Reading 360 frames | Spectra and peaks |
|---|---|---|---|---|---|
| Apple M6, MoltenVK (macOS) | 7.8e-06 | 2.3e-07 Hz | 7.9e-06 ms | 720 dispatches, 3.0 ms GPU, 93 ms wall | 44 dispatches, 0.12 ms GPU, 13 ms wall |
| lavapipe x86_64 (CI) | 7.9e-06 | 2.2e-07 Hz | 8.1e-06 ms | 720 dispatches, 32 ms GPU, 90 ms wall | 44 dispatches, 5.3 ms GPU, 36 ms wall |
| lavapipe arm64 (CI) | 7.8e-06 | 2.3e-07 Hz | 7.9e-06 ms | 720 dispatches, 47 ms GPU, 138 ms wall | 44 dispatches, 7.6 ms GPU, 45 ms wall |
| Raspberry Pi 5 (V3D) | not measured yet | not measured yet | not measured yet | not measured yet | not measured yet |

Wall times include building the GPU pipelines. The values of both series are the same as NumPy's, at the same times to a nanosecond.

## Run it on a Raspberry Pi 5

You need a USB camera that gives uncompressed YUYV, a PONO TSD20 on a USB serial adapter (3.3 V), and a fan slow enough for the camera ([table above](#how-fast-may-the-fan-turn)). `mruby-gpu-camera` does not set a frame rate: the camera runs at the one its driver chooses, often 30 fps.

```sh
sudo apt install -y build-essential bison ruby rake git python3-venv \
  libvulkan-dev mesa-vulkan-drivers v4l-utils
sudo usermod -aG dialout "$USER"      # for /dev/ttyUSB0; then log in again

W=~/fan && mkdir -p $W && cd $W
git clone https://github.com/yujiteshima/mruby-gpu-examples.git
git clone --depth 1 --branch 4.0.0 https://github.com/mruby/mruby.git
(cd mruby && MRUBY_CONFIG=$W/mruby-gpu-examples/example3/build_config.rb rake -j4)
M=$W/mruby/build/host/bin/mruby
GEMS=$W/mruby/build/repos/host
```

First without the devices, then each device alone:

```sh
python3 -m venv .venv && .venv/bin/pip install -r mruby-gpu-examples/example3/requirements.txt
MRUBY=$M PYTHON=$W/.venv/bin/python mruby-gpu-examples/example3/check.sh   # ALL CHECKS PASSED

v4l2-ctl -d /dev/video0 --list-formats-ext | grep -A4 YUYV                 # 640x480 must be there
$M $GEMS/mruby-gpu-camera/examples/capture.rb /dev/video0 640 480 60       # frames/s; writes capture.pgm
$M $GEMS/picoruby-pono_tsd/example/device_check.rb /dev/ttyUSB0            # last line: DEVICE CHECK OK
```

Point the beam through the blades at a wall or a board that the sensor can still reach: where nothing is in range, the distance before it is repeated, and the blades disappear. Light the fan with daylight or a lamp that does not flicker. In `capture.pgm`, choose a region between the hub and the tips that one blade covers at a time. Then, with your own region (rows `Y0` to `Y1 - 1`, columns `X0` to `X1 - 1`) and number of blades:

```sh
$M mruby-gpu-examples/example3/fan_rpm.rb --camera /dev/video0 --lidar /dev/ttyUSB0 \
  --size 640x480 --roi 200,280,400,480 --blades 3 --duration 10 --out live --profile
```

It sets the TSD20 to 200 Hz, lets the camera settle for a second, reads both sensors for `--duration` seconds, and writes files only after that. When it refuses a fan as too fast, the line `lidar alone` usually gives the real speed: within 1 % in 712 of the 718 fast recordings above whose blades cover a quarter of the circle or more.

If the lag matters, look at the serial adapter. One with an FTDI chip hands its bytes over every 16 ms unless told otherwise, and the lag is then 10 to 12 ms too small instead of 2.5 (simulated). `echo 1 | sudo tee /sys/bus/usb-serial/devices/ttyUSB0/latency_timer` makes that 1 ms. The speeds do not change.

To check the result with NumPy, from the series the script wrote:

```sh
.venv/bin/python mruby-gpu-examples/example3/fan_rpm_numpy.py --series live --out live_numpy
.venv/bin/python mruby-gpu-examples/example3/compare.py live live_numpy
```

## Pending hardware verification

**A real camera and a real TSD20 have not been run with this example, on a Raspberry Pi 5 or on any other machine.** [Issue #5](https://github.com/yujiteshima/mruby-gpu-examples/issues/5) stays open until both sensors agree on one device. Still to do:

- [ ] `check.sh` on the Raspberry Pi 5 (V3D)
- [ ] A USB camera and a TSD20 on one fan, with the commands above: the verdict, both speeds, the lag and the profile
- [ ] The same fan at a second speed
- [ ] A fan speed from a third source, such as a tachometer: two sensors that agree are not yet a reference

Choose the fan first. With three blades, a 30 fps camera follows it only up to 300 rpm, and 1150 rpm, the example speed of `picoruby-pono_tsd`, is far above that.

What was done instead, without hardware: the live mode ran on macOS against the TSD20 simulator of `picoruby-pono_tsd`, through a real serial device file (a pseudo-terminal) in real time, with a stand-in for the camera that plays a recording at 60 fps. At 180 and at 270 rpm the two agreed within 0.01 Hz. With the simulator at 300 rpm and the camera at 180, the script refused, and also at 1600 and 1733 rpm on both. That tests the loop, the clock and the serial port. It does not test V4L2, the optics or the sensor.

## Verified on

Synthetic recordings only:

- **macOS (Apple M6, MoltenVK), mruby 3.4.0 and 4.0.0:** `check.sh` passes, all 143 checks (numbers above).
- **Linux x86_64 and arm64 (Mesa lavapipe), mruby 3.4.0 and 4.0.0:** `check.sh` passes in CI, all 143 checks, with the same speeds.
- **Raspberry Pi 5 (V3D):** not measured yet.
