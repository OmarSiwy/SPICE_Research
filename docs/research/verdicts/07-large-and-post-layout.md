# Verdicts: large and post-layout circuits

Reasoning behind [the topic file](../07-large-and-post-layout.md). Conventions as in [06a](06a-linear-solver-factor.md). "Real designs" are sky130 blocks of 4,000 to 795,000 unknowns with extracted wires and *synthetic* device conductances ([r4 bigdesigns §1.1](../sources/r4/bigdesigns/REPORT.md#11-what-is-real-and-what-is-synthetic)). Iteration counts rest on those synthetic values; fill, depth and fronts do not. Gains are counts of multiply-adds unless a time is given: our two timed cases gave back a third to a half of the counted gain.

### ND Nested dissection for thick blocks (registered item 1): TAKEN

- **What it is.** Split the graph by a small separator, order the halves first and the separator last, recursively, with minimum degree on leaves of about 120.
- **Reasoning.** It halves the pairs on every thick real matrix and its advantage grows with size (0.55 at 73k, 0.38 at 795k), while cutting column depth to 0.29 to 0.79 of minimum degree's. It loses on thin circuits (1.5 to 1.95x more) and on our 3,940-unknown mesh (1.27x). So it is admitted by counting both orders on the matched pattern and weighing pairs saved times refactors against its own cost. The first port gave 1.03 to 1.40x minimum degree's pairs and would have refuted the idea; the present one follows METIS 5: compression, heavy-edge matching with two-hop pairs, several grown bisections, two-sided node refinement.
- **What it assumed.** Extracted designs. The remaining gap to METIS is 3%, 15% and 26% on `mgmt_protect`, `housekeeping` and RAM128.
- **Lesson.** A weak port of a good method looks like a bad method. The oracle now is METIS's own count.
- **What would improve or reopen it.** RAM128: try more initial separators and seeds (`lin-many-orderings`). Admission should also weigh depth once a factor runs on many cores.
- **Evidence.** [r3 netlists §4](../sources/r3/netlists/REPORT.md#4-orderings-fronts-and-depth-h--10-ps-real-2-ps-replica-m), [r4 bigdesigns §2](../sources/r4/bigdesigns/REPORT.md#2-larger-designs-how-the-numbers-move-with-size-m), [FIDELITY §1](../sources/lead/FIDELITY.md#1-the-fidelity-table), [log](../ordering-counts-linear.tsv). Code: `sparse_lu/nested_dissection/`, `run/admission.zig`, `plan/ordering.zig`, `tests/orderings.zig`.

### ES-ND-level Level-structure nested dissection: DISCARDED

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). `development`'s `nd.zig`, forced: 21.1 M pairs against our 5.5 on `digital_pll`, 19.9 against 4.6, 57.1 against 23.1; 0.54 against 0.61 on `sram_10k`, where minimum degree has 0.25. By its own rule it is never chosen on these decks. In time 0.72 to 1.0 of ours, 1.5 on `sram_10k`. *Why:* a middle level of a breadth-first search is wide in a circuit graph, and its refinement moves one vertex at a time; ours coarsens first, so one move takes a whole neighbourhood.

**2026-12-22, campaign, both paths.** On a card: closed, counted: 116 times the entries where the partitioner has 2.6; a shallow tree is worth entries on a card, but the partitioner's tree is the shallower one too, and no tree is walked there each round.

- **What it is.** Bisect by breadth-first levels from a far node.
- **Reasoning.** A level of a circuit graph is a poor separator: supplies make everything near. A multilevel partitioner was the written reopen condition, and it is what ND is.
- **What would improve or reopen it.** None.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase), [DECISIONS K14](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a)

### A1 Rail-torn block-triangular Krylov (A1, B1): DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, priced: its thin rest is still factored each iteration, 0.35 to 0.67 of the whole matrix's work on six designs, in a chain of levels. What it did right is taken there: the supply meshes are blocks of their own under GMRES (cg-couple), 13.1 and 21.7 applications a round on two layouts. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Move the supply meshes into their own block, factor the thin rest each iteration, factor the mesh once, and let GMRES on the exact Jacobian repair the cut.
- **Reasoning.** Two rounds of synthetic decks said the supply mesh makes post-layout matrices thick. On real extraction the wires do: wire-interior pivots hold 59 to 82% of the pairs, coupling capacitors outnumber resistors three to one, and with the mesh torn out the rest still costs 0.35 to 0.67 of the whole. It fails its own fill test on six of six designs.
- **What it assumed.** A generator whose cells are 5 by 5 blocks and whose first baseline was the wrong ordering (COLAMD), which alone doubled the gain.
- **Lesson.** One real extracted netlist was worth more than two rounds of synthetic ones; get real structure first.
- **What would improve or reopen it.** Superseded by N2, which adds the missing half.
- **Evidence.** [r3 netlists §5](../sources/r3/netlists/REPORT.md#5-b1s-kill-test-m), [r4 bigdesigns §4.3](../sources/r4/bigdesigns/REPORT.md#43-n2-and-b1-against-round-3s-kill-thresholds), [round 2 A1](../sources/lead/RESEARCH-challengers-v2.md#a1-rail-torn-block-triangular-krylov-stands-at-about-half-the-claimed-ratio-superseded-by-b1), [audit 3 (b)](../sources/lead/round3-AUDIT.md#b-b1-on-real-designs-and-the-work-built-on-b1)

### N2 Torn Krylov with coupling capacitors lumped in the preconditioner (registered item 5): TAKEN

**Settled 2026-12-22 (check): `built`.** Since 5d61a87 on `main` the planner chooses it itself when a trial solve gives few enough Krylov steps (D-TK8); before that it needed a pin.

- **What it is.** As A1, and in the cell block of the preconditioner only, each coupling capacitor becomes the same capacitance to ground at both ends. The mesh block is factored in single precision once per step size. Flexible GMRES in f64 on the exact Jacobian, tolerances from `reltol`, `abstol` and `vntol`, stops each row at its own bound; past half of pairs over nnz(L+U) less 4 iterations, or 45, the direct factor takes over.
- **Reasoning.** Tearing the mesh alone or lumping alone leaves the matrix thick; both together cut the cell factor to 0.00002 to 0.12 of the whole. Iterations are 17 to 24 at 73k to 153k unknowns and 31 to 42 above 500k, with gains that still rise. With half the gates of a memory switching it needs 49 to 81 and gains 1.6 to 2.1x. Without a mesh it is the direct factor plus overhead (0.6 to 0.9x), so the planner admits it only by a trial solve that measures g.
- **What it assumed.** g from synthetic conductances at a 10 ps step; one right-hand side. At 1 ps coupling weighs ten times more and RAM128 fell to 1.7x. Real BSIM4 on our 3,940-unknown grid needed 3.8 steps a solve, far fewer than 17.
- **Lesson.** On the comparison's mesh the planner chose it and 10 of 41 solves fell back to a 45 ms fresh factor, making it the slowest part of the run. A method with a fallback is priced by its fallback.
- **What would improve or reopen it.** Extracted design with production models, in *time*, in a transient: still the most valuable missing experiment. Kill under 1.5x against nested dissection in tiles. In a batch the mesh factor is shared (B2).
- **Evidence.** [r3 netlists N2](../sources/r3/netlists/REPORT.md#n2-torn-krylov-with-a-coupling-lumped-cell-block), [r4 bigdesigns §4.3](../sources/r4/bigdesigns/REPORT.md#43-n2-and-b1-against-round-3s-kill-thresholds), [BENCH §16](../../BENCH.md#16-n2s-kill-test-a-gain-in-time-against-the-direct-solve), [r5 audit-linear §3](../sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost), [DECISIONS TK1 to TK8](../../DECISIONS.md#torn-circuit-classes-n2-the-solve-forms-in-the-spine-plan-phase-4b). Code: `linear/torn_krylov/`, `run/admission.zig` `trial`; `examples/torn_krylov.py`.

### N1 Lumped coupling without tearing: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, counted: the mesh keeps the matrix thick whoever factors it. Cutting the capacitors between blocks, and the mesh out as well, is what a card takes (cg-couple by=block).

- **What it is.** Factor the whole Jacobian with coupling capacitors lumped to ground.
- **Reasoning.** The mesh keeps the matrix thick.
- **What it assumed.** Designs with a detailed mesh.
- **What would improve or reopen it.** An extraction with ideal rails: then this is N2 without a mesh, and the planner's rule (a mesh block must exist) would wrongly refuse it. Let N2 run with an empty mesh block when lumping alone passes the 2g + 4 rule.
- **Evidence.** [r3 netlists N1](../sources/r3/netlists/REPORT.md#n1-coupling-lumped-preconditioner-on-the-whole-matrix-killed)

### N3 One-way stage preconditioner: DISCARDED

**2026-12-22, campaign, both paths.** On a card the half that lumps the gate capacitors away is right and the half that keeps the one-way links is wrong. Blocks joined by channels and resistors with nothing between them, meshes apart, under GMRES over a window: 7.6 applications a round on `logic_10k`, 13.1 and 21.7 on two layouts (counted). Keeping the links in signal order needs 1,562 waits against 943 on `logic_1k`. The merging of blocks recorded here does not happen when every mesh is its own block: in six layouts no other net has over 92 unknowns. Convergence was counted on two layouts of 4,091 and 5,138 unknowns only; the memories on which this idea failed were not run in the new form.

**Settled 2026-12-22 (check): `closed: measured`.** Lanes disagreed (solve: hook). Round 4 kept it as a hook only; its counts fail on both memories and above 500,000 unknowns. What is open is G2.

- **What it is.** Also lump gate capacitors. What then links stages is transconductance, which points one way, so the preconditioner is block triangular over small channel-connected blocks and needs only small dense factors.
- **Reasoning.** 26 of 28 draws on memories and large designs pass 40 iterations or never converge. Its small blocks (92 unknowns at most) were an artefact: in the value model many device entries cancel exactly, and a lognormal spread on gm merges them into a block of 4,395, or 314,021 on `caravel_core`.
- **What it assumed.** One value model.
- **Lesson.** Round 3 entered one design's 62x as the winner of a class. Vary the values before believing a structure that depends on them.
- **What would improve or reopen it.** G2 repairs part of it. With replay and small steps gate coupling is stronger, not weaker.
- **Evidence.** [r3 netlists N3](../sources/r3/netlists/REPORT.md#n3-one-way-stage-preconditioner), [r4 bigdesigns §4.2](../sources/r4/bigdesigns/REPORT.md#42-n3-on-every-design)

### G2 N3 keeping capacitors inside each block (N3i): DISCARDED (one step at a time; over a window it is cg-couple)

**2026-12-22, campaign, both paths.** Its next step was run: production-model Jacobians on flattened layouts, blocks that keep their inner capacitors (cg-couple by=block). A step at a time they need 956 applications where the held device-free matrix needs 414 on `digital_pll`. Over a window of steps the same blocks are what the card's loop is built on (cg-couple, taken). So the splitting was right and its use was wrong.

**Settled 2026-12-22 (check): `never tested`.** Lanes disagreed (solve: hook). Same idea, same evidence; the status above is the one the code and the sources support.

- **What it is.** N3, but a gate or coupling capacitor whose two ends fall in one block stays exact.
- **Reasoning.** The slow mode sits on 5 to 64 nodes inside single cells, which N3 lumped for no reason. Memories still fail, and blocks still merge under a spread of gm unless weak entries are thresholded, which was not tried.
- **What it assumed.** Synthetic values.
- **What would improve or reopen it.** Next: production-model Jacobians on a flattened design; largest block against a gm threshold. Kill if it exceeds 10% of the unknowns or median g exceeds 40. Its factor is thousands of equal small blocks, the best batch a card could get.
- **Evidence.** [r4 bigdesigns G2](../sources/r4/bigdesigns/REPORT.md#g2-n3i-the-one-way-preconditioner-with-exact-capacitance-inside-each-block), [r4 bigdesigns §4.2](../sources/r4/bigdesigns/REPORT.md#42-n3-on-every-design)

### G3 Growth-rate probe before choosing a preconditioner: DISCARDED

- **What it is.** Apply the dropped part of the preconditioner 24 times to a random vector; use it only if the growth rate stays under 10.
- **Reasoning.** Cheap and right, but it costs about what one GMRES solve costs, so "try it and fall back after 40" may be as good. Our core does the latter once per topology.
- **What would improve or reopen it.** Kill if the trial solve alone is as right on changing device states.
- **Evidence.** [r4 bigdesigns G3](../sources/r4/bigdesigns/REPORT.md#g3-growth-rate-probe-as-the-planners-test-for-a-lumped-preconditioner)

**2026-12-22, campaign (machine).** Discard. The probe costs what the trial solve costs, and the core falls back once a topology. [report](../../../research/campaign/machine/REPORT.md)

### Y5c Device-free symmetric factor as preconditioner: TAKEN (where a factor is dear; counted, timed on one core)

**Settled 2026-12-22 (check): `never tested`.** Lanes disagreed (solve: hook). Same idea, same evidence; the status above is the one the code and the sources support.

- **What it is.** Factor only P = G_wires + (2/h) C. It is symmetric positive definite, does not depend on the device state, and preconditions the exact Jacobian.
- **Reasoning.** It was left as a hook because it fails on RAM128 at a 10 ps step. But it is the *only* factor found that is the same for every Newton iteration, every device state, every lane and every time step of equal size: Cholesky, half the bytes, single precision, its inverted blocks built once. The spectral radius of the splitting is 1.3 at 1 ps and 12.8 at 10 ps, so it follows h g / C.
- **What it assumed.** Priced per matrix at 10 ps. Steps in switching circuits are often a picosecond or two: our own decks and ngspice's fixtures cap them at 2 ps.
- **Lesson.** Ranked by its worst step, where its merit is sharing across a batch.
- **What would improve or reopen it.** Next, cheap: iterations at 0.5, 1, 2, 5 ps on four real patterns, then 16 lanes of different states on one factor with 64-lane solves. Add the *average* device conductance to P (a symmetric guess) and count again. Kill if g exceeds 30 at 2 ps.
- **Evidence.** [r4 crossfield2 §5](../sources/r4/crossfield2/REPORT.md#5-implicit-explicit-and-operator-splitting-integrators), [r4 crossfield2 delta](../sources/r4/crossfield2/DELTA.md#new-or-changed-hooks)

**2026-12-22, campaign.** Real BSIM4 on real layouts, for the first time. One f32 factor of wires, capacitances and a mean conductance a card, for each length of step, serves every state: 12 to 24 factors a transient. GCR solves the exact matrix to 1e-5 of the update (`share=1e-5 relative=1`) with ce-publish: 4.4 sweeps an iteration over the full cases, 5.8 on `logic_10k`, 6.8 on `digital_pll`; iterations within 0.1% of exact solves over all cases, equal on twelve circuits it had not seen. A stop with a floor at a tenth of the tolerance was 850 times over the accuracy limit on an open amplifier. Its old kill line (over 30 iterations at 2 ps) was not met. Two exact solvers agree to 1e-13 V, so what is left apart is the stop. The committed rule chose no stop at first; the report says so. [report](../../../research/campaign/matrix/REPORT.md).

**2026-12-22, core.** Built as the member `held_factor` (DECISIONS HF1 to HF5) with the devices read by outputs in place of BSIM4's terminals, chosen by counts at fixed prices in place of a clock, so that a run repeats bit for bit. One core: factor and solve 11.4 times less on `logic_10k`, 3.2 on `digital_pll`, 3.6 on `caravel_clocking`; whole runs 2.9, 1.6 and 1.9 times; no case slower ([BENCH 33](../../BENCH.md#33-the-held-factor-decisions-hf1-to-hf5)). Pinned on small circuits it stays within the limit but near it (0.86, 0.73).

**2026-12-23, core, several workers.** The solve is shared out over a tree of parts cut once from the first factor (DECISIONS HF6, HF7), with equal bits for any number of workers. Two real cores give 1.4 to 1.6 times on EPYCs and 1.0 to 1.15 on two Xeons: the vectors' lines and the meetings cross between cores in every direction ([BENCH 34](../../BENCH.md#34-the-held-factor-on-several-cores-decisions-hf6)). One worker gained a fifth on the way, from the thinned inverse of the triangles above the parts.

### held-price Held or exact by today's prices, and in the run without the making of a factor: TAKEN

- **What it is.** Whether a transient goes behind Y5c's held factor is decided by counts at fixed prices, no clock and no host, so that a run repeats (DECISIONS HF5, HF9). Before the run six directions are held against an exact factor; in the run a length of step whose solves cost more than an exact one turns exact.
- **Reasoning.** HF5's prices were older than the sweeps they priced and took a direction for over twice its cost, so circuits near the balance were solved exactly for nothing. Fitted anew on 36 circuits solved both ways.
- **Result.** `mesh_100` 1.45, `u_wired_mesh` 1.87, `v_wired_mesh` 1.69, `u_logic_2k` 1.40, `logic_1k` 1.03 times faster on a Zen 2, much the same on a Xeon and two EPYCs, none slower than 0.994; the exact solver's steps and iterations, no fallback.
- **What moved it again.** HF10 took the gathers out of the sweeps on AMD, and the choice was suddenly 4 to 10% behind every solve held on four circuits. An unknown went from 7 to 5 ns a direction: nine circuits 1.029x.
- **The price in the run.** Those 5 ns hold the making of the factors, which a length of step that has its factor no longer pays. By the probe a solve of `logic_1k` may take 13.1 directions before an exact one is cheaper, and the run gave up at 9.0. At 3 ns in the run: `logic_1k_rc` 0.932, `logic_1k` 0.961, `u_logic_1v0` 0.980, `logic_1k_t50` 0.995 of the time, nothing slower than 1.005.
- **What failed.** Both lines asked that the choice lose at most 3% to a pinned solver on every circuit. After the first change `logic_1k` lost 3.3% and `logic_1k_rc` 8.6%; after the second `logic_1k_rc` still 4.0%.
- **Accuracy.** 160 pairs at moved tolerances on `digital_pll@30`: held less exact +0.016% of ngspice's rms error (standard error 0.030), where 0.5 was allowed.
- **Lesson.** A price is part of the code it prices: whoever speeds a sweep up must read the prices again. And one price for two questions (is it worth starting, is it worth going on) is wrong for one of them.
- **What would improve or reopen it.** An unknown of an exact factor at a price of its own (23 ns fits better), which would close the 4.0%.
- **Best number.** 1.87x (measured in core, `u_wired_mesh`). **Where:** `src/plan/holding.zig`; [BENCH 38](../../BENCH.md), [zen2-in-run.txt](../../../research/held/logs/zen2-in-run.txt).

### Y5b Fixed passes with a device-free factor (splitting, IMEX): DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed: the fixed passes diverge, by 1.3 a pass at 1 ps and 12.8 at 10 ps on real structure, whatever runs them. With Krylov in place of passes it is the card batch's held device-free matrix.

- **What it is.** Treat wires implicitly and devices explicitly, with one factor for the whole run.
- **Reasoning.** On a toy two passes matched the trapezoid with one factorisation. On real structure the passes diverge above 0.8 ps, because device nodes are light.
- **What it assumed.** Toy wires of 0.02 to 1 fF.
- **Lesson.** A toy's 9.6 to 12.5x did not transfer; the same afternoon's check on real matrices showed it.
- **What would improve or reopen it.** Only as Y5c, with Krylov in place of passes.
- **Evidence.** [r4 crossfield2 §5](../sources/r4/crossfield2/REPORT.md#5-implicit-explicit-and-operator-splitting-integrators)

### B2 One mesh factor for all lanes, thin cells per lane: OPEN: re-judge

**Settled 2026-12-22 (check): `hook`.** Lanes disagreed (linear: never tested; gpu: never tested). `solve_forms.Ownership` lets one factor serve many lanes; nothing uses it for a mesh.

- **What it is.** In a batch the metal is the same in every lane, so the mesh factor is shared and only the cell factors are per lane.
- **Reasoning.** Round 2 said 46x from synthetic decks and round 3 cut it to 2 to 2.7x, using A1's thick cell block. Nobody recomputed it with N2's, where the shared part is nearly everything. N2 in our core already shares its mesh factor when the lanes' values agree bit for bit.
- **What it assumed.** Ensembles only, at one step size. A window of time steps shares it just as well while the step is constant.
- **Lesson.** Its number was corrected with the weaker of two candidate blocks.
- **What would improve or reopen it.** Next: BSIM4 grid with 16 corner lanes under `linear=torn_krylov`, against 16 direct lanes in tiles. Kill under 2x.
- **Evidence.** [round 2 B2](../sources/lead/RESEARCH-challengers-v2.md#b2-lane-shared-mesh-lane-own-cells-new-fuses-b1-with-a4), [r3 netlists](../sources/r3/netlists/REPORT.md#standing-of-round-2s-candidates), [r4 bigdesigns](../sources/r4/bigdesigns/REPORT.md#standing-of-earlier-candidates)

### lin-mesh-float Mesh factor in single precision, behind a condition test: TAKEN

- **What it is.** The mesh block is only a preconditioner, so f32 costs nothing in the answer.
- **Reasoning.** The guard is the scaled condition estimate times epsilon below one: raw condition numbers of 1.2e9 behaved like 1.8e6 after Jacobi scaling. A nearly floating component is what breaks it (11 to 15 iterations on a toy).
- **What would improve or reopen it.** Keep.
- **Evidence.** [r3 netlists §5](../sources/r3/netlists/REPORT.md#5-b1s-kill-test-m), [r4 bigdesigns §5](../sources/r4/bigdesigns/REPORT.md#5-real-rc-power-grids-m), [audit 3](../sources/lead/round3-AUDIT.md#other-contradictions-found). Code: `torn_krylov/mesh.zig`.

### lin-mesh-ladder Ladder of mesh factors over step sizes: DISCARDED

**2026-12-22, campaign, both paths.** On a card this is a supply mesh's inverse at several step lengths in place of one for the run. What it could win is bounded: one matrix a mesh for the whole run costs 1.15 to 1.38 times the waits of a fresh one a step (cg-couple, mesh=1, counted), so a ladder lies between. The card batch has that row; the half stays open with it.

- **What it is.** Keep factors at step sizes a factor 4 to 16 apart, or weight two of them.
- **Reasoning.** Refactoring the mesh at every step change is nearly free, and off-step factors cost 9 to 49 iterations on real meshes with decoupling. The weighted pair gained nothing even on the synthetic mesh.
- **What it assumed.** RC meshes in one lane.
- **What would improve or reopen it.** Inductive meshes, or lanes at different steps sharing one mesh factor (B2): then a ladder of ratio 4 is back in question.
- **Evidence.** [r3 netlists §5](../sources/r3/netlists/REPORT.md#5-b1s-kill-test-m), [round 2 B1](../sources/lead/RESEARCH-challengers-v2.md#b1-mesh-once-torn-krylov-supersedes-a1-and-a2-fusion), [audit 3](../sources/lead/round3-AUDIT.md#other-contradictions-found)

### A2 Mesh solve by conjugate gradients or multigrid: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, priced: 2,225 Jacobi iterations are two launches each at least, 15 ms a solve on an H100 and 18 on an A100, against one product with an inverse that is made once; no V-cycle converged. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Iterate on the mesh block with Jacobi or algebraic multigrid preconditioning, only sparse products, in f32 on a card.
- **Reasoning.** Real grids of 76k to 280k nodes are thin (12 to 392 pairs an unknown at DC), so a stored factor solves them in half a million operations; Jacobi needs 2,225 iterations or never converges and no stand-alone V-cycle converged. Default multigrid codes only, not tuned ones.
- **What it assumed.** Up to 280k nodes. The 4.9M-node grid needs 2.6e8 pairs at DC but 8.8e10 with its coupling capacitors.
- **Lesson.** Real grids are thin only at DC: extraction's coupling makes the transient matrix 42 and 337 times dearer, which no earlier grid had shown.
- **What would improve or reopen it.** Lump that coupling as N2 does (listed as untested in round 4): factor the DC-like matrix, iterate on the exact one. Next: `ssram`, g at 10 ps. Kill above 15.
- **Evidence.** [r3 netlists §6](../sources/r3/netlists/REPORT.md#6-real-power-grids-task-5-m), [r4 bigdesigns §5](../sources/r4/bigdesigns/REPORT.md#5-real-rc-power-grids-m), [round 2 A2](../sources/lead/RESEARCH-challengers-v2.md#a2-f32-spmv-only-pcg-on-the-rail-block-dead-as-written-survives-as-an-f32-factor-or-an-amg-v-cycle-inside-b1)

### X7 Randomised Cholesky and graph sparsifiers for meshes: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, counted: about 50 levels in each of 30 to 80 outer iterations are 1,500 to 4,000 dependent steps, against one product with a held inverse of the mesh.

- **What it is.** Sample fill entries at random, or keep a spanning tree plus some edges, as a cheap preconditioner.
- **Reasoning.** On regular meshes the exact factor and multigrid beat it on work and depth. Its depth stays near 50 at any size, and published wins are on irregular graphs.
- **What it assumed.** Regular grids to 20,000 nodes.
- **What would improve or reopen it.** A mesh block above a million nodes whose exact factor does not fit.
- **Evidence.** [r3 crossfield X7](../sources/r3/crossfield/REPORT.md#x7-randomised-approximate-cholesky-on-the-mesh-negative-on-a-regular-mesh), [r3 crossfield §3](../sources/r3/crossfield/REPORT.md#3-leads-examined-one-line-each)

### Y1a Hierarchical (HODLR, HSS) or low-rank direct factor: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, counted: ranks of 46 to 60% of the block at 1e-4 are a property of the matrix; no machine makes them low.

- **What it is.** Store off-diagonal blocks of the big fronts as products of thin matrices.
- **Reasoning.** Works for sheets of metal (0.13 to 0.20 of dense flops in ESpice, 2D) and not for logic: coupling joins far cells, so separators have no low rank. Pivot blocks over 128 wide hold under 5% of the flops anyway.
- **What it assumed.** Two designs of useful size, synthetic values.
- **What would improve or reopen it.** A top separator whose rank is under a quarter at 1e-8.
- **Evidence.** [r4 crossfield2 §1](../sources/r4/crossfield2/REPORT.md#1-hierarchical-matrices-hodlr-hss-h2-block-low-rank), [round 1 D](../sources/lead/RESEARCH-challengers.md#d-considered-and-rejected)

### Y1b Block low-rank at 1e-2 as a preconditioner: DISCARDED (for mx-incomplete)

**Settled 2026-12-22 (check): `never tested`.** Lanes disagreed (gpu: hook). Ranks at 1e-2 were measured on two factors; no preconditioned solve was run and the code has no place for it.

- **What it is.** Drop weak blocks of the exact factor to a 1e-2 tolerance and iterate.
- **Reasoning.** At 1e-2 the big fronts of `housekeeping` keep 1 to 5% of their rank: most coupling between far cells hardly matters. It needs no mesh, no element classes, no value model, unlike N2. Iterations for a whole factor were never run.
- **What would improve or reopen it.** Next: MUMPS or STRUMPACK in low-rank mode on `housekeeping` and RAM128, an afternoon's work with installed codes. Kill above 0.3 of the flops or 20 iterations to 1e-10.
- **Evidence.** [r4 crossfield2 §1](../sources/r4/crossfield2/REPORT.md#1-hierarchical-matrices-hodlr-hss-h2-block-low-rank)

**2026-12-22, campaign.** No low-rank solve was run. It is closed by what does the same job for less: leaving out the entries of L under 1e-3 keeps 5% of the factor of `mgmt_protect` (501,325 of 9.4 million entries) for 1.17 times the sweeps, and never forms a front. Round 4's own compression at 1e-2 kept 16 to 26% of the bytes of two large pivot blocks, before their borders, and its ranks were measured on synthetic device values. [report](../../../research/campaign/matrix/REPORT.md).

### lin-drop Dropping weak couplings from the factor by size: DISCARDED (as a pre-pass; for mx-incomplete)

- **What it is.** An incomplete factor, or a pre-pass that lumps only the capacitors too small to matter, in place of all of them.
- **Reasoning.** N2 lumps every coupling capacitor and pays with iterations that grow with size and switching. Y1b's ranks say few couplings matter. No source tried a size threshold between "keep all" and "lump all", though N3i's success came from putting a few entries back.
- **What it assumed.** All or nothing.
- **Lesson.** The middle of a scale was never sampled.
- **What would improve or reopen it.** Next: keep the largest 1, 5 and 20% of the coupling entries by alpha C over the diagonal, count fill and g on RAM128 under stress. Kill if fill grows faster than g falls.
- **Evidence.** [r4 bigdesigns §4.2](../sources/r4/bigdesigns/REPORT.md#42-n3-on-every-design), [r3 netlists N2](../sources/r3/netlists/REPORT.md#n2-torn-krylov-with-a-coupling-lumped-cell-block), [r4 crossfield2 §1](../sources/r4/crossfield2/REPORT.md#1-hierarchical-matrices-hodlr-hss-h2-block-low-rank)

**2026-12-22, campaign.** The pre-pass was counted at last between "keep all" and "lump all". On `mgmt_protect`, at the stop of the report: dropping pairs of entries under 2% of their rows' diagonals keeps the factor as large (18.1 of 18.8 million stored) for 1.2 times the sweeps; under 10% a third of it is left for 3.5 times; under 30% 4%, for 7.2 times and 6% more Newton iterations. Priced with the measured parts of a sweep (8.5 ms for the full factor, by entries for the others, 0.54 ms a product, orthogonalisation by its length) that is 33, 44 and 50 s against 32.2, so its line (0.67 of Y5c) is missed by all; the three were priced, not timed. Leaving small entries out of **L**, not out of the matrix, is what works: mx-incomplete. [report](../../../research/campaign/matrix/REPORT.md).

### TICER RC reduction before simulation: DISCARDED (for mx-incomplete)

**Settled 2026-12-22 (check): `never tested`.** Lanes disagreed (solve: hook). Built in ESpice, nothing in the core.

- **What it is.** Eliminate wire nodes whose time constant is far below the step, passing their conductance exactly and their capacitance to first order to the neighbours.
- **Reasoning.** ESpice has it (430 lines, front end). Round 5 closed it in one table row, "on these cases", because `tran_post_200` has nothing left to save; no round judged it on an extracted design. Yet wire-interior nodes hold 59 to 82% of the pairs on extracted designs, and thin transients are two thirds wire nodes. It shrinks every later cost at once: unknowns, factor, assembly, step passes. It moves answers inside a frequency bound, so its class is tolerance, with a number derived from the shortest step.
- **What it assumed.** Wires of 1,094 unknowns. The brief states it as an ESpice fact and never lists it as candidate, hook or dead.
- **Lesson.** A technique can fall between two lists. This is the largest such gap found in these sources.
- **What would improve or reopen it.** Next: reduce `housekeeping`'s signal nets at a 1 ps step and count nested dissection's pairs before and after, coupling capacitors as ports; then `tran_post_200` against its unreduced waveforms. Kill if pairs fall under 2x: eliminating interior nodes is what the factor does anyway, so the gain must come from the capacitance fill *not* kept.
- **Evidence.** [brief §2.2](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice), [round 1 D](../sources/lead/RESEARCH-challengers.md#d-considered-and-rejected), [r3 sources §1.1](../sources/r3/sources/REPORT.md#11-section-22-espice), [r4 bigdesigns §2](../sources/r4/bigdesigns/REPORT.md#2-larger-designs-how-the-numbers-move-with-size-m), [r5 timeloop C10](../sources/r5/timeloop/REPORT.md). Code: `examples/rc_reduction.py`.

**2026-12-22, campaign.** Run on two real layouts with real BSIM4, its line committed first (1.5 times fewer unknowns and 1.5 times less linear work inside the accuracy limit). Every wire node without a transistor that is fast enough goes, conductance passed on exactly, capacitance to first order. The nodes left move by 1.4 and 5.7 uV at a limit of 0.001 ps, 104 and 72 uV at 0.01 ps, 262 and 213 uV at 0.03 ps, where they leave the limit (177 uV on `digital_pll`: 1% of the total error). Capacitors multiply (6,154 to 9,604 at 0.01 ps), so the linear work with a thinned held factor goes from 5% less to 14% more. The gain the ledger hoped for was the fill of an exact factor, and the thinned L leaves that out without touching the circuit. On `mgmt_protect`, counted later: 73,201 unknowns to 43,880 at 0.01 ps (work 1.24 times less, 0.1 mV off) and to 27,913 at 0.1 ps (1.43 times less, 1.6 mV off); the time grid is not kept in either, and the line's 1.5 times is not reached. [report](../../../research/campaign/matrix/REPORT.md).

### lin-port-reduction Port reduction and Schur condensation of the linear part: DISCARDED

**2026-12-22, campaign, both paths.** The card's half stays open with cF08. For the record, the mesh with a port at every cell is one end of the range: on six layouts 20 to 81% of the unknowns touch a transistor (counted).

- **What it is.** Reduce every linear block to its ports, giving a small dense system.
- **Reasoning.** A supply mesh has a port at every cell, so the condensed block is dense in ports squared.
- **What it assumed.** Whole mesh as one block.
- **What would improve or reopen it.** Per net: signal nets have 2 to 20 ports. That is TICER's case.
- **Evidence.** [round 1 D](../sources/lead/RESEARCH-challengers.md#d-considered-and-rejected), [round 2 C](../sources/lead/RESEARCH-challengers-v2.md#c2-fit-to-each-simulator-kernel), [audit 3 §5.4](../sources/lead/round3-AUDIT.md#54-dead-measured-and-reproduced-here-unless-marked)

### lin-flat-tear Flat tearing by branch: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, priced: its dense border of cut currents is a chain a column long; at 678 columns and the 1.6 to 2.0 us a step measured on cards that is 1.1 to 1.4 ms, against 0.51 to 0.71 ms for the whole solve of a round. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Cut the circuit into equal parts and solve for the cut currents.
- **Reasoning.** The interface is too large and dense.
- **What would improve or reopen it.** See `ES-bbd`: cuts at the hierarchy, not at random.
- **Evidence.** [audit 3 §5.4](../sources/lead/round3-AUDIT.md#54-dead-measured-and-reproduced-here-unless-marked)

### F4 Nodal companion form inside an inductive mesh: OPEN

- **What it is.** Eliminate inductor currents so that an RLC mesh block becomes symmetric positive definite and Cholesky applies.
- **Reasoning.** Needed only when package or mesh inductance is extracted; then the torn solver's mesh block stops being definite.
- **What it assumed.** No inductive deck exists in the set.
- **What would improve or reopen it.** First inductive supply deck.
- **Evidence.** [brief §2.5](../sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research), [audit 3 §1.2](../sources/lead/round3-AUDIT.md#12-mismatches-stated-value-against-observed-value)

### L2 Shift and deflation for ill-conditioned mesh blocks: OPEN

- **What it is.** Factor a slightly shifted mesh block and remove the near-floating modes by projection.
- **Reasoning.** The f32 mesh factor suffers from nearly floating components, not from the condition number as such. The guard falls back to a direct solve, which is safe and slow.
- **What would improve or reopen it.** A real grid that the guard refuses.
- **Evidence.** [brief §2.5](../sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research), [audit 3](../sources/lead/round3-AUDIT.md#other-contradictions-found)

### B3 Exact products on tensor cores for wide fronts: pointer to B3

**Settled 2026-12-22.** One idea, one verdict: [B3](09a-precision-and-toolchain.md#b3-exact-product-fronts-on-tensor-cores-open). Below is this lane's reading, kept for its numbers. Its ledger row said: status closed: argued; Dead where f64 is native; best number 0.04 to 0.39 of native on A100, 0.07 to 0.35 on H100, 1.4 to 4.9x on L4 (measured on cards).

- **What it is.** Split f64 products into exact 8-bit integer products and recombine.
- **Reasoning.** Dead where f64 is native. On consumer cards it needs large square products, and real fronts are rank-k updates with k of 24 to 741 under borders of 500 to 1,600; pivot blocks over 128 wide hold under 5% of the flops.
- **Lesson.** "Front width" meant three different things in three reports.
- **What would improve or reopen it.** Rank-k updates of that shape under emulation, on an L4: unmeasured.
- **Evidence.** [round 2 B3](../sources/lead/RESEARCH-challengers-v2.md#b3-exact-product-dense-fronts-on-tensor-cores-new-the-owners-narrow-format-lead-applied), [brief §2.6](../sources/lead/circuit-core-build-prompt.md#26-gpu-claims-what-was-measured-on-cards-and-what-is-still-a-model), [r4 crossfield2 §1](../sources/r4/crossfield2/REPORT.md#1-hierarchical-matrices-hodlr-hss-h2-block-low-rank). Code: `front.exactProduct` is a known gap.

### G-sub Dense bottom subtrees to cut depth (round 3's F1 variant): DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, priced: 120 to 112 levels are 8 launches fewer of 120, and even at the 31 levels of the best form exact solves through a window's steps cost 5.8 ms a round on an H100, 2.8 times what a layout of 4,000 unknowns may spend. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Turn small subtrees into dense blocks.
- **Reasoning.** The depth of real designs is in the separator chain, not at the leaves.
- **What it assumed.** It looked good on the synthetic family.
- **What would improve or reopen it.** None.
- **Evidence.** [r4 bigdesigns §4.1](../sources/r4/bigdesigns/REPORT.md#41-inverted-pivot-blocks-on-amalgamated-supernodes-real-structure), [r4 bigdesigns](../sources/r4/bigdesigns/REPORT.md#killed-here)

### lin-loopgain Predicting N3 from gain or dropped ratios: DISCARDED

- **What it is.** Per-transistor Miller loop gain, or per-row share of dropped coupling, as admission tests.
- **Reasoning.** Neither separates; only the growth of the whole operator does (G3).
- **What would improve or reopen it.** None.
- **Evidence.** [r4 bigdesigns §4.2](../sources/r4/bigdesigns/REPORT.md#42-n3-on-every-design), [r4 bigdesigns](../sources/r4/bigdesigns/REPORT.md#killed-here)

### lin-lim Latency insertion for grids: DISCARDED

**2026-12-22, campaign, both paths.** On the CPU: closed, counted: the fastest time constant of a supply mesh is 1.4 fs on its own matrices, 370,000 explicit steps for 1 ns where ngspice takes 119. On a card: closed, counted: 370,000 steps in a row are over a second at one launch each, against 14 rounds for the whole window's solve of the same mesh.

- **What it is.** Add small inductors and capacitors so a grid can be stepped explicitly.
- **Reasoning.** The step is bound by the smallest root of LC, and the added parts change the circuit. No measurement.
- **What would improve or reopen it.** None planned; a grid factored once per step size costs little.
- **Evidence.** [round 1 D](../sources/lead/RESEARCH-challengers.md#d-considered-and-rejected)

### lin-sketch Randomised sketching for many-port reduction: DISCARDED (the result it would compute faster is not wanted)

**2026-12-22, campaign, both paths.** Random projections find the same few ports' behaviour for less set-up. The set-up was never the trouble: a network reduced to its ports is dense, and dearer than the sparse one it replaces (r3-port, lin-port-reduction).

- **What it is.** Compress a many-port network with random projections.
- **Reasoning.** Rejected in round 1 for lack of a source; round 4's ranks say meshes compress and logic does not.
- **What would improve or reopen it.** Only for the mesh block, whose factor is already cheap: low value.
- **Evidence.** [round 1 D](../sources/lead/RESEARCH-challengers.md#d-considered-and-rejected)

### core-ST1 Torn supply rails as the operating point's start: pointer to r5t-R2

**Settled 2026-12-22.** One idea, one verdict: [r5t-R2](03-operating-point-and-newton.md#r5t-r2-torn-rail-start-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status built; It belongs to 03(../03-operating-point-and-newton.md), and is here because it changes this topic's arithmetic: the mesh that justified five solver projects now needs two factors; best number 41 to 2 iterations, 540 to 40 ms, then 21.7 ms with the memo (measured in core).

- **What it is.** Give each node of a resistive supply net the voltage of its nearest source by resistance and solve the stages in signal order; then plain Newton.
- **Reasoning.** It belongs to [03](../03-operating-point-and-newton.md), and is here because it changes this topic's arithmetic: the mesh that justified five solver projects now needs two factors.
- **What it assumed.** Rails that drop under about 340 mV.
- **Lesson.** Five candidates (tiles, fronts, pipelined fronts, METIS, N2) were tuned on a case whose real fault was its start.
- **What would improve or reopen it.** Regulated supplies fall back to the ladder.
- **Evidence.** [r5 check §4](../sources/r5/check/REPORT.md#4-timeloop-r2-and-small-s4), [BENCH §24](../../BENCH.md#24-the-torn-start-on-supply-meshes-plan-step-3), [PLAN](../sources/lead/PLAN.md#step-3-operating-points-and-sweeps). Code: `operating_point/supplies.zig`.

### lin-capclass Coupling capacitors and gate charges as their own element classes: TAKEN

- **What it is.** Tag elements at circuit build so that a preconditioner can lump or keep them by pattern.
- **Reasoning.** Coupling is built (`lumpedSlots`). A mask that separates gate-charge stamps from channel stamps, which N3 and G2 need, was requested of the device contract and is not built.
- **What would improve or reopen it.** Only with G2.
- **Evidence.** [r3 netlists delta](../sources/r3/netlists/DELTA.md#new-or-changed-hooks), [DECISIONS TK2](../../DECISIONS.md#torn-circuit-classes-n2-the-solve-forms-in-the-spine-plan-phase-4b), [brief §4.4](../sources/lead/circuit-core-build-prompt.md#44-device-contract). Code: `core/classes.zig`, `torn_krylov/tear.zig`.

### cA12-mor2 Balanced truncation, trajectory models, vector fitting: DISCARDED for speed (its vector fitting is a feature)

**2026-12-22, campaign, both paths.** Three things in one row. Balanced truncation and a trained nonlinear model buy speed with error, on networks where exact elimination now takes all of it (r5s-S7, measured) or where there are no ladders to reduce. Vector fitting is how sampled S-parameters could enter a transient at all: a feature, with no plan step.

- **What it is.** Three reductions beside moment matching: drop states that are hard to reach and to observe; weight linearisations along a training run (TPWL, for nonlinear blocks); fit a rational function to sampled S-parameters and enforce passivity.
- **Reasoning.** The collection gives each one line. Balanced truncation has an error bound and costs the cube of the size, so it suits blocks under a few thousand states. TPWL is only as good as its training run. Vector fitting is not a speed idea: it is how measured S-parameter data (packages, inductors) would enter a transient at all.
- **Assumed; does it still hold?** The core has no element for sampled data. ESpice's `sparam_1` to `sparam_4` are among the models our mapping refuses (BN-Models).
- **Improve or reopen.** A user with a Touchstone file: fit it outside, stamp the poles as R, L and C. For speed, compare balanced truncation with TICER on one extracted net under 2,000 nodes.
- **Evidence.** [A12, 2.5](../sources/collection/analyses/12-exponential-integrators-and-mor.md#25-other-reduction-methods-in-one-line-each). Added 2026-12-22 by the check: no row, verdict or topic held it.

### mx-incomplete A thinned sparse factor of the device-free matrix: TAKEN (cut 1e-3)

- **What it is.** The held matrix of [Y5c](#y5c-device-free-symmetric-factor-as-preconditioner-taken-where-a-factor-is-dear-counted-timed-on-one-core) factored in a sparse L D L' in f32, left-looking, on the given order; an entry of L under 1e-3 is left out as soon as its column is made. The matrix is one of branches (nothing positive off the diagonal, no negative row sum), for which such a factor exists whatever is left out (Meijerink and van der Vorst, 1977).
- **Reasoning.** With 13 factors a transient the sweeps are the cost, and the exact L is nearly all small numbers.
- **Measured** (one EPYC 9654 core, one container; the stop of the report, with ce-publish). `logic_10k`: 1,671 sweeps of 45 us, linear part 176 ms; at a cut of 1e-2 1,673 of 39 us, 157 ms; the full L 398 ms. `mgmt_protect`: 10.1 s at 1e-3, 17.5 at 1e-2, 32.2 with the full L. On its committed line: 3.2 times cheaper than Y5c there (line 3), iterations equal (line 5% more), 5.8 to 8.8 sweeps an iteration on the three others (line 10). It passes at 1e-3 and fails at the 1e-2 the idea file starts from (1.8 times).
- **Accuracy.** Iterations 15,986 against 15,985 with exact solves on 21 full cases, 7,683 against 7,683 on twelve circuits it had not seen; added error at most 0.004 of the limit; no fallback.
- **Cores.** The sweep of `logic_10k` splits into subtrees for 2.3 times at 8 cores and no more (18 us).
- **Lesson.** Layouts were called thick for five rounds by counting the entries of an exact factor. What a solve needs of them is a few percent.
- **What would improve or reopen it.** Lanes of like-shaped rows (D-SO5) in the sweep; admission by the price of a factor.
- **Evidence.** [report](../../../research/campaign/matrix/REPORT.md), `research/testbed/ideas/mx-incomplete.cpp`.

### mx-models Several kept models a transistor: DISCARDED

- **What it is.** A transistor that wakes tries its older models first, each by the unchanged replay budget; the nearest that serves takes the present one's place.
- **Reasoning.** Over half of a quiet chip's evaluations answer coupling alone. If the voltages came back to where they were, old models would answer them.
- **Measured** (counts). Two models answer 1.4 to 6.3% of the wakings, four 2.4 to 8.0%, eight 3.2 to 8.6%, on both layouts in use, both old decks and `logic_10k`.
- **Lesson.** Quiet voltages drift, they do not ripple: 46 to 48% of these wakings creep one way by some 3 mV in 40 steps, 11 to 13% return.
- **What would improve or reopen it.** A model that follows the drift: second order from the last two points, with a bound on the rest.
- **Evidence.** [report](../../../research/campaign/matrix/REPORT.md), `models=` in `research/testbed/ideas/a-wires.cpp`, `drift.py`.

### mx-whole A thinned factor of the whole matrix where steps are long: TAKEN (whole=1, renew=25)

- **What it is.** Before the first sweep of a solve the exact matrix is compared with the device-free one. Where 1% of its rows are further than their own diagonal from it (`whole=1`), a thinned L U of the matrix itself is held, one for each factor of two of the step. A solve that has spent the price of such a factor (25 sweeps) makes one of its own matrix (`renew=25`).
- **Reasoning.** At long steps capacitance no longer rules the matrix, so a factor that knows no device state needs 20 to 35 sweeps an iteration and then an exact fallback.
- **Measured** (counts, two layouts in six stretches each). No exact fallback and at most 36 directions a solve, against up to 77 fallbacks and 102 directions; 1.5 to 2.0 times the unstretched deck's cost an iteration against 1.8 to 4.9. Choosing ahead is worth it: with renewal alone the cost is up to 6.1 times.
- **Accuracy.** Steps, rejections, iterations and error as the exact solver's on eleven decks of twelve, then once on five unseen ones: `mgmt_protect` twice, `mesh_600` and `tran_post_2k` pass. `digital_pll@100` and `logic_1k_rc@100` cannot judge: 1e-12 V of noise, or another machine, moves the exact solver there past the same limits.
- **What would improve or reopen it.** A stop that sees a net held by nothing: some ten solves a run, none that closes a step, end far from done (both forms).
- **Evidence.** [report](../../../research/campaign/matrix/REPORT.md), `research/testbed/ideas/mx-whole.cpp`; on the tree `research/testbed/engine/held_linear.hpp`.

**2026-12-23, candidate A on several threads.** The factor is made and swept node by node of the tree, by the whole team, with the same bits on 1, 2 and 4 threads. Ten stretched layout decks take 0.68 of the loop on one core and 0.48 on two (EPYC 9V74; 0.63 at home on one); `logic_10k@30` and `gpio_control_block@30`, which no setting was chosen on, gain 1.16 and 1.30 times on one core. Decks of short steps, the two layouts in use among them, neither gain nor pay.
*The choice ahead of the first sweep is dropped:* each part was priced by leaving it out, and without that one all twelve long decks are 1 to 3% quicker. The core was right not to build it.
*Accuracy: first missed, then met.* On `digital_pll@30` it had 2.0% of ngspice's own total error more than today's form (120 runs each; 0.5% allowed). The cause was the way of judging. With replay off both forms walk the exact solver's path to the digit; with it, last digits decide which devices at their budget wake, and the runs, all at one tolerance, saw few paths. By pairs of runs at tolerances moved by 0.1%, a rule fixed before new runs: -0.03 ± 0.06%, -0.10 ± 0.14% and -0.04 ± 0.05% on `digital_pll@30`, `@100` and `^100` (780 pairs).
*Lesson:* on a deck whose grid moves one run judges nothing, nor do many at one tolerance: the exact solver scatters by 6% there. Pairs at moved tolerances do (`paired.py`).

**2026-12-22, core.** `renew=25` is built; `whole=1`, the choice ahead of the first sweep, is not: after one renewal a length of step has such a factor anyway. No testbed case needed one by default, so its time in the core is unmeasured; in candidate A choosing ahead takes 0.65 of the time on ten stretched layouts, which is the reason to build it here.

### mx-squeeze An exact factor, squeezed for the sweeps: DISCARDED (for mx-incomplete)

- **What it is.** Y5c's factor is made exactly; what the sweeps read keeps 8 bits an entry (one scale for 64 rows of a column) or loses the entries under a cut.
- **Reasoning.** It showed how little of L matters: at a cut of 1e-2 2.8% of the entries of `mgmt_protect` are left for 1.14 times the sweeps, 8 bits cost 1.01 times. Its line (half the entries, 1.25 times) was passed. But [mx-incomplete](#mx-incomplete-a-thinned-sparse-factor-of-the-device-free-matrix-taken-cut-1e-3) leaves the same entries out while the factor is made, and so saves the fronts as well: factors of `mgmt_protect` take 878 ms a run against 1,989.
- **What it assumed.** The counts were taken at a stop that was later found too loose; the ratio of sweeps was not taken again at the present one.
- **What would improve or reopen it.** 8 bits on top of a thinned L, where memory binds.
- **Evidence.** [report](../../../research/campaign/matrix/REPORT.md), `research/testbed/ideas/mx-squeeze.cpp`.

### mx-inverse A thinned inverse of the thinned factor: TAKEN (up to a few thousand unknowns; not timed yet)

- **What it is.** Z = L^-1 of [mx-incomplete](#mx-incomplete-a-thinned-sparse-factor-of-the-device-free-matrix-taken-cut-1e-3), entries under a cut left out as they are made, so that the held solve is Z' D^-1 Z: two sparse products in f32.
- **Reasoning.** The sweeps of a thinned L split over cores for 2.3 times and then their chain binds. A held matrix need not be inverted exactly.
- **Counted** (its line: under 4 times the entries read of the sweeps, on `logic_10k` and `digital_pll`; passed on both). `logic_10k`, cut 0.1: 13,859 entries held, 1,844 applications, 0.75 times the entries of 1,671 sweeps; cut 0.03: 22,276, 1,712, 1.1 times. `digital_pll`, cut 0.03: 51,988, 5,260, 3.0 times. `caravel_clocking`: 64,494, 4,314, 3.1 times. `mgmt_protect`, cut 0.01: 1.57 million, 4,531, 3.9 times. Iterations within 1% of exact solves, 1.6% over on `caravel_clocking` at the cut of 0.03.
- **What it assumed.** That a product's entry costs what a sweep's does. Nothing of it has been timed.
- **What would improve or reopen it.** The time on 8 to 32 cores. The unseen circuits have not met it.
- **Evidence.** [report](../../../research/campaign/matrix/REPORT.md), `research/testbed/ideas/mx-inverse.cpp`.

**2026-12-23, for the card's loop, measured.** Made from the core's own thinned factor, its triangle inverted by columns (`research/campaign/card/core/inverse.zig`; its line committed first). At most 10 ms on four cores was asked: 8.1, 7.9 and 2.9 ms on `digital_pll_use`, `caravel_clocking_use` and `logic_10k`, the longest single length 10.0. At most 5% more applications: +1.8, +0.6 and -0.6%. **What the factor leaves out counts, what the inverse leaves out hardly does:** with the core's own cut of 1e-3 the making takes a third, but `digital_pll_use` 60% more applications; the card's takes 1e-5. `tran_post_2k` took 76 ms, 75 of them in one node of 10,958 rows whose triangle was walked for every column; held-met (branch `held-invert`) makes it 6.8. In the loop two products take some 40 us of an application on an RTX 3070.

### mx-window A window of steps on thinned held inverses: DISCARDED (its line missed on digital_pll; open for others)

- **What it is.** r5w-W's coupled system solved for all steps at once by GMRES, the coupling in time exact in the product and left out of the preconditioner (or walked there, step after step).
- **Reasoning.** One step at a time `digital_pll` prices at 85 ms of linear part on 16 cores, twice what 50 times ngspice on 16 threads allows.
- **Counted**, with ce-publish and a stop at 1e-3 of the first residual, the price fixed before the run. `digital_pll`: width 8, 102 rounds (79 with exact solves), 1,384 applications, 45 ms; walked, 102 ms; width 16, 80 ms. `caravel_clocking`: width 8, 70 rounds (64), 795 applications, 28 ms. The line was 40 ms on `digital_pll` with rounds within 5%: missed on both counts.
- **Accuracy.** Within 1 uV of exact solves one step at a time on both layouts; 0.8 mV on the latch at width 16, where ngspice itself is 0.5 mV off. No class was taken.
- **Lesson.** The loose stop pays in rounds: a cheaper application was bought with 29% more of them.
- **What would improve or reopen it.** The `card` batch couples blocks in time and needs 44 rounds and 956 applications at width 32. On 16 cores its blocks have not been priced.
- **Evidence.** [report](../../../research/campaign/matrix/REPORT.md), `research/testbed/ideas/mx-window.cpp`, `research/campaign/matrix/logs/mx-window.jsonl`.

### held-met A node's inverse by the rows a column meets: DISCARDED

**2026-12-24.** Kept for the card path, which needs a factor for every held inverse, and it gives that path nothing: 1.010, 1.003 and 0.999 of the time on three circuits, the same bytes. So it stays on its branch.
- **What it is.** Above the parts a node is solved by its triangle's thinned inverse (HF7), made column by column. The making walked every row of the node for every column to find those that are not zero. A bit a row now gives them, ascending.
- **Reasoning.** A session does not pay it today: the planner solves `tran_post_2k` exactly. But one node holds 10,958 of its 10,990 rows, and there the walk was 67 of the 67 ms; the card's path makes four such inverses a run. The order of the sums does not change, so neither do the bytes.
- **Evidence (Zen 2, four cores, ALONE, 2026-12-23).** `tran_post_2k`'s whole held inverse 67.3 to 6.8 ms; those of `digital_pll_use`, `caravel_clocking_use` and `logic_10k` as before to the scatter. Whole runs of the eight decks the planner gives the held factor: 0.998 at four workers, 0.999 at one, by geometric mean. Single circuits read up to 1.013 in seven pairs; the four above 1.00 at four workers read 0.995 to 1.002 in 15 to 25.

### rep-wires Small wires merged until a layout folds again: DISCARDED

- **What it is.** Wires under a limit are merged, then [rep-fold](04a-steps-and-skipping.md#rep-fold-a-circuit-folded-by-its-symmetry-taken-build-now-off-for-the-analyses-that-see-one-of-many) is asked again.
- **Reasoning.** A layout does not fold because its cells differ in what they are joined to, not in their wires alone. With every wire merged and every value rounded to 5%, `digital_pll` has 1.09 times fewer classes than elements and `caravel_clocking` 1.15.
- **Where it folds it is wrong.** `sampler_10k` folds 296 times once its wires of 10 to 20 ohm are gone, 16.8 mV rms off; a converter with 0.5 ohm of ground wire 45 times, 79 mV rms off, for the drop along that wire is its error. The two layouts lie 0.35 to 3.4 mV rms off with wires under 5 ohm merged, against 0.01 and 0.58 mV that the engine is off today.
- **Bounds from the literature do not help.** Approximate differential equivalence (Cardelli and others, 2018, read) gives a guaranteed bound for polynomial equations; it was shown on a linear tree of resistors and capacitors with a tolerance of 0.01%, explains "perturbations up to ca 0.1% at best", took 474 s for a tree of depth 7 and passed three hours at depth 8. Clustering with an
  error bound (Monshizadeh and van der Schaft; Jongsma and others) is for linear networks with an almost equitable partition; nearly equal oscillators (Sorrentino and Pecora) are judged for stability, not bounded. None speaks of a transistor or of percents.
- **On a card.** The same: fewer rows, the wrong answer.
- **What in it is independent.** The union of nets is a chain on one core, milliseconds; the refinement is rep-fold's.
- **Evidence.** measured, `research/near/logs/merged.txt`, 28 December 2026. What the same contraction is good for is a start: [rep-start](03-operating-point-and-newton.md#rep-start-an-operating-point-begun-from-the-circuit-without-its-wires-taken-build-now).
