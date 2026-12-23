#!/usr/bin/env python3
"""The line of the test on who wrote the cells (README.md).

    python3 reads.py <partition-reads> <decks> [cpus=<a,b,...>] [away=<n>] [turns=15] <case>...

`cpus`: a processor a worker; without it one of each of the first two real cores. Prints tables; exit 1 where the three modes lie more
than 5% apart on a layout, 2 where a job is void.
"""
import collections
import os
import statistics
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, "..", "replay"))
import cores  # noqa: E402

LAYOUTS = ("digital_pll", "caravel_clocking")
MODES = ("still", "same", "other", "all_same", "all_other", "copies")
median = statistics.median


def table(case, text):
    team = collections.defaultdict(dict)
    chunks, lost = [], 0
    for line in text.splitlines():
        word, *rest = line.split()
        if word == "sizes":
            print(f"\n`{case}`: {' '.join(rest)}\n")
            continue
        f = dict(item.split("=") for item in rest[1:])
        if word == "mode":
            team[(rest[0], int(f["workers"]))][int(f["turn"])] = tuple(int(f[k]) / 1000 for k in ("ns", "longest", "mean"))
            lost += int(f["lost"])
        else:
            chunks.append((int(f["rows"]), int(f["work"]), int(f["ns"])))
    workers = max(w for _, w in team)
    base = team[("same", 1)]
    print("| Cells, results | one worker, us | team, us | one over team | longest share | shares' mean | spread of the turns |\n|---|---|---|---|---|---|---|")
    middle, spread = {}, {}
    for mode in MODES:
        rows = team[(mode, workers)]
        whole = [r[0] for r in rows.values()]
        middle[mode] = median(whole)
        spread[mode] = max(whole) / min(whole) - 1
        alone = f"{median(r[0] for r in team[(mode, 1)].values()):.1f}" if (mode, 1) in team else ""
        gain = median(base[t][0] / rows[t][0] for t in rows)
        print(f"| {mode} | {alone} | {middle[mode]:.1f} | {gain:.2f} | {median(r[1] for r in rows.values()):.1f} | {median(r[2] for r in rows.values()):.1f} | {spread[mode]:.0%} |")
    three = [middle[m] for m in ("still", "same", "other")]
    pair = lambda a, b: median(team[(a, workers)][t][0] / team[(b, workers)][t][0] for t in team[(a, workers)])
    apart = max(three) / min(three)
    print(f"\nlargest over smallest of still, same, other: {apart:.3f}; other over same, turn by turn: {pair('other', 'same'):.3f}; all_other over all_same: {pair('all_other', 'all_same'):.3f}; rounds lost: {lost}")
    print("\n| Chunks, one worker | how many | work | us | ns a unit | dearest chunk: ns a unit |\n|---|---|---|---|---|---|")
    for rows, name in ((0, "matrix"), (1, "rows")):
        own = [c for c in chunks if c[0] == rows]
        if own:
            work, ns = sum(c[1] for c in own), sum(c[2] for c in own)
            print(f"| {name} | {len(own)} | {work} | {ns / 1000:.1f} | {ns / work:.3f} | {max(c[2] / c[1] for c in own):.3f} |")
    return apart, spread["same"]


def main():
    program, decks, rest = sys.argv[1], sys.argv[2], sys.argv[3:]
    settings = [word for word in rest if "=" in word]
    if not any(word.startswith("cpus=") for word in settings):
        settings.append("cpus=" + ",".join(str(cpu) for cpu in cores.real_cores()[0][:2]))
    print(next(line.split(":", 1)[1].strip() for line in open("/proc/cpuinfo") if line.startswith("model name")), *settings, f"load {os.getloadavg()[0]:.2f}", flush=True)
    status = 0
    for case in [word for word in rest if "=" not in word]:
        text = subprocess.run([program, os.path.join(decks, case + ".txt"), *settings], check=True, capture_output=True, text=True).stdout
        apart, spread = table(case, text)
        if spread > 0.2:
            print("VOID: same spreads by more than 20%")
            status = 2
        elif case in LAYOUTS:
            print("the line: " + ("HOLDS, within 5%" if apart <= 1.05 else "FAILS, more than 5% apart"))
            status = max(status, int(apart > 1.05))
        sys.stdout.flush()
    return status


if __name__ == "__main__":
    sys.exit(main())
