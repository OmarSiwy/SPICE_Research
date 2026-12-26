"""Whether a run about a period can tell that its harmonics are too few: the note of `.hbac` and `.hbnoise` against the same
deck with 100 harmonics, the most there are.

Usage: python3 rough.py <circuit-spice with every model> [second] [<part of a circuit's name>...]

What the note says is a guess from G(t) and C(t) alone, `Conversion.roughness`: the part of their spectra that folds onto the
low sidebands, continued from the last quarter of the harmonics by the power it falls with. Its form and the level from which
it is told, 3e-4, were chosen on six circuits (a clocked pair in level 1 and in BSIM4, a rectifier, a sampling gate, two
switched capacitors, a ring of diodes). None of them is here.

The kill line, set on 25 December 2026 before the first run. Each circuit is run with 16, 32 and 64 harmonics; how far off it
is, is the largest move of a sideband from -3 to 3 of any node, over the largest of them, and for the noise its own move
over itself, both against 100 harmonics.
1. Every run that is off by more than 1e-3 has the note.
2. No run that is off by less than 1e-5 has it.
3. Of the runs with the note three in four are told a number within ten times of the truth, either way, and none is told less
   than a tenth of it.
Missed is recorded as missed; the note then goes in with what it can say, or not at all. Runs whose period is not found with
some count of harmonics are named and count for nothing.

The first run, `rough-1.txt`: missed. Of the sidebands 10 of the 12 runs off by more than 1e-3 have the note, the two silent
ones, off by 2.1e-3 and 1.1e-3, at 16 harmonics; none has it needlessly, and every number told lies within four times of the
truth. Of the noise one of eight is silent, one note is needless, and a chain of inverters is told 0.02 where it is off by
0.84 and 0.54: a noise is a sum over the samples too, and there it lives for an edge shorter than one of them.

So a noise has a measure of its own since, by the spectrum of that sum's terms (`pnoise.zig`). `rough.py PROGRAM second`
judges it on ten circuits that were not run before it stood, by the same three lines, for the noise alone.

Both missed, and a fault of this script came out after them: it took the last letter of `100meg` for giga, so that the signal
stood at 13 times the clock and not at 0.013 of it, wherever the clock is one of megahertz. What the two runs say holds for
such a signal. The measures were not built, so they were not run again; what took their place is judged by `settled.py`.
"""
import math
import os
import re
import struct
import subprocess
import sys
import tempfile

M1 = ".model n nmos level=1 vto=0.5 kp=200u lambda=0.05 cgso=0.3n cgdo=0.3n\n.model p pmos level=1 vto=-0.5 kp=80u lambda=0.05 cgso=0.3n cgdo=0.3n\n"
M3 = ".model n nmos level=3 vto=0.5 kp=200u tox=10n theta=0.1 vmax=1e5 cgso=0.3n cgdo=0.3n\n.model p pmos level=3 vto=-0.5 kp=80u tox=10n cgso=0.3n cgdo=0.3n\n"
B4 = ".model n nmos level=54 version=4.8 toxe=2.5n vth0=0.4 u0=0.03\n.model p pmos level=54 version=4.8 toxe=2.5n vth0=-0.4 u0=0.01\n"
Q = ".model q npn bf=100 is=1e-16 cje=20f cjc=10f tf=5p\n"
DI = ".model d d is=1e-14 cjo=50f tt=5p\n"
GILBERT = ("vdd vdd 0 1.8\nvb b 0 0.9\nvr r b 0 ac 1\nvbb nb 0 0.7\nvl lp lm sin(0 {a} 100meg)\nvc cm 0 1.2\nrc1 lp cm 1k\nrc2 lm cm 1k\nr1 vdd op 2k\nr2 vdd om 2k\nc1 op 0 50f\nc2 om 0 50f\n"
           "m1 op lp x 0 n w=10u l=0.2u\nm2 om lm x 0 n w=10u l=0.2u\nm3 op lm y 0 n w=10u l=0.2u\nm4 om lp y 0 n w=10u l=0.2u\nm5 x r t 0 n w=10u l=0.2u\nm6 y b t 0 n w=10u l=0.2u\nm7 t nb 0 0 n w=20u l=0.4u\n")
