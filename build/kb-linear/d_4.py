section('07-large-and-post-layout.md', 'large and post-layout circuits', """
Reasoning behind [the topic file](../07-large-and-post-layout.md). Conventions as in [06a](06a-linear-solver-factor.md). "Real designs" are sky130 blocks of 4,000 to
795,000 unknowns with extracted wires and *synthetic* device conductances ([[big|1.1 What is real]]). Iteration counts rest on those synthetic
values; fill, depth and fronts do not. Gains are counts of multiply-adds unless a time is given: our two timed cases gave back a third to a half of the counted gain.""")

I('ND','Nested dissection for thick blocks (registered item 1)','built','TAKEN','factor','0.38 to 0.55 of AMD\'s pairs on six designs of 73k to 795k unknowns with METIS (counted); ours 0.57, 0.61, 0.70 of minimum degree\'s on three (counted in core)',
"""Split the graph by a small separator, order the halves first and the separator last, recursively, with minimum degree on leaves of about 120.""",
"""It halves the pairs on every thick real matrix and its advantage grows with size (0.55 at 73k, 0.38 at 795k), while cutting column depth to 0.29 to 0.79 of minimum degree's. It loses on thin circuits (1.5 to 1.95x more) and on our 3,940-unknown mesh (1.27x). So it is admitted by counting both orders on the matched pattern and weighing pairs saved times refactors against its own cost. The first port gave 1.03 to 1.40x minimum degree's pairs and would have refuted the idea; the present one follows METIS 5: compression, heavy-edge matching with two-hop pairs, several grown bisections, two-sided node refinement.""",
"""Extracted designs. The remaining gap to METIS is 3%, 15% and 26% on `mgmt_protect`, `housekeeping` and RAM128.""",
"""A weak port of a good method looks like a bad method. The oracle now is METIS's own count.""",
"""RAM128: try more initial separators and seeds (`lin-many-orderings`). Admission should also weigh depth once a factor runs on many cores.""",
"[[net|4. Orderings]], [[big|2. Larger designs]], [[fid|1. The fidelity table]], [log](ordering-counts-linear.tsv)", "`sparse_lu/nested_dissection/`, `run/admission.zig`, `plan/ordering.zig`, `tests/orderings.zig`")

I('ES-ND-level','Level-structure nested dissection','closed: measured','DISCARDED','factor','116x fill against 2.6x for AMD (measured in ESpice); 5.7x in our first port',
"""Bisect by breadth-first levels from a far node.""", """A level of a circuit graph is a poor separator: supplies make everything near. A multilevel partitioner was the written reopen condition, and it is what ND is.""", "", "", """None.""", "[[es07|Closed in this codebase]], [[dec|Depth: ordering|DECISIONS K14]]")

I('A1','Rail-torn block-triangular Krylov (A1, B1)','closed: measured','DISCARDED','factor','1.3 to 2.2x on real designs, against 15 to 48x on synthetic ones (counted)',
"""Move the supply meshes into their own block, factor the thin rest each iteration, factor the mesh once, and let GMRES on the exact Jacobian repair the cut.""",
"""Two rounds of synthetic decks said the supply mesh makes post-layout matrices thick. On real extraction the wires do: wire-interior pivots hold 59 to 82% of the pairs, coupling capacitors outnumber resistors three to one, and with the mesh torn out the rest still costs 0.35 to 0.67 of the whole. It fails its own fill test on six of six designs.""",
"""A generator whose cells are 5 by 5 blocks and whose first baseline was the wrong ordering (COLAMD), which alone doubled the gain.""",
"""One real extracted netlist was worth more than two rounds of synthetic ones; get real structure first.""",
"""Superseded by N2, which adds the missing half.""", "[[net|5. B1's kill test]], [[big|4.3 N2 and B1]], [[r2|A1. Rail-torn]], [[a3|(b) B1 on real designs]]")

