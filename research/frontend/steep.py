#!/usr/bin/env python3
"""Steep functions written with exponentials, against their closed forms: the value from 0 V as Newton begins, over a sweep through
the step, and the slope, which is the gain of a `.tf` and of an `.ac`. By steepness 1 to 1e6 and with the argument's sign both ways.

    python3 -I steep.py <circuit-spice> [part of a name ...]

Oracle: the closed form in Python's `decimal`, sixty digits, where no number overflows. Ends with 1 where a value is over 1e-9 off, of
one or of itself, or a slope over 1e-6, and where a point has no answer that is not among `LEFT` (docs/DECISIONS.md NL39).
"""
import os
import subprocess
import sys
import tempfile
from decimal import MAX_EMAX, MIN_EMIN, Decimal, getcontext

getcontext().prec = 60
getcontext().Emax, getcontext().Emin = MAX_EMAX, MIN_EMIN  # exp(4e6) is a number here
ONE = Decimal(1)


def logistic(u):
    return 1 / (1 + u.exp()) if u < 200 else (-u).exp() / (1 + (-u).exp())


def tanh(u):
    grown = (-2 * abs(u)).exp()
    return ((1 - grown) / (1 + grown)).copy_sign(u) if u else Decimal(0)


# How many points of each have no answer, and say so: two infinite numbers against each other, a logarithm of one, a product that is
# one, and an argument near 700, where exp is a number and its slope at this steepness is not. A branch, `exp-by-logarithm`, has them all.
LEFT = {"logistic": 2, "logistic by a power": 2, "logistic by a product": 69, "softplus": 72, "softmax": 78, "sum of logarithms": 78,
        "tanh by exponentials": 116, "sech": 8, "tanh by sinh": 116, "root of a square": 78}

# Name: the formula with {u} for its argument, its value of u, and its slope of u.
FORMS = {
    "logistic": ("1/(1+exp({u}))", logistic, lambda u: -logistic(u) * logistic(-u)),
    "logistic by a power": ("1/(1+10**(({u})/2.302585092994046))", logistic, lambda u: -logistic(u) * logistic(-u)),
    "logistic by a product": ("1/(1+exp(({u})/2)*exp(({u})/2))", logistic, lambda u: -logistic(u) * logistic(-u)),
    "softplus": ("ln(1+exp({u}))", lambda u: (1 + u.exp()).ln() if u < 100 else u + (-u).exp(), lambda u: logistic(-u)),
    "softmax": ("(1+exp({u})+2*exp(2*({u})))/(1+exp({u})+exp(2*({u})))", lambda u: 1 + (2 * u).exp() / (1 + u.exp() + (2 * u).exp()),
                lambda u: (2 * (2 * u).exp() + (3 * u).exp()) / (1 + u.exp() + (2 * u).exp()) ** 2),
    "sum of logarithms": ("ln(1+exp({u})+exp(2*({u})))", lambda u: (1 + u.exp() + (2 * u).exp()).ln(),
                          lambda u: (u.exp() + 2 * (2 * u).exp()) / (1 + u.exp() + (2 * u).exp())),
    "tanh by exponentials": ("(exp({u})-exp(-({u})))/(exp({u})+exp(-({u})))", tanh, lambda u: 1 - tanh(u) ** 2),
    "sech": ("1/cosh({u})", lambda u: 2 * (-abs(u)).exp() / (1 + (-2 * abs(u)).exp()), lambda u: -2 * (-abs(u)).exp() / (1 + (-2 * abs(u)).exp()) * tanh(u)),
    "tanh by sinh": ("sinh({u})/cosh({u})", tanh, lambda u: 1 - tanh(u) ** 2),
    "root of a square": ("sqrt(exp({u})*exp({u}))/(1+exp({u}))", lambda u: logistic(-u), lambda u: logistic(u) * logistic(-u)),
    "power of a power": ("(1+exp({u})**2)**-0.5", lambda u: logistic(2 * u).sqrt(), lambda u: -logistic(2 * u).sqrt() * logistic(-2 * u)),
}