CMOS = ("vdd vdd 0 1.8 ac 1\nvc ck 0 pulse(0 1.8 0 0.3n 0.3n 4.7n 10n)\nm1 a ck 0 0 n w=2u l=0.2u\nm2 a ck vdd vdd p w=4u l=0.2u\nc1 a 0 20f\nm3 o a 0 0 n w=4u l=0.2u\nm4 o a vdd vdd p w=8u l=0.2u\nc2 o 0 50f\n")
HOLD = "vs s 0 dc 0.4 ac 1\nrs s p 200\nvc ck 0 pulse(0 1.8 0 {e} {e} {w} 10n)\nm1 q ck p 0 n w=5u l=0.2u\nc1 q 0 0.5p\nrl q 0 1meg\n"
CIRCUITS = {
    "Gilbert cell, level 1": (M1 + GILBERT.format(a=0.6), "100meg", "op", "vr"),
    "Gilbert cell, level 3": (M3 + GILBERT.format(a=0.6), "100meg", "op", "vr"),
    "Gilbert cell, BSIM4": (B4 + GILBERT.format(a=0.6), "100meg", "op", "vr"),
    "inverters, level 1": (M1 + CMOS, "100meg", "o", "vdd"),
    "inverters, BSIM4": (B4 + CMOS, "100meg", "o", "vdd"),
    "hold, BSIM4, edges of 1 ns": (B4 + HOLD.format(e="1n", w="4n"), "100meg", "q", "vs"),
    "hold, BSIM4, edges of 50 ps": (B4 + HOLD.format(e="50p", w="4.95n"), "100meg", "q", "vs"),
    "hold, level 3, edges of 1 ns": (M3 + HOLD.format(e="1n", w="4n"), "100meg", "q", "vs"),
    "bipolar mixer": (Q + "vcc vc 0 3\nvb b0 0 dc 0.75 ac 1\nvl b b0 sin(0 0.1 100meg)\nq1 c b e q\nre e 0 100\nrc vc c 1k\nc1 c 0 0.5p\n", "100meg", "c", "vb"),
    "bipolar switched hard": (Q + "vcc vc 0 3\nvb b0 0 dc 0.5 ac 1\nvl b1 b0 sin(0 1 100meg)\nrb b1 b 1k\nq1 c b 0 q\nrc vc c 1k\nc1 c 0 0.5p\n", "100meg", "c", "vb"),
    "bridge rectifier": (DI + "v1 a 0 sin(0 3 1meg) ac 1\nr1 a b 10\nd1 b p d\nd2 0 p d\nd3 m b d\nd4 m 0 d\nrl p m 1k\nc1 p m 1n\n", "1meg", "p", "v1"),
    "clipper": (DI + "v1 a 0 sin(0 2 1meg) ac 1\nr1 a b 1k\nd1 b 0 d\nd2 0 b d\nc1 b 0 5p\n", "1meg", "b", "v1"),
    "pumped varactor": (".model v d is=1e-15 cjo=2p vj=0.7 m=0.5\nv1 a 0 dc -2 sin(-2 1.5 1g) ac 1\nr1 a b 50\nl1 b c 5n\nd1 c 0 v\nr2 c 0 1k\n", "1g", "c", "v1"),
    "junction transistor mixer": (".model j njf vto=-2 beta=1m lambda=0.01 cgs=1p cgd=0.5p\nvd vd 0 5\nvs g0 0 dc -1 ac 1\nvl g g0 sin(0 1.5 10meg)\nj1 d g 0 j\nrd vd d 1k\nc1 d 0 5p\n", "10meg", "d", "vs"),
    "a soft switch": ("vl lo 0 sin(0 1 100meg)\nvs s 0 0 ac 1\nrs s p 100\nb1 p q i=v(p,q)*5m*(1+tanh(4*v(lo)))\nrq q 0 1k\nc1 q 0 0.2p\n", "100meg", "q", "vs"),
    "a hard switch": ("vl lo 0 sin(0 1 100meg)\nvs s 0 0 ac 1\nrs s p 100\nb1 p q i=v(p,q)*5m*(1+tanh(100*v(lo)))\nrq q 0 1k\nc1 q 0 0.2p\n", "100meg", "q", "vs"),
    "a corner in a conductance": ("vl lo 0 sin(0 1 100meg)\nvs s 0 0 ac 1\nrs s p 100\nb1 p q i=v(p,q)*10m*max(v(lo),0)\nrq q 0 1k\nc1 q 0 0.2p\n", "100meg", "q", "vs"),
    "barely pumped": (M1 + GILBERT.format(a=0.02), "100meg", "op", "vr"),
}
GATE = "vdd vdd 0 1.8\nvc ck 0 {wave}\nmna o ck x 0 n w=4u l=0.2u\nmnb x b 0 0 n w=4u l=0.2u\nmpa o ck vdd vdd p w=4u l=0.2u\nmpb o b vdd vdd p w=4u l=0.2u\nvb b 0 1.8 ac 1\nc1 o 0 {load}\n"
SECOND = {
    "a NAND, BSIM4, pulse": (B4 + GATE.format(wave="pulse(0 1.8 0 0.5n 0.5n 4.5n 10n)", load="30f"), "100meg", "o", "vb"),
    "a NAND, BSIM4, sine": (B4 + GATE.format(wave="sin(0.9 0.9 100meg)", load="30f"), "100meg", "o", "vb"),
    "a NAND, level 1, pulse": (M1 + GATE.format(wave="pulse(0 1.8 0 0.5n 0.5n 4.5n 10n)", load="100f"), "100meg", "o", "vb"),
    "a NAND, level 1, much load": (M1 + GATE.format(wave="sin(0.9 0.9 100meg)", load="1p"), "100meg", "o", "vb"),
    "a switched current": (B4 + "vdd vdd 0 1.8\nvb b 0 0.7 ac 1\nvp p 0 pulse(0.6 1.4 0 0.4n 0.4n 4.6n 10n)\nvn q 0 pulse(1.4 0.6 0 0.4n 0.4n 4.6n 10n)\nm1 t b 0 0 n w=10u l=0.4u\nm2 o p t 0 n w=5u l=0.2u\nm3 vdd q t 0 n w=5u l=0.2u\nr1 vdd o 1k\nc1 o 0 0.1p\n", "100meg", "o", "vb"),
    "a bipolar pair, driven over": (Q + "vcc vc 0 3\nvb b0 0 dc 1.5 ac 1\nvl b b0 sin(0 0.4 100meg)\nvr r 0 1.5\nq1 c1 b e q\nq2 c2 r e q\nre e 0 1k\nr1 vc c1 500\nr2 vc c2 500\nc1 c2 0 50f\n", "100meg", "c2", "vb"),
    "a diode sampler": (DI + "v1 a 0 sin(0 1 100meg)\nvs s 0 dc 0.2 ac 1\nrs s x 100\nd1 x y d\nra y a 200\nr1 x o 1k\nc1 o 0 1p\nr2 o 0 10k\n", "100meg", "o", "vs"),
    "a push-pull stage, level 1": (M1 + "vdd vdd 0 1.8\nvc ck 0 dc 0.9 sin(0.9 0.7 10meg) ac 1\nm1 o ck 0 0 n w=100u l=0.2u\nm2 o ck vdd vdd p w=200u l=0.2u\nl1 o x 100n\nc1 x 0 100p\nr1 x 0 50\n", "10meg", "x", "vc"),
    "a follower that turns off": (B4 + "vdd vdd 0 1.8\nvg g 0 dc 0.9 sin(0.9 0.8 100meg) ac 1\nm1 vdd g o 0 n w=10u l=0.2u\nr1 o 0 5k\nc1 o 0 0.2p\n", "100meg", "o", "vg"),
    "a pump of two diodes": (DI + "v1 a 0 sin(0 2 10meg)\nvd in 0 1 ac 1\nri in i 100\nd1 i x d\nc1 a x 10p\nd2 x o d\nc2 o 0 20p\nr1 o 0 10k\n", "10meg", "o", "vd"),
}


