# Verdicts: threads, barriers, ownership

How work reaches the cores. Topic: [11-cpu-architecture.md](../11-cpu-architecture.md). Ledger: [ideas.tsv](../ideas.tsv).

Prices today: a BSIM4 evaluation 76 to 87 ns (prototype and VerA fork; 80.5 on Zen 4), a barrier 0.90 µs at 16 workers (real cores). Earlier verdicts often used 900 ns and 20 µs. `OPEN: re-judge` marks a discard those prices may undo. "Argued here" marks arithmetic of this file, not of a source.

### r5-run-R1 One parallel region per analysis (phased SPMD): TAKEN

- **What it is.** Every worker enters once, owns devices and rows, and meets the others at barriers. An iteration: evaluate own devices; barrier; assemble own rows, reading a neighbour's cells at borders in the fixed order; barrier; worker 0 factors and solves; barrier; update and test own rows. Parts are fixed at 16, not the worker count, so the bytes cannot depend on it. Two-level barrier: one arrival line a worker, a leader per 8, one release word a group.
- **Reasoning.** Today each batch is a fork and join of 11 to 29 µs, and evaluation on `tran_chain_100` scales 1.0x. The barrier itself is settled: 0.90 µs at 16 workers on two CPU models, p90 under 1.03 (measured, kill line 1.0). The loop is not: 4.71x and 5.71x on `tran_chain_100` against a line of 5.9x, 6.18x and 5.89x on `tran_post_200` against 5x, and the emulator's own check failed because its "today" model forked where the core does not. Every figure of the emulator uses about 800 ns a device.

  Re-priced at 80 ns (argued here): 100 devices are 8 µs on one core; at 16 workers 0.5 µs of work and three barriers of 0.9. The barrier becomes the cost. The BSIM4 kernel on spinning threads measured exactly that balance: 8.48 to 2.06 µs at 100 devices (4.1x), 16.4 to 2.24 at 200 (7.3x), 81 to 12.1 at 1,000 (6.7x).
