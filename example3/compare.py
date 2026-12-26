"""Compare what fan_rpm.rb wrote with what fan_rpm_numpy.py wrote, and with the truth.

    python compare.py MRUBY_DIR NUMPY_DIR [--truth truth.json]

Both directories were written with --out, from the same recording (or, for a
measurement from devices, fan_rpm_numpy.py read the series of fan_rpm.rb).

Checks against NumPy:
  1. The two series: as many samples, at the same times, with the same values.
  2. The series on the common grid, within GRID_TOL of their range. A time is a
     float32 there, and a distance can change by all of its range in 5 ms.
  3. The magnitudes of the FFT, within SPECTRUM_TOL of the largest one.
  4. Every peak: the same bin, and the same frequency within PEAK_TOL_HZ.
  5. The lag within LAG_TOL_MS and the correlation within CORRELATION_TOL.
  6. The same verdict, and the number that says whether the fan is too fast for
     the camera within BEYOND_TOL.
Check of the measurement itself:
  7. The camera and the LiDAR agree within AGREE_TOL_HZ and AGREE_TOL_RPM.
Checks against the truth, for a synthetic recording:
  8. Frames, distances, out-of-range distances and skipped bytes: exact.
  9. The rpm of each sensor within TRUTH_TOL_RPM.
 10. The lag within TRUTH_TOL_LAG_MS: a LiDAR sample waits up to one period
     (5 ms) before it is read and gets its time.
For a recording that is too fast for its camera ("expect": "too_fast"), 7, 9 and
10 are replaced: the script has to notice, although the two sensors agree.
"""
import argparse
import json
import sys
from pathlib import Path

import numpy as np

TIME_TOL_S = 1.0e-6
VALUE_TOL = 1.0e-6
GRID_TOL = 5.0e-4
SPECTRUM_TOL = 1.0e-4
PEAK_TOL_HZ = 1.0e-4
LAG_TOL_MS = 0.01
CORRELATION_TOL = 1.0e-4
BEYOND_TOL = 1.0e-4

AGREE_TOL_HZ = 0.25
AGREE_TOL_RPM = 5.0

TRUTH_TOL_RPM = 1.0
TRUTH_TOL_LAG_MS = 5.0


class Checks:
    def __init__(self):
        self.ok = True

    def __call__(self, ok, text):
        self.ok = self.ok and bool(ok)
        print(f"{text}: {'ok' if ok else 'FAILED'}")


def load(directory):
    with open(directory / "result.json", encoding="utf-8") as file:
        result = json.load(file)
    series = [np.loadtxt(directory / name, delimiter=",", skiprows=1)
              for name in ("camera_series.csv", "lidar_series.csv")]
    return result, series, np.load(directory / "aligned.npy"), np.load(directory / "spectrum.npy")


def largest_difference(got, want):
    """Per row, or nan when the shapes differ or something is not finite."""
    if got.shape != want.shape or not (np.isfinite(got).all() and np.isfinite(want).all()):
        return np.full(2, np.nan)
    return np.abs(got.astype(np.float64) - want).max(axis=1)


def compare_with_numpy(check, got_dir, want_dir):
    got, got_series, got_grid, got_spectrum = load(got_dir)
    want, want_series, want_grid, want_spectrum = load(want_dir)

    for name, a, b in zip(("camera", "lidar"), got_series, want_series):
        time, value = largest_difference(a.T, b.T)
        check(time <= TIME_TOL_S and value <= VALUE_TOL,
              f"{name} series vs NumPy: {len(a)} and {len(b)} samples, times within {time:.2g} s "
              f"(tolerance {TIME_TOL_S}), values within {value:.2g} (tolerance {VALUE_TOL})")

    gray, mm = largest_difference(got_grid, want_grid)
    parts = (gray, mm) / np.ptp(want_grid, axis=1)
    check(got_grid.dtype == np.float32 and parts.max() <= GRID_TOL,
          f"common grid vs NumPy: camera within {gray:.2g} gray levels ({parts[0]:.2g} of the range), "
          f"lidar within {mm:.2g} mm ({parts[1]:.2g}; tolerance {GRID_TOL})")

    worst = largest_difference(got_spectrum, want_spectrum) / want_spectrum.max(axis=1)
    check(got_spectrum.dtype == np.float32 and worst.max() <= SPECTRUM_TOL,
          f"spectrum vs NumPy: camera within {worst[0]:.2g}, lidar within {worst[1]:.2g} of the largest magnitude "
          f"(tolerance {SPECTRUM_TOL})")

    for name in ("camera", "lidar", "lidar_alone"):
        diff = abs(got[name]["hz"] - want[name]["hz"])
        check(got[name]["bin"] == want[name]["bin"] and diff <= PEAK_TOL_HZ,
              f"{name} peak vs NumPy: bin {got[name]['bin']} and {want[name]['bin']}, "
              f"{got[name]['hz']:.6f} and {want[name]['hz']:.6f} Hz, {diff:.2g} apart (tolerance {PEAK_TOL_HZ})")

    a, b = got["alignment"], want["alignment"]
    if a["camera_lag_ms"] is None or b["camera_lag_ms"] is None:
        check(a["camera_lag_ms"] == b["camera_lag_ms"], "lag vs NumPy: none in one of the two")
    else:
        lag = abs(a["camera_lag_ms"] - b["camera_lag_ms"])
        correlation = abs(a["correlation"] - b["correlation"])
        check(lag <= LAG_TOL_MS and correlation <= CORRELATION_TOL,
              f"lag vs NumPy: {a['camera_lag_ms']:.4f} and {b['camera_lag_ms']:.4f} ms, {lag:.2g} apart "
              f"(tolerance {LAG_TOL_MS}); correlation {a['correlation']:.4f}, {correlation:.2g} apart "
              f"(tolerance {CORRELATION_TOL})")

    a, b = got["lidar_alone"]["beyond_limit"], want["lidar_alone"]["beyond_limit"]
    check(got["verdict"] == want["verdict"] and abs(a - b) <= BEYOND_TOL * b,
          f"verdict vs NumPy: {got['verdict']} and {want['verdict']}; beyond the limit {a:.4f} and {b:.4f} "
          f"(tolerance {BEYOND_TOL} of it)")
    return got


