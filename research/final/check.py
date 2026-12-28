"""check.py   holds docs/paper/results.md and numbers.tsv against final.jsonl, by code of its own: nothing of final.py or results.py is used, so that a fault in them shows. Exit 1 names what differs.

It reads the lines of the engine measured, takes a row's runs in the order of their start, counts a turn where others took under a tenth of a core (0.3 over 30 s), and works out the medians, ngspice's fastest right setting, every ratio in both tables,
the medians over all circuits with those lost and under 3, the turns, and the numbers of the text that come from the record. `FINAL_JSONL` names another record than $FINAL_OUT's; the one in the repository is final.jsonl.xz."""
import collections
import json
import lzma
import os
import re
import statistics
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
RECORD = os.environ.get("FINAL_JSONL", HERE + "/final.jsonl.xz")
CORES = {"n1": 1, "n1b": 1, "s1": 1, "n4": 4, "n4b": 4, "s4": 4, "n8": 8}
COLUMN = {"t1": 1, "t4": 4, "typed": 8}
lines = [json.loads(line) for line in (lzma.open if RECORD.endswith("xz") else open)(RECORD, "rt")]
text = open(HERE + "/../../docs/paper/results.md").read()
runs, dead, bad, held = collections.defaultdict(dict), {}, [], 0
for r in lines:
    if "verdict" in r:
        dead[r["row"]] = r["verdict"] != "exit 0"
    elif r["commit"].startswith("7040abab"):
        runs[r["row"]].setdefault(r["run"], []).append(r)


def expect(what, found, wanted):
    global held
    held += 1
    if found != wanted:
        bad.append(f"{what}: the page says {found}, the record {wanted}")


def counts(r):
    return bool(r["seconds"]) and "over" not in r and r["others"] <= (0.3 if r["seconds"] > 30 else 0.1)


def of(run):
    """Way to its median, to its counting seconds, and the settings of ngspice that are wrong."""
    times = collections.defaultdict(list)
    for r in run:
        if counts(r):
            times[r["way"]].append(r["seconds"])
    return {w: statistics.median(t) for w, t in times.items()}, times, {r["way"] for r in run if r.get("wrong")}


def ratio(run, way):
    """The gain of `way`, or None where none may be told: too few turns, or a setting that ran faster and has none that counts."""
    middle, _, wrong = of(run)
    right = {w: t for w, t in middle.items() if w in CORES and CORES[w] <= COLUMN[way] and w not in wrong}
    if way not in middle or not right or (way != "t1" and max(CORES[w] for w in right) < 4):
        return None
    least = min(right.values())
    if any(r["way"] in CORES and CORES[r["way"]] <= COLUMN[way] and r["way"] not in right and r["way"] not in wrong and r["seconds"] and "over" not in r and r["seconds"] < least for r in run):
        return None
    return least / middle[way]


def off(run, way):
    """An answer's rms error and its swing's, of the first line that was judged; None where nobody judged."""
    judge = next((r["judged"] for r in run if r["way"] == way and r.get("judged")), None)
    return judge and (judge["error"][1], judge["swing"] or 0)


def lost(run):
    """Ours is over 0.5% and twice as far as ngspice as it comes, or its swing is off by a tenth where ngspice's is not."""
    mine, theirs = off(run, "t1"), off(run, "n1") or off(run, "s1")
    return bool(mine and theirs) and (mine[0] > 5e-3 and mine[0] > 2 * theirs[0] or mine[1] > 0.1 >= theirs[1])


