#!/usr/bin/env python3
"""Generates tests/fixtures/ngspice_noise.zon: ngspice 47's output noise of
small circuits, one or more a model, from 1 Hz to 1 GHz.

Usage:
    python3 -I tests/fixtures/ngspice_noise.py <ngspice> > tests/fixtures/ngspice_noise.zon

The decks, typed once more in tests/device_noise.zig, at ngspice's default
temperature with Newton solved 1e6 times tighter than SPICE:

1. `amplifier`: a common-source nMOS of ngspice's own BSIM4 (level 54) on the
   round-4 deck's card (`tests/cards/bsim4_nch.zon`, its `.model` line
   unchanged), 0.4 um by 0.1 um with its junction areas, its gate at 0.6 V,
   its drain loaded by 10 kohm from 1.2 V.
2. `diode`: ngspice's diode (is 1e-14, rs 10, cjo 1p, tt 1n, kf 1e-14,
   af 1.2) under 1 kohm from 1 V, 1 pF across it.
3. `mirror`: two of the amplifier's transistors, the second twice as wide,
   20 kohm from 1.2 V into the first and 5 kohm on the second's drain.

One a model whose noise the core's own file once lacked, each with its
thermal parts a tenth of the whole or more and its corner inside the band:

4. `bsim3`, `bsim3_charge`: BSIM3v3.3 (level 49), an nMOS with noimod 1 and a
   pMOS with noimod 2, which takes the channel's thermal noise from its charge
   and its flicker from the oxide's traps; both in saturation and
   without overlap or junction charge, as their cards in `device_noise.zig`.
5. `soi_dd`, `soi_fd`: BSIM3SOI's levels 56 and 55, the body floating; `soi_dd_charge`, `soi_fd_charge` by noimod 4 and 2, the channel's noise from its
   charge, behind a resistor large enough that it is most of the output's.
6. `vdmos`: a power MOS in saturation.
7. `resistor`: 1 kohm over another, with KF on a 10 um by 2 um body.

Three whose channel noise is of the current's own slopes:

8. `bsim4_slopes`: the amplifier with tnoimod 1.
9. `mos3`, `jfet2`: MOS level 3 in its linear region, for in saturation
   ngspice's slope by the gate is 4% off its own current's (`mos3load.c` holds
   `vdsat` still in it), and Parker and Skellern's JFET in saturation.

One that ngspice has with one noise in the wrong place (docs/DECISIONS.md M24):

10. `vbic`: a VBIC bipolar with an emitter resistance, across which ngspice puts the noise of RBP: here 1 Mohm, so that it is none.

Two of a real process, whose flicker is of a channel longer than the current's (`lintnoi`):

11. `sky130_n`, `sky130_p`: SkyWater's own 1.8 V transistors (`models/cards/sky130_01v8_tt.sp`, at `version` 4.8.2, the
    model the core holds), 1 um and 2 um by 0.15 um, their gates near the threshold.

One whose flicker source the card puts in one of two places:

12. `hicum_inner`, `hicum_outer`: HICUM/L2 with `cfbe` -1 and -2, its base resistances and its emitter's
    large enough that the places differ by 2.3 at the output and the bias hardly by the two releases' constants.

Of M devices, whose noise is that of as many side by side, each with an AF that is not 1:

13. `jfet2_many`, `mes_many`, `mos9_many`: a JFET and a MESFET of twice the area three times, and MOS level 9 three times.

BSIM3 where its noise takes the channel's charge from CAPMOD 0, and by the two older releases ngspice keeps code for:

14. `bsim3_sheet`: version 3.3.0, capmod 0, noimod 2.
15. `bsim3_older`, `bsim3_older_weak`, `bsim3_oldest`: 3.2.2 and 3.1 with noimod 2, over the threshold by more than 0.1 V, and 3.2.2
    with noimod 3 by less, where they go another way.

And one whose slope by the gate has the mobility's part in it:

16. `vdmos_theta`: a power MOS with THETA and SUBSHIFT, 0.4 V over its threshold.

Per circuit: the output's density at one point a decade, with the flicker
part of its (first) device alone, and the noise integrated over the band,
from ngspice's own run at `PER_DECADE` points a decade. ngspice integrates
each source by the power law through two points, so 1/f exactly; the points
are close enough that a source's fall past a pole is too, to 1e-4. Volts per
root hertz, and volts.
"""
import os
import re
import subprocess
import sys
import tempfile

