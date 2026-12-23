section('06a-linear-solver-factor.md', 'the linear solver, ordering and factor', """
Reasoning behind [the topic file](../06-linear-solver.md) . Ids are the sources' own; `core-` marks a decision taken in our code,
`ES-` a lever of ESpice, `r5-` a round 5 candidate, `lin-` an idea a source names without an id. "Today's costs" means: 76 ns a
BSIM4 evaluation ([[plan|Step 1.|prototype]]), 0.90 us a 16-worker barrier ([[mod|Kill lines|measured on real cores]]), about 9.6 us a
thin factor plus solve of 1,094 unknowns, 1.3 to 1.4 ms a mesh replay ([[aud|3. The fails]]). "Batch" means many matrices of one pattern at once
(sweep points, frequencies, samples, or the time steps of a window), which may become the normal case.""")

I('core-SO1','Shortest-path matching, diagonal first','built','TAKEN','factor','mesh run 32 to 39 s under a shuffled numbering, to 0.7 s (measured in core)',
"""Find the zero-free diagonal by taking every diagonal entry the pattern has, then one breadth-first augmenting path for each column left (a source's branch). A grounded source then moves two columns and nothing else.""",
"""The first version (K1) used MC21's depth-first path. It is correct, and it wandered: 68 columns left the diagonal where 6 suffice on a 12 by 12 grid with three sources, and A + A^T of that matching fills. The independent check found it by renumbering nodes at random: KLU's factor plus solve went from 4.9 to 94-280 ms and our run from 0.7 to 32-39 s, on the same circuit. Matching on the diagonal first gives 6.8 to 8.7 M pairs for every numbering, against 124 to 392 M.""",
"""That a deck declares nodes in a helpful order. Real extractors do not promise that. ngspice with KLU has the same fault, so part of any speed-up on shuffled decks is this and not our kernels.""",
"""Four rounds measured orderings on natural node order only. Shuffle the numbering of every case before believing a solver number.""",
"""Eliminating ideal sources from the unknowns removes the need to match at all ([[plan|Step 2.]]); then this is cover for floating sources and inductors.""",
"[[chk|1. Corrections]], [[chk|2. Solver S1]], [[dec|The linear solver|DECISIONS SO1]]", "`sparse_lu/transversal.zig`, `tests/numberings.zig`, `examples/diagonal_first_matching.py`")

I('core-K5','Leading triangular block taken first','built','TAKEN','factor','100k-stage chain factors instead of failing (measured in core)',
"""Columns whose only remaining row is their own pivot row are eliminated before minimum degree starts.""",
"""Minimum degree defers a supply's dense row to the end. On a chain of gain-2 stages that row gathers the chain's gain as fill (2^k at stage k) and takes over the pivots, so the matrix is called singular (last pivot 2.4e-235). Taking the grounded branch first uses the row up without fill.""",
"""Chains with gain and one supply node.""", """A structural choice can fail numerically: test orderings with real gains, not random diagonally dominant values.""",
"""Source elimination makes the block mostly empty.""", "[[dec|The sparse LU|DECISIONS K5]]", "`sparse_lu/symbolic.zig`")

I('core-SO2','Minimum degree on two numberings, cheaper kept','built','TAKEN','factor','spread over 60 numberings 1.40x to 1.29x, median 7% fewer pairs (measured in core)',
"""Run minimum degree on the given numbering and on the reversed breadth-first one, and keep the order with fewer pairs. Only where the factor has 64 pairs an entry or more.""",
"""After SO1 the mesh still cost 1.40x between its best and worst numbering because minimum degree breaks ties by number. The second run costs 1.8 ms on the mesh and is repaid by a few 1.4 ms refactors; chains never pay it.""",
"""One circuit that refactors tens of times. With a batch or a long transient the budget for ordering grows in proportion to the refactors, so more tries pay.""", "",
"""See `lin-many-orderings`: the published form tries ten.""", "[[dec|The linear solver|DECISIONS SO2]]", "`sparse_lu/numbering.zig`")

