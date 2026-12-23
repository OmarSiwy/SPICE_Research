#!/usr/bin/env python3
"""How often could a block of eight transistors run the kernel for a bulk tied to its source with Vds in its usual sense?
On ngspice's accepted points. `awake`: only transistors with a terminal that moved by over 0.1 mV in the step count (what
a run that replays evaluates); they are packed eight at a time by card, in the deck's order."""
import os, sys
import numpy as np
data = os.path.join(os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data"), "cases")
print(f"{'case':16s} tied | transistor-steps vds >= 0 (all, awake) | blocks of 8 tied and all forward (all, awake)")
for case in sys.argv[1:]:
    raw = np.fromfile(f"{data}/{case}.ngspice")
    rows, columns = raw[:2].view(np.int64)
    v = raw[2:].reshape(rows, columns + 1)[:, 1:]
    names, devices = [], []
    for line in open(f"{data}/{case}.txt"):
        f = line.split()
        if f[0] == "node": names.append(f[1])
        elif f[0] == "m": devices.append(f[1:6])
    at = {n: i for i, n in enumerate(names)}; at["0"] = len(names)
    v = np.hstack([v[:, :len(names)], np.zeros((rows, 1))])
    cards = sorted({d[0] for d in devices})
    seen = np.zeros(4); blocks = {"all": [0, 0], "awake": [0, 0]}
    tied = np.mean([d[3] == d[4] for d in devices])
    for card in cards:
        t = np.array([[at[n] for n in d[1:]] for d in devices if d[0] == card])
        # A device whose bulk is not its source goes to the general kernel's list, not into these blocks.
        t = t[t[:, 2] == t[:, 3]]
        if not len(t): continue
        sign = -1 if card.startswith("pch") else 1
        forward = sign * (v[:, t[:, 0]] - v[:, t[:, 2]]) >= 0
        moved = np.zeros_like(forward); moved[1:] = np.max(np.abs(v[1:][:, t] - v[:-1][:, t]), axis=2) > 1e-4
        seen += [forward.sum(), forward.size, (forward & moved).sum(), moved.sum()]
        for row_f, row_m in zip(forward, moved):
            for key, live in (("all", row_f), ("awake", row_f[row_m])):
                full = np.concatenate([live, np.ones(-len(live) % 8, bool)]).reshape(-1, 8)
                blocks[key][0] += full.all(1).sum(); blocks[key][1] += len(full)
    print(f"{case:16s} {tied:4.0%} | {seen[0] / seen[1]:6.1%} {seen[2] / max(seen[3], 1):6.1%} | {blocks['all'][0] / blocks['all'][1]:6.1%} {blocks['awake'][0] / max(blocks['awake'][1], 1):6.1%}")
