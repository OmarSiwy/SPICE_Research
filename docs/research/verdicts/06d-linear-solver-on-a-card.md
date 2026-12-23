# Verdicts: the factor and solve on a graphics card

Conventions as in [06a](06a-linear-solver-factor.md). Source: ESpice's study of its card factor ([ESpice 10 §0](../sources/espice/10-device-lu-chain.md#0-findings)) and the cross-field lane. Card constants, launch rules and round 4's card runs belong to [08-gpu.md](../08-gpu.md). The fact behind every entry: one sparse factor is a chain of dependent steps at about 0.85 to 2 us each, not arithmetic, so a card needs *width*: many matrices of one pattern, or fronts turned into blocks.

### ES-M4 Batched refactor: a lane is a value set (ESpice G9): OPEN: re-judge

**2026-12-22, campaign, both paths.** Waits for run B, for batches only. Newton over a window, corners and samples do supply lanes, as it says; but all three now solve with one held factor or with inverted blocks (lin-shared-factor, cg-couple), so a factor in every lane is wanted only where a sample's own matrix cannot be served by the nominal one: mismatch over some 3 mV by r2-B4's counts.

- **What it is.** One index stream for the batch, W value sets with the lanes of an entry adjacent, one thread a lane.
- **Reasoning.** One circuit has W = 1 and leaves the card at 0.4 to 2.8% of its arithmetic. With W lanes each chain step carries W times the work at the same time, until memory binds: about 9 to 13 lanes on the logic deck and 43 to 61 on the SRAM deck by cache rate. ESpice's own batched refactor showed no knee to 256 lanes and 130 ms at 4 lanes, but it is a per-lane replay with lanes in the outer axis, the layout measured 8 to 10 times worse. So the right form has only been run as a stand-in.
- **What it assumed.** That a single transient has no lanes. Newton over a window of W steps, corners, samples and frequencies all supply them.
- **Lesson.** A bad layout was measured and the method nearly took the blame.
- **What would improve or reopen it.** Next: our width-1 replay entry with 16 and 64 lanes adjacent on one card, on the mesh and an extracted pattern, against 16 cores running `lin-w64`. Kill under 2x.
- **Evidence.** [ESpice 10 M4](../sources/espice/10-device-lu-chain.md#m4-batch-axis-a-lane-is-a-value-set), [ESpice 10 §2](../sources/espice/10-device-lu-chain.md#2-roofline-for-the-refactor), [audit 3 (c)](../sources/lead/round3-AUDIT.md#c-hardware-against-round-2), [brief §2.6](../sources/lead/circuit-core-build-prompt.md#26-gpu-claims-what-was-measured-on-cards-and-what-is-still-a-model). Code: `replay.zig` `lu_replay` (entry exists).

### ES-M1 Supernode chunk as the unit of the card's refactor (ESpice G2): DISCARDED (a card factors no large matrix any more)

**2026-12-22, campaign, both paths.** Moot. It speeds up a factor that no plan makes on a card. The card's loop holds one factor and solves a window at once with inverted small blocks (cg-couple): 12 to 24 factors a run come from the host. At the best its model promised, 0.4 ms a factor on an A100, it would still lose to a round's whole solve of 0.71 ms once the triangular solves of the same kernel are added, 4.5 ms measured. The same idea as ES-G2, closed with it (priced). Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** A thread block takes several columns of one supernode at once: external source runs without barriers, then an in-chunk sweep.
- **Reasoning.** Source runs alone shorten the chain by 1.6x to 1.75x at most; levels must collapse too. ESpice wrote it, tested it on host threads bitwise, and it has never run on a card.
- **What it assumed.** One matrix a call.
- **Lesson.** It has waited for a card run ("needs GPU-1") since November.
- **What would improve or reopen it.** Order of work there: measure one chain step first (M0). In our core the tile plan is the same table.
- **Evidence.** [ESpice 10 M1](../sources/espice/10-device-lu-chain.md#m1-supernode-chunk-as-the-refactors-ticket-unit-with-source-runs), [ESpice 18](../sources/espice/18-lever-verdicts.md#gpu)

### ES-M2 Card solve tail: loads before the waits, sweep by level: DISCARDED (no triangle is swept on a card)

**2026-12-22, campaign, both paths.** Moot. The 48 to 73% of a card's LU that it attacks belongs to a call that no plan makes: nothing on the card sweeps a triangle, neither the window's solve (inverted small blocks) nor the held matrix of a layout (a thinned inverse, two products). Its lesson, to follow a panel's own levels and not 64 fixed steps, is what r5-S13 does on a processor.

- **What it is.** Load the dense in-panel block before waiting on earlier panels; sweep a panel by its own dependency levels instead of 64 fixed steps.
- **Reasoning.** The tail panels are predicted to be the largest card term, 48 to 73% of the LU, a pure chain of 3,072 row steps where the depth is 909. Exact, no new storage, never run.
- **What it assumed.** One right-hand side.
- **What would improve or reopen it.** X1 replaces it if the rounding class is allowed.
- **Evidence.** [ESpice 10 M2](../sources/espice/10-device-lu-chain.md#m2-solve-tail-loads-off-the-chain-sweep-by-in-panel-level), [ESpice 10 §6](../sources/espice/10-device-lu-chain.md#6-ranked-list-for-an-fp64-class-card)

### ES-M3 Shorter steps in the per-column card kernel: DISCARDED (a card factors no large matrix any more)

**2026-12-22, campaign, both paths.** Moot with ES-M1. At its best the chain it shortens stays at 1.5 to 2 ms a factor; a round's whole solve in the card's loop is 0.51 ms on an H100 and 0.71 on an A100 (priced). ES-M0, which would measure the step it is built on, stays open in run C only to explain old numbers. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Publish a column before its growth test; issue the next loads before the barrier.
- **Reasoning.** Twenty lines and exact. The barrier times it is priced on were never measured (M0).
- **What would improve or reopen it.** M0: three small kernels.
- **Evidence.** [ESpice 10 M3](../sources/espice/10-device-lu-chain.md#m3-shorter-steps-in-todays-per-column-kernel)

### ES-M6 An ordering that shortens the trunk (B7): TAKEN

**Settled 2026-12-22 (check): `built`.** Lanes disagreed (solve: hook). Nested dissection is built and `place` takes the shallower order when the factor is pinned to a card.

- **What it is.** Choose the elimination order for depth where a chain binds and for fill where arithmetic binds.
- **Reasoning.** ESpice could not take it: a different order is not bitwise with its host, and its own dissection filled 116x. Our core orders per plan, METIS-like dissection exists, and the planner compares pairs on the host and depth when the factor is pinned to a card.
- **Lesson.** A rule of the old project, not a fact about the method.
- **What would improve or reopen it.** Independent sets go further for thin circuits: 11 levels instead of 1,089.
- **Evidence.** [ESpice 10 §6](../sources/espice/10-device-lu-chain.md#6-ranked-list-for-an-fp64-class-card), [round 2 B7](../sources/lead/RESEARCH-challengers-v2.md#b7-order-for-depth-on-h2-espices-m6-now-measured-on-the-synthetic-family), [r3 netlists §4](../sources/r3/netlists/REPORT.md#4-orderings-fronts-and-depth-h--10-ps-real-2-ps-replica-m). Code: `plan/ordering.zig`, `place.zig`.

### X1 Solve by levels of inverted pivot blocks (F1, G1): pointer to F1

**Settled 2026-12-22.** One idea, one verdict: [F1](08b-gpu-factor-and-solve.md#f1-inverted-supernode-blocks-as-a-solve-form-discarded-for-whole-inverses). Below is this lane's reading, kept for its numbers. Its ledger row said: status never tested; Round 1 rejected it untested, on the argument that inverses of chains are dense; best number 25 to 126 levels at blocks of 64 columns and +20 to 46% entries (counted, six real designs); stand-in solves 2.2 to 8.8x faster (measured on cards).

- **What it is.** Invert each supernode's diagonal block once a factor. A sweep is then one dense product per block and level. Amalgamate chains of supernodes up to a width cap B to trade entries for levels.
- **Reasoning.** Round 1 rejected it untested, on the argument that inverses of chains are dense. Counted, fundamental blocks need no fill and cut 1,103 to 6,852 column levels to 120 to 1,209; B = 64 leaves 25 to 126 and B = 256 leaves 15 to 36. Real fundamental supernodes are narrow (59 to 196) although fronts are wide, so amalgamation matters more than on the synthetic family. It does nothing for the refactor chain.
- **What it assumed.** One right-hand side on a card, which still loses to one core by 2.2 to 8.9x.
- **Lesson.** An argument stood in for a measurement for two rounds.
- **What would improve or reopen it.** Next: one solve of an extracted factor in three forms on one card. Kill under 3x over the column form. Its real customer is a batch of right-hand sides on one factor (`lin-shared-factor`).
- **Evidence.** [r3 crossfield X1](../sources/r3/crossfield/REPORT.md#x1-inverted-pivot-blocks-triangular-solves-by-supernodal-level), [r4 bigdesigns §4.1](../sources/r4/bigdesigns/REPORT.md#41-inverted-pivot-blocks-on-amalgamated-supernodes-real-structure), [r4 bigdesigns G1](../sources/r4/bigdesigns/REPORT.md#g1-chain-amalgamated-inverted-pivot-blocks-a-setting-of-the-f1x1-hook), [audit 3 (a)](../sources/lead/round3-AUDIT.md#a-post-layout-depth-f1-x1-l1-and-the-real-matrices), [brief §2.5](../sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research). Code: `solve_forms.zig` (host bodies).

### X2 Refresh front inverses by products (Newton-Schulz, F2): pointer to F2

**Settled 2026-12-22.** One idea, one verdict: [F2](08b-gpu-factor-and-solve.md#f2-front-refresh-across-newton-passes-discarded). Below is this lane's reading, kept for its numbers. Its ledger row said: status never tested; The only idea found that attacks the refactor's *chain*: w dependent columns become 2k products; best number 2 to 6 iterations when warm, 38 cold, at 6 dense LUs of arithmetic each (measured on one 150-wide front).

- **What it is.** Keep the inverse X of a pivot block from the last iterate and repeat X := X + X(I - S X) until the residual, which squares each time, passes a test.
- **Reasoning.** The only idea found that attacks the refactor's *chain*: w dependent columns become 2k products. It costs 12 to 48 times the arithmetic, which a card has to spare in the chain-bound regime (0.4 to 2.8% of its pipe in use).
- **What it assumed.** One front with an exact interior. Whole trees and conditions above 1e10 are untested.
- **What would improve or reopen it.** Next: recorded Newton sequences of a real pattern, every front of a nested-dissection tree. Kill above 4 iterations median. In a batch it is one product over all lanes, started from a neighbour lane's inverse.
- **Evidence.** [r3 crossfield X2](../sources/r3/crossfield/REPORT.md#x2-newton-schulz-refresh-of-front-inverses-products-only), [audit 3 (a)](../sources/lead/round3-AUDIT.md#a-post-layout-depth-f1-x1-l1-and-the-real-matrices)

### X3 Preconditioner without any chain (F3): DISCARDED (the thinned inverse has no chain either and needs a third of the iterations)

**2026-12-22, campaign, both paths.** Two of its three parts were judged on real circuits. The inverted blocks are taken, over a window (cg-couple). A few block-Jacobi sweeps around them pay on a card and are superseded by a kept polynomial (lin-tri-jacobi, r3-product). The multigrid cycle for a mesh is replaced by a thinned inverse of the held matrix: 4.4 to 8.7 applications a solve, no chain, against 74 to 76 iterations of default multigrid on real grids.

**Settled 2026-12-22 (check): `never tested`.** Lanes disagreed (solve: hook). Same idea, same evidence; the status above is the one the code and the sources support.

- **What it is.** Inside torn Krylov: invert each cell's small block, a few block-Jacobi sweeps, and a multigrid V-cycle for the mesh. Everything is a wide product.
- **Reasoning.** It needs only products and small batched inverses, so it is the simplest solver to put on a card. On real designs the cell block is one thick component, not 5 by 5 cells, and default multigrid needed 74 to 76 iterations on real grids, so both halves are in doubt.
- **What it assumed.** Synthetic cells.
- **What would improve or reopen it.** Next: block Jacobi over N3's blocks on `housekeeping`. Kill above 40 iterations.
- **Evidence.** [r3 crossfield X3](../sources/r3/crossfield/REPORT.md#x3-chain-free-torn-preconditioner), [audit 3 (b)](../sources/lead/round3-AUDIT.md#b-b1-on-real-designs-and-the-work-built-on-b1)

### lin-tri-sync Synchronisation-free and per-row triangular solves: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, measured: ESpice's persistent kernel works this way, and its solves take 4.5 ms on an A100 for a 10,000-transistor SRAM, six times a round's whole solve in the card's loop (0.71 ms, priced). Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** One thread a row, busy-waiting on the rows it needs, no level analysis.
- **Reasoning.** ESpice's persistent kernel already works this way; pushing updates by atomics breaks the byte rule. The chain length is untouched.
- **What would improve or reopen it.** None beyond X1.
- **Evidence.** [ESpice 10 §3.3](../sources/espice/10-device-lu-chain.md#33-triangular-solve)

### lin-tri-block Recursive block triangular solve: OPEN

**2026-12-22, campaign, both paths.** No triangle is swept on a card. On a processor it can gain only where a factor leaves L2, so not under 10,000 transistors of logic; the bound is the sweep's rest, 1.3 to 1.4x of the linear part. Decided by run 2 of PRIORITY.md: if one sweep on many cores is bound by memory, test it, else close it.

- **What it is.** Split the triangle recursively into small triangles and sparse square blocks, whose products parallelise.
- **Reasoning.** Listed by ESpice as keeping its bits only if each row keeps one chain. Never priced for circuits. It attacks locality more than depth, which nested dissection plus X1 attacks better.
- **What would improve or reopen it.** Only if X1 fails on memory.
- **Evidence.** [ESpice 10 §3.3](../sources/espice/10-device-lu-chain.md#33-triangular-solve)

### lin-tri-jacobi Jacobi or Neumann sweeps as triangular solves: TAKEN (on a card, over blocks; counted, not timed)

**2026-12-22, campaign, both paths.** As it was judged, sweeps over single unknowns of a factor, the closing stands: factors are far from normal. Over whole blocks of the matrix itself, each walked through time, the sweeps converge on three circuits of 10,000 transistors: 8 sweeps leave at worst 3.3e-2 to 5.9e-2 of the residual, and GMRES finishes. 82, 111 and 86 waits against 198, 252 and 202. As good as the learned polynomial (r3-product) and it needs nothing learned; but it is further from its stop, 18 of 23 rounds need GMRES at the end on `logic_10k`, and with 4 sweeps it left more than it began with on `sram_10k`. Its accuracy class was not run. Take the polynomial first, this as its fallback. [counts](../../../research/campaign/paths/logs/apply-1.txt).

- **What it is.** Replace the exact solve by a few matrix products.
- **Reasoning.** Circuit factors are far from normal, so the sweeps diverge or need many steps.
- **What would improve or reopen it.** None on circuit factors.
- **Evidence.** [r3 crossfield §3](../sources/r3/crossfield/REPORT.md#3-leads-examined-one-line-each), [audit 3 §5.4](../sources/lead/round3-AUDIT.md#54-dead-measured-and-reproduced-here-unless-marked)

### lin-cudss Vendor sparse solvers (cuDSS, cuSolverRF): OPEN (a yardstick, not timed)

**2026-12-22, campaign, both paths.** One idea with R4-CUDSS, a yardstick: run D.

- **What it is.** Call NVIDIA's direct solver, with its nested dissection and uniform batches.
- **Reasoning.** ESpice refused it because its bits can never equal the host loop and its deterministic mode is slower and excludes batching across modes. Neither is a rule of our rounding class. It has never been timed on one of our patterns, and it is the natural yardstick for a card kernel.
- **What it assumed.** Bitwise with the host.
- **Lesson.** A yardstick was refused because it could not be a product.
- **What would improve or reopen it.** Next: an extracted pattern, uniform batch of 16 and 64, one hour of one card. It prices ES-M4 before we write it.
- **Evidence.** [ESpice 10 §3.2](../sources/espice/10-device-lu-chain.md#32-supernodal-and-multifrontal-on-gpus), [ESpice 10](../sources/espice/10-device-lu-chain.md#not-worth-taking)

### lin-strumpack Batched fronts by size class (STRUMPACK, Rennich): DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, priced: one launch a level of the tree and class of fronts; at the 31 levels of the best form counted, exact solves through a window's steps cost 5.8 ms a round on an H100, 2.8 times what a layout of 4,000 unknowns may spend. For large layouts, as ES-N1. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Walk the tree level by level; all small fronts of one size in one launch; big fronts to vendor BLAS.
- **Reasoning.** Extend-add changes the order of sums and every level is a launch; ESpice's kernel does the whole refactor in one. For extracted designs, whose fronts reach 3,521, the balance is different and nobody looked.
- **What it assumed.** Fronts of 16 to 60 columns.
- **What would improve or reopen it.** If ES-N1 shows wide fronts binding on 16 cores, price the top of the tree on a card this way.
- **Evidence.** [ESpice 10 §3.2](../sources/espice/10-device-lu-chain.md#32-supernodal-and-multifrontal-on-gpus)

### lin-glu3 Level modes, stream modes, task counters (GLU3.0, SFLU, SSIDS, PanguLU, CKTSO-GPU): DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, measured: ESpice's kernel, a better schedule than these (0.85 us a step modelled against 132 us a level), takes 7.2 to 7.4 ms a factor of a 10,000-transistor SRAM on an A100, ten times a round's whole solve in the card's loop (0.71 ms, priced). Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Ways to schedule columns or blocks of a sparse factor on a card.
- **Reasoning.** They remove launches and barriers; ESpice's one-launch kernel with done stamps already pays 0.85 us a step against GLU3.0's 132 us a level. PanguLU's sparse 2D blocks and kernel choice were never tried on circuits by us.
- **What would improve or reopen it.** None for scheduling.
- **Evidence.** [ESpice 10 §3.1](../sources/espice/10-device-lu-chain.md#31-circuit-matrix-lu-column-level), [ESpice 10 §3.2](../sources/espice/10-device-lu-chain.md#32-supernodal-and-multifrontal-on-gpus), [ESpice 07](../sources/espice/07-prior-work.md#published-numbers)

### lin-two-gpus One factor over two cards, graph capture, persistent kernels: DISCARDED

**2026-12-22, campaign, both paths.** On a card: one factor over two cards: closed with ES-2C. Its other two parts, a recorded chain of launches and one kernel kept alive, are open again under ES-GR: launches are 29% of the loop's price on an H100, not 0.5%.

- **What it is.** Split the factor across cards; record launches once; keep one kernel alive.
- **Reasoning.** The chain would cross a bus; launches are not the cost; persistence is already the design.
- **What would improve or reopen it.** Batches over two cards are independent and need none of it.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase), [round 1 D](../sources/lead/RESEARCH-challengers.md#d-considered-and-rejected), [ESpice 10 §3.4](../sources/espice/10-device-lu-chain.md#34-shortening-the-chain-and-keeping-the-loop-on-the-device)

### ES-M5 Newton loop resident on the card (ESpice G5): TAKEN (as the window's loop, cg-couple)

**2026-12-22, campaign, both paths.** Taken in another shape. Evaluation, sums, solve and tests run on the card and the host reads one number a round; the factor that this idea waited for is gone from the loop. Run 1 of PRIORITY.md times it.

- **What it is.** Evaluation, assembly, factor, solve and tests without returning to the host.
- **Reasoning.** Pays only after the factor is short; no publication does a whole circuit iteration that way. With a batch, the test per lane becomes a mask and the host only refills lanes.
- **What it assumed.** One circuit whose LU takes 6 to 15 ms.
- **What would improve or reopen it.** Belongs to the GPU path of the plan: a batch end to end.
- **Evidence.** [ESpice 10 M5](../sources/espice/10-device-lu-chain.md#m5-resident-newton-loop), [ESpice 09](../sources/espice/09-after-the-levers.md#class-6-an-fp64-class-card), [PLAN](../sources/lead/PLAN.md#step-5-close-the-gaps-to-the-original-architecture-plan). Code: PLAN step 5.

**2026-12-22, campaign (machine).** Not now. Belongs to the card batch: its `block` idea is this loop, for blocks instead of one factor. [report](../../../research/campaign/machine/REPORT.md)

### ES-warps Full FP64 warps on a consumer card: DISCARDED

**2026-12-22, campaign, both paths.** On the CPU: cannot exist: a processor has no warps to fill. On a card: closed, modelled on a 4060 at 2.9 of 10.3 ms at most; on a full-rate card the arithmetic of a transistor fills under half of the pipe's time (0.16 of 0.44 ns on an H100), so half-empty warps are not what binds.

- **What it is.** Pad each lane's trip count so no FP64 warp runs half empty.
- **Reasoning.** Irrelevant on a full-rate card and the host still wins on the consumer one.
- **What would improve or reopen it.** None.
- **Evidence.** [ESpice 10 M6](../sources/espice/10-device-lu-chain.md#m6-4060-only-full-fp64-warps)
