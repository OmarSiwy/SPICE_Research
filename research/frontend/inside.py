#!/usr/bin/env python3
"""The values inside a device, `@m1[gm]`, against ngspice's: each device of `CASES` is solved by both on one deck, and
every value its model names that ngspice names too is compared.

Usage: python3 -I inside.py <circuit-spice with the models of CASES> <ngspice>
Ends with 1 where a value is off by more than `NEAR` of ngspice's and is not in `OTHERWISE`, or where a case has
nothing to compare. What only one of the two names is printed, never counted.
"""
import pathlib
import re
import subprocess
import sys
import tempfile

NEAR = 1e-5
TIGHT = ".option reltol=1e-9 abstol=1e-16 vntol=1e-13\n"
BSIM4 = "level=54 version=4.8.2 toxe=2n vth0=%s u0=%s rdsw=150"
FET = ".model n nmos %s\n.model p pmos %s\n" % (BSIM4 % ("0.4", "0.045"), BSIM4 % ("-0.4", "0.015"))

# name: (the deck between its title and its analysis, the device as ngspice calls it)
CASES = {
    "bsim4 n on": (FET + "vd d 0 1.0\nvg g 0 0.9\nvb b 0 -0.2\nm1 d g 0 b n w=2u l=0.1u\n", "m1"),
    "bsim4 n weak": (FET + "vd d 0 1.0\nvg g 0 0.3\nm1 d g 0 0 n w=2u l=0.1u\n", "m1"),
    "bsim4 n reverse, m and nf": (FET + "vd d 0 0\nvg g 0 0.9\nvs s 0 0.6\nm1 d g s 0 n w=4u l=0.1u nf=2 m=3\n", "m1"),
    "bsim4 p on": (FET + "vd d 0 0.3\nvg g 0 0\nvs s 0 1.2\nm1 d g s s p w=2u l=0.1u\n", "m1"),
    "bsim4 p reverse, m": (FET + "vd d 0 1.2\nvg g 0 0\nvs s 0 0.9\nvb b 0 1.2\nm1 d g s b p w=2u l=0.1u m=2\n", "m1"),
    "bsim4 n, gate and bulk resistances": (
        FET.replace("rdsw=150", "rdsw=150 rgatemod=2 rbodymod=1 rdsmod=1")
        + "vd d 0 1.0\nvg g 0 0.9\nx1 d g 0 0 cell\n.subckt cell d g s b\nm1 d g s b n w=2u l=0.1u nrd=1 nrs=1\n.ends\n", "m.x1.m1"),
    "bsim4 n, overlaps that follow the voltage": (
        FET.replace("rdsw=150", "rdsw=150 cgsl=1e-10 cgdl=2e-10 ckappas=0.6 ckappad=0.7") + "vd d 0 1.0\nvg g 0 0.2\nm1 d g 0 0 n w=2u l=0.1u nf=2\n", "m1"),
    "bsim4 n, velocity limited": (FET.replace("rdsw=150", "rdsw=150 vtl=1e5") + "vd d 0 1.0\nvg g 0 0.8\nm1 d g 0 0 n w=2u l=0.1u\n", "m1"),
    "diode forward": (".model d d is=1e-14 rs=1 cjo=1p tt=1n\nv1 a 0 0.75\nd1 a 0 d m=2\n", "d1"),
    "diode reverse": (".model d d is=1e-14 rs=1 cjo=1p tt=1n\nv1 a 0 -3\nd1 a 0 d\n", "d1"),
    "bipolar on": (
        ".model q npn is=1e-16 bf=100 vaf=50 rb=100 rc=10 re=1 cje=1p cjc=0.5p cjs=1p tf=10p ikf=10m\nvc c 0 2\nvb b 0 0.8\nq1 c b 0 0 q m=2\n", "q1"),
    "bipolar p": (".model q pnp is=1e-16 bf=50 vaf=30 rb=50 cje=1p cjc=0.5p\nvc c 0 -2\nvb b 0 -0.75\nq1 c b 0 0 q\n", "q1"),
}

# What is not ngspice's on purpose, or is no fault of the way it is asked: (start of a case, value) and why.
SLOPE = "the slope of id, which ngspice's strays from where vtl limits the velocity (tests/frontend, DECISIONS M13)"
OTHERWISE = {("bsim4 n, velocity limited", name): SLOPE for name in ("gm", "gds", "gmbs")}


def ours(program, folder, body, device):
    """What the engine says of `device`: its names and their values."""
    deck = folder / "ours.sp"
    deck.write_text("inside\n" + TIGHT + body + f".save @{device}[?]\n.op\n.end\n")
    told = subprocess.run([program, deck, f"out={folder / 'ours.csv'}"], capture_output=True, text=True)
    named = re.search(r"its model names(.*)", told.stderr + told.stdout)
    if named is None:
        sys.exit(f"no names of {device}:\n{told.stdout}{told.stderr}")
    if named[1].strip() == "no value of its own":
        return {}
    names = [name.lower() for name in named[1].split()]
    deck.write_text("inside\n" + TIGHT + body + ".save all " + " ".join(f"@{device}[{name}]" for name in names) + "\n.op\n.end\n")
    subprocess.run([program, deck, f"out={folder / 'ours.csv'}"], capture_output=True, check=True)
    columns, row = (folder / "ours.csv").read_text().splitlines()[:2]
    values = dict(zip(columns.split(","), map(float, row.split(","))))
    return {name: values[f"@{device}[{name}]"] for name in names}


def ngspice(program, folder, body, device, names):
    """What ngspice says of the same names; those it has not are left out."""
    deck = folder / "theirs.sp"
    asked = "\n".join(f"print @{device}[{name}]" for name in names)
    deck.write_text("inside\n" + TIGHT + body + f".control\nset numdgt=14\nop\n{asked}\nquit\n.endc\n.end\n")
    told = subprocess.run([program, "-b", deck], capture_output=True, text=True, cwd=folder)
    found = re.findall(r"^@\S+\[(\w+)\] = (\S+)", told.stdout, re.M)
    return {name: float(value) for name, value in found}


def main():
    program, other = sys.argv[1:3]
    failed = False
    with tempfile.TemporaryDirectory() as made:
        folder = pathlib.Path(made)
        for case, (body, device) in CASES.items():
            mine = ours(program, folder, body, device)
            theirs = ngspice(other, folder, body, device, mine)
            both = [name for name in mine if name in theirs]
            off = {}
            for name in both:
                error = abs(mine[name] - theirs[name]) / max(abs(theirs[name]), 1e-30)
                if error > NEAR:
                    off[name] = error
            worst = max((abs(mine[n] - theirs[n]) / max(abs(theirs[n]), 1e-30) for n in both if n not in off), default=0)
            print(f"{case}: {len(both) - len(off)} of {len(both)} within {worst:.1e}; only here: {' '.join(n for n in mine if n not in theirs) or 'none'}")
            for name, error in off.items():
                why = next((reason for (start, one), reason in OTHERWISE.items() if case.startswith(start) and one == name), None)
                failed = failed or why is None
                print(f"  {name}: {mine[name]:.9e}, ngspice {theirs[name]:.9e} ({error:.1e}){': ' + why if why else ''}")
            failed = failed or not both
    sys.exit(failed)


main()
