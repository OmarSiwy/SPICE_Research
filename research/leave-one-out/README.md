# Leaving one piece out of the final engine

**The question.** Our paper claims that on the stated circuits, at equal error and on this machine, no piece of the design can be taken out and leave it faster. The evidence so far is a run of an older testbed program on two rented Xeons, one core, seven circuits (`research/campaign/combined/logs/leave_out_4be10ee.txt`), where 11 of 98 ratios were over 1% faster without a piece. This is the same question put to the engine of the final measurement (7040abab), on the Ryzen 9 3950X, on one core and on four.

**The answer: no, not at every place.** On these twelve circuits no piece of the fourteen makes the design faster on the whole when it is taken out, and nine cost wherever they show a difference. But on some circuits the design is faster without one of four, at an equal or better error: the replay's `budget`, the first `guess` on a line, `held` on one memory on four cores, and `start` in front of one `.ac`. One, `publish`, costs nothing anywhere to lose. So the sentence "no piece can be taken out and leave it faster" is true of the mean over these circuits and false circuit by circuit; the numbers are under "What came out".

**It speaks of 7040abab, the engine of the final measurement, and not of today's `main`.** Since then `main` folds a circuit by its symmetry (rep-fold), which `logic_10k_awake` and `sram_10k` have, and begins a layout without its wires (rep-start). Seven of the fourteen gains below lie on those two circuits. Whoever takes a piece out measures it on the `main` of that day first. For `budget` and `guess` that was done on 29 December: [both stay](today/README.md).

The list, the circuits and the rule below were committed before any timing, on 28 December 2026 (e3a2a2c4), and stand as they were. Two things were corrected in the words since: ngspice, too, begins a step on the line through its last two points, so `guess` out is not its way; and which neighbours a piece takes with it. Two checks were added after the run, both of which can only take a gain away ("What the night taught").

## The pieces

Fourteen, in the order in which a time step meets them. *Plain* is what a competent writer would have there without the idea.

| Name | The piece | What stands in its place | How |
|---|---|---|---|
| `start` | An operating point is solved stage by stage in the order of the signal | Newton from zero volts with the ladder of gmin and source stepping, as in ngspice | pin `initialiser=continuation` |
| `reductions` | Unknowns that need no equation leave the matrix: nodes that ideal sources fix, nodes tied by a source, nodes inside a transistor | the whole matrix of modified nodal analysis | pin `unknowns=whole` |
| `order` | The order of elimination follows the matrix: nested dissection for a thick one, independent sets in vector lanes for a thin one | minimum degree for all | pin `ordering=minimum_degree` |
| `guess` | A step's first iterate lies on the line through the last two points | the last point itself | switch |
| `replay` | A transistor at rest keeps its linear model and carries its currents and charges along it | every transistor is evaluated in every iteration; the point after the last update is published all the same | pin `bypass=none` |
| `budget` | What replay may leave out is bounded by a budget per node, from the curvature each transistor has shown | ngspice's own test: replay while no voltage has moved by more than `reltol` of itself and `vntol`; still along the linear model | switch |
| `kernels`, **and `replay` with it** | One straight body, without a branch, compiled for each shape of card | the model as the Verilog-A compiler writes it for every card. Only a kernel can replay, so its row is read beside `replay`'s | switch |
| `lanes` | Bodies run four or eight elements to a vector | the same bodies one element at a time. A compiled body is the same text and gives the same bits, but every operation in it is on one number: four calls for what was one, and no pack to fill. The factor's tiles, the rows of a thin factor and the slices of the held solve have one row or column | a program of its own, and pin `lane_width=w1` |
| `groups` | The matrix is assembled eight entries of one shape at a time, and each transistor's block is formed once a step | each entry sums its own list, one after the other | switch |
| `held` | A Krylov solve behind a factor that holds no device's state | an exact factor in every iteration | pin `linear=sparse_lu` |
| `thinned` | Entries of the held factor under a thousandth are dropped | the full factor of the same matrix | switch |
| `choice` | Held or exact, by counts and prices, before the run and for each length of step | held wherever the matrix has such a factor | switch |
| `crew` | The factor and the solve are cut among the workers | both on one worker; evaluation and assembly stay shared. On one core it says nothing | switch |
| `publish` | The point after Newton's last update is published | the point before it, as in ngspice, with replay as it is | switch |

**Three that take a neighbour with them**, seen in the untimed pass and said here so that no row is read for more than it is. `kernels`: only a compiled body replays. `reductions` on `drawn_10k_2ns`: its transistors have inner nodes, and those replay only once these have left the matrix. `groups` there: replay reads the blocks of such transistors, so they stay and only the eights go. The pins `held` and `choice` are given to transients alone: elsewhere they would also take out the trial that says whether to tear a supply mesh from the matrix. That trial is no piece of this list, for the tearing is chosen on none of these circuits; but `grid_ac_1k` pays for it, so it is timed there by itself and told below the table (`torn`).

