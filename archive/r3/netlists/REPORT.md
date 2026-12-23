# Round 3, lane `netlists`: round 2's post-layout claims on real and calibrated structure

All numbers are multiply-add counts, not times. Labels: **[M]** measured here, **[E]** ESpice-measured (its notes), **[P]** published and opened this session, **[A]** argued. No GPU was used.

## 1. Verdicts first

1. **The counting method is valid.** A re-implementation of ESpice's deck generator reproduces ESpice's unknown count to within 1 on all eight BSIM4 decks and its refactor flops F to within -3% to +18% [M against E]. Round 2's cruder method (SuperLU under minimum degree) is within -24% to +7% of the exact count [M].
2. **B1 survives only as a 2x on real structure, and fails its own kill test on two of three real designs.** Thin-block factor over the full nested-dissection factor: 0.24, 0.35, 0.48 (limit 0.3). Iterations to 1e-10: 8, 18, 12 (limit 15). Gain over the best-ordered direct solve: 2.3x, 1.9x, 2.0x, against round 2's 15 to 48x. On ESpice's own decks: 5.0 to 6.7x on `logic_10k`, 1.6 to 1.9x on `sram_10k` (ratio 0.36), a loss on `chain_10k` [M].
3. **Why.** On real extraction the supply mesh is not what makes the matrix thick. With the mesh removed, the remainder still has F/n of 2,469 (RAM128) and 41,891 (housekeeping). 59 to 66% of the flops sit in columns whose pivot is a wire-interior node; coupling capacitors outnumber resistors (117k against 40k in housekeeping's SPEF) [M].
4. **"Widest front is 160 to 300" is refuted.** Real: 615 to 760 (RAM128), 716 to 894 (ASIC_100k), 1,879 to 2,200 (housekeeping); ESpice `logic_10k` replica 556 to 580. Share of F in columns at least 256 wide: 67 to 99% on the three large real matrices, against 0 to 19% in round 2 [M]. B3's precondition (fronts 1k to 2k wide) is met by housekeeping and nearly by ASIC_100k.
5. **Depth.** Under nested dissection the column depth is 1,103 (RAM128), 2,974 (housekeeping), 1,085 (ASIC_100k), against round 2's 291 to 517. In fundamental supernodes it is 120, 408, 144. Nested dissection always shortens the column chain (0.29 to 0.79 of AMD's on circuits, 0.12 to 0.18 on power grids) but not always the supernode chain (ESpice replicas: 50 against 40, 115 against 58) [M].
6. **Nested dissection halves the flops on every thick real matrix** (0.49 to 0.68 of AMD's F) and loses on thin ones (1.5 to 1.95x on chain and ring) [M].
7. **Real power grids are thin and direct solves win.** F/n of 79 and 392, widest column 97 and 240, on 108k and 280k nodes. Default aggregation multigrid needs 74 to 76 PCG iterations and costs 220 to 410 direct solves per solve [M]. Round 2's "a V-cycle replaces the factor at 1.3 to 1.6x the work" does not hold.
8. **Two new candidates.** N2 (B1 plus coupling lumped in the cell-block factor): 3.1 to 7.1x on real designs at 10 ps. N3 (one-way stage preconditioner): 37 to 67x on housekeeping, a wash or a failure on RAM128. N1 is killed.

## 2. Data: what is real and what is synthesised

| Set | Real | Synthesised here |
|---|---|---|
| ESpice replica (chain, ring, sram, logic at 1k and 10k) | Nothing; it is ESpice's synthetic generator, re-implemented from `gen.py` (not executed), same RNG call order for the logic block | Linearised transistor values |
| `digital_pll`, `housekeeping` (efabless/caravel), `RAM128` (caravel_mgmt_soc_litex), sky130, OpenLane sign-off | Signal-net R, ground C and coupling C from the OpenRCX SPEF (every coupling listed in both nets, averaged); instance and pin connectivity; transistor-level cells from `sky130_fd_sc_hd` `.spice`; placement, met1 row rails, met4 stripes and via-stack positions of both supply nets from the DEF | gm, gds and device capacitances from a random gate level (15% of gates mid-transition); sheet resistance (0.125 and 0.047 ohm/sq, nominal, not opened), 3 ohm per via stack, 0.5 ohm pads at stripe ends, 0.1 fF per rail node, 1.5 fF per decap site, 100 ohm on input ports. No intra-cell parasitics, no top-level grid |
| BeGAN real-circuit power grids (aes, jpeg; sky130hd) | Resistor network, load currents, bump positions | Capacitance for the transient case (1 fF per met1 node); the data is static |
| SuiteSparse: ASIC_100k, add20, add32, rajat01, rajat19, adder_dcop_05 | The matrices | Nothing. No netlist, so the mesh rule cannot be applied |

Sizes [M]: digital_pll 419 cells, 4,343 transistors, n = 4,091. housekeeping 12,525 cells, 111,730 transistors, 7,797 nets, 116,981 coupling capacitors, n = 125,541. RAM128 13,043 cells, 162,890 transistors, n = 152,974.

Mesh rule (reachable through resistors from ground or an ideal DC supply, not through a device): finds exactly the supply-net nodes: 1,233, 43,212 and 28,946 [M].

Not obtained: IBM power-grid benchmarks (no GitHub mirror found); SRAM-PG (real RC grids up to 5.9M nodes [P, its README]; git-lfs host blocked); rajat15, G2/G3_circuit, scircuit, memplus, circuit5M, Freescale1, onetone, transient (no mirror found). `caravel_core` and `mgmt_core_wrapper` SPEF (69 and 74 MB) were fetched but not analysed: an exact count at that size does not fit the run budget.

## 3. Calibration against ESpice

F is the sum of r_k^2 over pivots, ESpice's own definition (`src/solver/order.zig`). ESpice orders with block triangular form plus AMD; here AMD (SuiteSparse, through cvxopt) and an exact simplicial symbolic count.

| Deck | n, ESpice [E] / here | L+U, ESpice / here | F, ESpice / here | Ratio | Levels [E] / depth here |
|---|---|---|---|---|---|
| chain_1k | 4,521 / 4,520 | 54.6k / 61.4k | 0.24M / 0.265M | 1.10 | |
| ring_1k | 4,295 / 4,294 | 59.3k / 62.8k | 0.32M / 0.310M | 0.97 | |
| sram_1k | 1,741 / 1,740 | 45.0k / 47.0k | 0.78M / 0.818M | 1.05 | |
| logic_1k | 3,967 / 3,966 | 92.5k / 96.5k | 1.77M / 1.82M | 1.03 | |
| chain_10k | 44,925 / 44,924 | 564k / 627k | 2.87M / 3.08M | 1.07 | 653 / 521 |
| ring_10k | 44,129 / 44,128 | 624k / 688k | 3.85M / 4.07M | 1.06 | |
| sram_10k | 17,053 / 17,052 | 826k / 886k | 40.1M / 47.2M | 1.18 | 1,034 / 920 |
| logic_10k | 38,619 / 38,618 | 1,675k / 1,732k | 155.7M / 170.3M | 1.09 | 910 / 930 |

F/n here: 69, 92, 2,770, 4,410, against the notes' 63, 87, 2,400, 4,400. `logic_psp103_10k` (1,600) was not replicated. The difference is ESpice's own AMD and its natural-order fallback, not the method.

## 4. Orderings, fronts and depth (h = 10 ps real, 2 ps replica) [M]

| Matrix | n | Order | F | F/n | Fill | Depth, columns | Depth, supernodes | Widest | F share, width >= 256 |
|---|---|---|---|---|---|---|---|---|---|
| housekeeping | 125,541 | AMD | 1.36e10 | 108,471 | 30.3x | 4,194 | | 2,200 | 0.99 |
| | | ND | 7.21e9 | 57,465 | 22.8x | 2,974 | 408 | 1,879 | 0.97 |
| RAM128 | 152,974 | AMD | 1.79e9 | 11,673 | 10.6x | 3,844 | 196 | 760 | 0.87 |
| | | ND | 8.75e8 | 5,717 | 8.7x | 1,103 | 120 | 615 | 0.67 |
| digital_pll | 4,091 | AMD | 7.37e6 | 1,802 | 6.3x | 442 | 40 | 178 | 0 |
| | | ND | 5.01e6 | 1,225 | 5.8x | 236 | 36 | 147 | 0 |
| ASIC_100k | 99,340 | AMD | 6.68e8 | 6,725 | 4.8x | 1,789 | 170 | 894 | 0.92 |
| | | ND | 3.70e8 | 3,722 | 4.3x | 1,085 | 144 | 716 | 0.86 |
| logic_10k replica | 38,110 | AMD | 1.70e8 | 4,469 | 9.3x | 930 | 40 | 580 | 0.72 |
| | | ND | 1.30e8 | 3,405 | 8.6x | 733 | 50 | 556 | 0.69 |
| sram_10k replica | 17,042 | AMD | 4.72e7 | 2,771 | 8.7x | 920 | 58 | 211 | 0 |
| | | ND | 3.94e7 | 2,309 | 8.5x | 404 | 115 | 249 | 0 |
| chain_10k replica | 44,920 | AMD | 3.08e6 | 69 | 2.9x | 521 | | 53 | 0 |
| | | ND | 6.00e6 | 134 | 3.6x | 192 | | 82 | 0 |
| Power grid, aes | 108,496 | AMD / ND | 9.6e6 / 8.6e6 | 89 / 79 | 2.9x | 1,649 / 205 | 115 / 28 | 76 / 97 | 0 |
| Power grid, jpeg | 280,315 | AMD / ND | 2.07e8 / 1.10e8 | 739 / 392 | 5.6x / 4.6x | 2,850 / 507 | 74 / 29 | 267 / 240 | 0 |

Small SuiteSparse matrices are thin: F/n of 4 to 58, widest column 4 to 48. ASIC_100k: one strongly connected block holds 99.5% of the unknowns; the actual SuperLU factor under threshold pivoting matches the symbolic count (L+U 4.14M, F 6.60e8, no off-diagonal pivot); an f32 factor needs 2 refinement steps at a 1-norm condition estimate of 1.5e11.

Ablation, nested dissection, F: housekeeping full 7.21e9; mesh removed 3.45e9; coupling lumped 4.08e9; both 8.87e8. RAM128: 8.75e8; 3.06e8; 3.89e8; 4.44e7. logic replica: 1.30e8; 1.06e7; 8.48e7 (AMD); 7.47e5. On the real designs neither the mesh nor the coupling alone carries the fill; both must go. On the logic replica the mesh alone carries 92% of it, which is why B1 looked strong on synthetic decks.

## 5. B1's kill test [M]

Costs include GMRES orthogonalisation (g^2 n), which round 2 left out; at g of 12 to 25 it is no longer negligible on the smaller matrices.

| Set | F_LL / F_full(ND) | Iterations to 1e-6 / 1e-10 | Gain over best direct | Mesh factor built 4x / 16x off in step size | f32 mesh factor |
|---|---|---|---|---|---|
| logic_10k replica | 0.082 | 8 / 12 | 5.0x (2 ps), 6.7x (100 ps) | 11 to 13 / 10 to 13 | no extra iteration |
| sram_10k replica | 0.362 | 10 / 14 | 1.6x, 1.9x | 13 to 14 / 14 | no extra |
| chain_10k replica | 0.155 | 8 / 11 | 0.6x | 10 to 12 / 12 to 13 | no extra |
| digital_pll | 0.239 | 6 / 8 | 2.3x | 9 to 10 / 9 to 18 | no extra |
| RAM128 | 0.350 | 12 / 18 | 1.9x (1.4x at 1 ps, 2.2x at 1 ns) | 19 to 28 / 20 to 49 | no extra |
| housekeeping | 0.478 | 8 / 12 | 2.0x | 18 to 19 / 20 to 37 | no extra |

- Stress (half of all gates mid-transition) on RAM128: 27 / 36 iterations, 1.3x.
- Step-size sensitivity is worse on real meshes because decap cells couple the two supply nets. It does not matter: the mesh factor costs 1.1e7 against 7.2e9 for the full factor (housekeeping), so refactor it at every step-size change. The ladder and the weighted pair can be dropped.
- B2 per-lane saving: 2.0x (housekeeping), 2.2x (RAM128), 2.7x (digital_pll), 6.5x (logic replica), against the brief's 46x.
- SuiteSparse: a matrix-level proxy for the mesh (connected sets of symmetric M-matrix rows) finds nothing (0.4% of ASIC_100k's rows). B1 cannot be judged without the netlist.

## 6. Real power grids (task 5) [M]

| | aes, 108k nodes | jpeg, 280k nodes |
|---|---|---|
| Cholesky, once / per solve | 4.3e6 / 4.9e5 | 5.5e7 / 2.1e6 |
| Condition number at DC, raw / Jacobi-scaled | 1.6e6 / 1.8e5 | 1.3e6 / 1.8e5 |
| The same at h = 10 ps with 1 fF per node (synthetic) | 1.15e6 / 1.3e5 | 9.9e5 / 1.4e5 |
| f32 factor: error of the first solve; steps to 1e-12 | 1e-3; 3 | 8e-4; 3 |
| Aggregation AMG: cycle complexity; PCG iterations to 1e-10 | 5.2; 76 | 4.4; 75 |
| AMG-PCG per solve, in direct solves | 413x | 225x |
| Jacobi-PCG iterations | 2,225 | not converged in 3,000 |

Stand-alone V-cycles did not converge in 200. The solver is pyamg's default smoothed aggregation, not a tuned one; the grids have resistances from 0.0035 to 4.5 ohm. Transient conditioning on real capacitance is not measured (no such data reached).

## 7. Candidates

### N1. Coupling-lumped preconditioner on the whole matrix: killed
Factor the Jacobian with every coupling capacitor lumped to ground; GMRES on the exact matrix. Fill falls only 1.3 to 2.2x because the mesh stays; 8 to 16 iterations; 1.1 to 2.5x before orthogonalisation cost [M]. Dominated by N2.

### N2. Torn Krylov with a coupling-lumped cell block
- **Idea.** B1, but the cell-block factor is taken of `A_LL - alpha (C_cc - diag C_cc)`: each coupling capacitor between two signal nodes is replaced by the same capacitance to ground at both ends, in the preconditioner only. FGMRES runs on the exact Jacobian.
- **Numbers [M].** Cell-block F falls 3.9x (housekeeping), 6.9x (RAM128), 14x (logic replica). Iterations to 1e-10: 17, 25, 11 (digital_pll), 14 and 15 (replicas). Gain over nested-dissection direct, orthogonalisation included: housekeeping 7.1x; RAM128 4.0x at 10 ps (1.7x at 1 ps, 7.4x at 1 ns); digital_pll 3.1x; logic replica 9.1 to 16.9x; sram replica 3.4 to 5.0x. Stress on RAM128: 59 iterations, 1.2x.
- **Wins.** H0: flops and factor bytes. H2: per-lane work, as B2. H1: nothing beyond B1.
- **Breaks.** Small steps (coupling dominates the diagonal), arrays under heavy switching, thin decks.
- **Class.** Tolerance (linear residual), as B1.
- **ESpice verdict.** Stale-LU GMRES is closed, "pays only when F over nnz(L+U) exceeds about 2g+4". Real extraction meets that condition: 93 (RAM128), 348 (housekeeping), 92 (ASIC_100k), against 2g+4 of 38 to 54.
- **Needs.** Coupling capacitors tagged as their own element class; otherwise B1's hooks.
- **Prior art.** Coupling decoupling in fast-SPICE tools; from memory, unverified, no source opened.
- **Kill experiment.** Jacobians dumped from ESpice on a flattened housekeeping deck at 20 points across a clock edge; dead if median g exceeds 30 or the gain over nested-dissection direct is under 2x in time.

### N3. One-way stage preconditioner
- **Idea.** Tear the mesh as in B1. In the preconditioner only, lump coupling capacitors and gate capacitors (Cgs, Cgd, Cgb) to ground at both ends: `T_LL = A_LL - alpha (C_cc - diag) - alpha (C_gate - diag)`. What couples stages is then only the transconductance, which points one way, so `T_LL` is block lower triangular under a strongly-connected-component order. A block is a channel-connected stage with its output net; feedback loops (latches) merge into one block. Factor the blocks; solve by block forward substitution; `M = [[T_LL, 0], [A_GL, P_GG]]`; FGMRES on the exact Jacobian.
- **Numbers [M].** housekeeping: 25,374 blocks, largest 92 unknowns, block factor F = 6.6e4 and L+U = 2.0e5 (direct: 7.2e9 and 2.07e7), widest column 4, 51 block levels. 24 iterations to 1e-10 (16 to 1e-6): **62x** fewer multiply-adds than nested-dissection direct at 10 ps, 51x at 1 ns, orthogonalisation included. Over device states and seeds: 23 to 33 iterations, 37 to 67x. logic replica 4.8 to 5.2x; sram replica 2.2 to 2.8x; digital_pll 1.1x (1 ps) to 5.9x (1 ns). **RAM128: 66 iterations, 1.1x; restarted GMRES(30) takes 179 iterations (0.8x); under stress no convergence in 120 iterations, nor in 600 restarted.**
- **Wins.** H0: flops and bytes on random logic, where direct fill is worst. H2: per-lane state is about nnz(A), so lanes fit where a 2e7-entry factor per lane does not [A]. Single-run H2: not shown; per Newton iteration the chain is g times (block levels plus the mesh solve), about 24 x 350 steps on housekeeping against 2,974 columns or 408 supernodes for direct [A].
- **Breaks.** Latch and tri-state arrays (RAM128), steps near 1 ps, analog feedback through gate capacitance. Needs a measured fallback to N2 or direct.
- **Class.** Tolerance.
- **ESpice verdict.** "BTF blocks kept through the factor" is closed by census (one block of n-1 columns): true of the Jacobian, not of this preconditioner. Waveform relaxation is closed because it moves the time grid: N3 moves nothing. Stale-LU GMRES: reopen condition met, as N2.
- **Needs.** The device contract must expose gate-charge stamps apart from channel stamps (a mask is enough); coupling elements tagged; a strongly-connected-component planner on the masked pattern; a batched small dense LU (blocks of at most about 100) and a level-scheduled block substitution, both Gompute batch kernels; restart and fallback rules.
- **Prior art.** Channel-connected partitioning and one-way relaxation in timing simulators, block Gauss-Seidel preconditioning; from memory, unverified. Novelty unverified.
- **Kill experiment.** As N2's, on `logic_bsim4_10k` and the flattened housekeeping deck. Dead if median g exceeds 40 on logic designs. GPU measurement that would settle H2: time per FGMRES iteration (batched block LU, block substitution, SpMV) against a supernodal nested-dissection refactor on the same card; confidence in an H2 win today: low.

### Standing of round 2's candidates
- **B1**: alive at about 2x on real designs; no longer the post-layout winner by itself.
- **B2**: per-lane 2.0 to 2.7x with B1's block; with N3's block the per-lane state is about nnz(A) on logic designs.
- **B3**: its precondition holds (fronts of 600 to 2,200, 67 to 99% of F in wide columns). Still GPU-only; unexplored. It competes with N2/N3, which remove the wide fronts.
- **B7**: confirmed for column depth and for flops on thick matrices; not confirmed for supernode depth.

## 8. Limits
Counts, not time. Device values are synthetic, and iteration counts depend on them (RAM128). Fill counts do not. Largest real design: 163k transistors. Macro-level supply nets only. Random right-hand sides. Supernodes are fundamental, without amalgamation.

## Experiments

All in `/home/claude/work/r3/netlists/`, run with `python3 -I`. `lib.py` is the shared library.

| Script | Measures | Key numbers | Run time |
|---|---|---|---|
| `cal_espice.py counts` | Replica of ESpice's eight BSIM4 decks: n, L+U, F, depth against its records; round 2's method | n within 1; F ratio 0.97 to 1.18 | 20 s |
| `cal_espice.py suite <family>` | Orderings, ablations, B1 kill test, step sensitivity, f32, N1, N2 on a 10k replica | logic 0.082 and 12 iterations; sram 0.362 and 14 | 1 to 2 s each |
| `spef_build.py <name> <spef> <def> <cells>` | Same suite on real SPEF + DEF + sky130 cells | housekeeping 0.478, 12 iterations, 2.0x; RAM128 0.350, 18, 2.2x | 0.6 s, 20 s, **97 s** (housekeeping, over budget, run once) |
| `sweep.py <name> <full cost> <alpha...>` | B1, N2, N3 over step size, orthogonalisation included; restarted GMRES for N3 | housekeeping N3 24 iterations, 62x; RAM128 N3 66, 1.1x | 0.3 to 29 s |
| `depths.py` | Column and supernode depth of the full matrices | table in section 4 | about 60 s in all |
| `n3_levels.py` | N3 block count, sizes, block-DAG levels | 51, 26, 9, 13, 2 levels | under 10 s |
| `pdn.py <grid.sp.gz>` | Real power grids: counts, conditioning, f32, AMG, PCG | section 6 | 31 s, **87 s** (over budget) |
| `ss.py <matrix.mtx>` | SuiteSparse circuit matrices: block triangular form, counts, actual LU, f32, mesh proxy | ASIC_100k: F 3.7e8 (ND), widest 716 to 894 | 15 s |

## Sources

**Opened (files read this session).** ESpice development branch: `docs/perf_research/02-baseline.md`, `07-prior-work.md`, `10-device-lu-chain.md`, `dev/research/per-step-speed.md`, `src/solver/order.zig`, `nd.zig`. OpenFAT/VAMS-Conformance-Suite `external/spice-bench/postlayout/gen.py`. efabless/caravel: `signoff/*/openlane-signoff/spef/*.nom.spef`, `def/*.def`. efabless/caravel_mgmt_soc_litex: RAM128 SPEF and DEF. google/skywater-pdk-libs-sky130_fd_sc_hd: `cells/*/*.spice`. UMN-EDA/BeGAN-benchmarks: README and `real-circuit-benchmarks/sky130hd/data/*.sp.gz`. ShenShan123/SRAM-PG: README only. sheldonucr/GLU_public (ASIC_100k, add32), chenxm1986/nicslu (add20), DrTimothyAldenDavis/SuiteSparse `ParU/Matrix` (rajat01, rajat19, adder_dcop_05).

**Seen, not read.** arXiv 2404.05260 (SRAM-PG paper); the UCSB IBM power-grid benchmark page; sparse.tamu.edu matrix pages (search results only). The-OpenROAD-Project/OpenROAD and OpenSTA test SPEF and power-grid files (listed, not used). `caravel_core` and `mgmt_core_wrapper` SPEF (fetched, not analysed).

**Not verified.** The GLU3.0 level count for ASIC_100ks (1,626) is ESpice's citation; my 1,789 columns under AMD for ASIC_100k is of the same size but is not the same matrix or the same level definition. Sky130 sheet resistances are nominal values from memory. All prior-art attributions for N2 and N3.
