# Verdicts: the linear solver, ordering and factor

Reasoning behind [the topic file](../06-linear-solver.md) . Ids are the sources' own; `core-` marks a decision taken in our code, `ES-` a lever of ESpice, `r5-` a round 5 candidate, `lin-` an idea a source names without an id. "Today's costs" means: 76 ns a BSIM4 evaluation ([prototype](../sources/lead/PLAN.md#step-1-the-three-that-move-everything)), 0.90 us a 16-worker barrier ([measured on real cores](../sources/r5/modal-batch/REPORT.md#kill-lines)), about 9.6 us a thin factor plus solve of 1,094 unknowns, 1.3 to 1.4 ms a mesh replay ([r5 audit-linear §3](../sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost)). "Batch" means many matrices of one pattern at once (sweep points, frequencies, samples, or the time steps of a window), which may become the normal case.

### core-SO1 Shortest-path matching, diagonal first: TAKEN

- **What it is.** Find the zero-free diagonal by taking every diagonal entry the pattern has, then one breadth-first augmenting path for each column left (a source's branch). A grounded source then moves two columns and nothing else.
- **Reasoning.** The first version (K1) used MC21's depth-first path. It is correct, and it wandered: 68 columns left the diagonal where 6 suffice on a 12 by 12 grid with three sources, and A + A^T of that matching fills. The independent check found it by renumbering nodes at random: KLU's factor plus solve went from 4.9 to 94-280 ms and our run from 0.7 to 32-39 s, on the same circuit. Matching on the diagonal first gives 6.8 to 8.7 M pairs for every numbering, against 124 to 392 M.
- **What it assumed.** That a deck declares nodes in a helpful order. Real extractors do not promise that. ngspice with KLU has the same fault, so part of any speed-up on shuffled decks is this and not our kernels.
- **Lesson.** Four rounds measured orderings on natural node order only. Shuffle the numbering of every case before believing a solver number.
- **What would improve or reopen it.** Eliminating ideal sources from the unknowns removes the need to match at all ([PLAN](../sources/lead/PLAN.md#step-2-what-is-left-around-the-model)); then this is cover for floating sources and inductors.
- **Evidence.** [r5 check §1](../sources/r5/check/REPORT.md#1-corrections-by-what-they-cost-the-plan), [r5 check §2](../sources/r5/check/REPORT.md#2-solver-s1-and-s6), [DECISIONS SO1](../../DECISIONS.md#the-linear-solver-plan-step-4). Code: `sparse_lu/transversal.zig`, `tests/numberings.zig`, `examples/diagonal_first_matching.py`.

### core-K5 Leading triangular block taken first: TAKEN

- **What it is.** Columns whose only remaining row is their own pivot row are eliminated before minimum degree starts.
- **Reasoning.** Minimum degree defers a supply's dense row to the end. On a chain of gain-2 stages that row gathers the chain's gain as fill (2^k at stage k) and takes over the pivots, so the matrix is called singular (last pivot 2.4e-235). Taking the grounded branch first uses the row up without fill.
- **What it assumed.** Chains with gain and one supply node.
- **Lesson.** A structural choice can fail numerically: test orderings with real gains, not random diagonally dominant values.
- **What would improve or reopen it.** Source elimination makes the block mostly empty.
- **Evidence.** [DECISIONS K5](../../DECISIONS.md#the-sparse-lu). Code: `sparse_lu/symbolic.zig`.

### core-SO2 Minimum degree on two numberings, cheaper kept: TAKEN

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). The same algorithm, ported from there; what differs is ours: the matching before it and a second numbering where the factor is thick, and theirs: the blocks. Neither order is the better one: 5.55 against 6.11 M pairs on `digital_pll`, 33.4 against 28.8 on `logic_10k`, equal on seven of twelve decks. *Why:* ties of equal degree, which the numbering breaks. In time ours takes 0.65 to 0.86 up to `sram_10k` (no search for blocks) and 1.09 to 1.13 on the three thick ones (the second numbering). KLU's whole analysis is faster than either, 2.1 ms on `logic_10k` against 4.2 and 3.8, and keeps no structure for its replay.

- **What it is.** Run minimum degree on the given numbering and on the reversed breadth-first one, and keep the order with fewer pairs. Only where the factor has 64 pairs an entry or more.
- **Reasoning.** After SO1 the mesh still cost 1.40x between its best and worst numbering because minimum degree breaks ties by number. The second run costs 1.8 ms on the mesh and is repaid by a few 1.4 ms refactors; chains never pay it.
- **What it assumed.** One circuit that refactors tens of times. With a batch or a long transient the budget for ordering grows in proportion to the refactors, so more tries pay.
- **What would improve or reopen it.** See `lin-many-orderings`: the published form tries ten. Where one factor is made it is left out: [lin-order-once](#lin-order-once-one-order-for-a-factor-made-once-taken).
- **Evidence.** [DECISIONS SO2](../../DECISIONS.md#the-linear-solver-plan-step-4). Code: `sparse_lu/numbering.zig`.

### lin-many-orderings Try many orderings, keep the least fill (CKTSO): DISCARDED

- **What it is.** CKTSO runs ten orderings of the same matrix and keeps the one with the least fill, since circuit simulation factors one pattern thousands of times.
- **Reasoning.** Named in round 5's survey of published solvers and never judged. Our spread between numberings is still 1.29x on the mesh, so the best of ten should sit below the best of two. The cost is ten orderings (about 1 ms each on the mesh) once per topology, and they are independent, so they can run on idle cores. It pays when refactors times pairs saved exceeds that: on the mesh, 10% of 1.4 ms repays 10 ms in about 70 refactors.
- **What it assumed.** Nobody tried; the solver report lists it as a difference and draws no conclusion.
- **Lesson.** A survey row without a verdict is how an idea gets lost.
- **What would improve or reopen it.** Next: count pairs over 10 seeds on the bench mesh, `gpio_control_block` and the round 4 patterns with `research/ordering/driver.zig`. Kill if the best of ten is under 5% better than the best of two. Weigh depth as well as pairs where a card or many cores factor.
- **Evidence.** [r5 solver §2](../sources/r5/solver/REPORT.md#2-what-the-published-solvers-do-that-the-plan-does-not)

**2026-12-22, campaign.** Ten numberings given to AMD save 0 to 17% of the products over two, so its line (5%) is not met on three of six. But nested dissection, which is counted anyway, beats the best of ten 1.8 times on `mgmt_protect` and 1.6 times on `RAM128`; against the better of it and two AMD runs, ten save 12% on `caravel_clocking`, 4% on `digital_pll`, 3% on `logic_10k`, nothing elsewhere. With a held factor all factors are 6 to 9% of the linear part, so at most 1% of it. [report](../../../research/campaign/matrix/REPORT.md).

### core-K2 Each lane owns its pivot sequence: TAKEN

- **What it is.** Every lane of a batch chooses pivots on its own first factor. Lanes that agree share the planes and replay in SIMD; a lane that disagrees keeps its own factor.
- **Reasoning.** A sequence taken from lane 0 makes every lane depend on lane 0: a NaN there poisons all, and a lane alone would pivot otherwise. ESpice has seven places where a card lane's bytes depend on its batch-mates. A sequence fixed from the pattern alone fails `pivrel` on 1 S next to a source's unit incidence.
- **What it assumed.** Bytes must equal the lone run. If a batch becomes the normal case, the price is every fallback leaving SIMD; K22 and K23 removed most of it.
- **What would improve or reopen it.** For a window of time steps of one circuit the lanes are neighbours in time and nearly always share a sequence: count fallbacks there.
- **Evidence.** [DECISIONS K2](../../DECISIONS.md#the-sparse-lu), [r3 sources §2.4](../sources/r3/sources/REPORT.md#24-15-design-sweeps). Code: `sparse_lu/root.zig`.

### core-K22 Re-key the planes and replay on trial after a re-pivot: TAKEN

- **What it is.** When every lane falls back, seat the first lane's new pivot sequence in the shared planes; the other lanes replay on it on trial, and a lane passes only if its own fresh factor would have made the same choices (K23).
- **Reasoning.** On operating-point sweeps every lane left its first sequence at Newton's second iterate and then ran alone at width 1, while the planes still replayed 64 dead lanes. The cause was found by tracing lane factors, not by timing. The trial proves equality with a fresh factor, so the class stays exact.
- **What it assumed.** Lanes of one sweep re-pivot together. A complex lane cannot use the proof (the magnitude used is not multiplicative), so AC replays on trial only where no pivot deviates.
- **Lesson.** The bench named `factor` as the binding region where research said evaluation: the lane axis had silently been lost.
- **What would improve or reopen it.** Complex lanes: the deviation test inside the replay kernel on the work values. Kill if AC shows no fallbacks, which is the case on the bench.
- **Evidence.** [bottlenecks §2](../../../research/bottlenecks/REPORT.md#2-ranked-fixes), [BENCH §18.1](../../BENCH.md#181-item-3-lane-batches-keep-simd-after-a-re-pivot-decisions-k22-k23), [DECISIONS K22 and K23](../../DECISIONS.md#the-bottleneck-researchs-remaining-fixes-items-3-4-5-and-11). Code: `sparse_lu/root.zig`, `pivot.zig`.

### core-SO4 No threshold test on a reused pivot (ngspice's rule): OPEN

**2026-12-22, campaign, both paths.** On a card: taken there by its form: a block of at most two unknowns is inverted without any threshold test, and the added error stays at most 0.07 of the limit on all nine groups (counted).

- **What it is.** ngspice calls `klu_refactor`, which reuses pivots without a test, and pivots afresh only when a factor is singular. The core tests every reused pivot against `pivrel`.
- **Reasoning.** The core keeps the test because the backward-error bound of its oracles uses it. The measured price is real only on a mesh that starts cold: 16 fallbacks at 24 ms each. On twelve of thirteen cases there were none. The torn-rail start now gives that mesh 2 iterations, so the plan rests nothing on it. The answers were the same at every setting tried.
- **What it assumed.** One circuit, cold start. In a batch each fallback also takes a lane out of SIMD, which raises the price of a refused pivot.
- **Lesson.** The owner was offered this as an open alternative; no decision is recorded.
- **What would improve or reopen it.** Owner's decision. Cheapest evidence: count fallbacks on the busy set and on a window of 16 steps; if they are near zero, keep the test.
- **Evidence.** [DECISIONS SO4](../../DECISIONS.md#the-linear-solver-plan-step-4), [r5 audit-linear §3](../sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost). Code: `sparse_lu/replay.zig`.

### ES-C1a Supernode runs in the replay (C1 stage 1): TAKEN

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). ESpice's own runs (`development`) against its columns: 1.86 to 2.45x on three thick factors, nothing under some 100 pairs a row. Our tiles are 1.10 to 1.25x ahead of them on the same matrices: a run reads L once for one target column, a tile once for four.

- **What it is.** Apply a run of consecutive source columns of one supernode to one target column as a dense triangle and a dense rectangle, gathering the target once a run instead of once a pair.
- **Reasoning.** ESpice measured its replay at 5% of a core's peak because each pair streams 12 bytes, of which 4 are an index. Runs remove the index stream. It is bitwise the column walk, because each row's subtractions keep step order. It pays only where a supernode is at least 16 steps wide: 0.86 to 0.91x on thin rings, where the staging costs more than it saves.
- **What it assumed.** A 1.9 pairs a nanosecond baseline on an AVX2 laptop.
- **Lesson.** This was half of the method. ESpice's C1 named stage 2 as the real gain; the build stopped at stage 1 and the mesh ran 2.7x slower than KLU for two phases before the fidelity audit found it.
- **What would improve or reopen it.** Superseded by the tiles on thick factors; still used outside tiles.
- **Evidence.** [ESpice 04 C1](../sources/espice/04-levers-cpu.md#c1-supernode-panels-in-the-refactor-replay), [BENCH §15.3](../../BENCH.md#153-the-column-walk-the-runs-and-the-order-of-the-walk), [FIDELITY §1](../sources/lead/FIDELITY.md#1-the-fidelity-table). Code: `sparse_lu/front.zig`.

### ES-C1b Register-blocked tiles (C1 stage 2): TAKEN

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). *A fault AVX-512 hid.* Where only some of a tile's columns name a step, the difference was selected and stored; LLVM makes that a masked store, which a Zen 2 runs in microcode. Now the product is masked, a zero is taken away, and the store is plain: 0.53 of the time on `logic_10k`, 0.75 on `digital_pll`, the same bits. The 16 registers of AVX2 hold the block of 8 rows by 4 columns.

- **What it is.** Factor up to eight consecutive target columns together: each source value is read once for all of them, and a 16-row by 8-column block of the target stays in registers while the whole source run passes over it. A column that does not name a source is masked, never given a subtraction of zero, so the result is bitwise the column walk.
- **Reasoning.** A pair costs 12 bytes in the column walk and about 1 byte in the tile, so the loop stops being memory bound. The audit counted 128 flops in 8.1 cycles for the kernel, 99% of the no-FMA peak. The whole factor reaches only 15 to 21% of it: a quarter of the mesh's pairs lie outside the rectangle (triangle 13%, tail rows 6%, the tile's own steps 6%) and L is divided one entry at a time.
- **What it assumed.** AVX-512 with 32 registers. The example shows the same block losing to the plain walk when compiled for AVX2, so the block must come from the machine file.
- **Lesson.** Rounds 3 and 4 went looking for exotic solvers while the known 4x kernel sat half built.
- **What would improve or reopen it.** Packed divide 1.07x, 64-byte alignment 1.06 to 1.08x, packed triangle; then relaxed supernodes. In a batch, compare the tile (one matrix, dense vectors) with the lane replay (many matrices, one entry a vector) at equal pairs: nobody has.
- **Evidence.** [ESpice 04 C1](../sources/espice/04-levers-cpu.md#c1-supernode-panels-in-the-refactor-replay), [r5 audit-linear §2](../sources/r5/audit-linear/REPORT.md#2-verdicts), [r5 audit-linear §3](../sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost), BENCH 25.1 on branch `factor`. Code: `sparse_lu/tile.zig`, `examples/supernode_tile.c`.

### ES-N1 Dense tail factored right-looking on every core: OPEN: re-judge

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). ESpice's own version (lever `n1`) was at last timed: 14.4, 8.8, 6.8 and 6.3 ms on `logic_10k` at 2, 4, 8 and 16 cores, where its runs without it take 9.4, 7.6, 11.2 and 12.0. It is the one form there that gains from a second L3, and its subtrees (2.3 ms on four cores) and our chunks (1.9) are still far ahead. *Why:* right-looking tiles rewrite the whole tail for every panel, so each line of it crosses between cores once a panel; left-looking columns are written once. The open question, fronts of thousands on 16 cores, stands.

**2026-12-22, campaign, both paths.** On a card: closed, priced: a layout's matrix is held, so a run factors it 3 to 13 times (with R1-Drung and without) at 0.17 s on one core for mgmt_protect (measured): 1 to 4% of the 55 s allowed is all that a factor on a card could save. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** The last supernodes of a thick factor equal a dense LU of order 490 to 780. Factor that tail in tiles, a panel then a trailing update shared by all cores, each entry still taking its subtractions in step order, so it stays bitwise.
- **Reasoning.** ESpice built it, saw 12% on one deck and never ran the deciding timing (its CPU-5). In our core the parallel factor was dropped with r5-S5 because our mesh has fronts of 125 at most and gained 2.5 to 4.1x where the line was 5x.
- **What it assumed.** Meshes of 4,000 unknowns. Real extracted designs have fronts of 615 to 3,521 and need 0.9 to 61 billion pairs a refactor, 0.1 to 10 s at our rates, against about 12 ms of evaluation for 163k transistors at 76 ns. There the factor is nearly all the time.
- **Lesson.** Closed on a small front, though a 1500/500 front in the same batch reached 14.0x (Intel) and 8.5x (EPYC) at 16 cores.
- **What would improve or reopen it.** Next: tree-parallel plus tiled trunk on `housekeeping`'s pattern, 16 cores. Kill under 8x. This is the largest untaken gain for one thick circuit.
- **Evidence.** [ESpice 09 N1](../sources/espice/09-after-the-levers.md#n1-the-dense-tail-as-a-tiled-factorization-on-every-lane), [ESpice 18](../sources/espice/18-lever-verdicts.md#verdicts), [r5 modal-batch](../sources/r5/modal-batch/REPORT.md#what-it-means-for-the-plan)

### ES-N2 Fused multiply-add in the LU kernels: DISCARDED

- **What it is.** Every `w -= l * u` becomes one fused operation, in every path at once, so all paths keep the same bits as each other and every result moves in its last bits once.
- **Reasoning.** ESpice deferred it until its kernel was compute bound, then deleted the switch because nothing used it. That condition is now met: our tile kernel runs at 99% of the no-FMA peak, so fusing would nearly halve its rectangle's time. The whole factor would gain less, since a fifth of peak is what it reaches. The width-1 oracle still works if it fuses too.
- **What it assumed.** A bound kernel, which ESpice never had and we do. The rule it breaks is only the one that ties today's bits to yesterday's.
- **Lesson.** Deleted in ESpice for having no reader, not for a measurement.
- **What would improve or reopen it.** Next: compile the tile with `@mulAdd` and time a mesh replay. Kill under 1.15x whole factor. Owner's decision afterwards: every stored fixture moves once.
- **Evidence.** [ESpice 09 N2](../sources/espice/09-after-the-levers.md#n2-fused-multiply-add-in-the-lu-kernels), [ESpice 18](../sources/espice/18-lever-verdicts.md#unbuilt-levers), [r5 audit-linear §2](../sources/r5/audit-linear/REPORT.md#2-verdicts)

**2026-12-22, campaign.** The same dense fronts built with fused products and without (527 against 9 fused instructions in the two programs; an earlier test had compared two fused ones). On `mgmt_protect`, 4.1e9 products: 482 against 532 ms, 563 against 625, 499 against 575 by how supernodes are merged, 1.10 to 1.15x in the median, against a line of 1.15. On the two smaller factors the repeats spread by 1.3 to 1.5x and the order of the two changed, so no number is quoted. The kernel is bound by loads and stores as much as by arithmetic. A held run makes 12 to 24 factors, thinned and without tiles, so the whole run would not see it. [report](../../../research/campaign/matrix/REPORT.md).

### r5-S4 Multifrontal factor with 8-column panels and FMA: DISCARDED

**2026-12-22, campaign, both paths.** On a card: cannot exist there: panels of 8 columns for a processor's registers. Wide fronts on a card: ES-N1.

- **What it is.** Fronts in column-major order, 8-column panels, a 16 by 8 update block in registers, children added into parents.
- **Reasoning.** It was proposed to replace an 11.5 ms factor. By the time it was checked, the `factor` branch's tiles did the same mesh in 1.3 to 1.4 ms, bitwise the column walk, which fronts are not. Its solve is also slower (0.27 against 0.23 ms), and factoring into a separate buffer costs 6 to 14%.
- **What it assumed.** The baseline was the stage-1 core, already superseded in a branch the author said they had not measured.
- **Lesson.** Compare with the newest branch, not with `main`.
- **What would improve or reopen it.** Very wide fronts: 0.065 ns a pair on a 320-wide front beats the tile's whole-factor rate. Worth a second look above 1,000-wide fronts, with ES-N1.
- **Evidence.** [r5 solver S4](../sources/r5/solver/REPORT.md#s4-and-s5-the-mesh-mfc-dagc-modalfront_parc), [r5 check §5](../sources/r5/check/REPORT.md#5-solver-s4-and-s5-on-the-mesh), [PLAN](../sources/lead/PLAN.md#not-built-and-why)

### r5-S5 Fronts pipelined over cores by point-to-point flags: OPEN: re-judge

**2026-12-22, campaign, both paths.** On a card: cannot exist there: flags between a processor's cores. The card's relative, tickets and done stamps, takes 7.2 ms a factor (lin-glu3, measured).

- **What it is.** Small subtrees are one task each; above them columns are dealt to workers, each panel publishes a flag, and its owner works one panel ahead. No barriers.
- **Reasoning.** Simulation promised 10.7x at 16 cores with 8-column panels; real cores gave 2.5 to 4.1x, under the 5x line. The simulation left out traffic between cores and said so.
- **What it assumed.** Fronts of 125 to 320. The simulation priced a hand-off at 100 to 200 ns; an EPYC guest crosses L3s at 170 to 255 ns, and pins do not hold.
- **Lesson.** A task-graph simulation without memory cost is an argument, not a measurement.
- **What would improve or reopen it.** Fronts above 1,000 (see ES-N1). For batches it is moot: matrices of one pattern spread over cores with no hand-off at all.
- **Evidence.** [r5 solver S4](../sources/r5/solver/REPORT.md#s4-and-s5-the-mesh-mfc-dagc-modalfront_parc), [r5 modal-batch](../sources/r5/modal-batch/REPORT.md#kill-lines)

### r5-S1 Thin factor in lanes on independent sets (core SO5, SO6): TAKEN

- **What it is.** Eliminate, round by round, an independent set of the nodes within one of the least degree. On a chain this is cyclic reduction: 1,089 dependent levels become 11 to 13 for four times the pairs, and 98% of the rows find seven others of the same level and shape to share a vector with. Rows are factored up-looking, so the forward sweep is finished in the same pass. Each group is gathered into a buffer of one row's entries, eliminated there, and stored finished.
- **Reasoning.** Minimum degree eliminates an RC chain end to end, one multiply-add a step, so the time is a dependence chain and neither lanes nor cores help. Trading four times the arithmetic for a hundredth of the depth wins 2.9 to 5.0x on one core against KLU. The first prototype took levels from U alone and gave finite, wrong voltages on 5 of 9 shuffled numberings; a row must stand above every row its L names and below every row its U names. Ties inside a round go along the wires, or the cost moves 2.0x with the numbering.
- **What it assumed.** One matrix at a time, vectors across rows. Admission in the core: 32 unknowns and more, at most 8 pairs a row, at least 300 refactors, one lane. It must refuse extracted logic, where only 46 to 54% of rows find a lane (0.18 to 1.4x KLU).
- **Lesson.** An oracle of one numbering would have shipped wrong voltages. The suite now runs 100.
- **2026-12-22, on `main`.** Built for a lone circuit and for every lane of a batch, on one order and one body, bitwise equal at every width (DECISIONS SO5 to SO7). 9.0 to 9.6 us against 26, and 0.81 to 0.90x of the old batch at 64 lanes. Whole runs showed no gain above noise yet: evaluation still covers it.
- **What would improve or reopen it.** Judge it against batches. With 64 matrices of one pattern the vector runs across matrices, no level trick is needed, and minimum degree's four times smaller factor wins back its place; 64-lane replay measured 79 + 34 us a lane at 10,994 unknowns against 88 us for S1, both limited by memory. Next: fuse the forward sweep into the wide replay and block it by steps for L2. Kill if S1 still wins per matrix at 16 lanes.
- **Evidence.** [r5 solver S1](../sources/r5/solver/REPORT.md#s1-thin-factor-by-isomorphic-lanes-lanesh-thinc), [r5 check §2](../sources/r5/check/REPORT.md#2-solver-s1-and-s6), [r5 audit-linear §3](../sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost), [PLAN](../sources/lead/PLAN.md#step-4-the-linear-solver). Code: branch `factor` (6195a26): `sparse_lu/lanes.zig`, `independent_sets.zig`, DECISIONS SO5 and SO6; `examples/thin_factor_lanes.py`.

### lin-thin-crew Thin factor shared by up to four workers (core SO9): TAKEN

- **What it is.** The rows of r5-S1's lane plan lie in sets: set `u` is a stretch of the matrix of even work, and a row belongs to the lowest set of a binary tree over all it reads and all that reads it, found in one pass over L and U. The held factor's crew walks the sets up and down.
- **Reasoning.** SO7 had shown that a row's bits depend on nothing but its own operations, so only the place of a row may follow the number of workers. The parts are stretches of the *matrix* because a worker assembled that stretch: with the elimination tree's own parts 1,986 rows of a chain changed hands, with stretches two.
- **What it assumed.** That more workers help. They do not past one L3: with the first version one worker over two, four, eight and sixteen was 1.8, 2.7, 1.2 and 0.76 on `tran_chain_10k`.
- **Lesson.** The first version kept a plan for every number of workers and chose by operations, which would have picked sixteen. One plan walked by any number needed half the code. And a reading is of its cores and its moment: `tran_chain_10k` over two workers read 1.74, 1.52 and 1.68 in three valid runs, its line being 1.6; the version beside it moved alike.
- **Dead end on the way.** One worker of several reads the residual more slowly in the order of elimination, straight from the cores that wrote it, than it copies it in a row first; so only workers who share the rows read it in place.
- **What would improve or reopen it.** The cap of four is one number, for hosts with a larger L3.
- **Evidence.** [DECISIONS SO9](../../DECISIONS.md#the-linear-solver-plan-step-4), [log](../../../research/thin-crew/logs/zen2.txt). Code: `sparse_lu/lane_order.zig` (`setsOf`), `lane_crew.zig`; `tests/thin_crew.zig`.

### lin-constant-models Models of constant partials stamp once a step size: TAKEN

- **What it is.** VerA declares of each model whether its partials depend on the unknowns. Where they do not, and the model remembers nothing, its batch joins the resistors in the plane stamped once a step size; a circuit of such batches and passive elements is linear, and its factor stands while the step's length does.
- **Reasoning.** The plane was there for hand-written models, and the transient already took one solve a step where a circuit had no batch at all. Found on a supply grid of 164,000 unknowns, whose 330 coils cost it a solve that iterates, twice a step.
- **What went wrong on the way.** With the exact factor alone that grid became slower, 100 s for 56 on a busy machine: its loads' corners change the step's length 290 times, and each change is a factor of 0.8 billion pairs. It is held again, by a price that says what an exact solve costs a linear circuit.
- **What would improve or reopen it.** A length of step that lasts repays a factor of its own after some 25 solves; the shelf does not count that yet.
- **Evidence.** [DECISIONS SO12](../../DECISIONS.md), [log](../../../research/giants/logs/linear.txt). Code: `src/base/core/circuit.zig` (`isLinear`), `src/session/plan/holding.zig`; `tests/transient.zig`.

### lin-paired-sources The current of a source eliminated beside its node, planned beforehand: TAKEN

- **What it is.** The two pivots of a source between nodes, its node with its row and its current with the node's, stand behind each other in the planned order, and the order is made on the symmetric pattern.
- **Reasoning.** The matching has to give the current some row, and any it gives spoils the symmetry an ordering counts on. Bunch and Kaufman find such pairs while they factor; here the pattern says where they are.
- **What it gave.** Beside a controlled source, where neither the held factor nor AS2 can act, 2.27 to 1.14 of the time without ammeters; with the exact factor pinned 2.27, 1.76 and 2.26 to 1.15, 1.21 and 1.15.
- **The line, missed.** 1.05 on three decks. What is left is 5.7% more iterations, which ngspice takes too, and an assembly of three unknowns a drain for one.
- **What would improve or reopen it.** The two nodes one from the assembly on, the current read from the residual of the one that is gone. It would no longer be tested, which is a care ngspice takes.
- **Evidence.** [DECISIONS SO13](../../DECISIONS.md), [log](../../../research/kernels/logs/ammeters.txt). Code: `sparse_lu/pairs.zig` and its test.

### lin-sources-out-of-transistors Sources between nodes out of the matrix beside transistors too: DISCARDED

- **What it is.** [lin-tied-sources](#lin-tied-sources-sources-between-two-nodes-out-of-a-linear-circuits-exact-factor-taken) without its condition that the circuit be linear; one condition less in `topology.zig`.
- **Reasoning.** It was the first thing to try, for it is already there. It acts only where every ideal source can leave the matrix, so one coil or controlled source switches it off, and 2.26 stays 2.26.
- **What it gave.** 1.162 on the plain deck, where pairing gives 1.167: no difference to pay a second way for.
- **Evidence.** [DECISIONS SO13](../../DECISIONS.md), [log](../../../research/kernels/logs/ammeters.txt); branch `taken-out`, 66835642.
### lin-order-once One order for a factor made once: TAKEN

- **What it is.** A linear circuit at rest is ordered on its own numbering alone, where [core-SO2](#core-so2-minimum-degree-on-two-numberings-cheaper-kept-taken) tries two.
- **Reasoning.** SO2's own arithmetic: the second order repays itself in 15 factors, and here there is one. On a supply grid at rest the order is most of the run, and it is serial.
- **What it gave.** One core, alone, three pairs: `ibmpg6` 0.833 of its run, a grid of a million nodes 0.940; the factor 1.025 and 1.002. Beside others' work the same pairs read 0.909 and 0.973 with single runs up to twice apart, so that reading decided nothing.
- **What it assumed.** That the circuit's own numbering is no worse than another. A netlist written by a layout tool numbers neighbours together; one with random names would lose up to a third of the factor and save the order's half.
- **What would improve or reopen it.** The order is still 2.8 of 4.6 s, on one core. Where a factor is made often, the two orders could run on two cores.
- **Evidence.** [DECISIONS SO2](../../DECISIONS.md#the-linear-solver-plan-step-4), [the line](../../../research/giants/logs/line.txt), written before the run. Code: `src/session/run/topology.zig`, `sparse_lu/symbolic.zig` and its test.

### dev-timer-state The timers of a source's waveform are no state: TAKEN

- **What it is.** A production model's committed state without the next firing, start and period of its timers.
- **Reasoning.** They answer one question of VerA's, when the next corner is, and the core has that answer from its own table. Nothing else reads them, so nothing can move.
- **Evidence.** [DECISIONS ML13](../../DECISIONS.md), [the line](../../../research/giants/logs/line.txt), written before the change: under 4 GB, the same bytes. Code: `src/device/vera/tables.zig`; `tests/models.zig`.

### lin-tied-sources Sources between two nodes out of a linear circuit's exact factor: TAKEN

- **What it is.** Nodes that ideal sources join become one before the factor, and each source's current is read back from its node's row. The code was there for the held factor; the exact one now uses it in linear circuits.
- **Reasoning.** AS1 took out the sources on ground because their rows are long. Those between nodes were left in as harmless. They are a pivot of zero each, the frozen order fails on the first, and the factor that chooses its pivots is made for a rare rescue, not for 2.5 million unknowns.
- **What it assumed.** That the grid's time was the symbolic step. By region a third was two pivoted factors nobody had asked for; the count of fallbacks said it at once.
- **What went wrong on the way.** The walk that finds which source hangs on which compared every pair: harmless at 13 sources, endless at 836,239.
- **What would improve or reopen it.** Coils at rest are the same row; a linear circuit with one still pivots.
- **Evidence.** [DECISIONS AS2](../../DECISIONS.md). Code: `src/session/run/topology.zig` (`tiedOf`); `tests/reduced.zig`.

### lin-held-sum A held node's current summed in blocks of eight lanes (core SO10): DISCARDED

- **What it is.** The current of an ideal source is its node's row times the step: 5,000 products on `tran_chain_10k`, each waiting for the subtraction before. Summed in eight lanes folded in one order, a lone circuit and a lane of a batch alike.
- **Reasoning.** On a Xeon it was 5.3 us of a round of 46, and serial behind lin-thin-crew.
- **What it assumed.** Under a third of the time. On a Ryzen 9 3950X it took 0.45 (1.7 us for 3.8): eight loads of the step are put together one by one, and that is most of what is left.
- **Lesson.** Its line was committed first, so the miss closed it. It would have saved some 1% of a chain's run on four cores (estimated) and cost the claim that every row has the same bits as before.
- **What would improve or reopen it.** A net that touches ten times the unknowns.
- **Evidence.** [DECISIONS SO10](../../DECISIONS.md#the-linear-solver-plan-step-4), [log](../../../research/thin-crew/logs/zen2.txt).