**Not on the list, and why.** *The window of time steps, the torn mesh and the graphics card*: off by default, or on none of these circuits. *The forecast that picks the number of cores*: both counts are given here, so it has nothing to pick; and it says itself that it only advises. *Workers that stay on one cache*: the four-core runs are held to the four cores of one cache on both sides, as the headline numbers are, so nothing is left to place; its own measurement is DECISIONS KR8 (0.87 over 15 circuits). *Huge pages* (KM5, 0.96), *dealing the awake transistors anew in packs* (RB8) and the other rows of `docs/OPTIMIZATIONS.md`: how a piece is built, not a piece. *ngspice's equations, trapezoid and step rule*: no idea of ours, and another rule is another answer.

## The circuits

Twelve, none held out.

- **The headlines of `research/final/README.md` that run in seconds:** `logic_10k`, `drawn_10k_2ns`, `logic_10k_awake`, `asap7_1000`, `pll_settled`, `grid_1m`.
- **Five other kinds.** Of each kind, the circuit of the coverage table that is not held out, that the final measurement found right, and that takes ours the most seconds under one second on one core. An analogue one (a transient, `start=high_gain`, no chain): `filter_bank_1k.tran`. A ring or resonator (`drive=autonomous`, no loop, for the loop is a headline): `ring_10k.tran`. A bipolar one: `ecl_chain_1k.tran`. An `.ac`: `grid_ac_1k.ac`. A memory: `sram_10k.tran`.
- **The circuit that spoke most against the claim:** on `tran_chain_10k` the old run had its lowest ratio, 0.95 with a simpler rule of replay. So `tran_chain_10k.tran`.

## The rule of judgement

- **A time** is the whole process, `circuit-spice deck.cir out=o.raw format=raw threads=1` on core 0 or `threads=4` on cores 0 to 3, as in the final measurement: reading and writing are in it.
- **A turn** of a circuit runs the full design before and behind every two variants, each run by a fresh copy of the program. A variant's ratio is its seconds over the mean of the two full runs around it; *the copy* is the second of these over the first. The order is turned round each turn. Beside each run stands what others did on its cores; over a tenth of a core (0.3 for a run of over 30 s) the run is thrown away with the ratios that rest on it, and asked again.
- **The number** is the median over the turns, of the variant and of the copy. **A difference** is a ratio further from 1 than 0.01 and what the copy shows together, with the quarter of the turns nearest to 1 on the same side. With fewer than five turns that count, all of them have to be on that side. What is no difference is written as none.
- **The error** is held against the careful run by `final.py`'s own judge: root mean square over each node's swing, the worst node's; in volts at rest; relative in an `.ac`. *Worse* is over 1.05 times the full design's, *better* under 0.95, *equal* between them, or where both are under 1e-6.
- **A gain** is a difference under 1 at an equal or better error. A faster run with a worse error has not won: it is written as a trade, with both numbers.
- **A piece that a circuit does not meet** is a dot in the table and is not timed: without it the answer has the same bytes and the program takes the same instructions within 0.05%, on one core. For `crew` the four-core run is timed wherever something is factored.
- **Pairs.** Of the pieces whose removal costs under 2% (the geometric mean over the circuits that meet it, on one core or on four) or gains on any circuit, the four cheapest to lose are taken out two at a time: six pairs, judged like the others.
- **The program with the switches** has to give the bytes of `work/bin/final` with nothing out and lie within 0.5% of its time, on `logic_10k` and `sram_10k.tran`, one core and four. If it does not, every switch becomes a program of its own.

What each verdict means: a piece **carries** where its removal costs on some circuit and gains on none; it carries **nothing here** where no circuit shows a difference; it **costs** where a circuit gains without it, and the paper names that circuit.

## What came out

A cell is the time without the piece over the time of the full design. `1.23`: it costs that to lose the piece. **0.95**: a gain without it. (1.00): no difference. `0.98 ?`: faster by the rule, but not beyond the control or not in the recount. A dot: the circuit does not meet the piece. The mean is geometric, over the circuits that meet it.

<!-- table.py: from here -->

**228 ratios of one piece out: 172 cost, 42 show no difference, 14 gain,** none of them with a worse error.

