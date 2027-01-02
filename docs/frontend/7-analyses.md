# 7. Analyses

A deck may ask for as many as it likes. They run in the order of the cards, each on its own.

| Card | Asks |
|---|---|
| `.op` | the operating point |
| `.op 1n 5n` | the state at these moments of the `.tran` |
| `.dc v1 0 1.8 10m` | the operating point at every value of a sweep |
| `.ac dec 20 1 1g` | the response to small signals |
| `.tran 10p 10n` | the waveforms over time |
| `.noise v(out) vin dec 20 1 1g` | the noise at an output |
| `.tf v(out) vin` | gain, input and output impedance at rest |
| `.sens v(out)` | how much each element's value moves an output |
| `.pz`, `.pz v(out) source`, `.pz in 0 out 0 vol pz` | poles; poles and zeros |
| `.sp dec 20 1meg 10g` | S-, Y- and Z-parameters between ports |
| `.four 1meg v(out)` | the harmonics and the distortion of a transient |
| `.fft v(out) np=4096 window=hann` | its spectrum, and a converter's figures |
| `.pss 1meg 256`, `.hb 1meg 16` | where a driven circuit ends up, as a wave or as harmonics |
| `.hb v(out) 1g 16` | an oscillator, and its frequency |
| `.hbac dec 5 1k 1meg`, `.hbnoise v(out) vin dec 5 1k 1meg` | small signals and noise about the `.hb` above |
| `.hbxf v(out) dec 5 1k 1meg` | what reaches an output from every node and source, by sideband: a supply's ripple through a mixer |
| `.ptdnoise v(out) time=250n dec 5 1k 1g` | the noise at a moment of the period above: a sampler's, an edge's |
| `.trannoise v(out)` | the noise at moments of a transient |
| `.step param r list 1k 2k` | everything, once per value |

## .op

The circuit at rest: capacitors open, coils wires. It is also where `.ac`, `.noise`, `.tf`, `.sens` and `.pz` start, and where a transient does, without your asking.

A node that only capacitors and gates touch has no level of its own at rest. It is given the one at which its capacitors divide the voltages around it, as in ngspice, and a warning names it: often it is a wire you forgot. That is where it would stand if everything had started without charge, but not beside a controlled source: a `G`, an `F` or a `B` that gives no current at rest may have given some while the circuit came up, and the operating point leaves that out. In one such circuit it says 1.6349 V; a `.tran` with `uic`, long enough to settle, ends at 1.4983 V, and 1.4987 V is exact. If you need that level, take the `.tran`.

Beside a gate of level 1, 2, 3, 6 or 9 with an oxide (`tox`) the level can also depend on which source comes on first, in ngspice as here. You are told the one where all sources rise together, and the warning says so. If you need another order, take a `.tran` with `uic` and let the sources rise in it.

A loop of coils and voltage sources alone has no current of its own at rest, for a coil is a wire there: a transformer straight on its source, two coils side by side. You are told the one that leaves the loop without a flux, as when every source rises from zero. A transformer on a source that starts at 0 V carries nothing, two coils side by side share the current by their inductances, the smaller one taking more, and a winding on its source carries the turns of whatever another one takes at rest. Where that is more than nothing a warning names the coil; if you know the resistances, write them, and they decide. ngspice's operating point says the same where the 10 us that it lets pass are enough for the rest of the circuit; in the later points of its `.dc` all the current is in one of the coils. Volts that stay across a coil, a source that is not at 0 V, have no operating point: the current would grow for ever, and the warning names the coil and the source. Such a run starts with `uic`, or has the coil's resistance. `.tf` from a source that lies in such a loop, `.hb` and `.pss` have no answer there.

A direct current into such a node, or two that do not cancel, leaves it no rest, and the operating point fails. Up to `abstol` that counts as none: 1 pA unless you set it, which moves 1 pF by 1 V a second.

Such a node moves nothing else, unless a gate hangs on it: the rest of the circuit stands where it would stand without it. That is so since 26 December 2026. Before, a forgotten wire between two capacitors could choose the state of a latch elsewhere, or have a slow node told where it began and not where it ends.

If no operating point is found, tell the solver where you expect one:

```text
.nodeset v(out)=1.2 v(fb)=0.6
```

A nodeset only starts the search there. It cannot change the answer of a circuit that has one, but it chooses between the two of a latch.

**At moments of a transient.** `.op 1n 5n` gives the state of the deck's `.tran` at 1 ns and at 5 ns, each as a plot of one point, `Operating Point (time=1e-9)`. Nothing is solved for it: it is the wave between its two nearest points, as `.meas tran x find v(out) at=1n` reads it.

A latch has a third answer, halfway between its states, where any push makes it fall. ngspice gives it without a word; here a warning counts such cells and names a node of one, and a `.nodeset` or `.ic` chooses. A `.nodeset` counts however the point was found (ngspice forgets it once it has to step `gmin`); where the circuit does not keep it a warning names the node. In large FinFET designs it also saves time: where every latch has a node with a `.nodeset` or an `.ic`, the operating point is found stage by stage and not by stepping `gmin`. An `.ic` holds a node until a transient begins. A latch built of ideal sources by formula is not seen.

A trigger or a latch of bipolars is mostly told in the state that it is left in when all sources rise together from zero, and two halves that are equal, between which nothing decides, in the third. If its input is there before its supply it may stand in the other state; ngspice's `.op` often tells the point between. `.nodeset v(a)=5 v(b)=0`, both sides of it, chooses.

