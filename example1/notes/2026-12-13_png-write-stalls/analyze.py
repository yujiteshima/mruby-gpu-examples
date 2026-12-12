#!/usr/bin/env python3
"""Tables for examples#11 from the logs that matrix.sh wrote.

    python3 analyze.py LOGS [--slow MS] [--timeline NAME [--frame N] [--span S]]

LOGS holds, for each run, NAME.frames.tsv (stall_loop.rb), NAME.samples.tsv
(sampler.c), NAME.out, NAME.before and NAME.after (run.sh), and plan.txt, the
runs in the order they ran. Standard library only.

It prints, in Markdown:

  1. one row per run: the frames after the first (median, mean, 99th
     percentile and slowest wall time; frames over 100, 300 and 1000 ms; the
     bursts, runs of 3 or more consecutive frames over --slow ms), the time
     over the median that the frames lost in all and how much of it is in the
     file step, and from the samples what went to the card (MB written, mean
     ms a write request took, the longest time with writes in flight and none
     completed), memory (the least MemAvailable, reclaim) and the journal
     (commits, the share of samples in which jbd2 waited for the disk)
  2. one row per variant: the runs taken together
  3. the slow frames: their CPU time against all frames', where the thread
     slept during their file step (wchan, from the samples), and for the
     split and rename runs which call took the time
  4. with --timeline NAME: the samples around the slowest frame of that run
     (or frame N), with the frames in that time
"""
import argparse
import glob
import os
import re
import statistics
import sys

SECTOR = 512


def read_tsv(path):
    rows = []
    with open(path) as f:
        header = None
        for line in f:
            if line.startswith("#"):
                continue
            parts = line.rstrip("\n").split("\t")
            if header is None:
                header = parts
                continue
            rows.append(dict(zip(header, parts)))
    return rows


def num(value):
    if value is None or value == "" or value == "-":
        return None
    try:
        return float(value)
    except ValueError:
        return None


def load_frames(path):
    frames = []
    for r in read_tsv(path):
        f = {k: num(v) for k, v in r.items()}
        frames.append(f)
    return frames


TEXT_COLUMNS = ("state", "wchan", "jbd2_state")


def load_samples(path):
    samples = []
    for r in read_tsv(path):
        s = {}
        for k, v in r.items():
            s[k] = v if k in TEXT_COLUMNS else num(v)
        samples.append(s)
    return samples


def percentile(values, p):
    if not values:
        return None
    s = sorted(values)
    k = (len(s) - 1) * p / 100.0
    lo = int(k)
    hi = min(lo + 1, len(s) - 1)
    return s[lo] + (s[hi] - s[lo]) * (k - lo)


def median(values):
    return statistics.median(values) if values else None


def bursts(walls, slow, min_len=3):
    """Lengths of the runs of consecutive frames over `slow` ms."""
    runs, n = [], 0
    for w in walls:
        if w > slow:
            n += 1
        else:
            if n:
                runs.append(n)
            n = 0
    if n:
        runs.append(n)
    return [r for r in runs if r >= min_len], (max(runs) if runs else 0)


def variant_of(name):
    return re.sub(r"-\d+$", "", name)


def parse_state(path):
    """The jbd2 transaction count and the bytes the file system has written."""
    out = {}
    if not os.path.exists(path):
        return out
    with open(path) as f:
        text = f.read()
    m = re.search(r"^\s*(\d+) transactions", text, re.M)
    if m:
        out["transactions"] = int(m.group(1))
    m = re.search(r"(\d+)us average transaction commit time", text)
    if m:
        out["commit_us"] = int(m.group(1))
    m = re.search(r"lifetime_write_kbytes: (\d+)", text)
    if m:
        out["lifetime_kb"] = int(m.group(1))
    m = re.search(r"^MemAvailable:\s+(\d+)", text, re.M)
    if m:
        out["mem_avail_kb"] = int(m.group(1))
    m = re.search(r"loadavg: ([\d.]+)", text)
    if m:
        out["load1"] = float(m.group(1))
    return out


def window(samples, t0, t1):
    return [s for s in samples if s["t"] is not None and t0 <= s["t"] <= t1]


def delta(samples, key):
    vals = [s[key] for s in samples if s.get(key) is not None and s[key] >= 0]
    if len(vals) < 2:
        return None
    return vals[-1] - vals[0]


