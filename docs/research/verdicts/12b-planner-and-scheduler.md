# Verdicts: planner, scheduler and pool

### D-F5 Pool parks at once, never spins: DISCARDED

- **What it is.** Helpers sleep on a futex after each run.
- **Reasoning.** Helpers slept on a futex after every run and spinning was avoided, on ESpice's report of 11% of cycles spent in spin at 8 threads. The cost of the opposite choice was not seen until the bottleneck research: waking a sleeping worker takes 20 to 24 us, which is more than most Newton iterations of a small circuit. At 0.9 us a barrier (measured on 16 real cores) a short bounded spin wins, so F5's choice no longer holds and PLAN 1B replaces it.
- **What it assumed.** Evaluations of about 1 us, so a run lasted long enough to hide a 20 us wake; and a pool woken once per kernel run, several times an iteration.
- **Lesson.** ESpice's 11% was measured with a different pool on a hybrid laptop, and it was cited as if it were a law. Measure the wake on the target before choosing how to wait.
- **What would improve or reopen it.** PLAN 1B: one parallel region an analysis, spin then yield. Bytes must match for 1 and N workers.
- **Evidence.** F5 cites ESpice's 11% of cycles in spin; A2 measured the spin on two sibling vCPUs only. Best number: wake 20 to 24 us, spinning run 0.93 us (measured, 2 vCPUs). [DECISIONS F5](../../DECISIONS.md#foundation), [DECISIONS A2](../../DECISIONS.md#the-bottleneck-researchs-remaining-fixes-items-3-4-5-and-11). Code: `src/base/exec/pool.zig`; PLAN 1B replaces it.

### D-F6 Fixed 4,096-element chunks: TAKEN

