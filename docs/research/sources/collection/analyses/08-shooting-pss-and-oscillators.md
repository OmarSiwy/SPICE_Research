# A08 · Shooting, periodic steady state, and oscillator phase noise

**What it computes.** The periodic steady state (PSS) in the time domain: find the initial state from which one period of transient analysis returns to the same state. For an oscillator the period itself is unknown. From the oscillator's steady state follows its phase-noise spectrum.

> **Requirements.** An accurate, repeatable transient integrator (R1, R2, R4). The sensitivity of the end state to the start state, which needs the step Jacobians stored along the period (R8). For large circuits a matrix-free solver (R9). Oscillators add one unknown (the period) and a phase condition. Phase noise adds R5 (an adjoint, backward-in-time solve) and R7 (noise sources along the orbit).

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

## 1. The algorithm

Let $\Phi_T(s)$ be "integrate the circuit for one period $T$ starting from state $s$". The steady state satisfies

$$\Phi_T(s) - s = 0$$

Newton on this equation (**shooting-Newton**):

$$(M - I)\,\Delta s = -\big(\Phi_T(s) - s\big),\qquad M = \frac{\partial\Phi_T}{\partial s}$$

$M$ is the **monodromy matrix**. Its eigenvalues are the **Floquet multipliers**: how much a small disturbance grows or shrinks over one period. All inside the unit circle means a stable steady state.

**Computing $M$.** Differentiate each time step. For backward Euler, $(C_n/h + G_n)\,\delta x_n = (C_{n-1}/h)\,\delta x_{n-1}$, so $M$ is the product of these step maps. The factorisations are those already computed during the transient.

**Only the true states are shot.** Algebraic variables are recomputed from the states at the start of the period. Here $s = [v_o, i_L]$.

## 2. Walk-through: the driven circuit

Input $u = 1 + 0.1\cos(2\pi\cdot 10\text{ kHz}\cdot t)$, $T$ = 100 µs, trapezoidal rule with 100 steps per period. Start from the DC operating point.

| it | $s$ at start: $v_o$ (V), $i_L$ (mA) | after one period | mismatch |
|---|---|---|---|
| 0 | 2.8639734, 2.8639734 | 2.4250302, −1.1914099 | −0.439 V, −4.06 mA |
| 1 | 2.4141971, −0.8633307 | 2.4163407, −0.8538202 | 2.1e-3 V, 9.5e-3 mA |
| 2 | 2.4163396, −0.8550654 | 2.4163396, −0.8550654 | 3.0e-8 V, 3.1e-8 mA |
| 3 | converged | | 1e-15 |

**Iteration 0 by hand.** The monodromy matrix from the sensitivity recursion:

$$M = \begin{bmatrix}-0.0071888 & 3.7738890\\ -3.98128\text{e-4} & -0.0399781\end{bmatrix}$$

Solve $(M - I)\Delta s = -R$ with $R = (-0.4389432,\ -4.0553833\text{e-3})$:

- $\det(M - I) = (-1.0071888)(-1.0399781) - (3.7738890)(-3.98128\text{e-4}) = 1.0489568$
- $\Delta s_1 = \big[0.4389432\cdot(-1.0399781) - 3.7738890\cdot 4.0553833\text{e-3}\big]/1.0489568 = -0.4497763$ V
- $\Delta s_2 = \big[(-1.0071888)(4.0553833\text{e-3}) + 3.98128\text{e-4}\cdot 0.4389432\big]/1.0489568 = -3.727304$ mA

New start: $(2.8639734 - 0.4497763,\ 2.8639734 - 3.727304) = (2.4141971\text{ V},\ -0.8633306\text{ mA})$. ✓

**Floquet multipliers:** $-0.0236 \pm j0.0351$ at this first iterate (magnitude 0.042), and magnitude 0.045 at the converged orbit. A disturbance shrinks by a factor of about 22 per period. The small-signal poles of A04 predict $e^{-29137\cdot 100\,\mu s} = 0.054$; the difference comes from the large-signal trajectory.