I('lin-many-orderings','Try many orderings, keep the least fill (CKTSO)','never tested','OPEN','factor','none; our own two tries gave 7% (measured in core)',
"""CKTSO runs ten orderings of the same matrix and keeps the one with the least fill, since circuit simulation factors one pattern thousands of times.""",
"""Named in round 5's survey of published solvers and never judged. Our spread between numberings is still 1.29x on the mesh, so the best of ten should sit below the best of two. The cost is ten orderings (about 1 ms each on the mesh) once per topology, and they are independent, so they can run on idle cores. It pays when refactors times pairs saved exceeds that: on the mesh, 10% of 1.4 ms repays 10 ms in about 70 refactors.""",
"""Nobody tried; the solver report lists it as a difference and draws no conclusion.""", """A survey row without a verdict is how an idea gets lost.""",
"""Next: count pairs over 10 seeds on the bench mesh, `gpio_control_block` and the round 4 patterns with `research/ordering/driver.zig`. Kill if the best of ten is under 5% better than the best of two. Weigh depth as well as pairs where a card or many cores factor.""",
"[[sol|2. What the published solvers do]]")

I('core-K2','Each lane owns its pivot sequence','built','TAKEN','factor','one pivoted factor per lane at first, 4 to 9 replays each (measured in core)',
"""Every lane of a batch chooses pivots on its own first factor. Lanes that agree share the planes and replay in SIMD; a lane that disagrees keeps its own factor.""",
"""A sequence taken from lane 0 makes every lane depend on lane 0: a NaN there poisons all, and a lane alone would pivot otherwise. ESpice has seven places where a card lane's bytes depend on its batch-mates. A sequence fixed from the pattern alone fails `pivrel` on 1 S next to a source's unit incidence.""",
"""Bytes must equal the lone run. If a batch becomes the normal case, the price is every fallback leaving SIMD; K22 and K23 removed most of it.""", "",
"""For a window of time steps of one circuit the lanes are neighbours in time and nearly always share a sequence: count fallbacks there.""",
"[[dec|The sparse LU|DECISIONS K2]], [[src|2.4 15-design-sweeps]]", "`sparse_lu/root.zig`")

I('core-K22','Re-key the planes and replay on trial after a re-pivot','built','TAKEN','factor','factor 3.7 to 3.9x, wall 1.8 to 2.1x on small sweeps (measured in core)',
"""When every lane falls back, seat the first lane's new pivot sequence in the shared planes; the other lanes replay on it on trial, and a lane passes only if its own fresh factor would have made the same choices (K23).""",
"""On operating-point sweeps every lane left its first sequence at Newton's second iterate and then ran alone at width 1, while the planes still replayed 64 dead lanes. The cause was found by tracing lane factors, not by timing. The trial proves equality with a fresh factor, so the class stays exact.""",
"""Lanes of one sweep re-pivot together. A complex lane cannot use the proof (the magnitude used is not multiplicative), so AC replays on trial only where no pivot deviates.""",
"""The bench named `factor` as the binding region where research said evaluation: the lane axis had silently been lost.""",
"""Complex lanes: the deviation test inside the replay kernel on the work values. Kill if AC shows no fallbacks, which is the case on the bench.""",
"[[bott|2. Ranked fixes]], [[bench|18.1 Item 3]], [[dec|The bottleneck research|DECISIONS K22 and K23]]", "`sparse_lu/root.zig`, `pivot.zig`")

I('core-SO4','No threshold test on a reused pivot (ngspice\'s rule)','closed: argued','OPEN','factor','run 366 to 143 ms on the cold mesh as `pivrel` falls from 1e-3 to 1e-12 (measured in core)',
"""ngspice calls `klu_refactor`, which reuses pivots without a test, and pivots afresh only when a factor is singular. The core tests every reused pivot against `pivrel`.""",
"""The core keeps the test because the backward-error bound of its oracles uses it. The measured price is real only on a mesh that starts cold: 16 fallbacks at 24 ms each. On twelve of thirteen cases there were none. The torn-rail start now gives that mesh 2 iterations, so the plan rests nothing on it. The answers were the same at every setting tried.""",
"""One circuit, cold start. In a batch each fallback also takes a lane out of SIMD, which raises the price of a refused pivot.""",
"""The owner was offered this as an open alternative; no decision is recorded.""",
"""Owner's decision. Cheapest evidence: count fallbacks on the busy set and on a window of 16 steps; if they are near zero, keep the test.""",
"[[dec|The linear solver|DECISIONS SO4]], [[aud|3. The fails]]", "`sparse_lu/replay.zig`")