*How quiet it was.* 14696 runs, none failed, and each variant gave the same bytes every time; 1387 were thrown out for others' work beside them. The controls, run first, had another build beside them: on four cores 288 of 310 runs were thrown out. Of the 9198 runs with one piece out 691 were, of the 5096 with two 406; 275 of these are of `grid_ac_1k`, which takes 20 ms, two ticks of the clock that others' work is read from. Every ratio rests on 5 to 25 turns. The second full run lay 0.11% from the first in the median, 7.8% at the most.

| Without | One core: mean, least to most | Four cores | Costs, no difference, gains | The same bytes; else moved at most, of a swing | Error worse, better | Verdict |
|---|---|---|---|---|---|---|
| `start` | 1.290, 0.982 `grid_ac_1k` to 3.246 `logic_10k` | 1.265, 0.978 `grid_ac_1k` to 3.111 `logic_10k` | 8, 8, 2 | 2 of 9; 1.8e-06 `filter_bank_1k` | 0, 0 | costs somewhere |
| `reductions` | 1.174, 1.006 `grid_1m` to 3.166 `drawn_10k_2ns` | 1.288, 1.005 `grid_1m` to 4.554 `drawn_10k_2ns` | 18, 4, 0 | 1 of 11; 1.2e-04 `drawn_10k_2ns` | 0, 0 | carries |
| `order` | 1.063, 1.015 `logic_10k_awake` to 1.162 `tran_chain_10k` | 1.179, 1.036 `asap7_1000` to 1.525 `tran_chain_10k` | 11, 1, 0 | 0 of 6; 2.7e-11 `ecl_chain_1k` | 0, 0 | carries |
| `guess` | 1.006, 0.857 `logic_10k_awake` to 1.112 `asap7_1000` | 1.020, 0.888 `logic_10k_awake` to 1.106 `drawn_10k_2ns` | 12, 2, 6 | 0 of 10; 2.9e-02 `ecl_chain_1k` | 0, 0 | costs somewhere |
| `replay` | 1.754, 1.006 `ecl_chain_1k` to 5.338 `tran_chain_10k` | 1.681, 0.998 `ecl_chain_1k` to 4.122 `tran_chain_10k` | 16, 2, 0 | 1 of 9; 2.1e-04 `filter_bank_1k` | 0, 1 | carries |
| `budget` | 1.013, 0.797 `filter_bank_1k` to 1.180 `sram_10k` | 1.003, 0.864 `filter_bank_1k` to 1.106 `sram_10k` | 8, 3, 5 | 0 of 8; 2.1e-04 `filter_bank_1k` | 0, 1 | costs somewhere |
| `kernels` | 6.702, 1.150 `grid_ac_1k` to 27.255 `tran_chain_10k` | 5.091, 1.050 `grid_ac_1k` to 16.392 `tran_chain_10k` | 22, 0, 0 | 1 of 11; 2.2e-03 `ring_10k` | 0, 2 | carries |
| `lanes` | 2.017, 1.264 `grid_1m` to 3.205 `asap7_1000` | 1.784, 1.387 `grid_1m` to 2.863 `asap7_1000` | 24, 0, 0 | 8 of 12; 2.7e-09 `drawn_10k_2ns` | 0, 0 | carries |
| `groups` | 1.149, 1.053 `asap7_1000` to 1.337 `tran_chain_10k` | 1.094, 1.012 `logic_10k_awake` to 1.177 `tran_chain_10k` | 19, 1, 0 | 7 of 10; 1.7e-09 `pll_settled` | 0, 0 | carries |
| `held` | 2.358, 1.002 `sram_10k` to 5.252 `logic_10k` | 2.201, 0.971 `sram_10k` to 4.431 `logic_10k` | 6, 1, 1 | 0 of 4; 4.0e-07 `drawn_10k_2ns` | 0, 0 | costs somewhere |
| `thinned` | 1.433, 1.009 `sram_10k` to 2.039 `drawn_10k_2ns` | 1.862, 1.019 `sram_10k` to 3.531 `drawn_10k_2ns` | 7, 1, 0 | 0 of 4; 4.2e-07 `drawn_10k_2ns` | 0, 0 | carries |
| `choice` | 1.220, 1.058 `asap7_1000` to 1.841 `tran_chain_10k` | 1.388, 1.095 `asap7_1000` to 2.768 `tran_chain_10k` | 12, 0, 0 | 0 of 6; 3.6e-06 `asap7_1000` | 0, 0 | carries |
| `crew` | - | 1.136, 0.999 `asap7_1000` to 1.377 `pll_settled` | 9, 3, 0 | 12 of 12 | 0, 0 | carries |
| `publish` | 1.001, 0.996 `drawn_10k_2ns` to 1.016 `pll_settled` | 0.999, 0.991 `drawn_10k_2ns` to 1.002 `tran_chain_10k` | 0, 16, 0 | 0 of 8; 2.2e-03 `ring_10k` | 0, 1 | nothing here |