I('N2','Torn Krylov with coupling capacitors lumped in the preconditioner (registered item 5)','built','TAKEN','factor','2.2x and 2.5 to 2.9x in wall on our two mesh structures (measured in core); 6.8 to 17.5x on logic, 2.9 to 12.8x on memories (counted)',
"""As A1, and in the cell block of the preconditioner only, each coupling capacitor becomes the same capacitance to ground at both ends. The mesh block is factored in single precision once per step size. Flexible GMRES in f64 on the exact Jacobian, tolerances from `reltol`, `abstol` and `vntol`, stops each row at its own bound; past half of pairs over nnz(L+U) less 4 iterations, or 45, the direct factor takes over.""",
"""Tearing the mesh alone or lumping alone leaves the matrix thick; both together cut the cell factor to 0.00002 to 0.12 of the whole. Iterations are 17 to 24 at 73k to 153k unknowns and 31 to 42 above 500k, with gains that still rise. With half the gates of a memory switching it needs 49 to 81 and gains 1.6 to 2.1x. Without a mesh it is the direct factor plus overhead (0.6 to 0.9x), so the planner admits it only by a trial solve that measures g.""",
"""g from synthetic conductances at a 10 ps step; one right-hand side. At 1 ps coupling weighs ten times more and RAM128 fell to 1.7x. Real BSIM4 on our 3,940-unknown grid needed 3.8 steps a solve, far fewer than 17.""",
"""On the comparison's mesh the planner chose it and 10 of 41 solves fell back to a 45 ms fresh factor, making it the slowest part of the run. A method with a fallback is priced by its fallback.""",
"""Extracted design with production models, in *time*, in a transient: still the most valuable missing experiment. Kill under 1.5x against nested dissection in tiles. In a batch the mesh factor is shared (B2).""",
"[[net|N2. Torn Krylov]], [[big|4.3 N2 and B1]], [[bench|16. N2's kill test]], [[aud|3. The fails]], [[dec|Torn: circuit classes|DECISIONS TK1 to TK8]]", "`linear/torn_krylov/`, `run/admission.zig` `trial`; `examples/torn_krylov.py`")

I('N1','Lumped coupling without tearing','closed: measured','DISCARDED','factor','fill falls only 1.3 to 2.2x; 1.1 to 2.5x gain (counted)',
"""Factor the whole Jacobian with coupling capacitors lumped to ground.""", """The mesh keeps the matrix thick.""", """Designs with a detailed mesh.""", "", """An extraction with ideal rails: then this is N2 without a mesh, and the planner's rule (a mesh block must exist) would wrongly refuse it. Let N2 run with an empty mesh block when lumping alone passes the 2g + 4 rule.""", "[[net|N1. Coupling-lumped]]")

I('N3','One-way stage preconditioner','closed: measured','DISCARDED','factor','28 to 62x on two designs of ten, no convergence on memories and above 500k unknowns (counted)',
"""Also lump gate capacitors. What then links stages is transconductance, which points one way, so the preconditioner is block triangular over small channel-connected blocks and needs only small dense factors.""",
"""26 of 28 draws on memories and large designs pass 40 iterations or never converge. Its small blocks (92 unknowns at most) were an artefact: in the value model many device entries cancel exactly, and a lognormal spread on gm merges them into a block of 4,395, or 314,021 on `caravel_core`.""",
"""One value model.""", """Round 3 entered one design's 62x as the winner of a class. Vary the values before believing a structure that depends on them.""",
"""G2 repairs part of it. With replay and small steps gate coupling is stronger, not weaker.""", "[[net|N3. One-way stage]], [[big|4.2 N3 on every design]]")

I('G2','N3 keeping capacitors inside each block (N3i)','never tested','OPEN','factor','`caravel_core` from no convergence to 43 iterations, 30x; `housekeeping` 36 to 75x (counted, one value model)',
"""N3, but a gate or coupling capacitor whose two ends fall in one block stays exact.""",
"""The slow mode sits on 5 to 64 nodes inside single cells, which N3 lumped for no reason. Memories still fail, and blocks still merge under a spread of gm unless weak entries are thresholded, which was not tried.""",
"""Synthetic values.""", "",
"""Next: production-model Jacobians on a flattened design; largest block against a gm threshold. Kill if it exceeds 10% of the unknowns or median g exceeds 40. Its factor is thousands of equal small blocks, the best batch a card could get.""", "[[big|G2. N3i]], [[big|4.2 N3 on every design]]")

