# Round 4, lane `bigdesigns`: larger and more varied real structure

All figures are multiply-add or level counts, not times. No GPU was used. Labels: **[M]** measured here, **[R3]** round 3 (reproduced here where said), **[P]** published, source opened this session, **[A]** argued. "Draw" means one set of synthetic device values (section 1.2). Gains are against the best-ordered direct solve (refactor plus one solve, nested dissection) and include GMRES orthogonalisation.

## 0. Verdicts

1. **Round 3's numbers do not hold above 163k transistors; real designs get thicker and deeper with size.** Three new designs of 339k, 512k and 795k unknowns (380k to 661k transistors): F/n 19,443 / 116,509 / 76,509 (round 3: 5,717 to 57,465); direct work 2,752 / 15,157 / 12,084 times nnz(A); depth 2,408 / 4,931 / 6,852 columns and 293 / 642 / 1,209 fundamental supernodes; widest front 1,320 / 2,760 / 3,521 [M].
2. **Nested dissection gains more with size**: 0.47, 0.38, 0.38 of AMD's flops on the three new designs (0.49 to 0.55 at 73k to 153k) [M].
3. **B1 is dead.** Its fill test (limit 0.3) fails on all six designs above 70k unknowns: 0.35 to 0.67. Gain 1.3 to 2.2x where run; bounded by 1.5x and 1.9x on the two largest [M].
4. **N2 is the one torn-Krylov candidate that survives size and value changes.** At least 2x on 58 of 59 design-draws above 1k unknowns; 7 to 17x on logic designs of 126k to 795k unknowns; 2.9 to 12.8x on two memory arrays (1.6 and 2.1x under stress). Its iteration count grows with size, 17 to 24 at 73k to 153k, 31 to 42 above 500k, so it crosses round 3's 30-iteration kill line while its gain rises [M].
5. **N3 is not a class winner.** It stays within 40 iterations in every draw on 6 of 10 designs and gives 28 to 62x on two of them (housekeeping, mgmt_protect). It misses that line on both memory arrays (13 of 14 draws) and on both designs above 500k unknowns (13 of 14 draws), often with no convergence at all. Its small blocks are an artefact: they rest on exact cancellation in round 3's device values (section 4.2) [M].
6. **Solve depth with amalgamated inverted pivot blocks, on real structure**: pivot blocks of at most 64 columns leave 25 to 126 levels at +20 to +46% stored entries; at most 256 columns, 15 to 36 levels at +34 to +69% (fundamental supernodes: 120 to 1,209) [M].
7. **Real RC power grids were reached (SRAM-PG).** Thin at DC (F/n 12 and 53). With their real coupling capacitors the transient matrix costs 40 to 340 times more to factor (F/n 518 and 17,855 under AMD). Direct still beats five multigrid configurations by 225 times or more per solve on the 76k-node grid [M].
8. **Public circuit matrices outside the blocked hosts stop at 99k unknowns.** Ten were reached; only ASIC_100k is thick [M]. A published table of 22 circuit matrices up to 6.2M unknowns has fill density 0.6 to 9.9 on 19 of them [P]; the designs measured here have 8.7 to 30.3.

## 1. Data

### 1.1 What is real and what is synthetic

| Set | Source | Real | Synthetic |
|---|---|---|---|
| Ten sky130 designs, 473 to 794,746 unknowns | efabless/caravel (commit 27cbe49) and efabless/caravel_mgmt_soc_litex (503eda0): sign-off SPEF (OpenRCX), DEF; cells from google/skywater-pdk-libs-sky130_fd_sc_hd. Built with round 3's builder unchanged | Signal-net R, ground C, coupling C; connectivity; transistor-level cell topology; placement and supply-net geometry | Device small-signal values; sheet and via resistances, pads, decap and rail capacitance (round 3's constants); macros inside a design are black boxes (their pins load the wires, nothing drives them) |
| SRAM-PG `ssram` (76,384 nodes) and `sandwich` (4,949,701 nodes), transient decks | ShenShan123/SRAM-PG through the git-lfs host, which answered this round. TSMC 28 nm, StarRC extraction [P, arXiv 2404.05260] | Everything: R, ground C, coupling C, pulse loads, 0.1 ohm ports | Nothing |
| Ten matrices | Section 3 | The matrices | Nothing |

New designs: `RAM256` (35,699 cells, 379,726 transistors), `mgmt_core_wrapper` (66,848 cells, 377,664 transistors; RAM128 and RAM256 macros skipped), `caravel_core` (84,545 cells, 660,837 transistors; 12 kinds of macro skipped, among them housekeeping and three RAM128), `mgmt_protect` (48,356 transistors, 86,631 coupling capacitors), and three blocks of 172 to 4,624 transistors. `caravel_core` has six supply domains; every cell is tied to the nearest `vccd`/`vssd` rail.

### 1.2 Device-value draws