I('ES-C1a','Supernode runs in the replay (C1 stage 1)','built','TAKEN','factor','0.662 to 0.434 ns a pair on the thick array (measured in core)',
"""Apply a run of consecutive source columns of one supernode to one target column as a dense triangle and a dense rectangle, gathering the target once a run instead of once a pair.""",
"""ESpice measured its replay at 5% of a core's peak because each pair streams 12 bytes, of which 4 are an index. Runs remove the index stream. It is bitwise the column walk, because each row's subtractions keep step order. It pays only where a supernode is at least 16 steps wide: 0.86 to 0.91x on thin rings, where the staging costs more than it saves.""",
"""A 1.9 pairs a nanosecond baseline on an AVX2 laptop.""", """This was half of the method. ESpice's C1 named stage 2 as the real gain; the build stopped at stage 1 and the mesh ran 2.7x slower than KLU for two phases before the fidelity audit found it.""",
"""Superseded by the tiles on thick factors; still used outside tiles.""", "[[es04|C1 Supernode panels]], [[bench|15.3]], [[fid|1. The fidelity table]]", "`sparse_lu/front.zig`")

I('ES-C1b','Register-blocked tiles (C1 stage 2)','built','TAKEN','factor','mesh replay 1.3 to 1.4 ms against KLU\'s 4.6 to 4.7, one core (measured in core)',
"""Factor up to eight consecutive target columns together: each source value is read once for all of them, and a 16-row by 8-column block of the target stays in registers while the whole source run passes over it. A column that does not name a source is masked, never given a subtraction of zero, so the result is bitwise the column walk.""",
"""A pair costs 12 bytes in the column walk and about 1 byte in the tile, so the loop stops being memory bound. The audit counted 128 flops in 8.1 cycles for the kernel, 99% of the no-FMA peak. The whole factor reaches only 15 to 21% of it: a quarter of the mesh's pairs lie outside the rectangle (triangle 13%, tail rows 6%, the tile's own steps 6%) and L is divided one entry at a time.""",
"""AVX-512 with 32 registers. The example shows the same block losing to the plain walk when compiled for AVX2, so the block must come from the machine file.""",
"""Rounds 3 and 4 went looking for exotic solvers while the known 4x kernel sat half built.""",
"""Packed divide 1.07x, 64-byte alignment 1.06 to 1.08x, packed triangle; then relaxed supernodes. In a batch, compare the tile (one matrix, dense vectors) with the lane replay (many matrices, one entry a vector) at equal pairs: nobody has.""",
"[[es04|C1 Supernode panels]], [[aud|2. Verdicts]], [[aud|3. The fails]], BENCH 25.1 on branch `factor`", "`sparse_lu/tile.zig`, `examples/supernode_tile.c`")

I('ES-N1','Dense tail factored right-looking on every core','closed: measured','OPEN: re-judge','factor','refactor 27.0 to 23.8 ms on `logic_bsim4_10k` at 8 lanes (measured in ESpice)',
"""The last supernodes of a thick factor equal a dense LU of order 490 to 780. Factor that tail in tiles, a panel then a trailing update shared by all cores, each entry still taking its subtractions in step order, so it stays bitwise.""",
"""ESpice built it, saw 12% on one deck and never ran the deciding timing (its CPU-5). In our core the parallel factor was dropped with r5-S5 because our mesh has fronts of 125 at most and gained 2.5 to 4.1x where the line was 5x.""",
"""Meshes of 4,000 unknowns. Real extracted designs have fronts of 615 to 3,521 and need 0.9 to 61 billion pairs a refactor, 0.1 to 10 s at our rates, against about 12 ms of evaluation for 163k transistors at 76 ns. There the factor is nearly all the time.""",
"""Closed on a small front, though a 1500/500 front in the same batch reached 14.0x (Intel) and 8.5x (EPYC) at 16 cores.""",
"""Next: tree-parallel plus tiled trunk on `housekeeping`'s pattern, 16 cores. Kill under 8x. This is the largest untaken gain for one thick circuit.""",
"[[es09|N1 The dense tail]], [[es18|Verdicts]], [[mod|What it means for the plan]]")

I('ES-N2','Fused multiply-add in the LU kernels','never tested','OPEN','factor','1.3x to 2x where the kernel is compute bound (argued)',
"""Every `w -= l * u` becomes one fused operation, in every path at once, so all paths keep the same bits as each other and every result moves in its last bits once.""",
"""ESpice deferred it until its kernel was compute bound, then deleted the switch because nothing used it. That condition is now met: our tile kernel runs at 99% of the no-FMA peak, so fusing would nearly halve its rectangle's time. The whole factor would gain less, since a fifth of peak is what it reaches. The width-1 oracle still works if it fuses too.""",
"""A bound kernel, which ESpice never had and we do. The rule it breaks is only the one that ties today's bits to yesterday's.""",
"""Deleted in ESpice for having no reader, not for a measurement.""",
"""Next: compile the tile with `@mulAdd` and time a mesh replay. Kill under 1.15x whole factor. Owner's decision afterwards: every stored fixture moves once.""",
"[[es09|N2 Fused multiply-add]], [[es18|Unbuilt levers]], [[aud|2. Verdicts]]")

