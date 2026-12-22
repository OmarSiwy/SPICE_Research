# DELTA from `timescales` (round 3)

## Facts to add or correct
- **PNOISE in A09 is verified** (measured here, `s3_pnoise.py`): conversion matrix 20.9988 nV/rtHz; 147-lane nonlinear sideband-injection transient 20.9989-20.9991; paired Monte Carlo ratio 1.0144 +- 0.0014 against 1.0122. Remove "not independently verified" from 2.1 and 4.10.
- Multirate's failure is at the **interface**, not L-stability (measured here, `s1_multirate.py`): LTE-only acceptance gives 15-80x the single-rate error with trapezoid and TR-BDF2 alike.
- A travelling diffusion front is no multirate workload: multirate 0.26-1.5x (measured here).
- Unwarped envelope fails on a VCO: 6,281 Newton iterations against WaMPDE's 127, 17x worse amplitude (measured here; Narayan and Roychowdhury 2003, opened).
- Mixed-signal cost scales with pins and edge spread, not gates. Locating events removes 1.8-2.6% of attempts; not restarting removes 2.0-3.7x of steps (measured here).
- GPU logic simulators gain from cycle batches (GATSPI, opened: 92-1,198x kernel); an analog loop has none (argued, medium).

## Win-table changes
- Split "Widely separated time scales": latent/active with a local fast set: **S1** on H0 (8.3-69x unknown-solves, linear toy), incumbent on H1/H2. Autonomous carrier: **S4 (WaMPDE)**. Forced carrier and converters: incumbent.
- Mixed-signal: **B5 + S2** (engine runs per event 3.0-5.3 to 1).
- New row "Periodic and RF": incumbent everywhere.

## New or changed hooks
- Per-row charge ledger and promotion test; residual kernel on a row subset at an interpolated state; sub-factor keyed by partition set (S1).
- Device contract: `min_response_delay` (S2); output-waveform descriptor with exact interval integrals and next corner (S3, RNM/XMODEL-style blocks); real-valued input sampling at a located event.
- `envelope`: a warped solver, one extra unknown and one phase row (S4).
- Cycle skipping uses weights ((m+1)/2, (m-1)/2) (S5).
- Oracles: sideband-injection lanes for PNOISE/PXF (S6); two multirate fixtures for S1, LTE-only as red control.
- Hooks only: S3; S7 two-level HB preconditioner.

## New open decisions
- S1's leftover charge: apply at slab end (0.96-1.09x error, hurts fronts) or carry (0.99-1.11x; 2.00x at small slabs). Default: carry.
- Planner feature for multirate: fast-set persistence.

## Confirmed
- B5 at scale; TR-BDF2 buys steps more than solves (Newton 0.93-1.62x).
- Block-diagonal HB preconditioning; matrix-free shooting.
- HB is the sturdier oscillator solver (7 of 8 guesses; shooting 4 of 8).

## Refuted
- B5(iv)'s per-slab audit as sufficient: 2.3-4.7x error at small slabs until the charge is kept.
- Backward-Euler macro step as the multirate repair.
- Integral phase condition; time-domain sweep preconditioner alone; cycle-map envelope on a buck (0.33-1.6x).

## Still unknown
- S1 with nonlinear devices and factor rebuilds counted.
- ESpice's 0.385 V ladder failure (not reproduced).
- WaMPDE on a ring VCO or a divider PLL.
- Matched-accuracy RNM/XMODEL speed-ups (vendor claims only).
- GPU logic evaluation per clock at 1e5 gates, 1 and 8,192 lanes.
