# Verdicts: layout, cache, memory, the gate

Where bytes live and which are fetched. Topic: [11-cpu-architecture.md](../11-cpu-architecture.md). Ledger: [ideas.tsv](../ideas.tsv).

Prices today: a BSIM4 evaluation 76 to 87 ns (prototype and VerA fork; 80.5 on Zen 4), a barrier 0.90 µs at 16 workers (real cores). Earlier verdicts often used 900 ns and 20 µs. `OPEN: re-judge` marks a discard those prices may undo. "Argued here" marks arithmetic of this file, not of a source.

### lay-soa One column a field, lanes of one entry adjacent: TAKEN

- **What it is.** Struct of arrays, with one definition of the batched index. `v[entry * lanes + lane]` through `core.lanes.laneIndex`; instances, cards, state and staged outputs are columns.
- **Reasoning.** A SIMD load wants the lanes together. The other order cost 8 to 10x in a batched refactor on an A100 (measured on a card). ESpice's instances are records and its bypass compares whole rows.
- **What it assumed.** Batches long enough to stream. For calls of 2 instances a column uses a quarter of each line (counted in the example).
- **What would improve or reopen it.** See mem-lines.
- **Evidence.** [build brief, 4.2](../sources/lead/circuit-core-build-prompt.md#42-data), [device interface, 5. Batches](../../DEVICE_INTERFACE.md#5-batches-instance-classes-and-the-circuit), [ESpice 01, Facts](../sources/espice/01-hot-path.md#facts-a-change-must-respect); example [`cache_lines_used.py`](../examples/cache_lines_used.py).
- **Best number.** 8 to 10x on a card (measured). **Where:** `src/base/core/lanes.zig`.

### lay-tiles Staged outputs in tiles of instances: OPEN

**2026-12-22, campaign, both paths.** On a card: closed, priced: with 28 steps of an output side by side a read is 224 bytes in one piece, so tiles could save at most one 32-byte sector in seven of the 26% of a round's bytes that are scattered, under 1% of the loop. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** All outputs of 8 or 16 instances together, instead of one column an output. Array of structs of arrays: a tile is one vector block of every output.
- **Reasoning.** With 142 outputs, evaluation x0.95 but assembly x1.28, net x0.97 on `tran_chain_10k`; x0.94 on `tran_post_2k`; x0.97 on `op_chain_10k`. The gain and the loss both came from 142 streams, more than a prefetcher follows.

  `OPEN: re-judge.` With 24 outputs a tile of 8 is 1.5 KB. The kernel writes it in one place and the owner assembles from it, which suits pending lists, whose elements are scattered over the columns: a scattered store into 24 columns touches 24 lines a device, into a tile 24 vectors for 8. No one has timed it.
- **What it assumed.** 142 columns and whole batches.
- **What would improve or reopen it.** Kernel into tiles against columns, with a pending list 30% full, 10,000 devices. Kill under 5% of evaluate plus assemble.
- **Evidence.** [r5 loop audit, 4. Prefetching](../sources/r5/audit-loops/REPORT.md#4-prefetching-stream-by-stream).
- **Best number.** x0.94 to x0.97 of a run (in core copy). **Where:** none.

### pf-stage Write prefetch of staged outputs: DISCARDED

- **What it is.** Prefetch the next block's output lines for writing, only when the stage exceeds L2. `@prefetch(.{ .rw = .write })` one block (16 instances, 12 µs) ahead, over about 1,700 BSIM4 instances.
- **Reasoning.** The only prefetch that ever paid: run x0.93 to 0.94 on `tran_chain_10k` (measured in a copy of the core), nothing at 2,000 devices, 3 to 4% lost inside L2.

  `OPEN: re-judge.` It paid because 142 write streams exceed what hardware follows. A kernel writes 24 in whole vectors. The threshold moves too: a device stages 192 bytes instead of 1,136, so L2 holds about six times as many. A block now takes 1.3 µs, not 12, so one block ahead is a shorter lead, still beyond a memory latency of about 0.1 µs.
- **What it assumed.** 142 outputs, 900 ns a device.
- **Lesson.** None: the audit stated the rule with its threshold and reason, so it can be recomputed.
- **What would improve or reopen it.** PLAN already asks for a new timing after 1A. Expect nothing. Kill under 2%.
- **Evidence.** [r5 loop audit, 4. Prefetching](../sources/r5/audit-loops/REPORT.md#4-prefetching-stream-by-stream), [PLAN, Step 2](../sources/lead/PLAN.md#step-2-what-is-left-around-the-model).
- **Best number.** run x0.93 (in core copy). **Where:** PLAN step 2; not on `main`.

**2026-12-22, campaign (machine).** Discard. X0.97 to 1.01 against the same loop without it; never faster than the core's form (timed). Processor: closed, timed: under its line of 2% against the core's form at 10,000 and 100,000. Card: closed: a card has no write prefetch, and its writes need no read first. [report](../../../research/campaign/machine/REPORT.md)

### pf-read Prefetch in the gather and the pull: DISCARDED

**2026-12-28, at 100,000 transistors, which this page had not covered: stays out.** The pull fetching the cells of 2 to 16 groups ahead, the same bytes: at best 1.03 of the cycles on logic, 0.94 on memory, 1.00 on rings, 0.93 asked on the mean. It waits for the length of its tables, not for scattered cells. [tran](../../../research/tran/KILL.md)

**2026-12-22, campaign, both paths.** On a card: cannot exist there: a card has no software prefetch; its answer to a slow read is another thread.

- **What it is.** Fetch solution entries or staged cells ahead through the index list. 16 to 128 entries ahead.
- **Reasoning.** x1.00 to 1.04, nothing. The solution of 10,000 transistors is 40 KB and sits in L1; the staged cells of a slot are near each other.
- **What it assumed.** 10,000 transistors. At a million the solution is 4 MB and the gather random: not covered. Independent of the price of an evaluation, though a miss of 100 ns now equals one evaluation where it was a ninth.
- **What would improve or reopen it.** A 1M-device flattened deck; kill under 5% of evaluate.
- **Evidence.** [r5 loop audit, 4. Prefetching](../sources/r5/audit-loops/REPORT.md#4-prefetching-stream-by-stream).
- **Best number.** x1.00 to 1.04 (in core copy). **Where:** none.

### pf-solver Prefetch in the sparse factor and solves: DISCARDED

**2026-12-22, campaign, both paths.** On a card: cannot exist there: as pf-read, and the card's loop has no sparse factor or sweep to prefetch.

- **What it is.** Fetch the next column or the target entries. Heads 1 to 4 columns ahead, targets 8 to 32 entries ahead.
- **Reasoning.** 0.57 to 1.02x over nine streams (audit); 0.73 to 1.01x in the solver round, one exception of 1.10x on a 40 MB lane tape. Factors are read in sequence, which hardware does itself, and a thin factor waits on its dependence chain, not on memory. No open solver prefetches on a CPU.
- **What it assumed.** A host with a 504 MB shared L3: nothing went to DRAM. A desktop with 32 MB could differ.
- **Lesson.** An unpaired run showed 1.35x; paired runs made it vanish. It was load.
- **What would improve or reopen it.** On a desktop with planes past L3. `06-linear-solver.md` owns it.
- **Evidence.** [r5 solver, 4. Prefetch](../sources/r5/solver/REPORT.md#4-prefetch-m-prefetchc-logs_prefetchtxt), [r5 linear audit, 4. Prefetching](../sources/r5/audit-linear/REPORT.md#4-prefetching).
- **Best number.** 0.57 to 1.10x (prototype). **Where:** none.

### pf-cross Prefetch or `cldemote` between cores: DISCARDED

**2026-12-22, campaign, both paths.** On a card: cannot exist there: a card has no lines that move between cores' private caches, and no prefetch for them.

- **What it is.** Pull another core's lines early, or push one's own to the shared cache. Reader prefetches 16 lines ahead; writer demotes after writing.
- **Reasoning.** Across an L3 a prefetching reader was 10 to 22% slower at 100 lines and level at 550 (two CPUs). `cldemote` saved the reader 1 to 3 ns a line and cost the writer 4 to 6 here; the rented CPUs lack it, so across cores it is not tested.
- **What it assumed.** Small hand-offs. Holds.
- **What would improve or reopen it.** `cldemote` on a Sapphire Rapids or later server with separate cores.
- **Evidence.** [r5 real-core batch, Kill lines](../sources/r5/modal-batch/REPORT.md#kill-lines) (K4), [r5 runtime, 3. The questions](../sources/r5/runtime/REPORT.md#3-the-questions).
- **Best number.** +10 to 22% (measured). **Where:** none.

### mem-pack Hand over a packed copy: TAKEN

- **What it is.** The writer copies only the values the reader needs into consecutive lines. One gather on the writer's side, one stream on the reader's.
- **Reasoning.** Reader's time down 67 to 83% on Intel, 40% at 100 lines and 30% at 550 on EPYC; on EPYC the writer got cheaper too. The test took one value of each line, the best case. After R3 what crosses is small: 25 lines on `tran_chain_100`, 550 on `tran_post_200`, 4 to 8 µs.
- **What it assumed.** One needed value a line.
- **What would improve or reopen it.** With 24 columns and borders of a few rows, count how full the crossing lines are; at over half full the copy buys nothing.
- **Evidence.** [r5 real-core batch, Kill lines](../sources/r5/modal-batch/REPORT.md#kill-lines) (K4), [r5 runtime, 3. The questions](../sources/r5/runtime/REPORT.md#3-the-questions).
- **Best number.** -30 to -83% of the reader's time (measured). **Where:** with PLAN 1B.

**2026-12-22, campaign (machine).** Take. Unchanged; needs real cores. [report](../../../research/campaign/machine/REPORT.md)

### mem-stream Streaming stores for large write-only outputs: DISCARDED

- **What it is.** Write past the cache, so a line is not read before it is overwritten. Non-temporal stores of whole aligned lines for planes written once and read later: waveforms, stages past L2, history planes.
- **Reasoning.** Named in PLAN step 6 for the owner's cache question, tested nowhere. The staged outputs are read again within the iterate, so streaming them would send them to memory and back: wrong there (argued here). The recorded waveform is written once and read at the end: right there, but recording is under 2% of a run. A toy MOS body moves 256 bytes an element with write-allocate, 18 GB/s a core (measured, round 4), where the third that is write-allocate could go.
- **What it assumed.** Dear bodies hide bandwidth. The kernel at 80 ns moves about 500 bytes a device, 6 GB/s a core, near 100 GB/s at 16 cores: the order of a socket's bandwidth, for circuits past L2 (argued here).
- **What would improve or reopen it.** Kernel over 1M devices at 1 to 16 threads, stream against normal stores; watch bandwidth. Kill under 10% at 16 threads.
- **Evidence.** [PLAN, Step 6](../sources/lead/PLAN.md#step-6-check-it-again), [r4 hardware2, 3.2 Memory](../sources/r4/hardware2/REPORT.md#32-memory-bandwidth).
- **Best number.** none. **Where:** none.

**2026-12-22, campaign (machine).** Discard. X1.01 to 1.09 slower at 10,000 and 100,000 (timed, one thread). Processor: closed, timed: the outputs are read again in the same iteration; its line at 16 threads was not run, but the kernel asks 2.6 GB/s a core. Card: closed: a card writes without reading first. [report](../../../research/campaign/machine/REPORT.md)

### mem-lines Bytes used of every line fetched: TAKEN

- **What it is.** Measure cache pollution: for each hot loop, the share of fetched bytes it reads. Three ways to waste a line: hot and cold fields together, sparse picks from a wide record, and lines the prefetcher brings past the end of short runs. Pass mark in PLAN: 75% in loops that leave L2, or a measured reason.
- **Reasoning.** The owner raised it on 2026-12-22 ("sometimes the cache grabs stuff we don't want"); no report measured it. Counted here on layouts: 24 of 142 outputs pulled from records use 17% of the bytes; from columns 100%; a call of two instances in columns 25%. Where the core stands: columns everywhere, so the suspects are the calls of two instances at the operating point, scattered pending lists, and border rows.
- **What it assumed.** Nothing the new prices touch.
- **Lesson.** Every audit asked whether prefetching helps and none asked what is fetched for nothing.
- **What would improve or reopen it.** Cachegrind with a line-utilisation count, or a sampling of load addresses, on `op_chain_10k`, `logic_10k`, `tran_post_2k`; then rerun with the hardware prefetchers off (needs bare metal). Act where under 75%.
- **Evidence.** [PLAN, Step 6](../sources/lead/PLAN.md#step-6-check-it-again); example [`cache_lines_used.py`](../examples/cache_lines_used.py).
- **Best number.** 17% to 100% by layout (count here). **Where:** PLAN step 6.

**2026-12-22, campaign (machine).** Take. Records 48 to 54% used, packed cells about 90% (count). Done as a count for the coming architecture. The core's columns are used whole. A block visit of the relaxation fetched 41 lines and needs 11: cm-packed. [report](../../../research/campaign/machine/REPORT.md)

### mem-pages Huge pages for arenas of 2 MB and up: TAKEN

- **What it is.** Align to 2 MiB and `madvise(MADV_HUGEPAGE)`. One allocator wrapper.
- **Reasoning.** `op_chain_10k` 22,059 faults to 1,118 and 0.926 of the time (7 pairs), `ac_amp_100` 0.906; with kept pages 0.565. Others under 3%, transients within noise. The faults come from set-up and operating points, at about 1.3 µs each.
- **What it assumed.** 142 columns and a pattern of 68 MB. K1 and root staging shrink the planes about sixfold, so expect less.
- **What would improve or reopen it.** Time after root staging; page faults of a second run at most 64.
- **Evidence.** [r5 runtime, 3. The questions](../sources/r5/runtime/REPORT.md#3-the-questions), [r5 loop audit, 5. Fails](../sources/r5/audit-loops/REPORT.md#5-fails-by-cost) (F3).
- **Best number.** 0.926 and 0.906 (measured, paired). **Where:** PLAN step 2; no `madvise` in `src/`.

**2026-12-22, campaign (machine).** Take. First run of op_chain_100k x0.84, tran_post_2k x0.97, tran_chain_10k x0.99 (timed). For set-up and operating points of 100,000 transistors, by half to three quarters fewer faults. Not for the device stage: x0.99 to 1.00 there at 10,000 and at 100,000. [report](../../../research/campaign/machine/REPORT.md)

**2026-12-23: built.** `run.Memory`'s blocks are whole huge pages, asked for with `madvise`, and `vs-driver` and `circuit-core` run on it. The earlier verdict, "transients within noise", does not hold on a Ryzen 9 3950X: with four workers' planes on 4 KB pages `tran_chain_10k` missed the first data TLB five million times a run, now 0.6 million. Fifteen transients, none slower, 0.95 on four workers and 0.96 on one, half of it from keeping the memory at all (mem-arena) and about 2% from the pages. The line on `tran_chain_10k` (0.86) was missed at 0.926. It costs memory: 73 MB for 43 there. [DECISIONS KM5](../../DECISIONS.md#a-sessions-memory-between-its-runs-the-plans-step-2)
- **Its price, found later** (KM8, 28 December 2026). Where memory is in small pieces the kernel halts the program some 5 ms for every 2 MB asked for, and mostly gives none. They are asked for by stretches now, and no further after a refusal.

**2026-12-28, research path "small".** Not for a run's first 256 KB: a first touch of a huge page took 0.1 to 50 ms here, for the kernel moves memory together first (`compact_stall` 4.9 million since the machine's start, 85% in vain), and a run of milliseconds never earns that back. *Not so, the same day:* since KM8 asks a stretch at a time a small first block costs more than it saves, 40 to 94 us in the mean of 55 small circuits ([KM9](../../DECISIONS.md)). ([small-start](01-cost-model.md#small-start-the-start-without-what-a-small-deck-never-uses-taken)).

### mem-arena One arena a lifetime, kept between batches: TAKEN

- **What it is.** Topology, analysis batch, worker scratch and waveform each own one block, reset instead of freed. Topology: one arena a session. Batch: one block sized at `init`, planes on 64 bytes. Worker: a bump arena reset a segment. Waveform: reserved from the step estimate, handed over instead of copied.
- **Reasoning.** The allocator returns every block over 32 KiB to the kernel, so each batch faults its pages again. `ac_amp_100` runs at x0.60 with kept pages; `op_chain_1k` x0.92; `op_chain_10k` x0.87. The transient itself already allocates nothing a step or an iteration.
- **What it assumed.** Holds; fixed costs weigh more now that evaluation is cheap.
- **Lesson.** Zero allocations a step was checked and faults a batch were not.
- **What would improve or reopen it.** Gate: twice the steps, at most 2 more calls.
- **Evidence.** [r5 loop audit, 6. The allocator](../sources/r5/audit-loops/REPORT.md#6-the-allocator-view), [r5 linear audit, 6. Allocation](../sources/r5/audit-linear/REPORT.md#6-allocation); example [`arena_kept.c`](../examples/arena_kept.c).
- **Best number.** x0.565 on `ac_amp_100` with huge pages (in core copy). **Where:** PLAN step 2; gate in `tools/hotpath/gate.py`.

**2026-12-22, campaign (machine).** Take. Second run in kept memory: op_chain_10k x0.86 to 0.89, transients x0.97 to 1.04 (timed). Pays on operating points; within noise on transients. [report](../../../research/campaign/machine/REPORT.md)

**2026-12-23: built, for a whole run.** A process that runs one circuit again and again on glibc's allocator faults its pages again every time, how often being a matter of luck: `tran_chain_1k` on four workers 84 faults a run before `thin` and 545 after it, for a branch that shares nothing there, and 4% slower for it. In kept memory 30, and 23 with huge pages. Whole transients 0.97 where the campaign had seen noise. [DECISIONS KM5](../../DECISIONS.md#a-sessions-memory-between-its-runs-the-plans-step-2)

### mem-align Planes on 64 bytes, elements in whole vectors: TAKEN

- **What it is.** No vector crosses a line, no chunk shares one. glibc's allocator starts large blocks 16 bytes past a line, so every 64-byte vector crosses one.
- **Reasoning.** 1.06 to 1.08x on tiles, 1.06 to 1.34x on the 8-lane factor, 1.02 to 1.05x on solves. For kernels at width 8 it was not measured; 24 stores and up to 11 loads a block would cross.
- **What it assumed.** Nothing the new prices touch.
- **What would improve or reopen it.** Time the kernel at offsets 0 and 16.
- **Evidence.** [r5 linear audit, 3. The fails](../sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost).
- **Best number.** 1.02 to 1.34x (measured). **Where:** PLAN step 2.

**2026-12-22, campaign (machine).** Take. 16 bytes past a line costs 1.3 to 6.3% of stage and pull (timed). Confirmed for the kernel: 6% on Ice Lake, 1.3 to 1.5% on Zen 3. [report](../../../research/campaign/machine/REPORT.md)

### r5-run-R10 Pad chunks and columns to whole cache lines: OPEN

**2026-12-22, campaign, both paths.** On a card: cannot exist there: two threads that write one line do not pass it to and fro on a card; its caches are written through to one shared L2.

- **What it is.** No two workers write the same line of a column. Chunks of 57 share a line in each of 142 columns at every border.
- **Reasoning.** 0.0% (Intel) and -0.7% (EPYC) on `tran_chain_1k`: under its line of 5%, dropped. The report itself says the line does not cover small cases, where whole lines took `tran_chain_100` from 2.2x to 4.5x (Intel) and 4.0x to 4.6x (EPYC). PLAN lists it as closed "at 1,000 transistors".

  `OPEN: re-judge` for 100 to 300 awake devices, where threads now pay (adm-awake). It is nearly free: chunks are multiples of 8 on branch `vera`; only the 64-byte base is missing.
- **What it assumed.** Small circuits run on one worker.
- **Lesson.** A kill line set on one size buried a 2x at another.
- **What would improve or reopen it.** Comes with mem-align. No separate work.
- **Evidence.** [r5 real-core batch, Kill lines](../sources/r5/modal-batch/REPORT.md#kill-lines) (K3), [r5 real-core batch, What it](../sources/r5/modal-batch/REPORT.md#what-it-means-for-the-plan), [PLAN, Not built](../sources/lead/PLAN.md#not-built-and-why).
- **Best number.** 0% at 1,000; 2.2x to 4.5x at 100 devices on Intel (prototype). **Where:** chunk multiple of 8 on branch `vera`.

### r4-numa First touch and replicas on two sockets: OPEN

**2026-12-22, campaign, both paths.** Waits for a host with two sockets that shows them; a rented guest does not. One idea with R4-K3 for a shared factor.

- **What it is.** Each owner writes its part first; a shared factor is copied to each node. Linux places a page on the node of the first writer. `Stage.init` fills on the calling thread. Round 4's K3 adds a replica of a read-only factor a node.
- **Reasoning.** Argued up to 2x in memory-bound bodies on two sockets. No two-socket host was measured; the Intel guest spanned two sockets and was not analysed for it. Ownership (1B) makes first touch free.
- **What it assumed.** One socket.
- **What would improve or reopen it.** On a two-socket host: kernel over 1M devices, planes touched by owner against by worker 0. Kill under 10%.
- **Evidence.** [r4 hardware2, 5. Candidates](../sources/r4/hardware2/REPORT.md#5-candidates) (K3), [r5 loop audit, 6. The allocator](../sources/r5/audit-loops/REPORT.md#6-the-allocator-view).
- **Best number.** none. **Where:** none.

**2026-12-22, campaign (machine).** Not now. NOT TESTABLE HERE without two sockets. [report](../../../research/campaign/machine/REPORT.md)

### r4-bwcap Cap threads by bandwidth: OPEN

**2026-12-22, campaign, both paths.** One idea with R4-K2. For the evaluation the count says no cap is needed up to 32 cores: 250 bytes in 96 ns are 2.6 GB/s a core, 83 GB/s for 32, and a server's socket streams more. What is left is the solve, in run 2 of PRIORITY.md.

- **What it is.** Threads = min(cores, stream bandwidth over the kernel's bytes a ns). For cheap bodies: a diode, assembly, residual passes.
- **Reasoning.** Argued ceilings of 17 to 34 cores a socket. BSIM4 at 900 ns was far from it. At 80 ns and about 500 bytes it needs 6 GB/s a core, so 16 cores are near 100 GB/s: the cap now touches the dear model too (argued here), but only for stages beyond the caches.
- **What it assumed.** BSIM4 is compute-bound. True inside L2 (about 5,000 devices a core by staged bytes).
- **Lesson.** The unexplained part of the kernel's 1,000-device run (5 of 12.1 µs is arithmetic) may be this or the barrier: nobody looked.
- **What would improve or reopen it.** 1M devices, 1 to 32 threads, ns a device; the knee gives the cap.
- **Evidence.** [r4 hardware2, 5. Candidates](../sources/r4/hardware2/REPORT.md#5-candidates) (K2), [r5 real-core batch, The BSIM4 kernel](../sources/r5/modal-batch/REPORT.md#the-bsim4-kernel-us-an-iterate-epyc-median).
- **Best number.** none. **Where:** none.

**2026-12-22, campaign (machine).** Not now. NOT TESTABLE HERE without 16 to 32 real cores. By count the kernel moves some 250 bytes in 96 ns, 2.6 GB/s a core. [report](../../../research/campaign/machine/REPORT.md)

### r5-F1 Assertions that walk data are compiled out: TAKEN

- **What it is.** Guard any slice assertion with `std.debug.runtime_safety`. `std.debug.assert` evaluates its argument in ReleaseFast. One compared two whole state planes at every step.
- **Reasoning.** On a `znver4` build the comparison assembles vectors a byte at a time: 29 to 35 cycles an entry, about 230 ns a device-step, up to 25% of a 16-worker transient. This matches the real-core figure of 242 to 250 ns by arithmetic; it was not rerun there.
- **What it assumed.** Nothing the new prices touch.
- **Lesson.** The slowest line of the transient was a check. The host used for tuning did not show it (0.35 to 2 cycles).
- **What would improve or reopen it.** One run of `settle_znver4` on Zen 4 proves it.
- **Evidence.** [r5 loop audit, 1. The lead's questions](../sources/r5/audit-loops/REPORT.md#1-the-leads-questions), [r5 loop audit, 5. Fails](../sources/r5/audit-loops/REPORT.md#5-fails-by-cost) (F1), [BENCH, 23.](../../BENCH.md#23-the-step-0-bug-fixes-before-and-after-decisions-ba1-to-ba7), [DECISIONS, Round 5, step 0](../../DECISIONS.md#round-5-step-0-a-clean-base) (BA7).
- **Best number.** 6 to 25% of transients on Zen 4 (argued from code and counts). **Where:** `src/device/assembly/root.zig`; style check.

### r5-F5 Vectorise over entries when there is one lane: TAKEN

- **What it is.** A second axis for passes over unknowns: predict, history, rates, bounds, test. Passes vectorise over lanes and a single circuit has one lane, so every pass was scalar.
- **Reasoning.** x0.94 to 0.96 of a run on five cases, same bits. Commit 18.2 to 1.7 µs a step on `tran_post_200`, record 9.7 to 6.5, bounds 9.6 to 5.6. On `main` the history planes are now rotated and the step bounds and companion passes run in vectors; `limitedLanes` and Newton's acceptance were still scalar at 12c8d9b.
- **What it assumed.** Evaluation dominated. With K1 and replay these passes and "time no region claims" are what is left, so their share grows several times.
- **Lesson.** The check says it: at the low estimate the rest dominates, not the model or the solver.
- **What would improve or reopen it.** Gate: packed width a named loop.
- **Evidence.** [r5 loop audit, 1. The lead's questions](../sources/r5/audit-loops/REPORT.md#1-the-leads-questions), [r5 loop audit, 5. Fails](../sources/r5/audit-loops/REPORT.md#5-fails-by-cost) (F5), [r5 check, 8. Combined](../sources/r5/check/REPORT.md#8-combined-estimate-16-cores-against-stock-ngspice-at-16-threads).
- **Best number.** x0.94 to 0.96 (in core copy). **Where:** partly built: `src/solver/integrate/past.zig`, `policy.zig`.

**2026-12-22, campaign (machine).** Take. Two passes are left on `main`: `limitedLanes` and Newton's acceptance. [report](../../../research/campaign/machine/REPORT.md)

### r5-rotate Rotate planes instead of copying: TAKEN

- **What it is.** Committing a step exchanges pointers. History, rates and state planes as a ring.
- **Reasoning.** 18.2 µs a step to nearly nothing for one lane (built in `Past.accept`). State planes still copy (`settle`). Lanes that accept at different steps must copy.
- **What it assumed.** One lane.
- **What would improve or reopen it.** Swap the state planes too (PLAN step 2).
- **Evidence.** [r5 loop audit, 1. The lead's questions](../sources/r5/audit-loops/REPORT.md#1-the-leads-questions), [ESpice 09, N7](../sources/espice/09-after-the-levers.md#n7-step-bookkeeping).
- **Best number.** 18.2 to about 0 µs a step (in core copy). **Where:** `src/solver/integrate/past.zig`.

### bott-4 Assembly by existence: TAKEN

- **What it is.** Pull only the slots a device touches; linear values are stamped once a step size. `J = J_step` first, then device slots. nine passes fused into one slot and one row pass.
- **Reasoning.** 2.08x on thin post-layout assembly, wall 1.25x (in core). ngspice spends 21 to 29% of thin decks restamping extracted R and C.
- **What it assumed.** About 88% of slots are linear in post-layout decks.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [BENCH, 18.2](../../BENCH.md#182-item-4-assembly-by-existence-decisions-a1), [bottlenecks, 2. Ranked](../../../research/bottlenecks/REPORT.md#2-ranked-fixes) (item 4), [build brief, 4.4](../sources/lead/circuit-core-build-prompt.md#44-device-contract).
- **Best number.** 2.08x on thin assembly (in core). **Where:** `src/device/technique/charge_flux_mna.zig` (A1).

### ES-C7b Store single-contributor stamps straight into the matrix (ESpice C7, step 2): DISCARDED

**Renamed 2026-12-22**: this was `es-C7`. Step 1 is built and stays ES-C7; the open part is step 2, which nobody has counted.

- **What it is.** Write `G + αC` in the same pass that sums the staged cells. ESpice's C7, step 1: one sweep fewer over the planes. Step 2: cells with one contributor are written in place.
- **Reasoning.** The core fuses its passes (bott-4), which covers step 1. Step 2 was never counted: after source elimination a transistor's gate-drain and gate-source cells often have a single contributor.
- **What it assumed.** Evaluation dominated.
- **What would improve or reopen it.** Count single-contributor slots on the 13 and busy cases; at over half, let the kernel store them straight into the matrix. Kill if assembly is under 2%.
- **Evidence.** [ESpice 04, C7 One](../sources/espice/04-levers-cpu.md#c7-one-reduce-pass-that-also-forms-a), [bottlenecks, 2. Ranked](../../../research/bottlenecks/REPORT.md#2-ranked-fixes).
- **Best number.** none. **Where:** step 1 built.

**2026-12-22, campaign (machine).** Discard. 0 to 9% of a transistor's 14 slopes end in a slot of their own (count). 40 to 58% of the slopes end nowhere once the sources are out: see cm-tied. Processor: closed, counted: 0% on chains, 9% on `logic_10k`, 0% on `sram_10k`, against its line of half; sources out. Card: closed, counted: the same cells; a card launch is flat at 10,000 transistors. [report](../../../research/campaign/machine/REPORT.md)

### mem-wave Reserve the waveform, hand it over: TAKEN

- **What it is.** Size the record from the step estimate; do not copy at publish. Doubling lists copy and fault.
- **Reasoning.** Recording costs 9.7 µs a step on `tran_post_200`, probably faults; vectorised 6.5.
- **What it assumed.** Nothing the new prices touch.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [r5 loop audit, 6. The allocator](../sources/r5/audit-loops/REPORT.md#6-the-allocator-view).
- **Best number.** 9.7 to 6.5 µs a step (in core copy). **Where:** PLAN step 2.

**2026-12-22, campaign (machine).** Take. Output 0.2 to 4.6% of a run (in core, runners). 4.6% on `tran_post_2k`, 1% and less elsewhere at 10,000. [report](../../../research/campaign/machine/REPORT.md)

### mem-latency A measured memory latency in the machine file: DISCARDED

- **What it is.** Prefetch distance = latency over time per element. One pointer chase a level in `calibrate`.
- **Reasoning.** Asked for by the audit: any short-loop prefetch needs it, and the file has none. With no prefetch surviving, nothing reads it.
- **What it assumed.** Some prefetch survives.
- **What would improve or reopen it.** Only if pf-stage or a million-device gather pays.
- **Evidence.** [r5 loop audit, 4. Prefetching](../sources/r5/audit-loops/REPORT.md#4-prefetching-stream-by-stream).
- **Best number.** none. **Where:** missing.

**2026-12-22, campaign (machine).** Discard. Nothing would read it unless a prefetch survives; see pf-stage in this batch. [report](../../../research/campaign/machine/REPORT.md)

### small-D10 Topology cache on disk: TAKEN with r5s-D10 (never for small circuits)

**2026-12-22, campaign, both paths.** One idea with r5s-D10. For the small circuits it was written for it is dead: set-up is 0.3 to 1.4 ms at 1,000 transistors, about what opening and checking a file costs.

- **What it is.** Store pattern and ordering between runs. Key by a hash of the netlist.
- **Reasoning.** Would save about 0.1 ms after the symbolic step is fixed, less the file's cost. Argued for 100 transistors. At 10,000 the symbolic step was 65 of 191 ms and nested dissection is dearer: not considered.
- **What it assumed.** Small circuits.
- **Lesson.** One size again.
- **What would improve or reopen it.** A large design solved repeatedly (corners in separate processes): measure read against rebuild.
- **Evidence.** [r5 small, 3. Candidates](../sources/r5/small/REPORT.md#3-candidates) (D10).
- **Best number.** 0.1 ms (argued). **Where:** none.

**2026-12-22, campaign (machine).** Not now. As r5s-D10. One idea with r5s-D10. [report](../../../research/campaign/machine/REPORT.md)

### gate Hot-path gate in the build: TAKEN

- **What it is.** The five properties as checks that fail. `zig build hotpath`: every analysis on every case runs; 1 and 2 workers give the same bytes; twice the steps cost at most 2 more allocator calls; a second run faults at most 64 pages; named loops contain whole vectors. A list of known fails may only shrink.
- **Reasoning.** The audit's first run failed 16 of 23 checks. First version on `main`, being rewritten on branch `base` because kernels are inlined into closures whose symbols name nothing. It sees that a wide loop exists, not that it runs.
- **What it assumed.** Nothing the new prices touch.
- **Lesson.** Properties that were promised and not checked had drifted within weeks.
- **What would improve or reopen it.** Add: packed share by execution (`packed.py`, floor 60%), mispredictions a thousand instructions, bytes used a line.
- **Evidence.** [r5 loop audit, 7. Checks](../sources/r5/audit-loops/REPORT.md#7-checks-for-every-build), [r5 linear audit, 7. Gates](../sources/r5/audit-linear/REPORT.md#7-gates-for-every-build); code [`tools/hotpath/gate.py`](../../../tools/hotpath/gate.py).
- **Best number.** 16 of 23 failed at first. **Where:** `tools/hotpath/`.

### pl-prefetch Prefetching, the whole question: TAKEN (one stream)

**2026-12-22, campaign, both paths.** On a card: cannot exist there: as pf-read. Its other half, not to fetch what is not used, is priced: between the best and the worst reading of the scattered loads the loop differs by 1.2 times (bytes.txt). Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Software prefetch of data the hardware does not fetch in time, and keeping out data it fetches for nothing.
- **Reasoning.** Every stream was timed. **Only the staged outputs gained**: 142 columns are more streams than the hardware follows, and a write prefetch one block ahead gave x0.93 on `tran_chain_10k` (pf-stage). In L2 it cost 3 to 4%. The solver, the gather, the assembly and transfers between cores gained nothing or lost (pf-solver, pf-read, pf-cross). The first unpaired run had shown 1.35x in the solver; paired runs showed none.
- **Assumed; does it still hold?** The kernel writes 24 columns, not 142, which the hardware may follow, so the one gain must be timed again.
- **Lesson.** Where a stream misses, the layout was the cause and the cure: fewer columns, neighbours adjacent, one owner a line.
- **Improve or reopen.** The owner's other half, **fetching what we do not want**, is unmeasured: count the bytes used of every line fetched, hot loop by hot loop (mem-lines, plan step 6; pass at 75%). Example: `examples/cache_lines_used.py`.
- **Evidence.** [r5 audit-loops, 4.](../sources/r5/audit-loops/REPORT.md#4-prefetching-stream-by-stream), [r5 audit-linear, 4.](../sources/r5/audit-linear/REPORT.md#4-prefetching). Added 2026-12-22 by the check: no row, verdict or topic held it.

### cm-packed A device's own cells in the lines a block reads together: TAKEN

- **What it is.** For a solver of small blocks over a window of steps: a transistor's linear model at one step in three whole lines, one for the gate's row (with the three voltages), one for the drain's, one for the bulk's. A block that only holds up a gate reads one line, an own transistor two or three. 192 bytes instead of `ci-relax-timed`'s 384.
- **Reasoning.** A visit of a `logic_10k` block reads 6.8 transistors: 41 lines before, 11 now. Timed on the deck's own blocks with the real kernel, answers equal to 2e-15 V, against 64 blocks in flight on the old records: 0.48, 0.57, 0.41 at 16 in flight on Zen 5, Granite Rapids and Zen 3; 0.29, 0.34, 0.36 at 8; 0.20, 0.27, 0.32 at one; alone on our own Xeon 0.36 at 8 and 0.31 at one. One step over all blocks is no better than one block over all steps.
- **What it assumed.** Every visit reads each device's own cells: the owner's rule O-BA. A form that kept a block's sum was faster still; it was built before the rule was read, and deleted.
- **Fewer blocks in flight empty the lanes.** Counted on `ci-relax-timed`: 189,000 vectors at 64, 344,000 at 8 with a list a card, 216,000 at 8 with mixed cards. So it goes with [r5-eval-K2](10a-device-evaluation-kernels.md#r5-eval-k2-constants-per-lane-mixed-cards-in-one-vector-taken).
- **On a card.** Not needed: the loop there holds each field of all steps side by side and its threads read whole rows.
- **What would improve or reopen it.** Slopes in single precision (two lines): x0.3 against x0.5 of the old record at 32 steps on the synthetic net; not tried on the deck.
- **Evidence.** [report](../../../research/campaign/machine/REPORT.md).

### code-align Start the hot functions on a cache line: DISCARDED

- **What it is.** Eight of the nine hot function bodies started 16 to 48 bytes into a line. `align(64)` puts all nine at its start.
- **Reasoning.** `main` with nothing changed but 32 bytes of shift took 1.021, 1.015 and 1.013 of its time on `tran_chain_10k`, `tran_chain_1k` and `mesh_600`. So place matters, and a fixed one would at least keep unrelated changes from moving it.
- **Measured** (Ryzen 9 3950X, five pairs, same bytes). One worker 1.004 over six decks, four workers 1.007; `tran_chain_10k` 0.988 at one, `logic_10k` 1.014 and 1.012. What counts is where the loops inside lie, and those move with the function's start as they like.
- **The lesson.** Where code lies is worth up to 2% on this processor. A change that reads 1.01 to 1.02 on one deck has not been shown to cost anything: shift `main` by 32 bytes and time that beside it before looking for a cause.
- **What would improve or reopen it.** An alignment of loops, once the compiler offers one.
- **Evidence.** DECISIONS K26 (the shifted `main`); branch `align`, 2fe1a1ba.
### setup-no-sorts Set-up and held factor without comparison sorts: TAKEN

- **What it is.** Four places where a comparison sort went. Contributions are dealt to their rows and then to their columns, so a column's rows arrive ascending (the final form of D-A3s). A held factor's working column marks its rows with bytes, 64 of which are one mask, so they come out in order. Minimum degree appends without a branch and sums a member's hash while it prunes. The held tree's subtrees stay in the order they already had.
- **Reasoning.** Sorts are mispredicted branches: 8 to 11 a thousand instructions, at 1.2 to 1.3 instructions a cycle. Most were not needed at all: two of the tree's three sorts served a binary search or sorted what was sorted.
- **What it assumed.** That the time was in minimum degree, as the profile's names said. By caller the tree's and the factor's sorts were larger.
- **Lesson.** One symbol name covers every instance of a sort; ask for the caller before choosing what to rewrite. A bit set was tried on paper first and dropped: neighbouring rows would wait for each other's store to the same word, bytes do not.
- **What would improve or reopen it.** The light subtrees are still sorted at each of a cut's tries, about 120 sorts of all rows on `logic_10k`: sort only the new ones and merge.
- **Evidence.** [research/setup](../../../research/setup/README.md). Same bytes on 15 circuits.

### mem-kept-unknowns A transient holds the unknowns it is asked for: TAKEN

- **What it is.** A row names the unknowns it keeps, and each accepted point is written with those alone. Naming none keeps all, which another analysis that reads the transient needs.
- **Reasoning.** An account of the largest run's memory, not of its time: 9 of its 10 GB were points, read by nobody but for one node.
- **What it assumed.** That callers know beforehand what they want. A deck's `.save` says so, and since 29 December the reader passes it on ([kept-cards](#kept-cards-the-reader-hands-a-transient-the-columns-its-cards-name-taken)).
- **What would improve or reopen it.** A user who does want every node: blocks written to the disk as they fill ([disk-points](#disk-points-the-points-of-a-long-transient-on-the-disk-read-as-if-in-memory-taken), 1 January 2027).
- **Evidence.** [DECISIONS KM6](../../DECISIONS.md). Code: `src/analysis/registry/analysis.zig` (`Waveform.append`); `tests/window.zig`.

### kept-cards The reader hands a transient the columns its cards name: TAKEN

- **What it is.** The core can hold named unknowns alone (KM6); the netlist reader never tells it which (request 77), holds every unknown at every point and picks the columns afterwards. The row's points then lie in memory about four times: the list, up to 1.5 times over while it grows, the report's copy, the reader's copy under its own names.
- **Result, 28 December 2026** (`research/four-output/trial.patch`, `FOUR_KEPT`). Peak of `four_amplifier_10000` 193 to 29 MB, of 100,000 devices 1,647 to 142, of 1,000 26.7 to 10.4, where ngspice takes 10.1 and, at 10,000, 25 to 32; instructions 0.98; on one thread the kernel's time at 100,000 devices 1.14 to 0.01 s of 18.9. The same text and the same file on 294 decks of the two suites with a transient, 86 of which held fewer columns for it (`kept_bytes.py`; 242 gave no answer from either, most for want of a model in this build).
- **Which cards are read, and what each needs.** `.save`: its names. `.probe`: its names, beside a `.save`; alone it restricts nothing, as today. `.four`, `.fft`: their outputs, whether saved or not. `.meas tran`: the vectors of its clauses and of the formulas in them. `.print`, `.plot`: nothing, for beside a `.save` they do not reach the file today either, and without one all is kept. `@m1[gm]`, in any of them: worked out afterwards from the device's nodes, so all is kept, or the terminals and inner nodes of the devices named. `.trannoise`: all, which `tnoise` asserts.
- **What a user loses.** Nothing: with a `.save` the file holds the saved columns alone today as well. Without a `.save` a file gets every column, as ngspice's raw file does (seen on 47: 450 vectors without, 2 with), and nothing is saved in memory.
- **The second step.** Without a `.save` and without `out=`, what the text shows is all there is: `.four`, `.fft` and `.meas` name it, and ngspice without `-r` keeps just that (`ft_savedotargs`). 26.2 to 10.4 MB at 1,000 devices. The command knows that it writes no file; a program that calls the reader as a library must say so itself, or it finds columns missing.
- **Independent in it:** nothing to share out; less is written. A card sends home only what is kept.
- **To build.** Some 45 lines in `src/text/control/session.zig` and one flag from `tools/spice.zig`. Risk: a column that a reader wants later and no card names, so an unknown name falls back to all.
- **Built, 29 December 2026** ([KM10](../../DECISIONS.md)). Folded, which the trial was too early for, 124 to 19 MB at 10,000 devices and 1,087 to 57 at 100,000, in 0.07 of the time; with `fold=0` 188 to 29 and 1,611 to 137. *What the trial had not seen:* the fold refused a transient that names its unknowns; the note on a run that gives up looks at every node, and the core tells it now; under `uic` the `.ic` cards were written into columns by the node's number; and `par()` in a `.meas` had kept every column.
- **Evidence.** measured, a machine at work. `research/four-output/KILL.md`, line A: holds. `tests/frontend/kept.zig`.

### disk-points The points of a long transient on the disk, read as if in memory: TAKEN

- **What it is.** From 16 MB on a run writes its points in blocks of 256 KB to a file without a name beside its answers. When it has ended the file is mapped and is the result's data. Whoever reads the points in their order takes them a megabyte at a time, and the one behind is let go.
- **Reasoning.** All who read a waveform but two go through it once and forward: the file, `.meas`, `.four`, `.fft`. So they need no form of their own for points that come one at a time, only that what they have read does not stay. And the names of a row change without a copy of it.
- **What it assumed.** That a disk has room for the points twice while the answers are written: the raw file's header has their number before them. ngspice goes back and fills the number in; here the file also gets names and columns that the run does not know, so that was not taken.
- **Result, 1 January 2027** ([KM12](../../DECISIONS.md)). Ten million points of seven columns, a file of 560 MB: 2,522 to @ALL@ of peak memory, the same bytes. Nothing changes under 16 MB.
- **What it taught.** A question asked at every sample, whether memory can be let go, cost `.meas` 10 to 16% more instructions though its answer was always no: a loop outside the loop costs nothing.
- **What is left.** Values inside a device, folded circuits and a `.trannoise` read every unknown at every point and keep them in memory; sweeps too, whose number of points is known before. **What would reopen it:** a user with one of these too long for memory: the spreading and the values inside a device worked out a block at a time, some 25 lines each (built for the second and taken out again, for few long runs ask).
- **In parallel:** a file a run. **On a card:** the points come home and go the same way.
- **Evidence.** measured, a machine at work. `tests/frontend/room.zig`; the test of `core.Spool`.

### four-online Harmonics summed as the steps go: DISCARDED

- **What it is.** The sums of `.four` made step by step, so that no waveform is held.
- **Why not.** With [kept-cards](#kept-cards-the-reader-hands-a-transient-the-columns-its-cards-name-taken) the waveform is one column: 1,008 points of 16 bytes, a million points 16 MB. And the last period's start is known only by its end, which a transient that stops early or is asked for other harmonics moves.
- **What would reopen it.** A `.four` of every node of 100,000 over a long run.
- **On a card.** The same: the column that leaves each step is small already.

### mem-stagger Long pieces started at different places of a page: DISCARDED

- **What it is.** Pieces of 4 KiB and more started on a page, so the same index of any two planes lies in the same set of the first cache. Each now started 640 bytes further.
- **Reasoning.** 32 KB of L1 has 64 sets of eight lines: nine planes read at one index from page starts push each other out. A branch that changed only a record's size had moved a run by 11%.
- **What it assumed.** That planes are pieces of their own. Most are cut from one allocation, so they never started alike.
- **Lesson.** The run of a test caught a real fault in it: the first piece of a new block lay at another place than the same piece in the next run, so an equal run asked the system for memory again. A memory that promises the same addresses needs one rule for a piece's place.
- **What would improve or reopen it.** Conflict misses seen by name.
- **Evidence.** 1.012 and 0.988 (15 pairs each) beside huge pages alone. [log](../../../research/memory/logs/zen2.txt)

### replay-tiles Looking and evaluating a tile at a time: DISCARDED (its line missed)

- **What it is.** Replay looks at every transistor and then evaluates the awake ones. At 100,000 the second walk was thought to find its columns gone; so both walks go tile by tile.
- **Why closed.** 0.993, 0.976 and 0.850 on logic, memory and rings of 100,000, mean 0.94 where 0.90 was asked; nothing at 10,000. On logic not one fetch from memory is saved: there the pull fetches 43% of all, on rings the packs' columns 42%.
- **Lesson.** The bound gave every pass its speed at 10,000 and called the difference the second walk's. Fetches by function, counted first, would have said which pass on which circuit.
- **What would improve or reopen it.** The whole step by tiles, pull and step control too, if 100,000 transistors in one circuit are a target; or fewer bytes in the pull's tables.
- **Evidence.** measured. [README](../../../research/tran/README.md), [lines](../../../research/tran/KILL.md), `logs/tiles-2.txt`, `logs/memory-by-function.txt`.
