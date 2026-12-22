# A07 · Harmonic balance (HB), with Volterra distortion as the small-signal limit

**What it computes.** The periodic steady state directly, with the Fourier coefficients of every waveform as the unknowns. No transient has to die away.

> **Requirements.** R1 is essential: $q(x)$ must be available separately, because it is transformed and multiplied by $jk\omega$. R2 at every time sample. R3: smooth models converge quickly, sharp ones need many harmonics. R9 for large circuits (matrix-free solution). Volterra analysis needs second and third derivatives of the models.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

## 1. The algorithm

Assume every unknown is periodic and keep $K$ harmonics:

$$x(t) = \sum_{k=-K}^{K}X_k\,e^{jk\omega t}$$

Insert into $f(x) + \dot q(x) = 0$ and require each harmonic to balance:

$$R_k = F_k(X) + jk\omega\,Q_k(X) = 0\qquad k = 0, 1, \dots, K$$

where $F_k$ and $Q_k$ are the Fourier coefficients of $f(x(t))$ and $q(x(t))$. Linear elements are handled exactly in the frequency domain. Nonlinear ones are evaluated in the time domain:

1. Inverse transform $X$ → time samples $x(t_n)$ at $S = 2K + 1$ points.
2. Evaluate each device at each sample: $f_n$, $q_n$, $g_n$, $c_n$.
3. Transform $f_n$ and $q_n$ back to get $F_k$, $Q_k$.
4. Newton on the residual. The Jacobian couples harmonic $k$ to harmonic $l$ through the $(k - l)$-th Fourier coefficients of $g(t)$ and $c(t)$.

An equivalent view used for the arithmetic below: write the residual at the $S$ time samples, with $d/dt$ replaced by the *spectral differentiation matrix* $D$ acting on the samples of $q$. Then the Jacobian is $\mathrm{diag}(g_n) + D\,\mathrm{diag}(c_n)$.

## 2. Walk-through: a diode with three harmonics

**The diode bench.** Source $v_s = 1 + 0.5\cos\omega t$ (10 kHz) through $R$ = 1 kΩ to a node $v$. From the node to ground: diode-connected Q1, $i_D = I_S(1 + 1/\beta_F)(e^{v/V_T} - 1)$, and the nonlinear capacitor C1. One unknown waveform, $K$ = 3, so $S$ = 7 samples and 7 real unknowns.

$$\frac{v - v_s}{R} + i_D(v) + \frac{d}{dt}q_C(v) = 0$$

**Start: the DC solution.** Solve $(v - 1)/R + i_D(v) = 0$: $v = 0.628906$ V, with $i_D = 0.371094$ mA, $g = 14.3545$ mS, $c = 106.289$ nF.

**Iteration 0.** All samples equal, so only the source unbalances the equations: $R_1 = -0.5/(2R) = -0.25$ mA, all other $R_k = 0$. Because $g$ and $c$ are constant in time at this point, the Jacobian is diagonal in harmonics, $Y_k = 1/R + g + jk\omega c$:

$$\Delta V_1 = \frac{0.25\text{ mA}}{1 + 14.3545 + j\,6.6783\ \text{mS}} = \frac{0.25}{16.744\angle 23.51°}\ \text{V} = 14.931\text{ mV}\angle{-23.51°}$$

($\omega c = 62831.85\cdot 106.289\text{ nF} = 6.6783$ mS.) The waveform is now $v(t) = 0.628906 + 0.029862\cos(\omega t - 23.51°)$. Check: $v(0) = 0.628906 + 0.029862\cos 23.51° = 0.656289$ V.

**Iteration 1.** Evaluate at the seven samples ($t_n = n\cdot 14.2857$ µs):

| $n$ | $v_n$ (V) | $i_n$ (mA) | $g_n$ (mS) | $q_n$ (nC) |
|---|---|---|---|---|
| 0 | 0.656290 | 1.070297 | 41.401 | 67.7826 |
| 1 | 0.655291 | 1.029752 | 39.833 | 67.6762 |
| 2 | 0.634425 | 0.459394 | 17.770 | 65.4549 |
| 3 | 0.609402 | 0.174514 | 6.751 | 62.7971 |
| 4 | 0.599067 | 0.117006 | 4.526 | 61.7011 |
| 5 | 0.611201 | 0.187091 | 7.237 | 62.9880 |
| 6 | 0.636668 | 0.501038 | 19.381 | 65.6935 |

The diode current swings between 0.12 and 1.07 mA although the voltage moved only ±30 mV: the exponential at work.

Transform the currents: $I_0 = 0.505585$, $I_1 = 0.231175 - j0.100542$, $I_2 = 0.046994 - j0.050335$, $I_3 = 0.004187 - j0.010367$ mA. The nonlinearity has created a DC shift and second and third harmonics.