I('r5-S4','Multifrontal factor with 8-column panels and FMA','closed: measured','DISCARDED','factor','1.64 to 1.77 ms a mesh factor against KLU\'s 4.5 to 4.7 (prototype)',
"""Fronts in column-major order, 8-column panels, a 16 by 8 update block in registers, children added into parents.""",
"""It was proposed to replace an 11.5 ms factor. By the time it was checked, the `factor` branch's tiles did the same mesh in 1.3 to 1.4 ms, bitwise the column walk, which fronts are not. Its solve is also slower (0.27 against 0.23 ms), and factoring into a separate buffer costs 6 to 14%.""",
"""The baseline was the stage-1 core, already superseded in a branch the author said they had not measured.""",
"""Compare with the newest branch, not with `main`.""",
"""Very wide fronts: 0.065 ns a pair on a 320-wide front beats the tile's whole-factor rate. Worth a second look above 1,000-wide fronts, with ES-N1.""",
"[[sol|S4 and S5]], [[chk|5. Solver S4 and S5]], [[plan|Not built, and why]]")

I('r5-S5','Fronts pipelined over cores by point-to-point flags','closed: measured','OPEN: re-judge','factor','4.13x (Intel) and 2.54x (EPYC) at 16 threads on a 320/128 front (measured, prototype)',
"""Small subtrees are one task each; above them columns are dealt to workers, each panel publishes a flag, and its owner works one panel ahead. No barriers.""",
"""Simulation promised 10.7x at 16 cores with 8-column panels; real cores gave 2.5 to 4.1x, under the 5x line. The simulation left out traffic between cores and said so.""",
"""Fronts of 125 to 320. The simulation priced a hand-off at 100 to 200 ns; an EPYC guest crosses L3s at 170 to 255 ns, and pins do not hold.""",
"""A task-graph simulation without memory cost is an argument, not a measurement.""",
"""Fronts above 1,000 (see ES-N1). For batches it is moot: matrices of one pattern spread over cores with no hand-off at all.""",
"[[sol|S4 and S5]], [[mod|Kill lines]]")

I('r5-S1','Thin factor in lanes on independent sets (core SO5, SO6)','building','TAKEN','factor, solve','26.23 to 9.57 us factor plus solve at 1,094 unknowns (measured in core, branch); 6.04 us (prototype)',
"""Eliminate, round by round, an independent set of the nodes within one of the least degree. On a chain this is cyclic reduction: 1,089 dependent levels become 11 to 13 for four times the pairs, and 98% of the rows find seven others of the same level and shape to share a vector with. Rows are factored up-looking, so the forward sweep is finished in the same pass. Each group is gathered into a buffer of one row's entries, eliminated there, and stored finished.""",
"""Minimum degree eliminates an RC chain end to end, one multiply-add a step, so the time is a dependence chain and neither lanes nor cores help. Trading four times the arithmetic for a hundredth of the depth wins 2.9 to 5.0x on one core against KLU. The first prototype took levels from U alone and gave finite, wrong voltages on 5 of 9 shuffled numberings; a row must stand above every row its L names and below every row its U names. Ties inside a round go along the wires, or the cost moves 2.0x with the numbering.""",
"""One matrix at a time, vectors across rows. Admission in the core: 32 unknowns and more, at most 8 pairs a row, at least 300 refactors, one lane. It must refuse extracted logic, where only 46 to 54% of rows find a lane (0.18 to 1.4x KLU).""",
"""An oracle of one numbering would have shipped wrong voltages. The suite now runs 100.""",
"""Judge it against batches. With 64 matrices of one pattern the vector runs across matrices, no level trick is needed, and minimum degree's four times smaller factor wins back its place; 64-lane replay measured 79 + 34 us a lane at 10,994 unknowns against 88 us for S1, both limited by memory. Next: fuse the forward sweep into the wide replay and block it by steps for L2. Kill if S1 still wins per matrix at 16 lanes.""",
"[[sol|S1. Thin factor]], [[chk|2. Solver S1]], [[aud|3. The fails]], [[plan|Step 4.]]", "branch `factor` (6195a26): `sparse_lu/lanes.zig`, `independent_sets.zig`, DECISIONS SO5 and SO6; `examples/thin_factor_lanes.py`")

