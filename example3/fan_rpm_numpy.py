"""Example 3 in NumPy: how fast a fan turns, by a camera and by a TSD20 LiDAR.

    python fan_rpm_numpy.py --recording DIR [--out DIR] [--n N] [--rate HZ] ...
    python fan_rpm_numpy.py --series DIR [--out DIR] ...

The same steps as fan_rpm.rb, in float64. --recording starts from the raw files:
the luma is taken out of the YUYV frames and the TSD20's bytes are parsed here,
without the gems. --series starts from what fan_rpm.rb wrote with --out, so that
a measurement from real devices, whose frames are not kept, can be checked too.
--out writes the same files as fan_rpm.rb does. compare.py compares the two.
"""
import argparse
import csv
import json
import math
from pathlib import Path

import numpy as np

GRID_N = 512
GRID_RATE = 100.0
OWN_N = 256
TOLERANCE_HZ = 0.25
TOLERANCE_RPM = 5.0
MIN_HZ = 1.0
CLEAR_PEAK = 5.0
TOO_FAST = 0.8

OUT_OF_RANGE = 50000


# ---- 1: the camera ----

def camera_series(path, width, height, fps, start, roi):
    """When each YUYV frame was taken, and the mean luma of the region in it."""
    frames = np.fromfile(path, dtype=np.uint8).reshape(-1, height, width, 2)
    y0, y1, x0, x1 = roi
    luma = frames[:, y0:y1, x0:x1, 0]
    return start + np.arange(len(frames)) / fps, luma.mean(axis=(1, 2))


# ---- 2: the LiDAR ----

def parse_tsd20(reads, period):
    """The distances in a TSD20's bytes, and a time for each.

    reads: (time, bytes) for each read of the serial port. A measurement is
    5C, low byte, high byte, check; an answer to a command is 5A, command,
    length, payload, check; and check is ~(sum of the bytes between) & 0xFF.
    Whatever is neither is skipped byte by byte.

    A read that finds several measurements finds them `period` apart, the
    newest just arrived. If that would put one before the last one of the read
    before, they are spread evenly over the time since then instead.
    """
    buffer = b""
    times, distances = [], []
    skipped = 0
    newest = None
    for time, data in reads:
        buffer += data
        found = []
        while len(buffer) >= 4:
            if buffer[0] == 0x5C:
                size = 4
            elif buffer[0] == 0x5A and buffer[2] <= 16:
                size = buffer[2] + 4
            else:
                size = 0
            if size > len(buffer):
                break  # the rest of it is still to come
            if size and (~sum(buffer[1:size - 1])) & 0xFF == buffer[size - 1]:
                if buffer[0] == 0x5C:
                    found.append(buffer[1] | buffer[2] << 8)
                buffer = buffer[size:]
            else:
                buffer = buffer[1:]
                skipped += 1
        if not found:
            continue
        step = period
        if newest is not None and time - (len(found) - 1) * period <= newest:
            step = (time - newest) / len(found) if time > newest else 0.0
            time = max(time, newest)
        times += [time - (len(found) - 1 - k) * step for k in range(len(found))]
        distances += found
        newest = time
    return times, distances, skipped


def lidar_series(times, distances):
    """The series without its out-of-range measurements: each repeats the one before."""
    kept_times, kept, held = [], [], 0
    for time, distance in zip(times, distances):
        if distance == OUT_OF_RANGE:
            if not kept:
                continue
            distance = kept[-1]
            held += 1
        kept_times.append(time)
        kept.append(distance)
    return np.array(kept_times), np.array(kept, dtype=np.float64), held


# ---- 3: one grid for both ----

def resample(series, t0, n, rate):
    times, values = series
    grid = np.interp(np.arange(n) / rate, times - t0, values)
    return grid - grid.mean()