def hertz_of(tone):
    """`100meg` or `1g` in hertz."""
    return float(re.match("[0-9]+", tone)[0]) * (1e6 if tone.endswith("meg") else 1e9)


TOLD = re.compile(r"about ([0-9.e+-]+) of")


def tables(path):
    """The plots of an ngspice raw file: name, columns, rows."""
    data, at, out = open(path, "rb").read(), 0, []
    while (start := data.find(b"Plotname:", at)) >= 0:
        cut = data.index(b"Binary:\n", start)
        head = data[start:cut].decode()
        columns = [line.split()[1].lower() for line in head.split("Variables:\n")[1].splitlines() if len(line.split()) >= 3]
        rows, both = int(re.search(r"No\. Points:\s*(\d+)", head)[1]), "complex" in head
        size = rows * len(columns) * (2 if both else 1)
        flat = struct.unpack(f"<{size}d", data[cut + 8:cut + 8 + 8 * size])
        flat = [complex(*flat[k:k + 2]) for k in range(0, size, 2)] if both else flat
        out.append((head.split("\n")[0][10:].strip(), columns, [flat[r * len(columns):(r + 1) * len(columns)] for r in range(rows)]))
        at = cut + 8 + 8 * size
    return out


def run(program, body, tone, output, source, harmonics):
    """The sidebands, the noise and what each card was told, or why there are none."""
    hertz = f"{0.013 * hertz_of(tone):g}"
    text = f"rough\n{body}.hb {tone} {harmonics}\n.hbac lin 1 {hertz} {hertz}\n.hbnoise v({output}) {source} lin 1 {hertz} {hertz}\n.end\n"
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        deck, raw = f"{folder}/d.cir", f"{folder}/o.raw"
        open(deck, "w").write(text)
        done = subprocess.run([program, deck, f"out={raw}", "format=raw", "threads=1"], capture_output=True, text=True, timeout=600)
        plots = tables(raw) if os.path.exists(raw) else []
    said = done.stdout + done.stderr
    if len(plots) != 3 or any(not plot[2] for plot in plots) or "NOT COMPLETE" in said:
        return None, " ".join(said.split())[-140:]
    gains = dict(zip(plots[1][1], plots[1][2][0]))
    noise = abs(plots[2][2][0][plots[2][1].index("onoise_spectrum")])
    lines = [line for line in said.splitlines() if TOLD.search(line)]
    told = [next((float(TOLD.search(line)[1]) for line in lines if word in line), 0) for word in ("sideband", "noise")]
    return ({name: value for name, value in gains.items() if re.fullmatch(r"v\(.*\)_h-?[0-3]", name)}, noise, told), ""