- **What it assumed.** Virtual machines with 32 vCPUs acting as cores; devices at 740 to 980 ns.
- **Lesson.** An emulator must reproduce today's measurement before its predictions count. It did not, and the rule was honoured.
- **What would improve or reopen it.** Rerun K2 in one container with the real kernel's cost and with fewer meetings (r5-S6). Kill: 1 and N workers differ in a byte, or under 3x on 1,000 awake devices at 16.
- **Evidence.** [r5 runtime, 4. How](../sources/r5/runtime/REPORT.md#4-how-to-build-the-survivors), [r5 real-core batch, Kill lines](../sources/r5/modal-batch/REPORT.md#kill-lines), [r5 real-core batch, The BSIM4 kernel](../sources/r5/modal-batch/REPORT.md#the-bsim4-kernel-us-an-iterate-epyc-median), [r5 check, 9. What](../sources/r5/check/REPORT.md#9-what-the-plan-should-not-rely-on); example [`phased_spmd.c`](../examples/phased_spmd.c).
- **Best number.** 4.7 to 6.2x at 16 cores (prototype, check failed). **Where:** PLAN 1B; `src/base/exec/pool.zig` still forks.

**2026-12-22, campaign (machine).** Take. Needs 16 cores: modal-wanted.tsv. [report](../../../research/campaign/machine/REPORT.md)

### adm-awake Admit threads by awake devices, not by circuit size: OPEN

**2026-12-28, in the core, ALONE: prototype first.** Circuits of 10,000 transistors all get eight workers here. Over four that is 0.70 of the loop with 80% awake, 0.91 on rings (30%), 1.03 on a memory (40%), 1.14 on a chain (1%), 1.24 on logic (12%). The better count of the two would take 0.93 of today's time on the mean of the five. Only the evaluation gains past one third-level cache. Dead over 0.96 with a rule that reads the awake of the steps before. [threads](../../../research/tran/logs/threads-2.txt)

**2026-12-22, campaign, both paths.** Waits for run 5 of PRIORITY.md. Skipping is taken now (ce-budget), so the pending list is what candidate A shares out, and the threshold in awake devices is that run's first question. Kill as written: under 1.5x at 8 workers on 100 awake devices.

- **What it is.** Start workers when the pending list's work exceeds the barriers' cost. Work an iteration = pending count x 80 ns + rows x their cost. Use p workers only while work / p is several times the barrier.
- **Reasoning.** PLAN keeps circuits under about 1,000 devices on one worker. That number comes from quiet circuits after replay: 29 devices awake need 1.7 ms on one core and 1.4 on 16. A busy 200-device circuit has 200 awake, and there the kernel alone measured 7.3x at 16 threads. So the right quantity is the pending count, which is known before each evaluation. Break-even: two workers save half the work, so 1.8 µs of meetings needs about 45 awake devices (argued here).

  The count changes from iterate to iterate, so workers must stay in the region and the decision must be how many of them take work. It must not depend on time, or bytes would.
- **What it assumed.** Quiet circuits stand for all circuits.
- **Lesson.** A threshold in devices was written down where its evidence was in devices awake.
- **What would improve or reopen it.** `logic_100` and `ring_100` of the busy set with the kernel, 1 against 4 and 8 spinning workers, pending count logged. Kill under 1.5x at 8 workers on 100 awake devices.
- **Evidence.** [r5 check, 7. Interactions](../sources/r5/check/REPORT.md#7-interactions), [PLAN, Step 1](../sources/lead/PLAN.md#step-1-the-three-that-move-everything) (1B), [r5 real-core batch, The BSIM4 kernel](../sources/r5/modal-batch/REPORT.md#the-bsim4-kernel-us-an-iterate-epyc-median).
- **Best number.** 7.3x on 200 awake devices at 16 threads (kernel alone, measured). **Where:** PLAN 1B's rule contradicts it.

**2026-12-22, campaign (machine).** Not now. NOT TESTABLE HERE without 8 to 16 real cores: modal-wanted.tsv. [report](../../../research/campaign/machine/REPORT.md)

### r5-run-R2 Chunks of n/p in whole vectors, priced in microseconds: TAKEN

- **What it is.** Cut a batch by the time a chunk takes, not by a constant. `ceil(n/p)` rounded to 8, both cards in one phase.
- **Reasoning.** 57 elements, 8,192 outputs / 142, is why 100 transistors never used a helper. Branch `vera` keeps the constant 8,192 with 24 outputs, so a chunk grows to 336 elements, about 28 µs of kernel work (read in the code, arithmetic here). A batch of 1,000 then gives 3 chunks and at most 3 workers. The constant was chosen against a wake of 20 µs; at a barrier of 0.9 µs a chunk should be 3 to 5 µs, 40 to 64 elements.
- **What it assumed.** Two eras' constants multiply: outputs a chunk, and a sleeping pool.
- **Lesson.** A constant derived from the slow kernel and the slow pool survived both. `FIDELITY` W1 and the loop audit F6 both asked for microseconds.
- **What would improve or reopen it.** Fix with 1B. Test: chunk count for 1,000 BSIM4 at least the worker count.
- **Evidence.** [r5 runtime, 2. Candidates](../sources/r5/runtime/REPORT.md#2-candidates), [r5 loop audit, 5. Fails](../sources/r5/audit-loops/REPORT.md#5-fails-by-cost) (F6), [multicore, 3. The core](../../../research/multicore/REPORT.md#3-the-core-as-built-from-the-archive-r2); code: `src/device/kernel/library.zig` `elementsPerChunk`.
- **Best number.** ceiling 1x, 2x and 9x by the 57-element chunk (count). **Where:** PLAN 1B; not changed on branch `vera`.

**2026-12-22, campaign (machine).** Take. A library chunk is 424 transistors, so 1,000 still give at most 3 chunks. [report](../../../research/campaign/machine/REPORT.md)

### r5-run-R3 The worker that evaluates also assembles: TAKEN

- **What it is.** Staged cells never change core. Rows and devices share an owner; only borders are read across.
- **Reasoning.** Serial assembly pulled 17,750 lines from 16 cores: 65 ms became 140 on `tran_chain_1k` at 16 workers (measured), about 7 ns a line. ESpice lost 18% of its cycles the same way. With 24 columns the lines fall to 3,000, so the loss shrinks sixfold even without R3.
- **What it assumed.** 142 columns. Under K1 and source elimination assembly is under 1% on small circuits; R3 matters from about 1,000 devices.
- **Lesson.** The brief of 2026-12-19 already required it ("a staging cell is written and reduced by one worker") and the code did not do it.
- **What would improve or reopen it.** Part of 1B.
- **Evidence.** [r5 runtime, 3. The questions](../sources/r5/runtime/REPORT.md#3-the-questions), [build brief, 4.3](../sources/lead/circuit-core-build-prompt.md#43-kernels-and-the-execution-layer), [multicore, 3. The core](../../../research/multicore/REPORT.md#3-the-core-as-built-from-the-archive-r2), [ESpice 04, C7 One](../sources/espice/04-levers-cpu.md#c7-one-reduce-pass-that-also-forms-a).
- **Best number.** 75 of 577 ms at 16 workers (measured). **Where:** PLAN 1B; missing.

**2026-12-22, campaign (machine).** Take. Needs 16 cores. [report](../../../research/campaign/machine/REPORT.md)

### r5-run-R9 Spin, then yield: TAKEN

- **What it is.** Helpers spin for a bounded time; when threads outnumber CPUs they yield. Count allowed CPUs from the affinity mask and the cgroup quota. If workers exceed them, yield from the start. Otherwise spin up to 50 µs, then park.
- **Reasoning.** Three threads on two CPUs: 8 ms a barrier spinning, 3.5 µs yielding. 16 threads on 8 CPUs: 5.6 to 20 ms against 4 to 28 µs (real cores). Spin-then-park costs 0.97 to 1.19 µs at 16, over the 1 µs line; pure spin 0.90.

  Spinning had been built and removed (A2): on two vCPUs of one core a 22 µs spin gave 0.93 µs a run against 22.6, but the bench gained nothing, so it was reverted. The microbenchmark was right for real cores.
- **What it assumed.** A2 was judged on a host whose two CPUs share a core, where a spinning helper steals from the worker.
- **Lesson.** A verdict from the wrong machine. The decision log did say "on this host"; the plan forgot the qualifier for a round.
- **What would improve or reopen it.** The 50 µs is a choice, not a measurement. Measure run times with neighbours stealing CPU.
- **Evidence.** [r5 runtime, 3. The questions](../sources/r5/runtime/REPORT.md#3-the-questions), [r5 real-core batch, Kill lines](../sources/r5/modal-batch/REPORT.md#kill-lines) (K1, K5), [BENCH, 18.3](../../BENCH.md#183-item-5-the-pools-wake-decisions-a2-measured-reverted).
- **Best number.** 0.90 µs a barrier at 16 workers (measured). **Where:** PLAN 1B; `pool.zig` parks at once.
- **More pauses before the first yield** (Ryzen 9 3950X, whole runs, same bytes, 13 pairs a circuit or more). For the 32 of TM1, 128 gave 0.986 on four workers (`digital_pll` 0.981, `logic_10k` 0.991, `tran_chain_10k` 0.985) and 0.993 on two; 512 gave 0.991 and 0.982. Nearly every median is under 1 and nearly every upper quartile over it, so a gain near 1% is likely and not shown. Kept at 32: the pauses are what a crowded machine pays, and nobody measured that side.

**2026-12-22, campaign (machine).** Take. Unchanged. [report](../../../research/campaign/machine/REPORT.md)

### r5-jump Detect a descheduled spinner by its clock: DISCARDED (sleeping after 2 us is 3 times better and needs no clock)

**2026-12-22, campaign, both paths.** Run on a 4-processor runner, three turns. The jump is seen (6 to 9 times a run) and helps, but a plain rule does better: pause for 2 us, then sleep on the barrier's word. Shared, it is 3 times faster than the jump; alone it costs about 0.1 us a barrier. **For the awake team:** a pure spinner loses 60 to 300 times as soon as another program takes one processor, so the rule belongs in it from the start. [times](../../../research/campaign/last/logs/jump.txt).

- **What it is.** A jump of more than 20 µs between two pauses means the CPU was taken; switch the pool to yield. Read the time stamp every 32 pauses; count jumps in a window.
- **Reasoning.** Argued as the way to catch oversubscription the affinity mask does not show. Never run.
- **What it assumed.** Shared hosts.
- **What would improve or reopen it.** Two processes of 16 threads on 16 CPUs: time a barrier with and without. Kill if yield alone after 2 µs does as well.
- **Evidence.** [r5 runtime, 3. The questions](../sources/r5/runtime/REPORT.md#3-the-questions).
- **Best number.** none. **Where:** none.

**2026-12-22, campaign (machine).** Not now. A guard for shared hosts; only after the spinning team exists. [report](../../../research/campaign/machine/REPORT.md)

### r5-F7 Wake only the helpers that have work: TAKEN

- **What it is.** A run of 2 chunks should not wait for 31 threads. `pool.run` wakes and awaits every helper. `pending`, `generation` and the task share one cache line that all write.
- **Reasoning.** 21.5 against 10.9 µs for two chunks in pools of 16 and 2. `tran_post_200` ran its evaluation at x0.8 on 16 workers.
- **What it assumed.** Futex pool. In a spinning region every worker is present anyway, so 1B replaces it.
- **Lesson.** More workers made it slower, and the cause sat in 20 lines of the pool.
- **What would improve or reopen it.** None after 1B.
- **Evidence.** [r5 loop audit, 5. Fails](../sources/r5/audit-loops/REPORT.md#5-fails-by-cost) (F7), [multicore, 6. The pool](../../../research/multicore/REPORT.md#6-the-pool).
- **Best number.** 21.5 to 10.9 µs a run (measured). **Where:** PLAN 1B; `src/base/exec/pool.zig` unchanged.

**2026-12-22, campaign (machine).** Take. Only until 1B replaces the pool. If 1B is not in the trial, it is 20 lines and pays 10 us a run. [report](../../../research/campaign/machine/REPORT.md)

### r5-run-R6 Partitioned region: one fan-in, one fan-out: OPEN

**2026-12-22, campaign, both paths.** Repriced. With cheap devices the serial rest binds sooner: 16 workers leave about 5% of today's time of `tran_post_2k` in the shared parts and 15% on one core. For wires its cut is what r5-S13 does to the sweep of a large layout, brought to thin circuits and joined with the loop's own parts, so candidate A's 16-core run should time both on one thin circuit. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Cut the thin circuit into 16 parts, eliminate interiors in parallel, solve the separators on one worker. Nested dissection with 16 leaves plus R1's loop: evaluation, assembly and interior elimination in one phase, a 16-row root, back substitution in the next.
- **Reasoning.** Over R1 it showed 1.50x and 1.99x (Intel), 1.47x and 1.92x (EPYC) on `tran_post_200` and `_2k`, past its line of 1.15, but in the emulator whose check failed. PLAN then closed splitting thin factors, on S2's result (4.6x at 16 against a line of 5).

  `OPEN: re-judge.` The emulator charged 740 to 980 ns a device. At 80 ns the rows carry most of the work on a post-layout circuit, so the share R6 parallelises grows. And it removes a dependence, which is the owner's question. It does nothing for a circuit whose one-core iteration is 6 µs.
- **What it assumed.** Dear devices; 13 cases of at most 11,000 rows.
- **Lesson.** It died with a neighbour: S2's kill line was about the factor alone.
- **What would improve or reopen it.** Rerun `runtime_bench.c newton` with the kernel's cost and S1's row cost on 11,000 and 110,000 rows. Kill under 1.3x over R1 at 16. Patent flag first: US 8,543,360 (node tearing, master and slaves) was read in summary only.
- **Evidence.** [r5 runtime, 2. Candidates](../sources/r5/runtime/REPORT.md#2-candidates), [r5 runtime, 4. How](../sources/r5/runtime/REPORT.md#4-how-to-build-the-survivors), [r5 real-core batch, Kill lines](../sources/r5/modal-batch/REPORT.md#kill-lines), [PLAN, Not built](../sources/lead/PLAN.md#not-built-and-why).
- **Best number.** 1.47 to 1.99x over R1 (prototype, check failed). **Where:** none.

### r5-run-R12 Tree-parallel factor on the present order: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, proved: an elimination without fill of a path of n nodes is at least n/2 deep, on any machine.

- **What it is.** Level-schedule the elimination tree of a chain. Independent subtrees on different workers.
- **Reasoning.** Minimum degree gives a chain no fill (1 pair a column). An elimination without fill must always remove an end of a path, so its tree is at least n/2 deep: two workers at most. A proof with counts, not a timing; no price changes it. ESpice's 1.7 to 2.6x a refactor came from circuits with branches.
- **What it assumed.** Path-like matrices. Trees with many branches are not covered.
- **Lesson.** A clean death: a bound, before any code.
- **What would improve or reopen it.** With another ordering only (r5-run-R6), at 3 to 4x the pairs.
- **Evidence.** [r5 runtime, 2. Candidates](../sources/r5/runtime/REPORT.md#2-candidates), [ESpice 01, Facts](../sources/espice/01-hot-path.md#facts-a-change-must-respect).
- **Best number.** at most 2x (proved). **Where:** none.

### r5-run-R13 Work stealing: OPEN

**2026-12-22, campaign, both paths.** Waits for run 5 of PRIORITY.md with adm-awake: the same list, shared out equally or by owner.

- **What it is.** Idle workers take tasks from busy ones. A deque a worker, reduced in a fixed order so that bytes hold.
- **Reasoning.** Discarded because the graph is known at the symbolic step, tasks are 2 to 60 µs, and stealing moves data off its owner.

  `OPEN: re-judge.` The first premise fell with replay. Which devices are awake is decided each iterate, and a wave front is contiguous, so under fixed ownership it falls to one worker: the check counted 16 owners needing 1.4 ms where one core needs 1.7. Tasks are now 0.6 µs (one vector group), near a steal's cost of two line transfers, 0.2 to 0.5 µs.
- **What it assumed.** Every device evaluated in every iterate.
- **Lesson.** Two decisions of one round (replay, fixed ownership) undo each other, and the discard was not reread.
- **What would improve or reopen it.** Not stealing but re-dealing: after the test phase a prefix sum of pending counts gives each worker an equal, deterministic share of the list. Compare fixed owners, re-dealt lists and one worker on `tran_chain_10k` and `logic_1k`. Kill under 1.3x over fixed owners at 16.
- **Evidence.** [r5 runtime, 2. Candidates](../sources/r5/runtime/REPORT.md#2-candidates) (R13), [r5 check, 7. Interactions](../sources/r5/check/REPORT.md#7-interactions).
- **Best number.** none. **Where:** none.

**2026-12-22, campaign (machine).** Not now. NOT TESTABLE HERE without 16 cores. As re-dealing the pending list, not stealing. [report](../../../research/campaign/machine/REPORT.md)

### r5-run-R14 Hardware wait instructions: DISCARDED

- **What it is.** `umwait`, `tpause`, `monitorx` in place of `pause`. Sleep lightly on a cache line until it changes.
- **Reasoning.** Neither virtual machine exposes the instructions. Not judged on bare metal, where they could replace spinning with less power and heat, and free a sibling thread.
- **What it assumed.** Rented guests. The owner's desktop is not a guest.
- **What would improve or reopen it.** On bare metal run `rb barrier 16`: the code path exists. Take it at under 1.0 µs.
- **Evidence.** [r5 runtime, 2. Candidates](../sources/r5/runtime/REPORT.md#2-candidates) (R14), [r5 real-core batch, Host](../sources/r5/modal-batch/REPORT.md#host).
- **Best number.** not runnable in guests. **Where:** check at run time.

**2026-12-22, campaign (machine).** Discard. Not visible in any guest we can rent, and only saves power while spinning. [report](../../../research/campaign/machine/REPORT.md)

### r5-run-R15 Spin without a fallback: DISCARDED

- **What it is.** Pure spinning barriers. As R9 without the yield.
- **Reasoning.** 8 to 40 ms a barrier when threads outnumber CPUs.
- **What it assumed.** Any shared host.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [r5 runtime, 3. The questions](../sources/r5/runtime/REPORT.md#3-the-questions).
- **Best number.** 8 to 40 ms (measured). **Where:** none.

### r5sm-S6 Lockstep team (small S6): pointer to r5s-S6

**Settled 2026-12-22.** One idea, one verdict: [r5s-S6](01-cost-model.md#r5s-s6-lockstep-team-discarded). Below is this lane's reading, kept for its numbers. Its ledger row said: status never tested; 1.02x (Intel, undecided) and 1.07x (EPYC) over fork at 8 workers, a third slower at 16, with a 740 ns stand-in; dropped because an iteration is 3 to 4 µs with replay. Re-judge for busy small circuits.; best number 1.02 to 1.07x at a 740 ns device (prototype).

- **What it is.** Every worker solves the small system itself, so an iteration has one meeting. Devices are split; the staged results are exchanged; each worker then factors and solves the same system and gets the same bytes. Two meetings become one.
- **Reasoning.** 1.02x (Intel, undecided) and 1.07x (EPYC) over fork at 8 workers, a third slower at 16, with a 740 ns stand-in; dropped because an iteration is 3 to 4 µs with replay.

  `OPEN: re-judge` for busy small circuits. At 80 ns and 100 awake devices an iteration at 8 workers is about 1 µs of evaluation, 0.2 of solve and 2 to 3 barriers near 0.6 to 0.9: meetings are most of it, so removing one is worth about a quarter (argued here). It is also the cleanest way to make the solve independent of a master.
- **What it assumed.** 740 ns a device made the saved meeting invisible.
- **Lesson.** The stand-in's cost decided the result; the check said "re-time before building" and the plan closed it.
- **What would improve or reopen it.** `small_team.c` with the kernel's cost, 50 to 200 awake, 4 to 16 workers. Kill under 1.15x over phased.
- **Evidence.** [r5 small, S6: the lockstep](../sources/r5/small/REPORT.md#s6-the-lockstep-team), [r5 real-core batch, Kill lines](../sources/r5/modal-batch/REPORT.md#kill-lines) (S6), [r5 check, 7. Interactions](../sources/r5/check/REPORT.md#7-interactions).
- **Best number.** 1.02 to 1.07x at a 740 ns device (prototype). **Where:** none.

### r5-pipe Pipelining on two cores (R4 timeloop): pointer to r5t-R4

**Settled 2026-12-22.** One idea, one verdict: [r5t-R4](04b-parallel-in-time.md#r5t-r4-forward-pipelining-bitwise-or-discard-discarded). Below is this lane's reading, kept for its numbers. Its ledger row said: status closed: measured; 0.67 to 0.69x across L3s, 1.06 to 1.24x on one L3 (undecided). A guest cannot keep two threads on one L3. On the owner's desktop it can.; best number 0.67x across L3s; 1.06 to 1.24x on one (measured).

- **What it is.** Start the next step on another core before this one is accepted. See `04-transient-and-time.md`. Here only the hand-off: a packed copy to a core on another L3 costs more than the overlap saves.
- **Reasoning.** 0.67 to 0.69x across L3s, 1.06 to 1.24x on one L3 (undecided). A guest cannot keep two threads on one L3. On the owner's desktop it can.
- **What it assumed.** Rented EPYC guests, 740 ns devices.
- **Lesson.** A property of the rental, not of the idea.
- **What would improve or reopen it.** Bare metal with pinned siblings of one L3.
- **Evidence.** [r5 real-core batch, Kill lines](../sources/r5/modal-batch/REPORT.md#kill-lines) (R4), [r5 real-core batch, Host](../sources/r5/modal-batch/REPORT.md#host).
- **Best number.** 0.67x across L3s; 1.06 to 1.24x on one (measured). **Where:** none.

### r5-place Placement by L3 groups and pinning: TAKEN (helpers that follow)

**2026-12-23, bare metal at last (Ryzen 9 3950X, four groups of four cores with an L3 each; DECISIONS KR8).** Taken, and the bound below was wrong. It counted the barrier alone, "under 2% of a circuit of
10,000 transistors". What counts is the lines the workers read from each other: on four workers of one L3 every region takes 0.80 to 0.94 of its time on four that the system places.

- **What was built.** A transient of up to 8,000 transistors wakes as many workers as the caller's L3 has cores. Every 64 runs the pool asks where the caller is (`getcpu`, 122 ns), and its helpers move themselves there. The caller is never held, so the system may still part two simulators.
- **Result.** 16 workers allowed, time over KR7's eight free ones: 0.74 to 0.88 to 2,000 transistors, 0.78 to 0.90 on layouts, 10,000 unchanged; 0.87 over the 15 decks. Within 1% of what `taskset` on one L3 gives. Two simulators together 0.65 to 0.74 of two of before, four 0.49 to 0.60. Allowed 2, 4 and 8: 0.95, 0.90, 0.88 on five decks. The same bytes.

**Four or eight workers?** Time over eight free ones, 16 allowed (first reading, before the limit at 8,000):

| Deck | Four that follow | Eight, the first four follow | Four free |
|---|---|---|---|
| seven decks to 2,000 transistors, mean | 0.83 | 0.94 | 0.91 |
| `digital_pll`, `caravel_clocking` | 0.91, 0.88 | 1.06, 0.98 | 0.98, 0.94 |
| `logic_10k`, `tran_chain_10k` | 0.89, 0.89 | 1.00, 0.98 | 0.88, 0.95 |
| `ring_10k`, `sram_10k` | 1.05, 1.02 | 1.07, 1.07 | 1.15, 1.07 |
| `logic_30k`, `ring_30k`, `tran_chain_100k` | 1.13, 1.40, 1.07 | | |

So four follow to 8,000 transistors, and above that es-cap8's eight stay, free: 10,000 gains on two decks and loses on two, and a loss was not allowed.

- **What it leaves.** After a small circuit the first three helpers stay where they followed to, when the same pool then solves a large one on eight. `logic_10k` after `logic_1k` takes 1.01 of its time alone, and 1.03 when the caller is also forced to another L3 in between (`session.txt`): left so.
- **Not tried.** A host with eight cores on one L3; a host with one L3, where nothing is followed and nothing changes.
- **Lesson.** A bound on a placement must count the data that moves, not the meetings. Tried first and closed: place-held. Beside it and closed: place-region.

The record from before, when only guests were at hand:

**2026-12-22, campaign, both paths.** Waits for a machine without a hypervisor. Its bound is small: 0.3 us a barrier, a few barriers an iteration of 50 us or more, so under 2% of a circuit of 10,000 transistors. It matters only near 1,000.

- **What it is.** Leaders per 8 workers should follow the shared cache. Groups of 8 follow a CCX on Zen.
- **Reasoning.** In guests it fails: `lscpu` reports L3s of 16 that latency contradicts, vCPUs move between cores within seconds, and pairs cross an L3 at 170 to 260 ns. The two-level barrier still reached 0.90 µs. On bare metal it was never tried.
- **What it assumed.** Guests.
- **Lesson.** Do not trust a guest's topology; measure latency.
- **What would improve or reopen it.** Calibrate pair latency at start; group by it. Worth it only if a barrier falls under 0.6 µs.
- **Evidence.** [r5 real-core batch, Host](../sources/r5/modal-batch/REPORT.md#host), [r5 runtime, 3. The questions](../sources/r5/runtime/REPORT.md#3-the-questions).
- **Best number.** none. **Where:** none.

**2026-12-22, campaign (machine).** Not now. Needs bare metal; guests lie about their caches. [report](../../../research/campaign/machine/REPORT.md)

### r5-hybrid Barriers for wide levels, flags for narrow ones: OPEN

**2026-12-22, campaign, both paths.** Its factor half is closed by bound, a factor being 0.5 to 2.4% of a held run. Its solve half is a rule for the sweep of r5-S13: a barrier for a wide level, a flag for a narrow one. Subtrees already took the wide levels, so at most 1.3 to 1.4x of the linear part is left, on 8 or more real cores: run 2 of PRIORITY.md, only if the sweep's top still costs over a third there.

- **What it is.** CKTSO's switch between a barrier a level and waiting on each row's flag. Wide levels: a barrier. Narrow tail: each row spins on the rows it needs.
- **Reasoning.** Published: 4.86x on the factor and 2.3x on the solve at 16 threads of a Xeon Gold 6130, against its own one thread. Read as support for a direction and not tried. Our thin circuits have no wide levels; meshes and post-layout blocks do.
- **What it assumed.** The 13 cases.
- **What would improve or reopen it.** With tree-parallel tiles on real designs (`06`, `07`).
- **Evidence.** [r5 runtime, 3. The questions](../sources/r5/runtime/REPORT.md#3-the-questions); [arXiv 2411.14082](https://arxiv.org/html/2411.14082v2).
- **Best number.** 4.86x at 16 threads (published). **Where:** none.

### fid-W2 The limit kernel reports what it limited: TAKEN

- **What it is.** One flag a chunk instead of a walk over every device unknown. `limitedLanes` compares two planes entry by entry on one thread.
- **Reasoning.** 245 to 285 ms of `tran_chain_10k`, the same at 1 and 16 workers: 3.3 ns an entry, 0.27 when vectorised. With replay limiting concerns only pending devices.
- **What it assumed.** Every device visited.
- **Lesson.** A 3% serial pass is 9% at 16 workers.
- **What would improve or reopen it.** Still scalar on `main` and `vera`.
- **Evidence.** [fidelity audit, 3. Ordered](../sources/lead/FIDELITY.md#3-ordered-work-list) (W2), [r5 loop audit, 5. Fails](../sources/r5/audit-loops/REPORT.md#5-fails-by-cost) (F5, F6).
- **Best number.** 3.3 to 0.27 ns an entry (in core copy). **Where:** PLAN step 2; `src/device/assembly/root.zig`.

**2026-12-22, campaign (machine).** Take. 4 to 5.6 ns a transistor, 41 to 55 us an iteration at 10,000, on one thread (in core, runners). Sharper than it was: 2 to 3% of a run on one thread, but serial, and 50x allows 136 us an iteration in all. [report](../../../research/campaign/machine/REPORT.md)

### es-ParEval Staging positions reduced in tape order: TAKEN

- **What it is.** Each stamp has its own cell; every matrix slot sums its cells in a fixed order. ESpice's ParEval and this core's pull assembly (round 1's A13) are one idea. No atomics, no scatter.
- **Reasoning.** It gives the same bytes at any worker count. ESpice paid 18% in reduction and 11% in spin because the reducing lane was unrelated to the evaluating one; r5-run-R3 is the cure.
- **What it assumed.** Nothing the new prices touch.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [ESpice 01, Facts](../sources/espice/01-hot-path.md#facts-a-change-must-respect), [r1, A13.](../sources/lead/RESEARCH-challengers.md#a13-pull-style-assembly-from-a-contribution-map), [device interface, 4. The evaluation](../../DEVICE_INTERFACE.md#4-the-evaluation-kernel).
- **Best number.** none. **Where:** `src/device/kernel/pull.zig`.

### es-cap8 Stop at eight threads: TAKEN (for a transient nobody counted for)

**2026-12-23, 16 real cores (Ryzen 9 3950X; DECISIONS KR7).** Taken back in, this time with its measurement. Where neither a pin nor a measured row says how many, a transient wakes at most eight workers.

- **Why now.** The 24 to 30x below are the kernel's on a million instances. In a run most regions of a step are far shorter, and skipping made evaluation short too: from eight to sixteen workers the solve takes 1.04 to 1.5 times as long on `mesh_600`, `logic_10k`, `sram_10k` and the layouts.
- **Result.** 16 allowed, over waking all: 0.92 on 15 decks, layouts 0.86, six circuits that chose nothing 0.96, 30,000 transistors and more 0.98 to 1.02. Three lines.
- **Where it holds since KR8 (r5-place).** Over 8,000 transistors, and on hosts where nobody follows the caller: one L3, or an affinity set by hand. There four free workers beat eight by 9% on the small decks here; eight stays because no host with eight cores on one L3 was at hand.
- **Caution.** The lesson below still stands: eight is one machine's number. It is what a run does while nobody measured (D-P6), no more.

The record from before:

- **What it is.** ESpice's constant cap. `exec_config` allows at most 8 lanes a query.
- **Reasoning.** One ESpice note says flat past 8, another says it was never measured. The kernels scale 24 to 30x at 32 threads on a million instances; what stops scaling is batch size and the pool.
- **What it assumed.** A hybrid laptop.
- **Lesson.** The audit of round 3 found both statements in ESpice's notes. A constant had become a fact.
- **What would improve or reopen it.** None; use measured rows a kernel.
- **Evidence.** [r3 audit, (c)](../sources/lead/round3-AUDIT.md#c-hardware-against-round-2), [multicore, 7. The calibrated](../../../research/multicore/REPORT.md#7-the-calibrated-machine-file).
- **Best number.** 24 to 30x at 32 threads (measured). **Where:** machine file.

**2026-12-23, by region in the core** (Ryzen 9 3950X, four groups of four cores with an L3 each). For whole transients of 5,000 unknowns a smaller number than eight is right on such a host: 185, 197 and 243 ms on 4, 8 and 16 workers (`logic_10k`), 247, 276 and 346 (`digital_pll`). The solve is what turns: 91 ms on four, 172 on sixteen. The verdict stands, a constant for every host is wrong, but "what stops scaling" is lines that cross an L3 group and not the batch's size. [table](../11-cpu-architecture.md#the-answer)
### kr6-trial How many workers a region wakes, tried in the run by the clock: DISCARDED

- **What it is.** A transient times whole steps with evaluation, assembly, solve and step control each on one worker and on all, keeps the quicker way for each, and tries again when the work rises. No bit depends on the choice, so a clock may make it (DECISIONS KR6; branch `trial`, 770 lines, three forms).
- **Reasoning.** Before it, KR5 priced the count from the circuit's numbers and was wrong on half the processors: near 1,000 transistors the second worker cost 7 to 12% on a Xeon 6975P-C and gained up to 18% on two EPYCs. A clock knows. On two cores the trial held its line: 1.000 to 1.002 of the better choice on average, worst 1.010.
- **Why closed.** On 16 cores it takes 1.03 of the time of waking everyone (13 decks, Ryzen 9 3950X, half of that scan disturbed), for it chooses between one and all and the best count is seldom either. By each region's clock (12 decks) a trial without error or cost would take 0.986 of KR7's time: 0.93 to 0.96 on five small decks, 1.00 to 1.02 on the others.
- **What it assumed.** That the number of workers is what matters. Their place matters more (r5-place).
- **What would improve or reopen it.** A host where the second worker costs, without skipping; then a trial of several counts.
- **On a card.** Nothing to try: one shape of batch serves every region, and trying costs launches.
- **Best number.** 0.986 of KR7's time, as a bound (counted). **Where:** out of the tree; [logs of its forms](../../../research/vs-ngspice/logs/trial-40ab7872/jobs.txt).

### place-held Helpers held on the L3 where the pool was made: DISCARDED

- **What it is.** KR7's first form (DECISIONS KR7, 3ec562ca, 84 lines): the pool reads the caller's L3 when it is made, holds the first helpers there, and a transient wakes that many, and as many again for every 8,000 transistors.
- **Why closed.** The caller is not held and wanders to another L3, and its helpers stay. 16 allowed: 0.944 of the time of sixteen over 15 decks where its line asked 0.92; four allowed 0.988 where 0.97 was asked; two workers 1.07 times slower than free ones.
- **What would improve or reopen it.** Holding the caller too, in a program that owns its process. In a library two simulators started together may be held on the same four cores while twelve idle.
- **Lesson.** Half a placement is worse than none at two workers. What replaced it moves the helpers and leaves the caller to the system (r5-place).
- **On a card.** Does not apply.
- **Best number.** 0.944 (measured in core). **Where:** [first-form.txt](../../../research/multicore/logs-zen2/first-form.txt).

### place-region Workers by region, evaluation on two L3s, the rest on one: DISCARDED

- **What it is.** The regions that meet often keep to the caller's L3; evaluation of a circuit of 4,000 transistors or more wakes eight workers, or sixteen.
- **Reasoning.** Each region timed alone at 1 to 16 workers says that evaluation goes on gaining to eight on the layouts, `ring_10k` and `sram_10k`, while the solve is slower on two L3s than on one. Adding the best times up: 4 to 5% better than four on one L3 at 10,000 transistors and on layouts, 10% worse below 2,000.
- **Why closed.** Built, it is slower than plain four that follow on all seven decks read to 10,000 transistors (six in a disturbed batch: 0.99 of KR7 against 0.94) and slower than eight free workers at 30,000 (1.04 and 1.14, undisturbed). With sixteen for evaluation 1.03 on the six, 1.05 and 1.18 at 30,000. The one deck it won is the largest: `tran_chain_100k` 1.00 with eight and 0.94 with sixteen. I think the assembly then reads its cells from another L3, a cost that stands in no region's own time; not measured.
- **Lesson.** Times of regions measured in different runs do not add up to a run that mixes them: what one region leaves in a cache is the next one's input. Such a sum is a bound, and here even its sign was wrong.
- **What would improve or reopen it.** Circuits of 100,000 transistors, where one deck gained 6% with sixteen: more of them. Or evaluation and assembly of a transistor by one worker (r5-run-R3) on both L3s, so that only sums cross.
- **On a card.** Does not apply: both run on the same units.
- **Best number.** 0.99 of KR7's time (measured in core, disturbed). **Where:** [regions.txt](../../../research/multicore/logs-zen2/regions.txt), [follow.txt](../../../research/multicore/logs-zen2/follow.txt).

### r5-D9 Asynchronous Newton: pointer to r5s-D9

**Settled 2026-12-22.** One idea, one verdict: [r5s-D9](01-cost-model.md#r5s-d9-asynchronous-newton-discarded). Below is this lane's reading, kept for its numbers. Its ledger row said: status closed: argued; Closed because one and N workers would differ. That is a rule of ours, not a measurement of the idea. No one priced its gain or tested convergence..

- **What it is.** Workers iterate on stale values without meeting. Hogwild from machine learning; chaotic relaxation in numerics.
- **Reasoning.** Closed because one and N workers would differ. That is a rule of ours, not a measurement of the idea. No one priced its gain or tested convergence.
- **What it assumed.** Bitwise equality of worker counts.
- **Lesson.** The discard cites a rule only; the owner's present question, independence, is exactly what it addresses.
- **What would improve or reopen it.** Not raw asynchrony: a deterministic form, block Jacobi or additive Schwarz with fixed exchange points, keeps the bytes. It belongs to the independence round; kill if outer iterations exceed the barriers saved.
- **Evidence.** [r5 small, 3. Candidates](../sources/r5/small/REPORT.md#3-candidates) (D9).
- **Best number.** none. **Where:** none.

### r5-D11 Warm process: pointer to r5s-D11

**Settled 2026-12-22.** One idea, one verdict: [r5s-D11](01-cost-model.md#r5s-d11-warm-process-taken-planned-for-cards). Below is this lane's reading, kept for its numbers. Its ledger row said: status closed: measured; A first run costs 0.35 ms more than a repeat, 15% of `op_chain_100`. Closed because the comparison starts processes; right for an embedded library.; best number 0.35 ms (measured).

- **What it is.** Take page faults and thread starts before the first run. Keep a server process alive.
- **Reasoning.** A first run costs 0.35 ms more than a repeat, 15% of `op_chain_100`. Closed because the comparison starts processes; right for an embedded library.
- **What it assumed.** The command-line comparison.
- **What would improve or reopen it.** When the core is used as a library.
- **Evidence.** [r5 small, 3. Candidates](../sources/r5/small/REPORT.md#3-candidates) (D11).
- **Best number.** 0.35 ms (measured). **Where:** none.

### own-indep What a cheap evaluation does to parallelism: TAKEN (answered)

**2026-12-22, campaign (no change).** What is independent now: the steps of a window, after linearising. Dependent rounds at the same error for W = 8, 16, 32, 64: logic_1k 218, 156, 125, 93 (ngspice 1,180); sampler_1k 104, 69, 44, 30 (662); sram_1k 61, 43, 35, 26 (346); ring_1k 74, 41, 25, 24 (507). The iterations grow by 1.2 to 1.5x at W = 8 and 2.6 to 4.7x at 64, which a card gives away and cores do not. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** The owner's question: which work is independent, now that arithmetic is cheap. Within an iterate, device evaluations are independent of each other. Iterates of a step and steps of a run are not. The evaluation is now 80 ns and a meeting 0.9 µs, so a meeting costs 11 evaluations; it used to cost 20 µs against 900 ns, 22 evaluations.
- **Reasoning.** The ratio of meeting to evaluation has only halved, although both fell by more than ten. So parallelism inside an iterate has the same shape as before: it needs hundreds of awake devices. Small and quiet circuits are sequential at 3 to 4 µs an iterate, and only fewer iterates, or work on several steps at once, can shorten them further (argued here).
- **What it assumed.** The two measured prices.
- **Lesson.** Faster parts did not change the structure of the problem; they exposed it.
- **What would improve or reopen it.** Round 6. See `01-cost-model.md` and `04-transient-and-time.md`.
- **Evidence.** [r5 real-core batch, The BSIM4 kernel](../sources/r5/modal-batch/REPORT.md#the-bsim4-kernel-us-an-iterate-epyc-median), [r5 check, 7. Interactions](../sources/r5/check/REPORT.md#7-interactions).
- **Best number.** none. **Where:** none.

### setup-once Set-up: each entry written once, the order beside the tables on two workers: TAKEN

- **What it is.** Two changes of the symbolic step. Each transistor's 16 matrix entries are listed once, and the pull maps of its 18 partials choose among them. And the elimination order, which needs only the pattern, runs on one worker while another lays out the assembly's tables.
- **Reasoning.** 72 places a transistor were written with row, column, kind, term and value, then dealt and sorted, for 16 distinct entries.
- **What it assumed.** 1.3 times as fast on two cores on `logic_10k`. **Missed:** 29.67 ms on one worker and 22.59 on two, 1.293, in the first valid run. Five later valid runs gave 1.47 to 1.58; the line stays as read.
- **Lesson.** A second worker is worth the longer half: on `tran_chain_10k` and `ring_10k` the order takes a millisecond and there is nothing to gain (0.96, 0.98).
- **What would improve or reopen it.** `symbolic` is still 18 to 20 ms of `logic_10k`'s 185 on four cores, and does not shrink past two. A third worker could take minimum degree's second numbering.
- **Evidence.** [research/setup](../../../research/setup/README.md), [log](../../../research/setup/logs/zen2-setup.txt).

### serial-loops Loops over independent items that run in a row: TAKEN (planned)

- **What.** The owner's rule of 28 December 2026 asked of the code: every loop over items that do not need one another, with their number, their price, what they run on and should, the bound at 4, 8 and 16 cores and the lines. [The table](../../../research/parallel/RULE.md), sorted by gain over lines.
- **Measured.** On eight threads `.pac`, `.pnoise`, `.pss`, `.hb` and `.noise` take as long as on one. Largest bounds at 8 cores: the points of a `.dc temp` 5.2, `.pss`' columns 5.2, `.pac`'s frequencies 5.0, the instants of a `.trannoise` 3.3 over today's, `.hb`'s transforms 2.9; a `.step` of as many values as cores 2.0, for its first run goes alone; a deck of several analyses 2.2.
- **How it hid.** 64 lanes to a piece, right for a factor of 50 unknowns, leaves a sweep of 60 frequencies to one worker at any size; and helpers that look for work make eight cores look busy while one works.
- **Bytes.** Stay in all sixteen rows. **On a card.** The frequencies about a period alone have its shape.
- **Rows 8, 9, 12 and `.sens`, 28 December 2026** ([SS16](../../DECISIONS.md)). 8 and 12 are built, `.noise` by `.ac`'s stretches: its bound was 1.16 each at 8 cores, and it came to 6.3 on one core and 7.8 on four at 421 frequencies, for the sum went into lanes on the way. 9, `.pz` on two cores: 24 lines, 1.13 to 1.36 by the median at 1,000 and 10,000 nodes for a bound of 1.6; built. Fifteen turns had shown nothing at 1,000: a small gain wants many turns, before it is thrown away and before it is quoted. `.sens` by an element's value: 0.7 ms at 100,000, less than waking helpers.
- **Rows 2, 6, 7, 11 and 15, 29 December 2026** ([KR19](../../DECISIONS.md)). Priced first, built above 1.5 on four cores. 2 and 6 are built: a sweep over temperature 2.16 for a bound of 2.9, a transient at three corners 1.92 for 2.0. 7 and 15 are closed at 1.00 and 1.22. 11 was closed at 1.31 and built after all ([KR20](../../DECISIONS.md)): asked where a search with 22 sizes spends its time on sixteen threads, a third was waiting for the longest part; 1.48 there on four cores, 1.69 with the ways of the search thinking side by side.
- **Reopen.** Nothing closes it: a row goes when it is built or when its number says that handing it out costs more, which then stands in a comment at the loop.