| Without, 1 core | `logic_10k` | `drawn_10k_2ns` | `logic_10k_awake` | `asap7_1000` | `pll_settled` | `grid_1m` | `filter_bank_1k` | `ring_10k` | `ecl_chain_1k` | `grid_ac_1k` | `sram_10k` | `tran_chain_10k` | Mean |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `start` | 3.25 | 1.41 | (1.005) | (0.998) | . | . | (0.999) | 1.11 | . | **0.982** | (0.998) | 2.00 | 1.29 |
| `reductions` | 1.057 | 3.17 | 1.050 | 1.030 | 1.014 | (1.006) | 1.014 | 1.097 | 1.12 | . | (1.009) | 1.26 | 1.17 |
| `order` | . | . | 1.015 | (1.028) | . | . | 1.042 | 1.061 | 1.078 | . | . | 1.16 | 1.06 |
| `guess` | (1.000) | 1.098 | **0.86** | 1.11 | (1.003) | . | 1.055 | **0.949** | 1.042 | . | **0.89** | 1.084 | 1.01 |
| `replay` | 2.46 | 1.36 | 1.100 | . | 1.52 | . | 1.60 | 1.93 | (1.006) | . | 1.69 | 5.34 | 1.75 |
| `budget` | 1.11 | **0.985** | **0.89** | . | 1.13 | . | **0.80** | 1.083 | . | . | 1.18 | 0.982 ? | 1.01 |
| `kernels` (and `replay` with it) | 10.85 | 5.83 | 5.69 | 9.70 | 5.18 | . | 7.57 | 9.87 | 3.58 | 1.15 | 8.06 | 27.26 | 6.70 |
| `lanes` | 1.98 | 1.63 | 2.57 | 3.21 | 2.02 | 1.26 | 2.26 | 2.18 | 1.62 | 2.27 | 2.31 | 1.60 | 2.02 |
| `groups` | 1.26 | 1.059 | 1.069 | 1.053 | 1.24 | . | 1.13 | 1.10 | 1.15 | . | 1.12 | 1.34 | 1.15 |
| `held` | 5.25 | 2.29 | . | . | 2.57 | . | . | . | . | . | (1.002) | . | 2.36 |
| `thinned` | 1.73 | 2.04 | . | . | 1.19 | . | . | . | . | . | (1.009) | . | 1.43 |
| `choice` | . | . | 1.074 | 1.058 | . | . | 1.060 | 1.12 | 1.33 | . | . | 1.84 | 1.22 |
| `crew` | . | . | . | . | . | . | . | . | . | . | . | . |  |
| `publish` | (0.999) | (0.996) | (1.002) | . | (1.016) | . | (1.001) | (0.997) | . | . | (0.999) | (1.000) | 1.00 |

| Without, 4 cores | `logic_10k` | `drawn_10k_2ns` | `logic_10k_awake` | `asap7_1000` | `pll_settled` | `grid_1m` | `filter_bank_1k` | `ring_10k` | `ecl_chain_1k` | `grid_ac_1k` | `sram_10k` | `tran_chain_10k` | Mean |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `start` | 3.11 | 1.39 | (1.001) | (0.996) | . | . | (1.000) | 1.13 | . | **0.978** | (0.997) | 1.75 | 1.27 |
| `reductions` | 1.066 | 4.55 | 1.12 | 1.036 | 1.036 | (1.005) | (1.008) | 1.23 | 1.43 | . | 1.038 | 1.50 | 1.29 |
| `order` | . | . | 1.090 | 1.036 | . | . | 1.079 | 1.25 | 1.16 | . | . | 1.52 | 1.18 |
| `guess` | 1.019 | 1.11 | **0.89** | 1.080 | 1.033 | . | 1.086 | **0.974** | 1.026 | . | **0.950** | 1.059 | 1.02 |
| `replay` | 2.01 | 1.37 | 1.30 | . | 1.41 | . | 1.51 | 2.00 | (0.998) | . | 1.70 | 4.12 | 1.68 |
| `budget` | 1.033 | (0.991) | **0.920** | . | 1.069 | . | **0.86** | 1.074 | . | . | 1.11 | (0.991) | 1.00 |
| `kernels` (and `replay` with it) | 6.50 | 6.41 | 4.94 | 8.27 | 3.52 | . | 4.47 | 7.63 | 2.77 | 1.050 | 6.12 | 16.39 | 5.09 |
| `lanes` | 1.62 | 1.49 | 2.39 | 2.86 | 1.82 | 1.39 | 1.97 | 1.98 | 1.49 | 1.47 | 1.98 | 1.47 | 1.78 |
| `groups` | 1.12 | 1.043 | (1.012) | 1.036 | 1.14 | . | 1.15 | 1.066 | 1.14 | . | 1.077 | 1.18 | 1.09 |
| `held` | 4.43 | 2.15 | . | . | 2.54 | . | . | . | . | . | **0.971** | . | 2.20 |
| `thinned` | 2.57 | 3.53 | . | . | 1.30 | . | . | . | . | . | 1.019 | . | 1.86 |
| `choice` | . | . | 1.11 | 1.095 | . | . | 1.11 | 1.17 | 1.64 | . | . | 2.77 | 1.39 |
| `crew` | 1.26 | 1.20 | 1.040 | (0.999) | 1.38 | 1.28 | (1.000) | 1.081 | 1.076 | (1.007) | 1.20 | 1.18 | 1.14 |
| `publish` | (1.000) | (0.991) | (1.001) | . | (1.000) | . | (1.000) | (1.002) | . | . | (0.998) | (1.002) | 1.00 |

