"""results.py page | rows | again   the published numbers, made from final.jsonl: none of them passes through a hand.

    python3 results.py page     research/final/results.md, to stdout: every number in its text and its tables is worked out here
    python3 results.py rows     the lines of research/final/numbers.tsv, to stdout, in that file's columns
    python3 results.py again    the headline rows whose last run is not decided or not whole, one a line: to be run once more, whatever their number says
`check.py` works the same numbers out by code of its own and holds both files against them.
A row counts by its last run, by its quiet turns alone, as `final.py table` has it; the run before it stands beside it as the first pass. DECIDED: no way of ours failed or gave other bytes, and both copies (`c1`, `c4`) lie within a hundredth of `t1` and `t4`.
A circuit of `all` runs three turns or one, and most take milliseconds, so its copies lie further apart: what they do lie apart is printed, and a gain within that of 1 is called open. A piece of `all` that did not end is void and in no number."""
import json
import os
import re
import statistics
import sys
import time

sys.dont_write_bytecode = True
import final
from final import SETTINGS, count_of, coverage, quiet

HERE = os.path.dirname(os.path.abspath(__file__))
ENGINE = "7040abab"  # a line of final.jsonl by another program is no pass: the trial of 27 December, 17:35, is of 8de0d6fd
NAMES = {"n1": "KLU", "n1b": "KLU, bypass=1", "n4": "KLU OpenMP", "n4b": "KLU OpenMP, bypass=1", "n8": "KLU OpenMP", "s1": "Sparse 1.3", "s4": "Sparse 1.3 OpenMP"}
AGAINST = (("t1", 1), ("t4", 4), ("typed", 99))
SWITCH = {line.split("\t")[0]: line.split("\t")[1] for line in open(HERE + "/../vs-ngspice/logs/switching.tsv") if "\t" in line}
SHARE = {"logic_10k": "logic_10k", "drawn_10k": "drawn_10k", "drawn_10k_2ns": "drawn_10k_2ns", "logic_10k_awake": "logic_10k_awake.tran", "asap7_4000": "asap7_2000, chains of 125", "asap7_1000": "asap7_500, chains of 125",
         "pll_settled": "digital_pll", "pll": "digital_pll.tran", "layout_rw": "layout_rw"}
HELD = {c["name"] for c in coverage.CIRCUITS if c["held out"] == "holdout"}


def load():
    """Per headline row its passes, oldest first, each a map from way to lines; the circuits of `all` whose piece ended whole; those whose piece did not; the last word on each row."""
    rows = [r for r in map(json.loads, open(final.KEPT)) if r.get("commit", ENGINE).startswith(ENGINE)]
    said, runs = {r["row"]: r["verdict"] for r in rows if "verdict" in r}, {}
    for r in rows:
        if "way" in r:
            runs.setdefault(r["row"], {}).setdefault(r["run"], {}).setdefault(r["way"], []).append(r)
    passes = {row: [of for _, of in sorted(by.items())] for row, by in runs.items()}
    every = {row[4:]: of[-1] for row, of in passes.items() if row.startswith("all ")}
    lost = {name for name, of in every.items() if said.get(next(iter(of.values()))[0]["piece"]) != "exit 0"}
    return {row: passes[row] for row in final.ROWS if row in passes}, {n: of for n, of in every.items() if n not in lost}, {n: of for n, of in every.items() if n in lost}, said


def seconds(lines):
    return [r["seconds"] for r in lines if r["seconds"] and not r.get("over") and quiet(r)]


def loud(lines):
    return sum(bool(r["seconds"]) and not r.get("over") and not quiet(r) for r in lines)


def copies(middle):
    return {w: middle[c] / middle[w] - 1 for w, c in (("t1", "c1"), ("t4", "c4")) if {w, c} <= middle.keys()}


def spread(lines):
    t = seconds(lines)
    return f"{min(t):.4g} to {max(t):.4g} s, {len(t)} turns" + (f", {loud(lines)} thrown out" if loud(lines) else "")


def sec(t):
    return f"{t:,.0f}" if t >= 1000 else f"{t:.1f}" if t >= 100 else f"{t:.3g}"


