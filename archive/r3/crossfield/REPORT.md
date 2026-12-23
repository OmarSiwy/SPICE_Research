# Round 3, lane `crossfield`: results from other fields, tested cheaply

Scope: ideas from numerical linear algebra, graph algorithms, statistics, approximation theory, compilers and machine learning that could speed up or strengthen the core. Six scripts were run here (2 cores, no GPU). Every number carries a label: **measured here** (counts on the synthetic `rails.py` family or the 4-unknown shared example), **published** (source opened this session), **ESpice-measured / ESpice-model**, or **argued**. Nothing here is a wall time and nothing ran on a GPU.

## 0. What changed

1. **The solve chain can be shortened, exactly up to rounding.** Rounds 1 and 2 said no challenger shortens the dependency chain. Inverting the pivot block of every supernode (selective inversion) turns a triangular solve into one matrix-vector product per supernode, so depth is counted in supernodal levels, not columns: 291 to 27 and 517 to 33 on the full matrix with no extra fill (measured here). The *refactor* chain is not touched by this and stays open; X2 and X3 are two speculative ways round it.
2. **B4's "1.68x above the floor" was a floor for iid sampling with a linear control variate.** Scrambled Sobol points cut the variance of B4's level 1 by 15 to 53x at 64 to 1,024 lanes; a quadratic surrogate fitted on 56 pilot lanes moves the floor itself by 25x (measured here, 6 parameters).
3. **The Laplacian-solver line does not beat B1's mesh choices on a regular mesh.** Randomised Cholesky and tree-based sparsifiers lose to the exact f32 factor and to multigrid on work and on depth per Newton iteration (measured here; the published comparisons agree). Hook only.
4. **A rational one-shot window needs no outer iteration.** Four or five complex-shifted solves in parallel reproduce a linear window to 1e-8 to 1e-10 at any length, where shift-invert Krylov needs 6 to 16 sequential solves (measured here). It is B6's kernel shape without B6's iteration, and it is an H2-only win.
5. Equality saturation, deflation, learned preconditioners and learned orderings: small or unproven; details below.

## 1. Top ten, by expected gain times confidence

| # | Candidate | Class | Problem class | Hardware | Gain (label) | Confidence |
|---|---|---|---|---|---|---|
| 1 | **X1** inverted pivot blocks: solves by supernodal level | rounding | post-layout (single, corners, ensembles): every triangular solve | H2; H1 for the f32 mesh factor | solve depth 11 to 25x lower on a direct factor, 4.2 to 7.5x on B1's per-Newton solve chain (measured here, counts) | medium-high (counts), medium (wall) |
| 2 | **X4** scrambled-Sobol lanes under the B4 telescope | estimator | ensembles | all; fills H2 | variance 15 to 53x lower at N of 64 to 1,024 on B4 level 1; 3 to 5.5x on a 2-sigma tail (measured here, 6-D). 1.9 to 51x at 31 to 403 variables (published) | medium-high |
| 3 | **X5** pilot-regression surrogate as control variate and chord start | estimator | ensembles and corners with up to about 30 parameters | all | 45 to 1,448x under B4 for the mean (measured here, toy) | medium; dimension-limited |
| 4 | **X6** rational one-shot window | mode | linear or linearised windows; parallel-in-time | H2 only | depth 1 batched solve against 6 to 16 sequential (measured here, counts) | medium (arithmetic), low-medium (wall) |
| 5 | **X3** chain-free torn preconditioner | tolerance | post-layout | H2, H1 | 637 to 1,032 full-width kernel steps per Newton, flat in size, no refactor chain; about 48x nnz(A) of work (measured here) | medium |
| 6 | **X11** parameter-axis predictor for lane starts | tolerance | pre-layout sweeps, ensembles | all | Newton iterations per lane at SPICE tolerance 2.00 to 1.27 (linear model) to 1.00 (quadratic) (measured here, toy) | medium |
| 7 | **X2** Newton-Schulz refresh of front inverses | tolerance, certified | post-layout refactor; per-lane cell blocks | H2 | depth 150 columns to 4 to 16 products, at 12 to 48x the flops (measured here, one front) | low-medium |
| 8 | **X9** deflated Newton for further operating points | analysis | DC of bistable circuits | all | 3 of 3 states of one latch from one start, no extra solver work; incomplete beyond that (measured here) | medium-low |
| 9 | **X7** randomised Cholesky as an SDD fallback | tolerance | irregular parasitic networks where multigrid setup fails | all | none on a regular mesh (measured here); wins on irregular graphs (published) | low |
| 10 | **X10** equality saturation on device equations with derivatives | exact or rounding, per rule | device evaluation, compile time | all | 1.01x exact class, 1.57x rounding class, all from one known rule (measured here) | low |

