# DELTA: lane `bigdesigns` (round 4)

Counts, measured here; real sky130 structure, synthetic device values (5–7 draws).

## Facts to add or correct
- Real-structure table, widen "100k–150k unknowns" to 73k–795k (seven designs, largest 661k transistors): direct work 813–15,157 × nnz(A); F/n 5,717–116,509; depth 1,103–6,852 columns, 120–1,209 fundamental supernodes; widest front 615–3,521 with 67–98% of flops in columns ≥ 256 wide.
- Nested dissection: 0.38–0.55 of AMD's flops above 70k unknowns.
- Amalgamated inverted pivot blocks, real structure: ≤ 64 columns leave 25–126 levels per triangle at +20–46% entries; ≤ 256 columns, 15–36 at +34–69%.
- Real RC grids (SRAM-PG, 76k and 4.9M nodes, nothing synthetic): F/n 12 and 53 at DC; 518 and 17,855 with their coupling capacitors (42× and 337× the factor flops). 76k grid: condition 1.2e9 raw, 1.8e6 scaled; f32 factor needs 3–4 refinement steps; best of five multigrid set-ups costs 225 direct solves.
- N3's "25,374 blocks, largest 92" depends on exact gm cancellation in the value model; a 1% spread gives a largest block of 4,395 (housekeeping), up to 314,021 (caravel_core).
- Published fill density is 0.6–9.9 on 19 of 22 circuit matrices (arXiv 1601.05725); ours 8.7–30.3. Reachable public matrices stop at 99k unknowns.

## Win-table changes
- Post-layout single run, H0/H1: reference unchanged; one candidate, N2: 7–17× on logic of 126k–795k unknowns, 3–13× on memory arrays, 1.6–2.1× under heavy switching, 17–42 iterations rising with size. Remove B1. N3 moves to hooks (28–62× on 2 of 10 designs; fails on memory arrays and above 500k unknowns).

## New or changed hooks
- G1: width cap B for amalgamated inverted pivot blocks, per backend.
- G2 (N3i): keep capacitor entries inside each one-way block (caravel_core: no convergence to 43 iterations, 30×).
- G3: growth-rate probe (24 preconditioner solves, threshold 10: 66 of 70 cases classified).
- N2 budget: 2 × 45 Krylov vectors.

## New open decisions
- Restate N2's kill test as gain in time.
- Whether a grid's transient factor may lump coupling capacitance (untested).
- "f32 free to 1e7": name the scaled condition number or the first-solve error.

## Confirmed
- Mesh is not the cause of thickness (wire-interior pivots 59–82% of flops).
- 2g + 4 rule: F/nnz(L+U) 93–555 against 38–88.

## Refuted
- B1 as a candidate: fill test fails on six of six designs above 70k unknowns.
- N3 as a logic-design winner.
- "Real power grids are thin" for transient.

## Still unknown
- Real BSIM Jacobians; any time or GPU measurement; step sizes other than 10 ps above 163k; IBM grids; circuit matrices above 100k unknowns.
