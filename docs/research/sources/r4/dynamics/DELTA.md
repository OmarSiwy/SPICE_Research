# DELTA, lane `dynamics` (round 4)

Counts measured here on toys (bench MOSFET, 97-489 rows; one behavioural PLL).

## Facts to add or correct
- S1 on nonlinear circuits, ideal rail, reltol 1e-3: 5.3-10.0x unknown-solves and 5.0-9.8x device evaluations at 0.7-0.9x single-rate error on event-local logic (2 circuits); 3.2-3.8x / 1.8-2.5x at 12-18% activity; 5.0-6.9x / 4.3-6.0x for a ring beside a bias network.
- Sample-and-hold: 4.2-5.2x the error at equal tolerance; 2.08x / 1.44x at matched error (one circuit).
- A shared resistive rail cuts the evaluation saving to 0.5-2.5x in all 9 cases on chains and logic (ESpice closure reproduced); a travelling front keeps 4.6-4.9x.
- At vntol 1 uV, microvolt rail coupling promotes about half the rows (traced, one circuit).
- A nonlinear logic front is a multirate workload (round 3 said no, for RC diffusion).
- PLL: plain transient gave a wrong slip count in all 3 configurations; its control-voltage offset is 27-37 mV at reltol 1e-3, 1.4-1.8 mV at 1e-5.

## Win-table changes
- Widely separated time scales, H0: "Incumbent. S1 (as D1) pays 5-10x only with event-local activity and a quiet or ideal rail; S4 needs D5 for loops with counters." Medium.
- Mixed-signal: add "oscillator-driven loops: S4 + D5, 127-178x fewer steps and 12.6-16x fewer VCO evaluations than the best transient at 97-290x lower error (one toy); B5's TR-BDF2 loses there (1.6x more Newton iterations)".

## New or changed hooks
- S1 stays a hook, as D1: ledger from fast-device stamps (no audit evaluations), leaky, redo on overshoot. Needs per-device terminal currents and charges at both ends of a macro step.
- D2 rail shadow block (9.8x / 9.55x in one sub-tolerance case, with D3 only).
- D3 hold known-fast rows in the macro step, per partition, edge-driven only.
- D5 phase events, extending registration 8: the envelope exposes phase and crossing location on its dense output; a digital input binds to that phase clock; the consumer declares its next event in clock edges.
- D6 phase macromodel; D7 edge-count lookahead.

## New open decisions
- Absolute floor for multirate classification.
- Register S4 with D5, or alone.
- May rail-borne motion of quiet nodes be ignored?

## Confirmed
- LTE-only acceptance is dead (3.98x, 48.6x error).
- The integrator-by-cost rule (trapezoid on the PLL).
- Decision 11: carry, with the leak.

## Refuted
- "The rail as its own block fixes it", outside the sub-tolerance regime.
- Round 3's audit as the form to build (22-45% of its evaluations are audit).
- "Unwarped envelope collapses" for a forced loop: it works at 6.4x the cost.
- D3 as a default; D4 linear followers.

## Still unknown
- A6 phase noise on a mixed-signal trajectory: not run.
- Wall time, production models, MNA rails, extracted grids, sub-factor rebuild cost.
- Where D6 breaks; a circuit-level PFD and divider.
