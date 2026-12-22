#!/usr/bin/env python3
"""One logical CPU per physical core, in order: the topology the kernel
reports (`/sys/devices/system/cpu/cpu*/topology/thread_siblings_list`) in,
checked against `siblings.c`'s timing of CPU 0 paired with every other CPU;
the list (one CPU number per line, `cores.txt`) and a verdict line out.

Rule: a CPU whose pairing with CPU 0 slows the pair by more than `SHARED`
shares CPU 0's core. When the reported siblings of CPU 0 are exactly the
measured ones, the reported topology is trusted for every core and the
first CPU of each sibling group is kept. When they differ and the timing
finds exactly one sibling at offset d, every CPU c is assumed to pair with
c + d (d = 1: adjacent pairs; d = half the CPUs: the two halves), and the
lower of each pair is kept. When the timing finds no sibling, every CPU is
taken as its own core and the verdict says the pairs could not be seen.
Last, the loop on the first k CPUs at once (siblings.c's second table): the
list is cut to the largest k whose slowdown stays under `SHARED`, so a
virtual machine whose CPUs are threads of fewer host cores is measured on
as many as it really has.

Usage: python3 -I cores.py <siblings.tsv> <out cores.txt>
"""
import glob
import os
import re
import sys

SHARED = 1.5


def reported():
    groups = {}
    for path in glob.glob("/sys/devices/system/cpu/cpu[0-9]*/topology/thread_siblings_list"):
        cpu = int(re.search(r"cpu(\d+)/topology", path).group(1))
        with open(path) as handle:
            text = handle.read().strip()
        members = set()
        for part in text.split(","):
            low, _, high = part.partition("-")
            members.update(range(int(low), int(high or low) + 1))
        groups[cpu] = members
    return groups


def measured(path):
    """The pair table (CPU: slowdown) and the all-at-once table (threads: slowdown)."""
    slowdown, scale = {}, {}
    with open(path) as handle:
        for line in handle:
            fields = line.split()
            if len(fields) == 4 and fields[0].isdigit():
                slowdown[int(fields[0])] = float(fields[3])
            elif len(fields) == 3 and fields[0].isdigit():
                scale[int(fields[0])] = float(fields[2])
    return slowdown, scale


def main(siblings_path, out_path):
    allowed = sorted(os.sched_getaffinity(0))
    groups = reported()
    slowdown, scale = measured(siblings_path)
    found = {cpu for cpu, ratio in slowdown.items() if ratio > SHARED}
    listed = groups.get(0, {0}) - {0}
    if listed == found:
        keep = sorted({min(groups.get(cpu, {cpu}) & set(allowed)) for cpu in allowed})
        verdict = f"topology confirmed: CPU 0's reported siblings {sorted(listed)} are the measured ones"
    elif len(found) == 1:
        offset = next(iter(found))
        keep = [cpu for cpu in allowed if (cpu // offset) % 2 == 0] if offset > 1 else [c for c in allowed if c % 2 == 0]
        verdict = f"topology reported {sorted(listed)} for CPU 0, measured {sorted(found)}: pairs at offset {offset} assumed"
    else:
        keep = allowed
        verdict = f"no sibling of CPU 0 measured (reported {sorted(listed)}, measured {sorted(found)}): every CPU taken as a core"
    full = [k for k, ratio in sorted(scale.items()) if ratio < SHARED]
    if scale and full and full[-1] < len(keep):
        keep = keep[:full[-1]]
        verdict += f"; cut to {full[-1]}: more threads at once slow each down by {max(scale.values()):.2f}"
    with open(out_path, "w") as handle:
        handle.write("\n".join(str(cpu) for cpu in keep) + "\n")
    print(f"cores {len(keep)} of {len(allowed)} CPUs; {verdict}")
    print("pair slowdowns over 1.2: " + ", ".join(f"{cpu}:{ratio:.2f}" for cpu, ratio in sorted(slowdown.items()) if ratio > 1.2))
    print("all at once: " + ", ".join(f"{k}:{ratio:.2f}" for k, ratio in sorted(scale.items())))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
