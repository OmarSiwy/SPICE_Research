# 05 The other analyses

AC, noise, sensitivity, poles, periodic steady state, envelope, ensembles, mixed-signal. Verdicts in depth: [05a small-signal, periodic, envelope](verdicts/05a-small-signal-periodic-envelope.md), [05b ensembles and mixed-signal](verdicts/05b-ensembles-and-mixed-signal.md). Runnable: [adjoint_sensitivity_noise.py](examples/adjoint_sensitivity_noise.py), [shooting_opening_step.py](examples/shooting_opening_step.py), [harmonic_balance_krylov.py](examples/harmonic_balance_krylov.py), [warped_envelope.py](examples/warped_envelope.py), [multilevel_monte_carlo.py](examples/multilevel_monte_carlo.py).

## The answer

1. **Everything small-signal is linear and independent by frequency**: frequencies are lanes of one complex factor on the operating point's pivots ([cA04-ac](verdicts/05a-small-signal-periodic-envelope.md#ca04-ac-ac-as-one-complex-solve-a-frequency-frequencies-as-lanes-taken)); one transposed solve gives every noise source and every sensitivity ([cA05-adj](verdicts/05a-small-signal-periodic-envelope.md#ca05-adj-the-adjoint-one-transposed-solve-for-all-sources-and-parameters-taken)).
2. **Noise at one instant** of any trajectory is one backward sweep over a published transient ([r1-A6](verdicts/05a-small-signal-periodic-envelope.md#r1-a6-noise-at-one-instant-by-an-adjoint-sweep-taken)), not hundreds of noise lanes.
3. **Periodic steady state**: harmonic balance for smooth waves ([cA07-hb](verdicts/05a-small-signal-periodic-envelope.md#ca07-hb-harmonic-balance-matrix-free-with-the-mean-as-preconditioner-taken-pinned)), shooting for sharp ones ([cA08-shoot](verdicts/05a-small-signal-periodic-envelope.md#ca08-shoot-shooting-on-a-fixed-grid-taken)). Balance has no chain of steps; shooting's chain is the best place to try a window, because its grid is known ([cA08-ms](verdicts/04b-parallel-in-time.md#ca08-ms-multiple-shooting-taken)). **What makes them slow is not the method** (28 December 2026): balance spent three quarters of its instructions on transforms with a division a term (mended: [lin-hb-tables](verdicts/06c-linear-solver-reuse-solve-sweeps.md#lin-hb-tables-harmonic-transforms-as-packed-tables-taken)), shooting carried one column an unknown where 1 to 6 products do (mended: [cA08-mf](verdicts/05a-small-signal-periodic-envelope.md#ca08-mf-matrix-free-shooting-taken)), and circuits that switch needed the march that `.pac` has (it is in: [hb-march](verdicts/05a-small-signal-periodic-envelope.md#hb-march-the-march-behind-the-mean-inside-harmonic-balances-newton-taken)). **On large smooth circuits it is the number of samples:** 65 at every round and a run in time behind them, where 17 do while Newton moves and one round on 33 tells the error ([hb-grow](verdicts/05a-small-signal-periodic-envelope.md#hb-grow-samples-that-grow-with-newtons-rounds-the-last-residual-the-check-open-the-owner-decides-patents-lie-near), five times on 100,000 devices).
4. **Slow envelopes**: a warped envelope with the frequency unknown ([r3-S4](verdicts/05a-small-signal-periodic-envelope.md#r3-s4-warped-envelope-for-oscillators-taken)); add phase events for loops with dividers ([r4-D5](verdicts/05a-small-signal-periodic-envelope.md#r4-d5-phase-events-on-a-warped-envelope-open-not-testable-here)).
5. **Ensembles**: multilevel sampling over chord iterations on one nominal factor ([r2-B4](verdicts/05b-ensembles-and-mixed-signal.md#r2-b4-multilevel-monte-carlo-over-the-iteration-index-discarded-as-a-default)), Sobol points ([r3-X4](verdicts/05b-ensembles-and-mixed-signal.md#r3-x4-scrambled-sobol-points-taken)), shifted sampling for tails ([li-IS](verdicts/05b-ensembles-and-mixed-signal.md#li-is-adaptive-mean-shift-importance-sampling-for-tails-taken-with-a-centre-for-every-region)).
   **Many runs of one circuit** (28 December 2026): what a run costs is its making, 24 to 65 times one more point of a circuit that is kept, so keep it ([run-beside](verdicts/05b-ensembles-and-mixed-signal.md#run-beside-a-run-beside-another-run-the-circuit-kept-the-cards-that-differ-changed-taken-planned)). In time, transistors with a card each are the cost: a card a lane, then lanes over runs for small circuits ([run-lanes](verdicts/05b-ensembles-and-mixed-signal.md#run-lanes-runs-of-a-small-circuit-as-lanes-of-one-transient-open)). The runs share their time points.
   **A search**: least squares on every measure with bends (NL42) stands; its slopes are five of six runs and need not be runs. Evolution strategies and Bayesian batches lose ([search-crowd](verdicts/12b-planner-and-scheduler.md#search-crowd-a-search-by-large-generations-discarded)); a surface through every measure is quicker to the valley and slower along it ([search-surface](verdicts/12b-planner-and-scheduler.md#search-surface-a-search-on-a-surface-through-every-measure-open)).
6. **Mixed-signal**: digital blocks are devices with committed bits ([dec-P9](verdicts/05b-ensembles-and-mixed-signal.md#dec-p9-digital-blocks-as-devices-with-committed-bits-taken)); TR-BDF2 with located events; cost follows pins and edges, not gates.
7. **The largest gap is one missing input**: parameter derivatives of production models ([cA05-sens](verdicts/05a-small-signal-periodic-envelope.md#ca05-sens-sensitivity-to-device-parameters-taken)). Mismatch, control variates and pseudo-noise all wait for it.
8. **What is stored costs more than what is solved** (28 December 2026, [small](../../research/small/README.md)): `.noise` keeps a column a source that nobody asked for, over half of its work ([noise-singles](verdicts/05a-small-signal-periodic-envelope.md#noise-singles-the-share-of-every-single-noise-source-kept-only-where-it-is-asked-for-taken)), and `.sens` a dense column a parameter ([sens-rows](verdicts/05a-small-signal-periodic-envelope.md#sens-rows-a-parameters-slope-by-the-rows-it-touches-taken)). A reduced model of the band of `.ac` is closed: its residual does not bound its error ([band-krylov](verdicts/05a-small-signal-periodic-envelope.md#band-krylov-a-band-of-ac-from-a-rational-krylov-space-discarded)).
9. **`.four` is a transient, and its table was the least exact part of it** (28 December 2026, [four-output](../../research/four-output/KILL.md)). Between the points it takes lines, as ngspice does, and they are 95% of an amplifier's error: the exact integral of a line with a bend has a twentieth of it, and 50 steps a period then do what 200 did ([four-bend](verdicts/05a-small-signal-periodic-envelope.md#four-bend-the-harmonics-as-integrals-over-the-steps-each-with-its-bend-taken-planned)). Its memory was columns nobody asked for ([kept-cards](verdicts/11b-cpu-memory.md#kept-cards-the-reader-hands-a-transient-the-columns-its-cards-name-taken-planned)), a quarter of its work a tolerance at ground ([ground-row](verdicts/04a-steps-and-skipping.md#ground-row-a-transistors-row-at-ground-has-no-budget-in-replay-taken-planned)).
10. **Every pole and zero is to be had for a square, not a cube, and can be counted before one is known** (29 December 2026, [poles](../../research/poles/README.md)). Windows of shift and invert over the plane find them ([pz-windows](verdicts/05a-small-signal-periodic-envelope.md#pz-windows-every-root-of-a-large-pencil-by-windows-of-shift-and-invert-taken)); the growth of the determinant from circle to circle says how many there are and where one is missing ([pz-count](verdicts/05a-small-signal-periodic-envelope.md#pz-count-roots-counted-by-the-determinant-taken)). Circuits at rest are nearly symmetric once their unknowns are scaled by their charge, so this is easy; what is hard is that real circuits are full of equal parts, and only the determinant sees how many.

## What to do

**AC.** Factor `G` at the operating point, take its pivot sequence as the preferred one, replay `G + jwC` for 64 frequencies a segment on the workers. Magnitude is `|re| + |im|` ([DECISIONS SS1](../DECISIONS.md#the-small-signal-analyses-plan-phase-3), [DECISIONS SS3](../DECISIONS.md#the-small-signal-analyses-plan-phase-3)).

**Noise.** `Y^T y = e_out`; sum `S_k |y_a - y_b|^2`. Flicker needs a frequency in the contract's noise entry ([DECISIONS SS9](../DECISIONS.md#the-small-signal-analyses-plan-phase-3)).

**Sampled noise (A6).** Forward: store `G`, `C`, `S` a step. Backward: `lam_N = A_N^-T l`, `lam_(n-1) = A_(n-1)^-T C_(n-1)^T lam_n / h`; variance `sum (b_k . lam_n)^2 S_k,n / 2h`. The trapezoid needs its own transpose. **At a state event multiply by the transposed saltation matrix**, and record from the first version: the event function's gradient, both vector fields, the reset's Jacobian, and each scheduled waveform's derivative by the event time ([r3-L3](verdicts/05a-small-signal-periodic-envelope.md#r3-l3-carrying-a-linearisation-across-an-event-open)).

**Shooting.** Fixed grid of the trapezoid. Open every period with one TR-BDF2 step, or `M - I` is singular at even step counts ([r5-BA1](verdicts/05a-small-signal-periodic-envelope.md#r5-ba1-open-each-shooting-period-with-one-tr-bdf2-step-taken)). An oscillator adds the period and one phase row. At any size, matrix-free GMRES with one sweep of the stored factors a product ([cA08-mf](verdicts/05a-small-signal-periodic-envelope.md#ca08-mf-matrix-free-shooting-taken)).

**Harmonic balance.** Samples as lanes of one evaluation; GMRES on `diag(G_n) + D diag(C_m)`; precondition with the mean `G + jkwC` and, where a round takes more than 12 steps, one march of backward Euler behind it. Warm up by a few periods of transient. It finds oscillator orbits from worse guesses than shooting.

**Warped envelope.** `dq/dt1 + w(t1) dq/dtau + f = b(t1)`: harmonic balance on `tau`, BDF2 on `t1`, `w` and one phase row bordered on. It is `periodic.Balance` plus a slow term ([DECISIONS P13](../DECISIONS.md#scheduler-and-planner)). If cycles are ever skipped, the weights are (m+1)/2 and (m-1)/2 ([r3-S5w](verdicts/05a-small-signal-periodic-envelope.md#r3-s5w-exact-weights-for-skipped-cycles-open)).

**Ensembles.** `E[y] = y_0 + E[y_1 - y_lin] + sum E[y_l - y_(l-1)]`; lanes a level in proportion to `sqrt(V_l / C_l)`. Switch off the control variate under a correlation of 0.9, the shared factor over a contraction of 0.5, shifted sampling when there is more than one failure region ([round 2 B4](sources/lead/RESEARCH-challengers-v2.md#b4-iteration-level-multilevel-monte-carlo-on-a-shared-factor-new-estimator-fuses-a4-a5-a14-and-a6s-adjoint)). The acceptance test of a chord iteration must include its rate, or points up to 65 times further from the root pass ([round 1 A4](sources/lead/RESEARCH-challengers.md#a4-shared-factor-ensemble-newton)).

**Mixed-signal.** Evaluation is pure; `accept` computes proposed bits; the host commits on accepted steps only. Ask digital blocks for a shortest response delay ([r3-S2](verdicts/05b-ensembles-and-mixed-signal.md#r3-s2-lookahead-at-the-digital-boundary-taken-for-correctness-of-a-window-and-for-the-digital-sides-runs)).

## What we measured

| Analysis | Number | Basis | Source |
|---|---|---|---|
| AC, `ac_amp_100`, `ac_cs_1001` | 3.2x; 2.3x ngspice, 1 worker | core | [vs-ngspice 7.](../../research/vs-ngspice/REPORT.md#7-the-busy-set-before-the-round-5-work-logsstep0) |
| AC, one kernel | 0.83 us a frequency, 8x KLU | prototype | [PLAN Step 4](sources/lead/PLAN.md#step-4-the-linear-solver) |
| AC sensitivity after the lane fix | 1,367 to 88.5 ms | core | [BENCH 23.](../BENCH.md#23-the-step-0-bug-fixes-before-and-after-decisions-ba1-to-ba7) |
| Adjoint sampled noise; covariance recursion | 2.8666 uV; equal to 4e-16 | toy | [round 1 A6](sources/lead/RESEARCH-challengers.md#a6-adjoint-sampled-noise-analysis) |
| Unknowns a step, forward covariance | 2,145 for 65 nodes | published | [r3 literature 1.6 Noise](sources/r3/literature/REPORT.md#16-noise-in-the-time-domain-bears-on-a6) |
| Periodic noise by three routes | 20.9988; 20.9989-20.9991; ratio 1.0144 +- 0.0014 for 1.0122 | toy, one team | [r3 timescales 3.4 The PNOISE](sources/r3/timescales/REPORT.md#34-the-pnoise-figure-is-verified-s3_pnoisepy-measured-here) |
| Periodic AC against a two-tone transient | 4.04826; 4.04825 | toy | [A09 2. Walk-through](sources/collection/analyses/09-periodic-small-signal-pac-pnoise.md#2-walk-through-pac-on-the-shared-circuit) |
| Balance, `hb_amplifier_1000`: before; with [lin-hb-tables](verdicts/06c-linear-solver-reuse-solve-sweeps.md#lin-hb-tables-harmonic-transforms-as-packed-tables-taken) | 582; 278 M instructions | core | [research/balance](../../research/balance/KILL.md) |
| Balance, evaluations a transistor on `hb_amplifier_*`: ESpice; ours; with [hb-grow](verdicts/05a-small-signal-periodic-envelope.md#hb-grow-samples-that-grow-with-newtons-rounds-the-last-residual-the-check-open-the-owner-decides-patents-lie-near) | 120; 450; 68 | core, a patch | [research/balance-next](../../research/balance-next/KILL.md) |
| Balance, 100,000 devices, one thread and eight: today; all of its trials | 4.50, 3.09 s; 0.89, 0.48 s | core, a patch, alone on the machine | [research/balance-next](../../research/balance-next/KILL.md) |
| Shooting, 449 unknowns: today; by products with the period map | 19,624; 665 M instructions | core, a patch | [research/balance](../../research/balance/KILL.md) |
| Products with the period map a round, 7 to 845 unknowns | 1 to 6 | core, counted | [research/balance](../../research/balance/KILL.md) |
| Balance, GMRES a Newton step, mild; hard drive | 2-7; 40-73 | toy | [r3 timescales 3.1 Harmonic](sources/r3/timescales/REPORT.md#31-harmonic-balance-preconditioners-s3_periodicpy-a-measured-here) |
| Orbits found from 8 guesses, balance; shooting | 7; 4 | toy | [r3 timescales 3.3 Oscillators](sources/r3/timescales/REPORT.md#33-oscillators-s3_periodicpy-c-measured-here) |
| Shooting opened by backward Euler; TR-BDF2 | 9.25e-4; 1.60e-4 V of error | toy | [DECISIONS BA1](../DECISIONS.md#round-5-step-0-a-clean-base) |
| Envelope of a modulated carrier | 142 against 75,562 iterations | toy | [A10 2. Walk-through](sources/collection/analyses/10-mpde-envelope.md#2-walk-through) |
| Warped; unwarped on a drifting oscillator | 127; 6,281 iterations | toy | [r3 timescales 2. Separated](sources/r3/timescales/REPORT.md#2-separated-time-scales-beyond-multirate) |
| PLL: envelope with phase events | 127-178x fewer steps, 97-290x less error than the best transient run | one toy | [r4 dynamics 3.3 Results](sources/r4/dynamics/REPORT.md#33-results) |
| Cycle slips counted by plain transient | wrong in 3 of 3 set-ups at some usual tolerance | toy | [r4 dynamics 3.3 Results](sources/r4/dynamics/REPORT.md#33-results) |
| Multilevel sampling, mean; second moment | 580x; 82x fewer passes | toy | [round 2 B4](sources/lead/RESEARCH-challengers-v2.md#b4-iteration-level-multilevel-monte-carlo-on-a-shared-factor-new-estimator-fuses-a4-a5-a14-and-a6s-adjoint) |
| Same at 400 parameters | 590x | one cascade | [build brief 2.5](sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research) |
| Shifted sampling at 8e-5 to 1.2e-9 | 1.2e3 to 6.8e7x fewer runs | published | [round-3 audit 3. Citations](sources/lead/round3-AUDIT.md#3-citations) |
| Mixed-signal, 10 to 10,000 gates | 2.0-3.7x fewer steps, no event rejection | toy | [r3 timescales 4.3 Prototype](sources/r3/timescales/REPORT.md#43-prototype-s4_mixedpy-measured-here) |

## Closed, and why

- [r1-pars](verdicts/05a-small-signal-periodic-envelope.md#r1-pars-integrated-noise-from-one-adjoint-transient-discarded) stationary noise by a transient: 350 dependent solves against 91 independent ones.
- [r3-P2pc](verdicts/05a-small-signal-periodic-envelope.md#r3-p2pc-time-domain-sweep-alone-as-the-preconditioner-discarded), [r3-phase](verdicts/05a-small-signal-periodic-envelope.md#r3-phase-an-integral-phase-condition-discarded): no better preconditioner, no better phase condition.
- [r4-Y3](verdicts/05a-small-signal-periodic-envelope.md#r4-y3-data-driven-starts-and-predictors-discarded) data-driven starts for driven shooting: no gain over the warm-up they use.
- [r3-cyc](verdicts/05a-small-signal-periodic-envelope.md#r3-cyc-envelope-by-skipping-cycles-discarded) cycle skipping on converters: 0.33 to 1.61x.
- [hb-start](verdicts/05a-small-signal-periodic-envelope.md#hb-start-harmonic-balance-started-from-a-period-in-time-discarded) balance started in time, [hb-ladder](verdicts/05a-small-signal-periodic-envelope.md#hb-ladder-a-ladder-of-harmonics-discarded-as-a-rule-for-every-circuit) a ladder of harmonics for every circuit, [hb-nodes](verdicts/05a-small-signal-periodic-envelope.md#hb-nodes-harmonics-by-node-and-the-linear-part-condensed-discarded) harmonics by node, [hb-four](verdicts/05a-small-signal-periodic-envelope.md#hb-four-four-answered-by-a-periodic-solve-discarded) `.four` by a periodic solve.
- [hb-eights](verdicts/05a-small-signal-periodic-envelope.md#hb-eights-seven-fifteen-and-thirty-one-harmonics-so-that-lanes-are-full-discarded) harmonics that fill their lanes, [hb-chord](verdicts/05a-small-signal-periodic-envelope.md#hb-chord-a-balances-factors-held-from-round-to-round-discarded) factors held between rounds, [hb-moved](verdicts/05a-small-signal-periodic-envelope.md#hb-moved-only-the-devices-whose-waves-moved-evaluated-again-discarded) only what moved: nothing on large balances. [hb-look](verdicts/05a-small-signal-periodic-envelope.md#hb-look-a-found-period-held-against-its-equations-between-the-samples-discarded-as-a-path-of-its-own) is hb-grow's last round.
- [cA13-intr](verdicts/05b-ensembles-and-mixed-signal.md#ca13-intr-intrusive-chaos-and-stochastic-testing-discarded) intrusive chaos: couples what was independent.
- [r3-gpulogic](verdicts/05b-ensembles-and-mixed-signal.md#r3-gpulogic-gate-level-logic-on-a-card-inside-the-analog-loop-discarded) logic on a card inside an analog loop: no cycles to batch.
- [band-krylov](verdicts/05a-small-signal-periodic-envelope.md#band-krylov-a-band-of-ac-from-a-rational-krylov-space-discarded) few factors for a whole band: two of six kinds of circuit over the line.

## Open

**Never mentioned by any round, though the owner's collection works them by hand** (none is a speed item; all are features on machinery that exists):

- [cA06](verdicts/05a-small-signal-periodic-envelope.md#ca06-loop-gain-by-two-injections-tian-open) loop gain by two injections: one extra solve a frequency.
- [cA08-ppv](verdicts/05a-small-signal-periodic-envelope.md#ca08-ppv-oscillator-phase-noise-by-the-projection-vector-open) oscillator phase noise. Periodic noise is wrong at an oscillator's carrier and nothing refuses it.
- [cA08-ms](verdicts/04b-parallel-in-time.md#ca08-ms-multiple-shooting-taken) multiple shooting.
- [cA07-volterra](verdicts/05a-small-signal-periodic-envelope.md#ca07-volterra-distortion-from-three-linear-solves-discarded) distortion from three linear solves; [cA05-tradj](verdicts/05a-small-signal-periodic-envelope.md#ca05-tradj-transient-sensitivities-by-a-backward-sweep-open) transient sensitivities.

**Argued, never tested**

- [r1-A11](verdicts/05a-small-signal-periodic-envelope.md#r1-a11-all-slow-points-of-an-envelope-at-once-taken) all slow points of an envelope at once: dismissed with GPU lane arithmetic; on many cores each point is one large independent task.
- [r3-L3](verdicts/05a-small-signal-periodic-envelope.md#r3-l3-carrying-a-linearisation-across-an-event-open) events in the backward sweep: without them A6 is wrong on clocked comparators.
- [r2-B4f32](verdicts/05b-ensembles-and-mixed-signal.md#r2-b4f32-a-cheap-level-in-f32-discarded-with-r2-b4-it-works-what-it-speeds-does-not) an f32 first level: the new kernel is twice as fast in f32.
- [r2-adj2](verdicts/05b-ensembles-and-mixed-signal.md#r2-adj2-second-order-adjoint-control-variate-discarded) curvature in the control variate.
- [li-pseudo](verdicts/05b-ensembles-and-mixed-signal.md#li-pseudo-mismatch-as-low-frequency-noise-through-periodic-noise-open), [li-block](verdicts/05b-ensembles-and-mixed-signal.md#li-block-statistical-blockade-discarded-for-li-is-with-two-centres), [cA13-pce](verdicts/05b-ensembles-and-mixed-signal.md#ca13-pce-polynomial-chaos-discarded-as-an-estimator-of-its-own): published, behind [r3-X5](verdicts/05b-ensembles-and-mixed-signal.md#r3-x5-surrogate-as-control-variate-taken) or the missing derivatives.

**Weak evidence.** Every ensemble factor comes from DC toys of 4 to 120 unknowns. The periodic noise figure was checked by one team's three routes, not against another simulator ([round-3 audit 4. Overclaims](sources/lead/round3-AUDIT.md#4-overclaims)). The PLL is one behavioural loop, and its accuracy was never matched by a transient ([round-4 audit 4. Over-reach](sources/lead/round4-AUDIT.md#4-over-reach)).

**Known failures.** A periodic analysis refuses any circuit with committed bits (a divided clock); the open test is `periodic_digital_state` in [TESTING](../TESTING.md).

## Where it lives in the code

| Piece | Module | State |
|---|---|---|
| AC, noise, S-parameters, tf, sens, pz | `src/analysis/`, `src/small_signal/` | built; flicker not in `pnoise`; every pole and zero of any circuit, counted (PZ1) |
| Shooting, balance, periodic AC and noise | `src/periodic/`, `src/solver/steady/` | built; balance runs when pinned |
| Sampled noise | `src/analysis/tnoise.zig`, `src/small_signal/sampled_noise.zig` | built on the published points, white sources, no events; its run may replay (`research/tnoise_replay`, DECISIONS TN1) |
| Warped envelope | none | PLAN step 5 |
| Ensembles | `Batch.chord` | built, pinned; the sampling over levels was built and is gone (DECISIONS R16) |
| Digital primitives | `src/device/models/toggle.zig`, `nand.zig`, `bridge.zig` | built |

## References

- Demir, Liu, Sangiovanni-Vincentelli, ICCAD 1994: forward noise covariance (read). Biggio et al., Politecnico di Milano: saltation matrices in noise (read). Both [r3 literature 1.6 Noise](sources/r3/literature/REPORT.md#16-noise-in-the-time-domain-bears-on-a6).
- Narayan, Roychowdhury, IEEE TCAS-I 50(7), 2003: warped multitime (read, [r3 timescales Sources](sources/r3/timescales/REPORT.md#sources)).
- Jonsson, Lelong, [arXiv 2109.08393](https://arxiv.org/abs/2109.08393): tails (read). Singhee, Rutenbar: blockade (read). Kim, Jones, Horowitz, IEEE TCAS-I 57(7), 2010: pseudo-noise mismatch (read). All [r3 literature 1.7 Variance](sources/r3/literature/REPORT.md#17-variance-reduction-mismatch-high-sigma-bears-on-b4-and-a5).
- Telichevesky, Kundert, White, DAC 1995, pp. 480-484, doi 10.1145/217474.217574: matrix-free shooting (read); the same, DAC 1996, pp. 292-297, doi 10.1145/240518.240572: directions used again over a sweep (read); Gourary, Rusakov, Ulyanov, Zharov, Mulvaney, DATE 2003, pp. 244-249, doi 10.1109/DATE.2003.1186393: the same for harmonic balance and any preconditioner (read). Nastov, Spectral methods for circuit analysis, MIT thesis 1999: a time-domain preconditioner, and samples gathered at the edges by a map of the time (abstract). Gourary and others, ICCAD 1999, pp. 61-64, doi 10.1109/ICCAD.1999.810622: harmonics by node; Xu, Yang, Su, DAC 2025, doi 10.1109/DAC63849.2025.11133327: cutting the space of a sweep (records only).
- Demir, Mehrotra, Roychowdhury 2000: phase noise; Tian et al. 2001: loop gain. Collection, details seen, not read by the rounds.
- Lai, Wan, Roychowdhury, ASP-DAC 2005: phase macromodels of loops (read, [r4 dynamics Sources](sources/r4/dynamics/REPORT.md#sources)).
- US 6,518,742: warped multi-time, displayed as expired ([build brief 2.5](sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research)).