An operating point does not say whether a current or voltage reference starts. One without a start-up circuit may have a dead state beside its own, as Brokaw's band gap has, and here as in ngspice you are told it alive, though its supply may leave it dead. Ask with a supply that rises, `vcc vcc 0 pwl(0 0 10m 5)` and `.tran 20u 20m`. To look for the dead state itself, name the output at 0, the node that drives it at 0 and the mirror's gate or base at the supply, `.nodeset v(out)=0 v(drive)=0 v(mirror)=5`; if you are still told it alive, no dead operating point was found.

Two transistors that hold each other on, an SCR made of an npn and a pnp, have two states as well, and here the program chooses: you are told off, which is where a supply that rises leaves them, unless something at rest feeds the gate. ngspice tells on, off or a point between, as its search ends. A `.nodeset` on one of the two bases chooses on, `.nodeset v(g)=0.7`. Seen are bipolars of which each collector is at the other's base, or behind one resistor; not a pair of MOS transistors, and not the loop of a current reference, two mirrors on each other, which is told on.

## .dc

`.dc name start stop step`. The name may be

- a voltage or a current source,
- a resistor, a capacitor or a coil,
- a parameter,
- `temp`, the temperature.

A second sweep on the same card runs around the first, which gives the curves of a transistor:

```spice
Output curves of a transistor
.model nch nmos level=1 vto=0.5 kp=200u lambda=0.1
vd d 0 1
vg g 0 1
m1 d g 0 0 nch w=10u l=1u
.dc vd 0 1.8 0.1 vg 0.6 1.8 0.3
.meas dc least min i(vd)
.end
```

```text
DC transfer characteristic: 95 points

  Measurements for DC Analysis

least               =  -1.994200e-03 at=  1.800000e+00
```

`vd` moves at every point; `vg` moves after each sweep of it.

## .ac

`.ac dec 20 1 1g`: 20 points a decade from 1 Hz to 1 GHz. `oct` counts by octaves, and `lin 100 1k 2k` spreads 100 points evenly. Several sources may have one, each with its phase (`ac 1 180`): they act together, at the price of one. At least one source needs an `ac` value: without one every answer is zero, and a warning says so. The circuit is taken as linear around its operating point, so `ac 1` is a convenience, not a voltage that could be too large: `v(out)` is then the gain.

Results are complex. In `.meas`, `vm(x)` is the magnitude, `vdb(x)` the magnitude in decibels, `vp(x)` the phase in radians, `vr(x)` and `vi(x)` the two parts.

## .tran

`.tran step stop [start [longest]] [uic]`

- `step`: how fine you want to see it. The simulator never takes a longer step than this, nor longer than a fiftieth of the run.
- `stop`: the end.
- `start`: results before this time are not kept. The run still begins at 0.
- `longest`: a limit of your own on the step. Lower it when a waveform looks angular. One longer than the run is told as of no use: HSPICE reads a second pair as the next stretch, `.tran 0.1n 10n 1n 40n` as on to 40 ns, and here, as in ngspice, that run ends at 10 ns.
- `uic`: start from initial conditions instead of an operating point. Each node starts where an `.ic` card puts it, and every other at 0 V. A source that is not at 0 V then steps there at time zero, and the capacitors behind it feel that step; name its node in the `.ic` if they should not. The row at time zero is the circuit just after it: every capacitor at its `ic`, its node's `.ic` or 0 V, every coil at its current, the sources at the value they have at time zero, and all else what follows from those, so that 2 V through 100 ohms into an empty capacitor say `v(b)` 0 and 20 mA. Where a source jumps onto capacitors the charge is shared out already, and the infinite current that does it is not in the row: a node that an `.ic` puts at 1 V and a supply pulls along through a gate stands at 1.4 V there, as in the run behind it. ngspice prints no such row. A node inside a device, behind a series resistance, starts at the volts of its terminal.

To start from volts of your own you have three ways:

```text
.ic v(q)=1.7 v(qb)=0.1
.tran 1p 5n
```

- **`.ic` and a plain `.tran`.** The nodes you name are held at those volts while everything else settles around them, and are let go when the transient starts. The way to write a memory cell, and to push an oscillator off its balance. Nodes that only capacitors hold stand beside them as in an `.op`, where they divide the volts from no charge. A node that a source holds stays the source's: naming it with the same volts does nothing, with others it is refused.
- **`.nodeset` and a plain `.tran`.** Only a hint of where to look for the operating point. A latch starts on the side you name, at rest.
- **`.ic` and `uic`.** No operating point at all: what you do not name starts at 0 V. For a circuit that has none. One that never rests begins so by itself, and is told ([refusals](9-refusals.md)). If these volts put a junction that stores its current (a diode's `tt`, a bipolar's `tf`) over a volt forward, it starts with a charge that no part has and takes its time to let go of it; a warning names it. Give the volts to the capacitor there by its own `ic=`, and the junction starts without. Here `c1 a b 1n ic=2` starts with the charge of 2 V and `l1 a b 1m ic=1m` with 1 mA in it, and so in a subcircuit or with `ic={v0}`.

Each capacitor starts with the charge of its own `ic`, 0 V where its card says nothing, and in the first instant those on one node share it, as in ngspice: 1 nF at `ic=2` beside 1 nF without starts at 1 V. If you want 2 V there, say `ic=2` on both, or put the node into the `.ic`, which speaks for all that say nothing. A gate or a junction on that node is charged to its volts here from the start; in ngspice it begins at 0 V and takes its share. So beside gates larger than itself a capacitor's `ic` means two different starts in the two programs; put the node into the `.ic`, and they start alike. Without `uic` an `ic=` does nothing, and the program says so.

`.op`, `.dc` and `.ac` do not use an `.ic`.

