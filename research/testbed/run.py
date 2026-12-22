#!/usr/bin/env python3
"""Runs ideas on the cases and judges them.

    python3 run.py <id> ...              each idea alone on the fast cases of its benches
    python3 run.py --together <id> ...   all of them at once, as one
      --leave-out                        and each left out in turn, and each alone
    python3 run.py --baseline            every switch off, against ngspice's counts

      --full                             the full cases (a verdict) in place of the fast ones (a batch)
      --only <case or group> ...         some cases only
      --set <name>=<value>               an option of the program or of the idea (repeatable)
      --timed                            also wall time, one core, under the machine's lock, interleaved
      --no-record                        print only

One JSON a run goes to runs/. README.md says how to read the table.
"""
import argparse
import datetime
import fcntl
import json
import math
import os
import platform
import statistics
import subprocess
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cases  # noqa: E402
import price  # noqa: E402
import testbed  # noqa: E402

LOCKS = [f"/home/claude/work/build/{name}.lock" for name in ("heavy", "turn", "quiet")]  # build/timed.sh takes the same, in this order
SEEDS = {"logic": 1, "layout draws": [0, 1, 2], "layout right sides": 1, "shuffled": 1}
SHOWN = {"steps": "steps", "rejected": "rej", "rounds": "rounds", "iterations": "iters", "evaluations": "evals", "value_evaluations": "values", "factors": "factors"}


def selected(bench, options):
    """(group, case) of a bench, by size and by --only."""
    groups = {"tran": cases.TRANSIENT, "op": ("op",), "dc": ("sweep",), "matrix": tuple(cases.MATRICES)}[bench]
    table = cases.MATRICES if bench == "matrix" else cases.GROUPS
    chosen = [(g, c) for g in groups for c in table[g][1 if options.full else 0]]
    if options.only:
        chosen = [(g, c) for g, c in chosen + [(g, c) for g in groups for c in table[g][0]] if g in options.only or c in options.only]
        chosen = list(dict.fromkeys(chosen))
    return chosen


def geometric(values):
    values = list(values)
    if not values or any(v is None or v <= 0 for v in values):
        return 0.0
    return math.exp(sum(math.log(v) for v in values) / len(values)) if all(math.isfinite(v) for v in values) else math.inf


class Judge:
    """The names a `kill-if` line may use; each reads the finished rows."""

    def __init__(self, rows):
        self.rows = rows

    def _of(self, names):
        rows = [r for r in self.rows if not names or r["group"] in names or r["case"] in names]
        if not rows:
            raise LookupError(f"no row for {names}")
        return rows

    def names(self):
        saving = lambda where, term: geometric(r["saving"].get(term) for r in self._of([where]))
        least = lambda where, term: min(r["saving"].get(term, 0) for r in self._of([where]))
        equal = lambda where, term: geometric((r["equal"] or {}).get(term) for r in self._of([where]))
        least_equal = lambda where, term: min((r["equal"] or {}).get(term, 0) for r in self._of([where]))
        ratio = lambda where: max(r["error_ratio"] for r in self._of([where]))
        same = lambda *where: all(r["same_counts"] for r in self._of(list(where)))
        bits = lambda *where: all(r.get("same_bits", False) for r in self._of(list(where)))
        iterations = lambda case: self._of([case])[0]["counts"]["iterations"]
        accuracy = lambda where: max(r["accuracy"]["share"] for r in self._of([where]))
        note = lambda case, name: self._of([case])[0].get("notes", {}).get(name, 0)
        return {"note": note, "accuracy": accuracy, "saving": saving, "least_saving": least, "at_equal_error": equal, "least_at_equal_error": least_equal,
                "error_ratio": ratio, "same_counts": same, "same_bits": bits, "iterations": iterations, "min": min, "max": max}

    def verdict(self, header):
        if any("refused" in r for r in self.rows):
            return "NOT JUDGED: " + next(r["refused"] for r in self.rows if "refused" in r)
        if header["class"].startswith("bitwise") and not all(r.get("same_bits", True) for r in self.rows):
            return "KILLED: it says bitwise, and the answer changed on " + ", ".join(r["case"] for r in self.rows if not r.get("same_bits", True))
        rule = header.get("kill-if")
        if not rule:
            return "no kill-if line: read the kill line yourself"
        try:
            return "KILLED" if eval(rule, {"__builtins__": {}}, self.names()) else "SURVIVES"
        except LookupError as why:
            return f"not judged: {why}"