**Costs no circuit anything to lose:** `publish`.

The gains, one piece out:

| Without | Circuit | Cores | Of the time | In the recount | The control's spread | Error, and the full design's |
|---|---|---|---|---|---|---|
| `budget` | `filter_bank_1k` | 1 | 0.797 | 0.798 | 0.004 | 2.28e-05, 7.04e-05 |
| `guess` | `logic_10k_awake` | 1 | 0.857 | 0.857 | 0.033 | 6.96e-03, 6.96e-03 |
| `budget` | `filter_bank_1k` | 4 | 0.864 | 0.864 | 0.002 | 2.28e-05, 7.04e-05 |
| `guess` | `logic_10k_awake` | 4 | 0.888 | 0.888 | 0.003 | 6.96e-03, 6.96e-03 |
| `guess` | `sram_10k` | 1 | 0.894 | 0.894 | 0.077 | 5.68e-03, 5.68e-03 |
| `budget` | `logic_10k_awake` | 1 | 0.894 | 0.901 | 0.033 | 6.96e-03, 6.96e-03 |
| `budget` | `logic_10k_awake` | 4 | 0.920 | 0.920 | 0.003 | 6.96e-03, 6.96e-03 |
| `guess` | `ring_10k` | 1 | 0.949 | 0.949 | 0.003 | 2.74e-03, 2.74e-03 |
| `guess` | `sram_10k` | 4 | 0.950 | 0.950 | 0.003 | 5.68e-03, 5.68e-03 |
| `held` | `sram_10k` | 4 | 0.971 | 0.971 | 0.003 | 5.68e-03, 5.68e-03 |
| `guess` | `ring_10k` | 4 | 0.974 | 0.974 | 0.004 | 2.74e-03, 2.74e-03 |
| `start` | `grid_ac_1k` | 4 | 0.978 | 0.978 | 0.002 | 1.08e-13, 1.08e-13 |
| `start` | `grid_ac_1k` | 1 | 0.982 | 0.982 | 0.002 | 1.08e-13, 1.08e-13 |
| `budget` | `drawn_10k_2ns` | 1 | 0.985 | 0.985 | 0.009 | 1.66e-02, 1.66e-02 |

The errors that differ:

| Without | Circuit | Its error is | rms | The full design's |
|---|---|---|---|---|
| `replay` | `filter_bank_1k` | better | 2.22e-05 | 7.04e-05 |
| `budget` | `filter_bank_1k` | better | 2.28e-05 | 7.04e-05 |
| `kernels` | `filter_bank_1k` | better | 2.23e-05 | 7.04e-05 |
| `kernels` | `ring_10k` | better | 2.59e-03 | 2.74e-03 |
| `publish` | `ring_10k` | better | 2.59e-03 | 2.74e-03 |

Two pieces out together:

| Without | One core: mean, least to most | Four cores | Costs, no difference, gains | The same bytes; else moved at most, of a swing | Error worse, better | Verdict |
|---|---|---|---|---|---|---|
| `budget+guess` | 0.994, 0.765 `logic_10k_awake` to 1.097 `pll_settled` | 1.009, 0.816 `logic_10k_awake` to 1.081 `asap7_1000` | 14, 2, 4 | 0 of 10 | 0, 1 | costs somewhere |
| `budget+start` | 1.259, 0.798 `filter_bank_1k` to 3.280 `logic_10k` | 1.236, 0.865 `filter_bank_1k` to 3.141 `logic_10k` | 12, 2, 6 | 2 of 10 | 0, 1 | costs somewhere |
| `guess+start` | 1.229, 0.860 `logic_10k_awake` to 3.203 `logic_10k` | 1.228, 0.890 `logic_10k_awake` to 3.128 `logic_10k` | 15, 1, 6 | 1 of 11 | 0, 0 | costs somewhere |
| `publish+budget` | 1.007, 0.799 `filter_bank_1k` to 1.135 `sram_10k` | 1.002, 0.865 `filter_bank_1k` to 1.104 `sram_10k` | 8, 2, 6 | 0 of 8 | 0, 2 | costs somewhere |
| `publish+guess` | 1.002, 0.846 `logic_10k_awake` to 1.094 `asap7_1000` | 1.019, 0.881 `logic_10k_awake` to 1.109 `drawn_10k_2ns` | 12, 2, 6 | 0 of 10 | 0, 0 | costs somewhere |
| `publish+start` | 1.258, 0.983 `grid_ac_1k` to 3.258 `logic_10k` | 1.236, 0.980 `grid_ac_1k` to 3.103 `logic_10k` | 8, 10, 2 | 2 of 10 | 0, 1 | costs somewhere |