`.matex 1u 5m`, ESpice's transient by a matrix exponential, is run as `.tran 1u 5m` and a warning says so. Its plot is called `MATEX Transient Analysis`, and what measures a `.tran` measures it.

**An oscillator needs no push.** Its operating point is a balance that does not hold, and a run begins a ten-trillionth of a volt beside it, in transistors and formulas alike: it swings once that has grown, after some thirty of its time constants. An `.ic` on one node spares you the wait. A formula that stands at the edge of where it has a value, a root at 0 V or a comparison of two equal volts, is left where it is.

## .noise

`.noise v(out) vin dec 20 1 1g` gives two plots. The first holds, per frequency, `onoise_spectrum`, the noise at the output, and `inoise_spectrum`, the same divided by the gain from `vin`, both in volts per root hertz. The second, `Integrated Noise`, holds the totals over the band in volts: `onoise_total` and `inoise_total`.

**Where it comes from.** A number behind the card, `.noise v(out) vin dec 20 1 1g 1`, puts the part of every resistor and device beside the two, in the same unit: `onoise_m1` for all of a transistor, `onoise_m1_id` for one of its sources. What each comes to over the whole band stands in `Integrated Noise`: `onoise_total_m1` at the output and `inoise_total_m1` at the input. That is ngspice's `pts_per_summary`; there the number also thins out the frequencies, here every one stays. If you want a few, name them, or their totals: a part that stands in a `.save`, a `.print`, a `.probe v(onoise_m1)` or a `.meas` is given without the number. A `.meas` reads the curves and the two totals of the whole, not those of a part. `.save all` does not ask for them, as in ngspice. In a circuit of 10,000 devices all the parts are 40,000 columns and take longer than the rest of the noise. The names are ngspice's, so those of a BSIM3, a BSIM4 and a B3SOI have points: `onoise.m1.id`, `onoise.m1.1overf`. A model ngspice has not keeps its author's names, in small letters. Parts add up by their squares, and so do their totals, to `onoise_total`.

**A transistor used as a switch: its noise depends on the model.** A channel without a voltage across it has the noise of its resistance, `4kT/r`, which on a sampling capacitor of 1 pF adds up to `sqrt(kT/C)`, 6.4e-5 V. BSIM4 gives that, and BSIM3 with `noimod=2` or `4`; its default, `noimod=1`, has two thirds of the power, 5.3e-5 V. MOS levels 1, 2, 3, 6 and 9, the power MOS, the JFETs and the MESFETs take their noise from `gm`, which is nothing there: 4.3e-9 V or less on that capacitor. All of it is as in ngspice.

**Without a sweep,** `.noise v(out) vin` or `.noise v(out) vin 1`, the card goes by the frequencies of the deck's `.ac`, as in HSPICE.

A total from few points a decade is rough in every simulator: it adds up what lies between the points by a rule. With 3 points a decade the `inoise_total` of a one-transistor stage was 4 % off here and 14 % in ngspice; with 1,000 the two agree to 0.05 %. Ask for 20 or more where the total matters.

## .tf, .sens, .pz

```spice
Gain, sensitivity and poles of an RLC
v1 in 0 1
r1 in a 20
l1 a out 1u
c1 out 0 1n
r2 out 0 10k
.tf v(out) v1
.sens v(out)
.pz in 0 out 0 vol pz
.end
```

```text
Transfer Function: 1 point
  transfer_function        9.980040e-1
  output_impedance_at_v(out) 1.996008e1
  v1#input_impedance       1.002000e4

Sensitivity Analysis: 1 point
  v1                       9.980040e-1
  r1                       -9.960120e-5
  r2                       1.992024e-7
  c1                       -0.000000e0
  l1                       -0.000000e0

Pole-Zero Analysis: 1 point
  pole(1)                  -1.005000e7 -3.001662e7j
  pole(2)                  -1.005000e7 3.001662e7j
```

A sensitivity is in volts per unit of what the card says: `r1` is how many volts the output moves for one ohm more on its card, whatever its `m=` or its temperature make of it, `v1` for one volt, `e1_gain` for a gain of one more, of a linear `E`, `F`, `G` or `H`. What the card of a transistor, a diode, a switch or a formula says, a width or a saturation current, has none, and a warning names those elements. Poles are in radians a second. `.pz` alone gives the circuit's poles, `.pz v(out) vin` poles and zeros from a source to an output. ngspice's own form names the two nodes of the input, the two of the output, `vol` or `cur`, and `pol`, `zer` or `pz`, of which only what you ask for is worked out. With `vol` a voltage source must stand between the input's nodes, no port; with `cur` an ampere flows into the first and out of the second, and no source need stand there: `.pz in 0 out 0 cur pz`. Every root is given, from millihertz to terahertz and however large the circuit, a zero at no frequency, as a coupling capacitor makes, as 0: 3,000 poles take one to three seconds, 10,000 a quarter of a minute on one core, and the four threads that a large circuit is given a third of that. From ten seconds on the command says beforehand how long it may take: the most, which wires need a tenth of and an array of equal cells a hundredth. `nearest=40` at the end of the card gives the 40 poles and the 40 zeros nearest to zero alone, at once, and the plot's name says so. They are counted by a way of their own, and if that number is not the number found the plot's name says both, and where: `(126 poles are given and 3006 are counted: they differ between 7e8 and 7e14 rad/s)`. `(149 poles are given and counted, but the determinant has some elsewhere between 5e9 and 2e10 rad/s)` is the same of poles whose number is right and whose place is not. Between those two sizes rely on none of them; outside every one is there. That happens to chains of hundreds of equal stages with gain, whose poles are more rounding than circuit, and to the zeros of an output that hardly hears the source. `(the zeros may not be all between 1e6 and inf rad/s)` is said where nobody can count them. Each of these is a warning at the card too. In a part of the circuit of fewer than six unknowns nobody counts, for rounding moves equal poles there by a thousandth at the most. Where the circuit's own form hides the count, as charges that cancel do, the numbers stop telling from some size on: over 200 unknowns that is the `may not be all` above, and up to 200 the roots beyond that size are given without having been checked, and without a word. Where rounding may have made one, which takes a circuit that all but loses a pole, the plot's name says `in doubt` and which.

