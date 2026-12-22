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
