# 5. Models

A transistor card says where the device stands and how large it is. How it behaves is a `.model`, shared by as many devices as you like:

```text
.model name type (parameter=value ...)
```

The parentheses may be left out, and so may every parameter: the model has defaults. A maker's words, `mfg=Vishay`, are left out with a warning; where the model takes a number a word is a parameter's name, and refused if there is none.

```spice
Diode: its forward voltage
.model d1n d is=1e-14 rs=1 n=1.05
v1 a 0 0
d1 a 0 d1n
.dc v1 0 0.9 5m
.meas dc vf find v(a) when i(v1)=-1m
.end
```

```text
DC transfer characteristic: 181 points

  Measurements for DC Analysis

vf                  =  6.887978e-01
```

## Types and levels

| Type | For | `level` |
|---|---|---|
| `nmos`, `pmos` | M | 1, 2, 3, 6, 9: the classic models; 4, 5: BSIM1, 2; 8, 49: BSIM3, versions 3.1 to 3.3; 14, 54: BSIM4; 55, 56: BSIM-SOI FD, DD; 68: HiSIM2; 72: BSIM-CMG, FinFETs; 1040: PSP 103 |
| `vdmos` | M with three nodes | none: power transistors |
| `npn`, `pnp` | Q | 1, 2: Gummel-Poon; 4, 9: VBIC, which does not heat itself (`rth` is left out: ngspice heats one that names its temperature as a fifth node, and here none can); 8: HICUM/L2 3.2.0, where ngspice 47 has 2.4.0: write `flcomp=2.4` on such a card, for one that is silent has ngspice's equations of before 2.3, and a warning here; `flcomp` of 300 and more counts the maker's releases, with the constants of nature that they have |
| `d` | D | 1, 3: the junction diode; 6: JUNCAP |
| `njf`, `pjf` | J | 1, 2 |
| `nmf`, `pmf`, `nhfet`, `phfet` | Z | 1: MESFET; 2 to 4: MESA; 5, 6: HFET |
| `r`, `c`, `l` | R, C, L | none |

`level` is 1 where you leave it out. A level means ngspice's release of a model: what a card of `level=68` leaves out is worth what ngspice's HiSIM2 2.8.0 takes, though the engine has 3.2.0; the currents are then the same, the gate's capacitance within half a per cent. `hisim2_va` as the type has the newer release's own values. `psp103va`, `bsimcmg_va` and the other names under which a deck written for OSDI has its models are types too. Six of them have the transistor's temperature as their last node, which an element need not name ([chapter 3](3-elements.md)). A level this list does not have, or a model your build was made without, is refused by name.

A parameter that neither ngspice's model nor this one has is left out, with a warning that names it; one that only ngspice's has is refused. Read those warnings: they are often a typing mistake. The second spellings of ngspice are understood (`vt0` for `vto`, `va` for `vaf`, `cj0` for `cjo`). What a BSIM4 card says for noise alone (`tnoimod`, `lintnoi`, `idovvds`) is read only in a deck with a `.noise`.

**Give a transistor its `ad`, `as`, `pd` and `ps`**, the areas and perimeters of its drain and source. Without them it has no junctions to charge: a chain of five of SkyWater's inverters is then 15% too fast, here as in ngspice. A card of a `version` under 4.6, as both kits' are, still has a body diode then, of 1e-14 A; a later one has none. For one finger of width `w` whose ends are 0.29 um long, `ad=as=0.29*w` and `pd=ps=2*(w+0.29)`, in um for that kit.

Values are in ngspice's units. A BSIM4 card's `version` settles two things: from which size on `nsd` and `ngate` are per cubic metre (1e23 at 4.8, 1.000001e24 before), and whether a transistor without areas has a body diode (under 4.6). The equations are those of 4.8.2 for every version, where ngspice has older ones for cards of 4.5, 4.6 and 4.7. SkyWater's and gf180's cards say 4.5 and 4.6 and draw what they draw in ngspice, within a millionth of the largest current of a curve. A card that gives something an older version takes otherwise, such as `igcmod=1` at 4.6, gets a warning that names it: expect another answer than ngspice's, or write `version=4.8` for both. A card with `igcmod` and no `pigcd` gets one too: BSIM4 then works that share out by a formula that fails near the threshold, and the gate may draw microamperes to amperes, in ngspice as here; published cards give `pigcd=1`. A BSIM3 card's `version` settles which release's equations run, 3.3.0, 3.2.4 to 3.2 or 3.1, as in ngspice; 3.0 is refused, and so are `nqsmod=1` and `acm` over 0. A BSIM4 with `trnqsmod=1` or `acnqsmod=1`, whose channel fills late, is refused too: write 0 for a channel that follows at once, which is every card of both kits.

