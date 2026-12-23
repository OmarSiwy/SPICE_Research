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

Parts of `digital_pll_use` on one core (our Intel, ms of a loop of 2,650 to 2,920): linear 1,130 to 1,260, evaluation 730 to 790, assembly 500 to 545, step bound 110 to 125, test 95 to 105, publishing 75. On an EPYC 7763 ngspice takes 37 s, A 3.32 s on one core and 1.89 on two: 50x is 0.74 s, 4.5 and 2.6 times less. Lines and what became of them: `a/LINES.md`.

**1. Unequal steps, all powers of two (1, 2, 12, 13, 17, 19).** All nodes meet every 32 ticks of ngspice's longest step; between, a node takes the longest aligned stretch that its own waveform allows, a transistor the shortest of its terminals'. The big step is made for all first, then its halves only where they are needed, with the neighbours' values read off their curves; what the small steps' charge differs by is repaid to the row at the border.
*Wall:* all parts at once, on one core: solve, evaluation, assembly, test. *Bound, counted:* 0.23 of today's visits on `digital_pll_use` at 0.1 mV if every length is known beforehand: 0.75 s of 3.32, just 50x on one core. *Must be true:* few nets move at a time (5% there). *Accuracy:* a missed edge, charge lost at borders, a ring whose supply is read from a curve. *Nearest:* r3-S1, r4-D1, bounded at 1.06 to 2.1x by the longest step; here the longest step stops being a law for nets that rest, and the grid is a tree. *Kill:* section 3, B.

**2. Slices of time from bits (5, 14, 28).** A gate forgets: give each of 16 cores a slice, start it from rails, warm up, throw the warm-up away. *Wall:* the chain of steps, on 16 cores: 3.3 s to 0.4 at 8x. *Must be true:* forgetting is short against a slice, and no ring runs free. *Accuracy:* what is not forgotten. *Nearest:* r3-MGRIT, r5t-C3, whose coarse run cost as much as the fine; here there is none. *Kill:* 3, A.

**3. Eight steps in a vector, one core (2, 18).** Quiet transistors keep one model for eight steps, so one read of their cells serves eight. *Wall:* solve and assembly, 1,750 of 2,785 ms. *Bound:* solve 1/3.5, assembly 1/3 if no step is done twice. *Must be true:* a window repeats few evaluations. *Nearest:* ce-lanes, r5w-W (sixteen cores, no price for one). *Kill:* 3, C.

**4. A calendar and a ladder (3, 4).** The answer to my seed. Steps are taken from a ladder of lengths on aligned ticks; sources and doubling fix them ahead, truncation may only halve one. A small error in a guess then lands on the same rung. *Wall:* a window's lost rounds, on cards and many cores: 30 to 16 on `sram_10k`, 112 to 72 on `logic_1k` (counted with the grid given). *Costs:* up to a fifth more steps. *Accuracy:* never longer than ngspice's step. *Nearest:* r5t-C1, r5w-pred: they guessed values, or many lengths at once. *Kill:* rounds at width 32 with lengths rounded down to powers of the fourth root of two: dead if rounds times steps fall by under 1.3x on both. Not run. Idea 1 contains it: its ticks are known for ever.

**5. A model that moves (6, 7).** Quiet voltages drift, 3 mV in 40 steps. The change of a transistor's partials between its last two evaluations is its curvature along that drift: add it, and the rest is of third order. *Wall:* evaluation, 727 ms; 46% of its 69% by coupling and ripple are drift: at most 0.32 of it, 1.09x on one core. *Worth more as cure:* errors stop leaning one way, which killed the wider budget on rings at 0.7 V (1.16x). *Accuracy:* curvature taken along one line and used along another. *Nearest:* mx-models, ce-trust. *Kill:* share of wakings whose remainder falls under the budget: dead under 25% on `digital_pll_use`, or if `u_ring_0v7` passes a fifth of its limit.

**6. The supply on its own clock (10, 25).** 1,235 of 4,128 nodes are supply nets that move by millivolts. Solve them on every eighth tick, as a hundred nodes; between, their curve is given. *Wall:* the top of the sweeps, and evaluations by ripple (13%). *Bound:* 1.2x alone; it cuts the last tie between sleeping parts, so 1 needs it. *Accuracy:* a pad's edge couples through the supply within one tick. *Nearest:* r4-D2 (one scalar a rail). *Kill:* dead if under half the supply may take stretches of eight at 0.1 mV. It may: 87% of the transistors of `digital_pll_use` may, supply terminals included.

**7. An adjoint that sets the budgets (24).** One backward sweep a nanosecond says how far each net's error moves the edges of the rings and clocks; those keep the tight budget, the rest take 0.2 V. *Wall:* evaluation, 0.58 of it with that budget (measured): 1.12x. *Nearest:* the withdrawn `low=0.2`; cA05-tradj. *Kill:* `u_ring_0v7` over a fifth of its limit, or the sweep over 2% of the run.

