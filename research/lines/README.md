# Coupled coils and lines: how they would go into the core

24 December 2026. A plan, nothing built. The order the lead took: K, then T, then O on T's table; they come after the RF cards and Monte
Carlo. None of them changes `src/device/model/contract.zig`. Counts of lines are estimates. Of the 1,097 decks of our corpus the reader refuses 4 for
K, 6 for T, 14 for O, and 10 each for Y and P, older lossy and coupled lines that could follow O.

## K, any number of coupled coils

- **Form.** `models/kinduc.va` exists and compiles. It is one instance a pair, so a whole inductance matrix is its pairs. Its two terminals are the
  coils' currents, so a terminal of a batch must be able to name a current as well as a node (`Batch.terminals` holds node numbers; a node's
  unknown has its number, a coil's current comes after them).
- **Matrix.** The partials are constant, so they are stamped once a step size (DECISIONS SO12), and a circuit with no nonlinear device stays linear.
- **Step rule.** ngspice tests a coil's whole flux: `ind/indtrunc.c:24` is `CKTterr(here->INDflux, ckt, timeStep)`, and `indload.c:64` to `:77` has added
  `MUTfactor` times the other coil's current to that same `INDflux`, for both coils. The coupling has no test of its own (`indinit.c:109`,
  `.DEVtrunc = NULL`).
  So `ruleOf` cannot say it: it chooses among the charges of one model, and the sum here crosses two batches. Our list is nearly
  there: a `Partial` of `step_charges.zig` already adds a partial times an unknown into a charge by number, but for instance `i` that is charge
  `first + i`, and a coupling's coil is any. K needs a table of its own: for each side of each pair the charge it adds to, the partial and the
  current it reads, sorted by charge, since workers take the charges in stretches. K's own rule is then "none".
- **Held factor.** It refuses such a circuit today (HF13: a current whose row reads another current). A group of coils can leave the matrix exactly,
  through the inverse of its `w L`: cheap for a few coils, dense for a package of hundreds ([F4](../../docs/research/verdicts/07-large-and-post-layout.md)).
- **Replay.** No effect: nothing of it is evaluated.
- **Size.** About 100 lines in the core, 150 for the held factor, 60 in the reader. The ABI stays.
- **Refuse or warn** as ngspice: it factors each group's matrix (`muttemp.c`, `cholesky`) and warns where it is not positive definite.
- **Oracle.** Two equal coils fall into modes of `L + M` and `L - M`, each with a closed form; ngspice 47.

## T as it will be built (25 December 2026, before the code; DECISIONS T17)

**The row,** c6's as it stands, as the instance fields of a hand-written model `line`, so the circuit gets no table of its own: four nodes (plus and minus of end 1, then of end 2), `ohms`, `seconds`, `volts_1 amperes_1 volts_2 amperes_2` (`ic=`, read under `uic` alone).
Two currents a line are unknowns, into the plus of either end; the reader names them `t1#i1` and `t1#i2`. ngspice has four unknowns a line for the same.

| | |
|---|---|
| **In time** | `v1 - Z0 i1 = E1(t)`, where `E1` is `v2 + Z0 i2` one delay ago, and the same the other way round: within a step the ends do not touch. The matrix is constant; `E` goes into the right-hand side, as a source's volts do |
| **At rest** | a wire: `v1 - Z0 i1 = v2 + (1 - gmin) Z0 i2`, ngspice's. One field of the stage switches between the two; the four entries are in the pattern always |
| **What is kept** | a lane keeps its accepted times and two waves a line at each, 8 + 16 bytes a line and point; what is older than the longest delay and two points goes, half the table at a time |
| **Reading the past** | a parabola through three accepted points, once a step |
| **The step** | at most half the shortest delay, and as far as what arrives is straight (below) |
| **Small signal** | the four entries times `exp(-j w td)`, set at each frequency: `.ac`, `.noise`, `.sp`. `.op`, `.dc`, `.tf`, `.sens` see the wire |
| **Refused by name** | `.pz` (no polynomial), `.pss`, `.hb` and what rests on them, `.trannoise`, the window of steps, the card |
| **The held factor** | takes its currents out as a coil's: in time the ends do not touch, and what one end reads of the other at rest is a zero that is left out |

