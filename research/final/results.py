"""results.py tables | rows | again   what final.jsonl holds, for docs/paper: no number passes through a hand.

    python3 results.py tables   the tables of docs/paper/results.md, to stdout
    python3 results.py again    the headline rows whose last run is not decided or not whole, one a line: to be run once more, whatever their number says
    python3 results.py rows     the lines of docs/paper/numbers.tsv, to stdout, in that file's columns
A row counts by its last run, by its quiet turns alone, as `final.py table` has it. DECIDED: no way of ours failed or gave other bytes, and both copies (`c1`, `c4`) lie within a hundredth of `t1` and `t4`.
A circuit of `all` runs three turns or one, and most take milliseconds, so its copies lie further apart: what they do lie apart is printed, and a gain within that of 1 is called open."""
import json
import os
import statistics
import sys

sys.dont_write_bytecode = True
import final
from final import SETTINGS, count_of, coverage, quiet

NAMES = {"n1": "KLU", "n1b": "KLU, bypass=1", "n4": "KLU OpenMP", "n4b": "KLU OpenMP, bypass=1", "n8": "KLU OpenMP", "s1": "Sparse 1.3", "s4": "Sparse 1.3 OpenMP"}
AGAINST = (("t1", 1), ("t4", 4), ("typed", 99))
SWITCH = {line.split("\t")[0]: line.split("\t")[1] for line in open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../vs-ngspice/logs/switching.tsv")) if "\t" in line}
SHARE = {"logic_10k": "logic_10k", "drawn_10k": "drawn_10k", "drawn_10k_2ns": "drawn_10k_2ns", "logic_10k_awake": "logic_10k_awake.tran", "asap7_4000": "asap7_2000, chains of 125", "asap7_1000": "asap7_500, chains of 125",
         "pll_settled": "digital_pll", "pll": "digital_pll.tran", "layout_rw": "layout_rw"}
HELD = {c["name"] for c in coverage.CIRCUITS if c["held out"] == "holdout"}


def load():
    """Row to way to its lines, of the last run of each; and the last word on each row."""
    rows = [json.loads(line) for line in open(final.KEPT)]
    said, last, every = {r["row"]: r["verdict"] for r in rows if "verdict" in r}, {}, {}
    for r in rows:
        if "way" in r:
            last[r["row"]] = max(last.get(r["row"], 0), r["run"])
    for r in rows:
        if "way" in r and r["run"] == last[r["row"]]:
            every.setdefault(r["row"], {}).setdefault(r["way"], []).append(r)
    return every, said


def seconds(lines):
    return [r["seconds"] for r in lines if r["seconds"] and not r.get("over") and quiet(r)]


def copies(middle):
    return [middle[c] / middle[w] - 1 for w, c in (("t1", "c1"), ("t4", "c4")) if {w, c} <= middle.keys()]


def faults(row, of, middle, judges, said):
    found = [f"{w} failed" for w in final.OURS if any("failed" in r for r in of.get(w, ()))] + [f"{w} gives other bytes" for w in of if of[w][0].get("same bytes") is False]
    if said and said != "exit 0":
        found.append("void: " + said)
    if not judges.get("typed") and row != "layout_rw":
        found.append("not compared")
    elif final.wrong(judges.get("typed"), judges.get("n1") or judges.get("s1")):
        found.append("ours is wrong")
    return found


def spread(lines):
    t, loud = seconds(lines), sum(bool(r["seconds"]) and not r.get("over") and not quiet(r) for r in lines)
    return f"{min(t):.4g} to {max(t):.4g} s, {len(t)} turns" + (f", {loud} thrown out" if loud else "")


def ms(t):
    return f"{t:.3g}" if t < 100 else f"{t:.0f}"


def error(judge):
    return "" if not judge or judge["error"] is None else f"{judge['error'][1]:.1e}"


def headlines(every, said):
    print("| Row | Against | Ours, s | ngspice, s, by its fastest right setting | Times | by processor seconds | Copies apart | Verdict |\n|---|---|---|---|---|---|---|---|")
    for row in final.ROWS:
        if row not in every:
            continue
        of = every[row]
        middle, judges = final.measured(of)
        apart = copies(middle)
        word = "; ".join(faults(row, of, middle, judges, said.get(row))) or ("NOT DECIDED" if any(abs(a) > 0.01 for a in apart) else "decided")
        for w, most in AGAINST:
            rival, why = final.rival(of, middle, most)
            if w not in middle:
                print(f"| `{row}` | {w} | none | | | | | NOT COMPARED: no turn of ours counts, {final.thrown(of[w])} |")
            elif why and row != "layout_rw":
                print(f"| `{row}` | {w} | {ms(middle[w])} ({spread(of[w])}) | | | | {', '.join(f'{100 * a:+.1f}%' for a in apart)} | NOT COMPARED: {why} |")
            elif rival:
                spent = [statistics.median(r["spent"] for r in of[v] if r["seconds"] and not r.get("over") and quiet(r)) for v in (rival, w)]
                print(f"| `{row}` | {({'t1': 'one core', 't4': 'four cores', 'typed': 'as typed'})[w]} | {ms(middle[w])} ({spread(of[w])}) | {ms(middle[rival])} ({spread(of[rival])}), {NAMES[rival]}, {count_of(rival)} | **{middle[rival] / middle[w]:.1f}** | {spent[0] / spent[1]:.1f} | {', '.join(f'{100 * a:+.1f}%' for a in apart)} | {word} |")
            else:
                print(f"| `{row}` | {w} | {ms(middle[w])} ({spread(of[w])}) | none | | | {', '.join(f'{100 * a:+.1f}%' for a in apart)} | {word} |")


def accuracy(every):
    print("| Row | Ours, rms and most | ngspice as it comes | Our delay off | ngspice's |\n|---|---|---|---|---|")
    for row in final.ROWS:
        if row not in every:
            continue
        judges = final.measured(every[row])[1]
        mine, theirs = judges.get("typed"), judges.get("n1")
        if mine and mine["error"]:
            late = lambda j: f"{100 * j['delay'][0]:+.2f}% of {1e12 * j['delay'][1]:.0f} ps" if j and j.get("delay") else ""
            print(f"| `{row}` | {mine['error'][1]:.1e}, {mine['error'][0]:.1e} | " + (f"{theirs['error'][1]:.1e}, {theirs['error'][0]:.1e}" if theirs and theirs["error"] else "") + f" | {late(mine)} | {late(theirs)} |")


def judged_circuits(every):
    """A line a circuit: name, its times and gains, what is to be said of it."""
    for name, of in ((row[4:], of) for row, of in every.items() if row.startswith("all ")):
        middle, judges = final.measured(of)
        apart, words, cells = copies(middle), [], []
        words += ["held out"] if name.split(".")[0] in HELD else []
        for w, most in AGAINST:
            rival, why = final.rival(of, middle, most)
            if w not in middle or why:
                cells.append((w, middle.get(w), rival, None))
                words.append(f"{w}: no turn counts" if w not in middle else f"{w} not compared: {why}")
                continue
            bad = final.wrong(judges.get(w), judges.get(rival))
            words += [f"{w} wrong"] if bad else []
            cells.append((w, middle[w], rival, middle[rival] / middle[w]))
        words += [f"ngspice's {v} wrong" for v in of if v in SETTINGS and of[v][0].get("wrong")] + ([] if judges.get("typed") else ["not judged"])
        yield name, of, middle, judges, apart, cells, words


def circuits(every):
    print("| Circuit | One core: ours, ngspice, times | Four cores | As typed | Error, ours and ngspice's | Copies apart | |\n|---|---|---|---|---|---|---|")
    for name, of, middle, judges, apart, cells, words in sorted(judged_circuits(every)):
        shown = [f"{1e3 * t:.4g} ms, {1e3 * middle[v]:.4g} ({v}), **{g:.2f}**" if g else f"{1e3 * t:.4g} ms" if t else "" for _, t, v, g in cells]
        rival = cells[0][2] or cells[1][2]
        print(f"| `{name}` | " + " | ".join(shown) + f" | {error(judges.get('typed'))}, {error(judges.get(rival)) if rival else ''} | {', '.join(f'{100 * a:+.0f}%' for a in apart)} | {'; '.join(dict.fromkeys(words))} |")


def rows(every, said):
    """numbers.tsv's columns: circuit what rival cores,ours cores,rival ours,s rival,s gain engine waveforms looked-at-by alone page switching remark lacks spread,ours spread,rival."""
    for row, of in every.items():
        middle, judges = final.measured(of)
        name = row.removeprefix("all ")
        path = final.deck_path(name) if row.startswith("all ") else final.ROWS[row][1]
        kind, apart = final.asked_of(path).split()[0], copies(middle)
        engine = next(iter(of.values()))[0]["commit"][:8]
        share = SWITCH.get(SHARE.get(name.removesuffix(final.RIGHT), name), "") if kind == "tran" else ""
        share = "none" if share == "-" else share
        for w, most in AGAINST:
            rival, why = final.rival(of, middle, most)
            if w not in middle or why:
                continue
            word = "; ".join(faults(row, of, middle, judges, None if row.startswith("all ") else said.get(row)))
            decided = row.startswith("all ") or all(abs(a) <= 0.01 for a in apart)
            seen = bool(judges.get(w) and judges[w]["error"])
            alone = "ALONE" if decided and not word else "NOT DECIDED" if not word else "VOID"
            cores = {"t1": "1", "t4": "4"}.get(w) or ("4" if final.few(path) else "8")
            remark = ", ".join(x for x in (("as typed" if w == "typed" else ""), "under a tenth of a core of others beside each counted run (0.3 over 30 s)", "copies " + " and ".join(f"{1 + a:.3f}" for a in apart) if apart else "", word, "held out" if name.split(".")[0] in HELD else "") if x)
            lacks = ", ".join(x for x, no in (("waveforms", not seen), ("ALONE", alone != "ALONE"), ("the share that switches", kind == "tran" and not share)) if no)
            yield [row, kind, f"ngspice 47 {NAMES[rival]}", cores, str(count_of(rival)), f"{middle[w]:.4g}", f"{middle[rival]:.4g}", f"{middle[rival] / middle[w]:.3g}", engine, "yes" if seen else "no",
                   "research/final/final.py" + ("" if row.startswith("all ") else ", look.py"), alone, "docs/paper/results.md", share, remark, lacks, spread(of[w]), spread(of[rival])]


if __name__ == "__main__":
    every, said = load()
    if sys.argv[1:] == ["tables"]:
        headlines(every, said)
        print()
        accuracy(every)
        print()
        circuits(every)
    elif sys.argv[1:] == ["again"]:
        for row in final.ROWS:
            if row in every:
                middle, wanted = final.measured(every[row])[0], final.ways_of(row)[0]
                bad = row != "layout_rw" and any(final.rival(every[row], middle, most)[1] for _, most in AGAINST)
                if bad or said.get(row) != "exit 0" or not set(wanted) <= middle.keys() or any(abs(a) > 0.01 for a in copies(middle)):
                    print(row)
    elif sys.argv[1:] == ["rows"]:
        for line in rows(every, said):
            print("\t".join(line))
    else:
        sys.exit(__doc__)
