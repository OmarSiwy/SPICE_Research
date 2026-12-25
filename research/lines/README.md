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
| **The step** | (a) where a slope of a wave has changed the next step ends at most one delay after the last point (`tratrunc.c`); (b) the point where it changed, one delay on, is a corner like a source's (`traacct.c`), put into the lane's list of breakpoints as it runs |
| **Small signal** | the four entries times `exp(-j w td)`, set at each frequency: `.ac`, `.noise`, `.sp`. `.op`, `.dc`, `.tf`, `.sens` see the wire |
| **Refused by name** | `.pz` (no polynomial), `.pss`, `.hb` and what rests on them, `.trannoise`, the window of steps, the card |
| **The held factor** | takes it as it is, against what this page said first: in time the ends do not touch, and what one end reads of the other at rest stands in the pattern as a zero |

**The corner's default is not ngspice's.** It takes a corner where a slope changes by `rel` times the larger of the two plus `abs`, both 1 unless the card says so. From rest the change *is* the larger one, so an edge after a flat stretch, the commonest case, sets no corner and the step runs over it.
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

*One line beside ten thousand transistors* (`logic_10k`, 360 ps, the line on one of its inputs with 50 ohms at the end): the held factor and replay stay; 118 steps for 105 and 325 iterations for 297, for its corners; 1.26 times the instructions on one core, a third of the difference one more factor with pivots at the start.
The ordinary factor takes 4 to 6 times as long as the held one on this deck (single runs beside others' work). The answers of the two are 1.5e-10 V apart.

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
`S/(S+x a)` over it, and with `x = sech^2 v` and equal steps `h` in `v` the weights are `2h/pi sech v` and `2h/pi tanh v exp(-aT x) sin(aT sech v tanh v)`: by formula, no fit. All are positive up to `aT = 2 pi`, three neper, so **a term is a resistor and a capacitor in series**, and an O line is such branches, a few controlled sources and one `T`.
The reader writes that; `src/` gets no line. `12 + 3 sqrt(aT)` terms a function and end; two weights are set, and a leak of 1e-9 `a` stands over each capacitor, so that at rest the ends are `R len` apart. The program is [loss.py](loss.py).

**Against the exact answer** (Laplace, inverted by a damped Fourier sum; 1 V, 50 ohms, delay 1 ns; ours, 12 terms and up; the furthest of either end, in volts; LTRA is ngspice 47's, as its card leaves it, and with `reltol`, `compactrel` 1e-5):

| `aT` (neper: half of it), end; edge 0.1 / 10 ns | parts, 20 ps | LTRA, 20 ps | LTRA fine, 5 ps | parts, own steps | LTRA, own steps |
|---|---|---|---|---|---|
| 1, matched | 4.5e-5 / 4.7e-6 | 7.6e-3 / 3.6e-4 | 1.6e-4 / 1.4e-4 | 4.3e-4 / 2.2e-4 | 9.7e-2 / 1.5e-3 |
| 1, open | 8.9e-5 / 7.0e-6 | 1.5e-2 / 3.2e-4 | 1.9e-4 / 7.3e-5 | 9.1e-3 / 5.9e-4 | 0.19 / 2.0e-3 |
| 6, matched | 2.5e-4 / 8.1e-6 | 6.7e-4 / 5.8e-4 | 2.7e-4 / 1.8e-4 | 3.2e-3 / 4.0e-4 | 4.2e-3 / 1.2e-3 |
| 6, open | 2.5e-4 / 8.4e-6 | 2.0e-3 / 1.9e-3 | 6.8e-4 / 5.2e-4 | 3.2e-3 / 1.3e-3 | 8.8e-3 / 3.0e-3 |

Own steps are those of `.tran 1n 20n`: 48 to 71 points for the parts, 156 to 297 for LTRA.

`.ac` within 5e-5 from 10 Hz to 100 GHz, `.op` within 1.5e-5 of the plain resistance.

**The cost**, in thousands of instructions a line and point (the machine was shared, so no clock):

| | LTRA | parts, in ngspice | parts, ours |
|---|---|---|---|
| one line, 1,070 / 10,040 points | 419 / 3,854 (5.4 s) | 98 / 86 | 135 / 133 |
| a hundred of one model, 1,070 points | **34** | 81 | **106** |

LTRA's dear part, its coefficients, is done once a model and grows with the past; it keeps the whole of it (`compactrel` works under `.options trytocompact` alone, and there one pulse took 956,871 points for 1,420). So a hundred equal lines are three times dearer as parts at a thousand points; by arithmetic the two are even at some four thousand.
A hundred lines beside ten thousand transistors that all switch: 5,202 nodes become 13,002, 50 million instructions a point for 36 with ideal lines. The corpus has at most ten O or eight Y in a deck.

*The other form,* if somebody brings hundreds: the same terms as numbers of `Lines`, each moved on by one product a step, outside the matrix. By estimate some hundreds of instructions where the parts take a hundred thousand, for 150 to 200 lines in `src/`, since the end's own conductance then changes with the step. Not now.

**ngspice's cases.** `RLC`: this; all O cards of the corpus are it or `LC`, `aT` 0.008 to 1.5. `LC`: `T` as it stands. `RG`: three resistors by `cosh` and `sinh`. `RC`: another form, the two-port's own poles, 11 branches each for the ends' sum and difference, 1e-2 to 2e-4 off where a ladder of 80 sections is 2e-1 to 2e-3; no deck has it, so it is refused by name and pointed to `U`.
`G` beside `L` or `C`: ngspice refuses it. Here the cut moves with `G/C`, as the formulas say: a third resistor a term, and it is served while `R/L > G/C` (by algebra, not run). `RL`: refused, as there.

**Y** (`txl`): the same equation, the same parts, `length` for `len`; `r=0` is a `T`. **P** (`cpl`): L and C are parted into modes at once (a symmetric eigenproblem, some 30 lines in the reader), n lines of O between two sets of controlled sources. Resistance couples the modes again; in every P card of the corpus, 2 to 6 lines, by an `aT` of 3e-4 at most, which is dropped; refused above 1e-2. One form serves all three.

**In lines and numbers, before the code:** (1) none in `src/`, at most 80 in the reader for O and Y, 80 more for P; (2) the four cases above within 3e-4 V at 20 ps, `.ac` within 1e-4, `.op` within 2e-5 of the resistance; (3) every O, Y and P deck of the corpus runs and is at least as near the fine run as ngspice's own model; (4) no byte in a deck without one; (5) hidden: no node of the parts in `print all`, `.sens` or a raw file, no noise of their resistors (ngspice's O has none).
**Refused by name:** `ic=` other than zero, and what refuses a `T`.
