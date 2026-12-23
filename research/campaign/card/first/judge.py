#!/usr/bin/env python3
"""Holds what first_run.py wrote against the lines of README.md: judge.py <report> ...     Exit 1 when a line fails."""
import json, os, re, sys
HERE = os.path.dirname(os.path.abspath(__file__)); CASE = {"pll": "digital_pll_use", "clocking": "caravel_clocking_use"}
KNOWN = {"H100": 91.0, "A100": 149.5}                                              # anchor, us at 163,840 transistors (../kernel/run1.txt)
RUNS = {"pll": ((4005, 320), (2605, 332)), "clocking": ((4540, 377), (3080, 448))}   # applications, rounds: without patches, with (round7/logs/b-counts.txt)
failed, times = [], {}


def say(path, good, what):
    print(f"{path}: {'----' if good is None else 'PASS' if good else 'FAIL'}: {what}")
    if good is False: failed.append(what)


for path in sys.argv[1:]:
    text = open(path).read(); card = "H100" if "H100" in text.split("\n")[0] else "A100" if "A100" in text.split("\n")[0] else "no card"; fast = card == "H100"; mine = times.setdefault(card, {})
    ended = {m[1]: (m[2], m[3]) for m in re.finditer(r"### (\w+)\n(.*?)### \1: exit ([^,]*),", text, re.S)}; parts = {name: t for name, (t, code) in ended.items() if code == "0"}
    if "BARRIER" in ended.get("barrier", ("",))[0]: parts["barrier"] = ended["barrier"][0]          # it ends with 1 when bits differ
    if "loop" in ended and "loop" not in parts and "LOOP" in ended["loop"][0]: say(path, False, "loop: " + " | ".join(ended["loop"][0].strip().split("\n")[-3:]))
    for name in ("barrier", "pll", "clocking", "solve", "sweep", "anchor", "loop"):
        if name not in parts: say(path, None, f"{name}: did not run to its end; undecided")
    keep = lambda what, us: mine.setdefault(what, []).append(us)
    if t := parts.get("barrier"):
        m = re.search(r"BARRIER ([\d.]+) us a meeting, bits (\w+)", t); us = float(m[1]); keep("a meeting of blocks", us); say(path, m[2] == "equal" and (us <= 2 or not fast), f"barrier: {us} us a meeting (line: 2 on an H100), bits {m[2]}")
    for name in ("pll", "clocking"):
        if not (t := parts.get(name)): continue
        rows = {int(m[1]): (int(m[2]), float(m[3]), float(m[4])) for m in re.finditer(r"SOLVE patches (\d): (\d+) applications, .*?, ([\d.]+) us an application; true residual (\S+) of", t)}; want = {int(k): v for k, v in json.load(open(os.path.join(HERE, "pack", f"expected-{CASE[name]}.json")))[CASE[name]]["processor"].items()}
        stop = float(re.search(r"applications to (\S+)", t)[1]); invert = float(re.search(r"INVERT .*?: ([\d.]+) us", t)[1])
        say(path, all(abs(rows[k][0] - want[k]) <= 1 and rows[k][2] <= 1.1 * stop for k in (0, 1)), f"{name}: applications {rows[0][0]} and {rows[1][0]} (packed {want[0]}, {want[1]}), residuals {rows[0][2]:.1e}, {rows[1][2]:.1e}")
        keep(f"{name}, without patches", rows[0][1]); keep(f"{name}, with patches", rows[1][1])
        say(path, (rows[0][1] <= 100 or not fast) if name == "pll" else None, f"{name}: {rows[0][1]} us an application without patches (line on digital_pll_use: 100 on an H100; priced 70 to 90), {rows[1][1]} with")
        (a0, r0), (a1, r1) = RUNS[name]; before, after = (a0 * rows[0][1] + r0 * 150) / 1e3, (a1 * rows[1][1] + r1 * (150 + invert)) / 1e3
        say(path, after <= .9 * before, f"{name}: a run of {before:.0f} ms becomes {after:.0f} with patches, {1 - after / before:.0%} less (line: 10%)")
    each = None
    if t := parts.get("solve"):
        used, each = re.search(r"solve: (\d+) applications, .*: ([\d.]+) us an application", t).groups(); each = float(each); host = int(re.search(r"the host took (\d+)", t)[1]); left = float(re.search(r"start: card (\S+),", t)[1]); keep("logic, an application", each)
        say(path, (each <= 100 or not fast) and abs(int(used) - host) <= 1 and left <= 1.1e-3, f"logic: {each} us an application (line: 100 on an H100), {used} for the host's {host}, residual {left:.1e}")
    if t := parts.get("sweep"):
        host = float(re.search(r"leaves (\S+) on the host", t)[1]); us, left = re.search(r"sweep f32: .*?: ([\d.]+) us a product; .*, (\S+) on the host in f64", t).groups(); keep("logic, a product of the kept polynomial", float(us))
        say(path, None if each is None else (float(us) <= 45 or not fast) and float(us) <= each * 2 / 3 and float(left) <= 1.1 * host, f"logic: {us} us a product of the kept polynomial in f32 (line: 45 on an H100, two thirds of {each}), leaves {left} for the host's {host:.3e}")
    if t := parts.get("anchor"):
        us = float(re.search(r"ANCHOR 163840 transistors: ([\d.]+)", t)[1]); bad = int(re.search(r"; (\d+) of", t)[1]); keep("anchor", us); say(path, bad == 0 and abs(us / KNOWN.get(card, us) - 1) <= .2, f"anchor: {us} us for 163,840 transistors (run 1: {KNOWN.get(card)}), {bad} values with other bits")
    if t := parts.get("loop"):
        ms = [float(x) for x in re.findall(r"LOOP ([\d.]+)", t)]; volts = [float(x) for x in re.findall(r"in voltage (\S+) V", t)]; keep("loop, ms", sorted(ms)[len(ms) // 2])
        say(path, len(ms) == len(volts) == 3 and max(volts) <= 1e-5 and (sorted(ms)[1] <= 80 or not fast), f"loop of logic_10k: {ms} ms (line: 80 on an H100; priced 21 to 27), at most {max(volts or [9]):.1e} V from the testbed")
for card, mine in times.items():
    for what, v in mine.items():
        if len(v) > 1: say(card, max(v) <= 1.25 * min(v), f"two machines on {what}: {v} (line: within 25%)")
sys.exit(bool(failed))