CARDS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "cards")
PER_DECADE = 50
WIDE = "l=0.1u ad=0.1p as=0.1p pd=1.3u ps=1.3u"
CIRCUITS = {
    "amplifier": (["vdd vdd 0 1.2", "vg g 0 dc 0.6 ac 1", "rl vdd out 10k", f"m1 out g 0 0 nch w=0.4u {WIDE}"], "vg", "onoise.m1.1overf"),
    "diode": (["vin in 0 dc 1 ac 1", "r1 in out 1k", "c1 out 0 1p", "d1 out 0 dm", ".model dm d is=1e-14 rs=10 cjo=1p tt=1n kf=1e-14 af=1.2"], "vin", "onoise_d1_1overf"),
    "mirror": (["vdd vdd 0 dc 1.2 ac 1", "r1 vdd ref 20k", "r2 vdd out 5k", f"m1 ref ref 0 0 nch w=0.4u {WIDE}", f"m2 out ref 0 0 nch w=0.8u {WIDE}"], "vdd", "onoise.m1.1overf"),
    "bsim3": (["vdd vdd 0 3", "vg g 0 dc 1.2 ac 1", "rl vdd out 5k", "m1 out g 0 0 mn w=2u l=0.5u nrd=1 nrs=1",
               ".model mn nmos level=49 version=3.3.0 tox=7n vth0=0.6 u0=400 rsh=150 kf=2e-28 af=1.1 ef=0.95 cgso=0 cgdo=0 cgbo=0 cj=0 cjsw=0 cjswg=0"], "vg", "onoise.m1.1overf"),
    "bsim3_charge": (["vdd vdd 0 3", "vg g 0 dc 1.7 ac 1", "rl out 0 10k", "m1 out g vdd vdd mp w=4u l=0.5u nrd=1 nrs=1",
                      ".model mp pmos level=49 version=3.3.0 tox=7n vth0=-0.6 u0=150 rsh=300 rdsw=500 noimod=2 ef=0.9 cgso=0 cgdo=0 cgbo=0 cj=0 cjsw=0 cjswg=0"], "vg", "onoise.m1.1overf"),
    "soi_dd": (["vdd vdd 0 1.5", "vg g 0 dc 0.8 ac 1", "rl vdd out 2k", "m1 out g 0 0 md w=4u l=0.4u nrd=1 nrs=1",
                ".model md nmos level=56 tox=5n tsi=1e-7 tbox=1e-7 vth0=0.4 u0=400 rsh=200 noimod=3 noif=2"], "vg", "onoise.m1.1overf"),
    "soi_fd": (["vdd vdd 0 1.5", "vg g 0 dc 0.8 ac 1", "rl vdd out 2k", "m1 out g 0 0 mf w=4u l=0.4u nrd=1 nrs=1",
                ".model mf nmos level=55 tox=5n tsi=5e-8 tbox=1e-7 vth0=0.4 u0=400 rsh=200 noimod=4 kf=1e-28 af=1.1 ef=1.05"], "vg", "onoise.m1.1overf"),
    **{f"soi_{name}_charge": (["vdd vdd 0 1.5", "vg g 0 dc 0.8 ac 1", f"rl vdd out {load}", "m1 out g 0 0 mc w=4u l=0.4u",
                                f".model mc nmos level={level} vth0=0.4 noimod={noimod}"], "vg", "onoise.m1.1overf")
       for name, level, noimod, load in (("dd", 56, 4, "8k"), ("fd", 55, 2, "60k"))},
    "vdmos": (["vdd vdd 0 10", "vg g 0 dc 3.5 ac 1", "rl vdd out 50", "m1 out g 0 mv",
               ".model mv vdmos nchan vto=3 kp=0.5 lambda=0.01 rd=2 rs=1 rg=10 cgs=20p cgdmin=2p cgdmax=40p a=1 cjo=30p is=1e-14 rb=0.1 kf=1e-22 af=1.2"], "vg", "onoise_m1_1overf"),
    "resistor": (["vin in 0 dc 2 ac 1", "r1 in out rm r=1k l=10u w=2u", "r2 out 0 1k", ".model rm r kf=1e-19 af=2 ef=0.9"], "vin", "onoise_r1_1overf"),
    "bsim4_slopes": (["vdd vdd 0 1.2", "vg g 0 dc 0.6 ac 1", "rl vdd out 10k", f"m1 out g 0 0 nch w=0.4u {WIDE}"], "vg", "onoise.m1.1overf"),
    "mos3": (["vdd vdd 0 5", "vg g 0 dc 2 ac 1", "rl vdd out 40k", "m1 out g 0 0 m3 w=10u l=2u",
              ".model m3 nmos level=3 vto=0.7 kp=50u tox=20n gamma=0.5 phi=0.7 theta=0.05 kappa=0.2 nsub=1e16 vmax=1e5 kf=1e-26 af=1"], "vg", "onoise_m1_1overf"),
    "jfet2": (["vdd vdd 0 5", "vg g 0 dc -0.5 ac 1", "rl vdd out 1k", "j1 out g 0 j2",
               ".model j2 njf level=2 vto=-2 beta=1m lambda=0.02 rd=20 rs=30 is=1e-14 kf=1e-17 af=1"], "vg", "onoise_j1_1overf"),
    "vbic": (["vdd vdd 0 2", "vg g 0 dc 0.82 ac 1", "rl vdd out 500", "q1 out g 0 0 qv",
              ".model qv npn level=4 is=5e-18 ibei=2e-20 iben=1e-17 ibci=1e-20 cje=3e-13 cjc=8e-14 rcx=8 rbx=12 re=20 rs=20 rbp=1meg tf=1.2p kfn=1e-9"], "vg", "onoise_q1_1overfbe"),
    **{name: (["vdd vdd 0 1.5", "vg g 0 dc 0.8 ac 1", "rl vdd out 1k", "q1 out g 0 0 qh",
               f".model qh npn level=8 flcomp=2.4 c10=2e-30 qp0=2e-14 t0=5e-12 rbx=20 rcx=5 re=200 rbi0=300 kf=1e-7 cfbe={place}"], "vg", "onoise_q1_1overfbe")
       for name, place in (("hicum_inner", -1), ("hicum_outer", -2))},
    "jfet2_many": (["vdd vdd 0 5", "vg g 0 dc -0.5 ac 1", "rl vdd out 200", "j1 out g 0 j2 area=2 m=3",
                    ".model j2 njf level=2 vto=-2 beta=1m lambda=0.02 rd=20 rs=30 is=1e-14 kf=1e-17 af=1.3"], "vg", "onoise_j1_1overf"),
    "mes_many": (["vdd vdd 0 5", "vg g 0 dc -0.5 ac 1", "rl vdd out 200", "z1 out g 0 zm area=2 m=3",
                  ".model zm nmf level=1 vto=-2 beta=1m lambda=0.02 rd=20 rs=30 is=1e-14 kf=1e-17 af=1.3"], "vg", "onoise_z1_1overf"),
    "mos9_many": (["vdd vdd 0 5", "vg g 0 dc 2 ac 1", "rl vdd out 15k", "m1 out g 0 0 m9 w=10u l=2u m=3",
                   ".model m9 nmos level=9 vto=0.7 kp=50u tox=20n gamma=0.5 phi=0.7 theta=0.05 kappa=0.2 nsub=1e16 vmax=1e5 kf=1e-24 af=1.3"], "vg", "onoise_m1_1overf"),
    **{name: (["vdd vdd 0 3", f"vg g 0 dc {gate} ac 1", f"rl vdd out {load}", "m1 out g 0 0 mn w=2u l=0.5u nrd=1 nrs=1",
               f".model mn nmos level=49 {card} tox=7n vth0=0.6 u0=400 rdsw=600 rsh=150 ef=0.95 cgso=0 cgdo=0 cgbo=0 cj=0 cjsw=0 cjswg=0"], "vg", "onoise.m1.1overf")
       for name, card, gate, load in (("bsim3_sheet", "version=3.3.0 capmod=0 noimod=2", 1.2, "5k"), ("bsim3_older", "version=3.2.2 noimod=2", 1.2, "5k"),
                                      ("bsim3_older_weak", "version=3.2.2 noimod=3", 0.62, "50k"), ("bsim3_oldest", "version=3.1 noimod=2", 1.2, "5k"))},
    "vdmos_theta": (["vdd vdd 0 10", "vg g 0 dc 3.4 ac 1", "rl vdd out 50", "m1 out g 0 mv",
                     ".model mv vdmos nchan vto=3 kp=0.5 lambda=0.01 theta=0.8 subshift=0.2 cgs=20p cgdmin=2p cgdmax=40p a=1 cjo=30p is=1e-14 kf=1e-22 af=1.2"], "vg", "onoise_m1_1overf"),
    "sky130_n": (["vdd vdd 0 1.8", "vg g 0 dc 0.7 ac 1", "rl vdd out 10k",
                  "m1 out g 0 0 sky130_nfet_01v8 w=1u l=0.15u ad=0.265p as=0.265p pd=2.53u ps=2.53u nrd=0 nrs=0"], "vg", "onoise.m1.1overf"),
    "sky130_p": (["vdd vdd 0 1.8", "vg g 0 dc 0.8 ac 1", "rl out 0 10k",
                  "m1 out g vdd vdd sky130_pfet_01v8 w=2u l=0.15u ad=0.53p as=0.53p pd=4.53u ps=4.53u nrd=0 nrs=0"], "vg", "onoise.m1.1overf"),
}


