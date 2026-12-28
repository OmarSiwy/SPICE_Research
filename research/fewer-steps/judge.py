#!/usr/bin/env python3
"""Reads front.py's runs against the line of README.md.

    python3 judge.py held <runs.jsonl>       what holds the steps at the defaults, a circuit a line
    python3 judge.py equal <runs.jsonl>      each family's work at the default's error, over the default's
    python3 judge.py setting <runs.jsonl>    each single setting on every circuit: error and work over the default's
"""
import collections
import json
import math
import sys

OUT = {"crystal_oscillator", "load_switch", "charge_pump", "lc_vco", "colpitts"}
READINGS = [(r, k) for r in ("own", "line") for k in (0, 1)]
FAMILY = {"cap": "m", "free": "free", "charge": "q16"}
found = collections.defaultdict(dict)
for row in map(json.loads, open(sys.argv[2])):
    if "refused" not in row and "set" in row:
        found[row["circuit"]][row["set"]] = row
kinds = {n: d["m1"]["kind"] for n, d in found.items() if "m1" in d}
mean = lambda values: math.exp(sum(map(math.log, values)) / len(values))


def by_kind(of):
    """The mean over the kinds' means, and each kind's."""
    kept = collections.defaultdict(list)
    for name, value in of.items():
        kept[kinds[name]].append(value)
    kept = {k: mean(v) for k, v in kept.items()}
    return mean(kept.values()), kept


def work_at(error, curve):
    """(work at `error` on the curve's lower edge, 0 if inside it; 1 if even the loosest run errs less; -1 if none is that good)."""
    curve = sorted(curve)                                   # by error; keep only runs that no other beats on both counts
    edge, least = [], math.inf
    for e, w in curve:
        if w < least:
            edge.append((e, w))
            least = w
    if error <= edge[0][0]:
        return edge[0][1], 0 if error == edge[0][0] else -1
    if error >= edge[-1][0]:
        return edge[-1][1], 1
    k = next(k for k in range(len(edge)) if edge[k][0] >= error)
    (e0, w0), (e1, w1) = edge[k - 1], edge[k]
    return w0 * (w1 / w0) ** (math.log(error / e0) / math.log(e1 / e0)), 0


def held():
    total = collections.Counter()
    print(f"{'circuit':20}{'kind':11}{'steps':>6}{'refused':>8}{'it/step':>8}  longest  corner  behind   error | rms, all nodes")
    for n, d in found.items():
        r = d["m1"]
        steps, refused, iterations = r["counts"]
        share = {k: r["held"].get(k, 0) / steps for k in ("longest", "corner", "behind", "error")}
        if n not in OUT:
            total.update(share)
        print(f"{n:20}{kinds[n]:11}{steps:6}{refused:8}{iterations / (steps + refused):8.2f}  " + "".join(f"{share[k]:7.0%} " for k in share) + f"| {r['errors']['own'][0]:.2e}" + ("   (out)" if n in OUT else ""))
    count = len(found) - len(OUT & set(found))
    print(f"mean of {count}: " + ", ".join(f"{k} {v / count:.0%}" for k, v in total.items()))


def equal():
    worst, open_ends = {f: {} for f in FAMILY}, collections.Counter()
    print(f"{'circuit':20}" + "".join(f"{f:>12}" for f in FAMILY) + "     < even the loosest run errs less, > none is that good: a bound")
    for n, d in found.items():
        if n in OUT:
            continue
        line = f"{n:20}"
        for f, word in FAMILY.items():
            runs = [r for s, r in d.items() if s.startswith(word)]
            read = [work_at(d["m1"]["errors"][r][k], [(x["errors"][r][k], x["work"]) for x in runs]) for r, k in READINGS]
            # The reading that saves least; one that ends above the default's error is a lower bound, and so is what is read off it.
            work, mark = max(read)[0], -1 if any(m < 0 for _, m in read) else max(read)[1]
            worst[f][n] = work / d["m1"]["work"]
            open_ends[f] += mark < 0
            line += f"{worst[f][n]:11.2f}" + {0: " ", 1: "<", -1: ">"}[mark]
        print(line)
    for f in FAMILY:
        whole, each = by_kind(worst[f])
        print(f"{f:8} mean over kinds {'at least ' if open_ends[f] else ''}{whole:.3f}, {open_ends[f]} circuits a lower bound; " + ", ".join(f"{k} {v:.2f}" for k, v in each.items()))