I('G3','Growth-rate probe before choosing a preconditioner','never tested','OPEN','none','66 of 70 design-draws classified (counted)',
"""Apply the dropped part of the preconditioner 24 times to a random vector; use it only if the growth rate stays under 10.""", """Cheap and right, but it costs about what one GMRES solve costs, so "try it and fall back after 40" may be as good. Our core does the latter once per topology.""", "", "", """Kill if the trial solve alone is as right on changing device states.""", "[[big|G3. Growth-rate]]")

I('Y5c','Device-free symmetric factor as preconditioner','never tested','OPEN: re-judge','factor, memory','GMRES 9 to 16 iterations at 1 ps (4.3x and 19.3x), 28 at 2.5 ps, 53 or none at 10 ps (counted, two designs)',
"""Factor only P = G_wires + (2/h) C. It is symmetric positive definite, does not depend on the device state, and preconditions the exact Jacobian.""",
"""It was left as a hook because it fails on RAM128 at a 10 ps step. But it is the *only* factor found that is the same for every Newton iteration, every device state, every lane and every time step of equal size: Cholesky, half the bytes, single precision, its inverted blocks built once. The spectral radius of the splitting is 1.3 at 1 ps and 12.8 at 10 ps, so it follows h g / C.""",
"""Priced per matrix at 10 ps. Steps in switching circuits are often a picosecond or two: our own decks and ngspice's fixtures cap them at 2 ps.""",
"""Ranked by its worst step, where its merit is sharing across a batch.""",
"""Next, cheap: iterations at 0.5, 1, 2, 5 ps on four real patterns, then 16 lanes of different states on one factor with 64-lane solves. Add the *average* device conductance to P (a symmetric guess) and count again. Kill if g exceeds 30 at 2 ps.""", "[[cf2|5. Implicit-explicit]], [[cf2d|New or changed hooks]]")

I('Y5b','Fixed passes with a device-free factor (splitting, IMEX)','closed: measured','DISCARDED','factor','contraction 1.3 at 1 ps, 12.8 at 10 ps (counted on real structure); one-pass error 40 to 80x the trapezoid\'s (toy)',
"""Treat wires implicitly and devices explicitly, with one factor for the whole run.""", """On a toy two passes matched the trapezoid with one factorisation. On real structure the passes diverge above 0.8 ps, because device nodes are light.""", """Toy wires of 0.02 to 1 fF.""", """A toy's 9.6 to 12.5x did not transfer; the same afternoon's check on real matrices showed it.""", """Only as Y5c, with Krylov in place of passes.""", "[[cf2|5. Implicit-explicit]]")

I('B2','One mesh factor for all lanes, thin cells per lane','never tested','OPEN: re-judge','factor, memory','2.0 to 2.7x less work a lane with A1\'s block (counted); with N2\'s block a lane keeps at most 12% of the factor (counted)',
"""In a batch the metal is the same in every lane, so the mesh factor is shared and only the cell factors are per lane.""",
"""Round 2 said 46x from synthetic decks and round 3 cut it to 2 to 2.7x, using A1's thick cell block. Nobody recomputed it with N2's, where the shared part is nearly everything. N2 in our core already shares its mesh factor when the lanes' values agree bit for bit.""",
"""Ensembles only, at one step size. A window of time steps shares it just as well while the step is constant.""", """Its number was corrected with the weaker of two candidate blocks.""",
"""Next: BSIM4 grid with 16 corner lanes under `linear=torn_krylov`, against 16 direct lanes in tiles. Kill under 2x.""", "[[r2|B2. Lane-shared mesh]], [[net|Standing of round 2's]], [[big|Standing of earlier]]")

I('lin-mesh-float','Mesh factor in single precision, behind a condition test','built','TAKEN','factor, memory','no extra Krylov iteration on six data sets (counted)',
"""The mesh block is only a preconditioner, so f32 costs nothing in the answer.""", """The guard is the scaled condition estimate times epsilon below one: raw condition numbers of 1.2e9 behaved like 1.8e6 after Jacobi scaling. A nearly floating component is what breaks it (11 to 15 iterations on a toy).""", "", "", """Keep.""", "[[net|5. B1's kill test]], [[big|5. Real RC power grids]], [[a3|Other contradictions]]", "`torn_krylov/mesh.zig`")