**In a large circuit BSIM4's transistors and FinFETs are skipped while nothing moves** (levels 14, 54 and 72, from 500 of them; of FinFETs those [whose cards have code written for speed](#finfets)). Those of every other model, PSP among them, cost the same at each step whether they switch or stand still, so a large and mostly quiet circuit takes longer with them. What skipping moves in an answer stays within a small share of the tolerances.

**BSIM3 is slower here than BSIM4.** A transistor that switches costs 1.7 to 2 times as much, and one in a large circuit that is mostly quiet up to 5 times, for its transistors are not skipped while nothing moves. It is still 1.2 to 1.3 times faster than ngspice 47 (chains of 100 to 1,000 transistors, one core, 25 December 2026).

## Where a transistor or a diode differs from ngspice 47

ngspice 47 is what the models here are held against. These places are left on purpose, because ngspice's own later source has mended them, its manual says otherwise, or its answer breaks what the device is. A deck that meets one is told so once.

- **Diode:** recombination in reverse (`isr`) grows with the voltage; `ibv` counts for the area; `m` counts once beside `w` and `l`.
- **Bipolar, level 1:** the area counts once in the base-collector current. Not told: `iss` over temperature goes by `ns`, and the epitaxial layer (`rco`) is that of ngspice's later source.
- **VBIC:** `gmin` lies between the inner nodes of the collector alone, as in ngspice's later source. Not told.
- **MOS, level 3:** the conductances of `.ac`, `.noise` and `.tf` are the slopes of the current. ngspice's are 2 to 3% smaller than the slopes of its own current for a card with `vmax` and `eta`, so an amplifier of two stages has 0.46 dB less gain there. Not told.
- **VBIC with `re`:** the noise of `rbp` stands across `rbp`. ngspice puts it across the emitter's resistance, where that of a card without `rbp`, 0.1 ohm, can be most of a stage's noise: 4.2 nV at the input for 1.1 with `re=10`. Not told.
- **BSIM4:** `dtemp` warms the transistor. ngspice reads it and leaves the transistor cold.
- **BSIM3, versions 3.2 and 3.2.2 with `tcj`, `tcjsw` or `tcjswg`:** a second analysis finds the junctions' capacitances as the first did. In ngspice they change a little with every analysis of a run, a `.op` too: by 0.24 to 0.37% each on SkyWater's memory transistors, 10 to 13% of the bulk's capacitance after 100. Not told.
- **BSIM3, version 3.1 with `alpha0`:** the ionised current leaves the drain, into which the carriers run. ngspice's 3.1 takes it from the source, its later versions from the drain.
- **BSIM3SOI, levels 55 and 56, and BSIM3 of version 3.1, with `m=` and `kf`:** the flicker noise is that of `m` transistors side by side. ngspice raises the current of all to the power `af`: 12% more volts at `m=3` and `af=1.2`. Not told.
- **BSIM3SOI, level 56:** equal transistors draw equal currents. In ngspice only the first of each size has the leakage that holds its body, and the second draws up to 2% less under its threshold.
- **BSIM3SOI, level 56:** `xdif` is the temperature exponent of the diffusion current, as its name says. ngspice stores it as `xbjt`. Not told.

**A value that ngspice corrects is corrected here in the same way, without a word:** `fc` over 0.9999 (0.95 for JFETs and power MOSFETs), `nkf` over 1, `is` of a diode or a power MOSFET under 1e-28, the sign of a power MOSFET's `bv`. A grading of 1 (`m`, `mj`, `mjsw`) is taken for what it says. A 0 switches off what it stands before, as in ngspice: `af=0`, `m=0`, `fc=0`. Where ngspice divides by it, as by an emission coefficient or a junction's potential of 0, the card is refused.

**Cold and heat.** A model answers at the temperature you ask for, with these bounds of its makers' own: VBIC -250 to 1000 degrees, HICUM -200 to 326.85, ASM-ESD -100 to 1026.85. Beyond, it answers as at the bound, and a warning says so.

One place follows ngspice 47 where older releases differ: the threshold of a `vdmos` is `vto + tcvth (T - tnom)` for both channels. Releases up to 45 subtracted it for an n channel. A card with a positive `tcvth` for an n channel was likely written for one of those: turn its sign, or the transistor closes with heat.

## Which to use

- To learn, or to check a hand calculation: `level=1`. Its equations are the textbook's.
- For real work: the models your foundry gives you, as they are.

A level 1 transistor with the numbers you need for most hand analysis:

```text
.model nch nmos level=1 vto=0.5 kp=200u lambda=0.1 gamma=0.4 phi=0.8 tox=4n cgso=0.3n cgdo=0.3n
```

