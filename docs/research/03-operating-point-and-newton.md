# 03 The operating point and Newton's iteration

Starts, ladders, sweeps, acceptance, and every idea for fewer iterations. Verdicts in depth: [verdicts/03](verdicts/03-operating-point-and-newton.md). Runnable: [newton_limiting.py](examples/newton_limiting.py), [wave_order_start.py](examples/wave_order_start.py).

## The answer

1. **A better start beats a better solver.** Tear the supply nets at their nearest source ([r5t-R2](verdicts/03-operating-point-and-newton.md#r5t-r2-torn-rail-start-taken)), solve the stages in signal-flow order ([r3-P4](verdicts/03-operating-point-and-newton.md#r3-p4-wave-order-start-taken)) with a memo of solved ones ([r5s-S4](verdicts/03-operating-point-and-newton.md#r5s-s4-memo-of-solved-stages-taken)), then run ordinary Newton under the ordinary test. Chains to 10,000 transistors and a supply mesh take 2 iterations; ngspice takes 26 to 412.
2. Where the start is refused or does not settle in `itl4` (10) iterations, climb ngspice's ladder from zero ([dec-C1](verdicts/03-operating-point-and-newton.md#dec-c1-continuation-ladder-per-lane-taken)), each lane alone.
3. Newton itself stays SPICE's: junction and MOS limiting, prediction by a line, acceptance by a second iterate, and the point *last linearised at* published ([dec-pub](verdicts/03-operating-point-and-newton.md#dec-pub-publish-the-point-last-linearised-at-taken)).
4. **In a transient, no trick on Newton's rate is worth much**: 2.06 to 2.8 iterations a step against a floor of 2. What could pass the floor is skipping the confirming iterate where it is provably idle ([r5t-C7](verdicts/03-operating-point-and-newton.md#r5t-c7-skip-the-confirming-iterate-on-an-estimate-of-curvature-discarded)), or one-solve methods ([r1-A14](verdicts/04a-steps-and-skipping.md#r1-a14-one-solve-a-step-linearly-implicit-methods-taken-as-c-ros3p)).
5. Sweeps run warm, in segments started by the wave order ([dc-warm](verdicts/03-operating-point-and-newton.md#dc-warm-warm-sweeps-in-segments-taken)).
6. **An extracted layout with an undriven gate begins from itself without its wires** ([rep-start](verdicts/03-operating-point-and-newton.md#rep-start-an-operating-point-begun-from-the-circuit-without-its-wires-taken), built, C21): settling the whole of it in time was 85 and 68% of two transients.

## What to do

**The start** ([DECISIONS ST1](../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3), [DECISIONS RM5](../DECISIONS.md#the-remaining-items-plan-phase-7), [r3 prelayout P4. SCC](sources/r3/prelayout/REPORT.md#p4-scc-wave-initialiser), [r5 small S4: a memo](sources/r5/small/REPORT.md#s4-a-memo-of-solved-stages-in-p4)).

1. Evaluate all devices at two probe points. Keep the Jacobian entries that are nonzero at either: that is the DC graph.
2. For every net of resistors, give each node the voltage of its nearest source by resistance; ground is a source. Hold a node only while its conductance to neighbours held at the same source outweighs everything else on its row. Take held nodes out of the graph.
3. Match equations to unknowns, find strongly connected components, level them.
4. Refuse where one component past 64 unknowns holds over half the circuit.
5. Solve level by level, each component by its own Newton. Memo key: cards, wiring, boundary voltages. Within `vntol` of a solved one copy it; otherwise start from the nearest.
6. Run Newton on the whole circuit with a limit of `itl4`. On failure begin the ladder from zero.

**Admission**: devices that stage at least 64 outputs on average ([DECISIONS RM6](../DECISIONS.md#the-remaining-items-plan-phase-7)); on cheap models the pass costs more than it saves, up to 11 times.

**The ladder**: plain Newton (`itl1`), gmin stepping with an adaptive factor, source stepping; the last solve of every rung is the unmodified circuit. Nodesets are one diagonal entry each ([br-nodeset](verdicts/03-operating-point-and-newton.md#br-nodeset-nodesets-at-a-cost-of-onodesets-taken)).

**The iteration** ([A01 1. The algorithm](sources/collection/analyses/01-dc-operating-point.md#1-the-algorithm), [DECISIONS C6](../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1), [DECISIONS C7](../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1)).

- Evaluate at the limited voltage; refuse any iteration a limit moved.
- Accept when every unknown moved less than `reltol max(|new|, |old|) + vntol` (`abstol` for currents), sources' currents included, on the second iterate or later.
- One finiteness test on the gathered voltages: the new kernel turns a NaN gate into a finite current ([r5 check 1. Corrections](sources/r5/check/REPORT.md#1-corrections-by-what-they-cost-the-plan)).

**Sweeps** (branch `start`; since ST13 segments of 64 points where P4 does not start them, their first points walked to in order): at most 64 segments, of 8 points or more where the wave order starts them, of 64 or more otherwise; no slope between points; a failed warm point goes to the start after `itl4`.

## What we measured

| Case | ngspice | Core | Basis |
|---|---|---|---|
| Iterations, chains of 100; 1k; 10k | 30; 101; 412 | 2; 2; 2 | core [vs-ngspice 7.](../../research/vs-ngspice/REPORT.md#7-the-busy-set-before-the-round-5-work-logsstep0) |
| `op_chain_10k`, 1 worker | 3,002 ms | 261 | core, same |
| `op_mesh_1k`, iterations; time | 26; 176 ms | 2; 40 ms (before: 41; 540) | core [BENCH 24.](../BENCH.md#24-the-torn-start-on-supply-meshes-plan-step-3) |
| Mesh with 7 to 341 mV of drop | 26 to 1,495 | 2 to 4 | core, same |
| `op_chain_100`; `op_mesh_1k` with memo and static pattern | 2.15; 184 ms | 1.03; 21.7 | core, branch `start`, its BENCH section 25 |
| Pass evaluations, `op_chain_1k`; mesh | | 5,000 to 20; 5,760 to 40 | same |
| Busy starts, ladder against wave order: rings, logic, SRAM | | 8-42 against 2-9 iterations | same |
| The same, samplers | | 22 against 23: a loss | same |
| Loaded rail behind a follower | | 15 from zero, 25 with the start: a loss | branch `start`, its decision ST4 |
| `dc_sweep_1024`, evaluations a transistor a point | 2.1 | 9.1 cold lanes; 2-3 warm; 0.047 with replay | core; prototype [r5 small Sweeps](sources/r5/small/REPORT.md#sweeps) |

| Newton in a transient | Number | Basis |
|---|---|---|
| Iterations without; with linear; quadratic prediction, chain | 682; 589; 519-526 | [r5 timeloop 3. The deaths](sources/r5/timeloop/REPORT.md#3-the-deaths-worth-knowing), [r5 small 3. Candidates](sources/r5/small/REPORT.md#3-candidates) |
| Second update over tolerance, median: post-layout; chain | 0.018; 1.14 | [r5 timeloop 1. Candidates](sources/r5/timeloop/REPORT.md#1-candidates) |
| First iterate already within tolerance | 17 of 231 steps | same |
| Limits' own refusals | 3 of 355; 5 of 1,185 | core [vs-ngspice 8.](../../research/vs-ngspice/REPORT.md#8-the-step-bounded-on-the-devices-own-charges-docsdecisionsmd-sc1-to-sc3) |
| Rounding alone moves the mesh's count from a poor start | 41 to 53 for a 1e-12 change of resistors | [r5 check 3. Runtime](sources/r5/check/REPORT.md#3-runtime-r4-confirmed-and-the-rise-explained) |

| Hard starts on toys, evaluations an instance | 50 stages | 2,000 stages | 1,000 gates |
|---|---|---|---|
| Wave order | 4 | 4 | 8.8 |
| Clamp of 0.3 V a node | 10 | fails | 92 |
| gmin; source stepping | 113; 396 | fails; 432 | 176; 1,531 |
| Pseudo-transient; arc length | fails; 88 | fail | 379; 271 |

Source: [r3 prelayout 3. Hard operating points](sources/r3/prelayout/REPORT.md#3-hard-operating-points-measured-here); the limiting there was a simplified port, so its ladder columns are pessimistic ([round-3 audit 4. Overclaims](sources/lead/round3-AUDIT.md#4-overclaims)).

## Closed, and why

- [r3-C1b](verdicts/03-operating-point-and-newton.md#r3-c1b-accept-the-first-iterate-discarded) accept the first iterate: a step at its error bound has a predictor that misses by construction.
- [r5t-C8](verdicts/03-operating-point-and-newton.md#r5t-c8-chord-broyden-anderson-aspin-raspen-inexact-newton-discarded) chord, Broyden, Anderson, ASPIN, inexact: at most 1.2x to 1.4x left above the floor.
- [r3-A7MOS](verdicts/03-operating-point-and-newton.md#r3-a7mos-the-load-line-limiter-extended-to-mos-devices-discarded) load-line limiting of MOS: fails on 7 of 9.
- [cA01-ptran](verdicts/03-operating-point-and-newton.md#ca01-ptran-pseudo-transient-discarded), [r3-clamp](verdicts/03-operating-point-and-newton.md#r3-clamp-a-bare-clamp-on-node-updates-discarded): weaker starts.
- [r5t-R3](verdicts/03-operating-point-and-newton.md#r5t-r3-bit-exact-copy-of-solved-components-discarded) bit-exact copies: replaced by the looser memo.
- [r5t-R6](verdicts/03-operating-point-and-newton.md#r5t-r6-coarse-scout-sweep-discarded) scout sweep, [r5s-D12](verdicts/03-operating-point-and-newton.md#r5s-d12-linear-predictor-along-a-sweep-discarded) slope along a sweep: the wave-order start does it.
- [es-JFNK](verdicts/06c-linear-solver-reuse-solve-sweeps.md#es-jfnk-jacobian-free-newton-krylov-discarded), [es-retry](verdicts/03-operating-point-and-newton.md#es-retry-speculative-retry-lanes-discarded): closed in ESpice; both hold.

## Open

| Idea | State | Next |
|---|---|---|
| [r5t-C7](verdicts/03-operating-point-and-newton.md#r5t-c7-skip-the-confirming-iterate-on-an-estimate-of-curvature-discarded) skip an idle confirming iterate | closed because pipelining would cover it; pipelining was not built | read US 9,002,692; count skips on busy cases |
| [r5t-C5](verdicts/03-operating-point-and-newton.md#r5t-c5-quadratic-prediction-taken-in-the-loop-for-the-steps-of-our-own) quadratic prediction | beside ground-row 0.939 of the work where that alone has 0.969, error 0.999 of plain replay's (28 December 2026) | why two rings lose by it, up to 1.11 |
| [r3-P3](verdicts/03-operating-point-and-newton.md#r3-p3-residual-confirmed-step-open-passed-with-ce-publish-the-owner-decides), [r5-valuesonly](verdicts/04a-steps-and-skipping.md#r5-valuesonly-values-only-last-iteration-discarded-for-r3-p3) held-factor confirm | saves at most 11% of evaluations now | owner's decision |
| [r3-P5](verdicts/03-operating-point-and-newton.md#r3-p5-deflation-all-operating-points-open) all operating points | found 3 of 3 states on toys; nothing like it in ngspice | a bandgap's dead state |
| [cA11-MLN](verdicts/03-operating-point-and-newton.md#ca11-mln-multilevel-newton-taken) multilevel Newton | never mentioned by any round | the sampler circuits |
| [r3-causality](verdicts/02a-formulations.md#r3-causality-junctions-written-current-controlled-open-re-judge), [r1-A7](verdicts/03-operating-point-and-newton.md#r1-a7-load-line-junction-limiter-taken) junctions | two-junction toys | ten bipolar decks |
| [dec-C2](verdicts/03-operating-point-and-newton.md#dec-c2-ngspices-floor-of-100-iterations-a-rung-discarded), [dec-C3](verdicts/03-operating-point-and-newton.md#dec-c3-two-missing-rungs-device-gmin-and-an-operating-point-by-transient-taken), [fid-seed](verdicts/03-operating-point-and-newton.md#fid-seed-junction-start-taken) ladder parity | missing rungs and junction start | plan step 5; branch `vera` |
| [cA01-arc](verdicts/03-operating-point-and-newton.md#ca01-arc-arc-length-homotopy-discarded) folds | nothing built for bistable sweeps | on demand |

**Weak evidence.** Regulated supplies were tried on a 6 by 6 grid only. Why `ring_10k` takes one iteration more than ngspice is unknown ([vs-ngspice 8.](../../research/vs-ngspice/REPORT.md#8-the-step-bounded-on-the-devices-own-charges-docsdecisionsmd-sc1-to-sc3)).

**Contradiction settled.** Round 3 gave the start 4 to 9 evaluations an instance and "no gain on five of nine circuits"; the core measures 2 iterations on everything feed-forward and a loss on samplers. The core's figures stand.

Added by the check, 2026-12-22:

- [r5-run-R7](verdicts/03-operating-point-and-newton.md#r5-run-r7-chain-operating-points-in-segments-solved-for-both-input-rails-discarded): solve chain segments for both input rails at once and pick by the solved input. The only idea that breaks a serial chain by guessing a discrete value; modelled at 2.4 to 5.4x, never timed.
- [ES-DVscale](verdicts/03-operating-point-and-newton.md#es-dvscale-scale-the-whole-newton-update-to-a-bound-discarded): scale the whole Newton update instead of clamping each node. PSP103 has no limiter, and only the clamp was ever built.

## Where it lives in the code

| Piece | Module | State |
|---|---|---|
| Start, supplies | `src/analysis/operating_point/waves.zig`, `supplies.zig` | built |
| Memo, shared graph, static pattern | branch `start`, `wave_graph.zig` | building |
| Ladder, nodesets | `src/solver/nonlinear/continuation.zig`, `homotopy.zig` | built, two rungs missing |
| Newton, limits | `src/solver/nonlinear/newton.zig`, `src/device/kernel/limit.zig` | built |
| Sweeps | `src/analysis/dc.zig` | built; kill line not met yet |
| Tests | `tests/wave_order.zig`, `tests/continuation.zig` | built |

## References

- Wei, "Large-Scale Circuit Simulation", UIUC 1982: DC by subcircuit in signal order (read in part, [r3 prelayout Sources](sources/r3/prelayout/REPORT.md#sources)).
- Farrell, Birkisson, Funke, [arXiv 1410.5620](https://arxiv.org/abs/1410.5620): deflation (abstract read).
- ngspice 45.2 `niiter.c`, `cktop.c`, `devsup.c`, `dctrcurv.c`: the rules copied (read).
- Grasser, TU Wien thesis 1999, 6.2.4; US 7,302,375: junction limiting relatives (read, [r3 literature 2. Novelty](sources/r3/literature/REPORT.md#2-novelty-verdicts)).
- Melville et al. 1993, homotopy: from memory in the collection.
- US 9,002,692 (Synopsys): Newton only where a linearity value asks (page read, [r5 timeloop Files](sources/r5/timeloop/REPORT.md#files-exp)).