## .sp

A voltage source with `portnum` is a port: `portnum` counts from 1, `z0` is its impedance, 50 ohms where none is given. `.sp` has the sweep of `.ac`.

```spice
An attenuator between 50 ohm ports
v1 in 0 portnum 1 z0 50
r1 in 0 150
r2 in out 50
r3 out 0 150
v2 out 0 portnum 2 z0 50
.sp lin 1 1meg 1meg
.save s_1_1 s_2_1 z_1_1
.end
```

```text
SP Analysis: 1 point
  frequency                1.000000e6 0.000000e0j
  s_1_1                    5.000000e-2 0.000000e0j
  s_2_1                    4.500000e-1 0.000000e0j
  z_1_1                    8.571429e1 0.000000e0j
```

`s_2_1` is what comes out of port 2 for what goes into port 1; `y_2_1` and `z_2_1` likewise. There may be any number of ports, each with its own `z0`, and one need not stand on ground. Beside them stand the voltages and currents while the last port drives. Two ports joined by nothing but a resistor have no Z: its numbers are then not finite.

`out=attenuator.s2p format=touchstone` writes the S-parameters as other RF programs read them, with the ports' impedances, and `format=citi` as a CITIfile. Such a file holds them all, whatever `.save` names, and nothing else of the deck; a second `.sp` or the next `.step` goes to `attenuator.s2p.2`.

A port keeps its `z0` in series in every other analysis too, so `dc 1` gives half a volt into 50 ohms. That resistor makes no noise. The noise figure is not built.

## .four, .fft

`.four 1k v(out)` looks at the last period of the transient: 200 samples, as in ngspice, and out come the mean and nine harmonics. Another number at the end asks for as many, and there may be several outputs.

```spice
A sine through a pair of diodes
.model d d is=1e-14
v1 in 0 sin(0 1 1k)
r1 in out 1k
d1 out 0 d
d2 0 out d
.option reltol=1e-6
.tran 1u 3m
.four 1k v(out)
.end
```

```text
Total Harmonic Distortion in Percent: 1 point
  v(out)                   1.586140e1
```

The table itself, printed on the screen, has the frequency, the magnitude and the phase of each harmonic.

`.fft v(out)` takes `np` samples (1024; another number becomes the next power of two) from `start=` to `stop=`, the whole run where they are left out.

```spice
What a data sheet says of a converter
v1 a   0 sin(0 1 1k)
v2 out a sin(0 1m 3k)
r1 out 0 1k
.tran 1u 10m
.fft v(out) np=1024
.end
```

```text
FFT Figures v(out): 1 point
  fundamental              1.000000e3
  thd_percent              9.999747e-2
  sndr_db                  6.000022e1
  enob_bits                9.674455e0
  sfdr_db                  6.000023e1
```

- `window=` is `rect`, `bart`, `hann`, `hamm`, `black`, `harris` or `kaiser` (with `alfa=`, 3). The figures are given for `rect` alone: let the stretch hold whole periods.
- `format=unorm` leaves each bin at its own size in volts; otherwise the largest is one.
- `freq=` names the fundamental of the figures, which is else the largest bin.

A spectrum is as clean as the transient is fine. Between two points the curve is a straight line, which for a sine of `n` points a period is an error of `(2π/n)²/8`: 5 parts in a million for 1,000 points, 5 in 10,000 for 100. Choose the step of `.tran` by the distortion you want to see, and lower `reltol` with it.

## .pss, .hb

A slow filter or a rectifier takes a transient hundreds of periods to settle. These two go straight to where it ends up. Every source that moves must go through a whole number of its own periods in one of the card's, undamped, or be a `pwl` or a lone pulse that ends within it; one that does not is refused by name. A delay moves the wave and is otherwise forgotten: what is given is the state long after every start.

- `.pss 1k 256` gives one period as a wave. A smooth circuit takes 256 equal steps and is off by about `(2π/256)²/12` of itself. One with edges takes the steps that a `.tran` would, the longest a 256th of the period, and its table has every point of them, two to three times as many rows as 257; the 257 equal points are among them, and the last row is the period's end.
- `.hb 1k 16` gives the mean and 16 harmonics, complex, each the cosine that makes it: `v(out)` at 1 kHz is `-1j` for `sin(0 1 1k)`. It is exact for smooth waves. It is solved with 32 or more however few you ask for, and 100 at most. Where they do not settle, a note says how many to ask for. A circuit that switches may take seconds: where the search goes round, the sources are let in by parts.

**A period that is found need not be one the circuit stays on.** Both solve for a state that repeats, and a pencil on its tip repeats too: twenty dividers by two, started from rest, gave a period in which none of them divides. Where parts of a circuit could go either way, let a `.tran` show which way they go.

Both cards say so where they see it: *this period solves the equations, and no circuit keeps it: a small push of v(a) against v(b) grows 23 times in a period.* The two nodes are the ones that part, and the factor says how fast: over a million is at once, 1.02 in some hundred periods. Start a `.tran` beside the point, by an `.ic` or a short pulse of current into one of the two, and see where it goes. Where the push comes back *turned over each time*, the circuit most likely repeats after two periods, as a divider by two does: ask for half the tone. `.hbac` and `.hbnoise` about such a period say that they are. A ring or a tank that is driven by a small source at another tone and told so swings by itself: ask for its own period, below.

