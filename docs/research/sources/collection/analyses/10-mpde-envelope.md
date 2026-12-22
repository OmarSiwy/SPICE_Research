# A10 · Multi-time (MPDE) and envelope analysis

**What it computes.** The response of a circuit carrying a fast carrier with a slowly varying envelope, without resolving every carrier cycle over the whole envelope duration.

> **Requirements.** R1 and R2 (the f/q form, evaluated on a grid of fast-time samples). A periodic-steady-state engine for the fast axis (harmonic balance or shooting) and an ordinary integrator for the slow axis. Signals must really have two well-separated time scales.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

## 1. The idea

A waveform such as $A(t)\cos(\omega_2t)$ depends on time in two ways: slowly through $A$ and quickly through the cosine. Give each its own time variable:

$$x(t)\ \longrightarrow\ \hat x(t_1, t_2),\qquad x(t) = \hat x(t, t)$$

with $\hat x$ periodic in the fast variable $t_2$. The circuit equation becomes the **multi-time partial differential equation** (Roychowdhury):

$$\frac{\partial q(\hat x)}{\partial t_1} + \frac{\partial q(\hat x)}{\partial t_2} + f(\hat x) = \hat b(t_1, t_2)$$

Any solution of this, read along the diagonal $t_1 = t_2 = t$, solves the original circuit. The gain: $\hat x$ is smooth in $t_1$, so the slow axis needs few points, and it is periodic in $t_2$, so the fast axis needs only one period.

**Envelope-following discretisation.**

- Fast axis $t_2$: $S$ samples over one carrier period, derivative by harmonic balance (the matrix $D$ of A07).
- Slow axis $t_1$: an ordinary integration formula with large steps $H_1$.

Each slow step solves one harmonic-balance-sized problem with one extra term. With the trapezoidal rule in $t_1$:

$$\frac{2\big(q(X^m) - q(X^{m-1})\big)}{H_1} - \dot Q^{m-1} + D\,q(X^m) + f(X^m) = \hat b(t_1^m, \cdot)$$

where $X^m$ holds all unknowns at all fast samples at slow time $m$. Drop the first two terms and it is plain harmonic balance.

## 2. Walk-through

**Stimulus.** $u(t) = 1 + A(t)\cos(2\pi\cdot 1\text{ MHz}\cdot t)$ with $A(t) = 0.3\,(1 - e^{-t/50\,\mu s})$: a 1 MHz carrier that switches on over about 100 µs.

**What should happen, by reasoning.** The 1 MHz carrier is far above the 14 kHz filter and barely reaches the output. But the MOSFET's square law rectifies: a term $\tfrac K2\cdot\tfrac{A^2}{2}(1 + \lambda v_d)$ is added to the *average* drain current. At full amplitude that is $10^{-3}\cdot 0.045\cdot 1.18 = 0.053$ mA, pulling $v_d$ and hence $v_o$ down by roughly 0.15 V (the quasi-static value computed below is 0.149 V). As the envelope rises, the output's average slides down and the LC filter rings. The circuit is behaving as an amplitude detector.

**Setup.** $K$ = 3 harmonics on the fast axis ($S$ = 7 samples), so $4\times7 = 28$ unknowns per slow step. $H_1$ = 5 µs. 40 slow steps cover 200 µs.

**Results.** The "average" column is the DC Fourier coefficient of $\hat v_o$ along the fast axis. "Brute force" is an ordinary trapezoidal transient with 100 steps per carrier cycle, averaged over the carrier cycle centred on that time.

| $t_1$ (µs) | $A$ | MPDE: average $v_o$ (V) | brute force (V) | MPDE: carrier at $v_d$ (V) | brute force (V) |
|---|---|---|---|---|---|
| 10 | 0.0544 | 2.863554 | 2.863690 | 0.23536 | 0.23514 |
| 25 | 0.1180 | 2.856157 | 2.856266 | 0.50953 | 0.50942 |
| 50 | 0.1896 | 2.816293 | 2.816051 | 0.81435 | 0.81428 |
| 100 | 0.2594 | 2.756308 | 2.756346 | 1.10513 | 1.10513 |
| 150 | 0.2851 | 2.730251 | 2.730294 | 1.21024 | 1.21025 |
| 195 | 0.2939 | 2.721240 | 2.721222 | 1.24627 | 1.24628 |