def setting():
    names = [n for n in found if n not in OUT]
    print(f"{'setting':12}{'work':>7}{'error':>7}{'worst error':>13}   circuits over 1.05 of the default's error")
    for s in sorted(set.intersection(*(set(found[n]) for n in names)), key=lambda s: (s[0], -float(s.split("m")[-1].split("t")[-1]))):
        work = {n: found[n][s]["work"] / found[n]["m1"]["work"] for n in names}
        error = {n: max(found[n][s]["errors"][r][k] / found[n]["m1"]["errors"][r][k] for r, k in READINGS) for n in names}
        over = sorted((n for n in names if error[n] > 1.05), key=lambda n: -error[n])
        print(f"{s:12}{by_kind(work)[0]:7.2f}{by_kind(error)[0]:7.2f}{max(error.values()):13.1f}   {len(over)} of {len(names)}: " + " ".join(f"{n} {error[n]:.1f}" for n in over[:5]))


def told():
    """An error asked for: what it costs at each circuit's own best knob, and how far apart one setting's errors lie."""
    names = [n for n in found if n not in OUT]
    print("work over the default's to reach an rms error of (the best knob of all, circuit by circuit); 'out of reach' where no run is that good")
    print(f"{'circuit':20}{'default errs':>13}" + "".join(f"{e:>10g}" for e in (1e-2, 5e-3, 1e-3, 1e-4)))
    kept = collections.defaultdict(dict)
    for n in names:
        line = f"{n:20}{found[n]['m1']['errors']['line'][0]:13.1e}"
        for e in (1e-2, 5e-3, 1e-3, 1e-4):
            read = [work_at(e, [(x["errors"][r][0], x["work"]) for x in found[n].values()]) for r in ("own", "line")]
            work, open_end = max(read)[0] / found[n]["m1"]["work"], any(m < 0 for _, m in read)
            line += f"{'far' if open_end else format(work, '.2f'):>10}"
            if not open_end:
                kept[e][n] = work
        print(line)
    for e, of in kept.items():
        print(f"{e:g}: mean over kinds {by_kind(of)[0]:.2f} of the default's work on {len(of)} of {len(names)} circuits")
    print("\none setting on all circuits, rms error made: least, tenth, median, ninth tenth, most; and the circuits within 3 times the median")
    for s in ("m1", "free t7", "free t1", "free t0.1", "q16 t70", "q16 t7", "q16 t2", "q16 t0.2"):
        e = sorted(found[n][s]["errors"]["line"][0] for n in names)
        middle = e[len(e) // 2]
        print(f"{s:10}" + "".join(f"{e[round(q * (len(e) - 1))]:10.1e}" for q in (0, .1, .5, .9, 1)) + f"   {sum(middle / 3 <= v <= 3 * middle for v in e)} of {len(e)}")


def margin():
    """The second line's margin: every circuit at every `safe`, over `safe` 1 at the same tolerances, each a mean over the tolerances."""
    of = collections.defaultdict(lambda: collections.defaultdict(list))
    for n, d in found.items():
        for s, r in d.items():
            of[n][float(s.split()[0][1:])].append(r)
    kind = {n: next(iter(d.values()))["kind"] for n, d in found.items()}
    average = lambda rows, value: sum(map(value, rows)) / len(rows)
    share = {n: average(d[1.], lambda r: r["counts"][1] / (r["counts"][0] + r["counts"][1])) for n, d in of.items()}
    refusing = [n for n in of if share[n] > .05]
    print(f"{len(of)} circuits, {len(refusing)} refuse over 5% at the defaults; no error to read on: " + ", ".join(n for n in of if n in OUT or of[n][1.][0]["errors"] is None))
    for safe in sorted(of[refusing[0]], reverse=True)[1:]:
        work, error = {}, {}
        for n, d in of.items():
            if len(d[safe]) != len(d[1.]):
                continue
            work[n] = average(d[safe], lambda r: r["work"]) / average(d[1.], lambda r: r["work"])
            if n not in OUT and d[1.][0]["errors"]:
                error[n] = max(average(d[safe], lambda r: r["errors"][w][0]) / average(d[1.], lambda r: r["errors"][w][0]) for w in ("own", "line"))
        slow, worse = sorted((n for n in work if work[n] > 1.03), key=lambda n: -work[n]), sorted((n for n in error if error[n] > 1.02), key=lambda n: -error[n])
        print(f"\nsafe {safe}: work of those that refuse {mean([work[n] for n in refusing if n in work]):.3f} (0.90 asked), of the others {mean([work[n] for n in work if n not in refusing]):.3f}; their error {mean([error[n] for n in refusing if n in error]):.3f} and {mean([error[n] for n in error if n not in refusing]):.3f}")
        print(f"   over 1.03 of the work ({len(slow)}): " + ", ".join(f"{n} {work[n]:.2f}" for n in slow) + f"\n   over 1.02 of the error ({len(worse)}): " + ", ".join(f"{n} {error[n]:.2f}" for n in worse))
        print("   " + "; ".join(f"{n} {share[n]:.0%} to {average(of[n][safe], lambda r: r['counts'][1] / (r['counts'][0] + r['counts'][1])):.0%}, work {work[n]:.2f}, error {error[n]:.2f}" if n in error else f"{n} {share[n]:.0%}, work {work[n]:.2f}" for n in sorted(refusing, key=lambda n: -share[n]) if n in work))


def known():
    """The known grid: work, points and iterations at today's error over today's, the better of the two norms for each circuit."""
    of = collections.defaultdict(dict)
    for row in map(json.loads, open(sys.argv[2])):
        if "refused" not in row:
            of[row["circuit"]][row["grid"]] = row
            kinds[row["circuit"]] = row["kind"]
    print(f"{'circuit':20}{'kind':11}{'today':>7}{'work':>9}{'points':>9}{'it/step':>14}   over today's at today's error; > no grid was that good, < the shortest already is")
    works, points, bounds = {}, {}, collections.Counter()
    for n, d in of.items():
        if n in OUT:
            continue
        today, best = d.pop("today"), None
        for way in sorted({g.rsplit(" ", 1)[0] for g in d}):
            runs = [r for g, r in d.items() if g.rsplit(" ", 1)[0] == way and r["work"] > 0]
            if not runs:
                continue
            read = {what: [work_at(today["errors"][r][k], [(x["errors"][r][k], value(x)) for x in runs]) for r, k in READINGS] for what, value in (("work", lambda x: x["work"]), ("points", lambda x: x["counts"][0]))}
            mark = -1 if any(m < 0 for _, m in read["work"]) else max(read["work"])[1]
            one = (mark < 0, max(read["work"])[0] / today["work"], max(read["points"])[0] / today["counts"][0], mark, way)
            best = min(best, one) if best else one
        near = min((r for g, r in d.items() if g.rsplit(" ", 1)[0] == best[4] and r["work"] > 0), key=lambda r: abs(math.log(r["work"] / today["work"] / best[1])))
        print(f"{n:20}{kinds[n]:11}{today['counts'][0]:7}{best[1]:8.2f}{ {0: ' ', 1: '<', -1: '>'}[best[3]]}{best[2]:9.2f}{today['counts'][2] / sum(today['counts'][:2]):8.2f}{near['counts'][2] / sum(near['counts'][:2]):6.2f}   {best[4]}")
        works[n], points[n] = best[1], best[2]
        bounds[best[3]] += 1
    whole, each = by_kind(works)
    print(f"mean over kinds: work {whole:.2f}, points {by_kind(points)[0]:.2f} ({bounds[-1]} lower bounds, {bounds[1]} upper); work " + ", ".join(f"{k} {v:.2f}" for k, v in each.items()))


def guess():
    """The fourth line: the guess by three points over the guess by two, each a mean over the tolerances."""
    of = collections.defaultdict(lambda: collections.defaultdict(list))
    for n, d in found.items():
        for s, r in d.items():
            of[n][float(s.split()[0][1:])].append(r)
            kinds[n] = r["kind"]
    large = [n for n in of if n not in "adder_monte_carlo cell_corners pulse_train bus_32 latch strongarm_offset opamp_loop opamp_two_stage chain_analog crossing".split()]
    average = lambda rows, value: sum(map(value, rows)) / len(rows)
    print("other models than the build's, not run:", ", ".join(sorted({r["circuit"] for r in map(json.loads, open(sys.argv[2])) if "refused" in r})) or "none")
    for c in (1., .5):
        work = {n: average(d[c], lambda r: r["work"]) / average(d[0.], lambda r: r["work"]) for n, d in of.items()}
        rounds = {n: average(d[c], lambda r: r["counts"][2]) / average(d[0.], lambda r: r["counts"][2]) for n, d in of.items()}
        error = {n: max(average(d[c], lambda r: r["errors"][w][0]) / average(d[0.], lambda r: r["errors"][w][0]) for w in ("own", "line")) for n, d in of.items()}
        print(f"\ncurve {c:g}: work {mean([work[n] for n in large]):.3f} of {len(large)} of 600 and more (0.95 asked), {mean([work[n] for n in of if n not in large]):.3f} of the small; iterations {mean([rounds[n] for n in large]):.3f}")
        for word, value, most in (("work over 1.01", work, 1.01), ("error over 1.02", error, 1.02)):
            print(f"   {word}: " + (", ".join(f"{n} {value[n]:.3f}" for n in sorted(value, key=lambda n: -value[n]) if value[n] > most) or "none"))
        print("   " + "; ".join(f"{n} {work[n]:.3f}, {rounds[n]:.3f}, {error[n]:.3f}" for n in sorted(work, key=work.get)))


{"guess": guess, "held": held, "equal": equal, "setting": setting, "told": told, "margin": margin, "known": known}[sys.argv[1]]()
