# 04 The transient and time

Integration, step control, events, skipping, and every way to make steps independent. Verdicts in depth: [04a steps and skipping](verdicts/04a-steps-and-skipping.md), [04b parallel in time](verdicts/04b-parallel-in-time.md). Runnable: [replay_first_order.py](examples/replay_first_order.py), [replay_lanes.zig](examples/replay_lanes.zig), [step_control_device_charges.py](examples/step_control_device_charges.py), [trbdf2_dense_event.py](examples/trbdf2_dense_event.py), [window_newton.py](examples/window_newton.py).

## The answer

1. Integrate by the **trapezoid on ngspice's step rules**, with the truncation bound on **each device's own charge** (<<dec-SC1>>). The core then takes ngspice's points and rejections on all 18 transients compared, and its iterations on 14 (the other four differ by 2 to 5).
2. **Evaluate only what moved**: replay a transistor's linear model until a terminal has moved more than `vntol` (<<r5t-R1>>), and never evaluate to accept a step (<<r5-accept>>).
3. Use **TR-BDF2** where a step costs more than its solves, today only for digital circuits (<<r2-B5>>). Locate events on the dense output; **never solve jointly for state and crossing time** (O-TI).
4. **Nothing taken makes steps independent.** One idea says it can be done exactly: Newton over a window of steps (<<r5w-W>>), on toys 4 to 14 times fewer dependent rounds. *Never tested on real circuits, study running.*
5. Several parallel-in-time discards were priced on a laptop GPU or on quiet circuits. Re-judged, four should be reopened: <<cA11-WR>>, <<r1-A14>>, <<cA08-ms>> (never tried), <<r5t-C3>> with a cheap coarse solver.

## What to do

**A step** ({dec:T3}, {dec:T12}, {dec:SC2}).

1. Predict by the line through the last two accepted points. Clip the step to the next breakpoint.
2. Newton to acceptance, two iterates at least; publish the point last linearised at. Its charges are already there.
3. Bound the next step: for each device charge at every node but the source, `h_max = sqrt(trtol x tol / (k x |third divided difference|))` at order 2, `tol = max(abstol + reltol max|i|, reltol max(|q|, chgtol)/h)`, `trtol` 7, `k` 1/12. Order 1 has no root and `k` 1/2. The smallest over devices counts.
4. Accept when `min(2h, bound) > 0.9 h`. After a breakpoint go to order 1 and a tenth of the step.
5. Divide BSIM4's charges by its multiplier before weighing them ({dec:SC2}).

**Replay** ({tl:2.1 R1}, {sm:2. Independent}). Per batch: `x_ref`, `f_ref`, `q_ref`, one flag an element, one array a quantity.

- Largest terminal move at most `vntol`, same sign of Vds, not limited: write `f_ref + g dx`, `q_ref + c dx`. Leave `g`, `c`.
- Otherwise append to a pending list, evaluate it in full vector groups, store the references.
- The decision is per element, so bytes do not depend on workers or width.
- Never keep a pre-summed matrix of the skipped devices ({dec:O-BA}, US 10,002,217).
- Admission: models that read no iteration index, time or random input, and declare their kinks.

**Integrator choice**: TR-BDF2 when (cost outside Newton a step) x (steps saved) exceeds (cost of an iteration) x (iterations added); measured break-even is 4 to 6 iterations' cost a step on analog decks ({c2:B5}). Not on oscillator-driven loops.

**Events** ({dec:T8}): interpolate, find the first root, evaluate once there, then cut the step or reject and clip it.

## Making steps independent

One Newton step of W time steps together is a block-bidiagonal system: W evaluations, assemblies and factors with no dependence, then one sweep of W solves.

| Method | What is independent | What stays sequential | What stops it | Status |
|---|---|---|---|---|
| Window of Newton, exact sweep <<r5w-W>> | evaluation and factor of W steps | one solve a step | guessing far steps and the grid; limiting; commits | study running |
| Pipelining, two steps <<r5t-R4>> | the next step's first iterate | the rest | hand-off across caches, 0.67x | discarded |
| ParaDiag <<r1-A8>> | all steps of a window | passes | averaged Jacobian: 319+ passes when a device switches | re-judge for near-linear blocks |
| Parareal <<r5t-C3>> | fine windows | a coarse run | coarse run costs 1/3 to 1/2 of the fine one | re-judge with a cheap coarse model |
| Waveform relaxation <<cA11-WR>> | blocks over a window | sweeps | two-way conducting cuts | re-judge on MOS gates |
| Wave order in time <<r5w-order>> | paths and depths | one or two passes | pass gates, SRAM columns | never tested |
| Multiple shooting <<cA08-ms>> | segments of a period | outer Newton | a denser outer system | never tested |
| One solve a step <<r1-A14>> | nothing, but the chain halves | one or two solves a step | error 2.2x on logic, never at matched accuracy | re-judge |
| Multirate <<r3-S1>> | slow blocks walk their own steps | the fast block | a shared resistive rail; sampling | hook |

**The window's toy numbers** (smooth model, fixed steps, no limiting; `/home/claude/work/r5/window/window.log`, `stress.log`):

| Toy | W = 4 | 8 | 16 | 32 |
|---|---|---|---|---|
| Chain of 50, 1 ps: fewer rounds; evaluations | 3.9x; 1.01 | 7.0x; 1.13 | 12.3x; 1.28 | 19.9x; 1.56 |
| Ring of 11, 0.5 ps | 4.0x; 1.00 | 7.8x; 1.01 | 14.5x; 1.08 | 23.5x; 1.29 |
| 20 busy paths, 1 ps | 3.6x; 1.10 | 6.3x; 1.26 | 10.8x; 1.44 | 14.2x; 2.15 |
| 8 latches, 0.5 ps | 4.0x; 1.00 | 7.5x; 1.06 | 13.4x; 1.17 | 22.2x; 1.38 |
| Chain, 8 ps | 3.4x; 1.17 | 3.9x; 1.91 | 3.9x; 3.50 | 3.7x; 5.83 |