section('06b-linear-solver-factor-2.md', 'the linear solver, factor (continued)', "Conventions as in [06a](06a-linear-solver-factor.md).")
I('r5-S2','The lane factor cut into domains over cores','closed: measured','DISCARDED','factor, solve','4.89x (Intel), 4.62x (EPYC) at 16 threads and 10,994 unknowns (measured, prototype)',
"""Cut the graph into 16 domains whatever the worker count, order each inside, put the cut nodes last; one fork, each worker factors its domains and sweeps forward, one worker does the cut, all sweep back.""",
"""The line was 5x and 9 of 10 passes were under it. At 1,094 unknowns four threads gave 1.00 to 1.52x.""",
"""5 to 90 us of work a factor. With a 0.9 us barrier the hand-off is no longer the limit; the cut and memory are.""", "",
"""Above 100,000 thin unknowns. In a window of W steps the W factors are the parallel unit instead.""",
"[[sol|S2. S1 over cores]], [[mod|Kill lines]]")

I('r5-S6','Linear-time peel ordering, minimum degree on the rest','closed: measured','DISCARDED','set-up','7.4 us for the whole symbolic step at 54 unknowns (prototype)',
"""Rounds of independent eliminations of nodes with at most two neighbours, in place because no list grows, then AMD on what is left.""",
"""The timing is right and the gain is not there. Ordering is 20 of 4,613 samples of the region it was credited with, 0.66 of 55 ms at 10,000 transistors; the rest is `charge_flux_mna.unknowns` and pull maps. Its independent rounds live on inside SO5.""",
"""That the `symbolic` region is the ordering.""", """Attribute a region before replacing its best-known part.""",
"""Large thin nets where ordering itself binds.""", "[[sol|S6. The symbolic step]], [[chk|1. Corrections]]")

I('r5-S14','Parallel minimum degree','closed: argued','DISCARDED','set-up','3.2x to 7.3x at 64 threads on matrices of 72,000 rows and up (published)',
"""Multiple elimination with bulk-synchronous rounds, arXiv 2504.17097.""",
"""Slower on one thread and no gain at our sizes; nothing was run here.""",
"""Circuits under 11,000 unknowns. For the extracted designs it is the walk, not the ordering, that costs (see `lin-symbolic-large`).""", "",
"""A design above 500,000 unknowns whose ordering exceeds ten refactors.""", "[[sol|1. Candidates]]")

I('core-SO3a','Symmetric pruning in the pivoted factor','built','TAKEN','factor, set-up','fresh factor 41.2 to 16.8 ms on the mesh with SO1, 598 to 351 ms on the thick array (measured in core)',
"""In the Gilbert-Peierls search, once step k's row j and column j are both present, later rows of L column k are reachable through step j, so those edges are never walked again.""",
"""66 to 73% of a fresh factor's time was the reachability walk, visiting as many edges as there are pairs. Pruning drops edges only, so L is bit-identical. The audit measured 1.84x and 2.44x. It costs 5 to 10% (a fifth in the core's final timing) on thin chains, so short columns are skipped.""",
"""KLU has always done this; the port left it out.""", """10 fallbacks at 45 ms were 80% of the mesh's run while everyone optimised a 1.4 ms replay. Count calls before kernels.""", "",
"[[aud|3. The fails]], [[dec|The linear solver|DECISIONS SO3]]", "`sparse_lu/pivot.zig`, `examples/pivoted_factor_pruning.py`")

I('core-SO3b','Resume a fresh factor at the step the replay failed','built','TAKEN','factor','no separate number recorded',
"""Everything the failed replay finished is, bit for bit, what a fresh factor would compute, so pivoting restarts at the failing step.""",
"""Argued in the audit, then built with SO1 and SO3a; each is the oracle of the other.""", """One failing step per factor.""", "",
"""Measure its own share: which steps fail, early or late, on busy circuits.""", "[[aud|3. The fails]], [[dec|The linear solver|DECISIONS SO3]]", "`sparse_lu/resume.zig`")

I('ES-subtree','Subtree-parallel refactor','closed: measured','DISCARDED','factor','2.2x at 16 cores with whole fronts on the mesh (counted)',
"""Independent subtrees of the elimination tree go to different cores; the trunk is pipelined.""",
"""On our thin transients minimum degree's tree is a path: 1,089 levels for 1,094 unknowns, nothing is independent. On the mesh whole fronts stop at 2.2x. A checkpoint of the build was reverted.""",
"""Thin circuits and one mesh. ESpice's own subtree lanes on 38,000-unknown logic scale 1.6 to 2.8x of 8.""", """FIDELITY listed it as missing and its plan counted 3x from it; counting the tree first would have shown a path.""",
"""Real designs under nested dissection have wide trees: include it in ES-N1's test.""", "[[sol|Short answer]], [[plan|Not built, and why]], [[es09|Class 1]]")

