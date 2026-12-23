# 05 The other analyses

AC, noise, sensitivity, poles, periodic steady state, envelope, ensembles, mixed-signal. Verdicts in depth: [05a small-signal, periodic, envelope](verdicts/05a-small-signal-periodic-envelope.md), [05b ensembles and mixed-signal](verdicts/05b-ensembles-and-mixed-signal.md). Runnable: [adjoint_sensitivity_noise.py](examples/adjoint_sensitivity_noise.py), [shooting_opening_step.py](examples/shooting_opening_step.py), [harmonic_balance_krylov.py](examples/harmonic_balance_krylov.py), [warped_envelope.py](examples/warped_envelope.py), [multilevel_monte_carlo.py](examples/multilevel_monte_carlo.py).

## The answer

1. **Everything small-signal is linear and independent by frequency**: frequencies are lanes of one complex factor on the operating point's pivots (<<cA04-ac>>); one transposed solve gives every noise source and every sensitivity (<<cA05-adj>>).
2. **Noise at one instant** of any trajectory is one backward sweep over a stored transient (<<r1-A6>>), not hundreds of noise lanes.
3. **Periodic steady state**: harmonic balance for smooth waves (<<cA07-hb>>), shooting for sharp ones (<<cA08-shoot>>). Balance has no chain of steps; shooting's chain is the best place to try a window, because its grid is known (<<cA08-ms>>).
4. **Slow envelopes**: a warped envelope with the frequency unknown (<<r3-S4>>); add phase events for loops with dividers (<<r4-D5>>).
5. **Ensembles**: multilevel sampling over chord iterations on one nominal factor (<<r2-B4>>), Sobol points (<<r3-X4>>), shifted sampling for tails (<<li-IS>>).
6. **Mixed-signal**: digital blocks are devices with committed bits (<<dec-P9>>); TR-BDF2 with located events; cost follows pins and edges, not gates.
7. **The largest gap is one missing input**: parameter derivatives of production models (<<cA05-sens>>). Mismatch, control variates and pseudo-noise all wait for it.

## What to do

**AC.** Factor `G` at the operating point, take its pivot sequence as the preferred one, replay `G + jwC` for 64 frequencies a segment on the workers. Magnitude is `|re| + |im|` ({dec:SS1}, {dec:SS3}).

**Noise.** `Y^T y = e_out`; sum `S_k |y_a - y_b|^2`. Flicker needs a frequency in the contract's noise entry ({dec:SS9}).

**Sampled noise (A6).** Forward: store `G`, `C`, `S` a step. Backward: `lam_N = A_N^-T l`, `lam_(n-1) = A_(n-1)^-T C_(n-1)^T lam_n / h`; variance `sum (b_k . lam_n)^2 S_k,n / 2h`. The trapezoid needs its own transpose. **At a state event multiply by the transposed saltation matrix**, and record from the first version: the event function's gradient, both vector fields, the reset's Jacobian, and each scheduled waveform's derivative by the event time (<<r3-L3>>).

**Shooting.** Fixed grid of the trapezoid. Open every period with one TR-BDF2 step, or `M - I` is singular at even step counts (<<r5-BA1>>). An oscillator adds the period and one phase row. Above about 2,000 unknowns, matrix-free GMRES with one sweep of the stored factors a product (<<cA08-mf>>).

**Harmonic balance.** Samples as lanes of one evaluation; GMRES on `diag(G_n) + D diag(C_m)`; precondition with the mean `G + jkwC`. Warm up by a few periods of transient. It finds oscillator orbits from worse guesses than shooting.

**Warped envelope.** `dq/dt1 + w(t1) dq/dtau + f = b(t1)`: harmonic balance on `tau`, BDF2 on `t1`, `w` and one phase row bordered on. It is `periodic.Balance` plus a slow term ({dec:P13}). If cycles are ever skipped, the weights are (m+1)/2 and (m-1)/2 (<<r3-S5w>>).

**Ensembles.** `E[y] = y_0 + E[y_1 - y_lin] + sum E[y_l - y_(l-1)]`; lanes a level in proportion to `sqrt(V_l / C_l)`. Switch off the control variate under a correlation of 0.9, the shared factor over a contraction of 0.5, shifted sampling when there is more than one failure region ({c2:B4}). The acceptance test of a chord iteration must include its rate, or points up to 65 times further from the root pass ({c1:A4}).

**Mixed-signal.** Evaluation is pure; `accept` computes proposed bits; the host commits on accepted steps only. Ask digital blocks for a shortest response delay (<<r3-S2>>).

## What we measured