New against rounds 1 and 2: X1 (round 1 rejected partitioned inverses unmeasured), X2, X3, X4, X5, X6, X9, X10, X11. X7 is new but is a negative result.

## 2. Candidates

### X1. Inverted pivot blocks: triangular solves by supernodal level

- **Idea.** After factoring, invert the dense diagonal block of each supernode once. A solve then does, per supernode, `y_s = L_ss^-1 b_s` as a dense product, then one sparse update of later rows. Supernodes with no dependency between them run together. Optional relaxation: merge an elimination-tree chain into one dense block of at most B columns, paying fill for depth.
- **Measured here** (`c1b_depth.py`; L-solve depth, the U solve is the same):

  | Matrix (nested-dissection order unless stated) | Columns | Fundamental supernodes, no extra fill | Relaxed B = 32 | Fill at B = 32 |
  |---|---|---|---|---|
  | Full, 40x40 / 70x70 | 291 / 517 | **27 / 33** | 18 / 21 | +19% / +17% |
  | Mesh block | 112 / 197 | 21 / 23 | 16 / 20 | +17% / +20% |
  | Cell block | 56 / 79 | 19 / 21 | 14 / 17 | +11% / +12% |
  | Cell block, minimum degree | 147 / 185 | 46 / 47 | 27 / 32 | +6% / +3% |

  B1's solve chain per Newton iteration, 4 outer iterations times (cell L and U plus mesh L and L-transpose): 1,344 and 2,208 column steps; with X1, 320 and 352; with B = 32, 240 and 296. Column depth grows like the square root of the mesh size; supernodal depth grew by 6 levels from 11k to 34k unknowns.
