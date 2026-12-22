# Verdicts: the builders' choices in devices, analyses and cards

### D-D7 Hooks declared with no caller (`crossing`, `region`, `q_unlatched`, `min_response_delay`, `breakpoint`): OPEN

- **What it is.** Device-side crossings, region id, latch-free charge and response delay exist in the contract only.
- **Reasoning.** Seven optional hooks are declared, checked for presence and called by nobody. Two matter: `crossing` (a device names the voltage at which it changes, so the loop need not be told by hand) and `min_response_delay` (a digital block promises not to answer sooner, so its events can be looked ahead).
- **What would improve or reopen it.** Mixed-signal work of PLAN step 5. `region` is dead: sorting by region was closed.
- **Evidence.** Checked for presence and kind; nothing calls them. Best number: no number. [DECISIONS D7](../../DECISIONS.md#devices). Code: `src/device/contract.zig`.

### D-D8 VerA's lead protocol for wide models: DISCARDED

- **What it is.** A per-point decision taken by lanes together so `batch_lead` models run at width over 1.
- **Reasoning.** A model with branches decides for the first unfinished point and others follow or run again. Unsorted BSIM4 took 2.7 to 3.7 runs a batch, slower than scalar. The straight-line kernel computes both sides and selects.
- **What it assumed.** Taking both sides was thought too dear. Measured, it is 12 times faster than the scalar model.
- **Lesson.** The whole width discussion of rounds 3 and 4 took VerA's code shape as given.
- **What would improve or reopen it.** A model whose rare side costs more than everything else.
- **Evidence.** Replaced by the straight-line kernels, which have no per-point decision. Best number: no number. [DECISIONS D8](../../DECISIONS.md#devices), [DECISIONS ML2](../../DECISIONS.md#the-model-library-production-models-precompiled). Code: none; PLAN 1A instead.

### D-D11 Slot map kept in the circuit: DISCARDED

- **What it is.** Store pattern and slot map with the circuit (build brief 4.2).
- **Reasoning.** The slot map depends on which rows a formulation gives a device's terminals, so it belongs to the technique.
- **What would improve or reopen it.** None.
- **Evidence.** Depends on the technique's unknowns. Best number: no number. [DECISIONS D11](../../DECISIONS.md#devices). Code: `src/technique/`.

### D-D13 Ground as one more entry held at zero: TAKEN

- **What it is.** The gather never tests for ground.
- **Reasoning.** One zero entry stands for ground, so gathering needs no test; writes to ground are dropped by the map.
- **What would improve or reopen it.** None.
- **Evidence.** Removes a branch per terminal; asserted zero. Best number: no number. [DECISIONS D13](../../DECISIONS.md#devices). Code: `src/device/assembly/`.

### D-D22 Home ranges (ESpice N8): OPEN: re-judge

- **What it is.** Order the reduce's slot chunks so the worker that evaluated a cell also sums it.
- **Reasoning.** A cell written by one core and summed by another travels between their caches. ESpice lost 18% of its cycles to it at 8 threads. The core kept "same worker each time" but not "same worker for both", waiting for the bench to show it. The bench had two threads on one core, sharing the cache, so it could not.
- **Lesson.** A cost that only separate cores have was deferred to a machine without separate cores.
- **What would improve or reopen it.** PLAN 1B: each worker owns its devices and its rows. Measure the share of cells that cross workers and `assemble` at 16 cores.
- **Evidence.** Left until the bench showed the cost; ESpice lost 18% of cycles at 8 lanes moving staging lines between cores. Best number: 18% of cycles (measured, ESpice, 8 lanes). [DECISIONS D22](../../DECISIONS.md#devices). Code: `src/kernel/pull.zig`; PLAN 1B.

### D-R16 Sobol points and scrambled replicates: OPEN

- **What it is.** Low-discrepancy samples for ensembles.
- **Reasoning.** Independent samples are the default because their error bar is standard. Scrambled Sobol cut the variance of B4's cheap level 15 to 53x on six parameters and 24.8x inside 96 dimensions, both on toys; published gains (1.9 to 51x at 31 to 403 variables) ordered the dimensions by sensitivity and did not scramble.
- **What it assumed.** That an error estimate is needed; scrambling with 8 to 16 replicates provides one.
- **What would improve or reopen it.** PLAN step 5, B4. Kill as an option if it gives under 3x on 100 mismatch parameters of a real amplifier.
- **Evidence.** Independent normal sampling is the only built choice. Best number: no number here. [DECISIONS R16](../../DECISIONS.md#the-registered-items-and-the-time-loop), [DECISIONS Brief 6.1](../../DECISIONS.md#the-registered-items-and-the-time-loop). Code: `src/estimate/points.zig`.

### D-SS3 AC on the operating point's pivot order: TAKEN

- **What it is.** Frequencies are lanes that replay on trial.
- **Reasoning.** At low frequency `G + jwC` is close to G, so G's own pivots serve every frequency and all replay together: 73.5 to 12.0 ms for 101 frequencies.
- **What would improve or reopen it.** D-K23c for frequencies that still deviate.
- **Evidence.** 73.5 to 12.0 ms on 101 frequencies (core). Best number: 6.1x (core). [DECISIONS SS3](../../DECISIONS.md#the-small-signal-analyses-plan-phase-3). Code: `src/small_signal/order.zig`.

### D-K23c Deviation test inside the replay kernel: OPEN: re-judge

- **What it is.** An exact trial for complex lanes as well.
- **Reasoning.** K23 proves "this lane would have chosen the same pivot" from the multipliers. For complex numbers measured as |re| + |im| that proof fails, because the measure is not multiplicative, so complex lanes that deviate take slow factors. An exact test inside the kernel was refused because no bench case needed it. `ac_amp_100` later ran at 0.74x ngspice with fallbacks suspected and never counted.
- **What would improve or reopen it.** Count fallbacks on `ac_amp_100` first. A margin of 2 in place of 1 would cover the measure's error (within sqrt 2 of the modulus) and needs no second table; that variant is not in any source and is untested.
- **Evidence.** Needs a second table through every replay entry; "not needed by any bench case", but `ac_amp_100` later fell back. Best number: no number. [DECISIONS K23](../../DECISIONS.md#the-bottleneck-researchs-remaining-fixes-items-3-4-5-and-11). Code: missing.

### D-SS8 Sparse shift-invert Arnoldi for poles: OPEN

- **What it is.** Poles of circuits over 200 unknowns from the sparse factor.
- **Reasoning.** Dense, up to 200 unknowns; past that the analysis refuses. QZ was recommended and a shifted QR built.
- **What would improve or reopen it.** PLAN step 5: shift-invert Arnoldi on the sparse factor, checked against the dense path under 200.
- **Evidence.** The dense path refuses above 200. Best number: no number. [DECISIONS SS8](../../DECISIONS.md#the-small-signal-analyses-plan-phase-3), [DECISIONS BA5](../../DECISIONS.md#round-5-step-0-a-clean-base). Code: `src/analysis/pz.zig`.

### D-SS9 Flicker noise: OPEN

- **What it is.** 1/f device noise.
- **Reasoning.** The contract gives one density a source and no frequency, so flicker noise cannot be said. A noise run on such a model gives NaN and not a wrong number.
- **What would improve or reopen it.** PLAN step 5. An amplitude and an exponent beside the white part are enough for ngspice's models.
- **Evidence.** The contract's `noise` takes no frequency; a correlated or flicker term reads NaN. Best number: not a speed item. [DECISIONS SS9](../../DECISIONS.md#the-small-signal-analyses-plan-phase-3), [DECISIONS M10](../../DECISIONS.md#the-production-models). Code: missing (contract).

### D-SS9t Circuit temperature: OPEN

- **What it is.** `.temp` and per-instance temperature.
- **Reasoning.** No reason recorded beyond "the circuit has no temperature". Resistor noise uses 300 K; ngspice's default is 300.15 K.
- **What would improve or reopen it.** Not in PLAN. One field on the circuit, read by noise and by the cards' preparation. Needed before any deck with `.temp`.
- **Evidence.** Resistor noise is fixed at 300 K; the circuit has no temperature. Best number: not a speed item. [DECISIONS SS9](../../DECISIONS.md#the-small-signal-analyses-plan-phase-3). Code: missing.

### D-SS10 Device parameter derivatives: OPEN

- **What it is.** Sensitivity to card and instance fields.
- **Reasoning.** Sensitivities exist for sources, resistors and capacitors only, since a model does not declare how its current depends on its parameters. Device fields read NaN.
- **What it assumed.** That nobody asks for it. The control variate of B4 needs exactly these derivatives, so the 313x of A5 is unreachable without them.
- **Lesson.** The dependency between two open items (device sensitivity and Monte Carlo) is written in no plan.
- **What would improve or reopen it.** PLAN step 5, done before B4. A central difference of the kernel per mismatch parameter is enough for a control variate, because a biased surrogate costs samples and not correctness.
- **Evidence.** NaN today; AC's second derivative is a central difference. Best number: no number. [DECISIONS SS10](../../DECISIONS.md#the-small-signal-analyses-plan-phase-3). Code: missing (contract, request 33).

### D-SS11 A6 on a trapezoid trajectory with events: OPEN

- **What it is.** Transient noise by one backward sweep over the recorded run.
- **Reasoning.** One forward run and one backward sweep replace hundreds of noisy transients. Built for backward Euler, while the transient is trapezoidal, and nothing records a transient. So a proven body has no caller.
- **Lesson.** The body was finished against its known gap's test, whose fixture was hand-made; the gap closed while the feature did not exist.
- **What would improve or reopen it.** PLAN step 5: record, trapezoid adjoint, jumps at events.
- **Evidence.** Backward Euler only, and no transient records a trajectory. Best number: 2.8666 uV matched to 1e-9 on round 1's tone (core). [DECISIONS SS11](../../DECISIONS.md#the-small-signal-analyses-plan-phase-3). Code: `src/solver/integrate/adjoint_noise.zig`.

### D-M5 `request_reject_at` from a model: OPEN

- **What it is.** A model asks the host to retry at an earlier time.
- **Reasoning.** A model may ask for the step to be retried earlier. Nothing in the loop can act on it, so the state becomes NaN and the run fails loudly.
- **What would improve or reopen it.** Low priority: none of the four default models uses it. Turn it into a rejected step with the asked time as a breakpoint, which the loop already supports.
- **Evidence.** Gives NaN state today. Best number: no number. [DECISIONS M5](../../DECISIONS.md#the-production-models). Code: missing.

### D-M6 Evaluation told its analysis, time and iteration: OPEN

- **What it is.** VerA's `SimState`.
- **Reasoning.** Models that ask which analysis or iteration runs always hear "operating point". MOS1's Meyer capacitances in time need the truth, so its transient charges could not be mapped when this was decided.
- **What it assumed.** BSIM4, PSP103 and the diode never ask.
- **What would improve or reopen it.** Pass one flag, "static or time", as a card field; it adds no coupling to the iteration. Check MOS1 against ngspice.
- **Evidence.** Every evaluation is the DC one; MOS1's Meyer charges in time cannot be mapped. Best number: no number. [DECISIONS M6](../../DECISIONS.md#the-production-models). Code: missing (contract).

### D-ML1 Production models behind one C entry table: TAKEN

- **What it is.** One precompiled object a model, called per chunk.
- **Reasoning.** A generated model is about 24,000 lines. Compiled in every test program it made builds run past 50 minutes. One object a model behind a table of functions, called once a chunk, costs nothing at run time (-2.4 to +4.6%, inside the noise) and is bitwise the inline build.
- **Lesson.** Calling per chunk in place of per device also gave 18 to 27%.
- **What would improve or reopen it.** None.
- **Evidence.** Same bits as inline; run time within the spread. Best number: per-chunk call 18 to 27% faster than per point (core). [DECISIONS ML1](../../DECISIONS.md#the-model-library-production-models-precompiled), [DECISIONS ML5](../../DECISIONS.md#the-model-library-production-models-precompiled). Code: `src/vera/`.

### D-ML4 Production models on a card: OPEN

- **What it is.** The same model set compiled to PTX and SASS.
- **Reasoning.** The models would compile to a card the way they compile to a CPU object; only the place for it exists. It fell out of the plan until 2026-12-22.
- **What would improve or reopen it.** PLAN step 5, GPU path. See topic 08.
- **Evidence.** Only the seam exists. Best number: see topic 08. [DECISIONS ML4](../../DECISIONS.md#the-model-library-production-models-precompiled), [DECISIONS G8](../../DECISIONS.md#gpu-the-bitwise-oracle-on-cards-the-calibration-tool-measured-machine-files-plan-phase-6). Code: missing.

### D-P2f Shooting on `tran`'s own adaptive grid: OPEN

- **What it is.** Reuse the transient loop.
- **Reasoning.** Shooting asks "which start returns to itself after a period". With error-controlled steps the grid changes with the start, so the map jumps and Newton fails. A fixed uniform grid was chosen.
- **What it assumed.** That the only alternative to a uniform grid is an adaptive one.
- **What would improve or reopen it.** Take the grid of one ordinary transient period and freeze it. Steps gather at the edges, and the map stays smooth. Test on the ring oscillator case: kill under 2x fewer steps at equal waveform error.
- **Evidence.** An error-controlled grid makes the period map discontinuous. Best number: no number. [DECISIONS P2](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: `src/periodic/flow.zig`.

### D-P3s Matrix-free shooting: OPEN

- **What it is.** GMRES on `M - I`.
- **Reasoning.** The start's correction needs `(M - I) dx = r`, with M the period's sensitivity. Building M costs one extra solve per unknown per step. Matrix-free GMRES needs one a Krylov step. The dense form was built because the planner had no field for the choice.
- **Lesson.** A missing enum value decided an algorithm.
- **What would improve or reopen it.** PLAN step 5; `linear/gmres.zig` exists. All columns of M use the same step factor, so the shared-factor solve (D-K16s, 7 to 15x) also speeds up the dense form; nobody has connected the two.
- **Evidence.** Dense update up to 2,000 unknowns, one sensitivity column an unknown. Best number: no number in core. [DECISIONS P3](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: `src/solver/steady/shooting.zig`.

### D-P4b Precondition the oscillator border in harmonic balance: OPEN

- **What it is.** Include the frequency column and phase row.
- **Reasoning.** For an oscillator the frequency is one more unknown. Its row and column are left out of the preconditioner. No reason recorded.
- **What would improve or reopen it.** Count GMRES steps with and without a bordered preconditioner (one more solve, stored). Kill under 1.3x.
- **Evidence.** "the border is not preconditioned". Best number: no number. [DECISIONS P4](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: `src/periodic/balance.zig`.

### D-P6c Complex GMRES for periodic small signal: OPEN

- **What it is.** A complex body in place of the real equivalent.
- **Reasoning.** Complex systems are solved as real ones of twice the size with the same GMRES. A complex body would take up to half the iterations (argued). Refused to avoid a second body.
- **What would improve or reopen it.** Only if periodic noise becomes a target. The element-generic factor (SS1) shows the way: one body over two element types.
- **Evidence.** "fewer iterations, at most twice", at the price of a second body. Best number: up to 2x fewer (argued). [DECISIONS P6](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: missing.

### D-P8o PNOISE of an oscillator: OPEN

- **What it is.** Phase noise on an autonomous orbit.
- **Reasoning.** On an oscillator the periodic noise matrix is singular at the carrier. The code runs and publishes numbers. The decision itself says nothing refuses it.
- **Lesson.** A known wrong answer was written into the decisions and not into a test or a refusal.
- **What would improve or reopen it.** Refuse it now; it is a one-line check. Phase noise proper needs the projection vector of Demir, Mehrotra and Roychowdhury.
- **Evidence.** Singular at the carrier, and nothing refuses it: a silent wrong answer. Best number: no number. [DECISIONS P8](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: `src/analysis/pnoise.zig`.

### D-P9 Digital events: delays, clocks, device crossings: OPEN

- **What it is.** `accept` with a time, a clock primitive, `crossing` functions read by the loop.
- **Reasoning.** Digital blocks run on state and thresholds. Three things need an interface change and are requests 40 and 41: a time in `accept`, so a block can schedule a delayed edge and a clock can exist; and device-declared crossings.
- **What it assumed.** Hand-named crossings in the analysis parameters, enough for a counter.
- **What would improve or reopen it.** PLAN rule: the interface gains `seed` and the DC pattern, nothing else. So this waits for the owner.
- **Evidence.** Requests 40 and 41 open; crossings are listed by hand in `Params.crossings`. Best number: no number. [DECISIONS P9](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: `src/device/models/toggle.zig`.

### D-P9p Digital state in a periodic steady state: OPEN

- **What it is.** Carry bits across the period.
- **Reasoning.** A divider's bits must return after a period, not be restored. `pss` refuses such circuits.
- **What would improve or reopen it.** Two periods of a divide-by-two is a period; let the user give the ratio and check the bits at the end.
- **Evidence.** Known gap `periodic_digital_state`; `pss` refuses. Best number: no number. [DECISIONS P9](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: `src/periodic/flow.zig`.

### D-P13 Warped envelope (S4): OPEN

- **What it is.** Harmonic balance with a slow BDF2 axis and an unknown frequency.
- **Reasoning.** 127 iterations against 6,281 on a voltage-controlled oscillator. Not started for lack of time; the stub sits in a module that cannot evaluate devices.
- **Lesson.** The seam was drawn before the algorithm was understood, so the body cannot be written where its stub is.
- **What would improve or reopen it.** PLAN step 5, as an analysis over `periodic.Balance`.
- **Evidence.** Contract only; the unwarped envelope is the same body with the frequency fixed. Best number: 127 against 6,281 iterations (prototype, VCO). [DECISIONS P13](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: `src/solver/integrate/warped_envelope.zig` (`NotBuilt`).

### D-RM8 Chord iteration on a shared nominal factor (B4): OPEN: re-judge

- **What it is.** Every sample iterates on one factor.
- **Reasoning.** Every sample iterates on the nominal circuit's factor; one that does not settle within `itl1` starts again alone. Measured in core (BENCH 21): 1,024 supply samples of a small ring 9.05 to 2.68 ms, 64 BSIM4 lanes 450 to 22.8 ms (against the ladder from zero, not against the wave start), no lane left the factor. It is off by default because a DC sweep looks like an ensemble and its far points waste 100 iterations.
- **What it assumed.** The BSIM4 gain is mostly the good start (every lane begins at the nominal answer: 2 iterations against 61), not the shared factor. The wave start has since made a cold lane cheap, so the 19.7x must be measured again.
- **Lesson.** It was refused as a default for lack of one bit ("these lanes are samples, not a sweep") that no table carries. That is a one-field change. It also accepts on the plain step test, which round 1 measured up to 65 times further from the root.
- **What would improve or reopen it.** Add the bit, the rate-aware test (R1-A4r), stop at `itl4` and not `itl1`, and run 256 mismatch lanes of a mesh circuit. Kill if over 10% of lanes leave.
- **Evidence.** A sweep's far points leave after `itl1`. Best number: 3.4x wall on `ensemble_op`, 19.7x on 64 BSIM4 lanes against the ladder (core). [DECISIONS RM8](../../DECISIONS.md#the-remaining-items-plan-phase-7). Code: `src/operating_point/root.zig`; PLAN 5 B4.

### D-G4 Splitting one lane's replay over cores in the calibrator: DISCARDED

- **What it is.** The row reads "about 1" because one lane's replay is serial.
- **Reasoning.** The row "gain of every core on one lane's replay" reads 1 because one replay is serial. See D-K6b.
- **What would improve or reopen it.** See D-K6b.
- **Evidence.** See D-K6b. Best number: 1 (core). [DECISIONS G4](../../DECISIONS.md#gpu-the-bitwise-oracle-on-cards-the-calibration-tool-measured-machine-files-plan-phase-6). Code: `src/calibrate/host.zig`.

### D-BA1 One TR-BDF2 step opens a shooting period: TAKEN

- **What it is.** Damps the modes at -1 so even step counts are not singular.
- **Reasoning.** The trapezoid turns a very fast mode's sign each step and never damps it, so after an even number of steps the start error returns unchanged and the shooting system is singular. One TR-BDF2 step at the start of the period forgets it, at the trapezoid's accuracy and one more solve a period. Backward Euler for the first step cost six times the error.
- **Lesson.** Odd step counts worked, so the fault showed only when someone asked for an even one. Sweep parity and size in tests of periodic code.
- **What would improve or reopen it.** None.
- **Evidence.** Condition of M - I falls from infinite to 1.0. Best number: error 1.60e-4 at 100 steps against 1.57e-4 for the trapezoid at 101 (core). [DECISIONS BA1](../../DECISIONS.md#round-5-step-0-a-clean-base). Code: `src/periodic/flow.zig`.

### D-D3 Declared pattern must be exact: TAKEN

- **What it is.** A device's dependency set equals its declaration, never a superset.
- **Reasoning.** A declared dependency must be exactly what the code computes, so no structural zero is stamped and a model change cannot hide a new dependency.
- **Lesson.** Exact against the code is not minimal for the circuit. BSIM4 staged 142 outputs, most of them zero, constant or collapsed for a given card; the prototype kernel needs 24 columns. The check answered the wrong question for the largest cost in the simulator.
- **What would improve or reopen it.** PLAN step 2: the pattern from the kernel's columns.
- **Evidence.** An over-wide pattern stamps zeros every iteration. Best number: BSIM4 still staged 142 outputs where a kernel needs 24 (PLAN 1A). [DECISIONS D3](../../DECISIONS.md#devices). Code: `src/device/contract.zig`; PLAN 2.

### D-PA6 AC frequencies in segments of 64, width from the factor: TAKEN

- **What it is.** Fill, factor and solve one segment in cache on one worker.
- **Reasoning.** Frequencies are independent, so they go in blocks of 64 to the workers; fill, factor and solve of one block stay in one cache. An AC run evaluates once, so the lane width must come from the factor and not the model.
- **What would improve or reopen it.** PLAN step 4: the same driver for noise, S-parameters and sensitivity. They still run the old way.
- **Evidence.** Commit e39b476; decision never written. Best number: `ac_cs_1001` 3.1x ngspice (PLAN table). [PLAN, What it should reach](../sources/lead/PLAN.md#what-it-should-reach). Code: `src/analysis/ac.zig`, `src/plan/cost.zig`.

### ES15-Tan Tangents along a transient: OPEN

- **What it is.** Move each parameter's derivative by one solve a step on the held factor.
- **Reasoning.** Derivatives along the run cost one extra solve per parameter and step on a factor that exists, in place of a whole second run per parameter. Exact on the same time grid, so no difference noise. Not built because models declare no parameter derivatives.
- **What it assumed.** ESpice's timings with 1 us evaluations, where avoided runs were dear.
- **Lesson.** One missing hook (parameter derivatives) blocks tangents, device sensitivities, control variates and ordered Sobol. It is on the plan as a detail of "noise and sensitivity".
- **What would improve or reopen it.** After D-SS10. With shared-factor solves (D-K16s) many parameters ride on one factor.
- **Evidence.** A 32-stage fit 1.05 to 0.69 s at a residual 6e5 times lower; a 128-stage fit got slower. Best number: 1.5x (measured, ESpice). [15-design-sweeps, 4](../sources/espice/15-design-sweeps.md#4-which-optimizers-fit-a-batch). Code: missing.

### ES06-4 `sqrt` in place of `pow` when the grading is one half: OPEN

- **What it is.** Pick at set-up the root for junction exponents of 0.5.
- **Reasoning.** Junction capacitances use `(1 - v/pb)^-mj`; with the usual `mj = 0.5` that is a square root, 13% of two decks' time as `pow`. ngspice branches on it. The new kernels are made per card shape, which is the natural place to choose.
- **What it assumed.** Models whose evaluation is small (diodes, MOS1). In BSIM4 the share is lower and unmeasured.
- **Lesson.** Constant folding by card shape should be a checklist: exponents of 0.5 and 1, zero coefficients, switched-off effects.
- **What would improve or reopen it.** Read the kernels on branch `vera` for a `pow` with a constant exponent. Rounding class.
- **Evidence.** `pow` was 13% of two diode decks; ngspice branches the same way. Best number: 13% of a run (measured, ESpice). [06-open-issues, Incidental findings](../sources/espice/06-open-issues.md#incidental-findings). Code: branch `vera`.

### RQ-36 Many right-hand sides on one factor in `sens` and `noise`: OPEN: re-judge

- **What it is.** Solve all parameters or sources together.
- **Reasoning.** 64 right-hand sides on one factor solve 7 to 15x faster together. Sensitivity to many parameters and noise from many sources are exactly that, and both solve one at a time. The plan's feature is there and no analysis fills it.
- **Lesson.** Same fault as D-P6: a choice whose input nobody writes.
- **What would improve or reopen it.** Fill it from `sens` (one per parameter) and solve in lanes. Bits must equal the one-at-a-time solve. Part of PLAN step 4's shared driver.
- **Evidence.** `sharedRightHandSides` is filled by no analysis, so the measured 7 to 15x is never used. Best number: 7 to 15x (core, kernel). [request 36](../../REQUESTS.md), [DECISIONS K16](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a). Code: missing; `src/analysis/sens.zig`.

### RQ-39 Choose the periodic solver from the circuit: OPEN

- **What it is.** Harmonic balance where few unknowns are nonlinear.
- **Reasoning.** Harmonic balance wins on nearly linear circuits and shooting on switching ones, and the planner cannot tell them apart, so it always shoots.
- **What would improve or reopen it.** Count unknowns touched by devices; take harmonic balance under, say, 10%. The threshold needs a measurement on three circuits.
- **Evidence.** No session carries hints, so harmonic balance never runs by itself. Best number: no number. [request 39](../../REQUESTS.md). Code: missing.

### R1-A6k Several outputs or instants in one backward sweep: OPEN

- **What it is.** K right-hand sides share the stored step factors.
- **Reasoning.** The backward sweep is sequential in time and independent across outputs, so K outputs are K lanes on the same factors. Cheap independence, never tried because A6 has no trajectory.
- **What would improve or reopen it.** After A6 runs: 8 instants in one sweep should cost under 1.5 sweeps.
- **Evidence.** Argued in round 2. Best number: no number. [round 2, A6](../sources/lead/RESEARCH-challengers-v2.md#a6-adjoint-sampled-noise-stands-on-all-three-classes). Code: missing.

### R3-X4o Sobol dimensions ordered by sensitivity: OPEN

- **What it is.** Give the best dimensions to the parameters that matter.
- **Reasoning.** Low-discrepancy points are best in their first dimensions. The published gains sorted parameters by influence first. Our plan says "Sobol" and mentions no order.
- **What would improve or reopen it.** Needs sensitivities. One line in the B4 item: order before scrambling.
- **Evidence.** Published gains used ordered, unscrambled points; ours are unordered, scrambled. Best number: 1.9 to 51x (published). [r3 audit, (g)](../sources/r3/audit/AUDIT.md#g-the-ensemble-estimators). Code: missing.

### R3-T2 Packed `log1p`: OPEN

- **What it is.** The one math function that runs a lane at a time.
- **Reasoning.** Gompute's f64 `log1p` runs one lane after another, which made width 8 slower than 4 on a body that uses it.
- **What would improve or reopen it.** Search the straight-line kernels for `log1p`. If none calls it, close this.
- **Evidence.** Width 8 falls to 0.81x on a body that calls it. Best number: 0.81 to 0.91x at width 8 (measured). [build brief, 3. Decisions taken](../sources/lead/circuit-core-build-prompt.md#3-decisions-taken). Code: missing.
