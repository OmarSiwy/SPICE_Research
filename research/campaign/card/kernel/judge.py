#!/usr/bin/env python3
"""Reads what cards.sh run printed and holds it against the lines committed in solve.cu and loop.cu: judge.py <file> ..."""
import re, sys
for path in sys.argv[1:]:
    t = open(path).read(); h100 = "H100" in t.split("\n")[0]; say = lambda good, what: print(f"{path}: {'PASS' if good else 'FAIL'}: {what}")
    each = [float(x) for x in re.findall(r": ([\d.]+) us an application", t.split("width 32")[1])] if "width 32" in t else []
    host = re.findall(r"the host took (\d+) applications", t); card = re.findall(r"solve: (\d+) applications", t); left = [float(x) for x in re.findall(r"start: card (\S+),", t)]
    say(bool(each) and (each[0] <= 100 or not h100), f"an application at width 32: {each[:1]} us (line: 100 on an H100)")
    say(len(host) == len(card) == 3 and all(abs(int(a) - int(b)) <= 1 for a, b in zip(host, card)) and all(x <= 1.1e-3 for x in left), f"applications host {host} card {card}, residuals {left} (line: 1 apart, 1.1e-3)")
    part = t.split("sweep, width 32")[1].split("\n==")[0] if "sweep, width 32" in t else ""     # ../../paths/kernel/sweep.cu, its line
    host_left = re.search(r"leaves (\S+) on the host", part); f32 = re.search(r"sweep f32: .*?: ([\d.]+) us a product; .*, (\S+) on the host in f64", part)
    if host_left and f32 and each:
        us, left_card = float(f32[1]), float(f32[2])
        say((us <= 45 or not h100) and us <= each[0] * 2 / 3 and left_card <= 1.1 * float(host_left[1]), f"the polynomial's sweep in f32 at width 32: {us} us a product beside {each[0]} an application (line: two thirds of it, 45 on an H100), leaves {left_card:.2e} for the host's {host_left[1]} (line: 1.1 times)")
    else: say(False, "no sweep of the polynomial ran")
    loops = re.split(r"== loop, ", t)[1:]; ms = {}
    for part in loops:
        w = int(re.match(r"width (\d+)", part)[1]); m = re.search(r"LOOP ([\d.]+).*ALL ([\d.]+)", part); v = re.search(r"in voltage (\S+) V", part)
        ms.setdefault(w, []).append((float(m[1]), float(m[2]), float(v[1]) if v else 1e9) if m else (1e9, 1e9, 1e9))
    for w, r in sorted(ms.items()):
        mid = sorted(r)[len(r) // 2]; say((mid[0] <= 80 or not h100) and max(x[2] for x in r) <= 1e-5, f"width {w}: loop {[x[0] for x in r]} ms (line: 80 on an H100), whole process {[x[1] for x in r]} ms, at most {max(x[2] for x in r):.1e} V from the testbed (line: 1e-5, every step there)")
    if not ms: say(False, "no loop ran")