**Result.** $v_o$: mean 2.852540 V, fundamental 0.591537 V, second harmonic 16.121 mV. Harmonic balance (A07) gives 2.852530, 0.591432, 16.162: the 0.02% difference is the trapezoidal discretisation at 100 steps per period.

**Is shooting worth it here?** A plain transient also loses a factor of 22 per period, so five periods reach $10^{-7}$. Shooting needed three periods plus sensitivities: no gain. The gain comes with high-$Q$ circuits, where multipliers sit near 1 and transients last thousands of periods, while shooting still converges in a handful of iterations.

## 3. Oscillators: unknown period and a phase condition

**The LC oscillator.** L = 1 mH, C = 100 nF (linear), loss conductance $G$ = 1 mS, and an active device $i_a(v) = -g_a v + g_3v^3$ with $g_a$ = 2 mS, $g_3$ = 1.3333 mS/V². This is a Van der Pol oscillator; the cubic law approximates a cross-coupled transistor pair.

$$C\,\dot v = -i_L - (G - g_a)v - g_3v^3,\qquad L\,\dot i_L = v$$

Quick estimate: oscillation settles where the average conductance is zero, $-(g_a - G) + \tfrac34g_3A^2 = 0$, so $A = 1.000$ V. Frequency near $1/(2\pi\sqrt{LC}) = 15915.49$ Hz.

**Two new difficulties.**

1. There is no source to fix the period: $T$ is an unknown.
2. Any time-shift of a solution is also a solution, so the start state is not unique. A **phase condition** pins it down. Here: $i_L(0) = 0$.

**Unknowns** $(v_0, T)$. **Equations:** after integrating for time $T$ from $(v_0, 0)$: $v(T) - v_0 = 0$ and $i_L(T) = 0$. The Newton matrix needs the end state's derivative with respect to $v_0$ (first column of the monodromy matrix $\Phi$) and with respect to $T$ (the state's time derivative at the end):

$$J = \begin{bmatrix}\Phi_{11} - 1 & \dot v(T)\\ \Phi_{21} & \dot i_L(T)\end{bmatrix}$$

**Iteration 0 by hand.** Guess $v_0$ = 0.8 V, $T$ = 62.83185 µs. Integration gives $x(T) = (0.87695964\text{ V},\ -0.04688611\text{ mA})$, so the mismatch is $R = (0.07695964,\ -4.688611\text{e-5})$.

$$\Phi(T) = \begin{bmatrix}0.7028705 & -0.7233551\\ 1.8639943\text{e-5} & 1.0961722\end{bmatrix},\qquad \dot x(T) = (246.01728\text{ V/s},\ 876.95964\text{ A/s})$$

$$J = \begin{bmatrix}-0.2971295 & 246.01728\\ 1.8639943\text{e-5} & 876.95964\end{bmatrix}$$

Solve $J\,\delta = -R$: $\delta = (0.25905011\text{ V},\ 4.7958225\text{e-8 s})$. Check the second row: $1.8639943\text{e-5}\cdot 0.25905 + 876.95964\cdot 4.7958\text{e-8} = 4.829\text{e-6} + 4.2057\text{e-5} = 4.6886\text{e-5}$ ✓.

| it | $v_0$ (V) | $T$ (µs) | mismatch in $v$ |
|---|---|---|---|
| 0 | 0.80000000 | 62.83185307 | 7.7e-2 |
| 1 | 1.05905011 | 62.87981130 | −2.9e-2 |
| 2 | 1.00198040 | 62.87138209 | −1.2e-3 |
| 3 | 0.99950257 | 62.87111314 | −2.3e-6 |
| 4 | 0.99949764 | 62.87111272 | −9e-12 |

**Steady state:** amplitude 0.999498 V, period 62.871113 µs, frequency **15905.556 Hz**, which is 0.06% below the LC value because the nonlinearity adds harmonics (third harmonic: 12.5 mV).