I('lin-slot-tape','Flat slot tape for thin factors (W5)','closed: measured','DISCARDED','factor','1.8 to 2.1x KLU, one core (prototype)',
"""Record the scalar replay as a flat list of slots so that a thin column has no per-column overhead.""",
"""It was the plan's answer to 8 to 20 ns a pair. The same prototype showed lanes giving 2.9 to 5.0x, so the tape survives only as SO5's scalar groups.""", "", "",
"""Circuits under 32 unknowns, which SO6 refuses: 0.84 against KLU's 1.61 us at 54.""", "[[sol|S1. Thin factor]], [[fid|3. Ordered work list]]")

I('lin-pointer-reload','Copy slice headers and fix the lane count in the column walk','planned','OPEN','factor','1.22 to 1.24x on three thin patterns, bits equal (measured, variant of the core)',
"""The replay passes structs by pointer, so stores of f64 may alias their slice headers and the compiler reloads them for every pair.""",
"""Ten lines for 1.2x on the scalar thin path, about 1% of `tran_post_2k`. Not found in the plan's items; SO5 takes the largest users.""", "", """Look at the disassembly of the innermost loop of every kernel once.""",
"""Apply when `replay.zig` is next touched.""", "[[aud|3. The fails]]")

I('lin-alignment','64-byte planes, huge pages past L2','planned','OPEN','factor, solve, memory','tiles 1.06 to 1.08x, 8-lane factor 1.06 to 1.34x, solves 1.02 to 1.05x (measured, variant)',
"""Allocate L, U and work planes on cache-line boundaries; ask for 2 MB pages only for planes that leave L2.""",
"""glibc returns blocks 16 bytes past a line, so every 64-byte vector crosses one. Huge pages gave the thin factor of 110,000 unknowns 1.03 to 1.26x and nothing elsewhere.""",
"""A VM without counters.""", "", """Batches make planes W times larger, so both effects grow. Planned with the arenas.""", "[[aud|3. The fails]], [[aud|4. Prefetching]], [[plan|Step 2.]]", "PLAN step 2, step 4")

I('lin-packed-divide','Packed divide and packed triangle around the tile','planned','OPEN','factor','divide 1.07x; supernode runs at one lane 1.12 to 1.18x (measured, variant)',
"""Divide a finished column by its pivot eight entries at a time; run the small triangle in vectors.""",
"""The rectangle is at peak, so what is left is outside it. Bits stay equal.""", "", "", """Together with relaxed supernodes, which move pairs from the triangle into the rectangle.""", "[[aud|3. The fails]], [[plan|Step 4.]]", "PLAN step 4")

I('lin-relaxed-exact','Relaxed supernodes in the exact factor','closed: argued','OPEN','factor','no core number recorded; prototype fronts 0.297 to 0.242 ns a pair (prototype)',
"""Merge small supernodes, storing a few explicit zeros, so that more pairs fall in full tiles.""",
"""ESpice and K12 refused it because `x - 0*u` can flip a signed zero and carries NaN. It was then built and measured, and is not used; the commit says so and gives no number. FIDELITY judged the sign of zero harmless if logged once. The multifrontal prototype gained 1.16x by going from 2,910 to 1,337 supernodes.""",
"""That a changed sign of zero breaks an oracle. The planner's class `rounding` exists for this.""", """Built, measured, and the number was not written down.""",
"""Next: time the mesh replay with `relax.zig` at growth 1.1 and 1.3. Kill under 1.05x.""", "[[es10|3.4 Shortening]], [[dec|Depth: ordering|DECISIONS K12]], [[fid|3. Ordered work list]]", "`sparse_lu/relax.zig` (unused)")

I('ES-dense-small','Dense LU for tiny circuits','closed: measured','DISCARDED','factor','2 to 4 times slower than sparse replay at n of 25 and under (measured in ESpice)',
"""Skip the index work and factor the whole small matrix densely.""", """Circuit matrices of 25 unknowns are still 80% zeros, so the arithmetic grows faster than the overhead shrinks.""",
"""One matrix, AVX2. In a batch both forms run one entry a vector, so the ratio is the pair count and sparse still wins.""", "", """None at these fills.""", "[[es07|Closed in this codebase]]", "`dense_lu.zig` stays as a pin")

