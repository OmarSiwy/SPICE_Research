# A shorter operating point (29 December 2026)

Engine batch-126 (6b4a3a2d), instructions of one thread, nothing folded. The lines and what came of them: [KILL.md](KILL.md). The decision: [ST15](../../docs/DECISIONS.md).

**Where the operating point of the paper's 4,000 FinFETs went.** 251 iterations, 246 on the `gmin` ladder, 150 of these on three rungs that failed at their limit; ngspice 47 takes 472 on the same model. Not for want of a limiter alone:
the wave-order start, which takes 2 iterations on such a chain of BSIM4, was refused. ASAP7's gates tunnel, each gate's row reads its drain by 1e-8 of what the drain reads the gate by, and 125 stages were one component where 64 unknowns are the most the start solves.

**What is built.** Where a component is too large, a gate's own current ties nothing in the start's order, if that halves the component. Newton judges the whole circuit as before.

| Whole runs, instructions over today's | |
|---|---|
| the paper's chains of 1,000 and 4,000 | 0.545, 0.539 |
| supply mesh; wired chains of 200 and 2,000 | 0.38; 0.78, 0.45 |
| memory, adder, clock tree, chain in time | 0.72, 0.80, 0.88, 0.90 |
| logic of 1,000, sampler | 0.93 to 0.95, 0.92 |
| 65 campaign circuits as FinFETs, geometric mean; the most | 0.777; 1.001 |
| last unseen set, 240 operating points, by kind | 0.12 to 1.0004; the most of one circuit 1.007 |

Memories and samplers of FinFETs gain more than time: `gmin` stepping forgets the deck's nodesets and left every one of their 604 cells between its states; the new point has each on the side that was asked for. BSIM4 without tunnelling, PSP103's defaults and SkyWater's cards keep every bit.

**What still climbs:** rings of FinFETs (231 iterations), circuits behind a resistor in their supply, latches, Schmitt triggers. Two ways were tried and are out: a bounded step (`step-bound.patch`) moves circuits of two states to the other one; halving the steps of components that do not settle (`settle.patch`) loses BSIM4's rings.

Tools: `pairs.py`, `whole.py`, `states.py` (a point against its careful one, still in time, cells by pushed starts), `kinds.py`, `unseen.py` (circuits by seed; 0 to 6 have been looked at). `trace.patch` makes a build tell its operating point; the three read it.
