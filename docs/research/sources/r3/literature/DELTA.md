# DELTA from agent `literature`

## Facts to add or correct

- Published wall-clock gains for preconditioned Krylov on post-layout Jacobians: 3 to 18× (Li and Shi, DATE 2005; GPSCP, ICCAD 2012, TCAD 2015). *Published.* B1's 15 to 48× is a count.
- Li and Shi's gains include a successive-chord loop and a baseline without replay; the factor is refreshed when the step ratio leaves 0.625 to 2.5. *Published.*
- Plain refinement on f32 factors holds to κ ≈ 1e8 (Carson and Higham 2018, *published*). On a weakly grounded mesh the f32 factor is free to κ ≈ 1e7, then costs 11 to 15 GMRES iterations instead of 2 to 4; a shift plus an f64 constant-vector correction restores 3. *Measured here, toy.* Round 2's synthetic mesh has κ = 7.6e2.
- Forward non-Monte-Carlo noise carries m(m+1)/2 unknowns per step (Demir 1994, *published*); A6 carries m.
- Conventional event search: 2 to 4 solves per crossing (US 8,437,988, *published*). Have that patent reviewed against B5.
- Exact-product dense block LU exists since December 2026 (Carson and Ma): 6 to 16 moduli. *Published, simulated.*

## Win-table changes

- Post-layout, H1: f32 mesh factor only when κ permits; otherwise L2 or multigrid.
- Post-layout depth: add "solves: partitioned inverse (L1), about 16× fewer dependent steps (*published*); factorisation still open".
- Ensembles: split into moments (B4) and tails (mean-shift importance sampling: 1e3 to 7e7× fewer runs at 1e-5 to 1e-9, *published*).
- Parallel-in-time, H0: time pipelining, 1.3 to 2.3× on 2 to 4 idle cores, tiny decks (*published*).

## New or changed hooks

- A factor exposes three solve forms: replay, level schedule, product of inverse factors.
- Per-block near-null vectors; a condition test before a block may be f32.
- Event records carry what a saltation matrix needs (L3); A6 requires it on mixed-signal trajectories.
- Estimator layer: sampling-shift search, stratification, classifier blockade.
- B8: per-step charge differences must telescope exactly.

## New open decisions

- Does time pipelining fall under ESpice's closed "speculative retry lanes"?
- Support-circuit preconditioning as B1's fallback when the thick part is not a mesh.

## Confirmed

- ESpice's rows for Li and Shi and for Benk, Denk, Waldherr.
- Vendor GPU SPICE claims 4 to 12×, large post-layout only; none claims a pre-layout win.
- Not found in print: A3, A7, B2, B8. B1 is a new combination; B3 is new for sparse use.

## Refuted

- "Nothing shortens post-layout depth", for solves.
- "Plain f32 is free" for the mesh block above κ ≈ 1e7.
- A12 as an invention (SIMPLIS, XMODEL).

## Still unknown

- B4, B5, A6: known ideas elsewhere; circuit forms not found.
- A11: parareal on the envelope exists (2020); the all-at-once form was not found.
- Hocevar, Lightner, Trick 1983: not reachable.
- 38 of 45 dagger references unchecked; two bibliographic conflicts open.
- Any GPU behaviour of L1.