I('lin-codegen','Generated straight-line solver per circuit','closed: argued','OPEN: re-judge','factor, set-up','saves 0.2 ms, costs 0.4 s of compilation (counted)',
"""Emit machine code for one circuit's factor and solve, with every position a constant.""",
"""Published results reach parity with KLU at 77 unknowns and lose at 125, on an unpivoted solver that went unstable. The plan closed it by set-up cost on the thirteen cases.""",
"""Runs of milliseconds. A Monte Carlo of a day or a card kernel compiled once repays 0.4 s easily, and the SO5 tape is already half of it.""", """Closed for short runs, not in general.""",
"""Only above about 10,000 refactors per topology, or for a card, where index bytes are what binds. Kill if the tape's index loads are under 15% of the time.""", "[[plan|Not built, and why]], [[es07|Published numbers]]")

I('ES-C8','Reorder when pivots drift off the diagonal','closed: argued','OPEN','factor','operating point 42.2 to 30.3 s wall on `logic_bsim4_10k` (measured in ESpice)',
"""When a pivoted factor fills past 1.3 times the ordering's count, order again with the chosen pivots on the diagonal and factor once more.""",
"""During a continuation ladder threshold pivoting left the order and one factor went from 156 M to 2,185 M pairs. ESpice built it, saw 1.4x on one deck and never finished the verdict. Our core has no fill cap and no reorder (K6 lists both as left out).""",
"""A cold ladder. The torn start and the wave order avoid most ladders now.""", """Left out on the ground that none is needed for a correct factor.""",
"""Next: log pairs of every fallback against the ordering's count on the busy set's operating points. Build if any exceeds 2x.""", "[[es04|C8 The operating point]], [[es18|Verdicts]], [[dec|The sparse LU|DECISIONS K6]]")

I('ES-N9','Pivoted full factors on every core','closed: argued','DISCARDED','factor','none',
"""Run independent subtrees of a fresh pivoted factor in parallel.""", """ESpice postponed it until C8 had cut the number of such factors and then deleted the switch unbuilt. Pruning, resume and better starts have since cut ours to none on twelve of thirteen cases.""",
"""A ladder of tens of full factors.""", "", """A large design whose first factor takes seconds: then the subtree plan of ES-N1 serves both.""", "[[es09|N9 The operating point]], [[es18|Unbuilt levers]]")

I('ES-BTF','Block triangular form kept through the factor','closed: measured','OPEN: re-judge','factor','every post-layout deck is one block of n-1 columns (counted in ESpice)',
"""Tarjan's strongly connected blocks, factored one by one, off-diagonal blocks only multiplied.""", """Supplies and coupling tie the whole circuit together. ASIC_100k: one block holds 99.5% of the unknowns.""",
"""Full Jacobians with supply unknowns.""", """The same census is false of a *preconditioner*: with mesh and gate capacitors removed the blocks have 92 unknowns at most (N3).""",
"""Source elimination removes the supply nodes of an ideal-rail pre-layout circuit. Count the blocks again after it: a one-way logic chain without coupling could then be thousands of small blocks, which is lane work.""", "[[es07|Closed in this codebase]], [[net|4. Orderings]]")

I('lin-levels-host','Level-scheduled refactor over threads','closed: measured','DISCARDED','factor','1.3 to 2.1x bound at 8 threads (measured in ESpice)',
"""Fork and join once per level of the elimination order.""", """Superseded there by subtree lanes; Basker measures barriers at 11% of time against 2.3% for flags.""", """Barriers of tens of microseconds. At 0.9 us and 11 levels (SO5) one fork a level is thinkable from about 50,000 unknowns.""", "",
"""As r5-S2.""", "[[es07|Closed in this codebase]], [[sol|2. What the published solvers do]]")

I('lin-glu','Right-looking updates with float atomics (GLU)','closed: measured','DISCARDED','factor','Newton did not converge (measured in ESpice)',
"""Push each column's update into later columns from many threads at once.""", """Sums arrive in a different order every run, so bytes differ between runs and the stamp was not reproducible enough for Newton.""", """A card. No change of cost repairs it.""", "", """None: the determinism rule stands.""", "[[es07|Closed in this codebase]], [[es10|4. The bitwise rule]]")