def card_stalls(samples, min_ms=50.0):
    """Periods with write requests in flight and no write completed: their
    lengths in ms (at least min_ms), and when each started."""
    out = []
    start = None
    last_ios = None
    prev_t = None
    for s in samples:
        inflight, ios, t = s.get("in_flight"), s.get("wr_ios"), s["t"]
        if inflight is None or ios is None or inflight < 0:
            continue
        if inflight > 0 and ios == last_ios:
            if start is None:
                start = prev_t
        else:
            if start is not None:
                length = (t - start) * 1000.0
                if length >= min_ms:
                    out.append((length, start))
            start = None
        last_ios = ios
        prev_t = t
    return out


def analyze_run(logs, name, slow):
    fpath = os.path.join(logs, name + ".frames.tsv")
    spath = os.path.join(logs, name + ".samples.tsv")
    if not os.path.exists(fpath):
        return None
    frames = load_frames(fpath)
    later = frames[1:]
    samples = load_samples(spath) if os.path.exists(spath) else []
    r = {"name": name, "variant": variant_of(name), "frames": frames, "samples": samples}
    walls = [f["wall"] for f in later]
    files = [f["file"] for f in later]
    r["n"] = len(later)
    r["median"] = median(walls)
    r["mean"] = statistics.mean(walls)
    r["p99"] = percentile(walls, 99)
    r["max"] = max(walls)
    r["over100"] = sum(1 for w in walls if w > 100)
    r["over300"] = sum(1 for w in walls if w > 300)
    r["over1000"] = sum(1 for w in walls if w > 1000)
    b, longest = bursts(walls, slow)
    r["bursts"] = len(b)
    r["longest"] = longest
    r["file_median"] = median(files)
    r["file_max"] = max(files)
    excess = sum(max(0.0, w - r["median"]) for w in walls)
    fexcess = sum(max(0.0, x - r["file_median"]) for x in files)
    r["excess_s"] = excess / 1000.0
    r["file_excess_s"] = fexcess / 1000.0
    # The excess of the frames over `slow` ms, and the part in the file step.
    slow_frames = [f for f in later if f["wall"] > slow]
    r["slow_frames"] = slow_frames
    quarters = [0, 0, 0, 0]
    for k, f in enumerate(later):
        if f["wall"] > slow:
            quarters[min(3, 4 * k // len(later))] += 1
    r["quarters"] = quarters
    se = sum(f["wall"] - r["median"] for f in slow_frames)
    sf = sum(max(0.0, f["file"] - r["file_median"]) for f in slow_frames)
    r["slow_file_share"] = (sf / se) if se > 0 else None
    cpus = [f["cpu"] for f in later if f.get("cpu") is not None]
    r["cpu_median"] = median(cpus)
    r["slow_cpu_median"] = median([f["cpu"] for f in slow_frames if f.get("cpu") is not None])
    for k in ("s1", "s2", "s3", "s4"):
        vals = [f[k] for f in later if f.get(k) is not None]
        if vals:
            m = median(vals)
            r[k + "_median"] = m
            r[k + "_max"] = max(vals)
            r[k + "_excess_s"] = sum(max(0.0, v - m) for v in vals) / 1000.0
    # The samples of the run: from the start of frame 1 to the end of the last.
    if samples and later:
        t0 = later[0]["t_start"]
        t1 = later[-1]["t_start"] + later[-1]["wall"] / 1000.0
        run = window(samples, t0, t1)
        r["run_s"] = t1 - t0
        r["n_samples"] = len(run)
        if run:
            d_ios = delta(run, "wr_ios")
            d_sec = delta(run, "wr_sectors")
            d_ms = delta(run, "wr_ms")
            r["mb_written"] = d_sec * SECTOR / 1e6 if d_sec is not None else None
            r["ms_per_write"] = (d_ms / d_ios) if d_ios else None
            r["writes"] = d_ios
            r["flushes"] = delta(run, "flush_ios")
            stalls = card_stalls(run)
            r["card_stalls"] = len(stalls)
            r["card_stall_max"] = max([s[0] for s in stalls]) if stalls else 0.0
            r["card_stall_list"] = stalls
            r["avail_min_mb"] = min(s["mem_avail"] for s in run if s["mem_avail"] is not None) / 1024.0
            r["shmem_mb"] = median([s["shmem"] for s in run if s["shmem"] is not None]) / 1024.0
            r["cached_mb"] = median([s["cached"] for s in run if s["cached"] is not None]) / 1024.0
            r["dirty_max_kb"] = max(s["dirty"] for s in run if s["dirty"] is not None)
            r["wb_max_kb"] = max(s["writeback"] for s in run if s["writeback"] is not None)
            thr = [s["dirty_bg_thresh"] for s in run if s.get("dirty_bg_thresh") is not None]
            r["bg_thresh_mb"] = median(thr) * 4096 / 1e6 if thr else None
            reclaim = 0
            for k in ("pgscan_kswapd", "pgscan_direct", "allocstall"):
                d = delta(run, k)
                reclaim += d or 0
            r["reclaim"] = reclaim
            r["majflt"] = delta(run, "pgmajfault")
            r["io_full_ms"] = (delta(run, "io_full_us") or 0) / 1000.0 if delta(run, "io_full_us") is not None else None
            r["io_some_ms"] = (delta(run, "io_some_us") or 0) / 1000.0 if delta(run, "io_some_us") is not None else None
            r["mem_some_ms"] = (delta(run, "mem_some_us") or 0) / 1000.0 if delta(run, "mem_some_us") is not None else None
            states = [s["state"] for s in run if s.get("state") not in (None, "-")]
            r["d_share"] = (states.count("D") / len(states)) if states else None
            js = [s["jbd2_state"] for s in run if s.get("jbd2_state") not in (None, "-")]
            r["jbd2_d_share"] = (js.count("D") / len(js)) if js else None
            # Where the thread slept in the file step of the slow frames.
            wchans = {}
            overlap = 0
            for f in slow_frames:
                fs = f["t_start"] + (f["read"] + f["record"] + f["colormap"]) / 1000.0
                fe = fs + f["file"] / 1000.0
                for s in window(run, fs, fe):
                    if s.get("state") == "D" or (s.get("wchan") not in (None, "-", "0")):
                        key = "%s:%s" % (s.get("state"), s.get("wchan"))
                        wchans[key] = wchans.get(key, 0) + 1
                if any(st <= fe and st + ln / 1000.0 >= fs for ln, st in stalls):
                    overlap += 1
            r["slow_wchans"] = wchans
            r["slow_in_card_stall"] = overlap
    before = parse_state(os.path.join(logs, name + ".before"))
    after = parse_state(os.path.join(logs, name + ".after"))
    if "transactions" in before and "transactions" in after:
        r["commits"] = after["transactions"] - before["transactions"]
        r["commit_us_after"] = after.get("commit_us")
    if "lifetime_kb" in before and "lifetime_kb" in after:
        r["fs_mb"] = (after["lifetime_kb"] - before["lifetime_kb"]) / 1000.0
    r["load1_before"] = before.get("load1")
    return r


def fmt(v, spec="%.1f", none="–"):
    if v is None:
        return none
    return spec % v


def run_table(runs):
    print("| run | median | mean | p99 | slowest | >100 | >300 | >1000 | bursts | longest | "
          "lost s | in file | MB to card | ms/write | card stall max | commits | jbd2 D | "
          "min avail MB | reclaim | load |")
    print("|---|" + "---|" * 19)
    for r in runs:
        print("| %s | %s | %s | %s | %s | %d | %d | %d | %d | %d | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (
            r["name"], fmt(r["median"], "%.2f"), fmt(r["mean"], "%.2f"), fmt(r["p99"]),
            fmt(r["max"]), r["over100"], r["over300"], r["over1000"], r["bursts"], r["longest"],
            fmt(r["excess_s"], "%.2f"),
            fmt(100.0 * r["file_excess_s"] / r["excess_s"] if r["excess_s"] else None, "%.0f %%"),
            fmt(r.get("mb_written")), fmt(r.get("ms_per_write"), "%.2f"),
            fmt(r.get("card_stall_max"), "%.0f"), fmt(r.get("commits"), "%d"),
            fmt(100.0 * r["jbd2_d_share"] if r.get("jbd2_d_share") is not None else None, "%.0f %%"),
            fmt(r.get("avail_min_mb"), "%.0f"), fmt(r.get("reclaim"), "%d"),
            fmt(r.get("load1_before"), "%.2f")))


def variant_table(runs):
    groups = {}
    for r in runs:
        groups.setdefault(r["variant"], []).append(r)
    print("| variant | runs | medians | means | slowest | >100 | >300 | >1000 | bursts | lost s | "
          "file step, median | file step, slowest |")
    print("|---|" + "---|" * 11)
    for v, rs in groups.items():
        print("| %s | %d | %s | %s | %s | %d | %d | %d | %d | %s | %s | %s |" % (
            v, len(rs),
            ", ".join(fmt(r["median"], "%.2f") for r in rs),
            ", ".join(fmt(r["mean"], "%.2f") for r in rs),
            ", ".join(fmt(r["max"], "%.0f") for r in rs),
            sum(r["over100"] for r in rs), sum(r["over300"] for r in rs),
            sum(r["over1000"] for r in rs), sum(r["bursts"] for r in rs),
            ", ".join(fmt(r["excess_s"], "%.1f") for r in rs),
            ", ".join(fmt(r["file_median"], "%.2f") for r in rs),
            ", ".join(fmt(r["file_max"], "%.0f") for r in rs)))


def slow_table(runs, slow):
    print("| run | slow frames | by quarter of the run | in file step | CPU ms, all frames | CPU ms, slow frames | "
          "slow frames in a card stall | where the thread slept (samples in the file step of slow frames) |")
    print("|---|---|---|---|---|---|---|---|")
    for r in runs:
        w = r.get("slow_wchans") or {}
        top = sorted(w.items(), key=lambda kv: -kv[1])[:4]
        print("| %s | %d | %s | %s | %s | %s | %s | %s |" % (
            r["name"], len(r["slow_frames"]), " ".join(str(q) for q in r["quarters"]),
            fmt(100.0 * r["slow_file_share"] if r["slow_file_share"] is not None else None, "%.0f %%"),
            fmt(r["cpu_median"], "%.1f"), fmt(r["slow_cpu_median"], "%.1f"),
            fmt(r.get("slow_in_card_stall"), "%d"),
            ", ".join("%s %d" % kv for kv in top) or "–"))


def steps_table(runs):
    names = {"split": ["encode", "open (truncates)", "write", "close"],
             "inplace": ["encode", "open (no O_TRUNC)", "write", "ftruncate and close"],
             "ren": ["write_png to .tmp", "rename"]}
    for prefix, labels in names.items():
        rs = [r for r in runs if r["variant"].startswith(prefix)]
        if not rs:
            continue
        print()
        print("| run | " + " | ".join("%s: median, slowest, lost s" % l for l in labels) + " |")
        print("|---|" + "---|" * len(labels))
        for r in rs:
            cells = []
            for i in range(len(labels)):
                k = "s%d" % (i + 1)
                cells.append("%s, %s, %s" % (fmt(r.get(k + "_median"), "%.3f"),
                                             fmt(r.get(k + "_max"), "%.1f"),
                                             fmt(r.get(k + "_excess_s"), "%.2f")))
            print("| %s | %s |" % (r["name"], " | ".join(cells)))


def permutation_p(a, b):
    """Two-sided exact permutation test of mean(a) - mean(b): the share of
    the ways to split the runs into groups of len(a) and len(b) whose
    difference is at least as large."""
    import itertools
    pooled = a + b
    observed = abs(statistics.mean(a) - statistics.mean(b))
    total = hits = 0
    for idx in itertools.combinations(range(len(pooled)), len(a)):
        chosen = set(idx)
        x = [pooled[i] for i in chosen]
        y = [pooled[i] for i in range(len(pooled)) if i not in chosen]
        total += 1
        if abs(statistics.mean(x) - statistics.mean(y)) >= observed - 1e-12:
            hits += 1
    return hits / total


def pool_table(runs):
    """For each way of writing, the runs with the pool on against those with
    it off: the time lost to frames over the median, and the frames over 100
    ms, per run, with an exact permutation test of the means."""
    base = {}
    for r in runs:
        m = re.match(r"(.*)-(on|off)$", r["variant"])
        if m:
            base.setdefault(m.group(1), {}).setdefault(m.group(2), []).append(r)
    print("| writing | pool | runs | lost s, each run | mean | frames over 100 ms, each run | mean | "
          "p (lost s) | p (over 100) |")
    print("|---|---|---|---|---|---|---|---|---|")
    for b, arms in base.items():
        if "on" not in arms or "off" not in arms:
            continue
        lost = {k: [r["excess_s"] for r in v] for k, v in arms.items()}
        slow = {k: [r["over100"] for r in v] for k, v in arms.items()}
        p_lost = permutation_p(lost["on"], lost["off"])
        p_slow = permutation_p(slow["on"], slow["off"])
        for k in ("on", "off"):
            print("| %s | %s | %d | %s | %.2f | %s | %.1f | %s | %s |" % (
                b, k, len(arms[k]), ", ".join("%.2f" % v for v in lost[k]), statistics.mean(lost[k]),
                ", ".join("%d" % v for v in slow[k]), statistics.mean(slow[k]),
                "%.2f" % p_lost if k == "on" else "", "%.2f" % p_slow if k == "on" else ""))


def timeline(r, frame_no, span):
    frames, samples = r["frames"], r["samples"]
    later = frames[1:]
    if frame_no is None:
        f = max(later, key=lambda x: x["wall"])
    else:
        f = frames[frame_no]
    t0 = f["t_start"] - span
    t1 = f["t_start"] + f["wall"] / 1000.0 + span
    print("Run %s, frame %d: wall %.1f ms, file step %.1f ms, CPU %s ms" % (
        r["name"], int(f["frame"]), f["wall"], f["file"], fmt(f.get("cpu"), "%.1f")))
    print()
    print("| t (ms) | frame | Dirty kB | Writeback kB | in flight | writes done | flushes | thread | wchan | jbd2 |")
    print("|---|---|---|---|---|---|---|---|---|---|")
    base = f["t_start"]
    frame_at = [(x["t_start"], x) for x in frames]
    last_ios = last_fl = None
    for s in window(samples, t0, t1):
        cur = None
        for ts, x in frame_at:
            if ts <= s["t"]:
                cur = x
            else:
                break
        label = ""
        if cur is not None and s["t"] <= cur["t_start"] + cur["wall"] / 1000.0:
            fs = cur["t_start"] + (cur["read"] + cur["record"] + cur["colormap"]) / 1000.0
            label = "%d%s" % (int(cur["frame"]), " file" if s["t"] >= fs else "")
        ios = s.get("wr_ios")
        fl = s.get("flush_ios")
        d_ios = "" if last_ios is None or ios is None else "%+d" % (ios - last_ios)
        d_fl = "" if last_fl is None or fl is None else "%+d" % (fl - last_fl)
        last_ios, last_fl = ios, fl
        print("| %.0f | %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (
            (s["t"] - base) * 1000.0, label, fmt(s.get("dirty"), "%d"), fmt(s.get("writeback"), "%d"),
            fmt(s.get("in_flight"), "%d"), d_ios, d_fl, s.get("state"), s.get("wchan"), s.get("jbd2_state")))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("logs")
    ap.add_argument("--slow", type=float, default=100.0)
    ap.add_argument("--timeline")
    ap.add_argument("--frame", type=int)
    ap.add_argument("--span", type=float, default=0.3)
    a = ap.parse_args()
    plan = os.path.join(a.logs, "plan.txt")
    if os.path.exists(plan):
        names = [line.split()[0] for line in open(plan) if line.strip()]
    else:
        names = sorted(os.path.basename(p)[:-len(".frames.tsv")]
                       for p in glob.glob(os.path.join(a.logs, "*.frames.tsv")))
    runs = [r for r in (analyze_run(a.logs, n, a.slow) for n in names) if r]
    if not runs:
        sys.exit("no runs in " + a.logs)
    if a.timeline:
        r = next((r for r in runs if r["name"] == a.timeline), None)
        if not r:
            sys.exit("no run " + a.timeline)
        timeline(r, a.frame, a.span)
        return
    print("## Runs, in the order they ran (ms; frames after the first; bursts: %d or more frames in a row over %.0f ms)" % (3, a.slow))
    print()
    run_table(runs)
    print()
    print("## Variants")
    print()
    variant_table(runs)
    print()
    print("## The pool on against off")
    print()
    pool_table(runs)
    print()
    print("## Slow frames (over %.0f ms)" % a.slow)
    print()
    slow_table(runs, a.slow)
    steps_table(runs)


if __name__ == "__main__":
    main()
