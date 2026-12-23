section('06c-linear-solver-reuse-solve-sweeps.md', 'the linear solver: reusing factors, solving, batches, prefetch', """
Conventions as in [06a](06a-linear-solver-factor.md). The question that decides most entries here is the ratio of one factor to one solve: about 1.3 on thin
circuits, 6 on the bench mesh, 93 to 555 on extracted designs ([[big|2. Larger designs]]). Most discards were judged at the first ratio.""")

I('ES-partial','Partial refactor by the elimination-tree path (r5-S8, KLU\'s partial refactor)','closed: measured','OPEN: re-judge','factor','99.2 to 100% of the pairs are redone (counted, ESpice and ngspice matrices)',
"""Refactor only the columns that a changed entry of A can reach.""",
"""Bitwise it saves nothing: the step size scales every capacitance and one changed column near the leaves reaches the trunk. ngspice's own matrices show 17 to 96% of A's columns changing at all, while only 0 to 24% move by more than 1e-6 and 0 to 9% by more than 1e-3.""",
"""Exact reuse, one matrix. Replay makes skipped devices contribute the *same bits*, so at an unchanged step far fewer entries change than when this was counted: `tran_post_200` redoes 0.1% of its pairs at a 1e-3 threshold.""",
"""The census counted changes made by re-evaluating quiet devices. Replay removes those, so the census is out of date.""",
"""Re-count with replay in the loop: share of pairs reached from devices re-evaluated in this iteration, step unchanged. Reopen under 30%. It competes with lanes, where one changed row redoes eight.""",
"[[sol|3. How much changes]], [[es07|Closed in this codebase]], [[chk|7. Interactions]]")

I('r5-S9','Constant columns first, refactor only the device part','closed: measured','OPEN: re-judge','factor','58% of 3,762 pairs redone, twice the plain tree\'s work (counted)',
"""Order the wire unknowns first so that their part of the factor never changes at a fixed step, and redo only the device block.""",
"""On thin chains the forced order fills more than it saves; on the mesh it costs 7.6 times more pairs.""",
"""One circuit, one factor at a time. In a batch at one step size the wire part is *shared by every lane*: factored once, stored once, and each lane pays only its device block.""",
"""Judged by work per matrix, where its virtue is work shared between matrices.""",
"""Discarded for one circuit; open for batches of one step size (sweeps, samples, corners; a window only while the step is constant). Next: count shared and per-lane pairs on `housekeeping` with device terminals ordered last. Kill if the per-lane part exceeds 30% of nested dissection's pairs.""",
"[[sol|1. Candidates]]")

I('r5-S10','Low-rank update of a factor (Woodbury, row modification)','closed: measured','DISCARDED','factor','rank 355 at 0.28 ms a solve against a 1.7 ms factor (counted)',
"""Correct the solution for the few device rows that moved instead of refactoring.""",
"""On the mesh 9% of the columns move by over 1e-3. ESpice and round 1 agree from the other side: GMRES on the stale factor does the same in at most rank plus one iterations without bookkeeping.""",
"""Cold Newton iterations. With replay late iterations move few devices.""", "",
"""Rank under a tenth of the factor-to-solve ratio: under 10 to 50 devices on an extracted design. Better served by stale-factor Krylov.""", "[[sol|1. Candidates]], [[r1|D. Considered]]")

I('ES-chord','Modified (chord) Newton on a held factor','closed: measured','DISCARDED','factor','0.55 to 0.97x cost on factor-heavy decks, 1.06 to 1.54x on active ones; iterations up 22 to 80% (measured in ESpice)',
"""Keep one factor for several iterations or steps and accept linear convergence.""",
"""It failed nine oracle decks because it also published a different iterate. Round 5 looked again without that change (r5-S11): the last step's factor misses Newton's step by 16 tolerances (post-layout) to 160 (chains) at the 90th percentile.""",
"""The factor was 12% of an iteration. With evaluation at 76 ns and extracted designs the factor is nearly everything, and each extra iteration now costs milliseconds, not hundreds.""",
"""One experiment changed the convergence rate, the acceptance test and the published point at once, so the 0.55x was thrown away with the failures.""",
"""See `lin-stale-krylov`, which keeps Newton's convergence.""", "[[es07|Closed in this codebase]], [[sol|1. Candidates]]")

