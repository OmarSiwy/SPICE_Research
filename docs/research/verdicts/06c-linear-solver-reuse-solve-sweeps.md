# Verdicts: the linear solver: reusing factors, solving, batches, prefetch

Conventions as in [06a](06a-linear-solver-factor.md). The question that decides most entries here is the ratio of one factor to one solve: about 1.3 on thin circuits, 6 on the bench mesh, 93 to 555 on extracted designs ([r4 bigdesigns §2](../sources/r4/bigdesigns/REPORT.md#2-larger-designs-how-the-numbers-move-with-size-m)). Most discards were judged at the first ratio.

### ES-partial Partial refactor by the elimination-tree path (r5-S8, KLU's partial refactor): OPEN: re-judge

**2026-12-22, campaign, both paths.** On a card: closed, counted: 99.2 to 100% of the pairs are redone, and what is skipped does not shorten the chain to the root, which is the time there.

- **What it is.** Refactor only the columns that a changed entry of A can reach.
- **Reasoning.** Bitwise it saves nothing: the step size scales every capacitance and one changed column near the leaves reaches the trunk. ngspice's own matrices show 17 to 96% of A's columns changing at all, while only 0 to 24% move by more than 1e-6 and 0 to 9% by more than 1e-3.
- **What it assumed.** Exact reuse, one matrix. Replay makes skipped devices contribute the *same bits*, so at an unchanged step far fewer entries change than when this was counted: `tran_post_200` redoes 0.1% of its pairs at a 1e-3 threshold.
- **Lesson.** The census counted changes made by re-evaluating quiet devices. Replay removes those, so the census is out of date.
- **What would improve or reopen it.** Re-count with replay in the loop: share of pairs reached from devices re-evaluated in this iteration, step unchanged. Reopen under 30%. It competes with lanes, where one changed row redoes eight.
- **Evidence.** [r5 solver §3](../sources/r5/solver/REPORT.md#3-how-much-changes-between-factors-c-censusc), [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase), [r5 check §7](../sources/r5/check/REPORT.md#7-interactions)

### r5-S9 Constant columns first, refactor only the device part: OPEN: re-judge

**2026-12-22, campaign, both paths.** On a card: closed, counted: in a batch the wires' part is shared but each lane still factors its device block, in a chain. Holding the whole device-free matrix factors nothing after the start, for 13 to 17 applications a round on two layouts.

- **What it is.** Order the wire unknowns first so that their part of the factor never changes at a fixed step, and redo only the device block.
- **Reasoning.** On thin chains the forced order fills more than it saves; on the mesh it costs 7.6 times more pairs.
- **What it assumed.** One circuit, one factor at a time. In a batch at one step size the wire part is *shared by every lane*: factored once, stored once, and each lane pays only its device block.
- **Lesson.** Judged by work per matrix, where its virtue is work shared between matrices.
- **What would improve or reopen it.** Discarded for one circuit; open for batches of one step size (sweeps, samples, corners; a window only while the step is constant). Next: count shared and per-lane pairs on `housekeeping` with device terminals ordered last. Kill if the per-lane part exceeds 30% of nested dissection's pairs.
- **Evidence.** [r5 solver §1](../sources/r5/solver/REPORT.md#1-candidates)

### r5-S10 Low-rank update of a factor (Woodbury, row modification): DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, counted: rank 355 on the mesh is a dense chain of 355 columns to factor each iteration, where the held matrix under GMRES needs 13.4 applications a round on digital_pll and 17.2 on caravel_clocking.

- **What it is.** Correct the solution for the few device rows that moved instead of refactoring.
- **Reasoning.** On the mesh 9% of the columns move by over 1e-3. ESpice and round 1 agree from the other side: GMRES on the stale factor does the same in at most rank plus one iterations without bookkeeping.
- **What it assumed.** Cold Newton iterations. With replay late iterations move few devices.
- **What would improve or reopen it.** Rank under a tenth of the factor-to-solve ratio: under 10 to 50 devices on an extracted design. Better served by stale-factor Krylov.
- **Evidence.** [r5 solver §1](../sources/r5/solver/REPORT.md#1-candidates), [round 1 D](../sources/lead/RESEARCH-challengers.md#d-considered-and-rejected)

### ES-chord Modified (chord) Newton on a held factor: DISCARDED

**2026-12-22, campaign, both paths.** Judged for a card as it asks to be: no linear solve, one application of the blocks for each evaluation of a window of 32, with ce-publish. It takes 67 rounds on `logic_10k` where the solve takes 23, and 94 against 27 on `tran_chain_10k`. It has the fewest waits of all, 67 against 198, and still loses, because a round costs as much as 6 or 7 applications there (432 us against 66 on an H100, priced): 31.3 ms against 21.5. Counting waits alone would have taken it. [counts](../../../research/campaign/paths/logs/apply-1.txt). Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Keep one factor for several iterations or steps and accept linear convergence.
- **Reasoning.** It failed nine oracle decks because it also published a different iterate. Round 5 looked again without that change (r5-S11): the last step's factor misses Newton's step by 16 tolerances (post-layout) to 160 (chains) at the 90th percentile.
- **What it assumed.** The factor was 12% of an iteration. With evaluation at 76 ns and extracted designs the factor is nearly everything, and each extra iteration now costs milliseconds, not hundreds.
- **Lesson.** One experiment changed the convergence rate, the acceptance test and the published point at once, so the 0.55x was thrown away with the failures.
- **What would improve or reopen it.** See `lin-stale-krylov`, which keeps Newton's convergence.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase), [r5 solver §1](../sources/r5/solver/REPORT.md#1-candidates)

### lin-stale-krylov GMRES preconditioned by a stale factor: OPEN: re-judge

**2026-12-22, campaign, both paths.** The matrix batch ran this for a CPU under the name es-stale: 1.5 to 2.7 times the linear time of a held device-free factor (measured there). The card's half is that same comparison with inverses for factors, the card batch's question on layouts; without wires there is nothing to hold, since the blocks have at most two unknowns and inverting them is 1 of 27 launches a round.

- **What it is.** Keep the whole matrix's factor from an earlier iteration, step or lane, and solve the exact new Jacobian with it as preconditioner.
- **Reasoning.** ESpice closed it because a plain refactor cost less on 12 of 13 decks, and wrote the bar: it pays when a factor costs more than about 10 solves, or when pairs over nnz(L+U) exceed 2g + 4. Round 4 then measured 93 to 555 on six real designs, so the bar is met by a factor of ten, and round 4's effort went to N2 instead. Nobody has run the plain stale factor on real structure.
- **What it assumed.** Thin decks. In a window or a sweep one factor can serve all W lanes: a shared factor solved for 64 right-hand sides ran 7 to 15 times faster than 64 copies in our core.
- **Lesson.** The reopen bar was met in round 4, noted, and not acted on. N2 needs a supply mesh; this needs nothing.
- **What would improve or reopen it.** Next: `housekeeping` and RAM128 with 1, 5 and 20% of the devices re-valued, factor from the unchanged state; count g. Then the same with one factor for 16 step sizes. Kill if median g exceeds 40. Cheap, no new structure needed, and the fallback already exists.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase), [r4 bigdesigns §2](../sources/r4/bigdesigns/REPORT.md#2-larger-designs-how-the-numbers-move-with-size-m), [round 1 E](../sources/lead/RESEARCH-challengers.md#e-experiments), [round 1 D](../sources/lead/RESEARCH-challengers.md#d-considered-and-rejected), [BENCH §15.2](../../BENCH.md#152-the-solve-forms-on-this-cpu). Code: `gmres.zig` and `cache.zig` hold the parts.

### lin-shared-factor One nominal factor for a whole batch (A4's solver side): TAKEN (as Y5c)

- **What it is.** All lanes iterate with one factor: x_i minus J0 inverse times F(x_i). Memory is one factor plus M vectors.
- **Reasoning.** Built for Monte Carlo (B4) and reachable only by a pin. A toy at DC contracts at 0.014 an iteration; a lane that switches region leaves the basin, and then J0 becomes its GMRES preconditioner.
- **What it assumed.** Mismatch lanes at DC. For time steps of a window the Jacobians differ by what switched in between.
- **Lesson.** Kept in the ensemble corner though it is a property of a *batch*.
- **What would improve or reopen it.** Next: contraction of one factor over 16 consecutive steps of a busy circuit, chord first, then GMRES on it. Kill if over a quarter of the steps need their own factor.
- **Evidence.** [round 2 A4](../sources/lead/RESEARCH-challengers-v2.md#a4-shared-factor-ensemble-newton-strengthened-on-h2-fused-into-b4), [round 1 A4](../sources/lead/RESEARCH-challengers.md#a4-shared-factor-ensemble-newton), [BENCH §15.2](../../BENCH.md#152-the-solve-forms-on-this-cpu), [DECISIONS K16](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a). Code: `operating_point.Batch.chord`.

**2026-12-22, campaign.** Its question, how many consecutive steps can share a factor, has the answer all of them of about equal length: Y5c holds one for each length of step for the whole run, and no case at steps up to 10 ps fell back on its own factor (kill line: a quarter of the steps). With 8 right sides side by side the thinned sweep of `logic_10k` costs 9.5 us each against 33.5 alone, 16 cost about 10. What a window adds in rounds was not counted here. [report](../../../research/campaign/matrix/REPORT.md).

### ES-C2 Confirming solve on the held factor, values-only last iteration (r5-S7): OPEN: re-judge

**Settled 2026-12-22 (check): `owner ruled out`.** Rejected by the owner in ESpice on 2026-11-11.

- **What it is.** The last Newton iteration only confirms. Solve it on the previous factor, with currents evaluated but no derivatives, and accept if the step is inside tolerance with a rate test.
- **Reasoning.** ESpice's owner rejected it: the corpus stayed clean only with an extra bound at 1e-6 of the Newton tolerance, since an operating point 1.6e-6 of a tolerance away became 60 current tolerances at the first tiny step. Round 5 found the held step within 0.041 of a tolerance in all 231 transient calls, and one accepted DC step 3 tolerances off when the previous update was over 1,000 tolerances, so a gate is needed, which is an accuracy number of our own.
- **What it assumed.** Evaluation at 900 ns, where values-only (0.6 of a full evaluation) was the prize. At 76 ns the prize on small circuits is gone. What is left is half of the *factors*, worth nothing on thin circuits and nearly half the run on extracted ones.
- **Lesson.** The price of an idea can move from one region to another while its verdict stays put.
- **What would improve or reopen it.** Owner's decision for thick factors only, with full evaluation kept: accept on the held factor, restore the published point as ngspice does. Kill if any accepted point changes on the busy set.
- **Evidence.** [ESpice 04 C2](../sources/espice/04-levers-cpu.md#c2-the-confirming-solve-on-the-held-factor), [r5 solver S7](../sources/r5/solver/REPORT.md#s7-values-only-last-iteration-chordc-policyc), [audit 3 (f)](../sources/lead/round3-AUDIT.md#f-the-owners-ruling-against-an-accuracy-number-of-the-simulators-own), [PLAN](../sources/lead/PLAN.md#not-built-and-why)

### ES-C3 Linear circuits: one confirm per factor: pointer to ES-C3

**Settled 2026-12-22.** One idea, one verdict: [ES-C3](12f-time-loop-and-skipping-decisions.md#es-c3-one-solve-a-step-for-linear-circuits-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status never tested; It is an exact lever by argument; best number 1.37x (skip the solve) to about 2x (skip the iteration) on the Newton loop (estimate, ESpice).

- **What it is.** With every stamp independent of x, the second iteration must return the first one's x, so skip its solve, then the whole iteration.
- **Reasoning.** It is an exact lever by argument. ESpice built it and never took its deciding timing. The audit of round 3 warns twice that "one-solve linear steps" being closed as unsound is another idea. Our core caches the factor of a device-free circuit (K15) but nothing says it skips the second iteration.
- **What it assumed.** Fully linear circuits: extracted nets, supply grids, filters.
- **Lesson.** Nearly closed twice by its name.
- **What would improve or reopen it.** Next: count solves a step on a device-free transient in our core. If two, skip one and require identical bytes.
- **Evidence.** [ESpice 04 C3](../sources/espice/04-levers-cpu.md#c3-linear-circuits-one-confirm-per-factor), [audit 3 §5.5](../sources/lead/round3-AUDIT.md#55-corrections-the-brief-needs), [ESpice 18](../sources/espice/18-lever-verdicts.md#verdicts), [r3 sources §2.3](../sources/r3/sources/REPORT.md#23-03-rspice)

### core-K15 Exact factor cache keyed by topology, block and step size: TAKEN

- **What it is.** A block whose values depend only on G + alpha C is refactored when alpha changes, compared bit for bit.
- **Reasoning.** The only sound exact reuse found. It serves circuits without devices and N2's mesh block. ESpice's time grid moves the step often, and snapping steps to a ladder was refused because it moves the grid.
- **What it assumed.** One step size at a time. A batch with several steps keeps one entry a lane.
- **What would improve or reopen it.** Keep the last two or three keys: a rejected step returns to an old alpha. Count hits first.
- **Evidence.** [DECISIONS K15](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a), [round 1 D](../sources/lead/RESEARCH-challengers.md#d-considered-and-rejected). Code: `linear/matrix/cache.zig`.

### ES-C5 Triangular solve over supernodes and threads: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, measured: one right side on a card is 2.2 to 8.9 times slower than on one core even with whole supernodes inverted (F1, U3).

- **What it is.** Dense supernode solve, subtree lanes, host threads.
- **Reasoning.** With one right-hand side a solve moves 12 bytes a pair against 8 for a dense panel, so 1.5x is the ceiling, and starting eight lanes cost as much as the solve. ESpice's page ends: several right-hand sides on one factor would be a different lever.
- **What it assumed.** 28 task launches of about 20 us. At 0.9 us a barrier the start-up cost is gone, but the byte ceiling stays and the bench mesh solve is 0.23 ms.
- **What would improve or reopen it.** Extracted designs: nnz(L+U) of 1e7 to 1e8 makes a solve 20 to 200 ms, and CKTSO reports 2.3x at 16 threads. Test with ES-N1.
- **Evidence.** [ESpice 04 C5](../sources/espice/04-levers-cpu.md#c5-solve-and-update-at-lane-scale), [r5 solver §1](../sources/r5/solver/REPORT.md#1-candidates)

### r5-S13 Parallel triangular solve of one mesh factor: TAKEN (by subtrees, for large layouts)

- **What it is.** Collapse subtrees into about 80 tasks and pipeline the rest.
- **Reasoning.** Tied to r5-S5, which failed on real cores; one task a supernode loses below 16 cores.
- **What it assumed.** A 0.28 ms solve.
- **What would improve or reopen it.** As ES-C5.
- **Evidence.** [r5 solver §1](../sources/r5/solver/REPORT.md#1-candidates)

**2026-12-22, campaign.** Measured on real cores, on the thinned L: each core takes whole subtrees, one core the top between two barriers. 41 us on one core become 18 on 8 and 26 on 32 for `logic_10k`; 1,459 become 613 on 4, 470 on 16, 515 on 32 for `mgmt_protect`. One container, an EPYC 9654. On circuits of a few thousand unknowns the thinned inverse has more to give (mx-inverse); on `mgmt_protect` the inverse reads 3.9 times the entries, so there the split sweep stays level with it. [report](../../../research/campaign/matrix/REPORT.md).

### core-K16 Inverted pivot blocks on the host: DISCARDED

- **What it is.** Invert each amalgamated diagonal block once a factor; a sweep is then one dense product a block, level by level.
- **Reasoning.** Levels fall from 1,691 to 301, and one core does not care about levels: the inverse adds entries and the inversion must be paid.
- **What it assumed.** One core. For a card see X1 in 06d.
- **What would improve or reopen it.** None on a host with up to 16 cores.
- **Evidence.** [BENCH §15.2](../../BENCH.md#152-the-solve-forms-on-this-cpu), [DECISIONS K16](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a). Code: `solve_forms.zig`.

### L1 Partitioned inverse (products only): DISCARDED (for mx-inverse)

**Settled 2026-12-22 (check): `pinned only`.** Lanes disagreed (gpu: hook; solve: hook). `solve_forms.zig` builds it and a pin runs it on the host, where it loses; on a card nobody ran it.

- **What it is.** Write the inverse of L as a product of a few sparse factors with no fill (Alvarado and Schreiber), so a sweep is a few sparse products.
- **Reasoning.** In the order the symbolic step fixed, greedy grouping gives 12,868 factors against 1,691 levels, so its depth advantage never appears; the small gain is the reciprocal in place of a division.
- **What it assumed.** That the published 16x cut in dependent steps carries over. It is for structural matrices with a reordering inside the topological order, which was not ported.
- **Lesson.** Half a method was ported and the whole method judged by it.
- **What would improve or reopen it.** Next: greedy grouping with the reordering, counts only. Kill if factors stay above a tenth of the levels. Of interest for cards and shared-factor batches only.
- **Evidence.** [DECISIONS K17](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a), [audit 3 (a)](../sources/lead/round3-AUDIT.md#a-post-layout-depth-f1-x1-l1-and-the-real-matrices), [ESpice 10 §3.3](../sources/espice/10-device-lu-chain.md#33-triangular-solve). Code: `solve_forms.zig`.

**2026-12-22, campaign.** It asks for an inverse in few sparse factors without fill. A held matrix does not need the inverse exactly, and then one factor is enough: mx-inverse inverts the thinned L once and leaves out its small entries, 13,859 left on `logic_10k` and 51,988 on `digital_pll`, for 1.10 and 1.24 times the applications. The partition with reordering was not built; its best hope, hundreds of dependent products, is far from two. [report](../../../research/campaign/matrix/REPORT.md).

### lin-w64 64 lanes a vector over a wide batch: TAKEN

- **What it is.** Walk the structure once with all 64 lanes of an entry innermost, instead of eight passes of 8 lanes.
- **Reasoning.** The planes store the lanes of one entry side by side, so a pass of 8 lanes touches one cache line in eight and streams the whole factor eight times. Same body, 64 wide: complex factor 36.2 to 8.4 us a lane, real solve 202 to 34. It is the cheapest large gain for the batch case, and AC has it only through its 64-lane segments.
- **What it assumed.** 64 lanes at once. A window of 8 or 16 steps fits one or two vectors and gains nothing from it.
- **Lesson.** The layout was right and the loop order threw it away: the batch layout and the batch loop must be chosen together.
- **What would improve or reopen it.** Block steps as well as lanes, so that L2 holds the live part. Kill line in the plan: the width suite.
- **Evidence.** [r5 audit-linear §3](../sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost), [PLAN](../sources/lead/PLAN.md#step-4-the-linear-solver). Code: PLAN step 4; `examples/batch_one_pattern.zig`.

### ES-lanelu LaneLu, eight factors in lanes: TAKEN

**2026-12-22, campaign, both paths.** On a card: taken there: one pattern and many value sets, lanes adjacent, is the card's own batched factor (lu_replay), 8.3 ps a pair and lane on an H100, 18.1 on an A100 (measured).

- **What it is.** One pattern, W value sets, one vector per entry.
- **Reasoning.** ESpice closed it with the condition "AVX-512". Our core is built on it, with lanes adjacent; it is the normal path of every sweep.
- **What it assumed.** AVX2, four lanes a vector, scalar tails.
- **Lesson.** The reopen condition was written down, and it paid.
- **What would improve or reopen it.** See `lin-w64`.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase), [bottlenecks §3](../../../research/bottlenecks/REPORT.md#3-the-questions-of-the-brief). Code: `sparse_lu/replay.zig`.

### r5-S3 AC as one kernel: fill, factor and solve fused: TAKEN

- **What it is.** Eight frequencies a vector, real and imaginary parts split, one pivot order, G + jwC filled inside the replay, growth folded into a maximum that is tested at the end.
- **Reasoning.** At 100 stages the matrix is 99 complex pairs: nothing is left but overhead between kernels, so fusing them is the gain. Worst error 5.1e-16 of the largest entry.
- **What it assumed.** One operating point and a pivot order valid at every frequency.
- **What would improve or reopen it.** Kill over 1.5 us a frequency in the core. The same kernel serves any shifted family G + sC: harmonic balance blocks, rational windows (X6), ParaDiag.
- **Evidence.** [r5 solver S3](../sources/r5/solver/REPORT.md#s3-ac-acc), [PLAN](../sources/lead/PLAN.md#step-4-the-linear-solver). Code: PLAN step 4; `examples/ac_lanes.c`.

### core-ac64 AC frequencies in segments of 64 on the workers: TAKEN

- **What it is.** Each worker takes 64 frequencies through fill, factor and solve before the next 64.
- **Reasoning.** Planes for all frequencies at once left cache and cost page faults. Noise and S-parameters never got it and pay 94 + 39 and 93 + 78 us.
- **Lesson.** Fixed in one analysis and not in its siblings.
- **64 was too many past a hundred unknowns** (24 December 2026, found in the race against ESpice). At 1,042 nodes 64 factors are 24 MB. A segment now holds as many frequencies as keep their factors under 128 KB, 8 to 64: 0.47 of the time there, 0.74 at 104 unknowns, the same bytes. 512 KB was tried first and missed its line by 0.01 on the smaller one: values, phasors and working rows share the cache ([SS14](../../DECISIONS.md)).
- **What would improve or reopen it.** Give noise, S-parameters and sensitivity the same driver (planned).
- **Evidence.** [r5 audit-linear §3](../sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost), [PLAN](../sources/lead/PLAN.md#step-4-the-linear-solver). Code: `analysis/ac.zig`; PLAN step 4.

### lin-noise-output Noise output inside the segment, frequencies as lanes: TAKEN

- **What it is.** Compute each source's contribution while the segment's adjoint is in cache, one source at a time over frequencies.
- **Reasoning.** Today the loop is scalar and strides a line per source, over planes of all frequencies: 115,500 page faults at 1.3 us.
- **What would improve or reopen it.** Kill under 1.5x on `amp_1k`.
- **Evidence.** [r5 audit-linear §3](../sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost). Code: PLAN step 4.

**2026-12-28, research path "small".** Half of that output is columns nobody asked for: without them `noise_amplifier_10000` takes 0.45 of its instructions and a tenth of the pages at 100,000 devices ([noise-singles](05a-small-signal-periodic-envelope.md#noise-singles-the-share-of-every-single-noise-source-kept-only-where-it-is-asked-for-taken)). Build that first; the sum in lanes is judged on what is left.

**2026-12-28, built** ([SS16](../../DECISIONS.md)), with `.ac`'s cut for both analyses. Whole processes on one core: 1,000 devices 1.1 to 1.3 times at 36 frequencies, where start and reading are most of 5 ms, and 4.2 to 5.0 at 421; 10,000 devices 2.2 and 6.3; on four cores 7.8. The kill line's `amp_1k` was not run by itself. `width/noise_output` is off the list of known fails.

### lin-shooting-lanes Shooting carries sensitivity columns as lanes: DISCARDED

**2026-12-28.** The columns go. One to six products with the period map do what one column an unknown did, on 16 circuits of 7 to 845 unknowns (cA08-mf): 2.5 to 3.4 times on something that is 20 to 90 times too dear.

- **What it is.** Solve all columns of the monodromy update on one factor at once.
- **Reasoning.** `flow.carry` calls the one-lane solve n times a step, 61% of a 100-stage run, although a shared-factor solve exists. DC sensitivity has the same fault.
- **What would improve or reopen it.** Matrix-free shooting replaces it on larger circuits.
- **Evidence.** [r5 audit-linear §3](../sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost). Code: PLAN step 4.

### lin-hb-tables Harmonic transforms as packed tables: TAKEN

**2026-12-28, built** (DECISIONS P16). Packed as round 5 had planned it and not as the patch below: sixteen answers a pass, each pass a row an input, no tail. The same bytes on all 76 answers; `.hb` 0.342 of the instructions on the median (the patch 0.50), 0.478 on `hb_amplifier_1000` (0.548), small signals 0.258 (0.34). A part of it is the derivative, kept as one value a lag where it was `S^2` values and as many sines a Newton round.

**2026-12-28, build now.** Planned in round 5 and never built, while the balance it slows went from 8 to 32 harmonics at the least. In the core as a patch, 37 lines more: the same bytes on all 62 answers of `.hb` and 14 of `.pac` and `.hbnoise`; 0.50 of the instructions on the median, 0.28 at best, 0.548 on `hb_amplifier_1000` (its line there, 0.50, is missed), 0.34 for small signals (line 0.35, held by `.pac` on that amplifier with 0.331). In cycles more, for a division is dear: 0.37 on that amplifier, 0.46 on ten times as many. *Independent:* every unknown, so lanes now and the crew with it (hb-crew). [report](../../../research/balance/KILL.md), `logs/a-*.txt`.

- **What it is.** Precompute the cosines and take harmonics as lanes, sums in sample order.
- **Reasoning.** The scalar loop does an integer remainder per term and runs at one flop a cycle; transforms are about 60% of the solve region.
- **What it assumed.** Small sample counts; an FFT wins later but changes bits.
- **What would improve or reopen it.** An FFT above about 256 samples.
- **Evidence.** [r5 audit-linear §3](../sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost). Code: PLAN step 4.

### lin-dense8 Dense kernels eight wide: TAKEN

- **What it is.** `solveDense` and the pole-zero QR update rows in vectors.
- **Reasoning.** Zig 0.17.1 leaves every plain loop over f64 scalar, so each must be written in vector types.
- **Lesson.** The same cause sits behind most SIMD failures of the audit.
- **What would improve or reopen it.** Sparse shift-invert replaces the dense path above 200 unknowns.
- **Evidence.** [r5 audit-linear §3](../sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost). Code: PLAN step 4.

### lin-apply-lanes Sparse product with lanes innermost: OPEN

- **What it is.** `apply` makes one pass per lane group, as the replay did.
- **Reasoning.** Every Krylov step of a batch calls it. Not named in the plan's step 4, which lists the replay only.
- **Lesson.** Found beside the replay fault, then not carried into the plan.
- **What would improve or reopen it.** Do it with `lin-w64`.
- **Evidence.** [r5 audit-linear §3](../sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost). Code: `linear/matrix/apply.zig`.

### r5-S15 Software prefetch in factor and solve: DISCARDED

**2026-12-22, campaign, both paths.** On a card: cannot exist there: as pf-solver.

- **What it is.** Load the next source column's head, or target entries some way ahead.
- **Reasoning.** L and its indices are read in sequence, which hardware follows, and the random target is a 0.6 MB work vector inside L2. A prefetch per pair costs more than the pair (0.57x). The one gain, 1.10x, is the lane tape past L2, about 200,000 unknowns. No published solver prefetches on a CPU. A first unpaired run showed 1.35x; it was machine load.
- **What it assumed.** A VM whose 504 MB shared L3 hides memory. Zen 4 was not tried. A 64-lane walk over a factor in memory has another access pattern.
- **Lesson.** Pair and rotate the runs. The remedy for a cache grabbing the wrong bytes was layout every time: lanes innermost gave 2 to 6x where prefetch gave nothing.
- **What would improve or reopen it.** Re-time on real cores after `lin-w64`, tile target rows only.
- **Evidence.** [r5 solver §4](../sources/r5/solver/REPORT.md#4-prefetch-m-prefetchc-logs_prefetchtxt), [r5 audit-linear §4](../sources/r5/audit-linear/REPORT.md#4-prefetching), [PLAN](../sources/lead/PLAN.md#not-built-and-why)

### r5-S12 Rational Krylov, model reduction or recycling for AC: OPEN

**2026-12-22, campaign, both paths.** Open on both paths, with one count that settles both: how many shifts `housekeeping` needs for 1,000 points at 1e-6. On a card frequencies are independent already, so the method would save work and no round; but a thousand complex factors of an extracted design are work that binds there too, 3e10 pairs each. No card is needed for the count.

- **What it is.** Solve a few frequencies and interpolate the rest in a Krylov space.
- **Reasoning.** Closed on the bench's AC cases. An extracted design inverts the sum: a complex refactor of `housekeeping` is about 3e10 real pairs, seconds a point, a thousand points a sweep, while the reduced model would need tens of factors.
- **What it assumed.** Circuits of 100 to 1,000 transistors.
- **Lesson.** A verdict for the thirteen cases written as a verdict for the method.
- **What would improve or reopen it.** Next: two-sided rational Krylov on a round 4 pattern, error against direct solves at 1,000 points. Kill if more than 100 shifts are needed for 1e-6.
- **Evidence.** [r5 solver §1](../sources/r5/solver/REPORT.md#1-candidates)

### lin-recycle Krylov subspace recycling (GCRO-DR) and block GMRES: DISCARDED

**2026-12-23, in the core** ([research/espice](../../../research/espice/README.md)). ESpice's `gcrodr.zig` keeps directions only when a solve restarts; ours take 6 to 9 and never do, so it would recycle nothing. The cheapest form left, each solve started on the updates of the last 1 to 8, leaves 0.99 to 1.05 of the directions swept on three circuits and more on the use decks, some solves then falling back. Closed.

- **What it is.** Carry a few harmonic Ritz vectors from one linear solve to the next, or solve several right-hand sides in one space.
- **Reasoning.** ESpice's `main` has `gcrodr.zig`, 638 lines, and no report says what it measured. The teaching collection quotes up to 40x from recycling across frequencies for periodic AC. N2 needs 17 to 42 vectors a solve on real designs and solves nearly the same system several times a step.
- **Lesson.** A working module nobody asked about.
- **What would improve or reopen it.** Next: N2 on two consecutive iterates of RAM128, 10 recycled vectors. Kill under 1.3x fewer iterations.
- **Evidence.** [r3 sources §3](../sources/r3/sources/REPORT.md#3-porting-map), [r4 bigdesigns §4.3](../sources/r4/bigdesigns/REPORT.md#43-n2-and-b1-against-round-3s-kill-thresholds), [collection A09](../sources/collection/analyses/09-periodic-small-signal-pac-pnoise.md)

**2026-12-22, campaign.** First run by a program with a fault (void). Repaired and right on a dense case known by hand (5 sweeps to 2), then on two layouts with the thinned held factor: 4,252 sweeps become 3,628, 3,530, 3,498 and 3,486 with 2, 4, 6 and 8 directions kept, 3,315 become 3,226 to 3,190. A kept direction costs a product and its place in the orthogonalisation, 0.35 of a whole one, so the best case is 0.93 of the cost on one layout and 1.07 on the other, against a line of 0.9 on both. The hard directions move with the devices that switch. Choosing them costs vector work besides, not charged here. [report](../../../research/campaign/matrix/REPORT.md).

### ES-jfnk Jacobian-free Newton-Krylov: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, priced: a product by differences of residuals is an evaluation of the window, 149 us on an H100 and its sums, in place of 7 us of stored matrix: 20 times dearer, for a matrix that comes with the evaluation. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Replace the assembled Jacobian by differences of residuals.
- **Reasoning.** Each Krylov step costs a full evaluation, and circuits need a strong preconditioner, which needs the matrix.
- **What it assumed.** Evaluation near 1 us. At 76 ns the ratio improves twelvefold, but derivatives come almost free with the values.
- **What would improve or reopen it.** Only inside shooting, where the matrix is dense.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase)

### lin-f32-host Single-precision factor of the whole matrix with refinement: DISCARDED

**2026-12-22, campaign, both paths.** On a card: won there as a preconditioner and not as a factor: the blocks' inverses in f32 change no count on four circuits (cp-apply narrow=7).

- **What it is.** Factor in f32, correct with f64 residuals.
- **Reasoning.** An index is 4 bytes, so halving values saves 4 of 12; 2.2 refinement steps a solve ate it. ESpice also counts its guard as an accuracy number of its own.
- **What it assumed.** The indexed column walk, thin decks. In the tile, values are all the traffic and f32 doubles the vector width.
- **What would improve or reopen it.** Only for thick exact fallbacks of a torn solver: time an f32 tile on the mesh. Kill if factor plus two refinements exceed 0.7 of the f64 factor.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase), [round 2 C](../sources/lead/RESEARCH-challengers-v2.md#c1-techniques)

### lin-compressed Compressed Krylov basis, adaptive-precision block Jacobi, lossy factor compression: DISCARDED (f32 took what there was)

**2026-12-22, campaign, both paths.** Nobody held it for three rounds; the parts are now priced. The basis: f64 only while a polynomial is learned, f32 there gave a runaway round (r3-product). The blocks' inverses: f32 changes no count, 16 bits would save another 0.08 to 0.17 ms of 17 to 29 (priced). A lossy factor: half of an entry is its index, so halving the value saves a quarter of the bytes, and only of what streams from beyond L2. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Store vectors or factor values in fewer bits, compute in f64.
- **Reasoning.** Listed in round 2 and round 4 as belonging to another lane, and never picked up. N2's basis is small beside its factors, so only factor compression could matter.
- **Lesson.** Passed between lanes until nobody held it.
- **What would improve or reopen it.** Next: bits needed per L entry of N2's cell factor when used as preconditioner; f32 already halves it. Kill if f16 costs over 2 extra iterations.
- **Evidence.** [round 2 C](../sources/lead/RESEARCH-challengers-v2.md#c1-techniques), [r4 crossfield2 §6](../sources/r4/crossfield2/REPORT.md#6-notes-outside-the-five)

**2026-12-22, campaign (machine).** Not now. NOT DONE in this batch: bits an entry of the preconditioner's factor. Belongs beside the matrix batch's block preconditioners. [report](../../../research/campaign/machine/REPORT.md)

### lin-batch-gmres Batched GMRES over many small systems: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, measured elsewhere: half the speed of a batched direct solve on a V100 for many small systems, and the small blocks here are inverted directly. A window is one system and not a batch: GMRES over it is taken (cg-couple).

- **What it is.** One iterative solver over 20,000 independent systems.
- **Reasoning.** Batched direct is twice as fast where memory allows, and circuit blocks precondition badly.
- **What would improve or reopen it.** Lanes sharing one preconditioner factor (`lin-shared-factor`).
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#published-numbers)

### ES-silca Successive variable chord (SILCA): DISCARDED

- **What it is.** Freeze device conductances over ranges of voltage so that the matrix takes few distinct values and factors repeat.
- **Reasoning.** Known to ESpice from an abstract, with a competitor's remark about stability. It is the piecewise version of chord Newton: its value is not fewer iterations but factors that *repeat*, and in a batch many lanes would then hold the same factor.
- **What it assumed.** SPICE3 without replay.
- **What would improve or reopen it.** Next: quantise conductances to steps of 10% on recorded iterates; count distinct matrices per block and iterations. Kill if iterations rise over 1.5x.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#published-numbers)

**2026-12-22, campaign.** It makes factors repeat by freezing conductances over ranges of voltage. Y5c needs no repetition: no device enters its factor, and one is made for each length of step, which SILCA would need as well. So it cannot need fewer factors, and it changes the matrix that is solved. [report](../../../research/campaign/matrix/REPORT.md).

### ES-bbd Bordered block diagonal form with block bypass: DISCARDED (the border costs more than the whole factor)

*Why it loses:* it factors every block dense. A ring of 27 nodes has 83 entries of 729, and `sram_10k` cut at 64 unknowns leaves 364 blocks of up to 53, each made dense with its share of the border. It would need blocks that are dense, which a circuit has not, or many blocks asleep, which replay (RB1) already uses without a border.

**2026-12-23, by the clock** ([research/espice](../../../research/espice/README.md)). Given the best partition a flat circuit has (blocks to 64, a border to 511), ESpice's engine takes 3.1 to 23 times its own flat factor; it can cut four of twelve decks.

**2026-12-22, campaign, both paths.** Counted with METIS's cuts on `gpio_control_block`, `digital_pll`, `caravel_clocking`, two meshes and `RAM128`. The border is 2 to 28% of the unknowns and nearly dense once the blocks are gone: 1.0 to 14 times the pairs of a whole nested-dissection factor, against a line of 0.3. Its good half, skipping blocks that did not change, is what a held factor does with no border at all. [counts](../../../research/campaign/last/logs/blocks.txt).

- **What it is.** Cut the circuit into blocks joined by a border; factor blocks alone, skip blocks that did not change, then a small dense border.
- **Reasoning.** ESpice ships a 461-line `bbd.zig` engine beside its flat factor, with a switch to turn it off, and these notes hold no measurement of either against the other. Block bypass is a partial refactor that works by construction, because a block's change reaches only the border. Large designs are hierarchies of repeated blocks, so equal blocks are also a batch of one pattern.
- **What it assumed.** Whole-matrix orderings with one trunk.
- **Lesson.** A shipped engine, published orders of magnitude, no recorded comparison, and only a file name in the brief.
- **What would improve or reopen it.** Next: RAM256 (rows of equal columns) and `caravel_core`: border size and pairs under a 64-way cut by METIS, share of blocks unchanged between iterations with replay. Kill if border pairs exceed 30% of nested dissection's.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#published-numbers), [r3 sources §3](../sources/r3/sources/REPORT.md#3-porting-map)

### OBA No pre-summed matrix of skipped devices: DISCARDED

- **What it is.** Summing the conductances of quiet devices once and adding the sum.
- **Reasoning.** US 10,002,217; the owner's binding rule. Skipped devices' stamps are read from their own cells.
- **What would improve or reopen it.** None: a rule.
- **Evidence.** [DECISIONS O-BA](../../DECISIONS.md#the-linear-solver-plan-step-4), [PLAN](../sources/lead/PLAN.md#binding-rules)

### lin-pz-sparse Sparse shift-invert for pole-zero: TAKEN

- **What it is.** Arnoldi on (G + sigma C) inverse C with the sparse factor.
- **Reasoning.** The dense QR is 75% of a 10 ms run at 100 stages and grows with the cube.
- **Lesson.** `pz` also failed at three stages because poles and zeros shared one singularity test.
- **What would improve or reopen it.** Check against the dense path under 200 unknowns.
- **Evidence.** [r5 audit-linear §0](../sources/r5/audit-linear/REPORT.md#0-bugs-in-the-code-these-outrank-the-rest), [PLAN](../sources/lead/PLAN.md#step-5-close-the-gaps-to-the-original-architecture-plan). Code: PLAN step 5.

**2026-12-22, campaign (machine).** Take. Unchanged. [report](../../../research/campaign/machine/REPORT.md)

### lin-anderson Anderson mixing as Newton's fallback: DISCARDED

**2026-12-22, campaign, both paths.** Judged for a card, in a window of 32 with one application of the blocks an evaluation: mixing over 1, 2, 5 and 10 earlier rounds takes 62, 58, 80 and 78 rounds on `logic_10k`, where plain chord takes 67 and GMRES 23. Best price 28.4 ms against 21.5 on an H100. On `tran_chain_10k` mixing over five makes it worse, 137 rounds against 94 for chord. Whether that is the method or this form of it: steps that enter, leave or move in time have no history, and the far steps dominate the least squares; a mixing step by step was not tried. [counts](../../../research/campaign/paths/logs/apply-1.txt).

- **What it is.** Combine past iterates instead of refactoring.
- **Reasoning.** Judged together with stale-factor GMRES at a factor of 12% of an iteration.
- **What it assumed.** A cheap factor.
- **What would improve or reopen it.** With `lin-stale-krylov` GMRES is the stronger form on the same data; no separate test.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase)

### mx-one-meeting One meeting a direction by sums taken late: DISCARDED

- **What it is.** Pipelined GCR (Sanan, Schnepp and May, SIAM J. Sci. Comput. 38(5), 2016): the sums of a direction are taken while the next sweep and product already run on a vector that is not yet orthogonal, and the residual's sweep and product are carried along by recurrences. The workers then meet once a direction, not twice.
- **Reasoning.** The other meeting cannot go: a product reads the rows of other workers, so it waits for their sweeps whatever becomes of the sums.
- **Counted** (`research/held/one_meeting.py`: f32, the held matrix's thinned factor, the core's stop, 41 recorded solves a circuit, each against a direct solve). `logic_10k`: 5.54 sweeps a solve either way, products 5.54 for 4.54, the same errors. `digital_pll`: sweeps 6.73 for 6.27, products 6.73 for 5.27, one solve broke down, and the worst error is 3e-2 of the update's reach where the usual form's is 5e-5.
- **Priced.** A product and four more recurrences a solve: some 7 ms of 72 on one worker of `logic_10k`, so 2.2 us a direction on two workers and 0.3 on 16. A meeting of two costs 0.08 to 0.13 us on three EPYCs (measured: two flags and an answer).
- **What would improve or reopen it.** 16 real cores where a meeting takes over 0.3 us; and then the true residual looked at, with a restart, since f32 recurrences drift.

### zen-loads Load an indexed row instead of gathering it: TAKEN

- **What it is.** The held solve's sweeps and product read eight entries of a vector by index. A gather does it in one instruction; eight plain loads and the shuffles that join them do it in more.
- **Reasoning.** On AMD's processors before Zen 4 the gather is microcode. On a Ryzen 9 3950X it took some 16 cycles for eight `f32`, the loads 6. The compiler's `fast_gather` says which host is which, so no list of ours is needed.
- **Measured.** Whole runs, one core, pairs, same bytes: layouts 0.86, `logic_10k` 0.93; circuits with an exact factor unmoved. The older tables taken on EPYCs, AMD's too, probably stand too low; none was repeated.
- **What would improve or reopen it.** A Zen 4 or 5 host, where gathers are better and nobody timed them here.
- **Evidence.** DECISIONS HF10; `research/audit/`.

### short-index Row indices of two bytes: TAKEN

- **What it is.** Up to 65,535 unknowns an index fits a `u16`; four are taken in one 64-bit load.
- **Reasoning.** After the loads above the loop was bound by them: 34 loads for 16 entries, two a cycle. Two bytes leave 22, and a quarter of the bytes read.
- **Measured.** On top of `zen-loads`: layouts 0.94, `logic_10k` 0.96, same bytes. Vectors longer than 65,535 keep four bytes, so there the gain is missing.
- **On a card.** Two thirds of an entry's bytes in `f32`; argued, not timed.
- **What would improve or reopen it.** Offsets from the row's own number for larger circuits.
- **Evidence.** DECISIONS HF10; `research/audit/`.
### mx-top-shared The top of the held factor's tree shared by every worker: DISCARDED

- **What it is.** After HF7 a node above the parts is products with every row independent: what it reads of the parts, its triangle's thinned inverse, that inverse turned. One worker did them for the top node. Here each worker takes a stretch of whole cache lines of each product, balanced by entries, from vector to vector so that nothing is copied back.
- **Reasoning.** A cycle counter in every worker showed where a direction goes on four cores: the busiest worker spends 5.4 of 19 us above the parts, and the others wait for it. The critical path had 50,000 entries where an even share is 30,000.
- **What it assumed.** A gain of about 5% of a run. It gave 0.7%. The top went from 3.1 us to 2.4, not to 0.8: its three products are 0.3 to 0.6 us each once shared, a barrier costs 0.2 to 0.3, and each worker now fetches lines the one had already.
- **Lesson.** Independent is not the same as large enough. Below about a microsecond a product is not worth sharing on this machine.
- **What it showed besides.** The parts' own sweeps take 6.0 us a direction on four workers, where one worker's time over four is 3.9. Not for lack of full slices (45 of 16 rows against 20 narrower ones); what each slice pays to read and write its own rows, one at a time, is the first suspect.
- **What would improve or reopen it.** Layouts past 50,000 unknowns, whose top is larger; or a cut that prices the top as shared, which changes bits.
- **Evidence.** [DECISIONS HF7](../../DECISIONS.md#the-held-factor-candidate-as-linear-part). Branch `held-cores` (d7351a92).

### mx-slices-cheapest Slices of the held sweeps cut by measured prices: DISCARDED

- **What it is.** The rows of a level are cut into slices of 16, 8, 4 and 1, each as long as its longest row. The cut took the widest that fits. Here the set-up picks, for each level, the widths whose priced sum is least, so that a long row does not make fifteen short ones read padding.
- **Reasoning.** Prices measured on a Ryzen 9 3950X, in cycles, for a slice of length `l`: 41 + 11 l at 16 rows, 24 + 5.5 l at 8, 15 + 3 l at 4, 7 + 1.6 l at 1. By them the sweeps should cost 0.942 on one worker and 0.896 on four on `digital_pll`, 0.987 and 0.969 on `logic_10k`: 1.1% and 1.6% of a run.
- **Measured** (whole runs, same bytes, commit 446bfc7e for 86052cfc). One worker: 1.016 on `digital_pll`, 1.007 on `caravel_clocking`, 1.008 on `logic_10k`, 0.988 on `sram_10k`, 0.988 on `digital_pll_use`. Four: 0.989, 0.993, 1.046, 1.005, and 0.979 and 0.976 on the two long layouts: 0.998 over the six.
- **Lesson.** A price a slice, taken alone and warm, leaves out what its neighbours do. A saving of a tenth of the sweeps on paper was nothing to 2% on the clock.
- **What would improve or reopen it.** Long layouts alone (0.978 on four), timed again with more pairs; or slices that read and write their own rows at once, which changes every price.
- **Evidence.** Branch `held-slices` at 86052cfc: 24 lines more in `slices.zig`, none in a sweep.

### held-flows A coil's current and a source between two nodes taken out of the held solve: TAKEN

- **What it is.** A two-terminal element with its current as an unknown has the row `v_a - v_b - z i = r`, with `z = w L` for a coil at the step's weight `w` and `z = 0` for a source. The held solver takes that row out exactly. For a coil a branch of `1/z` joins `a` and `b`, in the held matrix and in what GCR multiplies by. For a source the rows of `a` and `b` become one, and where the other end is held by a source to ground, as an ammeter in the supply is, the merged node is ground. What was taken out is read back from its own row after the solve. The assembled system does not change, nor does the exact factor a solve falls back on.
- **Reasoning.** Both need the same three things: an entry fed by more than one slot of the plane, a step in, a step out. The matrix GCR sees has nodes only, so no tolerance and no stop changes. A coil's branch in the held matrix is off by at most the ratio of the two steps, 2.1, and each coil is a change of rank one.
- **Why the row does not stay in GCR.** Its unit is Newton's test of a current, 1e-12 A near zero. In f32 the rounding of the node voltages alone is more than that.
- **Counted** (`research/flows/count.py`: a made-up block of 3,000 gates, f32, the core's stop, the held matrix factored whole; harder than our decks). At 1 ps 10 to 12 directions with 1, 10 or 100 coils of 0.1 or 1 nH, for 11 to 12 with an ideal supply. At 10 ps 36 to 42 for 38 to 40, but two solves of twelve stalled, both with ten coils behind a factor of half the step. With the row kept and its current near zero, nine of twelve stalled at 10 ps; at 1 mA it does as well as taken out. At 100 ps every solve stalls, the ideal supply's too.
- **What it assumes.** `1/z` within some 1e5 of its nodes' own conductances, else f32 loses the difference of the two nodes: then f64 and the exact factor, as now.
- **Not covered.** Mutual inductance, whose row names another current. Controlled sources were refused too, until [held-controlled](#held-controlled-a-controlled-source-taken-out-of-the-held-solve-with-weights-taken).
- **Measured** (Ryzen 9 3950X, whole runs; the share of what the refusal costs that comes back, one core and four). A 0 V source in the supply 98 and 97%, in one gate's wire 97 and 92%, a bond wire of 1 nH 50 and 35% for a line of 80%. The bond wire's transient alone, from a given start, 99 and 92%: the rest is its operating point ([coil-start](#coil-start-a-coil-taken-for-a-wire-where-the-operating-point-looks-for-supplies-taken)). Steps, iterations and errors are the exact factor's.
- **Tried and taken out: a stop that knows of the currents.** In a nearly linear circuit an ammeter's current near zero asked for one iteration of 126 more. Solving every system both ways showed why: after a move of 16,000 tests the volts were good to 0.0007 of theirs and the current off by 9 of its own. A least reach by each current's test mended the quiet solves, not that one, and cost up to 0.7 directions a solve on real decks whose iterations never differed.
- **Cost.** 345 lines of code where 180 were estimated: the order in which sources hang on each other, and the way back, took the rest. 2 to 3% of a run, serial, so 1,000 transistors with such an unknown on four cores run 4 to 7% slower than with the exact factor. Reading the assembled plane in place, with only the touched entries set apart, would save most of that for a second path in the fill.

### held-internal A device's internal nodes in the held matrix: TAKEN

- **What it is.** An internal node has a diagonal and its device's own conductances as branches; only `hold` in `src/session/run/topology.zig` refuses it, because the core takes every unknown past the circuit's nodes for a current (L7). VerA writes each unknown's kind into the generated model (`u_kinds`), so request 13 (b) needs nothing from VerA: one field of the layout record, and `voltage` filled from it.
- **What it changes besides.** Newton tests such a node on `vntol` and the ladder's gmin reaches it. D-L7 counted equal iterations either way. The record's layout moves, so every model compiles once more.
- **The mean.** HF2 gives every instance of a batch the mean of an output. A geometry is a card and a batch of its own, so that is right for a series resistance too; only `mfactor` can spread it.
- **Counted** (the same script). 13 directions at 1 ps for 11 to 12 without such nodes, 32 at 10 ps for 38 to 40; 20 to 22 at 1 ps if one mean served widths from 1 to 8.
- **What it leaves.** Two rows more a transistor in every vector, and no replay of such a transistor (`kept_shape.zig`).
- **Measured** (10,000 transistors with `rdsmod=1`, Ryzen 9 3950X). Factor and solve 0.25 of the exact factor's time on one core and 0.20 on four, for a line of 0.5; whole runs 0.67 and 0.53. 1.7 directions a solve more, for two. The iterations fell by 6% where the line said within 1%: they are ngspice's own now. Same error as ngspice.
- **What it would take for such a transistor to replay.** `Shape.of` refuses it because the rule speaks of three directions and four rows (`budget.zig`), and `blocks.zig`, `replay.zig`, `replayed.zig` and `kept_shape.zig` are written on those two numbers. First a kernel, since replay reads one. Then five directions as a second value of the shape: 50 kept partials a transistor for 18, a block of 36 entries for 16, a test over five moves for three. The two ends cannot be split off as plain resistors, for with `rdsmod=1` their resistance follows the gate and the bulk. The proof stands as it is: it adds up the transistors' own diagonals at a node, and an inner node has one transistor and, since HF12, the tolerance the proof uses. The settings do not: they were found and judged on circuits without such nodes, so the judging on unseen circuits is done again. *Worth, estimated:* replay saves some 0.4 of the evaluation on `logic_10k`; with a kernel the resistive block spends 850 of its 1,985 ms there, so at best 17% of a run.
### inner-closed A transistor's inner nodes taken out of the matrix inside it: TAKEN

- **What it is.** Static condensation, as finite elements have it: each transistor's inner equations are eliminated where it is linearised, at the step's weight of `dq/dt` and with the past of its inner charges, and the matrix gets what its terminals show. The inner nodes' steps come back from the terminals' after the solve. Newton solves the same system.
- **Counted** on `logic_10k` with SkyWater's cards, three nodes inside each: the same 105 steps and 347 iterations, 6.3 times fewer entries read by the held factor's sweeps.
- **Measured** (Ryzen 9 3950X). With replay the run goes from 4.0 to 0.89 s. Against the same deck with our cards 2.78 at one worker and 3.09 at four, `logic_1k` 2.62 and 2.18, `digital_pll_use` 2.75 and 3.36, for the owner's line of 1.00 and an estimate of 1.8: both missed ([log](../../../research/kernels/logs/sky130-lines.txt)). Error 1.0002 and 1.005 of ngspice's; five inverters within 2.7e-14 V of ngspice 47.
- **Why the estimate was wrong.** It counted operations. Most of the time beside the model is lines of memory: 1,040 bytes a transistor for 660. A record a transistor in place of a column a number halved what replay adds to an evaluation; closing sleepers did not get faster by it, for there the bytes themselves are the cost.
- **What would improve it.** Partials kept in f32, a third fewer bytes to close a sleeper; the inner nodes given back only in the iteration in which the terminals have settled. Some 10% together (estimated).
- **What it leaves.** Every inner node is still an unknown of the results: a run of 10,000 such transistors records 37,000 numbers a point, 32,000 of them inside transistors.

### held-own-g Each transistor's own conductance in the held matrix: DISCARDED

- **What it is.** HF2 gives every transistor of a batch the mean conductance. With SkyWater's cards a solve takes 11.8 directions where ours takes 5.5, so each one's own was tried, at the iterate the factor is made at.
- **Counted.** Directions a run: `logic_1k` with SkyWater's cards 6,765 to 10,616, `logic_1k` 7,396 to 8,820, `logic_10k` 1,627 to 1,737. Only `logic_10k` with SkyWater's cards gains, 4,129 to 3,141, and pays with 23 more factors. The mean stays: a transistor that has switched since is wrong by all of its conductance.

### held-apart A closed transistor's charge apart from its conductance in the held matrix: DISCARDED

- **What it is.** A transistor closed over its inner nodes enters the held matrix with its own capacitances and its batch's mean conductances, closed together at the step's weight. That one number falls under HF2's rule for a conductance, the smaller of a pair's directions, where a capacitance gets the mean. Here it is closed twice, at rest and at the weight, and the difference goes with the capacitances.
- **Counted** (log `research/kernels/logs/held-apart.txt`; the line, 10% fewer on both decks, written first). Directions a run with SkyWater's cards: `logic_10k` 4,128 to 3,916, `logic_1k` 6,763 to 6,889, `digital_pll_use` 30,279 to 30,189. Held at every step, which the default does not choose there, `logic_1k` 16,767 to 14,654. Our own cards keep every byte.
- **Left open: why these cards ask 11.8 directions a solve on `logic_10k` where ours ask 5.5.** Excluded, by count: the closing over the inner nodes (the open system asks 4,067 for 4,130); the mean of a batch's conductances ([held-own-g](#held-own-g-each-transistors-own-conductance-in-the-held-matrix-discarded): each one's own is worse on three decks of four); the rule a closed charge falls under (this trial). Not looked for further: it is the largest single factor between the two sets of cards that has no cause.

### ES-same No factor where the matrix is bit for bit the last one: DISCARDED (worth 1% before its cost)

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). *Ours* skips a factor by its key where a block has no device (`core-K15`) and otherwise factors at every iteration, or holds. *Counted in our runs, replay on, to the last repeat of each:* `sram_10k` 70 of 281 matrices, `sram_1k` 71 of 339, `tran_post_2k` 37 of 403, `tran_chain_10k` 33 of 488, `logic_10k` 13 of 200, `digital_pll` 4 of 429. *Why so many:* the second iteration of a quiet step finds every transistor within its budget and evaluates none, so the matrix stands. *Why it pays nothing all the same:* `sram_10k` is held, where a factor is not made anyway; on `sram_1k` it saves 0.6 ms of 57, on `tran_post_2k` 2.7 of 148, and the copy of the values, a write of the whole matrix every iteration, takes back a quarter to nearly all.

**Reopen.** The pull into the matrix reads the old value's line in any case: a flag there costs one OR an entry and no copy.

### ES-zero-skip Skip the columns whose solution is zero: DISCARDED (it costs its owner time)

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). Ours has no such test. Taken out of ESpice's solve, that solve gets faster on every deck but the smallest: 5.7 to 5.1 us, 28.2 to 26.4, 134 to 127. *Why:* the zeros of the right-hand side (0 to 11%) fill in after a few steps, so the test is nearly always false and buys nothing, and it stands between every column and the next: a compare and a branch a column of one to nine entries, mispredicted where the zeros do lie.

**Reopen.** Sparse right-hand sides, through the reach.

### ES-stacked AC as a real system of twice the size: DISCARDED

**2026-12-23, read, not run** ([research/espice](../../../research/espice/README.md)): the twelve matrices of that day are real. ESpice has both: the doubled real system on the lanes of its real factor, and `lane/clu.zig`, complex, its pivots chosen on a real matrix of the moduli. *Ours* is complex alone (`ComplexNumeric`), pivots from the operating point. *Why complex is better:* a pair is 4 multiplies and one index where the doubled form has 8 and four, and the doubled pattern costs twice the ordering. What the race of 22 December found better in ESpice's AC is its planes, not the form: `sv-ac-planes`, still planned.

### held-blind A held matrix with something in it that f32 does not see: TAKEN

- **What it is.** The solves behind a held factor run in f32. Nodes joined by 15 S and held by 1e-6 have a hold of one last place of the diagonal, and the answer comes out wrong and called solved. The held factor's pivots over their diagonals, made in f64, show it.
- **Measured** ([log](../../../research/held/logs/held-blind.txt), DECISIONS HF15). `ab_opamp` behind the pinned held factor 0.124 mV off, then 0; 120 other decks keep every byte, and all 127 at the defaults. The least pivot of 123 decks is 1.6e-7 there and 1.1e-5 on the next.
- **Lesson.** The 3 mV `steps` found were MOS 2's charge for the most part and the solve for 0.12. A BSIM4 opamp with the same pair behind its output has the same fault, a thousand times smaller.

### taken-short The currents' matrix copied by one array in place of three lists: DISCARDED

- **What it is.** `taken.zig` copies the matrix of the nodes that stay by the slot each entry is, what else feeds some, and the entries no slot feeds. One array that says where each slot goes says the same; the gone nodes' rows by the library's sort in place of a counting sort.
- **Measured, 2026-12-24** ([log](../../../research/held/logs/taken-short.txt)). Same bytes, 22 lines fewer for the 25 its line asked, and slower: `logic_10k` with an ammeter 1.02 at one core and 1.07 at four, the others 1.00 to 1.01.
- **Lesson.** The three lists are there so that every entry is written once. The file is as short as its speed allows.

### held-shape The held factor's shape tried at a step that circuits take: OPEN

- **What it is.** Whether a circuit may have a held factor is asked once, of its matrix at a step of 1 ps. One pair of nodes with 0.3 pF or more between them and 100 Mohm to the rest has no positive pivot there, and the whole circuit goes to the exact factor for good.
- **Who it hits, 2026-12-24** ([log](../../../research/held/logs/held-shape.txt)): nobody we have. Of 138 decks asked, layouts and coverage set, none is refused at 1 ps; of the corpus' 45 one is, at every step alike. Three small circuits stand near the rounding, no large one. **What it costs:** `logic_10k` with one such pair 1,727 ms for 319.
- **The cheap form is closed.** Asked at the run's own step the trial would pass and the steps' factors would not: at 10 ps the pair's hold is 1.2e-7 of its diagonal, which f32 does not see ([held-blind](#held-blind-a-held-matrix-with-something-in-it-that-f32-does-not-see-taken)). The exact factor is right for such a matrix as it stands.
- **What is left.** The nodes taken out before the solve, as HF13 takes out currents: a node with two branches is a link of a chain, and taken out exactly it leaves one branch and no fill. To be built when a real circuit of some thousand transistors is hit.

### held-single-solve One solve a step behind a held factor in a linear circuit: TAKEN

- **What it is.** SC16 solves twice on a new length of step, the second time to test the factor. A held solve tests each answer on the matrix itself, so there the second is left out.
- **What it gave.** IBM's transient grid, alone on the machine: 37.6 to 31.0 s on four workers and 61.2 to 50.1 on one, 1,424 solves for 2,012 at the same time points, within 0.26 microvolts of a run with a whole factor, as before. One line of code. Seven small decks with a linear model keep their error, but none of them is both linear and held, so they say nothing about it.
- **Evidence.** [DECISIONS SC16](../../DECISIONS.md), [the line and its result](../../../research/giants/logs/line.txt). Code: `src/analysis/tran.zig`; its test in `tests/held.zig`.

### held-lasting An exact factor kept for a length of step that lasts: DISCARDED

- **What it is.** Per length of step the shelf adds up what held solves cost beyond an exact one. When that sum reaches a factor's price, the length gets an exact factor of its own, and keeps it.
- **Reasoning.** It is the rule of who rents skis: buy when the rent paid equals the price, and you never pay more than twice the best. The lengths of a run are few because corners cut the step and it doubles back the same way: 20 in 1,424 steps of IBM's grid.
- **Why it is out.** The line asked for 0.6 of the solve that is left. Alone on the machine it gives 0.59 on one worker and 0.86 on four: the exact factor's solve is serial, 20.0 s on four workers for 23.6 on one, where the held one goes from 40.2 to 23.1. For some 90 lines four workers gain 2 s of 31.
- **What misled.** The day before it had read 0.45 on both, beside others' work, and was offered on that. A time that is no `timed.sh` ALONE is no time.
- **What went another way.** First tried was a finer cut of the held factor for all lengths: 0.71 of the solve's time at best, and never under four directions a solve, since most lengths lean on a neighbour's factor whatever its cut.
- **What would reopen it.** An exact solve that several workers share; then one worker's 50.1 to 34.6 s would show on four too.
- **Evidence.** [the line and its result](../../../research/giants/logs/line.txt); the code and its test on branch `giants`, 7f5f923d.

### coil-start A coil taken for a wire where the operating point looks for supplies: TAKEN

- **What it is.** The start that needs 2 iterations on a chip (ST1) looks for its rails from the sources through resistors. A coil is a device of the model library, so the search ends at it, the rail is an unknown like any other, and every stage hangs on it.
- **Measured.** `logic_10k` behind 1 nH and 0.1 ohm: 97 iterations, one plain and 96 up the gmin ladder; with 1 mohm where the coil was, 2. Each of the 97 makes an exact factor of the transient's pattern, under minimum degree, since HF11 leaves the dissection out where a held factor serves the transient. Together that is some 1.2 of the 1.6 s a run takes on one core (estimated from the regions).
- **What it takes.** An edge for a two-terminal device whose third unknown is a current (`flows`, HF12) and whose row has no conductance of its own at DC; `release` then has to count that edge, since it judges a node by the conductances on its row.
- **What could go wrong.** A coil that is no supply's, in a converter or an oscillator: `release` must free it, as it frees a node under a load resistor.
- **Taken, 2026-12-24** ([log](../../../research/starts/logs/coil-start.txt), DECISIONS ST4). Nodes that coils join count as one: a source's node stands for them where there is one, `release` judges their rows together with the resistors among them left out, and the coils' currents weigh nothing. `logic_10k` behind its coil 97 iterations to 2, the run 0.39 at one core and 0.35 at four; `logic_1k` 0.94. The error against the fine reference is the same, 21 decks without a coil keep their bytes and their time.
- **Coils that are no supply's.** 14 circuits, converters, tanks, chokes, a coil under a load, bond wires: never more iterations than from zero, always the same point. Three small ones, which main's start solved whole, take one or two iterations more than there. A coil with a large resistance of its own is the case that loses: a loaded rail behind 1 or 10 kohm in the coil costs ten iterations, `itl4`, at one input of two, and wins twenty at the other.
- **Lesson.** Two nodes on one coil must be judged as one. Judged apart, each would hold the other up, and a converter's output would stay at the ground its load ties it to.

### load-path A torn node held by the resistance of its whole path: TAKEN

- **What it is.** The start that needs 2 iterations on a chip (ST1) holds a node at its nearest source's voltage while the links to its held neighbours outweigh its load. A load of several resistors to ground passes that test at every node, each held up by the next, so the gate that drives it starts at 0 V.
- **Taken, 2026-12-25** (DECISIONS ST14). The whole path's resistance is compared with the load. `logic_10k` with such a load on one gate, on three and on ten: 131, 131 and 133 iterations to 4. No open operating point of 144 takes more.
- **A freed neighbour counts in series with the load that freed it.** Its link in full would free every node behind it, since no link of a mesh is weaker than a whole path: one freed point, a whole mesh.
- **What it costs.** Two equal resistors of 20 kohm at a gate: 3 iterations for 2, their middle held at 0 V where the old rule freed it.
- **Lesson.** The first version of the test passed under the old rule too, for its load was heavy enough for both. A test of a mended rule needs a case between the two thresholds.

### held-stall A stalled held solve gets a factor of its own matrix at once: TAKEN

- **What it is.** A held solve ends in one of three ways: solved, out of its 25 directions, or stalled, when a direction is no shorter than half the one six before it. Out of directions, it got a factor of its own matrix and was done in 2 more. Stalled, it ran again in f64 behind the same factor and then went to the exact one. Now both get a factor of their own, and one that stalls behind that goes to the exact factor.
- **Reasoning.** Every solve of four stretched decks was logged. In the 107 solves of 109 that f64 did not save it stopped after as many directions as f32 had, in the mean to a tenth, so rounding was not what stopped them. Most stalled behind a factor of an earlier solve at the same length of step, whose devices had moved on.
- **Measured.** 0.85 of a run at one worker and at four on `logic_10k` with its times 30-fold. Of 739 solves 41 went to the exact factor before, none after; with ten coils 23 of 1,250 before and 1 of 1,247 after.
- **What it assumed wrongly at first.** That only the held factor goes stale: with the renewal behind that alone 42 solves still went to the exact factor.
- **What is left.** One solve that stalls behind a factor of its very matrix, 21 ms where an exact one takes 6: most of it is the first exact factor of the run, whose planes are made there.

### held-controlled A controlled source taken out of the held solve with weights: TAKEN

- **What it is.** HF13 takes an ideal source out by making its two nodes one. A controlled one has third nodes: those its row reads (`E`) or those whose rows its current enters (`F`). The node that leaves then stands for its partner and, times the gain, for what is read, and its row goes to its partner's and, times the gain, to those it feeds. A coil's four entries go by the same rule.
- **Reasoning.** The elimination is exact whatever the gain is, so nothing after it knows of the source. The held factor must stay one of branches, so it is made without the gains, and GCR sees them in the matrix it multiplies by, as it sees a transconductance.
- **What was hard.** The order. Which node leaves is a tree's question, and a third node must stay: a tree is rooted there. When a source may leave is another: after all it reads. As one step the coupled coils were refused, for a tree rooted at its first source; as two they go. The second goes back along what a source waits for, one visit each: 0.4 s for chains of 5, 20 and 50 thousand numbered at random, where passes over all took 4.1 s for the first two (a build without optimization).
- **What the gate caught.** Two sources from one node to ground, a loop, read past an array in the shortened walk; my own filter had left that suite out.
- **Counted.** 1,627 directions on `logic_10k` with and without `E`, 1,632 with `F`, 1,686 with a gain of 100,000 in feedback; 1,628, 1,627 and 1,634 with 10, 100 and 1,000 `E`. No count up to there stops the held way from paying.
- **Cost on the way.** Copied an entry at a time, the matrix made a run with `E` 1.08 of the deck without on four workers; shared by the workers 1.08 still, a meeting and the lines it moved ate the gain. In whole stretches it is most of the way to nothing on one worker, since almost all entries stand as they stood.
- **Result.** Over the deck without a source 1.02 and 1.02 on `logic_10k`, 1.01 and 1.03 on `drawn_10k` with `E` and `F` on one worker; on four 1.053 and 1.043, 1.029 and 1.054, for 4.96 and 4.95, 2.29 and 2.28 before. The line was 1.05: missed by 0.004 at most, and taken.
- **What came along.** `B v=`: its partials move at each iteration, and so do the weights. It refused the factor as `E` did.
- **What it does not do.** `H`, and with it a netlist's `K`, whose coils are sensed by `H`. With `F` in that place they go: 30 and 100 coils with one ammeter each and a node of 1 uS for its current. At 1 S that node's test of 1 uV is an ampere's millionth, the solve stops too early for the coil beside it, and Newton takes 486 iterations for 300: **a current kept as volts needs the scale at which a volt's test is an ampere's.**
- **Evidence.** [the lines and their result](../../../research/kernels/logs/controlled.txt); tests in `src/solver/linear/held/tests.zig` and `tests/held.zig`.

### held-border A border around the held factor for the currents it refuses: DISCARDED

- **What it is.** The rows and columns of the refused currents stay outside the held factor; each new factor solves for them once, and a small dense system closes every solve.
- **Why it is out.** By reading: for `E` and `F` the elimination is exact and leaves nothing to border, at no solve more.
- **What would reopen it.** A current that reads a current, `H`, alone in a large circuit.
- **Evidence.** [DECISIONS HF17](../../DECISIONS.md#the-held-factor-candidate-as-linear-part).

### own-tree A solve's own factor made and swept by the tree's parts: TAKEN (planned)

- **What it is.** Once a transient switches, a solve that has spent 25 directions gets a thinned L U of its own matrix (HF4). One worker makes it and one worker does every solve behind it, the product and the vectors too (HF6: "it may join parts"). Here it is made row by row inside each node of the held factor's tree, a node after its branches, and laid out for the crew as the held one is.
- **Reasoning.** HF6 left it serial when such factors were a handful a run. On `layout_rw` 324 are made and 2,842 of 3,284 solves stand behind one: 445 of the 530 G instructions of the longest chain on eight threads.
- **What it assumed.** That such a factor joins the parts. It hardly does: of a million entries of the matrix 442 lie across two branches. Without them 25,381 directions for 25,341, 3,284 iterations for 3,284.
- **The bound, by counts.** The making by nodes gains 2.99, 4.17 and 5.20 times at 4, 8 and 16 workers; its solves are taken to share as the held ones do (3.7, 6.4, 10.2, counted). The run then 3.5, 6.0 and 9.5 times one core. Memory is not in it: **2026-12-29, with memory counted:** about three quarters of the time without it at eight workers on the Ryzen, foretold, and never under the 46 s that its 1.55 TB take at 33.5 GB/s, where the run takes 100 s today. Where memory does not bind, 6 times one core. The 5.9 once written here for the Ryzen was wrong.
- **What it needs.** A node above the parts is solved by its triangle's thinned inverse (HF7); this factor has two triangles, so two inverses.
- **What in it is independent.** The parts, then the nodes of one height: cores. The rows of a level: lanes, as today.
- **What would close it.** Under 2.5 times one core on eight threads by the clock, or one core over 1.01.
- **Evidence.** [layout-threads](../../../research/layout-threads/README.md), counted 29 December 2026 on a loaded machine; no clock yet.
- **Why half the longest step keeps eight threads busy** (the lead's runs): not for fewer lengths, for nine held factors serve all of them at every step tried, but because the held factor lasts there: 22% of the solves stand behind one of their own for 87%.

### own-branches The device-free factor made again in place of a solve's own: DISCARDED

- **What it is.** The held factor made anew at the present iterate when a solve has spent its 25 directions; the matrix's own only when that fails too. Its making and its sweeps are shared by the workers already, so it is 40 lines.
- **Reasoning.** On a card this very renewal cures the same circuit (card-renew), with each card's mean conductance.
- **Why it is out.** 47,229 directions for 31,800 on `layout_rw` and 3,412 iterations for 3,284: 1,349 G instructions for 987, so one core would take 1.37 times as long. A processor's factor leaves out entries under 1e-3, a card's under 1e-5, and a card's direction is cheap.
- **What it would have given.** The chain on eight threads 256 G for 530; own-tree gives 164 and costs one core nothing.
- **What would reopen it.** A renewed factor that takes at most a tenth more directions than the matrix's own.
- **Evidence.** [trials](../../../research/layout-threads/logs/trials.txt), counted.

### own-kept A solve's own factor refilled on the last one's pattern: TAKEN

- **What it is.** A factor of a solve's own matrix that has tired is made again on the pattern it has: each row is worked out in a working row of its worker's own and only then stored; an entry left out stays out, so no heap, no thinning and no sort. Eight times on one pattern, then a whole one; a solve that fails behind a factor gets a whole one at once. All by counts.
- **Reasoning.** A whole making on `layout_rw` takes 2.4 M products and 297 M instructions, most of them heaps, marks and sorting. On the pattern it is 80 M, 0.27.
- **What came, counted.** `layout_rw`: 483 makings, 61 of them whole, for 324 whole ones; makings 96.2 to 53.1 G instructions; directions behind own factors 0.988 a solve; one core 0.947 of the instructions, the chain on eight threads 334.3 to 291.2 G. `logic_10k_mos1` 0.982, `digital_pll_use` 0.997. The other circuits make no such factor and keep their bytes.
- **How a pattern ages.** On `layout_rw` not at all, 8.9 directions a solve behind the first and the thirtieth. On layouts and logic with times stretched ten- and thirtyfold up to 1.2 times the directions without a limit, 1.05 on the mean and 1.07 at most with eight. Four is better there (0.972 of all instructions for 0.978), eight on `layout_rw` (0.940 for 0.951).
- **By the clock** `layout_rw` at eight workers 112.3 to 102.9 s, 0.916, where 0.93 was asked (DISTURBED, two slots alike).
- **Error.** 1.0000 of today's, rms and worst, on sixteen circuits by 24 pairs each against careful runs, eight of them not used to choose; the two arms lie at most 0.5 uV apart where the error is millivolts. On `layout_rw` under 0.01 uV at all 37 saved nodes, so no careful run was needed.
- **Lesson.** The bound had guessed a fifth of the making for the numbers alone; it is 0.27. Only a third of that is products: rows of seven entries are mostly loop.
- **Near it.** US 9,170,836 (O-NV): the new matrix is never written into the old factor's places; `thinned.refill` says where that is held.
- **What in it is independent.** The rows of a level of L, or the parts of the tree: cores, not built.
- **What would improve or reopen it.** A limit that follows how the directions rise; the making shared.
- **Evidence.** [the line and what came](../../../research/layout-threads/KILL.md), [counts](../../../research/layout-threads/logs/kept.txt), [the choice](../../../research/layout-threads/logs/kept-choice.txt), [errors](../../../research/layout-threads/logs/kept-error.txt).

### own-vectors All but the sweeps shared behind a solve's own factor: TAKEN

- **What it is.** Behind a factor of a solve's own matrix worker 0 sweeps, and everything else of a direction goes to the crew by the rows each owns: the matrix and the right-hand side taken in, the product, the sums, the updates. One more meeting a direction.
- **Reasoning.** HF6 kept such a solve on one worker, "it may join parts". That is true of the sweeps, which go by the tree, and of nothing else: 212.9 of the 342.6 G instructions behind such factors on `layout_rw`.
- **Why the bytes stay.** One worker already added every sum part by part of the tree, in the parts' order. A crew adds the same parts in the same order.
- **What came, counted.** The chain at eight threads 524.0 to 359.0 G, where 340 was foretold: 23 G were worker 0's besides, the division by the pivots, one row at a time. That loop and the one before the sweeps, in lanes, took 5% off one core's instructions as well (980.0 to 928.3 G) and brought the chain to 334.3. At 2, 4, 8 and 16 threads 1.58, 2.21, 2.78 and 3.21 times one core. How even the phases are: 7.6 of 8 cores at work.
- **Lesson.** A bound that leaves out what one worker does between the shared parts is told by the first count after building. And a `for` over slices of `f32` was scalar here for a week in the hottest solver.
- **What would improve or reopen it.** Fewer bytes (tran-bytes), and the sweeps (own-levels or own-tree).
- **Evidence.** [the lines and what came](../../../research/layout-threads/KILL.md), [counts](../../../research/layout-threads/logs/built.txt).

**2026-12-29, by the clock** (Ryzen 9 3950X, main against the batch). Eight workers, 128.1 and 126.0 s for 109.9 and 109.7, DISTURBED: 0.87, where instructions had said 0.64. Four, ALONE beside builds on other cores, 161.4 for 157.9; one 315.0 for 299.1, where the quiet machine gives 195.5. The run waits for memory, 1.8 TB of it ([memory](../../../research/layout-threads/README.md#in-seconds-it-waits-for-memory)).

### own-levels A solve's own factor swept level by level by the crew: OPEN

- **What it is.** Both sweeps are laid out by levels of rows already. A wide level is cut among the workers, narrow ones in a row stay worker 0's, and all meet around each shared stretch.
- **Counted.** 324 factors of `layout_rw`: 499 levels each way, 307 rows on the mean. Down, 11 levels hold 75% of the entries and 94% of the rows, then a tail of 424 levels under 16 rows with 10%. Up, no level has over 1,275 rows.
- **Bound.** 1,367 us of sweeps a direction on one core become 623 on eight at 1 us a meeting (some 260 of them), 551 on sixteen; at 0.3 us 379 and 304. The chain at eight 334 to 264 G. The prices are fitted, not measured.
- **What in it is independent.** The rows of a level: cores, on top of the lanes. A row's sum does not depend on its slice, so the bytes stay.
- **What would close it.** Under 1.15 times on `layout_rw` at eight by the clock.
- **Evidence.** [levels](../../../research/layout-threads/logs/levels.txt).

### own-awake Workers that wait inside a solve stay awake past a millisecond: DISCARDED

- **What it is.** `flag.Patience` lets a waiter sleep after 1 ms, chosen for the stretches between two shared regions. Inside a held solve the wait is for worker 0's sweeps of an own factor and always ends, so there it went on yielding for 20 ms. 12 lines.
- **Counted** on `layout_rw`, eight workers: 174 and 159 thousand sleeps a run, 16 and 14 with it.
- **By the clock** there was no time in it: 93.0 and 92.2 s to 91.7 and 91.4 in two pairs, 100.5 to 101.5 in the lead's slot, where its line asked for 0.95. A sleep costs some 7 us of the run at most. On a full machine six turns each gave a mean of 1.05 and a least of 0.99.
- **Lesson.** Waits of half a millisecond a direction were read off a slot that was void, and a cure was built on them. The sleeps were real and were not what the run waited for: it waits for memory.
- **What would reopen it.** A machine where a wake costs ten times as much.
- **Evidence.** [the turns](../../../research/layout-threads/logs/awake.txt), [the slot](../../../research/layout-threads/logs/clocks.txt).

### held-window The matrix's rows sorted by length inside 1,024 and not 64: TAKEN

- **What it is.** Rows of one slice have the length of the longest. Sorted inside a longer stretch they are more alike: 1.16 M places for 1.37 on `layout_rw`, 1.11 M being entries. One constant, `slices.window`.
- **Counted.** The same bytes of the answer everywhere; one worker's instructions 0.984 to 0.998 on seven circuits; the product reads 1.7 MB less of 31 a direction.
- **By the clock** `layout_rw` at eight workers 102.9 to 100.5 s, 0.977 (DISTURBED). Small circuits undecided: 0.97 and 0.95 on the mean on one core and four, with copies of the old program as far off.
- **What it assumed.** That 64 was chosen by the clock; no record says so. A row's result still falls within a page.
- **Evidence.** [memory](../../../research/layout-threads/README.md#in-seconds-it-waits-for-memory).

### held-short Two bytes an index past 65,535 unknowns: DISCARDED

- **What it is.** card-upper on the processor: an index in two bytes from a base that the sixteen entries of a step share. It would take the place of the four-byte form that large circuits have, so no second path.
- **Why it is out: counted before any code** (`logs/reach.txt`). The sixteen entries of a step come from sixteen rows, one of which reads its own part and another the nodes above the parts, at the end of the vector. Of the matrix's steps 12% reach over 65,536, of an own factor's 22 and 27%, of a held one's 15 to 53%.
- **What is left.** With such steps cut in two the matrix takes 0.87 of its bytes and an own factor 0.98: some 2 of 97 s of `layout_rw` by the model, where the line asked for 4. Left at four bytes behind a branch a step 0.81 and 0.85, some 4 s less the branches.
- **What would reopen it.** An order in which what a part reads lies within 65,536, or a processor whose memory binds harder.
- **Evidence.** `short.py`, [counts](../../../research/layout-threads/logs/reach.txt).

### held-half A factor's values in half precision: DISCARDED

- **What it is.** The factors leave out what is under a thousandth of a pivot; half precision rounds to a two-thousandth. Eight values are widened by one instruction on a processor with F16C.
- **Bound.** 2 of 8 bytes a place of the factors: some 3 of 99 s at eight workers, if no direction more is needed.
- **Why it is out.** The lead's word, 29 December 2026: other bytes and directions nobody has counted, for 3 s.
- **What would reopen it.** Factors that take most of a direction's bytes.
- **Evidence.** arithmetic; not run.

### own-cut A solve's own factor cut later, for fewer directions: DISCARDED

- **What it is.** Entries left out under 3e-4 or 1e-4 of the pivot and not 1e-3: a better factor, for a direction reads twice as much matrix and vectors as factor.
- **Counted on `layout_rw`.** 23,659 and 22,169 directions behind own factors for 25,341, with factors of 1.38 and 1.94 M entries for 1.11: the same bytes within a hundredth at 3e-4, 1.07 times at 1e-4, and more to make.
- **What would reopen it.** Directions that fall as fast as entries grow.
- **Evidence.** [cuts](../../../research/layout-threads/logs/cuts.txt).

### tran-bytes What evaluation, assembly and step control read and do not need: TAKEN

- **What it is.** On `layout_rw` they bring 664 of the 1,165 GB that a run takes from memory at eight workers. A count by plane found what of it is no news: two copies of the unknowns for every transistor, awake or not (RB13); and in the assembly 700 thousand zeros of the linear elements' plane with the list of where they lie, the names of the other 412 thousand, and slots without a device written again at every system (GA5).
- **What came.** 664 to 625 to 577 GB by function, 39 and 48; on 1.6 ns of the run in turns 79.2, 74.9 and 70.3. Main's bytes at every worker count. Instructions 0.973 on the layout, 0.95 to 1.0004 on ten others.
- **How to count.** First touches. What a system reads twice it finds in L3 at eight workers, which lie over 64 MB of it here; the first estimate counted those too and was wrong by all of its 75 GB (tran-at-once). And by function: the solver's own bytes move by 20 of 50 GB with what other programs leave of the L3.
- **What stays, and why.** A sleeper is read for its test (72 bytes), its line and slopes (96), and its block's 16 entries (128). Its entries are read in every system by the owner's rule O-BA; keeping the sums of slots that nobody woke would be the largest gain left and is forbidden. A single number that says "asleep for sure" settles 61% of the sleepers, so hardly a whole line of eight.
- **What in it is independent.** The transistors and the slots: lanes, cores.
- **In seconds.** By arithmetic 3.0 to 3.6 of some 90, at 33.5 GB/s; four pairs in slots of the whole machine were all disturbed and show nothing.
- **What would improve or reopen it.** Nothing that is worth its lines today: single precision is a no (tran-single), and three finds of 4 to 6 GB stand in the [log](../16-log.md).
- **Evidence.** [Lines and what came](../../../research/tran-bytes/KILL.md), [bytes by function](../../../research/tran-bytes/logs/functions.txt), the count itself `research/tran-bytes/count.py`.

### tran-at-once The awake evaluated in the block that tested them: DISCARDED

- **What it is.** Replay tests every transistor, collects the awake and deals them out; the second pass brings 616 bytes for each, 320 of which the first had just read. Evaluated behind their block's test, those would be in the first two caches.
- **What came.** 1,224 GB for 1,220 on `layout_rw` at eight workers; the second pass's own functions 77 for 108, the others as much more. On four cores that share 16 MB of L3 223.5 for 230.9 GB in 1.6 ns, the 22 MB a system that were counted.
- **Why.** Eight workers lie over four L3 caches here, 64 MB, and the second pass found its lines there.
- **What would reopen it.** Less L3 a worker, or a layout several times as large. The [patch](../../../research/tran-bytes/at-once.patch) is 75 lines, with its test; the shares of blocks cut by the awake of the last system.
- **Evidence.** [KILL.md](../../../research/tran-bytes/KILL.md).

### tran-single A sleeping transistor's block in single precision: DISCARDED

- **What it is.** The matrix is pulled from 16 doubles a transistor, 21 MB a system on `layout_rw`, though the solver reads it in single precision. As `f32` a block is one line of memory.
- **What to watch.** The row entries are the line and the slopes times the volts, and they are the residual: the line has to go through the point the transistor was evaluated at with the rounded slopes, or a volt times 6e-8 of the slope is an error that stays. Then the slopes only steer Newton.
- **Bound.** Some 27 MB a system, 90 GB of the run, with the writes of the awake (from the sizes, not run): at 33.5 GB/s some 3 s of the run, 3 in 100.
- **Why not.** For those 3 in 100 every answer of every circuit that replays would move, with charges among what is rounded. The lead's no, 30 December 2026.
- **What in it is independent.** The transistors: lanes, cores.
- **What would reopen it.** A machine or a layout where these 90 GB are a tenth of the run. Then the error in pairs, at most 1.01 of today's.
- **Evidence.** The count in [KILL.md](../../../research/tran-bytes/KILL.md).