I('lin-reciprocal','Reciprocal or Markstein pivots','closed: measured','DISCARDED','factor','reciprocal 12% faster but not bitwise; Markstein bitwise but 5 to 7% slower (measured in ESpice, card)',
"""Multiply by one stored reciprocal instead of dividing each entry.""", """The first breaks the byte rule, the second costs more than it saves.""", """Bits tied to a host that divides. SO5 has its own bits already and multiplies by the reciprocal.""", "",
"""Decide together with ES-N2: if all fixtures move once for FMA, take the reciprocal in the same step.""", "[[es07|Closed in this codebase]], [[es10|4. The bitwise rule]]")

I('lin-hylu','Kernel chosen per supernode from symbolic counts (HYLU)','never tested','OPEN','factor','2.36 to 2.90x over PARDISO at repeated factors (published, not split for circuits)',
"""Row by row, supernode by row and supernode by supernode kernels, picked per block.""", """We pick one path per factor: tiles when `tile.pays`, else runs or columns. Tiles already fall back to runs outside themselves, so most of this is taken; extracted designs, with half their work in wide fronts and thousands of thin columns, are where a mix would show.""", "", "",
"""Next: time per class of column on a real pattern. Kill if thin columns are under 10% of the time.""", "[[sol|2. What the published solvers do]], [[es10|3.1 Circuit-matrix LU]]")

I('lin-symbolic-large','Cheaper symbolic step on large designs','never tested','OPEN','set-up','16.9 s and 26.2 s under minimum degree at 73k and 126k unknowns (measured in core, unpublished log)',
"""The symbolic step lays the factor out entry by entry with a depth-first walk; its cost follows the pairs, about three refactor pairs each.""",
"""An unreported log of the ordering builder shows the walk at 26 s on `housekeeping`, where the nested dissection ordering itself takes 1.1 s. That is before symmetric pruning, which halves it (1.84x to 2.47x). An elimination-tree symbolic step needs time in proportion to nnz(L), 26 M entries here: well under a second.""",
"""Circuits of 4,000 unknowns, where it is 0.6 to 7 ms.""", """The log was never entered in BENCH. It is copied beside this file.""",
"""Next: column counts and structure from the elimination tree of A + A^T (as round 4's `symb.c` does in 0.1 s), with the walk kept as oracle. Kill if the pruned walk is under two refactors.""",
"[log](ordering-counts-linear.tsv), [[aud|3. The fails]], [[big|1.3 Counting]]", "`sparse_lu/symbolic.zig`")

I('core-K6','ESpice\'s remaining factor safeguards','closed: argued','OPEN','factor','none recorded',
"""Row-scaled second-chance pivots, fabricated pivots for void unknowns, a cap on fill after re-pivoting, and a probe of the solve after a replay.""",
"""Left out because none is needed for a correct factor. Two of them carry accuracy numbers of their own, which the owner's rule keeps out; the fill cap and the scaled pivot do not.""", """Well-posed circuits.""", """A list of omissions with one shared reason hides the ones that matter.""",
"""Floating nodes and badly scaled decks: run ESpice's singular and near-singular corpus decks through the core.""", "[[dec|The sparse LU|DECISIONS K6]]")

I('ONV','Refactor through a work buffer, never inside the zeroed L+U','built','TAKEN','none','0 to 2% at 1,094 unknowns, 10% at 54 (measured, prototype)',
"""Values are gathered into a small per-worker buffer, eliminated there and only finished entries stored.""", """US 9,170,836 (NVIDIA, shown as active) claims refactoring by writing the permuted matrix into the zeroed pattern of the earlier factor and eliminating in place, with a SIMD claim. The lane prototype did exactly that. The buffer avoids that intermediate matrix at almost no cost. Not legal advice.""",
"""Only one claim set was read. US 9,449,129's text was never fetched.""", """The patent was found after the prototype, by the author's own search.""", """Read 9,449,129.""",
"[[sol|7. Patents]], [[chk|2. Solver S1]], [[dec|The linear solver|DECISIONS O-NV]], [[plan|Binding rules]]", "`sparse_lu/tile.zig`, branch `factor` `lanes.zig`")

I('lin-learned-order','Learned orderings and preconditioners','closed: argued','DISCARDED','factor','0 to 13.6% less fill than minimum degree on graphs of at most 100 vertices (published)',
"""A neural network proposes the elimination order (ReFill) or a flexible preconditioner (Chen 2024, trained per matrix).""", """The published evidence stops at toy sizes, has no comparison with nested dissection visible, and trains per matrix.""", "", "",
"""A thick pattern solved a million times. Trying seeds (`lin-many-orderings`) is the cheap version.""", "[[cf|3. Leads examined]]")
