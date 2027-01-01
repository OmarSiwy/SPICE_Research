# The netlist reader, checked and timed

What `tests/frontend/` is too small for. The reader is `src/text/`; its plan and verdicts are in
[docs/FRONTEND.md](../../docs/FRONTEND.md), its language in [docs/frontend/](../../docs/frontend/README.md).

| File | What it does |
|---|---|
| `driver.zig` | `zig build frontend-driver`: times reading and building a deck, compares its circuit with a dump's (`same=`), times its run (`run`); pins how many steps are iterated together (`window=`) and writes the points (`out=`) |
| `same.py` | writes the 36 circuits of `research/vs-ngspice/compare.py` as decks and as dumps and asks the driver whether each pair is one circuit, bit for bit |
| `corpus.py`, `verdicts.tsv` | runs `circuit-spice` on ESpice's decks with known answers (Scouren/Conformance-Suite, `tests/netlist`) and gives each a verdict: `pass`, `refused` and why, `wrong`, `failed` (stopped), `crashed`, `unjudged` |
| `kits.py`, `kits-*.tsv` | runs a process kit's own test benches through the engine and ngspice and compares every point of every curve: SkyWater's 179 devices, with the number the kit has on record, and GlobalFoundries' 58 |
| `inverter.py` | switches a row of inverters of SkyWater's own transistors in the engine and ngspice, and gives the distance of the two outputs and the shift of every crossing |
| `beyond.py` | holds the kits' devices where no bench of theirs goes: capacitances, leakage, saturation, heat, a corner |
| `schematic.py` | reads a flat xschem drawing as data and gives its netlist, for `kits.py`: GlobalFoundries' benches are drawings |
| `hisim2.py` | HiSIM2 as `level=68` against ngspice's own C: random cards, n and p, at rest, small signal, noise and a pulse |
| `inside.py` | holds every value a model names of itself (`@m1[gm]`) against ngspice's, a device a case |
| `monte-carlo.md` | the plan of Monte Carlo and mismatch: what the kits draw per device and per run, the card, what comes out, prices |
| `forms.py`, `forms.md` | counts the forms of the values that follow a voltage or a current, in the decks the reader refuses and in the devices of both kits it refuses for them |
| `missing.py` | holds the reader's list of refused parameters against ngspice's model tables and the engine's models; ends with 1 where they differ |
| `expressions.py` | asks ngspice for every expression of the test in `src/text/reader/expression.zig`; three differ, on purpose |
| `drawn.py`, `drawn.tsv` | 200 formulas, 200 constants inside sources, 200 whole decks and 100 transients drawn at random, always the same ones: Python judges the formulas, ngspice the constants, the decks, these written flat for it by the script, and the transients, by its run of fine steps; `drawn.tsv` keeps its answers |
| `poly_noise.py` | gf180mcuD's resistors with their 1/f noise, six of them in four sizes and temperatures, against ngspice 47 |
| `spellings.py`, `spellings.tsv` | 41 cards in 1,548 spellings, their words swapped, left out, doubled, in braces, with commas for blanks: ngspice's answers are kept, and where both answer otherwise and nobody is told it ends with 1, but for the eight that have their reason beside them. Three seconds |
| `polynomials.py` | E, F, G and H by POLY and TABLE and formulas with currents, drawn at random, against an ngspice that has XSPICE |
| `steep.py` | steep functions written with exponentials, logistic, softplus, softmax, tanh, sech, against their closed forms in sixty digits: value and slope, from 0 V and through the step |
| `drawn_formulas.py`, `drawn_polys.py` | `espice`'s, written without knowing the reader: formulas over a sweep and at a temperature, judged by Python's own arithmetic, and POLYs, tables of up to 60 pairs and `tce=` by ngspice in its PSpice mode and by hand |
| `drawn_starts.py` | `.ic` inside subcircuits, in bodies in bodies, by parameters and through ports, against ngspice 47: the first instant and five moments after it, so it also guards the first step from given volts |
| `rows.py` | writes a deck that is one kind of card over and over, coils, H, `.save`: what grows with the square of its count shows between two |
| `ihp.py` | IHP's 130 nm kit, each device from its corner file against ngspice with the kit's own models, the resistors and the varactor compiled by `OPENVAF`; beside them small cards of our own, for the kit's hide what they do not use |
| `makers.py` | ten parts of five makers, written for PSpice, from ngspice's own examples, put into our language by SPRack (`SPRACK=` a clone of the fork, built): at rest, small signal and transient against ngspice in its PSpice mode |
| `refusals.py` | why other people's netlists are not read: `circuit-spice check` over a folder of them, the reasons counted |
| `decks/sky130_inverter.sp` | two transistors of SkyWater's 130 nm process |

