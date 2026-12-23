#!/usr/bin/env python3
"""Side-by-side Markdown comparison across 2+ saved benchmark JSON snapshots.

Usage:
    python3 benchmarks/compare_results.py result_a.json result_b.json [result_c.json ...]
"""

import argparse
import json
import sys


def load_doc(path):
    with open(path, "r", encoding="utf-8") as f:
        doc = json.load(f)
    if doc.get("schema") != "mruby-gpu-benchmarks/1":
        raise ValueError(f"{path}: unexpected schema {doc.get('schema')!r}")
    return doc


def doc_label(doc):
    env = doc.get("environment", {})
    gpu = doc.get("gpu", {})
    if env.get("host_label"):
        return env["host_label"]
    return f"{gpu.get('device', 'unknown')} ({env.get('arch', '')}, {doc.get('mode', '')})"


def fmt_us(val):
    if val is None:
        return "n/a"
    return f"{val:.1f}"


def fmt_mb(n):
    if n is None:
        return "n/a"
    return f"{n / (1024 * 1024):.2f} MiB"


def main() -> int:
    parser = argparse.ArgumentParser(description="Compare 2+ mruby-gpu-benchmarks/1 JSON files")
    parser.add_argument("files", nargs="+", help="Two or more JSON files to compare")
    parser.add_argument(
        "--runtime",
        default="mruby",
        choices=["mruby", "spinel", "c", "numpy"],
        help="Primary runtime column for workload timing table (default: mruby)",
    )
    parser.add_argument(
        "--metric",
        default="wall",
        choices=["wall", "gpu"],
        help="Timing metric to compare (default: wall)",
    )
    args = parser.parse_args()

    if len(args.files) < 2:
        print("compare_results.py: provide at least 2 JSON result files", file=sys.stderr)
        return 2

    docs = [load_doc(p) for p in args.files]
    labels = [doc_label(d) for d in docs]

    print(f"### Cross-Device Benchmark Comparison (`{args.runtime}`, median `{args.metric}` µs)")
    print("")

    # Device / bandwidth / startup summary
    print("| Metric | " + " | ".join(labels) + " |")
    print("|---|" + "|".join("---:" for _ in docs) + "|")
    print("| Mode | " + " | ".join(f"`{d.get('mode', 'n/a')}`" for d in docs) + " |")
    print("| Arch | " + " | ".join(f"`{d['environment'].get('arch', 'n/a')}`" for d in docs) + " |")
    print(
        "| Device | "
        + " | ".join(f"`{d['gpu'].get('device', 'n/a')}`" for d in docs)
        + " |"
    )
    print(
        "| Bandwidth (GB/s) | "
        + " | ".join(
            f"{d['bandwidth']['bandwidth_gb_s']:.2f}"
            if d.get("bandwidth") and d["bandwidth"].get("bandwidth_gb_s") is not None
            else "n/a"
            for d in docs
        )
        + " |"
    )
    for rt in ("c", "spinel", "mruby"):
        print(
            f"| `{rt}` binary | "
            + " | ".join(
                fmt_mb(d["runtimes"].get(rt, {}).get("binary_size_bytes"))
                for d in docs
            )
            + " |"
        )
        print(
            f"| `{rt}` startup (ms) | "
            + " | ".join(
                f"{d['runtimes'][rt]['startup_ms']['median_ms']:.2f}"
                if d["runtimes"].get(rt, {}).get("startup_ms")
                else "n/a"
                for d in docs
            )
            + " |"
        )
    print("")

    # Workload union preserving order
    workloads = []
    for d in docs:
        for w in d.get("workloads", {}).keys():
            if w not in workloads:
                workloads.append(w)

    print(f"#### Workload Median `{args.metric}` Time (µs) — `{args.runtime}`")
    print("")
    print("| Workload | " + " | ".join(labels) + " |")
    print("|---|" + "|".join("---:" for _ in docs) + "|")
    for w in workloads:
        cols = [f"`{w}`"]
        for d in docs:
            entry = d.get("workloads", {}).get(w, {}).get(args.runtime)
            if entry and entry.get(args.metric):
                cols.append(fmt_us(entry[args.metric]["median_us"]))
            else:
                cols.append("n/a")
        print("| " + " | ".join(cols) + " |")
    print("")
    return 0


if __name__ == "__main__":
    sys.exit(main())