I('lin-mesh-ladder','Ladder of mesh factors over step sizes','closed: measured','DISCARDED','factor','a mesh refactor costs 0.03 to 0.16% of a full one (counted)',
"""Keep factors at step sizes a factor 4 to 16 apart, or weight two of them.""", """Refactoring the mesh at every step change is nearly free, and off-step factors cost 9 to 49 iterations on real meshes with decoupling. The weighted pair gained nothing even on the synthetic mesh.""", """RC meshes in one lane.""", "", """Inductive meshes, or lanes at different steps sharing one mesh factor (B2): then a ladder of ratio 4 is back in question.""", "[[net|5. B1's kill test]], [[r2|B1. Mesh-once]], [[a3|Other contradictions]]")

I('A2','Mesh solve by conjugate gradients or multigrid','closed: measured','DISCARDED','solve','best of five multigrid set-ups costs 225 direct solves on a 76k-node grid (counted)',
"""Iterate on the mesh block with Jacobi or algebraic multigrid preconditioning, only sparse products, in f32 on a card.""", """Real grids of 76k to 280k nodes are thin (12 to 392 pairs an unknown at DC), so a stored factor solves them in half a million operations; Jacobi needs 2,225 iterations or never converges and no stand-alone V-cycle converged. Default multigrid codes only, not tuned ones.""", """Up to 280k nodes. The 4.9M-node grid needs 2.6e8 pairs at DC but 8.8e10 with its coupling capacitors.""", """Real grids are thin only at DC: extraction's coupling makes the transient matrix 42 and 337 times dearer, which no earlier grid had shown.""",
"""Lump that coupling as N2 does (listed as untested in round 4): factor the DC-like matrix, iterate on the exact one. Next: `ssram`, g at 10 ps. Kill above 15.""", "[[net|6. Real power grids]], [[big|5. Real RC power grids]], [[r2|A2. f32 SpMV-only]]")

I('X7','Randomised Cholesky and graph sparsifiers for meshes','closed: measured','DISCARDED','factor','30 to 80 outer iterations against 4 (counted, regular mesh)',
"""Sample fill entries at random, or keep a spanning tree plus some edges, as a cheap preconditioner.""", """On regular meshes the exact factor and multigrid beat it on work and depth. Its depth stays near 50 at any size, and published wins are on irregular graphs.""", """Regular grids to 20,000 nodes.""", "", """A mesh block above a million nodes whose exact factor does not fit.""", "[[cf|X7. Randomised]], [[cf|3. Leads examined]]")

I('Y1a','Hierarchical (HODLR, HSS) or low-rank direct factor','closed: measured','DISCARDED','factor, memory','rank 46 to 60% of the block at 1e-4; whole factor 0.60 and 0.74 of dense flops at 1e-4, 0.90 and 0.96 at 1e-8 (counted ranks, modelled flops)',
"""Store off-diagonal blocks of the big fronts as products of thin matrices.""", """Works for sheets of metal (0.13 to 0.20 of dense flops in ESpice, 2D) and not for logic: coupling joins far cells, so separators have no low rank. Pivot blocks over 128 wide hold under 5% of the flops anyway.""", """Two designs of useful size, synthetic values.""", "", """A top separator whose rank is under a quarter at 1e-8.""", "[[cf2|1. Hierarchical matrices]], [[r1|D. Considered]]")

I('Y1b','Block low-rank at 1e-2 as a preconditioner','never tested','OPEN','factor','0.10 and 0.37 of the factor\'s flops (modelled from measured ranks)',
"""Drop weak blocks of the exact factor to a 1e-2 tolerance and iterate.""", """At 1e-2 the big fronts of `housekeeping` keep 1 to 5% of their rank: most coupling between far cells hardly matters. It needs no mesh, no element classes, no value model, unlike N2. Iterations for a whole factor were never run.""", "", "", """Next: MUMPS or STRUMPACK in low-rank mode on `housekeeping` and RAM128, an afternoon's work with installed codes. Kill above 0.3 of the flops or 20 iterations to 1e-10.""", "[[cf2|1. Hierarchical matrices]]")