The last row is the warning: real grids take the largest step that accuracy allows. Kill line: at least 1.5x over plan items 1A to 1C at 16 cores on two busy cases. An estimate of where it pays is in [01](01-cost-model.md#the-sequential-floor).

## What we measured

| What | Number | Basis | Source |
|---|---|---|---|
| Replay, evaluations left: chains 100; 1k; 10k | 29%; 3.1%; 0.46% | prototype, two engines | {tl:2.1 R1} |
| Replay on logic; SRAM; rings | 50%; 53%; 32% | ngspice hooks | {tl:2.1 R1} |
| Worst waveform change at 1e-6 V; at 1e-4 V | 4.6e-13; 2.2e-8 V (chain) | two engines | {sm:2. Independent} |
| Same without the Vds rule | 5.2e-8 V at 1e-6 V | prototype | {sm:2. Independent} |
| Test and replay, a device | 8 to 11 ns; 18 at 10,000 | prototype | {sm:2. Independent} |
| Evaluation at acceptance | 28% of a transient's evaluations | core | {fid:1. The fidelity table} |
| Devices moving over 1 uV between points: chain; rings; logic; SRAM | 16; 35; 67; 72% | prototype | {sm:2. Independent} |
| Row-sum bound against ngspice's | wrong on 1,254 of 1,260 attempts | core, logged | {vs:8.} |
| `logic_1k` iterations, rejections, before; after | 1,297, 25; 1,185, 5 | core | {vs:8.} |
| Steps at the deck's largest step | 182 of 231 | ngspice | {tl:1. Candidates} |
| TR-BDF2: fewer steps; iterations | 1.53-1.91x; 1.01-1.36x more | core, toys | {dec:T11} |
| ngspice's own default error on busy cases | 10 to 67 mV | against a fine run | {vs:7.} |
| Multirate, ideal rail; shared resistive rail | 5.4-9.2x solves; 0.5-2.5x evaluations | toys | {a4:4. Over-reach}, {dy:2.5 The supply} |
| Relaxation: inductor cut; junction cut | 12; 60 sweeps to 1e-5 | toy | {A11:1. Waveform} |

## Closed, and why

- <<r5t-C1>> parallel step trials: 0 to 5 rejections a run to save.
- <<r3-wavepipe>> backward pipelining: buys larger steps the cap forbids.
- <<r5t-C4>>, <<r3-MGRIT>>: argued with parareal; no circuit result exists.
- <<r5t-C12>> ngspice's bypass: 1.6 to 3.3 mV of waveform change.
- <<r2-starter>>, <<r3-S1fix>>, <<r4-D4>>, <<r4-Y5>>: measured, on toys.
- <<r5t-R5>> partial refactor: competes with the lane factor.
- <<r5s-D7>> sub-stepping: rests on <<r1-A14>>'s unequal comparison.
- <<cA11-MOTIS>>: no error control.

## Open

- **<<cA11-latency>>**: at 10,000 devices the test of quiet devices is the cost, 60 ms against 3. Wake devices by node.
- **<<cA12-exp>>**, <<r1-A12>>: larger steps only where the step is not capped.
- <<r3-dedup>> on arrays; <<r2-B6>>, <<r3-X6>> on cards.
- How many busy steps are bound by error and how many by the cap: not counted. It decides what any higher-order method can win.
- **Contradiction, settled**: {evl:2. Candidates} closed bypass for the new kernel; {ck:7. Interactions} measured pending lists filling 78 to 90% of the lanes. The later one stands.
- **Contradiction, open**: the oracle. Brief 6.5 says ngspice's points are not one; the plan's kill lines use them. A one-solve method, a better predictor or a guessed grid cannot pass the second kind ({br:6. Open decisions}, {pl:Step 1}).

## Where it lives in the code

| Piece | Module | State |
|---|---|---|
| Loop, clocks, policy | `src/analysis/tran.zig`, `src/solver/integrate/` | built |
| Device-charge bound | `src/device/assembly/step_charges.zig` | built |
| Step machine, dense output, defect | `step_machine.zig`, `dense_output.zig`, `defect.zig` | built, admitted by a digital share |
| Events, state | `src/events/` | built |
| Replay | `src/solver/nonlinear/bypass.zig` holds the bit-equal form | PLAN 1C |
| No evaluation at acceptance, rotated planes | `assembly.acceptStep`, `past.zig` | PLAN step 2, planes landed |
| Windows, relaxation, multirate | none (`events/scope.zig` is a hook) | study, hooks |

## References

- Dong, PhD, Texas A&M (listed as 2009 and 2010): WavePipe, 2.26x on 4 threads (first half read, {li:1.4 Parallel in time}).
- Gander et al., ParaDiag, [arXiv 2005.09158](https://arxiv.org/abs/2005.09158) (abstract). Sarpe et al., [arXiv 2307.00802](https://arxiv.org/abs/2307.00802): parareal on a linear adjoint (read).
- Bank et al., IEEE TCAD 4(4), 1985: TR-BDF2. Lelarasmee et al. 1982: waveform relaxation (collection, not read).
- Verhoeven et al., compound-fast multirate (abstract). US 8,437,988 (active; never implement), US 10,002,217 (active; no summed matrix), US 9,002,692, US 10,380,290: {tl:2.3 R4}, {dec:O-TI}.
- To read for windows, named by the study and opened by no round: DEER, arXiv 2309.12252; arXiv 2407.19115, 2509.21716, 2603.16850.
