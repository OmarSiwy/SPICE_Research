# DELTA, lane `oracle`

All "measured here": ngspice 45.2, KLU and Sparse 1.3, one thread, shared 2-core Xeon, wall-clock timers. 151 runs.

## Facts to add or correct

1. 2.0: a production model (BSIM4) now exists in an experiment with wall time: ESpice's eight generated decks, their pre-layout twins, 1k and 10k, two corpus analog decks.
2. 2.2 "pre-layout: evaluation dominates (inferred)": measured. BSIM4 is 85-88% of the transient at 1k, 78-81% at 10k (KLU); LU 2-6%.
3. 2.2 "LU at least 50-76%": thick decks only. KLU factor share 62% (sram 10k), 79% (logic 10k, first 60 ps), 41-48% at 1k. Thin decks (chain, ring): factor plus solve 20-23%, restamping extracted R and C 21-28%, LTE 9-13%.
4. 2.2 operating point: 30% (chain 10k; 193 iterations, gmin stepping), 13% (ring), about 30% (logic, extrapolated; 85% factor). ESpice: 30%, none, 23%.
5. 2.2 bypass: ngspice's tolerance-keyed BSIM4 bypass skips 15-32% of evaluations at 1k, buys 13-14% of pre-layout transient time, costs 0-15% more iterations.
6. 2.5 item 6: the first iterate is 37-50% of evaluations, not 33-43%.
7. 2.00-2.71 iterations per point and zero rejections on capped runs; cap lifted: 2.6-2.9, 0-3% rejected.
8. The bench decks are nearly idle: 88%, 47%, 48% of chain, ring, logic nodes move under 1 mV.
9. 2.5 item 7: real baseline 31, 82, 291-390, 454-552 evaluations per instance at 50, 200, 1,000, 10,000 stages; up to 2,463 with a mid-rail input; latches 5-11.
10. 2.2 TR-BDF2 row: ngspice trapezoid and gear both take 584 steps, 1,168 iterations; trapezoid error 1.94 mV.
11. 4.10: lifting the 2 ps cap moves ngspice's default waveform 105 mV; trapezoid to gear 1.2-2.6 mV; the 1e-6 set aborts on the post-layout sram.

## Win-table changes

- Pre-layout single, H0: premise high; cell stays medium.
- Cold operating point: stays low; the toy understated the incumbent on short chains.
- Post-layout single: split thick (LU-bound, high) from thin (not LU-bound, medium).
- B5: stays medium; restart policy, not the formula, sets the count.

## New or changed hooks

- O1: stamp linear elements once per step size (exact).
- O2: nodeset handling linear in nodesets; ngspice spends 65 of 67 s there on sram 10k.

## New open decisions

- Oracle policy: a tolerance per fixture, or analytic and converged references only.
- Replace the bench BSIM4 card before ranking bypass, latency or multirate candidates.

## Confirmed

ESpice reproduces ngspice's unknown counts, step counts and iterations per step.

## Refuted

"The LU dominates post-layout" as a general statement; plain Newton failing on 50 to 200-stage chains.

## Still unknown

Logic 10k's full window; any Sparse 1.3 transient at 10k post-layout; bypass timing post-layout; P4's own count with BSIM4.
