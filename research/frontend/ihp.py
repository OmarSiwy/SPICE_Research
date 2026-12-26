#!/usr/bin/env python3
"""IHP's 130 nm kit, SG13G2, read as it is published: each device from its corner file, in this reader and in ngspice with the
kit's own `psp103.osdi`: one of nixpkgs has OSDI (45 was asked), the 47 of `flake.nix` has not.

    IHP_SG13G2=<kit: .../ihp-sg13g2> python3 ihp.py <circuit-spice with every model> <ngspice with OSDI> <ngspice 47> [part of a name ...]

The kit has no benches; these are ours. A transistor's currents over its drain at three gate voltages, a two-pole's over a
sweep, and of each the small-signal currents at 1 MHz; sizes stand on both sides of every condition in the kit's bodies: one,
two and three fingers, areas left out and given. A kind the engine has no model for is `refused`, and says which.
Ends with 1 where a device is over a thousandth of its largest current off, or refused and not among `MISSING`.
"""
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

BOUND = 1e-3
# ngspice holds a diode's recombination current in reverse at the value it has at 0 V, which the reader tells, and with it what its
# transit time stores.
TOLD = {"dantenna w=0.78u l=0.78u": 2e-2}
# The models no build has, and the devices that hang on them.
MISSING = {"rsil": "r3_cmc", "rppd": "r3_cmc", "rhigh": "r3_cmc", "sg13_hv_svaricap": "mosvar", "npn13G2": "VBIC's thermal node", "npn13G2l": "VBIC's thermal node",
           "npn13G2v": "VBIC's thermal node", "sg13_lv_nmos rf": "pspnqs103va", "sg13_hv_pmos rf": "pspnqs103va"}


def transistor(name, file, sign, volts, sizes):
    for size in sizes:
        card = f"x1 d g 0 0 {name} {size}\nvd d 0 {sign * volts} ac 1\nvg g 0 {sign * volts}\n"
        yield f"{name} {size}", file, "mos_tt", card, [f"dc vd 0 {sign * volts} {sign * volts / 12:g} vg {sign * volts / 3:g} {sign * volts:g} {sign * volts / 3:g}", "ac lin 1 1meg 1meg"], ["i(vd)", "i(vg)"]
        # And the gate's own currents.
        yield f"{name} {size} gate", file, "mos_tt", card.replace(" ac 1", "").replace("vg g 0 ", "vg g 0 ac 1 dc "), ["ac dec 1 1meg 1g"], ["i(vd)", "i(vg)"]


def pole(name, file, section, card, sweep):
    return name + " " + " ".join(card.split()[card.split().index(name) + 1:]), file, section, card + "\nv1 a 0 dc 0.3 ac 1", [f"dc v1 {sweep}", "ac dec 1 1meg 1g"], ["i(v1)"]