Of a circuit whose equal parts were run as one, the words *in one of equal parts against the others* say that the copies go different ways; and where some way for them to part was not looked at, a note says so and names `.option fold=0`, which runs them all.

Silence is no proof. A trigger that a small push leaves where it is and a larger one tips has two periods that last, and you are given one. A push that grows by less than a thousandth in a period is not told. Nor may a push be where many parts leave the period and each is a little different, as a row of oscillators at rest with sizes of their own: try one of them alone. And of a period that is told as *not kept* nothing more is said.

**A square wave wants steps, not harmonics.** `.hb` sees a source at two points for each harmonic it is solved with, and one, and nowhere between. A sine loses nothing by that. The edge of a pulse falls between two points, so its time is off by up to one of them, and a slow filter carries the whole of that. `.pss` has a step end at every corner of a source, short ones behind it, and as many where a device switches as a transient needs there. A pulse from 0 to 1 V at 1 MHz with edges of 1 ns, behind 10 kohm and 1 nF, leaves a mean equal to its duty cycle and 23 to 25 mV of ripple; the mean that comes out is off by

| high for | `.hb` 8 or 16 | `.hb` 32 | `.hb` 64 | `.pss` 64 or more |
|---|---|---|---|---|
| half the period | 7.7 mV | 2.1 mV | 1.9 mV | 0.003 mV |
| 37% of it | 0.8 mV | 0.4 mV | 0.4 mV | 0.003 mV |

So take `.pss` there. A period that `.hb` finds is run once more in time from its own start, and a warning says where it is not kept and how far it is off; `.hbac` and `.hbnoise` repeat it. Ask for a `.pss` then, and not for more harmonics: the error does not fall evenly with them, and a filter told as 3.9% off at 32 was 6.7% off at 64, in silence. That run is one period long: what is slower than many periods keeps its wrong start, and its mean may be off by a part of its ripple that the warning does not know: in both rows of the table it names the source, 0.3 to 1.3% off, and not the filter. Silence means that it was compared and is kept, or that the circuit is linear with every sine among the harmonics, where `.hb` is exact. Where it could not be compared, because a step of the run in time was not solved, a warning says so. It costs a few hundredths of the `.hb`, and there is no word to leave it out. Behind a linear circuit under a pulse it costs more than the `.hb` itself, up to thirteen times as many instructions, for the `.hb` is a small matter there. A sine above what a card is solved with, and a pulse that falls between the points of a `.hb`, are named before the solve.

**A converter** has its period at the default, and with fewer steps: a buck, a boost, a class E stage and a charge pump are within a hundredth of their ripple of a transient that has settled for hundreds of periods, most within a thousandth. A period with edges is looked at twice: once it is found, one more goes by steps half as long, and what that leaves is followed through the slow nodes too, so that the mean of a large capacitor is not taken on trust. What you are given is the finer answer. Where the two are apart by more than 0.6% of a node's swing a warning says so, by how much and where, and the answer may still be off by as much: ask for four times the steps, or lower `reltol`. A flyback whose leakage rings for a hundred turns a period takes thousands of steps, whatever you ask for. A switch `S` or `W` has its period where its model has no `vh`; give it an edge that goes through `vt` fast.

An oscillator has no source that sets its period. Name a node that swings, and guess the frequency:

```spice
A ring of three finds its frequency
.model n nmos level=1 vto=0.5 kp=200u
.model p pmos level=1 vto=-0.5 kp=80u
.subckt inv in out vdd
mn out in 0 0 n w=2u l=1u
mp out in vdd vdd p w=5u l=1u
cl out 0 100f
.ends
vdd vdd 0 1.8
x1 a b vdd inv
x2 b c vdd inv
x3 c a vdd inv
.hb v(a) 500meg 3
.save v(a)
.end
```

```text
Oscillation Frequency: 1 point
  frequency                3.273285e8
  period                   3.055035e-9
```

It is let go from rest with that node pushed aside, or as the deck's `.ic` has it, the nodes you name held while everything else settles, and runs for forty of the guessed periods before the exact search, and on, up to four hundred, while its swing still grows. A ring of five of SkyWater's transistors was found from a fifth of its frequency to five times it. If the node does not swing by then, the card is refused.

A deck may have both, beside each other and with different tones.

### Several tones

Two tones at 2.4 and 2.401 GHz share a period of a microsecond, 2,400 swings long, and two at 1 and √2 kHz share none. Name them all, and how many harmonics each has:

```spice
Two tones into a diode
v1 1 3 sin(0.5 0.02 1k)
v2 3 0 sin(0 0.02 1.3k)
r1 1 2 1k
d1 2 0 dm
.model dm d(is=1e-12)
.hb tones=1k 1.3k nharms=7 7 intmodmax=3
.save v(2)
.end
```

Out come the products of the harmonics, `k1·1000 + k2·1300` Hz, a row a frequency from 0 on, each the cosine that makes it, as a `.hb` of one tone gives them. Intermodulation of the third order stands at 700 Hz and at 1.6 kHz, 4.1512e-5 V each; products that fall on one frequency are one row.

