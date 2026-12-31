# FinFETs: what BSIM-CMG would take, and BSIM-BULK, BSIM-IMG and ASM-HEMT beside it

24 December 2026. A request with its size, for the owner to decide (docs/REQUESTS.md, 69). Parts 1 and 2 are built since
(docs/DECISIONS.md M15, `tests/finfet.zig`, which holds AC, noise and self-heating as well); what follows is as it was asked. Every process under 20 nm speaks BSIM-CMG, so until then none of them ran here.

## In short

| Part | Where | Lines | State |
|---|---|---|---|
| 1. The model runs | `src/device/vera/` | 10, and 4 for a refusal by name | tried, right against ngspice 47 |
| 2. A deck may name it | `src/text/` | some 10 | not begun |
| 3. A kernel for it | VerA's generator, one line a shape here | 100 to 150 in VerA, as many of tests: my estimate from a scratch copy that passes over what it lacks | not begun |
| 4. Its inner nodes closed, replay, the held factor | here already with sky130 (DN1, DN2); a fifth terminal has to go | some 20 | not begun |

With parts 1 and 2 FinFET decks run and are right, at 0.28 to 0.75 of ngspice's speed. Part 3 is what makes them fast. Nothing here needs a line in `src/device/model/contract.zig`.

## 1. What stops the mapping, and two ways past it

Not the charge sites (28 of the 64 a core device may have) and not the unknowns (30). One thing: the model calls `$error` where a length or width of the card
comes out at zero or below, 46 calls in all. VerA latches that as a word in the instance, returns zeros from then on, and clears the word in `setupInstance`;
the core refuses a device that has either. The calls read the card alone, so there are two ways, and they go together:
- **At every evaluation:** where the word is set the result is NaN, so no solve takes the zeros. 10 lines with two compiler limits raised. On the branch. Not tested, for no card here raises one.
- **Once, when the card is prepared:** one evaluation at zero, and `out_of_range` where the word is set, as sky130 does with BSIM4's `Fatal_Flag` in `card.zig` `finish`. 4 lines. The user reads which model refused, not which of the 46 sentences; those would take a field in the ABI, and every model compiled again.

## 2. Is it right

Oracle: ngspice 47 with `openvaf-r`'s build of the same `.va` through OSDI. That compiler shares no code with VerA; it is run beside us, and nothing of it comes in.
Cards: the example ngspice ships, and ASAP7's `nmos_rvt` and `pmos_rvt` (7 nm, predictive; written for BSIM-CMG 107, run here on 112.1; `capmod` and `coremod` are no longer known to it).

| | n and p at 26 biases, greatest difference of a terminal's current | chain of 40 transistors: points | its rms error at stages 1, 10 and 20, ours and ngspice's own |
|---|---|---|---|
| example card, 1.0 V | 5e-19 A, up to 0.46 mA | 432 and 432 | 0.0072 0.0481 0.1192; 0.0072 0.0481 0.1192 |
| ASAP7, 0.7 V, L 20 nm, 3 fins | 3e-19 A, up to 0.18 mA | 432 and 432 | 0.0057 0.0237 0.0580; 0.0057 0.0237 0.0579 |

Not compared: AC, noise, self-heating (`shmod`), the gate resistance, NQS. A default card cannot stand for a real one: my first table was made with cards that had lost their `TYPE`, and nothing switched.

## 3. How fast, and why not

A chain of 500 inverters, one core, alone on it:

| | ours | ngspice 47 |
|---|---|---|
| example card | 8.6 s | 6.5 s |
| ASAP7 | 17.8 s | 5.0 s |
| BSIM-BULK's example card | 3.5 s | 4.2 s |

ASAP7's 17.8 s by region: 3.9 the evaluations, 3.3 us each; 14.1 the factor. The factor is not its own fault: every transistor brings 14.5 unknowns, most of them currents of branches at 0 V, and
the pivots leave the place the planner gave them (12.6 million operations a factor; 0.5 million and 1.4 s with `ordering=nested_dissection`). A kernel has no such unknowns.

*Since then* (24 December 2026, DECISIONS M16) the 0 V branches are gone: 0.5 unknowns a transistor, 0.03 s the factor, 4.3 s the run where the build before takes 18.6 on the same machine; on four cores 1.15 s for 15.3. In three pairs with ngspice 47 on one core: 4.73, 4.78 and 4.83 s for 5.58, 5.50 and 5.36. What is left is the evaluations.

## 4. A kernel's price

From VerA's generator, a scratch copy that lists what it lacks and goes on, so that its code is wrong and its count is near:

