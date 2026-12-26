#!/usr/bin/env python3
"""IHP's 130 nm kit, SG13G2, read as it is published: each device from its corner file, in this reader and in ngspice with the
kit's own models in OSDI: one of nixpkgs has OSDI (45 was asked), the 47 of `flake.nix` has not.

    IHP_SG13G2=<kit: .../ihp-sg13g2> [OPENVAF=<openvaf-r>] python3 ihp.py <circuit-spice with every model> <ngspice with OSDI> <ngspice 47> [part of a name ...]

The kit has no benches; these are ours. A transistor's currents over its drain at three gate voltages, a two-pole's over a
sweep, and of each the small-signal currents at 1 MHz; sizes stand on both sides of every condition in the kit's bodies: one,
two and three fingers, areas left out and given. A resistor also by its noise, and after a step, at three temperatures; the
varactor by its capacitance and its loss over the whole swing, from 1 kHz to 100 GHz. A kind the engine has no model for is
`refused`, and says which. A model the kit brings as Verilog-A alone is compiled by `OPENVAF`; without it the devices that
hang on it are passed over, with a word.
Ends with 1 where a device is over a thousandth off: of its largest current over a sweep or in time; of each point's own value
over frequency, in noise, and for the varactor in the two parts of its impedance each. Or where it is refused and not among
`MISSING`.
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
MISSING = {"npn13G2": "VBIC's thermal node", "npn13G2l": "VBIC's thermal node",
           "npn13G2v": "VBIC's thermal node", "sg13_lv_nmos rf": "pspnqs103va", "sg13_hv_pmos rf": "pspnqs103va"}


# Cards of our own beside the kit's, whose numbers hide what they do not use: half a per cent of a resistor's current hung on its
# `dfinf`, and the kit's is all but 0. Of each both signs of `type`, and the parts of the model the kit leaves at 0.
# ngspice does not settle on a mosvar whose `rshg` is not given.
# Nor on an r3_cmc with `sw_accpo` 2 or 3 and a contact resistance: it stops with a warning beside the point, and its noise there is
# that of 44 kohm on a node with 1 kohm to a source. Without inner nodes it has the file's equations, and they are ours.
RESISTOR = "xw=0.02 xl=0.01 ca=1e-15 cp=2e-16 tc1=1e-3 tc2=1e-6 kfn=1e-12 afn=2 bfn=1 gth0=1e-6 cth0=1e-12 "
RESISTORS = {
    "type left out": "rc=20 ecrit=2 dfinf=0.05",
    "type=1": "rc=20 ecrit=2 dfinf=0.05 type=1",
    "by its defaults": "rc=20",
    "with its diodes": "rc=20 dfinf=0.05 isa=1e-15 isp=1e-15 cja=1e-15 cjp=1e-16",
    "past its pinch-off, at 1 V": "dfinf=0.5 sw_accpo=2",
}
VARACTOR = "level=1000 lmin=0.1u lmax=10u wmin=0.1u wmax=100u vfbo=-0.04 nsubo=3.8e23 rshs=700 rend=4e-4 uac=0.06 cfrl=1e-9 "
VARACTORS = {
    "type left out": "toxo=7n rshg=0",
    "type=1": "toxo=7n rshg=0 type=1 typep=1",
    "types apart": "toxo=7n rshg=0 type=-1 typep=1",
    "with its gate's resistance": "toxo=7n rshg=5 rpv=1e-11",
    "with its gate's current": "toxo=2.2n rshg=0 swigate=1 lov=2e-8 iginvlw=1e6 igovw=1e6",
}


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
        for size in ("w=0.5u l=0.5u", "w=1u l=10u", "w=5u l=50u m=2", "w=10u l=2u", "w=1u l=10u sw_et=1"):
            for celsius in (-40, 27, 125):
                card = f".temp {celsius}\nx1 a 0 0 {name} {size}\n"
                yield f"{name} {size} at {celsius}", "cornerRES.lib", "res_typ", card + "v1 a 0 dc 1 ac 1", ["op", "dc v1 -2 2 0.25", "ac dec 2 1k 100g"], ["i(v1)"]
                yield f"{name} {size} at {celsius} noise", "cornerRES.lib", "res_typ", card + "i1 0 a dc 1m ac 1", ["noise v(a) i1 dec 2 1 1g"], ["onoise_spectrum"]
                step = "v1 b 0 pulse(0 2 10p 10p 10p 1n 4n)\nr1 b a 1k\nc1 a 0 10f"
                yield f"{name} {size} at {celsius} step", "cornerRES.lib", "res_typ", card + step, ["tran 1p 2n"], ["i(v1)", "v(a)"]
    for name in ("npn13G2", "npn13G2l", "npn13G2v"):
        yield name, "cornerHBT.lib", "hbt_typ", f"x1 c b 0 0 {name} Nx=1\nvc c 0 1\nvb b 0 0.8 ac 1", ["dc vb 0.6 0.9 0.05", "ac dec 1 1meg 1g"], ["i(vc)", "i(vb)"]
    for size in ("w=3.74u l=0.3u Nx=1", "w=9.74u l=0.8u Nx=1", "w=6u l=0.5u Nx=10"):
        for celsius in (-40, 27, 125):
            name, card = f"sg13_hv_svaricap {size} at {celsius}", f".temp {celsius}\nx1 g w g 0 sg13_hv_svaricap {size}\n"
            yield name, "cornerMOShv.lib", "mos_tt", card + "vw w 0 0\nvg g 0 1", ["op", "dc vg -3.3 3.3 0.15"], ["i(vg)", "i(vw)"]
            for volts in (-3.3, -2, -1.5, -1, -0.6, -0.3, 0, 0.3, 0.6, 1, 1.5, 2, 3.3):
                yield f"{name}, C at {volts} V", "cornerMOShv.lib", "mos_tt", card + f"vw w 0 0\nvg g 0 dc {volts} ac 1", ["ac dec 1 1k 100g"], ["i(vg)"]
            # Its noise is asked of our cards alone: the kit's well is a resistor by a formula, which has none in ngspice (NL15).
            yield f"{name} step", "cornerMOShv.lib", "mos_tt", card + "vw w 0 0\nvg b 0 pulse(-2 2 0.1n 0.1n 0.1n 1n 4n)\nr1 b g 1k", ["tran 1p 3n"], ["i(vg)", "v(g)"]
    for words, card in RESISTORS.items():
        for celsius in (-40, 27, 125):
            # Past pinch-off with its control forward, openvaf's slope is -140 mS where ngspice's own currents rise by 6.8 mA a volt.
            for control in (-3, 0) if "pinch-off" in words else (-3, 0, 3):
                name = f"our resistor {words} at {celsius}, control at {control} V"
                cards = f".temp {celsius}\n.model r r3_cmc rsh=100 {RESISTOR}{card}\nvc c 0 {control}\nn1 a c 0 t r w=1u l=10u a1=4p a2=4p p1=8u p2=8u c1=1 c2=1\n"
                yield name, "", "", cards + "va a 0 dc 1 ac 1", ["dc va -2 2 0.25", "ac dec 2 1k 100g"], ["i(va)", "i(vc)"]
                yield f"{name} noise", "", "", cards + "vb b 0 dc 2 ac 1\nrb b a 1k", ["noise v(a) vb dec 2 1 1g"], ["onoise_spectrum"]
    for words, card in VARACTORS.items():
        for celsius in (-40, 27, 125):
            name, cards = f"our varactor {words} at {celsius}", f".temp {celsius}\n.model c mosvar {VARACTOR}{card}\nn1 g bi 0 c w=5u l=0.5u m=2\n"
            yield name, "", "", cards + "vg g 0 1", ["dc vg -1.5 1.5 0.25"], ["i(vg)"]
            for volts in (-1.5, -0.5, 0, 0.5, 1.5):
                yield f"{name}, C at {volts} V", "", "", cards + f"vg g 0 dc {volts} ac 1", ["ac dec 1 1k 100g"], ["i(vg)"]
            yield f"{name} noise", "", "", cards + "vg b 0 dc 0.5 ac 1\nr1 b g 1k", ["noise v(g) vg dec 1 1k 100g"], ["onoise_spectrum"]


def numbers(path):
    lines = open(path).read().split("\n")
    names = lines[0].split(",")
    return names, [[float(value) for value in line.split(",")] for line in lines[1:] if line and line[0] in "-0123456789"]


def at(rows, column, time):
    """The value of a column at a time, on the line between its two points."""
    for before, after in zip(rows, rows[1:]):
        if after[0] >= time:
            return before[column] + (after[column] - before[column]) * (time - before[0]) / (after[0] - before[0])
    return rows[-1][column]


def apart(analysis, name, mine, theirs, columns, wide):
    """The largest difference of what `columns` say here and the next `wide` columns there, and of how much."""
    if analysis.startswith("tran"):
        moments = [theirs[-1][0] * k / 200 for k in range(201)]
        mine, theirs = ([[time] + [at(rows, column, time) for column in told] for time in moments] for rows, told in ((mine, [one for one, _ in columns]), (theirs, [there for _, there in columns])))
        columns = [(1 + k, 1 + k) for k in range(len(columns))]
    pairs = [([row[here] for here, _ in columns], [other[there] for _, there in columns]) for row, other in zip(mine, theirs)]
    if wide == 2:
        pairs = [(complex(*found), complex(*due)) for found, due in pairs]
        largest = max(abs(due) for _, due in pairs)
        off = max(abs(found - due) / max(abs(due), 1e-6 * largest) for found, due in pairs) if largest > 1e-14 else 0.0
        if "varicap" in name or "varactor" in name:
            # The resistance is its quality, and a thousandth of the whole would hide it; under 100 MHz neither program has it to three digits.
            resistances = [((1 / found).real, (1 / due).real) for (found, due), row in zip(pairs, theirs) if row[0] > 9e7]
            off = max(off, max(abs(found / due - 1) for found, due in resistances))
        return off, largest
    largest = max(abs(due[0]) for _, due in pairs)
    if analysis.startswith("noise"):
        return max(abs(found[0] / due[0] - 1) for found, due in pairs), largest
    # The kit's varactor hangs on resistors of 0.1 milliohm: what ngspice has of a current through them is its rounding.
    floor = 1e-10 if "varicap" in name else 1e-14
    return max(abs(found[0] - due[0]) for found, due in pairs) / largest if largest > floor else 0.0, largest


def judged(bench):
    spice, ngspice, kit, loaded, (name, file, section, cards, analyses, vectors) = bench
    models = os.path.join(kit, "libs.tech", "ngspice", "models")
    library = f".lib '{models}/{file}' {section}" if section else f".include '{models}/{file}'" if file else "* a card of ours"
    loads = "".join(f"pre_osdi {path}\n" for path in loaded)
    said = []
    for analysis in analyses:
        with tempfile.TemporaryDirectory() as folder:
            # At a tenth of this abstol ngspice stops short of the gate currents, a picoampere off, and says nothing.
            tight = "reltol=1e-6 abstol=1e-14 vntol=1e-9"
            if analysis.startswith("tran"):  # there, at that, it does not come to an end
                tight = "reltol=1e-5 abstol=1e-12 vntol=1e-7"
            open(folder + "/a.sp", "w").write(f"ihp\n{library}\n{cards}\n.option {tight}\n.{analysis}\n.end\n")
            run = subprocess.run([spice, folder + "/a.sp", "out=" + folder + "/a.csv", "threads=1"], capture_output=True, text=True, timeout=300)
            wrong = re.findall(r"refused: (.*)|(NOT COMPLETE.*)", run.stdout + run.stderr)
            if wrong or not os.path.exists(folder + "/a.csv"):
                return name, None, " ".join(dict.fromkeys("".join(one) for one in wrong))[:170] or (run.stdout + run.stderr)[-150:]
            wide = 2 if analysis.startswith("ac") else 1
            asked = " ".join(f"real({one}) imag({one})" if wide == 2 else one for one in vectors)
            plot = "setplot noise1\n" if analysis.startswith("noise") else ""
            # Else it opens a thread a processor, and eight of it at a time wait for each other: minutes for a bench of half a second.
            open(folder + "/.spiceinit", "w").write("set num_threads=1\n")
            open(folder + "/n.sp", "w").write(f"ihp\n{library}\n{cards}\n.control\n{loads}set wr_singlescale\nset numdgt=12\noption {tight}\n{analysis}\n{plot}wrdata n.txt {asked}\n.endc\n.end\n")
            try:
                run = subprocess.run([ngspice, "-b", "n.sp"], capture_output=True, text=True, timeout=100, cwd=folder, errors="replace")
            except subprocess.TimeoutExpired:
                return name, None, f"ngspice: no answer to {analysis.split()[0]} in 100 s"
            if not os.path.exists(folder + "/n.txt"):
                return name, None, "ngspice: " + " / ".join(re.findall(r".*(?:rror|failed).*", run.stdout + run.stderr)[:2])[:170]
            names, mine = numbers(folder + "/a.csv")
            theirs = [[float(value) for value in line.split()] for line in open(folder + "/n.txt") if line.strip()]
            columns = [here for one in vectors for here, column in enumerate(names) if column.startswith(one)]
            points = len(mine) == len(theirs) or analysis.startswith("tran")
            if not points or len(columns) != len(theirs[0]) - 1:
                return name, None, f"{len(mine)} points of {len(columns)} columns here, {len(theirs)} of {len(theirs[0]) - 1} in ngspice"
            for k in range(0, len(columns), wide):
                off, largest = apart(analysis, name, mine, theirs, [(columns[k + part], 1 + k + part) for part in range(wide)], wide)
                said.append((off, f"{analysis.split()[0]} {vectors[k // wide]} of {largest:.3g}"))
    worst = max(said)
    return name, worst[0], worst[1]


def loadable(kit, folder):
    """The kit's models in OSDI by their names: what it brings, and what `OPENVAF` makes of its Verilog-A."""
    found = {}
    for model in ("psp103", "r3_cmc", "mosvar"):
        path = os.path.join(kit, "libs.tech", "ngspice", "osdi", model + ".osdi")
        if not os.path.exists(path) and os.environ.get("OPENVAF"):
            path = os.path.join(folder, model + ".osdi")
            source = os.path.join(kit, "libs.tech", "verilog-a", model, model + ".va")
            subprocess.run([os.environ["OPENVAF"], "-D__NGSPICE__", "-o", path, source], check=True, capture_output=True)
        if os.path.exists(path):
            found[model] = path
    return found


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
    with tempfile.TemporaryDirectory() as folder, ThreadPoolExecutor(8) as pool:
        loaded = loadable(kit, folder)
        for model, part in (("r3_cmc", "cornerRES"), ("r3_cmc", "our resistor"), ("mosvar", "varic"), ("mosvar", "varactor")):
            if model not in loaded:
                print(f"passed over, for the kit has no {model}.osdi and OPENVAF names no compiler: what hangs on {model}")
                wanted = [one for one in wanted if part not in one[0] + one[1]]
        for name, off, words in pool.map(judged, [(spice, loading if "MOS" in one[1] or "RES" in one[1] or not one[1] else ngspice, kit, loaded.values(), one) for one in wanted]):
            known = MISSING.get(name if name in MISSING else name.split()[0])
            fails = off is None and not known or off is not None and off > TOLD.get(name, BOUND)
            bad += fails
            good += off is not None and not fails
            print(f"{'BAD ' if fails else ''}{name}: {words if off is None else f'{off:.1e}, {words}'}" + (f"  (known: {known})" if off is None and known else ""))
    print(f"{len(wanted)} benches: {good} within {BOUND:g}, {bad} bad")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