I('lin-drop','Dropping weak couplings from the factor by size','never tested','OPEN','factor','none',
"""An incomplete factor, or a pre-pass that lumps only the capacitors too small to matter, in place of all of them.""", """N2 lumps every coupling capacitor and pays with iterations that grow with size and switching. Y1b's ranks say few couplings matter. No source tried a size threshold between "keep all" and "lump all", though N3i's success came from putting a few entries back.""", """All or nothing.""", """The middle of a scale was never sampled.""",
"""Next: keep the largest 1, 5 and 20% of the coupling entries by alpha C over the diagonal, count fill and g on RAM128 under stress. Kill if fill grows faster than g falls.""", "[[big|4.2 N3 on every design]], [[net|N2. Torn Krylov]], [[cf2|1. Hierarchical matrices]]")

I('TICER','RC reduction before simulation','never tested','OPEN','factor, assembly, memory','1,004 rows to 128 on a ladder, 903 to 429 on a mesh (measured in ESpice)',
"""Eliminate wire nodes whose time constant is far below the step, passing their conductance exactly and their capacitance to first order to the neighbours.""",
"""ESpice has it (430 lines, front end). Round 5 closed it in one table row, "on these cases", because `tran_post_200` has nothing left to save; no round judged it on an extracted design. Yet wire-interior nodes hold 59 to 82% of the pairs on extracted designs, and thin transients are two thirds wire nodes. It shrinks every later cost at once: unknowns, factor, assembly, step passes. It moves answers inside a frequency bound, so its class is tolerance, with a number derived from the shortest step. """,
"""Wires of 1,094 unknowns. The brief states it as an ESpice fact and never lists it as candidate, hook or dead.""",
"""A technique can fall between two lists. This is the largest such gap found in these sources.""",
"""Next: reduce `housekeeping`'s signal nets at a 1 ps step and count nested dissection's pairs before and after, coupling capacitors as ports; then `tran_post_200` against its unreduced waveforms. Kill if pairs fall under 2x: eliminating interior nodes is what the factor does anyway, so the gain must come from the capacitance fill *not* kept.""",
"[[brief|2.2 ESpice]], [[r1|D. Considered]], [[src|1.1 Section 2.2]], [[big|2. Larger designs]], [[tl||r5 timeloop C10]]", "`examples/rc_reduction.py`")

I('lin-port-reduction','Port reduction and Schur condensation of the linear part','closed: measured','DISCARDED','factor','1.15x (counted); (2/3)m^3 is 2.2e10 against 1.2e7 for a factor (counted)',
"""Reduce every linear block to its ports, giving a small dense system.""", """A supply mesh has a port at every cell, so the condensed block is dense in ports squared.""", """Whole mesh as one block.""", "", """Per net: signal nets have 2 to 20 ports. That is TICER's case.""", "[[r1|D. Considered]], [[r2|C.2 Fit]], [[a3|5.4 Dead]]")

I('lin-flat-tear','Flat tearing by branch','closed: measured','DISCARDED','factor','17 to 1,128x dearer (counted)',
"""Cut the circuit into equal parts and solve for the cut currents.""", """The interface is too large and dense.""", "", "", """See `ES-bbd`: cuts at the hierarchy, not at random.""", "[[a3|5.4 Dead]]")

I('F4','Nodal companion form inside an inductive mesh','hook','OPEN','factor','10 to 15 iterations at 10x step mismatch, 22 to 36 at 100x, 0.1 nH (counted)',
"""Eliminate inductor currents so that an RLC mesh block becomes symmetric positive definite and Cholesky applies.""", """Needed only when package or mesh inductance is extracted; then the torn solver's mesh block stops being definite.""", """No inductive deck exists in the set.""", "", """First inductive supply deck.""", "[[brief|2.5 The state of the research]], [[a3|1.2 Mismatches]]")

