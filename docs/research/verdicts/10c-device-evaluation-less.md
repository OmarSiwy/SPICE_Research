# Verdicts: evaluating less, staging less

Replay and bypass, acceptance, values-only, root staging. Topic: [10-device-evaluation.md](../10-device-evaluation.md). Ledger: [ideas.tsv](../ideas.tsv).

Prices today: a BSIM4 evaluation 76 to 87 ns (prototype and VerA fork; 80.5 on Zen 4), a barrier 0.90 µs at 16 workers (real cores). Earlier verdicts often used 900 ns and 20 µs. `OPEN: re-judge` marks a discard those prices may undo. "Argued here" marks arithmetic of this file, not of a source.

### r5-R1 First-order replay, device side (r5 timeloop R1, r5 small S1): pointer to r5t-R1

**Settled 2026-12-22.** One idea, one verdict: [r5t-R1](04a-steps-and-skipping.md#r5t-r1-first-order-replay-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status planned; Evaluations left at 1 µV: 17,040 of 58,800 (`tran_chain_100`), 26,940 of 5.88 million (`tran_chain_10k`), 5,483 of 95,000 (`tran_post_200`). Same grid, rejections and iterations in all seven cases, waveforms within 4.6e-13 V. Confirmed by a second author on another model and engine.; best number 3.5x to 218x fewer on 7 quiet cases, 1.4x to 2x on busy logic (prototype).

- **What it is.** A device whose terminals moved at most `vntol` since its last evaluation keeps its linear model. Keep per element `x_ref`, `f_ref`, `q_ref` and the staged `g`, `c`. After the gather, in lanes: `m = max |x - x_ref|`. If quiet, write `f = f_ref + g dv`, `q = q_ref + c dv`; else append to a pending list. Evaluate the list in full vectors, store new references. Never quiet: a limited element, one whose Vds changed sign, one with a non-finite move. The decision is per element, so bytes do not depend on workers. Time-loop side: `04-transient-and-time.md`.
- **Reasoning.** Evaluations left at 1 µV: 17,040 of 58,800 (`tran_chain_100`), 26,940 of 5.88 million (`tran_chain_10k`), 5,483 of 95,000 (`tran_post_200`). Same grid, rejections and iterations in all seven cases, waveforms within 4.6e-13 V. Confirmed by a second author on another model and engine. The error grows as the square of the threshold: 0.026 of tolerance at 10 µV, 1.1 at 100 µV. On busy circuits it leaves 50% (random logic) to 73% (with parasitics).

  It was priced against 780 ns an evaluation. At 80 to 112 ns with gather and scatter the test (8 to 11 ns a device, 18 ns past L2) is a tenth of what it saves, not a hundredth. It still pays: 3.9 ms on `tran_chain_100` given K1. On a circuit where 70% moves it saves about 0.3 x 90 - 10 = 17 ns a device (argued here), 15 to 20%. At 10,000 devices the test alone is 60 ms a run on one core and must be split over workers.
- **What it assumed.** BSIM4's charges are the only kinked quantity; no fold sits exactly at a trip point (one SRAM deck tested); the model reads no time or iteration number.
- **Lesson.** The algorithm as written lacked the sign-of-Vds rule its own code had. The checker's reimplementation found it: without it the error was 5.2e-8 V, not 3.9e-13. The 13 cases are unusually quiet, and headline ratios of 218x came from them.
- **What would improve or reopen it.** Kill lines in the plan: under 1.3x fewer evaluations on random logic, or any changed count. A sharper idea nobody costed: replay blocks of 8 whose lanes are all quiet, and compact only at the edges.
- **Evidence.** [r5 timeloop, 2.1 R1](../sources/r5/timeloop/REPORT.md#21-r1-first-order-replay), [r5 small, 2. Independent](../sources/r5/small/REPORT.md#2-independent-check-of-timeloops-r1), [r5 check, 7. Interactions](../sources/r5/check/REPORT.md#7-interactions); example [`replay_device_side.c`](../examples/replay_device_side.c).
- **Best number.** 3.5x to 218x fewer on 7 quiet cases, 1.4x to 2x on busy logic (prototype). **Where:** PLAN 1C; not in the code.

### r5-kink Models declare where they kink: TAKEN

- **What it is.** A list of terminal differences whose sign change forbids replay. BSIM4's charges have a corner at Vds = 0, where every resting transistor sits. The core cannot know that, so the model must say it.
- **Reasoning.** Costs 1.2% more evaluations and keeps the error quadratic in the threshold.
- **What it assumed.** One kink, at Vds = 0. Other models (diode at breakdown, HEMT, behavioural `if`) were not examined.
- **Lesson.** See r5-R1.
- **What would improve or reopen it.** A generic source: the kernel's own selects. A select whose condition is not equal in value on both sides is a kink; the compiler can list them (argued here). Test on BSIM4: the list must contain Vds = 0.
- **Evidence.** [r5 small, 2. Independent](../sources/r5/small/REPORT.md#2-independent-check-of-timeloops-r1), [PLAN, Step 1](../sources/lead/PLAN.md#step-1-the-three-that-move-everything).
- **Best number.** error 5.2e-8 to 3.9e-13 V (prototype). **Where:** PLAN 1C; no declaration in `contract.zig`.

**2026-12-22, campaign.** Tried with the rule loosened: letting Vds cross zero by up to 1 uV put the remainder of single devices at up to 550 times ce-budget's allowance and of single nodes at 230, because a corner in the charge has a first-order remainder. With the rule strict no node was over. On the total error it hardly shows (46.17 against 45.96 mV on `logic_100` with no rule at all), so a test on the total would have called it needless. For BSIM4 the one corner is Vds = 0: the audit of 5.7 million replays found no other. Other models still need the list. [report](../../../research/campaign/evaluations/REPORT.md), `ce-budget`.

### r5-pending Pending lists evaluated in full vectors: TAKEN

- **What it is.** Compact the devices that moved, then evaluate eight at a time whatever their region. Selection by a running count without a branch; the tail repeats its last element. Needs a kernel that does not care about regions.
- **Reasoning.** Lists fill 90% of eight lanes on `tran_chain_100` and 78% on `tran_post_200`: 95 and 112 ns an evaluation with gather and scatter, against 740 for VerA at width 1 (measured by the check). `small` had closed SIMD across transistors in small transients (its D2: 1.4x evaluating all, none after replay) and mixed-region groups (D3: 16.5 against 13.2 ms). Both were measured on VerA's branching code and are void with K1.
- **What it assumed.** D2 and D3: a mixed vector runs every region's branch. K1 removed that.
- **Lesson.** Two correct measurements of the old kernel nearly closed the best combination in round 5. The check caught it by testing pairs.
- **What would improve or reopen it.** None; it is part of 1C.
- **Evidence.** [r5 check, 7. Interactions](../sources/r5/check/REPORT.md#7-interactions), [r5 small, 3. Candidates](../sources/r5/small/REPORT.md#3-candidates) (D2, D3).
- **Best number.** 95 and 112 ns against 740 (measured). **Where:** PLAN 1C.

**2026-12-22, campaign (machine).** Take. As r5-eval-K2: the lists want mixed cards. Moving data was timed by the evaluations batch. [report](../../../research/campaign/machine/REPORT.md)

### r5-F2 No device evaluation when a step is accepted: pointer to r5-accept

**Settled 2026-12-22.** One idea, one verdict: [r5-accept](04a-steps-and-skipping.md#r5-accept-no-evaluation-at-an-accepted-step-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status planned; `accept` costs 279 ns a device-step, 28% of evaluations. Without it the runs take x0.89 to 0.93, on the same grid, voltages within 6.4e-14 V. Two tests with random states show the state reaches only the 5 charges, by at most 4.1e-14 relative. ESpice had found the same latches by reading (its N3: 6 to 18% of a thread).; best number run x0.89 to 0.93 (in core).

- **What it is.** Commit the last iterate's result; do not evaluate the model again for its state. BSIM4's 22 state fields hold a path sum: `q = pq + r (A(v) - pb)`; accept sets `pq += r (A(v) - pb)`, `pb = A(v)`. The sum telescopes, so with zero state `q = r A(v)`.
- **Reasoning.** `accept` costs 279 ns a device-step, 28% of evaluations. Without it the runs take x0.89 to 0.93, on the same grid, voltages within 6.4e-14 V. Two tests with random states show the state reaches only the 5 charges, by at most 4.1e-14 relative. ESpice had found the same latches by reading (its N3: 6 to 18% of a thread).

  `main` still evaluates at every accepted step (`assembly.acceptStep`). At 80 ns an evaluation the absolute saving falls by ten, but it stays the same share of evaluations, and larger with replay, since the accept pass visits every device while replay visits few.
- **What it assumed.** A constant coefficient `r`. A model whose latch coefficient moves with bias still needs it, as do `toggle` and `nand`.
- **Lesson.** ngspice accepts on the last load; the core never compared evaluation counts with it until parity work.
- **What would improve or reopen it.** A flag "state cancels" a model, proved by the random-state test.
- **Evidence.** [r5 loop audit, 1. The lead's questions](../sources/r5/audit-loops/REPORT.md#1-the-leads-questions), [r5 loop audit, 5. Fails](../sources/r5/audit-loops/REPORT.md#5-fails-by-cost) (F2), [r5 small, 2. Independent](../sources/r5/small/REPORT.md#2-independent-check-of-timeloops-r1), [ESpice 09, N3](../sources/espice/09-after-the-levers.md#n3-one-charge-evaluation-per-accepted-step); example [`path_latch.py`](../examples/path_latch.py).
- **Best number.** run x0.89 to 0.93 (in core). **Where:** PLAN step 2; `src/device/assembly/root.zig` still evaluates.

### r4-M1 Latch-free charge output (V9 `q_unlatched`): DISCARDED

- **What it is.** The device returns the charge before the path latch plus its constant; the host adds the latch. `pq + (t - pb) r`, five multiply-adds an instance on the host.
- **Reasoning.** Proposed so that bit-equal sharing (P2) could avoid re-reading charges at 0.54 to 0.57 of an evaluation. Its kill experiment was never run. In the kernels the latches are ordinary inputs and `accept` is a separate small body, so the path stays inside the kernel. If state is dropped (r5-F2) the need goes.
- **What it assumed.** P2 with 900 ns evaluations.
- **What would improve or reopen it.** Only if P2 returns.
- **Evidence.** [r4 models, 5. Candidates](../sources/r4/models/REPORT.md#5-candidates), [device interface, 7. Requests](../../DEVICE_INTERFACE.md#7-requests-to-vera) (V9).
- **Best number.** 0.55 of an evaluation a hit (argued). **Where:** checked in the contract, no caller.

**2026-12-22, campaign.** It would only have returned with P2. Sharing at a tolerance (r3-dedup) hands over the whole linear model, charges included, moved to the other device's level: no second reading of charges exists to save. [report](../../../research/campaign/evaluations/REPORT.md).

### r3-P2 Evaluate each distinct state once (P2): DISCARDED

- **What it is.** Hash the inputs, evaluate one representative, copy the rest. Key: model row, unknowns read, held values, bit-equal. 13x fewer evaluations on an SRAM and 2.1x on a chain in a toy model.
- **Reasoning.** In the core it takes 12% off one transient chain and adds 8 to 11% on sweeps, so it stays pinned. A key over the whole instance record misses on 65 to 86% of equal-voltage BSIM4 pairs, because `pq` keeps rounding from its history.

  At 80 ns the hash, the compare and the copy of 24 values compete with a tenth of the old cost. The discard holds more strongly for transients. The exception is an operating point of thousands of equal cells, where the stage memo (r5 S4, `03` topic) takes the same gain at a coarser grain: 300 evaluations to 20.
- **What it assumed.** Bit-equal voltages. Each solve returns a few units of rounding, so real circuits rarely repeat bits (r5-R1's table: 1e-15 V keeps 43,009 evaluations of 58,800).
- **Lesson.** The toy had exact symmetry. Bits are the wrong key for a quantity that comes out of a solver.
- **What would improve or reopen it.** A memory array in DC or in lockstep lanes. Kill under 30% duplicates.
- **Evidence.** [fidelity audit, 1. The fidelity](../sources/lead/FIDELITY.md#1-the-fidelity-table) (row 21), [r4 models, 4.6 P2](../sources/r4/models/REPORT.md#46-p2-evaluate-each-distinct-state-once-on-bsim4), [r3 audit, 5.2](../sources/lead/round3-AUDIT.md#52-candidates-to-register-each-with-its-kill-experiment-and-a-fallback-to-the-incumbent), [build brief, 2.5](../sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research).
- **Best number.** 13x on an SRAM toy; -12% to +11% in core. **Where:** `src/solver/nonlinear/bypass.zig`, pinned.

**2026-12-22, campaign.** Equal bits stay discarded. The memory array this verdict asked for was counted at a tolerance: see r3-dedup. [report](../../../research/campaign/evaluations/REPORT.md).

### r3-P1 Bit-equal bypass that admits the first iterate (P1): pointer to r3-P1

**Settled 2026-12-22.** One idea, one verdict: [r3-P1](04a-steps-and-skipping.md#r3-p1-bypass-that-admits-the-first-iterate-discarded-kept-as-a-pin). Below is this lane's reading, kept for its numbers. Its ledger row said: status closed: measured.

- **What it is.** Skip a device whose inputs have not changed a bit since its last evaluation. As SPICE's bypass, exact class, open from the first iterate.
- **Reasoning.** Skips 0.06 to 4.7% on BSIM4 in the core. Solver noise moves the bits. The tolerance version is r5-R1 and skips 71 to 99.5%.
- **What it assumed.** Exactness was preferred over a bound (brief decision 11).
- **Lesson.** The right idea with the wrong key; it took two rounds to try 1 µV. Nobody measured the skip rate against threshold until round 5.
- **What would improve or reopen it.** None; superseded.
- **Evidence.** [r5 timeloop, 2.1 R1](../sources/r5/timeloop/REPORT.md#21-r1-first-order-replay), [fidelity audit, 1. The fidelity](../sources/lead/FIDELITY.md#1-the-fidelity-table) (row 21).
- **Best number.** 0.06 to 4.7% skipped (in core). **Where:** pinned.

### ng-bypass ngspice's own `bypass=1`: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed: it moves waveforms by 1.6 to 3.3 mV, the same on any machine, where 1% of the 2 to 100 mV that ngspice itself is off allows 0.02 to 1 mV. Priced as well: 24 to 35% fewer evaluations are at most 4 to 6% of the loop.

- **What it is.** Skip on terminal and current tolerances, keep the old current. Zero-order: the old current is reused, not extrapolated.
- **Reasoning.** Skips 24 to 35% of evaluations, adds up to 8 iterations and moves waveforms by 1.6 to 3.3 mV on the round-5 cases; round 4 gave 15 to 32% skipped and 8 to 15% of time. First-order replay skips more and moves nothing.
- **What it assumed.** Relative tolerance as the threshold.
- **Lesson.** First order against zero order is the whole difference.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [r5 timeloop, 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates) (C12), [r4 audit, Changes](../sources/lead/round4-AUDIT.md#changes-to-the-brief-verified).
- **Best number.** 24 to 35% skipped, 1.6 to 3.3 mV (measured). **Where:** none.

### es-C4 ESpice's latency bypass and its key: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, priced: 3% of the evaluations skipped are 0.5% of the loop. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Compare each instance's unknowns and its whole record, replay its stamps. Turns itself off below one hit in five; never looks at the first iterate; re-reads the charge.
- **Reasoning.** Hits 3% on BSIM4 because eleven latch fields change every step. ESpice planned a review rule, a key from VerA's `field_use`, and first-iterate replay. r5-R1 has all three by construction: its key is the terminal voltages alone.
- **What it assumed.** Whole-record compare; array-of-structs instances.
- **Lesson.** Its counters had shown the truth in ESpice: the tolerance test failed on 3.2% of evaluations and the byte compare on 96.5%.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [ESpice 01, Facts](../sources/espice/01-hot-path.md#facts-a-change-must-respect), [ESpice 04, C4 Bypass](../sources/espice/04-levers-cpu.md#c4-bypass-that-pays-on-production-models), [ESpice 12, M7](../sources/espice/12-math-and-contract.md#m7-contract-facts).
- **Best number.** 3% hits on BSIM4 (ESpice-measured). **Where:** not ported.

### es-N6 Exact latency for charge and limit passes: DISCARDED

**2026-12-22, campaign, both paths.** On a card: cannot exist there: there is no separate charge pass to skip; one launch returns currents, charges and slopes together, and the last update moves the charges without an evaluation (ce-publish).

- **What it is.** Skip the accept-time charge pass where voltages are bit-equal. P1 applied to the acceptance passes.
- **Reasoning.** Gains 1 to 2% on MOS1 decks and loses as much on BSIM4; deleted in ESpice. With r5-F2 the passes themselves go.
- **What it assumed.** Bit equality again.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [ESpice 09, N6](../sources/espice/09-after-the-levers.md#n6-latency-for-the-charge-and-limit-passes).
- **Best number.** ±2% (ESpice-measured). **Where:** none.

### r5-eval-freeze Per-device freezing for kernel devices: DISCARDED

- **What it is.** R5 `evaluation`'s verdict that skipping cannot pay once a device costs 78 ns. A hit saves under 80 ns, and one live lane keeps its whole vector.
- **Reasoning.** It assumed that skipped and live devices share fixed vectors. Compaction into a pending list (r5-pending) breaks that, measured at 78 to 90% full. The later measurement wins: replay and K1 combine. The first half of the reasoning stands and sets the limit in r5-R1.
- **What it assumed.** Fixed vector membership.
- **Lesson.** An argument inside a report whose measurements were excellent.
- **What would improve or reopen it.** Taken as r5-R1. Watch the case of 70% awake.
- **Evidence.** [r5 evaluation, 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates), [r5 check, 7. Interactions](../sources/r5/check/REPORT.md#7-interactions).
- **Best number.** none. **Where:** superseded by PLAN 1C.

**2026-12-22, campaign.** The argument it rested on is refuted by counts on the lists of real runs: live devices are packed, and 97 to 100% of the lanes are full at 10,000 transistors, 89 to 98% at 1,000, 63 to 81% on a chain where 9 to 29 devices are awake. [report](../../../research/campaign/evaluations/REPORT.md), `batches.py`.

### r5-patent-replay No pre-summed matrix of skipped devices (O-BA): TAKEN

- **What it is.** A rule for replay: a skipped device's stamps are read from its own cells. US 10,002,217 (listed active, adjusted expiry 2037-03-19) recites a per-device bypass whose conductance or capacitance is preloaded in an aggregation matrix.
- **Reasoning.** Summing skipped stamps once would save assembly. The owner's rule forbids it, and pull assembly reads each device's cells anyway. No report draws a legal conclusion; only page summaries were read.
- **What it assumed.** Replay stays per device.
- **Lesson.** An optimisation nobody should rediscover: it looks natural.
- **What would improve or reopen it.** The owner reads the claims.
- **Evidence.** [PLAN, Binding rules](../sources/lead/PLAN.md#binding-rules), [r5 timeloop, 2.1 R1](../sources/r5/timeloop/REPORT.md#21-r1-first-order-replay), [r5 small, 2. Independent](../sources/r5/small/REPORT.md#2-independent-check-of-timeloops-r1).
- **Best number.** none. **Where:** DECISIONS O-BA.

### r3-P3 Values-only evaluation while the factor is kept (P3): pointer to r3-P3

**Settled 2026-12-22.** One idea, one verdict: [r3-P3](03-operating-point-and-newton.md#r3-p3-residual-confirmed-step-open-passed-with-ce-publish-the-owner-decides). Below is this lane's reading, kept for its numbers. Its ledger row said: status owner ruled out; best number 61 against 78 ns (prototype).

- **What it is.** Evaluate residuals without partials on iterates that reuse the matrix. The kernel's `values` body, or VerA's family without lanes.
- **Reasoning.** The ratio of values-only to full time fell short of the assumed 0.37: 0.57 to 0.62 on BSIM4 and 0.67 to 0.72 on PSP103 for VerA (round 4, audited), 61 against 78 ns for the kernel: at most 22% saved. The factor is now 4 to 6 µs where evaluation of 200 devices is 16, so reusing it saves less too. The owner rejected its shape in ESpice (C2) because it needs an accuracy number of the simulator's own.
- **What it assumed.** Dear partials and a dear factor. Both fell. The discard holds on the CPU for small circuits.
- **Lesson.** A flop ratio was used as a time ratio for two rounds: lanes are packed, values are not.
- **What would improve or reopen it.** `OPEN` in one place: thick post-layout, where a factor costs 100 evaluations of the matrix; then the question is the owner's rule, not the kernel.
- **Evidence.** [r5 evaluation, 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates), [r4 models, 4.1 Values](../sources/r4/models/REPORT.md#41-values-only-against-dual), [r4 audit, 1. Rerun](../sources/lead/round4-AUDIT.md#1-rerun), [build brief, 6. Open](../sources/lead/circuit-core-build-prompt.md#6-open-decisions-take-the-default-log-it).
- **Best number.** 61 against 78 ns (prototype). **Where:** `values` body exists on branch `vera`.

### last-iterate Values-only last iteration: OPEN

- **What it is.** The confirming iterate only needs its residual, not a new matrix, factor and solve. ngspice accepts `x_k` after computing `x_k+1`; the last factor and solve of every step give a verdict and nothing else.
- **Reasoning.** At two iterates a step this is up to half of the factor and solve work and 22% of half the evaluation. It needs a residual test of the core's own in place of ngspice's delta test. The owner kept it off by default.
- **What it assumed.** ngspice's published-iterate rule. ESpice saw nine oracle decks fail when the later iterate was published.
- **What would improve or reopen it.** The owner's decision. `03` and `04` topics hold the iteration side.
- **Evidence.** [ESpice 01, Facts](../sources/espice/01-hot-path.md#facts-a-change-must-respect), [PLAN, Not built](../sources/lead/PLAN.md#not-built-and-why).
- **Best number.** at most half of factor and solve (argued). **Where:** off.

### V5 Residual-only entry with the same bits (V5): TAKEN

- **What it is.** Currents and charges without partials, equal to the full evaluation's values. The family that carries only the lanes a body reads. In the kernels a body `values`.
- **Reasoning.** Exact by construction: a value never reads a lane. Used for the defect audit and event checks. RT's body compiles to the same code as a hand-written one.
- **What it assumed.** Kernels: the `values` body follows the same graph; equality there is a test, not a construction.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [device interface, 3. Scalar](../../DEVICE_INTERFACE.md#3-scalar-families), [device interface, 7. Requests](../../DEVICE_INTERFACE.md#7-requests-to-vera).
- **Best number.** 0.57 to 0.62 of a full evaluation (measured). **Where:** in no code since 26 December 2026 ([DECISIONS D20](../../DECISIONS.md)).

### r4-evalQ One pass for currents and charges (`evalQ`): TAKEN

- **What it is.** Never evaluate a model twice for `f` and `q`. VerA's `eval`, `q` and `evalQ` share one core and differ in what they return.
- **Reasoning.** `eval` plus `q` costs 1.64 to 1.72 times one `evalQ` on BSIM4 and 1.89 to 1.96 on PSP103 (audited). A charge-only pass is 0.90 to 0.96 of a values-only evaluation, not the 34% ESpice read from code size.
- **What it assumed.** Holds for kernels too: DC saves 27 of 78 ns by dropping charges.
- **Lesson.** Code size is not time.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [r4 models, 4.5 evalQ](../sources/r4/models/REPORT.md#45-evalq-against-eval-and-q), [r4 audit, 1. Rerun](../sources/lead/round4-AUDIT.md#1-rerun).
- **Best number.** 1.64 to 1.96x (measured). **Where:** `src/device/vera/evaluate.zig`.

### r5sm-S2 Root staging: pointer to r5s-S2

**Settled 2026-12-22.** One idea, one verdict: [r5s-S2](02b-assembly-and-reductions.md#r5s-s2-root-staging-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status building; Assembly fell from 5.0 to 0.14 ms on `tran_chain_100` and 13.5 to 0.3 on `tran_post_200` with source elimination (prototype). It also shrinks the pattern: sorting 142 entries a transistor is nearly all of the symbolic step. The check notes that K1 already gives the 24 columns, so only the pattern half and S3 remain.; best number 5.0 to 0.14 ms (prototype).

- **What it is.** Stage a collapsed transistor's terminal rows, not its 18 unknowns. After `collapse`, sum the rows of one root inside the evaluation: 4 currents, 16 conductances, 5 charges and 20 charge partials instead of 142 outputs. With a kernel: 24.
- **Reasoning.** Assembly fell from 5.0 to 0.14 ms on `tran_chain_100` and 13.5 to 0.3 on `tran_post_200` with source elimination (prototype). It also shrinks the pattern: sorting 142 entries a transistor is nearly all of the symbolic step. The check notes that K1 already gives the 24 columns, so only the pattern half and S3 remain. The step bound needs each node's charge: the kernel stages row charges and ngspice's own rule reads those (branch `vera`, SC2).
- **What it assumed.** The card collapses its internal nodes. Cards with resistances keep 7 free nodes (136 ns).
- **Lesson.** Staging what the model writes, instead of what the matrix needs, cost an evaluation's worth of memory traffic for the project's whole life.
- **What would improve or reopen it.** Assembly over 1 µs an iteration on `tran_chain_100` kills it.
- **Evidence.** [r5 small, S2 and S3](../sources/r5/small/REPORT.md#s2-and-s3-root-staging-and-source-elimination), [r5 check, 7. Interactions](../sources/r5/check/REPORT.md#7-interactions); example [`root_staging.py`](../examples/root_staging.py).
- **Best number.** 5.0 to 0.14 ms (prototype). **Where:** PLAN step 2; branch `vera`: `src/device/assembly/staged.zig`.

### r5-S3 Source elimination: pointer to r5s-S3

**Settled 2026-12-22.** One idea, one verdict: [r5s-S3](02b-assembly-and-reductions.md#r5s-s3-source-elimination-taken). Below is this lane's reading, kept for its numbers. It was `r5-S3` here, an id the solver report uses for its AC kernel. Its ledger row said: status planned; 5.0 to 0.14 ms with root staging (prototype).

- **What it is.** Nodes held by grounded ideal sources leave the matrix. Drop their rows and columns, read their voltage from the source table. Keep testing the branch current: without it the prototype took 571 iterations, not 589. The matrix side is in `06-linear-solver.md`.
- **Reasoning.** A transistor on a rail then stamps 2 currents and 4 conductances. It also removes the need to match off the diagonal.
- **What it assumed.** Grounded sources or trees of them. Floating sources were not tried.
- **What would improve or reopen it.** Any changed count.
- **Evidence.** [r5 small, S2 and S3](../sources/r5/small/REPORT.md#s2-and-s3-root-staging-and-source-elimination).
- **Best number.** with S2: 5.0 to 0.14 ms (prototype). **Where:** PLAN step 2.

### r5-F4 `shift` without a search: TAKEN

- **What it is.** Carry a limited device's currents back to the iterate without looking up its layout on every call. After limiting, `f += g (x - x_limited)`. The core searched each partial's row on every call and shifted even when nothing was limited.
- **Reasoning.** 21.7% of `op_chain_10k`'s instructions. A table a model gives x0.91 and x0.89 on the two chains; with huge pages x0.77 and x0.75 (in a scratch copy of the core). On branch `vera` the entry does it itself ("carry in the library").
- **What it assumed.** Calls of two instances. K1 with 9 partials makes it nearly free in any form.
- **Lesson.** A cost inside a named region, found only by a sampler.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [r5 loop audit, 5. Fails](../sources/r5/audit-loops/REPORT.md#5-fails-by-cost) (F4), [r5 small, 1. Where](../sources/r5/small/REPORT.md#1-where-the-time-goes-today-and-the-floor).
- **Best number.** `op_chain_100` x0.89 (in core copy). **Where:** PLAN step 2; branch `vera`.

**2026-12-22, campaign (machine).** Take. 2.1 to 2.7 ns a transistor (in core, runners). Built in the library entry; now 2% of the region. [report](../../../research/campaign/machine/REPORT.md)

### W7 One evaluation call a wave: TAKEN

- **What it is.** The operating-point start evaluates a stage's transistors in one call. P4 calls the library with 2 instances. With K2 and K4, one n and one p are one DC call.
- **Reasoning.** FIDELITY counted 1,546 ns an evaluation in two calls and 951 in one. With the kernel the pair takes 269 ns as one width-2 DC call (prototype), but round 5 still prices a wave at 830, about 500 of it the cost around a call. A stage memo removes most calls first (300 evaluations to 20).
- **What it assumed.** A chain. Wide waves fill vectors by themselves.
- **Lesson.** The start of the smallest circuit pays call overhead, not physics.
- **What would improve or reopen it.** `op_chain_100` is the one case under 3x in the plan's low estimate; measure it first.
- **Evidence.** [fidelity audit, 3. Ordered](../sources/lead/FIDELITY.md#3-ordered-work-list) (W7), [r5 evaluation, 3. K1 to K5](../sources/r5/evaluation/REPORT.md#3-k1-to-k5-how-to-build-it), [r5 evaluation, 4. The 13](../sources/r5/evaluation/REPORT.md#4-the-13-cases).
- **Best number.** 269 ns a pair (prototype), 830 with the cost around the call. **Where:** PLAN 1A, 3; branch `vera`: `waves.zig`.

**2026-12-22, campaign (machine).** Take. A list of 8 of two cards in shared vectors: x0.52 to 0.58 (timed). With r5-eval-K2 the n and the p device of a wave are one vector. [report](../../../research/campaign/machine/REPORT.md)

### r5-F8 Sensitivity lanes for declared parameters only: TAKEN

- **What it is.** Do not evaluate the model for parameters that have no derivative. AC `sens` gave two lanes to each of 1,400 parameters; 152 have one.
- **Reasoning.** 1,367 to 88.5 ms and 1,057 to 66 MB on `ac_amp_100` (in core).
- **What it assumed.** Nothing the new prices touch.
- **Lesson.** The result was NaN, computed at full price.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [r5 loop audit, 5. Fails](../sources/r5/audit-loops/REPORT.md#5-fails-by-cost) (F8), [BENCH, 23.](../../BENCH.md#23-the-step-0-bug-fixes-before-and-after-decisions-ba1-to-ba7).
- **Best number.** 15x (in core). **Where:** `src/analysis/sens.zig`.

### cm-lanes-steps The lanes of a vector are time steps of one device: DISCARDED

- **What it is.** Evaluate steps instead of transistors side by side: inputs straight from waveforms stored by node, outputs straight into columns, no gather, no scatter, never two cards in a vector.
- **Reasoning.** A model made that way costs 0.35 to 0.6 of the record way (timed). But a vector serves all eight steps when one is asked for. On `ci-relax-timed`'s own run of `logic_10k` its 1.14 million evaluations need 189,000 vectors by transistor and 632,000 by step. In the core's window (branch `window`) nearly every step is awake, but a step has one owner that evaluates and assembles all its devices: the form could save the gather and partial vectors, 2% of the region, and would send 19 output lines to eight owners each, some 130 ns a transistor and step at the 7 ns a line measured in `multicore`.
- **What it assumed.** Awake steps of a device cluster. They do not enough.
- **What would improve or reopen it.** A solver in which one worker owns devices over all steps and nearly all are awake.
- **Evidence.** [report](../../../research/campaign/machine/REPORT.md).

### cm-accept The latches of an accepted step from its last evaluation: TAKEN

- **What it is.** After each accepted step the core runs the kernel's `accept` body over every transistor to refill 11 latches: ten branch voltages and charges, and one copied unchanged. The last evaluation of the step has computed them.
- **Reasoning.** The probe's evaluate region is 1.13 to 1.28 times what `linearize` takes; this pass is the chief suspect for the rest.
- **What it assumed.** That the accepted point is bit for bit the last evaluated one, and that nothing else is in that remainder. Neither is checked.
- **On a card.** The resident loop has no such pass.
- **What would improve or reopen it.** The kernel builder has it. Kill if a bit of an answer moves.
- **Evidence.** [report](../../../research/campaign/machine/REPORT.md).