def rows_of(bench, ideas, prices, options, settings):
    chosen = selected(bench, options)
    if bench == "matrix":
        return matrix_rows(chosen, ideas, settings, options)
    scales = (testbed.FULL_SCALES if options.full else testbed.SCALES) if bench == "tran" else (1,)
    # The baseline takes the tolerances of --set but not an idea's own options, which it would not read.
    jobs = [((bench, case, who, prices), {**settings, "scale": s, **({"added": 1} if bench == "tran" and s == 1 else {})}) for _, case in chosen for who in ((), ideas) for s in scales]
    results = testbed.many(jobs)
    rows, known = [], testbed.headers()
    for k, (group, case) in enumerate(chosen):
        block = results[2 * k * len(scales):(2 * k + 2) * len(scales)]
        base, idea = block[:len(scales)], block[len(scales):]
        at = scales.index(1)
        row = {"bench": bench, "group": group, "case": case, "baseline": slim(base[at])}
        if "refused" in base[at]:
            raise SystemExit(f"the baseline fails on {case}: {base[at]['refused']}")
        rows.append(row)
        if "refused" in idea[at]:
            row.update(refused=idea[at]["refused"], saving={}, equal=None, error_ratio=math.inf, same_counts=False, counts={"iterations": math.inf})
            continue
        mine, theirs = testbed.work_of(idea[at]), testbed.work_of(base[at])
        row.update(slim(idea[at]))
        row["saving"] = {t: testbed.ratio(theirs[t], mine[t]) for t in mine}
        row["same_bits"] = idea[at]["answer"] == base[at]["answer"]
        row["same_counts"] = all(idea[at]["counts"][c] == base[at]["counts"][c] for c in ("steps", "rejected", "iterations"))
        if bench == "tran":
            row["error_ratio"] = max(idea[at]["error"][n] / base[at]["error"][n] for n in ("worst", "rms"))
            row["equal"], row["equal_how"] = testbed.equal_error(base, idea, scales)
            row["accuracy"] = testbed.accuracy(base[at], idea[at], testbed.own_steps(known[i] for i in ideas))
            row["curve"] = [[s, r["error"]["worst"], r["error"]["rms"], {c: r["counts"][c] for c in testbed.COUNTS}, r["modelled"]] for s, r in zip(scales, idea) if "refused" not in r]
        else:
            # The answer must be ngspice's within its own acceptance; there is no error to trade.
            row["error_ratio"] = idea[at].get("error", {}).get("over_tolerance", 0)
            row["equal"], row["equal_how"] = (row["saving"], "=") if row["error_ratio"] <= 1 else (None, ">")
    return rows


def matrix_rows(chosen, ideas, settings, options):
    rows = []
    for group, case in chosen:
        try:
            result = testbed.run("matrix", case, ideas, None, **settings)
        except testbed.Refused as why:
            rows.append({"bench": "matrix", "group": group, "case": case, "refused": str(why), "saving": {}, "equal": None, "error_ratio": math.inf, "same_counts": False, "counts": {"iterations": math.inf}})
            continue
        base, idea = result["reference"], result.get("idea", result["reference"])
        over = testbed.ratio
        saving = {t: over(base["counts"][t], idea["counts"][t]) for t in ("factors", "factor_pairs", "factor_entries", "solves", "solve_entries", "bytes")}
        saving.update({f"us_{t}": over(base["us"][t], idea["us"][t]) for t in base["us"]})
        saving["us_factor_solve"] = over(base["us"]["factor"] + base["us"]["solve"], idea["us"]["factor"] + idea["us"]["solve"])
        rows.append({"bench": "matrix", "group": group, "case": case, "size": result["size"], "baseline": base, **idea, "saving": saving,
                     "error_ratio": result.get("apart", 0.0), "equal": saving if result.get("apart", 0.0) <= 1 else None, "equal_how": "", "same_counts": True})
    return rows


