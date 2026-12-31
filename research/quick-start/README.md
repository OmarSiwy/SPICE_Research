# A shorter operating point (29 December 2026)

Engine batch-126 (6b4a3a2d), instructions of one thread, nothing folded. The lines and what came of them: [KILL.md](KILL.md). The decision: [ST15](../../docs/DECISIONS.md).

**Where the operating point of the paper's 4,000 FinFETs went.** 251 iterations, 246 on the `gmin` ladder, 150 of these on three rungs that failed at their limit; ngspice 47 takes 472 on the same model. Not for want of a limiter alone:
the wave-order start, which takes 2 iterations on such a chain of BSIM4, was refused. ASAP7's gates tunnel, each gate's row reads its drain by 1e-8 of what the drain reads the gate by, and 125 stages were one component where 64 unknowns are the most the start solves.

**What is built** (`src/analysis/operating_point/ties.zig`). Where a component is too large and nothing in the circuit is fed back through a gate, a gate's own current ties nothing in the start's order, if that halves the component. Newton judges the whole circuit as before. A circuit with a loop keeps its order, and so its bits.

| Instructions over today's | |
|---|---|
| the paper's chains of 1,000 and 4,000, whole runs; a sweep of their input | 0.545, 0.539; 0.053, 0.052 |
| supply mesh; wired chains of 200 and 2,000 | 0.38; 0.78, 0.45 |
| adder, clock tree, chain in time, logic of 1,000 | 0.80, 0.88, 0.90, 0.91 to 0.96 |
| 65 campaign circuits as FinFETs, geometric mean; the most | 0.783; 1.0006 |
| last unseen set, operating points: chains, meshes, logic, wired logic | 0.12, 0.21, 0.27, 0.38 |
| its twelve other kinds, and 120 circuits with cells hung into logic | the same bits, 0.9985 to 1.0004 |

**Cells** (`cells.py`, `logs/cells-*.tsv`, of the form before): ngspice 47 leaves all of 4,336 cells that FinFET decks name a side for in the middle, and main 4,316; `gmin` stepping forgets the nodesets in both.

**What still climbs:** rings of FinFETs (231 iterations), circuits behind a resistor in their supply, whatever has a loop. Two ways were tried and are out: a bounded step (`step-bound.patch`) moves circuits of two states to the other one; halving the steps of components that do not settle (`settle.patch`) loses BSIM4's rings. `named.patch` lets circuits start whose every cell has a nodeset: a FinFET memory of 1,000 takes 0.72 with it, a latch hung into logic up to 1.11 of its operating point.

Tools: `pairs.py`, `whole.py`, `states.py` (a point against its careful one, still in time, cells by pushed starts), `cells.py` (where cells stand here and in ngspice 47, with their nodesets and without), `gates.py` (gates of drawn sizes), `kinds.py`, `unseen.py` (circuits by seed; 0 to 15 and, of `cells=`, 21 to 26 have been looked at). `trace.patch` makes a build of eab9c5d3 tell its operating point, which `pairs.py` reads; the others need none.