def word(of, middle, judges):
    """What is to be said of a pass, or "" where it is decided."""
    found = [f"{w} failed" for w in final.OURS if any("failed" in r for r in of.get(w, ()))] + [f"{w} gives other bytes" for w in of if of[w][0].get("same bytes") is False]
    found += ["ours is wrong"] if final.wrong(judges.get("typed"), judges.get("n1") or judges.get("s1")) else []
    return "; ".join(found + [f"NOT DECIDED: the copy of {w} {1 + a:.3f}" for w, a in copies(middle).items() if abs(a) > 0.01])


def cell(of, middle, w, most):
    """One ratio of one pass: ours, ngspice's fastest, how many times."""
    if w not in middle:
        return "no turn of ours counts"
    ours = f"{sec(middle[w])} ({min(seconds(of[w])):.3g} to {max(seconds(of[w])):.3g})"
    best, why = final.rival(of, middle, most)
    if not any(v in SETTINGS for v in of):
        return ours
    if why:
        return f"{ours}; NOT COMPARED, {why}"
    return f"{ours}; {best} {sec(middle[best])} ({min(seconds(of[best])):.3g} to {max(seconds(of[best])):.3g}); **{middle[best] / middle[w]:.1f}** ({spent(of[best]) / spent(of[w]):.1f})"


def spent(lines):
    return statistics.median(r["spent"] for r in lines if r["seconds"] and not r.get("over") and quiet(r))


def share_of(row):
    """The share of a headline's transistors that switch, as `switching.tsv` has it."""
    share = SWITCH.get(SHARE.get(row.removesuffix(final.RIGHT), ""), "")
    return re.sub(r"\b[01]\.\d+", lambda m: f"{100 * float(m[0]):.0f}%", share) or "at rest"


def headlines(passes):
    yield "| Row | Switching | Pass | One core: ours; ngspice; times | Up to four cores | As typed; ngspice on any count | Turns counted, thrown out | Verdict |\n|---|---|---|---|---|---|---|---|"
    for row, runs in passes.items():
        for k, of in enumerate(runs, 1):
            middle, judges = final.measured(of)
            cells = [cell(of, middle, w, most) for w, most in AGAINST]
            say = word(of, middle, judges) or ("NOT COMPARED in part" if any("NOT COMPARED" in c or "no turn" in c for c in cells) else "ours alone" if row == "layout_rw" else "decided")
            yield f"| `{row}` | {share_of(row)} | {k} of {len(runs)} | " + " | ".join(cells) + f" | {sum(len(seconds(l)) for l in of.values())}, {sum(loud(l) for l in of.values())} | {say} |"


def accuracy(passes):
    yield "| Row | Ours: rms, most | ngspice as it comes | One delay: ours, ngspice | ngspice with `bypass=1` |\n|---|---|---|---|---|"
    for row, runs in passes.items():
        judges = final.measured(runs[-1])[1]
        show = lambda j: f"{j['error'][1]:.1e}, {j['error'][0]:.1e}" if j and j["error"] else ""
        late = lambda j: f"{100 * j['delay'][0]:+.2f}%" if j and j.get("delay") else ""
        if judges.get("typed"):
            delay = judges["typed"].get("delay")
            skips = runs[-1].get("n1b")
            yield f"| `{row}` | {show(judges['typed'])} | {show(judges.get('n1'))} | {f"{late(judges['typed'])}, {late(judges.get('n1'))} of {1e12 * delay[1]:.0f} ps" if delay else ''} | {show(judges.get('n1b'))}{', WRONG, out' if skips and skips[0].get('wrong') else ''} |"


def circuits(every):
    yield "| Circuit | One core, ms: ours; ngspice; times | Up to four | As typed | rms error: ours, ngspice | Copies | Turns | Remark |\n|---|---|---|---|---|---|---|---|"
    for name, of in sorted(every.items()):
        middle, judges = final.measured(of)
        cells, words, first = [], ["held out"] if name.split(".")[0] in HELD else [], None
        for w, most in AGAINST:
            gain, why = final.outcome(of, w, most)
            best = final.rival(of, middle, most)[0]
            first = first or best or next((v for v in of if v in SETTINGS and judges.get(v)), None)
            cells.append(f"{1e3 * middle[w]:.4g}; {f'{best} {1e3 * middle[best]:.4g}; **{gain:.2f}**' if gain else why.split(',')[0]}")
            words += [f"{w}: {why}"] if why else []
        words += [f"{v} wrong" for v in of if v in SETTINGS and of[v][0].get("wrong")] + ([] if judges.get("typed") else ["not judged: the careful run stops short"])
        show = lambda j: "" if not j else "none" if j["error"] is None else f"{j['error'][1]:.1e}"
        yield f"| `{name}` | " + " | ".join(cells) + f" | {show(judges.get('typed'))}, {show(judges.get(first))} | {', '.join(f'{100 * a:+.0f}%' for a in copies(middle).values())} | {len(seconds(of['t1']))} | {'; '.join(dict.fromkeys(words))} |"


