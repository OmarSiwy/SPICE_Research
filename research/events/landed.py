#!/usr/bin/env python3
"""Does a step that is sent to a switch's level end there: drawn circuits with switches, each against a careful run (docs/DECISIONS.md T26).

    python3 -I landed.py oscillators <circuit-spice of the careful runs> <name>=<circuit-spice>... [count=300] [seed=1] [ngspice=<ngspice 47>] [show]
    python3 -I landed.py converters <circuit-spice of the careful runs> <name>=<circuit-spice>... [count=100] [seed=1] [show]

*oscillators:* relaxation oscillators in nine kinds, by `sw` and `csw`, with hysteresis and without, `uic`. Drawn are the on-resistance, 0.1 ohm to 10 kohm, the
capacitor, the points of a turn, 50 to 500, and the time constant of the discharge, a thousandth of the longest step to a hundred of it, in equal shares of its
logarithm. Each is made so that by hand it must swing. Judged is the mean period of the last turns: by its closed form, where the kind has one, else by two
careful runs that agree within 0.02%, and by ngspice's own two where it is named.
*converters:* step-down and step-up converters by a clock and by their own ripple, sample and hold circuits, multiplexers, a doubler by switches. Judged are the
volts of the output: the rms of the distance over 20,000 equal times, over the swing of the careful run; for one that times itself the mean output and the period.
"""
import bisect
import concurrent.futures
import math
import os
import random
import sys
import tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "ring_start"))
from formulas import period, run  # noqa: E402

CAREFUL = ".options reltol=1e-6 vntol=1e-9 abstol=1e-15 chgtol=1e-18\n"
KINDS = ("rc", "top", "timer", "current", "ring", "pump", "delay", "beside", "coil")


def log(draw, low, high):
    return 10 ** draw.uniform(math.log10(low), math.log10(high))


def turn(ohms, farads, goal, begin, end):
    """The time of a capacitor that goes toward `goal` over `ohms`, from `begin` to `end`."""
    return ohms * farads * math.log((begin - goal) / (end - goal))


