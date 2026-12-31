# 07. Large and post-layout circuits

Verdicts with reasoning: [07](verdicts/07-large-and-post-layout.md). The one-matrix kernels: [06](06-linear-solver.md). Index: [ideas.tsv](ideas.tsv).

## The answer

1. Extracted logic is far thicker than any synthetic deck: 813 to 15,157 multiply-adds per matrix entry for one refactor ([r4 bigdesigns §2](sources/r4/bigdesigns/REPORT.md#2-larger-designs-how-the-numbers-move-with-size-m)). The cause is the **wires and their coupling**, not the supply mesh.
2. Order with multilevel nested dissection, admitted by counted pairs: 0.38 to 0.55 of minimum degree's work above 70,000 unknowns with METIS.
3. Factor it in tiles; on such fronts more cores should pay, which is untested in our core.
4. Where a supply mesh exists and one refactor costs over 2g + 4 solves, use N2: tear the mesh, lump coupling in the preconditioner only, iterate on the exact matrix, keep a direct fall-back. Real gains so far: 2.2 to 2.9x in time.
5. At today's evaluation cost the linear solve is nearly the whole run on these circuits: about 12 ms of evaluation for RAM128's 163,000 transistors on one core, against roughly 0.1 to 0.2 s for its refactor, and 0.7 to 1.5 s for `housekeeping`'s with 9 ms of evaluation (arithmetic from [r4 bigdesigns §2](sources/r4/bigdesigns/REPORT.md#2-larger-designs-how-the-numbers-move-with-size-m), 76 ns and 0.1 to 0.2 ns a pair).
6. So the open questions with the largest pay-off are: remove wire nodes before simulating (TICER), share one factor over many states (Y5c, stale factor, B2), and spread wide fronts over cores.

7. Taking a layout's wires away does not make its cells equal again and costs millivolts ([rep-wires](verdicts/07-large-and-post-layout.md#rep-wires-small-wires-merged-until-a-layout-folds-again-discarded)); what is left is a good start for its operating point ([rep-start](verdicts/03-operating-point-and-newton.md#rep-start-an-operating-point-begun-from-the-circuit-without-its-wires-taken)).

## What to do

**Ordering.** At the symbolic step count minimum degree. If its pairs times the expected refactors can repay the attempt, order again by nested dissection (compress equal rows, coarsen by heavy edges with two-hop pairs, several grown bisections, two-sided node refinement at every level, leaves of 120 by minimum degree) and compare pairs without building either factor. Constants in `plan/ordering.zig`: the ordering costs about 2,500 pairs an entry, the symbolic walk about 3 pairs a pair. On a card compare depth instead.

**N2, the torn solver.**

1. At circuit build tag supply meshes (resistive components of at least 64 unknowns that hold a supply, taps included) and coupling capacitors.
2. Preconditioner `[A_LL~ 0; A_GL P_GG]`: `A_LL~` is the cell block without the slots that hold only coupling capacitors (their diagonal stays); `P_GG` is the mesh block, in f32, refreshed when the step size changes (0.03 to 0.16% of a full factor).
3. Flexible GMRES in f64 on the exact Jacobian. Stop when every row is within `reltol |b| + abstol` (or `vntol`).
4. Give up after half of pairs over nnz(L+U) less 4 iterations, at most 45, and solve directly. The fall-back needs a *resumed, pruned* factor, or it eats the gain.
5. Admit by one trial solve per topology that measures g and the mesh's scaled condition. Code: `run/admission.zig`.

**Supply meshes at the operating point.** Start from torn rails: 2 iterations instead of 26 to 61. See [03](03-operating-point-and-newton.md).

**Supply grids alone.** A stored direct factor. Default multigrid costs 112 to 225 direct solves per solve. With extracted coupling the transient matrix is 42 to 337 times dearer: lump that coupling in a preconditioner (untested).

## What we measured

Structure of real designs, nested dissection, 10 ps step. Counts ([r4 bigdesigns §2](sources/r4/bigdesigns/REPORT.md#2-larger-designs-how-the-numbers-move-with-size-m), [r4 bigdesigns §4.1](sources/r4/bigdesigns/REPORT.md#41-inverted-pivot-blocks-on-amalgamated-supernodes-real-structure), [r4 bigdesigns §4.3](sources/r4/bigdesigns/REPORT.md#43-n2-and-b1-against-round-3s-kill-thresholds)).

| Design | Unknowns | Pairs a refactor | over nnz(L+U) | Depth: columns; supernodes; blocks of 64 | Widest front | N2: iterations; gain |
|---|---|---|---|---|---|---|
| `mgmt_protect` | 73,201 | 4.1e9 | 304 | 2,183; 301; 44 | 1,324 | 23 to 24; 52 to 56x |
| `housekeeping` | 125,541 | 7.2e9 | 349 | 2,974; 408; 58 | 1,879 | 17 to 21; 6.8 to 7.1x |
| RAM128 | 152,974 | 8.8e8 | 93 | 1,103; 120; 25 | 615 | 23 to 49; 1.6 to 4.4x |
| RAM256 | 339,059 | 6.6e9 | 196 | 2,408; 293; 51 | 1,320 | 21 to 81; 2.1 to 12.8x |
| `mgmt_core_wrapper` | 511,620 | 6.0e10 | 500 | 4,931; 642; 95 | 2,760 | 31 to 42; 7.7 to 8.5x |
| `caravel_core` | 794,746 | 6.1e10 | 555 | 6,852; 1,209; 126 | 3,521 | 35 to 38; 16.3 to 17.5x |

Fronts are wide but their pivot blocks are narrow: 24 to 741 pivots under borders of 500 to 1,600, and blocks over 128 wide hold under 5% of the work ([r4 crossfield2 §1](sources/r4/crossfield2/REPORT.md#1-hierarchical-matrices-hodlr-hss-h2-block-low-rank)). The kernel that matters is a rank-k update of a tall, narrow panel.

Our nested dissection against METIS, pairs, ours counted in core ([log](ordering-counts-linear.tsv), first published here):

| Design | Minimum degree | METIS | Ours | Ours over minimum degree | Symbolic step, minimum degree; ours |
|---|---|---|---|---|---|
| `mgmt_protect` | 7.58e9 | 4.18e9 | 4.30e9 | 0.57 | 16.9 s; 9.9 s |
| `housekeeping` | 1.21e10 | 6.45e9 | 7.44e9 | 0.61 | 26.2 s; 17.0 s |
| RAM128 | 1.70e9 | 9.45e8 | 1.19e9 | 0.70 | 3.9 s; 3.7 s |

These symbolic times are from before symmetric pruning.

N2 in time, one core, against the faster direct order ([BENCH §16](../BENCH.md#16-n2s-kill-test-a-gain-in-time-against-the-direct-solve)):

| Case | Direct | N2 | Gain | Counted gain |
|---|---|---|---|---|
| SRAM array on a mesh, 73,731 unknowns, square-law devices | 790 ms | 364 ms | 2.2x | 13x |
| BSIM4 grid on a mesh, 3,940 | 941 ms | 329 to 379 ms | 2.5 to 2.9x | 14.5x |
| Thin ring and chains without a mesh | | | 0.6 to 0.9x | |

Since then the direct side gained tiles, pruning and better matching (replay 1.7x faster on the array, 8x on the grid), so **these gains are out of date** and N2 has to be timed again before it is trusted.

## Closed, and why

- B1, tearing the mesh only: the rest stays thick; fails its fill test on six of six designs. Its 15 to 48x came from a synthetic generator.
- N1, lumping only: the mesh stays.
- N3, one-way stages: 28 to 62x on two designs, failure on memories and above 500,000 unknowns; its tiny blocks were an artefact of the value model.
- Hierarchical and low-rank exact factors: separators of logic have no low rank.
- Multigrid, conjugate gradients, randomised Cholesky, sparsifiers for meshes of this size: a stored factor is two orders cheaper.
- Fixed splitting with a wires-only factor: diverges above 0.8 ps on real structure.
- Port reduction of a whole mesh, flat tearing: dense interfaces.
- Exact products on tensor cores: wrong shape, and dead on A100 and H100.
- A ladder of mesh factors: refactoring the mesh is nearly free.

## Open

Ordered by expected gain over cost of the test.

| Question | Why it may pay | Test and kill line |
|---|---|---|
| **TICER** before simulation [TICER](verdicts/07-large-and-post-layout.md#ticer-rc-reduction-before-simulation-discarded-for-mx-incomplete) | wire nodes hold 59 to 82% of the pairs; shrinks every region at once; closed only on a circuit with nothing to save | reduce `housekeeping`'s nets at 1 ps, count pairs; kill under 2x |
| **Y5c**, one device-free factor for all states [Y5c](verdicts/07-large-and-post-layout.md#y5c-device-free-symmetric-factor-as-preconditioner-taken-where-a-factor-is-dear-counted-timed-on-one-core) | the only factor every lane, iteration and equal step can share; 9 to 16 iterations at 1 ps | iterations at 0.5 to 5 ps on four designs, then 16 states on one factor; kill if g over 30 at 2 ps |
| **Plain stale factor** [es-stale](verdicts/03-operating-point-and-newton.md#es-stale-stale-factor-under-gmres-discarded-for-y5c-it-stays-the-way-out-at-long-steps) | its reopen bar (10 solves a factor) is beaten 9 to 55 times over; never run on real structure | g after 1, 5, 20% of devices change; kill over 40 |
| **Threads on wide fronts** [ES-N1](verdicts/06a-linear-solver-factor.md#es-n1-dense-tail-factored-right-looking-on-every-core-open-re-judge) | 8.5 to 14x on a 1500/500 front, real cores | tree plus tiled trunk on `housekeeping`; kill under 8x at 16 |
| **Block low-rank at 1e-2** [Y1b](verdicts/07-large-and-post-layout.md#y1b-block-low-rank-at-1e-2-as-a-preconditioner-discarded-for-mx-incomplete) | 0.10 to 0.37 of the flops; no mesh or element classes needed | MUMPS or STRUMPACK as is; kill over 20 iterations |
| **Keep the largest couplings** in N2 [lin-drop](verdicts/07-large-and-post-layout.md#lin-drop-dropping-weak-couplings-from-the-factor-by-size-discarded-as-a-pre-pass-for-mx-incomplete) | all-or-nothing lumping is where stress hurts | keep 1, 5, 20%; count fill and g on RAM128 |
| **Bordered blocks** along the design's hierarchy [ES-bbd](verdicts/06c-linear-solver-reuse-solve-sweeps.md#es-bbd-bordered-block-diagonal-form-with-block-bypass-discarded-the-border-costs-more-than-the-whole-factor) | unchanged blocks skip, equal blocks batch | border pairs on RAM256; kill over 30% |
| **B2 with N2's block** [B2](verdicts/07-large-and-post-layout.md#b2-one-mesh-factor-for-all-lanes-thin-cells-per-lane-open-re-judge) | per-lane factor at most 12% of the whole | 16 BSIM4 corners; kill under 2x |

Also open, not ranked: [G2](verdicts/07-large-and-post-layout.md#g2-n3-keeping-capacitors-inside-each-block-n3i-discarded-one-step-at-a-time-over-a-window-it-is-cg-couple) for logic designs, [r5s-S7](verdicts/02a-formulations.md#r5s-s7-ladder-condensation-open) for regular wire ladders. Transients on a stiff mesh complete in our core since DECISIONS SC6, but N2's gain in time over one is unmeasured ([RQ-38](verdicts/12f-time-loop-and-skipping-decisions.md#rq-38-transient-on-a-stiff-supply-mesh-taken-a-defect-of-ours-fixed)).

Weak evidence, to keep in mind:

- All iteration counts use synthetic conductances. No production model has met an extracted design, though it is called the most valuable test in three reports.
- One process, one flow, one extractor with every coupling kept. Public circuit matrices fill 0.6 to 9.9 times, these 8.7 to 30.3 ([r4 bigdesigns §3](sources/r4/bigdesigns/REPORT.md#3-public-circuit-matrices-m-and-p-where-said)): vendors may feed simulators a thinner net list, which TICER would imitate.
- One step size above 163,000 transistors. g of N2 rises as steps shrink, g of Y5c falls, so the two may complement each other.
- Counted gains shrink 2 to 6 times in seconds.
- N2's old kill line of 30 iterations fails on the largest designs; the line is now time ([brief §6](sources/lead/circuit-core-build-prompt.md#6-open-decisions-take-the-default-log-it)).

**Published sizes for meshes** (added by the check, 2026-12-22; [r3 literature 1.1](sources/r3/literature/REPORT.md#11-power-grid-and-circuit-multigrid)): PowerRush solves a static grid of 60 million nodes in 150 s and 22 GB by aggregation multigrid under conjugate gradients, a size no direct factor holds. A multigrid hierarchy used **alone**, without smoothing, left up to 1% of error at DC and 16% in a transient, so a mesh method belongs inside a preconditioner. Reductions nobody tried: [cA12-mor2](verdicts/07-large-and-post-layout.md#ca12-mor2-balanced-truncation-trajectory-models-vector-fitting-discarded-for-speed-its-vector-fitting-is-a-feature).

## Where it lives in the code

| Part | Module | State |
|---|---|---|
| Nested dissection | `src/solver/linear/sparse_lu/nested_dissection/` | built; oracle is METIS's count on `gpio_control_block` in `tests/orderings.zig` |
| Admission by counts, N2's trial | `src/session/run/admission.zig`, `src/session/plan/ordering.zig`, `registered.zig` | built; no document describes it |
| Torn Krylov | `src/solver/linear/torn_krylov/`, `gmres.zig`, `core/classes.zig` | built, chosen by the planner where a mesh exists |
| Torn rails | `operating_point/supplies.zig` | built |
| Parallel factor, RC reduction, Y5c, B2, low rank, bordered blocks | | missing, in no plan item |
| Inductive meshes (F4), deflation (L2) | | hooks |

Examples: `torn_krylov.py`, `dissection_and_blocks.py`, `rc_reduction.py` in [examples](examples/). The ten design patterns and METIS orders are in `/home/claude/work/ordering-data`, outside the repository; the builders are in `/home/claude/work/out/round4/bigdesigns`.

## References

- Li and Shi, DATE 2005: stale factor with GMRES on a mesh, 3.05 to 7.61x over SPICE3. Read.
- Cheng and Zhu, US 7,555,416: linear networks solved apart by multigrid, by relaxation. Claims read; displayed as expired.
- Claus and others, ACM TOMS 49(3), 2023: no low-rank gain on two circuit matrices, about 2x from lossy compression. Read.
- Booth and others, Basker, arXiv [1601.05725](https://arxiv.org/abs/1601.05725): fill of 22 circuit matrices. Read.
- SRAM-PG, arXiv [2404.05260](https://arxiv.org/abs/2404.05260): real extracted power grids to 4.9M nodes. Read.
- Liang and others, arXiv [2505.02977](https://arxiv.org/abs/2505.02977): randomised Cholesky against multigrid on a card. Read.
- Gao, Kyng, Spielman, arXiv [2303.00709](https://arxiv.org/abs/2303.00709). Read, first half.
- Liu, Yu, pGRASS-Solver, IEEE TCAD 42(9), 2023: one sparsifier for all time steps, 32.4x over CHOLMOD. Read, tables not extracted.
- White and others, UCB/ERL M85/65: tightly coupled nodes belong in one block. Read.
- Karypis and Kumar's METIS 5: followed by the code; no paper opened in these sources.
