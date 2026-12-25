#!/usr/bin/env python3
"""At one error, what do Newton's iterations cost with a model's marked partials and with complete ones?
Usage: python3 -I research/partials/steps.py <vs-driver with the marks> <vs-driver without> <scratch folder> [<ngspice>]
Six circuits of MESFETs and HEMTs at falling `trtol`; per circuit each way's curve of iterations over rms error, and the iterations each needs
for the error that the marks have at `trtol` 7. An rms over time is mostly lateness, so beside it each way's own: a ring's period and a
chain's edges against the careful run's, and the swing. ngspice 47 solves the `loaded` chain wrongly (its HFET1 keeps the flag of a reversed
channel for every transistor after it), so give its head there. The reference is the first driver's own run at `reltol` 1e-6 and `trtol` 1."""
import bisect
import math
import os
import re
import subprocess
import sys

INVERTER = "rd=60 rs=60 m=2.57 lambda=0.17 vs=1.5e5 mu=0.385 eta=1.32 sigma0=0.04 vsigma=0.1 vsigmat=0.3 js1s=1e-12 js1d=1e-12 nmax=6e15"
CARDS = {
    "mesa": ("l=0.7e-6 w=20e-6", "n=1.44 rd=20 rs=20 vs=1.9e5 mu=0.25 d=1e-7 vto=0.15 m=2 lambda=0.15 sigma0=0.02 vsigmat=0.5"),
    "hfet1": ("l=1e-6 w=10e-6", INVERTER + " vto=0.3"),
    "hfet2": ("l=1e-6 w=10e-6", INVERTER.replace("js1s=1e-12 js1d=1e-12", "js=1e-12") + " vto=0.3"),
}
TYPES = {"mesa": "nmf level=2", "hfet1": "nhfet level=5", "hfet2": "nhfet level=6"}
CIRCUITS = [("mesa", "ring", 11), ("mesa", "chain", 10), ("hfet1", "chain", 10), ("hfet2", "chain", 10), ("hfet2", "ring", 11), ("hfet1", "loaded", 200)]
TRTOL = [7, 5, 3.5, 2.5, 1.8, 1.3, 1]
FINE = ["accuracy.reltol=1e-6", "accuracy.vntol=1e-9", "accuracy.abstol=1e-15", "accuracy.chgtol=1e-18", "accuracy.trtol=1"]
EDGE = [0, 0, 1e-9, 0, 1.005e-9, 0.8, 2.5e-9, 0.8, 2.52e-9, 0, 4e-9, 0]
PUSH = [0, 0, 2e-10, 0, 3e-10, 0.1, 4e-10, 0]
LOADED = [0, 0, 1e-9, 0, 1.005e-9, 1, 2e-9, 1]


def end(shape):
    return 3e-9 if shape == "loaded" else 5e-9


def ours(model, shape, count):
    geometry, parameters = CARDS[model]
    lines = ["node vdd"] + [f"node n{k}" for k in range(count + 1)] + [f"card c0 {model} {count} geometry {geometry} parameters {parameters}"]
    if shape == "loaded":  # ngspice's own inverter, tests/hfet/inverter.cir: a transistor above and one below
        lines += [f"card c1 {model} {count} geometry {geometry} parameters {parameters.replace('vto=0.3', 'vto=-0.3')}", "vdc vdd 0 2", "vpwl n0 0 " + " ".join(map(str, LOADED))]
        for k in range(count):
            lines += [f"x c1 1 vdd n{k + 1} n{k + 1}", f"x c0 1 n{k + 1} n{k} 0"]
    else:
        lines += ["vdc vdd 0 1.6", f"vpwl n0 n{count} " + " ".join(map(str, PUSH)) if shape == "ring" else "vpwl n0 0 " + " ".join(map(str, EDGE))]
        for k in range(count):
            lines += [f"x c0 1 n{k + 1} n{k} 0", f"r vdd n{k + 1} 3000", f"c n{k + 1} 0 5e-15"]
    return "\n".join(lines + [f"tran 1e-11 {end(shape)}", f"watch n1 n5 n{count}"]) + "\n"


def theirs(model, shape, count, data):
    geometry, parameters = CARDS[model]
    pwl = lambda given: "pwl(" + " ".join(map(str, given)) + ")"
    lines = ["* steps.py", f".model x {TYPES[model]} {parameters}"]
    if shape == "loaded":
        lines += [f".model y {TYPES[model]} {parameters.replace('vto=0.3', 'vto=-0.3')}", "vdd vdd 0 2", f"vin n0 0 {pwl(LOADED)}"]
        for k in range(count):
            lines += [f"zu{k} vdd n{k + 1} n{k + 1} y {geometry}", f"zd{k} n{k + 1} n{k} 0 x {geometry}"]
    else:
        lines += ["vdd vdd 0 1.6", f"vk n0 n{count} {pwl(PUSH)}" if shape == "ring" else f"vin n0 0 {pwl(EDGE)}"]
        for k in range(count):
            lines += [f"z{k} n{k + 1} n{k} 0 x {geometry}", f"r{k} vdd n{k + 1} 3000", f"c{k} n{k + 1} 0 5f"]
    control = [".options klu", ".control", "set wr_singlescale", "option numdgt=15", f"tran 10p {end(shape)}", f"wrdata {data} v(n1) v(n5) v(n{count})", "rusage totiter", "quit", ".endc", ".end"]
    return "\n".join(lines + control) + "\n"


