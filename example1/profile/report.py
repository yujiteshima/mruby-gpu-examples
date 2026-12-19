#!/usr/bin/env python3
"""Reads the samples of profile_frame.rb and says whose CPU time they are.

    python3 report.py SAMPLES MRUBY --frames N [--top 25] [--detail 8]

SAMPLES is the file that `profile_frame.rb ... samples=FILE` wrote, MRUBY the
mruby that ran it (built with profile/build_config.rb), and N the number of
frames sampled: one less than profile_frame.rb ran, as the first is left out.
It needs `nm` and `addr2line` (binutils), and runs on the machine that has
the binary.

A sample is the step that was running, two clocks, and the stack: the program
counter, the link register and the return addresses of the frame records.
Each address gets the function that holds it, from the binary's symbol table,
and each function a kind, from the source file its debug information names:

    vm      mrb_vm_exec, the interpreter's loop
    gc      src/gc.c
    gem     a GPU gem's C (mruby-gpu-*)
    core    the rest of mruby: its core and the default gems
    probe   the frame-profile gem
    lib     a shared library: libc, the Vulkan driver, ...

The sample's owner is found by walking from the program counter outwards, up
to the first mrb_vm_exec:

    GC      a function of gc.c is on the way: a collection, whoever started it
    C       otherwise, a gem's function is on the way: the gem's C and
            everything it called (mruby's API, libc, the driver, the kernel)
    Ruby    otherwise: the interpreter running Ruby code, and the C of mruby's
            own classes that the code called

A sample's weight is the CPU time of the thread since the sample before it,
so a sample taken while the thread was blocked weighs nothing. The wall time
since the sample before it, less that CPU time, is counted as blocked.
"""
import argparse
import bisect
import collections
import os
import re
import subprocess
import sys