def card():
    with open(os.path.join(CARDS, "bsim4_nch.zon")) as handle:
        line = re.search(r'\.line = "([^"]*)"', handle.read()).group(1)
    return re.sub(r"^\.model\s+\S+", ".model nch", line, flags=re.I)


def kit():
    with open(os.path.join(CARDS, "..", "..", "models", "cards", "sky130_01v8_tt.sp")) as handle:
        return handle.read().replace("version=4.5", "version=4.8.2")


def run(ngspice, lines, source, flicker, more):
    with tempfile.TemporaryDirectory() as work:
        out = os.path.join(work, "out")
        path = os.path.join(work, "deck.cir")
        with open(path, "w") as handle:
            handle.write("\n".join([
                "* generated by tests/fixtures/ngspice_noise.py", *([card() + more] if any(" nch " in line for line in lines) else []), *([kit()] if any(" sky130_" in line for line in lines) else []), *lines,
                ".options reltol=1e-9 vntol=1e-12 abstol=1e-18 itl1=1000",
                ".control", "set wr_singlescale", "option numdgt=17", f"noise v(out) {source} dec {PER_DECADE} 1 1g 1", "setplot noise1",
                f"let flicker = {flicker}", f"wrdata {out} onoise_spectrum flicker", "setplot noise2", "print onoise_total", "quit", ".endc", ".end", ""]))
        log = subprocess.run([ngspice, "-b", path], check=True, capture_output=True, text=True).stdout
        with open(out) as handle:
            rows = [[float(value) for value in line.split()] for line in handle.read().splitlines() if line.strip()]
    assert len(rows) == 9 * PER_DECADE + 1, "a point missing"
    return rows[::PER_DECADE], float(re.search(r"onoise_total = ([-+0-9.e]+)", log).group(1))


def main():
    if len(sys.argv) != 2:
        sys.stderr.write(__doc__)
        return 2
    ngspice = sys.argv[1]
    version = subprocess.run([ngspice, "-v"], check=True, capture_output=True, text=True).stdout
    version = next(line for line in version.splitlines() if "ngspice-" in line).strip(" *").split()[0]
    lines = [f"// Generated by tests/fixtures/ngspice_noise.py from {version}.",
             "// Do not edit: rerun the generator. Hertz, volts per root hertz, volts.", ".{", f"    .version = \"{version}\",", f"    .per_decade = {PER_DECADE},"]
    for name, (deck, source, flicker) in CIRCUITS.items():
        rows, total = run(ngspice, deck, source, flicker, " tnoimod=1" if name == "bsim4_slopes" else "")
        lines += [f"    .{name} = .{{", f"        .integrated = {total!r},", "        .points = .{"]
        lines += [f"            .{{ .hertz = {hertz!r}, .total = {density!r}, .flicker = {part!r} }}," for hertz, density, part in rows]
        lines += ["        },", "    },"]
    sys.stdout.write("\n".join(lines + ["}"]) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
