#!/usr/bin/env python3
"""hb-grow on circuits drawn at random: python3 -I drawn.py <program> <how many> [seed]. Each: today's answer, the short way's, and the equations solved with four times
the harmonics asked (64 at least) and `reltol` 1e-9. Tells every answer of the short way that is over 1e-6 of a swing further off than today's, every one lost, and every one
over 0.1% off where today's was told and it is not. Ends with counts by kind."""
import collections
import concurrent.futures
import os
import random
import re
import sys

sys.argv, given = sys.argv[:1] + [sys.argv[1], "X=1", "no deck has this name"], sys.argv
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import growth  # noqa: E402
import judges  # noqa: E402

NMOS = ".model n nmos level=54 version=4.8 toxe=1.8e-9 vth0=0.35 u0=0.03 k1=0.5\n"
LEVEL1 = ".model n1 nmos level=1 vto=0.5 kp=200u lambda=0.05 cgso=0.2n cgdo=0.2n\n"
NPN = ".model q npn is=1e-16 bf=100 rb=50 cje=20f cjc=10f tf=5p\n"


def draw(dice):
    kind = dice.choice(["stage", "stage", "level1", "bipolar", "clipper", "tanh", "cell", "pair", "two sines", "class c"])
    f = 10 ** dice.uniform(6, 9.5)
    c = 10 ** dice.uniform(-15, -11.5)
    r = 10 ** dice.uniform(2.5, 4.5)
    volts = 10 ** dice.uniform(-2.3, -0.1)
    drive = f"vin i 0 sin({{bias:.3f}} {volts:.4g} {f:.6g})\n"
    if kind == "stage":
        deck = NMOS + "vdd v 0 1.1\n" + drive.format(bias=dice.uniform(0.2, 0.8)) + f"rg i g 1k\nm1 d g 0 0 n w=2u l=0.1u\nrl v d {r:.4g}\ncl d 0 {c:.4g}\n"
    elif kind == "class c":
        deck = NMOS + "vdd v 0 1.1\n" + drive.format(bias=dice.uniform(-0.6, 0.1)) + f"m1 d i 0 0 n w=20u l=0.1u\nl1 v d {1 / (2 * 3.14159 * f) ** 2 / 1e-12:.5g}\nc1 v d 1p\nr1 v d {dice.uniform(100, 3000):.4g}\n"
    elif kind == "level1":
        deck = LEVEL1 + "vdd v 0 3\n" + drive.format(bias=dice.uniform(0.4, 1.4)) + f"rg i g 1k\nm1 d g s 0 n1 w=10u l=1u\nrs s 0 {r / 5:.4g}\nrl v d {r:.4g}\ncl d 0 {c:.4g}\n"
    elif kind == "bipolar":
        deck = NPN + "vcc v 0 5\n" + drive.format(bias=dice.uniform(0.6, 1.4)) + f"rb i b 1k\nq1 c b e q\nre e 0 {r / 5:.4g}\nrc v c {r:.4g}\ncl c 0 {c:.4g}\n"
    elif kind == "clipper":
        deck = ".model d d is=1e-14 rs=5 cjo=1p\n" + drive.format(bias=0).replace(f"{volts:.4g}", f"{5 * volts:.4g}") + f"r1 i o {r:.4g}\nd1 o 0 d\nd2 0 o d\nc1 o 0 {c:.4g}\n"
    elif kind == "tanh":
        deck = drive.format(bias=dice.uniform(-0.3, 0.3)) + f"ri i 0 1k\nb1 0 x i='1m*tanh({dice.uniform(1, 60):.3g}*v(i))'\nr2 x 0 1k\nc1 x 0 {c:.4g}\n"
    elif kind == "cell":
        deck, f = judges.cell(rf=f"{dice.uniform(0.6, 0.8):.3f}"), 100e6
    elif kind == "pair":
        deck = NMOS + "vdd v 0 1.2\n" + drive.format(bias=0.7) + f"vref k 0 0.7\nm1 a i t 0 n w=4u l=0.1u\nm2 b k t 0 n w=4u l=0.1u\nit t 0 {dice.uniform(20, 300):.3g}u\nr1 v a {r / 3:.4g}\nr2 v b {r / 3:.4g}\nc1 a 0 {c:.4g}\nc2 b 0 {c:.4g}\n"
    else:
        deck = NMOS + "vdd v 0 1.1\n" + drive.format(bias=dice.uniform(0.3, 0.6)).replace("vin i 0", "vin i j") + f"v2 j 0 sin(0 {volts * dice.random():.4g} {f * dice.choice([2, 3, 5]):.6g})\nm1 d i 0 0 n w=2u l=0.1u\nrl v d {r:.4g}\ncl d 0 {c:.4g}\n"
    return kind, deck, f, dice.choice([4, 7, 8, 12, 16, 20, 31])


def judged(case):
    kind, deck, f, harmonics = case
    card = f".hb {f:.6g} {harmonics}"
    _, one, had, said = growth.ran(given[1], deck, card)
    _, two, has, short = growth.ran(given[1], deck, card, ["HB_GROW=1", "HB_ONCE=1", "HB_KNOWN=1"])
    if "GROWN true" not in short:
        return case, "same" if one == two else "OTHER BYTES", 0, 0, said, short
    _, truth, solved, _ = growth.ran(given[1], deck + growth.FULLY, f".hb {f:.6g} {min(100, max(2 * harmonics, 32))}")
    if not (had and has and solved):
        return case, "grown, LOST" if had and not has else "grown, no truth" if not solved else "grown, gained", 0, 0, said, short
    far = growth.off(one, truth), growth.off(two, truth)
    return case, "grown", *far, said, short


dice = random.Random(int(given[3]) if len(given) > 3 else 1)
cases = [draw(dice) for _ in range(int(given[2]))]
seen, far, counts = collections.Counter(), [], [0, 0]
with concurrent.futures.ThreadPoolExecutor(4) as pool:
    for case, how, before, after, said, short in pool.map(judged, cases):
        worse = after > before + 1e-6
        untold = "not kept" in said and "not kept" not in short
        seen[(case[0], how)] += 1
        if how == "grown":
            far.append(after)
            counts = [had + int(re.search(r"EVALS (\d+)", text).group(1)) for had, text in zip(counts, (said, short))]
        if worse or untold or how not in ("same", "grown"):
            print(f"{case[0]}, {case[2]:.3g} Hz, {case[3]}: {how} {before:.1e} {after:.1e} {'WORSE' if worse else ''} {'UNTOLD' if untold else ''}\n{case[1]}{chr(10).join(re.findall('(?:LOW|LAND).*', short))}", flush=True)
for key, count in sorted(seen.items()):
    print(count, *key)
far.sort()
if far:
    print(f"{len(far)} grown, {far[len(far) // 2]:.1e} off on the median, {far[-1]:.1e} at most; their evaluations {counts[1] / counts[0]:.3f} of today's")