## IHP's 130 nm kit

SG13G2 is read as it is published: `.lib '.../ngspice/models/cornerMOSlv.lib' mos_tt`, then its devices by their calls, `x1 d g s b sg13_lv_nmos w=1u l=0.13u ng=2`. Nothing is loaded; leave its `pre_osdi` lines out.

- In every build: its transistors of both voltages, MOS and MIM capacitors, diodes and ESD devices.
- With `-Dmodels=all`, or `r3_cmc` and `mosvar` named there: its resistors `rsil`, `rppd` and `rhigh`, and its varactor. The varactor's model is release 1.4.0, where the kit has 1.3.0; on the kit's cards the two are the same.
- Not yet: the bipolars, whose model heats itself by a fifth node, and `rfmode=1`.

Every device was held against ngspice with the kit's own models, at the typical corner, at rest, over a sweep, in small signals, in noise and after a step. Nobody has judged the resistors and the varactor under `.pss`, `.hb` and `.sens`, nor a resistor of your own with `sw_accpo` 2 or 3 and contact resistances: ngspice has no answer there to hold it against. One thing differs: the well of the varactor has the thermal noise of a resistor here, and none in ngspice.

## FinFETs

`level=72` is BSIM-CMG 112.1, for processes under 20 nm. It is in a build with `-Dmodels=all`, or with `bsimcmg` named there. A card is used as published; here with the transistors of ASAP7, a free 7 nm kit for teaching (Arizona State University, BSD licence):

```text
.include 7nm_TT_160803.pm
mp out in vdd vdd pmos_rvt l=20n nfin=3
mn out in 0   0   nmos_rvt l=20n nfin=3
```

A transistor names four nodes. Its temperature is a fifth of its own: with `shmod=1` on the card it heats itself.

**How fast.** ASAP7's cards have code written for speed: 1,000 transistors, all switching, take 0.11 s on one core (29 December 2026) where ngspice 47 took 5.4 (25 December), at any temperature from -40 to 125 degrees and any length from 20 to 100 nm. A longer channel, and a card with other flags, with self-heating (`shmod=1`), or with a resistance at the gate or the ends (`rgatemod`, `rdsmod`) is evaluated some ten times slower, about as fast as in ngspice.

## Bins

`.model nch.1 ...`, `.model nch.2 ...` are bins of one model `nch`. Each says for which sizes it was fitted (`lmin lmax wmin wmax`), and a transistor that names `nch` gets the bin that holds its length and width. A size on the edge of two is of the one that begins there, `lmin <= l < lmax`: HSPICE's rule, and ngspice's in the mode SkyWater's kit sets. Without that mode ngspice takes the card that stands later in the file, which on SkyWater's `pfet_01v8_hvt` at 0.18 um is another bin and a quarter less current. With `.option wnflag=1` the width of one finger, `w/nf`, chooses. SkyWater's kit wants that: its start-up file sets it for ngspice, and no deck shows it. Where the two rules choose differently and the deck does not say, the reader warns.

## Process kits

`.option scale=1e-6` multiplies every transistor size, so that a kit's `w=1` means 1 um. SkyWater's sky130 is read as it is published:

```text
sky130 inverter
.lib "/path/to/sky130A/libs.tech/ngspice/sky130.lib.spice" tt
xm1 out in 0   0   sky130_fd_pr__nfet_01v8 w=1 l=0.15
xm2 out in vdd vdd sky130_fd_pr__pfet_01v8 w=2 l=0.15
```

Its transistors are subcircuits, so their names start with `x`. Of the kit's thousand models only those you use are read. (On 23 December 2026 the run still stops with `OutOfRange`: the engine's BSIM4 allows some parameters less than the kit gives them. That is being widened.)

## Your own Verilog-A

A deck brings a module of its own with `.hdl`, and an `N` element is one of it, by its nodes, its name and its parameters. With this file, `vres.va`, beside the deck:

```text
`include "disciplines.vams"
module vres(p, n);
  inout p, n; electrical p, n;
  parameter real r = 1k from (0:inf);
  analog I(p, n) <+ V(p, n) / r;