- **What it is.** Chunk edges never follow the worker count, so bytes do not depend on threads.
- **Reasoning.** If chunk edges follow the worker count, the scalar tail moves and any body that is not exact per lane changes its bytes with the thread count. A fixed 4,096 makes the cut a function of the batch alone.
- **What it assumed.** 4,096 cheap elements. For BSIM4 the library already cuts by cost (57 elements a chunk at 1 us each), which left 100 transistors on two workers at most.
- **Lesson.** The property to keep is "the cut does not depend on workers". The number 4,096 was never the property. At 76 ns an evaluation a chunk worth 20 us is about 260 transistors, so the size must follow the measured cost.
- **What would improve or reopen it.** PLAN 1B: chunks sized in microseconds from the machine file, still independent of the worker count.
- **Evidence.** Argued from determinism; PLAN 1B sizes chunks in microseconds, still independent of workers. Best number: 16,384 against 4,096: 0.99 to 1.05x, within spread (measured, 2 vCPUs). [DECISIONS F6](../../DECISIONS.md#foundation), [DECISIONS A2](../../DECISIONS.md#the-bottleneck-researchs-remaining-fixes-items-3-4-5-and-11). Code: `src/base/exec/run.zig`; PLAN 1B.

### D-S2 Ready queue for the run DAG: OPEN: re-judge

- **What it is.** Start a query as soon as its prerequisites finish instead of by fixed waves.
- **Reasoning.** Queries run in waves of longest prerequisite chains, fixed before anything runs. The plan can be printed and is the same for one and many workers. The price is that a slow row holds back the independent rows of the next wave. A ready queue was deferred until the bench shows idle workers.
- **What it assumed.** One or two workers, where nothing idles. The owner's question is now independence, and this is the one place where work that is independent by construction is made to wait.
- **Lesson.** "Until the bench shows it" is only a plan if the bench has a case that could show it. No case has many queries of unequal length.
- **What would improve or reopen it.** Add one bench case: 16 operating points, then 16 transients of very different length, on 16 cores. Kill the queue if the fixed waves keep idle time under 10%. Key the queue by wave and row, never by completion time, or bytes will depend on timing.
- **Evidence.** Waves are printable and independent of the worker count; a slow row holds back the next wave. Best number: no number. [DECISIONS S2](../../DECISIONS.md#scheduler-and-planner). Code: `src/session/sched/schedule.zig`.

**2026-12-22, campaign (machine).** Not now. Independence that costs nothing, but only for sessions of many unlike queries, which no case of the goal is. [report](../../../research/campaign/machine/REPORT.md)

### D-S3 Lane family placed once from the session's population: TAKEN

- **What it is.** Rows of one analysis on one pattern form one batch, cut at 16,384 lanes.
- **Reasoning.** Rows of one analysis on one pattern form one batch, placed once from the session's whole population. Placing each cut batch alone could send one family to two devices.
- **What it assumed.** Lanes are cut at 16,384, a card's figure. On a CPU a batch that leaves L2 is slower; round 5 found 64 lanes an entry best (PLAN step 4).
- **What would improve or reopen it.** PLAN step 4 "wide batches: 64 lanes an entry".
- **Evidence.** ESpice's rule 5. Best number: no number. [DECISIONS S3](../../DECISIONS.md#scheduler-and-planner). Code: `src/session/sched/requests.zig`.

### D-S4 Narrow waves run batch by batch with the whole pool: OPEN: re-judge

- **What it is.** Avoids a nested pool; a wide wave gives each batch one worker.
- **Reasoning.** The pool cannot be entered twice, so a wave has two modes: many batches with one worker each, or few batches in turn with all workers. With 16 workers and, say, 5 transients of 300 transistors, the first mode leaves 11 cores idle and the second gives each circuit 16 cores it cannot use (circuits under about 1,000 devices run best on one worker, PLAN 1B).
- **What it assumed.** Two cores.
- **Lesson.** The rule tests "fewer batches than workers", not "is one batch worth more than one worker". The second question is the one PLAN 1B answers.
- **What would improve or reopen it.** Give each batch as many workers as its size repays, and run batches side by side in those teams. Test: 5 transients of 300 transistors on 16 cores should take the time of the longest one. Kill under 2x over today's rule.
- **Evidence.** The pool is not reentrant. Best number: no number. [DECISIONS S4](../../DECISIONS.md#scheduler-and-planner), [DECISIONS S6](../../DECISIONS.md#scheduler-and-planner). Code: `src/session/sched/run.zig`.

### D-P3 Placement margin 1.3: TAKEN

- **What it is.** A card must win by 1.3x before work moves.
- **Reasoning.** Moving work costs more than a wrong stay, so a card must win by a margin. ESpice's 3.3 was the largest error of a hand-built price table and kept a deck on the host that a card ran 5.6x faster; 1.3 puts every recorded deck on its measured winner except one whose device had no row.
- **What it assumed.** ESpice's laptop prices.
- **What would improve or reopen it.** Refit after the GPU path exists, from the ledger's estimate against actual time.
- **Evidence.** ESpice's calibrated tie margin; 3.3 kept a 5.6x winner on the host. Best number: every recorded ESpice deck lands right except `txl_wide_batch_1000` (replayed fixture). [DECISIONS P3](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: `src/session/plan/place.zig`.

### D-P4 Rent or buy for a card factor: TAKEN

**2026-12-24.** The rule stands; its code is out of the core until a path needs it ([CORE-CUT](08c-gpu-placement.md#core-cut-the-first-card-path-out-of-the-core-taken)).

- **What it is.** Move one circuit's factor to a card after the saved time reaches 1.3x the table build.
- **Reasoning.** Nobody knows in advance how long a pivot order lives. Rent (factor on the host) until the time a card would have saved equals 1.3x the cost of moving, then buy. The bound is within a constant of the best choice made with foresight.
- **What it assumed.** A card factor worth buying. Round 4 found today's device factor only equals 8 host cores, so nothing is bought yet.
- **What would improve or reopen it.** The card path of requests 45 and 46.
- **Evidence.** Pure function, tested on ESpice's rows; no factor runs on a card yet. Best number: no number. [DECISIONS P4](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: `src/session/plan/cost.zig`.

### D-P5 Host-ceiling gate (H1): TAKEN

**2026-12-24.** The rule stands; its code is out of the core until a path needs it ([CORE-CUT](08c-gpu-placement.md#core-cut-the-first-card-path-out-of-the-core-taken)).

- **What it is.** Refuse a card when the part left on the host bounds the gain.
- **Reasoning.** If the part that stays on the host already takes as long as the whole host run, no card can win, whatever its price. This needs no card number and decided 9 of ESpice's 20 recorded decks, all correctly.
- **What it assumed.** Host evaluation at about 1 us. With evaluation 12x cheaper the host part becomes a larger share, so the gate will refuse a card more often, which is right.
- **What would improve or reopen it.** None.
- **Evidence.** Decided 9 of 20 ESpice decks. Best number: 9 of 20 decks (replay of ESpice walls). [DECISIONS P5](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: `src/session/plan/place.zig`.

### D-P6 Thread count from measured scaling rows: OPEN: re-judge

**2026-12-23.** Still empty of rows. Until a row is there, a transient's count comes from r5-place and es-cap8, so a missing row now means four that follow or eight, not everyone.

- **What it is.** Cheapest of 1 and the measured counts.
- **Reasoning.** The planner takes the cheapest of one thread and the thread counts a scaling row measured. No machine file has such a row, so the choice never happens and the caller's pool decides. It was recorded as "complete" in the fidelity audit with that remark.
- **Lesson.** A rule whose input nothing writes is not built. The same fault held B5 (`digital_share`) and N2 (`krylov_iterations`) off until an audit looked for features nobody filled.
- **What would improve or reopen it.** Let the calibrator write rows for 1, 2, 4, 8 and 16 workers on a real host and check the plan on `tran_chain_100` (one worker) and `tran_chain_10k` (all).
- **Evidence.** No machine file holds a measured scaling row, so the choice is empty today. Best number: no number. [DECISIONS P6](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: `src/session/plan/place.zig`, `src/session/calibrate/host.zig`.

### D-P10 Price kernels from an operation census (K4): DISCARDED as a count of operations (a count of bytes with the spills works on the two cards we have)

**2026-12-22, campaign, both paths.** Tested on the pair the card batch measured. By operations BSIM4 should take 0.15 ns on an H100 and 0.5 on an A100; it takes 0.441 and 0.754, and no one factor joins them. What does is memory: 232 bytes in and out and 504 or 528 spilled a thread, written and read, at the measured copy rate. One kernel is one point, so this is a lead for the planner and not a rule. **It says where the time goes:** four fifths of those bytes are spills. A kernel that fits its registers could approach 0.15 to 0.2 ns on an H100, at most a tenth of the loop there (R4-K4 is the check that would watch it). [arithmetic](../../../research/campaign/last/logs/census.txt).

- **What it is.** Count divides, square roots and multiplies per kernel and weigh them per card.
- **Reasoning.** Pricing a card kernel from its count of divides and multiplies needs no card. It was left out because every price today is a measured row. A production model on an uncalibrated card has no row, so the planner can only refuse.
- **What would improve or reopen it.** After BSIM4 runs on a card, predict its time from the census and compare. Kill if the error is over 1.5x; then keep refusing.
- **Evidence.** No consumer was built; the weight "8 multiplies a divide on H1" has nowhere to go. Best number: no number. [DECISIONS P10](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: missing.

**2026-12-22, campaign (machine).** Not now. The card batch has the pair of numbers that tests it (BSIM4 counted, 0.555 ns on an H100 and 0.912 on an A100). Only a planner that must price an unseen card needs it. [report](../../../research/campaign/machine/REPORT.md)

### D-A2 Bounded spin before sleeping: TAKEN

- **What it is.** After a parallel run, workers spin for about the time a wake would take before they sleep, and the caller spins for them.
- **Reasoning.** Built and reverted. In a microbenchmark a run inside the spin cost 0.93 us against 22.6 to 24.2. In the bench it lost on five of seven cases (0.84 to 0.97x), because the host's two processors are two threads of one core: a spinning thread takes half the working one's units.
- **What it assumed.** Sibling threads. On 16 separate cores round 5 measured a 0.90 us barrier.
- **Lesson.** The finding was correct for the machine and wrong as a verdict on the idea; the decision said so and named the reopening condition, which is why it could be reopened quickly. The first runs, not interleaved, had shown a gain that was noise.
- **What would improve or reopen it.** PLAN 1B, starting from commit 9c2599b.
- **Evidence.** Lost on sibling threads (0.84 to 0.97x on five of seven); 0.93 us a run in the microbenchmark. Best number: barrier 0.90 us at 16 real cores (PLAN 1B). [DECISIONS A2](../../DECISIONS.md#the-bottleneck-researchs-remaining-fixes-items-3-4-5-and-11). Code: body at commit 9c2599b; `src/base/exec/pool.zig`.

**2026-12-22, campaign.** Settled by logged counts at measured prices. `tran_chain_10k` may take 80 ms for 50x; a pool that sleeps pays 20 us in each of its 580 rounds even with one region a round (11.6 ms), and 0.6 to 1.5 s with the regions the core forks today (51,652). A spinning one pays 0.92 us, measured on 16 real cores. The loss on the bench host was its two threads sharing one core. What remains is only to build it (plan 1B). [report](../../../research/campaign/evaluations/REPORT.md).

### ES15-Outer Whole runs side by side before threads inside one run: TAKEN

- **What it is.** Give cores to independent runs first, split one run only when cores are left.
- **Reasoning.** Two independent circuits on two cores need no barrier, no shared line and no waiting inside a step. ESpice's own numbers say eight cores return two to three times more that way. HSPICE's manual draws the same line. The core's scheduler has only the two modes of D-S4.
- **What it assumed.** Old engines, separate processes, a laptop with two kinds of core.
- **Lesson.** This is independence that needs no new mathematics. It was researched for sweeps and never carried into the plan for transients.
- **What would improve or reopen it.** 16 transients of 300 transistors on 16 cores: one team of one core each against a pool of 16 in turn. Expect over 10x; kill the special rule if D-S4's existing mode already gives it.
- **Evidence.** In ESpice eight cores returned 5.7 to 7.3x as eight runs and 2.1 to 3.1x as eight lanes of one run. Best number: 7.3x against 3.1x (measured, ESpice; two deck sets). [15-design-sweeps, 6](../sources/espice/15-design-sweeps.md#6-does-parallel-across-runs-always-beat-series). Code: `src/session/sched/run.zig`.

**2026-12-22, campaign (machine).** Take. Independent runs need no idea to be parallel: a core a run first. Its test (16 transients on 16 cores) is in modal-wanted.tsv. [report](../../../research/campaign/machine/REPORT.md)

### ES15-Job A machine-file row for throughput of J runs at once: OPEN

**2026-12-22, campaign, both paths.** Waits for 16 real cores: a row of the calibration, taken in run 5 of PRIORITY.md. A forecast that takes J cores for J times the speed is wrong by up to 1.5x (measured in ESpice).

- **What it is.** Price a batch from the measured gain of many runs, by circuit size.
- **Reasoning.** Outer scaling falls with circuit size (17.0 to 11.1x from 855 to 8,505 unknowns) as runs fight for cache and memory. A planner that assumes J cores give J is wrong by 1.5x.
- **What would improve or reopen it.** One calibration row a size class. Do it with the thread rows of D-P6.
- **Evidence.** 24 processes gave 17.0x at 855 unknowns and 11.1x at 8,505. Best number: 17.0x (measured, ESpice laptop). [15-design-sweeps, 5](../sources/espice/15-design-sweeps.md#5-cpu-or-gpu-for-a-batch-of-r-runs). Code: missing; `src/session/calibrate/host.zig`.

**2026-12-22, campaign (machine).** Not now. One row a size class, with the thread rows; needs many cores to measure. [report](../../../research/campaign/machine/REPORT.md)

### ES15-Lane Six rules that keep a lane independent of its batch: TAKEN

- **What it is.** Pivots from the template, no batch-wide retry, choices by size alone, fall back per lane, place once, draw by (generation, candidate).
- **Reasoning.** A lane's bytes must be a function of the circuit, its own values and the backend. Every rule removes one way a neighbour can leak in; the core tests it by running each lane alone.
- **Lesson.** ESpice listed seven leaks, all from sharing one pivot order and retrying as a group. K2's choice of per-lane pivots came from that list.
- **What would improve or reopen it.** The lane factor (SO6) relaxes it knowingly for lone transients.
- **Evidence.** ESpice broke them at seven places on the card. Best number: no number. [15-design-sweeps, 7. Determinism](../sources/espice/15-design-sweeps.md#7-determinism). Code: `src/session/sched/`, `tests/schedule.zig`.

### ES15-Gen An optimiser generation as a row of the plan: TAKEN (in the reader)

**2026-12-27, built (NL42).** The owner wants sizing in the simulator. A generation is a list of passes of the deck, which `runs.zig` runs side by side as it does steps; the core has no part in it, so no plan shows it and nothing cancels a straggler. Least squares from four starts fill 16 cores with five parameters (24 runs a generation). What decided was not the batch but the model: on slopes alone 2,123 runs, with the bends of every goal 347, on a two-stage op-amp whose best score is known. On a card: 24 lanes are far under what pays for a launch; corners or a Monte Carlo at every point would fill one.

- **What it is.** Measures of one generation feed the rows of the next inside the DAG.
- **Reasoning.** Inside the plan a generation can be printed, cancelled and mixed with other work; outside it is a loop nobody can schedule. The brief advises keeping the optimiser outside for everything beyond the deck's own cards. The core has no netlist cards, so nothing asks for it.
- **What would improve or reopen it.** Only if the owner wants sizing in the core. The estimator's request loop (R9) already has the right shape.
- **Added 2026-12-22 (check): which methods, in which order.** [ESpice 15, 9](../sources/espice/15-design-sweeps.md#9-open-decisions-for-the-owner) advises pass/fail K-section first ([ES15-Ksec](#es15-ksec-k-section-search-for-pass-or-fail-taken-cards-and-idle-cores-only)), then least squares from many starts on tangents, then one population method; several dampings an iteration would fill a batch but leave HSPICE's stopping rule. Estimates, nothing run.
- **Evidence.** A brief, nothing built; the core has no optimiser and no measure rows. Best number: no number. [15-design-sweeps, 2](../sources/espice/15-design-sweeps.md#2-the-frontend-shape), [15-design-sweeps, 8](../sources/espice/15-design-sweeps.md#8-verdict-and-stages). Code: missing.

**2026-12-22, campaign (machine).** Not now. Sizing is outside the goal. [report](../../../research/campaign/machine/REPORT.md)

### ES15-Ksec K-section search for pass or fail: TAKEN (cards and idle cores only)

**2026-12-27, built (NL42).** `method=bisection` and `passfail` of a search try seven values a generation, on the host: runs of a deck use one core each there, so eight idle ones are the rule. Fixed at seven, for the bytes.

**2026-12-22, campaign (exact).** Its line was 1.2x at 16 workers against the better loop: it fails there, since a run that is itself parallel uses the cores (1.00x). It wins where lanes are free: on a card K = 31 runs cost a launch what one does under 4,096 elements, and the ten halvings of a 100 ps bracket become two rounds. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** Try K points a round where bisection tries one.
- **Reasoning.** Bisection waits for each answer. K points at once cut the interval by K + 1 a round: more runs, fewer rounds, and the runs are independent. Good only when cores are idle.
- **What would improve or reopen it.** A few lines over the sweep analysis, for set-up and hold searches. Kill if no user asks for them.
- **Evidence.** 20 rounds become 7 with 7 points. Best number: 2.9x fewer rounds (argued). [15-design-sweeps, 4](../sources/espice/15-design-sweeps.md#4-which-optimizers-fit-a-batch). Code: missing.

### ES15-Cancel Cancel stragglers and stop early: TAKEN (the early stop)

**2026-12-22, campaign (exact).** Sixteen supplies from 0.85 to 1.30 V: iterations a lane differ by 8% (1,034 to 1,120 and 589 to 639), so a batch that waits for its last lane wastes 4%. The decision of the sampling block is known after 30% of its steps: stopping there is worth 3.3x. The first half of the idea is the one that pays, on cores and on a card alike. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** End a point when its measure is known, cancel the rest of a generation.
- **Reasoning.** A synchronous batch ends with its slowest lane. The scheduler has no way to stop a run whose measure is already known. ESpice has the first half (`early_stop`, `abort_after`) and names the second as missing.
- **What would improve or reopen it.** Needs measures inside the run, which the core lacks. Low until sweeps with measures exist.
- **Evidence.** A synchronous batch waits for its slowest member. Best number: no number. [15-design-sweeps, 6](../sources/espice/15-design-sweeps.md#6-does-parallel-across-runs-always-beat-series). Code: missing.

### ES15-Split One batch split between host and card: OPEN

**2026-12-22, campaign, both paths.** Waits for run B, and then needs no run of its own. If a card does a batch c times faster than the cores, both together gain (1 + c) / c over the card: 1.6x at c = 1.7, and under its kill line of 1.25x from c = 4. Host and card may differ in the last digits now (owner), so rows from two sides are allowed.

- **What it is.** The first share of rows on the card, the rest on the cores, at once.
- **Reasoning.** While the card runs its share, the host's cores are idle. The model predicts 6.4 s where either side alone takes 9.45 or 14.6. Two results of one sweep would then come from two backends.
- **What it assumed.** That host and card differ in bits. Our hand-written kernels are bitwise equal on four cards, so the objection may not hold here.
- **What would improve or reopen it.** After the card path exists. Kill under 1.25x over the better side.
- **Evidence.** Predicts 6.4 s against 9.45 (card) and 14.6 (host) at 8,192 lanes. Best number: 6.4 s (model). [15-design-sweeps, 5](../sources/espice/15-design-sweeps.md#5-cpu-or-gpu-for-a-batch-of-r-runs). Code: missing.

**2026-12-22, campaign (machine).** Not now. After a card path exists. [report](../../../research/campaign/machine/REPORT.md)

### BN-Inner Price the lanes inside one query: TAKEN

- **What it is.** Tell the planner that a sweep or an AC run holds 101 independent points.
- **Reasoning.** The planner sees a query. A sweep of 1,024 points or 101 frequencies is one query with its independence hidden inside, so it is priced as one lane, 1,194 times under its real cost on one case. Threads, width and any card are chosen from that price.
- **Lesson.** The largest supply of independent work is invisible to the part that hands out work.
- **What would improve or reopen it.** One number from each analysis: its inner lane count. Kill nothing; it only corrects a price.
- **Evidence.** `features.lanes` is 1 for `dc` and `ac`, so a sweep's factor is priced as one operating point's: actual over estimate 1,194. Best number: 1,194x wrong price (core). [BENCH, 13](../../BENCH.md#13-the-small-signal-cases). Code: missing; `src/session/run/features.zig`.

**2026-12-22, campaign (machine).** Take. The same kind of mistake as today's width: the planner decides from a price that is wrong by 1,194x and says nothing. One number from `dc` and `ac`. [report](../../../research/campaign/machine/REPORT.md)

### ES15-Stream Compute measures while running and keep no waveforms: OPEN

**2026-12-22, campaign, both paths.** A feature of batches, plan step 5 (B4 and lane batches). The core must offer: a list of saved unknowns or measures in the query, and an accepted point handed to a measure in place of the record. Saved unknowns first.

- **What it is.** For a sweep or ensemble that asks only for measures, evaluate each measure as points are accepted and store none of the waveform.
- **Reasoning.** A 1,000-row sweep in ESpice fell from 6.5 GB to 168 MB. Waveforms, not factors, were the larger term of a batch's memory, so this decides how many lanes fit.
- **Assumed; does it still hold?** Yes, and more so: the core records every unknown of every lane, and growing that array is 9.7 us of a 47 us step on `tran_post_200` (mem-wave). An ensemble of 1,024 lanes writes it all.
- **Improve or reopen.** `Report` takes a list of measured or saved unknowns; the rest is never written. Test: peak memory and time of `ensemble_op` in transient at 1,024 lanes. Saving chosen unknowns alone is half of it and simpler.
- **Evidence.** [ESpice 15, 6.](../sources/espice/15-design-sweeps.md#6-does-parallel-across-runs-always-beat-series). Added 2026-12-22 by the check: no row, verdict or topic held it.

**2026-12-22, campaign (machine).** Not now. Saved unknowns first; matters for ensembles, not for one large circuit, where the waveform is 1 to 5% of a run. [report](../../../research/campaign/machine/REPORT.md)

### search-surface A search on a surface through every measure: OPEN

- **What.** Cubic radial functions and a plane through all points so far, for each measure and not for the score; a round of 16 asks where the surfaces say that the score is least, within several distances, and half of it around there.
- **Counted, 28 December 2026,** four problems, ten starts each, the built search ported and checked by its 347 runs. To within 1% of the best on 16 cores: 4 runs' time for 19 (5 sizes), 22 for 111 (12), 49 for 167 (12 at five corners). On one core 64, 312 and 770 runs for 233, 1,449 and 2,565.
- **Its line is missed.** At 12 sizes it reached from 8 starts of ten, for the last per cents of a curved valley need slopes; at 22 sizes it stopped at 0.25 to 0.42 where the built search goes on to 9e-5.
- **Corrected, 29 December 2026.** The built search's ten starts were nearly one, for its first round is a fixed spread. With ten spreads it arrives from 10, 5, 10 and 0 of ten, the surface from 10, 7, 10 and 0; the 9e-5 at 22 sizes was one lucky way, and the middle of ten is 0.014, as CMA-ES's 0.011. On one core the surface takes 0.53, 0.93 and 0.49 of its time where both arrive. So the surface is the better way up to 12 sizes and no way at 22 ([section 7](../../../research/parallel/README.md)).
- **Lesson.** The measures are smooth and their score is not: a surface of the score, which is what Bayesian optimization has, never came near.
- **Independent:** the runs of a round, on cores. 256 a round, for a card, met its line: 2, 13.5 and 4 rounds for 9, 27 and 9. **Next.** Ten rounds of it, then the four ways of the built search. [Record](../../../research/parallel/README.md).

### search-crowd A search by large generations: DISCARDED

- **What.** CMA-ES with 16, 64 and 256 a generation; a Gaussian process of the score with 16 and 64 draws a round; the built search with four lengths of step a round.
- **Counted, 28 December 2026.** CMA-ES reaches nearly always and late: 64, 350 and 512 runs' time on 16 cores at its best width, for 19, 111 and 167. The process of the score reached from 7 starts of 80. Four lengths of step cost 2 to 3 times the runs for no fewer rounds, and end worse at 12 sizes from nine starts of ten.
- **Asked again on equal terms, 29 December 2026, and open for 22 sizes.** The program's own goals, twenty starts that really differ, equal runs, the line written first ([section 8](../../../research/parallel/README.md)). With 22 sizes and 8,000 runs CMA-ES ends in the middle at 0.0134 and the built search at 0.180, 6 and 0 of twenty under 0.01; with 12 and 2,000 runs the built search is better, 11 and 0 of twenty within 1% of the least. One circuit a size; with thirteen goals more on the same circuit the two end alike. Several short climbs in place of one are worse on both. The owner decides whether it is built.
- **Several climbs in place of one,** 21 problems a size: with the runs of one long climb four spreads end at 0.163 for 0.022 in the middle with 12 sizes and at 0.514 for 0.173 with 22. **The default end** (`itropt=20`) costs more than any of this: 1.59 on the mean for 0.42 with 22 sizes ([section 9](../../../research/parallel/README.md)); the owner decides.
- **A better answer?** On one problem of four: CMA-ES met every goal of `folded22` from two starts of ten, where the built search stops at a score of 9e-5. The line asked for two problems.
- **On a card.** More rounds than the built search has, and no card runs these analyses. [Record](../../../research/parallel/README.md).
