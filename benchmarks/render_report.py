#!/usr/bin/env python3
"""Aggregate raw TSV logs + NumPy JSON into a schema v1 JSON snapshot and render Markdown."""

import argparse
import datetime
import json
import os
import platform
import statistics
import sys


def percentile(values, p):
    if not values:
        return 0.0
    s = sorted(values)
    if len(s) == 1:
        return float(s[0])
    k = (len(s) - 1) * (p / 100.0)
    lo = int(k)
    hi = min(lo + 1, len(s) - 1)
    frac = k - lo
    return float(s[lo] + frac * (s[hi] - s[lo]))


def summarize(values):
    if not values:
        return None
    return {
        "samples": len(values),
        "min_us": float(min(values)),
        "median_us": float(statistics.median(values)),
        "p95_us": percentile(values, 95.0),
        "mean_us": float(statistics.fmean(values)),
        "max_us": float(max(values)),
        "times_us": [float(v) for v in values],
    }


def parse_runner_log(path):
    meta = {}
    info = {}
    bw = {}
    profiles = {}
    benches = {}
    samples = {}
    done = False

    with open(path, "r", encoding="utf-8") as f:
        for raw in f:
            line = raw.rstrip("\r\n")
            if not line:
                continue
            parts = line.split("\t")
            tag = parts[0]
            if tag == "META" and len(parts) >= 3:
                meta[parts[1]] = parts[2]
            elif tag == "INFO" and len(parts) >= 3:
                info[parts[1]] = parts[2]
            elif tag == "BW" and len(parts) >= 3:
                bw[parts[1]] = parts[2]
            elif tag == "PROFILE" and len(parts) >= 5:
                labels = parts[5].split(",") if len(parts) >= 6 and parts[5] else []
                profiles[parts[1]] = {
                    "dispatches": int(parts[2]),
                    "waits": int(parts[3]),
                    "clock": parts[4],
                    "labels": labels,
                }
            elif tag == "BENCH" and len(parts) >= 6:
                benches[parts[1]] = {
                    "n": int(parts[2]),
                    "warmup": int(parts[3]),
                    "clock": parts[4],
                    "gpu_samples": int(parts[5]),
                }
            elif tag == "SAMPLES" and len(parts) >= 4:
                name, kind = parts[1], parts[2]
                vals = [float(x) for x in parts[3].split(",") if x]
                samples.setdefault(name, {})[kind] = vals
            elif tag == "DONE" and len(parts) >= 2 and parts[1] == "OK":
                done = True

    if not done:
        raise RuntimeError(f"runner log did not finish with DONE\\tOK: {path}")

    # Cast typed info/bw fields
    typed_info = {}
    for k, v in info.items():
        if k in ("max_workgroups", "max_storage_buffer_size", "max_storage_buffers"):
            typed_info[k] = int(v)
        elif k in ("timestamp_query", "subgroups", "memory_budget"):
            typed_info[k] = v == "1"
        else:
            typed_info[k] = v

    typed_bw = None
    if bw:
        typed_bw = {
            "bytes": int(bw.get("bytes", 0)),
            "transferred_bytes": int(bw.get("transferred_bytes", 0)),
            "iterations": int(bw.get("iterations", 0)),
            "time_us": float(bw.get("time_us", 0.0)),
            "bandwidth_gb_s": float(bw["bandwidth_gb_s"]) if bw.get("bandwidth_gb_s") else None,
            "clock": bw.get("clock", "cpu"),
        }

    workloads = {}
    for name, bmeta in benches.items():
        sdict = samples.get(name, {})
        pmeta = profiles.get(name, {})
        workloads[name] = {
            "wall": summarize(sdict.get("wall", [])),
            "gpu": summarize(sdict.get("gpu", [])) if sdict.get("gpu") else None,
            "dispatches": pmeta.get("dispatches"),
            "waits": pmeta.get("waits"),
            "labels": pmeta.get("labels", []),
            "clock": bmeta["clock"],
        }

    return {
        "meta": meta,
        "info": typed_info,
        "bandwidth": typed_bw,
        "workloads": workloads,
    }


def fmt_us(val):
    if val is None:
        return "n/a"
    return f"{val:.1f}"


def fmt_bytes(n):
    if n is None:
        return "n/a"
    if n >= 1024 * 1024:
        return f"{n / (1024 * 1024):.2f} MiB"
    if n >= 1024:
        return f"{n / 1024:.1f} KiB"
    return f"{n} B"