| Without, 1 core | `logic_10k` | `drawn_10k_2ns` | `logic_10k_awake` | `asap7_1000` | `pll_settled` | `grid_1m` | `filter_bank_1k` | `ring_10k` | `ecl_chain_1k` | `grid_ac_1k` | `sram_10k` | `tran_chain_10k` | Mean |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `budget+guess` | 1.034 | 1.067 | **0.77** | 1.092 | 1.097 | . | **0.87** | 1.013 | 1.038 | . | 0.953 ? | 1.069 | 0.99 |
| `budget+start` | 3.28 | 1.40 | **0.905** | (0.996) | 1.13 | . | **0.80** | 1.21 | . | **0.985** | 1.13 | 1.98 | 1.26 |
| `guess+start` | 3.20 | 1.52 | **0.86** | 1.092 | (1.003) | . | 1.056 | 1.055 | 1.038 | **0.983** | **0.89** | 2.08 | 1.23 |
| `publish+budget` | 1.070 | **0.983** | **0.900** | . | 1.13 | . | **0.80** | 1.11 | . | . | 1.13 | **0.987** | 1.01 |
| `publish+guess` | (1.000) | 1.092 | **0.85** | 1.094 | (1.002) | . | 1.057 | **0.948** | 1.039 | . | **0.89** | 1.087 | 1.00 |
| `publish+start` | 3.26 | 1.41 | (1.005) | (0.996) | (0.999) | . | (1.000) | 1.11 | . | **0.983** | (0.996) | 1.99 | 1.26 |

| Without, 4 cores | `logic_10k` | `drawn_10k_2ns` | `logic_10k_awake` | `asap7_1000` | `pll_settled` | `grid_1m` | `filter_bank_1k` | `ring_10k` | `ecl_chain_1k` | `grid_ac_1k` | `sram_10k` | `tran_chain_10k` | Mean |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `budget+guess` | 1.037 | 1.074 | **0.82** | 1.081 | 1.081 | . | **0.957** | 1.012 | 1.027 | . | (0.993) | 1.046 | 1.01 |
| `budget+start` | 3.14 | 1.39 | **0.923** | (0.995) | 1.069 | . | **0.86** | 1.19 | . | **0.982** | 1.10 | 1.74 | 1.24 |
| `guess+start` | 3.13 | 1.51 | **0.89** | 1.077 | 1.031 | . | 1.082 | 1.094 | 1.026 | **0.986** | **0.951** | 1.80 | 1.23 |
| `publish+budget` | 1.032 | (0.990) | **0.919** | . | 1.068 | . | **0.86** | 1.073 | . | . | 1.10 | (0.994) | 1.00 |
| `publish+guess` | 1.020 | 1.11 | **0.88** | 1.081 | 1.031 | . | 1.082 | **0.971** | 1.026 | . | **0.950** | 1.059 | 1.02 |
| `publish+start` | 3.10 | 1.41 | (1.001) | (0.995) | (1.000) | . | (0.998) | 1.12 | . | **0.980** | (0.997) | 1.75 | 1.24 |

| Without | Circuit | Its error is | rms | The full design's |
|---|---|---|---|---|
| `budget+guess` | `filter_bank_1k` | better | 2.27e-05 | 7.04e-05 |
| `budget+start` | `filter_bank_1k` | better | 2.28e-05 | 7.04e-05 |
| `publish+budget` | `filter_bank_1k` | better | 2.28e-05 | 7.04e-05 |
| `publish+budget` | `ring_10k` | better | 2.59e-03 | 2.74e-03 |
| `publish+start` | `ring_10k` | better | 2.59e-03 | 2.74e-03 |

The final measurement's program beside the one with the switches and nothing out (`final`), and the trial of the torn mesh:

