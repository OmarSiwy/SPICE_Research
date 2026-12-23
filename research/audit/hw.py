#!/usr/bin/env python3
"""What each function of a vs-driver does to the processor: its share of the cycles, instructions a cycle, and per thousand
instructions its mispredicted branches, L1 and L2 misses of data, and lines from memory and from the third cache or another core.
Usage: spice-env python3 research/audit/hw.py <driver> <case> [workers=1] [repeats=6] [pin=value]...
Sampled by perf, one event a run, user space alone. The events are Zen 2's (perf list); other processors name theirs otherwise."""
import collections
import os
import re
import subprocess
import sys

DECKS = "/home/claude/work/decks"
if len(sys.argv) < 3:
    sys.exit(__doc__)
args = sys.argv[1:]
prog, case = args[:2]
o = {"cpus": os.environ.get("CPUS", "4-7"), "workers": "1", "repeats": "6"}
pins = []
for a in args[2:]:
    k, _, v = a.partition("=")
    if k in o:
        o[k] = v
    else:
        pins.append(a)
events = {"cycles": ("cycles:u", 200003), "instr": ("instructions:u", 400009), "br": ("branch-misses:u", 2003), "l1": ("L1-dcache-load-misses:u", 5003),
          "l2": ("l2_cache_req_stat.ls_rd_blk_c:u", 2003), "mem": ("ls_refills_from_sys.ls_mabresp_lcl_dram:u", 1009), "ccx": ("ls_refills_from_sys.ls_mabresp_lcl_cache:u", 1009)}
count = collections.defaultdict(collections.Counter)
for name, (event, period) in events.items():
    done = subprocess.run(["perf", "record", "-q", "-e", event, "-c", str(period), "-o", "/dev/shm/hw.perf", "taskset", "-c", o["cpus"], prog, f"{DECKS}/{case}.txt", "/dev/shm/hw.out", f"workers={o['workers']}", f"repeats={o['repeats']}", *pins], capture_output=True, text=True)
    if done.returncode:
        sys.exit(done.stderr[-600:] or f"{prog} failed on {case}")
    text = subprocess.run(["perf", "report", "-i", "/dev/shm/hw.perf", "--stdio", "-F", "sample,symbol"], capture_output=True, text=True).stdout
    for line in text.split("\n"):
        m = re.match(r"\s*(\d+)\s+\[[.k]\]\s+(.*)", line)
        if m:
            f = re.sub(r"__(func|struct|anon)_\d+", "", m[2]).strip()
            count[f][name] += int(m[1]) * period
total = sum(c["cycles"] for c in count.values())
print(f"{case}, {o['workers']} worker(s), {o['repeats']} runs: {total / 1e9:.2f} G cycles\n{'share':>6} {'IPC':>5} {'br/k':>6} {'L1/k':>6} {'L2/k':>6} {'DRAM/k':>7} {'L3 or core/k':>12}  function")
for f, c in sorted(count.items(), key=lambda kv: -kv[1]["cycles"])[:26]:
    k = max(c["instr"], 1) / 1000
    print(f"{100 * c['cycles'] / total:6.1f} {c['instr'] / max(c['cycles'], 1):5.2f} {c['br'] / k:6.2f} {c['l1'] / k:6.1f} {c['l2'] / k:6.2f} {c['mem'] / k:7.2f} {c['ccx'] / k:12.2f}  {f[:90]}")
s = collections.Counter()
for c in count.values():
    s.update(c)
k = s["instr"] / 1000
print(f"{'all':>6} {s['instr'] / s['cycles']:5.2f} {s['br'] / k:6.2f} {s['l1'] / k:6.1f} {s['l2'] / k:6.2f} {s['mem'] / k:7.2f} {s['ccx'] / k:12.2f}")