Agreement is within 0.25 mV on the slow average and within 0.1% on the carrier amplitude. The 1 MHz ripple in $i_L$ is 198 µA at the end; at the output it is far below a millivolt, as expected.

**The envelope has dynamics.** A quasi-static estimate (plain harmonic balance at each amplitude, ignoring $\partial q/\partial t_1$) gives 2.7146 V for $A = 0.3$. At 195 µs the true average is 2.7212 V and still settling. The $\partial/\partial t_1$ term carries the filter's ringing; without it the method could not follow the transient.

**Work compared.**

| | time points | unknowns per solve | Newton iterations |
|---|---|---|---|
| Brute-force transient | 20,000 | 4 | 75,562 |
| MPDE envelope | 40 | 28 | 142 |

The multi-time run did about 1/500 of the Newton iterations, each on a system 7 times larger. The advantage grows in direct proportion to the ratio of carrier frequency to envelope bandwidth: at a 100 MHz carrier the brute-force count would be 100 times higher and the MPDE count unchanged.

## 3. Variants

| Variant | Fast axis | Slow axis | Use |
|---|---|---|---|
| Envelope transient | harmonic balance | time stepping | modulated RF signals (shown here) |
| Time-domain envelope | shooting or finite differences | time stepping | switching carriers with sharp edges |
| Quasi-periodic steady state | periodic | periodic | two-tone mixers, intermodulation |
| Warped MPDE (WaMPDE) | periodic in a *warped* time | time stepping, with the local frequency as an extra unknown | oscillators whose frequency changes, e.g. a VCO being tuned |

## 4. How formulations differ

| Formulation | Multi-time analysis |
|---|---|
| f/q MNA | native: the method is built on $q$ and $f$ sampled along the fast axis |
| Plain MNA with companion-only models | not possible without $q$ |
| Everything else | not available as a packaged analysis; the idea could be applied to any ODE with a periodic boundary-value solver |

## 5. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| Cost independent of the carrier frequency | Needs genuinely separated time scales; with comparable scales nothing is gained |
| Follows true envelope transients, not just steady state | Each slow step is a full periodic-steady-state solve |
| Inherits HB's accuracy for smooth carriers | Inherits HB's trouble with sharp waveforms (use a time-domain fast axis instead) |
| | Oscillators need the warped form with an unknown frequency |

## 6. Complexity

$N$ circuit unknowns, $S$ fast samples, $T_1$ slow steps.

**CPU.**

| Item | Cost |
|---|---|
| Unknowns per slow step | $NS$ |
| Time | $T_1 \times I \times$ (one HB Newton iteration, see A07) |
| Compared with transient | transient: $T_s \times I \times \text{LU}$ with $T_s \propto f_{carrier}\times$ duration. MPDE: $T_1 \propto$ envelope bandwidth × duration |
| Memory | one HB-sized problem at a time: $O(NS \times$ Krylov vectors$)$ or $O(z_{LU}S^2)$ direct |

**GPU.** Each slow step is a harmonic-balance solve and parallelises the same way: device evaluation over devices × fast samples, batched transforms, batched preconditioner blocks. The slow axis remains sequential. For fully periodic (quasi-periodic steady state) problems both axes are solved at once, giving a two-dimensional FFT structure that suits a GPU well, with memory as the limit.

## 7. Where to see it

Xyce exposes an MPDE analysis with options for the number of fast-time points and the differencing order. Commercial: envelope analyses in RF simulators.

Primary references: Roychowdhury, "Analyzing circuits with widely separated time scales using numerical PDE methods," *IEEE Trans. Circuits and Systems I* 48(5):578–594, 2001; Ngoya & Larchevèque, "Envelope transient analysis: a new method for the transient and steady state analysis of microwave communication circuits and systems," *IEEE MTT-S Int. Microwave Symp.* 1996, pp. 1365–1368; Narayan & Roychowdhury, "Analyzing oscillators using multitime PDEs," *IEEE Trans. Circuits and Systems I* 50(7):894 ff., 2003.
