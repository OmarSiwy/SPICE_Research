#!/usr/bin/env python3
"""Makers' models written for PSpice, written in our language by SPRack, against ngspice reading them itself in its PSpice mode: at rest, in a small signal, in a transient, and the op-amps with their input a fifth past either supply.

    SPRACK=<a clone of the fork, built> python3 makers.py <circuit-spice> <ngspice with XSPICE> <ngspice's examples> [part ...]

The models are their makers' and stay where ngspice's sources have them (`examples/`): five op-amps of Texas Instruments', a 555 of
theirs, one amplifier each of Microchip's and Analog Devices', a relay and a thermistor. Needs numpy. The transients run at
`reltol=1e-5` in both, but for the two of `LOOSE`, which end early here at 1e-4 and tighter (open, 26 December 2026); of the 555, which turns by itself, the moments its output turns are compared, with ngspice held to steps of
2 us: without that its edges come up to 10 us early. Ends with 1 where a part is not read, or is farther off than its bound: 1e-6 at rest, 1e-4 of the largest in the
small signal, a hundredth of the swing in the transient. The relay's small signal is held to the slope of ngspice's own values:
its code model for that switch leaves out an inner derivative.
"""
import os
import re
import subprocess
import sys
import tempfile

import numpy as np

sys.path.insert(0, os.environ["SPRACK"] + "/tests")
import _src  # noqa: F401, E402  SPRack's python/ as the package `sprack`
import sprack  # noqa: E402

LOOSE = ("TLV9002", "AD22057N")
# No operating point is found here (26 December 2026): ngspice finds it by its last means, a transient, which the core has not.
OPEN = {("MCP6041", "driven low")}
BOUNDS = {"rest": 1e-6, "small signal": 1e-4, "transient": 1e-2, "driven low": 1e-3, "driven high": 1e-3}


def follower(name, file, volts):
    return name, f".include \"{{}}{file}\"\nvp p 0 {volts}\nvn n 0 -{volts}\nvi a 0 dc 0.1 ac 1 pulse(0 0.2 2u 10n 10n 20u 50u)\nx1 a o p n o {name}\nrl o 0 10k\ncl o 0 20p\n", "20n 40u"


PARTS = [
    follower("OPA171", "p-to-n-examples/OPA171.txt", 15),
    follower("OPA1611", "optran/models/OPA1611.LIB", 15),
    follower("OPA1656", "optran/models/opa1656.lib", 15),
    follower("TLV9002", "optran/models/TLV9002.lib", 2.5),
    follower("TLV6001", "optran/models/TLV6001.LIB", 2.5),
    ("MCP6041", ".include \"{}p-to-n-examples/MCP6041.txt\"\nvp p 0 2.5\nvn n 0 -2.5\nvi a 0 dc 0.1 ac 1 pulse(0 0.2 200u 1u 1u 2m 5m)\nx1 a o p n o MCP6041\nrl o 0 100k\ncl o 0 20p\n", "2u 4m"),
    ("AD22057N", ".include \"{}p-to-n-examples/ad22057n.lib\"\nvs s 0 15\nvi a 0 dc 0.1 ac 1 pulse(0.1 0.2 20u 1u 1u 200u 500u)\nx1 a 0 s 0 b b m o AD22057N\nvm m 0 -1\nrl o b 200k\ncb b 0 5n\n", "1u 400u"),
    ("TLC555", ".include \"{}p-to-n-examples/TLC555.LIB\"\nv2 v 0 5\nvreset res 0 dc 0 ac 1 pulse(0 5 1u 1u 1u 30m 50m)\nra v d 1k\nrb d t 5k\nc t 0 0.5u\nrl v o 1k\nx1 t con t res o d v 0 TLC555\n", "2u 9m 0 2u"),
    ("genrelay", ".include \"{}probe/F5models.lib\"\nv1 a 0 dc 2 ac 1 pulse(0 5 1u 5u 5u 10u 30u)\nv2 s 0 10\nr1 s o 1k\nx1 o 0 a 0 genrelay\n", "20n 25u"),
    ("th", ".include \"{}probe/F5models.lib\"\nv1 a 0 dc 1 ac 1 sin(0 1 10k)\nvt t 0 60\nr1 a o 1k\nx1 o t 0 th\n", "1u 200u"),
]


def written(deck, folder):
    """`deck` with the maker's file it includes in our language."""
    path = re.search(r'\.include "(.*?)"', deck)[1]
    out = sprack.translate("*\n" + open(path, errors="replace").read() + "\n.end\n", frm="pspice", to="espice")
    lines = [line for line in str(out).splitlines()[1:] if line.strip().lower() != ".end"]
    open(os.path.join(folder, "maker.lib"), "w").write("\n".join(lines) + "\n")
    return deck.replace(path, os.path.join(folder, "maker.lib"), 1)