def gains_of(every, w, most):
    """Name to gain, 0 for a lost one, of the circuits that stand in the median."""
    found = {name: final.outcome(of, w, most)[0] for name, of in every.items()}
    return {name: gain for name, gain in found.items() if gain is not None}


def rows(passes, every):
    """numbers.tsv's columns; both passes of a row that is not decided are a "range", and the first pass of one that is decided in its second is marked, so that nobody quotes it."""
    ranges = [row for row, runs in passes.items() if word(runs[-1], *final.measured(runs[-1]))]
    lines = [(row, of, k, len(runs)) for row, runs in passes.items() if row != "layout_rw" for k, of in enumerate(runs, 1)] + [("all " + name, of, 1, 1) for name, of in sorted(every.items())]
    for row, of, k, last in lines:
        middle, judges = final.measured(of)
        name, headline = row.removeprefix("all "), not row.startswith("all ")
        path = final.ROWS[row][1] if headline else final.deck_path(name)
        kind = final.asked_of(path).split()[0]
        share = SWITCH.get(SHARE.get(name.removesuffix(final.RIGHT), name), "") if kind == "tran" else ""
        share = "none" if share == "-" else share
        for w, most in AGAINST:
            gain, _ = final.outcome(of, w, most)
            if not gain:
                continue
            best = final.rival(of, middle, most)[0]
            say = word(of, middle, judges) if headline else ""
            alone = "range" if row in ranges else "first pass" if k < last else "ALONE"
            seen = bool(judges.get(w) and judges[w]["error"])
            apart = copies(middle)
            remark = ", ".join(x for x in ("as typed" if w == "typed" else "", f"pass {k} of {last}" if headline else "", say, "copies " + " and ".join(f"{1 + a:.3f}" for a in apart.values()), "held out" if name.split(".")[0] in HELD else "") if x)
            lacks = ", ".join(x for x, no in (("waveforms", not seen), ("ALONE", alone == "first pass"), ("the share that switches", kind == "tran" and not share)) if no)
            yield [row, kind, f"ngspice 47 {NAMES[best]}", {"t1": "1", "t4": "4"}.get(w) or ("4" if final.few(path) else "8"), str(count_of(best)), f"{middle[w]:.4g}", f"{middle[best]:.4g}", f"{gain:.3g}", ENGINE, "yes" if seen else "no",
                   "research/final/final.py" + (", look.py" if headline else ""), alone, "research/final/results.md", share, remark, lacks, spread(of[w]), spread(of[best])]
    of, night = passes["layout_rw"][-1], json.load(open(HERE + "/night/n1.json"))["wall"]
    ours = final.measured(of)[0]["t1"]
    yield ["layout_rw", "tran", "ngspice 47 KLU", "1", "1", f"{ours:.4g}", f"{night:.4g}", f"{night / ours:.3g}", ENGINE, "yes", "research/final/look.py", "beside other work", "research/final/results.md", SWITCH["layout_rw"],
           "ngspice's side is one whole run, research/final/night, not in turns with ours: ours took 279.8 s just before it and 204.0 just after: likely too high, by how much is not known; no careful run", "ALONE", spread(of["t1"]), "1 run"]