- **Wins on.** H2, where a chain step is the binding cost (ESpice-model: 0.85 us per span step); H1 for the f32 mesh factor. It also makes each solve step a dense product, the shape the multi-right-hand-side solves of B2 and B4 want. No gain on H0.
- **Breaks.** Does nothing for the refactor chain (the cell block still refactors along 56 to 79 columns per Newton iteration). Most supernodes are single columns (2,480 blocks for 3,200 mesh nodes), so the gain comes from the separators. Inverting an ill-conditioned pivot block loses accuracy; guard with one refinement step.
- **ESpice prior verdict.** `10-device-lu-chain.md` lists the partitioned inverse as "no: different rounding". That is the bitwise-with-host rule, which this core does not inherit; the reopen condition is a rounding-class oracle. Round 1 rejected it without a measurement, on the argument that the inverse of a chain-like factor is dense; the no-fill form measured here does not have that problem.
- **Needs.** A factor object that can carry inverted pivot blocks and a solve-form tag; a relaxed-supernode width in the planner.
- **Prior art.** Yamazaki, Rajamanickam and Ellingwood (ICPP 2020) ship this as an option of a supernodal solve and report up to 12.4x over cuSPARSE on a V100 (published; baseline is cuSPARSE, not ESpice's persistent kernel). Their level count is unchanged by the inversion: the gain is supernodal levels against column levels.
- **GPU confidence: medium.** Settling measurement: on an A100 or H100, the level-set solve with inverted blocks against ESpice's column chain on the factor of `logic_bsim4_10k`, f64.
- **Kill experiment.** Dead if the per-level cost exceeds 10x the per-column step (the measured depth ratio), or if the backward error after one refinement step exceeds 1e-12 on a production deck.

### X2. Newton-Schulz refresh of front inverses (products only)

- **Idea.** With `X` the inverse of a pivot block from the previous Newton iterate (or from the nominal lane), iterate `X <- X + X (I - S X)`. Each step is two dense products; the residual `|I - S X|` squares each step and is the certificate. A front of width w then costs 2k dependent products instead of w dependent columns.
- **Measured here** (top separator front of the 40x40 deck, w = 150, condition 7.4e4): 2 / 3 / 4 steps to 1e-12 after all device conductances move by 0.1% / 1% / 10%; 6 steps after 1.5% or 7% of cells change state or after a factor-2 change; 8 after the step size changes by 2x or 10x; 38 from a cold start. One step costs 6x the flops of that front's dense LU, so 12x to 48x.
- **Wins on.** H2 only, and only inside the slack ESpice's model reports (the refactor uses 0.4 to 2.8% of the FP64 pipe): at 3 steps or fewer the arithmetic stays under about half the pipe. Natural uses: late Newton iterations, and per-lane cell blocks of B2 and B4 refreshed from the nominal inverse as one batched product over lanes.
- **Breaks.** Diverges when the spectral radius of `I - S X0` reaches 1 (a uniform doubling); needs an LU fallback. One front was tested with an exact interior; error propagation through a whole tree and fronts conditioned past 1e10 are untested.
- **Class.** Tolerance, with a computed bound. **ESpice prior verdict:** none found. **Prior art:** the iteration is classical; its use to refresh fronts across Newton iterates was not found (unverified as new).
- **GPU confidence: low-medium.** **Kill experiment:** on recorded Newton sequences of a real deck, dead if the median step count exceeds 4, or if a batched product chain of (tree levels) x (2k + 2) steps is no shorter in time than the chunked column chain.

### X3. Chain-free torn preconditioner

- **Idea.** Inside B1, replace the exact cell-block factor by block-Jacobi over cells (explicit 5x5 inverses, one batched product per sweep) and the mesh factor by a V-cycle with a polynomial smoother. Every step is a full-width product; there is no level schedule and no refactor chain.
- **Measured here** (`c1b_depth.py`): outer iterations 24 / 17 / 13 with 1 / 2 / 4 cell sweeps at 40x40 and 24 / 16 / 13 at 70x70 (identical within one iteration across sizes); 1,032 / 765 / 637 dependent kernel steps per Newton iteration. Work about 48x nnz(A), against 8 to 17x for B1 and 232 to 455x for the direct factor.
- **Wins on.** H2 and H1 when launches are cheap against chain steps, and as the simplest first GPU backend (only products and small dense batches, which is what Gompute's one-dimensional kernels express). At these sizes X1 has fewer steps (320 to 352 plus the cell refactor); X3 is flat in size.
- **Breaks.** Strongly coupled cells (analog loops), where block-Jacobi stalls. **Class.** Tolerance. **ESpice prior verdict:** none for this form. **Kill experiment:** dead if outer iterations exceed 40 on an extracted deck, or if a full-width step costs more than 5x a chain step.

### X4. Scrambled-Sobol lanes under the B4 telescope

- **Idea.** Draw each level's lanes from a scrambled Sobol set of N = 2^m points instead of iid normals; R independent scrambles give an unbiased estimate and its error bar.
- **Measured here** (`c2_qmc_cv.py`, R = 24; variance of the iid estimator over variance across scrambles):

  | Quantity | N = 64 | 256 | 1,024 | 4,096 | Rate |
  |---|---|---|---|---|---|
  | mean of y | 355 | 566 | 5,009 | 39,083 | N^-2.2 |
  | B4 level 1, `y_1 - y_lin` | 14.6 | 20.7 | 53.3 | 3,495 | N^-2.3 |
  | B4 level 2 | 8.1 | 24.3 | 98.9 | 1,072 | N^-2.2 |
  | second moment with control variate | 5.9 | 7.6 | 51.1 | 188 | N^-1.9 |
  | indicator of a 2-sigma tail | 3.0 | 2.8 | 4.0 | 5.5 | N^-1.2 |

  Embedded in 96 dimensions (each parameter a weighted sum of 16 normals), N = 1,024: 24.8 on the control-variate residual in plain order; **13.2 when one rotation puts the adjoint gradient on the first Sobol dimension (worse, lead refuted)**; 310 when the six true directions lead.
- **Published.** Singhee and Rutenbar (ISQED 2007): 1.9 to 51x fewer samples than Monte Carlo on three circuits with 31 to 403 variables, dimensions ordered by rank correlation from a 1,000-sample pilot; scrambling degraded convergence in their tests.
- **Wins on.** Every class; the lane count is a power of two, which suits a card. **Breaks.** Tails (3 to 5.5x): keep importance sampling for those. High dimension without an ordering. **ESpice prior:** sampling there is grid, Latin hypercube and Monte Carlo (`15-design-sweeps.md`); no low-discrepancy set. **Needs.** A point-set interface in the estimator layer; sensitivity-ordered dimensions. **Kill experiment:** a mismatch deck with at least 100 parameters; dead if the factor at N = 1,024 is under 2 on the level-1 quantity.

### X5. Pilot-regression surrogate as control variate and chord start

- **Idea.** Solve K pilot lanes fully, fit a low-degree polynomial of the standardised parameters to the state, then use it twice: as a control variate whose mean is closed-form (so the estimate stays unbiased whatever the fit quality), and as the starting state of every other lane's chord iteration.
- **Measured here** (6 parameters, 20,000 test lanes):

  | Surrogate | Residual std | Variance against the linear model | B4 telescope, cost x eps^2 | Against B4 |
  |---|---|---|---|---|
  | linear (round 2) | 2.96 mV | 1 | 1.77e-5 | 1 |
  | quadratic, K = 56 | 0.59 mV | 25x | 3.9e-7 | 45x |
  | quadratic, K = 200 | 0.49 mV | 37x | 2.6e-7 | 67x |
  | cubic, K = 500 | 0.10 mV | 818x | 1.2e-8 | 1,448x |

  The pilot is repaid once the target error on the mean is under 96 to 284 uV (sigma is 51.7 mV); looser targets are already met by B4 in a few hundred passes. Combined with X4 on the new level 1: a further 8.9x at N = 1,024.
- **Published.** Peherstorfer, Willcox and Gunzburger (SISC 2016): a multifidelity estimator stays unbiased for the high-fidelity statistic without error bounds on the surrogates, with gains of orders of magnitude.
- **Breaks.** Terms grow like d^2/2 (28 at d = 6, about 5,000 at d = 100): past roughly 30 parameters it needs sparsity, an active subspace or Hessian-vector adjoints. **Class.** Estimator. **Needs.** Pilot stage, surrogate with known mean, start-state provider. **Kill experiment:** dead if the surrogate's residual variance is over a quarter of the linear model's at the deck's parameter count with K under 10% of the lanes.

### X6. Rational one-shot window

- **Idea.** `exp(z)` is approximated on the negative real axis by `sum_k c_k / (z - p_k)`. Then `x(h) = -sum_k c_k (h G + p_k C)^-1 C x0`: K independent complex-shifted solves, half of them by conjugate symmetry, for any window length h, with no step error and no outer iteration. A singular C is harmless because the approximant vanishes at infinity.
- **Measured here** (`c3_rational.py`): 8 poles give a scalar error of 6.3e-8, 10 poles 1.6e-9, 14 poles 4.2e-12. On one supply rail (1,600 unknowns, stiffness 1.1e3) and on the full non-symmetric 12x12 deck (eigenvector condition 1.4e5):

  | Method | Solves for 1e-4 | Solves for 1e-7 | Depth |
  |---|---|---|---|
  | rational, 8 / 10 poles | 4 / 5 complex, error 4.5e-9 to 1.8e-8 / 1.2e-10 to 1.3e-9 | same | 1 |
  | shift-invert Krylov | 6 to 10 | 10 to 16 | sequential |
  | TR-BDF2, uniform steps | 16 to 64 | 512 to 2,048 | sequential |
  | trapezoid, uniform steps | 32 to 512 | 256 to 1,024 | sequential |

  The 14-pole form stalls near 1e-9 (residues up to 187). SciPy's `residues()` for this fit were accurate only to 1e-3; residues were refitted by least squares.
- **Guarantee.** For a symmetric definite pair (an RC mesh) the error is bounded by the scalar error on the negative axis. No bound for the non-symmetric case; measured only.
- **Wins on.** H2 only: 4 to 5 complex lanes fit inside the 55 to 263 free lanes of a chain-bound factor (ESpice-model), so a window costs one batched refactor and one batched solve. On H0 and H1 it loses to shift-invert Krylov whenever a factor costs much more than a solve (4 to 5 complex factors against one real one).
- **Published.** Börner and Güttel (2025): one pole set serves every output time across three decades with 19 complex solves at 81k unknowns, over 10x faster in parallel than per-time approximants. Hecht et al. (2023): round-off limits the partial-fraction form (degree at most about 32).
- **ESpice prior verdict.** MATEX routing for linear decks is closed: up to 3x more work and wrong on pulse edges; reopen when it handles a fast edge and `uic`. X6 does not fix edges by itself: windows must be cut at breakpoints, which B5's step machine already does. Nonlinear decks need an exponential Rosenbrock step, K refactors per step, H2 only (argued).
- **GPU confidence: low-medium.** Settling measurement: B6's (one 64-lane complex refactor against one real lane on an FP64-class card). **Kill experiment:** dead if 5 complex lanes cost more than 3 sequential real solves.

### X7. Randomised (approximate) Cholesky on the mesh: negative on a regular mesh

Measured here (`c1a_ac_sparsify.py`), mesh block of 3,200 and 9,800 nodes:

| Mesh preconditioner | Factor nnz / triangle of P | Solve depth | PCG its | Outer its | Mesh depth per Newton | Mesh work / nnz(P) |
|---|---|---|---|---|---|---|
| exact, minimum degree | 4.2 / 5.5 | 154 / 296 | 1 | 4 | 1,232 / 2,368 | 20 / 26 |
| exact, nested dissection | 4.7 / 6.0 | 112 / 197 | 1 | 4 | 896 / 1,576 | 23 / 29 |
| randomised Cholesky, random order | 1.9 / 1.9 | 47-50 / 53-56 | 29-33 | 35-39 | 3,548 / 4,106 | 84 / 88 |
| same, dynamic minimum degree | 1.65 / 1.66 | 121-144 / 206-317 | 25-27 | 30-33 | 8,047 / 18,348 | 62 / 66 |
| V-cycle, Chebyshev smoother (40x40) | — | 40 products | 10 | 12 | 480 | 32 |
| tree + 0 / 10 / 30% off-tree edges (40x40) | 0.67 / 1.01 / 1.45 | 13 / 39 / 62 | 96 / 61 / 37 | 80 / 75 / 46 | 2,080 to 5,850 | 65 to 91 |

Under a random order the randomised factor's depth stays near 50 from 3,200 to 20,000 nodes while exact depth goes 112, 197, 280; its fill stays at 1.9. But it needs 9 to 10 times the outer iterations, so per Newton iteration it is deeper and costlier than the exact factor until the mesh passes roughly 50k nodes (extrapolated from the three sizes, not measured), and the V-cycle beats both. Published results agree: multigrid codes run up to 4.1x faster than it on grids (Gao, Kyng, Spielman 2023); on an A100, AmgX took 10 iterations and 68 ms where the parallel randomised factor took 40 and 527 ms, while the randomised factor won on road and social graphs where incomplete Cholesky did not converge and AmgX ran out of memory (Liang et al. 2025). Theory offers polylogarithmic depth (Sachdeva and Zhao 2023, abstract: depth O(log^2 n loglog n)); no implementation is claimed there. **Verdict: hook only**, as the fallback for irregular SDD blocks. Kill: dead if a V-cycle converges within 2x of its grid count on an extracted non-grid network.

### X9. Deflated Newton for further operating points

Multiply the residual by `m(x) = prod_i (|x - r_i|^-p + 1)` over roots already found. The Newton step for the deflated system is the plain step divided by `1 - (grad m . dn)/m`: same Jacobian, same factor, one dot product. Measured here (`c6_deflation.py`, resistor-loaded latches): one latch, 3 of 3 roots from one start in 6, 10 to 11 and 15 to 35 iterations with a 5 V step cap, but 1 of 3 with a 1 V cap; two latches 3 to 5 of 9; three latches 4 to 9 of 27. Every root is checked against the undeflated residual; completeness is not guaranteed and the result depends on damping. Class: analysis. Needs a step-scale hook in the nonlinear solver. Source: Farrell, Birkisson, Funke (abstract only). Kill: dead if it misses the second stable state of a single latch under the default limiter.

### X10. Equality saturation on device equations with derivatives

Measured here (`c4_egraph.py`, both MOS regions, 21 outputs):

| Form | add | mul | div | exp | Weighted (div 6, exp 25) |
|---|---|---|---|---|---|
| dense duals, 4 lanes | 96 | 95 | 35 | 2 | 451 |
| pruned lanes + global common subexpressions | 32 | 29 | 10 | 2 | 171 |
| + exact-class rewrites | 30 | 29 | 10 | 2 | 169 |
| + rounding-class rewrites | 30 | 29 | 0 | 2 | 109 |

The step that matters is pruning plus sharing (2.64x), which VerA's per-row lanes already aim at. Saturation adds 1% in the exact class. Its 1.57x in the rounding class is one rule, division by a setup constant, which ESpice's census already lists (M2, 100 sites in BSIM4). Factoring and reassociation found nothing. Published: ACC Saturator reports 1.10x to 1.29x average on NPB kernels on an A100 with fast-math baselines. Verdict: a VerA-side option with per-rule class tags, low priority. Kill: dead if under 10% on BSIM4's intermediate form.

### X11. Parameter-axis predictor for lane starts

Start each sweep or ensemble lane from `x0 + S dp` (the sensitivities B4 already has) or from X5's surrogate. Measured here: Newton iterations at SPICE tolerance 2.00, 1.27, 1.00; to 1e-12, 3.83, 3.01, 2.95; chord iterations with the nominal factor the same. ESpice closed the *time-axis* quadratic predictor because it moved the time grid; this one acts on the parameter axis and moves no grid. Class: tolerance. Kill: dead if the iteration count per lane does not fall on a deck with a region change between lanes.

## 3. Leads examined, one line each

| Lead | Verdict | Label |
|---|---|---|
| Laplacian / SDD solvers, randomised Cholesky | X7: loses on a regular mesh; depth near 50 and fill 1.9 flat in size | measured here, published |
| Spectral sparsification | loses on a regular mesh (37 to 96 inner iterations). pGRASS reuses one static sparsifier over all time steps and reports 32.4x over CHOLMOD on transient power grids up to 3.6e8 nodes: support for B1's mesh-once rule at sizes far above ours | measured here, published |
| Randomised sketching, low-rank Schur complements; HSS / HODLR | not tested. Fronts here are 150 to 300 wide; ESpice measured block low-rank at 0.13 to 0.26 of dense flops in 2D, little in 3D | ESpice-measured; rest unverified |
| Rational approximation | X6 | measured here, published |
| Contour-integral eigen-solvers for pole-zero | not researched | unverified |
| Quasi-Monte Carlo | X4 | measured here, published |
| Multifidelity, surrogate control variates | X5 | measured here, published |
| Subset simulation, cross-entropy, normalising-flow importance sampling | not tested. A flow proposal has an exact density, so the estimator stays unbiased; one paper's abstract reports up to 3.5x over earlier importance samplers on SRAM | published (abstract) |
| Tensor-train or reduced basis across corners | not researched | unverified |
| Koopman / dynamic mode decomposition | not researched; argued to coincide with Krylov extrapolation on snapshots | argued |
| Pryce's structural analysis, dummy derivatives | not opened; a topology-based index check is the circuit-specific alternative | unverified |
| Deflation, numerical algebraic geometry | X9; all-solution homotopy scales exponentially (argued) | measured here |
| Operator splitting, IMEX | not researched | unverified |
| Asynchronous and Jacobi triangular solves | discarded: on a K40 one Jacobi sweep replaced a 7.8 ms solve by 0.10 ms on four matrices, but on the circuit matrix `dc` the U solve went from 4.65 to 26.57 ms, and non-normal factors may diverge. X1 gives the depth cut without approximation | published |
| Sparse differentiation by colouring | not needed: the device contract returns exact per-device Jacobians; pull-style assembly (A13) already removes scatter races | argued |
| Interval numerics as an oracle | not tested | unverified |
| Equality saturation, superoptimisation | X10 | measured here, published |
| Learned preconditioners | discarded for now. Chen (2024) trains a network per matrix and uses it in flexible GMRES on 800 matrices; the opened part gives no win rate. B1 is at 4 iterations already. Reopen for thick non-mesh blocks solved a million times | published (partial) |
| Learned orderings | discarded. ReFill reports 0 to 13.6% less fill than minimum degree on grids of at most 100 vertices; no depth objective, no nested-dissection comparison visible | published (partial) |
| Learned Newton guesses | X11, X5 (regression, not a network) | measured here |
| Discovered kernels, LLM autotuning | no evidence on this workload. AlphaEvolve needs an automated evaluator, which this core's oracle-first design provides; nothing to register | published (abstract) |
| Single-direction gradient alignment for Sobol | refuted here (24.8 fell to 13.2) | measured here |

## Experiments

All in `/home/claude/work/r3/crossfield/`, run with `python3 -I <file>`. `rails.py`, `shared.py`, `x1b_fgmres.py` are copies from `experiments2/`.

| Script | Measures | Key numbers | Run time |
|---|---|---|---|
| `c1a_ac_sparsify.py` | Randomised Cholesky (three orders, 3 seeds), tree sparsifiers, exact factors and a Chebyshev V-cycle as B1's mesh solve: fill, solve depth, PCG and outer iterations | Table in X7. Depth of the randomised factor 43 / 52 / 50 at 3,200 / 9,800 / 20,000 nodes against 112 / 197 / 280 exact | 12.8 s |
| `c1b_depth.py` | Supernodal-level depth with and without relaxed chains; block-Jacobi cells; Newton-Schulz warm starts | 291 to 27, 517 to 33; 24 / 17 / 13 outer iterations; 2 to 8 steps warm, 38 cold | 8.3 s |
| `c2_qmc_cv.py` | Scrambled Sobol against iid on B4's quantities; regression surrogates as control variate and start; 96-D embedding | Tables in X4, X5; iterations 2.00, 1.27, 1.00 | 2.2 s |
| `c3_rational.py` | Rational one-shot window against trapezoid, TR-BDF2 and shift-invert Krylov, symmetric and non-symmetric | Table in X6 | 17.5 s wall, 8.1 s CPU |
| `c4_egraph.py` | Operation counts of the shared example with derivatives under four treatments | 228, 73, 71, 61 operations | 0.3 s (a first run with a 40,000-node cap took 104 s and gave 63 operations) |
| `c6_deflation.py` | Deflated Newton on 1 to 3 latches, two step caps, two powers | 3 of 3; 3 to 5 of 9; 4 to 9 of 27 | 1.4 s |

Limits. Counts only. One synthetic matrix family (conductance-dominated regular meshes, linearised cells) and one 4-unknown circuit with six parameters. The randomised Cholesky is a plain Python version of the published sampling rule, with merged multi-edges. The sparsifier is a simplified tree-plus-edges scheme without the published similarity filter. Newton-Schulz was run on one front with an exact interior. The e-graph is a minimal one with greedy extraction and a node cap; it did not saturate. Depth is counted in dependent steps and says nothing about the cost of a step.

## Sources

**Opened this session**
- Liang et al., "Parallel GPU-Accelerated Randomized Construction of Approximate Cholesky Preconditioners", arXiv:2505.02977v2 (figures' values not in the text).
- Gao, Kyng, Spielman, "Robust and Practical Solution of Laplacian Equations by Approximate Elimination", arXiv:2303.00709v2 (first half).
- Liu, Yu, "pGRASS-Solver", IEEE TCAD 42(9), 2023 (text; tables not extracted). https://numbda.cs.tsinghua.edu.cn/papers/tcad23.pdf
- Singhee, Rutenbar, ISQED 2007. https://users.ece.cmu.edu/~rutenbar/pdf/rutenbar-isqed07.pdf
- Chen, "Graph Neural Preconditioners for Iterative Solutions of Sparse Linear Systems", arXiv:2406.00809v3 (first half).
- Harb, Lam, "ReFill", arXiv:2501.16130v2 (first part).
- Matsumura et al., "ACC Saturator", arXiv:2306.13002v3.
- Hecht et al., "Parallel approximation of the exponential of Hermitian matrices", arXiv:2306.16778v1.
- Börner, Güttel, "Fast parallel transient electromagnetic modeling using a uniform-in-time approximation to the exponential", arXiv:2506.11657.
- Sachdeva, Zhao, "A Simple and Efficient Parallel Laplacian Solver", arXiv:2304.14345 (abstract).
- Farrell, Birkisson, Funke, "Deflation techniques for finding distinct solutions of nonlinear PDEs", arXiv:1410.5620 (abstract).
- Liu, Dai, Xing, "Seeking the Yield Barrier", arXiv:2307.15773 (abstract).
- Anzt, Chow, Dongarra, "Iterative sparse triangular solves for preconditioning", Euro-Par 2015. https://faculty.cc.gatech.edu/~echow/pubs/europar-2015.pdf
- Novikov et al., AlphaEvolve, arXiv:2506.13131 (abstract).
- Gondhalekar et al., "Mapping Sparse Triangular Solves to GPUs", arXiv:2508.04917v1.
- Yamazaki, Rajamanickam, Ellingwood, "Performance Portable Supernode-based Sparse Triangular Solver for Manycore Architectures", ICPP 2020. https://www.osti.gov/servlets/purl/1804644
- Peherstorfer, Willcox, Gunzburger, "Optimal Model Management for Multifidelity Monte Carlo Estimation", SISC 2016 (abstract). https://dspace.mit.edu/handle/1721.1/108618
- ESpice `development`: `docs/perf_research/07-prior-work.md`, `10-device-lu-chain.md`, `12-math-and-contract.md` section 4, `15-design-sweeps.md` (by search); VerA `src/codegen/device/codegen/plan/core.zig` (by search).

**Seen in search results, not read**
- arXiv:2011.07769 (rchol), 1911.04382 (GRASS), 2206.06223, 2305.16368, 2104.03546, 2605.17362, 1404.0447 (PSelInv), 2504.19171, 1907.04511, 2212.02406, 2609.04433, 2404.00786, 2607.18018 (rational approximation of the exponential with real poles; relevant to X6, since real poles would mean real lanes), 2610.34964; the SuperLU_DIST v7 paper; the NOFIS paper; the multifidelity survey.

**Not verified (from memory; do not cite)**
- Pan and Reif on Newton iteration for parallel inversion; Raghavan on selective inversion; Alvarado, Pothen, Schreiber on partitioned inverses; Kyng and Sachdeva 2016; Spielman and Srivastava; Reissig, Martinson, Barton on structural index; Estévez Schwarz and Tischendorf on topological index; Trefethen, Weideman, Schmelzer on best rational approximation of the exponential; AlphaTensor and AlphaDev.