def slim(result):
    return {k: v for k, v in result.items() if k in ("counts", "error", "error_at_fine", "added", "grid_moved", "modelled", "same_grid", "from_ngspice", "notes", "size", "solver")}


def show(title, header, rows):
    print(f"\n{title}")
    term = header.get("term", "iterations").split(",")[0].strip()
    for bench in dict.fromkeys(r["bench"] for r in rows):
        part = [r for r in rows if r["bench"] == bench]
        if bench == "matrix":
            print(f"  {'case':24s}{'unknowns':>9s} | us KLU: factor, solve | us idea: factor, solve | saving: pairs, factor+solve | apart (tolerances)")
            print("  (us count only from a run under the machine's lock: flock .../build/heavy.lock python3 run.py ..., without --timed)")
            for r in part:
                if "refused" in r:
                    print(f"  {r['case']:24s} refused: {r['refused']}")
                    continue
                print(f"  {r['case']:24s}{r['size']['unknowns']:9d} | {r['baseline']['us']['factor']:10.1f} {r['baseline']['us']['solve']:10.1f} | {r['us']['factor']:11.1f} {r['us']['solve']:11.1f} | "
                      f"{r['saving']['factor_pairs']:14.2f} {r['saving']['us_factor_solve']:12.2f} | {r['error_ratio']:.2g}")
            continue
        print(f"  {'case':18s}" + "".join(f"{s:>9s}" for s in SHOWN.values()) + f" | {'error':>6s} | at equal error: {term}, time on 1, 4, 16, 64 cores, card")
        for r in part:
            if "refused" in r:
                print(f"  {r['case']:18s} refused: {r['refused']}")
                continue
            counts = "".join(f"{r['counts'][c]:9d}" for c in SHOWN)
            before = "".join(f"{r['baseline']['counts'][c]:9d}" for c in SHOWN)
            print(f"  {r['case']:18s}{before} |")
            tail = "never reaches the baseline's error" if r["equal"] is None else \
                f"{r['equal'].get(term, 1):5.2f}  " + " ".join(f"{r['equal'][f'time_{k}']:5.2f}" for k in ("1", "4", "16", "64", "card")) + ("  (at least)" if "<" in r["equal_how"] else "")
            print(f"  {'':18s}{counts} | {r['error_ratio']:5.2f}x | {tail}")
        for group in dict.fromkeys(r["group"] for r in part):
            here = [r for r in part if r["group"] == group]
            if any("refused" in r for r in here):
                continue
            mean = lambda t: geometric((r["equal"] or {}).get(t) for r in here)
            print(f"  {group + ', mean':18s}{'':63s} | {'':6s} | {mean(term):5.2f}  " + " ".join(f"{mean(f'time_{k}'):5.2f}" for k in ("1", "4", "16", "64", "card")))


def record(name, header, rows, settings, options, verdict, extra=None):
    git = lambda *a: subprocess.run(["git", "-C", testbed.HERE, *a], capture_output=True, text=True).stdout.strip()
    out = {
        "ideas": name, "header": header, "verdict": verdict, "date": datetime.datetime.now().isoformat(timespec="seconds"),
        "commit": git("rev-parse", "HEAD"), "changed_files": git("status", "--porcelain", "--", testbed.HERE).splitlines(),
        "machine": {"cpu": next((l.split(":", 1)[1].strip() for l in open("/proc/cpuinfo") if l.startswith("model name")), "?"), "cores": os.cpu_count(), "system": platform.release(), "load": os.getloadavg()},
        "seeds": SEEDS, "cases": "full" if options.full else "fast", "settings": settings, "curve_fields": ["scale", "worst error", "rms error", "counts", "modelled ms"], "rows": rows, **(extra or {}),
    }
    path = os.path.join(testbed.HERE, "runs", f"{'+'.join(name)}.{'full' if options.full else 'fast'}.json")
    short = lambda v: float(f"{v:.5g}") if isinstance(v, float) else {k: short(x) for k, x in v.items()} if isinstance(v, dict) else [short(x) for x in v] if isinstance(v, (list, tuple)) else v
    with open(path, "w") as file:                          # a row a line: 337 ideas stay small and can be compared
        rows = out.pop("rows")
        file.write(json.dumps(short(out), indent=1)[:-2] + ',\n "rows": [\n' + ",\n".join(json.dumps(short(r)) for r in rows) + "\n]}\n")
    return path