def drawn(draw, kind):
    """The cards, the node to look at, the longest step, about the period, and the period by hand or None."""
    while True:
        on, c, points, x = log(draw, 0.1, 1e4), log(draw, 1e-11, 1e-6), log(draw, 50, 500), log(draw, 1e-3, 1e2)
        v, low, high = draw.choice([3.3, 5, 9, 12]), draw.uniform(0.15, 0.45), draw.uniform(0.5, 0.8)
        low, high = low * v, high * v
        step = on * c / x
        slow = points * step / c / math.log((v - low) / (v - high))
        model = f"vt={(low + high) / 2:.9g} vh={(high - low) / 2:.9g} ron={on:.9g} roff=1e15"
        if slow * low < 3 * on * v:
            continue
        if kind == "rc":
            goal, both = v * on / (slow + on), slow * on / (slow + on)
            exact = turn(slow, c, v, low, high) + turn(both, c, goal, high, low)
            return f"v1 in 0 {v}\nr1 in c {slow:.9g}\nc1 c 0 {c:.9g}\ns1 c 0 c 0 sm\n.model sm sw({model})\n", "c", step, exact, exact
        if kind == "top":  # emptied slowly and filled through the switch
            goal, both = v * slow / (slow + on), slow * on / (slow + on)
            low, high = v - high, v - low
            if high > 0.95 * goal:
                continue
            exact = turn(slow, c, 0, high, low) + turn(both, c, goal, low, high)
            return (f"v1 in 0 {v}\nr1 c 0 {slow:.9g}\nc1 c 0 {c:.9g}\ns1 in c 0 c sm\n.model sm sw(vt={-(low + high) / 2:.9g} vh={(high - low) / 2:.9g} ron={on:.9g} roff=1e15)\n"
                    f".ic v(c)={high:.6g}\n"), "c", step, exact, exact
        if kind == "timer":  # emptied over a resistor as large as the switch
            behind = on * draw.uniform(0.2, 2)
            goal, both = v * on / (slow + on), behind + slow * on / (slow + on)
            exact = turn(slow + behind, c, v, low, high) + turn(both, c, goal, high, low)
            return f"v1 in 0 {v}\nra in d {slow:.9g}\nrb d c {behind:.9g}\nc1 c 0 {c:.9g}\ns1 d 0 c 0 sm\n.model sm sw({model})\n", "c", step, exact, exact
        if kind == "current":  # the switch is turned by the current of a resistor beside the capacitor
            feel = slow * draw.uniform(5, 20)
            goal, both = v * feel / (slow + feel), slow * feel / (slow + feel)
            if goal < 1.1 * high:
                continue
            closed = both * on / (both + on)
            exact = turn(both, c, goal, low, high) + turn(closed, c, goal * on / (both + on), high, low)
            return (f"v1 in 0 {v}\nr1 in c {slow:.9g}\nc1 c 0 {c:.9g}\nrs c d {feel:.9g}\nvs d 0 0\nw1 c 0 vs wm\n"
                    f".model wm csw(it={(low + high) / 2 / feel:.9g} ih={(high - low) / 2 / feel:.9g} ron={on:.9g} roff=1e15)\n"), "c", step, exact, exact
        if kind == "ring":  # no hysteresis: three stages, one level
            level, cards = draw.uniform(0.3, 0.6) * v, ""
            slow = points * step / c / 3
            if slow * level < 5 * on * v:
                continue
            for k in range(3):
                cards += f"r{k} in n{k} {slow * draw.uniform(0.8, 1.25):.6g}\nc{k} n{k} 0 {c * draw.uniform(0.8, 1.25):.6g}\ns{k} n{k} 0 n{(k + 2) % 3} 0 sm\n"
            return f"v1 in 0 {v}\n{cards}.model sm sw(vt={level:.6g} vh=0 ron={on:.6g} roff=1e15)\n", "n0", step, 4 * slow * c, None
        if kind == "pump":  # emptied into a second capacitor, which leaks
            other, leak = c * draw.uniform(3, 10), slow * draw.uniform(0.02, 0.06)
            if leak < 3 * on:
                continue
            return (f"v1 in 0 {v}\nr1 in c {slow:.6g}\nc1 c 0 {c:.6g}\ns1 c d c 0 sm\nc2 d 0 {other:.6g}\nr2 d 0 {leak:.6g}\n.model sm sw({model})\n"), "c", step, points * step, None
        if kind == "delay":  # the control follows the capacitor a little late
            late = 10 * on
            return (f"v1 in 0 {v}\nr1 in c {slow:.6g}\nc1 c 0 {c:.6g}\nr2 c f {late:.6g}\nc2 f 0 {c * draw.uniform(0.02, 0.5):.6g}\ns1 c 0 f 0 sm\n"
                    f".model sm sw({model})\n"), "f", step, points * step, None
        if kind == "beside":  # two of them on one source, each with its own levels
            goal, both = v * on / (slow + on), slow * on / (slow + on)
            exact = turn(slow, c, v, low, high) + turn(both, c, goal, high, low)
            a, b = draw.uniform(0.1, 0.4) * v, draw.uniform(0.5, 0.85) * v
            return (f"v1 in 0 {v}\nr1 in c {slow:.9g}\nc1 c 0 {c:.9g}\ns1 c 0 c 0 sm\nr2 in d {slow * draw.uniform(0.3, 3):.6g}\nc2 d 0 {c:.6g}\ns2 d 0 d 0 sn\n"
                    f".model sm sw({model})\n.model sn sw(vt={(a + b) / 2:.6g} vh={(b - a) / 2:.6g} ron={on:.6g} roff=1e15)\n"), "c", step, exact, exact
        # A coil that a switch shorts at its own current; its current falls over what it is wound of.
        wound = on * draw.uniform(30, 100)
        feed = wound * draw.uniform(0.5, 5)
        high, low = draw.uniform(0.5, 0.8) * v / (wound + feed), draw.uniform(0.15, 0.45) * v / (wound + feed)
        henry = points * step * (wound + feed) / 3
        return (f"v1 in 0 {v}\nr1 in a {feed:.6g}\nl1 a b {henry:.6g}\nr2 b d {wound:.6g}\nvs d 0 0\nw1 a 0 vs wm\n"
                f".model wm csw(it={(low + high) / 2:.6g} ih={(high - low) / 2:.6g} ron={on:.6g} roff=1e9)\n"), "b", step, points * step, None


