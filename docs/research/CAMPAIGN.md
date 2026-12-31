# The campaign: every idea gets a measured verdict

The owner's goal (2026-12-22): test all the ideas; then invent more; then write one paper that shows, by category, everything that was tested and why the chosen design is the best.

**The target since 2026-12-22, 10:05: 50x stock ngspice on large circuits**, 3x still the floor on small ones. "Large" is read as 10,000 transistors and more, and extracted layouts; ngspice runs with OpenMP on the same cores. What that asks (arithmetic on measured runs; ngspice's from other hosts, so good to about 1.5x):

**Corrected 22 Dec, 13:45.** The first table here mixed machines: ngspice's 14 to 16 s came from our own slow, loaded host, the new designs' times from modern server cores. A ratio is only quoted from one machine, one turn, against the faster of ngspice's two solvers, which is KLU by 6 to 8x; ngspice's default is Sparse 1.3. On one EPYC 9655P core (research/campaign/matrix):

| Transient | ngspice, KLU, 1 thread: whole; its factor and solve | ngspice, Sparse 1.3 (default) | Allowed for 50x over KLU, 1 thread | Known of our new designs |
|---|---|---|---|---|
| `logic_10k` | 7.2 s; 4.0 | 57 s | 140 ms | held factor: linear part alone 157 ms on one core, about 46 on 8 (priced); blocks: 339 ms on one core, 23 on 16 (priced) |
| `digital_pll`, 4,343 transistors | 3.3 s; 1.7 | 22 s | 65 ms | linear part 383 ms on one core: **6x too slow** |
| `caravel_clocking`, 4,624 | 2.9 s; 1.3 | 18 s | 58 ms | 373 ms: the same |
| `mgmt_protect`, 48,356 | about 2,760 s (5.5 s a system, scaled from 1 ps) | not run | 55 s | linear part 10.1 s |
| `tran_chain_10k` | not run there | | | home host, same turn: 11.7 s against 1.58, 7.4x |

ngspice with OpenMP on 16 cores speeds up its evaluation only: `logic_10k` cannot fall under its 4.0 s of factor and solve, so 50x over 16 threads allows at least 80 ms there.

So the batches on factor and solve weigh as much as steps, and an idea that only helps under 1,000 transistors is second in line.

**Where it stands** (726 ideas): 155 built, 133 discarded after a measurement, 7 ruled out by the owner. **431 are not settled**: 178 never tested, 94 discarded by argument only, 59 planned, 43 hooks, 39 being built, 18 reachable only by a pin. 94 of the 431 change no cost (tests, records, formats): they get a decision, not a benchmark. That leaves **337 to test**; 115 already state the result that would settle them.

## How one idea is settled

Cheapest first; stop at the first answer.

1. **Bound.** From logged counts and the cost model: what is the most it could save on any case? Under 3% everywhere closes it, with the number. A bound counts as measured only when its inputs are logged counts, not estimates.
2. **Prototype.** In the shared testbed (below), on two quiet and two busy circuits and, for matrix ideas, two real layouts. Accuracy against the fine run, never against another idea.
3. **Real cores or a card**, only if the answer depends on them.
4. **In the core**, behind a pin, only for survivors.

Every idea has its kill line committed before its run, in a commit of its own, and it is never edited afterwards: a line that turns out badly chosen is reported as failed, with the reason and the new line beside it. Methods are compared at equal error. Results: `TAKEN`, `DISCARDED` or, where the hardware, the data or the scope is missing, `NOT TESTABLE HERE` with the reason; that last group is listed openly in the paper.

**One testbed, not 337 programs.** `research/testbed/`: one transient, one operating-point and one matrix bench on real BSIM4 and real matrices, with every idea a switch, W = 1 and all switches off equal to ngspice's counts. It starts from `research/window/win.cpp`, which already reproduces them. Runs are scripted, so a verdict can be repeated years later.

**Accuracy (the owner, 2026-12-22, 11:27: be careful with ideas that lose it).** Every idea is put in one class, and the class is in its verdict:

| Class | Meaning | May become |
|---|---|---|
| exact | the same equations solved to rounding, or a system skipped that the new point provably solves | the default |
| no worse | its **added error** stays under the limit below on every case, worst node and time and rms | the default, after the owner agrees |
| worse | over the limit on any one case | never a default; an option the user switches on, or discarded |

**Added error, and why not the total.** A run's error has two parts: the time grid's, large, and that of stopping Newton early, small. The total was the first rule here ("above ngspice's by however little"). It was wrong: ngspice's own steps solved **better** came out up to 3.9% worse, because the two parts happen to cancel (`evaluations` batch, 22 Dec). Chance is not a loss, and a lucky case is not a proof. So:

- *An idea that keeps ngspice's grid* is compared with the converged solution **on that same grid** (Newton to rounding, every device evaluated). That distance is its added error. The limit, on every case: the larger of ngspice's own distance there, and 1% of ngspice's total error against the fine run. Within it, the total cannot rise by more than that share, whatever cancels.
- *An idea that moves the grid* (step rules, integrators, a window that takes other steps) is judged by the total against the fine run, read at every time of the fine run. The fine run is refined until halving its step moves it by under 0.5% of ngspice's error; that figure is the resolution, stated beside the result, and the only allowance.
  **By pairs, not by one run (23 Dec).** Where the grid moves the exact solver itself scatters by up to 6% of ngspice's error when all tolerances move by 0.1%, so one run can pass a bad idea and kill a good one (`mx-whole` was missed by 2.0% that way and met by 0.1%). Both sides run at the same tolerances, `scale=` from 0.999 to 1.001, 240 pairs or more; `research/campaign/matrix/paired.py` gives the mean difference and its standard error from twenty blocks of neighbours. Met: under the limit by two standard errors. Missed: over it by two. Else undecided. Which decks move is asked of `research/campaign/pairs/moves.py`, not of memory.
- Passing ngspice's own convergence test is not a proof: a replay that did so was 1.58x worse on an open amplifier, since ngspice's last updates are usually far smaller than its test asks.

**ngspice is a competitor, not the truth (the owner, 2026-12-22, 12:06).** Once we publish a better point than ngspice does, a check of the difference from ngspice calls the better answer wrong. So:

1. *Truth is a third answer*, never either simulator at its defaults: a closed form where the circuit has one, otherwise a run refined (step and tolerances) until halving again moves it by under a tenth of ngspice's error. It is made twice, by ngspice and by our core, which share neither loop nor solver; it counts only where the two agree to that tenth. Where they do not, the case is marked unresolved and proves nothing for either side.
   Measured the same day (`research/vs-ngspice/truth.py`): ngspice capped at 1/8 ps with Newton solved to 1e-9 and extrapolated to a step of zero is sure to 2 to 8 uV. From it, default ngspice and our core are both 68.747 mV off at worst on `sram_100`, 14.308 on `sampler_100`, 6.608 on `tran_chain_100`. The fine runs used until now (1 ps, tolerances a tenth) are themselves up to 0.8 mV off on `sram_100`.
2. *Both simulators are measured from the truth*, worst node and time, rms, and delay at the threshold: ours over ngspice's, case by case. "More accurate" is said only where the gap is larger than the truth's own uncertainty.
3. *The difference from ngspice stays as a bug detector*, in one mode only: the core publishing ngspice's point on ngspice's grid, where the two must agree to about 1e-9 V. A failure there is a bug in one of them, whatever the errors say.
4. *The two parts of an error are reported apart*: what the steps' lengths cost, and what stopping Newton costs. Publishing the updated point removes nearly all of the second. It does not touch the first, which is the larger, so it alone does not make a run much closer to the truth.

An average hides the case that matters, so averages do not decide a class. An idea over the limit may be tightened until it is under it; its saving is then the one measured there. The built-to-break set, compulsory for every idea: open-loop amplifier, latch near its trip point, stiff supply mesh, a node with 400 quiet devices, a sleeping device that meets a 1 ps edge, floating nodes, the smallest step (`gain` and `attack` in the testbed).

**On a card the cost is another formula.** On a processor, time is work over cores plus the chain. On a card, work is nearly free and whatever waits for something else is not:

`time = set-up + rounds x (launches x latency + levels x latency + work / throughput) + transfers`

So an idea is judged there by how many dependent rounds and levels it leaves, and may spend many times more work to remove one. An idea closed for costing more work on a processor is open again on a card.

**Both paths, or it stays open (the owner, 2026-12-22, 11:29).** No idea is closed on the CPU's verdict alone, nor on the card's. `paths.tsv` holds one line for each closed idea, `cpu` and `card`, each saying how it was judged there (measured, counted, priced from measured rows) with the number and the link, or why the idea cannot exist there. A price from our own card rows is enough to close; a sentence is not. An idea that loses on one path and wins on the other is taken for that path. Ideas closed before this rule on one side only are open on the other: `python3 find.py --half` lists them, and `check.py -b` must be empty before the campaign is called done.

**Batches by cost factor**, so ideas that compete are judged together: steps, iterations, evaluations, time per evaluation, assembly, factor, solve, set-up and memory, cards. After each batch, the survivors are tested **together**: add one, leave one out. Speed-ups are never multiplied on paper.

## Order

1. Testbed (done: `research/testbed/`, equal to ngspice with every switch off). 2. Batches: steps and iterations first (they decide the architecture), then factor and solve on real layouts, then the rest. 3. Round 7, invention, starting from what the campaign showed. 4. The final trial. 5. The paper, let go on 30 December 2026 by the owner's word; its numbers live on in `research/final/`.
