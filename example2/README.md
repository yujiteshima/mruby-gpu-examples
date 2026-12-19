# Example 2: align two images with phase-only correlation

Given a reference frame and a shifted frame, crop the same 256 × 256 region from both, compute their phase-only correlation (POC), find the peak with `argmax` and `unravel_index`, convert the wrapped index to a signed shift, and refine it below one pixel with a 3-point quadratic (parabolic) fit:

```ruby
cross = mov_crop.fft2 * ref_crop.fft2.conj
corr  = (cross / (cross.abs + eps)).ifft2.real

flat_idx = corr.argmax
py, px = GPU.unravel_index(flat_idx, corr.shape)
```

With `F = fft2(moved)` and `G = fft2(ref)`, the cross-power spectrum is `F * conj(G) / (abs(F * conj(G)) + eps)`. Adding `eps` (default `1.0e-7`) prevents `0 / 0 -> NaN` on zero-magnitude frequency bins (for example, a constant image), because a single `NaN` would propagate through `ifft2` and cause `argmax` to return `0`.

## Sign convention and sub-pixel refinement

- **Sign convention:** if `moved(y, x) ≈ ref(y - dy, x - dx)` (features moved by `(+dy, +dx)` from `ref` to `moved`), the correlation peak sits at `(+dy, +dx) mod (size, size)`.
- **Wrapping:** an index `p` in `0...size` wraps to signed shift `p - size` when `p >= size / 2`, otherwise `p`.
- **Sub-pixel refinement:** along each axis independently, using periodic wrap around the peak `(py, px)`:

  ```ruby
  denom  = vm - 2.0 * v0 + vp
  offset = denom == 0.0 ? 0.0 : 0.5 * (vm - vp) / denom
  ```

  This is simple, continuous, and stays well-behaved on broadened or noisy peaks. (On an ideal band-limited sinc peak at ±0.3 px, a 3-point parabola pulls about 0.1 px toward the integer center; on the synthetic sub-pixel pair below, the error is `(-0.0786, -0.0325)` px.)

## The files

| | |
|---|---|
| [poc.rb](poc.rb) | Aligns two 2-D real `.npy` frames on the GPU using `mruby-gpu-narray`. Supports `--corr out.npy`, `--crop Y0,X0,SIZE`, `--eps EPS`, and `--profile`. |
| [make_frames.rb](make_frames.rb) | Writes deterministic 640 × 480 `uint8` `.npy` test pairs into `frames/` (ignored by git): `zero`, `int`, `sub`, `noisy`, and `flat`. |
| [poc_numpy.py](poc_numpy.py) | The same algorithm in NumPy, computing in `float32` / `complex64` to match the GPU precision. |
| [compare.py](compare.py) | Compares the GPU correlation map, peak index, peak value, integer shift, and sub-pixel shift against NumPy and optional ground truth. |
| [check.sh](check.sh) | Generates the test frames, runs all five cases through `poc.rb` and `compare.py`, and ends with `ALL CHECKS PASSED`. CI runs it. |
| [build_config.rb](build_config.rb) | Builds mruby with `mruby-gpu-runtime` and `mruby-gpu-narray`. |
| [requirements.txt](requirements.txt) | Python dependency (`numpy>=1.26`). |

## Build

Example 2 needs mruby 3.4 or 4.0 with `mruby-gpu-runtime` and `mruby-gpu-narray` (no `glslang-tools`, camera, or image gems are required):

```sh
git clone https://github.com/yujiteshima/mruby-gpu-examples.git
git clone --depth 1 --branch 4.0.0 https://github.com/mruby/mruby.git
(cd mruby && MRUBY_CONFIG=$PWD/../mruby-gpu-examples/example2/build_config.rb rake -j4)
M=$PWD/mruby/build/host/bin/mruby
```