endmodule
```

`v(out)` of this one is 0.75 V:

```text
A divider with a resistor in Verilog-A
.hdl "vres.va"
v1 in 0 1
r1 in out 1k
n1 out 0 vres r=3k
.op
.end
```

- The path counts from the folder of the file that names it. An `.include` of a file that ends in `.va`, `.vams` or `.veriloga` is the same card. A file is one module, its top one, and may `` `include`` others from its own folder. It is read as Verilog-AMS 2023: an older text that uses a word as a name that is reserved since goes between `` `begin_keywords "VAMS-2.3" `` and `` `end_keywords ``.
- `.model name vres r=3k` gives the module a card, which elements then name. `m=` is devices side by side, `temp=` and `dtemp=` the temperature of one, unless the module has parameters of those names. Ports at the end may be left out, and each is then a node of its own. All other names are the module's own, and so is its own: a module called `diode` is that one and not the built-in.
- `$temperature` and `$vt` follow `.temp`, `$abstime` is the time of a transient, and `$simparam` knows `gmin`, `reltol`, `abstol`, `vntol` and `tnom`.
- It runs in every analysis, in lanes of a `.step` and an `.mc` too, with the same bytes at any number of threads. It is as fast as a built-in model whose card has no code written for speed: a transistor takes some three times what the built-in BSIM4 does, and is not skipped while it rests. Never on a graphics card.

**The first use compiles it.** That takes two programs, which a deck without an `.hdl` never asks for: VerA, the compiler ([github.com/Scouren/VerA](https://github.com/Scouren/VerA), for Linux, at the commit that `flake.nix` names: one that writes another version of the interface is named and not used; `vera` on the `PATH`, or `VERA=<its path>`), and Zig (`pip install ziglang==0.17.1`; or `ZIG=<its path>`). A resistor takes a third of a second, a BSIM4 some 17. What is made lies in `~/.cache/circuit-spice/hdl` (or under `XDG_CACHE_HOME`), and the next run opens it at once, until the source, a file it includes, or one of the two programs changes.

**A module is a program.** Who runs a deck with an `.hdl` runs the code that it names, compiled, inside the simulator. VerA lets a module compute and nothing else: a source that opens a file is refused. But a module of a stranger's is a program of a stranger's, so read it first, as you would read a script. The folder of compiled modules is opened only if it is yours and nobody else may write it.

**Who speaks.** An error that begins `VerA refuses it` is the compiler's, with the file, the line and its code; `vera --explain <code>` says more. `this program refuses it` is the simulator's own word. VerA's device leaves some of the language out, and what would then be wrong is refused here:

| A module with | |
|---|---|
| `cross`, `above`, `timer`, `transition`, `slew`, `absdelay`, `$bound_step`, a filter in z (`zi_nd`) | runs in `.op` and `.dc`; every other analysis refuses it, for this program does not watch for what it waits for. An `@(initial_step)` that computes values from the parameters runs everywhere |
| `noise_table` | refused in a deck with a noise; runs in any other |
| `analysis("tran")` and its like | runs, and is answered as the standard has it, also at the operating point that an analysis begins with; a period counts as a transient, and `"nodeset"` is never so |
| `idt(x, ic, reset)` | runs: it is `ic` while the reset holds and counts on from there. That the reset is over it sees at the points of the run, so that after a turn inside a step it may be off by what it gains in that step: a corner of a source is a point, and a smaller step of `.tran` puts others closer. A reset that hangs on the integral itself has no answer where it switches, and the run says so. `idt(x, ic)` begins at `ic` with and without `uic` |
| `$port_connected`, in an element that leaves a port out | refused: it would be told that the port is there |
| `$abstime`, or a variable that remembers the point before | runs in `.op`, `.ac`, `.noise` and `.tran`; what does not go from one point of time to the next, `.pss`, `.hb` and `.trannoise`, refuses it, and so does a `.dc` for one whose current hangs on what it remembers. `c(V) * ddt(V)` remembers a charge: it runs in a `.dc` and in a `.pss` by shooting, and `.hb` refuses it; write the charge, `ddt(q(V))` |
| `V(a, b) <+ 0` between two of its ports, by its text or by its parameters, or from a port to ground | refused where the deck has two nodes there: write one node for both, or 0 |
| `$discontinuity(-1)`, by which it rejects an iterate | runs: such a point is never an answer. In a limiter of the module's own, `$limit(V(a), mine)`, it says nothing: the device does without that limiter, so nothing was moved. Of `$discontinuity(0)` and higher orders a warning says that no step is smaller for it |
| `$strobe` and its kind, `$finish`, `$stop` | runs; a warning says that the text is not shown and the run not ended |
| a question to the simulator that VerA answers itself, `$simprobe` or a `$simparam` that it does not know in the default of a parameter | runs, by the value beside the name; a warning says so |
| a task that no standard knows, `$my_note(...)` | runs; the call does nothing, and a warning says so. The value of such a function is refused |
| string parameters, `$table_model`, files, random numbers, more than 64 nodes and currents | refused |

OSDI files are not loaded: give the source that one was compiled from.

Next: [blocks](6-blocks.md).
