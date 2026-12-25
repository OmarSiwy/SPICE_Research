#!/usr/bin/env python3
"""What no bench of either process kit asks of its devices, by the engine and by ngspice: every bench of theirs is at 27
degrees in the typical corner, and none measures a transistor's charge.

Usage: python3 -I beyond.py <circuit-spice with every model> <ngspice> <kit: .../sky130A or .../gf180mcuD> [out=<tsv>] [kept=<folder>]
       [known=<tsv>] [<part of a name>...]
The arguments and what is printed are those of kits.py, whose drawings and benches give each device's card and size. A name
is a device and what is asked of it:
`charge`, of every transistor: a small signal of 1 MHz on one of its terminals after the other gives the 16 capacitances. The
  gate goes from `BELOW` under the source to the supply; the drain is `BESIDE` the source or at the supply, or the source is
  and the channel runs the other way; the bulk is twice `BESIDE` or `BELOW` under it. Never drain and source at one level, nor source and bulk, for the
  dummies of the kit's `rf_` devices have their drain on it:
  BSIM4's matrix jumps there, by which end is the drain, and a loop lands on either side by its rounding. The supply is the
  device's rating, the first number in its name. A device whose bench names no drain and source areas gets those of one
  finger with ends of `END`, as it is drawn.
  Three of SkyWater's memory transistors are BSIM3 of version 3.2 with a `tcj`, asked at 30 degrees, their `tnom`: ngspice multiplies the junctions' capacitances of
  their cards by the temperature's factor again at every `alter` (`b3v32temp.c:116`), and is 13% off itself after 102 points (docs/DECISIONS.md M18).
`junction`, of every diode: its capacitance from 80% of its breakdown to 0.4 V forward.
`reverse`, of every diode: its current from there to 0 V; what it does forward would hide its leakage.
`curves`, of every bipolar: both currents against the base's volts at 2 V on the collector, and against the collector's from
  half a volt under the emitter to 3 V, through saturation, at 0.7 V on the base.
`hot` and `slow`, of each kit's plain n and p: the maker's own bench both ways, and `charge`, at 125 degrees, and in the
  corner `ss`; `hot-charge` and `slow-charge`.
Per name one line: the verdict; the furthest any value is from ngspice's, over the largest of its kind; the same over itself,
where it is above a thousandth of the largest; and for a capacitance which it was and where, and the furthest of the
conductances. `same` is within `kits.NEAR` of the largest; a conductance is told and not judged (docs/DECISIONS.md M14).
`4.8` is a device of SkyWater's that is not, for its card says version 4.5, whose equations ngspice has apart and the engine
has not (NL10); and is with the card marked 4.8, as the engine reads it. `ngspice`: its current is its rounding, zero or a
power of two of amperes, where the diode's resistance is some 1e-12 ohm (NL16).
"""
import math
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import types

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import kits  # noqa: E402
from corpus import plots_of  # noqa: E402

BELOW, BESIDE, GATES, HERTZ, END = 0.6, 1e-3, 17, 1e6, 0.29
# The marked copy of SkyWater's kit, made when it is first asked for.
COPY, LOCK = [], threading.Lock()
STRESS = "ngspice 47 writes the stress on its mobility over with mulu0 (b4temp.c:1763); with sa and sb at 0 it is ngspice's (docs/DECISIONS.md NL21)"
OURS = {"_aF0": STRESS}
PLAIN = ("sky130_fd_pr__nfet_01v8", "sky130_fd_pr__pfet_01v8", "nfet_03v3", "pfet_03v3")


def listed(kit):
    """Every device of `kit` with what is asked of it."""
    names = []
    for device in kit.devices:
        # The kinds of either kit's names: `sky130_fd_pr__rf_pfet_01v8_...`, `diode_nd2ps_03v3`.
        if re.search(r"fet_\d|fet_g5|fet_(pass|latch)", device):
            names.append(f"{device}.charge")
        elif "diode" in device:
            names += [f"{device}.junction", f"{device}.reverse"]
        elif re.search(r"(^|_)[np][np][np]_", device):
            names.append(f"{device}.curves")
        if device in PLAIN:
            names += [f"{device}.{what}" for what in ("hot", "slow", "hot-charge", "slow-charge")]
    return names