- `nharms` has a number a tone, and it is solved with just these. A `.hb` of one tone solves with twice the harmonics it gives out, and with 32 at the least, for its last ones are the least exact; of two tones that would be four times the work, so here the number is yours. Every node has every product `|k1| ≤ 7`, `|k2| ≤ 7`.
- `intmodmax=3` prints the products up to the third order, `|k1| + |k2| ≤ 3`, and each tone's own harmonics. It chooses among what is there and changes none of it; without it the largest `nharms` is taken. Alone, without `nharms`, it stands for all of them.
- `.qpss 1k 1.3k 7 7` is the same circuit solved the same way, and gives `|X|` of every product of both signs, half a cosine's height at each: the first tone turns the fastest. Five harmonics a tone where none are said.
- `subharms=2` divides the lowest tone by two, for a circuit that repeats after two of its periods. `ss_tone=2` leaves the second tone to a small signal: what is left is a `.hb` of the others.
- A sine may stand at a tone or at a product of them; any other source repeats with one of them, and counts with as many of its harmonics as that tone has. A current or a voltage that moves with none is refused by name.

Give the strongest tone, a mixer's oscillator, the harmonics that its edges want, 16 to 32 where transistors switch, and each weak one 3 to 5. A mixer of 2,000 transistors with 16 and 3 takes some 4 rounds.

**What is told.** Each round looks at the tones' phases in other places, and what the harmonics are too few for goes on moving with them. Two sentences say how far the rows hold:

- *the product at 700 Hz of v(2) is held to 3.0% by 7 and 3 harmonics of the tones: take 14 and 6 where it matters*: a product within 80 dB of the largest of its output still moves by that much, which is mostly more than it is off. It is said from half a hundredth on. Twice as many of two tones take four times as long, and brought 13 of 17 drawn circuits that had been told so under 2%; the four others switch.
- *products under -107 dB of the largest of their output are not all settled to 1%, the one at 1030 MHz the loudest*: what is louder is settled, and of the fainter ones each may be or may not. `.option reltol=1e-6` goes one round further. Nothing is said of a tone's own harmonics from the fourth on, as a `.hb` of one tone says nothing of them, and nothing of what lies 130 dB down.

A transistor amplifier under two small tones has its third order right to a few thousandths of a dB at the default `reltol`, down to 125 dB under the tones. `.save` the outputs that matter: then these decide when it ends, and not every node there is. A switch has a corner where its current turns round, and its third order stays at 10 to 20% with any number of harmonics: that is told too.

An oscillator beside tones of its own is not built, nor is this on a graphics card.

## .hbac, .pac, .hbnoise, .pnoise

What a mixer does to a small signal depends on where in its period it is, so a signal at `f` comes out at `f` and at every `f + k·f0`. With an `ac` value on a source, `.hbac dec 5 1k 1meg` after a `.hb` gives a column for each: `v(out)_h0` is the gain at the signal's own frequency, `v(out)_h1` what lands one tone above, `v(out)_h-1` one below. `.save v(out)` keeps them all.

`.hbnoise v(out) vin dec 5 1k 1meg` is the noise at the output, `onoise_spectrum`, with what every harmonic folds down to it, and the part of each element. White noise only, here and in `.pnoise` and `.ptdnoise`: 1/f noise is left out, and a warning says so where a model has any.

**Beside a blocker.** Behind a `.hb tones=` or a `.qpss` the three cards stand on all its tones, and a side band has a number a tone: `v(out)_h[1,0]` lands one first tone above the signal, `v(out)_h[1,-1]` a first tone above and a second one below, `pxf_h[0,0](vdd#branch)` is the supply's ripple at the output's own frequency. So a receiver's gain and noise beside a strong signal in the next channel are two cards:

```
.hb tones=2.4g 2.41g nharms=16 4
.hbac lin 1 1meg 1meg
.hbnoise v(out) vin dec 5 10k 10meg
```

A faint side band wants more harmonics of the blocker than the steady state does, and no sentence says so. In a balanced mixer beside 50 mV five of them had the gain to 2e-4, and the side bands 45 to 60 dB under it to 0.4 to 4% of themselves; eight had those to 0.3%, eleven to 0.02%. So where one matters, ask twice.

Every side band of the box is in the sums. 1/f noise is in this `.hbnoise` as white noise is, moved by every product of the tones.

`.pac 1meg dec 5 1k 100k 3` and `.pnoise v(out) vin dec 5 1k 100k 1meg` are the same with the tone on the card and no `.hb`. About an oscillator neither is built. Where a source has corners, or there is a switch, their period is a `.pss`'s, and the small signal sees it at 65 to 201 equal points: the gain of four converters for a slow ripple of their supply came out 0.001% to 0.3% from the slope of their settled output, and that of a fifth, whose transistor is caught at the very edge, 4% from it, with a warning that said 16% at the most.

**What reaches the output.** `.hbac` follows one signal to every node. `.hbxf v(out) dec 5 1k 1meg` after a `.hb` asks the other way round: what an ampere into each node, or a volt more in each voltage source, makes of `v(out)` at the swept frequency, from every sideband. `pxf_h0(vdd#branch)` is the supply's ripple at the output's own frequency, in volts a volt; `pxf_h1(vdd#branch)` what the supply has one tone above it and the mixer brings down; `pxf_h-1(x)` the same of an ampere into node `x` one tone below. One sweep gives them all at the price of one signal's. `.save i(vdd) v(x)` keeps those two places. `.pxf v(out) 1meg dec 5 1k 100k` has the tone on the card and three sidebands on each side; without an output it takes the last node of the deck and says so.

**The noise at a moment.** `.pnoise` is the mean over the period; a sampler and a clock edge ask what it is at one time of it. `.ptdnoise v(out) time=250n dec 5 1k 1g` after a `.pss` or a `.hb` gives `ptdnoise_density` in V²/Hz at 250 ns into the period, by the frequency the noise comes from. Its integral over the frequency is the variance of `v(out)` at that moment: behind a closed switch kT/C, and at an edge, its root over the slope there, the jitter. `time=lin 3 250n 750n` takes three moments, a plot each. Only the tone is taken from the card above: the period is solved anew, like that of a `.pnoise`.