**The step (25 December 2026, DECISIONS T17).** What arrives at an end is known for a delay ahead. A step goes as far as the known wave stays within a tolerance of a straight line from where it stands, and ends on one of its points: the slopes that pass every point so far within the tolerance are a cone, and the first point outside it ends the step at the one before. The end of the step
itself is asked like a point. The tolerance is a tenth of `reltol` times the largest wave of the line so far, plus `vntol`. No step is over half the shortest delay.
ngspice asks of each point alone whether the slope has changed by `rel` of itself plus `abs`, 1 and 1 V/s, and ends a step one delay on. Our first rule was that one, then with 0.9, then by what the corner is worth in volts. It is too much and too little at once: rounding moves faster than 1 V/s and each such corner comes back as several, and an edge's end that changes the slope by less than nine tenths is none.

Points and rms / worst in mV from a fine run (`reltol=1e-5`, a twentieth of the step; two fine runs by the two rules lie at most 1.3 mV apart, and 0.4 on all but one). Drivers: the mean of 24 pulses moved a little, 6 for SkyWater's, against ngspice's own fine run, which has to reach the end; the driver's node for BSIM4, the line's far end for SkyWater, and the receiver's output where two stand.

| | by corners worth `vntol` | by the known wave | ngspice 47 |
|---|---|---|---|
| BSIM4 driver, 50 ps | 9,853; 5.2 / 65 | 3,996; 2.2 / 23 | 9,946; 5.0 / 67 |
| 200 ps | 3,399; 7.7 / 63 | 1,719; 3.2 / 24 | 3,396; 7.9 / 63 |
| 1 ns | 551; 2.1 / 28 | 469; 1.4 / 20 | 695; 2.2 / 30 |
| SkyWater, open, 0.7 ns, steps of 20 ps | 5,108; 5.6 / 95 | 1,084; 5.4 / 88 | 7,180; 5.5 / 95 |
| 5 ps | 11,281; 1.14 / 20 | **2,659; 1.17 / 17** | 13,540; 0.86 / 21 |
| SkyWater, 0.3 ns and a receiver, 20 ps | 11,197; 6.8, 6.2 / 99, 101 | **1,467; 5.1, 4.5 / 82, 86** | 26,741; 5.1, 2.8 / 99, 52 |
| 5 ps | 14,195; 1.17, 0.57 / 24, 14 | **2,599; 1.16, 0.69 / 16, 14** | 22,464; 0.83, 0.49 / 20, 11 |
| 2 ps | 18,940; 0.38, 0.15 / 9, 3 | **6,242; 0.31, 0.12 / 6, 3** | 40,680; 0.23, 0.11 / 7, 2 |
| `ltra1_1_line`, `ltra2_2_line` | 743, 735; 5.3 / 177 | 681, 704; 2.3 / 54 | 497, 509; 9.0, 13.1 / 96, 210 |
| `ltra1_4_line` | 194,474; 0.94 / 25 | 8,656; 0.36 / 13 | 1,098; 12.9 / 185 |
| `ltra3_2_line` | 14,433; 4.8 / 135 | 3,756; 2.8 / 83 | 431; 50 / 849 |
| `ltra4_1_line`, `txl3_1_line` | 1,285, 1,007; 25, 35 / 265, 292 | 1,239, 1,040; 16, 13 / 151, 112 | 727, 263; 47, 86 / 470, 532 |
| `ltra5_1_line`, `txl4_1_line` | 5,901; 0.38 / 5 | 2,982; 0.14 / 7 | 655, 148; 3.0, 78 / 40, 386 |
| `ltra6_2_line`, `ltra7_4_line` | 4,818, 5,597; 4.1, 0.17 / 49, 2 | 2,909, 2,086; 1.3, 0.02 / 20, 0 | 739, 803; 5.8, 4.2 / 48, 39 |
| `txl1_1_line`, `txl2_3_line` | 743, 1,084; 5.3, 3.7 / 177, 90 | 681, 712; 2.3, 3.4 / 54, 90 | 492, 493; 256, 627 / 565, 1,774 |
| 10 and 100 lines in a chain | 188,721, 253,661; 0.04, 0.04 / 1, 1 | **5,578; 0.16 / 4**, 7,773; 0.18 / 4 | 28,545, 9,293; 0.13, 0.75 / 2, 4 |
| 40 inverters, a line behind each | 56,230; 1.14 / 22 | 6,014; 1.26 / 26 | stops at 0.317 of 1.5 ns |
| a hundred lines beside `logic_10k` | 893; 0.00 / 0 | 324; 0.00 / 0 | not run |
| the same where every gate switches, 40 to 240 ps, all different | 39,422; 0.33 / 1 | 2,477; 0.17 / 1 | with KLU not through in 1,500 s, ours in 16 |
| a hundred such lines from one source into one node | 10,205; 0.06 / 2 | 5,108; 0.02 / 0 | with KLU not through in 1,500 s, ours in 0.9 |