def timed(benches, ideas, settings, options, repeats=5):
    """Seconds of the program's own loop on one core, the two sides interleaved. The arithmetic is the testbed's, not
    the core's: it shows that a saving is not eaten by the idea's own work, no more."""
    out = {}
    pin = ["taskset", "-c", "0"]
    print("  waiting for the machine's lock", flush=True)
    locks = [open(path) for path in LOCKS]                 # held for the timed runs alone, released on return
    for lock in locks:
        fcntl.flock(lock, fcntl.LOCK_EX)
    for bench in benches:
        if bench == "matrix":
            continue   # matrix.cpp times both sides itself
        for _, case in selected(bench, options):
            sides = {"baseline": [], "idea": []}
            for _ in range(repeats):
                for side, who in (("baseline", ()), ("idea", ideas)):
                    command = pin + [testbed.PROGRAM, bench, case, f"ideas={','.join(who)}", f"data={testbed.DATA}"] + [f"{k}={v}" for k, v in settings.items()]
                    done = subprocess.run(command, capture_output=True, text=True)
                    if done.returncode == 0:
                        sides[side].append(json.loads(done.stdout)["seconds"])
            if sides["baseline"] and sides["idea"]:
                out[case] = {k: statistics.median(v) for k, v in sides.items()}
                print(f"  {case:18s} {out[case]['baseline'] * 1e3:9.1f} ms, {out[case]['idea'] * 1e3:9.1f} ms: {out[case]['baseline'] / out[case]['idea']:.2f}x")
    return out


def classed(rows):
    """The class of an idea by CAMPAIGN.md's table, from its transient rows: it is that of its worst case."""
    rows = [r for r in rows if r["bench"] == "tran"]
    judged = [r for r in rows if "accuracy" in r]
    if not judged:
        return None
    print("  accuracy: added error of ngspice and of the idea, worst node and time, rms (V); its share of the limit")
    for r in judged:
        a = r["accuracy"]
        if a["grid"] == "kept":
            print(f"  {r['case']:22s} grid kept   {r['baseline']['added']['worst']:.1e} {r['added']['worst']:.1e}, {r['baseline']['added']['rms']:.1e} {r['added']['rms']:.1e} | {a['share']:6.2f} {'' if a['share'] <= 1 else 'OVER'}")
        else:
            print(f"  {r['case']:22s} grid moved  total error over ngspice's {a['total']:.4f} (limit {1 + testbed.RESOLUTION}) {'' if a['share'] <= 1 else 'OVER'}")
    top = max(judged, key=lambda r: r["accuracy"]["share"])
    refused = [r["case"] for r in rows if "accuracy" not in r]
    missing = [g for g in cases.COMPULSORY if not any(r["group"] == g for r in judged)]
    if all(r["same_bits"] for r in judged):
        name = "exact on these cases (every bit)"
    elif top["accuracy"]["share"] <= 1:
        name = "no worse on these cases"
    else:
        name = "WORSE"
    print(f"  class: {name}; nearest its limit on {top['case']}, {top['accuracy']['share']:.2f} of it" + (f"; refused: {' '.join(refused)}" if refused else "")
          + (f"; not a class yet: the compulsory groups {' and '.join(missing)} were not run" if missing and name != "WORSE" else ""))
    return {"class": name, "case": top["case"], "share": top["accuracy"]["share"], "missing": missing}