def converter(draw, kind):
    """The cards, the node to look at, the longest step, the end, and whether it times itself."""
    f, v = log(draw, 2e4, 2e6), draw.choice([5, 9, 12, 24])
    t, on = 1 / f, log(draw, 0.01, 1)
    edge, duty, load = t / draw.choice([50, 200, 1000]), draw.uniform(0.25, 0.7), log(draw, 2, 50)
    points = log(draw, 50, 400)
    clock = f"vg g 0 pulse(0 5 0 {edge:.4g} {edge:.4g} {duty * t:.4g} {t:.6g})\n"
    sm = f".model sm sw(vt=2.5 vh={draw.choice([0, 0.2, 1])} ron={on:.3g} roff=1e7)\n"
    if kind == "down":
        henry = load * t * draw.uniform(0.3, 3)
        return f"v1 in 0 {v}\n{clock}s1 in sw g 0 sm\nd1 0 sw dm\nl1 sw out {henry:.4g}\nc1 out x {10 * t / load:.4g}\nrx x 0 {0.01 * load:.3g}\nr1 out 0 {load:.4g}\n{sm}.model dm d(is=1e-9 rs=0.01 cjo=50p)\n", "out", t / points, 25 * t, False
    if kind == "up":
        henry = load * t * draw.uniform(0.1, 0.5)
        return f"v1 in 0 {v}\n{clock}l1 in sw {henry:.4g}\ns1 sw 0 g 0 sm\nd1 sw out dm\nc1 out 0 {10 * t / load:.4g}\nr1 out 0 {load:.4g}\n{sm}.model dm d(is=1e-9 rs=0.01 cjo=50p)\n", "out", t / points, 25 * t, False
    if kind == "self":
        henry, out = load * t * 0.5, draw.uniform(0.3, 0.6) * v
        farads, rx = 20 * t / load, draw.uniform(0.01, 0.05) * load
        return (f"v1 in 0 {v}\ns1 in sw r out sm\nd1 0 sw dm\nl1 sw out {henry:.4g}\nc1 out x {farads:.4g}\nrx x 0 {rx:.3g}\nr1 out 0 {load:.4g}\nvr r 0 {out:.4g}\n"
                f".model sm sw(vt=0 vh={draw.uniform(0.002, 0.02) * out:.4g} ron={on:.3g} roff=1e7)\n.model dm d(is=1e-9 rs=0.01)\n"), "out", t / points, 60 * t, True
    if kind == "hold":
        on, c = log(draw, 1, 1e4), log(draw, 1e-13, 1e-8)
        return (f"v1 in 0 sin({v / 2} {v / 2} {f / draw.uniform(8, 20):.5g})\nr1 in a {on / 10:.4g}\n{clock}s1 a h g 0 sm\nc1 h 0 {c:.4g}\nr2 h 0 {100 * t / c:.4g}\n"
                f".model sm sw(vt=2.5 vh={draw.choice([0, 0.2, 1])} ron={on:.4g} roff=1e12)\n"), "h", t / points, 20 * t, False
    if kind == "choose":
        on, c = log(draw, 1, 1e4), log(draw, 1e-13, 1e-9)
        return (f"va a 0 sin(1 1 {f / 5:.5g})\nvb b 0 {v / 3:.4g}\nvc d 0 sin(0 2 {f / 9:.5g})\n{clock}vh k 0 pulse(0 5 {t / 3:.4g} {edge:.4g} {edge:.4g} {1.2 * t:.4g} {2 * t:.6g})\n"
                f"s1 a m g 0 sm\ns2 b m 0 g sn\ns3 d m k 0 sm\nc1 m 0 {c:.4g}\nr1 m 0 {50 * on:.4g}\n"
                f".model sm sw(vt=2.5 vh={draw.choice([0, 0.2, 1])} ron={on:.4g} roff=1e10)\n.model sn sw(vt=-2.5 vh=0 ron={on:.4g} roff=1e10)\n"), "m", t / points, 20 * t, False
    on, c = log(draw, 0.1, 100), log(draw, 1e-9, 1e-6)
    return (f"v1 in 0 {v}\n{clock}s1 in p g 0 sm\ns2 n 0 g 0 sm\ns3 in n 0 g sn\ns4 p out 0 g sn\nc1 p n {c:.4g}\nc2 out 0 {3 * c:.4g}\nr1 out 0 {30 * t / c:.4g}\nr2 n 0 1e7\nr3 p 0 1e7\n"
            f".model sm sw(vt=2.6 vh={draw.choice([0, 0.1])} ron={on:.3g} roff=1e8)\n.model sn sw(vt=-2.4 vh={draw.choice([0, 0.1])} ron={on:.3g} roff=1e8)\n"), "out", t / points, 30 * t, False