| Card | operations of a transient evaluation |
|---|---|
| BSIM-CMG, example, n | 1,996 |
| BSIM-CMG, ASAP7, p | 1,971 |
| BSIM-BULK, example, n | 2,905 |
| BSIM-IMG, defaults, n | 5,679 |
| for comparison: BSIM4, our bench card | 2,427, and 171 ns at width 4 |
| PSP103 | 5,210 |

So BSIM-CMG costs what BSIM4 costs: 150 to 200 ns for today's 3,300 (estimated from the counts). No loop and no array stands in the way. What the generator has to learn, all of it, for BSIM-CMG:
- a node the card ties to ground (`t` without self-heating, `q` and `n` without NQS) and a branch of 0 V between two nodes (`d` to `di2`, `s` to `si1`, `di1` to `di2`): seven unknowns gone, two nodes made one;
- a switch branch it does not see decided by the card, seven times, three of them with a charge;
- `tanh`, which is one exponential and a division;
- the jobs of `$error`, which read the card alone and leave no code.

BSIM-BULK asks for `asinh` and `cosh` besides (a logarithm and a root, an exponential); BSIM-IMG for `sin`, `cos`, `tan`, `atan`, `sinh` and `cosh`, of which the first four have no lane form yet.
A shape line here serves one combination of flags: ASAP7's eight cards share theirs (`igcmod 1 igbmod 0 gidlmod 1 geomod 1 rdsmod 0`), n and p apart.

**The line for the kernel, written before its first run** (24 December 2026). ASAP7's n and p cards get a kernel each. It is taken if a chain of 500 ASAP7 inverters (`chain`, 1 ns, the run of part 3) takes 1.7 s or less on one core, where it takes 4.8 today, and if every current, charge and partial of the kernel is VerA's own evaluation's within 1e-9 of its row at the points of `tests/model_kernels.zig`, and `tests/finfet.zig` passes unchanged. *Expected:* some 2,000 operations, so 150 to 250 ns an evaluation for 3,300 to 3,900, and 1.0 to 1.2 s the run. No other model's generated text changes, device or kernel.

*What an evaluation consisted of*, before the kernel: the same `evalQ` on ASAP7's n card in families that carry fewer partials, one quiet core. All 20 partials 3,690 ns; without the temperature's two 2,640; without the 13 this card does not use 2,390;
no partial at all, the values alone, 1,750. Noise is not in it. So half is the values, and leaving out what nobody reads would have brought the run from 4.8 to some 3.1 s: not enough, and the kernel has none of them.

*What came* (25 December 2026, DECISIONS VK16): the line is met. **The numbers to quote** are of a circuit where every stage switches: inverter chains of 125 stages side by side on one pulse, ASAP7's cards, 0.7 V, 0.5 fF a stage, 1 ns.
ngspice is 47 with KLU and openvaf-r's build of the same `.va`, compiled `-O3 -march=znver2`: its serial build on one core, on four its OpenMP build of the same source with 4 threads. Two pairs, both ALONE (others took 50% and 21% of one of the four cores). Ours is the best of three runs, ngspice's one run:

| all switching | ours | ngspice 47 | times faster |
|---|---|---|---|
| 1,000 transistors, one core | 0.411 and 0.423 s | 5.60 and 5.24 s | 13.6 and 12.4 |
| 1,000, four cores | 0.125 and 0.127 s | 1.93 and 1.90 s | 15.4 and 14.9 |
| 4,000, one core | 1.66 and 1.68 s | 31.9 and 28.6 s | 19.2 and 17.0 |
| 4,000, four cores | 0.470 and 0.474 s | 16.1 and 14.1 s | 34.2 and 29.8 |

*The curves were compared first*, every 60th or so of the stages: serial and OpenMP the same bytes, ours within 4.0e-4 of the supply (rms), all 220 points, each stage looked at swinging by 0.72 V or more; ours the same bytes at 1 and 4 workers.

**One long chain, which was published first, is mostly at rest.** In its 1 ns the pulse comes as far as stage 125 and not to stage 150: 70 to 75% of the 1,000 transistors and 93 to 94% of the 4,000 never switch. That had not been looked at. The ratios do not come from it: ours takes 4% less to 6% more on the circuit where all switch, ngspice up to 13% more or 9% less.

| one chain, mostly at rest | ours | ngspice 47 |
|---|---|---|
| 1,000, one core | 0.394 and 0.398 s | 5.06 and 5.08 s |
| 1,000, four cores | 0.118 and 0.121 s | 1.85 and 1.89 s |
| 4,000, one core | 1.73 and 1.75 s | 28.2 and 31.4 s |
| 4,000, four cores | 0.461 and 0.473 s | 14.3 and 14.7 s |

The same chain with the kernels and before them, two earlier pairs, ngspice on one core:

