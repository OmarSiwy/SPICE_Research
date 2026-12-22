# Verdicts: integration, step control, and not evaluating what did not move

Topic file: [04-transient-and-time.md](../04-transient-and-time.md). Parallel-in-time, windows, multirate and relaxation are in [04b](04b-parallel-in-time.md).

### dec-T3 Trapezoid and Gear-2 on ngspice's step rules: TAKEN

- **What it is.** Second-order formulas with ngspice's truncation bound, order drop after a breakpoint, and its cuts and promotions, copied number for number.
- **Reasoning.** Matching ngspice's accepted points gives an oracle no tolerance can give: equal points, rejections and iterations. The core takes the same points and rejections on all quiet cases and, since the bound was put on device charges, on all 12 busy transients; iterations differ by 2 to 5 on four of those.
- **Assumed; does it still hold?** Holds. The quiet decks are capped by the largest allowed step on 182 of 231 steps, so no error control can save steps there. The policy is one object apart from the integrator, so another grid can be tried.
- **Improve or reopen.** Count on the busy set how many steps sit at the cap and how many at the bound. Only the second kind can be saved by a better method.
- **Evidence.** measured in core. [DECISIONS T3](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2); [vs-ngspice 8.](../../../research/vs-ngspice/REPORT.md#8-the-step-bounded-on-the-devices-own-charges-docsdecisionsmd-sc1-to-sc3); [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates); [A03 4. Step-size](../sources/collection/analyses/03-transient.md#4-step-size-control-by-local-truncation-error-lte). Code: `src/solver/integrate/policy.zig`, `coefficients.zig`.

### dec-SC1 Step bound on each device's own charge: TAKEN

- **What it is.** Estimate the truncation error on every device's charge at every node but the source, not on the charge summed over a node.
- **Reasoning.** The sum is wrong both ways: errors of all the devices on a node add up and reject steps ngspice takes, or cancel and accept steps it rejects. The bound from sums was off on 1,254 of 1,260 logged attempts; from device charges it equals ngspice's within 0.1% on all that bind. Before: up to 25 rejections against 5 and 24% more iterations.
- **Assumed; does it still hold?** Holds. A small residue is not step control: the limiter's rule, and the last digits of the operating point.
- **Lesson.** The 13 quiet cases could not see the error; on a chain both bounds pick the same steps. Twelve busy cases found it in a day.
- **Improve or reopen.** One iteration in 273 on `ring_10k` is unexplained.
- **Evidence.** measured in core, cause proven. [DECISIONS SC1](../../DECISIONS.md#step-control-on-the-devices-charges-plan-step-0); [DECISIONS SC2](../../DECISIONS.md#step-control-on-the-devices-charges-plan-step-0); [vs-ngspice 8.](../../../research/vs-ngspice/REPORT.md#8-the-step-bounded-on-the-devices-own-charges-docsdecisionsmd-sc1-to-sc3). Code: `src/device/assembly/step_charges.zig`; example `step_control_device_charges.py`.

### r5-accept No evaluation at an accepted step: TAKEN

**Settled 2026-12-22 (check): `planned`.** Lanes disagreed (gpu: building). PLAN step 2; `acceptStep` still evaluates on `main` and on every builder's branch.

- **What it is.** The accepted point is the last one linearised at, so its charges and currents are already there; do not evaluate the models again to accept.
- **Reasoning.** The core evaluates once more a step: 28% of a transient's evaluations. The reason was committed device state, BSIM4's path latches. They enter as `pq + c (A(x) - pb)` with `c` a constant of the card, so a commit cancels: 200 random commits against none gave identical currents and conductances and charges within 4e-31 C.
- **Assumed; does it still hold?** Holds for BSIM4. A model whose latch coefficient depends on bias still needs the commit, so the compiler must say which kind a latch is.
- **Improve or reopen.** Kill line: grid or iterations change. Until it lands, 28% is the cheapest gain on the list.
- **Evidence.** measured, prototype. [FIDELITY 1. The fidelity table](../sources/lead/FIDELITY.md#1-the-fidelity-table); [r5 small 2. Independent](../sources/r5/small/REPORT.md#2-independent-check-of-timeloops-r1); [r5 timeloop 2.1 R1](../sources/r5/timeloop/REPORT.md#21-r1-first-order-replay). Code: PLAN step 2; `assembly.acceptStep`.

**2026-12-22, campaign.** Its kill line (grid or iterations change) was run: the testbed takes charges and currents of an accepted point from its last iterate and evaluates nothing there, and gives ngspice's steps, rejections and iterations on all 13 fast transients and at 10,000 transistors. An evaluation there would add steps / iterations: 39% on `tran_chain_100`, 38% on `logic_100`, 35% on `logic_10k`. With a replay it would cost a test. [report](../../../research/campaign/evaluations/REPORT.md).

### r5-passes Step passes as few vector sweeps: TAKEN

- **What it is.** Keep the charge history as a ring of planes so an accept copies nothing, and run the predictor, the truncation test and the archive over whole vectors.
- **Reasoning.** The prototype takes 0.6 to 1.4 us a step on the chain and 3.5 to 6.5 post-layout; the core took about 10 and 53. After replay and the kernel this is what the transients' low estimates are made of.
- **Assumed; does it still hold?** Stronger with every other gain. It is per step, not per iteration, so a window does not remove it, but it can run it for many steps at once.
- **Improve or reopen.** Plan step 2: bitwise. One lane's passes in vectors and rotated planes landed with the step-control work.
- **Evidence.** prototype; partly in core. [r5 small 1. Where](../sources/r5/small/REPORT.md#1-where-the-time-goes-today-and-the-floor); [r5 check 8. Combined](../sources/r5/check/REPORT.md#8-combined-estimate-16-cores-against-stock-ngspice-at-16-threads); [PLAN Step 2](../sources/lead/PLAN.md#step-2-what-is-left-around-the-model); [DECISIONS SC3](../../DECISIONS.md#step-control-on-the-devices-charges-plan-step-0). Code: `src/solver/integrate/elements.zig`, `past.zig`.

### r5t-R1 First-order replay: TAKEN

- **What it is.** A transistor whose terminals moved at most vntol since it was last evaluated keeps its linear model: current and charge are `ref + slope x move`, and its conductances stay as they are. One reference point, current and charge an element, and a flag. After the gather compute the largest move over the unknowns it reads. Quiet: write the replayed current and charge. Otherwise append it to a pending list, evaluate the list in full vector groups and store the references. Always evaluate when it was limited or when the sign of Vds changed, since charges kink there. The reference is the last **evaluated** point, so errors do not accumulate.
- **Reasoning.** ngspice's exact-key bypass skipped only 0.06 to 4.7% on BSIM4 because each solve returns a few units of rounding noise. At vntol, 3.5 to 218 times fewer evaluations on the quiet cases, the same grid and iterations in every case, and no waveform moved by more than 5e-13 V. The remainder grows as the square of the threshold: 1.1 of tolerance at 1e-4 V, so vntol is the safe default and no new accuracy number.
- **Assumed; does it still hold?** Confirmed by three agents on two models and two engines. Its worth changed with the kernel: from 29 ms to 3.9 ms on `tran_chain_100`. The evaluation lane closed bypass for kernel devices ("a hit saves under 80 ns, and one live lane keeps its vector"); the later check measured pending lists filling 78 to 90% of the lanes and overturned that. Busy circuits gain 1.4x to 3x, not 100x. **At 10,000 devices the test itself becomes the cost**: 10 ns a device, 60 ms a run, against 4 us an iteration for the 46 that are awake; see [cA11-latency](04a-steps-and-skipping.md#ca11-latency-latency-idle-regions-cost-nothing-open).
- **Lesson.** Two. Round 3's version compared bits and was retired by its own kill line; loosening the key to a tolerance the user already set made it the best lever for quiet circuits. And the written algorithm lacked the Vds rule its code had: an independent rebuild found an error of 5.2e-8 V without it.
- **Improve or reopen.** Kill line: under 1.3x fewer evaluations on random logic, or any change of step or iteration count. A latch at its trip point was not tested beyond the SRAM deck. PSP103's kinks are unknown.
- **2026-12-22, testbed.** `logic_1k` 1.86x fewer evaluations, `logic_100` **1.22x: under the 1.3x line on the small circuit**. The testbed's builder named `logic_1k` in the line only after seeing that; the original said "random logic" without a size. Read it as: passes at 1,000 transistors, fails at 100.
- **Evidence.** prototype, confirmed independently. [r5 timeloop 2.1 R1](../sources/r5/timeloop/REPORT.md#21-r1-first-order-replay); [r5 small 2. Independent](../sources/r5/small/REPORT.md#2-independent-check-of-timeloops-r1); [r5 check 7. Interactions](../sources/r5/check/REPORT.md#7-interactions); [PLAN Step 1](../sources/lead/PLAN.md#step-1-the-three-that-move-everything). Code: PLAN 1C; `src/solver/nonlinear/bypass.zig`; examples `replay_first_order.py`, `replay_lanes.zig`.

**Added 2026-12-22 (check), two facts from ESpice that no lane kept.**

- **ESpice closed the replay of charge as `q0 + C0 dx` as unsound** ([13, C4 first look](../sources/espice/13-implementation.md#wave-5-binary-c4-first-look)): the error is half the second derivative times `dx` squared, and the integrator multiplies it by `2/dt`, about 5e-10 A against an `abstol` of 1e-12. That is this method's own formula. It holds here only because the move allowed is `vntol` (1 uV) and not `reltol` times the voltage (1 mV): the square makes it about a million times smaller (argued; r5 measured a worst remainder of 4.6e-12 V equivalent). **So the threshold may never be loosened to `reltol`,** and a step near `delmin` deserves its own test, since the factor `2/dt` was only exercised at the cases' steps.
- **When it pays.** A hit pays when the hit rate passes `(mu - 1) / (mu - rho)`, `rho` the cost of a hit and `mu` of a miss in evaluations ([13, Wave 5](../sources/espice/13-implementation.md#wave-5)). With a test of 10 ns and an evaluation of 90 that is 11% of devices quiet; past L2, at 18 ns, 20% (arithmetic). ESpice adds a rule: such costs must be constants of the **model**, compiled in, never read from the machine file, or two machines publish different bits for one circuit.

### r3-P1 Bypass that admits the first iterate: DISCARDED (kept as a pin)

**Settled 2026-12-22 (check): `pinned only`.** One lane wrote `closed: measured`. Both are half of it: the code is there (`bypass=bit_equal`) and it measured 0.06 to 4.7% on BSIM4, far under its 30% line. It stays only as the threshold-zero oracle of replay (r5t-R1).

- **What it is.** Skip a device whose inputs are bit-equal to its last evaluation, on any iterate including a step's first.
- **Reasoning.** The first iterate is 33 to 43% of evaluations and SPICE never tests it. On a toy it cut evaluations a further 1.6 to 19 times. On BSIM4 bits almost never repeat: 0.06 to 4.7% skipped, so its kill line retired it.
- **Assumed; does it still hold?** Superseded by [r5t-R1](04a-steps-and-skipping.md#r5t-r1-first-order-replay-taken), which kept its half that worked (the first iterate) and changed the key.
- **Improve or reopen.** Remove it when replay lands, or keep it as the threshold-zero oracle.
- **Evidence.** measured in core. [r3 prelayout P1. Bypass](../sources/r3/prelayout/REPORT.md#p1-bypass-that-admits-the-first-iterate); [FIDELITY 1. The fidelity table](../sources/lead/FIDELITY.md#1-the-fidelity-table); [DECISIONS RM1](../../DECISIONS.md#the-remaining-items-plan-phase-7). Code: `src/solver/nonlinear/bypass.zig`.

**2026-12-22, campaign.** The testbed agrees: even at vntol, three orders looser than a bit, busy circuits keep 54 to 85% of their evaluations. [report](../../../research/campaign/evaluations/REPORT.md).

### r3-dedup Unique-state evaluation (P2): OPEN: re-judge

- **What it is.** Evaluate each distinct pair of instance class and terminal voltages once and let every other instance read the result.
- **Reasoning.** 13 times fewer evaluations on a toy SRAM and 2.1 on a chain (first reported as 6; the audit could not reproduce it), nothing on analog. In the core it takes 12% off a transient chain and adds 8 to 11% on sweeps. The evaluation lane then closed everything of its kind, since a hit saves under 80 ns.
- **Assumed; does it still hold?** That reason was overturned for replay because awake devices are packed into full vectors, and the same packing would serve representatives. What it still could win is arrays: 10,000 cells in a few distinct states. But replay already takes the quiet ones.
- **Improve or reopen.** On `sram_10k`, count distinct keys at vntol among the devices replay leaves awake. Dead under 2x.
- **Evidence.** measured, toy; measured in core on chains and sweeps. [r3 prelayout P2. Unique-state](../sources/r3/prelayout/REPORT.md#p2-unique-state-evaluation); [round-3 audit 1.2 Mismatches](../sources/lead/round3-AUDIT.md#12-mismatches-stated-value-against-observed-value); [FIDELITY 1. The fidelity table](../sources/lead/FIDELITY.md#1-the-fidelity-table); [r5 evaluation 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates). Code: `src/solver/nonlinear/bypass.zig`.

### r5t-C12 ngspice's own bypass option: DISCARDED

- **What it is.** SPICE's tolerance-keyed bypass with `bypass=1`.
- **Reasoning.** Skips 24 to 35% of evaluations, adds up to 8 iterations and moves waveforms 1.6 to 3.3 mV. It tests currents and voltages with looser rules and keeps the wrong reference.
- **Assumed; does it still hold?** Holds.
- **Improve or reopen.** None.
- **Evidence.** measured on ngspice. [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates); [build brief 2.2](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice).

### cA11-latency Latency: idle regions cost nothing: OPEN

- **What it is.** An event queue wakes devices only when a node they read has moved; a region at rest is neither tested, stamped nor refactored. Gnucap is built on this. On the shared circuit, once settled, 200 steps needed no evaluation at all. Work follows activity, not circuit size.
- **Reasoning.** No round weighed it: ESpice closed "exact latency for the charge and limit passes" alone, and round 5 said of this family "what stays is 3 ns a quiet device".
- **Assumed; does it still hold?** **That sentence is out of date.** With 76 ns evaluations and replay, the test of quiet devices costs 10 ns each at 10,000 devices, about 60 ms of a run whose awake evaluations cost under 3 ms. A test a node (5,000 comparisons) and a list of the devices each node wakes would cut it by tens.
- **Improve or reopen.** On `tran_chain_10k`: keep a reference voltage a node; when a node moves more than vntol from it, wake its devices and reset it. Count woken devices against replay's, and time the test. Two traps. Quiet devices' stamps must be read from their own cells, since a pre-summed matrix of them is ruled out (O-BA). And a row may be skipped only if nothing it reads moved, so rounding noise must not wake it. Kill line: under 3x less time in the test at 10,000 devices, or any changed iteration count.
- **Evidence.** measured, toy (evaluations only); the rest argued here. [A11 3. Event-driven](../sources/collection/analyses/11-relaxation-and-event-driven.md#3-event-driven-simulation-bypass-and-latency); [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates); [r5 check 7. Interactions](../sources/r5/check/REPORT.md#7-interactions); [build brief 2.2](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice); [PLAN Binding rules](../sources/lead/PLAN.md#binding-rules). Code: PLAN 1C is where it would go.

### r5t-R5 Partial refactor: DISCARDED

- **What it is.** Redo only the factor columns below a changed stamp.
- **Reasoning.** Under a shallow ordering a normal iterate redoes 1.4% of columns on `tran_post_200` and 0.2% on `tran_post_2k`. It competes with the lane factor, which packs rows from all over the circuit into one group, so one changed row redoes eight. The most it could save is 2.8 and 41 ms.
- **Assumed; does it still hold?** Those savings were priced on a whole factor of 6 us at 1,094 unknowns. Above 10,000 unknowns with few moving nodes it is a different case. ESpice closed it on dense fills, where the redo reaches 99% of the work.
- **Improve or reopen.** At 10,000 unknowns and more, with [cA11-latency](04a-steps-and-skipping.md#ca11-latency-latency-idle-regions-cost-nothing-open): both need the list of changed rows. Dead if the lane factor is under twice its cost.
- **Evidence.** measured counts; the competition argued. [r5 timeloop 2.4 R5 and R6](../sources/r5/timeloop/REPORT.md#24-r5-and-r6); [r5 check 7. Interactions](../sources/r5/check/REPORT.md#7-interactions); [build brief 2.2](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice).

### r5-valuesonly Values-only last iteration: OPEN

- **What it is.** Keep the factor for the confirming iterate and evaluate currents and charges without derivatives.
- **Reasoning.** It needs an accuracy number for how long a factor may be held, so it is off by default and the owner's to allow. Gain: 61 against 78 ns on the devices replay leaves awake, and one factor.
- **Assumed; does it still hold?** Shrunk by the kernel, as [r3-P3](03-operating-point-and-newton.md#r3-p3-residual-confirmed-step-open-the-owners-decision).
- **Improve or reopen.** As [r3-P3](03-operating-point-and-newton.md#r3-p3-residual-confirmed-step-open-the-owners-decision).
- **Evidence.** prototype. [PLAN Not built](../sources/lead/PLAN.md#not-built-and-why); [r5 evaluation 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates).

### r2-B5 Step machine: TR-BDF2 chosen by cost: TAKEN

**Settled 2026-12-22 (check): `built`.** Lanes disagreed (gpu: pinned only). Since 5d61a87 on `main` the planner itself chooses it for a transient with digital primitives and no oscillator hint (`plan/registered.zig`); it was pinned only before that.

- **What it is.** A one-step second-order method with an embedded error estimate that needs no restart after a breakpoint, chosen only where a step costs more than its solves. A trapezoid stage to `t + gamma h` and a BDF2 stage to `t + h`, `gamma = 2 - sqrt 2`, both with the same matrix weight. Rule: it beats the trapezoid when (cost outside Newton a step) x (steps saved) > (cost of an iteration) x (iterations added).
- **Reasoning.** At matched accuracy it takes 2.0 to 2.6 times fewer steps on edge-dominated toys at equal iterations, but 1.2 to 1.4 times more iterations on analog-active ones. In the core: 1.53 to 1.91 times fewer steps for 1.01 to 1.36 times the iterations. On mixed-signal toys of 10 to 10,000 gates 2.0 to 3.7 times fewer steps. On an oscillator-driven loop it loses: 1.6 times the iterations.
- **Assumed; does it still hold?** **The rule needs new inputs.** Kernel and replay cut an iteration to 3 to 4 us, while the core's step passes still cost 10 to 53 us, so by the rule TR-BDF2 now wins on analog decks too, until those passes are fixed (they fall to 1 to 6 us in the prototype, and the trapezoid wins again). For a sequential chain it is no help: the chain is iterations, and it adds some.
- **Lesson.** Round 1 quoted 165 steps against 583 at unequal accuracy; round 2 repeated it at equal accuracy and half the claim fell. ngspice's own trapezoid and that run differ by 1.94 against 3.8 mV.
- **Improve or reopen.** ESpice's 52-edge deck at matched accuracy on BSIM4 was never run. Re-measure both costs in the rule after plan step 2.
- **Evidence.** measured in core on toys. [round 2 B5](../sources/lead/RESEARCH-challengers-v2.md#b5-one-step-machine-with-dense-output-a-cost-rule-for-the-integrator-events-located-on-the-interpolant-a-defect-audit-fuses-a9-a10-event-prediction); [round 2 A9](../sources/lead/RESEARCH-challengers-v2.md#a9-tr-bdf2-with-a-commitrollback-protocol-weakened-the-protocol-stands-the-speed-claim-does-not-survive-matched-accuracy); [DECISIONS T10](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2); [DECISIONS T11](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2); [r4 dynamics 3.3 Results](../sources/r4/dynamics/REPORT.md#33-results); [build brief 2.2](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice). Code: `src/solver/integrate/step_machine.zig`; admitted by a digital share; example `trbdf2_dense_event.py`.

### r2-starter TR-BDF2 only as a starter after a breakpoint: DISCARDED

- **What it is.** One restart-free step after each edge, the trapezoid elsewhere.
- **Reasoning.** 0.96 to 1.36 times in steps and 0.92 to 1.23 in iterations: no reliable gain.
- **Assumed; does it still hold?** Holds as a speed lever. The same opening step was later taken for another reason, to make shooting's period map regular ([r5-BA1](05a-small-signal-periodic-envelope.md#r5-ba1-open-each-shooting-period-with-one-tr-bdf2-step-taken)).
- **Improve or reopen.** None.
- **Evidence.** measured, toy. [round 2 B5](../sources/lead/RESEARCH-challengers-v2.md#b5-one-step-machine-with-dense-output-a-cost-rule-for-the-integrator-events-located-on-the-interpolant-a-defect-audit-fuses-a9-a10-event-prediction); [round 2 A9](../sources/lead/RESEARCH-challengers-v2.md#a9-tr-bdf2-with-a-commitrollback-protocol-weakened-the-protocol-stands-the-speed-claim-does-not-survive-matched-accuracy).

### r1-A9 State protocol: evaluate purely, commit on acceptance: TAKEN

**Settled 2026-12-22 (check): `built`.** Lanes disagreed (gpu: pinned only). The state protocol is what was built; the TR-BDF2 half is r2-B5.

- **What it is.** Evaluation never changes device state; a commit happens only on an accepted step; snapshot and restore are array copies, for digital blocks too.
- **Reasoning.** It is what lets a stage point, a rejected step or a located event exist without corrupting a flip-flop, and what stopped TR-BDF2 in ESpice.
- **Assumed; does it still hold?** Holds, and a window needs it more: several uncommitted steps are alive at once. **A device with memory (a latch bit) makes step n+1 depend on a commit at n**, so a window must either end at such an event or carry proposed states.
- **Improve or reopen.** State in the window study how many busy cases have devices whose committed state matters.
- **Evidence.** built. [round 1 A9](../sources/lead/RESEARCH-challengers.md#a9-restart-free-one-step-integration-with-a-commitrollback-device-state-protocol); [build brief 4.4](../sources/lead/circuit-core-build-prompt.md#44-device-contract); [DECISIONS T16](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2). Code: `src/events/state.zig`.

### r2-event Events located on the dense output: TAKEN

- **What it is.** Find a threshold crossing as a root of the step's interpolant, check it with one evaluation, and cut the step there.
- **Reasoning.** No rejected step and no extra solve. Conventional practice spends 2 to 4 solves a crossing. All 51 of 51 crossings were found on a toy, to 1.3 to 5% of a step. Locating is the small part: an incumbent's event rejections are 1.8 to 2.6% of attempts; not restarting afterwards is what saves steps.
- **Assumed; does it still hold?** Holds. **Owner rule O-TI: never solve jointly for the state and the crossing time** (US 8,437,988). If the check fails, reject and take the step again clipped to the located time.
- **Improve or reopen.** None.
- **Evidence.** measured, toy; built and tested. [round 2 B5](../sources/lead/RESEARCH-challengers-v2.md#b5-one-step-machine-with-dense-output-a-cost-rule-for-the-integrator-events-located-on-the-interpolant-a-defect-audit-fuses-a9-a10-event-prediction); [DECISIONS O-TI](../../DECISIONS.md#the-registered-items-and-the-time-loop); [DECISIONS T8](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2); [r3 timescales 4.4 Cost model](../sources/r3/timescales/REPORT.md#44-cost-model-of-the-boundary-from-the-counts-above); [r3 literature 1.5 Defect](../sources/r3/literature/REPORT.md#15-defect-control-dense-output-event-location-bears-on-b5). Code: `src/events/locate.zig`, `src/solver/integrate/dense_output.zig`.

### r2-defect Defect audit with a charge ledger: TAKEN

- **What it is.** Evaluate the circuit's KCL residual on the interpolant at two points a step, carry the charge it implies from step to step, and publish the worst.
- **Reasoning.** It reports accuracy without a reference run or a new tolerance. It tracks the true error but conservatively, so it is a report, not the step controller. Without carrying charge between slabs it under-reports by 2.3 to 4.7 times.
- **Assumed; does it still hold?** Holds. It costs evaluations at interior points, so it runs with B5 only.
- **Improve or reopen.** It is the natural oracle for a window whose grid was guessed: the audit does not care how a step was found.
- **Evidence.** measured, toy; built. [round 2 B5](../sources/lead/RESEARCH-challengers-v2.md#b5-one-step-machine-with-dense-output-a-cost-rule-for-the-integrator-events-located-on-the-interpolant-a-defect-audit-fuses-a9-a10-event-prediction); [r3 timescales 1. Multirate](../sources/r3/timescales/REPORT.md#1-multirate-on-the-case-that-fails); [DECISIONS R7](../../DECISIONS.md#the-registered-items-and-the-time-loop). Code: `src/solver/integrate/defect.zig`.

### cA03-ring Cures for trapezoidal ringing: TAKEN

- **What it is.** Backward Euler for the step after a breakpoint, or a method that damps, so a variable with no dynamics of its own does not alternate for ever.
- **Reasoning.** The current of a source across a capacitor rings at ±1 uA for ever under the trapezoid, where the truth is -0.5 uA during the ramp and then 0 (reworded 2026-12-22). ngspice's order drop handles it at breakpoints.
- **Assumed; does it still hold?** Holds. Where nothing ever drops the order (a periodic flow), the opening step of [r5-BA1](05a-small-signal-periodic-envelope.md#r5-ba1-open-each-shooting-period-with-one-tr-bdf2-step-taken) is needed.
- **Improve or reopen.** [r4-Y4](02a-formulations.md#r4-y4-structural-index-check-at-build-time-open) would warn.
- **Evidence.** measured, toy. [A03 5. Known failure](../sources/collection/analyses/03-transient.md#5-known-failure-trapezoidal-ringing); [F05 By-hand example](../sources/collection/formulations/05-loop-cutset-hybrid-and-index.md#by-hand-example-a-cv-loop). Code: `src/solver/integrate/coefficients.zig`.

### r1-A14 One solve a step: linearly implicit methods: OPEN: re-judge

- **What it is.** Rosenbrock-type methods take a fixed number of solves a step and no Newton loop; the simplest is one Newton iteration a step, accepted. The step is held by an error estimate of the whole step, not by Newton's convergence. A W-method may even use an old Jacobian.
- **Reasoning.** On four toy circuits one solve a step cost 0.24 to 0.37 of Newton with **equal error on three** and 2.2 times the error on logic; on that it was called unsound and entered the dead list. ESpice's exponential relative takes 1.06 to 8.1 times the trapezoid's steps with 130 to 870 times better accuracy, at no matched point.
- **Assumed; does it still hold?** **This discard should be re-judged first.** It was priced as evaluations saved. Under the owner's question it halves the dependent chain or better: 231 to 462 solves instead of 589. An error 2.2 times larger is bought back by about 1.3 to 1.5 times more steps at second or third order (my arithmetic), which still leaves a chain 1.7 to 2 times shorter. It combines with a window, where each round is already one Newton iteration of every step. It is a mode: it will not reproduce ngspice's points.
- **Lesson.** Discarded at unequal accuracy. The same mistake in the other direction made TR-BDF2 look twice as good as it was. Compare methods on work against error, never at one tolerance.
- **Improve or reopen.** `small`'s transient engine with a second-order Rosenbrock method and its embedded estimate, on `logic_100` and `tran_chain_100`, against the fine-step reference: dependent solves against error. Dead if the chain at equal error is over 0.7 of Newton's.
- **Evidence.** measured, toy, not at matched accuracy. [r3 prelayout 2. Newton-level](../sources/r3/prelayout/REPORT.md#2-newton-level-modes-measured-here); [round 1 A14](../sources/lead/RESEARCH-challengers.md#a14-linearly-implicit-steps-for-ensembles-fixed-work-per-lane); [build brief 2.5](../sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research); [round-3 audit 5.4 Dead](../sources/lead/round3-AUDIT.md#54-dead-measured-and-reproduced-here-unless-marked).

### r5s-D7 Many small steps of one iteration each: DISCARDED

- **What it is.** Game physics' sub-stepping: divide a step and take one Newton iteration in each part.
- **Reasoning.** Closed on [r1-A14](04a-steps-and-skipping.md#r1-a14-one-solve-a-step-linearly-implicit-methods-open-re-judge)'s 2.2 times error, with "no new evidence".
- **Assumed; does it still hold?** Rests on the same unequal comparison. As stated it lengthens the chain of steps, so the higher-order one-solve methods are the form worth testing.
- **Improve or reopen.** With [r1-A14](04a-steps-and-skipping.md#r1-a14-one-solve-a-step-linearly-implicit-methods-open-re-judge).
- **Evidence.** argued. [r5 small 3. Candidates](../sources/r5/small/REPORT.md#3-candidates).

### cA12-exp Exponential integrators: OPEN: re-judge

- **What it is.** Solve the linearised circuit exactly over a step by the action of a matrix exponential, so error comes only from the change of the Jacobian; no Newton loop.
- **Reasoning.** On the two-state toy 5 to 17 times more accurate than the trapezoid at every step size. Obstacles: the exponential's action needs 10 to 30 solves a step, `C` is singular in MNA, and strong nonlinearity limits the step. Round 5: "nothing left to save here; the grid is ngspice's". ESpice's linear route was wrong on pulse edges by 50 to 89,000 times tolerance.
- **Assumed; does it still hold?** "The grid is ngspice's" is a rule, not a property. But most steps on the quiet decks sit at the largest allowed step, so larger steps are not on offer there, and 10 to 30 dependent solves a step lengthen the chain. The case left is a large linear network with slow sources, where one factor serves the run.
- **Improve or reopen.** ESpice's open item: nonlinear exponential steps against the trapezoid at matched accuracy.
- **Evidence.** measured, toy. [A12 1.2 Walk-through](../sources/collection/analyses/12-exponential-integrators-and-mor.md#12-walk-through-the-reduced-two-state-circuit); [A12 1.3 The practical](../sources/collection/analyses/12-exponential-integrators-and-mor.md#13-the-practical-obstacles); [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates); [round 1 A12](../sources/lead/RESEARCH-challengers.md#a12-mode-cached-piecewise-linear-exponential-engine).

### r1-A12 Piecewise-linear engine with cached modes: OPEN

- **What it is.** Devices as linear segments; between switching events the circuit is linear and advances exactly; one propagator is cached for each pattern of switches.
- **Reasoning.** Two to four events a cycle instead of tens to hundreds of steps. It is a commercial idea (SIMPLIS), found to be known in round 3. Accuracy ends with the segments, so it is a modelling choice of the user's.
- **Assumed; does it still hold?** No cost was ever measured. Not for BSIM4 circuits.
- **Improve or reopen.** A buck converter with ideal switches: steps and error against the event path. Only if converters become a target.
- **Evidence.** argued; commercial prior art read in part. [round 1 A12](../sources/lead/RESEARCH-challengers.md#a12-mode-cached-piecewise-linear-exponential-engine); [r3 literature 1.8 Piecewise](../sources/r3/literature/REPORT.md#18-piecewise-linear-and-event-driven-analog-bears-on-round-1s-a12).

### r4-Y5 Implicit-explicit splitting: DISCARDED

- **What it is.** Treat stiff linear wires implicitly and transistors explicitly, in one pass or two.
- **Reasoning.** One pass had 40 to 80 times the trapezoid's error. A fixed two-pass form contracts at 1.3 at 1 ps and 12.8 at 10 ps on real structure, that is, it diverges.
- **Assumed; does it still hold?** Holds: transistors on a wire are as stiff as the wire.
- **Improve or reopen.** None.
- **Evidence.** measured. [r4 crossfield2 5. Implicit-explicit](../sources/r4/crossfield2/REPORT.md#5-implicit-explicit-and-operator-splitting-integrators); [build brief 2.5](../sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research).

### es-ltra Vectorised history convolution for lossy lines: OPEN

- **What it is.** A lossy line sums a kernel over every accepted point. Take the sum in vectors along the history (rounding), or across the lines of one circuit in index order (exact).
- **Reasoning.** ESpice's issue 252. The cost grows with the square of the step count and no other lever touches it; a card loses 88x on one line (ES-HIST), so the host form is the one that matters.
- **Assumed; does it still hold?** The core cannot run a lossy line yet: `ltra`, `txl` and the coupled lines declare `setupInstance`, which the mapping refuses (BN-Models).
- **Improve or reopen.** When a line model runs. Two gates: transmission-line circuits, and the stale-cache cases ESpice names.
- **Evidence.** [ESpice 06, Per issue](../sources/espice/06-open-issues.md#per-issue). Added 2026-12-22 by the check: no row, verdict or topic held it.
