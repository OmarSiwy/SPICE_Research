# The campaign: every idea gets a measured verdict

The owner's goal (2026-12-22): test all the ideas; then invent more; then write one paper that shows, by category, everything that was tested and why the chosen design is the best.

**The target since 2026-12-22, 10:05: 50x stock ngspice on large circuits**, 3x still the floor on small ones. "Large" is read as 10,000 transistors and more, and extracted layouts; ngspice runs with OpenMP on the same cores. What that asks (arithmetic on measured runs; ngspice's from other hosts, so good to about 1.5x):

| Case | ngspice, 1 thread; 16 | Allowed for 50x over 16 threads | Core with kernels, 1 thread | What stands in the way |
|---|---|---|---|---|
| `tran_chain_10k` | 14.3 s; 4.0 | 80 ms, 136 us an iteration | 1.6 s | everything serial: solve, passes and steps. Evaluating all devices on 16 ideal cores is 28 ms by itself, so replay and the window are both needed |
| `tran_post_2k` | 3.2 s; 1.6 | 31 ms, 66 us an iteration | 0.67 s | the same, with less evaluation to spread |
| `logic_10k` | 15.8 s; not measured | 315 ms over one thread | 3.2 s | **the factor**: 286 of 4.5 ms in series are 1.3 s, a cap of 12x over one thread |
| extracted layouts | not run | | not run | the factor: 100 to 1,500 ms each. ngspice's is scalar on a poor ordering, so 50x is most natural here |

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
| exact | the same equations solved to the same tests as ngspice; only the way there differs (a held factor as preconditioner of the exact matrix, skipping a system the new point already solves) | the default |
| no worse | another rule, but on **every** case, at default tolerances, worst node, worst time and rms are at or below ngspice's error against the fine run, and the cases built to break it pass | the default, after the owner agrees |
| worse | above ngspice's error on any one case, by however little | never a default; an option the user switches on, or discarded |

An average hides the case that matters, so averages do not decide a class. An idea in the third class may be tightened until it is in the second; its saving is then the one measured there. The built-to-break set: an open-loop amplifier, a latch near its trip point, a stiff supply mesh, a node with 200 quiet devices, floating nodes, edges of 1 ps, the smallest step.

**On a card the cost is another formula.** On a processor, time is work over cores plus the chain. On a card, work is nearly free and whatever waits for something else is not:

`time = set-up + rounds x (launches x latency + levels x latency + work / throughput) + transfers`

So an idea is judged there by how many dependent rounds and levels it leaves, and may spend many times more work to remove one. An idea closed for costing more work on a processor is open again on a card.

**Both paths, or it stays open (the owner, 2026-12-22, 11:29).** No idea is closed on the CPU's verdict alone, nor on the card's. `paths.tsv` holds one line for each closed idea, `cpu` and `card`, each saying how it was judged there (measured, counted, priced from measured rows) with the number and the link, or why the idea cannot exist there. A price from our own card rows is enough to close; a sentence is not. An idea that loses on one path and wins on the other is taken for that path. Ideas closed before this rule on one side only are open on the other: `python3 find.py --half` lists them, and `check.py -b` must be empty before the campaign is called done.

**Batches by cost factor**, so ideas that compete are judged together: steps, iterations, evaluations, time per evaluation, assembly, factor, solve, set-up and memory, cards. After each batch, the survivors are tested **together**: add one, leave one out. Speed-ups are never multiplied on paper.

## Order

1. Testbed (done: `research/testbed/`, equal to ngspice with every switch off). 2. Batches: steps and iterations first (they decide the architecture), then factor and solve on real layouts, then the rest. 3. Round 7, invention, starting from what the campaign showed. 4. The final trial. 5. The paper (`docs/paper/OUTLINE.md`).
