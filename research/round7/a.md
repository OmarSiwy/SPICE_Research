# Round 7, a: the processor and the real layouts

The question put to each corpse: what would have had to be different? (Numbers in brackets below are the raw ideas'.)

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

A on `digital_pll_use`, one core of our Intel: solve 1,250 ms, evaluation 727, assembly 503, step bound 124, test 103, publishing 78; together 2,785. On an EPYC 7763 ngspice takes 37 s, A 3.32 s and 1.89 on two cores; 50x is 0.74.

**1. Unequal steps, all powers of two (1, 2, 12, 13, 17, 19).** All nodes meet every 32 ticks of ngspice's longest step; between, a node takes the longest aligned stretch its waveform allows, a transistor the shortest of its terminals'. The big step is made for all, its halves only where needed, neighbours read off their curves, the charge that differs repaid at the border. *Wall:* every part at once, on one core. *Bound:* 0.23 of today's visits (counted): 0.75 s of 3.32. *Must be true:* few nets move at a time (5% there). *Accuracy:* a missed edge; charge lost at borders; a ring that reads its supply from a curve. *Nearest:* r3-S1, r4-D1, held to 1.06 to 2.1x by the longest step; here that step is no law for a net at rest. *Kill:* section 3, B.

**2. Slices of time from bits (5, 14, 28).** Each of 16 cores takes a slice, starts it from rails, warms up and throws the warm-up away. *Wall:* the chain of steps on 16 cores, 3.3 s to 0.4. *Must be true:* forgetting is short against a slice. *Accuracy:* whatever is not forgotten. *Nearest:* r3-MGRIT, r5t-C3, whose coarse run cost as much as the fine; here is none. *Kill:* 3, A.

**3. Eight steps in a vector, one core (2, 18).** A quiet transistor keeps one model for eight steps, so one read of its cells serves eight. *Wall:* solve and assembly. *Bound:* a third of 1,750 ms if no step is done twice. *Accuracy:* the window's, in class. *Nearest:* ce-lanes, r5w-W, priced for 16 cores only. *Kill:* 3, C.

**4. A calendar and a ladder (3, 4).** The seed. Steps come from a ladder of lengths on aligned ticks; corners and doubling fix them ahead, truncation may only halve one, so a small error in a guess lands on the same rung. *Wall:* a window's lost rounds, card and many cores: 30 to 16 on `sram_10k`, 112 to 72 on `logic_1k`. *Accuracy:* never longer than ngspice's step. *Nearest:* r5w-pred, r5t-C1: values guessed, or many lengths at once. *Kill:* rounds at width 32, lengths rounded down by fourth roots of two: dead under 1.3x in rounds after the added steps, on both.

**5. A model that moves (6, 7).** Quiet voltages drift, 3 mV in 40 steps. The change of the partials between a transistor's last two evaluations is its curvature along the drift: add it. *Wall:* evaluation; drift is 46% of the 69% woken by coupling and ripple: 1.09x of the loop. *More as a cure:* errors stop leaning one way, which killed the wider budget (1.16x) on a ring at 0.7 V. *Accuracy:* curvature of one line used along another. *Nearest:* mx-models, ce-trust. *Kill:* dead under 25% of the wakings answered, or `u_ring_0v7` over a fifth of its limit.

**6. The supply on its own clock (10, 25).** 1,235 of 4,128 nodes are supply and move by millivolts: solve them every eighth tick, as a hundred nodes. *Wall:* the top of the sweeps, and 13% of the evaluations. *Bound:* 1.2x; it cuts the last tie between sleeping parts, so 1 needs it. *Accuracy:* an edge that couples through the supply within a tick. *Nearest:* r4-D2, one scalar a rail. *Kill:* dead if under half may take stretches of eight at 0.1 mV. 87% of the transistors may, supply terminals included.

**7. An adjoint sets the budgets (24).** One backward sweep a nanosecond says how far each net's error moves the edges of rings and clocks; those keep the tight budget, the rest take 0.2 V. *Wall:* evaluation, 0.58 with that budget (measured): 1.12x. *Accuracy:* an adjoint a nanosecond old. *Nearest:* the withdrawn `low=0.2`; cA05-tradj. *Kill:* `u_ring_0v7` again; the sweep over 2% of the run.

**8. The awake together (8, 26).** Every fifty steps transistors and rows are reordered inside their part by when they last woke. *Wall:* an evaluation costs 191 to 270 ns where the kernel takes 90. *Bound:* 1.15x, the same answer. *Must be true:* who wakes, wakes again. *Nearest:* ES-reorder-inst, sorted once and by type. *Kill:* dead under 1.5x fewer cache lines touched.

**Unequal steps with real transistors, afterwards (23 December): the count passed on both layouts (0.33 and 0.26 of the visits at 0.55 of ngspice's error), the program did not (1.2 times A's loop where 0.5 was allowed), and a card has no use for it. Found on the way: a transistor's current integrated to third order from its last three values, at no cost, takes nine tenths of the error on ngspice's own steps. [Design, line, result](a/B.md).**

## 3. The experiments

| | Line | Result | |
|---|---|---|---|
| A, slices from bits | back within ngspice's own error in 1/16 of the run | 0.08 to 0.13 V rms after 200 steps on `digital_pll_use` and `islands`; 6 to 18 mV on `sram_10k` | **dead** |
| B, lengths known beforehand | visits at 0.1 mV at most 1/3 of today's on `digital_pll_use`, 1/2 on `islands` | 0.23, 0.25; `logic_10k` 0.20, `sram_10k` 0.55 | **passes** |
| B, the program must find them: longest first; from its last length; told by the bend of the big step | the same | 0.44, 0.53; 0.37, 0.39; 0.38, 0.48 | dead on the layout, all three |
| C, eight steps in a vector | at most 0.70 of A on `digital_pll_use` (price) | 0.702; `logic_10k` 1.14, `sram_10k` 0.94, `islands` 0.87 | **dead**, by a hair |

`islands` is mine: six blocks of logic behind supply resistors, one awake at a time. Counts and prices, no times. A's first run was void by two faults of mine; B's three rules were written one after the other, each before its run (`a/LINES.md`).

**A taught:** the state of a digital circuit is not its bits. Of the nodes still off by over 1 mV after 100 steps on those two, three quarters carry no gate; in logic those are the insides of stacks, where charge caught between two transistors that are off stays for the run. And a state only 50 ps old stays 10 to 20 mV off: a wave in flight is late until it leaves the logic, a free ring for ever.

**B taught:** a layout needs a seventh of the points it gets. Knowing where costs half of the gain: my seed, what knows the steps, is the question here too, and the bend of a big step is no answer (27% of its lengths are too long). The accuracy asked decides more than the rule: at 1 mV all of them pass, 0.17 to 0.18 on the layout. ngspice itself is 0.2 to 0.4 mV rms and 11 to 18 mV at worst from its fine run on the two old layout decks, so the true limit lies between, and a waveform cannot say where. **Next kill, with real transistors:** steps by the second rule on `digital_pll_use`, error against the fine run; dead if at ngspice's own error the visits are over a third.

**C taught:** the solve would be 2.7 times cheaper, assembly and test 2.4 times, and evaluation 1.4 times dearer, since a transistor is evaluated again whenever its guess moves. Time lanes are for quiet stretches, that is, for B's big steps.

## 4. An engine from nothing, for 50x on a layout

*Unknowns are curves.* A net is a chain of parabolas on aligned stretches of 1 to 32 ticks. The answer is that chain, read off at any time asked. There are six lengths of step for ever, so six thinned factors a run, and no window stands at a wrong time.

*The circuit is a tree of parts*, cut from the passive matrix, the supply on top. It serves four masters: the order of elimination, the thread that owns a part, the cache that holds it, and sleep: a part is the smallest thing that rests.

*Time is walked down the tree of lengths, not along.* For 32 ticks, one coarse solve of everything, eight stretches of a quiet part side by side in a vector. Then, part by part and depth first, what moves is solved again in halves while it is in cache, its border read from the curves of those that rest. The charge that differs is repaid to the neighbour at the next meeting; a neighbour that moves more than its curve allows wakes, and that stretch is done again.

*Transistors:* one evaluation a tick for one that switches, one a stretch for one that rests, at full width, since a part packs its own awake. A row that is solved reads each of its devices' own cells; a row at rest is not visited; nothing is summed ahead.

*Cores:* a task is a part and a stretch. Sleeping parts meet once in 32 ticks.

*Price on `digital_pll_use`,* a fifth added for tree and borders: at 0.37 of the visits 1.5 s on one core, 25x, and 50x on three or four; at 0.17 0.7 s, 50x on one. Arithmetic, all of it. It rests on two things nobody has shown: how much error the borders make, and who says cheaply which part must wake.

*Not built:* a predictor, a second integrator, a window over the whole circuit, any matrix factored at an iterate.