In bold where ours is further off than ngspice at the same card. With `reltol` whole for a tenth there are fewer points again (629 for 2,477 where every gate switches) and more error where it counts (6.3 mV for 5.1 at the receiver, 0.83 for 0.36 on `ltra1_4_line`).
*Lines of code, net, in the core:* the line, with loss, and its step: 339 by corners, 336 by the known wave; and the clock is as it was without lines.

**A wave is read** between two points by the parabola through one more, on the side where it bends less. ngspice takes the point before, whose parabola lies over a bend that ends there: after a jump it swings by an eighth of it for two steps.

**Not taken: the straight line where the two sides bend opposite ways** (25 December 2026, [bends.py](bends.py), its line committed before the first run, its table in [bends.txt](bends.txt)). On a ramp between two flat stretches without a point in its middle the two parabolas bend by the same amount to opposite sides, and rounding chooses. `bend = 0` there takes `lattice` from 1.82 mV rms and 83.6 mV at worst to 0.006 and 0.21 (ngspice: 7.05 and 188).
On 36 decks it missed three of its four lines: (1) the rms error may grow by 1.05 on no deck: 1.09 on `bsim4_200p_0`, 1.21 on `txl2_3_line`; (2) the worst point by 1.2: 1.22 and, on `bsim4_1n_2`, 1.21; (3) the points of one deck by 1.05: 1.07 to 1.35 on six, 1.006 over all. (4) held: where a line reads such a ramp the error falls, but only two of those four decks could judge.
On the other two, `ltra4_1_line` and `txl3_1_line`, the rms goes from 18.4 to 40.6 mV, against an answer known to 6. So the rule as built stands, and a deck like `lattice` keeps its 84 mV until it has a point on the ramp.
*A narrower form, not built because it can never act:* straight only on a piece whose two ends are corners of a source. None of the 36 decks has one such piece, for the first step behind a corner is a tenth of the way to the next, so a source's own ramp always has points inside. The five that `lattice` reads blind are the ramp's echoes, 20 ps wide, at 750 to 1,190 ps, where the source is long at rest: their ends are corners of the source some sum of delays later, which no point of the past is marked as.

**What stands.** Matched, open and shorted within 2e-14 V of ngspice's values at steps of 2 ps, on 101, 112 and 112 points where its default takes 115, 238 and 238; a ring of two lines within 1.1e-6 V on 156, where its default takes 1,337 and is 4.9 mV off. As its card leaves it, ngspice is 0.77 V off of 1.67 on 10 ohms into an open line of 5 ns: from rest the change of the slope *is* the slope.

