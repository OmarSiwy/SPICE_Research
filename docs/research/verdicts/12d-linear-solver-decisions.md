# Verdicts: the builders' choices in the linear solver and assembly

### D-K1 Full block triangular form (Tarjan) with minimum degree per block: OPEN: re-judge

- **What it is.** Order each strongly connected block alone; natural order where it fills less (ESpice #46).
- **Reasoning.** KLU first splits the matrix into strongly connected blocks (Tarjan), orders each alone and factors only the diagonal blocks. The core took one piece of that: grounded branches and lone columns go first (K5, PA3). The rest was closed because extracted designs are one connected block (ESpice's census, and round 3 repeated it).
- **What it assumed.** Post-layout circuits, where coupling capacitors join everything. At an operating point without capacitors a MOS gate draws no current, so logic is one-way and falls into many small blocks; that is why the wave-order start works. The new pattern without capacitors (ST7) has exactly that structure, and nobody has counted its factor by blocks.
- **Lesson.** A verdict reached on one class of circuit (extracted) was applied to all.
- **What would improve or reopen it.** Count pairs with full blocks on the static patterns of `logic_1k`, `sram_1k` and `op_chain_10k`. Independent blocks also factor in parallel, which the general factor cannot. Kill under 1.5x fewer pairs on all three.
- **Evidence.** Only the leading singleton block was taken; the rest "until a fill count shows it". Best number: no number in core. [DECISIONS K1](../../DECISIONS.md#the-sparse-lu), [DECISIONS K5](../../DECISIONS.md#the-sparse-lu). Code: `src/solver/linear/sparse_lu/symbolic.zig`.

### D-K2 Each lane picks its own pivot sequence: TAKEN

- **What it is.** Lanes that agree share planes, so a lane equals its run alone.
- **Reasoning.** If one lane's values chose the pivots for all, a NaN there would steer the others and a lane alone would give other bytes than the same lane in a batch. So each lane owns its choice; lanes that agree share storage and run in vectors. The cost was one slow pivoted factor per lane, 74% of the factor region's instructions on the operating-point sweeps. Four steps removed it: replay on trial on the order's own structure (K10, K13), re-seat the planes when nobody holds them (K22), and accept a trial on another lane's sequence when the lane would provably have chosen it (K23).
- **What it assumed.** Batches of 25 to 1,024 lanes on two cores.
- **Lesson.** K23's proof is by margins (every multiplier under 1, the wanted row under half the threshold), so a near miss costs a fresh factor and never a wrong byte. That is the pattern to copy: test for "surely the same", fall back otherwise.
- **What would improve or reopen it.** Complex lanes are not covered (D-K23c).
- **Evidence.** Bitwise suites at every width and worker count. Best number: trials (K10, K13, K22, K23): factor 3.7 to 3.9x, wall 1.8 to 2.1x on three sweep cases (core). [DECISIONS K2](../../DECISIONS.md#the-sparse-lu), [DECISIONS K23](../../DECISIONS.md#the-bottleneck-researchs-remaining-fixes-items-3-4-5-and-11). Code: `src/solver/linear/sparse_lu/root.zig`.

### D-K2t One template factor for a whole sweep: DISCARDED

- **What it is.** Every lane replays the pivots of one template value set (ESpice).
- **Reasoning.** ESpice factors one template value set and every sweep lane replays its pivots. Rejected because a lane's result would depend on another lane's values. K22 and K23 later gave the speed without the dependence: factor 3.7 to 3.9x, wall 1.8 to 2.1x.
- **What would improve or reopen it.** None; superseded.
- **Evidence.** Makes a lane's bits depend on another lane. Best number: no number. [DECISIONS K2](../../DECISIONS.md#the-sparse-lu). Code: none.

### D-K6a Flat slot tape for small factors: OPEN: re-judge

- **What it is.** For a small factor, unroll the elimination once into a flat list of (target, left, right) slot triples and run it as one loop, with no column bookkeeping.
- **Reasoning.** ESpice uses it under about 2,048 pairs. The port left it out as "not needed for a correct factor". Thin factors then cost 8 to 20 ns a pair against 0.5 ns on thick ones: all overhead. The lane factor (SO5) attacks the same cost by running eight like-shaped rows at once, and is admitted from 32 unknowns and 300 refactors.
- **What it assumed.** That small circuits are dominated by 1 us evaluations. With 76 ns kernels a 100-transistor circuit's factor and solve become a large share.
- **Lesson.** "Left out, can come back when the bench shows it" was written for seven levers at once. Two came back after an audit went through the list by hand; nobody watched the list.
- **What would improve or reopen it.** Circuits under 32 unknowns, operating points and short sweeps (under 300 refactors) get neither. Time a flat list on 54 unknowns against the column walk and the lane factor. Kill if the lane factor extended down to 16 unknowns does as well.
- **Evidence.** An ESpice lever left out at the port; FIDELITY W5 argued x0.5 on thin factors; the lane factor (SO5) took its place. Best number: 8 to 20 ns a pair on thin factors without it (core). [DECISIONS K6](../../DECISIONS.md#the-sparse-lu). Code: missing.

### D-K6b Subtree and multicore refactor: DISCARDED

- **What it is.** Spread one circuit's factor over threads.
- **Reasoning.** ESpice spreads one factor over threads by subtrees, and found it pays from about 445 pairs an unknown. On 16 real cores round 5 measured 4.6 to 4.9x on thin factors and 2.5x on the mesh, below the lines set for them. Under minimum degree a chain's elimination tree is a path, so there is little to run at once (2x at most).
- **What it assumed.** A mesh factor of 1.4 ms and a barrier of 0.9 us. Both figures are current.
- **Lesson.** The first verdict ("serial, on two cores") said nothing about 16; it was right to measure again.
- **What would improve or reopen it.** Factors over about 10 ms: none on the thirteen cases. Reopen on extracted designs above 70k unknowns, where one factor is 1e8 pairs and more and nested dissection gives independent halves. That experiment was never run in our core.
- **Evidence.** PLAN: 4.6 to 4.9x thin and 2.5x mesh on 16 real cores, under their kill lines. Best number: 4.9x on 16 cores (prototype). [DECISIONS K6](../../DECISIONS.md#the-sparse-lu). Code: PLAN "Not built".

### D-K6c Row-scaled second-chance pivots, fabricated pivots, re-pivot fill cap: OPEN

- **What it is.** ESpice's rescue rules for bad or void pivots.
- **Reasoning.** ESpice scales rows for a second try when a pivot fails, and invents a pivot for an unknown nothing determines (a floating node). Both use numbers of its own, so they were left out. The core reports such a circuit as singular.
- **What it assumed.** That real netlists have no floating nodes. They do; ngspice adds `gmin` and warns.
- **What would improve or reopen it.** One test: a circuit with a floating gate and one with an unconnected node, against ngspice. If ngspice solves them, follow its rule, not ESpice's.
- **Evidence.** Each carries a number of ESpice's own. Best number: no number. [DECISIONS K6](../../DECISIONS.md#the-sparse-lu). Code: missing.

### D-K12 Host uses supernodes only where one is 16 steps wide: TAKEN

- **What it is.** Elsewhere the column walk in step order.
- **Reasoning.** Dense runs pay only when a supernode is at least 16 steps wide: 1.5x at 89 to 105, nothing at 27, a loss at 9 and on rings. Walking columns by step and not by level is 3.3x faster on a 73,000-unknown ring because levels scatter the memory.
- **Lesson.** The level order was built for parallelism nobody used, and it cost 3.3x in cache misses.
- **What would improve or reopen it.** Tiles (stage 2) moved the threshold for thick factors.
- **Evidence.** 1.5x at width 89 to 105, 0.86 to 0.91x on rings (core). Best number: step order instead of level order: 3.3x on a 73k-unknown ring (core). [DECISIONS K12](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a). Code: `src/solver/linear/sparse_lu/front.zig`.

### D-K12r Relaxed supernodes in the exact factor: OPEN

- **What it is.** Merge almost-equal columns and store computed zeros.
- **Reasoning.** Merging nearly equal supernodes and computing the padded zeros gives wider tiles. K12 refused it for exactness; the padded entries turn out to be exact zeros, so only the sign of a zero can differ, the class assembly already has (A1). It was built and measured ("not yet used"), and the result was to be decision K25 and a BENCH section. Neither was written, so the number is lost.
- **Lesson.** Measured and not written down is the same as not measured.
- **What would improve or reopen it.** Run `research/factor/driver.zig` on the mesh and the SRAM array with growth 0.25. Take it if a replay falls over 10%; otherwise delete `relax.zig` and record the number.
- **Evidence.** `relax.zig` built and measured, "not yet used" (commit a238dbf); its result was to be decision K25, which was never written. Best number: number lost with BENCH's ordering section. [DECISIONS K12](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a), [FIDELITY, 3. Ordered work list](../sources/lead/FIDELITY.md#3-ordered-work-list). Code: `src/solver/linear/sparse_lu/relax.zig`.

### D-K14 METIS itself as the partitioner: DISCARDED

- **What it is.** Link the C library.
- **Reasoning.** METIS needs a C dependency the brief does not admit. The first own version bisected edges and moved the cut afterwards, giving 1.03 to 1.40 of minimum degree's pairs on six real blocks where METIS gives 0.38 to 0.55. A rewrite follows METIS 5's steps (compression, several starts, node refinement at every level, small leaves by minimum degree). On our bench mesh even METIS is 1.27x worse than minimum degree (PLAN), because that mesh is small.
- **What it assumed.** Refactors of thousands per topology on designs above 70,000 unknowns. None of the thirteen cases is that size.
- **Lesson.** The rewrite's counts against METIS were to be in BENCH section 23; that section holds something else.
- **What would improve or reopen it.** Run `research/ordering/` on the six designs and record the ratio to METIS. If over 1.15, look at the refinement again.
- **Evidence.** A C dependency the brief does not admit; commit 8bf030e rewrote ours as METIS 5 orders (OR1, OR2, undocumented). Best number: METIS 0.38 to 0.55 of minimum degree's pairs on six sky130 blocks (r4); ours 1.03 to 1.40 before the rewrite (core). [DECISIONS K14](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a). Code: `src/solver/linear/sparse_lu/nested_dissection/`.

### D-K15 Exact factor cache: TAKEN

- **What it is.** A block with no device keeps its factor until its step weight moves.
- **Reasoning.** A block that depends only on the step weight keeps its factor until the weight changes, compared bit for bit. It serves circuits with no device and the torn mesh. A circuit with one device refactors everything every iteration.
- **What it assumed.** One block a session: the key's block and epoch are constant 0.
- **Lesson.** The cache was designed for blocks and wired for whole circuits.
- **What would improve or reopen it.** Post-layout: factor the pure wire part once a step size and only the device part each iteration (partial refactor). ESpice found the changed columns reach 99% of the work under a fill-reducing order; an order that puts wires first changes that count. Nobody has counted it with the wires forced first. Kill if the device part still holds over 60% of the pairs.
- **Evidence.** Compared bit for bit; epoch and block keys are 0 today. Best number: mesh factor refresh 0.15% of a full factor (round 4). [DECISIONS K15](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a), [DECISIONS TK3](../../DECISIONS.md#torn-circuit-classes-n2-the-solve-forms-in-the-spine-plan-phase-4b). Code: `src/solver/linear/cache.zig`.

### D-K16 Inverted blocks and partitioned inverse: DISCARDED

- **What it is.** Solve by dense block inverses, level by level.
- **Reasoning.** Inverting each pivot block turns a triangular solve into dense products with fewer dependent levels (1,691 to 301). On this CPU the inversion never paid back except 1.12x on a thin ring with 64 right-hand sides. A solve is a small share of a CPU iteration, and one core gains nothing from fewer levels.
- **What it assumed.** One right-hand side, one core.
- **What would improve or reopen it.** On a card (2.2 to 8.8x for one right-hand side on stand-ins) and for many right-hand sides. Reopen with the card path.
- **Evidence.** Never beats replay on this CPU except 1.12x on a thin ring at 64 shared right-hand sides. Best number: 1.12x (core); levels 1,691 to 301. [DECISIONS K16](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a). Code: `src/solver/linear/sparse_lu/solve_forms.zig`.

### D-K16s One shared factor for many right-hand sides: OPEN: re-judge

- **What it is.** 64 lanes read one factor instead of 64 copies.
- **Reasoning.** When 64 right-hand sides read one factor, each loaded value serves 64 lanes, and the solve ran 7 to 15x faster than 64 copies. The result was filed under solve forms and reaches a session only through B4's pin.
- **What it assumed.** That lanes rarely share a factor. Under first-order replay, sweeps near one another and small mismatch do share one, if the iteration tolerates a held factor.
- **Lesson.** The largest measured factor in the solve chapter is behind a pin, because it was a by-product of an experiment that lost.
- **What would improve or reopen it.** Sensitivity with many parameters and transposed solves with many outputs already share one factor: wire those first, they are exact. Then ensembles (D-RM8).
- **Evidence.** 7 to 15x faster than per-lane copies (core). Best number: 7 to 15x (core). [DECISIONS K16](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a), [DECISIONS RM8](../../DECISIONS.md#the-remaining-items-plan-phase-7). Code: `sparse_lu.solveShared`.

### D-K17 Reordered partitioned inverse: OPEN

- **What it is.** Reorder within the topological order so L splits into fewer inverse factors.
- **Reasoning.** L^-1 can be stored as a product of few sparse factors without fill if steps are first reordered inside the elimination order (Alvarado and Schreiber). Only the greedy version in the given order was built, and it needs 12,868 factors where the graph has 1,691 levels, so it was judged on half the method.
- **Lesson.** Half a method ported, then measured, then the method blamed.
- **What would improve or reopen it.** Only for solves on a card. Count factors after the reorder; kill if they exceed the 301 levels of inverted blocks.
- **Evidence.** Alvarado and Schreiber's reorder was not built, so the thick array takes 12,868 factors against 1,691 levels. Best number: 16x fewer steps (research, by counts). [DECISIONS K17](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a). Code: `src/solver/linear/sparse_lu/solve_forms.zig`.

### D-K18 f32 factor as preconditioner: TAKEN

- **What it is.** The replay bodies compile at f32; only a preconditioner may hold one.
- **Reasoning.** Single precision is allowed only where an outer f64 residual judges the answer. The guard is scaled condition times f32's epsilon under one.
- **What it assumed.** On sky130 meshes f32 cost no extra iteration; the gain is half the bytes, which matters past L2.
- **What would improve or reopen it.** Scaled condition below 1/eps(f32).
- **Evidence.** Used by the torn mesh factor when pinned. Best number: within 2^-12 of the double factor (core tests). [DECISIONS K18](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a), [DECISIONS P8](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: `src/solver/linear/torn_krylov/`.

### D-K19 Exact-product front kernel (B3): DISCARDED

- **What it is.** Split doubles into f32 pieces whose products are exact, summed in f64.
- **Reasoning.** Exact products exist to use a consumer card's fast integer units for f64 work. They lose on data-centre cards (0.04 to 0.39x native) and need large square products, while circuit fronts are tall and narrow. The stub stays as a known gap.
- **What would improve or reopen it.** An RTX-class card, with rank-k updates of k 24 to 741, which nobody has timed. Low priority.
- **Evidence.** A known gap with a check waiting. Best number: no number in core. [DECISIONS K19](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a). Code: `front.exactProduct` (`NotBuilt`).

### D-A1 Assembly by existence: TAKEN

- **What it is.** Pull only the slots a device touches; one slot pass and one row pass an iteration.
- **Reasoning.** Nine passes over matrix-sized arrays became two, because on extracted circuits 88% of the slots never see a device. Sums keep their order; adding `+ 0` preserves the sign of zero.
- **Lesson.** The test that proved it was a plain scalar loop over the whole map, compared by bits, with both zeros and a NaN planted.
- **What would improve or reopen it.** The kernels stage 24 outputs in place of 142, so the maps shrink again (PLAN step 2: 5.0 to 0.14 ms in a prototype).
- **Evidence.** Bit suite with signed zeros and NaN. Best number: assemble 2.08x, wall 1.25x on `tran_postlayout_thin` (core). [DECISIONS A1](../../DECISIONS.md#the-bottleneck-researchs-remaining-fixes-items-3-4-5-and-11). Code: `src/kernel/pull.zig`.

### D-A1p Fold the product `J x` into the slot pass: OPEN: re-judge

- **What it is.** One pass fewer over the matrix.
- **Reasoning.** The residual needs `J_step x`, a second walk over the matrix. Doing it inside the slot pass was refused because a column product writes to many rows, so at one lane the pass could not be cut into chunks for the pool.
- **What it assumed.** That assembly runs on several workers. Circuits under about 1,000 devices now run on one worker, where the objection is void.
- **What would improve or reopen it.** One loop for the one-worker path, writing both. Assembly is 3 to 6% after PLAN step 2, so kill under 0.5 us an iteration on `tran_chain_1k`.
- **Evidence.** A column product scatters into rows, so at one lane the slot pass loses its chunks across the pool. Best number: no number. [DECISIONS A1](../../DECISIONS.md#the-bottleneck-researchs-remaining-fixes-items-3-4-5-and-11). Code: missing.

### D-A3 One pattern build per topology: TAKEN

- **What it is.** `C`'s pattern is read off `G`'s.
- **Reasoning.** The pattern was sorted twice and counted by walking every instance. One build gives each contribution its slot and the capacitances' pattern is read off it. 1.15x of the symbolic step; the research had argued 1.25 to 1.4x.
- **What would improve or reopen it.** None.
- **Evidence.** Same tables. Best number: symbolic 1.15x (core); the research argued 1.25 to 1.4x. [DECISIONS A3](../../DECISIONS.md#the-bottleneck-researchs-remaining-fixes-items-3-4-5-and-11). Code: `src/core/pattern.zig`.

### D-A3s Sort each column's few contributions in place of the second counting pass: OPEN

- **What it is.** Insertion sort by row, with a fallback for a supply's column of 10,000 entries.
- **Reasoning.** Most columns hold a handful of contributions, so an insertion sort per column could replace a full counting pass; a supply column with 10,000 entries needs the old way. Noted as the alternative, never tried.
- **What it assumed.** Symbolic at 0.63 ms was a small part of a 2 ms run. After PLAN steps 1 to 3 it is the largest part of `op_chain_100`.
- **What would improve or reopen it.** Try it when the set-up item of PLAN step 2 is built. Kill under 10% of the symbolic region.
- **Evidence.** Named as the alternative, not done. Best number: no number. [DECISIONS A3](../../DECISIONS.md#the-bottleneck-researchs-remaining-fixes-items-3-4-5-and-11). Code: `core.pattern.build`; PLAN 2 set-up.

### D-TK1 Mesh block by supply component, taps included: TAKEN

- **What it is.** Tear the supply net with its device taps.
- **Reasoning.** A block to tear is the net joined by resistors and sources, device taps included, holding a supply and at least 64 unknowns. Read literally the brief excluded taps, which would cut the mesh at every cell and leave one slow Krylov mode a tap.
- **Lesson.** The brief's wording was tested against a pattern before it was built.
- **What would improve or reopen it.** None.
- **Evidence.** The brief's literal wording tears nothing useful (argued on the pattern). Best number: see D-TK8. [DECISIONS TK1](../../DECISIONS.md#torn-circuit-classes-n2-the-solve-forms-in-the-spine-plan-phase-4b). Code: `src/core/classes.zig`.

### D-TK8 Torn Krylov (N2) admitted by a trial solve: OPEN: re-judge

- **What it is.** One factor and one GMRES of the first cold Newton system measure g and the scaled condition before planning.
- **Reasoning.** Whether tearing pays depends on the number of Krylov iterations, which no count predicts. A trial solve of the first cold Newton system now measures it at the symbolic step. Before, N2 was "proven" and could never be chosen.
- **What it assumed.** The trial begins from zero volts. The operating point now begins from the torn rails, and a transient's matrices carry C/h, so the trial measures a system no run solves. The direct factor also became 8x faster with tiles since N2's 2.5 to 2.9x was measured.
- **Lesson.** An input measured at the wrong point is as misleading as none.
- **What would improve or reopen it.** Measure N2 against tiles on `op_mesh_1k` as a transient. Kill as an automatic choice under 1.5x wall; keep it for extracted designs above 70k unknowns, where it was never run.
- **Evidence.** In code since 5d61a87 (decision OR4, cited there but absent from DECISIONS); before it, N2 ran only when pinned. Best number: 2.5 to 2.9x wall over minimum degree on the bench mesh (core, pinned). [DECISIONS TK8](../../DECISIONS.md#torn-circuit-classes-n2-the-solve-forms-in-the-spine-plan-phase-4b), [DECISIONS TK6](../../DECISIONS.md#torn-circuit-classes-n2-the-solve-forms-in-the-spine-plan-phase-4b). Code: `src/run/admission.zig`, `src/solver/linear/torn_krylov/`.

### D-SO1 Zero-free diagonal by shortest augmenting paths: TAKEN

- **What it is.** A grounded source moves two columns and no more.
- **Reasoning.** Every pivot must be nonzero, so a voltage source's empty diagonal has to be swapped with a neighbour. The textbook depth-first search (MC21) wandered across the mesh and moved 68 columns where 6 suffice; each moved column breaks the symmetry the ordering relies on. Breadth-first search takes the shortest swap.
- **Lesson.** The defect was invisible because our own generator numbers nodes in a favourable order. A second numbering of the same circuit took the mesh from 0.6 s to 2.1 and 7.1 s, and to 32 to 39 s in round 5's check. Shuffle every test circuit.
- **What would improve or reopen it.** None.
- **Evidence.** Mesh run no longer goes from 0.6 to 7.1 s on a renumbering. Best number: 6 moved columns against 68 (core). [DECISIONS SO1](../../DECISIONS.md#the-linear-solver-plan-step-4). Code: `src/solver/linear/sparse_lu/transversal.zig`.

### D-SO2 Minimum degree on two numberings, cheaper kept: TAKEN

- **What it is.** Second run on the reversed breadth-first numbering.
- **Reasoning.** Minimum degree breaks ties by node number, which alone moved the cost 1.40x over 60 numberings. Running it on two numberings and keeping the cheaper gives 1.29x and a median 7% lower, for 1.8 ms.
- **What it assumed.** A mesh of about 1,000 cells, refactored often enough to repay 1.8 ms.
- **What would improve or reopen it.** Other cheap tries were not made: approximate minimum fill, or more starts where a long transient follows. The ordering could be tried on idle cores, one numbering each: independent work with no change to the method.
- **Evidence.** Spread over 60 numberings 1.40x to 1.29x, median 7% lower, for 1.8 ms. Best number: 1.29x spread (core). [DECISIONS SO2](../../DECISIONS.md#the-linear-solver-plan-step-4). Code: `src/solver/linear/sparse_lu/numbering.zig`.

### D-SO3 Symmetric pruning and resumed fallbacks: TAKEN

- **What it is.** Shorter searches; keep the steps a failed replay already proved.
- **Reasoning.** Pruning (Eisenstat and Liu, as KLU has it) shortens only the search for which rows fill. And a replay that failed at step k has already proved steps before k, so a fresh factor starts there. Same bits; 1.84 to 2.44x on the fresh factor.
- **What would improve or reopen it.** None.
- **Evidence.** Same bits as the plain path. Best number: 1.84 to 2.44x on the fresh factor (PLAN 4). [DECISIONS SO3](../../DECISIONS.md#the-linear-solver-plan-step-4). Code: `src/solver/linear/sparse_lu/resume.zig`.

### D-SO4 No pivot test on a reused factor: OPEN: re-judge

- **What it is.** ngspice calls `klu_refactor`, which does not test pivots, and picks new ones only when a factor is singular. The core tests every reused pivot against 1e-3 of its column and takes a slow fresh factor when it fails.
- **Reasoning.** On twelve of thirteen cases the test never fires. On `op_mesh_1k` from a cold start it fires 16 to 22 times; relaxing it to 1e-12 took the run from 366 to 143 ms with the same answers. It was left alone because the torn start now begins that case near the answer.
- **What it assumed.** That every mesh has an ideal supply source. ST4 shows the torn start does not help behind a regulator, an inductor or a current sink: those meshes start cold, and there the 2.5x is still on the table.
- **Lesson.** The reason for the refusal (another item removes the need) covers the bench case, not the class.
- **What would improve or reopen it.** Owner's choice. Middle way: keep the test, but re-pivot only when Newton's own next residual shows the solve was bad. Kill if any of the busy or shuffled cases changes an answer by over a tenth of the bound.
- **Evidence.** Measured to help the mesh from a cold start, left to the owner. Best number: 366 to 143 ms on `op_mesh_1k` as `pivrel` goes 1e-3 to 1e-12 (core). [DECISIONS SO4](../../DECISIONS.md#the-linear-solver-plan-step-4). Code: `src/solver/linear/sparse_lu/replay.zig`.

### D-SO5 Thin factor in lanes of like-shaped rows: TAKEN

- **What it is.** Independent-set rounds, eight rows at a time through a buffer.
- **Reasoning.** Under minimum degree an RC chain is one long chain of single multiply-adds. Eliminating independent sets gives 13 rounds for four times the arithmetic, and almost all rows of a round have the same shape, so eight run in one vector: 6.04 us against KLU's 30.1.
- **What it assumed.** At least 300 refactors, at most 8 pairs a row, one circuit at a time.
- **Lesson.** The prototype took levels from L alone and gave finite wrong voltages on 5 of 9 numberings. It had been tested on one numbering. A row must stand above all rows its L names and below all its U names.
- **What would improve or reopen it.** Being merged. Kill over 10 us on `tran_post_200` or any wrong answer on 100 numberings.
- **Evidence.** Prototype wrong on 5 of 9 numberings from L-only levels; now 100 numberings each suite. Best number: 6.04 us against KLU's 30.1 (prototype); 13 levels in place of 1,089 steps. [DECISIONS SO5](../../DECISIONS.md#the-linear-solver-plan-step-4). Code: branch `factor`; PLAN 4.

### D-SO6 Lanes for each lane of a batch in turn: OPEN: re-judge

- **What it is.** Run the thin lane factor inside multi-lane batches too.
- **Reasoning.** The lane factor is refused when a batch holds several circuits, because the ordinary replay already fills its vectors with lanes. That is true at 8 lanes and more. At 2 to 7 lanes the vectors are partly empty.
- **What would improve or reopen it.** Time 2, 4 and 6 lanes both ways on 54 and 1,094 unknowns. Taking lanes in turn would also restore "alone equals in a sweep" (D-SO6m).
- **Evidence.** Would keep "alone equals in a sweep" but give up the batch's replay. Best number: no number. [DECISIONS SO6](../../DECISIONS.md#the-linear-solver-plan-step-4). Code: branch `factor`.

### D-SO6m Lone transient equals the same transient in a sweep, bit for bit: OPEN

- **What it is.** A property given up by SO6.
- **Reasoning.** Two orders round differently, so a transient alone and the same transient inside a sweep now differ by up to 5.2e-9 of a tolerance. The strict equality is kept under a `reference` contract. Logged as a price, not asked of the owner.
- **What would improve or reopen it.** Ask the owner whether the lost equality matters; D-SO6 would restore it.
- **Evidence.** Agree to 5.2e-9 tolerances; `reference` contract keeps the old equality. Best number: 5.2e-9 of tolerance (core). [DECISIONS SO6](../../DECISIONS.md#the-linear-solver-plan-step-4). Code: branch `factor`.

### D-K3 Reused pivots tested at `pivrel`: TAKEN

- **What it is.** See D-SO4 for the alternative.
- **Reasoning.** A reused pivot must be at least `pivrel` (1e-3) of its column, above `pivtol`, and finite. That bounds each multiplier by 1,000 and gives the backward-error bound the tests use. ESpice's looser 1e-12 with a probe afterwards carries two numbers of its own.
- **What it assumed.** That re-pivoting is rare. Counted: none on twelve of thirteen cases, 22 on the mesh from a cold start.
- **What would improve or reopen it.** See D-SO4, which asks whether the test should exist at all.
- **Evidence.** Multipliers stay under 1/pivrel, which the error bound uses. Best number: 16 to 22 fresh factors on one of thirteen cases (core). [DECISIONS K3](../../DECISIONS.md#the-sparse-lu), [DECISIONS SO4](../../DECISIONS.md#the-linear-solver-plan-step-4). Code: `src/solver/linear/sparse_lu/replay.zig`.

### D-K5 Leading block of grounded branches first: TAKEN

- **What it is.** A source's branch and node are eliminated before everything.
- **Reasoning.** Minimum degree leaves the supply row, the densest, to the end. While it waits, elimination adds each stage's gain into it: 2^k after k stages with gain 2, 22.6^k on BSIM4 at zero bias. The pivots then come from that row and the last one cancels, so a sound matrix is called singular. A grounded source's branch pins its node exactly, so eliminating the pair first removes the row with no fill. PA3 later extended it to any column whose pivot row holds nothing else.
- **Lesson.** The failure appeared as "Newton does not converge" on the bench's deep chain. It was the ordering. When Newton fails, check the factor's growth before the ladder.
- **What would improve or reopen it.** None.
- **Evidence.** Without it a gain-2 chain grows 2^k in the supply row and is called singular. Best number: 300 stages failed, now pass (core). [DECISIONS K5](../../DECISIONS.md#the-sparse-lu). Code: `src/solver/linear/sparse_lu/symbolic.zig`.

### D-K11 Every factor column sorted by step: TAKEN

- **What it is.** All paths subtract in one order, so tiles, runs and columns give the same bits.
- **Reasoning.** Floating-point sums depend on order. Sorting every column by step makes the column walk, a supernode's run, a tile and a fresh factor subtract in one order, so each checks the others bit for bit. The alternative, panels in their own order, would put the reference factor under a tolerance. Cost: a sort a fresh factor (1.5 us at 27 unknowns; sweeps with many fallbacks lost 20 to 25% until K22).
- **What would improve or reopen it.** The lane factor (SO5) breaks this order on purpose and is marked rounding class.
- **Evidence.** Costs a sort a fresh factor. Best number: 1.5 us on 27 unknowns (core). [DECISIONS K11](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a), [DECISIONS K21](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a). Code: `src/solver/linear/sparse_lu/symbolic.zig`.

### D-K24 Tiles: several target columns at once (C1 stage 2): TAKEN

- **What it is.** One lane's thick factor goes tile by tile through a register-blocked kernel.
- **Reasoning.** ESpice's plan for thick factors had two stages; the port built the first (one target column a pass) and was 2.7x slower than KLU. The second, tiles, factors several neighbouring columns together: each source step is read once for all of them, and a register-blocked kernel updates the block. It keeps the column order of subtractions, so it is bitwise equal.
- **Lesson.** Half a method was ported, and the half that was missing held "4x or more" of the gain. Port tables should list stages, not names.
- **What would improve or reopen it.** 64-byte alignment and a packed divide (PLAN step 4).
- **Evidence.** Bitwise the column walk; commit a238dbf, its decision K24 was never written. Best number: 1.3 to 1.4 ms a mesh replay against KLU's 4.7 (PLAN step 4). [DECISIONS K12](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a), [PLAN, Step 4](../sources/lead/PLAN.md#step-4-the-linear-solver). Code: `src/solver/linear/sparse_lu/tile.zig`.

### D-OR3 Nested dissection admitted by counts in two steps: TAKEN

- **What it is.** Order only if the best saving ever seen would repay the ordering; build only if the counted saving repays the walk by 1.3x.
- **Reasoning.** Building both orders cost more than it saved on short sessions. Now the planner asks twice: would the best saving ever seen (0.38) repay the ordering, and does the counted saving repay the walk by 1.3x. Everything is priced in refactor pairs, so the machine cancels.
- **What it assumed.** `expectedRefactors` takes 300 for every transient. A transient of 10,000 steps does 20,000 refactors or more, so the rule under-counts by 60x and refuses the ordering on long runs where it pays most.
- **Lesson.** The rule is right and its input is a constant.
- **What would improve or reopen it.** Estimate refactors from the stop time over the print step, bounded below by 300. Check on `op_mesh_1k` as a long transient.
- **Evidence.** Commit 5d61a87; decision never written; its prices cite a BENCH section that does not exist. Best number: ordering about 2,500 pairs an entry, walk 3 pairs a pair (core). [DECISIONS K14](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a). Code: `src/plan/ordering.zig`, `src/run/admission.zig`.

### D-PA3 Lone column first: TAKEN

- **What it is.** A column whose pivot row holds nothing else leads the ordering.
- **Reasoning.** As D-K5, for a supply column that several rows read. ngspice's KLU gets it through Tarjan's blocks. Written nowhere but in the code's comments.
- **What would improve or reopen it.** None.
- **Evidence.** Commit b286d75; 22.6 a stage of growth reached 1e60 and ended plain Newton at iteration 2. Best number: chain now settles by plain Newton (core). [DECISIONS K5](../../DECISIONS.md#the-sparse-lu). Code: `symbolic.orderLeadingThenRest`.

### ES-C8 Order again for the pivots the operating point chose: OPEN: re-judge

- **What it is.** A new ordering when off-diagonal pivots have filled the factor.
- **Reasoning.** At an operating point's strange voltages the pivots leave the diagonal the order was made for, and fill triples. Ordering again for the pivots really used took one thick deck from 42.2 to 30.3 s and changed nothing on three others.
- **What it assumed.** A ladder of many iterations from zero volts. The wave and torn starts avoid most of it, where they apply.
- **What would improve or reopen it.** The core's shuffled mesh from a cold start (61 iterations, 2.4 s) is the test. Kill if the torn start covers every case where fill grows over 1.5x.
- **Evidence.** Fill grew from 8.9x to 26.5x over 20 pivot changes on `logic_bsim4_10k`; the reorder took the run from 42.2 to 30.3 s. Best number: 1.4x of a run (measured, ESpice). [02-baseline, The operating point](../sources/espice/02-baseline.md#the-operating-point), [README, Ranking](../sources/espice/README.md#ranking). Code: missing.

### R1-Drung Factor of another step size as preconditioner: OPEN

- **What it is.** Keep the exact factor when only the step moved, iterate the rest.
- **Reasoning.** When a step grows by up to 2x the old factor is still close: 5 to 11 iterations to 1e-6 on the synthetic mesh. It pays when a factor costs more than about 2g + 4 solves, so only on thick circuits, where real designs cost 93 to 555.
- **What it assumed.** Devices that did not change either. Round 1 also measured stale devices: 9, 22 and 46 iterations after 1, 5 and all cells moved.
- **What would improve or reopen it.** Same experiment as D-K15's: the torn solver with the mesh's old factor on a real transient (RQ-38 first).
- **Evidence.** On the synthetic mesh 5 iterations to 1e-6 at a 9% mismatch, 11 at 2x. Best number: 5 iterations (prototype). [round 1, E. Experiments](../sources/lead/RESEARCH-challengers.md#e-experiments). Code: missing.

### R1-Dwood Correct a factor for the few devices that changed: OPEN: re-judge

- **What it is.** Woodbury's identity on the changed columns.
- **Reasoning.** If k columns changed, the old factor plus a k by k system gives the exact answer. Rejected in one line because GMRES on the stale factor needs at most rank + 1 steps without bookkeeping.
- **What it assumed.** Many devices changing every iteration, and one right-hand side. With replay, a quiet or half-quiet circuit re-evaluates perhaps 5 to 50 devices an iteration, each touching about 3 columns.
- **What would improve or reopen it.** Arithmetic first: k = 100 columns cost 100 solves to set up, so it needs a factor dearer than about 100 solves. On extracted designs that holds, on the 13 cases it does not. Kill unless such a design is in the set.
- **Evidence.** Said to equal stale-factor GMRES in rank + 1 iterations. Best number: no number. [round 1, D. Considered](../sources/lead/RESEARCH-challengers.md#d-considered-and-rejected). Code: none.
