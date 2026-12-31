# Verdicts: ideas in the linear reading list that serve other topics

These came from sources only the `linear` writer read (ESpice notes 04, 07, 09 and 18, the two cross-field lanes, the bottleneck study), so they are judged here and point at the topic that owns them. Conventions as in [06a](06a-linear-solver-factor.md).

### X4 Scrambled Sobol points for Monte Carlo: pointer to r3-X4

**Settled 2026-12-22.** One idea, one verdict: [r3-X4](05b-ensembles-and-mixed-signal.md#r3-x4-scrambled-sobol-points-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status planned; The gain holds for smooth quantities and shrinks to 3 to 5.5x for tail indicators; best number level-1 variance 15 to 53x lower at 64 to 1,024 lanes (measured, 6 parameters); 1.9 to 51x at 31 to 403 variables (published).

- **What it is.** Draw each batch of samples from a low-discrepancy set, with 8 to 16 random scrambles for the error bar.
- **Reasoning.** The gain holds for smooth quantities and shrinks to 3 to 5.5x for tail indicators. The published study ordered dimensions by sensitivity and found scrambling harmful; ours needs scrambling for an unbiased error. Aligning one axis with the gradient made it worse (24.8 to 13.2x).
- **What it assumed.** Six parameters.
- **What would improve or reopen it.** 100 or more mismatch parameters. Kill under 2x at 1,024 lanes.
- **Evidence.** [r3 crossfield X4](../sources/r3/crossfield/REPORT.md#x4-scrambled-sobol-lanes-under-the-b4-telescope), [audit 3 (g)](../sources/lead/round3-AUDIT.md#g-the-ensemble-estimators), [PLAN](../sources/lead/PLAN.md#step-5-close-the-gaps-to-the-original-architecture-plan). Code: PLAN step 5 (B4).

### X5 Pilot surrogate as control variate and start: pointer to r3-X5

**Settled 2026-12-22.** One idea, one verdict: [r3-X5](05b-ensembles-and-mixed-signal.md#r3-x5-surrogate-as-control-variate-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status hook; Unbiased whatever the fit; best number 25x lower variance floor with 56 pilots, 45 to 1,448x under B4 (measured, toy).

- **What it is.** Fit a low-degree polynomial of the parameters to a few full solves; use it as a control variate with known mean and as every lane's start.
- **Reasoning.** Unbiased whatever the fit. Terms grow with the square of the dimension, so about 30 parameters is the argued limit; measured at 6.
- **What would improve or reopen it.** A deck at 30 parameters. Kill if residual variance exceeds a quarter of the linear model's.
- **Evidence.** [r3 crossfield X5](../sources/r3/crossfield/REPORT.md#x5-pilot-regression-surrogate-as-control-variate-and-chord-start)

### X6 Rational one-shot window: pointer to r3-X6

**Settled 2026-12-22.** One idea, one verdict: [r3-X6](04b-parallel-in-time.md#r3-x6-rational-one-shot-window-taken-circuits-without-a-transistor). Below is this lane's reading, kept for its numbers. Its ledger row said: status never tested; Kept for full-rate cards only because five complex factors cost more than one real one on a host; best number 4 to 5 independent complex solves give a linear window to 1e-8 to 1e-10 at any length, against 6 to 16 sequential solves (measured, counts).

- **What it is.** exp(z) is approximated by a sum of c_k / (z - p_k); then x(h) is a sum of independent shifted solves (h G + p_k C)^-1 C x0, half of them by symmetry.
- **Reasoning.** Kept for full-rate cards only because five complex factors cost more than one real one on a host. The shifted solves are exactly the fused AC kernel (0.83 us a frequency at 100 stages), and the four or five of them fit one vector of eight lanes. It handles linear parts only and must be cut at source breakpoints.
- **What it assumed.** One matrix at a time, factor dearer than solve. For thin linear networks on the fused AC kernel one vector does the lot.
- **Lesson.** Found the independence in time the owner now asks for, and filed it under cards.
- **What would improve or reopen it.** Next: a driven RC net of 1,000 unknowns with piecewise-linear sources, one window per source segment, against the trapezoid at equal error, on the fused kernel. Kill under 3x. Then as the linear part of a window method for devices.
- **Evidence.** [r3 crossfield X6](../sources/r3/crossfield/REPORT.md#x6-rational-one-shot-window), [audit 3 §5.3](../sources/lead/round3-AUDIT.md#53-hooks-only), [r5 solver S3](../sources/r5/solver/REPORT.md#s3-ac-acc)

### X9 Deflated Newton for further operating points: pointer to r3-P5

**Settled 2026-12-22.** One idea, one verdict: [r3-P5](03-operating-point-and-newton.md#r3-p5-deflation-all-operating-points-open). Below is this lane's reading, kept for its numbers. Its ledger row said: status hook; An analysis we do not offer, and incomplete beyond one latch; best number 3 of 3 states of one latch, 3 to 5 of 9 for two (measured, toy).

- **What it is.** Multiply the residual by a factor that blows up at roots already found; the step is only rescaled, same factor.
- **Reasoning.** An analysis we do not offer, and incomplete beyond one latch. Depends on damping (1 of 3 with a 1 V cap).
- **What would improve or reopen it.** A user need for all stable states.
- **Evidence.** [r3 crossfield X9](../sources/r3/crossfield/REPORT.md#x9-deflated-newton-for-further-operating-points)

### X10 Equality saturation on device equations: pointer to r3-X10

**Settled 2026-12-22.** One idea, one verdict: [r3-X10](10b-device-evaluation-math.md#r3-x10-equality-saturation-of-device-equations-discarded). Below is this lane's reading, kept for its numbers. Its ledger row said: status closed: measured; Pruned derivatives and sharing already take 2.64x; the rest was one rule, division by a set-up constant, which can be applied by hand; best number 1.01x exact, 1.57x with one rounding rule (measured, toy MOS).

- **What it is.** Let an e-graph search for cheaper equivalent formulas.
- **Reasoning.** Pruned derivatives and sharing already take 2.64x; the rest was one rule, division by a set-up constant, which can be applied by hand.
- **What would improve or reopen it.** Under the straight-line kernels (K1): only if a census shows many divisions by constants left.
- **Evidence.** [r3 crossfield X10](../sources/r3/crossfield/REPORT.md#x10-equality-saturation-on-device-equations-with-derivatives)

### X11 Predict a lane's start from its neighbours in parameter space: pointer to r3-X11

**Settled 2026-12-22.** One idea, one verdict: [r3-X11](05b-ensembles-and-mixed-signal.md#r3-x11-predicted-start-of-each-lane-discarded). Below is this lane's reading, kept for its numbers. Its ledger row said: status hook; Warm sweep segments start from the previous point only; best number 2.00 to 1.27 iterations with sensitivities, 1.00 with a quadratic (measured, toy).

- **What it is.** Start each sweep or sample lane from x0 plus S dp, or from a surrogate.
- **Reasoning.** Warm sweep segments start from the previous point only. The plan's sweeps still fail their 3x line on one worker at 2 to 3 evaluations a point, and one forward solve gives S for the swept source.
- **What it assumed.** One four-unknown circuit.
- **Lesson.** A cheap idea parked under ensembles while sweeps were short of their target.
- **What would improve or reopen it.** Next: secant or sensitivity predictor along `dc_sweep_1024`; count iterations. Kill over 0.8 of today's.
- **Evidence.** [r3 crossfield X11](../sources/r3/crossfield/REPORT.md#x11-parameter-axis-predictor-for-lane-starts), [PLAN](../sources/lead/PLAN.md#step-3-operating-points-and-sweeps)

### Y2a Reduced basis across mismatch: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, measured: 101 of 120 modes are above 1e-2 at 400 parameters, so no small basis exists; a property of the mismatch, not of the machine.

- **What it is.** Solve in the span of a few earlier solutions.
- **Reasoning.** Every device moves its own part of the state. Works for five corner parameters (3.25 to 1.00 iterations), where X11 does as well.
- **What would improve or reopen it.** None for mismatch.
- **Evidence.** [r4 crossfield2 §2](../sources/r4/crossfield2/REPORT.md#2-tensor-trains-and-reduced-bases-across-parameters)

### Y2c Tensor-train or cut-HDMR surrogate: pointer to r4-Y2c

**Settled 2026-12-22.** One idea, one verdict: [r4-Y2c](05b-ensembles-and-mixed-signal.md#r4-y2c-cut-hdmr-surrogate-open-on-its-line-at-120-parameters-good-at-20). Below is this lane's reading, kept for its numbers. Its ledger row said: status hook; Better than X5 below about 10 parameters, useless above 20; best number 0.010 mV at 577 solves against X5's 0.10 mV at 500 (measured, toy).

- **What it is.** Sum of one- and two-parameter functions on a small grid.
- **Reasoning.** Better than X5 below about 10 parameters, useless above 20.
- **What would improve or reopen it.** Only with X5.
- **Evidence.** [r4 crossfield2 §2](../sources/r4/crossfield2/REPORT.md#2-tensor-trains-and-reduced-bases-across-parameters)

### Y3a Dynamic mode decomposition as a start for driven shooting: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, counted: 10 to 17 period sweeps against 4 of warm-up, on any machine.

- **What it is.** Extrapolate the sequence of period-end states.
- **Reasoning.** It equals reduced-rank extrapolation to 1e-4 to 1e-10 V and saves nothing over simply waiting four periods.
- **What would improve or reopen it.** High-Q circuits, where warm-up is long: not tested.
- **Evidence.** [r4 crossfield2 §3](../sources/r4/crossfield2/REPORT.md#3-koopman-operators-and-dynamic-mode-decomposition)

### Y3b Oscillator start from the squared inverse amplitude: DISCARDED

**2026-12-22, campaign.** ngspice, BSIM4 pair, 1 nH and 1 pF a side, 400 to 600 ohm tanks, five pumps from strong to near threshold. The limit read from `a^-2` over 10 cycles is 23, 32, 28, 11 and 25% too low; from the last four of them (the one repair) 10, 24, 26, 5 and 24%. That `a^-2` is linear in time belongs to a cubic nonlinearity, which a fully switching pair is not. Aitken on the amplitude itself after 14 cycles is within 2% for the strong and middle pumps, 20% off for the weak one and useless near threshold. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** a^-2 of a growing oscillation evolves linearly, so its limit is read from a few cycles.
- **Reasoning.** Turns a failing autonomous shooting start into 3 iterations for LC oscillators; ring oscillators do not follow the law.
- **What would improve or reopen it.** A cross-coupled LC with BSIM4. Kill at 10% amplitude error after 10 cycles.
- **Evidence.** [r4 crossfield2 §3](../sources/r4/crossfield2/REPORT.md#3-koopman-operators-and-dynamic-mode-decomposition)

### Y3c Slow-axis predictor for the envelope: DISCARDED

**2026-12-22, campaign.** A switching converter's start-up (switch, inductor, two capacitors, 65 samples a period) in 100 and in 40 slow steps, at two tolerances. Newton iterations a slow step without a predictor 2.35, 3.17, 2.72 and 3.52; with a straight line 2.59, 3.58, 2.92 and 4.00; with one decaying mode 2.23, 3.38, 2.47 and 3.62. The straight line is worse everywhere: the switching edges do not move along the envelope. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Extrapolate the envelope along its slow axis.
- **Reasoning.** Moves no grid, one line to add once S4 exists.
- **What would improve or reopen it.** With S4. Kill under 1.15x.
- **Evidence.** [r4 crossfield2 §3](../sources/r4/crossfield2/REPORT.md#3-koopman-operators-and-dynamic-mode-decomposition)

### Y4 Build-time index check: pointer to r4-Y4

**Settled 2026-12-22.** One idea, one verdict: [r4-Y4](02a-formulations.md#r4-y4-structural-index-check-at-build-time-open). Below is this lane's reading, kept for its numbers. Its ledger row said: status hook; An index-2 current moves by a tolerance over h, so no integrator cures it; best number 39 ms at 152,974 unknowns; right on all index cases tried (measured).

- **What it is.** Look for loops of capacitors and voltage sources and cutsets of inductors and current sources; report them, and exempt the affected unknowns from tests that grow as 1/h.
- **Reasoning.** An index-2 current moves by a tolerance over h, so no integrator cures it. The lane wanted it registered; the audit said toy evidence and no controlled sources. TR-BDF2 removes the ringing, not the noise.
- **What would improve or reopen it.** Run it over the corpus. Kill if it flags a deck that runs correctly.
- **Evidence.** [r4 crossfield2 §4](../sources/r4/crossfield2/REPORT.md#4-structural-analysis-of-chargeflux-mna), [audit 4](../sources/lead/round4-AUDIT.md#do-not-adopt)

### ES-C4 Bypass that pays on production models: pointer to es-C4

**Settled 2026-12-22.** One idea, one verdict: [es-C4](10c-device-evaluation-less.md#es-c4-espices-latency-bypass-and-its-key-discarded). Below is this lane's reading, kept for its numbers. Its ledger row said: status closed: measured; Superseded by first-order replay (plan item 1C), which counts 3.5x to 218x fewer evaluations on quiet cases; best number sram_bsim4 1.13 to 1.22x, diode deck 0.86x (measured in ESpice).

- **What it is.** Replay a device's stamps when its voltages moved less than a tolerance, with a better key and re-arming.
- **Reasoning.** Superseded by first-order replay (plan item 1C), which counts 3.5x to 218x fewer evaluations on quiet cases. ESpice's lesson stands: the key compared bytes the evaluation never reads.
- **Lesson.** The off switch fired during the operating point and never came back, so latent decks ran without it.
- **What would improve or reopen it.** See the device topic.
- **Evidence.** [ESpice 04 C4](../sources/espice/04-levers-cpu.md#c4-bypass-that-pays-on-production-models), [ESpice 18](../sources/espice/18-lever-verdicts.md#verdicts), [PLAN](../sources/lead/PLAN.md#step-1-the-three-that-move-everything). Code: PLAN 1C.

### ES-C6 More than eight lanes, idle lanes parked: pointer to ES-C6

**Settled 2026-12-22.** One idea, one verdict: [ES-C6](09b-host-levers-in-these-notes.md#es-c6-more-than-8-evaluation-lanes-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status closed: measured; Replaced by the plan's awake threads with owned devices; best number 1.07 to 1.19x (measured in ESpice).

- **What it is.** Park waiting threads sooner and return those nothing uses.
- **Reasoning.** Replaced by the plan's awake threads with owned devices. The cap of 8 was a constant nobody had measured, yet three rounds quoted it as a fact.
- **Lesson.** A constant in code is not a measurement.
- **What would improve or reopen it.** See the CPU topic.
- **Evidence.** [ESpice 04 C6](../sources/espice/04-levers-cpu.md#c6-lanes-past-eight-and-what-idle-lanes-burn), [audit 3 (c)](../sources/lead/round3-AUDIT.md#c-hardware-against-round-2). Code: PLAN 1B.

### ES-C7 Reduce and matrix sum in one pass, home ranges for staging (C7, N8): TAKEN

**Settled 2026-12-22 (check): `built`.** Lanes disagreed (linear: planned; gpu: closed: measured). Step 1, one pass that forms `G + w C` and the residual, is decision A1 on `main`; the home ranges are r5-run-R3, planned; step 2 is ES-C7b, never counted. ESpice's 1.00 to 1.04x was at 900 ns an evaluation.

- **What it is.** The worker that evaluates a device also sums its slots.
- **Reasoning.** ESpice's own forms measured inside the noise. Our plan's ownership of rows by workers is the same cure taken further.
- **What would improve or reopen it.** See the CPU topic.
- **Evidence.** [ESpice 04 C7](../sources/espice/04-levers-cpu.md#c7-one-reduce-pass-that-also-forms-a), [ESpice 09 N8](../sources/espice/09-after-the-levers.md#n8-lane-affine-staging), [PLAN](../sources/lead/PLAN.md#step-1-the-three-that-move-everything). Code: PLAN 1B.

### ES-N3 One charge evaluation per accepted step: pointer to r5-accept

**Settled 2026-12-22.** One idea, one verdict: [r5-accept](04a-steps-and-skipping.md#r5-accept-no-evaluation-at-an-accepted-step-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status planned; ESpice ran the charge code three times a step; our core evaluated once more per accepted step, 28% of evaluations; best number 1.04 to 1.11x in ESpice; run x0.89 to 0.93 in the plan (measured).

- **What it is.** Commit the charges of the accepted iterate instead of evaluating them again.
- **Reasoning.** ESpice ran the charge code three times a step; our core evaluated once more per accepted step, 28% of evaluations.
- **Lesson.** The same fault was found, fixed there, and rebuilt here.
- **What would improve or reopen it.** None.
- **Evidence.** [ESpice 09 N3](../sources/espice/09-after-the-levers.md#n3-one-charge-evaluation-per-accepted-step), [PLAN](../sources/lead/PLAN.md#step-2-what-is-left-around-the-model). Code: PLAN step 2.

### ES-N4 Cheaper exp, log and pow: pointer to ES-N4

**Settled 2026-12-22.** One idea, one verdict: [ES-N4](09b-host-levers-in-these-notes.md#es-n4-fma-bodies-of-exp-log-and-pow-per-cpu-class-discarded-replaced). Below is this lane's reading, kept for its numbers. Its ledger row said: status planned; Superseded by table-free exp and log inside the straight-line kernels; best number 1.24 to 1.64x with FMA bodies (measured in ESpice's Gompute).

- **What it is.** Two bodies chosen by the target's FMA class.
- **Reasoning.** Superseded by table-free exp and log inside the straight-line kernels.
- **What would improve or reopen it.** See the device topic.
- **Evidence.** [ESpice 09 N4](../sources/espice/09-after-the-levers.md#n4-the-transcendental-kernels), [ESpice 18](../sources/espice/18-lever-verdicts.md#verdicts). Code: PLAN 1A.

### ES-N5 Only the derivative lanes a value needs: pointer to es-N5

**Settled 2026-12-22.** One idea, one verdict: [es-N5](10a-device-evaluation-kernels.md#es-n5-drop-derivative-lanes-that-are-zero-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status planned; Never counted in ESpice; the plan's kernels do it by construction; best number 24 output columns instead of 142 (prototype).

- **What it is.** Skip partials that are structurally zero.
- **Reasoning.** Never counted in ESpice; the plan's kernels do it by construction.
- **What would improve or reopen it.** None.
- **Evidence.** [ESpice 09 N5](../sources/espice/09-after-the-levers.md#n5-derivative-sparsity-in-the-generated-model-code), [PLAN](../sources/lead/PLAN.md#step-1-the-three-that-move-everything). Code: PLAN 1A.

### ES-N6 Skip charge and limit passes at bit-equal voltages: pointer to es-N6

**Settled 2026-12-22.** One idea, one verdict: [es-N6](10c-device-evaluation-less.md#es-n6-exact-latency-for-charge-and-limit-passes-discarded). Below is this lane's reading, kept for its numbers. Its ledger row said: status closed: measured; No BSIM4 instance holds its bits between accepted points; best number gains 1 to 2% on MOS1, loses as much on BSIM4 (measured in ESpice).

- **What it is.** Reuse a charge when the instance's voltages are bitwise unchanged.
- **Reasoning.** No BSIM4 instance holds its bits between accepted points.
- **Lesson.** Equality is the wrong test for latency; a tolerance with a first-order correction is.
- **What would improve or reopen it.** None.
- **Evidence.** [ESpice 09 N6](../sources/espice/09-after-the-levers.md#n6-latency-for-the-charge-and-limit-passes)

### ES-N7 Cheaper step bookkeeping: TAKEN

**Settled 2026-12-22 (check): `built`.** Lanes disagreed (linear: planned; gpu: closed: measured). Decision SC3 on `main`: bound, history and rates in vectors over entries, planes rotated. ESpice's 1.00x was the vectorised minimum alone. What remains is r5-passes.

- **What it is.** Rotate history instead of copying, vector minimum for the step bound.
- **Reasoning.** ESpice's first form was inside the noise; one-lane passes and rotated planes have landed in the core.
- **What would improve or reopen it.** Fuse the remaining passes.
- **Evidence.** [ESpice 09 N7](../sources/espice/09-after-the-levers.md#n7-step-bookkeeping), [PLAN](../sources/lead/PLAN.md#step-2-what-is-left-around-the-model). Code: `integrate/`; PLAN step 2.

### ES-N10 Set-up at scale: TAKEN

- **What it is.** Front end and problem creation, linear in the deck.
- **Reasoning.** For us set-up is the largest region of `op_chain_100`; at large size see `lin-symbolic-large`.
- **What would improve or reopen it.** Time a million elements.
- **Evidence.** [ESpice 09 N10](../sources/espice/09-after-the-levers.md#n10-setup-at-scale)

**2026-12-22, campaign (machine).** Take. 100,000 transistors: build 5 ms, symbolic 86 to 111 ms for an operating point, 1,500 ms for a transient (in core, runners). Tested at 100,000. All of it grows with the size but one part: the ordering of `tran_chain_100k` takes 1,230 ms against 10 at 10,000, 118 times for ten times the circuit. Cause not looked for. Look at it with the sources out. [report](../../../research/campaign/machine/REPORT.md)

### ES-rung Stop a continuation rung that cannot converge: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, measured: which rung to give up is the same question on any machine, and neither a repeated iterate nor a budget answered it.

- **What it is.** End a rung on a repeated iterate or a smaller budget.
- **Reasoning.** 500 of 616 iterations of one operating point were thrown away, but the update swings by 955 V without repeating, and the budget had both signs across two decks. ESpice noted that a bound on the *update* is what those rungs need, and left it open.
- **Lesson.** The cause was named and only the symptom was tried.
- **What would improve or reopen it.** Bounded update on ladder rungs: test on the PSP103 decks.
- **Evidence.** [ESpice 04 C8](../sources/espice/04-levers-cpu.md#c8-the-operating-point)

### ES-qpred Quadratic predictor in time: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, counted: as r5t-C5: 1.1 to 1.5 times the waits of the line in a window of 32 on five of six circuits.

- **What it is.** Extrapolate three points instead of two.
- **Reasoning.** It moved the time grid and broke at source edges. Halving iterations is large.
- **What it assumed.** ngspice's grid as the oracle.
- **Lesson.** Closed for one missing guard.
- **What would improve or reopen it.** An edge guard. Belongs to the transient topic; a window method needs exactly such a predictor.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase), [PLAN](../sources/lead/PLAN.md#not-built-and-why)

### ES-f32jac Single-precision Jacobian planes: DISCARDED

**2026-12-22, campaign, both paths.** On a card, as the matrices of the window's solve (cp-apply, narrow=4): not one round or application more on `logic_1k`, `logic_10k`, `tran_chain_10k` and `sram_10k`, and at most 0.07 of the accuracy limit on 21 cases, the same as in f64 (counted, together with the basis and the inverses in f32). Bytes of an application halve; with the other two parts that is 21.5 to 20.0 ms for the loop of `logic_10k` on an H100, 31.8 to 29.0 on an A100 (priced). The linearisation a user asks for, AC and distortion, stays f64 as this page says. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Derivatives in f32, currents in f64.
- **Reasoning.** A linearisation that is published (AC, distortion) must stay f64, and one deck stopped converging.
- **What would improve or reopen it.** An f64 retry on failure; only of use on consumer cards.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase)

### ES-elim Nonlinear elimination of internal nodes: OPEN

**2026-12-22, campaign, both paths.** For a card, from the iterations batch's count: 33 outer iterations fall to 24 for 48 inner evaluations a device. Inner evaluations inside one kernel need no launch, but each is a chain of 14 us for one transistor (measured, 24.5 us less launch and wait on an H100), so 9 rounds of 432 us and their solves stand against 48 x 14 = 0.7 ms a round if all inner solves run in every round: not a gain as counted, and close enough that the devices with internal nodes decide. The testbed's transistor in its cases has none. Open.

**2026-12-22, campaign.** Before every iteration each device's internal nodes are solved with its terminals held. PSP103 has nothing to gain (its internal node carries no current here: 952 and 952, with the clamp 167 and 167). BSIM4 with gate, body, source and drain networks, six internal nodes: 77 to 68 iterations without the clamp, 33 to 24 with it, for 10 to 13 inner evaluations a device in each solve. **CPU: dead,** 24 iterations plus 48 inner evaluations against 33. **Card: priced, not run.** An evaluation costs 24 us on an H100, 7.4 of them the launch, so a further one inside the same launch about 17. Over the four circuits that is 1,373 us of evaluation against 792, repaid by nine fewer solves once a solve takes 65 us (about 31 queued launches); 1.2x needs about 200 us, a matrix of some 100 launches. It helps cold starts only. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Solve a device's internal nodes inside the device.
- **Reasoning.** Closed by a census. The prototype it asked for on three decks was never written.
- **What it assumed.** Hard operating points only. It would also remove unknowns: in a factor bound by width that counts.
- **What would improve or reopen it.** Three decks: `vacask_ring`, `vacask_graetz`, `bench_mos_series_r`.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase)

### ES-matex Exponential integrators for linear and nonlinear decks: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed: wrong on pulse edges by 50 to 89,000 tolerances, which is the method's error on any machine. Where the circuit is linear, r3-X6 does the whole run in one round.

- **What it is.** Advance the linear part by a matrix exponential.
- **Reasoning.** The reopen condition is a correct fast edge, which windows cut at breakpoints would give (X6).
- **What would improve or reopen it.** As X6.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase), [r4 crossfield2 §5](../sources/r4/crossfield2/REPORT.md#5-implicit-explicit-and-operator-splitting-integrators)

### ES-spec Speculative retry lanes and WavePipe: pointer to es-retry

**Settled 2026-12-22.** One idea, one verdict: [es-retry](03-operating-point-and-newton.md#es-retry-speculative-retry-lanes-discarded). Below is this lane's reading, kept for its numbers. Its ledger row said: status closed: argued; Retries never happen on ESpice's corpus; the busy set has 25 rejected steps against ngspice's 5; best number 2 Newton rejections in 3.3 M attempts (counted in ESpice); 2.09 to 2.19x at 4 threads (published).

- **What it is.** Compute a next step, or a retry, on idle cores.
- **Reasoning.** Retries never happen on ESpice's corpus; the busy set has 25 rejected steps against ngspice's 5. Computing *later steps* early is another idea that shares the row.
- **What it assumed.** Quiet decks.
- **Lesson.** Two ideas closed by one census.
- **What would improve or reopen it.** Newton over a window of steps tests the stronger form now.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase), [ESpice 07](../sources/espice/07-prior-work.md#published-numbers)

### ES-op-lanes Operating points as lanes on a card: DISCARDED

**2026-12-22, campaign, both paths.** Open on a card, run B. What closed it was 0.23 ms of set-up a lane on one host thread; with the pattern shared and the start made once, a lane needs its card values and nothing else. The core's own set-up of 8,192 lanes has not been timed (R4-LANESET), and that needs no card.

- **What it is.** Sweep operating points on a card.
- **Reasoning.** Host work per lane was the cost.
- **What it assumed.** Set-up on one host thread.
- **What would improve or reopen it.** Set-up on the card, compiled kernels: see the GPU topic.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase)

### ES-colour Colour devices so threads stamp without a reduce: DISCARDED

- **What it is.** Devices of one colour share no node, so they may write the matrix directly.
- **Reasoning.** Order of sums depends on the colouring, which is fixed, so bytes can be stable. Supply nodes put all devices in conflict: source elimination removes exactly those.
- **Lesson.** Judged with supplies in the matrix.
- **What would improve or reopen it.** Count colours after source elimination. Kill above 16 colours. Row ownership (1B) is the plan's answer.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#published-numbers), [round 1 A13](../sources/lead/RESEARCH-challengers.md#a13-pull-style-assembly-from-a-contribution-map)

**2026-12-22, campaign (machine).** Discard. 18 colours on `logic_10k`, 68 on `sram_10k` (count). Processor: closed, counted: over its line of 16 at 10,000 with the sources out, for word lines and wide fan-out. Card: closed, priced: each colour is a dependent launch, 18 to 68 of them at 2.1 us against one pull. [report](../../../research/campaign/machine/REPORT.md)

### ES-reorder-inst Reorder instances for cache and warps: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, measured: mixing regions in a warp cost under 0.5% of a card run in ESpice, whose kernel has branches; the straight-line kernel has none, so the order cannot matter to it at all. Sorting for memory: the scattered reads of a round are priced at 1.2x the loop between best and worst, which is a question of layout (bytes.txt), not of the devices' order. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Sort instances by neighbourhood or region.
- **Reasoning.** Not the bound in ESpice, whose factor dominated. In our plan each worker owns contiguous devices, which is the useful half.
- **What would improve or reopen it.** See the device topic on sorting by region (0.75 to 1.01x).
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase), [PLAN](../sources/lead/PLAN.md#not-built-and-why)

**2026-12-22, campaign (machine).** Discard. The gather is 1.4 to 2.5 ns of 96 to 185 a transistor (in core). A block solver sorts its transistors by block anyway. Processor: closed, measured: under 2% of the evaluate region at 10,000, all of the gather. Card: closed, priced: at most 7 of 91 us a launch at 163,840 instances, nothing at 10,000. [report](../../../research/campaign/machine/REPORT.md)

### bott-1 Chunks sized by cost: TAKEN

**2026-12-24, re-sized on bare metal (Ryzen 9 3950X; DECISIONS KR9).** All production batches now go as one run, a piece a worker. At four workers about 100 transistors take 0.56 of the time and 1,000 without replay 0.46; one worker is unchanged. It missed two numbers of its line, 0.459 for 0.45 and `mesh_600` 0.704 for 0.65. A piece is worth its meeting from 24 outputs of a whole vector on, so two workers share from three vectors of BSIM4 on: arithmetic had said 48 outputs, and the clock said less. What stands below is the form before.

- **What it is.** 8,192 over the outputs per element, 57 for BSIM4.
- **Reasoning.** BSIM4 batches under 4,096 elements never split.
- **What it assumed.** 1 us an evaluation. At 76 ns a chunk of 57 is 4 us, five barriers.
- **What would improve or reopen it.** Re-size in microseconds (plan 1B).
- **Evidence.** [bottlenecks §2](../../../research/bottlenecks/REPORT.md#2-ranked-fixes). Code: `kernel/library.zig`.

### bott-2 Outputs written sixteen elements at a time: pointer to bott-2

**Settled 2026-12-22.** One idea, one verdict: [bott-2](10b-device-evaluation-math.md#bott-2-library-writes-16-elements-outputs-at-a-time-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status built; 142 columns written one element at a time cost half the evaluation; best number entry 30 to 34% faster (measured in core).

- **What it is.** Block the transposition of results into columns.
- **Reasoning.** 142 columns written one element at a time cost half the evaluation.
- **What would improve or reopen it.** Gone with 24 columns.
- **Evidence.** [bottlenecks §2](../../../research/bottlenecks/REPORT.md#2-ranked-fixes). Code: `src/device/vera/evaluate.zig`.

### bott-4 Assemble only the slots devices touch: pointer to bott-4

**Settled 2026-12-22.** One idea, one verdict: [bott-4](11b-cpu-memory.md#bott-4-assembly-by-existence-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status built; 88% of slots are linear; best number 2.08x, wall 1.25x on the thin transient (measured in core).

- **What it is.** Copy the step plane, then sum device slots only, one slot pass and one row pass.
- **Reasoning.** 88% of slots are linear.
- **What would improve or reopen it.** The pattern on 24 columns: 5.0 to 0.14 ms (prototype).
- **Evidence.** [bottlenecks §2](../../../research/bottlenecks/REPORT.md#2-ranked-fixes), [BENCH §18.2](../../BENCH.md#182-item-4-assembly-by-existence-decisions-a1). Code: `charge_flux_mna.zig`.

### bott-5 Spin before sleeping in the pool: OPEN: re-judge

**Campaign, 2026-12-22 (batch `card`): spinning is right for the host thread that waits for a card.** Launch and wait: 7.4 us spinning against 30.9 blocking on an H100, 7.1 against 84.6 on an A100 (measured, round 4 T1). The loop of `logic_10k` waits about 270 times, so sleeping would cost 6 and 21 ms.

- **What it is.** Workers spin about 20 us before the futex.
- **Reasoning.** Reverted on a host whose two CPUs share a core, where a spinner steals from the worker. On real cores the barrier is 0.90 us.
- **What it assumed.** The wrong machine.
- **Lesson.** A threading verdict from one physical core is void.
- **What would improve or reopen it.** Taken up as plan 1B.
- **Evidence.** [bottlenecks §2](../../../research/bottlenecks/REPORT.md#2-ranked-fixes), [r5 modal-batch](../sources/r5/modal-batch/REPORT.md#kill-lines). Code: PLAN 1B.

### bott-6 One pool run per gather: TAKEN

- **What it is.** Gather all columns of a batch in one run; copy at one lane.
- **Reasoning.** One launch a column was overhead.
- **What would improve or reopen it.** None.
- **Evidence.** [bottlenecks §2](../../../research/bottlenecks/REPORT.md#2-ranked-fixes). Code: `kernel/gather.zig`.

### bott-11 One pattern build per topology: TAKEN

- **What it is.** Build pattern and pull maps once.
- **Reasoning.** The rest of the region is `unknowns` and maps on 142 outputs.
- **What would improve or reopen it.** Plan step 2 sets 0.1 ms on `op_chain_100`.
- **Evidence.** [bottlenecks §2](../../../research/bottlenecks/REPORT.md#2-ranked-fixes). Code: `charge_flux_mna.zig`; PLAN step 2.

### ES-gate Lever classes and one switch per idea: TAKEN

- **What it is.** Every alternative path declares exact, rounding, tolerance or mode, sits beside the old one, and is accepted or deleted with its switch.
- **Reasoning.** It made sixteen ideas comparable. It also failed in one way: thirteen of sixteen switches waited without a verdict because the deciding run was never made.
- **Lesson.** An idea needs a date for its verdict as well as a kill line.
- **What would improve or reopen it.** None.
- **Evidence.** [ESpice 11](../sources/espice/11-lever-gate.md#what-it-is), [ESpice 18](../sources/espice/18-lever-verdicts.md#verdicts). Code: `plan/registered.zig`.

### lin-contour Contour-integral eigensolvers for pole-zero: DISCARDED

**2026-12-22, campaign, both paths.** A form of pole-zero, plan step 5 after lin-pz-sparse. The core must offer: the fused AC factor at complex frequencies chosen by the analysis, and a small dense eigenproblem, both of which stand.

- **What it is.** Find the poles inside a region from shifted solves around its edge.
- **Reasoning.** Named in round 3 and not researched. Its solves are independent complex factors of one pattern, which is our fused AC kernel; it finds *all* poles in a region, which shift-invert does not promise.
- **What would improve or reopen it.** Next to `lin-pz-sparse`: 16 points around the band of interest on `ac_amp_100`, against the dense path.
- **Evidence.** [r3 crossfield §3](../sources/r3/crossfield/REPORT.md#3-leads-examined-one-line-each)

**2026-12-22, campaign (machine).** Not now. A feature of pole-zero; after lin-pz-sparse. [report](../../../research/campaign/machine/REPORT.md)

**2026-12-29: closed by its count.** A region takes 16 complex factors and 16 times as many solves as it has roots (Beyn, LAA 436 (2012) 3839; Sakurai and Sugiura, JCAM 159 (2003) 119); a window has one factor for 13 to 40 roots and three solves a root ([pz-windows](05a-small-signal-periodic-envelope.md#pz-windows-every-root-of-a-large-pencil-by-windows-of-shift-and-invert-taken)). What was good in it, that all poles of a region are found and counted, the determinant gives for 110 to 150 factors a pencil. Nothing was run.

### lin-flows Subset simulation, cross-entropy and flow-based importance sampling: TAKEN (the mixture; no flow was trained)

**2026-12-22, campaign (unbiased).** Two and a half regions of failure at 1.9e-5 in 12 parameters. The planned mean shift finds one and stays 28 to 31% low however many runs it gets, with no warning. Cross-entropy with six Gaussians is within 10% at 16,000 runs (3% at 64,000), but 99% off at 1,000; subset simulation needs over 64,000. Runs are independent, so cores and card alike. **Lesson.** A sampler that misses a region reports a small error bar: demand two starts. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** Learn a better sampling density for rare failures.
- **Reasoning.** Unbiased because the density is exact. Mean-shift sampling is planned first.
- **What would improve or reopen it.** After B4's mean shift, on more than one failure region.
- **Evidence.** [r3 crossfield §3](../sources/r3/crossfield/REPORT.md#3-leads-examined-one-line-each)

### lin-interval Interval arithmetic as an oracle: DISCARDED

- **What it is.** Bound the true solution instead of comparing with another simulator.
- **Reasoning.** Named and not tried. A verified residual bound on one linear solve is cheap; bounds through a transient blow up.
- **What would improve or reopen it.** Only as a test of the linear solver on near-singular decks.
- **Evidence.** [r3 crossfield §3](../sources/r3/crossfield/REPORT.md#3-leads-examined-one-line-each)

**2026-12-22, campaign (machine).** Discard. truth.py answers the need (two refined runs that share no code), and residual checks answer it for one solve. [report](../../../research/campaign/machine/REPORT.md)

### lin-autotune Kernels found by search or a language model: DISCARDED (what it would tune is 2% of a run)

**2026-12-22, campaign, both paths.** Moot for what it was written for. Register-block shapes and tile thresholds tune the factor, which a held run makes 12 to 24 times: 0.5 to 2.4% of the run. The rest of its sense is in the calibration already: width per machine from measured rows.

- **What it is.** Search kernel variants against an automatic oracle and timer.
- **Reasoning.** No evidence here, but the condition named for it (an automated evaluator) exists: width 1 is the oracle and `research/factor` the timer.
- **What would improve or reopen it.** Register-block shapes and tile thresholds per machine, as part of calibration.
- **Evidence.** [r3 crossfield §3](../sources/r3/crossfield/REPORT.md#3-leads-examined-one-line-each)

### src-memo Two-entry bit-exact evaluation memo: DISCARDED

- **What it is.** Each instance keeps its last two voltage points and their outputs.
- **Reasoning.** RSpice does this. Latches and periodic nets return to old points, but the ES-N6 census found almost no BSIM4 instance holding its bits; first-order replay subsumes the first entry.
- **What would improve or reopen it.** Count returns within `vntol` of the second-last point on clocked decks, with replay on.
- **Evidence.** [r3 sources §2.3](../sources/r3/sources/REPORT.md#23-03-rspice), [ESpice 09 N6](../sources/espice/09-after-the-levers.md#n6-latency-for-the-charge-and-limit-passes)

**2026-12-22, campaign.** Counted with replay on, as asked. A second entry at vntol saves 1.6% of what is left on `logic_1k`, 3.1% on `ring_1k`, 0.2% on `sram_1k`, 0.1% on `sampler_1k` and on ten clocked periods. At a hundred times that radius, judged by the true error, two entries save 4 to 13%, and an entry is 40 more values a device to keep and compare. Trajectories do not come back to old points, they pass near them. [report](../../../research/campaign/evaluations/REPORT.md), `ce-census`.

### src-growth Step growth of 4x on linear decks: DISCARDED

**2026-12-22, campaign (worse).** The same idea as [RS-Grow](12f-time-loop-and-skipping-decisions.md#rs-grow-let-the-step-grow-four-times-on-linear-circuits-discarded), measured there. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** Let the step grow four times after an accepted step instead of twice.
- **Reasoning.** RSpice does it on linear circuits; ESpice filed it as a change of grid. It saves steps only after breakpoints.
- **What it assumed.** ngspice's grid as the reference.
- **What would improve or reopen it.** Belongs to the transient topic as a grid policy.
- **Evidence.** [r3 sources §2.3](../sources/r3/sources/REPORT.md#23-03-rspice), [ESpice 09](../sources/espice/09-after-the-levers.md#class-4-linear-circuits)

### cores-between: What four workers wait for between their loops: TAKEN

- **What.** The planes that one worker walked alone between the loops that all share: a copy, a negated residual, the charges of closed transistors one by one, one lane's companion, one lane's update.
- **Measured** (Ryzen 9 3950X, four workers, the machine free): `drawn_10k` 0.971 and 0.966 of the time, `logic_10k` 0.988, `digital_pll` 0.999, `logic_1k` 1.001. Nothing is gained where a step is short.
- **Before that** two runs on a crowded machine read 0.978 and 0.986 with copies at 1.007 and 1.009: undecided for thirteen hours, until the machine was free. The estimate from the report was 0.89 for `drawn_10k`.
- **On a card.** Nothing: these are loops of the host.
- **Reopen.** A machine whose last-level caches are shared by fewer cores, where a serial copy costs more.

### quiet-probe: A run timed only for who hands in a ledger: TAKEN

- **What.** The user's command read the clock twice a region into a ledger that nobody read. The ledger is optional now, and without one the clock is not asked.
- **Measured** (one worker): `typed.small` 0.884 of the instructions and 0.786 of the cycles, `typed.found` 0.879 and 0.746, fifty `.meas` on one long wave (`typed.columns`) 0.850 and 0.677, the same bytes. Large circuits spend nearly nothing there.
- **Discarded on the way.** A ledger type known when compiled (a second compilation of the core); a clock that stands still, handed in with `io` (waiting workers would never stop polling).
- **On a card.** Nothing: the regions around a launch are the host's.
- **Reopen.** A front end that wants its regions' times: it hands in a ledger, as `circuit-core run` does.

### start-at-once: A deck runs at once, foretold only before a long transient: TAKEN

- **What.** A deck that named no thread count paid for a set-up that was thrown away. Now one measure, known before any set-up, decides: under 10,000 or with up to 30 devices one worker, else as many as the engine wakes, and a forecast from 2 million on.
- **Measured.** Instructions as typed equal those with `threads=1`; `logic_10k` 0.93, `grid_1m` at rest 0.79 of before. Small decks by the clock 0.50 to 1.01, on a machine that others used.
- **Discarded on the way.** Eight workers for every deck (2 to 3 ms lost on those of 6 to 20 ms); one worker for every circuit of up to 30 devices (noise through a transient of 20 took 1.28 of its time); the second forecast repricing the first one's set-up (asked once, there is none).
- **Not read.** KR8's border: 33 turns, none quiet. `logic_10k` gets eight workers where the forecast had picked four.
- **On a card.** Nothing: which workers the command starts is the host's.
- **Since then** the circuit it is read off is the one that runs (KR13, 28 December 2026): 0.74 to 0.95 of the instructions where a deck is mostly set-up.
- **Reopen.** A run that goes on from the rest of the set-up that the forecast made; the border on a machine alone.

### cards-in-pairs: No work grows with the pairs of cards: TAKEN

- **What.** Six places walked over all batches once a batch: the planner's thread counts, the names of a noise's sources, the charges that bound a step, the balance of a point, and in the reader the names a formula follows and who follows a source.
- **Measured.** 10,444 transistors of a width each: 15.4 G instructions for 104 G, all alike 2.95 G before and after; a noise over 4,440 cards 1.23 G for 51 G. The same bytes on the ledger's 30 typed and read lines.
- **Memory.** Each card stood twice, 14 KB each: 6,660 transistors with a card each 309 MB, now 127, ngspice 54. The rest is VerA's `Model`, 10.4 KB a card, read by no kernel.
- **The kernel's time.** 2.2 s beside 0.56 of ours at 8,000 stages, seen by the lead and by no count: the circuit was built twice (KR13) and each 2 MB waited for a huge page (KM8). Now 0.09 to 0.18; the ledger counts faults since.
- **How it hid.** Every circuit measured had few cards; the profile named `mem.eqlBytes`, which looked like cards held against each other and was the kernel's name looked up in the machine file.
- **On a card.** Nothing: all of it is the host's.
- **Reopen.** Any new loop over the batches inside another.
