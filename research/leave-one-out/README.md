# Leaving one piece out of the final engine

**The question.** Our paper claims that on the stated circuits, at equal error and on this machine, no piece of the design can be taken out and leave it faster. The evidence so far is a run of an older testbed program on two rented Xeons, one core, seven circuits (`research/campaign/combined/logs/leave_out_4be10ee.txt`), where 11 of 98 ratios were over 1% faster without a piece. This is the same question put to the engine of the final measurement (7040abab), on the Ryzen 9 3950X, on one core and on four.

**State: the list, the circuits and the rule below were committed before any timing, on 28 December 2026.** None of the three changes afterwards. A piece that turns out not to come out is named as that and keeps its row.

## The pieces

Fourteen, in the order in which a time step meets them. *Plain* is what a competent writer would have there without the idea.

| Name | The piece | What stands in its place | How |
|---|---|---|---|
| `start` | An operating point is solved stage by stage in the order of the signal | Newton from zero volts with the ladder of gmin and source stepping, as in ngspice | pin `initialiser=continuation` |
| `reductions` | Unknowns that need no equation leave the matrix: nodes that ideal sources fix, nodes tied by a source, nodes inside a transistor | the whole matrix of modified nodal analysis | pin `unknowns=whole` |
| `order` | The order of elimination follows the matrix: nested dissection for a thick one, independent sets in vector lanes for a thin one | minimum degree for all | pin `ordering=minimum_degree` |
| `guess` | A step's first iterate lies on the line through the last two points | the last point itself, as in ngspice | switch |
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

<!-- table.py: from here -->
<!-- table.py: to here -->

## How it was run

- **The programs** are 7040abab with `switches.patch`, and with `lanes.patch` on top for `lanes`; `programs -Dmodels=all`, ReleaseFast. The same source without a patch, built again, has the machine code of `work/bin/final` byte for byte. With the switches in and nothing out the answers are that program's on all twelve circuits, for 1.0000 to 1.0028 of its instructions; the clock beside it is in the table (`final`).
- **The untimed pass** (`leave.py meets`, 28 December, beside other work) ran every variant once on one core and on four. All end, and each has the same bytes on four cores as on one. Its record is `meets.jsonl.xz`.
- **The timed run** is `night.sh`, detached, after the lead's own: `leave.py run`. Its record is `runs.jsonl.xz`.
- `python3 -B table.py page` draws the tables above and `table.tsv`; `python3 -B check.py` holds both against the record by arithmetic of its own; `python3 -B leave.py test` checks the arithmetic of the runs by hand-worked numbers.