def sensors_apart(got):
    hz = abs(got["camera"]["hz"] - got["lidar"]["hz"])
    rpm = abs(got["camera"]["rpm"] - got["lidar"]["rpm"])
    return hz, rpm, hz <= AGREE_TOL_HZ and rpm <= AGREE_TOL_RPM


def check_agreement(check, got):
    hz, rpm, close = sensors_apart(got)
    check(close and got["verdict"] == "agree",
          f"camera vs LiDAR: {got['camera']['rpm']:.3f} and {got['lidar']['rpm']:.3f} rpm, {hz:.4f} Hz and "
          f"{rpm:.3f} rpm apart (tolerance {AGREE_TOL_HZ} Hz and {AGREE_TOL_RPM} rpm)")


def check_too_fast(check, got, truth):
    hz, _, close = sensors_apart(got)
    wrong = abs(got["camera"]["rpm"] - truth["rpm"]) > AGREE_TOL_RPM
    check(close and wrong,
          f"the trap is there: camera and LiDAR agree within {hz:.4f} Hz on {got['camera']['rpm']:.1f} rpm, "
          f"and the fan turns at {truth['rpm']}")
    error = got["lidar_alone"]["rpm"] - truth["rpm"]
    check(got["verdict"] == "too_fast" and abs(error) <= AGREE_TOL_RPM,
          f"and is noticed: verdict {got['verdict']}; the LiDAR alone gives "
          f"{got['lidar_alone']['rpm']:.3f} rpm, off by {error:+.3f} (tolerance {AGREE_TOL_RPM})")


def compare_with_truth(check, got, truth):
    counts = [("frames", got["camera"]["frames"], truth["camera_frames"]),
              ("distances", got["lidar"]["samples"], truth["lidar_samples"]),
              ("out of range", got["lidar"]["out_of_range"], truth["out_of_range_frames"]),
              ("bytes skipped", got["lidar"]["dropped_bytes"], truth["dropped_bytes"])]
    check(all(a == b for _, a, b in counts) and got["roi"] == truth["roi"] and got["blades"] == truth["blades"],
          "counts vs truth: " + ", ".join(f"{name} {a} of {b}" for name, a, b in counts))
    if truth["expect"] == "too_fast":
        check_too_fast(check, got, truth)
        return
    for name in ("camera", "lidar"):
        error = got[name]["rpm"] - truth["rpm"]
        check(abs(error) <= TRUTH_TOL_RPM,
              f"{name} vs truth: {got[name]['rpm']:.3f} rpm, off by {error:+.3f} from {truth['rpm']} "
              f"(tolerance {TRUTH_TOL_RPM})")
    want = truth["camera_lag_s"] * 1000.0
    lag = got["alignment"]["camera_lag_ms"]
    check(lag is not None and abs(lag - want) <= TRUTH_TOL_LAG_MS,
          f"lag vs truth: {'none' if lag is None else f'{lag:+.3f} ms, off by {lag - want:+.3f}'} from {want:+.1f} ms "
          f"(tolerance {TRUTH_TOL_LAG_MS} ms; the LiDAR started {truth['start_offset_s']:+.2f} s after the camera)")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("mruby", type=Path)
    parser.add_argument("numpy", type=Path)
    parser.add_argument("--truth", type=Path)
    args = parser.parse_args()

    check = Checks()
    got = compare_with_numpy(check, args.mruby, args.numpy)
    truth = json.loads(args.truth.read_text(encoding="utf-8")) if args.truth else {"expect": "agree"}
    if truth["expect"] == "agree":
        check_agreement(check, got)
    if args.truth:
        compare_with_truth(check, got, truth)
    print("compare.py: passed" if check.ok else "compare.py: FAILED")
    return 0 if check.ok else 1


if __name__ == "__main__":
    sys.exit(main())
