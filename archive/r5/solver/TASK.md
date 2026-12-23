# Topic `solver`: circuit-matrix factor and solve on many cores, beyond what is planned

Measured: the mesh (1,152 transistors on a supply grid) spends 418 of 495 ms in the factor and does not scale; transients spend 5 to 15% in factor and solve, serial, which caps them on 16 cores; AC does not scale. Being built: supernode tiles, relaxed supernodes, subtree-parallel factor and solve, METIS-quality ordering, torn Krylov.

Questions:
1. What do the best recent circuit solvers do that the plan does not: CKTSO, NICSLU, HyLU, Basker, ShyLU, KLU2, SFLU, PanguLU, iSMO/iSaMe-style pipelines, papers of 2023 to 2026? Read their kernels and scheduling, and their measured numbers against KLU at 16 cores on circuit matrices, not on PDE matrices.
2. The triangular solve: the ceiling at 16 cores on our cases; partitioned inverses, sparse approximate inverse of the top, blocking many right-hand sides (AC, sweeps, sensitivity), level merging.
3. Not factoring at all: chord and Broyden steps with a certified contraction, low-rank update of the factor when few devices moved (Sherman-Morrison-Woodbury, Davis-Hager row modification for LU), partial refactor of only the columns whose values changed (the path in the elimination tree), reusing the factor across time steps when h is unchanged. Count, on real transients of our cases, how many columns change by more than what matters per iteration.
4. AC: a sweep of 1,001 frequencies on one pattern. Batched complex refactor in lanes across frequencies with a fixed pivot order and a growth check, rational Krylov or model reduction with a certificate, shifted-system recycling. What reaches 3x at 16 cores with margin?
5. The symbolic step: AMD-class ordering in parallel or incremental; the cost at 10k and 100k unknowns against KLU's.