def parted(text):
    """What of a maker's bench chooses the libraries; the device's nodes; and what stands behind them on its card."""
    text = re.sub(r"^\.control.*?^\.endc", "", text.split("\n", 1)[1], flags=re.S | re.M)
    text = "\n".join(line for line in text.split("\n") if line and line[0] != "*")
    card = re.search(r"^[xd][^\n]*(?:\n\+[^\n]*)*", text, re.M | re.I)[0]
    # The last word before the first value, or of all where there is none, is the device's name.
    end = re.match(r"[^=]*?(?=\s+\S+=)|[^=]*$", card).end()
    before = card[:end].split()
    nodes, rest = before[1:-1], f" {before[-1]}{card[end:]}"
    head = re.sub(r"^(?:[drvxi][^\n]*(?:\n\+[^\n]*)*|\.end)$", "", text, flags=re.M | re.I)
    return "\n".join(line for line in head.split("\n") if line) + "\n", card[0], nodes, rest


def changed(text, what):
    """The bench at 125 degrees or in the slow corner."""
    if what.startswith("hot"):
        return text.replace("\n", "\n.temp 125\n", 1)
    turned, count = re.subn(r"(?m)^(\.lib\s+\S+\s+)(?:tt|typical)$", r"\1ss", text)
    assert count > 0
    return turned


def signals(kit, head, body, points, asked):
    """The decks that give the currents `asked` for a small signal at every one of `points`, volts by source: the engine
    steps through them, ngspice has a loop."""
    top = f"beyond\n{kits.TIGHT}{kit.options}\n"
    names = list(points[0])
    pick = {name: " + ".join(f"(by_at=={k})*({point[name]:.6g})" for k, point in enumerate(points) if point[name]) or "0" for name in names}
    mine = "".join(f"{name} {name[1:]} 0 {{{pick[name]}}}\n" for name in names)
    mine = f"{top}.param by_at=0\n.step param by_at 0 {len(points) - 1} 1\n{head}{body}{mine}.ac lin 1 {HERTZ:g} {HERTZ:g}\n.end\n"
    loop, last = "", {}
    for point in points:
        loop += "".join(f"alter {name} dc = {volts:.6g}\n" for name, volts in point.items() if last.get(name) != volts)
        loop += f"ac lin 1 {HERTZ:g} {HERTZ:g}\nwrite run0.raw {' '.join(asked)}\n"
        last = point
    still = "".join(f"{name} {name[1:]} 0 0\n" for name in names)
    return mine, f"{top}{head}{body}{still}.control\nset filetype=binary\nset appendwrite\n{loop}quit\n.endc\n.end\n"


def judge_signals(spice, ngspice, kit, kept, name, decks, points, asked, places):
    """The verdict on the capacitances: each of the currents `asked`, which `places` calls by name, at each of `points`."""
    mine, theirs = decks
    with tempfile.TemporaryDirectory() as made:
        folder = pathlib.Path(made)
        (folder / "mine.sp").write_text(mine)
        began = time.monotonic()
        told = subprocess.run([spice, "mine.sp", "out=mine.raw", "format=raw", "threads=1"], capture_output=True, text=True, cwd=folder)
        times = f"{time.monotonic() - began:.2f}"
        home = (kept or folder) / name
        _, seconds = kits.theirs_of(ngspice, home, theirs, 1, kit.mode)
        times += f"\t{seconds}"
        if told.returncode or not (folder / "mine.raw").exists():
            why = next((line for line in told.stderr.splitlines() if "refused" in line), (told.stderr + told.stdout).strip()[-200:])
            return "refused", "charge", re.sub(r"/\S*/", "", why).replace("\n", " "), times
        ours = plots_of((folder / "mine.raw").read_bytes())
        known = plots_of((home / "run0.raw").read_bytes()) if (home / "run0.raw").exists() else []
    if len(known) != len(points):
        return "ngspice", "charge", f"{len(known)} of {len(points)} points", times
    if len(ours) != len(points):
        return "failed", "charge", f"{len(ours)} of {len(points)} points", times
    rows = [[(kits.curve(a, one)[0], kits.curve(b, one)[0]) for one in asked] for a, b in zip(ours, known)]
    farads = [[(-x.imag / 2 / math.pi / HERTZ, -y.imag / 2 / math.pi / HERTZ) for x, y in row] for row in rows]
    top = max(abs(y) for row in farads for _, y in row)
    far, k, which = max((abs(x - y), k, which) for k, row in enumerate(farads) for which, (x, y) in enumerate(row))
    own = max((abs(x - y) / abs(y) for row in farads for x, y in row if abs(y) > 1e-3 * top), default=0)
    most = max(abs(y.real) for row in rows for _, y in row)
    slope = max(abs(x.real - y.real) for row in rows for x, y in row) / most if most else 0
    where = " ".join(f"{name}={volts:.4g}" for name, volts in points[k].items())
    verdict = "same" if far <= kits.NEAR * top else "off"
    return verdict, "charge", f"{far / top:.1e}\t{own:.1e}\t{places[which]} at {where}: {farads[k][which][0]:.4e}, ngspice {farads[k][which][1]:.4e}\tconductances {slope:.1e}", times


