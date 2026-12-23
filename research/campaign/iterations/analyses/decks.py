#!/usr/bin/env python3
"""D-K6c and Y3b on ngspice 45.2 with the bench's BSIM4 cards. `decks.py floating|oscillator`"""
import os, re, subprocess, sys, tempfile
import numpy as np
NGSPICE = "/home/claude/work/r4/oracle/ng/bin/ngspice"
CARDS = """.model nch NMOS(LEVEL=54 TOXE=1.8e-9 TOXP=1.5e-9 TOXM=1.8e-9 VTH0=0.3 K1=0.5 K2=-0.1 VSAT=1.5e5 U0=300 UA=1e-9 UB=1e-18 UC=-4.6e-11 RDSW=200 NFACTOR=1.5 VOFF=-0.1 CDSC=0 CDSCD=0)
.model pch PMOS(LEVEL=54 TOXE=1.8e-9 TOXP=1.5e-9 TOXM=1.8e-9 VTH0=-0.35 K1=0.5 K2=-0.1 VSAT=1.2e5 U0=100 RDSW=400)
"""


def run(body, control, name="x"):
    with tempfile.TemporaryDirectory() as work:
        open(f"{work}/x.cir", "w").write(f"* {name}\n{CARDS}{body}\n.control\n{control}\nquit\n.endc\n.end\n")
        done = subprocess.run([NGSPICE, "-b", "x.cir"], capture_output=True, text=True, cwd=work, timeout=100)
        data = np.loadtxt(f"{work}/out.txt", skiprows=1) if os.path.exists(f"{work}/out.txt") else None
        return done.stdout + done.stderr, data


def floating():
    m = "w=1e-6 l=1e-7"
    circuits = {
        "gate touched by nothing else": f"vdd vdd 0 1.2\nr1 vdd d 1e4\nm1 d g 0 0 nch {m}",
        "gate behind a capacitor": f"vdd vdd 0 1.2\nr1 vdd d 1e4\nm1 d g 0 0 nch {m}\nc1 vdd g 1e-15",
        "node between two capacitors": "vdd vdd 0 1.2\nr1 vdd d 1e4\nr2 d 0 1e4\nc1 d g 1e-15\nc2 g 0 1e-15",
        "a resistor between two unconnected nodes": "vdd vdd 0 1.2\nr1 vdd d 1e4\nr2 d 0 1e4\nr3 g h 1e4",
        "a node with one resistor": "vdd vdd 0 1.2\nr1 vdd d 1e4\nr2 d 0 1e4\nr3 d g 1e4",
        "drain and source joined to nothing": f"vdd vdd 0 1.2\nr1 vdd d 1e4\nr2 d 0 1e4\nm1 g d h 0 nch {m}",
    }
    for solver in ("", ".options klu\n"):
        for name, body in circuits.items():
            for analysis in ("op", "tran 1e-11 1e-9"):
                text, _ = run(solver + body, f"{analysis}\nprint v(d) v(g)\nrusage all")
                said = sorted(set(re.findall(r"(?im)^.*(?:singular|gmin|source stepping|converge|floating|timestep|aborted).*$", text)))
                volts = re.findall(r"(?m)^v\((\w)\) = (\S+)", text)
                count = re.findall(r"Total iterations = (\d+)", text)
                print(f"{'KLU' if solver else 'Sparse':6s} {name:42s} {analysis[:4]:4s} {volts or '-'} iterations {count}  {'; '.join(s.strip()[:90] for s in said)[:240]}")


def oscillator():
    for label, tail, load, width, kick in (("strong pump", 2e-3, 400, 20, .02), ("middle pump", 1e-3, 400, 20, .02), ("weak pump", 6e-4, 400, 20, .02), ("weak pump, later start", 6e-4, 400, 20, .1), ("near threshold", 4e-4, 600, 10, .02)):
        f = 1 / (2 * np.pi * np.sqrt(1e-9 * 1.05e-12))
        body = f"""vdd vdd 0 1.2
l1 vdd p 1e-9 ic={tail/2 + kick/60}
l2 vdd m 1e-9 ic={tail/2 - kick/60}
r1 vdd p {load}
r2 vdd m {load}
c1 p 0 1e-12 ic={1.2 + kick/2}
c2 m 0 1e-12 ic={1.2 - kick/2}
i1 t 0 {tail}
ct t 0 1e-13 ic=0.4
m1 p m t 0 nch w={width}e-6 l=1e-7
m2 m p t 0 nch w={width}e-6 l=1e-7
.options reltol=1e-5 abstol=1e-14 vntol=1e-8 method=gear"""
        text, d = run(body, f"set wr_vecnames\noption numdgt=12\ntran {1/f/100} {400/f} 0 {1/f/100} uic\nwrdata out.txt v(p)-v(m)", label)
        if d is None: print(label, text[-300:]); continue
        t, v = d[:, 0], d[:, 1]
        top = [k for k in range(1, len(v) - 1) if v[k] > v[k - 1] and v[k] >= v[k + 1] and v[k] > 0]
        # A parabola through three points gives the peak between them.
        a = np.array([v[k] + (v[k + 1] - v[k - 1]) ** 2 / (8 * (2 * v[k] - v[k - 1] - v[k + 1])) for k in top])
        final = a[-20:].mean()
        line = f"{label:24s} final {final:.4f} V, settled to {abs(a[-1] / a[-40] - 1):.0e}; after 10 cycles {a[10]:.4f}."
        for last in (6, 10, 14):
            y = a[1:last + 1] ** -2.                         # y[k + 1] = r y[k] + s: least squares, its fixed point is the limit
            r, s = np.polyfit(y[:-1], y[1:], 1, w=1 / y[1:])
            limit = s / (1 - r)
            guess = limit ** -.5 if limit > 0 else float("nan")
            z = a[1:last + 1]
            aitken = z[-1] - (z[-1] - z[-2]) ** 2 / (z[-1] - 2 * z[-2] + z[-3])
            line += f"  {last} cycles: a^-2 {100 * (guess / final - 1):+.1f}%, last {100 * (z[-1] / final - 1):+.0f}%, Aitken {100 * (aitken / final - 1):+.0f}%."
        y = a[7:11] ** -2.                               # the one repair: the last four cycles alone
        r, s = np.polyfit(y[:-1], y[1:], 1)
        limit = s / (1 - r)
        line += f"  Last four of 10: a^-2 {100 * ((limit ** -.5 if limit > 0 else float('nan')) / final - 1):+.1f}%."
        print(line)


{"floating": floating, "oscillator": oscillator}[sys.argv[1]]()
