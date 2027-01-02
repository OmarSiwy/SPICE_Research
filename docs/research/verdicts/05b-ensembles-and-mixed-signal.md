# Verdicts: Monte Carlo, mismatch and tails; mixed-signal and digital blocks

Topic file: [05-other-analyses.md](../05-other-analyses.md). An ensemble's samples are independent already, so the question here is how few passes are needed.

### cA13-mc Plain Monte Carlo on lanes: TAKEN

- **What it is.** Every sample is a lane of one batch sharing pattern and ordering; samples that finish leave the batch.
- **Reasoning.** The reference: no assumption, unbiased, and the oracle for everything below. Its error falls as one over the root of the count.
- **Assumed; does it still hold?** Holds; the kernel makes each sample about ten times cheaper and leaves every ratio below unchanged.
- **Improve or reopen.** None.
- **Evidence.** measured, toy; built. [A13 2. Monte Carlo](../sources/collection/analyses/13-statistical-monte-carlo-pce.md#2-monte-carlo); [build brief 4.5](../sources/lead/circuit-core-build-prompt.md#45-techniques-analyses-the-registry-and-capabilities). Code: operating-point lanes.

### cA13-dc Mismatch by sensitivities: OPEN

**2026-12-22, campaign, both paths.** A feature, plan step 5 ("Noise and sensitivity"). The core must offer dev-dfdp: `df/dp` from the production models; the adjoint solve stands.

- **What it is.** Output variance is the sum of each parameter's sensitivity times its spread, squared, from one adjoint solve.
- **Reasoning.** 51.42 mV against 51.74 from 20,000 samples, for two solves, and it ranks the causes. It misses the mean shift and the skew.
- **Assumed; does it still hold?** Waits for [cA05-sens](05a-small-signal-periodic-envelope.md#ca05-sens-sensitivity-to-device-parameters-taken): production models have no parameter derivatives yet.
- **Improve or reopen.** As [cA05-sens](05a-small-signal-periodic-envelope.md#ca05-sens-sensitivity-to-device-parameters-taken).
- **Evidence.** measured, toy. [A13 1. Sensitivity-based](../sources/collection/analyses/13-statistical-monte-carlo-pce.md#1-sensitivity-based-estimate-dc-match).

**2026-12-22, campaign (machine).** Not now. Waits for dev-dfdp. [report](../../../research/campaign/machine/REPORT.md)

### r1-A5 Control variate and shifted sampling from the linear model: TAKEN (the control); its shift is DISCARDED

- **What it is.** Sample only the difference between the circuit and its linear model, whose mean and variance are known; reach a tail by shifting the samples to the linear model's failure point.
- **Reasoning.** 313 times fewer samples for the mean, 110 for sigma, about 120 for a 3-sigma tail on six parameters. The gain is `1/(1 - rho^2)`: 10 at a correlation of 0.95. It is unbiased whatever the correlation, so a bad model costs only efficiency.
- **Assumed; does it still hold?** Holds. Absorbed by [r2-B4](05b-ensembles-and-mixed-signal.md#r2-b4-multilevel-monte-carlo-over-the-iteration-index-discarded-as-a-default); the shift is built as one weight function.
- **Improve or reopen.** An amplifier offset and a ring frequency with BSIM4 mismatch. Dead as a default under 5 times on both.
- **Evidence.** measured, toy. [round 1 A5](../sources/lead/RESEARCH-challengers.md#a5-adjoint-control-variate-monte-carlo-with-linear-model-importance-sampling); [round 2 A5](../sources/lead/RESEARCH-challengers-v2.md#a5-control-variate-and-importance-sampled-monte-carlo-stands-fused-into-b4).

**2026-12-22, campaign.** Tried on a five-transistor amplifier's offset and a ring's period with mismatch in every transistor, against a harness with a known answer. The control passes its line (under 5x on both kills it): 836 to 1,030x fewer runs for the ring's mean and 61 to 74x for its sigma, 53,000 to 94,000x and 9,500x for the offset with 10 parameters. Split every transistor into twelve small ones, 120 parameters of 26 mV each, and the circuit is no longer near linear: 3.9 to 4.6x and 1.9 to 2.0x. **The shift to the linear model's failure point fails**: on an SRAM write it points 14 sigma out where the failure lies at 3.9, and the estimate is zero. On a card a run is a lane, so runs saved are lanes saved on either machine. [report](../../../research/campaign/evaluations/REPORT.md), `estimators.py`.

**2026-12-26, cleanup.** `src/estimate` is gone ([R16](../../DECISIONS.md#the-registered-items-and-the-time-loop)); the control was built there as one weight function and one linear surrogate that no analysis called.

### r1-A4 One nominal factor for every lane: TAKEN

- **What it is.** Factor the nominal circuit once and iterate every lane with it; accept by a rate-aware test, or restart a lane that does not settle on its own factor.
- **Reasoning.** 5.14 iterations a lane against 3.09, none with a Jacobian or a factor. The plain update test accepts points up to 65 times further from the root under a linear rate, so the contraction must enter the test.
- **Assumed; does it still hold?** Its gain was a factor-to-solve ratio of about 50 on thick circuits. On thin ones a factor now costs about one solve, so it saves little there and per-lane Newton in lanes of 8 is simpler. A DC sweep's far points leave the nominal factor, which is why it runs only under a pin.
- **Improve or reopen.** A signal that a batch is an ensemble. Dead if over 10% of lanes fall back.
- **Evidence.** measured, toy; built. [round 1 A4](../sources/lead/RESEARCH-challengers.md#a4-shared-factor-ensemble-newton); [round 2 A4](../sources/lead/RESEARCH-challengers-v2.md#a4-shared-factor-ensemble-newton-strengthened-on-h2-fused-into-b4); [DECISIONS RM8](../../DECISIONS.md#the-remaining-items-plan-phase-7). Code: `src/analysis/operating_point/root.zig` (`Batch.chord`).

### r2-B4 Multilevel Monte Carlo over the iteration index: DISCARDED (as a default)

**Settled 2026-12-22 (check): `pinned only`.** The planner admits it for more than one sample but does not hold it proven, so only a pin runs it.

- **What it is.** Level 1 is one chord pass minus the linear model; level l is pass l minus pass l-1; most lanes stop after one pass and a few run deep, and the sum has no bias.
- **Reasoning.** 580 times fewer passes than plain sampling for the mean and 82 for the second moment, with no refactor; 590 at 400 mismatch parameters on one 120-unknown cascade. It stands 1.68 times above the floor of its own control variate under independent sampling.
- **Assumed; does it still hold?** The structure holds; the size is from toys at DC. Passes became ten times cheaper for every estimator alike.
- **Improve or reopen.** Plan step 5: admitted by features, Sobol points, mean-shift sampling, unbiased against plain sampling. Dead as a default if level 2's variance is over a quarter of level 1's.
- **Evidence.** measured, toys; built, pinned. [round 2 B4](../sources/lead/RESEARCH-challengers-v2.md#b4-iteration-level-multilevel-monte-carlo-on-a-shared-factor-new-estimator-fuses-a4-a5-a14-and-a6s-adjoint); [build brief 2.5](../sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research); [round-3 audit (g) The ensemble](../sources/lead/round3-AUDIT.md#g-the-ensemble-estimators); [FIDELITY 1. The fidelity table](../sources/lead/FIDELITY.md#1-the-fidelity-table); [PLAN Step 5](../sources/lead/PLAN.md#step-5-close-the-gaps-to-the-original-architecture-plan). Example `multilevel_monte_carlo.py`.

**2026-12-22, campaign.** Killed by its line on real BSIM4. On the nominal factor a chord pass does not contract at a mismatch of 7.5 mV: the second and third passes leave as much as the first. The obvious repair, every lane started where the linear model puts it, makes the first level 1,000 times smaller and leaves the ratio at 1.14 and 0.49. At 3 mV it contracts (7x a pass), as on the toys that made its name. Its control variate, r1-A5, is all of its gain. On a card its levels do not shorten the chain: the last level still runs every pass, and passes saved in the others are work. [report](../../../research/campaign/evaluations/REPORT.md).

**2026-12-26, cleanup.** `src/estimate` is gone ([R16](../../DECISIONS.md#the-registered-items-and-the-time-loop)); nobody could reach it but its tests. The chord on one nominal factor stays under its pin.

### r2-B4f32 A cheap level in f32: DISCARDED with r2-B4 (it works; what it speeds does not)

**2026-12-22, campaign, both paths.** One idea with B4-f32, run there: the f32 level holds, and r2-B4 stays off by default.

- **What it is.** Compute the first level, 87% of the lanes, in single precision and add one tiny f64 level that removes its bias.
- **Reasoning.** The telescope is unbiased whatever the lower levels compute, as long as each is computed the same way in both its places. No accuracy number is needed.
- **Assumed; does it still hold?** Proposed for consumer cards. The kernel in f32 at 16 lanes takes 38 ns against 78, so it would now halve the CPU cost of an ensemble too.
- **Improve or reopen.** The toy ensemble with level 1 in f32: variance of the correction level. Dead over a hundredth of level 1's.
- **Evidence.** argued; principle published for coarse meshes. [round 2 B4](../sources/lead/RESEARCH-challengers-v2.md#b4-iteration-level-multilevel-monte-carlo-on-a-shared-factor-new-estimator-fuses-a4-a5-a14-and-a6s-adjoint); [r5 evaluation 2. Candidates](../sources/r5/evaluation/REPORT.md#2-candidates).

**2026-12-22, campaign (machine).** Not now. An ensemble's idea. [report](../../../research/campaign/machine/REPORT.md)

### r3-X4 Scrambled Sobol points: TAKEN

- **What it is.** Draw lanes from a low-discrepancy set instead of independently, several scrambles giving the error bar.
- **Reasoning.** 15 to 53 times less variance on B4's first level at 64 to 1,024 lanes with six parameters; 3 to 5.5 on a 2-sigma indicator. Published: 1.9 to 51 times at 31 to 403 variables with the dimensions ordered by importance.
- **Assumed; does it still hold?** Holds. In 96 dimensions 24.8 in plain order; putting the gradient first made it worse (13.2), against expectation.
- **Improve or reopen.** A deck with 100 or more parameters. Dead under 2 at 1,024 lanes.
- **Evidence.** measured, toy; published. [r3 crossfield X4](../sources/r3/crossfield/REPORT.md#x4-scrambled-sobol-lanes-under-the-b4-telescope); [round-3 audit (g) The ensemble](../sources/lead/round3-AUDIT.md#g-the-ensemble-estimators); [PLAN Step 5](../sources/lead/PLAN.md#step-5-close-the-gaps-to-the-original-architecture-plan).

**2026-12-22, campaign.** Passes its line (2x at 1,024 runs) for the mean everywhere, from 39x at 256 runs with 120 parameters to 8,400x at 1,024 with 10, and for sigma up to 20 parameters (6 to 137x). For **sigma with 120 parameters it is 1.4 to 1.7x, under the line**. With the linear control: 24,000x on the ring's mean, at least. On a card a run is a lane, so runs saved are lanes saved on either machine; the points are made in index order, so a lane can make its own. [report](../../../research/campaign/evaluations/REPORT.md).

### r3-X5 Surrogate as control variate: TAKEN

- **What it is.** Fit a quadratic model to a pilot of 56 to 500 lanes and use it in place of the linear one.
- **Reasoning.** 45 to 1,448 times under B4 for the mean, but it pays only below a target error of 96 to 284 uV at a sigma of 51.7 mV; measured at six parameters, its limit of about 30 is argued.
- **Assumed; does it still hold?** Round 2 named "a better control variate" as the only lever left on an ensemble's floor. Holds.
- **Improve or reopen.** 30 and 100 parameters on a cascade; a cut-HDMR surrogate ([r4-Y2c](05b-ensembles-and-mixed-signal.md#r4-y2c-cut-hdmr-surrogate-open-on-its-line-at-120-parameters-good-at-20)) for more.
- **Evidence.** measured, toy. [r3 crossfield X5](../sources/r3/crossfield/REPORT.md#x5-pilot-regression-surrogate-as-control-variate-and-chord-start); [round-3 audit (g) The ensemble](../sources/lead/round3-AUDIT.md#g-the-ensemble-estimators); [round 2 D. Lower bounds](../sources/lead/RESEARCH-challengers-v2.md#d-lower-bounds-and-how-far-each-stack-is-from-them).

**2026-12-22, campaign.** Passes its line (1.5x over r1-A5 at 20 parameters or more): 28,954x against 836x plain sampling for the mean of a ring's period and 449x against 74x for sigma, the pilot of 346 runs counted; at 10 parameters 15 and 34x over the control. These are lower bounds: the truth itself is the less exact there. With 120 parameters the fit would take 11,000 runs. On a card a run is a lane, so runs saved are lanes saved on either machine, and the pilot is one batch. [report](../../../research/campaign/evaluations/REPORT.md).

### r4-Y2c Cut-HDMR surrogate: OPEN (on its line at 120 parameters; good at 20)

- **What it is.** Build the surrogate of X5 from sums of functions of one or two parameters.
- **Reasoning.** Left as a hook under X5; the same report found reduced bases across mismatch dead (101 of 120 modes above 1e-2).
- **Assumed; does it still hold?** Holds.
- **Improve or reopen.** With [r3-X5](05b-ensembles-and-mixed-signal.md#r3-x5-surrogate-as-control-variate-taken).
- **Evidence.** measured elsewhere. [r4 crossfield2 2. Tensor trains](../sources/r4/crossfield2/REPORT.md#2-tensor-trains-and-reduced-bases-across-parameters); [build brief 2.5](../sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research).

**2026-12-22, campaign.** Functions of one parameter alone, fitted on 4 d + 2 runs. With 120 parameters it stands on its line of 1.5x (1.44 and 1.50 in two runs for the mean, 1.2 to 1.3 for sigma): not taken for that. On the ring with 20 it is 4.3 and 5.3x over the linear control, and it can be fitted where r3-X5 cannot. [report](../../../research/campaign/evaluations/REPORT.md).

### r2-adj2 Second-order adjoint control variate: DISCARDED

- **What it is.** Add the curvature along the few strongest directions to the linear model.
- **Reasoning.** Named once as the lever that remains on an ensemble's floor, then not followed: X5's fit took its place.
- **Assumed; does it still hold?** Needs second derivatives or a few extra solves along chosen directions; no pilot.
- **Improve or reopen.** On the toy: curvature by finite differences along the gradient and two more directions. Dead under 3 times less variance.
- **Evidence.** argued. [round 2 D. Lower bounds](../sources/lead/RESEARCH-challengers-v2.md#d-lower-bounds-and-how-far-each-stack-is-from-them).

**2026-12-22, campaign.** Killed by its line on every circuit: 1.05x on the offset, 1.0x with 120 parameters, 1.2 to 1.35x on the ring. The curvature that matters is not along the gradient and the strongest two parameters. [report](../../../research/campaign/evaluations/REPORT.md).

### r3-X11 Predicted start of each lane: DISCARDED

**2026-12-22, campaign.** Eight circuits (PSP103, BSIM4 with resistances, diodes), 20 samples each, every width off by up to 5%. From the nominal solution every sample converges in exactly two iterations, one to move and one to confirm, though nodes move by up to 8 mV. One solve on the nominal factor before that changes nothing. At 50% it is 2.0 to 3.0 against 3.0 to 3.4. The toy's 1.27 counted a test that may accept without a second iteration. [report](../../../research/campaign/iterations/REPORT.md).

- **What it is.** Start a sample's Newton from the linear model's prediction of its whole solution.
- **Reasoning.** 2.00 to 1.27 iterations on the four-unknown circuit.
- **Assumed; does it still hold?** One toy; for B4 the first pass already is this prediction.
- **Improve or reopen.** Lanes of an operating-point batch on `op_chain_100` with 5% mismatch.
- **Evidence.** measured, toy. [round-3 audit 4. Overclaims](../sources/lead/round3-AUDIT.md#4-overclaims); [build brief 2.5](../sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research).

### li-IS Adaptive mean-shift importance sampling for tails: TAKEN (with a centre for every region)

- **What it is.** Search for the most likely failure point, sample around it and weight the samples back; stratify along the shift.
- **Reasoning.** Published on four circuits: 1.2e3 to 6.8e7 times fewer runs at failure rates of 8e-5 to 1.2e-9, against the theoretical plain count; 3.2 times near 1e-3; no convergence near 1e5 variables.
- **Assumed; does it still hold?** Holds; assumes one dominant failure region.
- **Improve or reopen.** Plan step 5. An SRAM write failure against 1e6 plain lanes at 4 sigma.
- **Evidence.** published, read. [r3 literature 1.7 Variance](../sources/r3/literature/REPORT.md#17-variance-reduction-mismatch-high-sigma-bears-on-b4-and-a5); [round-3 audit 3. Citations](../sources/lead/round3-AUDIT.md#3-citations); [PLAN Step 5](../sources/lead/PLAN.md#step-5-close-the-gaps-to-the-original-architecture-plan).

**2026-12-22, campaign.** On a real 6T write margin, 12 parameters, truth from 16.8 million plain runs: the point found in some 20 runs lies 3.94 sigma out; 4,000 runs give the rate within 3.3%, unbiased. Its assumption of one region is real: with both states of the cell one shift is 35 to 45% low **and its own spread does not show it**. Centres in both regions, the second by the cell's symmetry: 2,883x, off by 0.2%. The search point by point is sequential, about 20 runs; the sampling is lanes, on either machine. [report](../../../research/campaign/evaluations/REPORT.md), `logs/estimators_tail.txt`.

### li-block Statistical blockade: DISCARDED (for li-IS with two centres)

- **What it is.** Train a classifier to skip samples unlikely to reach the tail and fit the tail's distribution.
- **Reasoning.** Published 10 to 100 times on SRAM; biased if the classifier misses tail points; one classifier a metric.
- **Assumed; does it still hold?** Beaten by [li-IS](05b-ensembles-and-mixed-signal.md#li-is-adaptive-mean-shift-importance-sampling-for-tails-taken-with-a-centre-for-every-region) where that works; survives several failure regions better.
- **Improve or reopen.** Only after [li-IS](05b-ensembles-and-mixed-signal.md#li-is-adaptive-mean-shift-importance-sampling-for-tails-taken-with-a-centre-for-every-region) fails on a circuit.
- **Evidence.** published, read. [r3 literature 1.7 Variance](../sources/r3/literature/REPORT.md#17-variance-reduction-mismatch-high-sigma-bears-on-b4-and-a5).

**2026-12-22, campaign.** It passes its own line: with two regions it is better than one shift (25x against 5x). But its answer is off by 16% low on one region and 12% high on two, four to five times its own spread, because the linear classifier drops failing samples and the fitted tail is not the circuit's; li-IS with a centre in each region needs a hundred times fewer runs and is unbiased. [report](../../../research/campaign/evaluations/REPORT.md).

### li-pseudo Mismatch as low-frequency noise through periodic noise: OPEN

**2026-12-22, campaign, both paths.** A feature, plan step 5 after dev-dfdp. The core must offer: a parameter's offset as a noise source, which is `df/dp` times its spread, at an offset frequency near zero in periodic noise.

- **What it is.** Treat each parameter's offset as a very slow noise source and read delay, offset or frequency spread from one periodic noise run.
- **Reasoning.** Published: 100 to 1,000 times faster than 1,000 samples; its error passes 10% once the 3-sigma current mismatch exceeds 39%.
- **Assumed; does it still hold?** The core has the periodic noise analysis; what is missing is again the parameter derivative ([cA05-sens](05a-small-signal-periodic-envelope.md#ca05-sens-sensitivity-to-device-parameters-taken)).
- **Improve or reopen.** Spread of a ring's frequency against plain lanes, after [cA05-sens](05a-small-signal-periodic-envelope.md#ca05-sens-sensitivity-to-device-parameters-taken).
- **Evidence.** published, read; the audit could not re-open it. [r3 literature 1.7 Variance](../sources/r3/literature/REPORT.md#17-variance-reduction-mismatch-high-sigma-bears-on-b4-and-a5).

**2026-12-22, campaign (machine).** Not now. Waits for dev-dfdp. [report](../../../research/campaign/machine/REPORT.md)

### cA13-pce Polynomial chaos: DISCARDED (as an estimator of its own)

- **What it is.** Fit the output by orthogonal polynomials of the random parameters from solves at quadrature points.
- **Reasoning.** Nine solves gave sigma within one standard error of 20,000 samples for two variables. Terms grow as (d+p choose p): 729 solves for six variables on a tensor grid.
- **Assumed; does it still hold?** No round took it up; [r3-X5](05b-ensembles-and-mixed-signal.md#r3-x5-surrogate-as-control-variate-taken) is its regression form with a correction that keeps it unbiased, which is better.
- **Improve or reopen.** None beyond [r3-X5](05b-ensembles-and-mixed-signal.md#r3-x5-surrogate-as-control-variate-taken).
- **Evidence.** measured, toy. [A13 3. Polynomial](../sources/collection/analyses/13-statistical-monte-carlo-pce.md#3-polynomial-chaos-expansion-pce); [A13 4. Comparison](../sources/collection/analyses/13-statistical-monte-carlo-pce.md#4-comparison).

**2026-12-22, campaign.** The same fit as r3-X5, its coefficients read as mean and sigma with no correction. Its error is about that of r3-X5: 1.1x better for the ring's mean, 0.94x for sigma. But nothing in it says how large the error is, and r3-X5 has the same runs, the same fit and an unbiased answer with a spread. [report](../../../research/campaign/evaluations/REPORT.md).

### cA13-intr Intrusive chaos and stochastic testing: DISCARDED

- **What it is.** Solve one large coupled system for all polynomial coefficients at once.
- **Reasoning.** The coupled system is (d+p choose p) times larger, against independent samples.
- **Assumed; does it still hold?** Holds under the owner's question: it couples what was independent.
- **Improve or reopen.** None.
- **Evidence.** published. [A13 3. Polynomial](../sources/collection/analyses/13-statistical-monte-carlo-pce.md#3-polynomial-chaos-expansion-pce); [A13 7. Complexity](../sources/collection/analyses/13-statistical-monte-carlo-pce.md#7-complexity).

**2026-12-22, campaign (machine).** Discard. It couples samples that are independent. [report](../../../research/campaign/machine/REPORT.md)

### r3-S2 Lookahead at the digital boundary: TAKEN (for correctness of a window and for the digital side's runs)

**2026-12-22, campaign (no worse grid, fewer refusals).** On 16 and 64 behavioural flip-flops on a clock tree of BSIM4 inverters (`ideas/r3-S2.cpp`) the digital side runs once an event at declared delays of 10 and 30 ps (line 1.5), against 1.11 and 1.52 when a crossed step is refused, and no step is refused (8 and 14 before). Iterations fall by 1 to 3% only: the ramps' corners take the steps, not the crossings. With no declared delay it refuses 104 to 249 steps and costs more than the incumbent. **Card:** nothing in it is a batch; what it gives a card or a window is a stretch in which no digital answer can arrive. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** A digital block declares its shortest response delay; all input crossings before the earliest possible reply are located on the dense output and handed over together, so the step is cut only once.
- **Reasoning.** Engine runs fall from 3.0 to 5.3 an event to 1 and step cuts from 10-150 a run to 6-8; Newton iterations at most 9% lower.
- **Assumed; does it still hold?** Holds, with one condition: the compiler's default delay is zero, where it does nothing. **For a window it is more than an optimisation**: a declared delay is a stretch of time in which digital feedback cannot arrive, so steps inside it are safe to iterate together.
- **Improve or reopen.** `min_response_delay` in the device contract. Dead if runs an event stay over 1.5 on a real flip-flop deck.
- **Evidence.** measured, toy. [r3 timescales S2. Lookahead](../sources/r3/timescales/REPORT.md#s2-lookahead-validity-window-at-the-analogdigital-boundary-new); [r3 timescales 4.3 Prototype](../sources/r3/timescales/REPORT.md#43-prototype-s4_mixedpy-measured-here); [round-3 audit 4. Overclaims](../sources/lead/round3-AUDIT.md#4-overclaims).

### r3-S3 Charge-exact ramps: DISCARDED

**2026-12-22, campaign (worse).** On BSIM4 inverters behind 1 kohm: 299 to 113 steps with 17 pins and 971 to 113 with 50, at 8 times the error, since no estimate sees a corner inside a step. At equal error 0.98x (its line asked for 1x) and 2.8x. On `logic_100`, where sources drive gates directly and only the clipping applies, 1.17x. [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** Give each stage the source value that makes its share of a ramp's charge exact, so only the first corner of a cluster of ramps must be a step.
- **Reasoning.** Half the steps when 50 or more ramps overlap; loses or ties below that, because the error estimate cannot see corners inside a step.
- **Assumed; does it still hold?** Holds.
- **Improve or reopen.** An estimate that knows the corners. Dead if it still loses at 17 pins.
- **Evidence.** measured, toy. [r3 timescales S3. Charge-exact](../sources/r3/timescales/REPORT.md#s3-charge-exact-pwl-sources-with-cluster-first-clipping-new-hook-only); [r3 timescales 4.3 Prototype](../sources/r3/timescales/REPORT.md#43-prototype-s4_mixedpy-measured-here).

### r4-D7 Counters that declare their next edge in clock edges: OPEN

**2026-12-22, campaign, both paths.** A feature of the digital boundary, now in step 5's list with r3-S2. The contract must offer: a block's answer "wake me at the N-th edge" beside "wake me at time t".

- **What it is.** A divider by N tells the solver to wake it at the N-th edge, not at every edge.
- **Reasoning.** On the PLL 6,234 wake-ups would become about 1,041. No analog work is saved in a transient.
- **Assumed; does it still hold?** Holds; it is part of [r3-S2](05b-ensembles-and-mixed-signal.md#r3-s2-lookahead-at-the-digital-boundary-taken-for-correctness-of-a-window-and-for-the-digital-sides-runs)'s contract and what [r4-D5](05a-small-signal-periodic-envelope.md#r4-d5-phase-events-on-a-warped-envelope-open-not-testable-here) uses.
- **Improve or reopen.** With [r3-S2](05b-ensembles-and-mixed-signal.md#r3-s2-lookahead-at-the-digital-boundary-taken-for-correctness-of-a-window-and-for-the-digital-sides-runs).
- **Evidence.** argued from counts. [r4 dynamics 5. Candidates](../sources/r4/dynamics/REPORT.md#5-candidates); [r4 dynamics 3.3 Results](../sources/r4/dynamics/REPORT.md#33-results).

**2026-12-22, campaign (machine).** Not now. With the digital boundary (r3-S2). [report](../../../research/campaign/machine/REPORT.md)

### dec-P9 Digital blocks as devices with committed bits: TAKEN

- **What it is.** A flip-flop is a device whose bits change only in the commit of an accepted step; its output drives a pin through a conductance and a capacitance.
- **Reasoning.** One contract for analog and digital means no second simulator to synchronise.
- **Assumed; does it still hold?** Holds. Missing: a block cannot schedule a delayed edge, and a periodic analysis refuses any circuit with committed bits.
- **Improve or reopen.** Carry the bits through the period map: a clock divider under `pss` is the open known-gap test.
- **Evidence.** built and tested. [DECISIONS P9](../../DECISIONS.md#scheduler-and-planner); [TESTING, known gaps](../../TESTING.md). Code: `src/device/model/models/toggle.zig`, `nand.zig`.

### br-engine Keep a digital engine alive between steps: OPEN

- **What it is.** Do not rebuild a Verilog block's event engine from a snapshot at every active step.
- **Reasoning.** In ESpice the rebuild costs 1.30 times the engine's own run after patches, 3.93 before.
- **Assumed; does it still hold?** Holds; no Verilog block runs in the core yet.
- **Improve or reopen.** When one does.
- **Evidence.** measured in ESpice. [build brief 4.7](../sources/lead/circuit-core-build-prompt.md#47-the-time-loop-events-and-mixed-signal); [r3 timescales 4.1 What was read](../sources/r3/timescales/REPORT.md#41-what-was-read); [round 1 A9](../sources/lead/RESEARCH-challengers.md#a9-restart-free-one-step-integration-with-a-commitrollback-device-state-protocol).

**2026-12-22, campaign (machine).** Not now. No Verilog block runs in the core. [report](../../../research/campaign/machine/REPORT.md)

### r3-RNM Real-number and functional-form blocks: OPEN: NOT TESTABLE HERE

**2026-12-22, campaign (a modelling choice).** **Not testable here:** its gain is that a block is replaced by a cheaper description, so it needs a block that exists in both forms and someone to say how wrong the cheap one may be; we have neither. What it needs from the core is what [r3-S2](05b-ensembles-and-mixed-signal.md#r3-s2-lookahead-at-the-digital-boundary-taken-for-correctness-of-a-window-and-for-the-digital-sides-runs) measured. The two switching-converter forms were counted: exact between edges is worth about 80x where a node rings and nothing where it does not ([r1-A12](04a-steps-and-skipping.md#r1-a12-piecewise-linear-engine-with-cached-modes-discarded-no-ringing-converter-among-the-targets)). [report](../../../research/campaign/steps/REPORT.md).

- **What it is.** Blocks whose signals are ramps, exponentials or sinusoids between events, advanced algebraically and joined to the circuit at their pins.
- **Reasoning.** The contract can host them with three additions: a waveform descriptor with exact integrals, sampling at a located event, and the response delay of [r3-S2](05b-ensembles-and-mixed-signal.md#r3-s2-lookahead-at-the-digital-boundary-taken-for-correctness-of-a-window-and-for-the-digital-sides-runs). Vendors claim 100 to 10,000 times and publish no matched-accuracy measurement.
- **Assumed; does it still hold?** Holds; a modelling choice of the user's.
- **Improve or reopen.** After [r3-S2](05b-ensembles-and-mixed-signal.md#r3-s2-lookahead-at-the-digital-boundary-taken-for-correctness-of-a-window-and-for-the-digital-sides-runs).
- **Evidence.** vendor claims. [r3 timescales 4.2 Can the device](../sources/r3/timescales/REPORT.md#42-can-the-device-contract-host-rnm-and-xmodel-style-blocks); [r3 literature 1.8 Piecewise](../sources/r3/literature/REPORT.md#18-piecewise-linear-and-event-driven-analog-bears-on-round-1s-a12).

### r3-gpulogic Gate-level logic on a card inside the analog loop: DISCARDED

- **What it is.** Evaluate the digital netlist on a card at each clock.
- **Reasoning.** Published gains come from batching many cycles with registers known in advance; here every clock depends on the analog state. On a CPU 64 lanes of logic fit one word, so a sweep's digital side is nearly free.
- **Assumed; does it still hold?** Holds under 100,000 gates.
- **Improve or reopen.** One levelised pass of 100,000 gates at 1 and 8,192 lanes.
- **Evidence.** argued; published figures corrected by the audit. [r3 timescales 6. GPU](../sources/r3/timescales/REPORT.md#6-gpu-statements-no-measurement-possible); [round-3 audit 3. Citations](../sources/lead/round3-AUDIT.md#3-citations).

**2026-12-22, campaign (machine).** Discard. Every clock depends on the analog state. [report](../../../research/campaign/machine/REPORT.md)

### r3-S5pins Cost model of the boundary: TAKEN

- **What it is.** The cost of mixed-signal follows pins and the spread of edges, not gates; locating events is 2% of attempts, restarting after them is the rest.
- **Reasoning.** From counts at 10 to 10,000 gates: the incumbent takes 6.9 to 12 steps a landing, the step machine 1.9 to 5.9.
- **Assumed; does it still hold?** Holds; synthetic generator.
- **Improve or reopen.** Used by the planner's digital share.
- **Evidence.** measured, toy. [r3 timescales 4.4 Cost model](../sources/r3/timescales/REPORT.md#44-cost-model-of-the-boundary-from-the-counts-above); [r3 timescales 4.3 Prototype](../sources/r3/timescales/REPORT.md#43-prototype-s4_mixedpy-measured-here). Code: `src/session/run/features.zig` (`digital_share`).

### event-first-step The first step after an event judged as a run's first: DISCARDED

- **What it is.** The step after a device's current jumps is taken as proposed, and the order rises once enough points lie behind the event. Asked for by request 70.
- **Reasoning.** The truncation test takes the jump for curvature over the step before it: 155 A into 200 pF, 2.5 ps behind it, asks for 1e-17 s.
- **Why closed.** The runs did not stop for that: ngspice takes such steps and goes on. With [newton-rounding](03-operating-point-and-newton.md#newton-rounding-a-solve-left-with-nothing-but-rounding-has-converged-taken) alone all finish. By itself this finished 20 of 24, and an oscillator's period went from 0.02 to 0.13 ns off.
- **What would improve or reopen it.** It saves 6% of the points at `reltol=1e-6`; a circuit where the steps after events are most of the run.
- **On a card.** Does not apply: which step is taken is the host's.
- **Evidence.** DECISIONS SC18.

### event-landing A landing past its level sent back once more: DISCARDED

- **What it is.** A step sent to a level is solved anew and may end past it; it is taken again to the crossing found in it, three times at most.
- **Why closed.** Its line allowed no circuit 2% more error in the times of its events. One gains (0.55 of the error), three lose (1.2 to 1.9 times). The 1.3 ns that asked for it rested on one run of ngspice's, whose single runs scatter from 9.3 ns short to 2.9 long.
- **On a card.** Does not apply: which step is taken is the host's.
- **Evidence.** DECISIONS SC18, [times.txt](../../../research/events/logs/times.txt).

### run-beside A run beside another run: the circuit kept, the cards that differ changed: TAKEN (planned)

- **What.** The runs of an `.mc`, the steps of a `.step`, corners, and the points beside a point that give a search its slopes differ from a run before them in a few numbers. Today each reads, builds and plans its circuit anew. Keep all that; set the cards that differ; start Newton from the other run's answer; of an `.ac` for a slope solve the frequencies that the measures read.
- **Counted, 28 December 2026.** A run at rest costs 1.78 M instructions with 8 transistors and 89.6 M with 666; one more point of a circuit that is kept 0.075 and 1.4 M. With 25 thousand a transistor for its card: 0.28 and 18 M, 6.5 and 5 times fewer (estimate). A slope beside its point is some 3% of an op-amp's run of 7.06 M.
- **What a search gains,** if a point with all its slopes costs 1.5 runs: 1.7, 3.4, 3.6 and 5.2 times less time on 16 cores with 5, 12, 12 (five corners) and 22 sizes; on one core 2.6, 5.7, 3.5 and 10.6. The way is the built one's, so are the answers.
- **What it also ends.** 666 transistors at rest gain 4.6 times on 16 threads: a run touches 24 MB, a core has 4 of L3, and its processor time grows from 12 to 34 ms.
- **Independent:** the runs, on cores; the points beside one point, one pattern and one start, also as lanes.
- **To build.** Some 250 to 400 lines (guess): `runs.zig`, `template.zig` or `elaborate.zig` to say which cards a pass changes, a session that takes new cards. Risk: another start moves the last digits, so a run must hang on the nominal one alone and never on its neighbour, or the bytes hang on the number of workers.
- **2026-12-28, built, the slopes of a search (KR18):** each at the few frequencies that its point's measures were read at: 0.53, 0.43 and 0.55 of the processor's time with 5, 12 and 22 sizes, and 203 of 203 searches end where they ended. Not by linear slopes, whose price was measured above: a run at five frequencies is nearly as cheap and has no error of its own.
- **2026-12-28, built, cards held by their moved words (KR17):** at 16 threads 400 runs of 666 transistors take 0.33 of the time, at the same instructions: copies of whole cards had been half of the cycles. Sixteen threads now gain 7.2 times over one on that deck, 3.4 before.
- **2026-12-28, built, the values that the draws reach (KR16):** 0.518 and 0.732 of KR15's instructions at rest with 8 and 666 transistors, 0.231 with SkyWater's kit; against the day's start 0.336, 0.458 and 0.217. The same bits as the deck read whole in 15,450 runs of decks with numbers drawn at random. Left of the op-amp's 0.60 M a run: 0.25 its solve and 0.33 its circuit, of which its cards' set-up is 0.26. Of the 666 transistors' 40 M two thirds are the circuit, 42% the set-up, and 19% the solve.
- **2026-12-28, built, the common start (KR15):** the runs of a Monte Carlo begin at the undrawn circuit's point: 0.65 and 0.63 of today's instructions at rest with 8 and 666 transistors. Begun at the *first run's* point 495 of 18,300 runs of circuits with two states stood in another one; at the undrawn circuit's, and only where a look from four sides shows no second state, one does. Steps, corners and temperatures start from nothing.
- **2026-12-28, built, the first part (KR14):** every run of a deck stands on the pattern, orders and tables of the first. The same bytes; at rest 0.85 and 0.82 of the instructions with 8 and 666 transistors. Left are the cards (30% of a run at rest), the expressions (18%) and the start (24%).
- **2026-12-28, the search's price measured: its part stands.** A point with all its slopes costs 1.19, 1.40 and 1.67 runs with 5, 12 and 22 sizes (assumed 1.5, dropped at 2.2), one slope 2.9 to 3.2% of its run: the cards that differ set up again, one Newton step on the point's factor, two corrections at the four frequencies the measures read. Against whole runs a slope over a thousandth of its size is off by 2 to 5 in 10,000 at the median, 4% at the worst. That goes with the length of the step, for one Newton step leaves its square: over a hundred thousandth it is 5 in a million and 0.035%. Counted with goals over `.op`, `.ac` and `.noise`; a goal over a `.tran` has no such slope and stays a run. Two sizes that happen to be equal are one batch, and a slope then cuts it in two: a kept circuit may not merge cards by their values. (`run-slopes`, `research/parallel/logs/slopes.txt` and `slopes-1e-5.txt`)
- **On a card.** Nothing by itself. **Kill.** In the row. [Record](../../../research/parallel/README.md).

### run-lanes Runs of a small circuit as lanes of one transient: OPEN

- **What.** Four or eight runs step together, each with its own cards.
- **Counted, 28 December 2026, a stand-in.** 16 alike op-amps in one deck take 0.34 of the instructions of 16 decks, 64 take 0.14, for quiet ones are skipped from 500 transistors on. The runs need no clocks of their own: 32 runs each of an op-amp, a clock tree under mismatch and under spread between chips, at two print steps, and a ring take the same points to the last bit; a clocked latch 193 or 194, at its own times.
- **Where not.** At rest and in `.ac` run-beside is enough: 10,000 runs take a second on 16 cores today. From some 50 transistors on a circuit fills its vectors by itself, once a kernel takes a card a lane.
- **Independent:** the runs, as lanes, and groups of lanes on cores. **Next.** After the second half of `unlike-transistors`. [Record](../../../research/parallel/README.md).

### run-card Many runs of one circuit as more lanes of the card's window: OPEN

**2026-12-30.** First the least there is, before a run becomes a lane: each run keeps its queue, and up to eight go side by side on one card. No kernel, table or rule moves, so the bytes are those of a run alone. On an RTX 3070 beside four cores 0.72 and 0.68 of one at a time; what it wins is the time that launches, waits and long rows leave the card idle. An H100 decides whether that is enough (`research/campaign/card/side/KILL.md`).

- **What.** The matrix without its devices, its held inverses and the time points are the same for every run, so a run is one more axis of the window that is in the core.
- **Priced, 28 December 2026, from our record.** On `digital_pll_use` an H100 spends 363 of 416 ms on what does not grow with its width: some 53 ms a further run, for 150 to 300 on 16 desk cores. An RTX 3070 needs some 385, 265 of them in transistors in double precision, whose values may not be f32 (ES-H1). A small circuit has no use for it.
- **Independent:** runs and steps, lanes of one launch. **Next.** Only for somebody with a layout and thousands of runs; a paid run is the owner's to allow. It replaces what ES-JG asks for. [Record](../../../research/parallel/README.md).

### run-handed Runs handed out as they finish: DISCARDED (its line missed)

- **What.** The next run to the worker that is free, in place of equal parts fixed before.
- **Measured, 28 December 2026.** Twelve turns A B B A, 16 threads, a loaded machine: 0.94 (8,001 runs at rest), 0.93 (`.ac`), 0.87 (in time), 0.97 (666 transistors), the same bytes. The line asked for 0.90 on two of four.
- **Reopen.** It is ten lines and lost nowhere: worth them on a processor with fast and slow cores, or where runs differ in length. A quiet machine of equal cores was not asked. **On a card.** Does not apply. [Record](../../../research/parallel/README.md).
### rep-monte Samples of a mismatch run as deviations from the nominal one: DISCARDED (for logic; amplifiers and converters by cA05-tradj)

- **What it is.** The nominal transient once, nonlinear; every sample its distance from it to first order: one right-hand side a step, on the nominal run's factors.
- **How it was judged.** Each sample run whole and at a hundredth of its own mismatch (widths 2%, thresholds 5 mV, one sigma); a hundred times the small one's distance is what exact sensitivities would give. No derivative of the model is needed for that, and it is real BSIM4.
- **The first form of its line measured noise.** On time grids of their own two runs differ by more than a hundredth of a mismatch moves them: the slopes at 1/100 and 1/50 lay 22 and 28% apart on a memory and a ring. With steps of at most a twentieth of the print step they lie 0.0 to 4.2% apart. Its line counts as missed in the first form; the numbers are of the second.
- **Measured,** 100 samples a circuit, up to 67 nodes each, the crossing of half the swing or the last level:

| Circuit | Miss over sigma: median node, nine of ten, worst | Sigma by the first order over the true one: median, worst node | Nearer than a straight line, as a start |
|---|---|---|---|
| two-stage amplifier | 1.0, 2.4, 2.6% | 1.000, 0.998 | 0.3% of points |
| converter of 255 cells, ground wire | 1.9, 2.4, 6.3% | 1.000, 1.007 | 10% |
| sampler of 962 transistors | 2.8, 18, 41% | 0.999, 0.785 | 64% |
| memory of 92 | 3.6, 13, 16% | 1.001, 0.967 | 73% |
| logic of 98 | 4.2, 30, 98% | 1.000, 0.103 | 79% |
| four rings | 8.0, 21, 74% | 0.981, 0.776 | 73% |

- **Not measured:** `logic_1k` and `sram_1k` were begun and stopped for time, so of 1,000 transistors there is the sampler alone.
- **What it says.** Its line, under 5% of sigma, is met at the median node of five circuits of six and at nine nodes of ten of the amplifier and the converter only. A single sample's edge in logic is up to 0.77 V off, for a late edge is no small deviation of an early one. The *spread* over the samples is right within 2% at the median node everywhere.
- **As a start for a sample's own Newton: no.** The line was nine points of ten; it is 0.3 to 79%. Where circuits are smooth a straight line in time is better already, and where they switch the first order is off at the edge.
- **At 100 and 10,000 samples.** Where the spread is what is asked, neither needs a sample: one sweep backwards a measure gives its slope to every parameter ([cA05-tradj](05a-small-signal-periodic-envelope.md#ca05-tradj-transient-sensitivities-by-a-backward-sweep-open)), and any number of samples is then a sum. Where whole waveforms are asked, a sample is a right-hand side a step: 9.5 us each eight at a time against 33.5
  alone ([lin-shared-factor](06c-linear-solver-reuse-solve-sweeps.md#lin-shared-factor-one-nominal-factor-for-a-whole-batch-a4s-solver-side-taken-as-y5c)), and wrong for logic. Neither was timed here.
- **What in it is independent.** Every sample, wholly: lanes, then cores, then a card by the thousand. That is as true of whole samples, which run side by side already.
- **On a card.** More right-hand sides and no more rounds, for the circuits where it is right; those are small, and their nominal run does not fill a card.
- **What would reopen it.** Smaller mismatch: the miss falls with it, on logic 6.4% at a third of this one, 1.7% at a tenth (`logs/order.txt`, waveforms).
- **Evidence.** measured, `research/near/samples.py`, `order.py`, `logs/samples.txt`, 28 December 2026. Published: Kim, Jones and Horowitz (2010) take the same first order by periodic noise and say it holds for small variations.

### spread-by-moves The spread of an answer from moved and drawn circuits: TAKEN

- **What it is.** `.dcmatch`, `.dcsens` and `.acmatch`. Each number that a deck draws is moved a tenth of its sigma down and up, a run of the deck each, begun at the undrawn circuit. The differences are the columns, and as one vector a direction u. Whole circuits, drawn as by `.mc`, are put at chosen places along u, and mean, sigma and the ends are read over the place.
- **Reasoning.** An answer bends, jumps, or stands at a rail until a whole circuit falls over; but it goes, for the most part, by one sum of the numbers. The many numbers are needed for the direction alone; the dear thing, whole circuits, is spent along a line.
- **Evidence.** measured. Sigma over 24 seeds each, beside 20,000 to 200,000 plain runs: within 2% in 23 or 24 of 24 on the first eight circuits (4 to 506 transistors, 8 to 56 whole circuits each), on 14 of 18 more, and on two of the six hardest, whose output stands at a rail. A gate, a window of two comparators and a source that runs out of room: 12, 12 and 11 of 24 with 256 circuits, and told so. The error told is at least half of the scatter on all 32. `.acmatch` of a follower and a two-stage amplifier, size and phase from 10 kHz to 316 MHz: within 1.3% of 8,000 runs.
- **What was not taken.** *A number by itself and its length as sigma:* 68% low on a comparator, 33% high on mirrors far below their threshold, nothing where the output stands at a rail. *Circuits put nearer to where the answer is unsure, also where t does not order the answers:* on a gate of two stacked transistors 96 circuits for 256 and a scatter of 1.8 for 2.8%, but 1 to 3% low where one circuit in fifty falls over. *Three values a number for these circuits:* moved along u every number has a value of its own, and no card comes again.
- **What would improve or reopen it.** The price: two runs a number, a fifth to two fifths of a plain run of a Monte Carlo each, so it goes with the square of the circuit: 33 plain runs' instructions with 11 transistors, 151 with 101, 386 with 301, where the plan reckoned 40. An output with four directions of its own (`largest`) asks for up to 256 circuits and may be 4% off.
- **On a card.** The circuits are lanes, as a Monte Carlo's runs are.

### mc-tape A drawn value without its text: TAKEN

- **What it is.** While a value that hangs on drawn numbers is noted (KR16), its expression is read once more with each number unknown, and what is computed is kept in postfix order (`measured.zig`'s own way for a formula of results). A run draws the numbers and runs the few operations.
- **Reasoning.** With SkyWater's kit a run of a Monte Carlo read 15 words for each of three values a transistor: a fifth of its instructions, for two operations. The frames of the calls, copied for the names, are not asked for any more.
- **Evidence.** counted, one thread, 400 runs against main of 1 January 2027: 11 transistors 0.886, 101 0.814, 301 0.813. Every word of every circuit is that of the deck read whole (`tests/frontend/reached.zig`).
- **Assumed; does it still hold?** A parameter that moves too leaves the value to its text; so does a choice (`?`), of which one side may have no value.
- **On a card.** Nothing: it is the processor's part.

### mc-levels Three values a number, and cards that come again: TAKEN (as a word on the card)

- **What it is.** `.mc 4000 levels=3`: a normal number is 0 in two runs of three and root 3 of its sigma to either side in one of six. Mean, sigma and the next three moments are a normal number's. A transistor of one size with three numbers has 27 cards, which are set up once for all runs and workers (`exchange.Hoard`).
- **Evidence.** counted as above: 0.770, 0.616 and 0.618 of main's instructions; 0.886, 0.814 and 0.813 by the tape alone. Over 20,000 runs each sigma is 0.0 to 0.9% from normal numbers' on six circuits, each known to 0.5%, and the ends at three sigmas 0.00 to 0.13 sigma on five and 0.13 and 0.19 on a memory cell, where two numbers make three quarters of the spread.
- **Why not by itself.** Those ends: a spread of few numbers is a few steps.
- **Where else it may stand.** Not in the circuits of `.dcmatch`, whose numbers are all moved along one direction. Its moves have six cards a size, and take them from the same hoard.
- **On a card.** 27 cards a size would lie in a card's memory once.

