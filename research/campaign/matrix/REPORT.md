# Batch `matrix`: what a thick matrix costs, and what is left of it

(Running report; the first section is the first deliverable. The rest is filled as ideas settle.)

## 1. The denominator (one core, alone on the machine, `logs/baseline.jsonl`)

KLU as ngspice 45.2 calls it (AMD, one pivoted factor, scalar refactors) against the core's own ordering and tiles, and against dense fronts written for this batch (`../../testbed/engine/fronts.cpp`: METIS's order, fused products). Layouts: real sky130 wires, coupling and cells; ms a matrix.

| Layout | Unknowns | KLU: products; refactor; solve | Core's tiles, best order | Fronts f64 | Fronts f32, symmetric | One f32 sweep |
|---|---|---|---|---|---|---|
| `digital_pll` | 4,091 | 7.4e6; 5.3; 0.21 | 1.3 | 2.6 | 0.8 | 0.12 |
| `caravel_clocking` | 5,138 | 4.7e6; 3.8; 0.23 | 1.6 | 2.6 | 0.8 | 0.15 |
| `RAM128` | 152,974 | 1.79e9; 3,362; 47 | 290 | 184 | 62 | 12 |
| `mgmt_protect` | 73,201 | 7.43e9; 8,247; 48 | 937 | 657 | 171 | 9.8 |

**A whole transient with today's method** (a factor and a solve an iteration). The count is ngspice's rules on the real circuit with real BSIM4 (section 2): 489 iterations for 1 ns of `mgmt_protect`. ngspice: 489 x (8.25 + 0.05) = 4,060 s in KLU alone, which its threads do not touch. The core's tiles: 489 x 0.94 + 489 x 0.02 = 468 s, 8.7x. For 50x the matrix may cost 81 s, 166 ms an iteration: under a fifth of one exact factor. (`RAM128` with the same count, assumed: 1,667 s; 151 s, 11x; 33 s allowed.)

## Rule for the one stop (committed before the runs that decide it, 2026-12-22 12:30)

Candidates: Y5c with ce-publish, `share` 1e-2, 1e-3, 1e-4, each flat and `relative=1` (the share is of the update where that is larger than Newton's test). On the fast cases, gain and attack included, a candidate stands if on **every** case (a) its added error is at most half its limit, and (b) its iterations are within 1% of ce-publish's with exact solves on the same machine. Of those that stand, the one with the fewest sweeps over all fast cases is taken. It is then run on the full cases and on `digital_pll`, `caravel_clocking`, `mgmt_protect`; there it must keep the limit on every case and (b). If it fails there, the next tighter of the same kind is run and both are reported; the rule is not changed.

Added 12:50, before its first run, from the `card` batch: a stop at 1e-3 of the scaled residual's own start, no floor, at least one sweep (`inner=0 forcing=1e-3`), judged by the same rule. The same for es-stale.

**Result of the rule, 13:05: no candidate stands.** (a) cannot be met on `logic_100`, `logic_100_t50`, `logic_100_rc`: ce-publish with exact solves is itself over the limit there, whatever solves the systems. (b) fails for all six; nearest, `share=1e-4`, flat and relative, on `latch` alone (+1.4% iterations). The rule stands as failed. Beside it, committed before the next run: (a') as (a), but where ce-publish with exact solves is itself over its limit, the added error may exceed ce-publish's by at most a tenth of the limit; (b) as before. Next run: `share=1e-5 relative=1`.

**Result of the corrected line, 13:20: `share=1e-5 relative=1` with ce-publish is taken.** Iterations 16,525 against 16,525 with exact solves on the fast cases, 15,986 against 15,985 on the full ones, none off by 1%; added error under 0.01 of the limit wherever ce-publish itself is inside; 4.47 and 4.44 sweeps an iteration. The card batch's stop (1e-3 of the start, no floor) passes the class on the full cases too, for 3.33 sweeps, but with 5% more iterations over all and up to 22% (`chain_analog`): it does not meet (b).

**Line for the unseen circuits, committed 13:35 before any of them has been run by this batch.** The twelve decks of `../evaluations/own.py` (`UNSEEN`), once, with Y5c, ce-publish, `share=1e-5 relative=1`. The stop holds if on every deck the added error is inside its limit (as run.py on `main` judges it now) and the iterations are within 1% of ce-publish's with exact solves on the same machine. If it fails on any, it is reported as failed on unseen circuits and no further stop is chosen on them.

**Line for the thinned L on the twelve unseen circuits, committed before it has been run on any of them (13:35).** `mx-incomplete`, ce-publish, `incomplete=1e-3`, `share=1e-5 relative=1`, once. It holds if on every deck the added error is inside its limit and the iterations are within 1% of ce-publish's with exact solves (run `mx-unseen-base`).