def fmt_speedup(base_us, other_us):
    if not base_us or not other_us or other_us <= 0:
        return "n/a"
    return f"{base_us / other_us:.2f}x"


def render_markdown(doc):
    lines = []
    env = doc["environment"]
    gpu = doc["gpu"]
    mode = doc["mode"]
    lines.append(f"### Benchmark Summary ({gpu.get('device', 'unknown')} / {mode} mode)")
    lines.append("")
    lines.append(
        f"- **Host**: `{env['os']} {env['arch']}` | "
        f"**GPU**: `{gpu.get('device', 'unknown')}` (`{gpu.get('backend', '')} {gpu.get('api_version', '')}`, "
        f"type=`{gpu.get('device_type', '')}`, max_storage_buffers=`{gpu.get('max_storage_buffers', 'n/a')}`, "
        f"timestamps=`{gpu.get('timestamp_query', False)}`)"
    )
    bw = doc.get("bandwidth")
    if bw and bw.get("bandwidth_gb_s") is not None:
        lines.append(
            f"- **Device Copy Bandwidth**: `{bw['bandwidth_gb_s']:.2f} GB/s` "
            f"({bw['bytes'] // (1024 * 1024)} MiB x {bw['iterations']}, clock=`{bw['clock']}`)"
        )
    versions = doc.get("versions", {})
    if versions:
        vparts = [f"{k}=`{v}`" for k, v in versions.items() if v]
        lines.append(f"- **Versions**: {', '.join(vparts)}")
    lines.append(f"- **Iterations**: `n={doc['n']}`, `warmup={doc['warmup']}`, schema=`{doc['schema']}`")
    lines.append("")

    # Binary size & startup table
    lines.append("#### Binary Sizes & Process Startup (launch -> GPU.info -> exit)")
    lines.append("")
    lines.append("| Runtime | Binary Size | Startup Median (ms) | Startup Min (ms) | Startup P95 (ms) |")
    lines.append("|---|---:|---:|---:|---:|")
    for rt in ("c", "spinel", "mruby", "numpy"):
        rinfo = doc["runtimes"].get(rt)
        if not rinfo:
            continue
        bsize = fmt_bytes(rinfo.get("binary_size_bytes"))
        st = rinfo.get("startup_ms")
        if st:
            lines.append(
                f"| `{rt}` | {bsize} | {st['median_ms']:.2f} | {st['min_ms']:.2f} | {st['p95_ms']:.2f} |"
            )
        else:
            lines.append(f"| `{rt}` | {bsize} | n/a | n/a | n/a |")
    lines.append("")

    # Collect ordered workload list
    workload_names = list(doc["workloads"].keys())
    runtime_order = [rt for rt in ("mruby", "spinel", "c", "numpy") if rt in doc["runtimes"]]

    lines.append("#### Workload Timings (median wall µs / GPU µs / speedup vs NumPy)")
    lines.append("")
    hdr = ["Workload", "Dispatches"]
    for rt in runtime_order:
        if rt == "numpy":
            hdr.append("NumPy CPU med (µs)")
        else:
            hdr.append(f"{rt} wall med (µs)")
            hdr.append(f"{rt} GPU med (µs)")
            hdr.append(f"{rt} vs NumPy")
    lines.append("| " + " | ".join(hdr) + " |")
    sep = ["---", "---:"]
    for rt in runtime_order:
        if rt == "numpy":
            sep.append("---:")
        else:
            sep.extend(["---:", "---:", "---:"])
    lines.append("| " + " | ".join(sep) + " |")

    for wname in workload_names:
        wdata = doc["workloads"][wname]
        np_med = None
        if "numpy" in wdata and wdata["numpy"].get("wall"):
            np_med = wdata["numpy"]["wall"]["median_us"]
        disp = None
        for rt in ("mruby", "spinel", "c"):
            if rt in wdata and wdata[rt].get("dispatches") is not None:
                disp = wdata[rt]["dispatches"]
                break
        row = [f"`{wname}`", str(disp) if disp is not None else "n/a"]
        for rt in runtime_order:
            entry = wdata.get(rt)
            if not entry or not entry.get("wall"):
                if rt == "numpy":
                    row.append("n/a")
                else:
                    row.extend(["n/a", "n/a", "n/a"])
                continue
            wmed = entry["wall"]["median_us"]
            if rt == "numpy":
                row.append(fmt_us(wmed))
            else:
                gmed = entry["gpu"]["median_us"] if entry.get("gpu") else None
                row.append(fmt_us(wmed))
                row.append(fmt_us(gmed))
                row.append(fmt_speedup(np_med, wmed))
        lines.append("| " + " | ".join(row) + " |")
    lines.append("")

    # Accuracy summary
    lines.append("#### Accuracy vs NumPy / SciPy float32 (max abs error)")
    lines.append("")
    gpu_rts = [rt for rt in ("mruby", "spinel", "c") if rt in doc["runtimes"]]
    lines.append("| Workload | " + " | ".join(f"{rt} max_abs" for rt in gpu_rts) + " |")
    lines.append("|---|" + "|".join("---:" for _ in gpu_rts) + "|")
    for wname in workload_names:
        wdata = doc["workloads"][wname]
        cols = [f"`{wname}`"]
        for rt in gpu_rts:
            acc = wdata.get(rt, {}).get("accuracy")
            if acc is None:
                cols.append("n/a")
            else:
                status = "OK" if acc.get("ok") else "FAIL"
                cols.append(f"{acc['max_abs']:.2e} ({status})")
        lines.append("| " + " | ".join(cols) + " |")
    lines.append("")
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description="Build schema JSON and render Markdown summary")
    parser.add_argument("--mode", required=True)
    parser.add_argument("--n", type=int, required=True)
    parser.add_argument("--warmup", type=int, required=True)
    parser.add_argument("--runner-log", action="append", default=[], help="runtime=path")
    parser.add_argument("--numpy-json", required=True)
    parser.add_argument("--meta-json", required=True)
    parser.add_argument("--json-out", required=True)
    parser.add_argument("--md-out", default=None)
    args = parser.parse_args()

    with open(args.numpy_json, "r", encoding="utf-8") as f:
        np_doc = json.load(f)
    with open(args.meta_json, "r", encoding="utf-8") as f:
        extra_meta = json.load(f)

    parsed = {}
    for spec in args.runner_log:
        rt, path = spec.split("=", 1)
        parsed[rt] = parse_runner_log(path)

    primary = parsed.get("mruby") or next(iter(parsed.values()))
    runtimes = {}
    for rt, rdoc in parsed.items():
        rmeta = extra_meta.get("runtimes", {}).get(rt, {})
        runtimes[rt] = {
            "binary_size_bytes": rmeta.get("binary_size_bytes"),
            "startup_ms": rmeta.get("startup_ms"),
            "ruby_engine": rdoc["meta"].get("ruby_engine"),
            "ruby_version": rdoc["meta"].get("ruby_version"),
        }
    np_rmeta = extra_meta.get("runtimes", {}).get("numpy", {})
    runtimes["numpy"] = {
        "binary_size_bytes": None,
        "startup_ms": np_rmeta.get("startup_ms"),
        "numpy_version": np_doc.get("numpy_version"),
        "scipy_version": np_doc.get("scipy_version"),
    }

    workload_names = list(np_doc["timings"].keys())
    workloads = {}
    for wname in workload_names:
        entry = {}
        for rt, rdoc in parsed.items():
            if wname in rdoc["workloads"]:
                w = dict(rdoc["workloads"][wname])
                w["accuracy"] = np_doc.get("accuracy", {}).get(rt, {}).get(wname)
                entry[rt] = w
        if wname in np_doc["timings"]:
            entry["numpy"] = np_doc["timings"][wname]
        workloads[wname] = entry

    doc = {
        "schema": "mruby-gpu-benchmarks/1",
        "timestamp_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "mode": args.mode,
        "n": args.n,
        "warmup": args.warmup,
        "environment": {
            "os": platform.system(),
            "release": platform.release(),
            "arch": platform.machine(),
            "host_label": extra_meta.get("host_label"),
        },
        "gpu": primary["info"],
        "bandwidth": primary["bandwidth"],
        "versions": extra_meta.get("versions", {}),
        "runtimes": runtimes,
        "workloads": workloads,
    }

    os.makedirs(os.path.dirname(os.path.abspath(args.json_out)), exist_ok=True)
    with open(args.json_out, "w", encoding="utf-8") as f:
        json.dump(doc, f, indent=2)
        f.write("\n")

    md = render_markdown(doc)
    if args.md_out:
        with open(args.md_out, "w", encoding="utf-8") as f:
            f.write(md)
    print(md)
    return 0


if __name__ == "__main__":
    sys.exit(main())