| ASAP7 transistors | with the kernels | before them | ngspice 47 |
|---|---|---|---|
| 1,000 | 0.403 and 0.404 s | 4.60 and 4.58 s | 5.25 and 5.17 s |
| 1,000, four cores | 0.125 and 0.123 s | 1.23 and 1.25 s | above |
| 4,000 | 1.79 and 1.79 s | 17.9 s, a run of its own | 28.7 and 28.2 s |

The kernels agree with VerA's own evaluation within 1e-9 for currents and charges and 1e-6 for their partials, as every kernel but BSIM4's does, on their own cards and on 200 random ones of each polarity (`tests/model_kernels.zig`); `tests/finfet.zig` passed unchanged, and got 18 biases with the drain below the source, every terminal against ngspice 47, at rest and at 1 GHz. No other kernel's text changed, all 30 compared.
*Where the forecast was wrong:* the evaluation, 150 to 250 ns expected, takes some 380. The kernel has 3,310 operations where the scratch copy had counted 1,996, with 44 exponentials and 31 logarithms; BSIM4's bench kernel has 1,691 with 14 and 8. The run is shorter than forecast all the same, for the matrix of four terminals costs nothing.
*How many shapes a kit needs,* asked in the list of what I did not know: five for ASAP7, whose eight cards share their flags. An n card's `ucs` is an exponent that is 1 at 25 degrees and leaves the straight line there on either side; a p channel's short-channel term ends between 20 and 24 nm. From -40 to 125 degrees and from 20 to 100 nm every card has its kernel; at 240 nm an n card has none and runs by VerA's evaluation. A shape costs a build with BSIM-CMG 146 s of one processor and 1.7 MB of code; a default build has neither.

## 5. What the held factor and replay ask

Both take a transistor of four terminals with at most five nodes inside and no current among its unknowns (`kept_shape.zig`); sky130 brings the closing of the inner nodes. BSIM-CMG has at most
`di`, `si` with `rdsmod`, `ge`, `gi` with `rgatemod`, and `di1`, `si1` between; two of the last fall together. So with the kernel of part 4 it fits, its gate resistance included: a linear conductance inside, which closing takes as it takes BSIM4's body network.
The fifth terminal, the temperature, is not in a kernel's record where the card does not heat itself. With `shmod 1` such a card keeps VerA's evaluation and the exact factor. `src/device/assembly/inner.zig`, which closes inner nodes, has nothing to do for ASAP7: its cards leave none.

*What it would come to* (estimated, not measured): the ASAP7 chain some 0.2 to 0.4 s for ngspice's 5.0. `logic_1k` in BSIM4, as many transistors at as many operations each, takes 0.18 s for 1,180 iterations; this chain has 836.

## 6. The reader

`LEVEL 72` is in its table and `TYPE` is set from `nmos` and `pmos`. A card that names four nodes has to leave the fifth to a node of its own, or to nothing once part 4 is done. `nfin`, `tfin` and `l` pass as they stand.

## 7. Licences

BSIM-CMG 112.1.0, BSIM-BULK 107.2.1, BSIM-IMG 103.1.0: ECL-2.0, University of California (`models/LICENSES.md`, licence and notice files beside them). ASAP7's cards: BSD 3-clause, Arizona State University; they may be kept here with their notice.
They were fetched from `The-OpenROAD-Project/asap7_pdk_r1p7`, `models/hspice/7nm_TT_160803.pm`, sha256 `684708ee...`, the two `rvt` cards are in `tests/fixtures/frontend/asap7_rvt.pm` with the notice, and as `models/cards/asap7_*.zon` for the kernels.

## BSIM-BULK

BSIM4's successor for planar transistors, with a charge that is symmetric in drain and source. It stops at the same word and runs with the same ten lines: currents within 2e-18 A of ngspice's, the chain of 40 at 0.0037, 0.0246, 0.0645
where ngspice has 0.0037, 0.0245, 0.0645, and 3.5 s for 4.2 on 1,000 transistors without a kernel. A kernel of 2,905 operations asks for what BSIM-CMG's does and for `asinh` and `cosh`. Few public kits use it. After BSIM-CMG it is a small step.

## ASM-HEMT

Gallium nitride, for power and radio. It has no `$error` and stops at the core's 64 charge sites: 122 of them. They lie on 52 branches, since a field plate's charge is written in pieces, so summed by branch they fit, and the
contract stays as it is; some 20 lines in `src/device/vera/tables.zig` and `evaluate.zig`, an estimate. It has 51 unknowns and was not tried further. A converter has two such transistors, so a kernel would gain little; what matters there is that it runs at all.

## What I do not know

Whether the generator meets something after the list above once it makes right code; the scratch copy ends without a refusal, but it was not run. Whether AC and noise hold.
Decks and scripts: `spice-work/rivals/try/finfet/` (`fin.py`, `chain.py`), `rivals/try/psp/list.sh`.