**8. The awake together (8, 26).** Every fifty steps transistors and rows are reordered inside their part by when they last woke, so that the awake fill whole vectors and cache lines. *Wall:* evaluation costs 191 to 270 ns where the kernel takes 90; the rest is gathering. *Bound:* half of 727 ms, 1.15x, same answer. *Nearest:* ES-reorder-inst (sorted once, by type). *Kill:* mean fill of the lanes and lines touched, before and after: dead under 1.5x fewer lines.

## 3. The three experiments

| | Line | Result | |
|---|---|---|---|
| A, slices from bits | the state's error under ngspice's own within 1/16 of the run | 0.08 to 0.13 V rms after 200 steps on `digital_pll_use` and `islands`; 6 to 18 mV on `sram_10k` | **dead** |
| B, unequal steps, lengths known | rows and transistors at most 1/3 of today's visits on `digital_pll_use`, 1/2 on `islands`, at 0.1 mV | 0.23 and 0.25; `logic_10k` 0.20, `sram_10k` 0.55 | **passes** |
| B, the longest tried first | the same | 0.44 and 0.53 | dead |
| B, each starts from its last length | the same | 0.37 and 0.39 | dead on the layout, by a tenth |
| C, eight steps in a vector | price at most 0.70 of A on `digital_pll_use` | 0.702; `logic_10k` 1.14, `sram_10k` 0.94, `islands` 0.87 | **dead**, by a hair where it counts |

Counts, no times; the added error of C is in class everywhere (at most 6e-6 V). A was run twice: the first was void by two faults of mine (`LINES.md`).

**What A taught.** The state of a digital circuit is not its bits. Of the nodes still off by over 1 mV after 100 steps, 70 to 80% are inside stacks: charge caught between two transistors that are off does not leave within the run. And a state only 50 ps old stays 10 to 20 mV off, since a wave in flight is late until it leaves the logic, and a free ring for ever. A scout for slices must carry phases and caught charge, and then it is a simulator.

**What B taught.** The quiet part of a layout asks for a sixth of the points it gets, though its nets creep. The saving is there on layouts and logic and not on an SRAM read all over. But most of it is lost by not knowing the lengths: 0.23 becomes 0.37. So my seed, what knows a window's steps, is the question here too, and the tree gives it a new answer: the big step is made anyway, and it shows whose voltage moves and by how much. Going from there straight to the right length costs one try, about 0.28. That is the next thing to kill: on the points of a coarse run, does the size of the move name the length? Dead if tries and points come to over a third. After it, the error at the borders, with real transistors.

**What C taught.** The solve would be 2.7 times cheaper on the layout, assembly and test 2.4 times. The evaluation is 1.4 times dearer, since a transistor is evaluated again whenever its lane's guess moves. Time lanes are for the solve of a quiet stretch and not for transistors that switch: that is, for the big steps of B.

## 4. An engine from nothing, for 50x on a layout

*Unknowns are curves.* A net is a chain of parabolas on aligned stretches of 1 to 32 ticks; a tick is the user's longest step, and the corners of the sources are ticks too. The answer is that chain with its bound, read off at any time asked. There are six lengths of step for ever, so six thinned factors for the whole run, and no window ever stands at a wrong time.

*The circuit is a tree of parts*, cut from the passive matrix, the supply at the top. One tree serves four masters: the elimination order, the thread that owns a part, the cache that holds it (under 1 MB with cells, rows and factor), and sleep: a part is the smallest thing that rests.

*Time is walked down the tree of lengths, not along.* For 32 ticks: one coarse solve of everything, two Newton rounds, eight coarse stretches of one quiet part side by side in a vector. The move of each net names its length. Then, part by part and depth first, only parts that move are solved again in halves, their border read from the curves of those that rest, while they are still in cache. What their charge comes to differently at the border is added to the row of the neighbour at the next meeting. If the neighbour then moves more than its curve allows, it wakes and that stretch is done again.

*Transistors.* One evaluation a switching transistor and tick, one a quiet one and stretch, by a kernel at full width because a part packs its own awake. Every row that is solved reads each of its devices' own cells; a row that rests is not visited. Nothing is summed ahead.

*Cores.* A task is a part and a stretch. Parts meet when their stretches do, once in 32 ticks for the sleeping, so 16 cores wait for each other 30 times in a thousand steps, not 6,000. The supply is one task and the last.

*What it costs, on `digital_pll_use`, from today's prices.* One core 3.32 s now. Visits at 0.28: 0.93 s, plus a fifth for tree and borders: 1.1 s, 33x. Two cores 0.6 to 0.7 s, 55x; eight, if tasks deal as evenly as parts do today, 0.2. All arithmetic, resting on one unproven sentence: that the coarse step knows whom to wake.

*What I would not build:* a predictor, a second integrator, a window over the whole circuit, a matrix that is ever refactored at an iterate.
