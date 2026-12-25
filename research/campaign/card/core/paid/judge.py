#!/usr/bin/env python3
"""Reads a log of run.py and prints README.md's line for it: judge.py <log>. What did not run is not decided."""
import re, statistics, sys

text = open(sys.argv[1]).read()
LAYOUTS, LOGIC = ("digital_pll_use", "caravel_clocking_use"), ("logic_10k", "sram_10k")
runs = re.split(r"^@ ", text, flags=re.M)[1:]
card, cpu, spread, checks, kernels, tune = {}, {}, {}, {}, {}, {}
for run in runs:
    head, _, body = run.partition("\n")
    words = head.split()
    if words[0] == "cpu":
        ns = [int(x) / 1e6 for x in head.split("run_ns")[1].split()]
        cpu[words[1], words[2]] = statistics.median(ns[1:]); spread[words[1], words[2]] = (min(ns[1:]), max(ns[1:]))
        continue
    deck, lanes, how = words[0], int(words[1][6:]), words[2:]
    ms = [float(a) + float(b) for a, b in re.findall(r"ms: op ([\d.]+), transient ([\d.]+)", body)]
    if "kernels=1" in how:
        kernels[deck, lanes] = {k: (int(n), float(us)) for k, n, us in re.findall(r"^\s+(\w+)\s+(\d+) launches\s+[\d.]+ ms\s+([\d.]+) us", body, re.M)}
        kernels[deck, lanes]["evaluations"] = int(re.search(r"(\d+) evaluations", body)[1]) if "evaluations" in body else 0
    elif "check=1" in how and len(ms) > 1:
        far = re.search(r"farthest ([\d.e+-]+) V", body)
        card[deck, lanes] = (statistics.median(ms[1:]), min(ms[1:]), max(ms[1:]), ms[0])
        checks[deck, lanes] = ("every step" in body, float(far[1]) if far else float("inf"), "bytes of the first run: false" not in body and "bytes of the first run: true" in body)
    elif len(ms) > 1:
        tune.setdefault((deck, how[-1]), []).extend(ms[1:])

print("== the line of README.md")
good = []
for deck in LAYOUTS + LOGIC:
    for (d, lanes), (steps, far, same) in checks.items():
        if d != deck: continue
        ok = steps and same and (far <= 1e-5 or deck == "sram_10k"); good.append(ok)
        ms, least, most, first = card[d, lanes]
        print(f"{deck} W {lanes}: {ms:.1f} ms ({least:.1f} to {most:.1f}), first of the process {first:.1f}; {'every step' if steps else 'OTHER STEPS'}, {far:.1e} V, {'same bytes' if same else 'OTHER BYTES'}{'' if ok else ': FAILS'}")
print("answers:", "not run" if not good else "HOLD" if all(good) else "FAIL: the times say nothing for the core")
verdicts = []
for deck in LAYOUTS + LOGIC:
    ours, theirs = [(v[0], w) for (d, w), v in card.items() if d == deck], [(v, w) for (d, w), v in cpu.items() if d == deck]
    if not ours or not theirs: print(f"{deck}: not decided"); verdicts.append(None); continue
    (a, w), (b, n) = min(ours), min(theirs)
    limit = 0.40 if deck in LAYOUTS else 1.0
    verdicts.append("in" if a / b <= limit else "out" if deck in LAYOUTS and a / b > 0.67 else "between")
    print(f"{deck}: the card {a:.1f} ms (W {w}), the CPU {b:.1f} ({n}): {a / b:.3f}, line {limit}: {verdicts[-1]}")
    least, most = spread[deck, n]
    print(f"{'':{len(deck)}}  by the CPU's least time {least:.1f} ms: {a / least:.3f}{'' if most <= 1.15 * least else f'. UNSTEADY HOST, up to {most:.1f}: read this one, or run again'}")
    four = cpu.get((deck, "workers=4"))
    if four: print(f"{'':{len(deck)}}  the CPU on four cores {four:.1f} ms: {a / four:.3f}")
two = verdicts[:2]
if good and all(good) and None not in two:
    print("VERDICT:", "it goes in" if two == ["in", "in"] else "it does not" if "out" in two else "between: the owner decides")
print("== what only this run can say")
for line in re.findall(r"^n +\d+: a launch queued.*$", text, re.M): print(line)
at = {w: k for (d, w), k in kernels.items() if d == "digital_pll_use"}
if {6, 12, 16} <= set(at):
    fixed = grows = 0
    for name, (launches, _) in ((k, v) for k, v in at[12].items() if k != "evaluations"):
        ys = [at[w][name][1] for w in (6, 12, 16)]; slope = sum((w - 34 / 3) * y for w, y in zip((6, 12, 16), ys)) / sum((w - 34 / 3) ** 2 for w in (6, 12, 16))
        base = statistics.mean(ys) - slope * 34 / 3
        fixed += base * launches / 1e3; grows += slope * 12 * launches / 1e3
        print(f"{name:>24} {ys[0]:7.1f} {ys[1]:7.1f} {ys[2]:7.1f} us at W 6, 12, 16; {launches} launches at 12")
    print(f"does not grow with the width: {fixed:.0f} ms (each launch's own wait inside), grows: {grows:.0f} ms")
    name = next(k for k in at[12] if k.endswith("_window")); n = at[12]["evaluations"] * 4343
    print(f"the transistor: {at[12][name][0] * at[12][name][1] * 1e3 / n:.2f} ns each at W 12")
for deck in LAYOUTS:
    if (deck, "ahead=1") in tune: print(f"{deck}: launching ahead takes {statistics.median(tune[deck, 'ahead=1']) / statistics.median(tune[deck, 'ahead=0']):.3f} of looking each time")