def charge(kit, device, text):
    """Of a transistor."""
    head, _, nodes, rest = parted(text)
    if re.search("special_.fet_(pass|latch)$", device):  # BSIM3 3.2 with a TCJ, at its TNOM
        head = f".temp 30\n{head}"
    supply = 1.8 if "_01v8" in device or re.search("fet_(pass|latch)", device) else min(float(re.search(r"(\d+)v(\d+)", device)[0].replace("v", ".")), 6)
    sign = -1 if "pfet" in device else 1
    ends = [(d * sign, s * sign, -b * sign) for b in (2 * BESIDE, BELOW) for d, s in ((BESIDE, 0), (supply, 0), (0, supply))]
    gates = [sign * (-BELOW + (supply + BELOW) * k / (GATES - 1)) for k in range(GATES)]
    points = [{"vd": d, "vg": g, "vs": s, "vb": b} for d, s, b in ends for g in gates]
    width = re.search(r"\bw=([\d.]+)(?=\s)", rest, re.I)
    if width and not re.search(r"\bpd=", rest, re.I):
        w = float(width[1])
        rest += f" ad={END * w:.6g} as={END * w:.6g} pd={2 * (w + END):.6g} ps={2 * (w + END):.6g}"
    # A fifth node, a deep well's, is on ground. Four of the device, each with the signal on another terminal.
    more = " 0" * (len(nodes) - 4)
    body = "".join(f"x{k} {' '.join(t + str(k) for t in 'dgsb')}{more}{rest}\n" + "".join(f"v{t}{k} {t}{k} {t} 0{' ac 1' if t == 'dgsb'[k] else ''}\n" for t in "dgsb") for k in range(4))
    asked = [f"i(v{t}{k})" for k in range(4) for t in "dgsb"]
    # ngspice 47 takes the junctions of a BSIM3 card of version 3.2 to the circuit's temperature again at every analysis of a
    # loop, from where the last one left them (b3v32temp.c:116); at the card's own 30 degrees that is a factor of one.
    if "__special_" in device:
        body += ".option temp=30\n"
    return signals(kit, head, body, points, asked), points, asked, [f"c{t}{'dgsb'[k]}" for k in range(4) for t in "dgsb"]


def breakdown(kit, device):
    """The volts at which `device` breaks down, as its model writes them, before a corner's factor."""
    texts = [path.read_text(errors="replace") for path in ([kit.library] if kit.recorded == {} else (kit.library.parent / "continuous").glob("models_*.spice"))]
    for text in texts:
        found = re.search(rf"^\.(?:subckt|model)\s+{re.escape(device)}\s", text, re.M | re.I)
        if found:
            given = re.search(r"\bbv\s*=\s*\{?\s*([\d.]+)", text[found.end():found.end() + 9000], re.I)
            return float(given[1]) if given else 10.0
    return 10.0