**Floquet multipliers of the orbit:** 1 and 0.5331.

- The multiplier 1 always exists for an oscillator: a push *along* the orbit is a time shift and never decays. This is why oscillators have phase noise.
- The multiplier 0.5331 says amplitude disturbances halve each cycle. Theory for weak nonlinearity predicts $e^{-2\pi\varepsilon} = 0.5335$ with $\varepsilon = (g_a - G)\sqrt{L/C} = 0.1$.

A poor starting guess matters more than in the driven case: from $v_0$ = 0.5 V the first Newton step jumps to −6.1 V before recovering, and lands on the mirror-image solution $v_0 = -0.9995$ V.

## 4. From the orbit to phase noise

**Idea.** Noise pushes the state off the orbit. The component across the orbit decays (multiplier 0.53). The component along it stays as a permanent time shift, and these shifts accumulate as a random walk. The **perturbation projection vector** (PPV) $v_1(t)$ says how much time shift a unit disturbance of each state causes, at each instant of the cycle.

**Computing the PPV.**

1. Take the left eigenvector of the monodromy matrix for multiplier 1.
2. Normalise it so that $v_1^T\dot x = 1$ (a disturbance equal to one second of motion along the orbit shifts time by one second).
3. Propagate it around the cycle with the adjoint equation, i.e. backwards through the stored step Jacobians.

Result at $t = 0$: $v_1 = (1.668435\text{e-7 s/V},\ 1.0010565\text{e-3 s/A})$. Check: $\dot x(0) = (-3318.27,\ 999.4976)$, and $1.668\text{e-7}\cdot(-3318.27) + 1.0010565\text{e-3}\cdot 999.4976 = -0.000554 + 1.000554 = 1.0000$ ✓. The product $v_1^T\dot x$ stays at 1.000000 around the whole orbit.

The voltage component, scaled as the dimensionless **impulse sensitivity function** $\Gamma = \omega_0A\,v_{1,v}$:

| $t/T$ | $v$ (V) | $i_L$ (mA) | $\Gamma$ | $-\sin(2\pi t/T)$ |
|---|---|---|---|---|
| 0.000 | +0.99950 | 0.000 | +0.017 | 0.000 |
| 0.125 | +0.70166 | +7.017 | −0.748 | −0.707 |
| 0.250 | +0.01666 | +10.007 | −1.000 | −1.000 |
| 0.375 | −0.71346 | +7.134 | −0.665 | −0.707 |
| 0.500 | −0.99950 | 0.000 | −0.017 | 0.000 |
| 0.750 | −0.01666 | −10.007 | +1.000 | +1.000 |

Charge injected at the voltage *peaks* barely shifts the phase; charge injected at the *zero crossings* shifts it most. The exact $\Gamma$ follows the textbook $-\sin$ shape with small distortions due to the nonlinearity.

**Phase diffusion constant.** With the thermal noise of the loss conductance as the only source (two-sided current density $2kTG$, entering the voltage equation as $B = \sqrt{2kTG}/C = 2.87818\times10^{-5}$ V/s/√Hz):

$$c = \frac1T\int_0^T\big(v_{1,v}(t)\,B\big)^2dt = 4.156\times10^{-20}\ \text{s}$$

Hand check for a nearly sinusoidal oscillator: $c \approx kTG/(C^2A^2\omega_0^2) = 4.151\times10^{-20}$ s. Agreement to 0.1%.

**Spectrum** (Demir, Mehrotra and Roychowdhury): a Lorentzian,

$$\mathcal L(f_m) = 10\log_{10}\frac{f_0^2\,c}{\pi^2f_0^4c^2 + f_m^2}$$

| offset $f_m$ | $\mathcal L$ (dBc/Hz) |
|---|---|
| 100 Hz | −149.78 |
| 1 kHz | −169.78 |
| 10 kHz | −189.78 |

