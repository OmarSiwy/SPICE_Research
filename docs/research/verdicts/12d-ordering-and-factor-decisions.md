# Verdicts: the builders' choices in ordering and factoring

### D-K1 Full block triangular form (Tarjan) with minimum degree per block: DISCARDED

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). Counted on transient matrices, supplies out: see `ES-BTF`. ESpice's order by blocks fills as ours does on `ring_10k`, to the entry.

- **What it is.** Order each strongly connected block alone; natural order where it fills less (ESpice #46).
- **Reasoning.** KLU first splits the matrix into strongly connected blocks (Tarjan), orders each alone and factors only the diagonal blocks. The core took one piece of that: grounded branches and lone columns go first (K5, PA3). The rest was closed because extracted designs are one connected block (ESpice's census, and round 3 repeated it).
- **What it assumed.** Post-layout circuits, where coupling capacitors join everything. At an operating point without capacitors a MOS gate draws no current, so logic is one-way and falls into many small blocks; that is why the wave-order start works. The new pattern without capacitors (ST7) has exactly that structure, and nobody has counted its factor by blocks.
- **Lesson.** A verdict reached on one class of circuit (extracted) was applied to all.
- **What would improve or reopen it.** Count pairs with full blocks on the static patterns of `logic_1k`, `sram_1k` and `op_chain_10k`. Independent blocks also factor in parallel, which the general factor cannot. Kill under 1.5x fewer pairs on all three.
- **Evidence.** Only the leading singleton block was taken; the rest "until a fill count shows it". Best number: no number in core. [DECISIONS K1](../../DECISIONS.md#the-sparse-lu), [DECISIONS K5](../../DECISIONS.md#the-sparse-lu). Code: `src/solver/linear/sparse_lu/symbolic.zig`.

**2026-12-22, campaign.** Counted with KLU on the static matrices of four operating points, with and without its blocks: 3.3x and 17x fewer products on logic and memory, whose largest block has 2 unknowns, so its kill line (under 1.5x) is not what closes it. The bound is: 762 products are 0.3 us at 0.35 ns, beside 84 us of evaluation in the same iteration. [report](../../../research/campaign/matrix/REPORT.md).

### D-K2 Each lane picks its own pivot sequence: pointer to core-K2

**Settled 2026-12-22.** One idea, one verdict: [core-K2](06a-linear-solver-factor.md#core-k2-each-lane-owns-its-pivot-sequence-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status built; bitwise suites at every width and worker count; best number trials (K10, K13, K22, K23): factor 3.7 to 3.9x, wall 1.8 to 2.1x on three sweep cases (core).

- **What it is.** Lanes that agree share planes, so a lane equals its run alone.
- **Reasoning.** If one lane's values chose the pivots for all, a NaN there would steer the others and a lane alone would give other bytes than the same lane in a batch. So each lane owns its choice; lanes that agree share storage and run in vectors. The cost was one slow pivoted factor per lane, 74% of the factor region's instructions on the operating-point sweeps. Four steps removed it: replay on trial on the order's own structure (K10, K13), re-seat the planes when nobody holds them (K22), and accept a trial on another lane's sequence when the lane would provably have chosen it (K23).
- **What it assumed.** Batches of 25 to 1,024 lanes on two cores.
- **Lesson.** K23's proof is by margins (every multiplier under 1, the wanted row under half the threshold), so a near miss costs a fresh factor and never a wrong byte. That is the pattern to copy: test for "surely the same", fall back otherwise.
- **What would improve or reopen it.** Complex lanes are not covered (D-K23c).
- **Evidence.** Bitwise suites at every width and worker count. Best number: trials (K10, K13, K22, K23): factor 3.7 to 3.9x, wall 1.8 to 2.1x on three sweep cases (core). [DECISIONS K2](../../DECISIONS.md#the-sparse-lu), [DECISIONS K23](../../DECISIONS.md#the-bottleneck-researchs-remaining-fixes-items-3-4-5-and-11). Code: `src/solver/linear/sparse_lu/root.zig`.

### D-K2t One template factor for a whole sweep: DISCARDED

**2026-12-22, campaign, both paths.** On a card: cannot exist there: no pivot is chosen on a card. The blocks are inverted as they stand, and the batched factor replays the host's order.

- **What it is.** Every lane replays the pivots of one template value set (ESpice).
- **Reasoning.** ESpice factors one template value set and every sweep lane replays its pivots. Rejected because a lane's result would depend on another lane's values. K22 and K23 later gave the speed without the dependence: factor 3.7 to 3.9x, wall 1.8 to 2.1x.
- **What would improve or reopen it.** None; superseded.
- **Evidence.** Makes a lane's bits depend on another lane. Best number: no number. [DECISIONS K2](../../DECISIONS.md#the-sparse-lu). Code: none.

### D-K6a Flat slot tape for small factors: DISCARDED

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). `sram_100` (34 unknowns, 353 pairs) and `ring_100` (48, 170), a factor and a solve: ESpice's tape 0.9 and 1.0 us, our columns 1.2 and 1.2, our lanes 0.7 and 0.6, KLU 1.5 and 1.5. *Why a tape beats columns:* no loop bounds, no scatter and gather, 12 bytes a pair that stay in L1. *Why the lanes beat it:* four rows an instruction, though they do 1.7 to 2.3 times the operations. It writes the matrix into the zeroed L + U pattern, which O-NV bars in any case.

**2026-12-22, campaign, both paths.** On a card: closed, measured: a flat tape is one thread's chain, 102 to 149 ns a dependent step on a card against 0.84 to 1.03 on a core.

- **What it is.** For a small factor, unroll the elimination once into a flat list of (target, left, right) slot triples and run it as one loop, with no column bookkeeping.
- **Reasoning.** ESpice uses it under about 2,048 pairs. The port left it out as "not needed for a correct factor", and thin factors then cost 8 to 20 ns a pair against 0.5 ns on thick ones: all overhead. Round 5's prototype measured the tape at 1.8 to 2.1x KLU on one core and lanes of like-shaped rows at 2.9 to 5.0x, so the lane factor (SO5) took the place and the tape is gone.
- **What it assumed.** Many refactors. The lane factor is admitted from 32 unknowns and 300 refactors.
- **Lesson.** "Left out, can come back when the bench shows it" was written for seven levers at once. Two came back only after an audit went through the list by hand; nobody watched the list.
- **What would improve or reopen it.** Circuits under 32 unknowns get neither. At 54 unknowns the general factor takes 0.90 us and the prototype's tape 0.84, so there is little left: test only if a case under 32 unknowns ever matters.
- **Evidence.** Left out at the port, then measured by round 5 beside the lane factor, which won. Best number: 1.8 to 2.1x KLU against 2.9 to 5.0x for lanes (prototype, one core). [DECISIONS K6](../../DECISIONS.md#the-sparse-lu), [linear writer's verdict](../verdicts/06b-linear-solver-factor-2.md). Code: none.

**2026-12-28, research path "small".** The door it left open, circuits under 32 unknowns, matters now: 50 of the 88 circuits counted under 50 ms or under 3 times ngspice. There the list is taken for the whole iteration and not for the factor alone, which is only a fifth to a third of what stands beside the models: [small-flat](02b-assembly-and-reductions.md#small-flat-one-circuits-iteration-as-one-flat-list-taken-planned-under-32-unknowns-its-line-missed-at-32-and-37).

### D-K6b Subtree and multicore refactor: TAKEN (one lane's tiles on up to four workers)

**2026-12-23: built** for one lane's tiles on up to four workers (DECISIONS SO11, `crew.zig`).

**2026-12-22, campaign, both paths.** On a card: closed, priced: the factor of one circuit over a card's threads is a chain of 490 levels on logic_10k, 1.6 ms of launches on an H100, against 0.51 ms for the round's whole solve without a factor. For large layouts, as ES-N1. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Spread one circuit's factor over threads.
- **Reasoning.** ESpice spreads one factor over threads by subtrees, and found it pays from about 445 pairs an unknown. On 16 real cores round 5 measured 4.6 to 4.9x on thin factors and 2.5x on the mesh, below the lines set for them. Under minimum degree a chain's elimination tree is a path, so there is little to run at once (2x at most).
- **What it assumed.** A mesh factor of 1.4 ms and a barrier of 0.9 us. Both figures are current.
- **Lesson.** The first verdict ("serial, on two cores") said nothing about 16; it was right to measure again.
- **What would improve or reopen it.** The kill was on fronts of 320 by 128. In the same batch a front of 1,500 by 500 reached 14.0x (Intel) and 8.5x (EPYC) on 16 cores, and its report asks for a new line for large fronts; PLAN's closing sentence leaves that out. Extracted designs above 70k unknowns have fronts of 615 to 3,521, and nested dissection gives independent halves. So: OPEN for those, discarded for today's cases. Never run in our core.
- **Evidence.** PLAN: 4.6 to 4.9x thin and 2.5x mesh on 16 real cores, under their kill lines. Best number: 4.9x thin; 14.0x (Intel) and 8.5x (EPYC) on one 1,500 by 500 front (prototype, 16 cores). [DECISIONS K6](../../DECISIONS.md#the-sparse-lu), [r5 modal batch, What it means for the plan](../sources/r5/modal-batch/REPORT.md#what-it-means-for-the-plan). Code: PLAN "Not built".

### D-K6c Row-scaled second-chance pivots, fabricated pivots, re-pivot fill cap: DISCARDED

**2026-12-22, campaign.** Six decks on ngspice 45.2, Sparse and KLU alike: a gate touched by nothing, a gate behind a capacitor, a node between two capacitors, two nodes joined only to each other, a node with one resistor, a channel to nowhere. The last two are ordinary (3 and 8 iterations). The first four are singular at an operating point; diagonal gmin, device gmin and source stepping all fail on `check node g`, and the **transient operating point** solves them, in 275 to 403 iterations. With it switched off (`optran 0 0 0 0 0 0`, tried on the node between capacitors) the run aborts. So ngspice neither scales rows nor invents a pivot. Follow its rule: [D-C3o](12c-newton-start-and-sweep-decisions.md#d-c3o-optran-taken). [report](../../../research/campaign/iterations/REPORT.md).

**2026-12-22, campaign, both paths.** On a card: cannot exist there: as core-K6, rescue rules of a pivoted factor on the host.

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

**2026-12-22, campaign, both paths.** On a card: closed, priced: merged supernodes make a tree of fewer levels, but at the 31 levels of the best form counted exact solves through a window still cost 5.8 ms a round on an H100, 2.8 times what a layout of 4,000 unknowns may spend. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Merge almost-equal columns and store computed zeros.
- **Reasoning.** Merging nearly equal supernodes and computing the padded zeros gives wider tiles. K12 refused it for exactness; the padded entries turn out to be exact zeros, so only the sign of a zero can differ, the class assembly already has (A1). It was built and measured ("not yet used"), and the result was to be decision K25 and a BENCH section. Neither was written, so the number is lost.
- **Lesson.** Measured and not written down is the same as not measured.
- **What would improve or reopen it.** Run `research/factor/driver.zig` on the mesh and the SRAM array with growth 0.25. Take it if a replay falls over 10%.
- **Evidence.** `relax.zig` built and measured, "not yet used" (commit a238dbf); its result was to be decision K25, which was never written. Best number: number lost with BENCH's ordering section. [DECISIONS K12](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a), [FIDELITY, 3. Ordered work list](../sources/lead/FIDELITY.md#3-ordered-work-list). Code: gone since 26 December 2026, for nobody called it; last in 4a8c04c9, `src/solver/linear/sparse_lu/relax.zig`.

### D-K14 METIS itself as the partitioner: DISCARDED (ours is as good)

- **What it is.** Link the C library.
- **Reasoning.** METIS needs a C dependency the brief does not admit. The first own version bisected edges and moved the cut afterwards, giving 1.03 to 1.40 of minimum degree's pairs on six real blocks where METIS gives 0.38 to 0.55. A rewrite follows METIS 5's steps (compression, several starts, node refinement at every level, small leaves by minimum degree). On our bench mesh even METIS is 1.27x worse than minimum degree (PLAN), because that mesh is small.
- **What it assumed.** Refactors of thousands per topology on designs above 70,000 unknowns. None of the thirteen cases is that size.
- **Lesson.** The rewrite's counts against METIS were to be in BENCH section 23; that section holds something else.
- **What would improve or reopen it.** Run `research/ordering/` on the six designs and record the ratio to METIS. If over 1.15, look at the refinement again.
- **Evidence.** A C dependency the brief does not admit; commit 8bf030e rewrote ours as METIS 5 orders (OR1, OR2, undocumented). Best number: METIS 0.38 to 0.55 of minimum degree's pairs on six sky130 blocks (r4); ours 1.03 to 1.40 before the rewrite (core). [DECISIONS K14](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a). Code: `src/solver/linear/sparse_lu/nested_dissection/`.

**2026-12-22, campaign.** Its reopen condition, the ratio after the rewrite, is now recorded: our nested dissection gives 9.43e8 products on `RAM128` where METIS gives 9.22e8, 4.26e9 against 4.12e9 on `mgmt_protect`, 4.64e6 against 4.42e6 on `caravel_clocking`, 5.47e6 against 5.40e6 on `digital_pll`. The line was 1.15. [report](../../../research/campaign/matrix/REPORT.md).

### D-SO1 Zero-free diagonal by shortest augmenting paths: pointer to core-SO1

**Settled 2026-12-22.** One idea, one verdict: [core-SO1](06a-linear-solver-factor.md#core-so1-shortest-path-matching-diagonal-first-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status built; mesh run no longer goes from 0.6 to 7.1 s on a renumbering; best number 6 moved columns against 68 (core).

- **What it is.** A grounded source moves two columns and no more.
- **Reasoning.** Every pivot must be nonzero, so a voltage source's empty diagonal has to be swapped with a neighbour. The textbook depth-first search (MC21) wandered across the mesh and moved 68 columns where 6 suffice; each moved column breaks the symmetry the ordering relies on. Breadth-first search takes the shortest swap.
- **Lesson.** The defect was invisible because our own generator numbers nodes in a favourable order. A second numbering of the same circuit took the mesh from 0.6 s to 2.1 and 7.1 s, and to 32 to 39 s in round 5's check. Shuffle every test circuit.
- **What would improve or reopen it.** None.
- **Evidence.** Mesh run no longer goes from 0.6 to 7.1 s on a renumbering. Best number: 6 moved columns against 68 (core). [DECISIONS SO1](../../DECISIONS.md#the-linear-solver-plan-step-4). Code: `src/solver/linear/sparse_lu/transversal.zig`.

### D-SO2 Minimum degree on two numberings, cheaper kept: pointer to core-SO2

**Settled 2026-12-22.** One idea, one verdict: [core-SO2](06a-linear-solver-factor.md#core-so2-minimum-degree-on-two-numberings-cheaper-kept-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status built; spread over 60 numberings 1.40x to 1.29x, median 7% lower, for 1.8 ms; best number 1.29x spread (core).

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

### D-SO4 No pivot test on a reused factor: pointer to core-SO4

**Settled 2026-12-22.** One idea, one verdict: [core-SO4](06a-linear-solver-factor.md#core-so4-no-threshold-test-on-a-reused-pivot-ngspices-rule-open). Below is this lane's reading, kept for its numbers. Its ledger row said: status closed: argued; measured to help the mesh from a cold start, left to the owner; best number 366 to 143 ms on `op_mesh_1k` as `pivrel` goes 1e-3 to 1e-12 (core).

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
- **Lesson.** The prototype took levels from **U** alone (corrected 2026-12-22: this said L, after decision SO5 on branch `factor`; the prototype's `lanes.h`, the round 5 check and the plan all say U) and gave finite wrong voltages on 5 of 9 numberings. It had been tested on one numbering. A row must stand above all rows its L names and below all its U names.
- **What would improve or reopen it.** Being merged. Kill over 10 us on `tran_post_200` or any wrong answer on 100 numberings.
- **Evidence.** Prototype wrong on 5 of 9 numberings from L-only levels; now 100 numberings each suite. Best number: 6.04 us against KLU's 30.1 (prototype); 13 levels in place of 1,089 steps. [DECISIONS SO5](../../DECISIONS.md#the-linear-solver-plan-step-4). Code: branch `factor`; PLAN 4.

### D-SO6 Lanes for each lane of a batch in turn: DISCARDED, superseded by one shared tape

**2026-12-22, campaign, both paths.** On a card: cannot exist there: it chooses which lanes of a processor's vector to fill.

- **What it is.** Run the thin lane factor inside multi-lane batches too.
- **Reasoning.** The lane factor is refused when a batch holds several circuits, because the ordinary replay already fills its vectors with lanes. That is true at 8 lanes and more. At 2 to 7 lanes the vectors are partly empty.
- **2026-12-22.** Settled by DECISIONS SO7: a batch runs the lone circuit's row tape with one circuit a lane, so "alone equals in a sweep" holds without taking lanes in turn. Price: at 8 lanes the factor alone is 1.3 to 1.4x dearer on `tran_post_200`; at 64 lanes factor and solve are 0.81 to 0.90x.
- **What would improve or reopen it.** Time 2, 4 and 6 lanes both ways on 54 and 1,094 unknowns. Taking lanes in turn would also restore "alone equals in a sweep" (D-SO6m).
- **Evidence.** Would keep "alone equals in a sweep" but give up the batch's replay. Best number: no number. [DECISIONS SO6](../../DECISIONS.md#the-linear-solver-plan-step-4). Code: branch `factor`.

### D-SO6m Lone transient equals the same transient in a sweep, bit for bit: DISCARDED

- **What it is.** A property given up by SO6.
- **Reasoning.** Two orders round differently, so a transient alone and the same transient inside a sweep now differ by up to 5.2e-9 of a tolerance. The strict equality is kept under a `reference` contract. Logged as a price, not asked of the owner.
- **What would improve or reopen it.** Ask the owner whether the lost equality matters; D-SO6 would restore it.
- **Evidence.** Agree to 5.2e-9 tolerances; `reference` contract keeps the old equality. Best number: 5.2e-9 of tolerance (core). [DECISIONS SO6](../../DECISIONS.md#the-linear-solver-plan-step-4). Code: branch `factor`.

**2026-12-22, campaign (machine).** Discard. 5.2e-9 of a tolerance. The `reference` contract keeps the strict equality for tests. [report](../../../research/campaign/machine/REPORT.md)

### D-K3 Reused pivots tested at `pivrel`: TAKEN

- **What it is.** See D-SO4 for the alternative.
- **Reasoning.** A reused pivot must be at least `pivrel` (1e-3) of its column, above `pivtol`, and finite. That bounds each multiplier by 1,000 and gives the backward-error bound the tests use. ESpice's looser 1e-12 with a probe afterwards carries two numbers of its own.
- **What it assumed.** That re-pivoting is rare. Counted: none on twelve of thirteen cases, 22 on the mesh from a cold start.
- **What would improve or reopen it.** See D-SO4, which asks whether the test should exist at all.
- **Evidence.** Multipliers stay under 1/pivrel, which the error bound uses. Best number: 16 to 22 fresh factors on one of thirteen cases (core). [DECISIONS K3](../../DECISIONS.md#the-sparse-lu), [DECISIONS SO4](../../DECISIONS.md#the-linear-solver-plan-step-4). Code: `src/solver/linear/sparse_lu/replay.zig`.

### D-K5 Leading block of grounded branches first: pointer to core-K5

**Settled 2026-12-22.** One idea, one verdict: [core-K5](06a-linear-solver-factor.md#core-k5-leading-triangular-block-taken-first-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status built; without it a gain-2 chain grows 2^k in the supply row and is called singular; best number 300 stages failed, now pass (core).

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
- **Evidence.** Commit 5d61a87; decision never written; its prices cite a BENCH section that does not exist. Best number: ordering about 2,500 pairs an entry, walk 3 pairs a pair (core). [DECISIONS K14](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a). Code: `src/session/plan/ordering.zig`, `src/session/run/admission.zig`.

### D-PA3 Lone column first: TAKEN

- **What it is.** A column whose pivot row holds nothing else leads the ordering.
- **Reasoning.** As D-K5, for a supply column that several rows read. ngspice's KLU gets it through Tarjan's blocks. Written nowhere but in the code's comments.
- **What would improve or reopen it.** None.
- **Evidence.** Commit b286d75; 22.6 a stage of growth reached 1e60 and ended plain Newton at iteration 2. Best number: chain now settles by plain Newton (core). [DECISIONS K5](../../DECISIONS.md#the-sparse-lu). Code: `symbolic.orderLeadingThenRest`.

### ES-C8 Order again for the pivots the operating point chose: pointer to ES-C8

**Settled 2026-12-22.** One idea, one verdict: [ES-C8](06b-linear-solver-factor-2.md#es-c8-reorder-when-pivots-drift-off-the-diagonal-discarded-the-disease-is-mild-and-the-cure-is-worse). Below is this lane's reading, kept for its numbers. Its ledger row said: status never tested; fill grew from 8.9x to 26.5x over 20 pivot changes on `logic_bsim4_10k`; the reorder took the run from 42.2 to 30.3 s; best number 1.4x of a run (measured, ESpice).

- **What it is.** A new ordering when off-diagonal pivots have filled the factor.
- **Reasoning.** At an operating point's strange voltages the pivots leave the diagonal the order was made for, and fill triples. Ordering again for the pivots really used took one thick deck from 42.2 to 30.3 s and changed nothing on three others.
- **What it assumed.** A ladder of many iterations from zero volts. The wave and torn starts avoid most of it, where they apply.
- **What would improve or reopen it.** The core's shuffled mesh from a cold start (61 iterations, 2.4 s) is the test. Kill if the torn start covers every case where fill grows over 1.5x.
- **Evidence.** Fill grew from 8.9x to 26.5x over 20 pivot changes on `logic_bsim4_10k`; the reorder took the run from 42.2 to 30.3 s. Best number: 1.4x of a run (measured, ESpice). [02-baseline, The operating point](../sources/espice/02-baseline.md#the-operating-point), [ESpice index, Ranking](../sources/espice/README.md#ranking). Code: missing.

### D-HF11 No dissection for an exact factor that the held one leaves idle (core HF11): TAKEN

- **What it is.** The held factor is made and its entries counted before the dissection is ordered. If it is the cheaper even against the best share of minimum degree's pairs that a dissection ever gave, no dissection is made.
- **Reasoning.** D-OR3 asks whether an ordering repays itself; nobody asked whether anyone would factor under it. On `logic_10k`, `digital_pll` and `caravel_clocking` it was 43, 42 and 50% of the symbolic step, and every transient ran behind the held factor.
- **What it assumed.** A bound for small matrices: eleven of 541 to 20,934 unknowns gave 0.67 of minimum degree's pairs at best and 3.98 at worst, so 0.6 stands for them and 0.38 above. A bound is not a proof.
- **What it costs.** Whatever does factor exactly then has minimum degree's order: `logic_10k`'s operating point, 33 million pairs for 23, twice. The `factor` region took 43.7 ms for 36.4 on one core.
- **What would improve or reopen it.** A circuit whose held factor falls back often.
- **Evidence.** [DECISIONS HF11](../../DECISIONS.md#the-held-factor-candidate-as-linear-part), [research/setup](../../../research/setup/README.md).
