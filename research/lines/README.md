# Coupled coils and lines: how they would go into the core

24 December 2026. A plan, nothing built. The order the lead took: K, then T, then O on T's table; they come after the RF cards and Monte
Carlo. None of them changes `src/device/contract.zig`. Counts of lines are estimates. Of the 1,097 decks of our corpus the reader refuses 4 for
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

**The row,** c6's as it stands, as the instance fields of a hand-written model `line`, so the circuit gets no table of its own: four nodes (plus and minus of end 1, then of end 2), `ohms`, `seconds`, `volts_1 amperes_1 volts_2 amperes_2` (`ic=`, read under `uic` alone), `relative` and `absolute` (the corner).
Two currents a line are unknowns, into the plus of either end; the reader names them `t1#i1` and `t1#i2`. ngspice has four unknowns a line for the same.

| | |
|---|---|
| **In time** | `v1 - Z0 i1 = E1(t)`, where `E1` is `v2 + Z0 i2` one delay ago, and the same the other way round: within a step the ends do not touch. The matrix is constant; `E` goes into the right-hand side, as a source's volts do |
| **At rest** | a wire: `v1 - Z0 i1 = v2 + (1 - gmin) Z0 i2`, ngspice's. One field of the stage switches between the two; the four entries are in the pattern always |
| **What is kept** | a lane keeps its accepted times and two waves a line at each, 8 + 16 bytes a line and point; what is older than the longest delay and two points goes, half the table at a time |
| **Reading the past** | the parabola through three accepted points, as `traload.c` takes them, once a step |
| **The step** | (a) at most half the shortest delay, which ngspice does not ask; its own rule, that after a turned wave a step ends at most one delay after the last point (`tratrunc.c`), then never binds; (b) the point where it changed, one delay on, is a corner like a source's (`traacct.c`), put into the lane's list of breakpoints as it runs |
| **Small signal** | the four entries times `exp(-j w td)`, set at each frequency: `.ac`, `.noise`, `.sp`. `.op`, `.dc`, `.tf`, `.sens` see the wire |
| **Refused by name** | `.pz` (no polynomial), `.pss`, `.hb` and what rests on them, `.trannoise`, the window of steps, the card |
| **The held factor** | takes its currents out as a coil's: in time the ends do not touch, and what one end reads of the other at rest is a zero that is left out |

**The corner's default is not ngspice's,** nor is that of `abs` (below, "What stands"). It takes a corner where a slope changes by `rel` times the larger of the two plus `abs`, both 1 unless the card says so. From rest the change *is* the larger one, so an edge after a flat stretch, the commonest case, sets no corner and the step runs over it.
10 ohms into 50 ohms open at the end, an edge of 10 ps, `.tran 1n 30n`, against the staircase by hand:

| | points | furthest off |
|---|---|---|
| delay 5 ns, as the card leaves it | 93 | **0.77 V** of 1.67, over 10 mV at 19 points |
| delay 1 ns, as the card leaves it | 409 | 0.45 V, at 163 points |
| `rel=0.9`, delays of 5, 1, 0.7, 0.5 and 0.2 ns | 141 to 2,150 | 1.0e-7 V |
| on a sine of 1 GHz for 10 periods: 1, 0.9, 0.5, 0.1 | 550, 552, 760, 1,615 | 6e-5 V each |

So 0.9 here where the card says nothing, and what the card says where it does. A `rel=1` that is written is taken at its word.

**What stands (25 December 2026).** Matched, open and shorted: ngspice 47's 115, 238 and 238 points, each time to the last bit, the volts within 1.2e-15. A ring of two lines: with steps of 2 ps ngspice's values within 1e-15 V; at the default control its steps end on corners to the last bit and either program rounds that its way,
and there both are 4.91 mV from the fine run at most, for the edge of a small echo that rides on a larger one's changes the slope by less than nine tenths. `rel=0.5` makes that 0.2 mV for three times the points.