def page(passes, every):
    """research/final/results.md. What is said of the waveforms is looks.txt's."""
    old, looks = final.records(), open(HERE + "/looks.txt").read()
    night, by_day, night_b = (json.load(open(f"{HERE}/night/{n}.json")) for n in ("n1", "n1-by-day", "n1b"))
    before, after = (json.loads(line)["seconds"] for line in open(HERE + "/night/ours.jsonl"))
    planned = list(final.circuits())
    third = [n for k, n in enumerate(planned) if k % 8 == 3]
    out = {"ours": [], "ngspice": [], "neither": [], "elsewhere": []}
    for name, record in old.items():
        if name not in planned:
            a, b = final.enders(name, record)
            out["elsewhere" if not final.deck_path(name) else "ngspice" if a else "ours" if b else "neither"].append(name)
    tick = lambda names: ", ".join(f"`{n}`" for n in names)
    gains = {w: gains_of(every, w, most) for w, most in AGAINST}
    why = {w: {} for w, _ in AGAINST}
    for w, most in AGAINST:
        for name, of in every.items():
            if final.outcome(of, w, most)[1]:
                why[w].setdefault(final.outcome(of, w, most)[1], []).append(name)
    lost = [n for n, g in gains["t1"].items() if g == 0]
    title = {"t1": "one core", "t4": "up to four cores", "typed": "as typed"}
    line, buck, mos1 = (final.measured(every[n + ".tran"]) for n in ("logic_1k_line", "buck_converter", "logic_10k_mos1"))
    pct = lambda j: f"{100 * j['error'][1]:.2f}%"
    steps = {w: every["logic_1k_line.tran"][w][0]["points"] for w in ("t1", "n1")}
    serial = [n for n, of in every.items() if not any(count_of(w) > 1 for w in of if w in SETTINGS)]
    rank = sorted(gains["t1"], key=gains["t1"].get, reverse=True).index("logic_10k_mos1.tran")
    near = [n for n, g in gains["t1"].items() if g and g - 1 <= max(abs(a) for a in copies(final.measured(every[n])[0]).values())]
    unjudged = [n for n, of in every.items() if not final.measured(of)[1].get("typed")]
    both = [n for n, of in every.items() if (j := final.measured(of)[1].get("typed")) and j["error"] and j["error"][1] > final.WRONG and gains["t1"].get(n)]
    apart = [abs(a) for of in every.values() for a in copies(final.measured(of)[0]).values()]
    last = {row: final.measured(runs[-1]) for row, runs in passes.items()}
    undecided = [row for row, runs in passes.items() if word(runs[-1], *last[row])]
    slower = [row for row, (m, _) in last.items() if m["typed"] > 1.02 * m["t4"]]
    rw, gain = last["layout_rw"][0], lambda row, w, k=-1: (lambda of, m: m[final.rival(of, m, dict(AGAINST)[w])[0]] / m[w])(passes[row][k], final.measured(passes[row][k])[0])
    look = {row: re.search(rf"(?m)^{row}: .*\n  of all nodes (\d+) are over 10 mV apart somewhere", looks) for row in final.ROWS}
    most = {row: float(re.search(rf"(?ms)^{row}: ours.*?apart +([\d.]+) mV", looks)[1]) for row in final.ROWS if re.search(rf"(?m)^{row}: ours", looks)}
    turns, thrown_ = (sum(f(l) for of in every.values() for l in of.values()) for f in (len, loud))
    head_turns, head_thrown = (sum(f(l) for runs in passes.values() for of in runs for l in of.values()) for f in (len, loud))
    clock = "Both programs are started bare, held to their cores before they begin: nothing of the harness is in a time." if all(l.get("bare") for of in every.values() for l in sum(of.values(), []) if l["seconds"]) else \
        "In each time are some 1.2 ms of the harness, the same on both sides (`taskset`, Python's subprocess, caches emptied by a fresh copy of the program): nothing beside a second, but it draws the ratio of a run of milliseconds towards 1, against us. `final.py` has started both bare since."
    yield f"""# Results: the final measurement, 28 December 2026

Our `circuit-spice` of commit {ENGINE} against ngspice 47, on one Ryzen 9 3950X (16 cores, four groups of four with 16 MB of cache each). The numbers are worked out from the record, `research/final/final.jsonl.xz`, by `research/final/results.py`, and `check.py` beside it works them out again by code of its own; what is said of single nodes is from `looks.txt` there, ngspice's whole run of `layout_rw` from `night/`. They stand in `numbers.tsv` with their spread. Where an older speed of the same circuit stands there or in `HANDOFF.md`, it is of another engine, and this one counts, better or worse.

**How to read it.** A time is the whole process from its start to its end, with the deck read and the answer written, on both sides; the median of the turns that count. {clock} *One core*: ours with `threads=1`, ngspice's serial build. *Up to four*: ours with `threads=4`, ngspice's fastest setting on one core or four threads. *As typed*: the command with no option, on the four or eight cores that it would be given, against ngspice's fastest on up to eight. ngspice runs with KLU, with KLU and `bypass=1`, and with Sparse 1.3 (`n1`, `n1b`, `s1`; `n4`, `n4b`, `s4` on four threads, `n8` on eight), and **the fastest setting whose answer is right counts**. `bypass=1` was often the fastest and is out wherever its answer is wrong.

**The machine was shared.** Another session of the owner's worked on it, and nothing of theirs was halted. A turn counts only if others took less than a tenth of a core beside it (0.3 for one of over 30 s), on its own cores and their second threads. Of {head_turns:,} runs for the headlines {head_thrown:,} were thrown out for that, of {turns:,} for all circuits {thrown_:,}. In every turn ours ran twice; where the copy lies over 1% from the first, the row says NOT DECIDED.

## 1. Headlines

Seconds: the median, in brackets the least and the most of the turns that count; then ngspice's fastest right setting; then how many times faster ours is, and in brackets the same by the processors' seconds. *Switching* is the share of the transistors with a terminal that moves by half the supply. A row that was not decided or not compared in its first pass ran once more, whatever its number said; the last pass counts and the first stays in view.

""" + "\n".join(headlines(passes)) + f"""

**Not decided, also after the second pass: {tick(undecided)}.** They are quoted as a range: both passes, with their spread. Where a row was repeated the passes can lie further apart than the copies within one: `drawn_10k_2ns` on one core took ours {sec(final.measured(passes['drawn_10k_2ns'][0])[0]['t1'])} s in the first pass and {sec(last['drawn_10k_2ns'][0]['t1'])} s in the second, `grid_1m` {sec(final.measured(passes['grid_1m'][0])[0]['t1'])} and {sec(last['grid_1m'][0]['t1'])}. In the second pass of `drawn_10k_2ns` ngspice's fastest on up to four, `n4`, has one turn that counts.

**What the command chooses by itself is not always its best.** On {tick(slower)} the command as typed is slower than with `threads=4`. The three of 10,000 transistors were given eight cores, `pll_settled` and `pll` four; why was not looked into.

**`layout_rw`, 162,890 extracted transistors over 19.4 ns, was not timed in turns with ngspice.** ngspice's side is a run of its own, once, on one core, in the night of 29 December, with other work on {night['others']:.1f} of the sixteen: {night['wall']:,.0f} s as it comes. Ours takes {sec(rw['t1'])} s on one core, {sec(rw['t4'])} on four and {sec(rw['typed'])} as typed. On one core that is {night['wall'] / rw['t1']:.1f} times; on more there is no ratio, for ngspice never ran it on four threads. That is likely still too high, by how much is not known: our own run took {before:.1f} s just before ngspice's and {after:.1f} just after it, {sec(rw['t1'])} on the quiet machine. A first run, on the afternoon of 27 December beside far more work, took {by_day['wall']:,.0f} s, and {night_b['wall']:,.0f} with `bypass=1`; what we quoted from it until 29 December, {by_day['wall'] / rw['t1']:.1f} times, was half too high.

## 2. All circuits

The coverage table has {len(old)} rows, each an analysis of a circuit. {len(every)} are measured here.

| | One core | Up to four cores | As typed |
|---|---|---|---|
| **Median, times faster than ngspice** | """ + " | ".join(f"**{statistics.median(g.values()):.2f}**" for g in gains.values()) + " |\n| Circuits in it | " + " | ".join(str(len(g)) for g in gains.values()) + " |\n| Half of them lie between | " + " | ".join("{0:.2f} and {2:.2f}".format(*statistics.quantiles(g.values(), n=4)) for g in gains.values()) \
        + " |\n| The median by drawing the circuits anew, 95% | " + " | ".join("{:.2f} to {:.2f}".format(*final.spread(list(g.values()))) for g in gains.values()) + " |\n| Under 3 times, the lost ones among them | " + " | ".join(str(sum(v < 3 for v in g.values())) for g in gains.values()) \
        + " |\n| Under 1, all of them lost for a wrong answer | " + " | ".join(str(sum(v < 1 for v in g.values())) for g in gains.values()) + " |\n| Over 10 times | " + " | ".join(str(sum(v > 10 for v in g.values())) for g in gains.values()) + f""" |

**The median is below our own floor of 3 times on every count of cores,** and more than half of the circuits are under it. No circuit that we get right is slower than ngspice. The nearest on one core is `{min((g, n) for n, g in gains['t1'].items() if g)[1]}` with {min(g for g in gains['t1'].values() if g):.2f}; {f"nearer to 1 than two runs of ours lie apart, and so open, {tick(near)}" if near else "none lies nearer to 1 than two runs of ours lie apart"}. {sum(len(seconds(of['t1'])) < 3 for of in every.values())} circuits, those of over 30 s a turn, have one turn or two and the others three.

**Lost: {tick(lost)}.** `logic_1k_line`: ours is {pct(line[1]['typed'])} rms off, over the limit of 0.5%, and ngspice {pct(line[1]['n1'])}. Its {line[0]['n1'] / line[0]['t1']:.0f} times on one core is no win: ours went through the run in {steps['t1']:,} points, ngspice in {steps['n1']:,}. `buck_converter`, held out: one node's swing is {100 * buck[1]['typed']['swing']:.0f}% off in ours and {100 * buck[1]['s1']['swing']:.0f}% in ngspice, so ours is wrong; ngspice is wrong there as well, {100 * buck[1]['s1']['error'][1]:.1f}% rms for our {100 * buck[1]['typed']['error'][1]:.1f}.

**Right by a hair:** `logic_10k_mos1`, the {('largest', 'second largest', 'third largest', 'fourth largest')[rank]} gain on one core ({gains['t1']['logic_10k_mos1.tran']:.0f} times). Ours is {pct(mos1[1]['typed'])} rms off and its swing {100 * mos1[1]['typed']['swing']:.0f}%, ngspice {pct(mos1[1]['n1'])} and {100 * mos1[1]['n1']['swing']:.0f}%. Both miss the limits, so the rule calls neither wrong. Do not quote its gain. {len(both)} circuits in all are over 0.5% in ours and count, because ngspice is about as far off: {tick(both)}.

**Measured and in no median.** """ + " ".join(f"{k[0].upper() + k[1:].replace(', in no median', '')}: {tick(v)}{' (up to four and as typed)' if k not in why['t1'] else ''}." for k, v in (why["t1"] | why["t4"]).items() if k != "ours wrong") + f""" `mcnc_latch` belongs there because both settings of ngspice miss the limit ({pct(final.measured(every['mcnc_latch.tran'])[1]['s1'])} rms for our {pct(final.measured(every['mcnc_latch.tran'])[1]['typed'])}). On `caravel_clocking` and `caravel_clocking_use` the two programs start from different points, some nets 1.2 V apart, and which is at rest is open; we claim nothing there. On {tick(serial)} ngspice was asked on one core alone here, for the old table had no run of it on four threads; the headlines `grid_1m` and `ibmpg6` have them.

**In the median and not judged: {tick(unjudged)}.** Their careful run stops short, so no waveform says who is right. The two programs' answers lie {' and '.join(f"{100 * next(l[0]['beside ours'][1] for l in every[n].values() if l[0].get('beside ours')):.2f}%" for n in unjudged)} rms apart. Without them the medians are """ + ", ".join(f"{statistics.median(v for n, v in g.items() if n not in unjudged):.2f}" for g in gains.values()) + f""".

**The {len(old) - len(every)} rows that are not here.**

- {len(out['ngspice'])} that ngspice does not end: {tick(out['ngspice'])}. Ours ends them, by our program of ad266708 on 26 December, not asked again; they are in no median.
- {len(out['neither'])} that neither ends: {tick(out['neither'])} (section 5).
- {len(out['elsewhere'])} held out, whose decks lie elsewhere: {tick(out['elsewhere'])}.

Piece 3 of the eight that `all` runs in, {len(third)} circuits, ran at another hour, from {time.strftime("%H:%M", time.localtime(next(iter(every[third[0]].values()))[0]["run"]))} on, for its first run had ended in a fault of the harness.

## 3. Accuracy

Against a careful run: tight tolerances and a tenth to a fortieth of the longest step, by both programs, which agree within 0.05% (`ngspice` alone for the circuits of the table). An error is over a node's own swing, the worst saved node's: the root mean square over the run, and the most. At rest it is in volts.

""" + "\n".join(accuracy(passes)) + f"""

- **The FinFET rows have the same error on both sides.** At the deck's own step of 5 ps both are {100 * last['asap7_1000'][1]['typed']['delay'][0]:.1f}% late after 125 stages. In the `_right` rows both take half the step, and both are {100 * last['asap7_1000_right'][1]['typed']['delay'][0]:.1f}% late.
- **`bypass=1` is out where it is wrong:** {tick(row for row, runs in passes.items() if runs[-1].get('n1b') and runs[-1]['n1b'][0].get('wrong'))} among the headlines, and {sum(any(of[w][0].get('wrong') for w in ('n1b', 'n4b') if w in of) for of in every.values())} of all circuits.
- **Every node, and not the saved ones alone** (`research/final/looks.txt`; one run of each program): the most that the two lie apart at any node and time is """ + ", ".join(f"{most[row]:.1f} mV on `{row}`" for row in ("logic_10k", "drawn_10k_2ns", "logic_10k_awake", "asap7_4000", "pll_settled")) + f""".
- **`drawn_10k`:** {look['drawn_10k'][1]} of 5,231 nodes lie over 10 mV apart for a moment, the most {most['drawn_10k']:.0f} mV, where ngspice takes one point more. Against a careful run at every node the two are equally far off (""" + " and ".join(f"{float(v):.2f}" for v in re.findall(r"rms over all ([\d.]+) mV", looks)) + f""" mV rms, 167 mV at the most on both), but on those {look['drawn_10k'][1]} nodes ngspice is the nearer one.
- **`layout_rw`:** no careful run exists, so nobody judges it but ngspice's own run. All 37 nodes that it kept agree with ours, at most {most['layout_rw']:.1f} mV apart. One of them, `n703`, is a race: it falls at 17.15 ns in ours and in ngspice as it comes, and at 6.80 ns in ngspice with `bypass=1`. So ours goes the way of the first, and ngspice is no judge of that node.
- **`pll`:** the two programs start from different points, and each is held against the careful run from its own start. {look['pll'][1]} of 4,127 nodes lie over 10 mV apart, up to {most['pll']:.0f} mV. Mostly it is ngspice whose start is not at rest (`HANDOFF.md`, 27 December), but one is our fault: net `n1614` stands at 0.38 V for ngspice's 0.49, behind a wire that is 5 mV off (`ISSUES.md`). The saved nodes hardly swing, so the small error in the table hides this. Quote its speed only with this sentence.

## 4. Each circuit

`c1` and `c4`, the copies, say how far two runs of ours lie apart, on one core and on four. Most circuits here take milliseconds, so a few hundredths mean nothing; the median distance is {100 * statistics.median(apart):.1f}%, the most {100 * max(apart):.0f}%.

""" + "\n".join(circuits(every)) + f"""

## 5. Where ngspice wins, and what we refuse or fail

- **ngspice is the more accurate** on `logic_1k_line`, `logic_10k_mos1` and the {look['drawn_10k'][1]} nodes of `drawn_10k`, and its swing is the nearer on `buck_converter`.
- **We refuse** `gan_half_bridge.tran`: its model, ASM-HEMT, is in neither program.
- **We stop** in `logic_1k_psp.tran`, {1e9 * float(re.search(r"too small at ([\d.e-]+) s", final.kept("typed")["logic_1k_psp.tran"][0])[1]):.2f} ns into a run of {1e9 * float(final.asked_of(final.deck_path("logic_1k_psp.tran")).split()[2]):.0f} ("time step too small"). ngspice does not end it either: the deck gives its PSP transistors no capacitance and has no capacitor (`docs/research/16-log.md`).
- **We find no operating point** for `digital_pll_use.tran`. Its message warns that no direct current reaches `n1793`, the wire that stands off in `pll`. ngspice did not end the circuit in 900 s.
- **ngspice is nowhere faster** on a circuit that is measured here and that both get right, but on {sum(1 <= g < 1.5 for g in gains['t1'].values())} of {len(gains['t1'])} circuits we are less than 1.5 times as fast on one core."""


if __name__ == "__main__":
    passes, every, void, said = load()
    if sys.argv[1:] == ["page"]:
        if void:
            sys.exit(f"void, and so in no number: {', '.join(void)}")
        print("\n".join(page(passes, every)))
    elif sys.argv[1:] == ["again"]:
        for row, runs in passes.items():
            middle, judges = final.measured(runs[-1])
            bad = row != "layout_rw" and any(final.rival(runs[-1], middle, most)[1] for _, most in AGAINST)
            if bad or said.get(row) != "exit 0" or not set(final.ways_of(row)[0]) <= middle.keys() or word(runs[-1], middle, judges):
                print(row)
    elif sys.argv[1:] == ["rows"]:
        for line in rows(passes, every):
            print("\t".join(line))
    else:
        sys.exit(__doc__)
