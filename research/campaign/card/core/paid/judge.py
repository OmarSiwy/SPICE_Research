#!/usr/bin/env python3
"""Reads a log of run.py and holds it against README.md's line and prediction: judge.py <log>. What did not run is not decided."""
import re
import statistics
import sys

DESK = {"layout_rw": 136.0, "layout_100k": 7.9}   # four cores of the desk's Ryzen 9 3950X, seconds
MORNING = {"digital_pll_use": 395, "caravel_clocking_use": 460, "logic_10k": 134, "sram_10k": 143}   # ms, H100, 24 December, 957ad5bb
text = open(sys.argv[1]).read()
runs = []
for line in re.findall(r"^@ (.*)$", text, re.M):
    m = re.match(r"(\S+) workers=(\d+) ?(.*?) run_ns ([\d ]+?) status (\w+) steps accepted (\d+) rejected (\d+).*rounds (\d+).* rows (\w+)", line)
    if m:
        ns = [int(x) / 1e9 for x in m[4].split()]
        runs.append(dict(deck=m[1], workers=int(m[2]), pins=m[3], first=ns[0], next=statistics.median(ns[1:]) if ns[1:] else None, status=m[5], steps=(int(m[6]), int(m[7])), rounds=int(m[8]), rows=m[9]))
    else:
        print("NOT READ:", line[:150])
for r in runs:
    after = f"{r['next']:.3f}" if r["next"] else "-"
    print(f"{r['deck']:>21} {r['workers']:>2} workers {r['pins'] or 'on the CPU':<26} first {r['first']:8.3f} s, next {after:>8}; {r['steps'][0]}+{r['steps'][1]} steps, {r['rounds']} rounds, {r['status']}, rows {r['rows']}")
want = dict(re.findall(r"^(\S+) (\w{16})$", open(__file__.replace("judge.py", "rows.txt")).read(), re.M))
answers = [(r["deck"], r["rows"] == want[r["deck"] + "@" + re.search(r"window=(\d+)", r["pins"])[1]]) for r in runs if "cuda" in r["pins"] and r["deck"] + "@" + re.search(r"window=(\d+)", r["pins"])[1] in want]
word = re.findall(r"^ *[\d.]+ ns +(\w{8}), (\d+) bits off", text, re.M)
print("== answers"); print("the rows of the desk's RTX 3070:", ", ".join(f"{d} {'the same' if same else 'OTHER'}" for d, same in answers) or "not run"); print("the word read back:", word or "not run")
print("== where the time goes: one run of a process, with the probe")
for chunk in re.split(r"^@ ", text, flags=re.M)[1:]:
    regions = {k: (int(n), int(ns) / 1e9) for k, n, ns in re.findall(r"^region (\w+) (\d+) \d+ (\d+)", chunk, re.M)}
    if "cuda" in chunk.split("\n")[0] and regions.get("launch_sync"):
        whole = int(re.search(r"run_ns (\d+)", chunk)[1]) / 1e9
        card, (made, host) = regions["launch_sync"][1], regions["factor"]
        print(f"{chunk.split()[0]}: {whole:.2f} s, {card:.2f} waiting for the card, {host:.2f} the host making {made} inverses, {whole - card - host:.2f} the host's rest")
print("== the line")
for deck, desk in DESK.items():
    mine = [r["next"] or r["first"] for r in runs if r["deck"] == deck and "cuda" in r["pins"] and "window=12" in r["pins"]]
    host = [(r["first"], r["workers"]) for r in runs if r["deck"] == deck and not r["pins"]]
    if mine:
        print(f"{deck}: the card {min(mine):.2f} s, the desk's four cores {desk}: {desk / min(mine):.2f} times faster" + (f"; its own host's best {min(host)[0]:.2f} s on {min(host)[1]} cores: {min(host)[0] / min(mine):.2f} times" if host else ""))
for deck, was in MORNING.items():
    now = [r["next"] * 1e3 for r in runs if r["deck"] == deck and r["next"]]
    if now:
        print(f"control {deck}: {now[0]:.0f} ms, {now[0] / was:.2f} of the morning's {was}")
