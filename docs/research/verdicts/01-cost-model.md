# Verdicts: the cost model, and the levers that act on the loop as a whole

Topic file: [01-cost-model.md](../01-cost-model.md). "New costs" below means 76 to 87 ns an evaluation in vector lanes, a 0.9 us barrier at 16 workers, a thin factor and solve of 0.6 us (54 unknowns) to 6 us (1,094), and 16 or more cores.

### r2-LB Lower bounds by class: TAKEN

- **What it is.** State for each problem class the least work, bytes and dependent steps, then judge a method by its distance from it. The bounds: post-layout work is nnz(A) a Newton iteration; time is `steps x iterations` dependent solves; an ensemble's mean costs one pass a sample with a given control variate; an event already bracketed by an accepted step costs no solve.
- **Reasoning.** It turned "is this good" into a number: the incumbent stood 232 to 455 times above nnz(A) on a synthetic mesh, B4 stood 1.68 times above its own floor, plain Monte Carlo 977. The time bound is the one that decides now: depth can be bought only with extra arithmetic.
- **Assumed; does it still hold?** The bounds stand. The conclusion "that purchase is nearly free on a datacenter card and nowhere else" was priced at 900 ns an evaluation on one core. At 76 ns and 16 to 64 cores the purchase is cheap on a CPU too for circuits under a few thousand transistors.
- **Lesson.** A bound of the form `steps x iterations` was written down in round 2 and nobody asked how to break it for nonlinear circuits until the owner did in round 5.
- **Improve or reopen.** The window passed its kill line on 2026-12-22; see [r5w-W](04b-parallel-in-time.md#r5w-w-newton-over-a-window-of-time-steps-taken-building-with-ce-publish).
- **Evidence.** argued bounds, distances measured on prototypes. [round 2 D. Lower bounds](../sources/lead/RESEARCH-challengers-v2.md#d-lower-bounds-and-how-far-each-stack-is-from-them); [round 2 B4](../sources/lead/RESEARCH-challengers-v2.md#b4-iteration-level-multilevel-monte-carlo-on-a-shared-factor-new-estimator-fuses-a4-a5-a14-and-a6s-adjoint).

### r5-floor2 Two iterates a step: the floor of the acceptance rule: TAKEN

- **What it is.** ngspice accepts a point only after a second iterate confirms it, so a run cannot take fewer than two dependent iterations a step.
- **Reasoning.** The quiet cases take 2.06 to 2.55 iterations a step, so any method that only improves Newton's rate can save 3 to 21% there. On the busy set the count is 2.4 to 2.8 (1,185 iterations over 422 attempts on `logic_1k`), so the ceiling is 1.2x to 1.4x. This is why chord, Broyden, Anderson, inexact Newton and nonlinearly preconditioned Newton (ASPIN, RASPEN) were all closed without a run.
- **Assumed; does it still hold?** Holds at any evaluation cost: it is a count. Only three things pass under it: a rule that accepts one iterate, a second iterate that overlaps the next step (pipelining), and many steps iterated together (a window).
- **Improve or reopen.** Count iterations a step on every busy case with the core as it stands. A case above 3.5 would reopen the rate-improving methods.
- **Evidence.** measured counts, argued bound. [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates); [vs-ngspice 8.](../../../research/vs-ngspice/REPORT.md#8-the-step-bounded-on-the-devices-own-charges-docsdecisionsmd-sc1-to-sc3).

### r5s-S5 Skip the fixed costs around small operating points: TAKEN

- **What it is.** Do not rewrite every current after limiting when nothing moved, do not commit device state, and build the pattern on 45 outputs a transistor instead of 142.
- **Reasoning.** `op_chain_100` is a 2 ms run: evaluation 1.42, symbolic 0.60, the rest 0.38. The shift after limiting was 17% of samples although limiting almost never moves a point. The symbolic step was sorting and mapping 142 entries a transistor, not ordering (about 20 of 4,613 samples).
- **Assumed; does it still hold?** Stronger now. With evaluation at a tenth of its old cost the fixed part is most of what is left, and `op_chain_100` is the one case under 3x in the low estimate.
- **Lesson.** `small` first credited ordering with this time; the sampler and the check both corrected it. Attribute by samples before choosing a lever.
- **Improve or reopen.** Kill line: symbolic over 0.2 ms on `op_chain_100`. Branch `start` measured the case at 1.03 ms against ngspice's 2.15 on one worker.
- **Evidence.** prototype, plus core measurements on branch `start`. [r5 small S5](../sources/r5/small/REPORT.md#s5-the-fixed-costs-of-op_chain_100); [r5 check 1. Corrections](../sources/r5/check/REPORT.md#1-corrections-by-what-they-cost-the-plan). Code: PLAN step 2 "Set-up"; `src/device/kernel/library.zig` (`shift`), `src/device/technique/charge_flux_mna.zig`.

**2026-12-22, campaign (machine).** Take. Unchanged. Of `op_chain_10k`'s cold run the symbolic step is 55%. [report](../../../research/campaign/machine/REPORT.md)

### r5s-S6 Lockstep team: DISCARDED

**Settled 2026-12-22 (check): `closed: measured`.** Lanes disagreed (device: never tested). 1.07x at 8 workers on real cores.

- **What it is.** Every worker evaluates its share, meets once, then assembles and solves the same small system on its own copy, so nothing is broadcast and an iteration has one meeting instead of two.
- **Reasoning.** On real cores it gained 7% over fork and join at 8 workers on an EPYC and lost a third at 16 on an Intel host. The check then showed that `tran_chain_100` with replay and the kernel takes 1.72 ms on one core, so no team is needed there.
- **Assumed; does it still hold?** Holds. The stand-in device cost 740 ns, nine times the new kernel, which flattered every team shape: at 76 ns the work to share is nine times smaller.
- **Lesson.** A synchronisation idea must be timed with the evaluation cost it will meet in the core.
- **Improve or reopen.** A circuit of 300 to 1,000 busy transistors, where an iteration is 25 to 90 us: re-time with the kernel. Dead unless one meeting beats two by 15%.
- **Evidence.** measured on rented cores. [r5 small S6](../sources/r5/small/REPORT.md#s6-the-lockstep-team); [r5 modal-batch Kill lines](../sources/r5/modal-batch/REPORT.md#kill-lines); [r5 check 7. Interactions](../sources/r5/check/REPORT.md#7-interactions).

### r5s-D1 Straight-line code generated for one circuit: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, counted and measured: an index is 0.6% of a product's bytes with 28 steps side by side, and a driver needs 503 to 588 ms to compile one kernel from PTX.

- **What it is.** Compile the factor and solve of this circuit's pattern into branch-free machine code.
- **Reasoning.** At 50 unknowns it takes 0.15 us against a flat tape's 0.52, saving 0.2 ms of the run for 0.4 s of compiling. At 1,092 unknowns the code is 286 kB, outgrows the instruction cache and is no faster than the lane tape (5.90 against 5.96 us).
- **Assumed; does it still hold?** Holds for one short run. It fails only by its fixed cost, so it is a question of run length: 0.37 us an iteration repays 0.4 s after about 1.1 million iterations, and a copy-and-patch compiler, reported about 100 times faster than LLVM, after about 10,000. A long oscillator run or a large ensemble of a small circuit passes that.
- **Improve or reopen.** Copy-and-patch on a 50-unknown circuit with 100,000 iterations. Kill line: under 10% of the run saved with the kernel and replay in place.
- **Evidence.** prototype. [r5 small 5. Compiling](../sources/r5/small/REPORT.md#5-compiling-the-circuit-question-2).

### r5s-D2 SIMD across transistors in small transients: OPEN: re-judge

**2026-12-22, campaign, both paths.** The CPU's side was closed on VerA's branching code and reopened by the straight-line kernel, which does what this asks for (95 to 112 ns against 740, plan item 1A). On a card the same kernel gives every transistor a thread: 0.555 ns each at 163,840 on an H100, 0.912 on an A100, measured. Taken on both, under R5-K1's name; nothing is left to test here.

- **What it is.** Evaluate 4 or 8 transistors of one circuit per vector call.
- **Reasoning.** Closed because the transistors left awake after replay sit in different regions, and VerA's batches rerun when points disagree: widths 4 and 8 were no faster than 1.
- **Assumed; does it still hold?** Does not hold. The straight-line kernel has no branches, so mixed regions cost nothing, and the check measured pending lists filling 78 to 90% of eight lanes: 95 to 112 ns an evaluation with gather and scatter against 740. It is taken as plan item 1A with 1C.
- **Lesson.** "SIMD does not pay here" was a fact about one code generator, not about the circuit.
- **Improve or reopen.** Nothing to reopen; the kill line is plan item 1A's.
- **Evidence.** prototype, superseded by a later prototype. [r5 small 3. Candidates](../sources/r5/small/REPORT.md#3-candidates); [r5 check 7. Interactions](../sources/r5/check/REPORT.md#7-interactions). Code: PLAN 1A.

### r5s-D3 Eight-wide groups that mix regions of VerA's code: DISCARDED

**2026-12-22, campaign, both paths.** On a card: cannot exist there: it reruns lanes that disagree on a branch, and the kernel has no branch.

- **What it is.** Fill a vector with transistors of any region and rerun the ones that disagree with the first.
- **Reasoning.** 16.5 ms against 13.2 with the odd ones run alone.
- **Assumed; does it still hold?** Moot: the kernel has no region to agree on.
- **Improve or reopen.** None; it returns only for a model that cannot be if-converted.
- **Evidence.** prototype. [r5 small 3. Candidates](../sources/r5/small/REPORT.md#3-candidates).

### r5s-D8 Colouring stamps so that threads can write the matrix directly: DISCARDED

**Campaign, 2026-12-22 (batch `card`): on a card too.** The pull is 1.6% of a loop there and a colour costs a launch: [ES-CB](08a-gpu-runtime-and-evaluation.md#es-cb-colour-the-instances-to-stamp-without-atomics-discarded).

- **What it is.** Colour the graph of transistors that share an entry and stamp one colour at a time in parallel.
- **Reasoning.** Assembly is 0.24 us an iteration at 100 transistors once outputs are rooted. Pull assembly already gives a fixed order without atomics.
- **Assumed; does it still hold?** Holds: the time it could save is below one barrier.
- **Improve or reopen.** Only if pull assembly shows over 10% of an iteration at 10,000 transistors and 16 workers.
- **Evidence.** argued from a measured cost. [r5 small 3. Candidates](../sources/r5/small/REPORT.md#3-candidates); [round 1 A13](../sources/lead/RESEARCH-challengers.md#a13-pull-style-assembly-from-a-contribution-map).

**2026-12-22, campaign (machine).** Discard. 18 and 68 colours at 10,000 (count). Processor: closed, counted: as ES-colour. Card: closed, priced: as ES-colour. [report](../../../research/campaign/machine/REPORT.md)

### r5s-D9 Asynchronous Newton: DISCARDED

- **What it is.** Workers update shared voltages without waiting for each other, as stochastic gradient codes do.
- **Reasoning.** The answer would depend on timing, which breaks the rule that one worker equals many.
- **Assumed; does it still hold?** The rule holds, so the discard does. The speed was never estimated.
- **Improve or reopen.** A deterministic relative exists: Jacobi over blocks with a fixed schedule (see [cA11-WR](04b-parallel-in-time.md#ca11-wr-waveform-relaxation-taken)). That one is worth a count; this one is not.
- **Evidence.** argued. [r5 small 3. Candidates](../sources/r5/small/REPORT.md#3-candidates).

**2026-12-22, campaign (machine).** Discard. The answer would depend on timing. Its deterministic relative is what `ci-relax` does. [report](../../../research/campaign/machine/REPORT.md)

### r5s-D10 Topology cache on disk: TAKEN (the order alone, for thick circuits run again)

**2026-12-22, campaign, both paths.** Judged after the set-up was cut (D-A3s, the supply's walk, one ordering a trial). What is left: 10.6 ms on a chain of 10,000 transistors, 143 at 100,000, 13.5 on SRAM, 56 on logic, 8.7% of its run now that the factor is held. On logic the two orders take 25 ms, counting them about 6, and what is built on them 5. An order is a permutation: a wrong or stale file is seen by a check of 5,000 numbers and can cost time but never an answer, and with the pattern's hash in front the bits are those of the order computed here. Keeping whole tables would save the rest too, but needs a check against the netlist and megabytes. A process that stays keeps all of it already (r5s-D11, `run.Memory`). [parts](../../../research/campaign/last/logs/parts-once.txt).

- **What it is.** Keep the ordering and pattern of a netlist between runs.
- **Reasoning.** It would save about 0.1 ms after S5, less the cost of reading the file.
- **Assumed; does it still hold?** Holds for the 13 cases. It was priced on 54 unknowns. A post-layout design with a dissection ordering spends seconds there, and corner runs repeat it.
- **Improve or reopen.** Time the symbolic step of a 100,000-unknown design. Worth building if it exceeds 5% of a run that is repeated.
- **Evidence.** argued. [r5 small 3. Candidates](../sources/r5/small/REPORT.md#3-candidates).

**2026-12-22, campaign (machine).** Not now. The symbolic step is 3 to 6% of a one-thread run at 10,000 transistors, 35% on `tran_chain_100k` (in core, runners). Open again: at 50x its 25 to 120 ms are a third to all of what is allowed. First make the step cheaper; then a cache for repeated runs of one netlist. [report](../../../research/campaign/machine/REPORT.md)

### r5s-D11 Warm process: TAKEN (planned, for cards)

**Campaign, 2026-12-22 (batch `card`): won on a card.** What a second run in one process saves there is not 0.35 ms but the driver's start: 260 ms on an H100, 152 on an A100 (measured, [run 1](../../../research/campaign/card/kernel/run1.txt)), about ten and five times the priced loop of `logic_10k`. At those prices 50x over one ngspice thread (140 ms) needs three runs a process on an H100 and two on an A100. **Taken for cards**; on a processor the arena is still enough.

- **What it is.** Keep one process alive so that page faults and allocations are paid once.
- **Reasoning.** A first run costs about 0.35 ms more than a repeat. The comparison starts a process a run, so it cannot count.
- **Assumed; does it still hold?** Holds for the comparison. For a user who runs corners in a session it is a real 0.35 ms, and the arena kept between batches (PLAN step 2) captures it.
- **Improve or reopen.** Taken through the arena; nothing else to do.
- **Evidence.** prototype. [r5 small 3. Candidates](../sources/r5/small/REPORT.md#3-candidates). Code: PLAN step 2 "Memory".

**2026-12-28, research path "small".** Priced again for a processor, as a server that a script calls: it would save the start, 1.0 ms of a run today and about 0.5 after [small-start](#small-start-the-start-without-what-a-small-deck-never-uses-taken). It serves only a script that starts the command thousands of times for circuits of milliseconds, and such a script's own start of a process costs as much; `.step`, Monte Carlo, `.optimize` and the library already run many points in one process. Not worth it on a processor. The card's verdict stands.

### cx-batch The batch dimension test: TAKEN

- **What it is.** Before choosing hardware, name the dimension along which the same arithmetic repeats: devices, time samples, frequencies, parameter sets, circuit copies.
- **Reasoning.** It ranks analyses for a card: ensembles and frequency sweeps, then harmonic balance, then explicit grid methods; one transient last, because "time is sequential".
- **Assumed; does it still hold?** The test holds; the last line of the ranking is what the window study questions. A window makes time steps a batch dimension of the nonlinear transient.
- **Lesson.** The file states "Newton iterations cannot be parallelised" and "a GPU accelerates the inside of a step, not the sequence" as facts. They are true of one formulation of the loop.
- **Improve or reopen.** Re-rank after r5/window reports.
- **Evidence.** argued. [collection complexity 2.1 Principles](../sources/collection/complexity/01-cpu-and-gpu-complexity.md#21-principles); [collection complexity 2.4 Ranking](../sources/collection/complexity/01-cpu-and-gpu-complexity.md#24-ranking). Code: `src/session/sched/` forms the batches.

### fid-W The work list of the fidelity audit (W0 to W14): TAKEN

- **What it is.** Fifteen items that turn what `main` had built into what the research chose, each with an oracle.
- **Reasoning.** Superseded item by item by round 5: W0 parity landed; W1 became plan 1B; W3 and W5 plan step 4; W7 the memo; W11 plan 1A; W12 plan step 5; W2, W9 and W10 plan step 2.
- **Assumed; does it still hold?** Its 16-core figures assumed 14x evaluation scaling and 900 ns an evaluation; use the check's table instead.
- **Lesson.** The audit found that items had been simplified while being ported (one stage of a two-stage factor kernel, a partitioner weaker than the one measured) and nobody had noticed for a round.
- **Improve or reopen.** None: follow the plan.
- **Evidence.** model. [FIDELITY 3. Ordered work list](../sources/lead/FIDELITY.md#3-ordered-work-list); [r5 check 8. Combined](../sources/r5/check/REPORT.md#8-combined-estimate-16-cores-against-stock-ngspice-at-16-threads). Code: PLAN steps 0 to 5.

**2026-12-22, campaign (machine).** Take. A work list, superseded item by item; it closes with the items. [report](../../../research/campaign/machine/REPORT.md)

### forecast-awake A replayed run priced by the share of its transistors that is awake: TAKEN

- **What it is.** The calibration runs its reference chain, in which one edge travels and 98% sleep, and as many inverters in short rows that switch at once. Every stage's price lies on the line between the two, at the share of transistors awake: the log's, or an assumed 0.3.
- **Reasoning.** From 1,000 transistors on the reference replays too, so its price stood for a sleeping circuit; circuits of `kinds` are 12% to 61% awake and were told half their time on one thread.
- **What failed.** Its line. Of thirty decks no one had looked at, 29 of 60 tellings came within 1.5 times where 54 were asked. Their steps and iterations are not those of our kinds, and the price of an older model is that of its default card. Chains with one edge are told 2.3 to 2.7 times too long, for they are 1% awake.
- **Improve or reopen.** Price the user's own card at set-up; tell the time again once the run has gone for a second.
- **Evidence.** measured on a quiet machine, 2026-12-24. [DECISIONS FC14](../../DECISIONS.md), `research/forecast/logs/first-day-*.jsonl`, `research/forecast/first_day.py`.

### forecast-progress The time told again after the first second, from the run's own progress: OPEN

- **What it is.** One line more on standard error, once: how much of the simulated time is done, and so how long the rest will take.
- **Reasoning.** What a circuit will ask of the step control cannot be read off its netlist: four of thirty unseen decks took 3 to 9 times the iterations told. After a second the run has shown it.
- **What it costs.** A look at the clock where a step is accepted, some 25 ns, or every 256th step.
- **Assumed.** That a second of the run is like the rest of it. A circuit that starts quietly and gets busy breaks that.
- **Evidence.** none measured.

### small-start The start without what a small deck never uses: TAKEN

- **What it is.** Four things every run does for nothing. Zig keeps a signal stack of 256 KB in each thread's own storage, which the loader zeroes: 63 first touches a thread. The reader's allocator maps and unmaps 64 KB for every size of piece it meets, 38 pairs for a deck of 16 lines. `libm` is opened for `pow`. And the first block of a run's memory is a huge page.
- **Result, 28 December 2026, a patch of 71 lines.** 56 small circuits 0.40 ms faster by the least, 0.50 by the median of 41 pairs; `jfet_preamp.op` 1,974 to 1,424 us; the same bytes; `logic_1k`, `op_chain_10k`, `tran_chain_10k` and `logic_10k` at 1.000 of their instructions. Its line (0.25 ms, none over 1.005) holds.
- **Built, 28 December 2026** ([KM9](../../DECISIONS.md)), without two of its words. The small first block is out: with [KM8](../../DECISIONS.md) on main it cost 40 to 94 us in the mean of 55 small circuits at 16 to 128 pages (`first_block.py`), for a huge page at hand costs 37 us and a small one 1.37. And VerA's `pow` is out, one result of 1,300 off glibc's; `libm` is opened by the first power. What stayed: 0.31 ms by the least, 0.46 by the median of 56 circuits (`logs/start-built.txt`).
- **What it assumed.** That nobody reads a stack trace from a signal handler that ran out of stack. A build without safety has no such handler, so nothing is lost; the tests' programs keep it.
- **What it brings.** Alone 5 of the 81 counted circuits under 3 pass it, timed bare; with small-flat 25.
- **Evidence.** [small](../../../research/small/README.md), `start.patch`, `logs/start-pairs.txt`.

### small-static The command without the C library: OPEN

- **What it is.** After [small-start](#small-start-the-start-without-what-a-small-deck-never-uses-taken) the largest piece left of the start is the loader with the C library: 230 us of an empty program's 365.
- **What it costs.** Either a second program, for one binary holds all five commands and `circuit-core` needs the card's driver; or the driver opened by a helper process. The first is a line in `build.zig` and 100 s of LLVM in every release build.
- **Kill line.** Under 0.15 ms on `jfet_preamp.op`, bare, 60 pairs, over small-start.
- **Evidence.** [small](../../../research/small/README.md).