def run(driver, text, options, scratch):
    deck, out = scratch + "/steps.txt", scratch + "/steps.out"
    open(deck, "w").write(text)
    if os.path.exists(out):
        os.unlink(out)
    said = subprocess.run([driver, deck, out, "workers=1", "repeats=1", *options], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=300)
    if not os.path.exists(out):
        sys.exit(said.stderr[-400:])
    told = open(out).read()
    status = re.search(r"^status (.*)$", told, re.M)[1]
    accepted, rejected, iterations = map(int, re.search(r"steps accepted (\d+) rejected (\d+) iterations (\d+)", told).groups())
    return status, accepted, rejected, iterations, [list(map(float, line.split()[1:])) for line in told.splitlines() if line.startswith("row")]


def rms(rows, fine, until):
    """Over 2,000 equal times and every watched node, straight between points."""
    def at(points, times, time):
        k = min(max(bisect.bisect_right(times, time), 1), len(times) - 1)
        part = (time - times[k - 1]) / (times[k] - times[k - 1])
        return [a + (b - a) * part for a, b in zip(points[k - 1][1:], points[k][1:])]
    ours_at, fine_at = [row[0] for row in rows], [row[0] for row in fine]
    pairs = [(a - b) ** 2 for k in range(1, 2001) for a, b in zip(at(rows, ours_at, until * k / 2000), at(fine, fine_at, until * k / 2000))]
    return math.sqrt(sum(pairs) / len(pairs))


def timing(rows, shape, until):
    """Swing, and what is late: a ring's period, or the times of a chain's edges, of a node every run moves; seconds."""
    column = 2 if shape == "loaded" else 3  # the 200th inverter has not switched when the run ends
    seen = [(row[0], row[column]) for row in rows if shape != "ring" or row[0] >= 0.4 * until]
    low, high = min(volts for _, volts in seen), max(volts for _, volts in seen)
    middle = (low + high) / 2
    crossed = [(a + (b - a) * (middle - x) / (y - x), y > x) for (a, x), (b, y) in zip(seen, seen[1:]) if (x - middle) * (y - middle) < 0]
    if shape != "ring":
        return high - low, [time for time, _ in crossed]
    rises = [time for time, rising in crossed if rising]
    return high - low, [(rises[-1] - rises[0]) / (len(rises) - 1)]


def against(name, rows, careful, shape, until):
    """`rows`' swing and times beside the careful run's, as text."""
    swing, times = timing(rows, shape, until)
    known, wanted = timing(careful, shape, until)
    if shape == "ring":
        late = f"period {(times[0] / wanted[0] - 1) * 100:+.3f}%"
    else:
        late = "edges late by " + " ".join(f"{(a - b) * 1e12:+.2f}" for a, b in zip(times, wanted)) + " ps"
    return f"  {name}: {late}, swing {(swing / known - 1) * 100:+.2f}%"


def needed(curve, error):
    """Iterations for `error` on a curve of (iterations, error), its cheapest crossing; None where it never gets there."""
    best = None
    for (a, x), (b, y) in zip(curve, curve[1:]):
        if min(x, y) <= error <= max(x, y) and x != y:
            part = math.log(error / x) / math.log(y / x)
            found = math.exp(math.log(a) + part * math.log(b / a))
            best = found if best is None else min(best, found)
    return min([best] * (best is not None) + [i for i, e in curve if e <= error], default=None)


def main():
    marked, whole, scratch = sys.argv[1:4]
    ratios = []
    for model, shape, count in CIRCUITS:
        text = ours(model, shape, count)
        fine = run(marked, text, FINE, scratch)
        curves = {}
        for name, driver in (("marks", marked), ("whole", whole)):
            curves[name] = []
            for trtol in TRTOL:
                status, accepted, rejected, iterations, rows = run(driver, text, [f"accuracy.trtol={trtol}"], scratch)
                if trtol == TRTOL[0]:
                    print(against(name, rows, fine[4], shape, end(shape)))
                curves[name].append((iterations, rms(rows, fine[4], end(shape))))
                print(f"{model}\t{shape}\t{name}\ttrtol {trtol}\t{status}\t{accepted}+{rejected}\t{iterations}\t{curves[name][-1][1]:.5f}", flush=True)
        told = ""
        if len(sys.argv) > 4:
            data = scratch + "/steps.data"
            open(scratch + "/steps.cir", "w").write(theirs(model, shape, count, data))
            said = subprocess.run([sys.argv[4], "-b", scratch + "/steps.cir"], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=120).stdout
            rows = [list(map(float, line.split())) for line in open(data)]
            theirs_swing, swing = timing(rows, shape, end(shape))[0], timing(fine[4], shape, end(shape))[0]
            if not 0.5 < theirs_swing / swing < 2:
                sys.exit(f"{model} {shape}: ngspice swings {theirs_swing:.3g} V where the careful run swings {swing:.3g}: another release?")
            print(against("ngspice", rows, fine[4], shape, end(shape)))
            os.unlink(data)
            error = rms(rows, fine[4], end(shape))
            told = f"; ngspice {error:.5f} in {re.search(r'iterations = (\d+)', said)[1]}, whole at 7 is {curves['whole'][0][1] / error:.3f} of its error"
        today = curves["marks"][0]
        each = {name: needed(curve, today[1]) for name, curve in curves.items()}
        ratio = each["whole"] / each["marks"] if each["whole"] else math.inf
        ratios.append(ratio)
        print(f"= {model} {shape}: for the error {today[1]:.5f} the marks need {each['marks']:.0f} iterations and complete partials {each['whole'] and round(each['whole'])}: {ratio:.3f}{told}", flush=True)
    print(f"geometric mean {math.exp(sum(map(math.log, ratios)) / len(ratios)):.3f}, largest {max(ratios):.3f}")


main()
