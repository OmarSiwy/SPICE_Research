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

**2026-12-22, campaign.** Its kill line (grid or iterations change) was run: the testbed takes charges and currents of an accepted point from its last iterate and evaluates nothing there, and gives ngspice's steps, rejections and iterations on every transient case, those of 10,000 transistors included. An evaluation there would add steps over iterations: 39% on `tran_chain_100` and `tran_chain_10k`, 38% on `logic_100`, 35% on `logic_10k`. On a card it would be one more launch a step (36 us, 8 ms on `tran_chain_10k`). With ce-publish the published point is after the last update, and its charges come from the same linear models: still no evaluation. [report](../../../research/campaign/evaluations/REPORT.md).

### r5-passes Step passes as few vector sweeps: TAKEN

- **What it is.** Keep the charge history as a ring of planes so an accept copies nothing, and run the predictor, the truncation test and the archive over whole vectors.
- **Reasoning.** The prototype takes 0.6 to 1.4 us a step on the chain and 3.5 to 6.5 post-layout; the core took about 10 and 53. After replay and the kernel this is what the transients' low estimates are made of.
- **Assumed; does it still hold?** Stronger with every other gain. It is per step, not per iteration, so a window does not remove it, but it can run it for many steps at once.
- **Improve or reopen.** Plan step 2: bitwise. One lane's passes in vectors and rotated planes landed with the step-control work.
- **Evidence.** prototype; partly in core. [r5 small 1. Where](../sources/r5/small/REPORT.md#1-where-the-time-goes-today-and-the-floor); [r5 check 8. Combined](../sources/r5/check/REPORT.md#8-combined-estimate-16-cores-against-stock-ngspice-at-16-threads); [PLAN Step 2](../sources/lead/PLAN.md#step-2-what-is-left-around-the-model); [DECISIONS SC3](../../DECISIONS.md#step-control-on-the-devices-charges-plan-step-0). Code: `src/solver/integrate/elements.zig`, `past.zig`.

**2026-12-22, campaign (machine).** Take. Unchanged, but judge it again after the architecture is chosen: a window of steps runs these passes for many steps at once. [report](../../../research/campaign/machine/REPORT.md)

### r5t-R1 First-order replay: TAKEN

- **What it is.** A transistor whose terminals moved at most vntol since it was last evaluated keeps its linear model: current and charge are `ref + slope x move`, and its conductances stay as they are. One reference point, current and charge an element, and a flag. After the gather compute the largest move over the unknowns it reads. Quiet: write the replayed current and charge. Otherwise append it to a pending list, evaluate the list in full vector groups and store the references. Always evaluate when it was limited or when the sign of Vds changed, since charges kink there. The reference is the last **evaluated** point, so errors do not accumulate.
- **Reasoning.** ngspice's exact-key bypass skipped only 0.06 to 4.7% on BSIM4 because each solve returns a few units of rounding noise. At vntol, 3.5 to 218 times fewer evaluations on the quiet cases, the same grid and iterations in every case, and no waveform moved by more than 5e-13 V. The remainder grows as the square of the threshold: 1.1 of tolerance at 1e-4 V, so vntol is the safe default and no new accuracy number.
- **Assumed; does it still hold?** Confirmed by three agents on two models and two engines. Its worth changed with the kernel: from 29 ms to 3.9 ms on `tran_chain_100`. The evaluation lane closed bypass for kernel devices ("a hit saves under 80 ns, and one live lane keeps its vector"); the later check measured pending lists filling 78 to 90% of the lanes and overturned that. Busy circuits gain 1.4x to 3x, not 100x. **At 10,000 devices the test itself becomes the cost**: 10 ns a device, 60 ms a run, against 4 us an iteration for the 46 that are awake; see [cA11-latency](04a-steps-and-skipping.md#ca11-latency-latency-idle-regions-cost-nothing-discarded-on-busy-circuits-an-option-where-nearly-all-sleep).
- **Lesson.** Two. Round 3's version compared bits and was retired by its own kill line; loosening the key to a tolerance the user already set made it the best lever for quiet circuits. And the written algorithm lacked the Vds rule its code had: an independent rebuild found an error of 5.2e-8 V without it.
- **Improve or reopen.** Kill line: under 1.3x fewer evaluations on random logic, or any change of step or iteration count. A latch at its trip point was not tested beyond the SRAM deck. PSP103's kinks are unknown.
- **2026-12-22, testbed.** `logic_1k` 1.86x fewer evaluations, `logic_100` **1.22x: under the 1.3x line on the small circuit**. The testbed's builder named `logic_1k` in the line only after seeing that; the original said "random logic" without a size. Read it as: passes at 1,000 transistors, fails at 100.
- **Evidence.** prototype, confirmed independently. [r5 timeloop 2.1 R1](../sources/r5/timeloop/REPORT.md#21-r1-first-order-replay); [r5 small 2. Independent](../sources/r5/small/REPORT.md#2-independent-check-of-timeloops-r1); [r5 check 7. Interactions](../sources/r5/check/REPORT.md#7-interactions); [PLAN Step 1](../sources/lead/PLAN.md#step-1-the-three-that-move-everything). Code: PLAN 1C; `src/solver/nonlinear/bypass.zig`; examples `replay_first_order.py`, `replay_lanes.zig`.

**Added 2026-12-22 (check), two facts from ESpice that no lane kept.**

- **ESpice closed the replay of charge as `q0 + C0 dx` as unsound** ([13, C4 first look](../sources/espice/13-implementation.md#wave-5-binary-c4-first-look)): the error is half the second derivative times `dx` squared, and the integrator multiplies it by `2/dt`, about 5e-10 A against an `abstol` of 1e-12. That is this method's own formula. It holds here only because the move allowed is `vntol` (1 uV) and not `reltol` times the voltage (1 mV): the square makes it about a million times smaller (argued; r5 measured a worst remainder of 4.6e-12 V equivalent). **So the threshold may never be loosened to `reltol`,** and a step near `delmin` deserves its own test, since the factor `2/dt` was only exercised at the cases' steps.
- **When it pays.** A hit pays when the hit rate passes `(mu - 1) / (mu - rho)`, `rho` the cost of a hit and `mu` of a miss in evaluations ([13, Wave 5](../sources/espice/13-implementation.md#wave-5)). With a test of 10 ns and an evaluation of 90 that is 11% of devices quiet; past L2, at 18 ns, 20% (arithmetic). ESpice adds a rule: such costs must be constants of the **model**, compiled in, never read from the machine file, or two machines publish different bits for one circuit.

**2026-12-22, campaign.** Classed by the added error: inside its limit on all 28 shared cases and five large ones, at ngspice's own distance, to a thousandth, on most. At 10,000 transistors: `logic_10k` 4.41x fewer evaluations, `sram_10k` 1.44x, `ring_10k` 2.07x, `tran_chain_10k` 348x, `tran_post_2k` 180x. On a card replay pays only packed and above 23,000 to 52,000 devices a launch (CORE-COMPACT). [report](../../../research/campaign/evaluations/REPORT.md).

### r3-P1 Bypass that admits the first iterate: DISCARDED (kept as a pin)

**Settled 2026-12-22 (check): `pinned only`.** One lane wrote `closed: measured`. Both are half of it: the code is there (`bypass=bit_equal`) and it measured 0.06 to 4.7% on BSIM4, far under its 30% line. It stays only as the threshold-zero oracle of replay (r5t-R1).

- **What it is.** Skip a device whose inputs are bit-equal to its last evaluation, on any iterate including a step's first.
- **Reasoning.** The first iterate is 33 to 43% of evaluations and SPICE never tests it. On a toy it cut evaluations a further 1.6 to 19 times. On BSIM4 bits almost never repeat: 0.06 to 4.7% skipped, so its kill line retired it.
- **Assumed; does it still hold?** Superseded by [r5t-R1](04a-steps-and-skipping.md#r5t-r1-first-order-replay-taken), which kept its half that worked (the first iterate) and changed the key.
- **Improve or reopen.** Remove it when replay lands, or keep it as the threshold-zero oracle.
- **Evidence.** measured in core. [r3 prelayout P1. Bypass](../sources/r3/prelayout/REPORT.md#p1-bypass-that-admits-the-first-iterate); [FIDELITY 1. The fidelity table](../sources/lead/FIDELITY.md#1-the-fidelity-table); [DECISIONS RM1](../../DECISIONS.md#the-remaining-items-plan-phase-7). Code: `src/solver/nonlinear/bypass.zig`.

**2026-12-22, campaign.** The testbed agrees: even at vntol, three orders looser than a bit, busy circuits keep 54 to 85% of their evaluations. [report](../../../research/campaign/evaluations/REPORT.md).

### r3-dedup Unique-state evaluation (P2): DISCARDED (ruled out by the owner: a patent lies near)

- **What it is.** Evaluate each distinct pair of instance class and terminal voltages once and let every other instance read the result.
- **Reasoning.** 13 times fewer evaluations on a toy SRAM and 2.1 on a chain (first reported as 6; the audit could not reproduce it), nothing on analog. In the core it takes 12% off a transient chain and adds 8 to 11% on sweeps. The evaluation lane then closed everything of its kind, since a hit saves under 80 ns.
- **Assumed; does it still hold?** That reason was overturned for replay because awake devices are packed into full vectors, and the same packing would serve representatives. What it still could win is arrays: 10,000 cells in a few distinct states. But replay already takes the quiet ones.
- **Improve or reopen.** On `sram_10k`, count distinct keys at vntol among the devices replay leaves awake. Dead under 2x.
- **Evidence.** measured, toy; measured in core on chains and sweeps. [r3 prelayout P2. Unique-state](../sources/r3/prelayout/REPORT.md#p2-unique-state-evaluation); [round-3 audit 1.2 Mismatches](../sources/lead/round3-AUDIT.md#12-mismatches-stated-value-against-observed-value); [FIDELITY 1. The fidelity table](../sources/lead/FIDELITY.md#1-the-fidelity-table); [r5 evaluation 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates). Code: `src/solver/nonlinear/bypass.zig`.

**2026-12-22, campaign.** Its line (under 2x fewer distinct states among the devices a replay leaves awake, on `sram_10k`) is passed by far: 2,432,000 awake devices at vntol stand in 5,551 distinct states. Built behind a replay (option `distinct` of ce-trust: awake devices of one card within a set distance share one evaluation, its linear model moved to each one's level): `sram_10k` 146x fewer, `ring_1k` 14x, `sampler_1k` 1.02x, `logic_1k` 1.02x, with the same steps and iterations and the same error to five digits. **Not taken:** every cell of these arrays holds the same bit and every ring of one length starts at the same instant, so the count flatters it; and on logic the hash costs more than it finds. On 16 cores the evaluation of `sram_10k` behind r5t-R1 is 15 ms a run, so it is worth a second look there. On a card the sort costs more than the launch it shortens (D-RM4). [report](../../../research/campaign/evaluations/REPORT.md), `logs/distinct.txt`.

**2026-12-28, counted again at today's costs, and the two questions it left are answered** ([repeats](../../../research/repeats/README.md)). Every iterate of a run, among the transistors that the budget leaves awake, states in one box of 1 uV: `sram_10k` 367 times fewer, with **random data in its cells 137**, `sense_amp_column` (random data, resistance in the bit lines) 92, `ring_10k` 186; `sampler_10k` 1.19, `logic_10k` 1.10, `digital_pll` 1.14, `caravel_clocking` 1.40, `mesh_600` 1.02. To the bit `sram_10k` has 7.9 and with random data 1.01, so the old exact key did miss it. **With every width off by up to 2%: 1.00 everywhere**, for no two transistors have one card.
- *What it can save.* An evaluation is 1,500 to 2,100 instructions, to find its double 72 (`same.c`), to copy the double's line some 250 (estimated from the columns). With evaluation's share of the cycles that is at most 1.85 times on `sram_10k`, 2.0 on `ring_10k`, 1.4 on `sense_amp_column`, 1.07 on `sampler_10k`, 1.01 on `logic_10k` and `digital_pll`, 1.04 on `caravel_clocking`. Where nothing repeats it costs 3 to 5% of the evaluation, 1% of a run of logic and up to 3% where nearly all is evaluation.
- *How it would be built.* Between the collection of the awake and their packs (`replay.zig`, `linearize`): one of each state is evaluated, the others take its point, its line and what it showed, and are carried along that line like any that sleeps. So each keeps its own first-order part, and that is what makes it safe: a latch let go at its middle grows from the difference of its halves, which a plain copy of the currents would wipe out for good.
- *What in it is independent.* Each transistor's key (lanes), each card's table (cores, a batch a worker; the lowest number stands for a state, so the bytes are the same at every count), the evaluations and the copies as today. Only the insertion within one table is a chain.
- *Verdict.* After [rep-fold](#rep-fold-a-circuit-folded-by-its-symmetry-taken), which takes nearly all of it without any tolerance; what is left to this is a memory with random data and one size of cell. And US 8,832,635 (cell groups whose model values are stored by voltage state; shown active to 2032-12-10) lies near: the owner decides before anybody builds.

**2026-12-28, ruled out.** The owner: "state the patent in BLOCKED_OPTIMIZATIONS.md, and lets not implement it". [The page](../../BLOCKED_OPTIMIZATIONS.md). The numbers above stand; [rep-fold](#rep-fold-a-circuit-folded-by-its-symmetry-taken) is not touched by it.

### r5t-C12 ngspice's own bypass option: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed: the same option as ng-bypass, judged there: 1.6 to 3.3 mV of error on any machine, for 4 to 6% of the loop at most (priced). Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** SPICE's tolerance-keyed bypass with `bypass=1`.
- **Reasoning.** Skips 24 to 35% of evaluations, adds up to 8 iterations and moves waveforms 1.6 to 3.3 mV. It tests currents and voltages with looser rules and keeps the wrong reference.
- **Assumed; does it still hold?** Holds.
- **Improve or reopen.** None.
- **Evidence.** measured on ngspice. [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates); [build brief 2.2](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice).

### cA11-latency Latency: idle regions cost nothing: DISCARDED on busy circuits; an option where nearly all sleep

- **What it is.** An event queue wakes devices only when a node they read has moved; a region at rest is neither tested, stamped nor refactored. Gnucap is built on this. On the shared circuit, once settled, 200 steps needed no evaluation at all. Work follows activity, not circuit size.
- **Reasoning.** No round weighed it: ESpice closed "exact latency for the charge and limit passes" alone, and round 5 said of this family "what stays is 3 ns a quiet device".
- **Assumed; does it still hold?** **That sentence is out of date.** With 76 ns evaluations and replay, the test of quiet devices costs 10 ns each at 10,000 devices, about 60 ms of a run whose awake evaluations cost under 3 ms. A test a node (5,000 comparisons) and a list of the devices each node wakes would cut it by tens.
- **Improve or reopen.** On `tran_chain_10k`: keep a reference voltage a node; when a node moves more than vntol from it, wake its devices and reset it. Count woken devices against replay's, and time the test. Two traps. Quiet devices' stamps must be read from their own cells, since a pre-summed matrix of them is ruled out (O-BA). And a row may be skipped only if nothing it reads moved, so rounding noise must not wake it. Kill line: under 3x less time in the test at 10,000 devices, or any changed iteration count.
- **Evidence.** measured, toy (evaluations only); the rest argued here. [A11 3. Event-driven](../sources/collection/analyses/11-relaxation-and-event-driven.md#3-event-driven-simulation-bypass-and-latency); [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates); [r5 check 7. Interactions](../sources/r5/check/REPORT.md#7-interactions); [build brief 2.2](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice); [PLAN Binding rules](../sources/lead/PLAN.md#binding-rules). Code: PLAN 1C is where it would go.

**2026-12-22, campaign.** Built and timed. Every node keeps the range inside which all devices at it may replay; one comparison a node finds the nodes that left it, and only their devices are tested. It evaluates exactly the devices r5t-R1 does (none missed in a check of every device). Timed on two EPYC 9654, one core, r5t-R1's rule: on `tran_chain_10k` the test falls 3.7x (44 to 12 us a round), test and replay together 10 to 11x. On `logic_10k`, `ring_10k` and `sram_10k` it is **0.28, 0.31 and 0.15x: slower**, because where a fifth or more of the nodes move, going through their devices and renewing the ranges costs more than testing all in vectors. Its line asked 3x on the chain and on `logic_10k`: **failed**. With the wider radius of ce-trust 0.7 to 0.8x on the test alone and 2.0 to 2.3x with the replay counted; ce-budget's rule was not timed. The price it was meant to beat was also lower than believed: 1.5 to 4.7 ns a device for the test, 8 to 12 for the replay. On a card the node test is a launch and the list another, 4.2 us against at most 1.5 us that a shorter evaluation saves at 10,000 devices. [report](../../../research/campaign/evaluations/REPORT.md), `logs/timing_epyc.txt`.

### r5t-R5 Partial refactor: DISCARDED

- **What it is.** Redo only the factor columns below a changed stamp.
- **Reasoning.** Under a shallow ordering a normal iterate redoes 1.4% of columns on `tran_post_200` and 0.2% on `tran_post_2k`. It competes with the lane factor, which packs rows from all over the circuit into one group, so one changed row redoes eight. The most it could save is 2.8 and 41 ms.
- **Assumed; does it still hold?** Those savings were priced on a whole factor of 6 us at 1,094 unknowns. Above 10,000 unknowns with few moving nodes it is a different case. ESpice closed it on dense fills, where the redo reaches 99% of the work.
- **Improve or reopen.** At 10,000 unknowns and more, with [cA11-latency](04a-steps-and-skipping.md#ca11-latency-latency-idle-regions-cost-nothing-discarded-on-busy-circuits-an-option-where-nearly-all-sleep): both need the list of changed rows. Dead if the lane factor is under twice its cost.
- **Evidence.** measured counts; the competition argued. [r5 timeloop 2.4 R5 and R6](../sources/r5/timeloop/REPORT.md#24-r5-and-r6); [r5 check 7. Interactions](../sources/r5/check/REPORT.md#7-interactions); [build brief 2.2](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice).

**2026-12-22, campaign.** What it would save is gone: with Y5c a transient has 12 to 24 factors. On `logic_10k` they are 6% of the linear part, on `digital_pll` 6% (22.7 of 383 ms), on `mgmt_protect` 9%, and none of them is a refactor of nearly the same matrix: each is for another length of step, which changes every row with a capacitor. [report](../../../research/campaign/matrix/REPORT.md).

### r5-valuesonly Values-only last iteration: DISCARDED (for r3-P3)

**2026-12-28: stays closed, for a stronger reason.** With replay the slopes of a step's last evaluation are what carries the transistor through the next steps. They cannot be left out; on FinFETs, where they are 59% of the statements, neither. [tran](../../../research/tran/README.md)

- **What it is.** Keep the factor for the confirming iterate and evaluate currents and charges without derivatives.
- **Reasoning.** It needs an accuracy number for how long a factor may be held, so it is off by default and the owner's to allow. Gain: 61 against 78 ns on the devices replay leaves awake, and one factor.
- **Assumed; does it still hold?** Shrunk by the kernel, as [r3-P3](03-operating-point-and-newton.md#r3-p3-residual-confirmed-step-open-passed-with-ce-publish-the-owner-decides).
- **Improve or reopen.** As [r3-P3](03-operating-point-and-newton.md#r3-p3-residual-confirmed-step-open-passed-with-ce-publish-the-owner-decides).
- **Evidence.** prototype. [PLAN Not built](../sources/lead/PLAN.md#not-built-and-why); [r5 evaluation 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates).

**2026-12-22, campaign.** The mild form of r3-P3 (option `only_last`): holding the factor for the confirming iterate alone saves 1.36x of the factors on the busy group and 1.29x on `logic_1k`. With ce-publish r3-P3 is inside the accuracy limit too, and saves twice as much. [report](../../../research/campaign/evaluations/REPORT.md).

### r2-B5 Step machine: TR-BDF2 chosen by cost: DISCARDED

**2026-12-23, taken out (DECISIONS SC15).** As the default beside a digital block it needs 1.58 times the trapezoid's iterations at equal error on 48 families of circuits, and nothing else chose it. Cheaper on three of 82.

**Settled 2026-12-22 (check): `built`.** Lanes disagreed (gpu: pinned only). Since 5d61a87 on `main` the planner itself chooses it for a transient with digital primitives and no oscillator hint (`plan/registered.zig`); it was pinned only before that.

- **What it is.** A one-step second-order method with an embedded error estimate that needs no restart after a breakpoint, chosen only where a step costs more than its solves. A trapezoid stage to `t + gamma h` and a BDF2 stage to `t + h`, `gamma = 2 - sqrt 2`, both with the same matrix weight. Rule: it beats the trapezoid when (cost outside Newton a step) x (steps saved) > (cost of an iteration) x (iterations added).
- **Reasoning.** At matched accuracy it takes 2.0 to 2.6 times fewer steps on edge-dominated toys at equal iterations, but 1.2 to 1.4 times more iterations on analog-active ones. In the core: 1.53 to 1.91 times fewer steps for 1.01 to 1.36 times the iterations. On mixed-signal toys of 10 to 10,000 gates 2.0 to 3.7 times fewer steps. On an oscillator-driven loop it loses: 1.6 times the iterations.
- **Assumed; does it still hold?** **The rule needs new inputs.** Kernel and replay cut an iteration to 3 to 4 us, while the core's step passes still cost 10 to 53 us, so by the rule TR-BDF2 now wins on analog decks too, until those passes are fixed (they fall to 1 to 6 us in the prototype, and the trapezoid wins again). For a sequential chain it is no help: the chain is iterations, and it adds some.
- **Lesson.** Round 1 quoted 165 steps against 583 at unequal accuracy; round 2 repeated it at equal accuracy and half the claim fell. ngspice's own trapezoid and that run differ by 1.94 against 3.8 mV.
- **Improve or reopen.** ESpice's 52-edge deck at matched accuracy on BSIM4 was never run. Re-measure both costs in the rule after plan step 2.
- **Evidence.** measured in core on toys. [round 2 B5](../sources/lead/RESEARCH-challengers-v2.md#b5-one-step-machine-with-dense-output-a-cost-rule-for-the-integrator-events-located-on-the-interpolant-a-defect-audit-fuses-a9-a10-event-prediction); [round 2 A9](../sources/lead/RESEARCH-challengers-v2.md#a9-tr-bdf2-with-a-commitrollback-protocol-weakened-the-protocol-stands-the-speed-claim-does-not-survive-matched-accuracy); [DECISIONS T10](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2); [DECISIONS T11](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2); [r4 dynamics 3.3 Results](../sources/r4/dynamics/REPORT.md#33-results); [build brief 2.2](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice). Code: `src/solver/integrate/step_machine.zig`; admitted by a digital share; example `trbdf2_dense_event.py`.

**2026-12-28, does the reason hold under a free step? Yes, by arithmetic and a bound.** On a smooth stretch its error a step is 0.040 h^3 of the third derivative, two trapezoid steps of half the length make 0.021: at equal error 1.39 times the stages, whatever holds the step. What it saves is the restart behind a corner. The known grid of [fs-control](#fs-control-better-estimators-and-controllers-of-the-step-open-not-for-logic) spends one short step there, and on logic it still needs 0.90 of the trapezoid's work with the answer known beforehand. Gear 2, 0.222 h^3 for 0.083, asks 1.63 times the steps. Radau of order 5: not measured; order 3 needs 0.75 to 0.98 of the steps on logic, for corners hold them, and Radau's step costs three evaluations an iteration.

### r2-starter TR-BDF2 only as a starter after a breakpoint: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, counted: 0.92 to 1.23x in iterations, no reliable gain, the same counts on any machine.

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
- **Evidence.** built. [round 1 A9](../sources/lead/RESEARCH-challengers.md#a9-restart-free-one-step-integration-with-a-commitrollback-device-state-protocol); [build brief 4.4](../sources/lead/circuit-core-build-prompt.md#44-device-contract); [DECISIONS T16](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2). Code: `src/base/events/state.zig`.

### r2-event Events located on the dense output: TAKEN

- **What it is.** Find a threshold crossing as a root of the step's interpolant, check it with one evaluation, and cut the step there.
- **Reasoning.** No rejected step and no extra solve. Conventional practice spends 2 to 4 solves a crossing. All 51 of 51 crossings were found on a toy, to 1.3 to 5% of a step. Locating is the small part: an incumbent's event rejections are 1.8 to 2.6% of attempts; not restarting afterwards is what saves steps.
- **Assumed; does it still hold?** Holds. **Owner rule O-TI: never solve jointly for the state and the crossing time** (US 8,437,988). If the check fails, reject and take the step again clipped to the located time.
- **Improve or reopen.** None.
- **Evidence.** measured, toy; built and tested. [round 2 B5](../sources/lead/RESEARCH-challengers-v2.md#b5-one-step-machine-with-dense-output-a-cost-rule-for-the-integrator-events-located-on-the-interpolant-a-defect-audit-fuses-a9-a10-event-prediction); [DECISIONS O-TI](../../DECISIONS.md#the-registered-items-and-the-time-loop); [DECISIONS T8](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2); [r3 timescales 4.4 Cost model](../sources/r3/timescales/REPORT.md#44-cost-model-of-the-boundary-from-the-counts-above); [r3 literature 1.5 Defect](../sources/r3/literature/REPORT.md#15-defect-control-dense-output-event-location-bears-on-b5). Code: `src/base/events/locate.zig`, `src/solver/integrate/dense_output.zig`.

### r2-defect Defect audit with a charge ledger: DISCARDED

**2026-12-23, gone with the step machine (DECISIONS SC15).** It audited that integrator's steps alone, and nothing read its number.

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

### r1-A14 One solve a step: linearly implicit methods: TAKEN (as c-ros3p)

**2026-12-22, campaign (no worse).** The question left open here is answered on real transistors. At first order one solve a step errs 2.2 times ngspice on logic; at third order with an error estimate it errs less than ngspice on every case. See [c-ros3p](04a-steps-and-skipping.md#c-ros3p-one-factor-three-solves-and-two-evaluations-a-step-taken-a-processors-accuracy-choice-not-the-default). [report](../../../research/campaign/steps/REPORT.md).

**2026-12-22, campaign, both paths.** Its own text asked to be judged again, and the steps batch did so under another name: `c-ros3p` is this idea at third order, with 2.0 to 2.7x fewer factors at less error. Taken on one to four cores. On a card the chain decides: one step at a time the loop of `logic_10k` is priced at 113 ms on an H100, 2.7x less is 42, and the window needs 21.5; a method that has no iterates has nothing to overlap. The old discard compared at unequal error, as this page says. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Rosenbrock-type methods take a fixed number of solves a step and no Newton loop; the simplest is one Newton iteration a step, accepted. The step is held by an error estimate of the whole step, not by Newton's convergence. A W-method may even use an old Jacobian.
- **Reasoning.** On four toy circuits one solve a step cost 0.24 to 0.37 of Newton with **equal error on three** and 2.2 times the error on logic; on that it was called unsound and entered the dead list. ESpice's exponential relative takes 1.06 to 8.1 times the trapezoid's steps with 130 to 870 times better accuracy, at no matched point.
- **Assumed; does it still hold?** **This discard should be re-judged first.** It was priced as evaluations saved. Under the owner's question it halves the dependent chain or better: 231 to 462 solves instead of 589. An error 2.2 times larger is bought back by about 1.3 to 1.5 times more steps at second or third order (my arithmetic), which still leaves a chain 1.7 to 2 times shorter. It combines with a window, where each round is already one Newton iteration of every step. It is a mode: it will not reproduce ngspice's points.
- **Lesson.** Discarded at unequal accuracy. The same mistake in the other direction made TR-BDF2 look twice as good as it was. Compare methods on work against error, never at one tolerance.
- **Improve or reopen.** `small`'s transient engine with a second-order Rosenbrock method and its embedded estimate, on `logic_100` and `tran_chain_100`, against the fine-step reference: dependent solves against error. Dead if the chain at equal error is over 0.7 of Newton's.
- **Evidence.** measured, toy, not at matched accuracy. [r3 prelayout 2. Newton-level](../sources/r3/prelayout/REPORT.md#2-newton-level-modes-measured-here); [round 1 A14](../sources/lead/RESEARCH-challengers.md#a14-linearly-implicit-steps-for-ensembles-fixed-work-per-lane); [build brief 2.5](../sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research); [round-3 audit 5.4 Dead](../sources/lead/round3-AUDIT.md#54-dead-measured-and-reproduced-here-unless-marked).

### r5s-D7 Many small steps of one iteration each: DISCARDED

**2026-12-22, campaign.** Every step is accepted after its first solve, whose update is taken; tighter tolerances give the smaller steps the idea asks for. It passed its line, which asked only for iterations at equal error in the mean of a group (2.29x on quiet, 2.19x on busy, 1.80x on truncation, 1.73x on gain). Case by case it is **worse:** over the added-error limit on 17 of 20, by up to 316 times (`chain_analog`), 83 times on `sampler_100`. Against ngspice at the same tolerance its total error is still larger on 15 of 20 at a half and on 13 of 20 at a quarter, so finer steps do not buy it back: the error of one iteration falls with the step no faster than ngspice's own truncation. [report](../../../research/campaign/iterations/REPORT.md).

**2026-12-22, campaign, both paths.** On a card: closed, priced: one solve a step is 39 ms for the 101 steps of logic_10k on an H100 before a single step is added, against 21.5 for the window; and it asks for more steps, each waiting for the last. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Game physics' sub-stepping: divide a step and take one Newton iteration in each part.
- **Reasoning.** Closed on [r1-A14](04a-steps-and-skipping.md#r1-a14-one-solve-a-step-linearly-implicit-methods-taken-as-c-ros3p)'s 2.2 times error, with "no new evidence".
- **Assumed; does it still hold?** Rests on the same unequal comparison. As stated it lengthens the chain of steps, so the higher-order one-solve methods are the form worth testing.
- **Improve or reopen.** With [r1-A14](04a-steps-and-skipping.md#r1-a14-one-solve-a-step-linearly-implicit-methods-taken-as-c-ros3p).
- **Evidence.** argued. [r5 small 3. Candidates](../sources/r5/small/REPORT.md#3-candidates).

### cA12-exp Exponential integrators: DISCARDED (its gain is the order's: c-ros3p)

**2026-12-22, campaign (worse).** A third-order exponential Rosenbrock step on charges, with exact dense phi functions, so the best any Krylov method can do. One linearisation a step and no Newton: at one setting (loose=60) 2.0 to 3.4x fewer factors than ngspice on five small circuits with 0.13 to 0.74 of its error, and wrong by 8 to 92 times it on a smooth amplifier. **What it taught.** The gain is the order and the single linearisation, not the exponential: [c-ros3p](04a-steps-and-skipping.md#c-ros3p-one-factor-three-solves-and-two-evaluations-a-step-taken-a-processors-accuracy-choice-not-the-default) keeps both for three solves. [report](../../../research/campaign/steps/REPORT.md).

**2026-12-22, campaign, both paths.** On the CPU: closed, measured: 1.88x fewer steps on the busy group against a line of 2x, at 20 solves a step; c-ros3p has the gain for 4. On a card: closed, counted: at 1.88x fewer steps and 20 dependent solves a step logic_10k would wait over 1,000 times, against 198 for the window.

- **What it is.** Solve the linearised circuit exactly over a step by the action of a matrix exponential, so error comes only from the change of the Jacobian; no Newton loop.
- **Reasoning.** On the two-state toy 5 to 17 times more accurate than the trapezoid at every step size. Obstacles: the exponential's action needs 10 to 30 solves a step, `C` is singular in MNA, and strong nonlinearity limits the step. Round 5: "nothing left to save here; the grid is ngspice's". ESpice's linear route was wrong on pulse edges by 50 to 89,000 times tolerance.
- **Assumed; does it still hold?** "The grid is ngspice's" is a rule, not a property. But most steps on the quiet decks sit at the largest allowed step, so larger steps are not on offer there, and 10 to 30 dependent solves a step lengthen the chain. The case left is a large linear network with slow sources, where one factor serves the run.
- **Improve or reopen.** ESpice's open item: nonlinear exponential steps against the trapezoid at matched accuracy.
- **Evidence.** measured, toy. [A12 1.2 Walk-through](../sources/collection/analyses/12-exponential-integrators-and-mor.md#12-walk-through-the-reduced-two-state-circuit); [A12 1.3 The practical](../sources/collection/analyses/12-exponential-integrators-and-mor.md#13-the-practical-obstacles); [r5 timeloop 1. Candidates](../sources/r5/timeloop/REPORT.md#1-candidates); [round 1 A12](../sources/lead/RESEARCH-challengers.md#a12-mode-cached-piecewise-linear-exponential-engine).

### r1-A12 Piecewise-linear engine with cached modes: DISCARDED (no ringing converter among the targets)

**2026-12-22, campaign (exact for linear segments).** Between edges a filter is so smooth that TR-BDF2 with located events also takes 2 to 3 steps a cycle, below 1 mV. With 2 nH and 500 pF ringing at the switch node an edge costs it 82 steps at 160 mV of error and 165 at 36 mV, where the exact propagator takes one stretch. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** Devices as linear segments; between switching events the circuit is linear and advances exactly; one propagator is cached for each pattern of switches.
- **Reasoning.** Two to four events a cycle instead of tens to hundreds of steps. It is a commercial idea (SIMPLIS), found to be known in round 3. Accuracy ends with the segments, so it is a modelling choice of the user's.
- **Assumed; does it still hold?** No cost was ever measured. Not for BSIM4 circuits.
- **Improve or reopen.** A buck converter with ideal switches: steps and error against the event path. Only if converters become a target.
- **Evidence.** argued; commercial prior art read in part. [round 1 A12](../sources/lead/RESEARCH-challengers.md#a12-mode-cached-piecewise-linear-exponential-engine); [r3 literature 1.8 Piecewise](../sources/r3/literature/REPORT.md#18-piecewise-linear-and-event-driven-analog-bears-on-round-1s-a12).

### r4-Y5 Implicit-explicit splitting: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed: one pass has 40 to 80 times the trapezoid's error and two passes diverge above 0.8 ps on real structure; both belong to the method, not to the machine. With Krylov in place of the passes it is taken there (cg-couple by=pencil).

- **What it is.** Treat stiff linear wires implicitly and transistors explicitly, in one pass or two.
- **Reasoning.** One pass had 40 to 80 times the trapezoid's error. A fixed two-pass form contracts at 1.3 at 1 ps and 12.8 at 10 ps on real structure, that is, it diverges.
- **Assumed; does it still hold?** Holds: transistors on a wire are as stiff as the wire.
- **Improve or reopen.** None.
- **Evidence.** measured. [r4 crossfield2 5. Implicit-explicit](../sources/r4/crossfield2/REPORT.md#5-implicit-explicit-and-operator-splitting-integrators); [build brief 2.5](../sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research).

### es-ltra Vectorised history convolution for lossy lines: TAKEN (as a sum of exponentials)

- **What it is.** A lossy line sums a kernel over every accepted point. Take the sum in vectors along the history (rounding), or across the lines of one circuit in index order (exact).
- **Reasoning.** ESpice's issue 252. The cost grows with the square of the step count and no other lever touches it; a card loses 88x on one line (ES-HIST), so the host form is the one that matters.
- **Assumed; does it still hold?** The core cannot run a lossy line yet: `ltra`, `txl` and the coupled lines declare `setupInstance`, which the mapping refuses (BN-Models).
- **Improve or reopen.** When a line model runs. Two gates: transmission-line circuits, and the stale-cache cases ESpice names.
- **Evidence.** [ESpice 06, Per issue](../sources/espice/06-open-issues.md#per-issue). Added 2026-12-22 by the check: no row, verdict or topic held it.

**2026-12-22, campaign.** Prototyped outside the core (`lossy.cpp`), on the RC line without end, whose kernel has the same long memory and a known answer (right to 1e-14). A line and step at 1,000 points on EPYC 9654: the loop 1,230 ns; weights once a step and each line's sum in lanes along the history 112 (11x); eight lines at once in index order 154 (8.0x); the kernel as 36 exponentials, each moved on by one product a step, **59 (21x)**, 5.8e-6 apart from the exact sum, and the same at 3,000 points where the loop needs 3,700. All three passed their lines. The lines at once have the loop's own bits only if the compiler may not fuse a product and a sum; otherwise 4e-16 apart. The first two still grow with the square of the steps. On a card one queued launch costs 2.1 us, or 36 lines of the last form on one core, so it pays above some hundreds of lines. [report](../../../research/campaign/evaluations/REPORT.md).

### line-k Coupled coils, any number of them: OPEN

- **What it is.** A pair of coupled coils as an instance of `kinduc.va`, whose terminals are the coils' currents.
- **Reasoning.** The model is there and its partials are constant. Two things are missing: a terminal that is a current, and a table that adds each pair's part to the flux of its coils, which ngspice tests whole (`indtrunc.c:24`).
- **What would improve or reopen it.** Its turn: after the RF cards and Monte Carlo.
- **Evidence.** [The plan](../../../research/lines/README.md), 24 December 2026, from ngspice 47's source and ours; nothing built.

### line-t A line without loss by its travelling waves: TAKEN

- **What it is.** Each end of the line is its impedance and a voltage that the other end sent one delay ago.
- **Reasoning.** Within a step the two ends do not touch, so nothing iterates there, and their currents leave the held matrix as a coil's do.
- **What it assumes.** No step over half the shortest delay: past it an end would read what is not known. A line of 1 ps makes 10,000 points of 5 ns.
- **What would improve or reopen it.** A line far shorter than the step, read from the step's own end, which joins the ends in the matrix; ngspice cannot run such a deck.
- **Evidence.** [The page](../../../research/lines/README.md); DECISIONS T17; `tests/lines.zig`.

### known-wave A step as far as the wave that arrives is straight: TAKEN

- **What it is.** What arrives at an end is known for a delay ahead. The step goes to the last of its known points before one that leaves a straight line from here by more than a tenth of `reltol` times the largest wave, plus `vntol`.
- **Reasoning.** ngspice asks each point whether the slope has changed there and sets a breakpoint one delay on. Rounding sets such corners too, each comes back as several, and they crowd; and an edge's end that changes the slope by less than the ratio asked for is none: 177 mV between two points of `ltra1_1_line`. No threshold in volts mended both.
- **Class.** `no worse` on three drivers and the corpus's twelve decks with `O` and `Y`; behind two drivers of SkyWater's 1.34 to 1.59 of ngspice's rms at the same card, at a fifth to an eighteenth of its points. Missed there and taken.
- **What would improve or reopen it.** The sender's own turn: a driver without charge between two points of its input is bounded by nothing but the longest step.
- **Evidence.** The table in [the page](../../../research/lines/README.md); DECISIONS T17.

### line-o A lossy line as sums of exponentials: TAKEN

- **What it is.** The line's wave admittance and what a wave loses, each as a sum of exponentials over the one cut both have, from `-R/L` to 0, with weights by formula. A term is a resistor and a capacitor in series, so a netlist can say it; or it is a number beside line-t's waves, moved on by one product a step.
- **Reasoning.** ngspice's LTRA sums over the whole past at every step: 419 thousand instructions a point at 1,070 points, 3,854 at 10,040. The parts take some 100 at any length, and are nearer the exact answer at every step size tried. With a hundred beside ten thousand transistors the parts are 1.44 of ideal lines, 70 unknowns each, and the line drawn before allowed 1.3; as numbers beside line-t's waves they add no unknown.
- **What it assumes.** `R/L` over `G/C`, and an inductance: a line of R and C alone has no gap at the cut's end and needs its own poles.
- **What would improve or reopen it.** The parts, if somebody needs a lossy line where the core has none: they are in `loss.py`, tested.
- **Evidence.** [The page](../../../research/lines/README.md) and `research/lines/loss.py`; DECISIONS T18; es-ltra for the second form's times.

### ce-publish Publish the point after the last update: TAKEN

**2026-12-29, taken out of the final engine (7040abab) by itself, with replay left as it is: no difference in time on any of eight circuits, one core and four, and an equal error against the careful run, 5% smaller on `ring_10k`.** So it is free, and nothing in that measure asks for it; what does is the added error on one time grid, below, by which replay's budget was judged. [leave one out](../../../research/leave-one-out/README.md).

- **What it is.** ngspice accepts a step because its last update is small, and then publishes the point without that update. This publishes the point with it: voltages x + dx, charges at that point along each device's linear model, and the charge currents that belong to them.
- **Reasoning.** The update is already computed, so it costs one assembly of values: no evaluation, no factor, no solve. What is left of Newton's error is second order in the last update in place of first.
- **Class: `no worse`.** Added error at most 0.001 of the limit on all 28 shared cases and five large ones, 10,000 transistors included; on the 12 small cases where it was printed, under 0.1% of ngspice's own. It cures the window (4.9 times over without it), ES-C2 (16.8) and r5t-C5 (2.3). It does not touch the error of the steps' lengths, the larger part, so by itself it does not bring a run much nearer the truth: the total moves either way by up to 9%.
- **Why this is not ESpice's trap 3.** They published x + dx with the charges of the old point, so the next step integrated from a charge that did not belong to its voltage, and lost 9 or 10 decks. Here charge and charge current both move: Q at the new point, and I + a (Q_new - Q_old). My own first version forgot the current's term and was up to 3.9% worse; the test that found it is the added error.
- **On a card.** One more pass over arrays already there: with the assembly it is in a launch that runs anyway, and it removes no round by itself. What it buys is a Newton that may stop sooner without loss.
- **Improve or reopen.** A model whose charge is not smooth between the two points: the corner at Vds = 0 is crossed by the update without a new evaluation. The attack cases cross it and show nothing.
- **Evidence.** measured, testbed. [report](../../../research/campaign/evaluations/REPORT.md), `ce-publish_runs.txt`, `ce-large_runs.txt`.

### ce-trust Replay in a region of trust from the last slope change: DISCARDED (class: worse)

- **What it is.** r5t-R1 with a radius from the model's own curvature in place of vntol, one number a device.
- **Reasoning.** It saves the most of all: 97,000 evaluations against 677,000 with r5t-R1 on `logic_10k`, 194,000 against 2.4 million on `sram_10k`. It survived its first kill line, which looked at ngspice's total error on busy circuits.
- **Why it is out.** Recorded at 40a2e5f as `worse`: 1.16 times ngspice's rms on an open-loop amplifier, 1.044 of its worst error on a latch near its balance, 20 times the added-error limit. At a hundredth of the share it is still 1.04 over on `crowd`. Two faults: the budget was a device's own and not the node's, and a curvature seen while the drain moved was believed for the gate.
- **Lesson.** The total error on busy circuits hid it; amplifiers and a latch did not.
- **Evidence.** measured, testbed. [report](../../../research/campaign/evaluations/REPORT.md).

### ce-budget Replay on a budget per terminal: TAKEN (with ce-publish)

**2026-12-29, the same question put to `main` 1cc14f34, which folds: it stays, by the clock and not by accuracy.** Nothing in accuracy asks for it: on 97 circuits in 40 pairs each, `latch`, `crossing`, `crowd`, `snap` and `sleeper` among them, ngspice's test along the line leaves 0.993 of the rms error on the mean, and no circuit is over 1.02. On the mean the time is equal too: 1.004 on one core and 1.001 on four over the eight circuits that meet it, 0.983 and 0.982 over the five that meet it as they come. But `pll_settled`, which does not fold, takes 1.13 and 1.08 of its time without it, `sram_10k` unfolded 1.14 and 1.12, `ring_10k` unfolded 1.11 and 1.09, and of 48 decks that replay 34 take more instructions, `crowd` 1.24 and `digital_pll_use` 1.17. `filter_bank_1k` (0.79, 0.85) and `logic_10k_awake` unfolded (0.90, 0.91) are faster without it.
**A criterion that picks, tried and dropped the same day:** ngspice's test while a run so far took at most 2.2 iterations a step. It keeps `filter_bank_1k`'s gain and costs `tran_chain_10k_rail` 1.057 and `sram_10k` 1.026 of their instructions, over the 1.02 written down before: a run's count so far is not its count at the end. The share of transistors awake tells nothing: 40% on `filter_bank_1k`, 41% on `sram_10k`. Reopen with a count that parts those two from the first steps on. [today](../../../research/leave-one-out/today/README.md).

**2026-12-29, ngspice's own test in its place, still along the line, in the final engine (7040abab): 1.013 of the time on one core and 1.003 on four, over eight circuits.** The budget pays on `sram_10k` (1.18), `pll_settled` (1.13), `logic_10k` (1.11, 1.07 in the recount) and `ring_10k` (1.08); it costs on `filter_bank_1k`, 0.80 of the time without it at a third of the error, and on `logic_10k_awake`, 0.89. Replay itself is worth 1.75. It stays: the circuits built to break skipping (`latch`, `crossing`, `crowd`, `snap`, `sleeper`) were not among the eight, and the plain test has no bound at a node. Reopen with those five; it would save 164 lines and 144 bytes a transistor. [leave one out](../../../research/leave-one-out/README.md).

**2026-12-22, built in the core as a pin (`bypass=budget`), one step at a time.** `a-timed`'s evaluations to 0.1% and the loop's steps on 25 cases and two layouts, error at most a tenth of the limit. Whole runs on one core over the loop with the held factor: 2.08x on `tran_chain_10k`, 1.40 on `logic_10k`, 1.30 on `ring_10k`, 1.21 on `sram_10k`, 1.10 on `caravel_clocking`, **1.03 on `digital_pll`, where 1.4 was asked** (BENCH 35). `a-timed`'s 2.3x on `logic_10k` was over a loop that learns while it replays nothing. Off by default: it publishes the updated point, and which point is published by default is the owner's to decide. Not in the window yet.

- **What it is.** The rule and its proof stand in the file's header. For each terminal the current's remainder may be `theta t (g + c / T)` and the charge's `theta t c`, with g and c the device's own diagonal entries, t ngspice's tolerance at the node and T the length of the run. Curvature is kept by direction; a direction not lately moved in may move 1 uV.
- **Which bound protects the answer.** The node's: the shares of all devices at a node add up to at most its diagonal, so 200 replaying devices share one budget. The curvatures are estimates, so single devices do pass their own share: ten times in some 41 million audited replays of twelve unseen circuits, by up to 2.43. No node's sum passed 0.46 of its budget. The 2 / h of the integrator multiplies charge error and capacitance alike and drops out.
- **It decides whether a device is evaluated, not when Newton stops**: ngspice's test does that, unchanged.
- **Lines.** First (theta 0.001; not above ngspice's total error by however little, 2.7x on the busy group): failed. Second (the largest theta inside every limit, alone): 0.003, with 2.90x on `logic_1k` and 6.97x on `logic_10k` but 2.00x on `sram_10k` (2.2 asked) and 2.87x on `ring_10k` (3.1): **failed**. With ce-publish at 0.03 it met every number (8.5, 2.5 and 3.4x at 10,000 transistors, 0.10 of the limit at worst on 33 cases), but the setting was found on those cases. Third, on twelve circuits it had not seen, committed before they were made (`own.py`, UNSEEN: other seeds, sizes and widths, supplies of 1.0 and 0.7 V, wires, a mesh, an analog chain): inside on all, 0.039 at worst, and 1.90, 1.60 and 1.70 times fewer evaluations than r5t-R1 on logic, SRAM and rings of 10,000 where 1.5 was asked: **passed**.
- **On a card.** As r5t-R1: nothing to win under some 25,000 devices a launch.
- **As the replay test of ci-relax.** It needs a device's own model and last move alone, no global matrix, so it fits a solver by blocks; the node's diagonal that bounds the sum is then the block's.
- **Evidence.** measured, testbed. [report](../../../research/campaign/evaluations/REPORT.md).

### ce-certify No linear system when every device replays: OPEN, the owner decides

**2026-12-28, tried in the core for the first time: no longer small, and near a patent.** With [ground-row](#ground-row-a-transistors-row-at-ground-has-no-budget-in-replay-taken-for-bsim4-alone) 880 of an amplifier's 1,007 steps end so: `four_amplifier_10000` 6.37 to 5.34 G instructions, with the parabola of [r5t-C5](03-operating-point-and-newton.md#r5t-c5-quadratic-prediction-taken-in-the-loop-for-the-steps-of-our-own) 6.13 to 4.99, and at half the steps 3.20 to 2.65; on the 47 circuits that replay 0.969 to 0.957. The error is the same to four digits with and without it on fourteen circuits, as its proof says.
*A fault on the way, worth a test:* the first trial ended a step where no *replaying* transistor woke and forgot the devices that are evaluated whole. A charge pump and a load switch with level 1 transistors were 4.4 and 3.5 times worse and 47 runs of 60 failed, which the other 80 circuits did not show. The proof says *every device*: where a batch is evaluated whole beside those that replay it must not be used.
*The patent,* by the rule of chapter 14, its elements beside ours and no conclusion. US 9,002,692 B2 (Synopsys), shown "Active", expiring 2033-11-18, on 28 December 2026; claim 1: a Newton-Raphson iteration selectively applied to a unit of the design; second order effects determined "to define a linearity value"; the iteration performed "when the linearity value is greater than a linearity threshold and convergence of the simulation is not achieved". Claims 2 and 10 compute the value from an equivalent resistive network, compare it, and go on to the transient where no iteration is needed. Ours: each transistor's remainder, estimated from the change of its slopes, against its budget says whether that transistor is evaluated, which is built (RB1 to RB6); here, where none passes its budget, no further iteration runs. The words of 22 December below, "it uses no second-order estimate", are true of the last step of the reasoning and not of the budget it stands on.

- **Proof.** Iterate k solves A x' = b, where A and b are sums over the devices' linear models, the wires, the formula and its history. If every device replays at x' and none is limited, every model, and so A and b, are bit for bit what they were: x' solves the system of iterate k + 1, its update is zero, the source currents repeat, and every part of ngspice's test holds. The testbed solves the round all the same and stops if a matrix entry differs, an update is over 1e-6 of tolerance or the step is refused: it never did.
- **Class: exact, given the replay.** It uses no second-order estimate: it stops where nothing is left to compute.
- **Number.** Its line (1.15x on the busy group) was passed beside ce-trust, which is out. Beside ce-budget: 1.04x on `logic_10k` and `tran_chain_10k`, 1.05x on `ring_10k`, 1.16x on `sram_10k`.
- **On a card** a round saved is worth more than here: launches, levels and all. It needs the replay test there, 2.1 us a round.
- **Evidence.** measured, testbed. [report](../../../research/campaign/evaluations/REPORT.md).

### ground-row A transistor's row at ground has no budget in replay: TAKEN for BSIM4 alone

- **What it is.** Replay gives each row of a transistor a share of ngspice's tolerance at its node, `theta (reltol |V| + vntol)`. Ground is at 0 V, so a row there gets `vntol` alone, 1 uV, a thousandth of what a row at a supply of 1 V gets; and no current moves ground, so its budget protects nothing. It has none now: the weight of that row is zero.
- **How it was found.** `.four` on amplifiers: two iterations a step, all transistors evaluated in both. In the second they had moved by 0.15 mV at the drain, and of the four rows the one at the source, which is ground, asked for the evaluation at 24 times its budget, where the drain's used 0.65 of its own.
- **Result, 28 December 2026.** `four_amplifier_10000` 8.80 to **6.37 G** instructions, its evaluations 4.01 to 2.23 million; all transistors unlike 67.96 to 41.83 (a program that has them one by one). On the 47 of 102 circuits that replay by themselves 0.969 on the mean over kinds: amplifiers 0.93, samplers 0.92, logic, wires and memories 0.97, rings 0.99, layouts 1.00; none of the 102 over 1.0005. At half the steps the guess is worse and 0.99 is left, until the guess is better too: [r5t-C5](03-operating-point-and-newton.md#r5t-c5-quadratic-prediction-taken-in-the-loop-for-the-steps-of-our-own).
- **With [ce-certify](#ce-certify-no-linear-system-when-every-device-replays-open-the-owner-decides)** the second iteration has nothing left to compute: 5.34 G, and 0.957 on the 47. That part waits for the owner, for a patent; this one does not end anything sooner.
- **Class: no worse.** 102 circuits in pairs at 60 settings, 82 of them judged (the others under the judge's floor, set aside by it, or failing under its pins with and without this), the early end on: 1.0002 of plain replay's error in rms and 1.0001 at worst on the mean of 46 families, no circuit over 1.02; without the early end the same to four digits on fourteen circuits. Five circuits of 600 to 700 transistors all unlike: 0.999 to 1.001. FinFETs, which replay does not take, keep their bytes (`asap7_500`). The same bytes at 1, 3, 4 and 8 threads.
- **Built, judged and not taken, 29 December 2026** ([lines](../../../research/tran/KILL.md), 9). 0.961 of the instructions on nine kinds, the total error 1.0002 of today's over 46 families, no cell of thirteen undecided circuits on another side. But the added error, asked to stay under 0.34 of its limit, is 0.40 to 0.58 on a chain of FinFETs with its wires, 1.2 to 2.1 uV, where today's rule has 0.05 to 0.10, and over on three FinFET memories and samplers. On BSIM4 it is at most 0.19.
- **For BSIM4 alone, by one more line on 44 circuits not looked at, 29 December 2026: missed twice, by little, and out** ([lines](../../../research/tran/KILL.md), 10). 0.930 of the instructions on nine kinds, no circuit's total error over 1.02 of today's in pairs, the same bytes at any count of workers. But 0.824 on eight amplifiers where 0.80 was asked, and on current mirrors 0.69 of the added error's limit for today's 0.57, 0.12 more where 0.10 was allowed.
- **Built for BSIM4 alone, 30 December 2026, by the owner's word** (RB12): the two misses are 0.024 of the instructions on amplifiers and 0.02 of the limit, 0.12 uV, on current mirrors. They stay recorded as missed.
- **What more there is.** With [ce-certify](#ce-certify-no-linear-system-when-every-device-replays-open-the-owner-decides) an amplifier's second iteration goes, should the owner allow that. The code and its test: `research/tran/ground-row-bsim4.patch`.
- **To build.** Some 15 lines in `budget.zig` and `made.zig`: a mask that says which terminals are ground, by index and not by 0 V as in the trial, for a node may start at 0 V under `uic`. Bytes of every run that replays move, within the share proved.
- **Independent in it.** Nothing new: every transistor's test, in lanes and on cores as today. On a card the evaluations are cheap; it wins nothing until an iteration goes with them.
- **Not tried:** the same for a node that an ideal source holds, whose row now gets a supply's tolerance, and a budget by the whole diagonal of a node in place of the transistor's own (gds of 9 uS where the node has 400). Both are `research-tran`'s.
- **Evidence.** measured. `research/four-output/` `trial.patch`, `ground_judge.py`, `ground_cost.py`, `unlike_error.py`, `logs/ground-verdicts-2.txt`, `logs/ground-cost*.tsv`, `logs/no-early-end.txt`, `KILL.md` line D.

### ce-early Accept on an estimate of what is left: OPEN (failed its line by 0.01; an option)

- **What it is.** Since the published point is second order, ngspice's test asks more than is needed. The rest is estimated from the change of slopes between a device's last two evaluations, summed without signs at each node, and divided by the node's matrix entry: the next update to first order.
- **Number.** The share, 0.01, is a third of the largest that stayed inside on amplifiers and attack cases (0.03; 0.1 is 2.9 times over), a rule committed first. Inside on all 33 cases. Systems: 1.21x fewer on the busy group, **1.14x on `logic_1k` where its line asked 1.15**: failed. A plain number in its place (accept at 3 tolerances) breaks between 5 and 7.
- **Flag.** Stopping on a value from second-order effects is close to US 9,002,692, found by the `iterations` batch; their ci-rate uses none. The owner decides.
- **On a card** each system less is a round less, which is where it would be worth most.
- **Evidence.** measured, testbed. [report](../../../research/campaign/evaluations/REPORT.md).

### ce-confirm Replay on the way, every device evaluated at acceptance: DISCARDED

- **What it is.** An attempt at a replay of class exact.
- **Why it is out.** By its line: 1.27x more systems on `logic_1k` (1.03 allowed) and 1.49x fewer evaluations (1.9 asked).
- **Lesson, the reason to keep this.** It passed ngspice's own test at every accepted point with every device evaluated there, and was up to 1.37 times worse at the worst node and 1.58 in rms on an open-loop amplifier. ngspice's test asks for an update under reltol; its own last updates are far smaller. **Passing the test does not make a method as accurate as ngspice.**
- **Evidence.** measured, testbed. [report](../../../research/campaign/evaluations/REPORT.md).

### ce-tight A smaller last update than ngspice asks for: DISCARDED (for ce-publish)

- **What it is.** The plain cure for a Newton that stops too soon. Tried on the window at 0.3 to 0.001 of the tolerance.
- **Why it is out.** At a hundredth `opamp_loop` is still 2.6 times over; at a thousandth `sleeper` is 1.02 over and 13% more systems are solved. ce-publish brings all of them to 0.001 and solves none.
- **Evidence.** measured, testbed. [report](../../../research/campaign/evaluations/REPORT.md).

### ce-partial Factor again only what an evaluated device has changed: DISCARDED (little without a coarse replay, nothing in a window)

- **What it is.** ES-partial again (99.2 to 100% of the products redone there), now that a replay leaves the entries of quiet devices bit for bit alone. The testbed does all the arithmetic and counts what had to be done.
- **Number.** Its line asked 1.5x on one of `logic_10k` and `sram_10k` beside ce-trust, and it had 1.5 and 2.3x there; but ce-trust is out. Beside ce-budget and ce-publish it is 1.12 and 1.39x, 1.13x to 1.31x of the modelled time on 16 cores with ce-certify. In a window of 16 it saves 1.01x on `logic_10k` and 1.09x on `sram_10k`: a lane's matrix has another step length and shares nothing with the last.
- **Class: exact** (every bit).
- **On a card** the levels from any changed pivot to the root stay, and levels are the time.
- **Evidence.** measured, testbed. [report](../../../research/campaign/evaluations/REPORT.md), `logs/ce-times_runs.txt`.

### c-ros3p One factor, three solves and two evaluations a step: TAKEN (a processor's accuracy choice, not the default)

- **What it is.** Each step linearises the circuit once, at its start, factors G + 1.27 C / h once and solves three systems with it; two evaluations, one of them values only. The method runs on charges and voltages together, so charge is conserved.
- **What was measured.** One setting (`loose=25 safe=0.75 refuse=2.5 cap=1 cut=0.1 growth=2 gap=0.25 draw=1`), chosen on twelve cases, committed, then run on nineteen others: no worse than ngspice on all 31, read at its own points, along lines and along a cubic; the worst reading is 0.91 (`crossing`). Of 24 further decks, up to 10,000 transistors and two layouts, 21 are no worse; the three with 1 ps edges are **undecided**: 1.00, 1.06 and 1.07 at its own points, inside the 3 to 10% that their references leave open. Factors fall 1.65 to 2.7x, evaluation work 0.95 to 1.57x.
- **It is not a speed idea.** On `logic_10k` it takes 251 steps for ngspice's 101 and 1.56x more evaluation work, at a twentieth of the error; on `sram_10k` and `tran_post_2k` 1.29 and 1.16x less.
- **On a processor.** Priced for one core on fourteen circuits of 600 to 10,000 transistors, two of them extracted layouts, against ngspice's step rule with [ce-publish](#ce-publish-publish-the-point-after-the-last-update-taken), each side with its cheaper linear solver (an exact factor, or [Y5c](07-large-and-post-layout.md#y5c-device-free-symmetric-factor-as-preconditioner-taken-where-a-factor-is-dear-counted-timed-on-one-core)). On ngspice's own grid the trapezoid costs 0.46 to 1.32 times as much as c-ros3p. For the same worst error it costs 1.24 to 3.5 times as much on thirteen; on `logic_10k` 0.91 at the tightest step tried, where it had not reached that error yet: undecided. Table: `research/campaign/steps/logs/beside_table.txt`.
- **Beside Y5c on both sides** it fails both its lines: 1.3x cheaper on ngspice's grid (0.46 to 1.11), and under half the error at equal time on three quarters of the circuits (eight of fourteen; on `caravel_clocking` it is worse). Its three solves a step cost about five sweeps each. They may stop at 1e-4 of the update; at 1e-3 the rms error grows 12% on `logic_1k`. With an exact factor it passes the second line on all fourteen.
- **On a card.** What counts is what waits: two evaluations and three solves a step, against 2.1 to 3.0 Newton rounds of one evaluation and one solve. Beside Y5c, at equal worst error, the trapezoid needs 0.74 to 1.5 times the waits, under 1 on logic and on both layouts: nothing to gain. A card takes the window.
- **What it does not do.** It cuts work, not the chain: rounds in a row fall 1.08 to 1.85x where [the window](04b-parallel-in-time.md#r5w-w-newton-over-a-window-of-time-steps-taken-building-with-ce-publish) cuts them 5 to 13x. It has no iterates to overlap, so the two exclude each other.
- **Lesson.** Two earlier settings passed eight small cases and failed on `crossing`, `snap` and `pulse_train`: a method with long steps misses what happens between its points. The compulsory cases caught both.
- **Evidence.** measured, testbed, 2026-12-22 (no worse). [report](../../../research/campaign/steps/REPORT.md).

**2026-12-28, at today's prices: accuracy, not time.** Asked at the error of today's default run, on 47's steps, 15 circuits, priced by the shares of today's instructions with replay. With the best of twelve settings for each circuit by hindsight 0.61 of the work on ten circuits of 600 transistors and more, if it lets as many devices sleep as today's loop; 0.67 to 0.89 if it wakes more, 1.40 if all. At one setting for all only the tightest is nowhere over 1.05 of today's error, and costs 1.21; every one that saves is over on two circuits or more. Nor does one setting give like errors: 8 or 9 of 15 circuits lie within 3 times the median. *Independent in it:* nothing from step to step; the two evaluations wait for each other, the three solves too. [fewer-steps](../../../research/fewer-steps/README.md).

### c-row One factor, four solves and three evaluations a step: DISCARDED (for c-ros3p)

- **What it is.** The L-stable form of the same idea, with one evaluation and one solve more a step.
- **Why it is out.** At its one committed setting it is worse than ngspice on two cases, and on rings and chains its third evaluation makes it 1.5x worse than ngspice in rounds at equal error. [c-ros3p](#c-ros3p-one-factor-three-solves-and-two-evaluations-a-step-taken-a-processors-accuracy-choice-not-the-default) has the order for two evaluations.
- **Evidence.** measured, testbed, 2026-12-22 (worse). [report](../../../research/campaign/steps/REPORT.md).

### c-corner Through a corner without a restart: DISCARDED

- **What it is.** A node's charge current does not jump at a corner, so nothing forces first order there. The reopening of [NG-Restart](13-against-ngspice.md#ng-restart-keep-the-order-and-step-after-an-edge-discarded).
- **Why it is out.** The gain is real on logic, but no estimate watches the first steps behind the corner: on wires it loses accuracy.
- **Evidence.** measured, testbed, 2026-12-22 (worse). [report](../../../research/campaign/steps/REPORT.md).

### c-through Through a corner, with an estimate that holds there: DISCARDED

- **What it is.** The repair of [c-corner](#c-corner-through-a-corner-without-a-restart-discarded).
- **Why it is out.** The class: worse on seven of eight. The restart that it removes is what keeps ngspice accurate behind an edge, because ngspice's truncation test hardly acts (`chgtol` is ten times a gate's charge).
- **Evidence.** measured, testbed, 2026-12-22 (worse). [report](../../../research/campaign/steps/REPORT.md).

### r7-third A transistor's current integrated to third order from its last three values: DISCARDED

- **What it is.** The charge that flowed through a transistor in a step is taken from a parabola through its last three currents, not from a line through two. The weights belong to the transistor, so charge is conserved whatever its neighbours do; one whose channel nets are too stiff for the step keeps the trapezoid. No solve and no evaluation more. Found in round 7, built as `third=` in candidate A of the testbed.
- **Reasoning.** The error falls to an eighth on ngspice's own steps. That buys no time. Time comes from a longest step stretched past ngspice's while the sources rest, with points in between drawn by a cubic: a grid of our own. DECISIONS SC12: ngspice's steps stay the default, and this may become a second value of `grid`, off unless asked for, if it earns it.
- **How much there is to win.** What holds the core's accepted steps today, and the steps left if every longest one were 1.75 times as long (an upper bound: it is stretched only while the sources rest):

| Deck | Steps at the longest length | Steps left, at best |
|---|---|---|
| `digital_pll_use`, `caravel_clocking_use` | 98%, 93% | 0.58, 0.60 |
| `ring_1k`, `ring_10k`, `tran_chain_10k`, `tran_post_2k`, `mesh_600` | 76 to 91% | 0.61 to 0.68 |
| `sram_1k`, `sram_10k` | 55% | 0.77 |
| `digital_pll`, `caravel_clocking`, `logic_10k`, `logic_1k` | 22 to 37% | 0.84 to 0.91 |

- **Four ways it can fail in the core that the testbed does not show.**
  1. *Replay.* The rule needs a transistor's current at the last two accepted points. A resting one has only its kept linear model, so replay's error enters three times, and longer steps wake more transistors: time falls less than the steps.
  2. *Corners.* 38 to 45% of the steps of the short logic and layout decks double. At a doubled step the rule is stable to half the stiffness only, and many transistors fall back to the trapezoid. *Measured on 23 December: they do not. 99.0 to 100% take third order on the nineteen tuning circuits, since the steps that double are short.*
  3. *Blocks.* A kept block of a transistor is formed for one weight a step (GA4). Here each transistor has its own weight on its conductances, and it moves with the step.
  4. *Oscillators.* The rule feeds a lossless oscillation, 1.0010 a period at 40 steps. The testbed has no inductor; the core must keep ngspice's steps where a circuit has one, and say so.
- **Why it is out.** The rule committed before the tuning asked for one setting that stretches the longest step and is met on all nineteen tuning circuits, by 60 pairs against candidate A. None is: 0.83 of the steps with the fewest circuits over (five): `mesh_600`, `u_wired_mesh`, `tran_chain_100` (worst error along lines, 9 to 16%), `u_logic_wires` (23%) and `u_feedback_chain` (68%). The judged run was not started, and the four ways above were never reached.
- **Not the baseline's doing.** Candidate A takes two equal steps before a corner since the same day (NG-Equal). Over the A before that `u_feedback_chain` still reads 1.63 (one run).
- **What is left.** The same rule on ngspice's own steps: r7-third-own, below.
- **Best number.** 0.119 to 0.014 mV rms on `digital_pll_use` (measured, testbed). **Where:** [campaign, third](../../../research/campaign/third/REPORT.md).

### r7-third-own Third order from the last three currents on ngspice's own steps: DISCARDED

- **What it is.** r7-third without its longer steps: ngspice's grid, a transistor's current through a parabola. For less error at the same steps.
- **What it gives.** 0.505 of candidate A's rms error on the mean of nineteen circuits, 0.92 of its evaluations. The same with replay and without. It is the order that gives it: 0.716 from the steps that corners cut short, 0.923 from the longest, 0.993 from the trapezoid behind a corner alone.
- **Why it is out.** A condition written before the runs: a resonator of transistors must keep its swing as well as with A. `t_tank`, 0.17% loss a cycle, 56 steps a cycle: after 21 cycles the swing is 3.35% off, 0.07% with A. The period is 45 times nearer (2.3e-5 for 1.0e-3). With a coil a limiting oscillator's swing moves by 0.26% at 40 steps a cycle, and its period gains nothing.
- **Reasoning.** Of the formulas from past points only symmetric ones keep a lossless swing, and of those the trapezoid also bears losses. Mixing makes it worse here: wires keep the trapezoid, and a loss in a wire is no longer balanced by the transistors that give it back.
- **Lesson.** Nineteen circuits at half the error did not show it, for none of them rings freely with little loss. *Do:* put a resonator among the first circuits of any new formula.
- **On a card.** The same rule and the same fault.
- **Best number.** 0.505 of the rms error (measured, testbed). **Where:** [campaign, third](../../../research/campaign/third/REPORT.md).

### c-volts The step held by its error in volts: DISCARDED

- **What it is.** A truncation test that acts, in place of ngspice's.
- **Why it is out.** Under a second-order method an honest test asks for more steps, not fewer: what ngspice gets wrong it does not notice. The better test pays only with a better order.
- **Evidence.** measured, testbed, 2026-12-22 (worse). [report](../../../research/campaign/steps/REPORT.md).

### c-cap No longest step: truncation alone sets the step: DISCARDED

- **What it is.** ngspice caps its step at the print step; this lifts the cap and leaves the truncation test alone in charge.
- **Why it is out.** Its line asked for 1.2x fewer iterations at equal error on the large cases at the best `trtol`. `logic_1k` takes a third more at each of 7, 1 and 0.3; `sram_10k` reaches 1.19x. (3.5, also named in the line, was not run: it lies between 7 and 1, and `logic_1k` gives 0.73x at both.) At its defaults it errs up to 27 times ngspice on chains and rings.
- **What it teaches.** The print step is what holds ngspice's accuracy on chains and rings, not the truncation test.
- **Evidence.** measured, testbed, 2026-12-22 (worse). [report](../../../research/campaign/steps/REPORT.md).

**2026-12-28, judged again in the core by instructions: stays out.** 36 circuits of 12 kinds, 31 judged, today's engine with replay. At the error of today's default run a step without a longest length costs at least 1.14 of the work, 1.13 with `chgtol` at 1e-16 so that the test acts on a gate; 0.85 was asked. Logic 1.34, wires 1.52, rings 1.46, FinFETs 1.90; less for amplifiers 0.58, memory 0.73, samplers 0.87. The suite's clock tree, 0.21 of the work without a longest step, errs 33 to 63 times more so; at equal error 0.95, with every width unlike 0.88. [fewer-steps](../../../research/fewer-steps/README.md).

### rv-gap A step at most a fraction of the gap between two corners: DISCARDED

**2026-12-23, not built, the lead's decision.** Our steps are ngspice's (DECISIONS SC12), and whoever wants more care has `Accuracy.trtol`. Both prices, on `sram_10k`: VACASK errs 0.22 of ngspice 45.2's rms for 1.17 times the steps (0.34 of ngspice 47's for 1.18), all its rules together, on its own grid; `trtol` 3.5 on ours errs 11.4 mV for 31.1, 0.37, at 20% more iterations (SC5). Never run on our grid.

- **What it is.** Between two corners no step is longer than a quarter of the gap (VACASK, `tran_fbr`), so a ramp always has four steps or more.
- **Reasoning.** VACASK errs 0.22 to 0.41 of ngspice 45.2's rms on the SRAMs with 1.17 to 1.30 times the steps. Moving this option alone, from a third to an eighth: rms 0.35 to 0.71 of the error for 1.02 to 1.38 times the steps on five circuits (untimed, one run each). Against ngspice 47, which has the equal steps: 0.34 to 0.64 on the SRAMs, 0.91 to 6.4 on seventeen others.
- **What it assumes.** That ramps, not the quiet stretches, hold the error on our grid too.
- **What would improve or reopen it.** A circuit where `trtol` buys less than this. Then beside [NG-Equal](13-against-ngspice.md#ng-equal-two-equal-steps-before-a-corner-taken), which is built, on our grid, by 60 pairs over all kinds of circuit, rings included. Dead if a smaller `trtol` or a shorter longest step gives the same error for fewer steps. From VACASK alone (AGPL: the idea, no code); RSpice's rule of volts a step stays out.
- **Evidence.** [rivals](../../../research/rivals/README.md).

### line-one-rule A line's wave read by a straight line where the bends on its two sides are opposite: DISCARDED

**2026-12-25, measured, out by its own line.** Three of the four conditions committed before the first run were missed ([lines](../../../research/lines/README.md)).

- **What it is.** A line reads the wave of a delay ago by the parabola that bends less, the one through the point before or the one through the point behind. Where the two bend to opposite sides this reads a straight line instead.
- **Reasoning.** On a ramp between two flat stretches the two bend equally and oppositely, both are wrong by an eighth of the ramp in its middle, and rounding decides between them: the plain and the held factor were 23 mV apart on one deck.
- **Why it is out.** Over 36 decks the error falls 290 times on the deck it was made for and by up to a quarter on some, and grows by 1.09 and 1.21 (rms) on two and by 1.21 and 1.22 (worst point) on two, where 1.05 and 1.2 were allowed; six decks take 1.07 to 1.35 times the points, 1.006 over all.
- **What was looked at next.** Straight only between two corners of a source: no accepted piece of any of the 36 decks runs from corner to corner, so it would change no byte and leave the lattice's 84 mV. Not built.
- **What would reopen it.** A user's deck that shows it. The pieces read blind are echoes of a source's ramp, so the points of the past would have to carry a mark, a source's corner or one of those a delay later; with a line of its own, and a finer answer for `ltra4_1_line`, which this one could not judge and where the rms doubled.
- **Evidence.** measured, `research/lines/bends.txt`, 2026-12-25. [lines](../../../research/lines/README.md).

### rep-fold A circuit folded by its symmetry: TAKEN

**2026-12-28, measured with the program as it is, on folded netlists** ([repeats](../../../research/repeats/README.md)). Two of its three lines, committed before the runs, were missed as they were worded; what missed and why stands below.

- **What it is.** Partition refinement over the flat circuit, once, before the run: two nodes stay in one class while each sees equal elements at equal terminals whose other nodes are pairwise in one class; a node that a source holds against ground is known and splits nobody. Then one element a class is kept, between one node a class, and its multiplier is the class's size.
- **Why it is exact.** Each node of a class has the same equation in the classes' volts. Times the size of the class it is the balance of the folded node. So the folded circuit is an ordinary circuit, no solver changes, and its solution, spread over the classes, solves the whole one at all times if the start respects the classes. For linear systems with constraints this is differential equivalence (Tognazzi, Tribastone, Tschaikowski, Vandin 2018 and 2022, with electrical networks as the example); for networks of equal nonlinear cells the balanced colourings of Stewart, Golubitsky and Pivato (2003). An element's law only has to be the same function, so transistors change nothing.
- **How often it applies.** 89 rows of the coverage table have 30 transistors and more; 16 lose over a third of their elements. Most of those are ours and equal by construction (`logic_10k_awake` 1,000 times fewer elements, `sram_10k` 310, `clock_tree` 52, `ring_10k` 31, `sense_amp_column` 12.5). Of the chips from outside four do: `ram2k` 2.4, `chip2` 2.8, `jge` 1.8, `mcnc_opampal` 1.5. `logic_10k`, `smult20`, `mem_plus`, `dac`, `add32`, `sampler_10k` and the chains 1.0; extracted layouts 1.04 to 1.06, all of it fingers ([rep-fingers](#rep-fingers-transistors-side-by-side-at-the-same-four-nodes-as-one-discarded-comes-with-the-fold)). The suite's sized families but the grid, the divider and the RC line are 13 to 21 elements at every size.
- **Gain, instructions on one core.** The folded netlist against the whole one: `sram_10k` 142 times fewer, `sense_amp_column` 10.5, `ring_10k` 17, `clock_tree` 17, `logic_10k_awake` 600, `ram2k` 2.55, `mcnc_opampal` 1.63, `jge` 1.26; the suite's clock tree of 66,666 transistors 2,470, its `.ac` amplifier of 2,000 transistors 87, `.dc` 130, `.four` of 200 transistors 27. **In the core the whole deck is read and refined first,** which those numbers leave out; with both added (each counted by itself): `sram_10k` 53, `sense_amp_column` 9, `clock_tree` 15, `ram2k` 2.5, the tree of 66,666 transistors 200.
- **How it breaks.** One odd load bends it: the clock tree of 6,666 with 1, 10, 100 and 1,000 of its 3,333 capacitors 1 fF off runs with 154, 100, 17 and 5 times fewer instructions. Random data breaks a memory whose word lines have drivers (`sram_10k`: 1.0), not one whose word lines stand on sources (12.5). **Unlike transistors break it wholly: 1.00.** So it is nothing for a Monte Carlo run or a layout, and nothing for the goal of unlike transistors.
- **Line 1, exact within 1 uV and the same points: missed as worded on 14 of 26 decks, for two reasons, and no judged deck is further from the truth.** (a) The step's bound has absolute terms. BSIM4's charges are divided by its multiplier before they are weighed (SC2), a capacitor's, MOS1's to 3's and a bipolar's are not, so where those terms count the folded circuit takes other steps: `ram2k` 1,545 and 1,646 points, up to 40 mV apart at an edge, where the whole one parts from itself by 82 mV when `reltol` moves by a thousandth (`ram2k` had no careful run). `toronto`, a comparator, 362 and 367 points, 34 mV apart; `jge` 5,403 and 5,427, 8 mV. With `chgtol` and `abstol` out of the bound `mcnc_opampal` agrees to 1.6e-10 V, for 1.9e-4 before. In the core every element's charge is to be divided by its class's size. (b) Newton stops elsewhere: under 500 transistors nothing is replayed. Where neither side replays the two agree to 1e-14 V (trees of 10 and 100); else they lie 0.1 to 0.5 mV apart, and from a careful run as far as the whole one or nearer (rms 0.92 mV for 0.95, 0.27 for 0.33, 1.39 for 1.40, 4.54 for 4.61, 0.060 for 0.060). So do the three chips: worst point 77.6 mV for 97.2 on `toronto`, 8.7 for 12.1 on `jge`, 34.6 for 34.6 on `mcnc_opampal`.
- **Line 2, instructions fall by half of what the elements do: missed on `sram_10k` (142 for 155), `clock_tree` (17 for 26) and the `.ac` and `.dc` decks of 2,000 and 6,666 transistors** (87 for 333, 130 for 304): the folded run is 1 to 131 M instructions there, start, steps and output, which do not shrink with the circuit. Met on the others.
- **Line 3, cost at most 1%: met.** Compiled with a work list (`refine.c`): 15 to 24 M instructions for 10,000 elements, 0.50% of `logic_10k`, 0.57% of `tran_chain_10k`, 0.66% of `sampler_10k`, 0.04% of `digital_pll`, 613 M for the 412,637 of `layout_rw`, whose run takes 195 s. An `.op` alone of 10,000 may take only 100 M: there it is not asked.
- **What must not be folded.** (1) The two halves of a latch: equal halves become one inverter tied to itself, which can never fall, and the warning that the point is balanced between two states is gone (measured, one latch). Of two equal nodes that one element joins the first gets a mark of its own and the refinement goes on; that kept the latch whole and cost no other deck anything. A loop of gain between equal nodes that no single element joins is not seen by this mark: the builder tries it on the strongly connected components (`core/classes.zig`) before it is on by default. (2) Analyses in which one of many differs: `.pz` loses every mode in which the copies move against each other, `.sens` and mismatch ask for one element. `.noise`, `.tf` and `.sp` stay right where the output's node is alone in its class, for then each copy is heard alike and powers add as the multiplier says; else they run whole.
- **What it costs to build.** Some 300 lines (estimated): the refinement 100, the folded circuit 80, the names and currents given back 80 (a source's current is its class's only where the class has one member; a transistor's own is divided by the size), the divisor in `step_charges.zig` 10. One new file and three places. A circuit in which nothing folds is handed on as it was, so its bytes stay.
- **What in it is independent.** Within a round every element's hash and every node's sum, on lanes and on cores by owner; the rounds are a chain, as long as the circuit is wide: 2 to 31 where cells repeat, 302 on `chip2`, 2,501 on a chain of 10,000. The work list has no rounds and no independence, and takes 10 M cycles for 10,000 elements, so one core does it there; `layout_rw` takes 925 M, and there rounds on cores with a stop at the first that leaves over two thirds of the elements alone are the form to try. The run behind it is cut as today's, over fewer elements.
- **On a card.** The same factor in every table before the first launch: better than any kernel where it applies, and nothing where it does not.
- **To be said where it is used.** A benchmark made of equal copies measures this and not the engine: the suite's clock tree of 100,000 devices becomes a circuit of 21. The suite's sized decks should get members that differ before a curve of ours is drawn on them.
- **Evidence.** measured and counted, `research/repeats/logs/`, 2026-12-28. Papers: [14](../14-references-and-patents.md).

**2026-12-28, analogue arrays (the owner: "Fold identical parts before run could also apply to arrays in analog too").** It does: a mirror of 256 cells 15.6 times fewer instructions, a current-steering converter of 255 unary cells 14.4 (0.28 mV apart), an amplifier drawn in 32 fingers with a resistance in each gate 11.9, 32 x 32 pixels in equal light 20.9; a flash converter of 63 comparators, each at a tap of its own, 1.16. **With 0.5 ohm of ground wire between the converter's cells: 1.00.** So wires after layout end the exact form; what is nearly equal needs an idea of its own ([rep-near](#rep-near-nearly-equal-parts-one-solved-the-others-as-its-small-deviations-open-the-owner-decides-first-small-where-cells-hold-unlike-data)). Decks `research/repeats/analog.py`, log `logs/analog.txt`.

**2026-12-28, built** ([DECISIONS FO1](../../DECISIONS.md)). What building it changed: (1) with every charge divided by its class's size the folded run takes the whole one's points on all but one of the decks that parted before, `ram2k` 1,545 and 1,545 and 0.06 mV apart for 40; so the reason (a) above was the whole of it there. Reason (b) was the published point: a large circuit replays and gives the one after Newton's last update, and with that asked for the two lie within 1e-4 mV of each other on trees, rings and memories. (2) The mark on two equal nodes that one element joins is a case of the loop's, and
only that is built: a strong component of who feels whom at rest, in which equal branches of a node are cut, or the cells of a bit line would count as one loop. (3) The look costs 0.02 to 0.97%: a few rounds with a bound from below on the number of kinds tell most circuits of unlike parts before the classes are begun, `layout_rw` in 130 M instructions for 613. (4) The gain is of the whole command and so smaller than
that of a folded netlist: `sram_10k` 39.3 times, for its 10,221 elements are read and every node is written. (5) A source's current is what kept memories with ideal word lines whole, so those are one only where no card names a current. (6) A folded run that does not end, or starts between two states, is thrown away and the whole one made. (7) A multiplier is not always as many devices: ngspice's diode leaks its `gmin` once. Its instances stay side by side at the folded nodes. Judge: `research/repeats/drawn.py`, 7,000 arrays; as first written it let 3 `reltol` pass where there is no time, and that fault with it. (8) Periods fold as well, and small signals and noise about them, each source's share a class's power over its size: 71 times on the suite's `.hb` amplifier of 10,000 devices, whose solve alone falls 390 times; 40 before the two loops behind it were mended, which go over every node of the whole circuit. The `.pz` of 40 equal stages would lose 39 of its 41 poles.

### rep-near Nearly equal parts: one solved, the others as its small deviations: OPEN (the owner decides first; small where cells hold unlike data)

- **What it is.** Parts that a fold would join but for small differences (a wire's drop, a percent of width, a load off by a femtofarad) are solved as their mean part, nonlinear, and each part's distance from it to first order: the same linear system for each part, with its own right-hand side, so one factor and many columns.
- **Why it might work.** After layout, and in a Monte Carlo run with mismatch, cells differ by percents; the deviation from the mean cell is small and nearly linear, and the matrices of the deviations are one.
- **What in it is independent.** Every part's deviation: right-hand sides in lanes, then cores, by the thousand on a card.
- **What nobody knows yet.** How large the second order is on real cells (a cell that switches a little later than its mean is not near it at the edge); how deviations meet again on the shared nets; where it is refused; whether replay on a budget, which carries unlike transistors along their own lines, already has the gain.
- **Evidence.** none yet, 28 December 2026.

**2026-12-28, counted** ([near](../../../research/near/README.md)). Transistors grouped by the drawing alone (wires contracted, values and names left out), their volts and currents over whole runs on real BSIM4, and today's budget asked of a group's one line.

- *How nearly equal.* With widths off by 2%, thresholds by 5 mV and loads by 20%, the share of time in which a transistor's volts lie within 1, 10 and 100 mV of its group's mean: pixels 9, 92, 100%; a converter 6, 42, 100%, with 0.5 ohm of ground wire between its cells 4, 27, 100%; `sampler_10k` 38, 80, 97%; `sram_10k`
  84, 99, 100% where every cell holds one bit and 2, 2, 2% with random data, for the group then stands in two states. Of logic and layouts hardly two transistors are drawn alike as far as the whole circuit goes: `logic_10k` 10,422 groups of 10,444, `digital_pll` 2,700 of 4,343, `caravel_clocking` 3,520 of 4,624, and what is alike there is mostly fingers.
- *What the distance is.* A constant in the mirror, the pixels and the converter with a ground wire, 92 to 100% of it. In the converter without that wire a third is constant and two thirds are neither constant nor delay, for its two outputs are drawn alike and carry different codes. In a memory with one bit 44% is a delay, of under a tenth of a picosecond. So "a common mode and a delay" describes the memory alone.
- *What the first order leaves out* is over today's budget nearly everywhere it matters: 3% of a tolerance is 36 uV at a drain, a hundred-thousandth of a saturated transistor's current. Widths off by 0.5% pass (2.4 times fewer evaluations on fingers, 5.1 on pixels); 2%, 5 mV and 20% together do not.
- *The bound,* evaluations fewer times evaluation's share, the width's and threshold's slopes taken from the group itself, which flatters it: `sram_10k` 1.72 times with one bit in every cell, 1.10 with random data; `sampler_10k` 1.21, `sense_amp_column` 1.19, pixels 1.05, converters 1.01, fingers 1.02, a flash converter 1.00, logic 1.00, layouts 1.08 and 1.09.
- *Its line,* 1.2 times of a whole run on two kinds of array, committed before, **is met as it was worded**, by the memory with one bit and by the sampler. It was not built: a group's transistors would share one evaluation, which is what [the page of what we do not build](../../BLOCKED_OPTIMIZATIONS.md) rules out "in another form without the owner's word",
  although the group here comes from the netlist and not from a table of states.
- *Recommendation:* not worth asking for. Of the two that pass, one has a bit pattern no memory has and the other passes by 0.01.
- *What in it is independent.* Every member's distance: lanes, cores by group; the one evaluation comes before its group's members. On a card one launch more, for evaluations that are not its bottleneck.
- *Evidence.* `research/near/logs/`: `spreads.txt`, `spreads-first-order.txt`, `bounds.txt`.

### rep-held One factor for blocks that are nearly equal: DISCARDED

- **What it is.** The factor of the mean block as preconditioner for every block drawn like it; the iteration on the whole circuit stays exact, so no answer changes.
- **Reasoning.** The held factor is already one for all iterations, states and steps of a length, seven or eight a run. Making it is 2.0% of the instructions of `digital_pll`'s transient, 2.5 of `caravel_clocking`'s and 0.4 of the long one's (measured, behind the new start of [rep-start](03-operating-point-and-newton.md#rep-start-an-operating-point-begun-from-the-circuit-without-its-wires-taken)).
  Its line, committed before, closed it under 3%. What costs is applying it, 38 to 56%, and equal blocks are applied one by one all the same.
- **On a card.** One factor and thousands of right-hand sides is the right shape, but there are tens: the median transistor of `digital_pll` has 75 others in the same place of the same cell, and each of those cells hangs on wires of its own. The inverses there are four a run already ([card-lattice](08b-gpu-factor-and-solve.md#card-lattice-held-inverses-on-a-lattice-of-step-lengths-taken-for-cards)).
- **What in it is independent.** The blocks, as today's subtrees: cores.
- **What would reopen it.** A circuit whose held factor is made for over 3% of its run, or one that does not fit in memory.
- **Evidence.** measured, `research/near/logs/held.txt`, 28 December 2026.

### rep-guess Each time step begun from the circuit without its wires: DISCARDED

- **What it is.** The wireless circuit solved beside the whole one, its volts the first guess of each step's Newton.
- **Reasoning.** The wireless transient alone is 49% of the whole one's instructions on `digital_pll` and 46% on `caravel_clocking`. They take 3.0 and 2.8 iterations a step against a floor of 2, so the best guess there is saves a third.
- **On a card.** The same: a second run for a third of the first, and one step more waits for another.
- **What in it is independent.** The two runs could go side by side on two cores, a step apart.
- **Evidence.** counted, `research/near/logs/start.txt` and the driver's step counts, 28 December 2026.

### rep-fingers Transistors side by side at the same four nodes as one: DISCARDED (comes with the fold)

- **What it is.** Extraction writes a wide transistor as fingers. Those with the same four nodes and the same values are one transistor with a multiplier; a hash at the build finds them, no refinement needed.
- **Reasoning.** 804 of 4,624 transistors of `caravel_clocking`, 514 of 4,343 of `digital_pll`, 5,828 of 162,890 of `layout_rw`, 638 of 14,265 of `pc_frame`. Exact: 5e-12 and 1.3 uV apart, the same points. But the transients of layouts are matrix: `caravel_clocking` 3% fewer instructions behind the operating point and 7% in it, `digital_pll` 0% behind it (4,940 and 4,974 M).
- **A trap.** `digital_pll` whole fell from 35.7 to 24.6 G, all of it in the operating point, which is 86% of that run and a lottery: the same elements in four other orders take 25.0 to 62.5 G whole and 23.9 to 50.0 G merged. No gain may be read off that deck without shuffles.
- **What would improve or reopen it.** It falls out of [rep-fold](#rep-fold-a-circuit-folded-by-its-symmetry-taken), which finds them first. Alone it is worth its 60 lines only on a layout whose evaluation is over half.
- **Evidence.** measured, `research/repeats/logs/folded.txt`, `# merge`, 2026-12-28.

### rep-factor Equal blocks of the matrix factored once: DISCARDED

- **What it is.** In a matrix ordered by blocks (bordered, or by nested dissection) blocks with the same numbers share one factor, as a hierarchical simulator does for instances of one cell in one state.
- **Reasoning.** Two blocks have equal numbers only if all their transistors stand in equal states. Counted by rows, at 1 uV and over all nodes, sleeping ones too: `digital_pll` 1.00 times fewer different rows, `caravel_clocking` 1.01, `sampler_10k` 1.20, `logic_10k` 1.89: nothing where the matrix is 56 to 59% of the run. Where rows repeat (`sram_10k` 244, `ring_10k` 226) the matrix is 5 to 16% of the run, and the fold leaves none of it.
- **What it assumed.** Exact numbers. A stale factor of a like block as a preconditioner is another idea, and Y5c's one factor for all steps has taken its place.
- **What would improve or reopen it.** A memory with random data at sizes where its matrix is over half of the run.
- **Evidence.** counted, `research/repeats/logs/states.txt`, `rows`; shares `logs/shares.txt`, 2026-12-28.
### fs-ask An error asked for, found on the first of many runs: OPEN

**2026-12-28: prototype first.**

- **What it is.** A user who sizes, draws samples or walks corners runs one circuit hundreds of times and knows what error they can bear. The first sample is run at the longest step times 4, 2, 1 and a half; the longest step that keeps the error serves the others. No new step rule and no new integrator: the fourth number of `.tran`.
- **Reasoning.** No knob gives like errors on unlike circuits, so one run cannot be told an error: at one setting at most 18 of 31 circuits lie within 3 times the median. One circuit's error, though, falls smoothly with its longest step, by a power of 1.4 to 2.1 on 23 of 31.
- **The bound.** Mean over ten kinds, instructions on one thread, nobody paying more than today: 0.67 of the work at 1% rms, 0.73 at 0.5%, 0.87 at 0.1%; 22, 19 and 4 of 31 circuits gain. Logic 0.69 and 0.72 at 1 and 0.5%, memory 0.41 and 0.50, amplifiers 0.40; FinFETs and the bipolar chain nothing, for they err more than that today, and SkyWater's as drawn nothing, for twice its step errs 1.03%.
- **What it assumes, both untested.** That the distance between a run and one of half its step tells the error (here the careful run told it), and that the other samples err as the first.
- **Its price.** Three runs more, 3.0 of today's: paid back after 9 runs at 1%, 11 at 0.5%, 23 at 0.1%.
- **Independent in it.** The four first runs of each other, and every sample of every other: cores today; lanes, for a lane has a grid of its own; a card as far as it runs a batch of transients.
- **Improve or reopen.** Dead over 0.85 of the work at 0.5% on 100 samples of a logic, a memory and an amplifier. Patents not searched yet: chapter 14 asks it before the prototype.
- **Evidence.** measured, by hindsight. [fewer-steps](../../../research/fewer-steps/README.md).

### fs-control Better estimators and controllers of the step: OPEN, not for logic

- **What it is.** Everything that would choose the trapezoid's steps better than ngspice's bound: PI and digital-filter controllers (Soderlind 2003), embedded pairs, local extrapolation, a foretold edge, a goal at the outputs.
- **How it was bounded.** The engine was given its points beforehand, spread from the careful answer over all unknowns so that each step errs alike, corners landed on. Today's own points fed back give today's error in every digit.
- **Number.** Work at today's error on 23 circuits of eight kinds: 0.73 as committed, 0.68 with the best of some 100 grids a circuit by hindsight. **Logic 0.90, FinFETs 0.91**; rings 0.75, wires 0.76, samplers 0.69, memory 0.55, amplifiers 0.33. Its line, 1.2 times over all kinds, is passed, so the idea is not closed.
- **Why not for logic.** A real estimator does not know the answer, and a tenth is all there is with it. `c-volts` was such a test and needed more steps, not fewer.
- **What the bound leaves out.** Errors that die out weigh as much as those that stay: a goal at one instant might do better. A few circuits end at the edge of what was tried.
- **On a card.** The same steps; each is a round, so the same tenth.
- **Independent in it.** Nothing: a step's length waits for the step before.
- **Improve or reopen.** For amplifiers and memory after [fs-ask](#fs-ask-an-error-asked-for-found-on-the-first-of-many-runs-open), which takes 0.40 and 0.50 there without a rule of its own.
- **Lesson.** The first run was void: a divided difference behind a corner, where the careful run steps 1e-16 s, was rounding, and all points lay there. The check on smooth waves was green.
- **Evidence.** measured in the core behind a patch. [fewer-steps](../../../research/fewer-steps/README.md).

### fs-margin A margin under the bound of the step: DISCARDED

- **What it is.** ngspice takes all of its truncation bound as the next step, so circuits held by that test overshoot and are refused. A share of it, 0.7 to 0.95, would keep below.
- **Reasoning.** 18 of 103 transients of the coverage table refuse over 5% of the steps they try, 10 over 10% (`soi_ring` 34%, `pchip` 23, `ecl_chain_1k` 21, `mux8` and `smult20` 19). On `soi_ring` half the longest step takes 0.72 of the work at 0.61 of the error, for nothing is refused.
- **Why it is out.** By its line on all counts. Best at 0.9: 0.964 of the work on those that refuse, 0.90 asked; at every share some circuit is over 1.02 of its error, `gm17` 7 times at 0.9. What is saved in refusals goes into shorter steps.
- **On a card.** The same steps.
- **Independent in it.** Nothing.
- **Evidence.** measured in the core behind a patch, 45 circuits at five tolerances. [fewer-steps](../../../research/fewer-steps/README.md).

### cmg-replay FinFETs may sleep too: TAKEN

- **What it is.** Replay on a budget (`ce-budget`) takes BSIM4 alone, by the name of the model. The trial lets `bsimcmg` kernels in, with the same rule: two places, seven lines. BSIM-CMG has no limiter, so an awake one is evaluated at its iterate.
- **Reasoning.** 94% of a FinFET run is evaluation, and none of it was ever skipped. On the paper's chains 10% are awake in an iteration, 21 to 43% on logic, rings, a memory and a sampler.
- **Measured.** Instructions 0.42, 0.42, 0.54, 0.54, 0.60, 0.62, 0.84 of today's, the same iterations and points; its line, 0.60 on the mean, holds at 0.57. The 0.84 is logic of 10,000, whose operating point is most of the run. With `cmg-width` and `cmg-units` 0.352 of the time on one core, 0.27 to 0.28 on the chains.
- **Error.** On the same grid against the steps solved to rounding, under 0.001 of the campaign's limit on chain, logic and ring; 0.67 on the sampler, where today's updated point has 0.44. The memory I made of these cards can hardly be written and judges nothing.
- **Built** (29 December 2026, DECISIONS RB11): 0.59 of the instructions on the mean of the 45 circuits that replay, of the 92 of `research/kinds` that can be made of FinFETs.
- **What it assumes.** That the corners of BSIM-CMG lie where BSIM4's do, at Vds = 0: RB3 kept other models out for want of that knowledge. Asked before it went in, on 237 circuits: ASAP7's four thresholds, -40 to 125 degrees, a gate of 60 nm, ngspice's example card behind a kernel of its own, three resonators, nine memories, the samplers latch by latch. It holds.
- **What is over its limit,** 18 of 226: five by at most 2.1 uV, where nothing moves; thirteen, large memories, a column of sense amplifiers and samplers of low thresholds, begin with a cell or a latch between its states and multiply any error: two careful runs differ there too, on nine as far as the arms do (`doubt.py`). Begun 1 uV from balance, or 1 nV, sixteen times each, no cell fell to another side than the careful run's, with replay or without (`sides.py`, KILL 8). Which errs more often at a push as small as the errors is not known. The 0.67 of the sampler was that too: with all its latches watched replay is nearer than ngspice's point, 6.9 mV rms for 8.4 over nine sets of cards.
- **Not in it.** A card that heats itself or has a resistance inside: it has no kernel and keeps its bytes. A kernel with inner nodes, if one is made, stays out until it is judged.
- **Independent in it.** Every transistor: lanes, cores, as BSIM4's.
- **Evidence.** measured. [README](../../../research/tran/README.md), [lines](../../../research/tran/KILL.md), `logs/cmg-replay-*`.

### wake-floor Replay without a floor under the curvature: DISCARDED

- **What it is.** The rule takes a transistor's curvature as the change of its slopes over its last move, but never under the slopes over 0.3 V. That floor goes: a field of `budget.Rule` and a term of `learn`.
- **Reasoning.** Held against what each evaluation then showed, 22 to 76% of them were for nothing on 19 circuits. Of the rule's three constants the floor is the one that wakes most for the least error.
- **Measured,** instructions over today's rule, 51 circuits, without research-four's early end: logic 0.914, memory 0.908, rings 0.937, wires 0.959, layouts 0.919, amplifiers 0.970, FinFETs 0.973; mean over nine kinds **0.931**, with the row at ground freed too **0.884**. Time on one core 0.88 to 0.95 on eight circuits.
- **Error.** At most 0.34 of the campaign's limit (a ring at 0.6 V, 0.09 today) but on two circuits that are over 0.5 today as well: `fin_sampler_1k`, 0.67 both, and `filter_bank_1k`, five times a limit of a microvolt, both. Where the grid moves, ten circuits by 40 pairs over no replay at all: 1.0001 rms on the mean and 1.0035 at most, with the ground row 1.0003 and 1.0037; today's rule 1.0003 and 1.0030.
- **It ends no step.** The rule says whether a transistor is evaluated, as today, and nothing about whether Newton iterates again. So it does not need research-four's early end, which waits for the owner (US 9,002,692), and no number here has it.
- **Its line** asked 0.93 over unseen kinds and 0.5 of the limit everywhere: 0.937, and those two circuits. Missed by the letter.
- **Not taken with it:** the safety factor at 1 saves some 2% more and passes 0.5 on a resonator; a share of 0.1 comes to 1.5 of the limit on logic beside a safety of 1 and a floor at 1 V.
- **What would close it.** The judge of `research/kinds`, 102 circuits in pairs: over 1.02 on the mean, or 1.10 on one.
- **How, by research-four.** One new arm, floor and ground row together: `ARMS=C LIMIT=7200 python3 research/kinds/arms.py errors <out>`, `$DRIVER` a script that sets both. The arms without them are there, `trial` "none" in `research/four-output/logs/runs.jsonl.xz`, made on 0d8e62a7: see first that a few circuits of the new build, without the two, give the same errors. `research/four-output/ground_judge.py` judges. Look at `opamp_open` and `latch` first: `ce-trust` fell on an open amplifier and a latch.
- **Judged with the ground row, 29 December 2026, and not taken** ([lines](../../../research/tran/KILL.md), 9). Both together 0.879 of the instructions (0.884 asked) and no circuit's total error over 1.02 of today's in pairs. But the added error is over its line of 0.34: 0.41 of the limit on the ring at 0.6 V, and 1 to 2 on resonators made of FinFETs, where today's rule has 0.03 to 0.20. The floor is what does it on both.
- **What would reopen it.** A floor that knows a resonator, whose own swing is what it adds up; not another value of this one.
- **Independent in it.** Every transistor: lanes, cores.
- **Evidence.** measured. [README](../../../research/tran/README.md), [lines](../../../research/tran/KILL.md), `logs/wake-*`.

### sh-once A step that ends after its first iteration: TAKEN

- **What it is.** The update of the first Newton iteration is held against the test of every later one, and ends the step where it passes. Only where the step goes on from the ones before it: of order 2, not behind a corner, an event or a step that Newton left, no device moved by a limiter, no watched node across its level, no replay.
- **Reasoning.** ngspice's second iteration is there to find that nothing moved. It had to be, while the point given out was the one before the update: after one iteration that is the guess. Since [sh-own](#sh-own-steps-of-our-own-for-a-deck-that-names-no-trtol-taken) it is the one after it, and the guess lies on a parabola. Both grounds on which [r3-C1b](03-operating-point-and-newton.md#r3-c1b-accept-the-first-iterate-discarded) and [RS-Acc0](12f-time-loop-and-skipping-decisions.md#rs-acc0-accept-at-the-first-iteration-discarded) had been closed are gone.
- **Number.** 0.89, 0.96 and 0.90 of the work on typed circuits, converters and bipolars, 0.96 on 103 large ones. The error left is the same in the median of each group; one circuit of 375 leaves its 1%, `converters/48/buck/mos1`, 0.96 to 1.31%.
- **On a card.** Nothing: in a window a step has been iterated several times before it is judged.
- **Lesson.** An idea closed for two reasons is open again when both are gone. *Do:* when a rule changes, look up what was closed by the old one.
- **Independent in it.** Every unknown's test: lanes.
- **Improve or reopen.** Beside replay, if the test of a kept model can answer for the step.
- **Evidence.** measured in core. [sharper-steps](../../../research/sharper-steps/README.md).

### sh-own Steps of our own for a deck that names no trtol: TAKEN

- **What it is.** ngspice's rules with the error held six times tighter and its floor raised as much, a first iterate through three points, and the point after Newton's last update. What a deck gets that does not name `trtol`.
- **Reasoning.** ngspice's error constant leaves out what makes a divided difference a derivative, six at order 2, and `trtol` 7 comes on top. It did not show on transistor chains, where the longest step holds the grid, and that is what the research had judged by; of what people type a fifth was wrong by over 1%.
- **Number.** Over 1% of a swing 30 of 375 circuits for 78. Of the error left, where it was over 1%, 0.42 on typed circuits, 0.23 on converters, 0.13 on bipolars, at 1.18, 1.36 and 1.15 of the work; 103 large circuits 1.065 of the work at 0.83 of the error, where `trtol=1` takes 1.19.
- **On a card.** The same test and the same steps. The guess through three points stays the loop's: in a window a step begins at points still under iteration ([r5t-C5](03-operating-point-and-newton.md#r5t-c5-quadratic-prediction-taken-in-the-loop-for-the-steps-of-our-own)).
- **Lesson.** A set of circuits that one thing holds says nothing of what the others hang on. *Do:* judge a default by what people type, beside what we are proud of.
- **Independent in it.** Every charge and every unknown: lanes.
- **Improve or reopen.** On small circuits what is left is the trapezoid's own; only a better formula takes fewer points there.
- **Evidence.** measured in core. [sharper-steps](../../../research/sharper-steps/README.md).

### sh-fit A trapezoid fitted to what moves: DISCARDED

- **What it is.** Both charge weights of the trapezoid times `1 + r h^2 / 12`, `r` the ratio of third to first derivative of the circuit's charges, one number for all, fitted to the last steps. Exact for one exponential and for one sine; its swing neither grows nor dies for any `r`; charge is kept to the digit, since the number is one for all. Fitting a formula to an exponential is Liniger and Willoughby's (SIAM Journal on Numerical Analysis 7, 1970).
- **Why it is out.** Circuits have many rates at once. Two tuned coils 19 to 3.2% off at the same steps, but of 370 circuits 27 leave their 1%, and on the mean 0.87, 1.05 and 0.95 of the error is left at 1.05 of the work. A number a row would keep a group's charge only as well as it fits.
- **On a card.** The same formula; the fit is a sum over all charges between two steps.
- **Independent in it.** The sum: lanes.
- **Evidence.** measured in core behind a patch. [sharper-steps](../../../research/sharper-steps/README.md).

### sh-near The step's error from two currents and three charges: DISCARDED

- **What it is.** The third derivative from the currents at both ends of the step and the charges of the one before, which looks half as far back as the third divided difference.
- **Why it is out.** It sees a fast stretch's error sooner, and then does not forget: the currents of a node too fast for the step go to and fro undamped, and it takes that for curvature for good. A follower takes 3.0 times the work, a peak detector 4.8. With such steps told apart (where the plain difference sees nothing) and the next one damped by Gear's or by backward Euler's formula it is level with `trtol=1` on the mean, and 5 to 8 circuits leave their 1%, three oscillators stop.
- **On a card.** The same steps.
- **Independent in it.** Every charge: lanes.
- **Evidence.** measured in core behind a patch. [sharper-steps](../../../research/sharper-steps/README.md).

### sh-felt The step's error as the circuit feels it: DISCARDED

- **What it is.** The current that the trapezoid leaves out is sent through the step's own matrix and each node's answer held against its tolerance. A node that a conductance holds forgets a wrong charge within the step and need not be exact.
- **Why it is out.** One more solve a step, and at the error of `trtol=1` 1.1 to 1.9 times its work on ten circuits. Few nodes of what people type forget so soon; those that do hold no steps.
- **On a card.** Argued: one more wait a step.
- **Independent in it.** Nothing from step to step.
- **Evidence.** measured in core behind a patch. [sharper-steps](../../../research/sharper-steps/README.md).

### sh-swing A charge judged by how far it has swung: DISCARDED

- **What it is.** The tolerance of a charge from the distance between its least and its most so far, and not from its size, for a node at 300 V with 1 V of ripple.
- **Why it is out.** 0.98, 1.00 and 0.96 of the error at 1.02 of the work; beside a tighter test nothing. In what people type a swing is mostly as large as its level.
- **On a card.** The same steps.
- **Independent in it.** Every charge: lanes.
- **Evidence.** measured in core behind a patch. [sharper-steps](../../../research/sharper-steps/README.md).

### sh-leave Newton left early in a step that the error will refuse: DISCARDED

- **What it is.** A refused step's iterations are lost, so the step's bound is asked after the first or second of them, and where it refuses by half and more the step is cut at once.
- **Why it is out.** 0.96 to 1.05 of the work. An iterate that has not converged says nothing of the step's error: the cut goes too far down, and one converter is 2.6% off for 0.4%.
- **On a card.** Argued: in a window a step has been iterated several times when it is judged.
- **Independent in it.** Nothing.
- **Evidence.** measured in core behind a patch. [sharper-steps](../../../research/sharper-steps/README.md).

### sh-again The second step behind a corner begun at the corner again: DISCARDED

- **What it is.** Backward Euler's first point behind a corner is given out, but the second step starts at the corner once more and uses it as a stage of a formula of second order, so that its error is not carried on.
- **Why it is out.** 0.98, 0.99 and 1.05 of the error at 1.01 of the work: the first step is a tenth of the one before, and its error is not what stays.
- **On a card.** The same steps.
- **Independent in it.** Nothing.
- **Evidence.** measured in core behind a patch. [sharper-steps](../../../research/sharper-steps/README.md).