*One line beside ten thousand transistors* (`logic_10k`, 360 ps, 2 kilohms from a gate's output to the line, 2 kilohms and 2 fF at its end): as T was first built the whole circuit lost its held factor, 194 million instructions a point where a resistor in the line's place takes 30. What stood here before, 1.26 times, was measured on a coil. Now, in time alone (the whole run less one of 0.1 ps, which has the same operating point before it), instructions, no fallback in any:

| | points | in time | a point | from the exact factor's answers |
|---|---|---|---|---|
| a resistor in the line's place | 106 | 1.93 G | 18.9 M | |
| one line | 161 | 2.23 G | 15.8 M | 8.4e-10 V |
| a hundred resistors | 106 | 2.02 G | 19.4 M | |
| a hundred lines, each at a gate of its own | 4,853 | 65.5 G | 13.5 M | 4.1e-10 V |

So a line's cost beside a large circuit is its points, and most of them are not the waves': with the held and the exact factor the hundred lines take 4,853 and 5,103 points to the same answers. A slope that changes by `abs`, 1 V/s as in ngspice, sets a corner, and Newton's last digits move faster than that. The same circuit by the card's `abs`, against a fine run (`reltol=1e-5`, 1,027 points):

| `abs`, V/s | 1 | 1e3 | 1e6 | 1e8 | 1e9 |
|---|---|---|---|---|---|
| points | 4,853 | 2,025 | 747 | 161 | 106 |
| off, rms / worst, mV | 0.049 / 1.18 | 0.002 / 0.02 | 0.002 / 0.02 | 0.027 / 0.39 | 0.037 / 0.34 |

*Taken (T17):* a false corner costs a point and accuracy, for the step after it is short and of the first order. With steps of at most half a delay a corner left out moves the wave by a sixteenth of its change of slope times the delay at most, so 16 `vntol` over the delay is a threshold that knows the line: 893 points here, 0.002 and 0.03 mV.

*A jump* (a line that starts charged, a switch) is as long as the step it falls into, and the parabola over it swings for two steps more, by an eighth of the jump: in ngspice to the same digits.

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
Beside the matrix, as built: a hundred cost 16.7 M a point where ideal ones cost 15.6, 1.07 times, no exact factor of its own and no fallback (both with the corners of T17 as they are now, 772 and 893 points). That is 11,000 instructions a line and point; the estimate before the code said under 1,000.

Alone, thousands of instructions a line and point, one line at 1,070 and at 10,040 points and a hundred of one model at 1,070: LTRA 419, 3,854, 34; the parts 38, 33, 23; beside the matrix 17, 17, 8. LTRA sums over its whole past at every step, its coefficients once a model; `compactrel` works under `.options trytocompact` alone, and there one pulse took 956,871 points for 1,420.
The corpus has at most ten O or eight Y in a deck.

**Taken: beside the matrix.** It is T's table with more numbers a line and no second thing: the same two unknowns, the same past, the same corners. T's 40 lines to take out first are looked at together with it.
**In lines and numbers, before the code:** (1) at most 110 lines of code in the core, 30 in the reader for O and Y; (2) on the four lines above within 3e-4 V of the exact answer at steps of 20 ps, `.ac` within 1e-9 of the two-port, `.op` within 1e-9 of the resistance; (3) a hundred beside `logic_10k` at most 1.3 of ideal lines in instructions a point, no fallback;
(4) every O and Y deck of the corpus runs and lies at least as near the fine run as ngspice's own model; (5) no byte in a deck without one.

**P** (`cpl`): L and C are parted into modes at once (a symmetric eigenproblem, some 30 lines in the reader), n lines of the same form behind `source`s, n^2 of them an end. So the form beside the matrix serves P as it does O, and the modes stay the reader's. Resistance couples the modes again; in every P card of the corpus, 2 to 6 lines, by an `aT` of 3e-4 at most, which is dropped; refused above 1e-2. **Y** (`txl`) is O with `length` for `len`; `r=0` is a `T`.

**ngspice's cases.** `RLC`: this; all O cards of the corpus are it or `LC`, `aT` 0.008 to 1.5. `LC`: `T`. `RG`: three resistors by `cosh` and `sinh`. `RC`: another form, the two-port's own poles, 11 branches each for the ends' sum and difference, 1e-2 to 2e-4 off where a ladder of 80 sections is 2e-1 to 2e-3; no deck has it, so it is refused by name and pointed to `U`. `RL`: refused, as there.
`G` beside `L` and `C`, which ngspice refuses: the formula above holds, run in frequency and at rest from `G/C` of a hundredth to a hundred times `R/L - G/C`, within 1.2e-4 (`loss.py`); every rate is `G/C` more and what arrives `exp(-T G/C)` less. Refused by name like there until somebody asks: no deck has it, and it has not been run in time.
**Refused by name** besides: what refuses a `T`.