STEPS = [
    "GPU.profile starts", "cam.read_gray", "GPU::SFloat.cast(frame)", "[112...368, 192...448]",
    "img.fft2", "f.reshape, twice", "low.(x, y)", "*", ".ifft2", ".real", "out.colormap",
    '.write_png("lowpass.png")', "GPU.profile ends", "(between two frames)",
]
BETWEEN = len(STEPS) - 1


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("samples")
    ap.add_argument("mruby")
    ap.add_argument("--frames", type=int, required=True)
    ap.add_argument("--top", type=int, default=25)
    ap.add_argument("--detail", type=int, default=8)
    args = ap.parse_args()

    maps = []          # (start, end, offset, path)
    samples = []       # (step, wall_ns, cpu_ns, [addresses])
    dropped = 0
    with open(args.samples) as f:
        for line in f:
            if line.startswith("M "):
                m = re.match(r"M ([0-9a-f]+)-([0-9a-f]+) (\S+) ([0-9a-f]+) \S+ \S+\s*(.*)", line)
                maps.append((int(m.group(1), 16), int(m.group(2), 16), int(m.group(4), 16), m.group(5).strip()))
            elif line.startswith("D "):
                dropped = int(line.split()[1])
            elif line.startswith("S "):
                w = line.split()
                samples.append((int(w[1]), int(w[2]), int(w[3]), [int(a, 16) for a in w[4:]]))
    maps.sort()
    starts = [m[0] for m in maps]
    binary = os.path.realpath(args.mruby)
    base = min(m[0] - m[2] for m in maps if m[3] and os.path.realpath(m[3]) == binary)

    # The binary's functions, by address, and the kind of each.
    nm = subprocess.run(["nm", "-n", "--defined-only", binary], capture_output=True, text=True, check=True).stdout
    funcs = []
    for line in nm.splitlines():
        w = line.split()
        if len(w) == 3 and w[1] in "tTwW":
            funcs.append((int(w[0], 16), w[2]))
    fstarts = [a for a, _ in funcs]
    a2l = subprocess.run(["addr2line", "-e", binary], input="\n".join(hex(a) for a in fstarts),
                         capture_output=True, text=True, check=True).stdout.splitlines()

    def kind_of(name, path):
        m = re.search(r"/mruby-gpu-(\w+)/", path)
        if m:
            return "gem:" + m.group(1)
        if "frame_profile.c" in path:
            return "probe"
        if path.split(":")[0].endswith("/src/gc.c"):
            return "gc"
        if name == "mrb_vm_exec":
            return "vm"
        return "core"
    fkind = [kind_of(name, path) for (_, name), path in zip(funcs, a2l)]

    libsyms = {}

    def lib_name(path, offset):
        """The exported function of a shared library that holds a file offset, or None."""
        if path not in libsyms:
            table = []
            if path.startswith("/"):
                out = subprocess.run(["nm", "-D", "-n", "--defined-only", path], capture_output=True, text=True).stdout
                for line in out.splitlines():
                    w = line.split()
                    if len(w) == 3 and w[1] in "tTwWi":
                        table.append((int(w[0], 16), w[2].split("@")[0]))
            libsyms[path] = ([a for a, _ in table], table)
        keys, table = libsyms[path]
        k = bisect.bisect_right(keys, offset) - 1
        return table[k][1] if k >= 0 else None

    cache = {}

    def lookup(addr):
        """(kind, name) of the code at addr."""
        if addr in cache:
            return cache[addr]
        i = bisect.bisect_right(starts, addr) - 1
        res = ("lib:?", "?")
        if i >= 0 and addr < maps[i][1]:
            path = maps[i][3]
            if path and os.path.realpath(path) == binary:
                k = bisect.bisect_right(fstarts, addr - base) - 1
                res = (fkind[k], funcs[k][1]) if k >= 0 else ("core", "?")
            else:
                lib = os.path.basename(path) if path else "anonymous"
                lib = re.sub(r"\.so[.\d]*$", "", lib)
                # Good enough for libc; a driver exports almost nothing.
                name = lib_name(path, addr - maps[i][0] + maps[i][2]) if lib == "libc" else None
                res = ("lib:" + lib, f"{lib}:{name}" if name else lib)
        cache[addr] = res
        return res

    cpu_owner = collections.defaultdict(lambda: collections.Counter())    # step -> owner -> ns
    blocked = collections.Counter()                                       # step -> ns
    count = collections.Counter()
    where = collections.defaultdict(lambda: collections.Counter())        # owner -> where the pc is -> ns
    self_time = collections.defaultdict(lambda: collections.Counter())    # owner -> function -> ns
    gem_time = collections.Counter()                                      # the gem that owns a C sample -> ns
    blocked_in = collections.Counter()
    step_detail = collections.defaultdict(lambda: collections.Counter())  # step -> (owner, nearest function of the binary, pc) -> ns
    prev = None
    for step, wall, cpu, addrs in samples:
        if prev is None:
            prev = (wall, cpu)
            continue
        dw, dc = wall - prev[0], cpu - prev[1]
        prev = (wall, cpu)
        frames = [lookup(addrs[0])] + [lookup(a - 1) for a in addrs[1:]]
        kinds = [k for k, _ in frames]
        reached = "vm" in kinds
        upto = kinds[:kinds.index("vm")] if reached else kinds
        gems = [k[4:] for k in upto if k.startswith("gem:")]
        gem = gems[0] if gems else None
        if "gc" in upto:
            owner = "GC"
        elif gems:
            owner = "C"
        elif "probe" in upto:
            owner = "probe"
        elif reached:
            owner = "Ruby"
        else:
            owner = "?"                # the walk ended before it reached the interpreter
        count[step] += 1
        cpu_owner[step][owner] += dc
        blocked[step] += max(dw - dc, 0)
        nearest = next((nm_ for k, nm_ in frames if not k.startswith("lib:")), "?")
        step_detail[step][(owner, nearest, frames[0][1] if frames[0][0].startswith("lib:") else "itself")] += dc
        if step != BETWEEN:
            kind, name = frames[0]
            where[owner][kind] += dc
            self_time[owner][(kind, name)] += dc
            if owner == "C":
                gem_time[gem] += dc
            if dw - dc > dc:
                blocked_in[" < ".join(n for _, n in frames[:6])] += dw - dc

    n = args.frames
    ms = lambda ns: ns / 1e6 / n
    owners = ["Ruby", "C", "GC", "probe", "?"]
    print(f"{len(samples)} samples, {dropped} dropped, {n} frames; ms a frame, from the samples")
    print(f"{'step':28s} {'samples':>8s} {'CPU':>8s} " + " ".join(f"{o:>8s}" for o in owners) + f" {'blocked':>8s}")
    total = collections.Counter()
    for s in range(len(STEPS)):
        if s == BETWEEN:
            print()
        row = cpu_owner[s]
        print(f"{STEPS[s]:28s} {count[s]:8d} {ms(sum(row.values())):8.3f} " +
              " ".join(f"{ms(row[o]):8.3f}" for o in owners) + f" {ms(blocked[s]):8.3f}")
        if s != BETWEEN:
            total.update(row)
            total["blocked"] += blocked[s]
            total["samples"] += count[s]
    cpu = sum(total[o] for o in owners)
    print()
    print(f"{'a frame':28s} {total['samples']:8d} {ms(cpu):8.3f} " +
          " ".join(f"{ms(total[o]):8.3f}" for o in owners) + f" {ms(total['blocked']):8.3f}")
    print(f"{'share of the CPU time':28s} {'':8s} {'':8s} " + " ".join(f"{100.0 * total[o] / cpu:7.1f}%" for o in owners))

    print("\nThe C time of a frame, by the gem whose function is nearest on the stack (ms):")
    for gem, ns in gem_time.most_common():
        print(f"  {gem:12s} {ms(ns):8.3f}")
    for owner in owners:
        if not where[owner]:
            continue
        print(f"\n{owner}: where the program counter was (ms a frame):")
        for kind, ns in where[owner].most_common():
            print(f"  {kind:28s} {ms(ns):8.3f}")
        print(f"{owner}: the functions with the most time of their own (ms a frame):")
        for (kind, name), ns in self_time[owner].most_common(args.top):
            print(f"  {ms(ns):8.3f}  {name}  ({kind})")
    print("\nEach step: the owner, the nearest function of the binary on the stack, and where the")
    print("program counter was (that function itself, or a library it called); ms a frame:")
    for s in range(len(STEPS)):
        print(f"  {STEPS[s]}")
        for (owner, nearest, pc), ns in step_detail[s].most_common(args.detail):
            if ms(ns) >= 0.002:
                print(f"    {ms(ns):8.3f}  {owner:5s} {nearest} -> {pc}")
    print("\nBlocked, by the stack (ms a frame):")
    for stack, ns in blocked_in.most_common(8):
        print(f"  {ms(ns):8.3f}  {stack}")


if __name__ == "__main__":
    main()