| Without, 1 core | `logic_10k` | `drawn_10k_2ns` | `logic_10k_awake` | `asap7_1000` | `pll_settled` | `grid_1m` | `filter_bank_1k` | `ring_10k` | `ecl_chain_1k` | `grid_ac_1k` | `sram_10k` | `tran_chain_10k` | Mean |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `final` | (0.997) | . | . | . | . | . | . | . | . | . | (0.994) | . | 1.00 |
| `torn` | . | . | . | . | . | . | . | . | . | **0.938** | . | . | 0.94 |

| Without, 4 cores | `logic_10k` | `drawn_10k_2ns` | `logic_10k_awake` | `asap7_1000` | `pll_settled` | `grid_1m` | `filter_bank_1k` | `ring_10k` | `ecl_chain_1k` | `grid_ac_1k` | `sram_10k` | `tran_chain_10k` | Mean |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `final` | no turn counts | . | . | . | . | . | . | . | . | . | (1.001) | . | 1.00 |
| `torn` | . | . | . | . | . | . | . | . | . | **0.938** | . | . | 0.94 |

What the recount moves:

| Without | Circuit, one core | In the table | In the recount |
|---|---|---|---|
| `replay` | `logic_10k` | 2.457 | 2.391 |
| `budget` | `logic_10k` | 1.111 | 1.069 |
| `kernels` | `logic_10k` | 10.847 | 10.457 |
| `lanes` | `logic_10k` | 1.985 | 1.922 |
| `groups` | `logic_10k` | 1.260 | 1.247 |
| `thinned` | `logic_10k` | 1.728 | 1.824 |
| `kernels` | `logic_10k_awake` | 5.692 | 5.527 |
| `lanes` | `logic_10k_awake` | 2.571 | 2.619 |
| `groups` | `logic_10k_awake` | 1.069 | 1.036 |
| `choice` | `logic_10k_awake` | 1.074 | 1.059 |
| `order` | `asap7_1000` | 1.028 | 1.008 |
| `guess` | `asap7_1000` | 1.112 | 1.086 |
| `kernels` | `asap7_1000` | 9.704 | 9.376 |
| `lanes` | `asap7_1000` | 3.205 | 3.147 |
| `groups` | `asap7_1000` | 1.053 | 1.029 |
| `choice` | `asap7_1000` | 1.058 | 1.034 |
| `replay` | `pll_settled` | 1.521 | 1.506 |
| `budget` | `pll_settled` | 1.131 | 1.113 |
| `kernels` | `pll_settled` | 5.184 | 5.026 |
| `lanes` | `pll_settled` | 2.021 | 2.076 |
| `groups` | `pll_settled` | 1.240 | no run left |
| `held` | `pll_settled` | 2.569 | 2.491 |
| `thinned` | `pll_settled` | 1.185 | 1.163 |
| `publish` | `pll_settled` | 1.016 | 0.999 |
| `budget` | `ring_10k` | 1.083 | 1.106 |
| `lanes` | `ring_10k` | 2.176 | 2.352 |
| `replay` | `ecl_chain_1k` | 1.006 | 0.985 |
| `kernels` | `ecl_chain_1k` | 3.585 | 3.495 |
| `lanes` | `ecl_chain_1k` | 1.618 | 1.656 |
| `replay` | `sram_10k` | 1.694 | 1.658 |
| `budget` | `sram_10k` | 1.180 | 1.132 |
| `kernels` | `sram_10k` | 8.062 | 7.768 |
| `lanes` | `sram_10k` | 2.309 | 2.200 |
| `budget` | `tran_chain_10k` | 0.982 | no run left |
| `lanes` | `tran_chain_10k` | 1.596 | 1.718 |
| `budget+guess` | `logic_10k` | 1.034 | no run left |

The code of the pieces that somebody may want to take out:

| Piece | Lines of code that only it needs | Where |
|---|---|---|
| `publish` | 26 | `solver/integrate/published.zig` 21, `analysis/tran.zig`: update 5 |
| `budget` | 164 | `solver/nonlinear/budget.zig` 101, `device/assembly/made.zig`: learned 24, `device/assembly/turned.zig` 39 |
| `guess` | 23 | `solver/integrate/past.zig`: predict 6, `solver/integrate/past.zig`: predictEntries 17 |
| `torn` | 731 | `solver/linear/torn_krylov/root.zig` 374, `solver/linear/torn_krylov/mesh.zig` 143, `solver/linear/torn_krylov/tear.zig` 182, `run/admission.zig`: trial 32 |

<!-- table.py: to here -->

## What it says

