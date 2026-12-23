# Round 7, a: the processor and the real layouts

Written by the one who closed most of the ledger. The question put to each corpse: what would have had to be different?

## 1. Raw ideas, before any judgement

From corpses (the ledger's id, and what killed it):

1. r3-S1, multirate: killed by ngspice's longest step, which keeps a sleeping node on the grid. Give the cap up node by node.
2. r5w-W on one core: killed by more work a step. Put the steps, not the transistors, side by side in the vector.
3. Five guesses at a window's steps: killed by a grid that follows every rounding. Let steps come from a ladder of lengths, so that a small error lands on the same rung.
4. The same: write the calendar first. Corners of the sources and doubling set nearly every step; check truncation afterwards.
5. r3-MGRIT, parareal: killed because a coarse step costs what a fine one does. Let the coarse run be no simulation at all: only the bits.
6. The budget with `low=0.2`: killed by errors that all lean one way in a ring at 0.7 V. Correct the lean (the curvature along the way just travelled) instead of narrowing the budget.
7. Several kept models: killed because voltages drift and do not return. Keep one model and move it along the drift.
8. cA11-latency: killed by scattered lists. Sleep by whole parts of the tree that threads already own.
9. lin-recycle: killed because the hard directions move with the switching devices. Name them by the device that makes them, not by the past.
10. r5w-order on layouts: killed by supply meshes. Give the supply a time scale of its own above the gates' order.
11. r3-dedup on logic: one evaluation a state fails; one evaluation a *trajectory* may not: cells of one kind with one slope and load.

From outside:

12. Astronomy, block time steps: every star moves on its own power of two of the smallest step, and all meet at the big ones.
13. Flow simulation, adaptive meshes in time (Berger and Oliger): a big step for all, small ones inside it where a shock runs, and the flux repaid at the border.
14. Weather, forgetting: a forecast loses its start after days; a gate loses it after a nanosecond. Cut time into slices, start each from almost nothing, throw the first part away.
15. Video coding: an edge is a block moved in time; code the difference from the last edge of the same net.
16. Web search, local push: spread a residual only from where it stands, never over the whole graph.
17. Physics engines, islands: bodies in contact sleep and wake together.
18. Compilers, time skewing of stencils: carry one block of space through many steps before the next leaves memory.
19. Wavelets: unknowns are the coefficients of the waveforms; a quiet net has three.
20. Power grids in real time: a long wire is a delay, and a delay cuts the network in two halves that need not wait.
21. Signal processing, a comoving frame: the unknown is the distance from the exponential tail that every net is on.
22. Statistics, Kalman smoothing by parallel prefix: linear tails over W steps in log W.
23. Bookkeeping: node charge as the unknown; near ground a voltage test of 1 uV protects nothing, a charge test does.
24. Weighted errors from finite elements: an adjoint says which nets carry the ring's phase; only they get a tight budget.
25. Homogenisation: thousands of supply nodes behave as a hundred between two edges.
26. Memory: sort transistors every fifty steps by when they last woke, so that the awake lie together.
27. Speculation: run the next step on a second core from the guess while the first one confirms.
28. A digital scout: a switch-level run in a millisecond says who switches when, and hands out work, steps and slices by it.
29. Newton on whole edges: the unknown of a switching net is delay and slope, two numbers, not thirty voltages.
30. Two answers: publish quiet nets as pieces of curves with a bound, not as numbers at every step.

## 2. Eight, merged

Parts of `digital_pll_use` on one core (our Intel, ms of a loop of 2,650 to 2,920): linear 1,130 to 1,260, evaluation 730 to 790, assembly 500 to 545, step bound 110 to 125, test 95 to 105, publishing 75. ngspice takes 37 s (EPYC 7763), so 50x is about 740. Kill lines stand here before any run.