Residual: $R_0 = 0.134491$, $R_1 = 0.034637 - j0.015059$, $R_2 = 0.047097 - j0.050240$, $R_3 = 0.004187 - j0.010367$ mA. Newton now uses the full Jacobian, since $g_n$ varies ninefold over the cycle.

**Convergence.**

| iteration | largest residual (A) |
|---|---|
| 0 | 5.0e-4 |
| 1 | 3.1e-4 |
| 2 | 4.2e-5 |
| 3 | 1.4e-6 |
| 4 | 3.5e-9 |
| 5 | 6.7e-15 |

**Result and truncation error.**

| | $V_0$ (V) | amplitude 1 (mV) | amplitude 2 (mV) | amplitude 3 (mV) | phase 1 |
|---|---|---|---|---|---|
| HB, $K$ = 3 | 0.619532 | 34.529 | 6.116 | 1.633 | −31.57° |
| HB, $K$ = 5 | 0.619561 | 34.465 | 6.145 | 1.195 | −31.60° |
| HB, $K$ = 10 | 0.619561 | 34.465 | 6.145 | 1.192 | −31.60° |
| Transient, run to steady state | 0.619561 | 34.465 | 6.145 | 1.192 | −31.60° |

With $K$ = 3 the fundamental is right to 0.2% but the third harmonic is 37% too large: the harmonics that were cut off fold back onto the highest ones kept. The remedy is to simulate more harmonics than are needed (oversampling). With $K \ge 5$, HB matches a long transient run to six digits.

## 3. The shared circuit

Input $u = 1 + A\cos(2\pi\cdot 10\text{ kHz}\cdot t)$. Four unknown waveforms, $4(2K + 1)$ real unknowns. Starting guess: the DC solution at each sample's input value.

**Mild drive, $A$ = 0.1.** All devices stay in their normal regions ($I_E$ between 0.90 and 10.78 mA). Reference from transient: $v_o$ has $V_0 = 2.852530$ V, fundamental 0.591432 V, second harmonic 16.162 mV, third 0.800 mV.

| $K$ | unknowns | Newton its | fundamental error | 2nd harmonic error |
|---|---|---|---|---|
| 2 | 20 | 7 | +1.0e-3 | +1.0e-3 |
| 3 | 28 | 7 | +2.3e-4 | +3.0e-4 |
| 5 | 44 | 8 | −1.3e-5 | −1.1e-5 |
| 8 | 68 | 8 | −9e-7 | +6e-7 |
| 12 | 100 | 8 | −1e-6 | +4e-7 |

The error falls by roughly a factor of 4 for each added harmonic until it meets the accuracy of the transient reference ($10^{-6}$). This is the **spectral convergence** that makes HB attractive for mildly nonlinear circuits.

**Strong drive, $A$ = 0.2.** The emitter follower cannot sink enough current on the falling half-cycle; Q1 **cuts off** for part of each period ($v_{be}$ falls to 0.08 V, $I_E$ to zero). Reference: fundamental 0.947842 V, second harmonic 100.653 mV.

| $K$ | unknowns | Newton its | fundamental error | 2nd harmonic error |
|---|---|---|---|---|
| 2 | 20 | 10 | −5.3e-2 | −7.2e-2 |
| 3 | 28 | 10 | +3.6e-3 | +7.9e-3 |
| 5 | 44 | 11 | −7.1e-3 | −1.2e-3 |
| 8 | 68 | 12 | −1.9e-3 | −2.9e-3 |
| 12 | 100 | 13 | −1.1e-3 | −8.8e-4 |
| 20 | 164 | 13 | +6.6e-5 | +3.2e-5 |
| 30 | 244 | 13 | −3.1e-5 | +2.6e-6 |

Convergence is now slow and erratic. A waveform with a corner has harmonics that decay slowly, and HB must carry them all. This is the method's main weakness, shown on a circuit that differs from the previous case only in drive level.

## 4. Volterra distortion: HB's small-signal limit

For weak nonlinearity, expand each device to second order around the operating point and solve three *linear* problems.

1. **First order** (ordinary AC): $(G + j\omega C)X_1 = B\,A$.
2. **Second-order sources.** Every nonlinearity produces a current at $2\omega$ from the product of first-order voltages. For a device law with second derivatives $f''$ and $q''$:
 $$S_2 = \tfrac14\big(f''[Z_1, Z_1] + j2\omega\,q''[Z_1, Z_1]\big)$$
 where $Z_1$ is the vector of first-order phasors (including the input).
3. **Second order:** $(G + j2\omega C)X_2 = -S_2$.

The second derivatives needed here, at the operating point:

| Device | Second derivative | Value |
|---|---|---|
| SQL | $\partial^2I_D/\partial v_{gs}^2 = K(1 + \lambda v_d)$ | 2.3592 mA/V² |
| SQL | $\partial^2I_D/\partial v_{gs}\partial v_{ds} = K v_{ov}\lambda$ | 0.05 mA/V² |
| EM1 | $\partial^2I_F/\partial v_{be}^2 = g_F/V_T$ | 8.528 A/V² |
| CNL | $d^2q/dv^2 = C_0a$ | 10 nF/V |

**Result for $A$ = 0.02 V.** First order at `out`: 0.120014 V. Second harmonic: 0.713398 mV. **HD2 = 0.5944%.** A full HB run at the same amplitude gives 0.119966 V and 0.711748 mV: HD2 = 0.5933%. The two agree to 0.2%, and the Volterra result cost three 4×4 linear solves. It also predicts the DC shift: −0.5365 mV, against −0.5346 mV from HB.

Volterra fails as soon as a device leaves its smooth region, and it cannot be applied *at* a region boundary of the SQL model, where the second derivative jumps.

## 5. How formulations differ

| Formulation | HB |
|---|---|
| f/q MNA | native: exactly the form $f + \dot q$ |
| Plain MNA with companion-only models | not possible without $q$; needs the split |
| NA, tableau, loop | possible in principle with the same split; "piecewise HB" keeps only the nonlinear ports as unknowns |
| Acausal, state-space, WDF, pH | not available as a packaged analysis; a periodic boundary-value solver on the reduced ODE is the nearest equivalent |

## 6. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| Steady state directly, however long the transients | Many harmonics for sharp waveforms; convergence is slow and non-monotonic |
| Spectral accuracy for smooth nonlinearities | The Jacobian is dense in the harmonic dimension |
| Frequency-defined elements (measured S-parameters, lossy lines) are exact | Needs a good starting point; Newton may fail at high drive without source stepping |
| Multi-tone extensions for mixers and intermodulation | Autonomous circuits (oscillators) need the frequency as an extra unknown |
| Volterra limit gives distortion from linear solves only | Volterra needs high-order model derivatives; many models do not supply them |

## 7. Complexity

$N$ circuit unknowns, $S = 2K + 1$ samples, total unknowns $NS$.

**CPU.**

| Approach | Time per Newton iteration | Memory |
|---|---|---|
| Direct, dense blocks | every circuit nonzero becomes an $S\times S$ block: factorisation about $S^3 \times$ the DC flop count | $O(z_{LU}\,S^2)$ |
| Matrix-free GMRES | each Krylov iteration: device data reused, FFTs $O(NS\log S)$, plus a preconditioner solve | $O(NS \times$ Krylov vectors$)$ |
| Block-diagonal preconditioner | $S$ independent solves with $G_{avg} + jk\omega C_{avg}$: $S$ factorisations once per Newton step | $O(S\,z_{LU})$ |
| Device evaluation | $O(mS)$ | $O(mS)$ |

Here: $K$ = 8 gives 68 unknowns and a 68×68 dense Jacobian. For a 10⁴-node circuit with 50 harmonics, direct factorisation is out of reach and the matrix-free approach is the only option; Xyce offers only Krylov solvers with matrix-free preconditioning for HB.

Volterra: three sparse complex factorisations, $O(\text{LU})$ each.

**GPU.** HB is one of the better fits:

- device evaluation over all devices × all samples is one large data-parallel job;
- the forward and inverse transforms are batched FFTs;
- the preconditioner's $S$ block solves share one pattern and run as a batch;
- building the Jacobian is the costliest step and parallelises well. One published GPU implementation reports about a 3× speed-up from parallelising Jacobian construction.

Memory is the limit: Krylov vectors of length $NS$ and the stored $g_n$, $c_n$ for all devices and samples must fit on the device.

## 8. Where to see it

Xyce `.HB` (single- and multi-tone; Krylov only); VACASK multitone HB on OSDI models (OSDI 0.4 added calls for building HB Jacobians); Qucsator HB (maturity uncertain). ngspice `.disto` is a Volterra analysis and supports only some device types.

Primary references: Nakhla & Vlach, "A piecewise harmonic balance technique for determination of periodic response of nonlinear systems," *IEEE Trans. Circuits and Systems* 23(2):85–91, 1976; Kundert, White & Sangiovanni-Vincentelli, *Steady-State Methods for Simulating Analog and Microwave Circuits*, Kluwer, 1990; Roychowdhury, "SPICE3 distortion analysis," UC Berkeley Memorandum UCB/ERL M89/48, 1989; Li & Pileggi, "Efficient per-nonlinearity distortion analysis for analog and RF circuits," *IEEE Trans. CAD* 22(10):1297–1309, 2003.
