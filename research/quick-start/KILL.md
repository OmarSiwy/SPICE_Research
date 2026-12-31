# Kill lines of `research/quick-start`, each committed before the runs that decide and never edited

Engine: batch-126 (6b4a3a2d), Ryzen 9 3950X, instructions of one thread, nothing folded. Tools: `pairs.py` (operating points two ways), `whole.py` (whole runs), `kinds.py` (the campaign's circuits on other transistors), `trace.patch` (what a build says of its operating point; it stays a patch).

## What was counted before (29 December 2026)

The paper's 4,000 FinFETs: 251 iterations at rest, 5 of plain Newton and 246 of `gmin` stepping, 150 of these on three rungs that fail at their 50. ngspice 47 on the same model: 472, by dynamic `gmin` too.
Plain Newton has nothing to start from. The wave-order start (P4) solves components of up to 64 unknowns; ASAP7's gates tunnel (`igcmod=1`), so each gate's row reads its drain, by 1e-8 of what the drain reads the gate by, and a chain of 125 stages is one component. Newton then begins at zero, its update grows by a stage's gain at each stage, and the third matrix holds 1e109 V.

## 1. `gate-leak`: what an insulated gate lets through does not order the start (29 December 2026)

**The change** (`src/analysis/operating_point/wave_graph.zig`): at the two probes, the current and the partials of a gated transistor's terminal whose current is nowhere in its batch over 2e-3 of the batch's greatest are left out of the graph. Newton judges the whole circuit as before. Where a node has nothing else to hold it, the graph is made with them.
*Dropped on the way, `ties.patch`:* entries under 1e-8, 1e-7 and 1e-6 of their row left out of a component that is too large. It does the same for ASAP7, but a planar gate under 1.8 nm lets 4e-4 of the current through and stays tied, and at 1e-6 it cuts stacks that matter (`logic_1k` with wires: 178 iterations for 2).

**Looked at while it was made,** so that they decide nothing by themselves: the coverage table's 157 decks, the 79 of them with BSIM4 alone as FinFETs, on PSP103's defaults and with BSIM4's tunnelling on (`kinds.py`), the paper's two chains.

**The line.**
1. The paper's chains (`asap7_500`, `asap7_2000`): at most **0.75** of the whole run's instructions.
2. Every deck that has an operating point has one, in all sets below. One that needs a later rung than today is named.
3. *The same state.* No node of any circuit stands over a tenth of its largest voltage from today's, but in cells that today's point leaves undecided (C15's count). Those are judged so: today's point, every node that no source holds moved by up to 1 uV, and by up to 1 nV, sixteen seeds each, followed in time by a careful run with every source still. A cell that at least 15 of the 16 starts of a push decide alike must be decided so by the new point; and from the new point itself no node moves by over 1 mV in 1 ns.
4. *The point.* Its greatest distance from a careful one (`reltol` 1e-6, `vntol` 1e-9, `abstol` 1e-15), over Newton's own bound at each node, is at most 1, or at most today's.
5. No deck takes over **1.005** of today's instructions, whole run. A deck whose count today's build itself moves by as much, when `reltol` is changed in its fifth digit, is named with both counts.
6. BSIM4 without tunnelling, and every model that is no gated transistor, keeps the bytes of its point; a node behind a bulk's or a gate's leak may move by rounding.
**The sets:** those above; the corpus of 1,097 netlists (0 worse); the ledger (red lines only for fewer); the kits' layouts of the coverage table; and the unseen set of section 3.

## 2. `step-bound`: a voltage moves at most half the largest source an iteration where a gated transistor's model has no limiter (29 December 2026)

**Why.** BSIM-CMG and PSP103 limit nothing (BSIM4 has `fetlim` and `limvds`). What the start leaves to Newton, rings, supplies with a resistance, columns of memory, climbs the ladder after a step of 1e5 V.
The campaign's clamp (ES-DVOPT) took 17 circuits of PSP103 from 952 iterations to 167 at 1 V on 1.2 V, 333 at 0.5 V; here the bound hangs on the circuit's own sources.

**The line:** 2, 3, 4 and 5 of section 1, against the build with part 1; and the iterations at rest of the circuits that climb with part 1 (`ring_1k`, `ring_10k`, `crowd`, `v_ring_0v6`, `sense_amp_column`, `sram_10k` as FinFETs; `crowd`, the rings and the samplers on PSP103) at most **0.5** of what they are, summed.
No other model's circuit moves by a bit.

## 3. The unseen set (29 December 2026, committed before its first run)

`unseen.py seed=1`, `seed=2` and `seed=3`: sixteen kinds (logic, logic behind wires, on a supply mesh, behind one resistor; chains from mid rail; transmission gates; latches; memory; Schmitt triggers; rings; starved rings; amplifiers; self-biased references with a state in which nothing flows; mirrors; level shifters; comparators),
each drawn for five families: ASAP7's FinFETs at -40 to 125 degrees, PSP103, BSIM4 with and without tunnelling, SkyWater's. 240 circuits, the operating point alone. `seed=0` was run once by today's build, to see that its decks are read; no other seed by any build.

**The line:** main's build against both parts together, lines 2, 3, 4 and 5 of section 1. For line 3 a cell is any pair of nodes of a latch, a memory, a comparator or a shifter that the deck names so; a reference that today's point has at work must be at work, and one that today's has asleep, asleep.
Where today's build has no point, what the new one finds is told and must stand still for 1 ns. One circuit that loses its point, or one decided cell or reference on another side: the part that does it goes out.

## What came of 1, 2 and 3 (29 December 2026)

**The unseen set said no to both, as they stood** (`logs/unseen-1-both.tsv`, `unseen-1-first.tsv`). Over the 240 circuits the iterations fell from 62,456 to 36,381, no circuit lost its point, and five chains from mid rail that have none today got one. But:
- **2, `step-bound`: missed, out** (`step-bound.patch`). *States:* decided latches of PSP103 (`s1_latches`, 66 nodes) and Schmitt triggers inside their hysteresis (`s1_schmitt`, `s2_schmitt`, 9 and 18 nodes) stand in the other state than today's, for the bounded solve is another way to a circuit of two states than `gmin` stepping.
  *Price:* where it does not settle either, 100 iterations are added: 1.09 to 1.58 times on latches, references, Schmitt triggers, shifters and circuits behind one resistor, in all three models without a limiter.
  Its own second line had held: 2,681 iterations to 1,114 (0.42) on the circuits that climb. Behind plain Newton it did right by every nodeset where `gmin` stepping forgets them all.
- **1, `gate-leak`, first form: missed in line 5.** It left out a bulk's leak too, and acted where today's order is fine: `s2_amplifiers_sky` 2 iterations to 227, `s3_shifters_tunnel` 8 to 29, `s1_references_tunnel` 9 to 22; and `s3_comparators_tunnel`, 18 cells undecided today, 30 with it.

**One correction, of 1 alone.** A gate's leak, and no other terminal's, is left out only where today's order has a component past the 64 unknowns that the start can solve, and only if the largest is halved. Everything else keeps today's order to the bit.
*Tried beside it and dropped:* components that do not settle in 30 iterations given 30 more with their steps halved at every turn (`settle.patch`). It took one FinFET ring from 231 iterations to 2 in a first form, and BSIM4's rings from 9 to 48, moved decided latches and shifters, and cost 1.02 to 1.5 times on references and Schmitt triggers.

## 4. `gate-leak`, corrected, and the last unseen set (29 December 2026, committed before its first run; it decides, and there is no third)

**The circuits:** `unseen.py` with `seed=4`, `5` and `6`, 240 more; and, for the lines that are not about being unseen, the sets of section 1.
**The line:**
1. The paper's chains at most **0.75** of the whole run's instructions.
2. No circuit loses its point; where main has none and the new build one, every node of it stands within 1 mV for 1 ns with the sources still.
3. The same state, as in section 1.3.
4. The point, as in section 1.4.
5. *By kind, as the lead's order has it:* the geometric mean of the instructions over today's at most **1.005** for each of the 16 kinds and each of the five families of the unseen set, and for each family of the campaign's circuits, whole runs. No deck over **1.10**; those over 1.005 are named with the cause.
   (Section 1 asked it of every deck. Two of the 240 seen by now miss that, by 1.019 and 1.069: starts that do not settle, for ten iterations each before a climb that they have today as well.)
6. BSIM4 without tunnelling, PSP103's defaults and SkyWater's cards: the same bits at every node of every circuit.
Held in all six: it is offered. Missed in one: it is out, and the paper's chains stay as they are.

**What came of 4, 29 December 2026: held, in all six lines. It is offered.** Logs: `logs/unseen-2.tsv`, `states-unseen-2.txt`, `known.tsv`, `states-cells.txt`, `whole-finfet.tsv`.
1. *Held:* 0.545 and 0.539 (0.75 asked).
2. *Held:* no circuit of the 240, nor of the 353 known ones that have a point, loses it. Two chains from mid rail have one that had none, and stand within 4e-7 V for 1 ns.
3. *Held:* no decided node of any circuit is elsewhere. Four known circuits differ in the 604 cells that today's point leaves undecided; under pushes of 1 uV and 1 nV one cell of the 604 falls to one side in 15 starts of 16, and the new point has it there. All 1,208 nodesets of the four are at the rail the deck names, none is today.
4. *Held:* at most 0.004 of Newton's bound from the careful point on the 28 circuits that moved.
5. *Held:* by kind 0.12 to 1.0004, by family 0.37 (FinFETs), 0.37 (tunnelling), 0.999 to 1.000 (the others); the 65 whole runs as FinFETs 0.777 on the mean, 55 with tunnelling 0.792 (`logs/whole-tunnel.tsv`; those of a thousand transistors that differ in their supply or edges alone were left out, and rings that take minutes).
   Of PSP103 and of BSIM4 without tunnelling no whole runs were taken: their points are the same bits and their operating points take at most 1.005, but for `soi_ring.op`. Over 1.005 of the unseen: `memory_finfet` twice, 1.006, and `starved_finfet` twice, 1.007, a look for another order that is then not taken.
   Of the known: `soi_ring.op` 1.014, the same look, and the two samplers of 1,000 with tunnelling, 1.007 and 1.012, whose operating points alone take 1.17: 23 iterations for 25 behind a dearer start.
   A deck beside the line: `mesh_16_stiff` as FinFETs swings between 53 and 67 M instructions in main's build too when `reltol` moves in its fifth digit.
6. *Held:* the same bits at every node of the 144 circuits.
By the clock, a disturbed run and so void: the paper's chains 0.51 and 0.53 of the time on one core, 0.56 and 0.68 on four.

## 5. Cells between two states (29 December 2026, the lead's line; it stands here before its runs)

**Why.** Today a balanced cell stays in the middle and the deck is told so (C15). Section 4 showed 604 cells that today's point leaves in the middle and the new one decides, and called that right because the decks name a side. It did not ask what happens where no deck does, nor what ngspice does; and it says that `gmin` stepping forgets nodesets "as in ngspice", which nobody looked at.

**The circuits:** every one with cells that part A can touch, as FinFETs and with tunnelling: `latch`, `latches_1k`, `logic_1k_flipflop`, `crossing`, the samplers, `sense_amp_column`, the memories, `strongarm_offset`; and the latches, memories, shifters and comparators of `unseen.py`, seeds 1 to 6, which have been looked at, and 7 to 9, which have not. Each as it is, and once more with every `nodeset` taken out.
**The line:**
1. No cell that main's point decides is on another side.
2. *Where no nodeset names a side* no cell is decided that main's point leaves in the middle, unless the deck is still told of it, or a run in time from main's point, pushed by nothing, falls to the same side; one that does is named with the reason why its sides are not equal. By chance: out.
3. Where a nodeset names a side, a cell that main leaves in the middle may stand on that side and on no other.
4. A cell of equal halves with nothing that names a side stands in the middle, its two nodes equal within Newton's bound, and C15 counts it.
5. The count of cells told by C15, before and after, is written down for every one of these circuits, and beside it where ngspice 47 has its cells: the middle, or a side, and which.
6. *The look where it is not needed:* at most **1.005** of the instructions of an operating point alone, on every circuit whose order it does not change. (Section 4 had up to 1.014.)
7. *The scale:* with gates drawn by a seed (FinFETs of 14 to 60 nm, 1 to 20 fins, another oxide; BSIM4 with `igcmod` 1 and 2 under 1.2 to 2.4 nm; PSP103 with `swigate`) no chain or logic takes more iterations than main, and the share by which a gate is told from a channel, 2e-3, may be moved by ten either way without a change.

## What came of 5, and the form it led to (29 December 2026)

**The form of section 4 is withdrawn: line 1 in the sense it was meant.** With no nodeset, no cell that main leaves in the middle was decided by it (line 2). But cells that main *decides* came to stand in the middle: 60 latches of `latches_finfet`, seed 8, where main tells of none and the new build of 33; 160 and 18 cells of `sram_1k` and `sampler_1k` with tunnelling (`logs/cells-*-before.tsv`).
Section 4 could not see it: its memories and comparators have a nodeset on every cell, its latches on every second.
**The new form** (`src/analysis/operating_point/ties.zig`). (a) Where two nodes of one component steer each other's current by their gates, and the deck names volts for neither, the order stays as it is. (b) What that does not see, a latch closed through a transmission gate, is seen at the point: where the start without the ties ends with a cell between two states (C15), the lane is solved again with them. Either way the circuit has main's bits.
(c) The look asks the one component alone and stops where it is found to hold together.

*What of section 5 holds with it, counted before the line below was written, so that it decides nothing:* lines 1, 2, 3 and 5 on the 102 circuits. ***Line 4 does not:*** `sram_1k` with tunnelling and no nodeset, its halves equal, has all 160 cells on one side in main, in ngspice 47 and so here, and nobody is told; that is today's fault and no work of the start.
***Line 6 is missed on one circuit:*** `soi_ring.op`, a ring of 1,000 SOI transistors, 1.0068; every other is at most 1.0034.
***Line 7 is missed in both halves, by little*** (`logs/gates.tsv`, 120 circuits). FinFETs 47,651 iterations to 1,215, BSIM4 21,257 to 229, PSP103 with `swigate` 23,535 to 80; but three circuits of FinFET logic take ten more, 421 to 431 and the like, for a start that does not settle. And the share of 2e-3 matters under planar oxides of less than 1.4 nm, where a gate draws more than that: at 2e-2 two circuits more get their start, at 2e-4 eight lose it. FinFETs and PSP103 are the same at all three, so it is not ASAP7's number.

## 6. The new form on circuits nobody has seen (29 December 2026, committed before its first run; it decides)

**The circuits:** `unseen.py` with `seed=10`, `11` and `12`: 240, and the same with every nodeset taken out, 96 that have any. **The line,** against main d2595eaf:
1. Lines 1, 2 and 3 of section 5, and C15's count the same or lower by cells that stand where a nodeset says.
2. With the nodesets out: the same bits as main wherever the circuit has a cell that main or the new build stands in the middle.
3. No circuit loses its point; the point as in section 1.4.
4. The mean of the instructions by kind and by family at most **1.005**, with the nodesets and without; no circuit over 1.10.
5. The paper's chains at most **0.75**.
Held: offered in this form. Missed: withdrawn, and the branch goes in for its records alone.

**What came of 6, 29 December 2026: held, in all five lines. It is offered.** Logs: `logs/unseen-3-*.tsv`, `cells-last.tsv`, `cells-known.tsv`, `cells-seen.tsv`, `states-unseen-3.txt`, `whole-finfet.tsv`.
*A number above is wrong:* 45 of the 240 have nodesets, not 96.
1. *Held.* On the 24 circuits with cells of these seeds, as FinFETs and with tunnelling: C15 counts 86 before and after, 1,052 with the nodesets out; no cell on another side, none from the middle to a side, none from a side to the middle. On the 102 of before: 6,864 told before and 6,704 after among the known, the 160 of `sram_1k` as FinFETs, each where its nodeset says; 727 and 727 among the seeds; with the nodesets out 12,889 and 3,846 both times.
   ngspice 47 beside it: of the cells of these seeds without nodesets 964 in the middle where we have 1,010, and 102 on the side opposite to ours, main's and the new one's alike.
2. *Held:* the same bits on all 45.
3. *Held:* none lost; three chains from mid rail have a point that had none. The 26 that moved lie within 0.0003 of Newton's bound of a careful point and stand still within 3e-8 V.
4. *Held:* by kind 0.10 to 1.0000 with the nodesets, 0.998 to 1.0013 without; by family 0.37 to 1.0000 and 0.998 to 1.0032. Over 1.005: `s10_mesh_tunnel` 1.036, a start that does not settle, and `s12_latches_tunnel` without nodesets 1.030, solved twice.
5. *Held:* 0.545 and 0.539. 65 whole runs as FinFETs 0.779 on the mean, 1.0004 at most.

## 7. Cells inside logic, and the price of the attempt (29 December 2026, the lead's line; it stands here before its runs)

**Why.** The cells judged in sections 5 and 6 mostly stood by themselves, in components under 64 unknowns, which the change never touches. In a real FinFET circuit the leaks tie cells and logic into one component.
**The circuits:** `unseen.py cells=named` and `cells=bare`, `seed=21`, `22` and `23`: latches, memory bits, comparators and Schmitt triggers held inside their hysteresis, 4 to 60 of one kind hung into random logic that drives them and that they drive, for all five families: 60 circuits with a nodeset on both nodes of every cell, 60 with none.
*Done before:* `seed=0` was written, to count its transistors; nothing was run.
**The builds:** main d2595eaf; the form that is offered (60d5d4fa); and beside it the lead's narrow form, which leaves the ties out only where no component of the freed order has a gate that is steered from inside it (chains, trees, logic without feedback).
**The line,** the offered form over main:
1. *Bare:* no cell stands otherwise than main's; C15 tells the same count; where that is not zero the point has main's bits.
2. *Named:* no cell that main decides moves; one that main leaves in the middle stands there or on the side that is named.
3. *Price:* no circuit over **1.05** of main's operating point; as a run in time of 1 ns, its clock switching, no kind and family over **1.005**; and a sweep of a FinFET chain's input, a circuit without a cell, at most **1.005** with what C15's count costs in it.
4. ngspice 47 stands beside every circuit where the two builds differ.
Held: the offer stands. Missed: the narrow form takes its place if it holds 1 to 3 in this same run, and what it loses of section 6's gains is told; else nothing is offered.

**What came of 7, 29 December 2026: *missed in line 3, so the offered form is out*** (`logs/hung-1-named-form.tsv`; the form is `named.patch`). *Held:* 1, the same bits on all 60 bare circuits; 2, one named circuit moved, to the sides that are named. ***Missed:*** `s21_hunglatch_finfet` takes 1.058 of main's operating point bare and 1.112 named, where 1.05 was allowed, and FinFETs 1.008 and 1.019 on the mean: latches closed through transmission gates, which that form sees only at the point, after an attempt in vain.
So the rest of line 3 was not asked of it.

## 8. The narrow form, as it is built (29 December 2026, committed before its runs on seeds that nobody has seen; it decides)

**The form** (`src/analysis/operating_point/ties.zig`): the gates' own ties go only where, without them, no transistor's gate stands in one component with another of its terminals, unless the two are one node; of a device of three terminals or more that has no gate, no two of its terminals. No nodeset is asked and no point looked at, for such a circuit has no cell.
*A first draft of it* read the question off the matrix, where the slope by the source's volt holds the gate's as a part, and took every NAND for a loop: on section 6's circuits it kept chains and lost logic.
**The circuits:** `unseen.py` with `seed=13`, `14` and `15`, 240; `cells=named` and `cells=bare` with `seed=24`, `25` and `26`, 120; and the known ones for what they show of gains.
**The line,** over main d2595eaf:
1. The same bits on every circuit of the 120, and on every one of the 240 whose kind has a cell or a loop (latches, memory, Schmitt triggers, rings, starved rings, amplifiers, references, shifters, comparators).
2. No circuit loses its point; one that moves lies as section 1.4 asks, and stands still for 1 ns where main has none.
3. By kind and by family at most **1.005** of the operating point's instructions, no circuit over 1.05.
4. A sweep of a FinFET chain's input at most **1.005**, and at each of its points main's volts within Newton's bound.
5. The paper's chains at most **0.75**.
Held: it is offered in place of the other. Missed: nothing is offered.

**What came of 8, 29 December 2026: held, in all five lines. It is offered.** Logs: `logs/hung-2.tsv`, `unseen-4.tsv`, `states-unseen-4.txt`, `sweep.tsv`, `look.tsv`, `whole-finfet.tsv`.
1. *Held:* the same bits on all 120, and on all 180 of the kinds with cells or loops, mirrors, transmission gates and circuits behind one resistor beside them.
2. *Held:* none loses its point, two chains have one that had none. The 24 that moved lie within 0.0002 of Newton's bound of a careful point and stand still within 5e-8 V.
3. *Held:* by kind 0.12 to 1.0000, by family 0.37 to 1.0003; no circuit over 1.005. Of known circuits whose order stays, 1.003 at most but for `soi_ring.op`, 1.0073.
4. *Held:* 41 points of the paper's chains of 1,000 and 4,000: 0.053 and 0.052, within 3e-14 V.
5. *Held:* 0.545 and 0.539.
*What the narrow form gives up of section 6's:* of 65 whole runs `sram_1k` alone (0.72); of drawn circuits the amplifiers (0.52 of the operating point). Chains, meshes, adders, trees and logic are all kept.

## For whoever takes the loops (29 December 2026; none of this is tried unless it says so)

The task: one flip-flop of transistors anywhere, and a FinFET design is back on the ladder. Cells decided by their nodesets, the freed order for all that no loop holds, the loops as today.
1. **Where it stood.** `named.patch`, against main d2595eaf, is commit 60d5d4fa whole. It asked before the start whether the deck names each pair of nodes that steer each other, and looked at the point for the rest (C15). Every state was right on 126 circuits with cells and on the 120 of section 7; `sram_1k` 0.72, amplifiers 0.52.
2. **Where it broke.** On price alone: `s21_hunglatch_finfet`, 1.058 of an operating point bare and 1.112 named. A latch closed through a transmission gate has three nodes, q, qb and f, no two of which steer each other; so it was seen at the point only, after a start in vain.
3. **Try first:** see that latch beforehand. Join the nodes that a channel connects (q and f), then ask for two groups that steer each other. That takes the attempt away and leaves the rest of the patch as judged.
4. **Read who steers whom off the terminals,** as `isFedBack` does, not off the matrix: the slope by a source's volt holds the gate's as a part, and every NAND then looks like a loop.
5. **Second, the first rung of `gmin` stepping with the nodesets held.** `startGmin` begins at zero with nothing held. `step-bound.patch` has the piece that holds them again (`given`, `again`). It helps every circuit that climbs, with a loop or without, and moves the answers of decks that ngspice 47 leaves in the middle.
6. **Third, the parts.** Solve in order what no loop holds and what stands before one, and leave the loops and all behind them to Newton. That start is not today's, so bits cannot be the judge there: a loop that begins among solved neighbours may fall to another side than from zero.
7. **The judge that found most:** `unseen.py cells=bare` and `cells=named`, cells hung into logic. Cells by themselves stay under 64 unknowns and never meet the change. Take every nodeset out once: that is what two forms fell on.
8. **Seeds that are used up:** 0 to 15 without `cells=`, 0 and 21 to 26 with it. `cells.py` sets ngspice 47 beside both builds, `whole.py` the bits and the price, `states.py` a careful point and a nanosecond of rest.
9. **What has no cell can still cost:** on 1 leaky circuit in 40 two nodes inside a shut stack swing for the start's ten iterations. More iterations do not settle them, up to 80 tried; halving their steps loses BSIM4's rings (`settle.patch`).
10. **The table over sizes of gates** (`gates.py`) was run with 60d5d4fa. Its circuits are chains and logic without a loop, but it was not run again with the narrow form.