I('lin-stale-krylov','GMRES preconditioned by a stale factor','closed: measured','OPEN: re-judge','factor','3.05 to 7.61x over SPICE3 (published, no replay in the baseline); 5 to 8 iterations at a 9% step change, 9, 22 and 46 after 1, 5 and 100% of cells switch (counted, synthetic)',
"""Keep the whole matrix's factor from an earlier iteration, step or lane, and solve the exact new Jacobian with it as preconditioner.""",
"""ESpice closed it because a plain refactor cost less on 12 of 13 decks, and wrote the bar: it pays when a factor costs more than about 10 solves, or when pairs over nnz(L+U) exceed 2g + 4. Round 4 then measured 93 to 555 on six real designs, so the bar is met by a factor of ten, and round 4's effort went to N2 instead. Nobody has run the plain stale factor on real structure.""",
"""Thin decks. In a window or a sweep one factor can serve all W lanes: a shared factor solved for 64 right-hand sides ran 7 to 15 times faster than 64 copies in our core.""",
"""The reopen bar was met in round 4, noted, and not acted on. N2 needs a supply mesh; this needs nothing.""",
"""Next: `housekeeping` and RAM128 with 1, 5 and 20% of the devices re-valued, factor from the unchanged state; count g. Then the same with one factor for 16 step sizes. Kill if median g exceeds 40. Cheap, no new structure needed, and the fallback already exists.""",
"[[es07|Closed in this codebase]], [[big|2. Larger designs]], [[r1|E. Experiments]], [[r1|D. Considered]], [[bench|15.2]]", "`gmres.zig` and `cache.zig` hold the parts")

I('lin-shared-factor','One nominal factor for a whole batch (A4\'s solver side)','pinned only','OPEN: re-judge','factor, memory','one factor over 64 right-hand sides 7 to 15x faster than one copy a lane (measured in core)',
"""All lanes iterate with one factor: x_i minus J0 inverse times F(x_i). Memory is one factor plus M vectors.""",
"""Built for Monte Carlo (B4) and reachable only by a pin. A toy at DC contracts at 0.014 an iteration; a lane that switches region leaves the basin, and then J0 becomes its GMRES preconditioner.""",
"""Mismatch lanes at DC. For time steps of a window the Jacobians differ by what switched in between.""", """Kept in the ensemble corner though it is a property of a *batch*.""",
"""Next: contraction of one factor over 16 consecutive steps of a busy circuit, chord first, then GMRES on it. Kill if over a quarter of the steps need their own factor.""",
"[[r2|A4. Shared-factor]], [[r1|A4. Shared-factor]], [[bench|15.2]], [[dec|Depth: ordering|DECISIONS K16]]", "`estimate/`, `operating_point.Batch.chord`")

I('ES-C2','Confirming solve on the held factor, values-only last iteration (r5-S7)','owner ruled out','OPEN: re-judge','factor, evaluations','factors x0.52 to 0.72, evaluation x0.81 to 0.90 (counted on ngspice\'s iterates)',
"""The last Newton iteration only confirms. Solve it on the previous factor, with currents evaluated but no derivatives, and accept if the step is inside tolerance with a rate test.""",
"""ESpice's owner rejected it: the corpus stayed clean only with an extra bound at 1e-6 of the Newton tolerance, since an operating point 1.6e-6 of a tolerance away became 60 current tolerances at the first tiny step. Round 5 found the held step within 0.041 of a tolerance in all 231 transient calls, and one accepted DC step 3 tolerances off when the previous update was over 1,000 tolerances, so a gate is needed, which is an accuracy number of our own.""",
"""Evaluation at 900 ns, where values-only (0.6 of a full evaluation) was the prize. At 76 ns the prize on small circuits is gone. What is left is half of the *factors*, worth nothing on thin circuits and nearly half the run on extracted ones.""",
"""The price of an idea can move from one region to another while its verdict stays put.""",
"""Owner's decision for thick factors only, with full evaluation kept: accept on the held factor, restore the published point as ngspice does. Kill if any accepted point changes on the busy set.""",
"[[es04|C2 The confirming solve]], [[sol|S7. Values-only]], [[a3|(f) The owner's ruling]], [[plan|Not built, and why]]")

I('ES-C3','Linear circuits: one confirm per factor','never tested','OPEN','solve, iterations','1.37x (skip the solve) to about 2x (skip the iteration) on the Newton loop (estimate, ESpice)',
"""With every stamp independent of x, the second iteration must return the first one's x, so skip its solve, then the whole iteration.""",
"""It is an exact lever by argument. ESpice built it and never took its deciding timing. The audit of round 3 warns twice that "one-solve linear steps" being closed as unsound is another idea. Our core caches the factor of a device-free circuit (K15) but nothing says it skips the second iteration.""",
"""Fully linear circuits: extracted nets, supply grids, filters.""", """Nearly closed twice by its name.""",
"""Next: count solves a step on a device-free transient in our core. If two, skip one and require identical bytes.""",
"[[es04|C3 Linear circuits]], [[a3|5.5 Corrections]], [[es18|Verdicts]], [[src|2.3 03-rspice]]")