CONVERTERS = ("down", "up", "self", "hold", "choose", "double")


def asked(cards, node, step, end, finer=0):
    """A run as it is typed, or `finer` times as fine in its step and its tolerances."""
    return f"{cards}{CAREFUL.replace('1e-6', f'{1e-5 / finer:.1e}') if finer else ''}.tran {step / max(finer, 1):.6g} {end:.6g} 0 {step / max(finer, 1):.6g} uic\n.print tran v({node})\n"


def oscillates(case, careful, others, theirs):
    kind, (cards, node, step, about, exact) = case
    end = 14 * about
    with tempfile.TemporaryDirectory() as folder:
        def of(program, finer, ngspice=False):
            text = asked(cards, node, step, end, finer)
            wave = run(program, text.split(".print")[0] if ngspice else text, folder, "x", [f"v({node})"] if ngspice else False)
            return period(wave[0], node) if wave and wave[0][-1][0] > 0.999 * end else None
        truth, judges = exact, [of(careful, finer) for finer in ((10,) if exact else (10, 40))] + ([of(theirs, finer, True) for finer in (10, 40)] if theirs else [])
        if not exact and None not in judges[:2] and abs(judges[0] / judges[1] - 1) < 2e-4:
            truth = judges[1]
        return kind, asked(cards, node, step, end), truth, judges, [of(program, 0) for program in others]


def sampled(rows, column, end, count=20000):
    times, out = [row[0] for row in rows], []
    for k in range(count):
        t = end * (k + 0.5) / count
        i = min(max(bisect.bisect_right(times, t), 1), len(rows) - 1)
        a, b = rows[i - 1], rows[i]
        out.append(a[column] + (b[column] - a[column]) * ((t - a[0]) / (b[0] - a[0]) if b[0] > a[0] else 1))
    return out


def rises(rows, column, middle, band):
    """The mean distance of the rises through `middle`, each after a stay `band` below it."""
    found, armed = [], False
    for a, b in zip(rows, rows[1:]):
        armed = armed or a[column] < middle - band
        if armed and a[column] < middle <= b[column]:
            found.append(a[0] + (b[0] - a[0]) * (middle - a[column]) / (b[column] - a[column]))
            armed = False
    return (found[-1] - found[0]) / (len(found) - 1) if len(found) > 2 else None