**How small a sideband can be trusted.** The small signal itself is solved as exactly as `.ac` solves its own, whatever `reltol` says: a sideband of a millionth of the largest is right to 1e-9 of itself for the period it stands on. What limits it is the period. Its tolerance hardly matters, 3e-7 of a sideband between `reltol=1e-3` and `1e-9`. The number of harmonics does. A rectifier and a ring of diodes have every sideband down to a millionth right to 4e-5 with 32 harmonics and to 3e-7 with 64. Behind transistors that switch it is not enough: with 32 a sideband above a hundredth of the largest was up to 5% off, and one of a ten-thousandth wrong by all of itself, still by a third with 64. So `.pac`, `.pxf`, `.pnoise` and `.ptdnoise` ask twice at the first, the middle and the last frequency of their sweep: with 16 harmonics and with 32, and with 64 and 100, the most there are, while the noise or one of a node's sidebands up to the third still moves by a thousandth. Where that is not 32 a warning names the number, and it says about how far off the answer may be where 100 were not enough, for a sideband also of which node, and for a noise that is worse between the three at which frequency. A notch where one source cancels itself on two paths is not seen: what is left there may be off by a few per cent without a word. Under a `.hb` the number is yours: the same comparison warns you and says what to ask for.

A frequency that cannot be solved ends the sweep before it, and the reader says which.

## .trannoise

How far noise scatters an output at a moment of the transient above it. No sample is drawn: the number is what infinitely many would give. The circuit is quiet before the transient begins.

```spice
Noise of a resistor charging a capacitor
r1 out 0 1k
c1 out 0 1p
.tran 5p 3n
.trannoise v(out) time=1n
.end
```

```text
Transient Noise Analysis: 1 point
  time                     1.000000e-9
  onoise                   5.985972e-5
  onoise_r1_thermal        5.985972e-5
  onoise_r1                5.985972e-5
```

`onoise` and its parts are in volts. Without `time=` there are 20 moments, with `points=50` fifty. This one is `sqrt(kT/C·(1 - exp(-2)))` by hand.

## Options

```text
.option reltol=1e-4 temp=85
```