I('core-K15','Exact factor cache keyed by topology, block and step size','built','TAKEN','factor','no refactor while the step holds, device-free circuits (measured in core by counts)',
"""A block whose values depend only on G + alpha C is refactored when alpha changes, compared bit for bit.""",
"""The only sound exact reuse found. It serves circuits without devices and N2's mesh block. ESpice's time grid moves the step often, and snapping steps to a ladder was refused because it moves the grid.""",
"""One step size at a time. A batch with several steps keeps one entry a lane.""", "", """Keep the last two or three keys: a rejected step returns to an old alpha. Count hits first.""", "[[dec|Depth: ordering|DECISIONS K15]], [[r1|D. Considered]]", "`linear/cache.zig`")

I('ES-C5','Triangular solve over supernodes and threads','closed: measured','DISCARDED','solve','1.1x to 4.2x slower in every form (measured in ESpice)',
"""Dense supernode solve, subtree lanes, host threads.""",
"""With one right-hand side a solve moves 12 bytes a pair against 8 for a dense panel, so 1.5x is the ceiling, and starting eight lanes cost as much as the solve. ESpice's page ends: several right-hand sides on one factor would be a different lever.""",
"""28 task launches of about 20 us. At 0.9 us a barrier the start-up cost is gone, but the byte ceiling stays and the bench mesh solve is 0.23 ms.""", "",
"""Extracted designs: nnz(L+U) of 1e7 to 1e8 makes a solve 20 to 200 ms, and CKTSO reports 2.3x at 16 threads. Test with ES-N1.""", "[[es04|C5 Solve and update]], [[sol|1. Candidates]]")

I('r5-S13','Parallel triangular solve of one mesh factor','closed: argued','DISCARDED','solve','3.2x at 16 cores with about 80 tasks (counted)',
"""Collapse subtrees into about 80 tasks and pipeline the rest.""", """Tied to r5-S5, which failed on real cores; one task a supernode loses below 16 cores.""", """A 0.28 ms solve.""", "", """As ES-C5.""", "[[sol|1. Candidates]]")

I('core-K16','Inverted pivot blocks on the host','pinned only','DISCARDED','solve','0.35 to 0.89x of replay (measured in core)',
"""Invert each amalgamated diagonal block once a factor; a sweep is then one dense product a block, level by level.""",
"""Levels fall from 1,691 to 301, and one core does not care about levels: the inverse adds entries and the inversion must be paid.""", """One core. For a card see X1 in 06d.""", "", """None on a host with up to 16 cores.""", "[[bench|15.2]], [[dec|Depth: ordering|DECISIONS K16]]", "`solve_forms.zig`")

I('L1','Partitioned inverse (products only)','pinned only','DISCARDED','solve','1.12x at 64 right-hand sides on the thin ring, less elsewhere (measured in core)',
"""Write the inverse of L as a product of a few sparse factors with no fill (Alvarado and Schreiber), so a sweep is a few sparse products.""",
"""In the order the symbolic step fixed, greedy grouping gives 12,868 factors against 1,691 levels, so its depth advantage never appears; the small gain is the reciprocal in place of a division.""",
"""That the published 16x cut in dependent steps carries over. It is for structural matrices with a reordering inside the topological order, which was not ported.""",
"""Half a method was ported and the whole method judged by it.""",
"""Next: greedy grouping with the reordering, counts only. Kill if factors stay above a tenth of the levels. Of interest for cards and shared-factor batches only.""",
"[[dec|Depth: ordering|DECISIONS K17]], [[a3|(a) Post-layout depth]], [[es10|3.3 Triangular solve]]", "`solve_forms.zig`")

