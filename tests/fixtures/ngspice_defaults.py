#!/usr/bin/env python3
"""Generates tests/fixtures/ngspice_defaults.zon: what one device of a card with little on it draws in ngspice.

Usage:
    python3 -I tests/fixtures/ngspice_defaults.py <ngspice 47> <ngspice's head> > tests/fixtures/ngspice_defaults.zon

A model that is right with every parameter given can be wrong with few: ngspice fills in what a card leaves out by rules of its
own (a bipolar's base area is its emitter's, a drain without squares has one). So each card here leaves out what a user leaves
out, or uses a value beyond the textbook's range that ngspice takes. The device stands at `BIASES` points at once, a copy
each, every terminal on a source of its own: the current of each at rest, and at 1 MHz with 1 V at the second terminal (gate,
base) and then at the first (drain, collector, anode), solved a million times tighter than SPICE, or ten thousand where it cannot be. Amperes, into the source.

Release 47 judges them all but a diode's recombination in reverse, which it holds at -3 vte and its head does not, and the bipolars whose area is not 1: it multiplies their base-collector current by the area twice
(`bjttemp.c`), which the head repairs (c071439; built from 5314f238 of 23 December 2026).
"""
import itertools
import os
import re
import subprocess
import sys
import tempfile

HERTZ = 1e6
MOS = list(itertools.product((0.1, 1.0, 4.0), (0.3, 1.2, 2.0, 5.0), (0.0, -1.5))) + [(-1.3, g, -2.1) for g in (-0.9, 0.7, 3.1)]  # the last three with drain and source exchanged
REST = [(0.0, g, b) for g in (0.2, 0.45, 0.6, 0.8, 1.5, 5.0) for b in (0.0, -1.5)]
SHORT = list(itertools.product((0.1, 0.9, 1.8), (-1.0, 0.0, 0.6, 1.2), (0.0, -0.5)))  # of channels of 0.15 um and under, the gate below the source too
JFET = list(itertools.product((0.1, 1.0, 4.0), (-1.5, -0.5, 0.2)))
FORWARD = MOS[:24]
EXCHANGED = [(d, g) for d in (-0.6, -0.2, 0.8) for g in (-1.5, -0.6, 0.0)]
def reversed_at(supply):
    """The channel run backwards: the drain and the body half the supply and all of it under the source, the gate over the drain."""
    return [tuple(round(part * supply, 6) for part in (-below, gate - below, -below)) for below in (0.5, 1.0) for gate in (0.4, 0.6, 1.0)]