| Analysis | Number | Basis | Source |
|---|---|---|---|
| AC, `ac_amp_100`, `ac_cs_1001` | 3.2x; 2.3x ngspice, 1 worker | core | {vs:7.} |
| AC, one kernel | 0.83 us a frequency, 8x KLU | prototype | {pl:Step 4} |
| AC sensitivity after the lane fix | 1,367 to 88.5 ms | core | {ben:23.} |
| Adjoint sampled noise; covariance recursion | 2.8666 uV; equal to 4e-16 | toy | {c1:A6} |
| Unknowns a step, forward covariance | 2,145 for 65 nodes | published | {li:1.6 Noise} |
| Periodic noise by three routes | 20.9988; 20.9989-20.9991; ratio 1.0144 +- 0.0014 for 1.0122 | toy, one team | {ts:3.4 The PNOISE} |
| Periodic AC against a two-tone transient | 4.04826; 4.04825 | toy | {A09:2. Walk-through} |
| Balance, GMRES a Newton step, mild; hard drive | 2-7; 40-73 | toy | {ts:3.1 Harmonic} |
| Orbits found from 8 guesses, balance; shooting | 7; 4 | toy | {ts:3.3 Oscillators} |
| Shooting opened by backward Euler; TR-BDF2 | 9.25e-4; 1.60e-4 V of error | toy | {dec:BA1} |
| Envelope of a modulated carrier | 142 against 75,562 iterations | toy | {A10:2. Walk-through} |
| Warped; unwarped on a drifting oscillator | 127; 6,281 iterations | toy | {ts:2. Separated} |
| PLL: envelope with phase events | 127-178x fewer steps, 97-290x less error than the best transient run | one toy | {dy:3.3 Results} |
| Cycle slips counted by plain transient | wrong in 3 of 3 set-ups at some usual tolerance | toy | {dy:3.3 Results} |
| Multilevel sampling, mean; second moment | 580x; 82x fewer passes | toy | {c2:B4} |
| Same at 400 parameters | 590x | one cascade | {br:2.5} |
| Shifted sampling at 8e-5 to 1.2e-9 | 1.2e3 to 6.8e7x fewer runs | published | {a3:3. Citations} |
| Mixed-signal, 10 to 10,000 gates | 2.0-3.7x fewer steps, no event rejection | toy | {ts:4.3 Prototype} |

## Closed, and why

- <<r1-pars>> stationary noise by a transient: 350 dependent solves against 91 independent ones.
- <<r3-P2pc>>, <<r3-phase>>: no better preconditioner, no better phase condition.
- <<r4-Y3>> data-driven starts for driven shooting: no gain over the warm-up they use.
- <<r3-cyc>> cycle skipping on converters: 0.33 to 1.61x.
- <<cA13-intr>> intrusive chaos: couples what was independent.
- <<r3-gpulogic>> logic on a card inside an analog loop: no cycles to batch.

## Open

**Never mentioned by any round, though the owner's collection works them by hand** (none is a speed item; all are features on machinery that exists):

- <<cA06>> loop gain by two injections: one extra solve a frequency.
- <<cA08-ppv>> oscillator phase noise. Periodic noise is wrong at an oscillator's carrier and nothing refuses it.
- <<cA08-ms>> multiple shooting.
- <<cA07-volterra>> distortion from three linear solves; <<cA05-tradj>> transient sensitivities.

**Argued, never tested**

- <<r1-A11>> all slow points of an envelope at once: dismissed with GPU lane arithmetic; on many cores each point is one large independent task.
- <<r3-L3>> events in the backward sweep: without them A6 is wrong on clocked comparators.
- <<r2-B4f32>> an f32 first level: the new kernel is twice as fast in f32.
- <<r2-adj2>> curvature in the control variate.
- <<li-pseudo>>, <<li-block>>, <<cA13-pce>>: published, behind <<r3-X5>> or the missing derivatives.

**Weak evidence.** Every ensemble factor comes from DC toys of 4 to 120 unknowns. The periodic noise figure was checked by one team's three routes, not against another simulator ({a3:4. Overclaims}). The PLL is one behavioural loop, and its accuracy was never matched by a transient ({a4:4. Over-reach}).

**Known failures.** A periodic analysis refuses any circuit with committed bits (a divided clock); the open test is `periodic_digital_state` in {tst:|TESTING}.

## Where it lives in the code

| Piece | Module | State |
|---|---|---|
| AC, noise, S-parameters, tf, sens, pz | `src/analysis/`, `src/small_signal/` | built; no flicker, no device parameters, poles to 200 unknowns |
| Shooting, balance, periodic AC and noise | `src/periodic/`, `src/solver/steady/` | built; balance runs when pinned |
| Sampled noise | `src/solver/integrate/adjoint_noise.zig`, `trajectory.zig` | body built, nothing records a trajectory: PLAN step 5 |
| Warped envelope | `src/solver/integrate/warped_envelope.zig` | stub: PLAN step 5 |
| Ensembles | `src/estimate/`, `Batch.chord` | built, pinned; Sobol and shifted sampling: PLAN step 5 |
| Digital primitives | `src/device/models/toggle.zig`, `nand.zig`, `bridge.zig` | built |

## References

- Demir, Liu, Sangiovanni-Vincentelli, ICCAD 1994: forward noise covariance (read). Biggio et al., Politecnico di Milano: saltation matrices in noise (read). Both {li:1.6 Noise}.
- Narayan, Roychowdhury, IEEE TCAS-I 50(7), 2003: warped multitime (read, {ts:Sources}).
- Jonsson, Lelong, [arXiv 2109.08393](https://arxiv.org/abs/2109.08393): tails (read). Singhee, Rutenbar: blockade (read). Kim, Jones, Horowitz, IEEE TCAS-I 57(7), 2010: pseudo-noise mismatch (read). All {li:1.7 Variance}.
- Telichevesky, Kundert, White, DAC 1995: matrix-free shooting; Demir, Mehrotra, Roychowdhury 2000: phase noise; Tian et al. 2001: loop gain. Collection, details seen, not read by the rounds.
- Lai, Wan, Roychowdhury, ASP-DAC 2005: phase macromodels of loops (read, {dy:Sources}).
- US 6,518,742: warped multi-time, displayed as expired ({br:2.5}).