# The headline table: each pass, each of its three ratios, and the verdict.
table = {(m[1], int(m[2])): m[0] for m in re.finditer(r"(?m)^\| `(\w+)` \| [^|]* \| (\d) of \d \| .*$", text)}
headline = [row for row in runs if not row.startswith("all ")]
expect("lines of the headline table", len(table), sum(len(runs[row]) for row in headline))
for row in headline:
    for k, run in enumerate((run for _, run in sorted(runs[row].items())), 1):
        cells, (middle, times, _) = table[row, k].split(" | "), of(run)
        for way, cell in zip(COLUMN, cells[3:6]):
            gain = ratio(run, way)
            expect(f"{row}, pass {k}, {way}", (re.search(r"\*\*([\d.]+)\*\*", cell) or [None, None])[1], None if gain is None else f"{gain:.1f}")
            expect(f"{row}, pass {k}, {way}, ours", round(float(cell.split(" (")[0]) / middle[way], 2), 1.0)
            low, high = (float(v) for v in re.search(r"\(([\d.]+) to ([\d.]+)\)", cell).groups())
            expect(f"{row}, pass {k}, {way}, spread", (abs(low / min(times[way]) - 1) < 6e-3, abs(high / max(times[way]) - 1) < 6e-3), (True, True))
        expect(f"{row}, pass {k}, turns", cells[6], f"{sum(map(len, times.values()))}, {sum(bool(r['seconds']) and 'over' not in r and not counts(r) for r in run)}")
        far = [w for w, c in (("t1", "c1"), ("t4", "c4")) if {w, c} <= middle.keys() and abs(middle[c] / middle[w] - 1) > 0.01]
        expect(f"{row}, pass {k}, copies", re.findall(r"copy of (t\d)", cells[7]), far)
# All circuits.
circuits, void = {}, {}
for row, by in runs.items():
    if row.startswith("all "):
        run = by[max(by)]
        (void if dead[run[0]["piece"]] else circuits)[row[4:]] = run
gains = {way: {n: 0 if lost(run) else ratio(run, way) for n, run in circuits.items()} for way in COLUMN}
gains = {way: {n: g for n, g in by.items() if g is not None} for way, by in gains.items()}
for label, worth in (("**Median, times faster than ngspice**", lambda g: f"**{statistics.median(g):.2f}**"), ("Circuits in it", lambda g: str(len(g))), ("Under 3 times, the lost ones among them", lambda g: str(sum(v < 3 for v in g))),
                     ("Under 1, all of them lost for a wrong answer", lambda g: str(sum(v < 1 for v in g))), ("Over 10 times", lambda g: str(sum(v > 10 for v in g)))):
    line = next(line for line in text.split("\n") if line.startswith(f"| {label} |"))
    expect(label, [c.strip() for c in line.split("|")[2:5]], [worth(list(by.values())) for by in gains.values()])
expect("the lost ones", sorted(re.findall(r"`([\w.]+)`", re.search(r"\*\*Lost: (.*?)\*\*", text)[1])), sorted(n for n, g in gains["t1"].items() if g == 0))
expect("circuits measured", int(re.search(r"(\d+) are measured here", text)[1]), len(circuits))
expect("circuits whose piece did not end", len(void), 0)
long = {m[1]: m[0].split(" | ") for m in re.finditer(r"(?m)^\| `(\w+\.\w+)` \| .*$", text)}
expect("circuits in the long table", sorted(long), sorted(circuits))
for name, cells in long.items():
    for way, cell in zip(COLUMN, cells[1:4]):
        gain = gains[way].get(name)
        expect(f"{name}, {way}", (re.search(r"\*\*([\d.]+)\*\*", cell) or [None, None])[1], f"{gain:.2f}" if gain else None)
        expect(f"{name}, {way}, ours in ms", round(float(cell.split(";")[0]) / 1e3 / of(circuits[name])[0][way], 3), 1.0)
# The text.
turns = lambda some: (sum(len(run) for run in some), sum(bool(r["seconds"]) and "over" not in r and not counts(r) for run in some for r in run))
a, b = turns([run for row in headline for run in runs[row].values()]), turns(circuits.values())
expect("the turns", re.search(r"Of ([\d,]+) runs for the headlines ([\d,]+) were thrown out for that, of ([\d,]+) for all circuits ([\d,]+)", text).groups(), tuple(f"{v:,}" for v in (*a, *b)))
night, rw = json.load(open(HERE + "/night/n1.json"))["wall"], of(next(iter(runs["layout_rw"].values())))[0]
expect("layout_rw", re.search(r"On one core that is ([\d.]+) times", text)[1], f"{night / rw['t1']:.1f}")
expect("layout_rw, seconds", re.search(r"Ours takes ([\d.]+) s on one core, ([\d.]+) on four and ([\d.]+) as typed", text).groups(), tuple(f"{rw[w]:.1f}" for w in COLUMN))
line, buck, mos = (circuits[n + ".tran"] for n in ("logic_1k_line", "buck_converter", "logic_10k_mos1"))
expect("logic_1k_line", re.search(r"ours is ([\d.]+)% rms off, over the limit of 0.5%, and ngspice ([\d.]+)%. Its (\d+) times", text).groups(), (f"{100 * off(line, 't1')[0]:.2f}", f"{100 * off(line, 'n1')[0]:.2f}", f"{ratio(line, 't1'):.0f}"))
expect("buck_converter", re.search(r"swing is (\d+)% off in ours and (\d+)% in ngspice.*?([\d.]+)% rms for our ([\d.]+)\.", text).groups(), (f"{100 * off(buck, 't1')[1]:.0f}", f"{100 * off(buck, 's1')[1]:.0f}", f"{100 * off(buck, 's1')[0]:.1f}", f"{100 * off(buck, 't1')[0]:.1f}"))
expect("logic_10k_mos1", re.search(r"core \((\d+) times\). Ours is ([\d.]+)% rms off and its swing (\d+)%, ngspice ([\d.]+)% and (\d+)%", text).groups(),
       (f"{ratio(mos, 't1'):.0f}", f"{100 * off(mos, 't1')[0]:.2f}", f"{100 * off(mos, 't1')[1]:.0f}", f"{100 * off(mos, 'n1')[0]:.2f}", f"{100 * off(mos, 'n1')[1]:.0f}"))