*One line beside ten thousand transistors* (`logic_10k`, 360 ps, 2 kilohms from a gate's output to the line, 2 kilohms and 2 fF at its end): as T was first built the whole circuit lost its held factor, 194 million instructions a point where a resistor in the line's place takes 30. What stood here before, 1.26 times, was measured on a coil. Now, in time alone (the whole run less one of 0.1 ps, which has the same operating point before it), instructions, no fallback in any:

| | points | in time | a point |
|---|---|---|---|
| a resistor in the line's place | 106 | 1.93 G | 18.9 M |
| one line, one with half a neper | 143, 186 | 2.00, 3.52 G | 16.3, 19.1 M |
| a hundred resistors | 106 | 2.02 G | 19.4 M |
| a hundred lines, each at a gate of its own | 324 | 5.84 G | 18.1 M |
| a hundred with half a neper | 279 | 5.31 G | 19.1 M |

By the corners that rounding set the hundred took 4,853 points and 65.5 G. The answers behind the held factor lie within 1.1e-9 V of the exact one's in all four rows with lines, on as many points; by the corners the two took 4,853 and 5,103, for rounding set most of them. ngspice 47 with KLU takes 21 s with one line for 16 without.

## T, a line without loss: the plan of 24 December

- **Form.** A table in the core beside the voltage sources, not `models/tline.va`, whose `absdelay` the ABI cannot map. Each end is
  `v1 - Z0 i1 = E(t)`, and `E` is `v2 + Z0 i2` of the other end one delay earlier. It keeps two numbers an accepted point.
- **Corners.** A corner that reaches one end arrives at the other one delay later, and goes back and forth from there. The list of corners is made
  before the run today (`events.breakpoints.gather`).
  *What landing on an event already gives* (`integrate/clock.zig`): half of it. A lane has one time it is `aimed` at; `propose` ends the step on it bit for
  bit, before the next breakpoint, and `verdict` starts again at order 1 behind it, as behind a corner. Missing is the other half:
  room for more than one such time (each line has several corners under way), times that lie further ahead than the present step, and `afterLanding`
  asking for the gap to the next of them and not to the next breakpoint of the list alone. So `aimed` becomes the first of a short sorted list a lane, filled when a step is accepted.
- **Who else is served.** `S` and `W` turn at a time that is found inside a step, which `aimed` does today; they need no list. A list serves whatever knows ahead
  when something will happen: lines, a controlled source with a delay, a digital gate's output after its delay.
- **Step.** At most the delay, or the wave would be read past the last accepted point. ngspice extrapolates there.
- **Held factor.** Each end becomes a conductance `1/Z0`, and within a step the two ends no longer touch, so a circuit falls into pieces at its lines.
  At rest they do touch (the line is a wire), so the held factor must be given the transient's pattern and not the operating point's.
- **Replay.** No effect. A window of steps is refused at first.
- **AC** needs `exp(-j w Td)` at each frequency, which `G + j w C` cannot hold: four entries a line. `pz`, `pss`, `pac` and `pnoise` are refused by name.
- **Size.** About 450 lines. **Oracle.** The staircase of reflections between two resistors, exact; the line's two-port matrix for AC; ngspice 47.

## O, Y and P, lines with loss (25 December 2026, before any code; DECISIONS T18)

**The idea.** With `a = R/L - G/C`, `z = sqrt(L/C)`, `T = len sqrt(LC)` and `S = s + G/C`, the wave admittance of the line is `sqrt(S/(S+a))/z`, and what a wave has lost at the far end `exp(-T (sqrt(S(S+a)) - S))` beside its delay. Both are analytic but for one cut, `S` from `-a` to 0, so both are sums of
exponentials over it, and with `x = sech^2 v` and equal steps `h` in `v` the weights are `2h/pi sech v` and `2h/pi tanh v exp(-aT x) sin(aT sech v tanh v)`: by formula, no fit. `12 + 3 sqrt(aT)` terms a function and end keep every division between line, source and load within 1.2e-4 up to 3 neper (`aT` = 6), 3.5e-4 at 15. `loss.py` has the rule and the exact answer.

**Two forms of it.**

| | parts | beside the matrix |
|---|---|---|
| What it is | a term is a resistor and a capacitor in series, all else currents steered by volts and two ideal lines, one a direction | T's table with 4 more numbers a term and line, moved on by one product a step; an end is one conductance that depends on the step, and a known current |
| Program | [loss.py](loss.py), `parts` | [beside.py](beside.py) |
| Unknowns a line, `aT` = 1 | 70 | T's 2 |
| Lines of code, by estimate | none in the core, some 200 in the reader | 100 to 110 in the core, 30 in the reader |
| At rest | the resistance within 1e-7 V | the resistance |
| `.ac`, `.sp` | within 5e-5 | exact, `cosh` and `sinh` at each frequency |
| `.noise` | the resistors must be told to be silent | none. LTRA has none either: 50 ohms before a line of 50 ohms give 9.10e-10 V, the 50 ohms alone |

**Against the exact answer,** at each run's own points, the furthest of either end in volts of 1 (50 ohms, delay 1 ns, edges of 0.1 / 10 ns):

| | beside, 20 ps | parts, 20 ps | LTRA, 20 ps | beside, its own steps | parts, its own steps | LTRA, its own steps |
|---|---|---|---|---|---|---|
| `aT` 1, matched | 6.9e-5 / 4.7e-6 | 6.9e-5 / 4.7e-6 | 4.8e-4 / 3.6e-4 | 6.9e-5 / 2.1e-5 | 3.1e-4 / 4.2e-5 | 9.2e-4 / 1.6e-3 |
| 1, open | 1.0e-4 / 7.1e-6 | 1.0e-4 / 7.1e-6 | 5.4e-4 / 3.2e-4 | 1.0e-4 / 5.1e-5 | 9.3e-4 / 9.7e-5 | 2.4e-2 / 1.2e-3 |
| 6, matched | 7.1e-5 / 6.0e-6 | 7.1e-5 / 6.1e-6 | 6.2e-4 / 5.8e-4 | 1.2e-3 / 7.1e-5 | 1.9e-3 / 9.9e-5 | 1.3e-3 / 1.2e-3 |
| 6, open | 7.1e-5 / 6.8e-6 | 7.1e-5 / 6.8e-6 | 2.0e-3 / 1.9e-3 | 2.3e-3 / 2.1e-4 | 1.9e-3 / 1.0e-4 | 3.2e-3 / 3.1e-3 |

At the same points the two forms are the same to two digits. Own steps are at most 400 ps: 164 to 259 points beside, 77 to 93 by parts, 156 to 297 for LTRA. Beside, the steps here double from a two-hundredth of a delay behind every corner, for the program has no control of the error; in the core they would be the clock's.
LTRA sets no point where an edge arrives, so between its points it is further off: 1.5e-2 V at 20 ps. With `reltol` and `compactrel` 1e-5 at 5 ps it is 7e-5 to 7e-4.

**The cost.** `logic_10k`, lines of 60 ps and half a neper, each at a gate of its own behind 2 kilohms; instructions in time alone, the operating point taken off; no fallback in any:

| | unknowns | points | in time | a point | exact factors of its own |
|---|---|---|---|---|---|
| one ideal line / one by parts | 5,226 / 5,294 | 161 / 174 | 2.23 / 3.53 G | 15.8 / 20.7 M | 0 / 44 |
| a hundred ideal lines | 5,622 | 4,853 | 65.5 G | 13.5 M | 0 |
| a hundred by parts | 12,422 | 4,697 | 94.0 G | 20.0 M | 562 |

So the parts keep the held factor, for a current steered by volts is to it what a transistor's gm is, and cost **1.44 of ideal lines**: 65,000 instructions a line and point, and a held factor that has to be made exactly 562 times. The line drawn before the counts allowed 1.3 (log, 25 December). Their inner nodes do not leave the matrix: nothing here takes a linear node out.
Beside the matrix, as built: a hundred cost 16.7 M a point where ideal ones cost 15.6, 1.07 times, no exact factor of its own and no fallback (both by corners worth `vntol`, 772 and 893 points). That is 11,000 instructions a line and point; the estimate before the code said under 1,000.

Alone, thousands of instructions a line and point, one line at 1,070 and at 10,040 points and a hundred of one model at 1,070: LTRA 419, 3,854, 34; the parts 38, 33, 23; beside the matrix 17, 17, 8. LTRA sums over its whole past at every step, its coefficients once a model; `compactrel` works under `.options trytocompact` alone, and there one pulse took 956,871 points for 1,420.
The corpus has at most ten O or eight Y in a deck.

**Taken: beside the matrix.** It is T's table with more numbers a line and no second thing: the same two unknowns, the same past, the same corners. T's 40 lines to take out first are looked at together with it.
**In lines and numbers, before the code:** (1) at most 110 lines of code in the core, 30 in the reader for O and Y; (2) on the four lines above within 3e-4 V of the exact answer at steps of 20 ps, `.ac` within 1e-9 of the two-port, `.op` within 1e-9 of the resistance; (3) a hundred beside `logic_10k` at most 1.3 of ideal lines in instructions a point, no fallback;
(4) every O and Y deck of the corpus runs and lies at least as near the fine run as ngspice's own model; (5) no byte in a deck without one.

**P** (`cpl`): L and C are parted into modes at once (a symmetric eigenproblem, some 30 lines in the reader), n lines of the same form behind `source`s, n^2 of them an end. So the form beside the matrix serves P as it does O, and the modes stay the reader's. Resistance couples the modes again; in every P card of the corpus, 2 to 6 lines, by an `aT` of 3e-4 at most, which is dropped; refused above 1e-2. **Y** (`txl`) is O with `length` for `len`; `r=0` is a `T`.

**ngspice's cases.** `RLC`: this; all O cards of the corpus are it or `LC`, `aT` 0.008 to 1.5. `LC`: `T`. `RG`: three resistors by `cosh` and `sinh`. `RC`: another form, the two-port's own poles, 11 branches each for the ends' sum and difference, 1e-2 to 2e-4 off where a ladder of 80 sections is 2e-1 to 2e-3; no deck has it, so it is refused by name and pointed to `U`. `RL`: refused, as there.
`G` beside `L` and `C`, which ngspice refuses: the formula above holds, run in frequency and at rest from `G/C` of a hundredth to a hundred times `R/L - G/C`, within 1.2e-4 (`loss.py`); every rate is `G/C` more and what arrives `exp(-T G/C)` less. Refused by name like there until somebody asks: no deck has it, and it has not been run in time.
**Refused by name** besides: what refuses a `T`.
