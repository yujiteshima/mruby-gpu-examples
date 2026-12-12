#!/usr/bin/env python3
"""The figures of the report on examples#11, from the logs of matrix.sh.

    python plot.py summary LOGS [LOGS ...] OUT.png
    python plot.py timeline LOGS NAME OUT.png [--from S] [--to S]

summary: the slowest frame of each run, one dot per run, by way of writing,
with the pool on (blue circles) and off (orange squares), on a log scale; the
runs of all the LOGS directories, in their order.
timeline: one run, or the part of it from S to S seconds after its first
frame, in three panels that share the time axis: the wall time of each frame,
Writeback from /proc/meminfo, and the card's write requests in flight. Needs
matplotlib (example1/requirements.txt); reads the logs with analyze.py.
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import analyze  # noqa: E402

import matplotlib  # noqa: E402
import matplotlib.ticker  # noqa: E402
matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

# The first slots of the dataviz skill's validated palette (light mode), and
# its text inks.
BLUE, ORANGE, AQUA = "#257de0", "#f47230", "#00b894"
TEXT, TEXT2, GRID = "#191919", "#666666", "#e6e6e6"

plt.rcParams.update({
    "font.size": 9, "axes.edgecolor": TEXT2, "axes.labelcolor": TEXT, "xtick.color": TEXT2,
    "ytick.color": TEXT2, "axes.spines.top": False, "axes.spines.right": False,
    "axes.grid": True, "grid.color": GRID, "grid.linewidth": 0.6, "axes.axisbelow": True,
    "text.color": TEXT, "legend.frameon": False,
})


def load(logs):
    plan = os.path.join(logs, "plan.txt")
    names = [line.split()[0] for line in open(plan) if line.strip()]
    return [r for r in (analyze.analyze_run(logs, n, 100.0) for n in names) if r]


def log_ms_axis(ax, values):
    """A log axis in ms with plain numbers on its ticks."""
    ax.set_yscale("log")
    ticks = [t for t in (5, 10, 20, 30, 50, 100, 200, 500, 1000, 2000, 5000)
             if min(values) / 1.5 <= t <= max(values) * 1.5]
    ax.set_yticks(ticks)
    ax.yaxis.set_major_formatter(matplotlib.ticker.FuncFormatter(lambda v, _: "%g" % v))
    ax.yaxis.set_minor_formatter(matplotlib.ticker.NullFormatter())


def summary(logs_dirs, out):
    runs = [r for logs in logs_dirs for r in load(logs) if r["variant"].endswith(("-on", "-off"))]
    order = []
    for r in runs:
        b = r["variant"].rsplit("-", 1)[0]
        if b not in order:
            order.append(b)
    labels = {"sd": "write_png\n(as now)", "shm": "write_png\nto tmpfs", "ren": "temporary\nfile, rename",
              "split": "open, write,\nclose", "inplace": "no O_TRUNC,\nftruncate",
              "b": "write_png,\nback to back,\n2000 frames"}
    fig, ax = plt.subplots(figsize=(7.6, 3.5), dpi=150)
    for i, b in enumerate(order):
        for arm, color, marker, dx in (("on", BLUE, "o", -0.12), ("off", ORANGE, "s", 0.12)):
            ys = [r["max"] for r in runs if r["variant"] == b + "-" + arm]
            ax.scatter([i + dx] * len(ys), ys, s=26, color=color, marker=marker,
                       edgecolors="white", linewidths=0.8, zorder=3,
                       label=("pool on" if arm == "on" else "pool off") if i == 0 else None)
    log_ms_axis(ax, [r["max"] for r in runs] + [r["median"] for r in runs])
    ax.set_xticks(range(len(order)))
    ax.set_xticklabels([labels.get(b, b) for b in order])
    ax.set_ylabel("slowest frame (ms)")
    ax.set_xlim(-0.6, len(order) - 0.4)
    ax.legend(loc="upper right")
    ax.set_title("The slowest frame of each run (1200 frames unless marked); the median frame is 28 to 31 ms",
                 fontsize=9, color=TEXT, loc="left")
    fig.tight_layout()
    fig.savefig(out)


def timeline(logs, name, out, t_from, t_to):
    r = next((x for x in load(logs) if x["name"] == name), None)
    if r is None:
        sys.exit("no run " + name)
    frames, samples = r["frames"][1:], r["samples"]
    t0 = frames[0]["t_start"]
    lo = t_from if t_from is not None else 0.0
    hi = t_to if t_to is not None else frames[-1]["t_start"] - t0 + 1.0
    fx = [f["t_start"] - t0 for f in frames if lo <= f["t_start"] - t0 <= hi]
    fy = [f["wall"] for f in frames if lo <= f["t_start"] - t0 <= hi]
    ss = [s for s in samples if s["t"] is not None and lo <= s["t"] - t0 <= hi]
    sx = [s["t"] - t0 for s in ss]
    fig, axes = plt.subplots(3, 1, figsize=(7.0, 5.0), dpi=150, sharex=True,
                             gridspec_kw={"height_ratios": [2, 1, 1]})
    axes[0].scatter(fx, fy, s=9, color=BLUE, edgecolors="none", zorder=3)
    log_ms_axis(axes[0], fy)
    axes[0].set_ylabel("frame (ms)")
    axes[0].set_title("Run %s: each frame, and the card while it ran" % name, fontsize=9, loc="left")
    axes[1].plot(sx, [s["writeback"] for s in ss], color=ORANGE, linewidth=1.2)
    axes[1].set_ylabel("Writeback (kB)")
    axes[1].set_ylim(bottom=0)
    axes[2].step(sx, [s["in_flight"] for s in ss], where="post", color=AQUA, linewidth=1.2)
    axes[2].set_ylabel("requests\nin flight")
    axes[2].set_ylim(bottom=0)
    axes[2].set_xlabel("seconds after frame 1 (each frame at the time it started)")
    fig.tight_layout()
    fig.savefig(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("kind", choices=["summary", "timeline"])
    ap.add_argument("logs")
    ap.add_argument("rest", nargs="+")
    ap.add_argument("--from", dest="t_from", type=float)
    ap.add_argument("--to", dest="t_to", type=float)
    a = ap.parse_args()
    if a.kind == "summary":
        summary([a.logs] + a.rest[:-1], a.rest[-1])
    else:
        timeline(a.logs, a.rest[0], a.rest[1], a.t_from, a.t_to)


if __name__ == "__main__":
    main()