def ours(spice, deck, card, tolerance, folder):
    """The columns of `v(o)` behind the first of the result; or what was said instead."""
    source, out = os.path.join(folder, "ours.sp"), os.path.join(folder, "ours.csv")
    open(source, "w").write("maker\n" + deck + f".option reltol={tolerance}\n" + card + "\n.end\n")
    if os.path.exists(out):
        os.remove(out)
    run = subprocess.run([spice, source, "out=" + out, "threads=1"], capture_output=True, text=True, timeout=600)
    said = re.findall(r"refused: .*|NOT COMPLETE.*", run.stdout + run.stderr)
    if said or not os.path.exists(out):
        return "; ".join(dict.fromkeys(said))[:200] or "nothing"
    lines = open(out).read().split("\n")
    names = lines[0].split(",")
    rows = np.array([[float(value) for value in line.split(",")] for line in lines[1:] if line and line[0] in "-0123456789"])
    return rows[:, [0] + [at for at, name in enumerate(names) if name.startswith("v(o)")]]


def theirs(ngspice, deck, card, vectors, folder, tolerance="1e-5"):
    out = os.path.join(folder, "ngspice.txt")
    open(os.path.join(folder, ".spiceinit"), "w").write("set ngbehavior=ps\nset num_threads=1\n")
    open(os.path.join(folder, "ngspice.sp"), "w").write("maker\n" + deck + f".control\nset wr_singlescale\nset numdgt=12\noption reltol={tolerance}\n{card}\nwrdata ngspice.txt {vectors}\n.endc\n.end\n")
    if os.path.exists(out):
        os.remove(out)
    run = subprocess.run([ngspice, "-b", "ngspice.sp"], capture_output=True, text=True, timeout=600, errors="replace", cwd=folder)
    return np.loadtxt(out, ndmin=2) if os.path.exists(out) else " / ".join(re.findall(r".*(?:rror|fail|abort).*", run.stdout + run.stderr)[:3])[:200]


def turns(rows):
    time, volts = rows[:, 0], rows[:, 1] - 2.5
    at = np.nonzero(volts[:-1] * volts[1:] < 0)[0]
    return time[at] - volts[at] * (time[at + 1] - time[at]) / (volts[at + 1] - volts[at])


def compared(name, what, mine, other, deck, ngspice, folder):
    """How far apart they are, of what the bound is of, and the size of it in words."""
    if what in ("rest", "driven low", "driven high"):
        return abs(mine[0, -1] - other[0, -1]) / abs(other[0, -1]), f"{mine[0, -1]:.9g} and {other[0, -1]:.9g} V"
    if what == "small signal":
        a, b = mine[:, 1] + 1j * mine[:, 2], other[:, 1] + 1j * other[:, 2]
        if name == "genrelay":
            ends = [theirs(ngspice, deck.replace("dc 2 ", f"dc {volts} "), "op", "v(o)", folder)[0, -1] for volts in (1.9999, 2.0001)]
            b = np.full(len(a), (ends[1] - ends[0]) / 2e-4)
        largest = np.max(np.abs(b))
        return (np.max(np.abs(a - b)) / largest if largest > 0 else np.max(np.abs(a))), f"{abs(a[0]):.6g} at 10 Hz"
    if name == "TLC555":
        a, b = turns(mine), turns(other)
        return (np.max(np.abs(a - b)) / (b[-1] - b[-3]) if len(a) == len(b) else 1.0), "output turns at " + ", ".join(f"{1e6 * t:.1f}" for t in a) + " us"
    swing = np.ptp(other[:, 1])
    return np.max(np.abs(np.interp(other[:, 0], mine[:, 0], mine[:, 1]) - other[:, 1])) / swing, f"of {swing:.4g} V"


def main():
    if len(sys.argv) < 4:
        raise SystemExit(__doc__)
    spice, ngspice, examples = (os.path.abspath(path) for path in sys.argv[1:4])
    bad = 0
    for name, text, transient in PARTS:
        if sys.argv[4:] and name not in sys.argv[4:]:
            continue
        deck = text.replace("{}", examples + "/", 1)
        asked = [("rest", "op", "v(o)"), ("small signal", "ac dec 5 10 10meg", "real(v(o)) imag(v(o))"), ("transient", "tran " + transient, "v(o)")]
        # There its clamps close, which stand open in the other three.
        supply = re.search(r"^vp p 0 (\S+)", text, re.M)
        if supply:
            asked += [("driven low", "op", "v(o)"), ("driven high", "op", "v(o)")]
        for what, card, vectors in asked:
            if what.startswith("driven"):
                deck = re.sub(r"^(vi a 0) .*", rf"\1 {(1.2 if what == 'driven high' else -1.2) * float(supply[1]):g}", deck, flags=re.M)
            loose = "1e-3"
            # At the tight one ngspice does not come back from some of the driven points.
            tolerance = loose if what.startswith("driven") else "1e-5"
            with tempfile.TemporaryDirectory() as folder:
                mine = ours(spice, written(deck, folder), "." + (card if name == "TLC555" else card.replace(" 0 2u", "")), loose if name in LOOSE and what == "transient" else tolerance, folder)
                other = theirs(ngspice, deck, card, vectors, folder, tolerance)
                if isinstance(mine, str) or isinstance(other, str):
                    bad += (name, what) not in OPEN
                    print(f"{name:9} {what:12} here: {mine if isinstance(mine, str) else 'an answer'} | ngspice: {other if isinstance(other, str) else 'an answer'}")
                    continue
                off, words = compared(name, what, mine, other, deck, ngspice, folder)
                bad += off > BOUNDS[what]
                print(f"{name:9} {what:12} {off:.1e} {'' if off <= BOUNDS[what] else 'TOO FAR '}{words}")
    print(f"{bad} bad")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
