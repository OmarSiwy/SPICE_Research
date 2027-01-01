# Verdicts: the device contract, missing physics, self-heating

What a device declares, and what was asked of VerA. Topic: [10-device-evaluation.md](../10-device-evaluation.md). Ledger: [ideas.tsv](../ideas.tsv).

Prices today: a BSIM4 evaluation 76 to 87 ns (prototype and VerA fork; 80.5 on Zen 4), a barrier 0.90 µs at 16 workers (real cores). Earlier verdicts often used 900 ns and 20 µs. `OPEN: re-judge` marks a discard those prices may undo. "Argued here" marks arithmetic of this file, not of a source.

### V1 No simulator state in an evaluation (V1, V16): TAKEN

- **What it is.** `eval` sees voltages, card, instance and committed state; never time, step size or iteration. Time-dependent behaviour goes through `breakpoint`, `crossing` and `State`; limiting through `limit`. No `vera_version`, `setup` or cache in a hand-written device (V16).
- **Reasoning.** It lets equal inputs share an evaluation, lets replay work at all, and lets a stage point evaluate without side effects. BSIM4, PSP103 and the diode already read none; MOS1 and MOS2 read the iteration, so MOS1's Meyer charges do not map.
- **What it assumed.** Holds.
- **What would improve or reopen it.** MOS1's charges need VerA's side.
- **Evidence.** [device interface, 1. What](../../DEVICE_INTERFACE.md#1-what-the-solver-wants-from-a-device), [device interface, 7. Requests](../../DEVICE_INTERFACE.md#7-requests-to-vera), [device interface, 9. VerA](../../DEVICE_INTERFACE.md#9-the-production-models).
- **Best number.** none. **Where:** `src/device/model/contract.zig`.

### V2 Instance and card as plain f64 columns (V2, V3): TAKEN

- **What it is.** One array a field, a card by value, no pointers, no host fields inside. `Model`, `Instance` and `State` are `extern struct`s of f64. An instance field is a column with lanes, so a sweep writes its own parameters.
- **Reasoning.** ESpice keeps instances as records and its bypass compares and copies whole rows. Columns make commit, snapshot and restore array copies, and let lanes vary parameters.
- **What it assumed.** VerA's geometry sits on the card, so there is one batch a geometry (r5-eval-K2).
- **What would improve or reopen it.** 18 of ESpice's 86 models remember an array or a 64-bit integer and do not map.
- **Evidence.** [device interface, 2. Declarations](../../DEVICE_INTERFACE.md#2-declarations), [ESpice 01, Facts](../sources/espice/01-hot-path.md#facts-a-change-must-respect).
- **Best number.** none. **Where:** `src/device/model/contract.zig`.

### V4 Exact Jacobian pattern, checked by the compiler: TAKEN

- **What it is.** A row's type carries its dependency set; a wrong pattern does not compile. `S.Of(depends)` types each value. `.to(mask)` widens on purpose.
- **Reasoning.** Structural zeros cost nothing and a new dependency cannot be missed.
- **What it assumed.** Hand-written devices. Kernels give their pattern as data.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [device interface, 2. Declarations](../../DEVICE_INTERFACE.md#2-declarations), [device interface, 7. Requests](../../DEVICE_INTERFACE.md#7-requests-to-vera).
- **Best number.** none. **Where:** `src/device/model/family.zig`.

### V7 Classes of charge sites (V7): OPEN

- **What it is.** Mark each site capacitive, inductive or gate. So a solver can cut gate-charge stamps and make a device one-way.
- **Reasoning.** Checked by the contract, no caller. Only torn Krylov's one-way blocks (N3, G2) and the index check (Y4) want it.
- **What it assumed.** Those hooks.
- **What would improve or reopen it.** With `07-large-and-post-layout.md`.
- **Evidence.** [device interface, 7. Requests](../../DEVICE_INTERFACE.md#7-requests-to-vera).
- **Best number.** none. **Where:** `contract.SiteClass`, no caller.

**2026-12-22, campaign (machine).** Not now. Its caller would be a solver that cuts gate charge; `ci-relax` finds the same from the matrix's structure. [report](../../../research/campaign/machine/REPORT.md)

### V8 Declared inputs of an evaluation (`class_inputs`, ESpice's `field_use`): TAKEN

**26 December 2026: the declaration is gone,** for no device made it; every field of an instance counts.

- **What it is.** Which instance fields can change a residual, a partial or a charge. One mask a field. ESpice asked for read and write bits.
- **Reasoning.** It is P2's key and was the missing fact behind ESpice's 3% bypass. Replay's key is voltages, so its remaining use is to prove that state does not reach currents.
- **What it assumed.** Bit-equal sharing.
- **What would improve or reopen it.** Generated devices do not emit it; a test can derive it (perturb one field, compare).
- **Evidence.** [device interface, 7. Requests](../../DEVICE_INTERFACE.md#7-requests-to-vera), [ESpice 12, M7](../sources/espice/12-math-and-contract.md#m7-contract-facts), [r4 models, 4.6 P2](../sources/r4/models/REPORT.md#46-p2-evaluate-each-distinct-state-once-on-bsim4).
- **Best number.** none. **Where:** contract; P2 pinned.

### V10 Pure `accept` and state as columns (V10): TAKEN

- **What it is.** The device computes its next state; the host commits it. `accept` returns values; commit is a copy or a swap of planes, snapshot and restore are copies.
- **Reasoning.** A stage point cannot commit by accident, which is what kept TR-BDF2 off mixed-signal circuits in ESpice.
- **What it assumed.** Holds.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [device interface, 6. State](../../DEVICE_INTERFACE.md#6-state-time-events-and-digital-blocks), [r1, A9.](../sources/lead/RESEARCH-challengers.md#a9-restart-free-one-step-integration-with-a-commitrollback-device-state-protocol).
- **Best number.** none. **Where:** `src/base/events/state.zig`.

### V11 Breakpoints, crossings, response delay (V11, V12, V13): DISCARDED

**26 December 2026: gone with D-D7,** checked and never called.

**2026-12-22, campaign (interface).** The same three functions as [D-D7](12i-device-decisions.md#d-d7-hooks-declared-with-no-caller-crossing-region-q_unlatched-min_response_delay-breakpoint-discarded), with a measured caller now: crossing and least delay are worth having together, for refused steps and digital runs, not for iterations. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** Three functions a lane: next known event, event functions, least delay from input to output. `breakpoint(t)`, `crossing(x)` at an interpolated uncommitted state, `min_response_delay`.
- **Reasoning.** Checked, no caller: the transient takes crossings the caller names, and `accept` receives no time, so digital models have no delay of their own. VerA's rejections a crossing fell from 7.00 to 1.00 with two patches in ESpice.
- **What it assumed.** Event-driven circuits, outside the 13 and the busy set.
- **Lesson.** Contracts without callers do not get tested.
- **What would improve or reopen it.** With the mixed-signal items (`05-other-analyses.md`).
- **Evidence.** [device interface, 6. State](../../DEVICE_INTERFACE.md#6-state-time-events-and-digital-blocks), [device interface, 7. Requests](../../DEVICE_INTERFACE.md#7-requests-to-vera).
- **Best number.** none. **Where:** contract, no caller.

### V17 Devices complete without collapse (V17), `$mfactor` (V19): DISCARDED

- **What it is.** A dropped branch flow gets a row of its own; the device scales itself. Without the host's collapse VerA leaves an empty row and column, a singular matrix. The multiplier is the host's job.
- **Reasoning.** Both are handled by the mapping (M8, M9), at the price of one library call a card. Kernels take `$mfactor` as an input and merge at build time.
- **What it assumed.** Nothing the new prices touch.
- **What would improve or reopen it.** Only cleanliness.
- **Evidence.** [device interface, 7. Requests](../../DEVICE_INTERFACE.md#7-requests-to-vera).
- **Best number.** none. **Where:** mapping layer.

**2026-12-22, campaign (machine).** Discard. The mapping does it at one call a card. [report](../../../research/campaign/machine/REPORT.md)

### V18 Noise as a function of frequency (V18): TAKEN

- **What it is.** Flicker, table and correlated generators. The contract's `noise` returns a white density. Flicker needs an exponent or a frequency argument.
- **Reasoning.** Flicker noise is missing from every analysis because of this one signature. PLAN step 5 requires it.
- **What it assumed.** Nothing the new prices touch.
- **Lesson.** A gap in a signature became a gap in an analysis.
- **What would improve or reopen it.** Return white and flicker parts with an exponent a generator; compare with ngspice.
- **Evidence.** [device interface, 7. Requests](../../DEVICE_INTERFACE.md#7-requests-to-vera), [fidelity audit, 1. The fidelity](../sources/lead/FIDELITY.md#1-the-fidelity-table) (row 10).
- **Best number.** none. **Where:** missing; PLAN step 5.

**2026-12-22, campaign (machine).** Take. The work item for flicker: a white part, a flicker part and an exponent a generator. [report](../../../research/campaign/machine/REPORT.md)

### V21 Junction start values (`seed`, V21): TAKEN

**2026-12-22, campaign.** The same idea as [fid-seed](03-operating-point-and-newton.md#fid-seed-junction-start-taken), counted there: Newton from zero volts against ngspice's junction start takes 26 and 30 iterations on a chain, 140 and 39 on a mesh, 77 and 55 on a ring; 1.23x fewer with the start in the mean of six. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** The first iterate puts every junction where it conducts. SPICE's `MODEINITJCT`: a mask of seeded unknowns and a function giving their values.
- **Reasoning.** Newton from all zeros meets devices with no conductance and gave up after 2 to 3 iterations where ngspice converges in 26 to 30.
- **What it assumed.** Holds.
- **Lesson.** Half a method was ported: limiting without the start it needs. DEVICE_INTERFACE had listed `seed` as "room" from the beginning.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [fidelity audit, 1. The fidelity](../sources/lead/FIDELITY.md#1-the-fidelity-table) (row 2), [device interface, 8. Room](../../DEVICE_INTERFACE.md#8-room-left-not-built).
- **Best number.** 2-3 iterations then failure, against 26-30 (in core). **Where:** branch `vera`: `assembly.seedJunctions`.

### V22 DC pattern a card (V22): TAKEN (by card, asked of nobody)

- **What it is.** Which terminals carry no DC current. A MOS gate row is present in the pattern but empty at DC. The start built its graph by evaluating each device at two probe points.
- **Reasoning.** Saves 2 evaluations an instance in the operating-point start. PLAN's rule: the device interface gains `seed` and the DC pattern, nothing else.
- **What it assumed.** Nothing the new prices touch.
- **Lesson.** The brief had asked for it in its list of requests.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [device interface, 7. Requests](../../DEVICE_INTERFACE.md#7-requests-to-vera), [fidelity audit, 1. The fidelity](../sources/lead/FIDELITY.md#1-the-fidelity-table) (row 22).
- **Best number.** 2 evaluations an instance (count). **Where:** branch `vera`: `dcPattern`.

**2026-12-22, campaign.** No request to VerA is needed. On the cards of `logic_10k`, `sram_10k`, `op_mesh_1k` and `tran_chain_10k` two probes of **one instance a card** give the same 16 zeros and nonzeros as 4,096 random points (`dc_pattern.py`): rows drain, source and bulk, and an empty gate. The core probes every device: 2 evaluations each, 1.7 ms at 10,000, more than the pass itself needs after the memo. Probe a card, not an instance. [report](../../../research/campaign/evaluations/REPORT.md).

### r1-A7 Load-line junction limiter: pointer to r1-A7

**Settled 2026-12-22.** One idea, one verdict: [r1-A7](03-operating-point-and-newton.md#r1-a7-load-line-junction-limiter-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status never tested.

- **What it is.** Limit a junction to the intersection of its curve with the linearised rest of the circuit. Solve `v + kappa phi(v) = v_N + kappa i_lin(v_N)`; `kappa` is the inverse diagonal without the junction's own stamp. Per device, no extra solve.
- **Reasoning.** 4 iterations against `pnjlim`'s 8 on a two-junction toy (measured). Extended to MOS it failed 7 of 9 circuits. Never tried on a diode bridge or a bipolar circuit in the core, though those are its target: the kill experiment names three decks.
- **What it assumed.** Iterations at the operating point. Nothing about it depends on the price of an evaluation.
- **Lesson.** The MOS failure was allowed to bury the junction result.
- **What would improve or reopen it.** Hook the diode and the bipolar model; three hard operating points; dead under 20% fewer iterations.
- **Evidence.** [r1, A7.](../sources/lead/RESEARCH-challengers.md#a7-load-line-junction-limiter), [r2, A7.](../sources/lead/RESEARCH-challengers-v2.md#a7-load-line-junction-limiter-weakened-in-scope-keep-the-hook), [r3 audit, 5.4](../sources/lead/round3-AUDIT.md#54-dead-measured-and-reproduced-here-unless-marked).
- **Best number.** 4 against 8 (toy, measured). **Where:** contract leaves room.

### r2-B8 Charge change since commit (B8): pointer to r2-B8

**Settled 2026-12-22.** One idea, one verdict: [r2-B8](02b-assembly-and-reductions.md#r2-b8-charge-change-since-the-last-accepted-point-open). Below is this lane's reading, kept for its numbers. Its ledger row said: status never tested; the f64 form was never run.

- **What it is.** The device returns `dq`, so the integrator never subtracts two charges. Delta rules in f64 on the charge body only.
- **Reasoning.** f64 leaves an error current of `u |q| / h`: 1.1e-13 A for 0.3 µC at 1 ns. ESpice computes 0.11 `abstol` for 1 nC at 1 ps. The f64 form was never run. For MOS charges of femtocoulombs it does not matter. BSIM4's path sum is not such a form: it adds the change back to `pq`, and the integrator still subtracts two totals.
- **What it assumed.** Large charges at tiny steps: power devices and supply capacitance.
- **What would improve or reopen it.** One nanocoulomb junction at 1 ps steps, charge against charge change; dead if the published waveform does not move.
- **Evidence.** [r2, B8.](../sources/lead/RESEARCH-challengers-v2.md#b8-cancellation-free-charge-contract-new-all-classes-accuracy-not-speed), [build brief, 4.4](../sources/lead/circuit-core-build-prompt.md#44-device-contract).
- **Best number.** none. **Where:** contract leaves room (`dq_since_commit`).

### dev-JVP Jacobian-vector kernel: DISCARDED

- **What it is.** `J v` for each device without storing partials. One forward direction through the kernel's graph.
- **Reasoning.** Named for matrix-free solvers, never costed. With K1's graph it is about the cost of one lane; with 24 outputs stored, `J v` from cells costs 18 multiply-adds, so it wins only if the matrix is never needed (argued here).
- **What it assumed.** Nothing the new prices touch.
- **What would improve or reopen it.** Only with a Jacobian-free solver, which ESpice closed.
- **Evidence.** [device interface, 8. Room](../../DEVICE_INTERFACE.md#8-room-left-not-built), [r1, C. Architecture](../sources/lead/RESEARCH-challengers.md#c-architecture-hooks).
- **Best number.** none. **Where:** room.

**2026-12-22, campaign (machine).** Discard. With the 19 outputs kept, J v is 14 multiply-adds; block_loop.cpp does it for a whole block and step in under 2 ns in cache. A second evaluation cannot be cheaper. [report](../../../research/campaign/machine/REPORT.md)

### dev-dfdp Parameter derivatives `df/dp`, `dq/dp`: TAKEN

- **What it is.** The model's sensitivity to its own card and geometry. Add parameters as inputs of the graph. Many inputs and few outputs: reverse mode.
- **Reasoning.** Device sensitivities read NaN today; DC mismatch, B4's linear control variate and adjoint estimators all wait on it. Nobody estimated its cost: the audit's F8 only stopped evaluating it.
- **What it assumed.** The dependency is VerA. With the kernel generator the graph is at hand, so the obstacle fell in round 5 without anyone noticing.
- **Lesson.** The same missing entry blocks three registered items.
- **What would improve or reopen it.** Reverse sweep over K1's graph for W, L, vth0, u0, tox; central differences as oracle; compare cost with one evaluation.
- **Evidence.** [device interface, 8. Room](../../DEVICE_INTERFACE.md#8-room-left-not-built), [fidelity audit, 1. The fidelity](../sources/lead/FIDELITY.md#1-the-fidelity-table) (row 11), [r1, A5.](../sources/lead/RESEARCH-challengers.md#a5-adjoint-control-variate-monte-carlo-with-linear-model-importance-sampling).
- **Best number.** none. **Where:** missing; PLAN step 5.

**2026-12-22, campaign (machine).** Take. One work item for five ideas (cA05-sens, D-SS10, cA13-dc, li-pseudo and the control variate of B4): a reverse sweep over the kernel's graph. [report](../../../research/campaign/machine/REPORT.md)

### dev-digital Digital blocks through the device contract: TAKEN

- **What it is.** Flip-flops and gates are devices with `State`; no second simulator. Bits are f64 state, the output is a level through a conductance.
- **Reasoning.** Built for a toggle and a NAND, chained as a ripple counter. No own delay, no clock primitive.
- **What it assumed.** Nothing the new prices touch.
- **What would improve or reopen it.** See V11.
- **Evidence.** [device interface, 6. State](../../DEVICE_INTERFACE.md#6-state-time-events-and-digital-blocks).
- **Best number.** none. **Where:** `src/device/model/models/toggle.zig`, `nand.zig`.

### SH-diode Self-heating diode as a compiled variant: OPEN

**2026-12-22, campaign, both paths.** A feature, now in step 5's list, when a thermal circuit is asked for. The core must offer: a device unknown that is not a voltage (a temperature rise) with its own tolerance, and a model variant with one more port. Self-heating of any other model needs the same two.

- **What it is.** `diode_t`: a third port carrying the temperature rise in kelvin, compiled from the same source. `ifdef SELFHEATING` in `diode.va`: `tk = tamb + Temp(tj)`, `Pwr(tj) <+ Temp(tj)/(rth0 m) - P`, `ddt(cth0/m Temp(tj))` outside the truncation test. Chosen only when the card has the node, the `thermal` flag and a non-zero `rth0`, which is ngspice's own condition, measured on six cards.
- **Reasoning.** A full design with 14 tests, for ESpice; nothing was built, in ESpice or here. The variant exists so that the plain diode pays nothing: with heating, the temperature map depends on an unknown and can no longer be hoisted to set-up. For a kernel that means a second shape, and a larger one: every temperature-dependent constant returns to the body.
- **What it assumed.** ngspice 44.2 as oracle. Its AC has no thermal pole, a bug: use the analytic pole.
- **What would improve or reopen it.** Build it only when a thermal circuit is asked for. T1 (a plain diode at the solved temperature gives the same current to 12 digits) is the cheapest oracle.
- **Evidence.** [ESpice 17, Summary](../sources/espice/17-self-heating.md#summary-what-to-build-in-order), [ESpice 17, 4. Change](../sources/espice/17-self-heating.md#4-change-list), [ESpice 17, 5. Test](../sources/espice/17-self-heating.md#5-test-plan).
- **Best number.** none. **Where:** missing.

**2026-12-22, campaign (machine).** Not now. When a thermal circuit is asked for. [report](../../../research/campaign/machine/REPORT.md)

### SH-vdmos Self-heating power MOSFET: DISCARDED

- **What it is.** Thermal network of ngspice's VDMOS. Junction and case nodes, `rthjc`, `rthca`, `cthj`.
- **Reasoning.** ngspice 44.2, 45 and its development tree compute three different things; 44.2 omits the source resistor's heat (4.57 of 31.87 W) and stamps the case resistor on the wrong rows (measured). There is no oracle. Refuse the card instead.
- **What it assumed.** Parity with ngspice as the oracle. Physics gives another: energy balance.
- **Lesson.** A reference can be wrong; check it against conservation before copying it.
- **What would improve or reopen it.** A release containing commit b3594401c, or our own energy-balance oracle.
- **Evidence.** [ESpice 17, VDMOS](../sources/espice/17-self-heating.md#vdmos).
- **Best number.** none. **Where:** refuse.

**2026-12-22, campaign (machine).** Discard. No oracle; refuse the card. [report](../../../research/campaign/machine/REPORT.md)

### SH-bjt Self-heating Gummel-Poon transistor: DISCARDED

- **What it is.** Nothing to build. ngspice reads `rth0` only in its safe-area check.
- **Reasoning.** Read in its source: no thermal node.
- **What it assumed.** Nothing the new prices touch.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [ESpice 17, Gummel-Poon](../sources/espice/17-self-heating.md#gummel-poon-bjt).
- **Best number.** none. **Where:** none.

### SH-limit Limiter on the thermal node: TAKEN

**2026-12-22, campaign.** PSP103 with its thermal node, one transistor and stacks of three and ten, 1.2 and 2.5 V, thermal resistances from 100 to 50,000 K/W. With the clamp of 1 V on the voltages the limiter (a thermal step over 100 K shortened to 100 + log10(step / 100)) saves 37% of the iterations up to 300 K: most circuits take the same, and four stacks stay with plain Newton at 7 or 8 iterations where they went to gmin stepping and took 31 to 33. Without the clamp it is worse, 913 against 699, since the voltages are what goes wrong there. Past 300 K, which no real part survives, it saves more. Every answer is the same and none is lost either way, so it is a saving, not a rescue. A single transistor heated by 210 K needs no limiter: 5 iterations; a fold was not met. On a card the counts are a lane's rounds and the rule is one node's own update, like the clamp. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Compress temperature steps over 100 K an iteration, as ngspice does. `old ± (100 + log10(step/100))`. VerA has no such limiter and does not clamp ports. Fallback: compress the rise inside the model, as Mextram does.
- **Reasoning.** The design leaves it out: the start is milliwatts and the thermal row is linear. Argued, not run.
- **What it assumed.** Mild heating.
- **What would improve or reopen it.** If the 45-point golden needs many more than ngspice's 135 iterations. **Added 2026-12-22 (check):** no convergence is not always the limiter's fault. When `1/rth0 - dP/dT` reaches zero the operating point is a fold and no solver has an answer; do not add a clamp to hide it.
- **Evidence.** [ESpice 17, 6. Risks](../sources/espice/17-self-heating.md#6-risks), [ESpice 17, VerA gaps](../sources/espice/17-self-heating.md#vera-gaps-and-unknowns).
- **Best number.** none. **Where:** missing.

### es-limitreads Tight limiter masks: DISCARDED

- **What it is.** Declare only the unknowns limiting reads. ESpice's snap tolerance came from the largest voltage in the mask, so tightening it changed results.
- **Reasoning.** The core takes no scale from that mask, so there is nothing to gain. An example of an "exact" change that was not.
- **What it assumed.** Nothing the new prices touch.
- **Lesson.** A mask used in a formula is a number, not a fact.
- **What would improve or reopen it.** Nothing known.
- **Evidence.** [ESpice 12, M7](../sources/espice/12-math-and-contract.md#m7-contract-facts), [device interface, 7. Requests](../../DEVICE_INTERFACE.md#7-requests-to-vera).
- **Best number.** none. **Where:** not needed.

**2026-12-22, campaign (machine).** Discard. The core takes no scale from the mask. [report](../../../research/campaign/machine/REPORT.md)

### fid-W11 VerA as a dependency with requests: TAKEN

- **What it is.** Change the model compiler through a fork handed over as patches. FIDELITY's W11 collected `ddx`, one divide, symbolic partials, `seed` and the DC pattern as VerA's work.
- **Reasoning.** The core treated VerA's 900 ns as "VerA's limit, not a shortcut" for four rounds. The gain came as soon as the compiler was in scope: a fork (`core-requests`) with K1 to K5.
- **What it assumed.** That evaluation speed belonged to someone else. It was 62 to 92% of every run.
- **Lesson.** When a dependency holds most of the time, the dependency is the project.
- **What would improve or reopen it.** The series must be merged upstream or the fork maintained.
- **Evidence.** [fidelity audit, 1. The fidelity](../sources/lead/FIDELITY.md#1-the-fidelity-table) (row 35), [fidelity audit, 3. Ordered](../sources/lead/FIDELITY.md#3-ordered-work-list).
- **Best number.** none. **Where:** `build.zig.zon` on branch `vera`: `../vera-fork`.

**2026-12-22, campaign (machine).** Take. The core pins the published VerA with these requests. [report](../../../research/campaign/machine/REPORT.md)

### BN-Models Which production models the core can run: OPEN

- **What it is.** Of the 86 models ESpice builds, 50 pass our mapping and 48 build into the core. 36 do not.
- **Reasoning.** Compiled one by one (`tools/survey_models.py`). **17 declare `setupInstance`**, a hook the mapping refuses: every FinFET and bulk successor (`bsimcmg`, `bsimimg`, `bsimbulk`, `bsimsoi_va`), HiSIM-HV, SOI and SOTB, `mosvar`, `mvsg`, `r3_cmc`, `ltra`, `txl` and the coupled lines. **18 remember a field an `f64` cannot hold** (wide integers or arrays): lines, delays, Laplace sources, switches, S-parameters. **`asmhemt`** has more than 64 charge sites. The two NQS PSPs map but exceed the comptime quota (request 30).
- **Assumed; does it still hold?** On `main` at 12c8d9b, yes. So a circuit on a FinFET process does not run at all, and no speed figure of ours covers one.
- **Lesson.** The survey sat in a section on build times. Every topic says "production models" and means four.
- **Improve or reopen.** Map `setupInstance` first: one hook, 17 models. It is per-instance work done once, so it belongs beside `derive`. Then an array-valued state field for the 18.
- **Evidence.** [BENCH 11](../../BENCH.md#11-the-production-models-bsim4), [DECISIONS M2](../../DECISIONS.md#the-production-models). Added 2026-12-22 by the check: no row, verdict or topic held it.

**2026-12-22, campaign (machine).** Not now. Seventeen models wait for one hook, `setupInstance`: every FinFET. It limits whom the simulator serves, not the 50x. First after the trial. [report](../../../research/campaign/machine/REPORT.md)

### rob-one-book One book for the charge of a device with memory: DISCARDED

**2026-12-24, not needed.** The model's sum and the integrator's history are the same book: apart by a step in the trial, through `$prev` of a variable not yet assigned, and equal to the bit at 6,468 accepted points once that was mended. The charge is in the models now (DECISIONS M6).

- **What it is.** A model that adds a charge up from the last accepted point keeps a sum of its own; the integrator keeps the history of the same charge. The history is shifted to the device's sum whenever a step is accepted.
- **Reasoning.** The two differ by what Newton's last update moved. Over a step `h` that is a current of the difference over `h`, so a shrinking step makes it worse, not better. A shift of the whole history is seen by no divided difference.
- **Measured.** Without the gate charge `nand`, `add20`, `slowlatch` and `jge` finish; with the sum kept in the model alone, only `jge` does.
- **What would improve or reopen it.** Not built. Shown first: that the difference of the two books is what stops `add20` at its second point.
- **Evidence.** [15 robustness](../15-robustness.md); Quarles 1989, 3.2.2.2.

### core-partials Partials held on cards that switch the physics on: TAKEN

- **What it is.** Each partial held to the slope of its value on real cards, beside the largest of its own row; and the slope of the gate's capacitances put back in `hfet1`, `hfet2` and `mesa`.
- **Reasoning.** The old check held capacitances beside conductances and could not see a wrong one. The slope put back saves iterations, and the steps and the error become ngspice's: past the first line, which asked for the smaller error of the day.
- **Taken at last** (DECISIONS M19): complete partials have ngspice's error, 0.96 to 1.03 by pairs on six circuits, and the owner's rule asks for no more. What the marks gave beyond it came from Newton failing, and was gone at half the print step.
- **What would improve or reopen it.** Nothing here; a step bound of these devices' own has nothing to hold, for the print step bounds the steps.
- **Best number.** 26% fewer iterations for an error 1 to 8 times today's, which is ngspice's (measured). **Where:** `research/partials/`, `tests/models.zig`.
- **On a card.** The same partials.
### core-finfet BSIM-CMG: the FinFET's model: TAKEN

- **What it is.** The model every process under 20 nm speaks. It lay in `models/` and no build took it, for one word it leaves in its instance when a card gives a length of zero.
- **Tried.** With ten lines it runs: the currents of 26 biases within 5e-19 A of ngspice 47 with another compiler's build of the same file, a chain of 40 transistors by ngspice's own 432 steps, on ngspice's example card and on ASAP7's.
- **Taken before it is fast** (DECISIONS M15): a right answer at less than ngspice's speed is better than a refusal. AC, noise, self-heating and a card the model stops on are held by `tests/finfet.zig`.
- **Its kernels** (DECISIONS VK16): five shapes serve ASAP7's cards; 1,000 transistors take 0.40 s on one core where they took 17.8, then 4.6 once the 0 V branches were gone (core-zero-branches), and ngspice 47 takes 5.2; most of that chain is at rest, and where all switch it is 0.42 for 5.4. The forecast of 2,000 operations was a scratch copy's; it is 3,310.
- **What is missing.** A kernel for a card with a resistance at its gate or its ends, or with self-heating; nobody has asked for one.
- **On a card.** The kernels are generic over the lane family; nothing was tried.
- **Lesson.** The first table was made with cards that had lost their `TYPE`: 40 transistors that all agreed with ngspice and none of which switched. Look at what a test circuit does before at how well two programs agree on it.
- **Evidence.** [research/finfet](../../../research/finfet/README.md), REQUESTS 69.

### core-zero-branches 0 V branches of a card cost no unknown: TAKEN

- **What it is.** Where a card gives no resistance a model writes 0 V between two nodes, or to ground. The generator now finds every such branch the card decides, and the circuit has one node, or none, for it.
- **Reasoning.** Two nodes and a current for a wire: BSIM-CMG had 13 unknowns inside on ASAP7's card, none of them needed, and the pivots among them sent the factor to 12.6 million operations.
- **What would improve or reopen it.** A warm card keeps the current of the branch that would have tied its temperature: one unknown a transistor.
- **Best number.** 1,000 transistors, one core: 18.6 s to 4.3; the forecast was 4.2 (measured). **Where:** DECISIONS M16, `research/partials/shorts.zig`.
- **On a card.** A smaller pattern helps there too; no card path takes these models.
- **Lesson.** Count the unknowns by what they are before asking why a factor is slow.

### model-text Models as LLVM IR text from another compiler: OPEN

- **What it is.** A compiler writes the symbols of our model interface itself, as LLVM IR text that Zig's own LLVM compiles; the build takes a model from a folder of such texts in place of VerA's (`-Dcore-models`). In the end VerA goes.
- **Reasoning.** The interface was VerA's shape mapped by 1,560 lines; a compiler that writes it directly needs none of them, and brings its own kernels, partials and exponentials.
- **What would improve or reopen it.** A model comes in when its answers are VerA's within a tenth of Newton's tolerance, its steps within 2%, and its kernel takes no more time than VerA's; one that fails stays VerA's.
- **Best number.** The first five linear models give VerA's bytes on 1,287 decks; four more do once an entry that is always zero is out of their lists (measured). **Where:** [ML14](../../DECISIONS.md), [differences](../../../research/abi-14/differences.md).
- **On a card.** The images come as texts too ([ML17](../../DECISIONS.md)), taken once they have the bits of their kernel on the host: the same steps as VerA's on seven circuits, 0.98 to 0.99 of their time with BSIM4, 0.88 and 0.95 with FinFETs. AMD's have run on no card.
- **Lesson.** A partial that is always zero moves no answer and costs the planner its choice: what a model declares is read as structure, not as numbers.
- **Best number.** All 56 models give VerA's answers on the same steps; whole runs take 0.81 to 1.02 of the time, the 50 kernels 0.90 of the cycles in the mean, the plain bipolar's 1.35; a default build takes 494 s of a processor for 1,125 (measured). **Where:** [ML14](../../DECISIONS.md), [differences](../../../research/abi-14/differences.md).
- **Best number.** All 61 models give VerA's answers on the same steps; whole runs take 0.81 to 1.00 of the cycles, the 50 kernels 0.87 in the mean, the plain bipolar's 1.06, the 53 whole models 0.77; a default build takes 437 s of a processor for 963 (measured). **Where:** [ML14](../../DECISIONS.md), [differences](../../../research/abi-14/differences.md).
- **On a card.** Nothing yet: a text has no `window`, so its transistors are evaluated on the host.
- **Lesson.** A partial that is always zero moves no answer and costs the planner its choice: what a model declares is read as structure, not as numbers. And a bench whose columns lie at one place of a page each says up to twice the time of a kernel, of either compiler: take the least over several layouts.

### own-module A module of the deck's own, compiled and opened while the program runs: TAKEN

- **What it is.** `.hdl "x.va"` brings a module of Verilog-A. VerA writes it as LLVM IR text, as for the build; Zig makes a library of the text; the program opens that and has one more model.
- **Reasoning.** The model interface is a table of entries, so an opened library is called as a linked one is. Seconds of one core to a first use, and what a user needs beside our one file, weighed on 1 January 2027 on a shared machine:

| Way | A resistor, BSIM4 | At the user's place | The model's speed |
|---|---|---|---|
| **taken:** VerA's text, `zig cc`, `dlopen` | 0.20, 15.8 | VerA with its LLVM (213 MB), Zig (411 MB) | the built-in's: the same text, the same LLVM |
| VerA writes the library itself: **as soon as it can** | 0.18, 3.0, by its other library output | VerA alone | the same |
| LLVM opened by us, the text compiled in our process | 0.19, 11.5 | VerA, an LLVM of one version | the same |
| an interpreter in our program | 0.04, 2.0 | VerA | hundreds of times slower |

- **What would improve it.** The second way: nothing changes here but one function, `libraryOf`.
- **Lesson.** What a compiler leaves out without a word is the danger, not what it refuses: four such things were found by asking for every function of the language one by one, and two more by a stranger's decks (a wire between two terminals, a value inside a module that asks for the time). **Where:** [DECISIONS NL45](../../DECISIONS.md).

### vdmos-ladder The power MOS transistor limited as MOS1 is: DISCARDED

- **What it is.** `models/vdmos.va` limits both of its gate's voltages by themselves (`fetlim`); ngspice's `vdmosload.c`, and our MOS1 to 9, limit the one of the leg that conducts and derive the other (`fetlimds`).
- **Reasoning.** Two limits of one device that no point meets may send Newton round; the ladder gives one point.
- **What would improve or reopen it.** A circuit that finds its point, or a step, with the one form and not with the other.
- **Best number.** Six circuits in which the channel turns round (a buck, a bridge, a class AB stage, a synchronous rectifier, an inrush, a sweep through zero): 21,682 iterations, 21,435 with the ladder. The corpus's 18 decks 11,222 and 11,237. Sixty drawn operating points 6,726 and 6,746, the same three without one (measured).
- **On a card.** The same: no kernel serves this model.
- **Lesson.** A model is changed where a deck is wrong, not where its text differs from C's.