The −20 dB/decade slope is the random walk of phase. The corner $\pi f_0^2c = 3\times10^{-11}$ Hz is far below any offset of interest, so $\mathcal L \approx f_0^2c/f_m^2$. The same value follows from Leeson's formula with $Q = \omega_0C/G = 10$ and signal power $A^2G/2$. Only one noise source was included; a real active device adds its own.

## 5. How formulations differ

| Formulation | Shooting / PSS | Phase noise |
|---|---|---|
| f/q MNA | native; shoots on the differential variables | native with adjoint and noise definitions |
| Plain MNA | works with any consistent integrator | needs $C(t)$, so effectively needs the f/q split |
| Acausal | a boundary-value solver on the reduced ODE; not packaged | not available |
| State-space, WDF, pH | by running to steady state, or by automatic differentiation of the recursion | not available |

## 6. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| Handles strong nonlinearity and switching as well as transient does | Distributed, frequency-defined elements are awkward in the time domain |
| Few Newton iterations even when transients last thousands of cycles | Each iteration costs a full period plus sensitivities |
| Floquet multipliers and the PPV come out of the same data | High-$Q$ circuits need many steps per period |
| PPV phase noise is correct at all offsets, including close to the carrier | Oscillators need a good initial guess of amplitude and period |

A caution on tools: ngspice's PSS is labelled experimental and covers only the autonomous (oscillator) case. A QUCS-based research code (Djurhuus and Krozer, 2025–2026 preprints) implements oscillator PSS and Floquet-based phase noise and reports agreement with a commercial simulator; its strongest claims are the authors' own.

## 7. Complexity

$N_s$ states, $T_p$ time steps per period, $I_{sh}$ shooting iterations (3–10).

**CPU.**

| Approach | Time per shooting iteration | Memory |
|---|---|---|
| Direct | one transient period, plus $N_s$ sensitivity vectors carried through every step: $O(T_p\,N_s\,z_{LU})$; then a dense $N_s\times N_s$ solve, $O(N_s^3)$ | $O(N_s^2)$ for $M$ |
| Matrix-free GMRES | one transient period; each Krylov iteration re-sweeps the stored factors once: $O(T_p\,z_{LU})$ per product | $O(T_p\,z_{LU})$: all factors of the period are stored |
| PPV / phase noise | one eigenvector plus one backward sweep: $O(T_p\,z_{LU})$ | same stored factors |

Here: $N_s$ = 2, $T_p$ = 100, so the direct method is trivial. Telichevesky, Kundert and White's matrix-free method reduced the cost of a shooting iteration to roughly that of ordinary transient analysis for large circuits.

**GPU.** Time stepping is sequential, so one period cannot be parallelised across steps. What can be parallelised: the $N_s$ sensitivity right-hand sides at each step (a batch of triangular solves), device evaluation within each step, and the Krylov products of the matrix-free method when several are needed. One research solver built on a GPU-accelerated periodic Arnoldi scheme reports up to 8× over an implicit GMRES baseline. *Multiple shooting* (splitting the period into segments integrated independently) restores parallelism in time at the cost of a larger Newton system.

## 8. Where to see it

Xyce (HB rather than shooting for PSS); ngspice `pss` (experimental, autonomous only); QUCS-COPEN (research); commercial: SpectreRF.

Primary references: Aprille & Trick, "Steady-state analysis of nonlinear circuits with periodic inputs," *Proc. IEEE* 60(1):108–114, 1972; Telichevesky, Kundert & White, "Efficient steady-state analysis based on matrix-free Krylov-subspace methods," *Proc. DAC* 1995, pp. 480–484; Demir, Mehrotra & Roychowdhury, "Phase noise in oscillators: a unifying theory and numerical methods for characterization," *IEEE Trans. Circuits and Systems I* 47(5):655–674, 2000; Hajimiri & Lee, "A general theory of phase noise in electrical oscillators," *IEEE J. Solid-State Circuits* 33(2):179–194, 1998; Djurhuus & Krozer, arXiv:2512.10373 and arXiv:2603.07828.