def marked(kit, folder):
    """SkyWater's kit in `folder` with every BSIM4 card marked 4.8."""
    home = kit.library.parents[2]
    for part in ("libs.tech/combined", "libs.ref/sky130_fd_pr/spice"):
        shutil.copytree(home / part, folder / part)
    for path in folder.rglob("*.spice"):
        path.chmod(0o644)
        path.write_text(re.sub(r"version(\s*=\s*)4\.50*\b", r"version\g<1>4.8.2", path.read_text(errors="replace")))
    return kits.SkyWater(folder)


def judge(spice, ngspice, kit, kept, name):
    """What `judge_once` says; and where that is `off` on a card of version 4.5, what it says of the card marked 4.8."""
    told = judge_once(spice, ngspice, kit, kept, name)
    if told[0] != "off" or not name.endswith("charge") or not kit.recorded:
        return told
    with LOCK:
        if not COPY:
            COPY.append(tempfile.TemporaryDirectory())
            COPY.append(marked(kit, pathlib.Path(COPY[0].name)))
    again = judge_once(spice, ngspice, COPY[1], kept, name, ".48")
    why = next((f"; kept: {reason}" for part, reason in OURS.items() if part in name), "") if again[0] != "same" else ""
    return ("4.8" if again[0] == "same" else "off"), told[1], f"{told[2]}\tmarked 4.8: {again[0]}, {again[2]}{why}", told[3]


def judge_once(spice, ngspice, kit, kept, name, suffix=""):
    device, what = name.rsplit(".", 1)
    _, text = kit.bench(device)
    if what.startswith(("hot", "slow")):
        text = changed(text, what)
    if what.endswith("charge"):
        decks, points, asked, places = charge(kit, device, text)
        return judge_signals(spice, ngspice, kit, kept, name + suffix, decks, points, asked, places)
    # The kit has no number for any of these.
    plain = types.SimpleNamespace(options=kit.options, mode=kit.mode, library=kit.library, recorded={})
    if what in ("hot", "slow"):
        both = [kits.judge_deck(spice, ngspice, plain, kept, way, what, deck) for way, deck in ((name, text), (f"{name}.reversed", kits.reversed_deck(text)))]
        low = min(both, key=lambda one: kits.WORTH[one[0]])
        return low[0], what, "\treversed: ".join("\t".join(one[2].split("\t")[:2]) for one in both), both[0][3]
    head, letter, nodes, rest = parted(text)
    if "diode" in device:
        volts = 0.8 * breakdown(kit, device)
        if what == "junction":
            points = [{"va": -volts + (volts + 0.4) * k / 30} for k in range(31)]
            decks = signals(kit, head, f"{letter}1 a1 0{rest}\nva1 a1 a 0 ac 1\n", points, ["i(va1)"])
            return judge_signals(spice, ngspice, kit, kept, name, decks, points, ["i(va1)"], ["c"])
        # At its own 1e-12 S `gmin` is more than a small diode leaks, and one alone leaks less than a femtoampere.
        rest = re.sub(r"\bm=1\b", "m=1e6", rest, flags=re.I)
        deck = f"* {name}\n.option gmin=1e-18\n{head}{letter}1 a 0{rest}\nva a 0 0\n.control\ndc va {-volts:.4g} 0 0.02\n.endc\n.end\n"
    else:
        sign = -1 if "pnp" in device else 1
        ends = ["c", "b", "0", "0"][: len(nodes)]
        deck = (f"* {name}\n{head}{letter}1 {' '.join(ends)}{rest}\nvc c 0 {2 * sign}\nvb b 0 {0.7 * sign}\n.control\n"
                f"dc vb {0.3 * sign:g} {0.9 * sign:g} {0.01 * sign:g}\ndc vc {-0.5 * sign:g} {3 * sign:g} {0.02 * sign:g}\n.endc\n.end\n")
    verdict, _, why, times = kits.judge_deck(spice, ngspice, plain, kept, name, what, deck)
    if verdict == "off" and what == "reverse" and kept:
        end = kits.curve(plots_of((kept / name / "run0.raw").read_bytes())[0], "i(va)")[0].real
        if math.frexp(end)[0] in (0, 0.5):
            return "ngspice", what, f"its current is its rounding: {end:.3g} A at the lowest volts", times
    return verdict, what, "\t".join(why.split("\t")[:2]), times


if __name__ == "__main__":
    sys.exit(kits.main(judge, listed, __doc__))