> **Temporary branch pin:** [build_config.rb](build_config.rb) currently pins `mruby-gpu-narray` to `yujiteshima/argmax-axis-mrbgpu-24`, which carries the complex ops ([mruby-gpu-narray#38](https://github.com/yujiteshima/mruby-gpu-narray/pull/38), for `mruby-gpu-narray#15`) and `argmax` / `unravel_index` ([mruby-gpu-narray#39](https://github.com/yujiteshima/mruby-gpu-narray/pull/39), for `mruby-gpu-narray#16`). Switch it back to `branch: 'main'` once both PRs merge.

To build against local checkouts of the gems, set `MRUBY_GPU_GEMS=/path/to/checkouts`.

To feed live camera frames from `mruby-gpu-camera` into the same alignment step, pass `GPU::SFloat.cast(cam.read_gray)` for each frame in place of `load_frame(...)`.

## Run and compare with NumPy

```sh
python3 -m venv .venv && .venv/bin/pip install -r example2/requirements.txt
MRUBY=$M PYTHON=$PWD/.venv/bin/python example2/check.sh
```

Or run a single pair directly:

```sh
$M example2/make_frames.rb
$M example2/poc.rb example2/frames/ref.npy example2/frames/shift_sub.npy --corr /tmp/corr.npy --profile
.venv/bin/python example2/poc_numpy.py example2/frames/ref.npy example2/frames/shift_sub.npy
```

## Synthetic test cases and tolerances

`make_frames.rb` writes 640 × 480 `uint8` `.npy` frames from a continuous analytic scene (slow gradient, soft Gaussian blobs, smooth-edged rectangles, damped concentric rings, and multi-angle waves) so sub-pixel shifts are evaluated exactly before rounding to `uint8`. `poc.rb` crops the central 256 × 256 region (`y=112...368, x=192...448`).

| Case | Pair | Ground truth `(dy, dx)` | Ground-truth tolerance |
|---|---|---|---|
| `zero` | `ref.npy`, `shift_zero.npy` | `(0.0, 0.0)` | `0.001` px |
| `int` | `ref.npy`, `shift_int.npy` | `(+12.0, -7.0)` | `0.01` px |
| `sub` | `ref.npy`, `shift_sub.npy` | `(+5.3, -2.7)` | `0.15` px |
| `noisy` | `noisy_ref.npy`, `noisy_sub.npy` (±4 deterministic integer-hash noise) | `(+5.3, -2.7)` | `0.25` px |
| `flat` | `flat.npy`, `flat.npy` (constant 128; 65535 of 65536 bins are zero) | `(0.0, 0.0)` | `0.001` px |

GPU vs NumPy (`float32` / `complex64`) tolerances in [compare.py](compare.py):

- **Correlation map:** finite everywhere, largest absolute difference `<= 1.0e-4`
- **Peak index and signed integer shift:** exact match
- **Peak value:** absolute difference `<= 1.0e-4`
- **Sub-pixel shift:** absolute difference `<= 1.0e-3` px on each axis

## Measured results

On Apple M6 (MoltenVK, mruby 4.0.0, `mruby-gpu-runtime` `c62e7b5`, `mruby-gpu-narray` `8fd29dd`):

| Case | Peak `[py, px]` | Peak value | Sub-pixel shift `(dy, dx)` | Max corr diff vs NumPy | RMS corr diff vs NumPy | Sub-pixel diff vs NumPy (px) | Error vs truth (px) |
|---|---|---|---|---|---|---|---|
| `zero` | `[0, 0]` | `1.00000000` | `(0.000000, 0.000000)` | `5.45e-10` | `9.16e-11` | `(1.81e-11, 2.18e-11)` | `(+0.0000, +0.0000)` |
| `int` | `[12, 249]` | `0.72930717` | `(11.998521, -6.998549)` | `2.39e-07` | `5.32e-08` | `(6.04e-08, 3.79e-08)` | `(-0.0015, +0.0015)` |
| `sub` | `[5, 253]` | `0.20665640` | `(5.221428, -2.732483)` | `2.53e-07` | `5.55e-08` | `(9.50e-08, 6.12e-08)` | `(-0.0786, -0.0325)` |
| `noisy` | `[5, 253]` | `0.06649949` | `(5.376889, -2.574702)` | `4.84e-08` | `1.05e-08` | `(4.91e-09, 5.02e-07)` | `(+0.0769, +0.1253)` |
| `flat` | `[0, 0]` | `0.00001526` | `(0.000000, 0.000000)` | `0` | `0` | `(0, 0)` | `(+0.0000, +0.0000)` |

`poc.rb --profile` on the `int` case runs **40 dispatches in 1 wait** (2 casts, 2 slices, 18 `fft2`, 1 `conj`, 1 `mul`, 1 `abs`, 1 `add`, 1 `div`, 9 `ifft2`, 1 `real`, 3 `argmax`), taking **0.380 ms on the GPU** and 8.231 ms wall time (single cold run including pipeline creation; 7 buffer transfers, 1,312,764 bytes).

Cross-device summary (mruby 4.0.0, `mruby-gpu-runtime` `c62e7b5`, `mruby-gpu-narray` `8fd29dd`):

| Device | Worst corr diff vs NumPy | Worst sub-pixel diff vs NumPy (px) | `int` GPU time | `int` cold wall time |
|---|---|---|---|---|
| Apple M6, MoltenVK (macOS) | `2.53e-07` (`sub`) | `5.02e-07` (`noisy`) | `0.380 ms` | `8.231 ms` |
| lavapipe x86_64 (LLVM 20.1.2, 256 bits, Ubuntu 24.04) | `3.15e-07` (`sub`) | `1.05e-06` (`noisy`) | `10.677 ms` | `25.157 ms` |
| lavapipe arm64 (LLVM 20.1.2, 128 bits, Ubuntu 24.04) | `3.15e-07` (`sub`) | `1.04e-06` (`noisy`) | `14.588 ms` | `34.648 ms` |
| AMD mini PC | not measured yet | not measured yet | not measured yet | not measured yet |
| Raspberry Pi 5 (V3D) | not measured yet | not measured yet | not measured yet | not measured yet |

## Verified on

- **macOS (Apple M6, MoltenVK), mruby 4.0.0:** `check.sh` passes (numbers above).
- **Linux x86_64 and arm64 (Mesa lavapipe), mruby 3.4.0 and 4.0.0:** `check.sh` passes in `.github/workflows/example2.yml` (all 4 matrix jobs passed).
- **AMD mini PC:** not measured yet.
- **Raspberry Pi 5 (V3D):** not measured yet.