def main():
    program, parts = sys.argv[1], sys.argv[2:]
    second = "second" in parts
    parts = [part for part in parts if part != "second"]
    runs = []
    for name, circuit in (SECOND if second else CIRCUITS).items():
        if parts and not any(part in name for part in parts):
            continue
        best, why = run(program, *circuit, 100)
        if best is None:
            print(f"{name}: no period with 100 harmonics: {why}")
            continue
        top = max(map(abs, best[0].values()))
        for harmonics in (16, 32, 64):
            one, why = run(program, *circuit, harmonics)
            if one is None:
                print(f"{name}: no period with {harmonics}: {why}")
                continue
            off = (max(abs(one[0][key] - best[0][key]) for key in best[0]) / top, abs(one[1] / best[1] - 1))
            print(f"{name:32} {harmonics:3} harmonics: sidebands off by {off[0]:.1e}, told {one[2][0]:.1e}; noise off by {off[1]:.1e}, told {one[2][1]:.1e}", flush=True)
            runs += [(name, harmonics, *pair) for pair in list(zip(off, one[2]))[int(second):]]
    silent = [run_ for run_ in runs if run_[2] > 1e-3 and run_[3] == 0]
    needless = [run_ for run_ in runs if run_[2] < 1e-5 and run_[3] > 0]
    noted = [run_ for run_ in runs if run_[3] > 0]
    near = [run_ for run_ in noted if 0.1 <= run_[3] / max(run_[2], 1e-300) <= 10]
    low = [run_ for run_ in noted if run_[3] < 0.1 * run_[2]]
    print(f"{len(runs)} numbers, {len(noted)} with a note")
    print(f"1. off by more than 1e-3 without a note: {len(silent)} of {sum(r[2] > 1e-3 for r in runs)}", *silent[:6])
    print(f"2. off by less than 1e-5 with one: {len(needless)} of {sum(r[2] < 1e-5 for r in runs)}", *needless[:6])
    print(f"3. told within ten times: {len(near)} of {len(noted)}; told less than a tenth: {len(low)}", *low[:6])
    held = not silent and not needless and not low and len(near) >= 0.75 * len(noted)
    print("the line is", "held" if held else "MISSED")
    return 0 if held else 1


if __name__ == "__main__":
    sys.exit(main())