def one(ideas, header, options, settings, prices, quiet=False):
    benches = [b.strip() for b in header["bench"].split(",")]
    rows = [r for b in benches for r in rows_of(b, ideas, prices, options, settings)]
    verdict, extra = Judge(rows).verdict(header), {}
    if not quiet:
        show(f"{' + '.join(ideas)}: {header['name']} ({header['class']})", header, rows)
        extra["class"] = classed(rows)
        print(f"  kill line: {header['kill']}\n  {verdict}")
    if options.timed:
        print("  timed, one core:")
        extra["timed"] = timed(benches, ideas, settings, options)
    if not options.no_record:
        print(f"  {os.path.relpath(record(ideas, header, rows, settings, options, verdict, extra))}")
    return rows


def baseline(options, settings):
    """Every switch off must be ngspice, count for count."""
    known = json.load(open(cases.RECORD))
    wrong = 0
    for bench in ("tran", "op", "dc"):
        for _, case in selected(bench, options):
            result = testbed.run(bench, case, (), None, **settings)
            counts, want = result["counts"], known[case][bench]
            have = {"steps": counts["steps"], "rejected": counts["rejected"], "iterations": counts["iterations"], "points": counts["steps"]}
            good = all(have[k] == v for k, v in want.items() if k in have)
            low, high = want.get("spread", (0, 0))
            # ngspice's own count moves with the order of the nodes there (cases.py, `spread`).
            chaotic = not good and low < high and low / 2 <= have["iterations"] <= 2 * high
            wrong += not good and not chaotic
            print(f"  {bench:4s} {case:22s} {'equal' if good else 'chaotic' if chaotic else 'DIFFERS':8s} testbed { {k: have[k] for k in want if k in have} } ngspice {want} apart {result.get('from_ngspice', float('nan')):.1e} V")
    return 1 if wrong else 0


def main():
    parser = argparse.ArgumentParser(usage=__doc__)
    parser.add_argument("ids", nargs="*")
    for flag in ("--together", "--leave-out", "--baseline", "--full", "--timed", "--no-record"):
        parser.add_argument(flag, action="store_true")
    parser.add_argument("--only", nargs="+", default=[])
    parser.add_argument("--set", action="append", default=[])
    options = parser.parse_args()
    testbed.build()
    settings = dict(s.split("=", 1) for s in options.set)
    if options.baseline:
        return baseline(options, settings)
    known, prices = testbed.headers(), price.Prices()
    for idea in options.ids:
        if idea not in known:
            raise SystemExit(f"no idea {idea}; the ideas: {' '.join(known)}")
    if not options.ids:
        raise SystemExit(__doc__)
    if not options.together:
        for idea in options.ids:
            one((idea,), known[idea], options, settings, prices)
        return 0
    everything = tuple(options.ids)
    header = {"name": " with ".join(known[i]["name"] for i in everything), "class": "combined", "bench": ", ".join(dict.fromkeys(b.strip() for i in everything for b in known[i]["bench"].split(","))),
              "term": "time_16", "kill": "none of its own", "hooks": "", "changes": ""}
    whole = one(everything, header, options, settings, prices)
    if options.leave_out:
        print(f"\nwhat each adds: time at equal error, mean over the cases, on 1, 16 and 64 cores\n  {'all':34s} {means(whole)}")
        for idea in everything:
            rest = tuple(i for i in everything if i != idea)
            for label, who in ((f"without {idea}", rest), (f"{idea} alone", (idea,))):
                if who:
                    print(f"  {label:34s} {means([r for b in header['bench'].split(', ') for r in rows_of(b, who, prices, options, settings)])}")
    return 0


def means(rows):
    priced = [r for r in rows if r["bench"] != "matrix"]
    return " ".join(f"{geometric((r['equal'] or {}).get(f'time_{k}') for r in priced):6.2f}" for k in ("1", "16", "64"))


if __name__ == "__main__":
    sys.exit(main())
