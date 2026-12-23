# Round 7, letter c: from outside

Raw list, 36 ideas, committed before the ledger was opened: [c-raw.md](c-raw.md). Lines and readings: [c-lines.md](c-lines.md), `logs/`. Programs: `research/testbed/ideas/r7c-*.cpp`, `c_judge.py`, `c_chip.py`.

**In short.** Nothing here gives 50x. Four ideas ran, against candidate A's rules in the testbed. Two pieces hold on every circuit tried: a parabola for resting transistors (evaluations 1.95x fewer on `digital_pll_use`, though it missed its line on `logic_10k` by 0.3%) and small exact patches behind the held factor (1.28 and 1.34x fewer directions on the two layouts in use; no line of its own was written for it). One is exact and small: screening charges. All of them together are worth about 1.15x of the loop, a price.

Units: (m) measured, (c) counted, (p) priced, (g) guessed. Parts of `digital_pll_use`, one EPYC 7763 core (m, matrix batch), ms: linear 1,649, evaluation 962, assembly 443, step bound 125, test 80, publishing 43, loop 3,312; 50x allows 740. It makes 1,013 steps, 3 rounds a step, 25 directions a step.

## Eight ideas

**1. Bend, with a budget market** (video's frames between frames; rate and distortion). Two evaluations give the second derivatives along the move between them for nothing, so a resting transistor follows a parabola, held to ce-budget's node budget by its third-order rest. A transistor over its own share may stay while the claims at its nodes fit the nodes' whole budget. *Wall:* evaluation. *Bound:* 962 ms to 492 (c), less 228 for 2.8 million tangents at 81 ns (m, one at a time, our Xeon): **about 240 net, 7% of the loop**. *Must hold:* most wakings are slow drifts. *Accuracy:* the rest is an estimate; the audit saw a node at 24 to 33 times its budget on two seen circuits, while the added error stayed at 0.18 of its limit at worst. *Nearest:* ce-budget and ce-trust; the matrix batch named "a better model along the drift" and did not try it. *Kill:* 1.5x on the layout, 1.25x elsewhere.

**2. Wildfire solve** (robot mapping's iSAM2, PageRank by pushes). A sweep follows only values that can still move a voltage; the rest stays in an exact residual; an unlit node is an exact zero, so its transistors need no test or stamp. *Wall:* linear, assembly, test. *Bound:* 0.15 of the entries at 2.5 times the price each (g) would give 2 to 2.7x on 1,649 ms. *Must hold:* few nodes matter in a sweep. *Accuracy:* safe, the residual is exact. *Nearest:* ce-partial, ES-partial (factors, not sweeps). *Kill:* what a fire that knew the answer would read.

**3. Rate control** (video encoders). Round k is solved only as far as round k + 1 moved in the steps before. *Wall:* linear. *Bound:* round 1 falls from 12.5 to 8 directions of 25 a step, 1.2x (c). *Must hold:* a step's rounds resemble the last step's. *Accuracy:* the last round keeps the strict stop. *Nearest:* r5t-C8 (inexact Newton), the held solve's `loose`. *Kill:* 1.25x with idea 4, iterations within 1%.

**4. Reflex patches** (the spinal cord answers first; Schwarz methods). After the held factor's sweep, the few rows on which the matrix has left it (0.14 of them, clusters of at most 12) are solved exactly in small dense blocks. *Wall:* linear. *Bound:* 1.28x fewer directions, 361 ms, less some 260 for choosing, factoring and applying them as written: **about 100 ms** (g; timed since: nothing, [c-one.md](c-one.md)). *Must hold:* switching stays in small clusters. *Accuracy:* only the preconditioner changes. *Nearest:* mx-whole, R1-Dwood, lin-recycle. *Kill:* with 3.

**5. Screening** (Schwarz screening in quantum chemistry). From how far a node moved and the largest capacitance at it follows the most its charges can ask of the step; what cannot set the step is not looked at. *Wall:* step bound. *Bound:* 125 ms to about 25 (g). *Must hold:* few charges are near the limit. *Accuracy:* exact if the largest capacitance is right; it is sampled, not proved. The currents of unread charges must be rebuilt when they are needed (not built). *Nearest:* es-N6; the matrix batch wrote that this pass cannot be skipped with the same bits. *Kill:* one missed charge.

**6. One loop, not two** (counted and timed since: [c-one.md](c-one.md); it fails) (training networks: nobody solves the inner problem). Refresh residual, replays and patches after every few directions and keep the step's directions, instead of solving three systems in turn. *Wall:* linear, waits on a card. *Bound:* 25 directions a step to about 13, the first round's: 800 ms (c, g). *Must hold:* directions survive a small change of the matrix. *Accuracy:* the published point still needs one strict round. *Nearest:* r5t-C8 (Anderson, over the limit without ce-publish), lin-recycle (between solves, 0.93 at best). *Kill, not run:* directions a step over 0.7 of today's on both layouts.

**7. Functional warming** (processor sampling). A logic-level run gives states at 16 instants; each core walks its stretch after a warm-up; seams are checked. *Wall:* the chain of steps, 2 to 16 cores. *Bound:* `logic_10k` 55 ms on 16 cores to about 14 plus the warm-up. *Must hold:* circuits forget. *Accuracy:* a ring never forgets its phase, so both small layouts would fail at the seams; for logic and SRAM only. *Nearest:* r5t-C3, cA08-ms. *Kill, not run:* a state off by 5 mV still off by more than the limit after a tenth of the run.

**8. Draft and verify** (language models). A cheap draft lays the time grid; the card checks 16 steps at once. *Wall:* waits. *Bound:* knowing the steps gave 1.6 to 1.9x fewer rounds, so 6 to 9 ms of `logic_10k`'s 16 to 20. The only draft we have, candidate A at loose tolerances, costs a core over 100 ms. **Dead by arithmetic** until a draft costs a thirtieth. *Nearest:* r5t-C1, the seed's five guesses.

## What the runs said (c)

25 circuits (19 for the patches alone), among them `digital_pll_use`, `caravel_clocking_use`, the 10,000-transistor decks, rings (one at 0.7 V), amplifiers, and `c_chip`: two supplies, a ring that clocks ripple counters through wires, dynamic nodes beside a bus. No step or rejection moved in any completed run.

| | digital_pll_use | caravel_use | logic_10k | sram_10k | c_chip | Line |
|---|---|---|---|---|---|---|
| Bend: evaluations | 1.75x | 1.55x | **1.246x** | 1.36x | 1.44x | **failed**, 1.25x asked |
| and market | 1.95x | 1.66x | 1.33x | 1.48x | 1.57x | passed, 1.11x on top |
| Lead the target (raw 1) | worse than without | worse | worse | worse | worse | dead |
| Wildfire: least a fire must read | **0.298** | | 0.014 | 0.47 | 0.165 | **killed**, 0.15 |
| Rate and patches: directions | 1.39x | 1.47x | 1.28x | 1.06x | 1.38x | passed, then **failed** unseen: 2.7% more iterations |
| Patches alone | 1.28x | 1.34x | 1.15x | 1.03x | 1.26x | none written; iterations within 0.3% |
| Screening: charges still read | 0.033 | 0.025 | 0.063 | 0.153 | 0.085 | passed, none missed |

**What the failures taught.**
- *A layout is quiet in its transistors, not in its solution.* 5% switch, but at the accuracy asked an ideal solver still reads 30% of the factor in a sweep, and 78% at a tenth of the stop. Skipping is a logic circuit's gain (1.4%). A net near 0 V has a tolerance of microvolts and hands it to its neighbours.
- *A Krylov method cannot sit behind a sweep that changes its mind.* Three forms of the fire stood still; with the lit set fixed for a round it works on small circuits and still does not end on the layout.
- *Aiming ahead loses.* A record made ahead throws away the exact point where the transistor is, and a quarter of the aims missed.
- *Count what replaces the work saved.* The parabola first wrote 7.4 million tangents to save 1.3 million evaluations. Keeping a tangent cuts that to 2.8 million, but on `logic_10k` only to 0.59, where its line asked half.
- *An unseen layout killed a rule that 18 circuits had passed* (the rate), again.

**Not known.** Whole times: nothing here was timed but one tangent. Limits are ngspice's own distance on its grid; no fine runs were made. Tangents eight at a time might cost a quarter (g).

## If I built the engine from nothing for 50x on a layout

One core has 0.73 ms a step on `digital_pll_use`. One solve of 12 directions at 63 us is all of it. So one core cannot get there by doing today's work less often; I would stop trying, and build for 8 to 16 cores and a card with these choices.

1. **One loop a step.** The unit of work is a direction, not a Newton round: sweep, patches, product, then the replay test of what moved, all in one pass over a tile. The residual is always the true one. Aim: 13 directions a step, one strict round at the end.
2. **Tiles own everything.** 64 to 128 nodes with their transistors, wires, patch and charges in one block of memory in f32, on one core for good. A core passes once over its tiles a direction; test, stamp, product and patch are one loop, so assembly as a pass of its own disappears. Each device's own cells are still read.
3. **The supply mesh is a separate, small, global problem**, solved by its thinned inverse, which has no chain, once a direction. It is what joins a layout's tiles and what kept 30% of the factor lit.
4. **Three ways to answer for a transistor:** the straight line, the parabola, the kernel, chosen by the node's budget, in lanes of one kind.
5. **The step is decided by few charges**, screened by node.
6. **A card gets windows, not skipping:** all transistors, 16 to 32 steps, and the same tiles as preconditioner.

Price (g): 13 directions a step at some 65 us with everything in them, 0.85 ms a step, plus 0.35 for evaluations: 1.2 s on one core, about 30x; on 4 cores at 2.5x, about 75x. The 13 is the number to test first; if it is 20, this engine is no better than A. **Tested since: 19 to 21 on `digital_pll_use`, 16 with patches ([c-one.md](c-one.md)). So points 1 and the price above are withdrawn.**