BODY_FORWARD = [(0.0, 0.0, 0.5), (0.0, 0.0, 0.7), (-0.6, -0.6, 0.0)]  # the body over the drain
NO_GATE = [(-0.65, -0.65, 0.0), (-0.5, -0.5, 0.0), (0.0, -0.5, 0.6), (0.0, -0.5, 0.7), (1.8, -0.5, 0.0)]  # the channel off, a junction forward, and both in reverse
TINY_BODY = [(0.0, 0.0, 2.5), (0.0, 0.0, 2.7), (-2.6, -2.6, 0.0)]
BIPOLAR = list(itertools.product((0.1, 0.6, 3.0), (0.3, 0.6, 0.75, 0.85)))
DIODE = [(volts, 0.0) for volts in (-6.05, -5.95, -3.0, -0.5, -0.09, -0.06, 0.2, 0.4, 0.55, 0.7)]
JUNCTIONS = "cj=3e-4 cjsw=2e-10 pb=0.8"
OLD = "vto=0.7 uo=600 tox=2e-8 nsub=1e16 rsh=40 cgso=2e-10 cgdo=2e-10 " + JUNCTIONS
AREAS = "w=2e-5 l=2e-6 ad=4e-11 as=6e-11 pd=2.4e-5 ps=2.6e-5"
# Name: model of the core, ngspice's device letter and model type (n, p), what both cards say (of BSIM4 over the bench's card, or a file of models/cards), the device's line, its biases, who judges.
CARDS = {
    "bipolar_area": ("gummel_poon", "q", ("npn", "pnp"), "is=1e-16 bf=80 vaf=60 rb=200 rc=50 re=5 cje=4e-14 cjc=3e-14 cjs=5e-14 mjs=0.4 isc=1e-15 tf=5e-11 tr=1e-9", "area=8", BIPOLAR, "head"),
    "bipolar_areas": ("gummel_poon", "q", ("npn", "pnp"), "is=1e-16 cjc=3e-14 cjs=5e-14 mjs=0.4", "area=8 areab=3 areac=5", BIPOLAR, "head"),
    # Excess phase: 30 degrees at 80 MHz, so the collector's current turns by 0.0066 at 1 MHz; the substrate off ground. Without VAF and out of
    # saturation: what the base-collector voltage does to the current ngspice's AC does not delay (`bjtacld.c`), its transient does (`bjtload.c`), as the model.
    "bipolar_phase": ("gummel_poon", "q", ("npn", "pnp"), "is=1e-16 bf=80 rb=200 rc=50 re=5 cje=4e-14 cjc=3e-14 cjs=5e-14 mjs=0.4 tf=2e-9 tr=1e-9 ptf=30", "", [(c, b, -2.0) for c in (1.5, 3.0) for b in (0.6, 0.75, 0.85)], ""),
    # The junctions' own currents beside IS, which only both together replace; the substrate's area is then the collector's of an npn, the base's of a lateral pnp.
    "bipolar_two_currents": ("gummel_poon", "q", ("npn", "pnp"), "is=1e-16 ibe=3e-16 ibc=7e-16 bf=80 nf=1.1 nr=1.2 iss=2e-16 ns=1.15 cjc=3e-14 cjs=5e-14 tnom=55", "area=2 areab=3 areac=5", BIPOLAR, "head"),
    # Leakages over 1e-4 are multiples of IS, SPICE2's C2 and C4 under one name with ISE and ISC.
    "bipolar_multiples": ("gummel_poon", "q", ("npn", "pnp"), "is=1e-16 ise=30 ne=1.8 c4=200 nc=1.7 bf=80", "area=2", BIPOLAR, "head"),
    # The epitaxial layer in saturation (Kull), its two charges and its three temperatures; the collector's resistance outside it.
    "bipolar_epitaxy": ("gummel_poon", "q", ("npn", "pnp"), "is=1e-15 bf=80 rc=3 cjc=3e-14 xcjc=0.6 tr=1e-9 rco=40 vo=3 gamma=2e-9 qco=4e-12 quasimod=1 tnom=50", "area=3 m=2", BIPOLAR, "head"),
    "bipolar_epitaxy_cold": ("gummel_poon", "q", ("npn", "pnp"), "is=1e-15 bf=80 rco=40 qco=4e-12 cjs=5e-14", "", BIPOLAR, "head"),
    # The kits' diodes: knees far under the currents, the bottom's and the sidewall's apart; the sidewall on the bottom's characteristic, silent in
    # breakdown; recombination in reverse, which release 47 holds at -3 vte and its head does not; a plate with its oxide and one without.
    "diode_knees": ("diode", "d", ("d",), "is=2e-9 n=1.05 jsw=3e-9 ikf=1e-9 ikr=1e-10 ikp=1e-5 jtun=1e-13 jtunsw=2e-13 rs=2 cjo=1e-13 cjp=2e-13 bv=6 ibv=1e-6", "area=2 pj=3", DIODE, "head"),
    # The current at the breakdown voltage is per area, which release 47 leaves out at level 1.
    "diode_breakdown": ("diode", "d", ("d",), "is=1e-12 bv=2.5 ibv=1e-3 rs=10 isr=1e-11", "area=8", DIODE, "head"),
    "diode_recombination": ("diode", "d", ("d",), "is=1e-15 isr=1e-10 ikr=1e-9 ikf=1e-4 cjo=1e-13 tt=1e-8", "", DIODE, "head"),
    "diode_many": ("diode", "d", ("d",), "is=1e-15 cjo=1e-13 tt=1e-8", "area=2 m=3", DIODE, ""),  # of which gmin counts once
    "diode_plates": ("diode", "d", ("d",), "is=1e-15 level=3 xom=5000 lp=5e-6 wp=5e-6", "lm=1e-5 wm=1e-5", DIODE, ""),
    # SkyWater's diodes have a resistance under a nano-ohm.
    "diode_nanohm": ("diode", "d", ("d",), "is=1e-9 rs=9.81e-10", "area=5", [(0.8, 0.0), (0.9, 0.0), (1.0, 0.0)], ""),
    "mos1": ("mos1", "m", ("nmos", "pmos"), f"level=1 lambda=0.02 {OLD} mj=1.067 mjsw=1.2 ld=-1e-7", AREAS, MOS, ""),
    "mos2": ("mos2", "m", ("nmos", "pmos"), f"level=2 lambda=0.02 {OLD} mj=1.067 mjsw=1.2 ld=-1e-7", AREAS, MOS, ""),
    "mos3": ("mos3", "m", ("nmos", "pmos"), f"level=3 {OLD.replace('rsh=40 ', '')} mj=1.067 mjsw=1.2 fc=0 ld=-1e-7", AREAS, MOS, ""),
    "mos6": ("mos6", "m", ("nmos", "pmos"), f"level=6 kc=4e-5 {OLD} mj=1.067 mjsw=1.2 ld=-1e-7", AREAS, MOS, ""),
    # NSUB without TOX, and many devices side by side where a rule is for one.
    "mos1_bare": ("mos1", "m", ("nmos", "pmos"), "level=1 vto=0.7 kp=3e-5 gamma=0.5 nsub=1e16 lambda=0.02 cbd=0 cbs=0 cj=3e-4", AREAS, MOS, ""),
    # A transistor of a converter in the coverage table: VMAX over 0.2 um, whose saturation voltage is the least root of a quartic; without its RSH, so that its charges stand alone.
    "mos2_vmax": ("mos2", "m", ("nmos", "pmos"), "level=2 cgdo=2.89e-10 cgso=2.89e-10 cj=0.000327 cjsw=1.74e-10 gamma=0.639243 kp=6.32664e-05 mj=0.99 mjsw=0.195 neff=4.6883 nfs=4.55168e12 nss=3e10 nsub=1.066e16 phi=0.31 tox=2.25e-08 ucrit=174667 uexp=0.0461235 uo=1215.74 vmax=177269 vto=0.62249 xj=9e-07", "w=2.5e-6 l=2e-7 ad=2e-12 as=1.125e-12 pd=4.1e-6 ps=9e-7", MOS, ""),
    # At rest, drain and source at one voltage: no current, and the linear region's conductance, which is all that holds a node behind a pass gate.
    # Without surface states none either while the gate is under the threshold, and with them its exponential.
    "mos2_rest": ("mos2", "m", ("nmos", "pmos"), "level=2 cj=0.000363 cjsw=1.83e-10 delta=2.72869 gamma=0.399818 kp=4.769e-05 mj=0.916 mjsw=0.195 neff=2.18502 nss=3e10 nsub=1.79246e16 phi=0.85 tox=2.15e-08 ucrit=200 uexp=0.0177713 uo=683.594 vmax=81459.2 vto=0.688434 xj=9e-07", "w=5.6e-6 l=1.1e-6 ad=1e-11 as=1e-11 pd=1e-5 ps=1e-5", REST, ""),
    "mos2_rest_states": ("mos2", "m", ("nmos", "pmos"), "level=2 cj=0.000327 cjsw=1.74e-10 gamma=0.639243 kp=6.32664e-05 mj=0.99 mjsw=0.195 neff=4.6883 nfs=4.55168e12 nss=3e10 nsub=1.066e16 phi=0.31 tox=2.25e-08 ucrit=174667 uexp=0.0461235 uo=1215.74 vmax=177269 vto=0.62249 xj=9e-07", "w=2.5e-6 l=2e-7 ad=2e-12 as=1e-12 pd=4e-6 ps=1e-6", REST, ""),
    "mos2_narrow": ("mos2", "m", ("nmos", "pmos"), "level=2 vto=0.7 kp=3e-5 gamma=0.5 tox=2e-8 lambda=0.15 delta=2 is=1e-10 cbd=0 cbs=0 cj=3e-4", "w=2e-6 l=5e-7 ad=4e-11 as=6e-11 m=3", MOS, ""),
    "mos3_many": ("mos3", "m", ("nmos", "pmos"), "level=3 vto=0.7 kp=2e-8 gamma=0.5 tox=2e-8 nsub=1e15 vmax=1e6 cbd=0 cbs=0 cj=3e-4", "w=1e-5 l=1e-5 ad=4e-11 as=6e-11 m=50", MOS, ""),
    "mos6_bare": ("mos6", "m", ("nmos", "pmos"), "level=6 vto=0.7 kc=4e-5 gamma=0.5 nsub=1e16", "w=2e-5 l=2e-6 m=3", MOS, ""),
    "mos9_junctions": ("mos9", "m", ("nmos", "pmos"), "level=9 vto=0 kp=3e-5 gamma=0 tox=2e-8 nsub=1e16 is=1e-10 js=1e-4 cbd=0 cj=3e-4", "w=2e-5 l=2e-6 ad=4e-11", MOS, ""),
    "jfet2_hot": ("jfet2", "j", ("njf", "pjf"), "level=2 vto=-1.8 beta=1e-3 n=1.3 p=2.5 q=1.8 lambda=0.02 delta=0.5 lfgam=0.05 lfg1=0.01 lfg2=0.02 hfeta=0.03 hfe1=0.01 hfe2=0.02 taug=1e-7 taud=2e-7 cgs=1e-12 cgd=5e-13 cds=2e-13 vst=0.05 rd=5 rs=5", "area=2 temp=85", JFET, ""),
    # A card that asks for the check: A2 over 1 is 1 then, and A1 0 with it.
    "bsim3_checked": ("bsim3", "m", ("nmos", "pmos"), "level=49 version=3.3.0 paramchk=1 a1=0.02 a2=1.118 tox=1e-8", "w=1e-5 l=1e-6", SHORT, ""),
    # BSIM3's charges by each of its four models, by each version ngspice keeps code of its own for, with bins, overlaps and junctions.
    "bsim3_sheet": ("bsim3", "m", ("nmos", "pmos"), "level=49 version=3.2.4 capmod=0 xpart=1 tox=9e-9 cgso=2e-10 cgdo=3e-10 cgbo=1e-10 cj=1e-3 cjsw=3e-10 pb=0.8", "w=1e-5 l=1e-6 ad=1e-11 as=2e-11 pd=2.2e-5 ps=2.4e-5", SHORT, ""),
    "bsim3_bins": ("bsim3", "m", ("nmos", "pmos"), "level=49 version=3.2.2 capmod=2 xpart=0.5 binunit=2 tox=5.8e-9 nch=2.4e17 k1=0.33 k2=0.04 lk1=9e-8 wk1=3e-8 pk1=-2.4e-14 lk2=-3.2e-8 la0=6.4e-7 a0=-1 lags=1.1e-6 ags=-4 lkt1=-1.7e-8 tnom=45 cgsl=1e-10 cgdl=2e-10 tcj=1e-3 tpb=1e-3", "w=5e-6 l=2.5e-7 ad=3e-12 as=3e-12 pd=1.1e-5 ps=3e-6", SHORT, ""),
    "bsim3_first": ("bsim3", "m", ("nmos", "pmos"), "level=49 version=3.1 tox=7e-9 capmod=1 dlc=2e-8 clc=3e-7 js=1e3", "w=1e-5 l=5e-7 ad=1e-11 as=1e-11 pd=2.2e-5 ps=2.2e-5", [bias for bias in SHORT if bias[1] > 1], ""),  # 47 has gmin twice at the bulk, whose junctions leak 1e4 times that
    "bsim3_layer": ("bsim3", "m", ("nmos", "pmos"), "level=49 version=3.3.0 capmod=3 xpart=0 tox=4e-9 nch=4e17 ngate=1e20", "w=1e-5 l=5e-7 ad=1e-11 as=1e-11 pd=2.2e-5 ps=2.2e-5", SHORT, ""),
    # The charge layer's thickness is an exponential here that its smoothing holds: the slope is that times 1 - 1.
    "bsim3_strong_gate": ("bsim3", "m", ("nmos", "pmos"), "level=49 version=3.3.0 capmod=3 tox=2e-9 nch=2e16", "w=5e-6 l=5e-6", [(0.1, 5.0, -1.5), (0.1, 6.0, -1.5), (1.0, 6.0, -1.5)], ""),
    # SkyWater's latch transistor, of its memory cell.
    # At rest alone: at CAPMOD 3 ngspice's small signal is up to 1% off the slope of its own charges, whose ramp in time is ours to five digits (docs/DECISIONS.md M18).
    "sky130_latch": ("bsim3", "m", ("nmos", "pmos"), "sky130_memory_tt.sp", "w=2.1e-7 l=1.5e-7 ad=5e-14 as=5e-14 pd=9e-7 ps=9e-7", reversed_at(1.8), ""),
    "b3soifd_checked": ("b3soifd", "m", ("nmos", "pmos"), "level=55 paramchk=1 a1=0.02 a2=1.118", "w=1e-5 l=1e-6", [(first, second) for first, second, _ in SHORT[::2]], ""),
    # What ngspice sets by the polarity, on cards that say nothing.
    "vdmos_bare": ("vdmos", "mv", ("vdmos nchan", "vdmos pchan"), "", "", [(d, g) for d in (0.2, 2.0, 8.0) for g in (2.0, 4.0, 7.0)], ""),
    # Hot, its threshold falling as ngspice's own example cards have it; its mobility by the volts over the threshold, at the threshold too.
    "vdmos_hot": ("vdmos", "mv", ("vdmos nchan", "vdmos pchan"), "vto=4 kp=5.9 lambda=.001 ksubthres=.27 tcvth=-0.0065 mu=-1.27", "temp=100", [(d, g) for d in (0.2, 2.0, 20.0) for g in (3.0, 4.2, 6.0)], ""),
    "vdmos_theta": ("vdmos", "mv", ("vdmos nchan", "vdmos pchan"), "vto=3 kp=20 theta=0.4 subshift=0.2", "", [(d, g) for d in (0.2, 2.0, 8.0) for g in (3.0, 3.1, 6.0)], ""),
    "hfet1_bare": ("hfet1", "z", ("nhfet", "phfet"), "level=5", "l=1e-6 w=2e-5", [(d, g) for d in (0.1, 0.8, 2.0) for g in (-0.2, 0.3, 0.7)], ""),
    "hfet2_bare": ("hfet2", "z", ("nhfet", "phfet"), "level=6", "l=1e-6 w=2e-5", [(d, g) for d in (0.1, 0.8, 2.0) for g in (-0.2, 0.3, 0.7)], ""),
    # Electron-volts and Celsius on the card, joules and kelvin in the model.
    "mesa_units": ("mesa", "z", ("nmf",), "level=2 phib=0.55 phib1=2e-5 tlambda=900 teta0=1200 teta1=20 tmu=40 xtm0=0.8 rd=5 rs=5", "l=1e-6 w=2e-5 ts=60 td=60", [(d, g) for d in (0.1, 0.8, 2.0) for g in (-0.8, -0.2, 0.4)], ""),
    # Its junctions' potentials are 0 where not given, which ngspice raises to 0.1.
    "bsim2_junctions": ("bsim2", "m", ("nmos", "pmos"), "level=5 vfb=-0.8 phi=0.75 k1=0.6 mu0=500 tox=0.02 vdd=5 vgg=5 vbb=-5 n0=1.4 cj=3e-4 cjsw=2e-10 mj=0.5 mjsw=0.33", AREAS, FORWARD, ""),
    # An element without areas has none, whatever the card says of a drawn diffusion.
    "bsim2_no_areas": ("bsim2", "m", ("nmos", "pmos"), "level=5 vfb=-0.8 phi=0.75 k1=0.6 mu0=500 tox=0.02 vdd=5 vgg=5 vbb=-5 n0=1.4 cj=3e-4 cjsw=2e-10 mj=0.5 mjsw=0.33 js=1e-2 wdf=5 dell=2", "w=2e-5 l=2e-6", FORWARD, ""),
    "bsim1_junctions": ("bsim1", "m", ("nmos", "pmos"), "level=4 vfb=-0.8 phi=0.75 k1=0.6 muz=500 mus=520 tox=0.02 vdd=5 n0=1.4 cj=3e-4 cjsw=2e-10 mj=0.5 mjsw=0.33", AREAS, FORWARD, ""),
    "bsim1_partition": ("bsim1", "m", ("nmos", "pmos"), "level=4 vfb=-0.8 phi=0.75 k1=0.6 muz=500 mus=520 tox=0.02 vdd=5 n0=1.4 xpart=1", "w=2e-5 l=2e-6", FORWARD, ""),
    # The collector's resistance under high current: HRCF is 1 where not given, and read where VO is.
    "vbic_drift": ("vbic13_4t", "q", ("npn", "pnp"), "level=4 is=5e-18 ibei=2e-20 ibci=1e-20 rci=300 vo=1 gamm=1e-11 vef=60", "", [(c, b) for c in (0.1, 0.6, 3.0) for b in (0.6, 0.75, 0.85)], ""),
    # At rest alone: in reverse `b1ld.c` and `b2ld.c` keep the drain's capacitances from where nothing was put, and only the transient has them right.
    "bsim1_reversed": ("bsim1", "m", ("nmos", "pmos"), "level=4 vfb=-0.8 phi=0.75 k1=0.6 muz=500 mus=520 tox=0.02 vdd=5 n0=1.4", AREAS, MOS[24:], ""),
    "bsim2_reversed": ("bsim2", "m", ("nmos", "pmos"), "level=5 vfb=-0.8 phi=0.75 k1=0.6 mu0=500 tox=0.02 vdd=5 vgg=5 vbb=-5 n0=1.4", AREAS, MOS[24:], ""),
    # Drain and source exchanged beside the ordinary way. Without the second JFET's traps and heat, and without the HFETs, which ngspice has wrong there (docs/DECISIONS.md M13);
    # MESA against the head, for 47 computes every transistor after a reversed one as reversed; without series resistances, which would mix the slopes of its
    # reversed current, whose `gm` nobody turns round (`mesaload.c:450`), into its charges.
    "jfet_reversed": ("jfet", "j", ("njf", "pjf"), "is=1e-11 vto=-1.8 beta=1e-3 lambda=0.02 b=0.6 cgs=1e-12 cgd=5e-13 rd=5 rs=5", "area=2", EXCHANGED, ""),
    "jfet2_reversed": ("jfet2", "j", ("njf", "pjf"), "level=2 vto=-1.8 beta=1e-3 p=2.5 q=1.8 lambda=0.02 lfgam=0.05 lfg1=0.01 lfg2=0.02 cgs=1e-12 cgd=5e-13 cds=2e-13 vst=0.05", "area=2", EXCHANGED, ""),
    "mes_reversed": ("mes", "z", ("nmf", "pmf"), "level=1 is=1e-11 vto=-1.8 beta=2e-3 b=0.4 alpha=2.5 lambda=0.02 cgs=1e-12 cgd=5e-13", "area=2", EXCHANGED, ""),
    "mesa_reversed": ("mesa", "z", ("nmf",), "level=3", "l=1e-6 w=2e-5", EXCHANGED, "head"),
    "vbic": ("vbic13_4t", "q", ("npn", "pnp"), "level=4 is=5e-18 ibei=2e-20 ibci=1e-20 cje=3e-14 cjc=8e-15 cjcp=1.5e-14 isp=1e-19 tf=1.2e-12 rcx=8 rbx=12 re=2 rs=20", "", BIPOLAR, ""),
    # Junctions that pass smoothly into their straight part, each by a width of its own; the reach-through of the collector's beside it.
    "vbic_smooth": ("vbic13_4t", "q", ("npn", "pnp"), "level=4 is=5e-18 ibei=2e-20 ibci=1e-20 cje=3e-14 cjc=8e-15 cjep=5e-15 cjcp=1.5e-14 isp=1e-19 rcx=8 rbx=12 re=2 rs=20 aje=0.5 ajc=0.3 ajs=0.4 vrt=2 art=0.1", "", BIPOLAR, ""),
    # Without its outer resistances, whose nodes are then the terminals; and its leakage by GMIN, which is the device's and not its area's or its copies'.
    # Not at 0.3 V, where the head's four currents miss each other by 6e-12 A, and only when it solves to under 1e-6.
    "vbic_bare": ("vbic13_4t", "q", ("npn", "pnp"), "level=4 is=1e-15 ibei=1e-17 ibci=1e-17 rci=20 rbi=20 rbp=20", "area=8", [bias for bias in BIPOLAR if bias[1] > 0.5], "head"),
    # Amperes through its junctions, which the file had as straight lines from 1 A on.
    "vbic_amperes": ("vbic13_4t", "q", ("npn", "pnp"), "level=4 is=1e-13 ibei=1e-14 ibci=1e-15 rcx=0.05 rbx=0.05 re=0.02 rs=1", "", [bias for bias in BIPOLAR if bias[1] > 0.7], "head"),
    "vbic_leakage": ("vbic13_4t", "q", ("npn", "pnp"), "level=4 is=1e-20 ibei=1e-22 ibci=1e-22 rcx=8 rbx=12 re=2 rs=20", "area=4 m=3", BIPOLAR, "head"),
    "bsim4_delvto": ("bsim4va", "m", ("nmos", "pmos"), "", "w=1e-6 l=1e-7 delvto=-0.05", [(d / 3, g / 4, b / 3) for d, g, b in MOS], ""),
    "bsim4_ends": ("bsim4va", "m", ("nmos", "pmos"), "rsh=20", "w=1e-6 l=1e-7 nrd=3 nrs=1", SHORT, ""),
    # A wide finger has a fraction of a square, and a layout's reader may give a fraction of a finger.
    "bsim4_squares": ("bsim4va", "m", ("nmos", "pmos"), "rsh=473", "w=3e-6 l=1.5e-7 nrd=0.0467 nrs=0.5", SHORT, ""),
    "bsim4_fingers": ("bsim4va", "m", ("nmos", "pmos"), "geomod=1 rgeomod=1 rsh=20 cjs=1e-3 cjsws=1e-10 dmcg=1e-7 dmci=1e-7", "w=3e-6 l=1.5e-7 nf=2.5", SHORT, ""),
    # The multiplier of the mobility, over stress and the well's edge; 47 forgets those two (b4temp.c), so the head judges.
    "bsim4_mulu0": ("bsim4va", "m", ("nmos", "pmos"), "saref=1e-6 sbref=1e-6 ku0=-3e-8 wpemod=1 ku0we=2e-3 scref=1e-6", "w=1e-6 l=1e-7 sa=3e-7 sb=3e-7 sca=20 scb=0.02 scc=0.002 mulu0=0.8", SHORT, "head"),
    # The physical oxide alone: the electrical one follows from it, and the fringe capacitance from that.
    "bsim4_oxide_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 toxp=1.5e-9 dtox=3e-10", "w=1e-6 l=1e-7", SHORT, ""),
    # What a card leaves out (the bench's own, with these beside), each where the default was another than `b4set.c`'s: the widths' terms beside others of their kind that are given;
    # tunnelling to the body; a metal gate; two models of the mobility; a device without a size.
    "bsim4_widths": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 binunit=2 wlpe0=-3.6e-14 plpe0=2e-21", "w=1e-6 l=1e-7", SHORT, ""),
    "bsim4_width_of_length": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 lw=3e-15", "w=1e-6 l=1e-7", SHORT, ""),
    "bsim4_body_tunnel": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 toxe=1.8e-9 igbmod=1", "w=1e-6 l=1e-7", SHORT, ""),
    "bsim4_metal_gate": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 mtrlmod=1 eot=1.2e-9 nsub=1e17", "w=1e-6 l=1e-7", SHORT, ""),
    "bsim4_mobility_5": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 mobmod=5", "w=1e-6 l=1e-7", SHORT, ""),
    "bsim4_mobility_6": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 mobmod=6", "w=1e-6 l=1e-7", SHORT, ""),
    "bsim4_sizeless": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2", "", MOS, ""),
    # Found by random cards, each struck down to what it was wrong by (research/models/transistor_cards.py); bare, over no other card.
    "bsim4_overlap_below_zero_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 cgsl=2.5e-10 dlc=5e-9", "w=1e-6 l=1e-7", SHORT, ""),
    "bsim4_ends_by_shape_8_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 rsh=15.64 rgeomod=8", "w=1e-6 l=1e-7", SHORT, ""),
    "bsim4_metal_gate_substrate_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 mtrlmod=1 epsrsub=11.14", "w=1e-6 l=1e-7", SHORT, ""),
    "bsim4_metal_gate_shift_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 mtrlmod=1", "w=1e-6 l=1e-7 delvto=0.3", SHORT, ""),
    "bsim4_channel_tunnel_depleted_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 igcmod=2 ngate=5e19 toxe=1e-9", "w=1e-6 l=5e-6", SHORT, ""),
    "bsim4_body_tunnel_depleted_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 igbmod=1 ngate=5e19 toxe=1e-9", "w=5e-6 l=5e-6", SHORT, ""),
    "bsim4_ends_no_pitch_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 rsh=16.88 rgeomod=7 dmcgt=3.59e-8", "w=1e-6 l=1e-7", SHORT, ""),
    "bsim4_tunnel_ends_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 igcmod=1 dlcig=2e-9 toxe=1e-9", "w=1e-6 l=1e-7", SHORT, ""),
    "bsim4_tunnel_ends_below_zero_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 igcmod=1 pigcd=1 lint=-2e-9 toxe=1e-9", "w=1e-6 l=1e-7", SHORT, ""),
    # Two fingers have no end diffusion at the one side: dmdg over none of them is 0 / 0, which is a short.
    "bsim4_ends_none_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 rsh=7 geomod=5", "w=1e-6 l=1e-7 nf=2 rgeomod=7", SHORT, ""),
    # A transistor that shares its source with its neighbour, as extracted ones do: the area is counted once.
    "bsim4_source_shared_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2", "w=1e-6 l=1e-7 ad=1e-13 pd=1.2e-6 as=0 ps=0", BODY_FORWARD, ""),
    # Six volts over 1.5 nm: the thickness of the charge layer before its smoothing is e^30 of what it is after.
    "bsim4_strong_gate_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 toxe=1.8e-9 toxp=1.5e-9", "w=5e-6 l=5e-6", [(0.1, 5.0, -1.5), (0.1, 6.0, -1.5), (1.0, 6.0, -1.5)], ""),
    "bsim4_vbx_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 vbx=-1.9", "w=1e-6 l=1e-7", SHORT, ""),
    # Off its nominal temperature: the laws of two parameters of the mobility, the second under each tempmod that forgot it.
    "bsim4_warm_ucs_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 mobmod=3 ud=0.5 ucste=-1 tnom=60", "w=1e-6 l=1e-7", SHORT, ""),
    "bsim4_warm_ud_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 ud=1e16 ud1=3e16 tnom=60", "w=1e-6 l=1e-7", SHORT, ""),
    "bsim4_warm_ud_by_ratio_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 ud=1e16 ud1=0.02 tempmod=1 tnom=60", "w=1e-6 l=1e-7", SHORT, ""),
    "bsim4_gate": ("bsim4va", "m", ("nmos", "pmos"), "rgatemod=2 rshg=5", "w=1e-6 l=1e-7", SHORT, ""),
    # Two kits' own, driven backwards as a pass gate is: no bench of their makers has the drain under the source. With areas, as a kernel's cards have them.
    "sky130_reversed": ("bsim4va", "m", ("nmos", "pmos"), "sky130_01v8_tt.sp", "w=1e-6 l=1.5e-7 ad=2.65e-13 as=2.65e-13 pd=2.53e-6 ps=2.53e-6 nrd=0 nrs=0", reversed_at(1.8), ""),
    "sky130_reversed_drawn": ("bsim4va", "m", ("nmos", "pmos"), "sky130_01v8_tt.sp", "w=1e-6 l=1.5e-7 ad=2.9e-13 as=2.9e-13 pd=2.58e-6 ps=2.58e-6 nrd=0.29 nrs=0.29", reversed_at(1.8), ""),
    "sky130_5v_reversed": ("bsim4va", "m", ("nmos", "pmos"), "sky130_g5v0d10v5_tt.sp", "w=1e-6 l=5e-7 ad=2.65e-13 as=2.65e-13 pd=2.53e-6 ps=2.53e-6 nrd=0 nrs=0", reversed_at(5.0), ""),
    "gf180_3v_reversed": ("bsim4va", "m", ("nmos", "pmos"), "gf180_03v3_typical.sp", "w=1e-6 l=2.8e-7 ad=2.65e-13 as=2.65e-13 pd=2.53e-6 ps=2.53e-6 nrd=0 nrs=0", reversed_at(3.3), ""),
    "gf180_6v_reversed": ("bsim4va", "m", ("nmos", "pmos"), "gf180_06v0_typical.sp", "w=1e-6 l=7e-7 ad=2.65e-13 as=2.65e-13 pd=2.53e-6 ps=2.53e-6 nrd=0 nrs=0", reversed_at(6.0), ""),
    # The channel's tunnelling has two halves, one an end; a nanometre of oxide makes them count beside the channel's current.
    "bsim4_tunnel_reversed_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.8.2 igcmod=1 toxe=1e-9", "w=1e-6 l=5e-6", reversed_at(1.8), ""),
    "sky130_rf": ("bsim4va", "m", ("nmos", "pmos"), "sky130_rf_01v8_tt.sp", "w=1.65e-6 l=1.5e-7 nrd=0 nrs=0", SHORT, ""),
    # Junctions forward without a size, as both kits hand them on where the user gives none: 1e-14 A under version 4.6, none from there on.
    "bsim4_sizeless_junctions_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.5", "w=1e-5 l=1.8e-7 ad=0 as=0 pd=0 ps=0", NO_GATE, ""),
    "bsim4_sizeless_junctions_by_ijth_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.5 diomod=2 rbodymod=1", "w=1e-5 l=1.8e-7 ad=0 as=0 pd=0 ps=0", NO_GATE, ""),
    "bsim4_sizeless_junctions_since_bare": ("bsim4va", "m", ("nmos", "pmos"), "level=54 version=4.6.5", "w=1e-5 l=1.8e-7 ad=0 as=0 pd=0 ps=0", NO_GATE, ""),
    # Junctions whose saturation current is tiny, by silicon carbide's band gap or by the cold: they conduct at 100 and 180 kT/q, where the model went on as a straight line from 80.
    "bipolar_silicon_carbide": ("gummel_poon", "q", ("npn", "pnp"), "is=9.8e-48 eg=3.23 bf=93 br=0.55 ikf=5000 ise=1e-26 ne=2 cje=1.3e-9 cjc=4e-10 vje=3 vjc=3.1", "", [(c, b) for c in (0.1, 5.0) for b in (2.0, 2.6, 2.9)] + [(-2.9, 0.0)], ""),
    # At rest alone: 47's small signal has no conductance of the substrate's junction (`bjtacld.c`), which is most of what there is in the cold.
    "bipolar_nitrogen": ("gummel_poon", "q", ("npn", "pnp"), "is=1e-16 bf=100 ise=1e-15 ne=1.6 cje=4e-14 tf=5e-11", "temp=-196", [(c, b) for c in (0.1, 3.0) for b in (0.9, 1.0, 1.04)], ""),
    "diode_nitrogen": ("diode", "d", ("d",), "is=1e-14 bv=3.3 ibv=1e-3 isr=1e-18 jsw=1e-15 ns=1.1 cjo=1e-13 tt=1e-9", "pj=2 temp=-196", [(volts, 0.0) for volts in (-3.32, -3.3, -3.25, 0.9, 1.0, 1.03)], ""),
    "jfet_nitrogen": ("jfet", "j", ("njf", "pjf"), "is=1e-14 vto=-2 beta=1e-3", "temp=-196", [(0.0, 0.9), (0.0, 1.0), (2.0, 0.95)], ""),
    "mes_silicon_carbide": ("mes", "z", ("nmf", "pmf"), "level=1 is=1e-48 vto=-2 beta=1e-3", "", [(0.0, 2.5), (0.0, 2.7), (5.0, 2.6)], ""),
    "hfet1_gallium_nitride": ("hfet1", "z", ("nhfet",), "level=5 gatemod=1 phib=1.2", "l=1e-6 w=2e-5 temp=-150", [(0.1, 7.6), (0.1, 8.0), (1.0, 8.0)], ""),
    "hfet2_tiny_gate": ("hfet2", "z", ("nhfet",), "level=6 js=1e-34", "l=1e-6 w=2e-5", [(0.1, 11.5), (0.1, 12.5), (1.0, 12.5)], ""),
    "mos1_silicon_carbide": ("mos1", "m", ("nmos", "pmos"), "level=1 vto=0.7 kp=3e-5 is=1e-48", "w=2e-5 l=2e-6", TINY_BODY, ""),
    "mos3_silicon_carbide": ("mos3", "m", ("nmos", "pmos"), "level=3 vto=0.7 kp=3e-5 is=1e-48", "w=2e-5 l=2e-6", TINY_BODY, ""),
    "mos6_silicon_carbide": ("mos6", "m", ("nmos", "pmos"), "level=6 vto=0.7 kc=4e-5 is=1e-48", "w=2e-5 l=2e-6", TINY_BODY, ""),
    "mos9_silicon_carbide": ("mos9", "m", ("nmos", "pmos"), "level=9 vto=0.7 kp=3e-5 is=1e-48", "w=2e-5 l=2e-6", TINY_BODY, ""),
    # A 0 by which a card switches a term off, and laws whose exponents meet: ngspice's own examples hold both.
    "diode_switched_off": ("diode", "d", ("d",), "is=1e-14 nr=0 cjo=1e-12 fc=0 cjp=2e-12 mjsw=0 fcs=0", "pj=2", DIODE, ""),
    "bipolar_switched_off": ("gummel_poon", "q", ("npn", "pnp"), "is=1e-16 eg=0 ikf=1e-3 nkf=0 af=0 cje=1e-12 mje=1.2 cjc=1e-12 mjc=1 cjs=1e-12 mjs=3", "", BIPOLAR, ""),
    "jfet_switched_off": ("jfet", "j", ("njf", "pjf"), "eg=0 af=0 cgs=1e-12", "", JFET, ""),
    "jfet2_switched_off": ("jfet2", "j", ("njf", "pjf"), "level=2 beta=0 af=0 cgs=1e-12", "", JFET, ""),
    "mes_switched_off": ("mes", "z", ("nmf", "pmf"), "level=1 is=0 fc=0 af=0 cgs=1e-12", "", [(d, g) for d in (0.5, 3.0) for g in (-1.5, 0.0, 0.4)], ""),
    "mos2_switched_off": ("mos2", "m", ("nmos", "pmos"), "level=2 tox=2e-8 uo=0 neff=0 af=0", "w=2e-5 l=2e-6", MOS, ""),
    "mos3_switched_off": ("mos3", "m", ("nmos", "pmos"), "level=3 tox=2e-8 kp=0 uo=0 af=0", "w=2e-5 l=2e-6", MOS, ""),
    "vdmos_switched_off": ("vdmos", "mv", ("vdmos nchan", "vdmos pchan"), "kp=20 mtriode=0 a=0 fc=0 nbv=0 af=0", "", [(d, g) for d in (-0.5, 0.2, 8.0) for g in (2.0, 7.0)], ""),
    "vbic_switched_off": ("vbic13_4t", "q", ("npn", "pnp"), "level=4 is=0 me=0 mc=0 ms=0 afn=0 bfn=0 cje=1e-12 cjc=1e-12 cjcp=1e-12", "", BIPOLAR, ""),
    "vbic_exponents_meet": ("vbic13_4t", "q", ("npn", "pnp"), "level=4 is=1e-16 iben=1e-17 nen=1 ibcn=1e-17 ncn=1 ibcnp=1e-17 ncnp=1 ibeip=1e-18 ibcip=1e-18 isp=1e-17", "", BIPOLAR, ""),
    "bsim3_silicon_carbide": ("bsim3", "m", ("nmos", "pmos"), "level=49 version=3.3.0 js=1e-36", "w=1e-5 l=1e-6 ad=1e-11 as=1e-11 pd=2.2e-5 ps=2.2e-5", TINY_BODY, ""),
}
TERMINALS = {"q": 4, "m": 4, "mv": 3, "d": 2, "j": 3, "z": 3}
POLARITY = {"jfet": "jtype", "jfet2": "jtype", "mes": "ztype", "vdmos": "ty", "hfet2": "type_nfet"}  # what the core's model calls it, `type` elsewhere
# The first at which ngspice finds the operating point: a gate behind a resistance that is all but open stops it at the tighter.
TOLERANCES = ("reltol=1e-9 vntol=1e-12 abstol=1e-18", "reltol=1e-7 vntol=1e-10 abstol=1e-15")
NOT_OURS = {"level", "version"}