| Option | Default | What it does |
|---|---|---|
| `reltol` | 1e-3 | the relative error allowed; 1e-4 for careful work, 1e-6 for distortion |
| `vntol`, `abstol` | 1e-6 V, 1e-12 A | the absolute errors allowed |
| `gmin` | 1e-12 S | the least conductance of a junction |
| `method=gear` | `trap` | damps the ringing that the trapezoidal rule leaves on hard edges; `bdf` is another word for it |
| `xmu` | 0.5 | damps that ringing and keeps `trap`: each step leaves `xmu/(1-xmu)` of it, so 0.49 brings it to a fiftieth in a hundred steps. From 0 to 0.5; the further from 0.5, the more of a real oscillation goes too |
| `maxord=1` | 2 | keeps a transient at backward Euler, with either method: it damps everything and takes many more steps. No method here or in ngspice goes over 2, so 3 to 6 are 2 and a warning says so |
| `itl1`, `itl2`, `itl4` | 100, 50, 10 | iterations for an operating point, a sweep's point, a time step; a run that would stop for them goes back to its longest step that failed and gives each `itl1` |
| `trtol` | none | asks for ngspice's own time steps and is the factor of their error test: `trtol=7` to compare with ngspice point by point ([below](#how-the-time-step-is-chosen)) |
| `chgtol` | 1e-14 C | the charge under which a step's error is no longer held to `reltol` |
| `temp` | 27 | the circuit's temperature; `.temp 85` is the same, and `.temp -40 27 85` runs the deck at each |
| `tnom` | 27 | the temperature the models were measured at, for every card that does not say its own `tnom`. Four go by themselves: HiSIM2, 27 as in ngspice; PSP103 and JUNCAP, `tr` and `trj`, 21; MEXTRAM, `tref`, 25; and so does a model called by its author's name, `hicuml2va` or `bsimcmg_va` |
| `scale` | 1 | multiplies transistor sizes |
| `rshunt`, `gshunt`, `cshunt` | none | a resistance, conductance or capacitance from every node to ground. They load the circuit in every analysis, make no noise and stand in no list. ngspice reads `gshunt` and does nothing with it, and one built without XSPICE passes `rshunt` over |
| `seed` | none | draws the statistical functions, once for the deck without an `.mc`; with one it is the seed of its runs ([Monte Carlo](8-test-benches.md#monte-carlo)) |
| `delmax` | none | the longest step of a transient that names none |
| `fold=0` | 1 | runs every element, also where a circuit has equal parts ([below](#equal-parts)) |
| `evaluate=cpu`, `cuda`, `hip` | the quicker | runs transients on the processor, or on a graphics card ([below](#graphics-cards)) |

Options about printing are ignored, and so is `noopac`, which changes no answer. Nine of ngspice's would change the answer, and a deck with one is refused: `defw defl defad defas` (write the sizes on the transistors), `rseries diode_rser diode_cj0 ramptime badmos3`. Any other is named in a warning.

`method`, `xmu` and `maxord` say how a `.tran` takes its steps; `.pss` and `.hb` have a rule of their own.

Every element follows the temperature, and so does its noise. An element with `temp=60` has a temperature of its own, one with `dtemp=10` is ten degrees warmer than the circuit.

### How the time step is chosen

A transient takes the longest step that its own error allows, up to the longest the `.tran` card allows. ngspice judges that error by a rule from SPICE 2 that counts it about six times too small, and then lets seven times as much pass. So at the defaults about one in five of the circuits that people type is off by more than 1% of its swing there. Here a step is held to about six times less, unless the deck names `trtol`.

This half-wave rectifier shows it. No part of it can lift `out` above the 10 V of its source, and by hand the peak is 9.29 V:

```spice
half-wave rectifier
vin in 0 sin(0 10 60)
d1 in out dmod
c1 out 0 47u
rl out 0 1k
.model dmod d
.tran 1m 100m
.meas tran peak max v(out)
.end
```

```text
peak                =  9.625033e+00 at=  8.754297e-02
```

With `.option trtol=7` the peak is 10.35 V, and ngspice 47 says 10.18. The longest step is 1 ms here, a seventeenth of a period; `.tran 0.1m 100m` gives 9.28 V. What a shorter step does not mend is rarely the step: try `reltol=1e-4` then.

A card with `trtol` in it, whatever the number, gets ngspice's steps. Name it to compare two runs point by point, or to have the points of an earlier version.

## Equal parts

An array of cells, the fingers of a wide transistor, a memory of which most words rest: such a circuit has parts that behave alike at all times. `circuit-spice` finds them before it runs, runs each of them once and says so:

```text
folded: 10221 elements with equal parts run as 33, and told for each ('.option fold=0' runs them all)
```

The file still has every node, every current and every value inside a device, as the whole circuit gives them. How much faster a run gets hangs on the circuit: 10 times on a mirror of 256 cells and 39 on a memory of 1,700 of which most rest, with the reading and the writing in it, not at all where no two cells are alike.

- Parts are equal only if everything about them is: the elements, their values, what they hang on and what they start from. One load that differs keeps its own part apart and leaves the others together; a wire's resistance between the cells of a row, or a width of its own for each transistor, leaves nothing to fold.
- The two halves of a latch are alike too, and are kept two. Equal diodes are run each, at nodes that are one: a diode with `m=60` leaks its `gmin` once, as in ngspice, and sixty leak it sixty times.
- Folded are `.tran`, `.dc`, `.ac`, `.noise`, `.tf`, `.sp`, `.pss`, `.hb` and the small signals and the noise about a period, with an `.op` beside them or without. A deck with a `.pz` or a `.sens` runs whole, and so does one with fewer than 50 transistors, diodes and the like, or in which under a third of the elements would go.
- Where a run does not come to its end, or starts between two states, the whole circuit is run after it, and what is told is of that.
- A circuit that can rest in several states, or whose edges fall where a rounding puts them, may begin in another state or part from the unfolded run by as much as that run does from itself with another `reltol`; `.ic`, `.nodeset` or `.option fold=0` decide it.
- With a `.save` that names no current, sources of the same voltage count as one whatever hangs on them, so more folds.

## Graphics cards

A long transient of many transistors can run on an NVIDIA card. The program is built for AMD's cards too, but nobody has run it on one yet. So it never picks one by itself, and says so where `circuit-core calibrate` found one; `evaluate=hip` asks for it, and compare such a run with `evaluate=cpu` before you trust it. Between an NVIDIA card and the processor `circuit-spice` picks by itself, whichever it expects to end first, and says so before it starts:

```text
on the RTX 3070, 40 s to 70 s; 8 threads: about 100 s
```

**Run `circuit-core calibrate` once, or no card is ever considered.** It takes about a minute on an idle computer, measures the processor and the card, and keeps both in `~/.local/share/circuit-core`. Until then the processor runs everything, and a run that is told to last says how to change that:

```text
between 1.2 s and 4.1 min on 4 threads; for a closer time, and for a graphics card to be considered, run 'circuit-core calibrate' once
```

Calibrate again after a change of card or processor, and where the program may use another number of cores than it was calibrated with. A computer without a card, and a deck that takes a second or less, always use the processor.

- **The last digits are other ones.** The card solves twelve time steps at once and the processor one, so the two agree within `reltol` and not to the last bit. Each gives the same file every time. To compare files between computers, write `.option evaluate=cpu` in the deck, or `evaluate=cpu` after the command.
- `.option evaluate=cuda` asks for the card whatever it costs, and that can be twenty times the processor's time. Leave the option out and the program chooses. Where the card cannot run the deck, that is an error with its reason; where the program had picked the card itself, the processor takes over and a warning says why, for instance that the card's memory is full. A card that another program is computing on is not picked. And a picked card is watched: where the first steps turn out to be more work there than expected, the processor starts the run over and a warning says so, which costs about a second. A circuit that becomes hard only later in its run is noticed later, and what the card has done by then is lost: by our estimate such a run can take up to about twice the processor's time. If a deck of yours does that, write `.option evaluate=cpu` in it.
- A card runs transients of BSIM4 and BSIM-CMG transistors with wires, capacitors and sources from a node to ground. Other devices beside them are evaluated by the processor each round, which costs time. It does not run a circuit with coils, controlled voltage sources, sources between two nodes, lines, switches or digital parts, nor one under `method=gear`, `maxord=1` or an `xmu` of its own, or one that measures a crossing while it runs.
- A deck with `.step`, `.mc` or anything else that makes several runs stays on the processor unless you ask for the card. Then up to eight runs share it, as many as its memory holds and `threads=` allows; each gives the file it gives alone.
- On a gaming card the processor usually wins. Such cards are slow in double precision; long transients of layouts are where they come out ahead. Where hundreds of transistors share one node that is not held by an ideal source, such as a supply behind a resistor, the processor wins by far, and the program knows it.
- `threads=` asks for the processor too.

Next: [test benches](8-test-benches.md).
