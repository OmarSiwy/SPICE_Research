# Verdicts: the builders' choices in the analyses

### D-R16 Sobol points and scrambled replicates: TAKEN (for means)

- **What it is.** Low-discrepancy samples for ensembles.
- **Reasoning.** Independent samples are the default because their error bar is standard. Scrambled Sobol cut the variance of B4's cheap level 15 to 53x on six parameters and 24.8x inside 96 dimensions, both on toys; published gains (1.9 to 51x at 31 to 403 variables) ordered the dimensions by sensitivity and did not scramble.
- **What it assumed.** That an error estimate is needed; scrambling with 8 to 16 replicates provides one.
- **What would improve or reopen it.** PLAN step 5, B4. Kill as an option if it gives under 3x on 100 mismatch parameters of a real amplifier.
- **Evidence.** Independent normal sampling is the only built choice. Best number: no number here. [DECISIONS R16](../../DECISIONS.md#the-registered-items-and-the-time-loop), [DECISIONS Brief 6.1](../../DECISIONS.md#the-registered-items-and-the-time-loop).

**2026-12-22, campaign.** Its line was 3x on 100 mismatch parameters of a real amplifier: passed for the mean by far, failed for sigma. Take it with replicates where a mean is asked, and expect little for a sigma in many dimensions. See r3-X4. [report](../../../research/campaign/evaluations/REPORT.md).

### D-SS3 AC on the operating point's pivot order: TAKEN

- **What it is.** Frequencies are lanes that replay on trial.
- **Reasoning.** At low frequency `G + jwC` is close to G, so G's own pivots serve every frequency and all replay together: 73.5 to 12.0 ms for 101 frequencies.
- **What would improve or reopen it.** D-K23c for frequencies that still deviate.
- **Evidence.** 73.5 to 12.0 ms on 101 frequencies (core). Best number: 6.1x (core). [DECISIONS SS3](../../DECISIONS.md#the-small-signal-analyses-plan-phase-3). Code: `src/analysis/small_signal/order.zig`.

### D-K23c Deviation test inside the replay kernel: OPEN: re-judge

**2026-12-22, campaign, both paths.** On a card: cannot exist there: it tests the pivots of complex lanes, and small-signal analyses stay on the host (ES-FREQ).

- **What it is.** An exact trial for complex lanes as well.
- **Reasoning.** K23 proves "this lane would have chosen the same pivot" from the multipliers. For complex numbers measured as |re| + |im| that proof fails, because the measure is not multiplicative, so complex lanes that deviate take slow factors. An exact test inside the kernel was refused because no bench case needed it. `ac_amp_100` later ran at 0.74x ngspice with fallbacks suspected and never counted.
- **What would improve or reopen it.** Count fallbacks on `ac_amp_100` first. A margin of 2 in place of 1 would cover the measure's error (within sqrt 2 of the modulus) and needs no second table; that variant is not in any source and is untested.
- **Evidence.** Needs a second table through every replay entry; "not needed by any bench case", but `ac_amp_100` later fell back. Best number: no number. [DECISIONS K23](../../DECISIONS.md#the-bottleneck-researchs-remaining-fixes-items-3-4-5-and-11). Code: missing.

### D-SS8 Sparse shift-invert Arnoldi for poles: TAKEN

**2026-12-23: built, as SS13** ([DECISIONS SS13](../../DECISIONS.md)). Block by block of the pencil, dense blocks whole, larger ones by shift and invert on the sparse factor. What was planned below left out two things that decided it: a transfer function's chain at infinity, which rounding opens into false zeros, and clusters of equal gates.

- **What it is.** Poles of circuits over 200 unknowns from the sparse factor.
- **Reasoning.** Dense, up to 200 unknowns; past that the analysis refuses. QZ was recommended and a shifted QR built.
- **What would improve or reopen it.** PLAN step 5: shift-invert Arnoldi on the sparse factor, checked against the dense path under 200.
- **Evidence.** The dense path refuses above 200. Best number: no number. [DECISIONS SS8](../../DECISIONS.md#the-small-signal-analyses-plan-phase-3), [DECISIONS BA5](../../DECISIONS.md#round-5-step-0-a-clean-base). Code: `src/analysis/pz.zig`.

### D-SS9 Flicker noise: TAKEN

- **What it is.** 1/f device noise.
- **Reasoning.** The contract gives one density a source and no frequency, so flicker noise cannot be said. A noise run on such a model gives NaN and not a wrong number.
- **What would improve or reopen it.** PLAN step 5. An amplitude and an exponent beside the white part are enough for ngspice's models.
- **Evidence.** The contract's `noise` takes no frequency; a correlated or flicker term reads NaN. Best number: not a speed item. [DECISIONS SS9](../../DECISIONS.md#the-small-signal-analyses-plan-phase-3), [DECISIONS M10](../../DECISIONS.md#the-production-models). Code: missing (contract).

**2026-12-22, campaign (machine).** Take. The same gap as V18; one work item. [report](../../../research/campaign/machine/REPORT.md)

### D-SS9t Circuit temperature: TAKEN

- **What it is.** `.temp` and per-instance temperature.
- **Reasoning.** No reason recorded beyond "the circuit has no temperature". Resistor noise uses 300 K; ngspice's default is 300.15 K.
- **What would improve or reopen it.** Not in PLAN. One field on the circuit, read by noise and by the cards' preparation. Needed before any deck with `.temp`.
- **Evidence.** Resistor noise is fixed at 300 K; the circuit has no temperature. Best number: not a speed item. [DECISIONS SS9](../../DECISIONS.md#the-small-signal-analyses-plan-phase-3). Code: missing.

**2026-12-22, campaign (machine).** Take. Any deck with `.temp` is wrong without it. Cards are prepared at one temperature today; one field on the circuit. [report](../../../research/campaign/machine/REPORT.md)

### D-SS10 Device parameter derivatives: TAKEN

- **What it is.** Sensitivity to card and instance fields.
- **Reasoning.** Sensitivities exist for sources, resistors and capacitors only, since a model does not declare how its current depends on its parameters. Device fields read NaN.
- **What it assumed.** That nobody asks for it. The control variate of B4 needs exactly these derivatives, so the 313x of A5 is unreachable without them.
- **Lesson.** The dependency between two open items (device sensitivity and Monte Carlo) is written in no plan.
- **What would improve or reopen it.** PLAN step 5, done before B4. A central difference of the kernel per mismatch parameter is enough for a control variate, because a biased surrogate costs samples and not correctness.
- **Evidence.** NaN today; AC's second derivative is a central difference. Best number: no number. [DECISIONS SS10](../../DECISIONS.md#the-small-signal-analyses-plan-phase-3). Code: missing (contract, request 33).

**2026-12-22, campaign (machine).** Take. The same item as dev-dfdp. [report](../../../research/campaign/machine/REPORT.md)

### D-SS11 A6 on a trapezoid trajectory with events: TAKEN

**2026-12-22, campaign (exact).** The backward sweep holds on a trapezoid trajectory with backward Euler behind corners and jumps of the state at events: 24 nodes, 40 sources, conductances and capacitances that move, 400 steps: 1.8e-15 from the covariance recursion, for one transposed solve a step against 64. Two thousand noisy runs agree within their own noise. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** Transient noise by one backward sweep over the recorded run.
- **Reasoning.** One forward run and one backward sweep replace hundreds of noisy transients. Built for backward Euler, while the transient is trapezoidal, and nothing records a transient. So a proven body has no caller.
- **Lesson.** The body was finished against its known gap's test, whose fixture was hand-made; the gap closed while the feature did not exist.
- **What would improve or reopen it.** PLAN step 5: record, trapezoid adjoint, jumps at events.
- **Evidence.** Backward Euler only, and no transient records a trajectory. Best number: 2.8666 uV matched to 1e-9 on round 1's tone (core). [DECISIONS SS11](../../DECISIONS.md#the-small-signal-analyses-plan-phase-3). Code then: `src/solver/integrate/adjoint_noise.zig`.

**2026-12-23: built,** on the published run instead of a recorded one, by TR-BDF2 with a jump of a source landed on; jumps the state sets off are refused. See [r1-A6](05a-small-signal-periodic-envelope.md#r1-a6-noise-at-one-instant-by-an-adjoint-sweep-taken).

### D-P2f Shooting on the steps that a transient takes, held: TAKEN

- **What it is.** One period by the transient's own clock says where the steps end and which are of order one. They are held while Newton looks for the start, coarse ones first, then the card's. The period that is found runs once more on the halves of all steps, and what its end leaves is carried through the found map.
- **Reasoning.** Steps that change with the start make the period's map jump; held they do not. An edge wants short steps behind it, which equal ones have only everywhere: 1,024 equal steps of a boost were worse than 140 of these. The mismatch of the halves alone is one period's drift; a pump's output remembers a thousand, and its map knows them.
- **Measured,** 1 January 2027: 160 of 160 searches on ten circuits with edges within 1% of a swing for 69 before; of sixteen circuits drawn afterwards fourteen, one has no judge and one, a forward converter, no period. A period with edges costs 0.05 to 3.3 times what equal steps did, one without keeps its bytes and pays 0.1 to 0.6% for the question whether its steps serve.
- **Earlier,** 22 December 2026 (campaign, [report](../../../research/campaign/steps/REPORT.md)): the frozen grid of a transient, every second or third point kept, needs 2.1 to 2.5x fewer steps than even ones on an amplifier and as many on logic with an edge every 25 ps.
- **Tried and not taken,** 1 January 2027. Equal steps that land on corners: 250 and 500 of them do, and were 15 and 5% off. Cutting equal steps round for round by the transient's test: right, but 6,700 to 12,000 steps for a boost, for the trapezoid's ringing behind an edge reads as an error that only shorter steps take away. The period on equal points alone as the published table: the mean of a square wave over 257 points is up to 0.4% off.
- **Tried and not taken,** 2 January 2027: the steps of [sh-own](04a-steps-and-skipping.md#sh-own-steps-of-our-own-for-a-deck-that-names-no-trtol-taken). Their test takes 0.99 of the work at 1.07 of the error, and 6 of 160 runs leave their 1%; their guess through three points 0.98, and one of 45 periods is lost. A period's steps were tested more tightly from the start and are halved besides.
- **Improve or reopen.** `.pac` and `.pnoise` read the period at 65 to 201 equal points; on the held steps themselves they would lose nothing at an edge. A flyback that rings a hundred turns takes 3,000 steps.
- **Evidence.** [DECISIONS P36](../../DECISIONS.md); `research/period-steps/`. Code: `src/analysis/periodic/stepped.zig`, `kept.zig`.

### D-P3s Matrix-free shooting: TAKEN

**2026-12-28, built** as cA08-mf (DECISIONS P17), at every size; the limit of 2,000 is gone.

**2026-12-28.** Settled with cA08-mf: it wins at every size, by 13 to 92 times from 300 unknowns up. The limit of 2,000 goes with the dense update.

- **What it is.** GMRES on `M - I`.
- **Reasoning.** The start's correction needs `(M - I) dx = r`, with M the period's sensitivity. Building M costs one extra solve per unknown per step. Matrix-free GMRES needs one a Krylov step. The dense form was built because the planner had no field for the choice.
- **Lesson.** A missing enum value decided an algorithm.
- **What would improve or reopen it.** PLAN step 5; `linear/matrix/gmres.zig` exists. All columns of M use the same step factor, so the shared-factor solve (D-K16s, 7 to 15x) also speeds up the dense form; nobody has connected the two.
- **Evidence.** Dense update up to 2,000 unknowns, one sensitivity column an unknown. Best number: no number in core. [DECISIONS P3](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: `src/solver/steady/shooting.zig`.

### D-P4b Precondition the oscillator border in harmonic balance: TAKEN

**2026-12-22, campaign.** The core preconditions harmonic balance with the period's mean and leaves the frequency's column and the phase row to GMRES. Taking them in costs one more preconditioner solve a Newton step, kept, and one update an iteration. On an LC oscillator 26 GMRES iterations become 17 (1.53x) at 8, 16 and 32 harmonics; on a ring of three 44, 43 and 42 become 29, 26 and 26; on a ring of nine, a Newton step, 34 becomes 28, 42 becomes 34 and 42 becomes 35 (1.2x). Summed 179.8 against 136.8. It saves some iterations out of every solve and does not touch what makes the ring of nine hard, which is the hard switching the mean does not see. The same periods come out. On a card an iteration is a dependent round, so the gain is the same. Smooth transistors in a toy harness. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Include the frequency column and phase row.
- **Reasoning.** For an oscillator the frequency is one more unknown. Its row and column are left out of the preconditioner. No reason recorded.
- **What would improve or reopen it.** Count GMRES steps with and without a bordered preconditioner (one more solve, stored). Kill under 1.3x.
- **Evidence.** "the border is not preconditioned". Best number: no number. [DECISIONS P4](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: `src/analysis/periodic/balance.zig`.

### D-P6c Complex GMRES for periodic small signal: TAKEN

**2026-12-22, campaign.** The periodic small-signal systems of a mixer, an LC oscillator and rings of three and nine, at 8 and 32 harmonics and ten offsets, same preconditioner and tolerance: 1,877 iterations on the real system of twice the size, 1,186 on the complex one. The mixer and the LC oscillator need one to four iterations each way and gain nothing; the rings, which switch hard, gain 1.54 to 1.77x. A product and a preconditioner cost the same either way; an orthogonalisation step costs twice as much, over fewer vectors. On a card an iteration is a dependent round, so the gain is the same 1.58x. Smooth transistors in a toy harness, not the core's own circuits. [report](../../../research/campaign/iterations/REPORT.md).

**2026-12-22, campaign, both paths.** On a card: cannot exist there: periodic small-signal analysis runs on the host, and a second body for complex numbers would be host code.

- **What it is.** A complex body in place of the real equivalent.
- **Reasoning.** Complex systems are solved as real ones of twice the size with the same GMRES. A complex body would take up to half the iterations (argued). Refused to avoid a second body.
- **What would improve or reopen it.** Only if periodic noise becomes a target. The element-generic factor (SS1) shows the way: one body over two element types.
- **Evidence.** "fewer iterations, at most twice", at the price of a second body. Best number: up to 2x fewer (argued). [DECISIONS P6](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: missing.

### D-P8o PNOISE of an oscillator: TAKEN

- **What it is.** Phase noise on an autonomous orbit.
- **Reasoning.** On an oscillator the periodic noise matrix is singular at the carrier. The code runs and publishes numbers. The decision itself says nothing refuses it.
- **Lesson.** A known wrong answer was written into the decisions and not into a test or a refusal.
- **What would improve or reopen it.** Refuse it now; it is a one-line check. Phase noise proper needs the projection vector of Demir, Mehrotra and Roychowdhury.
- **Evidence.** Singular at the carrier, and nothing refuses it: a silent wrong answer. Best number: no number. [DECISIONS P8](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: `src/analysis/pnoise.zig`.

**2026-12-22, campaign (machine).** Take. A silent wrong answer: `pnoise` on an oscillator divides by a matrix that is singular at the carrier, the file's own header says so, and nothing refuses it. One check on the orbit's phase condition. First of this list. [report](../../../research/campaign/machine/REPORT.md)

### D-P9 Digital events: delays, clocks, device crossings: OPEN

**2026-12-22, campaign (interface).** What the two requests are worth is counted now: see [D-D7](12i-device-decisions.md#d-d7-hooks-declared-with-no-caller-crossing-region-q_unlatched-min_response_delay-breakpoint-discarded). A dated answer is needed for the model to be right at all: with the answer at the accepted time (delay 0) 104 to 249 steps are refused on circuits where a declared delay refuses none. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** `accept` with a time, a clock primitive, `crossing` functions read by the loop.
- **Reasoning.** Digital blocks run on state and thresholds. Three things need an interface change and are requests 40 and 41: a time in `accept`, so a block can schedule a delayed edge and a clock can exist; and device-declared crossings.
- **What it assumed.** Hand-named crossings in the analysis parameters, enough for a counter.
- **What would improve or reopen it.** PLAN rule: the interface gains `seed` and the DC pattern, nothing else. So this waits for the owner.
- **Evidence.** Requests 40 and 41 open; crossings are listed by hand in `Params.crossings`. Best number: no number. [DECISIONS P9](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: `src/device/model/models/toggle.zig`.

### D-P9p Digital state in a periodic steady state: OPEN

**2026-12-22, campaign, both paths.** A feature, now in step 5's list. The core must offer: digital bits as part of a period's state, a ratio given by the user, and a check that the bits return after that many periods.

- **What it is.** Carry bits across the period.
- **Reasoning.** A divider's bits must return after a period, not be restored. `pss` refuses such circuits.
- **What would improve or reopen it.** Two periods of a divide-by-two is a period; let the user give the ratio and check the bits at the end.
- **Evidence.** Known gap `periodic_digital_state`; `pss` refuses. Best number: no number. [DECISIONS P9](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: `src/analysis/periodic/flow.zig`.

**2026-12-22, campaign (machine).** Not now. Refused loudly today. [report](../../../research/campaign/machine/REPORT.md)

### D-P13 Warped envelope (S4): TAKEN

**2026-12-22, campaign (approximate).** A transistor ring fits the fast axis with 6 to 16 harmonics: see [r3-S4](05a-small-signal-periodic-envelope.md#r3-s4-warped-envelope-for-oscillators-taken). [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** Harmonic balance with a slow BDF2 axis and an unknown frequency.
- **Reasoning.** 127 iterations against 6,281 on a voltage-controlled oscillator. Not started for lack of time; the stub sits in a module that cannot evaluate devices.
- **Lesson.** The seam was drawn before the algorithm was understood, so the body cannot be written where its stub is.
- **What would improve or reopen it.** PLAN step 5, as an analysis over `periodic.Balance`.
- **Evidence.** Contract only; the unwarped envelope is the same body with the frequency fixed. Best number: 127 against 6,281 iterations (prototype, VCO). [DECISIONS P13](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). No code: the empty stub went with the cleanup.

### D-RM8 Chord iteration on a shared nominal factor (B4): OPEN: re-judge

- **What it is.** Every sample iterates on one factor.
- **Reasoning.** Every sample iterates on the nominal circuit's factor; one that does not settle within `itl1` starts again alone. Measured in core (BENCH 21): 1,024 supply samples of a small ring 9.05 to 2.68 ms, 64 BSIM4 lanes 450 to 22.8 ms (against the ladder from zero, not against the wave start), no lane left the factor. It is off by default because a DC sweep looks like an ensemble and its far points waste 100 iterations.
- **What it assumed.** The BSIM4 gain is mostly the good start (every lane begins at the nominal answer: 2 iterations against 61), not the shared factor. The wave start has since made a cold lane cheap, so the 19.7x must be measured again.
- **Lesson.** It was refused as a default for lack of one bit ("these lanes are samples, not a sweep") that no table carries. That is a one-field change. It also accepts on the plain step test, which round 1 measured up to 65 times further from the root.
- **What would improve or reopen it.** Both measured ensembles moved the supply, never the devices (B11), so the claim about mismatch is untested. Add the bit, the rate-aware test (R1-A4r), stop at `itl4` and not `itl1`, and run 256 lanes of device mismatch on a mesh circuit. Kill if over 10% of lanes leave.
- **Evidence.** A sweep's far points leave after `itl1`. Best number: 3.4x wall on `ensemble_op`, 19.7x on 64 BSIM4 lanes against the ladder (core). [DECISIONS RM8](../../DECISIONS.md#the-remaining-items-plan-phase-7). Code: `src/analysis/operating_point/root.zig`; PLAN 5 B4.

### D-BA1 One TR-BDF2 step opens a shooting period: TAKEN

- **What it is.** Damps the modes at -1 so even step counts are not singular.
- **Reasoning.** The trapezoid turns a very fast mode's sign each step and never damps it, so after an even number of steps the start error returns unchanged and the shooting system is singular. One TR-BDF2 step at the start of the period forgets it, at the trapezoid's accuracy and one more solve a period. Backward Euler for the first step cost six times the error.
- **Lesson.** Odd step counts worked, so the fault showed only when someone asked for an even one. Sweep parity and size in tests of periodic code.
- **What would improve or reopen it.** None.
- **Evidence.** Condition of M - I falls from infinite to 1.0. Best number: error 1.60e-4 at 100 steps against 1.57e-4 for the trapezoid at 101 (core). [DECISIONS BA1](../../DECISIONS.md#round-5-step-0-a-clean-base). Code: `src/analysis/periodic/flow.zig`.

### D-PA6 AC frequencies in segments of 64, width from the factor: TAKEN

- **What it is.** Fill, factor and solve one segment in cache on one worker.
- **Reasoning.** Frequencies are independent, so they go in blocks of 64 to the workers; fill, factor and solve of one block stay in one cache. An AC run evaluates once, so the lane width must come from the factor and not the model.
- **What would improve or reopen it.** PLAN step 4: the same driver for noise, S-parameters and sensitivity. They still run the old way.
- **Evidence.** Commit e39b476; decision never written. Best number: `ac_cs_1001` 3.1x ngspice (PLAN table). [PLAN, What it should reach](../sources/lead/PLAN.md#what-it-should-reach). Code: `src/analysis/ac.zig`, `src/session/plan/cost.zig`.

### D-B11 An ensemble with device mismatch: TAKEN

- **What it is.** Draw each transistor's threshold and gain, not the supply.
- **Reasoning.** One supply sample shifts every transistor the same way, so all lanes stay close to the nominal solution and share its factor easily. Mismatch moves each transistor its own way, by tens of millivolts, and flips the balance of pairs. "No lane left the shared factor" and "2 iterations" were measured on the easy case.
- **What it assumed.** Per-lane device fields did not exist when the case was written. They came with parameter sweeps and set one field of one device.
- **Lesson.** A stand-in was chosen for lack of an interface and kept after the interface came.
- **What would improve or reopen it.** 256 lanes, sigma 10 mV on every threshold, on the amplifier and the SRAM. Report lanes that leave the factor and the variance ratio of the levels.
- **Evidence.** Every measured ensemble and the shared-factor result move the supply, which moves all devices alike. Best number: no number. [DECISIONS B11](../../DECISIONS.md#the-bench), [BENCH, 21](../../BENCH.md#21-b4s-shared-factor-registered-item-4-request-19-the-ensemble-against-the-per-lane-path). Code: `bench/ensemble_op.zig`; `operating_point.Field` can set one field a lane.

**2026-12-22, campaign (machine).** Take. The shared-factor result for ensembles was measured on the one kind of sample that moves every transistor alike. It needs no new code but per-lane fields. Not a large-circuit item: after the trial. [report](../../../research/campaign/machine/REPORT.md)

### ES15-Tan Tangents along a transient: TAKEN (needs nothing from the model for mismatch)

**2026-12-28.** For sizes inside a card no derivative of the model is wanted either: the card set again a thousandth beside, and one evaluation at the same voltages. What a search gains by such slopes is counted under [run-beside](05b-ensembles-and-mixed-signal.md#run-beside-a-run-beside-another-run-the-circuit-kept-the-cards-that-differ-changed-taken-planned).

- **What it is.** Move each parameter's derivative by one solve a step on the held factor.
- **Reasoning.** Derivatives along the run cost one extra solve per parameter and step on a factor that exists, in place of a whole second run per parameter. Exact on the same time grid, so no difference noise. Not built because models declare no parameter derivatives.
- **What it assumed.** ESpice's timings with 1 us evaluations, where avoided runs were dear.
- **Lesson.** One missing hook (parameter derivatives) blocks tangents, device sensitivities, control variates and ordered Sobol. It is on the plan as a detail of "noise and sensitivity".
- **What would improve or reopen it.** After D-SS10. With shared-factor solves (D-K16s) many parameters ride on one factor.
- **Evidence.** A 32-stage fit 1.05 to 0.69 s at a residual 6e5 times lower; a 128-stage fit got slower. Best number: 1.5x (measured, ESpice). [15-design-sweeps, 4](../sources/espice/15-design-sweeps.md#4-which-optimizers-fit-a-batch). Code: missing.

**2026-12-22, campaign.** Prototyped in `mismatch.cpp`: one solve a parameter and step on the step's own matrix. Timed on two machines: 12.8 and 13.1 ms a run, 13.7 and 14.0 with 20 tangents. Right to 6e-8 of the largest at the median and 3e-5 at worst against differences of 1e-6. (With a difference of 1e-5 two of 64 samples were off by up to 2.7e-3: the period is read along the lines between time points and has a corner there. The differences were wrong, not the tangents.) **What blocked it does not block mismatch:** a threshold shift is a shift of the gate voltage and a current factor scales the current, so both derivatives come out of the evaluation. It feeds r1-A5, R3-X4o and li-IS. On a card the tangents are more right-hand sides on one factor: more work, no more rounds. [report](../../../research/campaign/evaluations/REPORT.md).

### RQ-36 Many right-hand sides on one factor in `sens` and `noise`: OPEN: re-judge

**2026-12-22, campaign, both paths.** A choice inside other analyses, plan step 5 ("Noise and sensitivity"), exact. The core must offer: `analysis/sens.zig` and `noise` filling the right-hand-side count of the solve request. The kernel for it stands.

- **What it is.** Solve all parameters or sources together.
- **Reasoning.** 64 right-hand sides on one factor solve 7 to 15x faster together. Sensitivity to many parameters and noise from many sources are exactly that, and both solve one at a time. The plan's feature is there and no analysis fills it.
- **Lesson.** Same fault as D-P6: a choice whose input nobody writes.
- **What would improve or reopen it.** Fill it from `sens` (one per parameter) and solve in lanes. Bits must equal the one-at-a-time solve. Part of PLAN step 4's shared driver.
- **Evidence.** `sharedRightHandSides` is filled by no analysis, so the measured 7 to 15x is never used. Best number: 7 to 15x (core, kernel). [request 36](../../REQUESTS.md), [DECISIONS K16](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a). Code: missing; `src/analysis/sens.zig`.

### RQ-39 Choose the periodic solver from the circuit: DISCARDED

**2026-12-22, campaign.** A filter, a chain of amplifiers and a switch into an LC filter, each driven by a sine and by pulses with 1% edges; fewest device evaluations for 0.1% of the output's swing. Under a sine harmonic balance wins all three (162 against 1,602 evaluations, 1,560 against 2,830, 1,096 against 13,052); under pulses it does not reach 0.1% with 128 harmonics and shooting wins all three. The share of unknowns behind devices is 3, 91 and 7% and says nothing about it. **What does is the drive:** a source with corners asks for shooting. That is known before the run, and right on these six, from which it was read. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Harmonic balance where few unknowns are nonlinear.
- **Reasoning.** Harmonic balance wins on nearly linear circuits and shooting on switching ones, and the planner cannot tell them apart, so it always shoots.
- **What would improve or reopen it.** Count unknowns touched by devices; take harmonic balance under, say, 10%. The threshold needs a measurement on three circuits.
- **Evidence.** No session carries hints, so harmonic balance never runs by itself. Best number: no number. [request 39](../../REQUESTS.md). Code: missing.

### R1-A6k Several outputs or instants in one backward sweep: OPEN

**2026-12-22, campaign, both paths.** A feature, plan step 5 with A6. The core must offer nothing beyond A6's stored steps and the transposed solve for many right-hand sides, which RQ-36 also asks for.

- **What it is.** K right-hand sides share the stored step factors.
- **Reasoning.** The backward sweep is sequential in time and independent across outputs, so K outputs are K lanes on the same factors. Cheap independence, never tried because A6 has no trajectory.
- **What would improve or reopen it.** After A6 runs: 8 instants in one sweep should cost under 1.5 sweeps.
- **Evidence.** Argued in round 2. Best number: no number. [round 2, A6](../sources/lead/RESEARCH-challengers-v2.md#a6-adjoint-sampled-noise-stands-on-all-three-classes). Code: missing.

### R3-X4o Sobol dimensions ordered by sensitivity: TAKEN

- **What it is.** Give the best dimensions to the parameters that matter.
- **Reasoning.** Low-discrepancy points are best in their first dimensions. The published gains sorted parameters by influence first. Our plan says "Sobol" and mentions no order.
- **What would improve or reopen it.** Needs sensitivities. One line in the B4 item: order before scrambling.
- **Evidence.** Published gains used ordered, unscrambled points; ours are unordered, scrambled. Best number: 1.9 to 51x (published). [r3 audit, (g)](../sources/r3/audit/AUDIT.md#g-the-ensemble-estimators). Code: missing.

**2026-12-22, campaign.** Tested: strongest parameter in the first dimension, by the gradient the linear control needs anyway. Better than plain order on 120 parameters (115x against 55x, sigma 2.8x against 1.7x) and for sigma on every circuit (1.4 to 5x); on the ring's mean slightly worse (0.8 to 0.9x). Its line asked 1.2x at 20 parameters or more: met but for the ring's mean. The toy's result against it (13.2 against 24.8) does not repeat. [report](../../../research/campaign/evaluations/REPORT.md).

### R4-DMD Extrapolated starts for driven shooting: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, counted: it needs as many periods as plain warm-up, on any machine.

- **What it is.** Fit a few decaying modes to the settling periods and jump to the limit (dynamic mode decomposition).
- **Reasoning.** The brief lists it among the dead of round 4: starts from fitted modes needed as many periods as plain warm-up. The numbers are in round 4's `dynamics` or `crossfield2` report, which topic 05's writer holds.
- **What would improve or reopen it.** None planned; matrix-free shooting (D-P3s) attacks the same cost.
- **Evidence.** No better than running warm-up periods, on round 4's driven circuits. Best number: no gain. [build brief, 2.5](../sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research). Code: none.

### shared-noise The rows of one noise source added as amplitudes: TAKEN

- **What it is.** A generator that a model puts on several branches is one generator. Its rows are summed with the signs of their factors, then squared; the source's first row has the share of all.
- **Reasoning.** The language says so (LRM 4.6.4.6), and PSP's induced gate noise is written that way. Three ways were weighed: the core sums (taken: 192 lines in `src` with all four faults, nothing where no noise is asked); one line in seven model files that takes the current from the noise node's voltage (every evaluation of a PSP transistor would pay for it); as powers (7 to 16% high above ft/10).
- **What it assumed.** That a source is the same or another, never partly the same. A model that wants part writes two generators, as BSIM-BULK and BSIM-CMG do.
- **What would improve or reopen it.** A model that gives a correlation matrix; none does.
- **Evidence.** openvaf-r's library of our text in ngspice 45: within 0.001% on seven transistors from 1 kHz to ft. [DECISIONS NO5](../../DECISIONS.md). Code: `src/analysis/small_signal/noise_sources.zig`.
