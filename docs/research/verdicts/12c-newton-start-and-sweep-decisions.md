# Verdicts: the builders' choices in Newton, starts and sweeps

### D-C2 NIiter's floor of 100 iterations: pointer to dec-C2

**Settled 2026-12-22.** One idea, one verdict: [dec-C2](03-operating-point-and-newton.md#dec-c2-ngspices-floor-of-100-iterations-a-rung-discarded). Below is this lane's reading, kept for its numbers. Its ledger row said: status closed: argued; a rung that needs 51 to 100 iterations fails here and passes there; counted among the reasons the core needs 50 iterations where ngspice needs 26 on the mesh; best number no isolated number.

- **What it is.** Ngspice raises any limit under 100 to 100, so its ladder rungs run on where ours stop at 50.
- **Reasoning.** ngspice raises any iteration limit under 100 to 100 inside its solver, so each rung of its ladder may run 100 iterations. Ours stops at `itl2` (50) and backs off. The floor was left out because "the rules of `cktop.c` do not see it".
- **What it assumed.** That the difference is rare. The fidelity audit later listed it among the reasons for more iterations on hard points, and the plan now asks for every rung of ngspice's ladder.
- **Lesson.** The number was refused as unprincipled, yet it is the reference's behaviour, and matching the reference was the oracle.
- **What would improve or reopen it.** Make it an option, run the busy operating points both ways, take the fewer iterations. Kill if no case uses 51 to 100.
- **Evidence.** A rung that needs 51 to 100 iterations fails here and passes there; counted among the reasons the core needs 50 iterations where ngspice needs 26 on the mesh. Best number: no isolated number. [DECISIONS C2](../../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1), [DECISIONS L4](../../DECISIONS.md#the-slice). Code: `src/solver/nonlinear/continuation.zig`.

### D-C3 `new_gmin` stepping: pointer to dec-C3

**Settled 2026-12-22.** One idea, one verdict: [dec-C3](03-operating-point-and-newton.md#dec-c3-two-missing-rungs-device-gmin-and-an-operating-point-by-transient-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status planned; left out because no hand-written model read gmin; the production models do; best number no number.

- **What it is.** Step the device models' own gmin after dynamic gmin fails.
- **Reasoning.** After its first gmin method fails ngspice steps the models' own `gmin`. It was left out because no hand-written model read `gmin`. The production models do read it, so the reason has gone.
- **What would improve or reopen it.** PLAN step 5, with `gmin` reaching the kernel as a parameter.
- **Evidence.** Left out because no hand-written model read gmin; the production models do. Best number: no number. [DECISIONS C3](../../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1). Code: missing.

### D-C3o OPtran: TAKEN

**2026-12-22, campaign.** **It is needed, and ngspice 45.2 runs it by default** (`init.c` sets step 100 ns, end 10 us); the note that ngspice runs it only on request is wrong. A gate touched by nothing, or a node between capacitors, is singular to both gmin ladders and to source stepping, and only this rung solves it ([D-K6c](12d-ordering-and-factor-decisions.md)). Built as a capacitor at every node and implicit steps that grow while they converge. As a default it lost its kill line: none of the harness's own 31 circuits needs it, it takes 1,107 iterations against 952 on PSP103 without a clamp, and past a fold, started from the last point, it is dearer than the ladder (517 against 343) and lands on another branch in 34 of 48 sweeps of a Schmitt trigger. **A result that this rung found past a fold must be reported as such, by the rung's name:** only 14 of the 48 sweeps ended on the right branch at both folds, where every other rung did 48. It fails one of ten diode circuits that the ladder solves, and beats the ladder on three (201, 235 and 306 against 307, 342 and 435). It stays for completeness, as ngspice has it: last, off the common path, from zero. On a card it is the same rung for a lane that failed the others; no lane here did. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Reach the operating point by a pseudo-transient.
- **Reasoning.** Ramp the sources in time and let the circuit settle. It needed the transient loop, which did not exist then and does now. ngspice runs it only on request.
- **What would improve or reopen it.** PLAN step 5. First find a circuit where both ladders fail; C9 found none among the five toy models.
- **Evidence.** Ngspice runs it only on request; no lane has a rung after source stepping. Best number: no number. [DECISIONS C3](../../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1). Code: missing; PLAN 5.

### D-C5 Nodesets held in O(nodesets): TAKEN

- **What it is.** Two entries a nodeset instead of a walk over every node.
- **Reasoning.** A nodeset is a large conductance to the wanted voltage on that node alone. ngspice instead searches every node for every nodeset at every load, 37 of 39 s on one SRAM.
- **What would improve or reopen it.** ngspice also holds nodesets in the first solve of each stepping method; the core does not. Untested on a circuit whose plain Newton fails.
- **Evidence.** Ngspice's `ZeroNoncurRow` took 37 of 39 s of one SRAM operating point (round 4). Best number: 37 of 39 s removed (measured on ngspice). [DECISIONS C5](../../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1). Code: `src/solver/nonlinear/homotopy.zig`.

### D-C6 MOS limiting as `mos1load.c`: pointer to dec-C6

**Settled 2026-12-22.** One idea, one verdict: [dec-C6](03-operating-point-and-newton.md#dec-c6-mos-limiting-fetlim-limvds-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status built; plain Newton settles chains to 140 stages instead of about 10; best number 99 iterations at 138 stages (core).

- **What it is.** `DEVfetlim` and `DEVlimvds` through the limit hook.
- **Reasoning.** `DEVfetlim` and `DEVlimvds` as in `mos1load.c`, applied to the device's own voltages. Chains settle to about 140 stages in place of 10.
- **What would improve or reopen it.** None.
- **Evidence.** Plain Newton settles chains to 140 stages instead of about 10. Best number: 99 iterations at 138 stages (core). [DECISIONS C6](../../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1), [DECISIONS B1](../../DECISIONS.md#the-bench). Code: `src/device/kernel/limit.zig`.

### D-C10 Save the ladder's rung state lazily: DISCARDED

- **What it is.** Allocate the saved-unknowns plane at a lane's first rung.
- **Reasoning.** The ladder's saved point is one more array of every unknown in every lane, allocated even when plain Newton settles. Marked as a shortcut.
- **What would improve or reopen it.** Only for ensembles that fill memory. Four lines to fix; do it when an ensemble's memory is measured.
- **Evidence.** One plane a batch is kept from the start. Best number: no number. [DECISIONS C10](../../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1). Code: `src/analysis/operating_point/root.zig`.

**2026-12-22, campaign (machine).** Discard. One plane of unknowns beside 19 a transistor: 2.6% of the memory (count). Processor: closed, counted: 2.6% of an ensemble's planes at half an unknown a transistor. Card: closed, counted: the same 2.6%. [report](../../../research/campaign/machine/REPORT.md)

### D-SC4 Accept an iteration that only `fetlim` or `limvds` moved: DISCARDED

**2026-12-22, campaign.** The core refuses an iterate in which any device was limited; ngspice refuses only a limited junction. Run the core's way on ngspice's loop, six transients of 1,000 transistors, six of 100, twelve operating points and two sweeps take the same iterations and give the same bits. So the stricter rule is free and following ngspice saves nothing. The core's 3 in 355 and 5 in 1,185 must come from another difference. [report](../../../research/campaign/iterations/REPORT.md).

**2026-12-22, campaign, both paths.** On a card: closed, counted: 3 iterations in 355 and 5 in 1,185 are the same share of the rounds there, under 1%.

- **What it is.** Ngspice's rule; the core refuses it.
- **Reasoning.** ngspice accepts an iteration in which a MOS gate or drain voltage was limited and only refuses when a junction was. The core refuses both, since the device was not evaluated at the point that would be accepted. It costs at most 3 iterations in 355 and 5 in 1,185.
- **What it assumed.** An iteration's cost is all that is at stake. Fine.
- **What would improve or reopen it.** One extra iteration of `ring_10k` is unexplained; it is one in thousands.
- **Evidence.** The device was not evaluated at the point accepted. Best number: costs at most 3 in 355 and 5 in 1,185 (core). [DECISIONS SC4](../../DECISIONS.md#step-control-on-the-devices-charges-plan-step-0). Code: `src/solver/nonlinear/newton.zig`.

### D-SS5 Cold lanes for a sweep: DISCARDED

**2026-12-22, campaign, both paths.** Open on a card, run B. Points from zero are one launch of independent lanes and their rounds are those of the slowest point, where warm points wait for each other. The rival is every point started by its own wave order, also independent and 2 to 4 evaluations in place of 9.0. Count first, without a card: the most iterations any cold point of `dc_sweep_1024` takes against the levels of its wave order.

- **What it is.** Every point from zero, so points batch.
- **Reasoning.** Every point from zero as a lane of one batch gives independence and full vectors, at 2.6 to 4.3 times the evaluations. BSIM4 did not run in vectors at all, so the lanes bought nothing and sweeps ran at 0.10 to 0.21x ngspice.
- **What it assumed.** Vectorised evaluation, which did not exist. It does now, 8 wide.
- **Lesson.** An independence argument was used to justify more work before the hardware part that pays for it was built.
- **What would improve or reopen it.** With 8-wide kernels a cold lane costs about 9/8 evaluation-times and a warm point 2 to 4 of a device-parallel kernel. On chips with cheap lanes, cards above all, the cold form may win again. Re-time after PLAN 1A.
- **Evidence.** 0.10 to 0.21x ngspice; replaced by warm segments of 32 points (PA2, undocumented), a `reference` contract keeps it. Best number: 9.0 evaluations a transistor a point against ngspice's 2.1 to 3.5 (core). [DECISIONS SS5](../../DECISIONS.md#the-small-signal-analyses-plan-phase-3), [DECISIONS ST8](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3). Code: `src/analysis/dc.zig`.

### D-RM5 DC graph from two probes: TAKEN

- **What it is.** Find who drives whom without a contract entry.
- **Reasoning.** The contract cannot say that a gate draws no current, so the graph is read off two evaluations at made-up voltages. At all-zero volts every gate edge vanished, so the probe points are hashed values.
- **What it assumed.** Two extra evaluations were 40% of the wave start's five. With the contract's DC pattern they are free.
- **What would improve or reopen it.** Branch `vera` adds the pattern. Until then an edge that is zero at both points can be missed; Newton corrects it.
- **Evidence.** Costs two evaluations an instance; the contract's DC pattern would cost none and miss no edge. Best number: 2 evaluations an instance (core). [DECISIONS RM5](../../DECISIONS.md#the-remaining-items-plan-phase-7). Code: `src/analysis/operating_point/waves.zig`; branch `vera`.

### D-RM6 Wave-order start (P4): TAKEN

- **What it is.** Solve strongly connected components in signal order, then Newton.
- **Reasoning.** Solve blocks in signal order, each with its inputs known, then check with ordinary Newton. 2.7 to 9.7x on BSIM4. It costs host work per unknown, so on cheap square-law models it loses up to 11x; the rule asks for 64 outputs a device.
- **What it assumed.** 64 outputs was a stand-in for "dear". Kernels cut both outputs and cost, so the stand-in broke; branch `vera` counts the model's outputs again, which keeps the choice but not the reason.
- **What would improve or reopen it.** Re-time the break-even at 76 ns. If a wave costs more than it saves, prefer the memo (D-ST5), which evaluates 20 devices in place of 300. Waves are also independent inside a level: nobody has run one level's blocks on several cores.
- **Evidence.** Admitted at 64 outputs an instance; loses up to 11x on square-law models. Best number: 2.7 to 9.7x wall on BSIM4 (core); loses on the busy samplers, 22 iterations to 23. [DECISIONS RM6](../../DECISIONS.md#the-remaining-items-plan-phase-7). Code: `src/analysis/operating_point/waves.zig`.

### D-ST1 Torn supply start: pointer to r5t-R2

**Settled 2026-12-22.** One idea, one verdict: [r5t-R2](03-operating-point-and-newton.md#r5t-r2-torn-rail-start-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status built; answers within 0.52 of ngspice's bound with 0 to 341 mV of drop; best number 2 iterations on `op_mesh_1k` against 26 (core).

- **What it is.** Each node of a resistive net takes its nearest source's voltage.
- **Reasoning.** On a resistive supply every stage's current moves every other stage's supply, so the graph is one block and the wave start had nothing to order. Giving each node of the net its nearest source's voltage cuts the graph; Newton then corrects the drop. A node is held only while the net outweighs everything else on its row, so no number is needed. 2 iterations against ngspice's 26.
- **Lesson.** The mesh case had been attacked through the factor (11.5 ms each, 50 of them). The start removed 24 of 26 factors. Look at the count before the cost.
- **What would improve or reopen it.** None.
- **Evidence.** Answers within 0.52 of ngspice's bound with 0 to 341 mV of drop. Best number: 2 iterations on `op_mesh_1k` against 26 (core). [DECISIONS ST1](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3), [DECISIONS ST2](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3). Code: `src/analysis/operating_point/supplies.zig`.

### D-ST4 Early sign that a torn start is wrong: TAKEN

**2026-12-22, campaign.** Two halves. **The early sign loses:** giving up at a third move of over half the second takes 2,088 iterations over 24 guesses where the present rule, after ten, takes 1,674 (574 against 520 with the clamp); it throws away starts that were about to converge. **The solved rail wins where the feed is open loop:** the follower alone takes 11 iterations and gives 1.2502 V; the loaded chain of 2, 10 or 36 gates then needs 2, so 13 against 13, 99 and 57 from zero (11, 19 and 48 with the clamp). Behind an amplifier and pass transistor it does not: with the clamp 22 to 46 iterations, and 11 for the regulator itself, against 12 to 36. On a card the counts are a lane's rounds; the feed is one more small block in front. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Give up at a third update that does not contract, instead of after 10 iterations.
- **Reasoning.** Where no ideal source reaches the net (a regulator, an inductor, a current sink), the guess is wrong or refused, and the lane loses up to 10 iterations before it starts again. The loss is bounded and was accepted.
- **What it assumed.** Ideal supplies in the bench. Real blocks sit behind regulators.
- **What would improve or reopen it.** Two cheap ideas, both untested: stop when the third step is no smaller than half the second; or give the net the regulator's own solved output, since the regulator is a small block that can be solved first. Kill if the 6 by 6 follower grid still costs more than the start from zero.
- **Evidence.** "was not looked for"; a loaded regulated rail loses 10 iterations. Best number: 15 and 25 iterations against 14 and 8 on a follower-fed grid (core). [DECISIONS ST4](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3). Code: `src/analysis/operating_point/root.zig`.

### D-ST5 Memo of solved stages: TAKEN

- **What it is.** Equal components copy an earlier solution.
- **Reasoning.** Identical stages with equal inputs have equal solutions, so the solution is copied and used as a start only. A wrong match costs iterations, never the answer. 300 evaluations became 20 in the prototype.
- **What would improve or reopen it.** Being merged. The same memo is untested for transients, where equal gates switch at different times.
- **Evidence.** Hashed equations; used as a start only. Best number: 300 evaluations to 20 (prototype). [DECISIONS ST5](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3). Code: branch `start`; PLAN 3.

**2026-12-22, campaign.** See [r5s-S4](03-operating-point-and-newton.md#r5s-s4-memo-of-solved-stages-taken): one idea. On `main` since the merge of `start`. The transient's form of it is r3-dedup. [report](../../../research/campaign/evaluations/REPORT.md).

### D-ST7 Pattern without capacitors for static sessions: pointer to dec-ST7

**Settled 2026-12-22.** One idea, one verdict: [dec-ST7](02b-assembly-and-reductions.md#dec-st7-a-pattern-without-capacitors-where-nothing-needs-them-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status building; a session that also has a transient gains nothing; best number mesh 695 to 216 ms (prototype).

- **What it is.** `op` and `dc` alone drop C and q.
- **Reasoning.** At rest a capacitor carries nothing, but its slots fill the factor. Sessions of `op` and `dc` alone build a pattern without them (mesh 695 to 216 ms in the prototype).
- **What would improve or reopen it.** None.
- **Evidence.** A session that also has a transient gains nothing. Best number: mesh 695 to 216 ms (prototype). [DECISIONS ST7](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3). Code: branch `start`; PLAN 3.

### D-ST7b Both patterns in every session: OPEN: re-judge

**2026-12-22, campaign, both paths.** On a card: cannot exist there: the operating point before a transient is the host's.

- **What it is.** The operating point before a transient also solves without capacitors.
- **Reasoning.** Refused because a second symbolic step costs 10 to 12 ms on the mesh and the operating point before a transient now takes 2 iterations.
- **What it assumed.** 2 iterations holds with ideal supplies only.
- **What would improve or reopen it.** Decide by counts: build the static pattern when its saved pairs times expected iterations exceed its own cost, the rule of OR3. Kill if no busy case takes over 10 iterations.
- **Evidence.** A second symbolic step, 10 to 12 ms on the mesh. Best number: no number. [DECISIONS ST7](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3). Code: missing.

### D-ST8 Warm sweep points with no slope: DISCARDED

**2026-12-22, campaign.** The start at the last point itself against ngspice's line through the last two, same Newton: 0.48 more iterations a point at 64 points and 0.08 at 1,024. Answers stay within 0.76 and 0.99 of the tolerance. Keep the slope; the core's own figure of 0.02 iterations a point was for its dense case. [report](../../../research/campaign/iterations/REPORT.md).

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

**2026-12-23.** Reopened for the operating point. The rule says when Newton has stopped moving, not that it has arrived: at 330 kV it lets 330 V pass, and a 5 V circuit was `complete` there. The point that ends a climb now has to balance its currents as well: [C12-balance](03-operating-point-and-newton.md#c12-balance-balance-of-currents-at-an-accepted-operating-point-taken). In a transient the rule stands alone.

### D-L5 Two value planes: TAKEN

- **What it is.** Linear elements stamped once a step size, devices every iteration.
- **Reasoning.** Resistors and capacitors do not change between iterations, so they are stamped once a step size. ngspice restamps them every iteration, 21 to 29% of its time on thin extracted decks.
- **What would improve or reopen it.** None.
- **Evidence.** Ngspice restamps extracted R and C: 21 to 29% of thin post-layout runs (r4). Best number: 21 to 29% of wall removed (measured on ngspice). [DECISIONS L5](../../DECISIONS.md#the-slice), [DECISIONS T4](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2). Code: `src/device/technique/charge_flux_mna.zig`.

### D-L3 Limiting inside the device stage: TAKEN

- **What it is.** Evaluate at the limited point, carry the current back along its own slope.
- **Reasoning.** A limiter moves one device's own copy of its voltages; the current is then carried back along the device's slope. Limiting the shared iterate would let two devices on one node pull against each other.
- **What would improve or reopen it.** None.
- **Evidence.** Limiting the shared iterate would make two devices on a node fight. Best number: no number. [DECISIONS L3](../../DECISIONS.md#the-slice). Code: `src/device/kernel/limit.zig`.

### D-PA2 Warm sweep segments: TAKEN

- **What it is.** Points in segments, each point started from the one before, segments across workers.
- **Reasoning.** Sweep points are not independent when each starts from the last, so the sweep is cut into segments, each on one worker, and the cut depends on the sweep alone. Its first form ran segments in lockstep lanes, which wasted evaluations on lanes that had finished.
- **What would improve or reopen it.** This is the pattern for making dependent work independent: pay a cold start a segment. Branch `start` shortens segments to 4 points where the wave start makes a cold point cheap.
- **Evidence.** Commits 88b25c7 and e8cf969; decision never written. Best number: warm point 2 to 4 evaluations a transistor against 9 cold (core comment). [DECISIONS SS5](../../DECISIONS.md#the-small-signal-analyses-plan-phase-3), [DECISIONS ST8](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3), [DECISIONS ST9](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3). Code: `src/analysis/dc.zig`.

### D-ST6 DC graph shared by a sweep's segments: TAKEN

- **What it is.** Built once a topology, used many times.
- **Reasoning.** The graph belongs to the topology, the start to a point. Sharing it exposed cells nobody had written.
- **Lesson.** Debug's fill pattern reads as 1e-103 and hid the bug; an allocator that fills with NaN showed it.
- **What would improve or reopen it.** None.
- **Evidence.** A stage never probed read unwritten memory until it was zeroed. Best number: no number. [DECISIONS ST6](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3). Code: branch `start`.

**2026-12-22, campaign (machine).** Take. Unchanged. [report](../../../research/campaign/machine/REPORT.md)

### D-L7 Internal nodes of a model judged as nodes: TAKEN

**2026-12-23, core.** Taken with HF12, which needed the same declaration for the held factor. The operating points below did not move, but transients do: `logic_10k` with `rdsmod=1` takes 294 iterations for 313 and `logic_1k` 1,275 for 1,304, ngspice's own counts on both, at its error. VerA had written the kind of each unknown all along (`u_kinds`).

**2026-12-22, campaign.** Both floors run in the operating-point harness. PSP103 has one internal node a device and BSIM4 with `rgatemod`, `rbodymod`, `rdsmod` and `rgeomod` six: judged as nodes or as currents the counts are 952 and 952, 77 and 78. **The floor is not what fails there.** It also moves the suspicion about `bsim4_resistance_modes`: ngspice's Newton from zero volts, without a junction start, solves chains of 1 to 20 such stages in 7 to 31 iterations with either floor. The wrong declaration stays wrong; it costs nothing measured. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Newton accepts an unknown when it moved by less than reltol times its size plus a floor: 1 uV for a voltage, 1 pA for a current. The contract cannot say whether a model's internal unknown is a node or a current, so the core takes all of them for currents.
- **Reasoning.** That was exact for the first models, whose only internal unknown is a coil's current. BSIM4 with gate, body and source resistances has internal nodes. Their floor is then 1e-12 volts. A body node resting near 0 V has almost no relative allowance, so rounding noise alone can keep it from passing. The ladder's gmin is also loaded only on rows marked as voltages, so those nodes get no help from it.
- **What it assumed.** Models without internal nodes: the default BSIM4 card collapses all of them.
- **Lesson.** The request (13) was filed as a missing declaration with "would be wrong for an internal node" in it. The known gap where exactly such nodes fail (request 29) was filed later by someone else and names another cause.
- **What the gap showed.** `bsim4_resistance_modes` closed without this change ([DECISIONS SC6](../../DECISIONS.md)), so those rows were not what failed. The strict floor may still cost iterations.
- **What would improve or reopen it.** Ten lines: mark an internal unknown as a voltage when the layout record says so (VerA knows each unknown's nature), count the iterations of `bsim4_inverter_modes` (`tests/models.zig`). Kill if the count does not fall. This is an inference from reading the code; it was not run.
- **Evidence.** In code every unknown past the circuit's own nodes is taken for a current: its floor is `abstol`, 1e-12, on a voltage, and gmin stepping skips its row. Best number: floor 1e6 times too strict near 0 V (read from the code, main and `vera`). [DECISIONS L7](../../DECISIONS.md#the-slice), [request 13](../../REQUESTS.md). Code: `src/device/technique/charge_flux_mna.zig` line 248.

### ES06-12 Stop a rung that repeats itself: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, measured: as ES-rung, a rule of the ladder, rejected on its counts.

- **What it is.** End a homotopy rung when an iterate returns bit for bit.
- **Reasoning.** Four gmin rungs burned 100 iterations each on one deck. ESpice tried ending a rung on a repeated iterate and a smaller budget and rejected both by measurement; the reason is one line in its ranking table ("rejected"), with the detail in its page 13.
- **What would improve or reopen it.** See topic 03 for page 13's numbers. With better starts fewer lanes reach a ladder.
- **Evidence.** About 500 of 616 iterations were thrown away on one PSP103 deck; ESpice then rejected its rung stop and rung budget. Best number: no gain kept. [06-open-issues, Incidental findings](../sources/espice/06-open-issues.md#incidental-findings), [ESpice index, Ranking](../sources/espice/README.md#ranking). Code: none.

### RQ-29 Junction start for resistance modes: TAKEN

**2026-12-22, campaign.** The same idea as [fid-seed](03-operating-point-and-newton.md#fid-seed-junction-start-taken), counted there: Newton from zero volts against ngspice's junction start takes 26 and 30 iterations on a chain, 140 and 39 on a mesh, 77 and 55 on a ring; 1.23x fewer with the start in the mean of six. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Ngspice's cold start for a BSIM4 with gate, body and source networks.
- **Reasoning.** With gate, body and source resistances on, all rungs fail from zero while ngspice converges plainly. The missing piece is ngspice's first iteration, which places each junction near conduction in place of at zero volts.
- **Lesson.** The cause was guessed when the gap was filed and stayed "one candidate" because the contract had no way to say it.
- **What it was.** Not the start. The gap closed on 2026-12-22 without one: limiting wrote the bulk as another node plus the voltage between them, one rounding off, and the core refused the iterate for ever ([DECISIONS SC6](../../DECISIONS.md)). A device whose nodes no source holds always hit it.
- **What would improve or reopen it.** Branch `vera` adds the start. It must now earn its place in iterations, not by closing this gap.
- **Evidence.** No rung reaches the point though the residual there is under 1e-19 A; branch `vera` adds the junction start. Best number: no number. [request 29](../../REQUESTS.md). Code: branch `vera`.

### R1-A4r Rate-aware acceptance for held factors: DISCARDED

**2026-12-22, campaign.** Prototyped on the chord of `r5t-C8`, accepting only where rate / (1 - rate) of the last update is in tolerance: over the limit on 14 of 20 cases at a rate of 0.1, 15 at 0.03, 14 at 0.01, for 8.1, 6.2 and 5.0x fewer factors and 1.33 to 1.43x more solves. **The guard is right and the thing it guards is not worth guarding.** Where a rate does decide well is relaxation: `ci-relax` accepts a sweep by it, and without it a mesh that crept passed for settled. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** With an exact factor each iteration squares the error, so a small last move means a tiny error. With a held factor the error only shrinks by a constant rho, and the true error is about rho / (1 - rho) times the last move.
- **Reasoning.** Round 1 proposed the test with the shared factor and measured the plain one accepting points 65 times further out (3.8e-4 V at worst on a toy). The core built the shared factor and kept the plain test, and no decision mentions the other half.
- **What it assumed.** That Newton's own test covers every path ("one acceptance function for every solver", W3). It covers exact factors.
- **Lesson.** The method was ported without its safety half.
- **What would improve or reopen it.** Same test for first-order replay, whose slopes are also held. It uses two moves the solver already has and no new constant. Check that no iteration count changes where the factor is fresh.
- **Evidence.** Under the plain test a held factor accepted points up to 65 times further from the root. Best number: median error 2.2e-6 V against 9.3e-11 V (toy). [round 1, A4](../sources/lead/RESEARCH-challengers.md#a4-shared-factor-ensemble-newton). Code: `operating_point.Batch.chord`.

### D-L8 Junction start (ngspice's first iteration): TAKEN

**2026-12-22, campaign.** The same idea as [fid-seed](03-operating-point-and-newton.md#fid-seed-junction-start-taken), counted there: Newton from zero volts against ngspice's junction start takes 26 and 30 iterations on a chain, 140 and 39 on a mesh, 77 and 55 on a ring; 1.23x fewer with the start in the mean of six. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Place every junction and gate near conduction before the first solve instead of at zero volts.
- **Reasoning.** Newton from zero volts turns every transistor off, then all on, and the chain repairs itself a stage and a half an iteration. ngspice's first iteration ignores the node voltages and evaluates each device at its threshold, so every stage starts with gain. On a 200-stage MOS1 chain that is 8 iterations against 298. The core left it out because the device contract had no way to ask a model for its starting voltages.
- **What it assumed.** The wave start covers chains, so the gap stopped hurting there. It still hurts where the wave start is refused or wrong: samplers, regulated rails, resistance networks.
- **Lesson.** A 37-fold difference stood in the bench text ("ngspice settles the same chain in 8 iterations") through seven phases. It was a remark and not an item.
- **What would improve or reopen it.** Being merged. Then rerun the starts table: ladder with junction start against the wave start on every busy case.
- **Evidence.** Ngspice settles a 200-stage MOS1 chain in 8 iterations this way where the core took 298. Best number: 8 against 298 (measured, both simulators). [DECISIONS L8](../../DECISIONS.md#the-slice), [BENCH, 4.4](../../BENCH.md#44-the-cold-operating-point-of-a-deep-chain-climbs-the-ladder). Code: branch `vera`; PLAN interface rule.

### ST12-seams A sweep's segments joined only where both sides of a seam agree: TAKEN

- **What it is.** ESpice cuts a sweep as we do, but each segment past the first also solves the last points of the one before, and a seam whose two solves are not one solution sends the whole sweep back to run in order. Ours solves one point more a segment, and runs again only the segments behind a seam that parts.
- **Why it is needed.** Where a circuit has two solutions, the way there picks one. A cold start picks none: from the wave order it lands on the unstable solution between them, which balances its currents, so no other check of ours sees it.
- **Measured.** Off ngspice 47's own sweep before: 83 of 401 points of `schmitt_sweep` each way, 1,222 of 2,001 of `schmitfast` by up to 5 V. After: none. Sweeps without hysteresis keep every byte.
- **The price.** 1.23 of the time on 64 points in 16 segments, 1.05 to 1.07 on 1,024.
- **Lesson.** `schmitfast` was called complete for as long as it was in our tables; it was found by comparing values, not states.
- **Improve or reopen.** Longer segments on short sweeps.
- **Where:** `src/analysis/dc.zig`.

### small-iteration Less work around the evaluation at a sweep's next point: TAKEN

- **What it is.** From the second point of a warm sweep the offset alone is stamped again, a sweep's tables are sorted for its whole length, and an accepted point is first asked by a short look before the whole sheet of its currents.
- **Taken, 2026-12-25** (DECISIONS SI1), with two of its four lines missed: half the cycles beside the evaluation was asked and a sixth to a quarter came, for 29 lines of code where none were allowed. Small sweeps take 13 to 22% fewer instructions, no row of 132 takes more than 1.0005.
- **Lesson.** The short way rested on what the first stamp left behind, and a `.nodeset` could spoil that. No sweep showed it, for the check of the seams repaired the answer; a test of one batch did.

### always-sorted The assembly's tables sorted in every session: DISCARDED

- **What it is.** One form of the pull maps instead of two, and no rule to choose between them.
- **Out, 2026-12-25.** 18 of 132 rows take 0.6 to 4.4% more instructions, all of them operating points or small-signal runs of few iterations, where the sorting is not repaid.
- **What it showed.** `ecl_chain_1k.op` takes 0.674: the rule expects 11 iterations of an operating point, and one that climbs the ladder takes 1,274. The iterations and pivots are the same; the pass that sums the cells takes 0.46 G instructions for 1.79.

### small-lanes The pieces of a sweep as lanes of one batch: OPEN

- **What it is.** Four or eight pieces of a `.dc` iterate in step, one factor pattern, one evaluation in lanes over the points where a small circuit has too few devices to fill them.
- **Why it could work.** On `bandgap.dc` 73% of the instructions are beside the models, and most of those are the same for one lane and for four.
- **What is against it.** Newton's lanes wait for the slowest point; a hysteresis puts neighbours on two branches, and the seams must be checked as now ([ST12-seams](#st12-seams-a-sweeps-segments-joined-only-where-both-sides-of-a-seam-agree-taken)). Five circuits of the 88 are small sweeps, and [small-flat](02b-assembly-and-reductions.md#small-flat-one-circuits-iteration-as-one-flat-list-taken-planned-under-32-unknowns-its-line-missed-at-32-and-37) takes the same frames away for all analyses. So count first: the iterations of each point of a sweep give the loss, without any code.
- **`.step` and Monte Carlo.** Each point builds its circuit anew; lanes there want a batch whose cards differ by lane, which is another and larger work.
- **Evidence.** [small](../../../research/small/README.md). Guessed, not measured.