Round 3's model sets gm and gds from a random level per gate net. Seven draws: D0 to D2 are seeds 0 to 2 with 15% of gates mid-transition (D0 is round 3's); D3 has 50% mid-transition (round 3's "stress"); D4 has 2%; D5 is seed 3 with a lognormal spread (sigma 1) on gm and gds and device capacitances times 3; D6 is seed 4, sigma 0.5, capacitances times 0.3. The two largest designs ran N2 on five draws. Right-hand sides are random, as in round 3.

### 1.3 Counting

`fast.py` with `symb.c` computes the elimination tree and column counts without storing the factor. It returns exactly round 3's F, nnz(L+U), depths and widest column on digital_pll and RAM128 under both orderings (`check_fast.py`), in 0.1 s against 2.2 s. Round 3's numbers for housekeeping, RAM128 and digital_pll are reproduced from the raw SPEF and DEF (F, kill ratios, depths, iteration counts within one).

## 2. Larger designs: how the numbers move with size [M]

h = 10 ps. Full table in the appendix.

| Design | Unknowns | F/n (ND) | (F+S)/nnz(A) | F/nnz(L+U) | ND/AMD flops | Depth, columns | Fundamental supernodes | Widest front | F share in columns >= 256 |
|---|---|---|---|---|---|---|---|---|---|
| mgmt_protect | 73,201 | 55,898 | 9,068 | 304 | 0.55 | 2,183 | 301 | 1,324 | 0.97 |
| housekeeping [R3] | 125,541 | 57,465 | 7,985 | 349 | 0.53 | 2,974 | 408 | 1,879 | 0.97 |
| RAM128 [R3] | 152,974 | 5,717 | 813 | 93 | 0.49 | 1,103 | 120 | 615 | 0.67 |
| RAM256 | 339,059 | 19,443 | 2,752 | 196 | 0.47 | 2,408 | 293 | 1,320 | 0.89 |
| mgmt_core_wrapper | 511,620 | 116,509 | 15,157 | 500 | 0.38 | 4,931 | 642 | 2,760 | 0.98 |
| caravel_core | 794,746 | 76,509 | 12,084 | 555 | 0.38 | 6,852 | 1,209 | 3,521 | 0.98 |

- Same generator, twice the bits (RAM128 to RAM256, 2.2 times the unknowns): F 7.5x, F/n 3.4x, depth 2.2x, supernodes 2.4x, widest front 2.1x.
- Logic, housekeeping to caravel_core (6.3 times the unknowns): F 8.4x, depth 2.3x, supernodes 3.0x, widest front 1.9x.
- Under AMD the three new designs need 1.41e10, 1.58e11 and 1.59e11 multiply-adds per refactor; under nested dissection 6.6e9, 6.0e10 and 6.1e10.
- Wire-interior pivots hold 59 to 82% of the flops on the six designs above 70k unknowns; the mesh holds 12 to 31%. Round 3's "the mesh is not what makes it thick" holds.
- ESpice's 2g + 4 rule: F/nnz(L+U) is 93 to 555 against 38 to 88 for the iteration counts measured (17 to 42). The iterative path is open on every design above 70k unknowns.
- Four designs under 6k unknowns are thin (F/n 94 to 1,683, widest front 31 to 147); nested dissection loses on two of them.

## 3. Public circuit matrices [M, and P where said]

Searched: the SuiteSparse tree, GLU_public, NICSLU, CKTSO, HYLU, PanguLU, SuperLU, AMGX, Xyce_Regression, Trilinos (Amesos2, Ifpack2, ShyLU-Basker test folders), plus three web searches for mirrors of named matrices. Nothing above 100k unknowns is on GitHub.

| Matrix | From | n | Best order | F/n | F/nnz(L+U) | Depth cols / supernodes | Widest | Against 2g+4 (38 to 54) |
|---|---|---|---|---|---|---|---|---|
| ASIC_100k (Sandia) | sheldonucr/GLU_public | 99,340 | ND | 2,933 | 83 | 952 / 123 | 553 | above |
| matrix1 (origin not stated) | Trilinos ShyLU-Basker tests | 59,070 | AMD | 12 | 1.9 | 67 / 34 | 16 | below |
| rajat01 | SuiteSparse ParU/Matrix | 6,833 | AMD | 20 | 2.4 | 83 / 46 | 22 | below |
| add32 | GLU_public | 4,960 | AMD | 4 | 0.8 | 138 / 102 | 4 | below |
| add20 | NICSLU, CKTSO demo | 2,395 | AMD | 24 | 3.3 | 70 / 43 | 31 | below |
| adder_dcop_05 | ParU/Matrix | 1,813 | AMD | 42 | 3.4 | 62 / 37 | 22 | below |
| rajat19 | ParU/Matrix | 1,157 | AMD | 3 | 0.7 | 18 / 16 | 5 | below |
| opamp_mtx1, opamp_mtx2 | Trilinos Ifpack2 tests | 93 | AMD | 8 | 1.3 | 18 / 13 | 7 | below |
| hb_matrix1 | Xyce_Regression | 6 | | 1 | 0.3 | 2 / 2 | 2 | below |

- ASIC_100k: 80% of F in columns at least 256 wide; amalgamated pivot blocks of 64 / 256 columns leave 22 / 14 levels at +46% / +58% entries. My counts are on pattern(A + A^T) with no row permutation; round 3's `ss.py` gave 3.70e8 (ND) and 6.68e8 (AMD) for the same file, 27% and 9% higher. I did not trace the difference.
- `matrix1` has 4,620 strongly connected blocks, the largest with 2.7% of the unknowns.
- Published [P, the Basker paper, arXiv 1601.05725, table of test matrices, read through the fetch tool; one row, hcircuit, is inconsistent as returned]: 22 circuit and power matrices, 1.2e4 to 6.2e6 unknowns; KLU's |L+U| / |A| is 0.6 to 9.9 on 19 of them and 27.7, 39.9, 40.8 on three (G2_Circuit, twotone, onetone1). The same ratio on the designs here: 8.7 to 30.3 under nested dissection above 70k unknowns. So these flattened sky130 extractions sit at or above the top of the published range. Either full-coupling SPEF is thicker than what vendors feed a simulator, or the public sets are mostly pre-layout. This is the main external-validity caveat of sections 2 and 4.
- CKTSO's paper [P, arXiv 2411.14082] orders its 56 benchmarks by flops / nnz(L+U), the same quantity as ESpice's rule, but gives per-matrix values only in figures.

## 4. Measurements the audit found missing [M]

### 4.1 Inverted pivot blocks on amalgamated supernodes, real structure

Rule (`fast.relax_table`): going up the elimination tree, a block absorbs its tallest child block while the merged pivot count stays within B. A block with k pivots and m rows below is stored as a dense trapezoid, k(k+1)/2 + km entries; fundamental supernodes store exactly nnz(L). Levels are block-tree height, per triangle.

| Matrix (ND) | Columns | Fundamental | B = 16 | B = 64 | B = 256 |
|---|---|---|---|---|---|
| mgmt_protect | 2,183 | 301 | 144, +10% | 44, +22% | 17, +36% |
| housekeeping | 2,974 | 408 | 198, +11% | 58, +24% | 21, +42% |
| RAM128 | 1,103 | 120 | 60, +22% | 25, +46% | 15, +69% |
| RAM256 | 2,408 | 293 | 166, +17% | 51, +34% | 20, +53% |
| mgmt_core_wrapper | 4,931 | 642 | 320, +9% | 95, +20% | 31, +34% |
| caravel_core | 6,852 | 1,209 | 498, +11% | 126, +23% | 36, +38% |
| SRAM-PG sandwich, transient (AMD) | 13,938 | 2,778 | 651, +20% | 223, +38% | 71, +56% |

- Fundamental supernodes are narrow on real structure (widest pivot block 59 to 196) although fronts are wide (615 to 3,521). That is why the unamalgamated chain is long, and why amalgamation pays more here than on the synthetic family.
- In round 3's F1 unit (dependent products, both triangles, 2(2h - 1)): caravel_core 4,834 fundamental, 502 at B = 64, 142 at B = 256, against 13,704 column levels.
- Round 3's F1 variant (bottom subtrees of at most 32 columns as dense blocks) is a poor trade on real structure: RAM128 120 to 112 levels for +44% entries; digital_pll 36 to 28 for +71% (appendix has all designs). The depth is in the separator chain, not at the leaves.
- Refactor depth is untouched. No timing.

### 4.2 N3 on every design

| Design | Tri-state + latch share of cells | N3 iterations (7 draws) | N3 gain | Draws within 40 |
|---|---|---|---|---|
| spare_logic_block (473) | 0 | 13 to 18 | 0.2 to 0.3x | 7/7 |
| gpio_control_block (1.7k) | 0 | 14 to 22 | 2.0 to 4.2x | 7/7 |
| digital_pll (4k) | 0.15 | 15 to 25 | 1.4 to 3.2x | 7/7 |
| caravel_clocking (5k) | 0 | 15 to 21 | 1.2 to 2.1x | 7/7 |
| mgmt_protect (73k) | 0 | 23 to 28 | 41 to 56x | 7/7 |
| housekeeping (126k) | 0 | 24 to 39 | 28 to 62x | 7/7 |
| RAM128 (153k) | 0.75 | 36 to no convergence | 0 to 3.4x | 1/7 |
| RAM256 (339k) | 0.78 | 41 to no convergence | 0 to 9.1x | 0/7 |
| mgmt_core_wrapper (512k) | 0 | 37 to no convergence in 120 | 0 to 59x | 1/7 |
| caravel_core (795k) | 0 | 43 to no convergence in 78 | 0 to 30x | 0/7 |

- **Fraction.** Within its kill line (40 iterations) in every draw: 6 of 10 designs. At least 2x in every draw: 3 of 10. At least 10x in every draw: 2 of 10. On the two largest designs only the quiet draw (D4) converges quickly (37 and 43 iterations, 59x and 30x).
- **What predicts it, tested.**
  - Share of tri-state and latch cells: separates the two memory arrays (0.75, 0.78) from the rest (0.15 at most), and nothing else.
  - Dropped coupling over the diagonal, per row (median, 90th percentile, share above 0.5): no separation (medians 0.00 to 0.10 on working and failing designs alike).
  - A per-transistor "Miller loop gain" from stamps: no separation (no transistor above 1 in most draws). Killed.
  - Growth rate of T^-1 E from 24 preconditioner solves: a threshold of 10 classifies 66 of 70 design-draws (42 right passes, 24 right failures, 4 wrong).
- **Mechanism** (`diag_n3.py`). The dominant vector of T^-1 E sits on 5 nodes (caravel_core), 21 (housekeeping) or 64 (RAM256), all internal nodes of single cells. N3 lumps every gate capacitor, including those whose two ends are in the same block of T.
- **Repair G2 (N3i)**: keep each dropped capacitor entry whose ends lie in one block. Blocks do not change; block factors grow 0 to 23% under round 3's values. Growth rate 59 to 1.2 (caravel_core), 47 to 1.2 (mgmt_core_wrapper), 19 to 1.4 (memory arrays). caravel_core: no convergence to 43 and 44 iterations, 30x and 29x (D0, D3). mgmt_core_wrapper: 95 to 59 iterations, 11x to 26x (D0); D3 still fails. Memory arrays: still above 40 iterations or without convergence in D0 and D3; D6 improves (73 to 33 iterations on RAM128; none to 60 on RAM256). housekeeping: 25 to 39 becomes 21 to 33 iterations, 36 to 75x.
- **The block structure is fragile.** Under round 3's values, 9% (housekeeping) to 35% (digital_pll) of the gate-to-channel entries of conducting transistors cancel exactly. A 1% random spread on gm restores them and the largest block goes from 92 to 4,395 unknowns (housekeeping), 48 to 2,325 (digital_pll); with the D5 spread, 198 to 314,021 on caravel_core, two thirds of its cell block. N3 then gives 27 to 48x on housekeeping and 7.8x at 71 iterations on caravel_core; N3i drops to 2.2x there because its block factor grows to 2.3e10. Round 3's "25,374 blocks, largest 92, widest column 4" describes the value model, not the design. Which path the restored entries merge blocks through was not traced.

### 4.3 N2 and B1 against round 3's kill thresholds

Thresholds [R3]: B1 dead if F_LL / F_full exceeds 0.3 or iterations exceed 15; N2 dead if median iterations exceed 30 or the gain is under 2x.

| Design | B1 fill ratio | B1 iterations | B1 gain | N2 fill ratio | N2 iterations | N2 gain |
|---|---|---|---|---|---|---|
| mgmt_protect | 0.529 | 12 to 15 | 1.8x | 0.00002 | 23 to 24 | 52 to 56x |
| housekeeping | 0.478 | 11 to 16 | 2.0x | 0.123 | 17 to 21 | 6.8 to 7.1x |
| RAM128 | 0.350 | 15 to 32 | 1.4 to 2.1x | 0.051 | 23 to 49 | 1.6 to 4.4x |
| RAM256 | 0.385 | 16 to 65 | 1.3 to 2.2x | 0.029 | 21 to 81 | 2.1 to 12.8x |
| mgmt_core_wrapper | 0.666 | not run | at most 1.5x | 0.095 | 31 to 42 | 7.7 to 8.5x |
| caravel_core | 0.534 | not run | at most 1.9x | 0.028 | 35 to 38 | 16.3 to 17.5x |

- B1 fails the fill test on all six; on the two largest its cell-block factor has 6.9e7 and 8.8e7 entries and was not factored; the bound is F_full / F_LL.
- N2 passes the fill and gain tests everywhere above 1k unknowns except RAM128 under stress (1.6x). It fails the 30-iteration line on the two largest designs and under stress on both memory arrays (49, 81). mgmt_protect is wire-dominated: lumping coupling leaves a cell-block factor of 4e4 multiply-adds.
- On the three blocks of 1.7k to 5k unknowns N2 gives 2.8 to 5.1x; on the 473-unknown block every Krylov variant loses.
- The 30-iteration line was a proxy. With the gain test in its place N2 passes on 58 of 59 design-draws above 1k unknowns. The real cost of 35 to 42 iterations is the Krylov basis: 35 to 42 vectors of n, twice for flexible GMRES.

### 4.4 Sensitivity to device values

Fill counts, depths and fronts do not depend on values. Iteration counts do:

| | Spread over seeds (D0 to D2) | Stress (D3) | Quiet (D4) | Value-scale draws (D5, D6) |
|---|---|---|---|---|
| B1 | none (12, 18, 18 on housekeeping, RAM128, RAM256) | 13, 32, 65 | 12, 17, 16 | 11 to 25 |
| N2 | within 1 where seen (17 to 18; 25; 35 on caravel_core) | 18, 49, 81 | 17, 25, 22 | 17 to 32 |
| N3 | 25 to 26; 67 to 84; fail | 33; fail; fail | 24; 36; 41 | 28 to 39; 71 to 73; 87 or fail |

Seeds barely matter. The share of gates mid-transition matters on the memory arrays (N2 takes 2.0 and 3.5 times the iterations at 50%, B1 1.8 and 3.6 times). Logic designs are insensitive for B1 and N2 (housekeeping 17 to 21, caravel_core 35 to 38 across five draws). N3 is sensitive everywhere above 150k. Real BSIM Jacobians remain unmeasured.

## 5. Real RC power grids [M]

IBM grids: two more searches, no mirror. SRAM-PG: reached.

| | ssram, 76,382 unknowns | sandwich, 4,949,093 unknowns (AMD only, counts only) |
|---|---|---|
| DC: F/n, widest column, nnz(L+U), depth cols / supernodes | 12, 75, 3.7e5, 308 / 115 | 53, 268, 2.8e7, 1,905 / 302 |
| Transient pattern (with the coupling capacitors): same | 518, 203, 1.16e6, 1,388 / 662 | 17,855, 2,221, 2.27e8, 13,938 / 2,778 |
| Factor flops, transient over DC | 42x | 337x |
| Condition number at DC, raw / Jacobi-scaled | 1.24e9 / 1.84e6 | not run |
| The same at h = 10 ps (the deck's step), real capacitance | 1.18e9 / 1.78e6 | not run |
| f32 factor: first-solve error; refinement steps to 1e-12 | 3e-3; 4 (DC). 6e-4; 3 (transient) | not run |
| Multigrid-PCG at DC, best of five configurations | 28 iterations, cycle complexity 7.9: 225 direct solves | not run |
| Default smoothed aggregation | DC: 64 iterations, 354 direct solves. 10 ps: complexity 32.9, 171 iterations, 1,852 direct solves | not run |
| Jacobi-PCG | no convergence in 3,000 | not run |

- A direct solve is counted as nnz(L+U) (both triangles). Round 3 counted half of that, so its "413x" and "225x" for the BeGAN grids become 206x and 112x on the same basis. The conclusion stands: at 76k to 280k nodes a factored grid is two orders cheaper per solve than multigrid-PCG, tuned or not. Classical Ruge-Stuben needed 51 iterations (231 direct solves); no stand-alone V-cycle converged.
- Real capacitance does not help conditioning: total 0.33 pF on ssram, so 2C/h is 1e-6 of the conductances at 10 ps.
- The raw condition number (1.2e9) is 1,000 times the BeGAN grids' (1.3e6 to 1.6e6) while the Jacobi-scaled one is the same (1.8e6), and the f32 factor behaves the same (3 to 4 refinement steps). The brief's "stops being free near 1e7" should name the scaled condition number or, better, the measured first-solve error.
- New: coupling capacitance, absent from every earlier grid, is what makes a real transient grid matrix thick. The 5M-node grid needs 8.8e10 multiply-adds to factor with it and 2.6e8 without (AMD; nested dissection did not fit in memory beside the other agents).

## 6. Candidates

### G1. Chain-amalgamated inverted pivot blocks (a setting of the F1/X1 hook)
- **Idea.** Section 4.1's rule with a width cap B per backend; each block stores its pivot block inverted, so a triangular solve is one dense product per block level.
- **Wins.** H2, and H1 where the factor is on the card: 25 to 126 dependent levels per triangle instead of 1,103 to 6,852 columns at B = 64 [M, counts]; bytes +20 to +46% [M]. H0: nothing claimed. Confidence in a wall-clock win on a card: low to medium [A]. The measurement that settles it: one triangular solve of caravel_core's factor in three forms (column level schedule, fundamental supernodes, B = 64 blocks) on one card.
- **Breaks.** Memory-bound lanes pay the extra bytes; refactor depth is unchanged, so the gain is confined to solves (Krylov iterations, multiple right-hand sides, held factors).
- **Class.** Rounding.
- **ESpice verdict.** None: `07-prior-work.md` and `18-lever-verdicts.md` have no entry on supernode amalgamation or inverse solve forms (searched).
- **Needs.** The elimination tree and column counts at plan time; a width cap in the machine file; a batched dense triangular inverse.
- **Prior art.** Supernode amalgamation is standard in sparse Cholesky codes; inverted diagonal blocks on a GPU are in the ICPP 2020 paper round 3 and the audit opened (not re-opened by me). Not novel; the measurement on circuit structure is.
- **Kill.** Dead if the B = 64 form is not at least 3 times faster than the level-scheduled column form on a card for a factor of at least 5e7 entries.

### G2. N3i: the one-way preconditioner with exact capacitance inside each block
- **Idea.** T keeps Glin, Gdev, ground and junction capacitance, the lumped diagonal of gate and coupling capacitance, and every gate or coupling entry whose two ends are in the same strongly connected block of T. Blocks are found first on the fully lumped pattern.
- **Wins.** H0, flops and bytes on large logic: 29 to 30x on caravel_core where N3 does not converge; 36 to 75x on housekeeping (N3: 27 to 62x) [M, counts, one value model].
- **Breaks.** Memory arrays (above 40 iterations in 7 of 8 draws, no convergence in 3 of 8); mgmt_core_wrapper under stress; any value model in which the blocks merge (2.2x on caravel_core D5).
- **Class.** Tolerance.
- **ESpice verdict.** Stale-LU GMRES closed, reopening when the factor costs more than about 10 solves (`07-prior-work.md:20`) and by the 2g + 4 rule (`TODO.md:393`): met, as for N2. Waveform relaxation is closed because it moves time grids (`07:43`); N3i moves none.
- **Needs.** As N3, plus a drop threshold on gm to define the blocks under real models (untested).
- **Prior art.** Putting tightly coupled nodes in one subcircuit is the partitioning rule of waveform relaxation [P, White, Odeh, Sangiovanni-Vincentelli, Ruehli, UCB/ERL M85/65, 1985: slow convergence with a few tightly coupled nodes apart; iterations rising 2.5 to 6.5 with gate overlap capacitance].
- **Kill.** Jacobians from a real model on a flattened design of at least 100k transistors: dead if the largest block under any usable gm threshold exceeds 10% of the unknowns, or median iterations exceed 40.

### G3. Growth-rate probe as the planner's test for a lumped preconditioner
- **Idea.** Before using N3 or N3i at a time point, run 24 applications of T^-1 E on a random vector; use the preconditioner only if the growth rate is under 10, otherwise N2 or direct.
- **Evidence.** 66 of 70 design-draws classified [M]. Cost: 24 preconditioner solves, about one GMRES solve.
- **Breaks.** One outlier mode can give a large rate with fast convergence (RAM128 D6 with N3i: rate 5,148, 33 iterations).
- **Class.** None (a routing test). **Prior art:** power iteration; nothing circuit-specific opened. **Kill:** dead if the plain rule "try it, fall back after 40 iterations" costs less on the kill deck of G2.

### Killed here
Miller loop gain as a predictor; per-row dropped-coupling ratios as a predictor; keeping gate capacitors by loop gain (no transistor qualifies); bottom-subtree dense blocks as a depth reducer on real structure.

### Standing of earlier candidates
- **B1**: dead as a post-layout candidate (fill test fails on six of six designs above 70k unknowns).
- **N2**: the surviving torn-Krylov candidate. Restate its kill test as gain in time, and budget 2 x 45 Krylov vectors.
- **N3**: hook only. **B2**: with N2's block the per-lane factor is at most 12% of the full factor [M, fill ratios]; iterations as N2.
- **B3**: precondition met more strongly: fronts of 1,320 to 3,521, 89 to 98% of flops in columns at least 256 wide.
- **Nested dissection**: confirmed; 0.38 to 0.55 of AMD above 70k unknowns.

## 7. Table for the brief

Structure real, device values synthetic (5 to 7 draws); counts; h = 10 ps. Ranges are over draws.

| Data set | Source | Unknowns | Direct cost, x nnz(A) | Depth cols / supernodes | Widest front | B1 | N2 | N3 |
|---|---|---|---|---|---|---|---|---|
| digital_pll | caravel SPEF + DEF | 4,091 | 179 | 236 / 36 | 147 | 1.9 to 2.3x | 2.8 to 3.4x | 1.4 to 3.2x |
| mgmt_protect | caravel | 73,201 | 9,068 | 2,183 / 301 | 1,324 | 1.8x | 52 to 56x | 41 to 56x |
| housekeeping | caravel | 125,541 | 7,985 | 2,974 / 408 | 1,879 | 2.0x | 6.8 to 7.1x | 28 to 62x |
| RAM128 | caravel_mgmt_soc_litex | 152,974 | 813 | 1,103 / 120 | 615 | 1.4 to 2.1x | 1.6 to 4.4x | 0 to 3.4x |
| RAM256 | caravel_mgmt_soc_litex | 339,059 | 2,752 | 2,408 / 293 | 1,320 | 1.3 to 2.2x | 2.1 to 12.8x | 0 to 9.1x |
| mgmt_core_wrapper | caravel_mgmt_soc_litex | 511,620 | 15,157 | 4,931 / 642 | 2,760 | under 1.5x (bound) | 7.7 to 8.5x | 0 to 59x |
| caravel_core | caravel | 794,746 | 12,084 | 6,852 / 1,209 | 3,521 | under 1.9x (bound) | 16.3 to 17.5x | 0 to 30x |
| ASIC_100k | Sandia matrix, all real | 99,340 | 314 | 952 / 123 | 553 | no netlist | no netlist | no netlist |
| SRAM-PG ssram, transient | all real | 76,382 | F/n 518 | 1,388 / 662 | 203 | direct wins | | |
| SRAM-PG sandwich, transient | all real | 4,949,093 | F/n 17,855 (AMD) | 13,938 / 2,778 (AMD) | 2,221 | not run | | |

**Should the post-layout row change? Yes.**
- H0 and H1: "Nested-dissection direct is the reference (0.38 to 0.55 of AMD's flops on seven real designs of 73k to 795k unknowns) [M, high]. One registered candidate, N2: 7 to 17x on logic designs of 126k to 795k unknowns, 3 to 13x on memory arrays, 1.6 to 2.1x under heavy switching; 17 to 42 iterations, rising with size [M, counts, real structure, synthetic values over 5 to 7 draws; low to medium]. B1 is dead. N3 is a hook: 28 to 62x on two designs of ten, failure on memory arrays and above 500k unknowns."
- Real-structure table: unknowns "70k to 795k"; work 813 to 15,157 x nnz(A); depth 1,103 to 6,852 columns, 120 to 1,209 supernodes, 15 to 36 levels with 256-wide amalgamated pivot blocks at +34 to +69% entries; widest front 615 to 3,521 with 67 to 98% of flops in columns at least 256 wide; B1 1.3 to 2.2x and failing its fill test everywhere.
- Power grids: "thin at DC (F/n 12 to 392); with real coupling capacitance the transient matrix is 40 to 340 times dearer to factor".

## 8. Limits and deviations

- Counts, not times. One PDK, one flow, one extractor; all coupling kept. Macros are black boxes. Random right-hand sides. One step size (10 ps): the planned 1 ps and 1 ns points on the larger designs were not run.
- N2 on the two largest designs: one right-hand side per draw, five draws. FGMRES space capped at 78 vectors on caravel_core (memory), so "no convergence" there means none in 78.
- Not run: B1 numerics on the two largest designs; nested dissection, conditioning and solves on the 5M-node grid; four of five multigrid configurations at 10 ps on ssram (stopped after the default took 124 s); N3i on mgmt_core_wrapper D5 (stopped).
- A read-only breach to report: a listing command with `git ls-tree -l` on round 3's partial clones made git fetch blobs into `/home/claude/work/r3/netlists/ext/SuiteSparse/.git` (3.1 MB to 12 MB). No working-tree file changed. I stopped it and used name-only listings after that.
- About 66 tool calls against a budget of 45 to 60.

## Experiments

All in `/home/claude/work/r4/bigdesigns/`, run with `python3 -I`, one process at a time. Logs in `logs/`, results in `out_*.json`.

| Script | Measures | Key numbers | Run time |
|---|---|---|---|
| `symb.c`, `fast.py`, `check_fast.py` | Exact symbolic counts without storing L; check against round 3 | identical F, nnz(L+U), depths, widest on two designs, two orderings | 6 s |
| `build_big.py` (with `spef_build4.py`, round 3's builder plus a hook to keep the element list) | Element lists of ten designs | 172 to 660,837 transistors | 0.1 to 8 s each, 0.83 GB peak |
| `run_design.py <name> struct` | Orderings, counts, torn blocks, kill ratios, N3 blocks, amalgamation table | section 2, 4.1 | 0.3 to 25 s, 1.1 GB peak |
| `run_design.py <name> kry draws=..` | N3, N2, B1 by FGMRES to 1e-10 per draw; growth rate; row ratios | sections 4.2 to 4.4 | 1 s to 65 s per draw, 1.9 GB peak |
| `diag_n3.py` | Where the dominant vector of T^-1 E lives | 5, 21, 64 nodes, cell-internal | about 1 min for three designs |
| `n3x.py` | N3, N3i (G2), loop-gain variant; block structure per draw | caravel_core fail to 43 iterations, 30x | 2 s to 330 s per draw |
| `mats.py` | Ten public matrices | section 3 | 8 s (ASIC_100k), under 1 s others |
| `pdn4.py` | SRAM-PG grids: counts, conditioning, f32, multigrid | section 5 | ssram about 5 min (stopped in multigrid); sandwich 112 s, 3.0 GB |
| `summary.py` | Joins the JSON files into the tables | appendix | 1 s |
| `n3m.py` | Superseded by `n3x.py`; its outputs were deleted | | |

## Sources

**Opened this session.** arXiv 1601.05725 (Basker; table of test matrices). arXiv 2411.14082 (CKTSO; text only, per-matrix data is in figures). arXiv 2404.05260 (SRAM-PG; process, extraction, comparison with the IBM grids). UCB/ERL M85/65 (Waveform Relaxation: Theory and Practice). SRAM-PG README. Repositories read as data: efabless/caravel, efabless/caravel_mgmt_soc_litex, ShenShan123/SRAM-PG (through media.githubusercontent.com), DrTimothyAldenDavis/SuiteSparse (ParU/Matrix, KLU/Matrix), trilinos/Trilinos (three test folders), Xyce/Xyce_Regression (one folder). ESpice `docs/perf_research/07-prior-work.md`, `18-lever-verdicts.md`, `TODO.md` (searched for prior verdicts). Round 3 `netlists` report, scripts and the audit.

**Seen, not read.** The UCSB IBM power-grid page (search result). File lists of chenxm1986/hylu, cktso, xiaoyeli/superlu, NVIDIA/AMGX, sheldonucr/GLU_public. Three further ERL reports and a 1987 paper on decomposition techniques in the same search result.

**Not verified.** The ICPP 2020 paper cited for G1 (opened by round 3 and the audit, not by me). That `matrix1.mtx` in the Basker tests is a circuit matrix. The cause of the 9 to 27% difference from round 3's ASIC_100k counts. The path by which restored gm entries merge N3's blocks.

## Appendix: generated tables (`summary.py`)

| Design | n | MOS | cells: tristate/latch/flop | F (ND) | F/n | (F+S)/nnz(A) | F/nnz(L+U) | ND/AMD F | depth cols | sn levels | widest | F share >=256 | B1 fill ratio | N2 fill ratio |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| spare_logic_block | 473 | 172 | 0.00/0.00/0.05 | 4.43e+04 | 94 | 19 | 6 | 1.23 | 49 | 16 | 31 | 0.00 | 0.078 | 0.020 |
| gpio_control_block | 1,689 | 2,764 | 0.00/0.00/0.20 | 2.84e+06 | 1,683 | 200 | 36 | 1.16 | 204 | 48 | 147 | 0.00 | 0.309 | 0.008 |
| digital_pll | 4,091 | 4,343 | 0.15/0.00/0.06 | 5.01e+06 | 1,225 | 179 | 30 | 0.68 | 236 | 36 | 147 | 0.00 | 0.239 | 0.072 |
| caravel_clocking | 5,138 | 4,624 | 0.00/0.00/0.17 | 4.42e+06 | 861 | 136 | 24 | 0.94 | 201 | 35 | 116 | 0.00 | 0.085 | 0.036 |
| mgmt_protect | 73,201 | 48,356 | 0.00/0.00/0.00 | 4.09e+09 | 55,898 | 9,068 | 304 | 0.55 | 2,183 | 301 | 1,324 | 0.97 | 0.529 | 0.000 |
| housekeeping | 125,541 | 111,730 | 0.00/0.00/0.10 | 7.21e+09 | 57,465 | 7,985 | 349 | 0.53 | 2,974 | 408 | 1,879 | 0.97 | 0.478 | 0.123 |
| RAM128 | 152,974 | 162,890 | 0.37/0.39/0.02 | 8.75e+08 | 5,717 | 813 | 93 | 0.49 | 1,103 | 120 | 615 | 0.67 | 0.350 | 0.051 |
| RAM256 | 339,059 | 379,726 | 0.37/0.41/0.01 | 6.59e+09 | 19,443 | 2,752 | 196 | 0.47 | 2,408 | 293 | 1,320 | 0.89 | 0.385 | 0.029 |
| mgmt_core_wrapper | 511,620 | 377,664 | 0.00/0.00/0.20 | 5.96e+10 | 116,509 | 15,157 | 500 | 0.38 | 4,931 | 642 | 2,760 | 0.98 | 0.666 | 0.095 |
| caravel_core | 794,746 | 660,837 | 0.00/0.00/0.14 | 6.08e+10 | 76,509 | 12,084 | 555 | 0.38 | 6,852 | 1,209 | 3,521 | 0.98 | 0.534 | 0.028 |

| Design | sn levels (fundamental) | B=16: levels, extra | B=64 | B=256 | N3 blocks, largest, share of unknowns in blocks >16, block levels |
|---|---|---|---|---|---|
| spare_logic_block | 16 | 7, +54% | 6, +71% | 6, +71% | 58, 8, 0.00, 7 |
| gpio_control_block | 48 | 16, +28% | 9, +51% | 7, +52% | 406, 18, 0.03, 14 |
| digital_pll | 36 | 19, +31% | 11, +60% | 8, +65% | 687, 48, 0.05, 9 |
| caravel_clocking | 35 | 17, +34% | 11, +57% | 9, +62% | 656, 86, 0.41, 33 |
| mgmt_protect | 301 | 144, +10% | 44, +22% | 17, +36% | 7,105, 32, 0.03, 8 |
| housekeeping | 408 | 198, +11% | 58, +24% | 21, +42% | 25,368, 92, 0.29, 51 |
| RAM128 | 120 | 60, +22% | 25, +46% | 15, +69% | 37,709, 76, 0.26, 26 |
| RAM256 | 293 | 166, +17% | 51, +34% | 20, +53% | 72,339, 143, 0.34, 25 |
| mgmt_core_wrapper | 642 | 320, +9% | 95, +20% | 31, +34% | 50,846, 175, 0.64, 127 |
| caravel_core | 1209 | 498, +11% | 126, +23% | 36, +38% | 120,121, 198, 0.31, 30 |

| Design | draws | N3 its to 1e-10 | N3 gain | N3 draws <=40 its | N2 its | N2 gain | N2 draws <=30 its and >=2x | B1 its | B1 gain | power rate of T^-1 E | Miller L>1 devices % |
|---|---|---|---|---|---|---|---|---|---|---|---|
| spare_logic_block | 7 | 13 to 18 | 0.2 to 0.3 | 7/7 | 8 to 9 | 0.5 to 0.5 | 0/7 | 5 to 6 | 0.7 to 0.9 | 0.37 to 3 | - |
| gpio_control_block | 7 | 14 to 22 | 2.0 to 4.2 | 7/7 | 11 to 13 | 4.0 to 5.1 | 7/7 | 8 to 11 | 1.7 to 2.0 | 0.42 to 0.68 | 0.00 |
| digital_pll | 7 | 15 to 25 | 1.4 to 3.2 | 7/7 | 10 to 12 | 2.8 to 3.4 | 7/7 | 8 to 11 | 1.9 to 2.3 | 0.41 to 1.2 | 0.00 |
| caravel_clocking | 7 | 15 to 21 | 1.2 to 2.1 | 7/7 | 8 to 9 | 3.2 to 3.7 | 7/7 | 6 to 7 | 3.3 to 3.8 | 0.62 to 11 | 0.00 to 0.02 |
| mgmt_protect | 7 | 23 to 28 | 41.3 to 56.0 | 7/7 | 23 to 24 | 52.2 to 55.8 | 7/7 | 12 to 15 | 1.8 to 1.8 | 0.6 to 1.1 | 0.00 |
| housekeeping | 7 | 24 to 39 | 27.6 to 62.4 | 7/7 | 17 to 21 | 6.8 to 7.1 | 7/7 | 11 to 16 | 2.0 to 2.0 | 0.55 to 9.3 | 0.00 to 0.00 |
| RAM128 | 7 | 36 to fail | 0.0 to 3.4 | 1/7 | 23 to 49 | 1.6 to 4.4 | 5/7 | 15 to 32 | 1.4 to 2.1 | 11 to 4.2e+02 | 0.00 to 0.00 |
| RAM256 | 7 | 41 to fail | 0.0 to 9.1 | 0/7 | 21 to 81 | 2.1 to 12.8 | 6/7 | 16 to 65 | 1.3 to 2.2 | 2.2 to 1.3e+03 | 0.00 to 0.00 |
| mgmt_core_wrapper | 7 | 37 to fail | 0.0 to 59.5 | 1/7 | 31 to 42 | 7.7 to 8.5 | 0/5 | - | - | 0.65 to 65 | 0.00 |
| caravel_core | 7 | 43 to fail | 0.0 to 29.9 | 0/7 | 35 to 38 | 16.3 to 17.5 | 0/5 | - | - | 1.1 to 85 | 0.00 to 0.00 |

| Design | draw | N3: largest block, its, gain, growth rate | N3i (G2): its, gain, growth rate | F_bd N3 -> N3i |
|---|---|---|---|---|
| gpio_control_block | D0 | 18, 17, 3.1x, 0.465 | 16, 3.4x, 0.36 | 1.25e+03 -> 1.54e+03 |
| gpio_control_block | D3 | 18, 18, 2.8x, 0.567 | 17, 3.1x, 0.475 | 1.40e+03 -> 1.54e+03 |
| gpio_control_block | D5 | 18, 22, 2.0x, 0.682 | 20, 2.4x, 0.65 | 1.20e+03 -> 1.54e+03 |
| gpio_control_block | D6 | 18, 14, 4.2x, 0.454 | 13, 4.7x, 0.344 | 1.19e+03 -> 1.54e+03 |
| digital_pll | D0 | 48, 19, 2.2x, 0.453 | 19, 2.2x, 0.453 | 2.44e+03 -> 2.62e+03 |
| digital_pll | D3 | 48, 18, 2.4x, 0.479 | 18, 2.4x, 0.471 | 2.50e+03 -> 2.62e+03 |
| digital_pll | D5 | 2,340, 25, 1.2x, 1.19 | 17, 1.8x, 0.53 | 1.29e+05 -> 4.33e+05 |
| digital_pll | D6 | 2,334, 15, 2.7x, 0.406 | 13, 2.4x, 0.346 | 1.12e+05 -> 4.45e+05 |
| caravel_clocking | D0 | 86, 16, 1.9x, 0.624 | 15, 2.1x, 0.58 | 4.49e+03 -> 5.37e+03 |
| caravel_clocking | D3 | 324, 21, 1.2x, 10.5 | 19, 1.4x, 1.18 | 6.05e+03 -> 8.00e+03 |
| caravel_clocking | D5 | 1,307, 21, 1.2x, 6.03 | 16, 1.6x, 0.424 | 4.41e+04 -> 1.23e+05 |
| caravel_clocking | D6 | 1,307, 15, 1.9x, 0.771 | 11, 2.6x, 0.692 | 5.29e+04 -> 1.23e+05 |
| mgmt_protect | D0 | 32, 24, 52.5x, 0.604 | 24, 52.5x, 0.604 | 2.50e+04 -> 2.50e+04 |
| mgmt_protect | D3 | 32, 24, 52.5x, 0.604 | 24, 52.5x, 0.604 | 2.50e+04 -> 2.50e+04 |
| mgmt_protect | D5 | 32, 28, 41.2x, 1.1 | 28, 41.2x, 1.1 | 2.50e+04 -> 2.50e+04 |
| mgmt_protect | D6 | 32, 23, 56.0x, 0.616 | 23, 56.0x, 0.616 | 2.50e+04 -> 2.50e+04 |
| housekeeping | D0 | 92, 25, 58.4x, 0.81 | 24, 62.3x, 0.81 | 6.59e+04 -> 7.18e+04 |
| housekeeping | D3 | 92, 33, 36.7x, 9.27 | 29, 45.6x, 0.957 | 7.46e+04 -> 7.83e+04 |
| housekeeping | D5 | 4,395, 39, 27.3x, 1.89 | 33, 36.0x, 1.17 | 2.42e+05 -> 6.85e+05 |
| housekeeping | D6 | 4,395, 28, 47.7x, 1.33 | 21, 75.0x, 0.792 | 2.23e+05 -> 6.85e+05 |
| RAM128 | D0 | 76, 67, 1.1x, 18.6 | 70, 1.0x, 1.38 | 1.04e+05 -> 1.17e+05 |
| RAM128 | D3 | 76, fail, 0.0x, 19.2 | fail, 0.0x, 1.41 | 1.09e+05 -> 1.17e+05 |
| RAM128 | D5 | 76, 71, 1.0x, 10.8 | 64, 1.2x, 0.96 | 1.04e+05 -> 1.17e+05 |
| RAM128 | D6 | 76, 73, 0.9x, 423 | 33, 4.0x, 5.15e+03 | 1.04e+05 -> 1.17e+05 |
| RAM256 | D0 | 143, fail, 0.0x, 19.2 | fail, 0.0x, 1.35 | 2.20e+05 -> 2.45e+05 |
| RAM256 | D3 | 143, fail, 0.0x, 24.1 | fail, 0.0x, 1.37 | 2.30e+05 -> 2.45e+05 |
| RAM256 | D5 | 143, 87, 2.3x, 16.7 | 77, 2.9x, 5.63 | 2.20e+05 -> 2.45e+05 |
| RAM256 | D6 | 143, fail, 0.0x, 1.27e+03 | 60, 4.6x, 14.8 | 2.20e+05 -> 2.45e+05 |
| mgmt_core_wrapper | D0 | 175, 95, 11.1x, 46.7 | 59, 26.4x, 1.22 | 4.68e+05 -> 5.06e+05 |
| mgmt_core_wrapper | D3 | 1,516, fail, 0.0x, 65.3 | fail, 0.0x, 1.69 | 5.34e+05 -> 6.51e+05 |
| caravel_core | D0 | 198, fail, 0.0x, 59.3 | 43, 29.9x, 1.16 | 3.98e+05 -> 4.35e+05 |
| caravel_core | D3 | 198, fail, 0.0x, 65.4 | 44, 28.7x, 1.24 | 4.47e+05 -> 4.70e+05 |
| caravel_core | D5 | 314,021, 71, 7.8x, 85.1 | 47, 2.2x, 1.37 | 2.26e+09 -> 2.25e+10 |

Step-size points (draw 0):

Bottom subtrees of at most 32 columns as dense blocks (round 3 F1 variant), no chain merging: levels, extra entries
  RAM128: fundamental 120 -> 112 levels, +44%
  RAM256: fundamental 293 -> 288 levels, +29%
  caravel_clocking: fundamental 35 -> 29 levels, +75%
  caravel_core: fundamental 1209 -> 1203 levels, +21%
  digital_pll: fundamental 36 -> 28 levels, +71%
  gpio_control_block: fundamental 48 -> 39 levels, +61%
  housekeeping: fundamental 408 -> 400 levels, +18%
  mgmt_core_wrapper: fundamental 642 -> 636 levels, +14%
  mgmt_protect: fundamental 301 -> 295 levels, +19%
  spare_logic_block: fundamental 16 -> 9 levels, +185%
