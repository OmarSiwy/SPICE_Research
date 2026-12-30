# A shorter operating point (29 December 2026)

Engine batch-126 (6b4a3a2d), instructions of one thread, nothing folded. The lines and what came of them: [KILL.md](KILL.md). The decision: [ST15](../../docs/DECISIONS.md).

**Where the operating point of the paper's 4,000 FinFETs went.** 251 iterations, 246 on the `gmin` ladder, 150 of these on three rungs that failed at their limit; ngspice 47 takes 472 on the same model. Not for want of a limiter alone:
the wave-order start, which takes 2 iterations on such a chain of BSIM4, was refused. ASAP7's gates tunnel, each gate's row reads its drain by 1e-8 of what the drain reads the gate by, and 125 stages were one component where 64 unknowns are the most the start solves.

**What is built** (`src/operating_point/ties.zig`). Where a component is too large, a gate's own current ties nothing in the start's order, if that halves the component. Newton judges the whole circuit as before. A circuit with a cell that no nodeset names a side for keeps its order, or is solved again with it where the point shows such a cell in the middle, and so has the bits it had.

| Whole runs, instructions over today's | |
|---|---|
| the paper's chains of 1,000 and 4,000 | 0.545, 0.539 |
| supply mesh; wired chains of 200 and 2,000 | 0.38; 0.78, 0.45 |
| memory with nodesets, adder, clock tree, chain in time | 0.72, 0.80, 0.88, 0.90 |
| logic of 1,000, sampler | 0.93 to 0.95, 1.000 |
| 65 campaign circuits as FinFETs, geometric mean; the most | 0.779; 1.0004 |
| last unseen set, 240 operating points, by kind | 0.10 to 1.0000; the most of one circuit 1.036 |

**Cells** (`cells.py`, `logs/cells-*.tsv`): on 126 circuits, with their nodesets and without, C15 counts what it counted before, but for one FinFET memory whose 160 cells now stand where its nodesets say. ngspice 47 leaves them in the middle, as main does.

**What still climbs:** rings of FinFETs (231 iterations), circuits behind a resistor in their supply, latches, Schmitt triggers. Two ways were tried and are out: a bounded step (`step-bound.patch`) moves circuits of two states to the other one; halving the steps of components that do not settle (`settle.patch`) loses BSIM4's rings.

Tools: `pairs.py`, `whole.py`, `states.py` (a point against its careful one, still in time, cells by pushed starts), `cells.py` (where cells stand here and in ngspice 47, with their nodesets and without), `gates.py` (gates of drawn sizes), `kinds.py`, `unseen.py` (circuits by seed; 0 to 12 have been looked at). `trace.patch` makes a build of eab9c5d3 tell its operating point, which `pairs.py` reads; the others need none.