def ran(spice, folder, cards):
    deck, out = folder + "/a.cir", folder + "/a.csv"
    if os.path.exists(out):
        os.remove(out)
    open(deck, "w").write("steep\n" + cards + "\n.option reltol=1e-9 abstol=1e-15 vntol=1e-12\n.end\n")
    done = subprocess.run([spice, deck, "out=" + out, "threads=1"], capture_output=True, text=True)
    said = done.stdout + done.stderr
    if done.returncode or "NOT COMPLETE" in said or not os.path.exists(out):
        return None
    names, *rows = [line.split(",") for line in open(out).read().split("\n") if line]
    return [dict(zip(names, map(float, row))) for row in rows]


def main():
    spice, wanted = sys.argv[1], sys.argv[2:]
    count = bad = 0
    with tempfile.TemporaryDirectory() as folder:
        for name, (form, value, slope) in FORMS.items():
            if wanted and not any(part in name for part in wanted):
                continue
            worst, silent = [0.0, 0.0], 0
            for steep in (1, 30, 1000, 31623, 1000000):
                for sign in (1, -1):
                    text = form.format(u=f"{sign * steep}*(v(g)-2)")
                    card = f"b1 o 0 v={text}\nr1 o 0 1k\nr2 o q 1k\nr3 q 0 1k"
                    reach = [k / steep for k in (-3000, -700, -650, -640, -40, -3, -0.5, 0, 0.7, 5, 60, 644, 646, 710, 5000)]
                    volts = sorted({v for v in (2 + x for x in reach) if 0 <= v <= 4} | {0.0, 1.0, 3.0, 4.0})
                    for v in volts:
                        u = sign * steep * (Decimal(v) - 2)
                        due, gain = value(u), slope(u) * sign * steep
                        count += 1
                        rows = ran(spice, folder, f"vg g 0 {v!r} ac 1\n{card}\n.op")
                        small = ran(spice, folder, f"vg g 0 {v!r} ac 1\n{card}\n.ac lin 1 1 1")
                        if rows is None or small is None:
                            silent += 1
                            continue
                        got, gone = rows[0]["v(o)"], small[0]["v(o)_re"]
                        rounding = 4e-16 * steep * max(abs(v), 2)  # of the argument, which the program has in doubles
                        off = [abs(float((Decimal(x) - d) / max(abs(d), ONE * s))) for x, d, s in ((got, due, 1), (gone, gain, max(1, steep)))]
                        worst = [max(a, b) for a, b in zip(worst, off)]
                        if off[0] > 1e-9 + rounding or off[1] > 1e-6 + 10 * rounding:
                            bad += 1
                            print(f"{name}, steepness {sign * steep}, {v!r} V: {got:.12g} for {float(due):.12g}, slope {gone:.9g} for {float(gain):.9g}")
                    rows = ran(spice, folder, f"vg g 0 0 ac 1\n{card}\n.dc vg 0 4 {0.25 if steep > 1 else 0.5}")
                    count += 1
                    if rows is None:
                        silent += 1
                    elif any(abs(float((Decimal(row['v(o)']) - (d := value(sign * steep * (Decimal(row[next(iter(row))]) - 2)))) / max(abs(d), ONE))) > 1e-9 + 2e-15 * steep for row in rows):
                        bad += 1
                        print(f"{name}, steepness {sign * steep}: the sweep is off")
            bad += silent > LEFT.get(name, 0)
            print(f"{'BAD ' if silent > LEFT.get(name, 0) else ''}{name}: value within {worst[0]:.1e}, slope within {worst[1]:.1e}, {silent} without an answer, {LEFT.get(name, 0)} known")
    print(f"{count} points and sweeps, {bad} bad")
    sys.exit(bad != 0)


main()
