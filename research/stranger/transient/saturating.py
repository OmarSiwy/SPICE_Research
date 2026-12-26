"""Operating points of amplifiers that saturate, with a capacitor from their output back to an input that nothing else holds: drawn, the truth by bisection.
OURS=<circuit-spice> [BEFORE=<circuit-spice of main>] saturating.py [how many, 1500]     a minute
The circuits: one or two such stages in a row, each a formula with flat ends (tanh, atan, a logistic curve, limits of `min` and `max`), as volts or as a current into a load, its gain 0.3 to 1e6,
its swing 0.5 to 30 V about any middle; capacitors of 1 fF to 1 uF from the input to the output, to ground and to a source, some behind a resistor of their own.
The truth: at rest no current flows through a capacitor, and the input has the charge it has with everything at 0 V, none: cf (o - g) + cs (s - g) = ci g. A falling curve meets that line once. Of a
rising one, three stages in ten, every crossing is a point, and the nearest counts. Every fifth circuit has a current into the input: no point, and `.op` must say so.
26 December 2026, `sprack`: from a gain of 3 up such a stage had no operating point on main, for its flat ends throw Newton from one to the other (DECISIONS C19).
Exit 1: a wrong point, a point for a circuit that has none, or no point where BEFORE has the right one."""
import collections, math, os, random, sys
from concurrent.futures import ThreadPoolExecutor
from islands import run

# The logistic one is kept from overflowing its exponential, where a formula's slope is not a number: that needs no island to fail.
CURVES = {
    "tanh": ("tanh({})", math.tanh),
    "atan": ("(0.636619772367581*atan({}))", lambda x: math.atan(x) * 0.636619772367581),
    "logistic": ("(2/(1+exp(min(600,-2*({}))))-1)", lambda x: 2 / (1 + math.exp(-2 * x)) - 1 if x > -300 else -1.0),
    "limits": ("min(1,max(-1,{}))", lambda x: min(1.0, max(-1.0, x))),
}


def draw(seed):
    """The cards and, by input, the volts it may stand at; or nothing where there is no point."""
    r = random.Random(f"saturating {seed}")
    cards, points, driven = "", {}, None
    for k in range(r.choice((1, 1, 2))):
        text, curve = CURVES[r.choice(sorted(CURVES))]
        middle, swing, center = r.uniform(-5, 5), 10 ** r.uniform(-0.3, 1.5), r.uniform(-3, 3)
        steep = 10 ** r.uniform(-0.5, 6) / swing * r.choice((-1, -1, -1, -1, -1, -1, -1, 1, 1, 1))
        middle, swing, center, steep = (float(f"{value:.4g}") for value in (middle, swing, center, steep))
        cf, ci, cs = (float(f"{10 ** r.uniform(-15, -6):.3g}") for _ in range(3))
        volts = float(f"{r.uniform(-10, 10):.3g}") if driven is None else driven[1]
        near = f"s{k}" if driven is None else driven[0]
        formula = f"{middle!r}+{swing!r}*{text.format(f'{steep!r}*(v(g{k})-({center!r}))')}"
        cards += f"vs{k} {near} 0 {volts!r}\n" if driven is None else ""
        if r.random() < 0.3:
            load = float(f"{10 ** r.uniform(0, 6):.3g}")
            cards += f"b{k} 0 o{k} i=({formula})/{load!r}\nrl{k} o{k} 0 {load!r}\n"
        else:
            cards += f"b{k} o{k} 0 v={formula}\n"
        inner = f"g{k}"
        if r.random() < 0.3:
            inner = f"h{k}"
            cards += f"rg{k} g{k} h{k} {10 ** r.uniform(-1, 6):.3g}\n"
        cards += f"cf{k} o{k} {inner} {cf!r}\nci{k} g{k} 0 {ci!r}\ncs{k} {near} {inner} {cs!r}\n"
        above = lambda g: cf * (middle + swing * curve(steep * (g - center)) - g) + cs * (volts - g) - ci * g
        ends = [(cf * (middle + sign * swing) + cs * volts) / (cf + cs + ci) + sign * 1e-9 for sign in (-1, 1)]
        # Between its ends the curve less the line turns twice at most: it is convex on one side of the center and concave on the other.
        marks = {*ends}
        for end, sign in zip(ends, (-1, 1) if steep > 0 else (1, -1)):
            low, high = min(end, center), max(end, center)
            if not ends[0] < center < ends[1]:
                low, high, sign = *ends, 1 if (center < ends[0]) == (steep > 0) else -1
            for _ in range(300):
                third = (high - low) / 3
                low, high = (low + third, high) if sign * above(low + third) < sign * above(high - third) else (low, high - third)
            marks.add(low)
        marks = sorted(marks)
        roots = [g for g in marks if above(g) == 0]
        for low, high in zip(marks, marks[1:]):
            if above(low) * above(high) < 0:
                sign = above(low)
                for _ in range(200):
                    half = 0.5 * (low + high)
                    low, high = (half, high) if above(half) * sign > 0 else (low, half)
                roots.append(low)
        points[f"g{k}"] = roots
        level = ((cf + cs + ci) * roots[0] - cs * volts) / cf
        driven = (f"o{k}", level)
        if steep > 0:
            break  # what a stage behind it is fed depends on which of its points it has
    if seed % 5 == 4:
        cards += f"ii 0 g0 {10 ** r.uniform(-9, -3):.3g}\n"
        return cards, None
    return cards, points


def judged(program, cards, points):
    """What a program makes of it, and the input that is off."""
    told = run(program, cards, ".op", False)
    if points is None:
        return ("refused" if told is None else "TOLD"), ""
    if told is None:
        return "no point", ""
    for node, roots in points.items():
        volts = told[node][0]
        if min(abs(volts - root) / (2e-3 * abs(root) + 1e-5) for root in roots) > 1:
            return "WRONG", f"v({node}) {volts:.6g} for {', '.join(f'{root:.6g}' for root in roots)}"
    return "right", ""


def main():
    programs = {who: os.environ[who] for who in ("OURS", "BEFORE") if who in os.environ}
    seeds = range(int(sys.argv[1]) if len(sys.argv) > 1 else 1500)

    def ask(seed):
        cards, points = draw(seed)
        return seed, cards, points, {who: judged(program, cards, points) for who, program in programs.items()}
    faults, table = 0, collections.defaultdict(collections.Counter)
    with ThreadPoolExecutor(5) as pool:
        for seed, cards, points, said in pool.map(ask, seeds):
            for who, (what, _) in said.items():
                table["no point" if points is None else "a point", who][what] += 1
            ours, before = said["OURS"][0], said.get("BEFORE", ("-",))[0]
            if ours in ("WRONG", "TOLD") or ours != "right" == before:
                faults += 1
                if faults <= 20:
                    print(f"FAULT {seed}: " + ", ".join(f"{who} {what} {where}" for who, (what, where) in said.items()))
    for (kind, who), counts in sorted(table.items()):
        print(f"{kind:9} {who:7} " + ", ".join(f"{number} {what}" for what, number in counts.most_common()))
    print(f"{faults} faults in {len(seeds)} circuits")
    return faults > 0


if __name__ == "__main__":
    sys.exit(main())