I('lin-w64','64 lanes a vector over a wide batch','planned','TAKEN','factor, solve','2.5x to 5.9x on what leaves L2 (measured, variant of the core)',
"""Walk the structure once with all 64 lanes of an entry innermost, instead of eight passes of 8 lanes.""",
"""The planes store the lanes of one entry side by side, so a pass of 8 lanes touches one cache line in eight and streams the whole factor eight times. Same body, 64 wide: complex factor 36.2 to 8.4 us a lane, real solve 202 to 34. It is the cheapest large gain for the batch case, and AC has it only through its 64-lane segments.""",
"""64 lanes at once. A window of 8 or 16 steps fits one or two vectors and gains nothing from it.""",
"""The layout was right and the loop order threw it away: the batch layout and the batch loop must be chosen together.""",
"""Block steps as well as lanes, so that L2 holds the live part. Kill line in the plan: the width suite.""", "[[aud|3. The fails]], [[plan|Step 4.]]", "PLAN step 4; `examples/batch_one_pattern.zig`")

I('ES-lanelu','LaneLu, eight factors in lanes','closed: measured','TAKEN','factor','ESpice: instructions -22%, wall 3 to 7%; core: 1.9 to 6x by lane count and layout (measured)',
"""One pattern, W value sets, one vector per entry.""",
"""ESpice closed it with the condition "AVX-512". Our core is built on it, with lanes adjacent; it is the normal path of every sweep.""", """AVX2, four lanes a vector, scalar tails.""", """The reopen condition was written down, and it paid.""", """See `lin-w64`.""", "[[es07|Closed in this codebase]], [[bott|3. The questions]]", "`sparse_lu/replay.zig`")

I('r5-S3','AC as one kernel: fill, factor and solve fused','planned','TAKEN','factor, solve','0.83 us a frequency, 8x KLU, one core (prototype)',
"""Eight frequencies a vector, real and imaginary parts split, one pivot order, G + jwC filled inside the replay, growth folded into a maximum that is tested at the end.""",
"""At 100 stages the matrix is 99 complex pairs: nothing is left but overhead between kernels, so fusing them is the gain. Worst error 5.1e-16 of the largest entry.""",
"""One operating point and a pivot order valid at every frequency.""", "", """Kill over 1.5 us a frequency in the core. The same kernel serves any shifted family G + sC: harmonic balance blocks, rational windows (X6), ParaDiag.""", "[[sol|S3. AC]], [[plan|Step 4.]]", "PLAN step 4; `examples/ac_lanes.c`")

I('core-ac64','AC frequencies in segments of 64 on the workers','built','TAKEN','factor, solve','fill, factor and solve stay in cache; 39 + 25 us a frequency at 1,000 transistors (measured in core)',
"""Each worker takes 64 frequencies through fill, factor and solve before the next 64.""", """Planes for all frequencies at once left cache and cost page faults. Noise and S-parameters never got it and pay 94 + 39 and 93 + 78 us.""", "", """Fixed in one analysis and not in its siblings.""",
"""Give noise, S-parameters and sensitivity the same driver (planned).""", "[[aud|3. The fails]], [[plan|Step 4.]]", "`analysis/ac.zig`; PLAN step 4")

I('lin-noise-output','Noise output inside the segment, frequencies as lanes','planned','TAKEN','solve, memory','output is 43 to 49% of the sweep, page faults 37% (measured in core)',
"""Compute each source's contribution while the segment's adjoint is in cache, one source at a time over frequencies.""", """Today the loop is scalar and strides a line per source, over planes of all frequencies: 115,500 page faults at 1.3 us.""", "", "", """Kill under 1.5x on `amp_1k`.""", "[[aud|3. The fails]]", "PLAN step 4")

I('lin-shooting-lanes','Shooting carries sensitivity columns as lanes','planned','TAKEN','solve','2.5 to 3.4x a right-hand side (bound, measured)',
"""Solve all columns of the monodromy update on one factor at once.""", """`flow.carry` calls the one-lane solve n times a step, 61% of a 100-stage run, although a shared-factor solve exists. DC sensitivity has the same fault.""", "", "", """Matrix-free shooting replaces it on larger circuits.""", "[[aud|3. The fails]]", "PLAN step 4")

I('lin-hb-tables','Harmonic transforms as packed tables','planned','TAKEN','solve','9.3x at 17 samples, 13.8x at 65, bits equal (measured, variant)',
"""Precompute the cosines and take harmonics as lanes, sums in sample order.""", """The scalar loop does an integer remainder per term and runs at one flop a cycle; transforms are about 60% of the solve region.""", """Small sample counts; an FFT wins later but changes bits.""", "", """An FFT above about 256 samples.""", "[[aud|3. The fails]]", "PLAN step 4")

