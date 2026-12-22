# DELTA: crossfield lane

## Facts to add or correct
- Section 2.5, "nothing shortens the chain": true for the refactor, wrong for the solve. With each supernode's pivot block inverted, solve depth is 27 / 33 supernodal levels against 291 / 517 columns at no extra fill; 18 / 21 at +19% / +17% fill (measured here, `c1b_depth.py`). Published: up to 12.4x over cuSPARSE on a V100 (Yamazaki et al., ICPP 2020).
- B1's solve chain per Newton iteration: 1,344 / 2,208 column steps; 320 / 352 with inverted blocks (measured here).
- B4's "1.68x above the floor" holds only for iid sampling with the linear control variate. Scrambled Sobol cuts level-1 variance 15 to 53x at 64 to 1,024 lanes; a quadratic surrogate from 56 pilot lanes lowers the floor 25x (measured here, 6 parameters). Published: 1.9 to 51x at 31 to 403 variables (Singhee, Rutenbar 2007).
- Randomised Cholesky and tree sparsifiers need 30 to 80 outer iterations against 4 on the regular mesh (measured here; published results agree).

## Win-table changes
- Post-layout, H1 and H2: B1 **plus X1** (inverted pivot blocks). Depth row: solve bound is supernodal levels; refactor depth stays open.
- Ensembles: B4 **plus X4** (scrambled Sobol); plus X5 (surrogate control variate) up to about 30 parameters.
- Parallel-in-time, H2: **X6** rational window for linear windows; B6 otherwise.
- Pre-layout sweeps: X11 lane-start predictor (2.00 to 1.27 iterations).

## New or changed hooks
1. Factor object: optional inverted pivot blocks, solve-form tag, relaxed-supernode width.
2. Dense-front `refresh(previous inverse)` with residual certificate and LU fallback (X2).
3. Chain-free preconditioners: block-Jacobi cells, products-only V-cycle (X3).
4. Estimator layer: point sets with replicates; known-mean surrogate control variate with a pilot stage; lane start-state provider.
5. Window solver: pole and residue table, K complex lanes on B6's kernel.
6. Nonlinear solver: step-scale hook, known-roots list (deflation, X9).

## New open decisions
- Rounding-class solves on GPU backends (default: on; off for the H0 reference).
- Ensemble point set (default: scrambled Sobol, 8 to 16 replicates).
- Relaxed supernode width (default: 32).

## Confirmed
- B1's f32 exact factor or V-cycle are the right mesh solvers on a regular mesh.

## Refuted
- "Nothing shortens the chain" (solve part); round 1's unmeasured rejection of partitioned inverses.
- One-direction gradient alignment for Sobol (24.8x fell to 13.2x).
- Equality saturation as a lever: 1% in the exact class.

## Still unknown
- The refactor chain: Newton-Schulz refresh took 2 to 8 product steps at 12 to 48x the flops on one front.
- Every GPU wall time. For X1: level-set solve with inverted blocks against ESpice's column chain on `logic_bsim4_10k`, A100 or H100.
- X5 past 30 parameters; X4 on tails; X6 on driven decks with edges.
- Not researched: hierarchical matrices, tensor trains, Koopman methods, structural index analysis, IMEX.
