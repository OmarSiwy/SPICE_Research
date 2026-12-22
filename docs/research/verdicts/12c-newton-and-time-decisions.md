# Verdicts: the builders' choices in Newton, starts and the time loop

### D-D17 Evaluate once per instance class: DISCARDED

- **What it is.** Identical instances at identical inputs share one evaluation (P2).
- **Reasoning.** See D-RM4. Two bugs found on the way: the class key must include the lane's own fields once one is set.
- **What would improve or reopen it.** See D-RM4.
- **Evidence.** Built after D17 as bypass's class key (RM1). Best number: see D-RM4. [DECISIONS D17](../../DECISIONS.md#devices), [DECISIONS RM1](../../DECISIONS.md#the-remaining-items-plan-phase-7). Code: `src/solver/nonlinear/bypass.zig`.

### D-6.2 P3, the residual-confirmed step: OPEN: re-judge

- **What it is.** Newton's last iteration usually only confirms the one before. P3 takes the step with the held factor, evaluates the residual alone at the new point and accepts if it is small, so the confirming iteration costs values without derivatives and no factor.
- **Reasoning.** ESpice rejected the same shape after corpus failures: an operating point 1.6e-6 of tolerance away grew to 60 times the current tolerance at the first transient point. P3 adds a structural guard (the full rule after the operating point and after breakpoints), tested on four toys. Its gain was 0.81 to 0.93 of the evaluation cost at the measured price of values against derivatives (0.56 to 0.62). It also needs an accuracy number of our own, which the owner's rule keeps off the reference path.
- **What it assumed.** Dual-number evaluations, where derivatives cost 40% of the call. In the 76 ns kernel derivatives come with the values, so skipping them saves less, while the skipped factor and assembly are now a larger share. Nobody has re-priced it.
- **What would improve or reopen it.** Price it again on the kernel and the lane factor before asking the owner. Kill under 10% of a busy transient.
- **Evidence.** Carries an accuracy number of our own, which brief 6.1 keeps off the reference path. Best number: no number here. [DECISIONS Brief 6.2](../../DECISIONS.md#brief-section-6-default-by-default). Code: missing.

### D-R5 Cubic Hermite dense output: TAKEN

- **What it is.** Third-order curve between accepted points, used for events and defect.
- **Reasoning.** Every accepted step already has end values and slopes, so a cubic through them costs nothing and is third order. Events are found on it and checked by one evaluation, with no rejected step.
- **What would improve or reopen it.** None.
- **Evidence.** Reproduces cubics. Best number: crossings within 2.5e-7 s at reltol 1e-3 (core). [DECISIONS R5](../../DECISIONS.md#the-registered-items-and-the-time-loop), [DECISIONS T11](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2). Code: `src/solver/integrate/dense_output.zig`.

### D-R8 Checkpointed trajectory store: OPEN

- **What it is.** Keep checkpoints and recompute between them when the steps do not fit memory.
- **Reasoning.** The trajectory store keeps every step's matrices and refuses to drop one when full. Checkpoints (keep some steps, rebuild the rest by running forward again) were round 1's answer and were left out. The store has never been filled by a transient at all.
- **What it assumed.** Small tests. A 10,000-transistor run of 1,000 steps holds several GB (estimate here: 200,000 slots, two planes, 8 bytes), so the refusal will be the normal case once A6 runs.
- **Lesson.** The dependency was planned and then lost: A6 works on a store nothing fills.
- **What would improve or reopen it.** Fill the store first (PLAN step 5, A6), measure bytes a step, then choose square-root checkpointing if a 1k-transistor run exceeds 1 GB.
- **Evidence.** The store refuses a full record (`StoreFull`) instead. Best number: no number. [DECISIONS R8](../../DECISIONS.md#the-registered-items-and-the-time-loop). Code: `src/solver/integrate/trajectory.zig`; PLAN 5 A6.

### D-C2 NIiter's floor of 100 iterations: OPEN: re-judge

- **What it is.** Ngspice raises any limit under 100 to 100, so its ladder rungs run on where ours stop at 50.
- **Reasoning.** ngspice raises any iteration limit under 100 to 100 inside its solver, so each rung of its ladder may run 100 iterations. Ours stops at `itl2` (50) and backs off. The floor was left out because "the rules of `cktop.c` do not see it".
- **What it assumed.** That the difference is rare. The fidelity audit later listed it among the reasons for more iterations on hard points, and the plan now asks for every rung of ngspice's ladder.
- **Lesson.** The number was refused as unprincipled, yet it is the reference's behaviour, and matching the reference was the oracle.
- **What would improve or reopen it.** Make it an option, run the busy operating points both ways, take the fewer iterations. Kill if no case uses 51 to 100.
- **Evidence.** A rung that needs 51 to 100 iterations fails here and passes there; counted among the reasons the core needs 50 iterations where ngspice needs 26 on the mesh. Best number: no isolated number. [DECISIONS C2](../../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1), [DECISIONS L4](../../DECISIONS.md#the-slice). Code: `src/solver/nonlinear/continuation.zig`.

### D-C3 `new_gmin` stepping: OPEN: re-judge

- **What it is.** Step the device models' own gmin after dynamic gmin fails.
- **Reasoning.** After its first gmin method fails ngspice steps the models' own `gmin`. It was left out because no hand-written model read `gmin`. The production models do read it, so the reason has gone.
- **What would improve or reopen it.** PLAN step 5, with `gmin` reaching the kernel as a parameter.
- **Evidence.** Left out because no hand-written model read gmin; the production models do. Best number: no number. [DECISIONS C3](../../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1). Code: missing.

### D-C3o OPtran: OPEN

- **What it is.** Reach the operating point by a pseudo-transient.
- **Reasoning.** Ramp the sources in time and let the circuit settle. It needed the transient loop, which did not exist then and does now. ngspice runs it only on request.
- **What would improve or reopen it.** PLAN step 5. First find a circuit where both ladders fail; C9 found none among the five toy models.
- **Evidence.** Ngspice runs it only on request; no lane has a rung after source stepping. Best number: no number. [DECISIONS C3](../../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1). Code: missing; PLAN 5.

### D-C5 Nodesets held in O(nodesets): TAKEN

- **What it is.** Two entries a nodeset instead of a walk over every node.
- **Reasoning.** A nodeset is a large conductance to the wanted voltage on that node alone. ngspice instead searches every node for every nodeset at every load, 37 of 39 s on one SRAM.
- **What would improve or reopen it.** ngspice also holds nodesets in the first solve of each stepping method; the core does not. Untested on a circuit whose plain Newton fails.
- **Evidence.** Ngspice's `ZeroNoncurRow` took 37 of 39 s of one SRAM operating point (round 4). Best number: 37 of 39 s removed (measured on ngspice). [DECISIONS C5](../../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1). Code: `src/solver/nonlinear/homotopy.zig`.

### D-C6 MOS limiting as `mos1load.c`: TAKEN

- **What it is.** `DEVfetlim` and `DEVlimvds` through the limit hook.
- **Reasoning.** `DEVfetlim` and `DEVlimvds` as in `mos1load.c`, applied to the device's own voltages. Chains settle to about 140 stages in place of 10.
- **What would improve or reopen it.** None.
- **Evidence.** Plain Newton settles chains to 140 stages instead of about 10. Best number: 99 iterations at 138 stages (core). [DECISIONS C6](../../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1), [DECISIONS B1](../../DECISIONS.md#the-bench). Code: `src/kernel/limit.zig`.

### D-C10 Save the ladder's rung state lazily: OPEN

- **What it is.** Allocate the saved-unknowns plane at a lane's first rung.
- **Reasoning.** The ladder's saved point is one more array of every unknown in every lane, allocated even when plain Newton settles. Marked as a shortcut.
- **What would improve or reopen it.** Only for ensembles that fill memory. Four lines to fix; do it when an ensemble's memory is measured.
- **Evidence.** One plane a batch is kept from the start. Best number: no number. [DECISIONS C10](../../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1). Code: `src/operating_point/root.zig`.

### D-T2 One pattern for operating point and transient: TAKEN

- **What it is.** One symbolic step a topology.
- **Reasoning.** One pattern holds conductances and capacitances, so ordering is done once for the operating point and the transient. The cost: an operating point carries the capacitors' fill. ST7 drops them for sessions without a transient.
- **What would improve or reopen it.** See D-ST7b for the sessions that have one.
- **Evidence.** A session of `op` and `dc` alone drops the capacitors on branch `start` (ST7). Best number: second pattern costs 10 to 12 ms on the mesh (core). [DECISIONS T2](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2), [DECISIONS ST7](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3). Code: `src/technique/charge_flux_mna.zig`.

### D-T3 ngspice's step control: TAKEN

- **What it is.** `cktterr.c` bound, `dctran.c` rules, order 1 to 2.
- **Reasoning.** ngspice's truncation bound, its constants (even their truncated decimals) and its rules after breakpoints, ported exactly. On three decks the accepted points agree to 2e-15 s. This is what makes every comparison fair: same steps, same iterations, only the cost differs.
- **Lesson.** The port summed charges per node where ngspice tests each device (D-SC1), and quiet circuits hid it.
- **What would improve or reopen it.** None.
- **Evidence.** 460, 111 and 432 points matched, times within 2e-15 s (core). Best number: grid equal to ngspice's. [DECISIONS T3](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2), [DECISIONS T13](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2). Code: `src/solver/integrate/policy.zig`.

### D-SC1 Step bound on each device's own charges: TAKEN

- **What it is.** `DEVtrunc` per device instead of per row sum.
- **Reasoning.** ngspice bounds the step on each device's own charge. The core first bounded the sum at each node. The sum adds every device's error after an edge and rejects steps ngspice takes; where charges cancel it accepts steps ngspice rejects. Both simulators' bounds were logged for every attempt, which settled it.
- **Lesson.** On a chain the two bounds differ at every attempt and still choose the same steps. Thirteen quiet cases agreed with ngspice for the wrong reason. A busy set must exist before a claim of parity.
- **What would improve or reopen it.** B5 still bounds per node, by design; nobody has compared it on busy circuits.
- **Evidence.** Both simulators' bounds logged side by side. Best number: 25 rejected steps became ngspice's 5 on a busy case (PLAN step 0). [DECISIONS SC1](../../DECISIONS.md#step-control-on-the-devices-charges-plan-step-0), [DECISIONS SC2](../../DECISIONS.md#step-control-on-the-devices-charges-plan-step-0). Code: `src/device/assembly/step_charges.zig`.

### D-SC4 Accept an iteration that only `fetlim` or `limvds` moved: DISCARDED

- **What it is.** Ngspice's rule; the core refuses it.
- **Reasoning.** ngspice accepts an iteration in which a MOS gate or drain voltage was limited and only refuses when a junction was. The core refuses both, since the device was not evaluated at the point that would be accepted. It costs at most 3 iterations in 355 and 5 in 1,185.
- **What it assumed.** An iteration's cost is all that is at stake. Fine.
- **What would improve or reopen it.** One extra iteration of `ring_10k` is unexplained; it is one in thousands.
- **Evidence.** The device was not evaluated at the point accepted. Best number: costs at most 3 in 355 and 5 in 1,185 (core). [DECISIONS SC4](../../DECISIONS.md#step-control-on-the-devices-charges-plan-step-0). Code: `src/solver/nonlinear/newton.zig`.

### D-T10 TR-BDF2 with events and defect audit (B5): OPEN: re-judge

- **What it is.** Two stages a step, error-estimated, dense output.
- **Reasoning.** TR-BDF2 takes two solves a step, needs no history and so does not restart after an edge. At equal accuracy it took 1.53 to 1.91x fewer steps at 1.01 to 1.36x the iterations. The integrator is chosen when the circuit holds digital blocks.
- **What it assumed.** Judged by iterations, because an iteration was the cost. With kernels, lanes and replay an iteration is cheap and each step's fixed work (bound, history, output, prediction) is a larger share, so fewer steps are worth more. And the comparison was against a loop that restarts on every edge: busy logic is all edges.
- **Lesson.** Wall time of B5 was never measured on any case, only counts.
- **What would improve or reopen it.** After PLAN steps 1 and 2, run B5 pinned on `logic_1k` and `sram_1k` at equal error (measured against the fine reference). Kill under 1.2x wall. It leaves ngspice's grid, so it stays a mode the user or planner picks, never the reference.
- **Evidence.** 1.53 to 1.91x fewer steps at 1.01 to 1.36x the iterations, matched accuracy (core); chosen since 5d61a87 when the circuit holds digital primitives (OR5, undocumented). Best number: 1.91x fewer steps (core). [DECISIONS T10](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2), [DECISIONS T11](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2). Code: `src/solver/integrate/step_machine.zig`.

### D-T12 Predictor as the first iterate: TAKEN

- **What it is.** Newton starts on the line through the last two points.
- **Reasoning.** Newton starts on the line through the last two points, as ngspice does. It also decides where Newton stops: without it an edge was 5.4 mV off, with it 7.6 uV.
- **Lesson.** The first guess is part of the answer when the tolerance is loose.
- **What would improve or reopen it.** Quadratic predictor closed by round 5.
- **Evidence.** Without it an edge lay 5.4 mV from ngspice, with it 7.6 uV. Best number: as stated (core). [DECISIONS T12](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2). Code: `src/analysis/tran.zig`.

### D-ML7a `acceptQ`: state commit and charges in one core pass: OPEN: re-judge

- **What it is.** VerA's entry that shares the evaluation between `accept` and `q`.
- **Reasoning.** Accepting a step evaluated each device once more to update its remembered state and charges. VerA offers one call that does both, and the contract kept them apart. That call was 28% of all evaluations.
- **Lesson.** The cost was written down as "one more evaluation per accepted step" and nobody multiplied it out until an audit counted evaluations against ngspice.
- **What would improve or reopen it.** PLAN step 2 removes the evaluation altogether by keeping the last iteration's charges. BSIM4's latches move no value, so it applies.
- **Evidence.** The contract keeps the two apart, so a stateful batch pays one more evaluation an accepted step. Best number: no number. [DECISIONS ML7](../../DECISIONS.md#the-model-library-production-models-precompiled). Code: missing.

### D-SS5 Cold lanes for a sweep: DISCARDED

- **What it is.** Every point from zero, so points batch.
- **Reasoning.** Every point from zero as a lane of one batch gives independence and full vectors, at 2.6 to 4.3 times the evaluations. BSIM4 did not run in vectors at all, so the lanes bought nothing and sweeps ran at 0.10 to 0.21x ngspice.
- **What it assumed.** Vectorised evaluation, which did not exist. It does now, 8 wide.
- **Lesson.** An independence argument was used to justify more work before the hardware part that pays for it was built.
- **What would improve or reopen it.** With 8-wide kernels a cold lane costs about 9/8 evaluation-times and a warm point 2 to 4 of a device-parallel kernel. On chips with cheap lanes, cards above all, the cold form may win again. Re-time after PLAN 1A.
- **Evidence.** 0.10 to 0.21x ngspice; replaced by warm segments of 32 points (PA2, undocumented), a `reference` contract keeps it. Best number: 9.0 evaluations a transistor a point against ngspice's 2.1 to 3.5 (core). [DECISIONS SS5](../../DECISIONS.md#the-small-signal-analyses-plan-phase-3), [DECISIONS ST8](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3). Code: `src/analysis/dc.zig`.

### D-RM2 Bypass evaluated in place over ranges: TAKEN

- **What it is.** Skip only runs of unmoved devices.
- **Reasoning.** Skipping scattered devices means moving their inputs and 142 outputs in and out of packed arrays, which cost 25 to 31% of an evaluation at 5,000 devices. Evaluating whole ranges that contain a changed device costs 5 to 17% and moves nothing.
- **What it assumed.** 1 us evaluations and 142 outputs. With 76 ns and 24 outputs both sides shrink; the choice must be measured again.
- **What would improve or reopen it.** First-order replay faces the same question at once. Test compact against ranges with the kernel at 10, 30 and 60% changed devices.
- **Evidence.** Gather and scatter of 142 outputs cost 25 to 31%. Best number: 4.8 to 17% overhead (core). [DECISIONS RM2](../../DECISIONS.md#the-remaining-items-plan-phase-7). Code: `src/device/assembly/bypass.zig`.

### D-RM4 Bit-equal bypass (P1) and class sharing (P2): DISCARDED

- **What it is.** Skip an evaluation whose inputs are the same bits.
- **Reasoning.** Bit-equal inputs almost never recur on BSIM4 (0.06 to 4.7% skipped); sharing equal devices took 12% off one chain and added 8 to 11% on sweeps.
- **What it assumed.** A toy model with exact repeats had promised 13x on memory and 2.1x on chains. Real voltages differ in the last bits.
- **Lesson.** Exactness was the owner's default, and exact keys cannot see "almost the same". First-order replay keeps the linear model within `vntol` and skips 3.5 to 218x on the same circuits. The idea was right and the key was wrong.
- **What would improve or reopen it.** None for the exact key.
- **Evidence.** P1 skips 0.06 to 4.7% on BSIM4; P2 12% off a transient chain, plus 8 to 11% on sweeps. Best number: as stated (core). [DECISIONS RM4](../../DECISIONS.md#the-remaining-items-plan-phase-7), [FIDELITY row 21](../sources/lead/FIDELITY.md#1-the-fidelity-table). Code: `src/solver/nonlinear/bypass.zig`.

### D-RM5 DC graph from two probes: TAKEN

- **What it is.** Find who drives whom without a contract entry.
- **Reasoning.** The contract cannot say that a gate draws no current, so the graph is read off two evaluations at made-up voltages. At all-zero volts every gate edge vanished, so the probe points are hashed values.
- **What it assumed.** Two extra evaluations were 40% of the wave start's five. With the contract's DC pattern they are free.
- **What would improve or reopen it.** Branch `vera` adds the pattern. Until then an edge that is zero at both points can be missed; Newton corrects it.
- **Evidence.** Costs two evaluations an instance; the contract's DC pattern would cost none and miss no edge. Best number: 2 evaluations an instance (core). [DECISIONS RM5](../../DECISIONS.md#the-remaining-items-plan-phase-7). Code: `src/operating_point/waves.zig`; branch `vera`.

### D-RM6 Wave-order start (P4): TAKEN

- **What it is.** Solve strongly connected components in signal order, then Newton.
- **Reasoning.** Solve blocks in signal order, each with its inputs known, then check with ordinary Newton. 2.7 to 9.7x on BSIM4. It costs host work per unknown, so on cheap square-law models it loses up to 11x; the rule asks for 64 outputs a device.
- **What it assumed.** 64 outputs was a stand-in for "dear". Kernels cut both outputs and cost, so the stand-in broke; branch `vera` counts the model's outputs again, which keeps the choice but not the reason.
- **What would improve or reopen it.** Re-time the break-even at 76 ns. If a wave costs more than it saves, prefer the memo (D-ST5), which evaluates 20 devices in place of 300. Waves are also independent inside a level: nobody has run one level's blocks on several cores.
- **Evidence.** Admitted at 64 outputs an instance; loses up to 11x on square-law models. Best number: 2.7 to 9.7x wall on BSIM4 (core). [DECISIONS RM6](../../DECISIONS.md#the-remaining-items-plan-phase-7). Code: `src/operating_point/waves.zig`.

### D-ST1 Torn supply start: TAKEN

- **What it is.** Each node of a resistive net takes its nearest source's voltage.
- **Reasoning.** On a resistive supply every stage's current moves every other stage's supply, so the graph is one block and the wave start had nothing to order. Giving each node of the net its nearest source's voltage cuts the graph; Newton then corrects the drop. A node is held only while the net outweighs everything else on its row, so no number is needed. 2 iterations against ngspice's 26.
- **Lesson.** The mesh case had been attacked through the factor (11.5 ms each, 50 of them). The start removed 24 of 26 factors. Look at the count before the cost.
- **What would improve or reopen it.** None.
- **Evidence.** Answers within 0.52 of ngspice's bound with 0 to 341 mV of drop. Best number: 2 iterations on `op_mesh_1k` against 26 (core). [DECISIONS ST1](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3), [DECISIONS ST2](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3). Code: `src/operating_point/supplies.zig`.

### D-ST4 Early sign that a torn start is wrong: OPEN

- **What it is.** Give up at a third update that does not contract, instead of after 10 iterations.
- **Reasoning.** Where no ideal source reaches the net (a regulator, an inductor, a current sink), the guess is wrong or refused, and the lane loses up to 10 iterations before it starts again. The loss is bounded and was accepted.
- **What it assumed.** Ideal supplies in the bench. Real blocks sit behind regulators.
- **What would improve or reopen it.** Two cheap ideas, both untested: stop when the third step is no smaller than half the second; or give the net the regulator's own solved output, since the regulator is a small block that can be solved first. Kill if the 6 by 6 follower grid still costs more than the start from zero.
- **Evidence.** "was not looked for"; a loaded regulated rail loses 10 iterations. Best number: 15 and 25 iterations against 14 and 8 on a follower-fed grid (core). [DECISIONS ST4](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3). Code: `src/operating_point/root.zig`.

### D-ST5 Memo of solved stages: TAKEN

- **What it is.** Equal components copy an earlier solution.
- **Reasoning.** Identical stages with equal inputs have equal solutions, so the solution is copied and used as a start only. A wrong match costs iterations, never the answer. 300 evaluations became 20 in the prototype.
- **What would improve or reopen it.** Being merged. The same memo is untested for transients, where equal gates switch at different times.
- **Evidence.** Hashed equations; used as a start only. Best number: 300 evaluations to 20 (prototype). [DECISIONS ST5](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3). Code: branch `start`; PLAN 3.

### D-ST7 Pattern without capacitors for static sessions: TAKEN

- **What it is.** `op` and `dc` alone drop C and q.
- **Reasoning.** At rest a capacitor carries nothing, but its slots fill the factor. Sessions of `op` and `dc` alone build a pattern without them (mesh 695 to 216 ms in the prototype).
- **What would improve or reopen it.** None.
- **Evidence.** A session that also has a transient gains nothing. Best number: mesh 695 to 216 ms (prototype). [DECISIONS ST7](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3). Code: branch `start`; PLAN 3.

### D-ST7b Both patterns in every session: OPEN: re-judge

- **What it is.** The operating point before a transient also solves without capacitors.
- **Reasoning.** Refused because a second symbolic step costs 10 to 12 ms on the mesh and the operating point before a transient now takes 2 iterations.
- **What it assumed.** 2 iterations holds with ideal supplies only.
- **What would improve or reopen it.** Decide by counts: build the static pattern when its saved pairs times expected iterations exceed its own cost, the rule of OR3. Kill if no busy case takes over 10 iterations.
- **Evidence.** A second symbolic step, 10 to 12 ms on the mesh. Best number: no number. [DECISIONS ST7](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3). Code: missing.

### D-ST8 Warm sweep points with no slope: TAKEN

- **What it is.** Start at the last point; fall to P4 after 10 iterations.
- **Reasoning.** Starting a sweep point at the last one costs 2 to 4 evaluations a transistor against 9 from zero. The slope between points saved 0.02 iterations and moved answers by 0.95 of the bound, so it was dropped. A point that needs over 10 iterations takes the wave start.
- **Lesson.** At 0.571 V the chain's flip walks down 50 stages one iteration at a time. The prototype's cap of 100 hid it, the core's 50 failed: record the caps a prototype ran under.
- **What would improve or reopen it.** Under 3x ngspice kills it.
- **Evidence.** The slope saved 0.02 iterations a point and moved answers by 0.95 of the bound. Best number: `dc_sweep_64` 2.1 ms, `_1024` 8.1 ms (prototype). [DECISIONS ST8](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3), [DECISIONS ST9](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3). Code: branch `start`; PLAN 3.

### D-L2 Newton in delta form: TAKEN

- **What it is.** Solve for the step and publish the point the last iteration was linearised at.
- **Reasoning.** Solving for the step means the acceptance test reads the step itself and no kernel is needed for each device's companion current. The published point is the one the last iteration was linearised at, as ngspice publishes.
- **What would improve or reopen it.** First-order replay evaluates `f + g dx` for skipped devices, which fits this form.
- **Evidence.** No kernel for each device's companion current. Best number: no number. [DECISIONS L2](../../DECISIONS.md#the-slice). Code: `src/solver/nonlinear/newton.zig`.

### D-L4 Row test only for acceptance: TAKEN

- **What it is.** Every unknown within reltol and its floor, no limiter fired, not the first iteration.
- **Reasoning.** A lane is done when no device was limited, the iteration is not the first, and each unknown moved within its tolerance. ESpice's extra residual gate and runaway bound are numbers of its own.
- **What it assumed.** "Not the first iteration" costs one extra iteration on every step whose prediction was already right. It is ngspice's rule and part of matching its counts.
- **What would improve or reopen it.** On quiet circuits every step takes exactly two iterations because of this rule. Under replay the second is nearly free, which is the better cure.
- **Evidence.** Ngspice's device tests are dead code in 44.2. Best number: same iterations as ngspice on quiet cases (core). [DECISIONS L4](../../DECISIONS.md#the-slice). Code: `src/solver/nonlinear/newton.zig`.

### D-L5 Two value planes: TAKEN

- **What it is.** Linear elements stamped once a step size, devices every iteration.
- **Reasoning.** Resistors and capacitors do not change between iterations, so they are stamped once a step size. ngspice restamps them every iteration, 21 to 29% of its time on thin extracted decks.
- **What would improve or reopen it.** None.
- **Evidence.** Ngspice restamps extracted R and C: 21 to 29% of thin post-layout runs (r4). Best number: 21 to 29% of wall removed (measured on ngspice). [DECISIONS L5](../../DECISIONS.md#the-slice), [DECISIONS T4](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2). Code: `src/technique/charge_flux_mna.zig`.

### D-L3 Limiting inside the device stage: TAKEN

- **What it is.** Evaluate at the limited point, carry the current back along its own slope.
- **Reasoning.** A limiter moves one device's own copy of its voltages; the current is then carried back along the device's slope. Limiting the shared iterate would let two devices on one node pull against each other.
- **What would improve or reopen it.** None.
- **Evidence.** Limiting the shared iterate would make two devices on a node fight. Best number: no number. [DECISIONS L3](../../DECISIONS.md#the-slice). Code: `src/kernel/limit.zig`.

### D-PA2 Warm sweep segments: TAKEN

- **What it is.** Points in segments, each point started from the one before, segments across workers.
- **Reasoning.** Sweep points are not independent when each starts from the last, so the sweep is cut into segments, each on one worker, and the cut depends on the sweep alone. Its first form ran segments in lockstep lanes, which wasted evaluations on lanes that had finished.
- **What would improve or reopen it.** This is the pattern for making dependent work independent: pay a cold start a segment. Branch `start` shortens segments to 4 points where the wave start makes a cold point cheap.
- **Evidence.** Commits 88b25c7 and e8cf969; decision never written. Best number: warm point 2 to 4 evaluations a transistor against 9 cold (core comment). [DECISIONS SS5](../../DECISIONS.md#the-small-signal-analyses-plan-phase-3), [DECISIONS ST8](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3), [DECISIONS ST9](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3). Code: `src/analysis/dc.zig`.

### D-RM1 Bypass key without the instance fields: TAKEN

- **What it is.** Compare unknowns read, the limiter's past and committed state; one writer of fields forgets the batch.
- **Reasoning.** The key is what the evaluation reads: unknowns, the limiter's past, committed state. Instance fields have one writer, which clears the batch.
- **Lesson.** The brief asked for fields in the key; measured, that doubled the traffic. The one-writer rule replaced it.
- **What would improve or reopen it.** Reuse for first-order replay, with a distance in place of equality.
- **Evidence.** Copying the fields doubled P1's memory traffic (60 words an element). Best number: 2x traffic avoided (core). [DECISIONS RM1](../../DECISIONS.md#the-remaining-items-plan-phase-7). Code: `src/solver/nonlinear/bypass.zig`.

### D-ST6 DC graph shared by a sweep's segments: TAKEN

- **What it is.** Built once a topology, used many times.
- **Reasoning.** The graph belongs to the topology, the start to a point. Sharing it exposed cells nobody had written.
- **Lesson.** Debug's fill pattern reads as 1e-103 and hid the bug; an allocator that fills with NaN showed it.
- **What would improve or reopen it.** None.
- **Evidence.** A stage never probed read unwritten memory until it was zeroed. Best number: no number. [DECISIONS ST6](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3). Code: branch `start`.

### D-SC3 Charges as whole columns, history rotated: TAKEN

- **What it is.** Step bound over contiguous columns in vectors; accepting a step swaps planes.
- **Reasoning.** Device charges are contiguous columns, so the bound runs in vectors with no index; accepting a step renames arrays in place of copying them.
- **What would improve or reopen it.** None.
- **Evidence.** Same bytes at every width. Best number: commit 18.2 to 1.7 us (PLAN step 2, prototype). [DECISIONS SC3](../../DECISIONS.md#step-control-on-the-devices-charges-plan-step-0). Code: `src/solver/integrate/elements.zig`.

### ES-C3 One solve a step for linear circuits: OPEN

- **What it is.** With no nonlinear device, the first solve of a step is exact. The second iteration assembles and solves the same system again only because ngspice's rule never accepts a first iteration.
- **Reasoning.** ESpice proved the matrix bitwise unchanged at the second iteration on every step of three decks (over a million steps), and argued 1.37x if only the solve is skipped, 2x if the evaluation goes too. RSpice does it. In the core a device-free transient keeps its factor (K15) but still runs both iterations.
- **What it assumed.** That linear circuits matter. The 13 cases and the busy set have none, so nobody would notice. Extracted grids and package models are linear.
- **Lesson.** Read from ESpice's list as part of "one-solve linear tier, unsound", which was a different item; round 3's audit already corrected that confusion once.
- **What would improve or reopen it.** Publish the first solve when the circuit has no device batch; check the bytes against today's run. Exact, small. Kill if bytes differ.
- **Evidence.** In ESpice every step of three linear decks repeated an identical solve; est. 1.37 to 2x. Best number: 2x (argued). [06-open-issues, Order](../sources/espice/06-open-issues.md#order), [03-rspice, Mechanisms that transfer](../sources/espice/03-rspice.md#mechanisms-that-transfer). Code: missing; `src/solver/linear/cache.zig` is half of it.

### ES-C2 Confirming solve on the held factor: DISCARDED

- **What it is.** Judge "converged" with the previous iteration's factor.
- **Reasoning.** The last factor of a step is computed only to say "converged". A census over 15 decks found that the previous factor gives the same verdict with no wrong accept at half the tolerance, saving 25 to 50% of factors. Built, the corpus was clean only with a bound a millionth of the Newton tolerance, because a tiny error at the operating point is amplified by C/h at the first step. A bound of our own breaks the owner's rule, so it was deleted.
- **What it assumed.** Factors that take 30 to 86% of a run (thick circuits).
- **Lesson.** A census of verdicts was not evidence about results. The failing quantity was the published point, not the yes or no.
- **What would improve or reopen it.** First-order replay with a held factor meets the same amplification. Its tests must include the first step after the operating point.
- **Evidence.** Census: no wrong accept at half the tolerance on 15 decks, 25 to 50% of factors saved; the corpus still needed a bound of our own. Best number: 50% fewer factors (measured, ESpice). [02-baseline, The confirming iteration](../sources/espice/02-baseline.md#the-confirming-iteration), [README, Ranking](../sources/espice/README.md#ranking). Code: none.

### ES-C4 Bypass keyed on what the model reads: DISCARDED

- **What it is.** Leave fields out of the key that change without mattering.
- **Reasoning.** BSIM4's instance row changes every step through eleven latched fields, so a compare of bytes fails 65 to 97% of the time while the voltages moved in only 3 to 11%. The latches feed charges only, so they can leave a key for currents and slopes.
- **What it assumed.** An evaluation much dearer than its key.
- **Lesson.** The first iterate of a step is 25 to 50% of evaluations and was excluded by a rule for one old model. Ask which devices need a restriction, not which one might.
- **What would improve or reopen it.** Replay takes this over: key on voltages, take charges from the straight-line kernel, include the first iterate.
- **Evidence.** BSIM4 misses 65 to 97% on eleven latch fields that move every step. Best number: 0.2 to 14.9% hits on BSIM4 (measured, ESpice). [02-baseline, Why it misses](../sources/espice/02-baseline.md#why-it-misses), [06-open-issues, Incidental findings](../sources/espice/06-open-issues.md#incidental-findings). Code: see D-RM4.

### ES06-12 Stop a rung that repeats itself: DISCARDED

- **What it is.** End a homotopy rung when an iterate returns bit for bit.
- **Reasoning.** Four gmin rungs burned 100 iterations each on one deck. ESpice tried ending a rung on a repeated iterate and a smaller budget and rejected both by measurement; the reason is one line in its ranking table ("rejected"), with the detail in its page 13.
- **What would improve or reopen it.** See topic 03 for page 13's numbers. With better starts fewer lanes reach a ladder.
- **Evidence.** About 500 of 616 iterations were thrown away on one PSP103 deck; ESpice then rejected its rung stop and rung budget. Best number: no gain kept. [06-open-issues, Incidental findings](../sources/espice/06-open-issues.md#incidental-findings), [README, Ranking](../sources/espice/README.md#ranking). Code: none.

### RS-Acc0 Accept at the first iteration: DISCARDED

- **What it is.** RSpice evaluates at the new point, proves the residual and may stop at once.
- **Reasoning.** Accepting after one iteration needs a residual proof at the new point, so it saves only when the prediction was already right, at most 10% of steps in round 3's count, and it publishes another point than ngspice.
- **What it assumed.** ngspice's grid and iterates as the oracle.
- **What would improve or reopen it.** Replay makes the second iteration nearly free.
- **Evidence.** One-iterate accept fired on at most 10% of steps in round 3 and breaks ngspice's published point. Best number: at most 10% of steps. [03-rspice, Mechanisms that transfer](../sources/espice/03-rspice.md#mechanisms-that-transfer), [r3 audit, 5.4](../sources/r3/audit/AUDIT.md#54-dead-measured-and-reproduced-here-unless-marked). Code: none.

### RS-Volt Bound the voltage a device may move in a step: OPEN

- **What it is.** 0.4 V a step beside the truncation test.
- **Reasoning.** No reason recorded for or against. RSpice limits how far any device terminal moves in a step (0.4 V), which catches a gate that switches on and off inside one step. ngspice has no such rule.
- **What would improve or reopen it.** Only relevant to accuracy: `sram_100` shows ngspice itself 67 mV from the fine reference. Not for speed.
- **Evidence.** RSpice's rule; no source judges it. Best number: no number. [03-rspice, What RSpice is](../sources/espice/03-rspice.md#what-rspice-is). Code: none.

### RS-Grow Let the step grow four times on linear circuits: OPEN

- **What it is.** RSpice's growth limit for device-free decks.
- **Reasoning.** No reason recorded beyond "it moves the grid". On a linear circuit after an edge the step could reach its bound in half the doublings.
- **What would improve or reopen it.** Count steps on a linear post-layout deck with 2x and 4x at equal error. Kill under 1.1x.
- **Evidence.** Ngspice's is 2. Best number: no number. [03-rspice, Mechanisms that transfer](../sources/espice/03-rspice.md#mechanisms-that-transfer). Code: none.

### RQ-29 Junction start for resistance modes: TAKEN

- **What it is.** Ngspice's cold start for a BSIM4 with gate, body and source networks.
- **Reasoning.** With gate, body and source resistances on, all rungs fail from zero while ngspice converges plainly. The missing piece is ngspice's first iteration, which places each junction near conduction in place of at zero volts.
- **Lesson.** The cause was guessed when the gap was filed and stayed "one candidate" because the contract had no way to say it.
- **What would improve or reopen it.** Branch `vera` adds the start; the known gap turns red by itself when it works.
- **Evidence.** No rung reaches the point though the residual there is under 1e-19 A; branch `vera` adds the junction start. Best number: no number. [request 29](../../REQUESTS.md). Code: branch `vera`.

### RQ-38 Transient on a stiff supply mesh: OPEN

- **What it is.** BSIM4 cells on two RC meshes with a 10 fs time constant.
- **Reasoning.** Every mesh result in the project is an operating point. The one transient tried fails, probably because the trapezoid rings on a 10 fs mode, and the request has stayed open. So the class the torn solver and nested dissection were built for has no transient at all.
- **What it assumed.** The mesh's own capacitance of 20 fF a point at 0.5 ohm.
- **Lesson.** A failing case was parked as a request and the plan was then written from the cases that run.
- **What would improve or reopen it.** Run ngspice on the same deck first: if it completes, compare the step bounds attempt by attempt as SC1 did. If it fails too, the deck is wrong. Then use it for N2, tiles and dissection.
- **Evidence.** Fails after 405 iterations from 4 by 4 cells up; trapezoid ringing suspected, not checked. Best number: no number. [request 38](../../REQUESTS.md). Code: missing.

### R1-A4r Rate-aware acceptance for held factors: OPEN: re-judge

- **What it is.** With an exact factor each iteration squares the error, so a small last move means a tiny error. With a held factor the error only shrinks by a constant rho, and the true error is about rho / (1 - rho) times the last move.
- **Reasoning.** Round 1 proposed the test with the shared factor and measured the plain one accepting points 65 times further out (3.8e-4 V at worst on a toy). The core built the shared factor and kept the plain test, and no decision mentions the other half.
- **What it assumed.** That Newton's own test covers every path ("one acceptance function for every solver", W3). It covers exact factors.
- **Lesson.** The method was ported without its safety half.
- **What would improve or reopen it.** Same test for first-order replay, whose slopes are also held. It uses two moves the solver already has and no new constant. Check that no iteration count changes where the factor is fresh.
- **Evidence.** Under the plain test a held factor accepted points up to 65 times further from the root. Best number: median error 2.2e-6 V against 9.3e-11 V (toy). [round 1, A4](../sources/lead/RESEARCH-challengers.md#a4-shared-factor-ensemble-newton). Code: `operating_point.Batch.chord`.

### R2-B5m Current balance as the wake rule for multirate: OPEN

- **What it is.** Wake a quiet part when its interpolant no longer balances its boundary.
- **Reasoning.** Multirate failed because a sleeping part did not notice its neighbour. The proposal: hold the sleeping part by its interpolant and check at every fast step whether its boundary currents still balance; if not, wake it. It uses the current tolerance and no hop counts. The defect kernel is built for B5; nobody connected the two.
- **What it assumed.** Round 3 later measured LTE-only multirate dead (15 to 80 times the error) and a stamp ledger with gains of 0.5 to 2.5x in evaluations once a rail is shared.
- **What would improve or reopen it.** Replay takes most of multirate's gain (skipped evaluations) without its risk. Reopen only if, after replay, factor and solve of quiet parts dominate a large circuit.
- **Evidence.** "proposed, not prototyped"; aimed at the RC ladder that stopped multirate. Best number: no number. [round 2, B5](../sources/lead/RESEARCH-challengers-v2.md#b5-one-step-machine-with-dense-output-a-cost-rule-for-the-integrator-events-located-on-the-interpolant-a-defect-audit-fuses-a9-a10-event-prediction). Code: `src/solver/integrate/defect.zig` has the defect.

### R2-B5c Integrator chosen by cost: OPEN: re-judge

- **What it is.** TR-BDF2 when a step's fixed work exceeds 4 to 6 iterations.
- **Reasoning.** TR-BDF2 saves steps and costs iterations; it wins when a step's fixed work is worth more than 4 to 6 iterations. The rule exists in code and the planner replaced it by "are there digital blocks".
- **What it assumed.** Iterations at 1 us a device. With kernels, lanes and replay the iteration shrinks by about ten and a step's fixed work by less.
- **What would improve or reopen it.** Feed `choose` the measured cost of a step and an iteration after PLAN step 2. See D-T10 for the experiment.
- **Evidence.** `choose` is written; the planner reads only the digital share. Best number: 4.1 to 6.3 iterations (prototype). [round 2, B5](../sources/lead/RESEARCH-challengers-v2.md#b5-one-step-machine-with-dense-output-a-cost-rule-for-the-integrator-events-located-on-the-interpolant-a-defect-audit-fuses-a9-a10-event-prediction), [DECISIONS T10](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2). Code: `step_machine.choose`.