I('lin-dense8','Dense kernels eight wide','planned','TAKEN','solve','2.1x, bits equal (measured, variant)',
"""`solveDense` and the pole-zero QR update rows in vectors.""", """Zig 0.17.1 leaves every plain loop over f64 scalar, so each must be written in vector types.""", "", """The same cause sits behind most SIMD failures of the audit.""", """Sparse shift-invert replaces the dense path above 200 unknowns.""", "[[aud|3. The fails]]", "PLAN step 4")

I('lin-apply-lanes','Sparse product with lanes innermost','planned','OPEN','solve','2.5x at 17 lanes, 4.5x at 64, bits equal (measured, variant)',
"""`apply` makes one pass per lane group, as the replay did.""", """Every Krylov step of a batch calls it. Not named in the plan's step 4, which lists the replay only.""", "", """Found beside the replay fault, then not carried into the plan.""", """Do it with `lin-w64`.""", "[[aud|3. The fails]]", "`linear/apply.zig`")

I('r5-S15','Software prefetch in factor and solve','closed: measured','DISCARDED','factor, solve','0.57 to 1.10x (measured, three independent sets)',
"""Load the next source column's head, or target entries some way ahead.""",
"""L and its indices are read in sequence, which hardware follows, and the random target is a 0.6 MB work vector inside L2. A prefetch per pair costs more than the pair (0.57x). The one gain, 1.10x, is the lane tape past L2, about 200,000 unknowns. No published solver prefetches on a CPU. A first unpaired run showed 1.35x; it was machine load.""",
"""A VM whose 504 MB shared L3 hides memory. Zen 4 was not tried. A 64-lane walk over a factor in memory has another access pattern.""",
"""Pair and rotate the runs. The remedy for a cache grabbing the wrong bytes was layout every time: lanes innermost gave 2 to 6x where prefetch gave nothing.""",
"""Re-time on real cores after `lin-w64`, tile target rows only.""", "[[sol|4. Prefetch]], [[aud|4. Prefetching]], [[plan|Not built, and why]]")

I('r5-S12','Rational Krylov, model reduction or recycling for AC','closed: argued','OPEN','solve','nothing left to save at 100 stages: 0.1 of 2 ms (modelled)',
"""Solve a few frequencies and interpolate the rest in a Krylov space.""",
"""Closed on the bench's AC cases. An extracted design inverts the sum: a complex refactor of `housekeeping` is about 3e10 real pairs, seconds a point, a thousand points a sweep, while the reduced model would need tens of factors.""",
"""Circuits of 100 to 1,000 transistors.""", """A verdict for the thirteen cases written as a verdict for the method.""",
"""Next: two-sided rational Krylov on a round 4 pattern, error against direct solves at 1,000 points. Kill if more than 100 shifts are needed for 1e-6.""", "[[sol|1. Candidates]]")

I('lin-recycle','Krylov subspace recycling (GCRO-DR) and block GMRES','never tested','OPEN','solve','none',
"""Carry a few harmonic Ritz vectors from one linear solve to the next, or solve several right-hand sides in one space.""",
"""ESpice's `main` has `gcrodr.zig`, 638 lines, and no report says what it measured. The teaching collection quotes up to 40x from recycling across frequencies for periodic AC. N2 needs 17 to 42 vectors a solve on real designs and solves nearly the same system several times a step.""", "", """A working module nobody asked about.""",
"""Next: N2 on two consecutive iterates of RAM128, 10 recycled vectors. Kill under 1.3x fewer iterations.""", "[[src|3. Porting map]], [[big|4.3 N2 and B1]], [collection A09](sources/collection/analyses/09-periodic-small-signal-pac-pnoise.md)")

I('ES-jfnk','Jacobian-free Newton-Krylov','closed: measured','DISCARDED','assembly, factor','slower on every fixture (measured in ESpice)',
"""Replace the assembled Jacobian by differences of residuals.""", """Each Krylov step costs a full evaluation, and circuits need a strong preconditioner, which needs the matrix.""", """Evaluation near 1 us. At 76 ns the ratio improves twelvefold, but derivatives come almost free with the values.""", "", """Only inside shooting, where the matrix is dense.""", "[[es07|Closed in this codebase]]")

I('lin-f32-host','Single-precision factor of the whole matrix with refinement','closed: measured','DISCARDED','factor','lost 2 to 32% on every deck (measured in ESpice)',
"""Factor in f32, correct with f64 residuals.""",
"""An index is 4 bytes, so halving values saves 4 of 12; 2.2 refinement steps a solve ate it. ESpice also counts its guard as an accuracy number of its own.""",
"""The indexed column walk, thin decks. In the tile, values are all the traffic and f32 doubles the vector width.""", "",
"""Only for thick exact fallbacks of a torn solver: time an f32 tile on the mesh. Kill if factor plus two refinements exceed 0.7 of the f64 factor.""", "[[es07|Closed in this codebase]], [[r2|C.1 Techniques]]")

