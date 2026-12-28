#!/usr/bin/env python3
"""Where the instructions of a run go, by function, in the groups an idea of this path would cut. perf's sampling by instructions, one thread.

    python3 shares.py [circuit ...]
"""
import collections
import os
import re
import subprocess
import sys
import tempfile
import time

import front

GROUPS = [("evaluate", r"Kernel\(|replay\.Pass\.evaluate|made\.Elements|\.limit|evaluateChunk|linearize"),
          ("look", r"replay\.(Pass\.look|Task|Pass)|carryRow|taken\."), ("factor", r"factor|eliminate|refactor"), ("solve", r"sweep|solve|held|krylov|precondition|apply"),
          ("assemble", r"pull\.|gather|assemble|stamp|closed"), ("step", r"policy|bounds|past\.|step_charges|companion|elements|commit|predict|published")]


def loop_shares(name):
    """The loop's instructions by group, in shares of the loop: the whole run's less those of the run cut off after its first steps, group by group."""
    counts, whole, _ = shares(name)
    for part in (1e-9, 1e-6, 1e-4):
        try:
            _, start, _ = shares(name, part)
            break
        except AttributeError:                              # no steps are told: the run is too short for its start
            continue
    left = {g: max(0., whole[g] * whole["all"] - start[g] * start["all"]) for g in [g for g, _ in GROUPS] + ["other"]}
    return counts, {g: v / sum(left.values()) for g, v in left.items()}


def shares(name, part=1.):
    """`recorded`, asked again where the kernel gave no samples: its buffers are shared with whoever else records."""
    for _ in range(5):
        found = recorded(name, part)
        if found:
            return found
        time.sleep(2)
    raise RuntimeError(f"no samples of {name}")


def recorded(name, part):
    core = front.deck_of(name)
    if part != 1:
        step, end, _ = front.longest_of(core)
        core = re.sub(r"^tran .*$", f"tran {step!r} {end * part!r} {end * part!r}", core, count=1, flags=re.M)
    with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
        path = work + "/deck"
        with open(path, "w") as file:
            file.write(core)
        subprocess.run([front.PERF, "record", "-q", "-e", "instructions:u", "-c", "200003", "-o", work + "/p", front.DRIVER, path, work + "/a", "workers=1", "repeats=1"], capture_output=True)
        text = subprocess.run([front.PERF, "report", "-i", work + "/p", "--stdio", "--no-children", "-g", "none", "--percent-limit", "0"], capture_output=True, text=True).stdout
        samples = re.search(r"^# Event count \(approx\.\): (\d+)", text, re.M)
        if not samples:
            return None
        counts = [int(v) for v in re.search(r"^steps accepted (\d+) rejected (\d+) iterations (\d+)", open(work + "/a").read(1 << 16), re.M).groups()]
    found, other = collections.Counter(), []
    for line in text.splitlines():
        read = re.match(r"\s+([\d.]+)%.*\[\.\] (.*)", line)
        if read:
            group = next((g for g, pattern in GROUPS if re.search(pattern, read[2])), "other")
            found[group] += float(read[1])
            if group == "other" and float(read[1]) > 1.5:
                other.append(f"{read[2].strip()[:58]} {read[1]}")
    found["all"] = int(samples[1])
    return counts, found, other


if __name__ == "__main__":
    words = [g for g, _ in GROUPS] + ["other"]
    print(f"{'circuit':18}{'steps':>7}{'it/step':>8}" + "".join(f"{w:>10}" for w in words))
    for name in sys.argv[1:] or "clocktree logic_1k logic_10k logic_10k_awake tran_chain_1k logic_1k_rc mesh_600 tran_post_2k sram_1k opamp_two_stage ring_1k digital_pll drawn_10k asap7_500".split():
        (steps, refused, iterations), found, other = shares(name)
        print(f"{name:18}{steps:7}{iterations / (steps + refused):8.2f}" + "".join(f"{found[w]:9.0f}%" for w in words) + ("   other: " + "; ".join(other) if other else ""), flush=True)