def switches(case, careful, others):
    kind, (cards, node, step, end, itself) = case
    with tempfile.TemporaryDirectory() as folder:
        def of(program, finer):
            wave = run(program, asked(cards, node, step, end, finer), folder, "x")
            if not wave or wave[0][-1][0] < 0.999 * end:
                return None
            column = wave[0][0].index(f"v({node})")
            if not itself:
                return sampled(wave[0][1:], column, end)
            rows = [row for row in wave[0][1:] if row[0] > end / 2]
            late = sampled(rows, column, end)[10000:]
            middle = sum(late) / len(late)
            return [middle, rises(rows, column, middle, 0.1 * (max(late) - min(late)))]

        def apart(one, other):
            if one is None or other is None:
                return None
            if itself:
                return max(abs(a / b - 1) if a and b else 1 for a, b in zip(one, other))
            return math.sqrt(sum((a - b) ** 2 for a, b in zip(one, other)) / len(one)) / (max(other) - min(other))
        rough, truth = of(careful, 10), of(careful, 40)
        return kind, asked(cards, node, step, end), apart(rough, truth), [apart(of(program, 0), truth) for program in others]


def main():
    words = [word for word in sys.argv[1:] if "=" not in word]
    named = [word.split("=", 1) for word in sys.argv[1:] if "=" in word]
    options = {name: value for name, value in named if name in ("count", "seed", "ngspice")}
    others = [(name, value) for name, value in named if name not in options]
    what, careful, draw = words[0], words[1], random.Random(int(options.get("seed", 1)))
    programs = [value for _, value in others]
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        if what == "oscillators":
            cases = [(KINDS[k % len(KINDS)], drawn(draw, KINDS[k % len(KINDS)])) for k in range(int(options.get("count", 300)))]
            told = list(pool.map(lambda case: oscillates(case, careful, programs, options.get("ngspice")), cases))
            errors = [[abs(one / truth - 1) if one and truth else None for one in found] for _, _, truth, _, found in told]
            print(len(told), "drawn;", sum(truth is None for _, _, truth, _, _ in told), "without a judge;",
                  "the careful runs are off the closed form, or each other, by at most", "%.1e" % max((abs(judges[0] / truth - 1) for _, _, truth, judges, _ in told if truth and judges[0]), default=0))
            blurs = [max(1e-6, abs(judges[0] / truth - 1) if judges[0] and truth else 0) for _, _, truth, judges, _ in told]
        else:
            cases = [(CONVERTERS[k % len(CONVERTERS)], converter(draw, CONVERTERS[k % len(CONVERTERS)])) for k in range(int(options.get("count", 100)))]
            told = list(pool.map(lambda case: switches(case, careful, programs), cases))
            errors = [found for *_, found in told]
            print(len(told), "drawn;", sum(far is None for _, _, far, _ in told), "without a judge; the two careful runs are apart by at most", "%.1e" % max((far for _, _, far, _ in told if far), default=0))
            blurs = [max(1e-6, far or 0) for _, _, far, _ in told]
    limit = 0.01
    for at, (name, _) in enumerate(others):
        own = [row[at] for row in errors]
        seen = sorted(far for far in own if far is not None)
        print(f"{name:12s} {len(seen)} run; off by over 0.1, 1, 5, 20%: {[sum(far > q for far in seen) for q in (1e-3, 1e-2, 5e-2, 0.2)]}; the median {seen[len(seen) // 2]:.1e}, the worst {seen[-1]:.1e}", end="")
        if at:
            pairs = [(row[0], row[at], blur) for row, blur in zip(errors, blurs)]
            print(f"; lost {sum(a is not None and b is None for a, b, _ in pairs)}, out of 1% that were within {sum(a is not None and b is not None and a <= limit < b for a, b, _ in pairs)},"
                  f" further by over a tenth and what the judge can tell {sum(a is not None and b is not None and b > 1.1 * a + blur for a, b, blur in pairs)}, nearer so {sum(a is not None and b is not None and a > 1.1 * b + blur for a, b, blur in pairs)}", end="")
        print()
    if "show" in words:
        for (kind, text, truth, *_), row, blur in zip(told, errors, blurs):
            if max((far if far is not None else 9 for far in row), default=0) > limit or len(row) > 1 and None not in row and any(far > 1.1 * row[0] + blur for far in row[1:]):
                print(f"-- {kind} {truth} {blur:.1e} {row}\n{text}", end="")


if __name__ == "__main__":
    main()