I('L2','Shift and deflation for ill-conditioned mesh blocks','hook','OPEN','solve','none in these sources',
"""Factor a slightly shifted mesh block and remove the near-floating modes by projection.""", """The f32 mesh factor suffers from nearly floating components, not from the condition number as such. The guard falls back to a direct solve, which is safe and slow.""", "", "", """A real grid that the guard refuses.""", "[[brief|2.5 The state of the research]], [[a3|Other contradictions]]")

I('B3','Exact products on tensor cores for wide fronts','closed: argued','DISCARDED','factor','0.04 to 0.39 of native on A100, 0.07 to 0.35 on H100, 1.4 to 4.9x on L4 (measured on cards)',
"""Split f64 products into exact 8-bit integer products and recombine.""", """Dead where f64 is native. On consumer cards it needs large square products, and real fronts are rank-k updates with k of 24 to 741 under borders of 500 to 1,600; pivot blocks over 128 wide hold under 5% of the flops.""", "", """"Front width" meant three different things in three reports.""", """Rank-k updates of that shape under emulation, on an L4: unmeasured.""", "[[r2|B3. Exact-product]], [[brief|2.6 GPU claims]], [[cf2|1. Hierarchical matrices]]", "`front.exactProduct` is a known gap")

I('G-sub','Dense bottom subtrees to cut depth (round 3\'s F1 variant)','closed: measured','DISCARDED','solve','120 to 112 levels for 44% more entries on RAM128 (counted)',
"""Turn small subtrees into dense blocks.""", """The depth of real designs is in the separator chain, not at the leaves.""", """It looked good on the synthetic family.""", "", """None.""", "[[big|4.1 Inverted pivot blocks]], [[big|Killed here]]")

I('lin-loopgain','Predicting N3 from gain or dropped ratios','closed: measured','DISCARDED','none','no separation between working and failing designs (counted)',
"""Per-transistor Miller loop gain, or per-row share of dropped coupling, as admission tests.""", """Neither separates; only the growth of the whole operator does (G3).""", "", "", """None.""", "[[big|4.2 N3 on every design]], [[big|Killed here]]")

I('lin-lim','Latency insertion for grids','closed: argued','DISCARDED','factor','none',
"""Add small inductors and capacitors so a grid can be stepped explicitly.""", """The step is bound by the smallest root of LC, and the added parts change the circuit. No measurement.""", "", "", """None planned; a grid factored once per step size costs little.""", "[[r1|D. Considered]]")

I('lin-sketch','Randomised sketching for many-port reduction','never tested','OPEN','factor','none',
"""Compress a many-port network with random projections.""", """Rejected in round 1 for lack of a source; round 4's ranks say meshes compress and logic does not.""", "", "", """Only for the mesh block, whose factor is already cheap: low value.""", "[[r1|D. Considered]]")

I('core-ST1','Torn supply rails as the operating point\'s start','built','TAKEN','iterations','41 to 2 iterations, 540 to 40 ms, then 21.7 ms with the memo (measured in core)',
"""Give each node of a resistive supply net the voltage of its nearest source by resistance and solve the stages in signal order; then plain Newton.""", """It belongs to [03](../03-operating-point-and-newton.md), and is here because it changes this topic's arithmetic: the mesh that justified five solver projects now needs two factors.""", """Rails that drop under about 340 mV.""", """Five candidates (tiles, fronts, pipelined fronts, METIS, N2) were tuned on a case whose real fault was its start.""", """Regulated supplies fall back to the ladder.""", "[[chk|4. Timeloop R2]], [[bench|24. The torn start]], [[plan|Step 3.]]", "`operating_point/supplies.zig`")

I('lin-capclass','Coupling capacitors and gate charges as their own element classes','built','TAKEN','none','needed by N2, N3, TICER',
"""Tag elements at circuit build so that a preconditioner can lump or keep them by pattern.""", """Coupling is built (`lumpedSlots`). A mask that separates gate-charge stamps from channel stamps, which N3 and G2 need, was requested of the device contract and is not built.""", "", "", """Only with G2.""", "[[netd|New or changed hooks]], [[dec|Torn: circuit classes|DECISIONS TK2]], [[brief|4.4 Device contract]]", "`core/classes.zig`, `torn_krylov/tear.zig`")
