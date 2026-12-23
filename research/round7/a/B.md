# Every part of the circuit on its own step: design and line (23 December 2026, before any run)

A (`a-timed`) takes ngspice's 1,013 steps on `digital_pll_use` and visits all 4,343 transistors and 4,091 unknowns in each, though 5% of the transistors switch. The bound of [clocks.txt](logs/clocks.txt) is 0.23 of the visits with the lengths known and 0.33 to 0.44 with a rule that looks for them by trying. This note settles who shares a step, how a length is found and what a tick solves.

## The equation: a balance that is never forgotten

ngspice's row says: charge current plus static current is zero now. Here a row is written as its integral since the start:

    Q_n(t) + J_n(t) = Q_n(0),   J_n = sum over the elements of n of the static charge that went through them

`J` is kept by element: a transistor or resistor carries the time `t_e` of its last visit and its currents then, and a visit at `t` adds `(t - t_e) (i(t_e) + i(t)) / 2` to the ledgers of **all** its nodes, those at rest too. One number is added on one side and taken off on the other, so no charge is lost at the border of a fast and a slow part, whatever their steps (r3-S1's ledger). The charge on a coupling capacitor is a function of its two voltages, so it needs no ledger at all: what the slow side takes at its next visit is the difference of two states, however often the fast side moved between. What Newton or the replay left undone in one step is in the next step's right side, not lost.

## 1. Who shares a step

- **The wire net**: nodes joined by resistors, as extracted wires are. Its nodes move together to within its drop, and its charge can only be judged as a whole.
- **A supply mesh** (a net that hangs on a source, or over 64 nodes) is no unit: each of its nodes has a step of its own.
- **Transistors tie nets together only while they do so.** No channel-connected block and no cut by coupling is drawn beforehand: a resting net joins a tick when the charge that its moving neighbours have pushed into it would move it by over the tolerance (below). A strong channel does so in the tick itself, a weak coupling after many or never.
- A transistor is visited when any of its nets is. Its step is the shortest among them.

## 2. Where the lengths come from

- **Its own curvature.** The third divided difference of a node's last four points gives the trapezoid's error, `h^3 / 2 [t, t1, t2, t3]v`. The next length is `h (tau / error)^(1/3)`, at most twice the last. A net takes the worst of its nodes. Nothing is evaluated for it.
- **Ends are aligned**: the step ends at the last multiple of the largest power of two of the finest tick that fits in the wanted length. So parts with like steps meet, a length grows only as far as the alignment allows and shrinks at once.
- **The imbalance wakes a net early.** At its last visit each element at a net leaves its rate there (static current, and charge by the slopes of its nodes). At every later visit of that element for the sake of another node, what it brought beyond that rate is added to the resting net's imbalance. Over the net's capacitance (and the conductance that holds it) that is the voltage by which the net is wrong. Over `tau` it joins this tick. This replaces the replay's margin that the coordinator named: the margin says how far a terminal may move, the imbalance how far it is about to move, and it costs one addition where the border element is read anyway.
- **A woken net starts at the tick before**, not at its last visit: there its imbalance was still under `tau`, so its curve was right. Its elements catch up to that tick with their held linear models.
- **A tick whose error is over twice `tau` anywhere is taken back** (nothing before it is), and those nets come at half the way.
- A corner of a source is a tick; the nodes that hang on that source end their step there and begin a new curve.

## 3. What a tick solves

Only the rows of the nets that are due or woken. A resting node is a known: its value is read off its curve. The matrix is `C + h_e/2 G`, each element with its own `h_e`.

The held factor of the whole does not fit: it is of one length. A sub-tree of it has the same fault, and pays for the supply mesh at every tick. So the tick makes a thinned L U in f32 (`SparseLU`, entries under 0.01 left out) of its own rows, in the order found once for the whole, and GCR on the exact rows repairs it, stopping where A stops. A thinned factor of the whole costs about 25 sweeps of itself (`whole_ratio`). A does 25.5 sweeps a step. A tenth of the rows then costs 2.5 whole sweeps for the factor and about 1 for its solves, against 25.5.

## Price, from A's measured parts (`digital_pll_use`, one core, 2,785 ms)

| part | A's ms | per | B pays |
|---|---:|---|---|
| evaluation | 727 | 2.70 M evaluations: 269 ns | its own evaluations |
| assembly | 503 | 12.4 M transistors x iterations: 41 ns | its transistors x iterations, x 1.3 |
| test | 103 | the same: 8.3 ns | the same, x 1.3 |
| bound, publishing | 202 | 4.4 M transistors x steps: 46 ns | its transistor visits, x 1.3 |
| solve | 1,250 | 25,868 sweeps with their products: 48 us, by entries read | entries read by sweeps and products, x 1.3; the factor's products at the price of an entry each |
| the ticks | | | 3 us each, and 10 ns for each visit of a net |

1.3 is for lists in place of rows in a line; counts times kernel prices have been too low by six before, so the program decides, not this table.

## Line

Fine reference made twice (the second at a tenth of the first's tolerance), so that its own error is known. `tau` between 0.1 and 1 mV is chosen by the error, one value for all circuits.

Dead if any of these fails:

1. on `digital_pll_use` and `caravel_clocking_use`, visits (transistors and nodes together, ticks taken back and catching up included) over a third of transistors plus unknowns times ngspice's steps;
2. there, total error over ngspice's own, worst node or rms, on all nodes, at the fine run's times (the campaign's rule for ideas with their own steps, +0.5% resolution);
3. a case of the groups gain or attack, or `islands`, over the same limit;
4. price over 0.5 of A's loop on one core on either layout.

`logic_10k` and `sram_10k` are reported. If it passes, a program is timed before anything is claimed.

## Line of the program (`ideas/r7a-own.cpp`), 23 December, before it was made fast

The count passed (below). The program does what the count did, by the same rules, on one core. It was first timed as written, before this line: 4.5 to 5.4 s on `digital_pll_use` where A takes 3.0 to 3.6 s in turn with it.

Dead for the CPU if, made fast, its loop is over 0.5 of A's (`a-timed`, same core, in turn, alone, median of five) on `digital_pll_use` or `caravel_clocking_use`. Between 0.5 and 0.8 it is a gain and not this one: it stays on the list with its number.

## Result, 23 December 2026: the count passes on the layouts, the program fails, the card is not its place

**The setting:** `tau` 0.5 mV, a curve may miss its next point by 1.5 `tau`, a net is woken at 0.5 `tau`, no step over 8 of ngspice's longest. It was chosen among some 60 settings on the circuits of the line itself, after the rules below had changed; the twelve `v_` circuits had no part in it. ([logs](logs/own_steps.txt), four sweeps on runners; our own scripts `own.sh`, `own_steps.py`, `references.py`.)

**The references.** The second (0.5 ps, tolerances a hundredth) lies 0.001 mV rms and 0.11 to 0.13 mV worst from the first on both layouts ([log](logs/references.txt)); ngspice lies 0.160 and 0.096 mV rms from it.

| | visits (limit 0.333) | evaluations a transistor and step (A: 0.61, 0.48) | error over ngspice's (limit 1) | price over A's loop (limit 0.5) |
|---|---:|---:|---:|---:|
| `digital_pll_use` | 0.330 | 0.377 | 0.55 | 0.35 |
| `caravel_clocking_use` | 0.260 | 0.293 | 0.55 | 0.31 |
| `logic_10k` | 0.300 | 0.294 | 0.16 | 0.47 |
| `sram_10k` | 0.628 | 0.674 | 0.13 | no parts of A |
| `islands` | 0.699 | 0.588 | 0.31 | |

Lines 1, 2 and 4: passed. **Line 3: at its edge, so not counted as passed.** Gain and attack were all inside in the sweep (worst `opamp_open`, 0.91), but the same runs read at every tick put `opamp_loop` at 1.05, and neighbouring settings put `opamp_open` anywhere from 0.6 to 3.5. ngspice's own error there is 0.03 mV rms, a fifteenth of `tau`: a fixed tolerance in volts meets that by luck. Of the other circuits, 11 of the 12 unseen pass (at most 0.80) and `v_ring_0v6` fails (9.5 times ngspice's 0.34 mV: 3.2 mV at one moment on one stack node, in a ring that dies out); `pulse_train` is at 1.17 (0.35 with steps down to 1/16).

**What the design got wrong, in the order found.** Each changed a rule after the line was written; the line was not touched.

1. A supply mesh cannot be cut into nodes with steps of their own: a part of it solved against resting neighbours sees them through half an ohm. It is one unit. But it need not visit its transistors: each leaves its charge, its rate and its own capacitance there, and the mesh sums them.
2. A net that is woken must first be solved alone up to the last tick, with every net that this disturbs behind a strong channel. Read off its curve instead, it owes a charge that has no place in a short step: 40 to 180 mV on quiet nodes.
3. The trapezoid swings for ever in stiff wires. Damped to first order, it made the edges late. 9/16, 3/8, 1/16 of the last three currents (MCNAB) damp it at second order.
4. **The trapezoid's own error was what stood between us and ngspice's error, not the unequal steps.** A parabola through a transistor's last three currents (Adams and Moulton's third order), used where the net's stiffness allows, costs nothing more. With every net at every tick the error of `digital_pll_use` fell from 0.119 to 0.014 mV rms.

**The program** ([own.cpp](../../testbed/ideas/r7a-own.cpp), the same visits, evaluations and error as the count's idea to within 1% on `digital_pll_use`, before its solves were stopped earlier). In turn with A on our Intel, five pairs, the machine not quite quiet ([log](logs/own_program.txt)): 3.16 s against 2.64 s, **1.2 times A where 0.5 was allowed: dead.** It began at 4.5 to 5.4 s. The price said 0.35, so it was 3.4 times too low. Evaluations cost what the table says (0.3 s). Everything else costs two to three times the table: a visit by a list reads about a kilobyte of one transistor that is no longer in the near cache, and one iterate reads it four times (move, test, matrix, wake). We see perhaps another quarter to save (the third iterate on the nets that still move, the test side by side); that ends near 0.8 of A, and is a guess. `caravel_clocking_use` was not timed: one failed line is enough.

## Verdicts

- **CPU: no.** Two thirds of the visits go, and what stays costs three times as much each. It would come back for a chip where far more rests than in these two (A's cost is by the whole circuit, this one's by what moves), or if a transistor's state shrank to a few cache lines. It would also need a tolerance that follows ngspice's error on amplifiers.
- **Card: no, and by more.** A card waits by rounds, not by visits. Tick by tick, `digital_pll_use` takes 4,210 rounds and 23,000 to 27,000 sweeps, against 1,000 waits for the whole of the old `digital_pll` in windows of 32 steps ([card, 1](../../campaign/card/REPORT.md)). The million evaluations saved are worth 0.6 ms there.
- **What to keep: point 4, on ngspice's own loop.** With one step for all ([log](logs/own_program.txt), `together=1`), third order at twice ngspice's longest step takes 547 steps for 1,013 on `digital_pll_use`, at 1.20 times ngspice's rms error and 1.60 times its worst; the trapezoid at those steps is at 3.8 and 3.1. On `logic_10k` it stays at 0.53 of the limit, but corners hold the steps there (216 for 246). So perhaps 1.6 times fewer steps at ngspice's error (read between these runs, not run) is in sight for layouts, on the CPU (price about 0.5 to 0.6 of A) and on the card alike, with no list and no ledger of steps. It has no line, no run on gain and attack in that form, and no step control of its own yet.