**Which ngspice to ask.** Ours of the flake, 47, is built without XSPICE and drops these options without a word: `rshunt`, `ramptime`, `noopalter`, `maxopalter`, `maxevtiter`, `autopartial`, `convlimit`, `convstep`, `convabsstep`. nixpkgs' 45 has them, and POLY, TABLE and models through OSDI too; 47's own fixes are not in it.

```sh
zig build frontend-driver -Doptimize=ReleaseFast -Dmodels=all --prefix <folder>
python3 -I research/frontend/same.py <folder>/bin/frontend-driver
zig build programs -Dmodels=all --prefix <folder>
python3 -I research/frontend/corpus.py <folder>/bin/circuit-spice <Conformance-Suite>/tests/netlist known=research/frontend/verdicts.tsv
python3 -I research/frontend/kits.py <folder>/bin/circuit-spice <ngspice 47> ~/.ciel/sky130A kept=<folder outside the checkout>/sky130A known=research/frontend/kits-sky130A.tsv
python3 -I research/frontend/kits.py <folder>/bin/circuit-spice <ngspice 47> ~/.volare/gf180mcuD kept=<folder outside the checkout>/gf180mcuD known=research/frontend/kits-gf180mcuD.tsv
```

`drawn.py <folder>/bin/circuit-spice` wants the default models alone and asks nobody. With `ngspice=<ngspice 47> first=1000 count=500` it hunts among decks
nobody has seen, and with `out=research/frontend/drawn.tsv` it writes the record anew, as after any change of the generator.
`beyond.py` takes the arguments of `kits.py`, with `known=research/frontend/beyond-sky130A.tsv` and `beyond-gf180mcuD.tsv`.
`kits.py` takes three minutes the first time, for ngspice's sake, and 16 seconds and 1 second after it: `kept` holds ngspice's answers.
With `known=` it ends with 1 only where a verdict is worse than the recorded one: a pass that is none any more, or anything that is now wrong. What got better is printed.
Through `busy.sh`; the corpus takes 13 seconds. Its last line is the count of each verdict.
**`wrong` counts what was answered, called complete and off**, by the corpus's oracle. Some of its oracles are older than
ngspice 47: a deck is the core's fault only when ngspice 47 itself agrees with the oracle. Where ngspice itself is off,
the verdict says `kept` and why (`OURS` in the script, docs/DECISIONS.md M13).

## What the kits' benches do not ask

`kits.py` holds a device against ngspice where its maker's bench drives it, and no further. A transistor it runs a second time
with drain and source exchanged, which no bench does. What is left, read from the benches; `same` says nothing of any of it:

| | SkyWater | GlobalFoundries |
|---|---|---|
| everything | 27 degrees, the typical corner, no noise, no mismatch | the same |
| transistors | no charge: every bench is a `.dc`, so no capacitance and no delay; the bulk always on the source (so no body effect); no gate below the source; one size a device, 0.15 to 2 um long where the bench names one | the same, with the bulk's current measured apart |
| diodes | forward only, 0 to 2 V: no leakage, no breakdown; no capacitance | -0.4 to 0.8 V: no breakdown; no capacitance |
| bipolars | the collector never below the emitter; no charge | npn at 3.3 V on the collector alone: never saturated, never reversed; pnp with its collector on ground alone; no charge |
| capacitors | one value at 1 MHz with 6 mV across it: how a varactor or a MOS capacitor follows its voltage is not asked | a ramp from 0 up through 100 kohm: accumulation or inversion, never both; no frequency |
| resistors | one voltage, -1.8 V: no coefficient of voltage; some of them forward-bias their own junction there | 0 to 3.3 V, one sign, the body at one potential |

`beyond.py` asks most of it, with benches of our own: every transistor's 16 capacitances against the gate, the drain, both ways, and the
bulk; every diode's capacitance and leakage down to 80% of its breakdown; every bipolar's gummel and output curves through
saturation; the plain n and p of each kit at 125 degrees and in the slow corner. Still asked by nobody: noise, mismatch, the
breakdown itself, a varactor's curve, a resistor's voltage.
