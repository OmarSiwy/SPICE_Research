# Verdicts: the operating point, sweeps, and Newton's iteration

Topic file: [03-operating-point-and-newton.md](../03-operating-point-and-newton.md).

### r3-P4 Wave-order start: TAKEN

- **What it is.** Solve the DC circuit component by component in signal-flow order, then run ordinary Newton from that point under the unchanged acceptance test. Build the graph of which node's current depends on which voltage (gate to drain and source; drain and source both ways; resistors both ways). Contract strongly connected components, level the rest, and solve level by level, each component by its own small Newton with everything upstream final. The core reads the graph from the nonzeros of the Jacobian at two probe points and matches equations to unknowns first, so rails tear without a list.
- **Reasoning.** Plain Newton dies on a chain because the first linear solve overflows: each stage has gain near 30, so the update grows geometrically with depth, and no limiter that acts after the solve can help. In wave order each device is evaluated only in its own level, so the count does not depend on depth. In the core: 2 Newton iterations on chains of 100 to 10,000 transistors where ngspice takes 30, 101 and 412.
- **Assumed; does it still hold?** Holds, and it is why the core wins its largest operating points. The round-3 comparison flattered it: its MOS limiting was a simplified port, and on five of nine toys a plain clamp was as good. On the busy set it wins on rings, logic and SRAM (2 to 9 iterations against 8 to 42) and loses on the samplers (23 against 22, 31 evaluations a transistor against 22), whose point does not settle within `itl4`.
- **Lesson.** The idea is 40 years old (Wei 1982; also the sorting step of [cF07](02a-formulations.md#cf07-acausal-equations-sorted-before-simulation-taken)). It waited in the "candidate, low confidence" column until it was run on real decks.
- **Improve or reopen.** An early sign that a start is bad (a third update that does not contract), so the samplers and regulated rails stop paying `itl4` iterations. The same order applied to a window in time is [r5w-order](04b-parallel-in-time.md#r5w-order-wave-order-in-time-taken).
- **Evidence.** measured in core. [r3 prelayout P4. SCC](../sources/r3/prelayout/REPORT.md#p4-scc-wave-initialiser); [DECISIONS RM5](../../DECISIONS.md#the-remaining-items-plan-phase-7); [DECISIONS RM6](../../DECISIONS.md#the-remaining-items-plan-phase-7); [vs-ngspice 7.](../../../research/vs-ngspice/REPORT.md#7-the-busy-set-before-the-round-5-work-logsstep0). Code: `src/analysis/operating_point/waves.zig`, `src/solver/nonlinear/wave_order.zig`; test `tests/wave_order.zig`; example `wave_order_start.py`.

### r5t-R2 Torn-rail start: TAKEN

- **What it is.** Before the wave order, give every node of a resistive supply net the voltage of its nearest source by resistance and take it out of the graph.
- **Reasoning.** On a resistive supply mesh every stage reads every other's current, so the graph is one component and the wave order had nothing to solve. With the rails held the mesh takes 2 iterations against ngspice's 26 (1,495 at 341 mV of drop). The first form contracted a net only if it held one source value, which fails on any rail with a bleed path to the other; the check found it and the rule became "nearest by resistance". A node is held only while its conductance to neighbours held at the same source outweighs everything else on its row, which needs no number.
- **Assumed; does it still hold?** Holds for ideal supplies. Behind a regulator it costs: a loaded rail no ideal source reaches is put at the wrong side, and Newton loses 10 iterations before the ladder takes over (8 to 25 on a follower, 12 to 22 on a current sink).
- **Lesson.** One start did what a faster factor, its threading and a second pattern were planned to do (the check: "R2 makes S4, S5 and most of R4 unnecessary for this case"). Ask for a better start before a faster solver.
- **Improve or reopen.** A real regulator deck. Also a rail that is tied through a pass transistor: solve the regulator loop first as its own component.
- **Evidence.** measured in core. [r5 timeloop 2.2 R2](../sources/r5/timeloop/REPORT.md#22-r2-and-r3-starts-for-operating-points); [r5 check 4. Timeloop](../sources/r5/check/REPORT.md#4-timeloop-r2-and-small-s4); [DECISIONS ST1](../../DECISIONS.md#operating-point-starts-and-sweeps-round-5-plan-step-3); [BENCH 24.](../../BENCH.md#24-the-torn-start-on-supply-meshes-plan-step-3). Code: `src/analysis/operating_point/supplies.zig`.

### r5t-R3 Bit-exact copy of solved components: DISCARDED

**2026-12-22, campaign, both paths.** On a card: cannot exist there: the wave order is the host's work, 0.02 ms on logic_10k after its memo, and this is its stricter form.

- **What it is.** In the wave order, a component whose inputs equal a solved one's bit for bit copies its result and its device outputs.
- **Reasoning.** It works on chains (3 distinct stages of 50) but on the mesh 1,152 devices take 1,018 states at 1e-12 V and 18 only at 1e-9 V. The looser [r5s-S4](03-operating-point-and-newton.md#r5s-s4-memo-of-solved-stages-taken) needs no exactness because Newton judges the result.
- **Assumed; does it still hold?** Superseded.
- **Improve or reopen.** None.
- **Evidence.** measured counts. [r5 timeloop 2.2 R2](../sources/r5/timeloop/REPORT.md#22-r2-and-r3-starts-for-operating-points); [r5 small S4: a memo](../sources/r5/small/REPORT.md#s4-a-memo-of-solved-stages-in-p4).

### r5s-S4 Memo of solved stages: TAKEN

- **What it is.** Key a component by its cards, wiring and boundary voltages; within vntol of a solved one copy its solution, otherwise start its Newton from the nearest solved one.
- **Reasoning.** As a start it needs no exactness, so a hash collision costs iterations and no accuracy. Evaluations of the pass fell from 300 to 20, and on branch `start` from 5,000 to 20 instances on `op_chain_1k` and 5,760 to 40 on the mesh. With every stage a different size (20% in width, 40 mV in threshold) it still saves 2.4 to 2.6x.
- **Assumed; does it still hold?** Holds. It is what lifts `op_chain_100` over 3x in the check's low estimate.
- **Improve or reopen.** On a shuffled mesh it finds fewer copies because the wiring is hashed in the order unknowns are numbered: use a canonical order. Not valid where a gate draws current unless the load enters the key.
- **Evidence.** measured in core on a branch. [r5 small S4: a memo](../sources/r5/small/REPORT.md#s4-a-memo-of-solved-stages-in-p4); [r5 check 4. Timeloop](../sources/r5/check/REPORT.md#4-timeloop-r2-and-small-s4); [PLAN Step 3](../sources/lead/PLAN.md#step-3-operating-points-and-sweeps). Code: branch `start`, `src/analysis/operating_point/wave_graph.zig` (decision ST5 there).

**2026-12-22, campaign.** Counted at 10,000 transistors on ngspice's solutions (`blocks.py`; boundary equal within reltol and vntol): blocks to solve fall 290x on `logic_10k`, 26x on `sram_10k`, 2,500x on the chain; 29, 10, 2.3 and 3.0x on logic, sram, sampler and ring of 1,000. The pass itself is then under 0.2 ms, and probing the graph (V22) costs more than solving it. Merged on `main`. [report](../../../research/campaign/evaluations/REPORT.md).

### cA01-pnjlim Junction limiting: TAKEN

- **What it is.** Limit a junction voltage's change logarithmically, evaluate the device at the limited voltage, and never accept that iteration.
- **Reasoning.** From zero the shared circuit takes 11 iterations against 18, and the residual peaks at 0.36 A instead of 636 A, which on a larger circuit is an overflow.
- **Assumed; does it still hold?** Holds.
- **Improve or reopen.** None; it is ngspice's rule and part of matching its grid.
- **Evidence.** measured; built. [A01 3. Walk-through](../sources/collection/analyses/01-dc-operating-point.md#3-walk-through-starting-from-zero-and-why-limiting-exists); [DECISIONS C6](../../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1). Code: `src/device/kernel/limit.zig`; example `newton_limiting.py`.

### dec-C6 MOS limiting (fetlim, limvds): TAKEN

- **What it is.** ngspice's limits on gate and drain voltage steps, by region.
- **Reasoning.** Needed for plain Newton to settle chains up to about 140 stages. One deliberate difference: the core refuses any iteration a limit moved, ngspice only those `pnjlim` moved.
- **Assumed; does it still hold?** The difference costs 3 iterations in 355 on `sram_100` and 5 in 1,185 on `logic_1k`, and none on ten other transients.
- **Improve or reopen.** If iteration parity is wanted exactly, copy ngspice's flag; the core's rule is the safer one, since the device was not evaluated at the accepted point.
- **Evidence.** measured in core. [DECISIONS C6](../../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1); [DECISIONS SC4](../../DECISIONS.md#step-control-on-the-devices-charges-plan-step-0); [vs-ngspice 8.](../../../research/vs-ngspice/REPORT.md#8-the-step-bounded-on-the-devices-own-charges-docsdecisionsmd-sc1-to-sc3). Code: `src/device/kernel/limit.zig`.

### fid-seed Junction start: TAKEN

**2026-12-22, campaign.** Newton from zero volts against ngspice's MODEINITJCT on the same Newton and ladder: chain 26 against 30, mesh 140 against 39, ring 77 against 55, logic 28 against 26, SRAM 5 against 7, sampler 23 against 22. No case fails from zero. The start is worth much on a supply mesh and a ring, next to nothing on logic. D-L8, V21 and RQ-29 are the same idea under other names. On a card it is one evaluation at seeded voltages, so the same counts are a lane's rounds. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Begin Newton from zero with every junction at its critical voltage, as ngspice's MODEINITJCT does.
- **Reasoning.** On the pinned ladder the core's plain Newton gives up after 2 to 3 iterations where ngspice's converges in 30 at 100 transistors. The likely cause, not verified at the time, is the all-zero start. It needs a `seed` in the device contract, one of the two additions the plan allows.
- **Assumed; does it still hold?** Holds; it matters wherever the wave order is refused.
- **Improve or reopen.** The ladder's counts on the busy set with and without it.
- **Evidence.** argued from ngspice's counts. [FIDELITY 1. The fidelity table](../sources/lead/FIDELITY.md#1-the-fidelity-table); [vs-ngspice 5. Findings](../../../research/vs-ngspice/REPORT.md#5-findings-for-the-core-evidence-in-the-logs-nothing-changed); [PLAN Binding rules](../sources/lead/PLAN.md#binding-rules). Code: branch `vera`.

### dec-C1 Continuation ladder per lane: TAKEN

- **What it is.** Plain Newton, then gmin stepping with an adaptive factor, then source stepping, each lane of a batch on its own rung.
- **Reasoning.** ngspice's own rules (`cktop.c`) with no number added. A published point always comes from the unmodified system: the last solve of every rung is at `gmin = 0` and full sources.
- **Assumed; does it still hold?** Holds. On ngspice's own ladder the core runs at 0.28 to 0.89 of ngspice, all of it evaluation cost.
- **Improve or reopen.** The missing rungs are plan step 5 (below).
- **Evidence.** measured in core. [DECISIONS C1](../../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1); [A01 4. Continuation](../sources/collection/analyses/01-dc-operating-point.md#4-continuation-methods-when-newton-alone-fails); [FIDELITY 1. The fidelity table](../sources/lead/FIDELITY.md#1-the-fidelity-table). Code: `src/solver/nonlinear/continuation.zig`.

### dec-C2 ngspice's floor of 100 iterations a rung: DISCARDED

**2026-12-22, campaign.** 31 operating points (17 PSP103, 4 BSIM4 with resistances, 10 diode circuits) with ngspice's floor of 100 iterations a rung, with 50, and with none: the same iterations on every one. **Killed by its line**, which asked for two circuits. The sweep that walks a chain a stage an iteration is another case, and D-ST8 takes it. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** ngspice raises any limit under 100 to 100 inside NIiter, so its rungs run longer than the option set says.
- **Reasoning.** Not copied because it is a number the rules do not show.
- **Assumed; does it still hold?** It makes the core's ladder back off where ngspice would settle in 51 to 100 iterations. Round 5 met the same limit in a sweep: a change walks down a chain about a stage an iteration and needs 60.
- **Improve or reopen.** Count rungs lost on the busy operating points. Copy the floor if more than one deck needs it.
- **Evidence.** argued. [DECISIONS C2](../../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1); [FIDELITY 1. The fidelity table](../sources/lead/FIDELITY.md#1-the-fidelity-table).

### dec-C3 Two missing rungs: device gmin and an operating point by transient: TAKEN

**2026-12-22, campaign.** Both rungs were built and counted on 31 operating points and a Schmitt trigger's sweep. **Cold starts:** once the clamp or `pnjlim` is on, no circuit needs any rung. Without either, device gmin takes 941 iterations against the diagonal's 952 over 17 PSP103 circuits, and 4,105 against 2,101 over ten of diodes; there ngspice's order (diagonal first) is right. **Past a fold of a sweep** it is the best rung: 241 iterations against 343 at 60 points, 240 against 1,522 at 600, on the right branch in 48 of 48 sweeps. So one switch: warm point failed, device gmin first. It needs models that read `gmin`; the compiled ones do. On a card the same counts are a lane's dependent rounds, so the switch holds there. The pseudo-transient is the last rung, see [D-C3o](12c-newton-start-and-sweep-decisions.md#d-c3o-optran-taken). [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Step the device models' own gmin; or ramp the supplies in a transient and stop when nothing moves.
- **Reasoning.** No hand-written model reads `gmin`, so the first would have repeated plain Newton then; production models do read it.
- **Assumed; does it still hold?** The reason expired when production models arrived. The second rung is also the only fallback that follows a physical path.
- **Improve or reopen.** Plan step 5: every rung of ngspice's ladder.
- **Evidence.** argued. [DECISIONS C3](../../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1); [PLAN Step 5](../sources/lead/PLAN.md#step-5-close-the-gaps-to-the-original-architecture-plan); [A01 4. Continuation](../sources/collection/analyses/01-dc-operating-point.md#4-continuation-methods-when-newton-alone-fails).

### cA01-ptran Pseudo-transient: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed: it did not converge on 7 of 9 circuits, on any machine; where it did, 379 evaluations in a row stand against the wave order's one pass.

- **What it is.** Integrate `C x' = -f(x)` with artificial or real capacitances and growing steps until rest.
- **Reasoning.** On nine toy circuits, with the devices' own capacitances and a cap of 400, it failed on seven.
- **Assumed; does it still hold?** Weak evidence: one step rule, a cap of 400, a simplified model. It is a rung of last resort in ngspice, not a rival to the wave order.
- **Improve or reopen.** With [dec-C3](03-operating-point-and-newton.md#dec-c3-two-missing-rungs-device-gmin-and-an-operating-point-by-transient-taken).
- **Evidence.** measured, toy. [r3 prelayout 3. Hard operating points](../sources/r3/prelayout/REPORT.md#3-hard-operating-points-measured-here).

### cA01-arc Arc-length homotopy: DISCARDED

**2026-12-22, campaign.** A Schmitt trigger of PSP103 swept up and down, each point from the last. The plain sweep finds both folds in the right interval (0.827 V and 0.376 V) and spends its iterations at the one point past each: 343 at 60 points and 1,522 at 600 with ngspice's ladder. Pseudo-arc-length from the last two points follows the curve round both bends and lands on the right branch every time, at 257 to 272 (60 points) and 227 to 271 (600). The device gmin rung alone takes 240 at both. **Which branch:** over 48 sweeps (24 densities from 30 to 329 points, with and without the clamp; `op/folds.py`) device gmin landed on the right branch at both folds 48 times, arc-length 48 and ngspice's ladder 48; the pseudo-transient from the last point 14. Together device gmin took 57,875 iterations, arc-length 58,813 and the ladder 107,291 (at most 241, 276 and 1,740 a point). So arc-length is no safer on this circuit, the only one with a fold here. About 100 of every figure are plain Newton's own, before it gives up. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Follow the solution curve of a deformed problem by its arc length, so the path may turn back.
- **Reasoning.** Failed on 200 stages and more, took 88 to 271 evaluations an instance where it converged. The one thing it does that nothing else here does is pass a fold: a Schmitt trigger's transfer curve, where a plain sweep has no next point.
- **Assumed; does it still hold?** As a start it is beaten. For sweeps through folds nothing is built.
- **Improve or reopen.** A Schmitt trigger swept both ways. Build pseudo-arc-length only if users sweep bistable circuits.
- **Evidence.** measured, toy. [r3 prelayout 3. Hard operating points](../sources/r3/prelayout/REPORT.md#3-hard-operating-points-measured-here); [A02 1. DC sweep](../sources/collection/analyses/02-dc-sweep-and-transfer-function.md#1-dc-sweep).

### r3-clamp A bare clamp on node updates: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed: failed at 2,000 stages and took 92 evaluations on logic, on any machine; as the damping inside a component's own solve it is part of the wave order, which runs on the host.

- **What it is.** Limit every node's Newton update to 0.3 V.
- **Reasoning.** 10 evaluations an instance on chains to 200 stages and 8 on an amplifier cascade, the best simple rung; it failed at 2,000 stages and took 92 on logic.
- **Assumed; does it still hold?** Holds as a finding: it equals or beats the wave order on five of nine toys, which the audit used to correct the claim. It is an accuracy-free number but not SPICE's.
- **Improve or reopen.** As an inner damping of a component's own solve it is already in the pass.
- **Evidence.** measured, toy. [r3 prelayout 3. Hard operating points](../sources/r3/prelayout/REPORT.md#3-hard-operating-points-measured-here); [round-3 audit 4. Overclaims](../sources/lead/round3-AUDIT.md#4-overclaims).

### br-nodeset Nodesets at a cost of O(nodesets): TAKEN

- **What it is.** Hold each nodeset through one diagonal entry found by one search, instead of walking every node for each.
- **Reasoning.** ngspice spends 37 of 39 s of one SRAM operating point there.
- **Assumed; does it still hold?** Holds.
- **Improve or reopen.** None.
- **Evidence.** measured on ngspice; built. [build brief 4.6](../sources/lead/circuit-core-build-prompt.md#46-solvers); [DECISIONS C5](../../DECISIONS.md#the-continuation-ladder-mos-limiting-and-nodesets-plan-phase-1); [round-4 audit 1. Rerun](../sources/lead/round4-AUDIT.md#1-rerun). Code: `src/solver/nonlinear/homotopy.zig`.

### r3-P5 Deflation: all operating points: OPEN

**2026-12-22, campaign, both paths.** A feature, now in step 5's list: all operating points of a small loop. The core must offer: an operating point that starts from a list of known roots and scales Newton's step by the deflation factor; the step-scale hook in `newton.zig` is the place.

**Settled 2026-12-22 (check): `never tested`.** Lanes disagreed (linear: hook; solve: hook). Same idea, same evidence; the status above is the one the code and the sources support.

- **What it is.** After a root is found, divide it out of the equations by a scalar factor and run Newton again; it reuses the ordinary factor and costs one dot product a known root.
- **Reasoning.** It found all 3 states of a latch cell in 6, 5 and 9 iterations and all 3 of a self-biased loop, including the dead state at start-up. It is a new analysis, not a faster one, so no round built it.
- **Assumed; does it still hold?** Cost is not the question. Counts grow as 3^k for k latches, so it is for loops of about 100 unknowns.
- **Improve or reopen.** A bandgap with a start-up circuit on BSIM4: does it find the dead state? A few days of work, no rival in ngspice.
- **Evidence.** measured, toy; never tested on a production model. [r3 prelayout P5. Deflated](../sources/r3/prelayout/REPORT.md#p5-deflated-newton-all-operating-points); [build brief 2.5](../sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research). Code: the step-scale hook in `src/solver/nonlinear/newton.zig`.

**2026-12-22, campaign (machine).** Not now. A new analysis (all operating points); good, and no part of the goal. [report](../../../research/campaign/machine/REPORT.md)

### r1-A7 Load-line junction limiter: TAKEN

**2026-12-22, campaign.** Run on ten diode circuits (strings, bridges, clamps, current trees) against ngspice's `pnjlim`: 96 iterations against 144, **33% fewer; it passes its line of 20%**. Bridges gain most (26 to 10), current trees lose (9 to 12). It must know the resistance the junction really sees: from the inverse of the last matrix, its own slope taken out, one more solve a junction. With the neighbouring resistors alone it gains nothing (146). So it pays where junctions are few and the start is hard. On a card the extra solves go together and the rounds saved are what counts. [report](../../../research/campaign/iterations/REPORT.md).

**Settled 2026-12-22 (check): `hook`.** Lanes disagreed (device: never tested). `docs/DEVICE_INTERFACE.md` section 8 keeps room for the hook; measured on a two-junction toy, never on a production circuit.

- **What it is.** Limit a junction to the exact crossing of the device's curve with the load line the linearised circuit already gives, a scalar solve a junction.
- **Reasoning.** From zero 4 iterations against 8 on the shared circuit at SPICE tolerance. Kept as a hook for junctions only: internal nodes lead just 8.6% of hard iterates in ESpice's census, and the decks where the operating point is expensive are MOS logic.
- **Assumed; does it still hold?** Two junctions are weak evidence. The wave order has since taken most cold starts.
- **Improve or reopen.** Diode and bipolar decks, total iterations against `pnjlim`. Dead under 20% fewer.
- **Evidence.** measured, toy. [round 1 A7](../sources/lead/RESEARCH-challengers.md#a7-load-line-junction-limiter); [round 2 A7](../sources/lead/RESEARCH-challengers-v2.md#a7-load-line-junction-limiter-weakened-in-scope-keep-the-hook); [r3 literature 2. Novelty](../sources/r3/literature/REPORT.md#2-novelty-verdicts).

### r3-A7MOS The load-line limiter extended to MOS devices: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed: it does not converge on 7 of 9 circuits, whatever runs it.

- **What it is.** The same scalar solve on a transistor's drain curve.
- **Reasoning.** Failed on 7 of 9 circuits and was 13 and 2.3 times slower on the other two; each iteration adds three evaluations.
- **Assumed; does it still hold?** Holds: a failure to converge does not depend on cost. It is also the evidence against wave-domain iteration ([cF09-SIM](02a-formulations.md#cf09-sim-wave-domain-iteration-with-adapted-port-resistances-discarded)).
- **Improve or reopen.** None.
- **Evidence.** measured, toy. [r3 prelayout 3. Hard operating points](../sources/r3/prelayout/REPORT.md#3-hard-operating-points-measured-here).

### dc-warm Warm sweeps in segments: TAKEN

- **What it is.** Each sweep point starts at the point before; a sweep is cut into segments so that workers and lanes can share it.
- **Reasoning.** Cold lanes cost 9.1 evaluations a transistor a point against ngspice's 2.1. Warm segments of 32 cut `dc_sweep_1024` from 1,386 to 273 ms. A failed warm point now falls to the wave-order start after `itl4` instead of running 50 iterations and then the ladder: at 0.571 V a change walks down the 50-stage chain a stage an iteration, and the start takes 2.
- **Assumed; does it still hold?** Holds. The kill line, 3x ngspice, is not met on one worker (0.71 and 0.59): 86% of the time is the model at 2 to 3 evaluations a point, which the kernel and replay take.
- **Lesson.** The first build made every point a cold lane "for throughput", from an argument in the collection. It cost 5x.
- **Improve or reopen.** Kernel and replay along the segment (plan 1A, 1C): the prototype reaches 0.047 to 0.23 evaluations a point.
- **Evidence.** measured in core; target from a prototype. [r5 small Sweeps](../sources/r5/small/REPORT.md#sweeps); [FIDELITY 1. The fidelity table](../sources/lead/FIDELITY.md#1-the-fidelity-table); [A02 5. Complexity](../sources/collection/analyses/02-dc-sweep-and-transfer-function.md#5-complexity); [PLAN Step 3](../sources/lead/PLAN.md#step-3-operating-points-and-sweeps). Code: `src/analysis/dc.zig`.

### r5t-R6 Coarse scout sweep: DISCARDED

**2026-12-22, campaign.** The scout pays only if a segment's cold start is dear. With the clamp it is not: 14 of 17 PSP103 circuits start in 4 to 7 iterations, the regulated supplies in 12 to 36. A warm point costs 2 to 3, so 16 scout points are 34 to 48 iterations in series before any worker begins. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Run 16 points in series first, then one warm segment a worker from its scout point.
- **Reasoning.** Superseded: a segment started by the wave order costs about a warm point, so no scout is needed.
- **Assumed; does it still hold?** Holds where the wave order applies. For a circuit it refuses, a scout is still the cheap way to start 16 segments.
- **Improve or reopen.** Use it only if a sweep's segments start from the ladder.
- **Evidence.** measured counts; superseded. [r5 timeloop 2.4 R5 and R6](../sources/r5/timeloop/REPORT.md#24-r5-and-r6); [r5 small Sweeps](../sources/r5/small/REPORT.md#sweeps).

### r5s-D12 Linear predictor along a sweep: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, counted: 0.012 evaluations a point fewer, and it runs the points in a row where a card runs them side by side.

- **What it is.** Extrapolate the next sweep point from the last two.
- **Reasoning.** Saves 0.012 evaluations a point and moves answers by 0.95 of the acceptance bound; in the core it saved nothing.
- **Assumed; does it still hold?** Holds.
- **Improve or reopen.** None. Looked at again on 24 December 2026, since ESpice and ngspice both do it: six sweeps in the core, 0.91 to 1.01 of the iterations.
- **Evidence.** prototype and core. [r5 small 3. Candidates](../sources/r5/small/REPORT.md#3-candidates).

### r3-pred Linear prediction of the next time point: TAKEN

**2026-12-29, the same question put to `main` 1cc14f34: it stays, for accuracy, whatever the clock says.** Without it, on 88 circuits in 40 pairs of runs each as a user has them, eleven have over 1.10 times the rms error: `latch` 1.22 (0.88 to 1.07 mV, 5.6 to 6.9 at worst), `opamp_open` 1.32, `opamp_loop` 1.22, `adder_monte_carlo` 1.18, `tran_post_200` 1.14 and six of rings. The mean is 1.002, for others gain, `w_tank` 0.19 and `snap` 0.84. All eleven publish the point before Newton's last update, as circuits under 500 transistors do. **Open:** with replay on, which publishes the point after it, no circuit of 86 is over 1.10 without the guess and the mean is 0.999; the circuits that were faster without it (`logic_10k_awake`, `sram_10k`, `ring_10k`) all replay. To leave it out there alone was not tried. [today](../../../research/leave-one-out/today/README.md).

**2026-12-29, taken out of the final engine (7040abab) by itself: 1.006 of the time on one core and 1.020 on four, over ten circuits.** It pays on five on one core and on seven on four, up to 1.11 on `asap7_1000`, and costs on three: without it `logic_10k_awake` takes 0.86 and 0.89 of its time, `sram_10k` 0.89 and 0.95, `ring_10k` 0.95 and 0.97, at an equal error. Why there was not looked into; two of the three are folded on `main` since. It stays: the mean is for it, and the parabola (r5t-C5) is the better question. [leave one out](../../../research/leave-one-out/README.md).

- **What it is.** Start each step's Newton from the line through the last two accepted points.
- **Reasoning.** ngspice does it, so matching its points requires it: without it the chain lay 5.4 mV from ngspice at an edge, with it 7.6 uV. Turning it off costs 682 iterations instead of 589.
- **Assumed; does it still hold?** Holds. Round 3 compared its modes with "no predictor" and so overstated every gain by 13 to 26%.
- **Lesson.** Wrong baseline: the incumbent was assumed simpler than it is.
- **Improve or reopen.** A window needs predictions many steps ahead; see [r5w-pred](04b-parallel-in-time.md#r5w-pred-better-guesses-for-far-steps-discarded).
- **Evidence.** measured. [DECISIONS T12](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2); [r5 timeloop 3. The deaths](../sources/r5/timeloop/REPORT.md#3-the-deaths-worth-knowing); [r3 prelayout 2. Newton-level](../sources/r3/prelayout/REPORT.md#2-newton-level-modes-measured-here). Code: `src/analysis/tran.zig`.

### r5t-C5 Quadratic prediction: TAKEN in the loop for the steps of our own

**2027-01-01, why it hurt rings, and in.** The trapezoid leaves a node that is too fast for the step going to and fro undamped. A line through two such points foretells three times that, a parabola seven times, and behind it a switch or a comparator stands the other way: a period 8% short for 1.9% with the line. An unknown whose last two moves went opposite ways is now taken to go back to where it was before its last point, which makes 0.5% of it. So guarded it is the guess of [sh-own](04a-steps-and-skipping.md#sh-own-steps-of-our-own-for-a-deck-that-names-no-trtol-taken), with replay and without: 0.985 of the work on large circuits before the guard, nothing on small ones, whose bipolars have 0.23 of their error left for 0.35. ngspice's steps keep the line, and so does a window.

**2026-12-28, evening: its reason no longer holds beside [ground-row](04a-steps-and-skipping.md#ground-row-a-transistors-row-at-ground-has-no-budget-in-replay-taken-for-bsim4-alone).** It was closed because a step has two iterations at least and most have no more. But a better guess also makes the second iteration's move smaller, by the square in what replay asks, so that it evaluates nothing. The whole bend, guarded at corners, with the ground row: `four_amplifier_10000` at 200, 100 and 50 steps a period 0.96, 0.72 and 0.94 of what the ground row leaves, `tran_chain_10k` 0.92, `sram_10k` 0.93, `logic_10k` 0.96, `digital_pll_use` 0.89, `caravel_clocking_use` 0.90. On the 47 circuits that replay by themselves 0.939 on the mean over kinds, where the ground row alone has 0.969; three over 1.005: `ring_pss_1k` 1.11, `pll_1k` 1.04, `tran_post_2k` 1.02. On the 55 that do not replay 0.989 and twelve over, so there it stays out. *Error:* 0.999 of plain replay's in rms, 0.998 at worst, 82 circuits in pairs, none over 1.02; transistors all unlike 0.999 to 1.000. *To build:* some 15 lines, only where a batch replays; every byte of such a run moves. *First* the two rings: why does the guess hurt an oscillator? *Independent in it:* every unknown, in lanes. `research/four-output/`, line E.

**2026-12-28, judged again in the core, as this page asked: out by its line.** By the parabola through the last three points where all lie on this side of the last corner, the updated point published, five tolerances, 29 circuits. At its best, half the bend: 0.967 of the work on 19 circuits of 600 transistors and more, 0.95 asked; `asap7_500` 1.07, `tran_post_2k` 1.08; the error over 1.02 on two. Where it helps it helps by 3 to 17% (`drawn_10k` 0.83). 1,000 FinFETs, 3.69 iterations a step and the most to win, take 1.06 to 1.13 of them. *What a perfect guess would give,* two iterations a step: at most 24 to 32% on logic and the PLL, 45% on FinFETs, 34 and 38% on an ECL chain and an SOI ring, 2 to 20% on the other seven priced; so the campaign's "at most 1.4 times" becomes 1.47 on those of BSIM4 and 1.8 on FinFETs. A ring of 501 with 4.16 iterations a step was not priced. *Independent in it:* every unknown: lanes. [fewer-steps](../../../research/fewer-steps/README.md).

**2026-12-22, campaign, both paths.** On a card: closed, counted: worse in a window: 374 waits against 252 on tran_chain_10k, 359 against 253 on ring_1k, 224 against 198 on logic_10k, level on sram_10k; a parabola carried up to 32 steps ahead leaves the waveform sooner than a line does.

- **What it is.** Extrapolate from three points instead of two.
- **Reasoning.** 589 to 519-526 iterations on the chain, 476 to 479-483 post-layout. Closed because it moves the waveform 1.4 mV from ngspice's, over the comparison's 1.2 mV bound.
- **Assumed; does it still hold?** The iterations do not depend on cost. But the reason for closing is **distance from ngspice's own default run, not error**: on the busy set ngspice's default run is itself 10 to 67 mV from a fine-step reference. Changing any predictor moves where Newton stops inside its tolerance.
- **Lesson.** Two oracles are in use: "ngspice's points" and "the true waveform". A discard should say which one it failed.
- **Improve or reopen.** Judge it, and the better predictors a window needs, against the fine-step reference (`reference.py`). Worth 11% on chains, nothing post-layout.
- **Evidence.** measured, two agents. [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates); [r5 small 3. Candidates](../sources/r5/small/REPORT.md#3-candidates); [vs-ngspice 7.](../../../research/vs-ngspice/REPORT.md#7-the-busy-set-before-the-round-5-work-logsstep0).

### r5s-D4 Prediction from one stimulus period ago: OPEN: re-judge

**2026-12-22, campaign, both paths.** On a card: closed, counted: rounds do not change with the machine, and the last period as a guess saves 1.09x of a window's (r5w-pred); the exact answer itself as the guess, on the steps the window forecasts, saves 1.0 to 1.2x of the waits on five of six circuits and 1.9x on sampler_1k at a window of 32.

- **What it is.** Start a step from the waveform one clock period earlier, as video codecs predict a block.
- **Reasoning.** As the start of the next step it is worse than the line: 589 to 626 and 476 to 491 iterations.
- **Assumed; does it still hold?** For the next step, yes. A window needs guesses 8 to 32 steps ahead, where a line fails at every edge and a stored period does not. That use was not tested.
- **Improve or reopen.** Inside the window study: rounds at W = 16 with the periodic guess against the extrapolated one on a clocked deck.
- **Evidence.** measured for one step ahead. [r5 small 3. Candidates](../sources/r5/small/REPORT.md#3-candidates).

### r3-C1b Accept the first iterate: DISCARDED

**2027-01-01, the ground is gone for steps of our own, and it is in there.** Those give out the point after the update, and not ngspice's: [sh-once](04a-steps-and-skipping.md#sh-once-a-step-that-ends-after-its-first-iteration-taken). On ngspice's steps this stands.

**2026-12-22, campaign, both paths.** On a card: closed, counted: as RS-Acc0, a step has been solved 6.4 times when it reaches the front of the window, so no first iterate is ever up for acceptance.

- **What it is.** Skip the confirming iterate when the predicted point already passes the test.
- **Reasoning.** It fires on 17 of 231 steps, at most 10% on toys. The reason is structural: a step limited by truncation error is one whose predictor missed by more than Newton's tolerance. On a source with 801 corners it published the previous point again and again, 2.5e-2 V of error.
- **Assumed; does it still hold?** Holds at any cost.
- **Improve or reopen.** None.
- **Evidence.** measured, three agents. [r3 prelayout 2. Newton-level](../sources/r3/prelayout/REPORT.md#2-newton-level-modes-measured-here); [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates); [r5 small 3. Candidates](../sources/r5/small/REPORT.md#3-candidates).

### r5t-C7 Skip the confirming iterate on an estimate of curvature: DISCARDED

**2026-12-22, campaign.** Three forms, all recorded. (1) As proposed, asked after the first iterate only: 1.15x fewer factors on the busy group, **killed by its line** (1.3x). (2) Repaired to ask after every iterate, with signed misses: 1.8x at the first settings, which passed the line, but judged by added error it was up to 5.4 times over the limit. (3) Tightened until every case holds (`skip` 0.001): 1.32x fewer systems, and the solve it asks with each time makes 1.3x more solves. US 9,002,692 (Synopsys, listed active; read through a page summary) claims Newton run only where a value from second-order effects passes a threshold, which reads on this. `ce-early` does the same without the solve. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** The first update and the change of the Jacobian predict the size of the second update; where that is far under tolerance, accept after one iterate.
- **Reasoning.** Post-layout the second update is 0.018 of tolerance in the median, so nearly every step there spends a confirming iterate for nothing; on chains it is 1.14, so it cannot be skipped. Closed with the words "R1 and R4 take the cost", and because US 9,002,692 claims Newton run only where a linearity value says so.
- **Assumed; does it still hold?** **Half the reason is gone.** R4, pipelining, was not built. Replay takes the evaluations of the confirming iterate but not its factor and solve, about 6 us on `tran_post_200` and now the largest part of its iteration. It would shorten the chain of `tran_post_200` from 476 towards 250.
- **Lesson.** Closed because two other ideas would cover it; one of the two was then closed.
- **Improve or reopen.** Read the patent's independent claims first. Then count skips on the 13 cases and the busy set at an estimate 100 times under tolerance. It needs an accuracy number derived from `reltol`, so it is the owner's decision (brief 6.1). Dead under 1.3x fewer iterations post-layout.
- **Evidence.** measured distribution; the method argued. [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates); [r5 timeloop 2.3 R4](../sources/r5/timeloop/REPORT.md#23-r4-forward-pipelining-bitwise-or-discard); [build brief 6. Open decisions](../sources/lead/circuit-core-build-prompt.md#6-open-decisions-take-the-default-log-it).

### r3-P3 Residual-confirmed step: OPEN (passed, with ce-publish; the owner decides)

**Settled 2026-12-22 (check): `hook`.** One lane wrote `owner ruled out`. The owner rejected ESpice's C2, not this; the brief keeps this one as a hook that needs a decision (6.2), and the plan leaves it off by default. Nothing builds it.

- **What it is.** One full evaluation, factor and solve; then values only at the new point, one solve on the held factor, and SPICE's own test on that update.
- **Reasoning.** On four toys it cost 0.69 to 0.79 of Newton with prediction, priced at a values-only evaluation of 0.37 of a full one. The real ratio is 0.56 to 0.62 on BSIM4 with dual numbers, which gives 0.81 to 0.93, and 61 against 78 ns with the new kernel, which leaves at most 11% of the evaluations and one factor in two.
- **Assumed; does it still hold?** The gain has shrunk at every re-pricing. It has the shape of a lever the owner rejected in ESpice (C2) after corpus failures: an operating point 1.6e-6 of tolerance away became 60 times the current tolerance at the first transient point.
- **Improve or reopen.** Off by default, the owner's decision; needs an accuracy number for how far the held factor may be. On thick factors it halves the factor count, the one place it may still matter.
- **Evidence.** measured, toy; ratio measured on real models. [r3 prelayout P3. Residual-confirmed](../sources/r3/prelayout/REPORT.md#p3-residual-confirmed-newton-step); [round-4 audit 5. Consistency](../sources/lead/round4-AUDIT.md#5-consistency); [r5 evaluation 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates); [round-3 audit (f) The owner's ruling](../sources/lead/round3-AUDIT.md#f-the-owners-ruling-against-an-accuracy-number-of-the-simulators-own); [PLAN Not built](../sources/lead/PLAN.md#not-built-and-why).

**2026-12-22, campaign.** Prototyped (`r3-P3`): one full iterate a step, then values only on the held factor under ngspice's own test. Its fault was accuracy (its twin ES-C2 is 16.8 times over the limit on `opamp_loop`), and **ce-publish removes it**: 0.21 of the limit at worst on 22 cases. Then a line on twelve circuits it had not seen, committed before the run: inside on all (0.163 at worst), at least 2x fewer factors on the three of 10,000 (2.3 to 2.9x less factor work) and 1.5x less modelled time than ce-publish alone on `u_logic_10k` (2.41x): **passed**. Smaller where the factor is not the run: 1.34x on SRAM, 1.16x on rings. It costs 2 to 26% more systems. On a card it trades a factor for those rounds; modelled 2.46x on logic, where the factor's levels are the time. [report](../../../research/campaign/evaluations/REPORT.md).

### r5t-C8 Chord, Broyden, Anderson, ASPIN, RASPEN, inexact Newton: DISCARDED

**2026-12-22, campaign.** All six run on BSIM4 (`r5t-C8`, `cA11-MLN`). Chord, Broyden and Anderson on a factor kept over iterates and steps: 11.5x fewer factors, 1.5 to 1.7x more solves and evaluations, and **over the accuracy limit on 14, 14 and 15 of 20 cases**: 48 times on `tran_post_200`, 40 on `opamp_open`, 310 times the total error with edges of 1 fs. The old total error had shown 1.01 to 1.10 and hidden it. Inexact Newton (GMRES on the exact matrix, stopped early) is over it on 10 of 20 even at a thousandth of a tolerance, because a stale factor understates what is left by the ratio of gains; solved to the end it is Y5c. ASPIN and RASPEN, as local solves before each system: 1.20x fewer systems for 2.5 to 2.9x the evaluations ([cA11-MLN](03-operating-point-and-newton.md#ca11-mln-multilevel-newton-taken)). [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Cheaper or globally better iterations than Newton with a fresh factor.
- **Reasoning.** Newton already takes 2.06 to 2.55 iterations a step and the test needs 2, so 3 to 21% is the most they can save. Chord, Broyden and Anderson were also run on toys: 2.5 to 4.8 times the error at the tight tolerance on rings and chains.
- **Assumed; does it still hold?** The bound was taken from quiet cases; on the busy set it is 1.2x to 1.4x. Still small against a window. ASPIN and RASPEN (local nonlinear solves as a preconditioner) were never run on anything.
- **Improve or reopen.** Only a circuit that takes 4 or more iterations a step.
- **Evidence.** argued bound; chord family measured on toys. [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates); [r3 prelayout 2. Newton-level](../sources/r3/prelayout/REPORT.md#2-newton-level-modes-measured-here); [build brief 2.2](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice).

### cA11-MLN Multilevel Newton: TAKEN

**2026-12-22, campaign.** Alone it lost its kill line: 1.196x fewer systems on the busy set where 1.2 was asked, and at operating points 2 to 22 outer iterations against the wave start's 2 everywhere. The repair keeps the block solves to the first iteration of a step (`first=1`) and adds early acceptance and the published last iterate: **1.76x fewer systems on the small cases and 2.83 to 2.00 iterations a step on logic_1k and logic_10k (1.43x)**, against 1.40x and 1.20x without the block solves; device evaluations 0.61 to 0.64x of ngspice's; no worse on each of the 27 cases run. **What that rests on:** the added error, the distance from the converged solution on the same grid, may be ngspice's own or 1% of ngspice's total error, whichever is more. The 20 small cases (quiet, busy, gain, truncation and attack sets) and logic_1k and logic_10k stay inside it: `opamp_open` comes nearest at 0.585 of the limit, then `chain_analog` 0.19 and `mesh_stiff` 0.035; the two logic circuits are at 0.001 or less. Added since, all no worse: ring_10k 1.25x, sram_10k 1.71x (0.010 of the limit), sampler_1k 1.38x, mesh_600 2.01x (0.037) and the extracted digital_pll 1.50x (0.000). Not timed. On a card the block solves are one batch of small systems and one evaluation more a step, so it must save over one global solve a step there: at 2.00 against 2.83 it does where a factor and solve take longer than an evaluation (24 us). [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** An inner Newton solves each subcircuit for given interface voltages; an outer Newton solves the interface with each block's exact slope. Unlike relaxation it has no convergence rate to lose at tight coupling. Inner solves are independent of each other.
- **Reasoning.** Only the collection names it. No round tried or refused it. The nearest results: nonlinear elimination of internal nodes was closed in ESpice by a census (they lead few hard iterates), and the acceptance floor leaves at most 1.4x in outer iterations.
- **Assumed; does it still hold?** For one step it cannot pay, by that floor. Two uses are open: hard operating points where one component is large (the samplers), and a window, where a block's inner solve could cover several time steps.
- **Improve or reopen.** The sampler operating points: blocks from the DC graph's weak edges. Dead if outer iterations plus the largest inner count exceed the ladder's 22.
- **Evidence.** published method; not tried here. [A11 2. Related](../sources/collection/analyses/11-relaxation-and-event-driven.md#2-related-relaxation-schemes); [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates); [build brief 2.2](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice).

### es-JFNK Jacobian-free Newton-Krylov as the default: pointer to ES-jfnk

**Settled 2026-12-22.** One idea, one verdict: [ES-jfnk](06c-linear-solver-reuse-solve-sweeps.md#es-jfnk-jacobian-free-newton-krylov-discarded). Below is this lane's reading, kept for its numbers. Its ledger row said: status closed: measured; measured elsewhere, quoted by the brief; best number slower on every fixture (ESpice).

- **What it is.** Never form the Jacobian; approximate its products by differences of residuals.
- **Reasoning.** ESpice closed it as slower on every fixture.
- **Assumed; does it still hold?** Priced on ESpice's evaluation cost, where each Krylov product is an evaluation. At 61 ns a values-only evaluation a product costs as much as a sparse solve of 100 unknowns, so it still loses: the Jacobian comes for 17 ns more.
- **Improve or reopen.** None for transients. Shooting uses it where the matrix is dense ([cA08-mf](05a-small-signal-periodic-envelope.md#ca08-mf-matrix-free-shooting-taken)).
- **Evidence.** measured elsewhere, quoted by the brief. [build brief 2.2](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice); [round 1 D. Considered](../sources/lead/RESEARCH-challengers.md#d-considered-and-rejected).

### es-stale Stale factor under GMRES: DISCARDED (for Y5c; it stays the way out at long steps)

**2026-12-23, ESpice's own version** (`development`, `reuse.zig`), read and not run: the newest factor of the whole matrix under GMRES, accepted by LAPACK's backward-error bound of 30, or a refactor in the same iteration. The held factor (HF1) differs in both halves: its factor has no device's state, so it does not tire, and its stop is in Newton's units, some 1e5 times looser than that bound and as good for the waveform. Reopen where an answer must carry a backward error.

- **What it is.** Keep an old factor as preconditioner while the matrix moves.
- **Reasoning.** ESpice: a net loss on thin circuits, where a factor costs 0.66 to 1.4 solves. It pays above about `2g + 4` solves a factor; real designs over 70,000 unknowns cost 93 to 555. Round 1: 9, 22 and 46 iterations after 1%, 5% and all cells changed state.
- **Assumed; does it still hold?** The bar is met by large designs, not by the cases in the plan. The lane factor has since cut the thin factor to about one solve.
- **Improve or reopen.** The `linear` writer's files; tested form is N2.
- **Evidence.** measured counts. [build brief 2.2](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice); [round 1 D. Considered](../sources/lead/RESEARCH-challengers.md#d-considered-and-rejected); [round-4 audit Changes to the brief](../sources/lead/round4-AUDIT.md#changes-to-the-brief-verified).

**2026-12-22, campaign.** Its kill line has two halves and the first fails: under 10 iterations a factor at every stop that is accurate enough (7.7 on `digital_pll` at the chosen one, 4.8 on `mgmt_protect` at rounding). It is exact in the same sense as Y5c, but renews 25 to 63 times where Y5c needs 12 or 13, and its factor is unsymmetric and dense. Measured, linear part, one core: `logic_10k` 431 ms against 157, `digital_pll` 579 against 383, `caravel_clocking` 604 against 373. Where steps reach 100 ps it needs a third of the sweeps, so it is what a fallback should hold. [report](../../../research/campaign/matrix/REPORT.md).

### dec-pub Publish the point last linearised at: TAKEN

- **What it is.** The accepted point is the iterate the devices were evaluated at, not the result of the final solve.
- **Reasoning.** ngspice does so, and charges and currents then belong to the published voltages exactly. Publishing the solve instead moved waveforms by 87 uV. It is also what makes an accepted step cost no evaluation, and pipelining bitwise.
- **Assumed; does it still hold?** Holds.
- **Improve or reopen.** None.
- **Evidence.** measured. [r5 small S2 and S3](../sources/r5/small/REPORT.md#s2-and-s3-root-staging-and-source-elimination); [r5 timeloop 2.3 R4](../sources/r5/timeloop/REPORT.md#23-r4-forward-pipelining-bitwise-or-discard). Code: `src/solver/nonlinear/newton.zig`.

### es-retry Speculative retry lanes: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, counted and priced: r5t-C1 with two tries: 7 to 17% of the rounds at best for 26 to 52% more of the loop's time. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**Settled 2026-12-22 (check): `closed: measured`.** Lanes disagreed (linear: closed: argued). Counted: 0 to 5 rejections a run. `ES-spec` was also written `ES-SPEC` for another idea, now ES-ARMS.

- **What it is.** Run the next attempt at two step sizes side by side in case the first is rejected.
- **Reasoning.** ESpice closed it by census. Round 5: no rejections in five of five quiet cases ([r5t-C1](04b-parallel-in-time.md#r5t-c1-trying-several-step-sizes-at-once-discarded)), and at most 5 in 422 attempts on the busy set with the right step bound.
- **Assumed; does it still hold?** Holds. Early busy runs showed up to 25 rejections, all caused by the core's own wrong bound.
- **Improve or reopen.** None.
- **Evidence.** measured. [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates); [vs-ngspice 8.](../../../research/vs-ngspice/REPORT.md#8-the-step-bounded-on-the-devices-own-charges-docsdecisionsmd-sc1-to-sc3); [build brief 2.2](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice).

### r5-run-R7 Chain operating points in segments, solved for both input rails: DISCARDED

**2026-12-22, campaign.** Counted at the settled start of the logic circuits, the levels cut into eight, four and two segments. On `logic_10k` (3,000 blocks, 24 levels) 10, 6 and 3% of the blocks behind a cut hang on at most one net from before it; `logic_1k` 16, 10 and 5%; a chain 100%. The other two conditions hold: every net at a cut lies within 1% of a rail, and 1,149 different stages are left on `logic_10k`. That suggests a cheaper form: compute the logic values first (24 levels of switches, no transistor evaluated) and start every block from them at once. Not run; it saves only the operating point. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Cut the wave order where a component has one input from before the cut. Solve every segment at once for both supply values, then pick by the solved input and run the unchanged Newton.
- **Reasoning.** The waves of a chain are a serial path: `op_chain_100` stays at 2.4x ngspice at 16 cores whatever the barrier costs. Eight segments give 5.4x in the task-graph model, at twice the work. On the real BSIM4 chain all 7 later segments landed within 5e-11 of the tolerance, so the pick was right each time.
- **Assumed; does it still hold?** Priced before the stage memo (r5s-S4), which solves equal stages once and takes most of the gain on regular chains. What is left is logic with unequal stages, where the memo saves only 2.4 to 2.6x. Mid-biased analog chains always fall back.
- **Lesson.** Lost in a hand-over: the reader of the runtime report passed it to the operating-point topic, whose writer never had that report. It is also the only idea here that breaks a serial chain by guessing a **discrete** value, which logic allows and voltages do not.
- **Improve or reopen.** Count cuts with one input on the busy set's random logic, and the share whose solved input is within 1% of a rail. Build if over 80% are and the memo leaves over 100 evaluated stages. The same trick may start far steps of a window: see r5w-pred.
- **Evidence.** [r5 runtime 2. Candidates](../sources/r5/runtime/REPORT.md#2-candidates), [r5 runtime 4. Survivors](../sources/r5/runtime/REPORT.md#4-how-to-build-the-survivors). Added 2026-12-22 by the check: no row, verdict or topic held it.

### ES-DVscale Scale the whole Newton update to a bound: DISCARDED

**2026-12-22, campaign.** Run at last, beside the clamp, on the same 17 PSP103 circuits: 1,082, **301**, 345 and 369 iterations at 0.5, 1, 2 and 10 V against the clamp's 167. It loses no circuit, but one far node holds back all others: a chain of 50 needs 56 iterations where the clamp needs 7, one stage after another. **Killed by its line.** Keeping Newton's direction is not worth that. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** When the largest node update passes a bound (a small multiple of the largest source), scale the whole update to it. The direction stays Newton's, the iteration counts as limited and is never accepted, and it acts on stepping rungs only.
- **Reasoning.** PSP103 has no limiter: 154 of 611 iterations on one chain move a node by over 1 kV and 329 by 10 V to 1 kV, on a 1.2 V circuit. Its author preferred scaling to stopping, since the rung at `gmin` 1e-4 passes through 5e8 V and still converges. ESpice then built the **other** form, a clamp a node (ES-DVOPT), because HSPICE documents `DV` that way. The scaled form was never run.
- **Assumed; does it still hold?** The torn and wave starts avoid most ladders. It matters for circuits they refuse: loops over 64 unknowns, regulated rails, PSP103.
- **Lesson.** r3-clamp and ES-DVOPT are per-node clamps, which bend the direction. Their results say nothing about this one.
- **Improve or reopen.** The step scale already exists in `newton.zig`. Compare no bound, clamp and scale on PSP103 operating points. Dead if scaling saves under 20% of iterations against the clamp, or one circuit stops converging.
- **Evidence.** [ESpice 13, open decision](../sources/espice/13-implementation.md#open-decision-a-bounded-newton-update-on-the-stepping-rungs). Added 2026-12-22 by the check: no row, verdict or topic held it.

### C12-balance Balance of currents at an accepted operating point: TAKEN

- **What it is.** Where a lane's climb would end, every row's residual is held against its own currents. A lane that fails iterates on and names the row.
- **Why it is needed.** Newton's test reads the last step, relative to the voltages. One junction with volts across it carries 1e20 A; beside its conductance the resistors fall under the matrix's last digit, all nodes run off together, and the step is small because it is noise. ngspice has the same test and is kept out of there by its cold junctions; our starts are our own.
- **Measured.** From 20,000 random starts of a trigger of two EM1 transistors 932 ended `complete` at up to 1e16 V, with the check none, and the longest climb is as long as before. 1.006 to 1.028 of an operating point's instructions, 1.02 to 1.05 of a sweep's.
- **Two looks.** The residual of the last iteration is there for nothing and settles nearly every circuit. Rings, a multiplexer and a few points of the bipolar sweeps fail it by up to 950 times and balance at the point itself, one Newton step on; without that second look a ring takes an iteration more and moves its bytes.
- **The margin.** Right points miss up to 3.3 of SPICE's tolerances, false ones 956 or more of a possible 1,000; the limit is `1 / sqrt(reltol)`, 32. 164 decks keep every byte with it, and an operating point takes 1.00 to 1.03 of the time. Held to one tolerance, as first built, it cost `logic_10k_mos1` an iteration over 3.3 pA.
- **What it cost, held to one tolerance.** Its line asked that every right answer keep its bytes. 21 of our decks and 65 of 66 coverage decks do; `logic_10k_mos1` takes one iteration more over 3.3 pA.
- **Beside it.** ESpice's gate allows 10 times the diagonal times its voltage tolerance: at 330 kV and 1e19 S that is no gate. ngspice 47's test of each device's own current ([NG-Currents](13-against-ngspice.md#ng-currents-newton-goes-on-until-every-devices-own-current-has-settled-discarded)) would see this point too, by argument, but costs in every iteration and does not see a wrong matrix.
- **On a card.** One reduction over the rows, once an operating point.
- **Shooting and harmonic balance.** Needed there as well: without it 68 of 1,543 periodic states of the trigger, from random guesses, are nonsense called converged.
- **The start beside it.** What an unsettled component of the wave order hands over stays as it was: each other form costs more iterations (DECISIONS C12).
- **Beside more than 26 V** every time step is held to it since 31 December 2026, and the currents that meet are those that flow: a node at 97 V beside 200 Ohm had been allowed to lose 8 mA, for the product of the two is half an ampere (DECISIONS T23).
- **A transient from voltages the caller gives** is held to it in its first step, one step at a time and in a window. It needs a few iterations more there than `itl4` allows, and gets them. **Where:** `src/solver/nonlinear/balance.zig`.

### C13-islands Nodes without a DC path from the charge they start with: TAKEN

- **What it is.** The currents of an island that only capacitors and gates touch sum to zero at any level, so its matrix is singular on every rung. Where a climb has failed and the circuit has such nodes, it settles in time from zero volts, and the first point whose resting currents balance is the answer.
- **The other way, not built then; C19-charge below, since 26 December 2026.** Put "the charges sum to zero" in place of one row of the island. It needs the charges in a matrix that has none at rest, a dense row over the island and its neighbours, and every solver member taught or refused. The settling was there and needs no member to change.
- **What had to be found.** Longer steps do not help: rounding of the island's inner currents times the step soon exceeds its charge, so the run stops as soon as it balances. And what Newton leaves of each step must be carried into the next, or `digital_pll` ends 4 mV off.
- **Judged by** ngspice's own transient, not by its operating point, which starts from what its source stepping left: 3e-9 V against 0.25 mV on an inverter; on three layouts ngspice holds our points still for 20 us and moves its own.
- **What would improve it.** A sweep pays some 100 steps a point; settling from the last point keeps its charge and would do, but then the answer depends on the way.
- **Evidence.** [DECISIONS C13](../../DECISIONS.md), `tests/late_rungs.zig`, `tests/frontend/root.zig`.

### C19-charge An island's level as an equation of its charge: TAKEN

- **What it is.** The rows of an island sum to nothing at any level, so one of them says what the others say. In its place: the island's charge is what it was with everything at 0 V. The row that gives way is the one with the largest conductance of its own, and what it had said, that nothing flows into the island, is asked at the end.
- **What it replaces.** C13 believed the first settling step that balanced. The first steps are 10 ns, in which a slow node beside the island has not moved either, and it was told where it began.
- **What was thought dear and is not.** The dense row lives in a system of its own (`src/analysis/operating_point/charged.zig`), so no solver member had to be taught; the charges come from the device pass that the settling has already.
- **The long step instead: out.** One settling step of 1e6 s would show who still moves, but a picofarad is then 1e-18 S beside the 1 S rows of the island, under their last digit.
- **What it does not replace.** Which of two states a floating gate ends in is C14's to say, by time. There the system only judges whether the end is rest.
- **Judged by** `rivals`' 1,500 linear circuits by exact fractions; 400 latches of mine against the same circuit without the wire; 1,310 decks against main.
- **Evidence.** [DECISIONS C19](../../DECISIONS.md), `tests/frontend/islands.zig`.

### op-metastable Tell an operating point that time would not hold: TAKEN

- **What it is.** A latch halfway between its states solves the DC equations, and Newton finds it as readily as the others. The sign of the determinant of `G` against that of `G` with a large conductance from every node to ground turns with an odd number of real modes that grow. Of the whole matrix two latches alike cancel, so it is taken of each strongly coupled cell by itself, and the cells are counted.
- **Seen.** `caravel_clocking_use` from the held climb: 18 ns still in ngspice's transient, then 31 nodes fell by up to 1.3 V. `mem_plus`: 6 or all 1,024 cells between their states, by rounding alone. ngspice's own `.op` has no such test.
- **Measured.** Right on all 125 points of a study whose oracle is an eigensolver, and on 121 asked in the core; at most one iteration of the climb or a twentieth of it.
- **Told, not mended.** A push chooses a state that nobody asked for. A warning says how many cells, names a node, and that `.nodeset` or `.ic` chooses.
- **What failed.** A random push and four time steps: false alarms on every point that holds. Counting the pivots that turn: likewise. The sign of the whole: blind to pairs.
- **What it cannot see.** Two latches in one cell, resistor mesh over 64 unknowns, a latch of ideal sources by formula.
- **Evidence.** [DECISIONS C15](../../DECISIONS.md), `research/balanced`, `tests/frontend/root.zig`.

### es-sweep-heads The first points of a sweep's pieces in order: TAKEN

- **What it is.** The first point of every piece is solved in order, each from the one before, and the pieces start from those. Before, each started from zero, and those behind a switched trigger were solved again.
- **Measured.** `schmitfast` 7,499 to 4,213 iterations, 4,092 in one piece; 0.51 of the time on one core, 0.23 on sixteen. `bandgap`, which has one solution, 0.86 on one core and 1.55 on sixteen: the walk is serial.
- **What missed.** Walking every sweep: those of BSIM4, whose own start costs one warm point, lost some 1.5 times on sixteen cores, and pieces of 32 points left `bandgap` at 1.155 of one piece. So P4's keep their start and the others' pieces hold 64.
- **What it does not save.** A jump past a threshold is made twice, by the walk and by the piece, 100 to 200 iterations each.
- **What would improve it.** Walk P4's sweeps too, but only once a seam has parted.
- **Not the reason ESpice was faster:** its straight-line guess ([r5s-D12](#r5s-d12-linear-predictor-along-a-sweep-discarded)).
- **Evidence.** [DECISIONS ST13](../../DECISIONS.md), `tests/balance.zig`, [race](../../../research/espice/README.md).

### rv-linear First solve of a step without an evaluation: OPEN

- **What it is.** VACASK's "continuation bypass": the first iteration of a step uses the currents, charges and slopes of the last accepted point at the new time, and evaluates no transistor. The next iterations are Newton's.
- **Reasoning.** VACASK starts from the last point without a predictor, so this saves it one evaluation a step for nothing: 49.9 to 37.7 s on c6288 at the same iterations (its benchmark page, its machine). We start from the straight line, whose error is of the same order in the step as this solve's. So for us it is another guess, at the price of one more solve a step, and pays only where fewer transistors wake at the better point: 29% of the wakings are in later iterations after a move under one of Newton's tests ([matrix](../../../research/campaign/matrix/REPORT.md)).
- **What it assumes.** That evaluation costs more than a held solve and its assembly: true on `sram_10k`, not on layouts.
- **What would improve or reopen it.** Count wakings a step with both guesses in the testbed on `sram_10k` and `logic_1k`. Dead over 0.85 of today's.
- **Evidence.** VACASK bcba8f49, `lib/coretran.cpp`, `lib/nrsolver.cpp`, `benchmark/README.md`. [rivals](../../../research/rivals/README.md).

### rv-mosfet Homotopy in a transistor's gain and curve: DISCARDED

- **What it is.** Roychowdhury and Melville's two artificial parameters inside every transistor, one for its gain and one for how its current saturates; Xyce runs it by `.options nonlin continuation=2`.
- **Reasoning.** It needs parameters inside each model, which no Verilog-A model has, and 33 circuits and operating points of the testbed finish without one gmin or source rung.
- **On a card.** The same circuits; their operating points are found on the host.
- **What would improve or reopen it.** A start on which every rung of ours fails and Xyce's does not.
- **Evidence.** Xyce 69b98784, Users' Guide, "MOSFET Continuation". Not run against ours on a hard start: we have none.

### newton-rounding A solve left with nothing but rounding has converged: TAKEN

- **What it is.** At the last iteration allowed, a lane that no device limits has converged if every row's residual is under 1e-12 of the terms it was summed from, or under `vntol` on a branch. A node has no floor: where next to nothing holds it, `abstol` is volts.
- **Reasoning.** The residual is formed at the rounded iterate. In a step of 1e-16 s one last digit of 5 V on 22 uF is 2e-4 A, so two iterates never agree; the retry at an eighth of the step is eight times worse, and the run ends in "timestep too small". ngspice's capacitor puts one number into the right-hand side whatever the iterate, so its second iterate repeats the first.
- **Result.** Of 88 runs of eleven circuits with switches none stops (4 before, one of ngspice 47's); the runs that only now finish have 0.004 to 0.64 of ngspice's error. A charge pump that crawled through 4.6 million points takes 18,000. A run that is never asked keeps its bytes.
- **What it assumed wrongly at first.** Eight roundings of a row's terms: a diode's own charge is a small difference of large ones, 500 last digits were seen.
- **What would improve or reopen it.** The window's Newton (`src/analysis/window`) has no such rule; no circuit that stops there is known.
- **On a card.** The test is a row sum asked once in a failing solve: it goes with the host's Newton control.
- **Why ngspice does not meet it.** Its test is ours to the letter (`niconv.c`), its solve is not. It solves for the new point itself (`niiter.c`): the linear conductances stand in the matrix alone, and what a source carries comes out of the elimination, where the large terms cancel as coefficients. Ours sums the currents that flow, all of them, into a residual and solves for the step; so a source's leftover is formed anew from large numbers in every iteration. That is another solver and not a mend of this one: the residual is what the balance test, the bypass and the held factor read.
- **At the operating point** (26 December 2026). Asked last, behind every rung, of a lane whose voltages all stood still twice; every slope counts there, the devices' as well, times the unknown it is taken at. By the rounding alone, as first built, it told 81 false points of 900 draws: beside a micro-ohm the rounding of v/r hides all the current a circuit has.
- **A device's slope counts at the farthest of its nodes** (1 January 2027, SC31). A kernel takes its device's volts from one of its own nodes, so what it makes of two nodes at 0 V is known to the last digit of a third at 20 V. Counted at its own volts such a row was no rounding, and careful tolerances had runs that crept for it.
- **Evidence.** DECISIONS SC18, [stops.txt](../../../research/events/logs/stops.txt), [against.txt](../../../research/events/logs/against.txt), [drawn.py](../../../research/rounding/drawn.py).

### given-cold A run from given volts begun anew as an operating point begins, cold: DISCARDED

**2026-12-26, built, measured, replaced by the devices limited from zero volts** (DECISIONS C12, which has the numbers).

- **What it is.** Where the first steps of a transient from given volts fail, the devices begin once more at their models' own start instead of at the given volts.
- **Reasoning.** A junction the given volts put far forward comes down by a thermal voltage an iteration, and a shorter step finds it there again; an operating point's start has no such junction.
- **Why it is out.** It ran 571 of 588 beginnings where 130 ran before, and turned a stop into a wrong answer: a memory cell of level 1 whose supply the `.ic` does not name ended at 0.73 V from print steps of 100 ns on, in both states. The models' start is not the state that was asked for.
- **What is in its place.** A first step of at most 1e-11 s, always, and where that fails once more with the limiter at zero while the iterate keeps the given volts: 567 of the 588, and none of 1,370 beginnings of a latch ends in a wrong state, where 95 did.
- **Between the two,** also out: the limiter at zero, begun at the full first length after eight failures. It passed the 588 and sixteen latches, and on decks its author had not seen 70 stops became wrong states and 13 right runs were lost: over a long step a latch has three solutions, however its devices are limited.
- **What would reopen it.** Nothing by a count of runs that end. A form that keeps every state of `research/stranger/transient/states.py` and starts the pnp of `pnp-far-forward-by-its-collector`.
- **Evidence.** measured, `states.py` on 320 runs and 588 beginnings, 2026-12-25 and 26.

### rep-start An operating point begun from the circuit without its wires: TAKEN

**2026-12-28, measured behind a patch** ([near](../../../research/near/README.md)). Its line, committed before the runs, is met in all five parts.

- **What it is.** Where every rung of the ladder has failed for a node that no direct current reaches, the circuit settles in time from zero volts ([C13-islands](#c13-islands-nodes-without-a-dc-path-from-the-charge-they-start-with-taken)). On an extracted layout that is the run: 98.5% of the operating point of `digital_pll`, which was 86% of its whole
  transient, 913 exact factors of a matrix that wires and coupling make thick. Instead the same circuit is settled with its wires contracted (nodes joined by resistors under 1 kohm are one, their capacitors add up), its volts are spread over each net's nodes, and the whole circuit's own Newton ends there at rest, its islands by their charge (`charged.rest`, as C19 has it).
- **Why no answer can be wrong.** The last solve is on the whole circuit under today's acceptance. A bad start costs passes and falls back to the settling.
- **Measured,** instructions on one core, the wireless circuit's own process counted in, the decks as they stand:

| Circuit | Nodes, without wires | Operating point | Whole transient | Apart from today's point |
|---|---|---|---|---|
| `digital_pll` | 4,127 to 1,431 | 4.22 times fewer | 2.59 times fewer | 0.35 mV at most |
| `caravel_clocking` | 5,152 to 1,851 | 2.52 | 1.79 | 0.12 mV |
| `caravel_clocking_use`, ten times as long | 5,152 to 1,851 | | 1.20 | 0.32 mV |
| `layout_rw`, 162,890 transistors | 153,020 to 73,775 | 901 G instructions, where today none ends in 1,500 s on 8 threads | begins by `uic` | no point to compare |

- **Over six orders of the same elements,** for today's count is a matter of luck: `digital_pll`'s operating point 4.2 to 10.2 times fewer (today 19.9 to 48.9 G, from the wireless start 4.75 to 4.79), `caravel_clocking`'s 2.5 to 2.8 (11.9 to 13.3 G; 4.79 to 4.86).
- **And today's point is wrong in some orders, silently.** `n446`, the gate of an input nobody drives, belongs at 0.56293 V. From the wireless start it stands there in every order, all nodes of both circuits within 2.4e-12 V. The driver's settling left it at 3.488 V in one order of six, beside a supply of 1.2 V, and 13 mV off in another, with 0.29 V at a node behind it, `complete` each time;
  `main`'s command (230f9ee8) is 2.6 to 5.0 mV off in three orders of nine, the deck's own among them (`logs/orders.txt`, `logs/level.txt`). The settling sums what Newton leaves of hundreds of steps into the island's charge; `charged.rest` asks for that charge once.
- **The points.** As the decks stand no node of the first three is in another state than today. With every source held no node of any of the four moves by over 0.004 mV in 1 ns; that judges the states of memories and says nothing of an island's level, which keeps any charge it is given. The transients behind lie as far from a careful run as today's to every digit printed (0.5813, 0.0112 and 0.0709 mV rms). `layout_rw`: 128 s on four threads without wires and under 19 s for the whole, beside other
  work, so upper bounds.
- **Where it gives nothing.** A circuit whose ladder finds its point is not asked, so its bytes stay. An array's operating point is 5 to 23% of its run (counted on a mirror, a converter and a memory). `digital_pll_use`, an oscillator without a point, finds none this way either and would pay 58 G instructions on top of 230 G for the attempt.
- **What it costs to build.** Some 150 lines (estimated): the nets 30, the contracted circuit 80, volts spread and the call in `late.climb` 40. One new file beside `late.zig`, no other place. The operating points of layouts with an island move within Newton's tolerance, so their rows in the ledger do.
- **What in it is independent.** The wireless circuit's evaluations on lanes and cores, its factor by subtrees, as any circuit's; the whole circuit waits for it. What is left of `digital_pll`'s start is half evaluation, which cores share.
- **On a card.** The start is the host's; a card's run behind it begins sooner by the same.
- **Next to try, not measured:** what is left, 4.0 of 4.75 G, is the settling of the wireless circuit from zero volts.
- **2026-12-28, built** ([DECISIONS C21](../../DECISIONS.md)), and the wrong level had a cause of its own: each step was given back what Newton had left of the last, which over long steps is the rounding of a wire's current times seconds. With the charge kept as it began `digital_pll` stands at 0.5629315 V in nine orders of nine without this start too, and takes 19.2 to 21.2 G in all of them, so the 48.9 G were that fault as well. Begun without wires 4.54 to 4.60 G. It gives up after 256 steps, which bounds the attempt on a circuit without a rest under 22%, 8% on `digital_pll_use`; and it is refused where a cell then stands between two states, for a latch may be uneven by its wires alone.
- **Evidence.** measured, `research/near/start.patch`, `start.py`, `still.py`, `behind.py`, `logs/start.txt`, 28 December 2026.

### rest-replay Transistors that sleep between the rungs of the operating point: DISCARDED

**2026-12-29, a shorter ladder took the piece** ([gate-leak](#gate-leak-a-gates-own-current-orders-nothing-in-the-start-taken)), as the line below foresaw: the paper's chains have 2 iterations at rest for 251, logic, meshes and samplers of FinFETs 2 to 16, and nothing is left to sleep in. A ring of 1,000 still climbs, 231 iterations and some 4% of its run; for that alone a rule of rest is not worth its risk. The count was not made.

- **What it is.** Replay on a budget begins with the transient. In the operating point every transistor is evaluated in every iteration, on every rung. The idea: one whose terminals moved little since its last evaluation keeps its line there too. A rung changes the terms on the diagonal and no transistor, so a line made on one rung is as good on the next.
- **The bound.** With FinFETs asleep in time (RB11) the kernel at rest is the largest piece left on the paper's 4,000: 305 of 735 cycles a transistor an iteration, 41%, by samples of a disturbed run. 251 of the run's 809 iterations are the operating point's, 246 of these on the `gmin` ladder. So a chain falls to 0.59 of its time if sleeping were free, and to some 0.7 if a tenth were awake, as in time, and a sleeper cost what it costs there (arithmetic). The ring of 1,000 has 16% at rest, logic of 1,000 8, the sampler 5. A transient of more steps has less.
- **What speaks against it.** The rule has no say at rest: its budget weighs a node's capacitance over the length of the run, and its proof is of a step's error, not of a point from which all steps begin. An error there stays in the whole run, is printed by `.op`, and decides cells that begin undecided (KILL 8 of [tran](../../../research/tran/KILL.md)); so the last rung would have to end with every transistor evaluated, one or two iterations more. Nor is it known how many would sleep: between rungs all nodes may move. And the chain's plain Newton gives up after 5 iterations: a ladder that needs fewer than 246 takes the same piece away without a rule.
- **What would settle it.** Count first, on chains, logic and a ring of FinFETs and of BSIM4: of the ladder's evaluations, those whose terminals moved less than 20 mV, and than 1 mV, since the last one. Dead if over half are awake at 1 mV, or if a shorter ladder takes the piece.
- **Independent in it.** Every transistor: lanes, cores.
- **Evidence.** counted, not tried. [README](../../../research/tran/README.md), "After the three were built".

### kept-nodesets Nodesets heeded at the point that a climb found: TAKEN

*30 December 2026, C22, `research/cell-starts`.* `gmin` stepping forgets the nodesets, here and in ngspice 47: 6,364 of 6,384 cells that ten FinFET memories, samplers and columns name stood between their states. Now the nodes left elsewhere are held from the point that was found, by steps of at most half its volts, and let go: all 6,384 stand as asked, for 1.05 to 1.11 of the operating point.
Two forms inside the ladder turned more cells of drawn circuits (1,263 and 1,355 of 2,082 for 980) but changed the way to the point: named cells lost, unnamed ones on other sides, and two climbs where the deck contradicts the circuit. From the point that is there nothing can be lost.
What would reopen it: a cheap sign, before the first iteration, of which nodesets the circuit contradicts; it would spare the turn's cost where it is in vain and let the others have more iterations.

### named-loops The start's order freed where every loop goes through a named node: TAKEN

*30 December 2026, ST16, `research/cell-starts`.* gate-leak gave up at the first loop. Where the deck names a node of each, by `.nodeset` or `.ic`, the state is chosen, and the freed order takes FinFET logic of 10,000 transistors with 312 latches from 475 iterations to 2. The start must hold the names itself, and let one go that fights its drive; without that it was no help.
What nobody names stays as it is, to the bit: a freed order could choose another side than the ladder does. What would reopen that: a start that solves all in front of a loop and leaves the loop and what follows to Newton, judged by the state and not by bits; two forms of quick-start fell there.

### gate-leak A gate's own current orders nothing in the start: TAKEN

- **What it is.** The wave-order start ([r3-P4](#r3-p4-wave-order-start-taken)) reads from the matrix who depends on whom. A gate that tunnels reads its drain, by 1e-8 of what the drain reads it by on ASAP7's cards, and that was a tie like any other: 125 stages one component, where 64 unknowns are the most it solves. Where a component is too large, the entries that come of gates' currents alone are left out of the order.
- **Which state.** Newton judges the whole circuit under the same test, so no false point can come of it, but another true one can: a component's own Newton finds the middle of a latch as readily as a side. So the ties go only where nothing is fed back through a gate. Every other circuit has its bits.
- **Measured** ([quick-start](../../../research/quick-start/README.md)). The paper's 4,000 FinFETs 251 iterations to 2, 0.539 of the run, a sweep 0.052; ngspice 47 takes 472 at rest. 65 circuits as FinFETs 0.783 on the mean, none over 1.0006. 240 unseen circuits: chains 0.12 of the operating point, meshes 0.21, logic 0.27, wired logic 0.38, all else unchanged; 120 with cells hung into logic the same bits.
- **What unseen sets taught, three times.** The first form acted on every circuit and on every terminal that leaks: right on 350 known circuits, wrong on five of 240 new ones. The second held on 240 more and was wrong all the same: nearly every cell of theirs had a nodeset, and nobody had asked what happens without. The lead did, and 60 latches that main decides stood in the middle. The third kept every state and cost up to 1.11 where its attempt was in vain.
- **Dropped on the way.** Entries under 1e-8 to 1e-6 of their row left out (`ties.patch`): the same on FinFETs, nothing on planar gates that leak 4e-4 of the current.
- **Independent in it.** The probes and the pass over lanes; the graph is one worker's. On a card: nothing, the start is the host's.
- **Open.** Pairs of nodes inside a shut stack that swing for the start's ten iterations (1 circuit in 40); one loop anywhere, a flip-flop of transistors in a large FinFET design, keeps the whole component on the ladder; the third form (`named.patch`) goes on where nodesets name every cell, 0.72 on a memory of 1,000.
- **Evidence.** measured in core, 29 December 2026. [DECISIONS ST15](../../DECISIONS.md).

### step-bound A bounded step where the model has no limiter, behind plain Newton: DISCARDED

- **What it is.** [ES-DVOPT](09b-host-levers-in-these-notes.md#es-dvopt-bound-on-the-newton-update-dv-taken) in the core: where BSIM-CMG or PSP103 did not settle, plain Newton once more from zero, no voltage moving by over half the largest source an iteration, the nodesets held again; then the ladder.
- **Measured.** 2,681 iterations to 1,114 on the 14 circuits that climb: FinFET rings 231 to 55, a supply behind a resistor 173 to 23.
- **Why it is out.** On 240 unseen circuits it put decided latches of PSP103 and Schmitt triggers inside their hysteresis into the other state than `gmin` stepping does, and where it fails too its 100 iterations come on top, 1.09 to 1.58 times on 14 circuits.
- **Improve or reopen.** It needs a word on which state of two is the right one; or a circuit known to have one. In a trial the bound from the first iteration on, not behind plain Newton, took them to some 0.15 of the iterations, for 6 iterations where small memories take 5.
- **Evidence.** measured, `research/quick-start/step-bound.patch`, `logs/unseen-1-both.tsv`, 29 December 2026.

### block-halving Steps halved at every turn in a component of the start that does not settle: DISCARDED

- **What it is.** A component that still moves after the start's 30 iterations gets 30 more, each node's step halved whenever it turns back.
- **Measured.** A trial took a FinFET ring from 231 iterations to 2; as code BSIM4's rings went from 9 to 48, PSP103's took 1.16 and 1.37 times the instructions, self-biased references 1.02 to 1.5, and latches, shifters and comparators changed sides.
- **Reasoning.** What Newton does with a component left unsettled is often better than a point that halving froze somewhere.
- **Evidence.** measured, `research/quick-start/settle.patch`, `logs/settle-*.tsv`, 29 December 2026.

### wire-sum One row that says what enters a whole wire: TAKEN

**2026-12-31 as a trial, 2027-01-01 built** ([C27](../../DECISIONS.md)). Its lines stood before the code.

- **What it is.** Nodes on a milli-ohm have rows of 1e3 S, whose last digit is larger than the leak, the shut junction or the femtofarad that holds them all. One node of such a wire gives up its row, and in its place stands the sum of the rows of all, formed term by term from the elements, with the wire's charge in it.
- **Why it is right.** What passes between two nodes of the wire stands in the sum twice with opposite signs, so it is left out as whole numbers, before anything is rounded. The matrix has the same solutions as before, and now it knows them; so has every small signal behind it.
- **How a wire is found.** Kruskal's order over the links: a group is closed where the next link out of it is 1e8 weaker than its strongest. Between two nodes of a device the link is a least cut, and a device's cuts are a tree's (Gomory and Hu). In the order of joining every wire, inner and outer, is a stretch of one list: one pass over the elements finds what leads out of which.
- **Measured.** 2,000 of 2,000 drawn wires with one leak right, for 1,046, 568 of them wrong in silence; 570 of 570 on shut devices for 273; 546 of 546 with a battery, a coil or an `E` inside for 341; 1 of 384 hard circuits lost beside two bare capacitors for 92. Six extracted layouts keep their point within 1e-9 V at 1.00 to 1.07 of its instructions, where the trial took 11 to 25 times. The table with what it misses is in [C27](../../DECISIONS.md).
- **What the trial had that this has not.** It wrote the sums over the matrix after every pull, looked through all groups for every row, and ran a session twice. Here the sums are contributions like any other, laid out once. And it gave the rows from the start, so that a layout could come to another state; here the climb of before chooses the state, and the rows confirm it.
- **What would reopen it.** A wire on a card, or one in a run whose transistors make it on the way: a transient is asked by its resistors alone.