expect("ngspice on one core alone", sorted(re.findall(r"`([\w.]+)`", re.search(r"On ([^\n]*?) ngspice was asked on one core alone here", text)[1].split(" On ")[-1])), sorted(n for n, run in circuits.items() if all(CORES.get(r["way"], 1) == 1 for r in run)))
expect("logic_10k_mos1's place", re.search(r"the ([\w ]+?) gain on one core", text)[1], ("largest", "second largest", "third largest", "fourth largest")[sum(g > gains["t1"]["logic_10k_mos1.tran"] for g in gains["t1"].values())])
expect("none slower that is right", min(g for by in gains.values() for g in by.values() if g) >= 1, "No circuit that we get right is slower" in text)
# numbers.tsv: ours, ngspice's and the gain of every line that comes from here.
head, *rows = (line.rstrip("\n").split("\t") for line in open(HERE + "/../../docs/paper/numbers.tsv") if not line.startswith("#"))
mine = [r for r in (dict(zip(head, row)) for row in rows) if r["page"] == "docs/paper/results.md"]
seen = collections.Counter()
for r in mine:
    if r["circuit"] == "layout_rw":
        expect("numbers.tsv, layout_rw", (r["ours, s"], r["rival, s"], r["gain"]), (f"{rw['t1']:.4g}", f"{night:.4g}", f"{night / rw['t1']:.3g}"))
        continue
    by = sorted(runs[r["circuit"]].items())
    run = by[int(re.search(r"pass (\d)", r["remark"])[1]) - 1 if "pass " in r["remark"] else -1][1]
    way = "typed" if "as typed" in r["remark"] else "t" + r["cores, ours"]
    gain, ours = ratio(run, way), of(run)[0][way]
    last = of(by[-1][1])[0]
    undecided = not r["circuit"].startswith("all ") and any({w, c} <= last.keys() and abs(last[c] / last[w] - 1) > 0.01 for w, c in (("t1", "c1"), ("t4", "c4")))
    expect(f"numbers.tsv, {r['circuit']}, {way}, how it may be quoted", r["alone"], "range" if undecided else "ALONE" if run is by[-1][1] else "first pass")
    seen[way] += not r["circuit"].startswith("all ") or gains[way][r["circuit"][4:]] == gain
    expect(f"numbers.tsv, {r['circuit']}, {way}", (r["ours, s"], r["rival, s"], r["gain"]), (f"{ours:.4g}", f"{gain * ours:.4g}", f"{gain:.3g}"))
    expect(f"numbers.tsv, {r['circuit']}, {way}, spread", r["spread, ours"].split(" s,")[0], "{:.4g} to {:.4g}".format(min(of(run)[1][way]), max(of(run)[1][way])))
expect("lines of numbers.tsv", len(mine), 1 + sum(g > 0 for by in gains.values() for g in by.values()) + sum(ratio(run, w) is not None for row in headline if row != "layout_rw" for run in runs[row].values() for w in COLUMN))
print("\n".join(bad) or f"{held} numbers held against {len(lines)} lines of the record, none differs")
sys.exit(bool(bad))