def benches():
    low = ["w=0.35u l=0.13u ng=1 m=1", "w=1u l=0.13u ng=2 m=1", "w=2.1u l=0.5u ng=3 m=2", "w=1u l=0.13u ng=1 as=0.34p ad=0.3p ps=2.7u pd=2.5u", "w=10u l=10u ng=1 trise=20"]
    high = ["w=0.35u l=0.45u ng=1 m=1", "w=1u l=0.5u ng=2 m=1", "w=3u l=1u ng=3 m=2", "w=1u l=0.45u ng=1 as=0.34p ad=0.3p ps=2.7u pd=2.5u"]
    yield from transistor("sg13_lv_nmos", "cornerMOSlv.lib", 1, 1.2, low)
    yield from transistor("sg13_lv_pmos", "cornerMOSlv.lib", -1, 1.2, low)
    yield from transistor("sg13_hv_nmos", "cornerMOShv.lib", 1, 3.3, high)
    yield from transistor("sg13_hv_pmos", "cornerMOShv.lib", -1, 3.3, high)
    yield "sg13_lv_nmos rf", "cornerMOSlv.lib", "mos_tt", "x1 d g 0 0 sg13_lv_nmos w=1u l=0.13u ng=1 rfmode=1\nvd d 0 1\nvg g 0 1", ["op"], ["i(vd)"]
    yield "sg13_hv_pmos rf", "cornerMOShv.lib", "mos_tt", "x1 d g 0 0 sg13_hv_pmos w=1u l=0.45u ng=1 rfmode=1\nvd d 0 -1\nvg g 0 -1", ["op"], ["i(vd)"]
    for name in ("sg13_moscap_n", "sg13_moscap_p"):
        yield pole(name, "cornerMOSCAP.lib", "moscap_tt", f"x1 a 0 {name} w=5u l=2u ng=1", "-1.2 1.2 0.2")
    for size in ("w=7u l=7u", "w=30u l=10u", "w=7u l=7u ic=1.5 m=2"):
        yield pole("cap_cmim", "cornerCAP.lib", "cap_typ", f"x1 a 0 cap_cmim {size}", "-1 1 0.5")
    yield pole("cap_rfcmim", "cornerCAP.lib", "cap_typ", "x1 a 0 0 cap_rfcmim w=10u l=10u", "-1 1 0.5")
    for name, sign in (("dantenna", ""), ("dpantenna", "")):
        yield pole(name, "cornerDIO.lib", "dio_tt", f"x1 0 a {name} w=0.78u l=0.78u", "-1 0.8 0.1")
        yield pole(name, "cornerDIO.lib", "dio_tt", f"x1 a 0 {name} w=5u l=2u", "-1 0.8 0.1")
    yield pole("schottky_nbl1", "cornerDIO.lib", "dio_tt", "x1 a 0 0 schottky_nbl1 Nx=1 Ny=1", "-1 0.4 0.1")
    for name in ("dpwdnw", "ddnwpsub"):
        yield pole(name, "cornerDIO.lib", "dio_tt", f"x1 a 0 {name} w=5u l=5u", "-1 0.7 0.1")
    for xds in ("", " xds=0.3u"):
        yield "isolbox" + xds, "cornerDIO.lib", "dio_tt", f"x1 a b 0 isolbox w=5u l=5u{xds}\nv1 a 0 dc 0.3 ac 1\nv2 b 0 1", ["dc v1 -1 1.5 0.25", "ac dec 1 1meg 1g"], ["i(v1)", "i(v2)"]
    for name in ("diodevdd_2kv", "diodevdd_4kv", "diodevss_2kv", "diodevss_4kv"):
        yield name, "sg13g2_esd.lib", "", f"x1 s a 0 {name}\nv1 a 0 dc 0.3 ac 1\nv2 s 0 1.2", ["dc v1 -0.7 1.9 0.2", "ac dec 1 1meg 1g"], ["i(v1)", "i(v2)"]
    for name in ("rsil", "rppd", "rhigh"):
        yield pole(name, "cornerRES.lib", "res_typ", f"x1 a 0 0 {name} w=1u l=10u", "-1 1 0.5")
    for name in ("npn13G2", "npn13G2l", "npn13G2v"):
        yield name, "cornerHBT.lib", "hbt_typ", f"x1 c b 0 0 {name} Nx=1\nvc c 0 1\nvb b 0 0.8 ac 1", ["dc vb 0.6 0.9 0.05", "ac dec 1 1meg 1g"], ["i(vc)", "i(vb)"]
    yield pole("sg13_hv_svaricap", "cornerMOShv.lib", "mos_tt", "x1 a 0 0 0 sg13_hv_svaricap w=3.74u l=0.3u Nx=1", "-1 1 0.5")


def numbers(path):
    lines = open(path).read().split("\n")
    names = lines[0].split(",")
    return names, [[float(value) for value in line.split(",")] for line in lines[1:] if line and line[0] in "-0123456789"]


