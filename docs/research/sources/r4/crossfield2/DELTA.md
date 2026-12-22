# DELTA, lane `crossfield2` (round 4)

[M] measured here, [P] published and opened, [A] argued. Real designs carry synthetic device values.

## Facts to add or correct
- 2.5: "fronts 615 to 2,200 wide" is front order. Widest pivot block: 786 (housekeeping), 428 (RAM128), 139 (digital_pll); pivot blocks at least 128 wide hold 4.6%, 4.8%, 17.6% of factor flops [M].
- 2.2: block low-rank on real fronts, whole-factor flop model: 0.60 / 0.74 at 1e-4 and 0.90 / 0.96 at 1e-8 (housekeeping / RAM128); 2D control 0.35 and 0.61 [M ranks, A model].
- A factor costs 93 (RAM128) and 348 (housekeeping) solves: ESpice's reopen bar for stale-factor Krylov (about 10) is met [M].

## Win-table changes
- None. Ensemble moments: add "B4 at 400 mismatch parameters: 590x, one 120-unknown analog cascade" [M].

## New or changed hooks
- **Register Y4**: build-time index check (topological; signature method with its success check for pattern-only devices). Outputs: diagnostic, index-2 unknowns, algebraic-row mask, admissible initial conditions. 39 ms at 152,974 unknowns [M].
- Hook Y5c: device-free symmetric factor `G_wires + (2/h) C` as a constant preconditioner in the torn-Krylov registration. GMRES 16 iterations at 1 ps (4.3x, 19.3x by counts); 53 or none at 10 ps [M].
- Hook Y1b: block low-rank at 1e-2 as a preconditioner (model 0.10, 0.37 of factor flops; iterations unmeasured).
- Hook Y2c: cut-HDMR / tensor-train surrogate under X5, up to about 10 parameters (0.010 mV at 577 solves against 0.10 mV at 500) [M, toy].
- Hooks Y3b, Y3c under S4: amplitude-observable oscillator start (fail to 3 iterations); slow-axis predictor (2.21 to 1.47 Newton iterations per slow step) [M, toy].

## New open decisions
- Device contract: a stamp class (capacitor-like, inductor-like, voltage-defined, current-defined, other) for Y4.
- Index-2 unknowns: exclude from convergence and error tests, or scale by h.
- Whether assembly keeps linear and device stamps separable (Y5c, N2).

## Confirmed
- TR-BDF2 (B5) removes index-2 ringing from the first step; the trapezoid rings at 100% of the jump indefinitely [M].
- DMD on stroboscopic snapshots is reduced-rank extrapolation: equal to 1e-4..1e-10 V, same iteration counts [M].

## Refuted
- Hierarchical formats on real fronts: top-level rank 46 to 60% of the block at 1e-4, 79 to 85% at 1e-8; HODLR stores 0.95 to 1.00 of dense [M].
- Reduced basis across mismatch: 101 of 120 snapshot modes above 1e-2 at 400 parameters [M].
- Fixed-pass IMEX on real structure: contraction factor 1.3 at 1 ps, 12.8 at 10 ps [M].

## Still unknown
- GMRES iterations of a whole block-low-rank factor at 1e-2.
- Y5c with production models and adaptive steps; any GPU timing.
- Tensor-train cross sample counts; reduced bases on transient snapshots.