def stretches(values, size):
    """Stretches of size values, each from the middle of the one before, without their means."""
    rows = np.stack([values[i:i + size] for i in range(0, len(values) - size + 1, size // 2)])
    return rows - rows.mean(axis=1, keepdims=True)


def alignment(camera, lidar, blade, passes):
    """Grid steps the camera is behind the LiDAR, and the correlation there."""
    if blade == "bright":
        lidar = -lidar
    n = len(camera)
    full = np.correlate(camera, lidar, "full")  # lag 0 is at n - 1
    reach = math.ceil(passes / 2)
    while True:
        corr = full[n - 1 - reach:n + reach]
        k = int(np.argmax(corr))
        if 0 < k < 2 * reach and corr[k] > 0:
            break
        if reach > 2 * passes:
            return None, None
        reach += 1
    lag = k - reach + parabola(*corr[k - 1:k + 2])
    correlation = corr[k] / math.sqrt((camera @ camera) * (lidar @ lidar))
    return float(lag - round(lag / passes) * passes), float(correlation)


# ---- 4: spectra ----

def spectra(grids):
    x = np.stack(grids)
    return np.abs(np.fft.rfft(x * np.hanning(x.shape[1]), axis=1))


def parabola(left, top, right):
    """Where between -0.5 and 0.5 the parabola through three points peaks."""
    bend = left - 2.0 * top + right
    return 0.0 if bend == 0.0 else 0.5 * (left - right) / bend


def peaks(rows, bin_hz, limit):
    first = math.ceil(MIN_HZ / bin_hz)
    last = math.ceil(limit / bin_hz) - 1
    found = []
    for row in rows:
        band = row[first:last + 1]
        k = first + int(np.argmax(band))
        found.append({
            "hz": float((k + parabola(*row[k - 1:k + 2])) * bin_hz),
            "bin": k,
            "magnitude": float(row[k]),
            "over_mean": float(row[k] / band.mean()) if band.mean() > 0 else 0.0,
        })
    return found


def analyze(camera, lidar, blades, blade="bright", n=GRID_N, rate=GRID_RATE):
    """Steps 3 to 5. camera and lidar are (times, values)."""
    def mean_rate(times):
        return (len(times) - 1) / float(times[-1] - times[0])

    fps, own_rate = mean_rate(camera[0]), mean_rate(lidar[0])
    t0 = float(max(camera[0][0], lidar[0][0]))
    shared = float(min(camera[0][-1], lidar[0][-1])) - t0
    if shared < (n - 1) / rate:
        raise SystemExit(f"the two series share {shared:.2f} s, and {n} times at {rate:g} Hz need more")

    camera_grid = resample(camera, t0, n, rate)
    lidar_grid = resample(lidar, t0, n, rate)
    both = spectra([camera_grid, lidar_grid])
    limit = min(fps, rate) / 2
    camera_peak, lidar_peak = peaks(both, rate / n, limit)

    # The LiDAR alone, its samples as they came: is the fan too fast for the camera?
    start = int(np.argmax(lidar[0] >= t0))
    own = stretches(lidar[1][start:start + round(n / rate * own_rate)], OWN_N)
    alone = spectra(own).mean(axis=0, keepdims=True)
    own_bin_hz = own_rate / OWN_N
    own_peak, = peaks(alone, own_bin_hz, own_rate / 2)
    first, split = math.ceil(MIN_HZ / own_bin_hz), min(math.ceil(limit / own_bin_hz), OWN_N // 2)
    beyond = float(alone[0, split:].max() / alone[0, first:split].max())

    for peak in (camera_peak, lidar_peak, own_peak):
        peak["rpm"] = peak["hz"] / blades * 60.0
    lag, correlation = alignment(camera_grid, lidar_grid, blade, rate / lidar_peak["hz"])

    diff_hz = abs(camera_peak["hz"] - lidar_peak["hz"])
    diff_rpm = abs(camera_peak["rpm"] - lidar_peak["rpm"])
    if own_peak["over_mean"] < CLEAR_PEAK:
        verdict = "no_peak"
    elif beyond >= TOO_FAST:
        verdict = "too_fast"
    elif camera_peak["over_mean"] < CLEAR_PEAK:
        verdict = "no_peak"
    elif (diff_hz <= TOLERANCE_HZ and diff_rpm <= TOLERANCE_RPM
          and abs(own_peak["hz"] - lidar_peak["hz"]) <= own_bin_hz):
        verdict = "agree"
    else:
        verdict = "disagree"

    result = {
        "verdict": verdict,
        "blades": blades,
        "blade": blade,
        "camera": {**camera_peak, "frames": len(camera[0]), "fps": fps},
        "lidar": {**lidar_peak, "samples": len(lidar[0]), "rate": own_rate},
        "lidar_alone": {**own_peak, "n": OWN_N, "stretches": len(own), "rate": own_rate, "beyond_limit": beyond},
        "grid": {"n": n, "rate": rate, "start": t0, "shared_s": shared, "bin_hz": rate / n},
        "alignment": {
            "camera_lag_steps": lag,
            "camera_lag_ms": None if lag is None else lag / rate * 1000.0,
            "correlation": correlation,
        },
        "agreement": {"diff_hz": diff_hz, "diff_rpm": diff_rpm,
                      "tolerance_hz": TOLERANCE_HZ, "tolerance_rpm": TOLERANCE_RPM},
    }
    return result, np.stack([camera_grid, lidar_grid]), both


# ---- files ----

def read_series(path):
    data = np.loadtxt(path, delimiter=",", skiprows=1)
    return data[:, 0], data[:, 1]


def write_series(path, name, series):
    with open(path, "w", encoding="utf-8") as file:
        file.write(f"time,{name}\n")
        file.writelines(f"{time:.9f},{value:.9f}\n" for time, value in zip(*series))


def read_recording(directory):
    with open(directory / "recording.csv", encoding="utf-8") as file:
        settings = dict(line.rstrip("\n").split(",", 1) for line in file)
    data = (directory / settings["lidar"]).read_bytes()
    reads = []
    with open(directory / settings["lidar_reads"], encoding="utf-8") as file:
        for row in csv.DictReader(file):
            size = int(row["bytes"])
            reads.append((float(row["time"]), data[:size]))
            data = data[size:]
    return settings, reads


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--recording", type=Path)
    source.add_argument("--series", type=Path, help="a directory fan_rpm.rb wrote with --out")
    parser.add_argument("--out", type=Path)
    parser.add_argument("--roi", help="Y0,Y1,X0,X1 (default: the recording's)")
    parser.add_argument("--blades", type=int)
    parser.add_argument("--blade", choices=["bright", "dark"])
    parser.add_argument("--n", type=int)
    parser.add_argument("--rate", type=float)
    args = parser.parse_args()

    counts = {}
    if args.recording:
        settings, reads = read_recording(args.recording)
        roi = [int(v) for v in (args.roi or settings["roi"]).split(",")]
        camera = camera_series(
            args.recording / settings["camera"], int(settings["width"]), int(settings["height"]),
            float(settings["fps"]), float(settings["camera_start"]), roi)
        times, distances, skipped = parse_tsd20(reads, 1.0 / float(settings["lidar_rate"]))
        lidar_times, lidar_mm, held = lidar_series(times, distances)
        lidar = lidar_times, lidar_mm
        counts = {"out_of_range": held, "dropped_bytes": skipped}
        same = {"blades": int(settings["blades"]), "blade": "bright", "n": GRID_N, "rate": GRID_RATE}
    else:
        camera = read_series(args.series / "camera_series.csv")
        lidar = read_series(args.series / "lidar_series.csv")
        with open(args.series / "result.json", encoding="utf-8") as file:
            done = json.load(file)
        same = {"blades": done["blades"], "blade": done["blade"],
                "n": done["grid"]["n"], "rate": done["grid"]["rate"]}

    options = {name: getattr(args, name) or value for name, value in same.items()}
    result, aligned, both = analyze(camera, lidar, **options)
    result["lidar"].update(counts)

    for name in ("camera", "lidar", "lidar_alone"):
        print(f"{name}: {result[name]['hz']:.4f} Hz = {result[name]['rpm']:.2f} rpm (bin {result[name]['bin']})")
    if result["alignment"]["camera_lag_ms"] is not None:
        print(f"alignment: {result['alignment']['camera_lag_ms']:.2f} ms, "
              f"correlation {result['alignment']['correlation']:.4f}")
    print(f"verdict: {result['verdict']}")

    if args.out:
        args.out.mkdir(parents=True, exist_ok=True)
        write_series(args.out / "camera_series.csv", "brightness", camera)
        write_series(args.out / "lidar_series.csv", "distance_mm", lidar)
        np.save(args.out / "aligned.npy", aligned)
        np.save(args.out / "spectrum.npy", both)
        with open(args.out / "result.json", "w", encoding="utf-8") as file:
            json.dump(result, file, indent=2)
            file.write("\n")
        print(f"wrote {args.out}")


if __name__ == "__main__":
    main()