def bsim4(polarity):
    """The bench's own card: its line for ngspice."""
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "cards", f"bsim4_{'nch' if polarity > 0 else 'pch'}.zon")) as handle:
        return re.search(r'\.line = "([^"]*)"', handle.read()).group(1)


def whole(name, type_):
    """The card of `type_` in a file of `models/cards/`: its line for ngspice."""
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "models", "cards", name)) as handle:
        card = re.search(rf"(?m)^\.model \S+ {type_} (.*(?:\n\+.*)*)", handle.read()).group(1).replace("\n+", " ")
    # A kit may ask for an older BSIM4, for which ngspice has that version's code. The file here is 4.8's and is judged by 4.8's.
    return re.sub(r"version=4\.[0-7]\S*", "version=4.8.2", card)


def run(ngspice, letter, model, line, biases, polarity, responds, tolerances=TOLERANCES):
    count = TERMINALS[letter]
    deck = ["* generated by tests/fixtures/ngspice_defaults.py", model, "vfirst first 0 dc 0 ac 0", "vsecond second 0 dc 0 ac 1"]
    named = []
    for k, bias in enumerate(biases):
        # First terminal, second, the common one at 0 V, the body or substrate.
        volts = [bias[0], bias[1], 0.0, bias[2] if len(bias) > 2 else 0.0]
        for t in range(count):
            named.append(f"i(v{k}_{t})")
            deck.append(f"v{k}_{t} n{k}_{t} {('first', 'second', '0', '0')[t]} dc {polarity * volts[t]!r}")
        deck.append(f"{letter}{k} {' '.join(f'n{k}_{t}' for t in range(count))} dut {line}")
    with tempfile.TemporaryDirectory() as work:
        path = os.path.join(work, "deck.cir")
        outs = [os.path.join(work, name) for name in ("rest", "by_second", "by_first")]
        step = f"ac lin 1 {HERTZ!r} {HERTZ!r}"
        with open(path, "w") as handle:
            handle.write("\n".join([*deck, f".options {tolerances[0]} itl1=1000", ".control", "set wr_singlescale", "option numdgt=17",
                                    "op", f"wrdata {outs[0]} {' '.join(named)}", *([step, f"wrdata {outs[1]} {' '.join(named)}",
                                    "alter vsecond ac = 0", "alter vfirst ac = 1", step, f"wrdata {outs[2]} {' '.join(named)}"] if responds else []), "quit", ".endc", ".end", ""]))
        done = subprocess.run([ngspice, "-b", path], capture_output=True, text=True)
        outs = outs if responds else outs[:1]
        if not all(os.path.exists(out) for out in outs):
            assert len(tolerances) > 1, done.stdout + done.stderr
            return run(ngspice, letter, model, line, biases, polarity, responds, tolerances[1:])
        rows = [[float(value) for value in open(out).read().split()][1:] for out in outs]
    rest, by_second, by_first = rows if responds else (*rows, [], [])
    assert len(rest) == len(named) and len(by_first) == 2 * len(named) * responds, (len(rest), len(by_first), len(named))
    return [(biases[k // count], rest[k:k + count], by_second[2 * k:2 * (k + count)], by_first[2 * k:2 * (k + count)]) for k in range(0, len(named), count)]


def main():
    if len(sys.argv) != 3:
        sys.stderr.write(__doc__)
        return 2
    version = subprocess.run([sys.argv[1], "-v"], check=True, capture_output=True, text=True).stdout
    version = next(line for line in version.splitlines() if "ngspice-" in line).strip(" *").split()[0]
    short = lambda values: ", ".join(f"{value + 0.0:.10g}" for value in values)
    out = [f"// Generated by tests/fixtures/ngspice_defaults.py from {version} and, for bipolars with an area and a diode's recombination, its head 5314f238.", "// Do not edit: rerun the generator. Volts, amperes; the currents at 1 MHz real and imaginary in turn.",
           ".{", f"    .hertz = {HERTZ!r},", "    .cards = .{"]
    for name, (kind, letter, types, card, line, biases, judge) in CARDS.items():
        for polarity, type_ in zip((1, -1), types):
            text = whole(card, type_) if card.endswith(".sp") else card
            if polarity < 0 and letter in ("m", "mv"):
                text = text.replace("vto=", "vto=-").replace("tcvth=-", "tcvth=")
            on_bench = kind == "bsim4va" and text == card and not name.endswith("_bare")
            model = f".model dut {type_} {text}" if not on_bench else re.sub(r"^\.model\s+\S+", ".model dut", bsim4(polarity), flags=re.I).rstrip(")") + f" {text})"
            said = [pair.split("=") for pair in f"{text} {line}".split()]
            parameters = [(POLARITY.get(kind, "type"), float(polarity))] * (not on_bench and kind not in ("diode", "mesa")) + [(key, float(value)) for key, value in said if key not in NOT_OURS or kind in ("diode", "mesa")]
            parameters += [("version", float(value[:3]) + int(value[4:5] or 0) / 100) for key, value in said if key == "version" and (kind == "bsim3" or value < "4.8")]  # 3.2.4 is 3.24, as the reader has it
            parameters = [(key, value * 1e-10 if key == "xom" else value) for key, value in parameters]  # a card's oxide is in angstrom, which the reader turns
            several = [f"            .several = {value:g}," for key, value in parameters if key == "m" and kind == "diode"]
            parameters = [pair for pair in parameters if pair[0] != "m" or kind != "diode"]
            out += ["        .{", *several, f'            .name = "{name}_{type_.replace(" ", "_")}",', f'            .model = "{kind}",', f"            .on_bench = {str(on_bench).lower()},", f"            .polarity = {polarity},",
                    "            .parameters = .{", *[f'                .{{ .name = "{key}", .value = {value!r} }},' for key, value in parameters], "            },", "            .points = .{"]
            for bias, rest, by_second, by_first in run(sys.argv[2 if judge == "head" else 1], letter, model, line, biases, polarity, kind != "mos6" and name not in ("bsim1_reversed", "bsim2_reversed", "sky130_latch", "bipolar_nitrogen")):  # ngspice's level 6 has no AC
                volts = [polarity * bias[0], polarity * bias[1], 0.0, polarity * bias[2] if len(bias) > 2 else 0.0][: len(rest)]
                out.append(f"                .{{ .volts = .{{ {short(volts)} }}, .rest = .{{ {short(rest)} }}, .by_second = .{{ {short(by_second)} }}, .by_first = .{{ {short(by_first)} }} }},")
            out += ["            },", "        },"]
    sys.stdout.write("\n".join(out + ["    },", "}"]) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
