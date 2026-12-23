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