def judged(bench):
    spice, ngspice, kit, (name, file, section, cards, analyses, vectors) = bench
    models = os.path.join(kit, "libs.tech", "ngspice", "models")
    library = f".lib '{models}/{file}' {section}" if section else f".include '{models}/{file}'"
    said = []
    for analysis in analyses:
        with tempfile.TemporaryDirectory() as folder:
            # At a tenth of this abstol ngspice stops short of the gate currents, a picoampere off, and says nothing.
            tight = "reltol=1e-6 abstol=1e-14 vntol=1e-9"
            open(folder + "/a.sp", "w").write(f"ihp\n{library}\n{cards}\n.option {tight}\n.{analysis}\n.end\n")
            run = subprocess.run([spice, folder + "/a.sp", "out=" + folder + "/a.csv", "threads=1"], capture_output=True, text=True, timeout=300)
            wrong = re.findall(r"refused: (.*)|(NOT COMPLETE.*)", run.stdout + run.stderr)
            if wrong or not os.path.exists(folder + "/a.csv"):
                return name, None, " ".join(dict.fromkeys("".join(one) for one in wrong))[:170] or (run.stdout + run.stderr)[-150:]
            is_small = analysis.startswith("ac")
            asked = " ".join(f"real({one}) imag({one})" if is_small else one for one in vectors)
            open(folder + "/n.sp", "w").write(f"ihp\n{library}\n{cards}\n.control\npre_osdi {kit}/libs.tech/ngspice/osdi/psp103.osdi\nset wr_singlescale\nset numdgt=12\noption {tight}\n{analysis}\nwrdata n.txt {asked}\n.endc\n.end\n")
            run = subprocess.run([ngspice, "-b", "n.sp"], capture_output=True, text=True, timeout=300, cwd=folder, errors="replace")
            if not os.path.exists(folder + "/n.txt"):
                return name, None, "ngspice: " + " / ".join(re.findall(r".*(?:rror|failed).*", run.stdout + run.stderr)[:2])[:170]
            names, mine = numbers(folder + "/a.csv")
            theirs = [[float(value) for value in line.split()] for line in open(folder + "/n.txt") if line.strip()]
            columns = [at for one in vectors for at, column in enumerate(names) if column.startswith(one)]
            if len(mine) != len(theirs) or len(columns) != len(theirs[0]) - 1:
                return name, None, f"{len(mine)} points of {len(columns)} columns here, {len(theirs)} of {len(theirs[0]) - 1} in ngspice"
            for at in range(0, len(columns), 2 if is_small else 1):
                wide = 2 if is_small else 1
                pairs = [(row[columns[at + part]], other[1 + at + part]) for row, other in zip(mine, theirs) for part in range(wide)]
                largest = max(abs(due) for _, due in pairs)
                said.append((max(abs(found - due) for found, due in pairs) / largest if largest > 1e-14 else 0.0, f"{analysis.split()[0]} {vectors[at // wide]} of {largest:.3g} A"))
    worst = max(said)
    return name, worst[0], worst[1]


def main():
    if len(sys.argv) < 4:
        raise SystemExit(__doc__)
    spice, loading, ngspice = (os.path.abspath(path) for path in sys.argv[1:4])
    kit = os.path.abspath(os.environ.get("IHP_SG13G2", "none"))
    if not os.path.isdir(os.path.join(kit, "libs.tech")):
        print("IHP's kit is passed over: IHP_SG13G2 names no folder that has it")
        return
    wanted = [one for one in benches() if not sys.argv[4:] or any(part in one[0] for part in sys.argv[4:])]
    bad = good = 0
    with ThreadPoolExecutor(6) as pool:
        for name, off, words in pool.map(judged, [(spice, loading if "MOS" in one[1] else ngspice, kit, one) for one in wanted]):
            known = MISSING.get(name if name in MISSING else name.split()[0])
            fails = off is None and not known or off is not None and off > TOLD.get(name, BOUND)
            bad += fails
            good += off is not None and not fails
            print(f"{'BAD ' if fails else ''}{name}: {words if off is None else f'{off:.1e}, {words}'}" + (f"  (known: {known})" if off is None and known else ""))
    print(f"{len(wanted)} devices and sizes: {good} within {BOUND:g}, {bad} bad")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