**May go, as far as speed is asked: `publish`.** No circuit shows a difference on one core or on four. It is 26 lines, for the larger part stays: replay reads the charges of its sleeping transistors through the same carry, and the window of steps and the periodic analyses publish that point. It was never there for speed. It was taken because replay's budget was judged with it (ce-publish, ce-budget), against the same time grid solved to the end, a sharper judge than the careful run here, under which the error of the steps drowns it. On `ring_10k` the error is 5% smaller without it, which `research/kinds` had found of rings. So the night says that it is free, not that it is needless.

**Does not carry its weight on the mean, and costs some circuits: `budget`.** ngspice's own test in its place, still along the line, is even on four cores and 1.3% slower on one, at an equal error on seven circuits and a third of it on the eighth. It would take 164 lines and 144 bytes a transistor with it (the curvature it has shown, three weights, three ways travelled) and put three lines there. Against it: `sram_10k`, `pll_settled`, `logic_10k` and `ring_10k` lose 3 to 18%, and this set has none of the circuits that were built to break skipping (`latch`, `crossing`, `crowd`, `snap`, `sleeper`). Those come first.

**The same of `guess`,** 23 lines: 0.6% and 2% to lose on the mean, between 0.86 on `logic_10k_awake` and 1.11 on `asap7_1000`. Without it the answers of `ecl_chain_1k` move by 2.9% of a swing at one moment, at an equal error over the run.

**Both of them out** is the cheapest pair: 0.6% faster on one core and 0.9% slower on four, 187 lines less. That is a design as fast on the mean, not a faster one.

**Small and beside the list:** the trial that asks whether to tear out a supply mesh costs `grid_ac_1k` 6% and is then not used; `start` costs the same circuit 2%.

**What carries it,** by the mean on one core: `kernels` with replay, `held` where a matrix is thick, `lanes`, `replay`, `thinned`, `start`, `choice`; on four cores `thinned` moves up behind `held`, and `choice` and `reductions` stand before `start`. `held` and `thinned` are met by four circuits of the twelve, `start` by nine.

**Not tested:** what stands under "Not on the list"; `crew` with the workers anywhere but on one cache; memory, which nobody asked here; more cores than four; and no piece was tried with its settings fitted again after another had left, which would be a fairer trial of `budget` and `guess`.

## What the night taught

**On one core a run straight behind one of 0.9 s and more is 5 to 8% quicker.** Right after `kernels` the full design took 0.91 to 0.93 of its time in the median, on five circuits; on four cores nothing of the kind shows, and circuits that take over a second themselves show it nowhere. This processor's governor is `powersave` with `amd-pstate-epp`, and its clock is most likely slow to rise; that was not measured. The order of a turn puts the same neighbours together each time, so it does not average out. The rule caught most of it, for the copy beside such a variant is off as well. Two checks were added:

- *The control's spread:* every full run that stands between two others is a variant that leaves nothing out. The furthest of its medians from 1 is what this circuit makes of nothing, and no gain under it is called one.
- *The recount:* the same medians without the runs that began straight behind one of 0.9 s, each variant held to the full run on its other side. A gain has to be there too. The table keeps the numbers of the rule; what the recount moves by over a hundredth is listed below it. Costs on one core are up to 5% too high there or up to 8% too low; no cost turns into a gain.

They took one gain away, `budget` on `tran_chain_10k` on one core, 0.982, and of the pairs `budget+guess` on `sram_10k`.

**The half per cent.** The program with the switches had to lie within 0.5% of the final measurement's. On one core the final one takes 0.997 of its time on `logic_10k` and 0.994 on `sram_10k`: the second misses by a tenth of a per cent. On four cores `sram_10k` has 1.001 from six turns, and `logic_10k` has no turn that counts, for the other build ran beside it. The rule then asks for a program a switch; that was not done, for the time was over. It touches no ratio but those of `lanes`: all others hold a program against itself.

## How it was run

- **The programs** are 7040abab with `switches.patch`, and with `lanes.patch` on top for `lanes`; `programs -Dmodels=all`, ReleaseFast. The same source without a patch, built again, has the machine code of `work/bin/final` byte for byte. With the switches in and nothing out the answers are that program's on all twelve circuits, for 1.0000 to 1.0028 of its instructions; the clock beside it is in the table (`final`).
- **The untimed pass** (`leave.py meets`, 28 December, beside other work) ran every variant once on one core and on four. All ended, and each had the same bytes on four cores as on one. Its record is `meets.jsonl.xz`.
- **The timed run** is `night.sh`, detached: `leave.py run`, 29 December, 02:04 to 05:05. Its record is `runs.jsonl.xz`.
- `python3 -B table.py page` draws the tables above and `table.tsv`; `python3 -B check.py` holds both against the record by arithmetic of its own; `python3 -B leave.py test` checks the arithmetic of the runs by hand-worked numbers.
