# 04 The transient and time

Integration, step control, events, skipping, and every way to make steps independent. Verdicts in depth: [04a steps and skipping](verdicts/04a-steps-and-skipping.md), [04b parallel in time](verdicts/04b-parallel-in-time.md). Runnable: [replay_first_order.py](examples/replay_first_order.py), [replay_lanes.zig](examples/replay_lanes.zig), [step_control_device_charges.py](examples/step_control_device_charges.py), [trbdf2_dense_event.py](examples/trbdf2_dense_event.py), [window_newton.py](examples/window_newton.py).

## The answer

1. Integrate by the **trapezoid on ngspice's step rules**, with the truncation bound on **each device's own charge** ([dec-SC1](verdicts/04a-steps-and-skipping.md#dec-sc1-step-bound-on-each-devices-own-charge-taken)). The core then takes ngspice's points and rejections on all 18 transients compared, and its iterations on 14 (the other four differ by 2 to 5).
2. **Evaluate only what moved**: replay a transistor's linear model until a terminal has moved more than `vntol` ([r5t-R1](verdicts/04a-steps-and-skipping.md#r5t-r1-first-order-replay-taken)), and never evaluate to accept a step ([r5-accept](verdicts/04a-steps-and-skipping.md#r5-accept-no-evaluation-at-an-accepted-step-taken)). A row at ground needs no tolerance, and without one an amplifier evaluates once a step and not twice; not taken, for a wired chain of FinFETs then passes the share of the error it was given ([ground-row](verdicts/04a-steps-and-skipping.md#ground-row-a-transistors-row-at-ground-has-no-budget-in-replay-taken-for-bsim4-alone), 28 December 2026).
3. **No second integrator beside the trapezoid.** TR-BDF2 was the default beside digital blocks and is out: 1.58 times the iterations at equal error on 48 families of circuits ([r2-B5](verdicts/04a-steps-and-skipping.md#r2-b5-step-machine-tr-bdf2-chosen-by-cost-discarded)). Locate events on the dense output; **never solve jointly for state and crossing time** (O-TI).
4. **On a card, iterate a window of steps together; on processors it no longer pays** (29 December 2026, 16 threads of a quiet machine: 1.33 to 1.53 times the loop at its best at 100 transistors, 0.52 to 0.86 at 1,000, for 1.7 to 4.8 times its work since replay). What follows is the state before replay. **To make a run of steps faster, iterate a window of them together** ([r5w-W](verdicts/04b-parallel-in-time.md#r5w-w-newton-over-a-window-of-time-steps-taken-building-with-ce-publish)). At W = 8 on real BSIM4: 5.2 to 6.9 times fewer sequential rounds. On 16 real threads, W = 16, stand-in arithmetic: 1.45 to 3.75 times the loop of plan items 1A to 1C. *Passed its kill line; being built since 2026-12-22 by the owner's decision; no time from the core yet.*
5. **To be clearly more accurate than ngspice at about its cost**, use a third-order Rosenbrock method in place of Newton and the trapezoid ([c-ros3p](verdicts/04a-steps-and-skipping.md#c-ros3p-one-factor-three-solves-and-two-evaluations-a-step-taken-a-processors-accuracy-choice-not-the-default)): 3 to 16 times less worst error on fourteen circuits. For that error the trapezoid costs 1.2 to 3.5 times as much on thirteen of them (priced). A processor's choice, not the default: on `logic_10k` it costs twice ngspice's grid, a card gains nothing, and it does not fit into a window.
6. **Where the answer is periodic, solve for all steps of the period at once** ([cA08-ms](verdicts/04b-parallel-in-time.md#ca08-ms-multiple-shooting-taken)): 1.9, 2.5 and 37 times fewer rounds in a row than shooting, the warm-up counted. Still to re-judge: [r5t-C3](verdicts/04b-parallel-in-time.md#r5t-c3-parareal-open-re-judge) with a cheap coarse solver.
7. **Where a circuit repeats, fold it before the run** ([rep-fold](verdicts/04a-steps-and-skipping.md#rep-fold-a-circuit-folded-by-its-symmetry-taken)): nodes that the wiring makes equal at all times become one, elements get their class's size as multiplier. Exact; 8 to 53 times fewer instructions of the whole command on arrays and trees of equal cells, 2 to 2.8 on two chips from outside, nothing on logic, layouts and unlike transistors. *Built, 28 December 2026 (FO1).* What stays equal only within a microvolt, a memory with random data, is [r3-dedup](verdicts/04a-steps-and-skipping.md#r3-dedup-unique-state-evaluation-p2-discarded-ruled-out-by-the-owner-a-patent-lies-near)'s: at most 1.85 times.
8. **No step rule makes one run of logic faster at the same error** ([fs-control](verdicts/04a-steps-and-skipping.md#fs-control-better-estimators-and-controllers-of-the-step-open-not-for-logic)): where edges are many corners hold 70 to 97% of its steps, on chains and trees the longest step 75 to 87%, and with the answer known beforehand the trapezoid still needs 0.90 of the work. Nor can one run be told an error: at one setting errors spread over two orders of magnitude. Many runs of one circuit can, by the first of them: 0.73 of the work at 0.5% rms, a bound ([fs-ask](verdicts/04a-steps-and-skipping.md#fs-ask-an-error-asked-for-found-on-the-first-of-many-runs-open)).

## What to do

**A step** ([DECISIONS T3](../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2), [DECISIONS T12](../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2), [DECISIONS SC2](../DECISIONS.md#step-control-on-the-devices-charges-plan-step-0)).

1. Predict by the line through the last two accepted points. Clip the step to the next breakpoint.
2. Newton to acceptance, two iterates at least; publish the point last linearised at. Its charges are already there.
3. (ngspice's steps; a deck's are held tighter, [sh-own](verdicts/04a-steps-and-skipping.md#sh-own-steps-of-our-own-for-a-deck-that-names-no-trtol-taken).) Bound the next step: for each device charge at every node but the source, `h_max = sqrt(trtol x tol / (k x |third divided difference|))` at order 2, `tol = max(abstol + reltol max|i|, reltol max(|q|, chgtol)/h)`, `trtol` 7, `k` 1/12. Order 1 has no root and `k` 1/2. The smallest over devices counts.
4. Accept when `min(2h, bound) > 0.9 h`. After a breakpoint go to order 1 and a tenth of the step.
5. Divide BSIM4's charges by its multiplier before weighing them ([DECISIONS SC2](../DECISIONS.md#step-control-on-the-devices-charges-plan-step-0)).

**Replay** ([r5 timeloop 2.1 R1](sources/r5/timeloop/REPORT.md#21-r1-first-order-replay), [r5 small 2. Independent](sources/r5/small/REPORT.md#2-independent-check-of-timeloops-r1)). Per batch: `x_ref`, `f_ref`, `q_ref`, one flag an element, one array a quantity.

- Largest terminal move at most `vntol`, same sign of Vds, not limited: write `f_ref + g dx`, `q_ref + c dx`. Leave `g`, `c`.
- Otherwise append to a pending list, evaluate it in full vector groups, store the references.
- The decision is per element, so bytes do not depend on workers or width.
- Never keep a pre-summed matrix of the skipped devices ([DECISIONS O-BA](../DECISIONS.md#the-linear-solver-plan-step-4), US 10,002,217).
- Admission: models that read no iteration index, time or random input, and declare their kinks.

**Integrator choice**: TR-BDF2 when (cost outside Newton a step) x (steps saved) exceeds (cost of an iteration) x (iterations added); measured break-even is 4 to 6 iterations' cost a step on analog decks ([round 2 B5](sources/lead/RESEARCH-challengers-v2.md#b5-one-step-machine-with-dense-output-a-cost-rule-for-the-integrator-events-located-on-the-interpolant-a-defect-audit-fuses-a9-a10-event-prediction)). Not on oscillator-driven loops.

**Events** ([DECISIONS T8](../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2)): interpolate, find the first root, evaluate once there, then cut the step or reject and clip it.

## Making steps independent

One Newton step of W time steps together is a block-bidiagonal system: W evaluations, assemblies and factors with no dependence, then one sweep of W solves.

| Method | What is independent | What stays sequential | What stops it | Status |
|---|---|---|---|---|
| Window of Newton, exact sweep [r5w-W](verdicts/04b-parallel-in-time.md#r5w-w-newton-over-a-window-of-time-steps-taken-building-with-ce-publish) | evaluation and factor of W steps | one solve a step | the sweep is a floor that cannot be cut; needs hand-off from core to core | building |
| Pipelining, two steps [r5t-R4](verdicts/04b-parallel-in-time.md#r5t-r4-forward-pipelining-bitwise-or-discard-discarded) | the next step's first iterate | the rest | hand-off across caches, 0.67x | discarded |
| ParaDiag [r1-A8](verdicts/04b-parallel-in-time.md#r1-a8-paradiag-a-window-as-shifted-complex-solves-open-re-judge) | all steps of a window | passes | averaged Jacobian: 319+ passes when a device switches | re-judge for near-linear blocks |
| Parareal [r5t-C3](verdicts/04b-parallel-in-time.md#r5t-c3-parareal-open-re-judge) | fine windows | a coarse run | coarse run costs 1/3 to 1/2 of the fine one | re-judge with a cheap coarse model |
| Waveform relaxation [cA11-WR](verdicts/04b-parallel-in-time.md#ca11-wr-waveform-relaxation-taken) | blocks over a window | sweeps | two-way conducting cuts | re-judge on MOS gates |
| Wave order in time [r5w-order](verdicts/04b-parallel-in-time.md#r5w-order-wave-order-in-time-taken) | paths and depths | one or two passes | pass gates, SRAM columns | never tested |
| Multiple shooting [cA08-ms](verdicts/04b-parallel-in-time.md#ca08-ms-multiple-shooting-taken) | segments of a period | outer Newton | a denser outer system | never tested |
| One solve a step [r1-A14](verdicts/04a-steps-and-skipping.md#r1-a14-one-solve-a-step-linearly-implicit-methods-taken-as-c-ros3p) | nothing, but the chain halves | one or two solves a step | error 2.2x on logic, never at matched accuracy | re-judge |
| Multirate [r3-S1](verdicts/04b-parallel-in-time.md#r3-s1-multirate-with-a-charge-ledger-open) | slow blocks walk their own steps | the fast block | a shared resistive rail; sampling | hook |

**The window on real circuits** ([window 2](sources/r5/window/REPORT.md#2-counts-on-real-circuits-question-1), counted; [real cores](../../research/window/logs/real-cores-2026-12-22.md), 16 threads, best W, stand-in arithmetic, against plan items 1A to 1C):

| Case | W = 8: fewer rounds; evaluations | Intel; EPYC, sweep walking | EPYC, with barriers |
|---|---|---|---|
| `ring_100` | 6.9x; 1.28 | 3.72; 3.75x | 2.03x |
| `logic_100` | 6.0x; 1.33 | 2.59; 2.70x | 1.49x |
| `sram_100` | 5.4x; 1.58 | 2.25; 2.28x | 1.20x |
| `logic_1k` | 5.2x; 1.61 | 2.14; 2.16x | 1.07x |
| `sram_1k` | 5.7x; 1.48 | cut off by the time limit; 1.45x | 0.84x |
| `logic_1k`, steps set by truncation | 4.0x; 2.18 | not run | |

**The window's toy numbers**, kept for what they hid (smooth model, fixed steps, no limiting; `/home/claude/work/r5/window/window.log`, `stress.log`):

| Toy | W = 4 | 8 | 16 | 32 |
|---|---|---|---|---|
| Chain of 50, 1 ps: fewer rounds; evaluations | 3.9x; 1.01 | 7.0x; 1.13 | 12.3x; 1.28 | 19.9x; 1.56 |
| Ring of 11, 0.5 ps | 4.0x; 1.00 | 7.8x; 1.01 | 14.5x; 1.08 | 23.5x; 1.29 |
| 20 busy paths, 1 ps | 3.6x; 1.10 | 6.3x; 1.26 | 10.8x; 1.44 | 14.2x; 2.15 |
| 8 latches, 0.5 ps | 4.0x; 1.00 | 7.5x; 1.06 | 13.4x; 1.17 | 22.2x; 1.38 |
| Chain, 8 ps | 3.4x; 1.17 | 3.9x; 1.91 | 3.9x; 3.50 | 3.7x; 5.83 |

The last row is the warning: real grids take the largest step that accuracy allows. Kill line: at least 1.5x over plan items 1A to 1C at 16 cores on two busy cases. The study above answered it.

## What we measured

| What | Number | Basis | Source |
|---|---|---|---|
| Replay, evaluations left: chains 100; 1k; 10k | 29%; 3.1%; 0.46% | prototype, two engines | [r5 timeloop 2.1 R1](sources/r5/timeloop/REPORT.md#21-r1-first-order-replay) |
| Replay on logic; SRAM; rings | 50%; 53%; 32% | ngspice hooks | [r5 timeloop 2.1 R1](sources/r5/timeloop/REPORT.md#21-r1-first-order-replay) |
| Worst waveform change at 1e-6 V; at 1e-4 V | 4.6e-13; 2.2e-8 V (chain) | two engines | [r5 small 2. Independent](sources/r5/small/REPORT.md#2-independent-check-of-timeloops-r1) |
| Same without the Vds rule | 5.2e-8 V at 1e-6 V | prototype | [r5 small 2. Independent](sources/r5/small/REPORT.md#2-independent-check-of-timeloops-r1) |
| Test and replay, a device | 8 to 11 ns; 18 at 10,000 | prototype | [r5 small 2. Independent](sources/r5/small/REPORT.md#2-independent-check-of-timeloops-r1) |
| Evaluation at acceptance | 28% of a transient's evaluations | core | [FIDELITY 1. The fidelity table](sources/lead/FIDELITY.md#1-the-fidelity-table) |
| Devices moving over 1 uV between points: chain; rings; logic; SRAM | 16; 35; 67; 72% | prototype | [r5 small 2. Independent](sources/r5/small/REPORT.md#2-independent-check-of-timeloops-r1) |
| Row-sum bound against ngspice's | wrong on 1,254 of 1,260 attempts | core, logged | [vs-ngspice 8.](../../research/vs-ngspice/REPORT.md#8-the-step-bounded-on-the-devices-own-charges-docsdecisionsmd-sc1-to-sc3) |
| `logic_1k` iterations, rejections, before; after | 1,297, 25; 1,185, 5 | core | [vs-ngspice 8.](../../research/vs-ngspice/REPORT.md#8-the-step-bounded-on-the-devices-own-charges-docsdecisionsmd-sc1-to-sc3) |
| Steps at the deck's largest step | 182 of 231 | ngspice | [r5 timeloop 1. Candidates](sources/r5/timeloop/REPORT.md#1-candidates) |
| TR-BDF2: fewer steps; iterations | 1.53-1.91x; 1.01-1.36x more | core, toys | [DECISIONS T11](../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2) |
| ngspice's own default error on busy cases | 10 to 67 mV | against a fine run | [vs-ngspice 7.](../../research/vs-ngspice/REPORT.md#7-the-busy-set-before-the-round-5-work-logsstep0) |
| Multirate, ideal rail; shared resistive rail | 5.4-9.2x solves; 0.5-2.5x evaluations | toys | [round-4 audit 4. Over-reach](sources/lead/round4-AUDIT.md#4-over-reach), [r4 dynamics 2.5 The supply](sources/r4/dynamics/REPORT.md#25-the-supply-rail) |
| Relaxation: inductor cut; junction cut | 12; 60 sweeps to 1e-5 | toy | [A11 1. Waveform](sources/collection/analyses/11-relaxation-and-event-driven.md#1-waveform-relaxation-wr) |

## Closed, and why

- [stage-par](verdicts/04b-parallel-in-time.md#stage-par-the-stages-of-a-step-in-parallel-discarded) Radau, peer methods and their like: two rounds a step and no step over the deck's longest, 400 rounds where the window has 124.
- [r5t-C1](verdicts/04b-parallel-in-time.md#r5t-c1-trying-several-step-sizes-at-once-discarded) parallel step trials: 0 to 5 rejections a run to save.
- [r3-wavepipe](verdicts/04b-parallel-in-time.md#r3-wavepipe-wavepipe-time-pipelining-discarded) backward pipelining: buys larger steps the cap forbids.
- [r5t-C4](verdicts/04b-parallel-in-time.md#r5t-c4-pfasst-and-paraexp-taken-paraexp-for-circuits-without-a-transistor), [r3-MGRIT](verdicts/04b-parallel-in-time.md#r3-mgrit-multigrid-in-time-discarded): argued with parareal; no circuit result exists.
- [r5t-C12](verdicts/04a-steps-and-skipping.md#r5t-c12-ngspices-own-bypass-option-discarded) ngspice's bypass: 1.6 to 3.3 mV of waveform change.
- [r2-starter](verdicts/04a-steps-and-skipping.md#r2-starter-tr-bdf2-only-as-a-starter-after-a-breakpoint-discarded), [r3-S1fix](verdicts/04b-parallel-in-time.md#r3-s1fix-two-fixes-that-failed-an-l-stable-macro-step-and-correction-without-promotion-discarded), [r4-D4](verdicts/04b-parallel-in-time.md#r4-d4-linear-followers-discarded), [r4-Y5](verdicts/04a-steps-and-skipping.md#r4-y5-implicit-explicit-splitting-discarded): measured, on toys.
- [r5t-R5](verdicts/04a-steps-and-skipping.md#r5t-r5-partial-refactor-discarded) partial refactor: competes with the lane factor.
- [r5s-D7](verdicts/04a-steps-and-skipping.md#r5s-d7-many-small-steps-of-one-iteration-each-discarded) sub-stepping: rests on [r1-A14](verdicts/04a-steps-and-skipping.md#r1-a14-one-solve-a-step-linearly-implicit-methods-taken-as-c-ros3p)'s unequal comparison.
- [cA11-MOTIS](verdicts/04b-parallel-in-time.md#ca11-motis-timing-simulation-with-one-sweep-a-step-discarded): no error control.

## Open

- **[cA11-latency](verdicts/04a-steps-and-skipping.md#ca11-latency-latency-idle-regions-cost-nothing-discarded-on-busy-circuits-an-option-where-nearly-all-sleep)**: at 10,000 devices the test of quiet devices is the cost, 60 ms against 3. Wake devices by node.
- **[cA12-exp](verdicts/04a-steps-and-skipping.md#ca12-exp-exponential-integrators-discarded-its-gain-is-the-orders-c-ros3p)**, [r1-A12](verdicts/04a-steps-and-skipping.md#r1-a12-piecewise-linear-engine-with-cached-modes-discarded-no-ringing-converter-among-the-targets): larger steps only where the step is not capped.
- [r3-dedup](verdicts/04a-steps-and-skipping.md#r3-dedup-unique-state-evaluation-p2-discarded-ruled-out-by-the-owner-a-patent-lies-near) on memories with random data, after rep-fold; [r2-B6](verdicts/04b-parallel-in-time.md#r2-b6-time-lanes-on-a-chain-bound-factor-discarded), [r3-X6](verdicts/04b-parallel-in-time.md#r3-x6-rational-one-shot-window-taken-circuits-without-a-transistor) on cards.
- Settled for transistor circuits, and not for what people type, where the same test left a fifth over 1% of a swing ([sh-own](verdicts/04a-steps-and-skipping.md#sh-own-steps-of-our-own-for-a-deck-that-names-no-trtol-taken)): ngspice's truncation test sets 0 to 10% of the steps on 12 of 13 cases, because `chgtol` is ten times a gate's charge. The longest step and the restart behind corners hold the grid.
- **Contradiction, settled**: [r5 evaluation 2. Candidates](sources/r5/evaluation/REPORT.md#2-candidates) closed bypass for the new kernel; [r5 check 7. Interactions](sources/r5/check/REPORT.md#7-interactions) measured pending lists filling 78 to 90% of the lanes. The later one stands.
- **Contradiction, open**: the oracle. Brief 6.5 says ngspice's points are not one; the plan's kill lines use them. A one-solve method, a better predictor or a guessed grid cannot pass the second kind ([build brief 6. Open decisions](sources/lead/circuit-core-build-prompt.md#6-open-decisions-take-the-default-log-it), [PLAN Step 1](sources/lead/PLAN.md#step-1-the-three-that-move-everything)).

- [es-ltra](verdicts/04a-steps-and-skipping.md#es-ltra-vectorised-history-convolution-for-lossy-lines-taken-as-a-sum-of-exponentials) (added by the check, 2026-12-22): the history sum of a lossy line grows with the square of the steps; no model of ours has one yet.

## Where it lives in the code

| Piece | Module | State |
|---|---|---|
| Loop, clocks, policy | `src/analysis/tran.zig`, `src/solver/integrate/` | built |
| Device-charge bound | `src/device/assembly/step_charges.zig` | built |
| Step machine, dense output, defect | `step_machine.zig`, `dense_output.zig`, `defect.zig` | built, admitted by a digital share |
| Events, state | `src/base/events/` | built |
| Replay | `src/solver/nonlinear/bypass.zig` holds the bit-equal form | PLAN 1C |
| No evaluation at acceptance, rotated planes | `assembly.acceptStep`, `past.zig` | PLAN step 2, planes landed |
| Windows, relaxation, multirate | none | window building (branch `window`); others hooks |

## References

- Dong, PhD, Texas A&M (listed as 2009 and 2010): WavePipe, 2.26x on 4 threads (first half read, [r3 literature 1.4 Parallel in time](sources/r3/literature/REPORT.md#14-parallel-in-time)).
- Gander et al., ParaDiag, [arXiv 2005.09158](https://arxiv.org/abs/2005.09158) (abstract). Sarpe et al., [arXiv 2307.00802](https://arxiv.org/abs/2307.00802): parareal on a linear adjoint (read).
- Soderlind, Digital filters in adaptive time-stepping, ACM Transactions on Mathematical Software 29(1), 2003, 1 to 26, [doi 10.1145/641876.641877](https://doi.org/10.1145/641876.641877) (abstract): smoother step sequences, no claim of fewer steps seen.
- Luniya, Steer and Christoffersen, High Dynamic Range Transient Simulation of Microwave Circuits, IEEE 2004, 487 to 490 (read; the conference's name not verified): the error as the trapezoid less backward Euler, 29% fewer points on one RC with a sine, against a straight line as the estimate, which is not ngspice's.
- Guenther, Simulating digital circuits numerically: a charge-oriented ROW approach, Numerische Mathematik, 1998, and Rentrop et al. on CHORAL, 2003, [doi 10.1007/978-3-642-55753-8_35](https://doi.org/10.1007/978-3-642-55753-8_35) (abstracts): an embedded method of order (2)3 beside DASSL and RODAS; no figure against the trapezoid seen.
- Sickenberger, Weinmueller and Winkler, Local error estimates for moderately smooth problems I, BIT 47(2), 2007, 157 to 187 (abstract): defect correction for index 1.
- Bank et al., IEEE TCAD 4(4), 1985: TR-BDF2. Lelarasmee et al. 1982: waveform relaxation (collection, not read).
- Verhoeven et al., compound-fast multirate (abstract). US 8,437,988 (active; never implement), US 10,002,217 (active; no summed matrix), US 9,002,692, US 10,380,290: [r5 timeloop 2.3 R4](sources/r5/timeloop/REPORT.md#23-r4-forward-pipelining-bitwise-or-discard), [DECISIONS O-TI](../DECISIONS.md#the-registered-items-and-the-time-loop).
- Windows, opened by the study ([window 7](sources/r5/window/REPORT.md#7-prior-art-and-patents-question-6)): Saleh et al. 1988 (MIT memo 88-481), DEER arXiv 2309.12252, arXiv 2407.19115, 2508.16817, 2603.16850. Not opened: 2509.21716.