I('lin-compressed','Compressed Krylov basis, adaptive-precision block Jacobi, lossy factor compression','never tested','OPEN','memory','basis storage: up to 1.5x on a V100; lossy factor compression about 2x bytes on two circuit matrices (published)',
"""Store vectors or factor values in fewer bits, compute in f64.""", """Listed in round 2 and round 4 as belonging to another lane, and never picked up. N2's basis is small beside its factors, so only factor compression could matter.""", "", """Passed between lanes until nobody held it.""", """Next: bits needed per L entry of N2's cell factor when used as preconditioner; f32 already halves it. Kill if f16 costs over 2 extra iterations.""", "[[r2|C.1 Techniques]], [[cf2|6. Notes outside]]")

I('lin-batch-gmres','Batched GMRES over many small systems','closed: argued','DISCARDED','solve','0.51x of dense batched LU on a V100 (published)',
"""One iterative solver over 20,000 independent systems.""", """Batched direct is twice as fast where memory allows, and circuit blocks precondition badly.""", "", "", """Lanes sharing one preconditioner factor (`lin-shared-factor`).""", "[[es07|Published numbers]]")

I('ES-silca','Successive variable chord (SILCA)','never tested','OPEN','factor','80x less LU cost, 20x total over SPICE3 (published, abstract)',
"""Freeze device conductances over ranges of voltage so that the matrix takes few distinct values and factors repeat.""",
"""Known to ESpice from an abstract, with a competitor's remark about stability. It is the piecewise version of chord Newton: its value is not fewer iterations but factors that *repeat*, and in a batch many lanes would then hold the same factor.""",
"""SPICE3 without replay.""", "", """Next: quantise conductances to steps of 10% on recorded iterates; count distinct matrices per block and iterations. Kill if iterations rise over 1.5x.""", "[[es07|Published numbers]]")

I('ES-bbd','Bordered block diagonal form with block bypass','never tested','OPEN','factor','up to two orders over KLU (published, abstract; Infineon)',
"""Cut the circuit into blocks joined by a border; factor blocks alone, skip blocks that did not change, then a small dense border.""",
"""ESpice ships a 461-line `bbd.zig` engine beside its flat factor, with a switch to turn it off, and these notes hold no measurement of either against the other. Block bypass is a partial refactor that works by construction, because a block's change reaches only the border. Large designs are hierarchies of repeated blocks, so equal blocks are also a batch of one pattern.""",
"""Whole-matrix orderings with one trunk.""", """A shipped engine, published orders of magnitude, no recorded comparison, and only a file name in the brief.""",
"""Next: RAM256 (rows of equal columns) and `caravel_core`: border size and pairs under a 64-way cut by METIS, share of blocks unchanged between iterations with replay. Kill if border pairs exceed 30% of nested dissection's.""", "[[es07|Published numbers]], [[src|3. Porting map]]")

I('OBA','No pre-summed matrix of skipped devices','owner ruled out','DISCARDED','assembly','none',
"""Summing the conductances of quiet devices once and adding the sum.""", """US 10,002,217; the owner's binding rule. Skipped devices' stamps are read from their own cells.""", "", "", """None: a rule.""", "[[dec|The linear solver|DECISIONS O-BA]], [[plan|Binding rules]]")

I('lin-pz-sparse','Sparse shift-invert for pole-zero','planned','TAKEN','set-up','none yet; dense path refused above 200 unknowns (core)',
"""Arnoldi on (G + sigma C) inverse C with the sparse factor.""", """The dense QR is 75% of a 10 ms run at 100 stages and grows with the cube.""", "", """`pz` also failed at three stages because poles and zeros shared one singularity test.""", """Check against the dense path under 200 unknowns.""", "[[aud|0. Bugs]], [[plan|Step 5.]]", "PLAN step 5")

I('lin-anderson','Anderson mixing as Newton\'s fallback','closed: measured','DISCARDED','iterations','more instructions than a refactor on 12 of 13 decks (measured in ESpice)',
"""Combine past iterates instead of refactoring.""", """Judged together with stale-factor GMRES at a factor of 12% of an iteration.""", """A cheap factor.""", "", """With `lin-stale-krylov` GMRES is the stronger form on the same data; no separate test.""", "[[es07|Closed in this codebase]]")
