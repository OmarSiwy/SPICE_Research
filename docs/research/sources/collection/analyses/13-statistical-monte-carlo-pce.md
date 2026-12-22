# A13 · Statistical analyses: Monte Carlo, sensitivity-based mismatch, polynomial chaos

**What they compute.** How manufacturing variation in device parameters spreads into variation of a circuit output: its mean, standard deviation and distribution.

> **Requirements.** Any analysis can be wrapped in Monte Carlo; the only requirement is that parameters can be changed between runs. Sensitivity-based mismatch ("DC match") needs R2 with respect to parameters and one adjoint solve (R5). Polynomial chaos needs the output to depend *smoothly* on the parameters; its intrusive form needs the residual to be evaluable on an enlarged "stochastic" state, which favours the f/q interface.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md). Output of interest: the DC output voltage $v_o$ (nominal 2.863973 V).

**Assumed variations** (independent, normal):

| Parameter | Standard deviation |
|---|---|
| $V_{th}$ | 10 mV |
| $K$ | 2% |
| $\beta_F$ | 10 (10%) |
| $R_D$, $R_E$, $R_L$ | 1% each |

## 1. Sensitivity-based estimate (DC match)

**Algorithm.** Treat each variation as a small disturbance. To first order the output variance is

$$\sigma_{out}^2 = \sum_p\Big(\frac{\partial v_o}{\partial p}\,\sigma_p\Big)^2$$

The sensitivities come from one adjoint solve (A05 §3). This is noise analysis with "mismatch sources" in place of noise sources.

**Walk-through.**

| Parameter | $\partial v_o/\partial p$ | $\sigma_p$ | contribution |
|---|---|---|---|
| $V_{th}$ | 4.104518 V/V | 0.01 V | 41.045 mV |
| $K$ | −513.0647 V/(A/V²) | 4e-5 A/V² | 20.523 mV |
| $\beta_F$ | 1.961214e-3 V | 10 | 19.612 mV |
| $R_D$ | −3.061120e-4 V/Ω | 40 Ω | 12.244 mV |
| $R_L$ | 1.376766e-4 V/Ω | 10 Ω | 1.377 mV |
| $R_E$ | 1.115177e-4 V/Ω | 10 Ω | 1.115 mV |

$$\sigma_{out} = \sqrt{41.045^2 + 20.523^2 + 19.612^2 + 12.244^2 + 1.377^2 + 1.115^2} = 51.42\text{ mV}$$

Cost: the operating point plus one extra solve. It also ranks the culprits: the threshold voltage alone accounts for 64% of the variance.

## 2. Monte Carlo

**Algorithm.** Draw a random set of parameters, solve, record; repeat $M$ times. The statistical error of an estimated standard deviation is about $\sigma/\sqrt{2M}$.

**Walk-through.** Each sample is a DC solve started from the nominal point (3–4 Newton iterations).

| Samples | mean (V) | standard deviation (mV) |
|---|---|---|
| 100 | 2.85048 | 49.14 |
| 1,000 | 2.86178 | 53.14 |
| 20,000 | 2.86134 | 51.74 ± 0.26 |

- The 20,000-sample result agrees with the sensitivity estimate (51.42 mV) within about one standard error.
- Monte Carlo sees two things the linear estimate cannot: the **mean shifts** by −2.6 mV from nominal, and the distribution is slightly **skewed** (−0.11). Both come from curvature, mainly the $1/\beta_F$ dependence.
- With 100 samples the estimate is good to only ±3.7 mV. Convergence is slow: ten times more accuracy needs a hundred times more samples.

## 3. Polynomial chaos expansion (PCE)

**Idea.** Write the output as a polynomial in standardised random variables $\xi$, using polynomials that are orthogonal for the assumed distribution (Hermite polynomials for normal variables):

$$v_o(\xi) \approx c_0 + c_1\xi + c_2(\xi^2 - 1) + \dots$$

Then mean $= c_0$ and variance $= c_1^2 + 2c_2^2 + \dots$, read directly from the coefficients.

**Non-intrusive version (stochastic collocation).** Evaluate the circuit at a few chosen parameter values and compute the coefficients by quadrature. For one normal variable, three-point Gauss–Hermite quadrature uses nodes $\xi = -\sqrt3, 0, +\sqrt3$ with weights $\tfrac16, \tfrac23, \tfrac16$.

### Walk-through: one variable ($V_{th}$)

Three DC solves at $V_{th} = 0.5 + 0.01\xi$:

| $\xi$ | $V_{th}$ (V) | $v_o$ (V) |
|---|---|---|
| $-\sqrt3$ | 0.482679 | 2.7918826 |
| 0 | 0.500000 | 2.8639734 |
| $+\sqrt3$ | 0.517321 | 2.9340528 |

- $c_0 = \tfrac16(2.7918826) + \tfrac23(2.8639734) + \tfrac16(2.9340528) = 2.863638$
- $c_1 = \tfrac16\sqrt3\,(2.9340528 - 2.7918826) = 0.041041$
- $c_2 = \tfrac12\big[\tfrac16(2)(2.7918826) + \tfrac23(-1)(2.8639734) + \tfrac16(2)(2.9340528)\big] = -3.352\text{e-4}$

Mean 2.863638 V; standard deviation $\sqrt{0.041041^2 + 2(3.352\text{e-4})^2} = 41.04$ mV. Three solves give the mean shift (−0.34 mV) and the linear estimate's 41.045 mV at once.

### Walk-through: two variables ($V_{th}$ and $\beta_F$)

A 3×3 grid of nine DC solves:

| $v_o$ (V) | $\beta_F = 82.68$ | $\beta_F = 100$ | $\beta_F = 117.32$ |
|---|---|---|---|
| $V_{th} = 0.48268$ | 2.7526120 | 2.7918826 | 2.8203430 |
| $V_{th} = 0.50000$ | 2.8235548 | 2.8639734 | 2.8932682 |
| $V_{th} = 0.51732$ | 2.8925121 | 2.9340528 | 2.9641631 |

Coefficients of the six basis polynomials of total degree ≤ 2:

| Basis | $1$ | $\xi_a$ | $\xi_b$ | $(\xi_a^2-1)$ | $(\xi_b^2-1)$ | $\xi_a\xi_b$ |
|---|---|---|---|---|---|---|
| Coefficient | 2.861784 | 0.041011 | 0.020122 | −3.350e-4 | −1.8538e-3 | 3.267e-4 |

Mean 2.861784 V; standard deviation $\sqrt{0.041011^2 + 0.020122^2 + 2(3.350\text{e-4})^2 + 2(1.8538\text{e-3})^2 + (3.267\text{e-4})^2} = 45.76$ mV.

A 20,000-sample Monte Carlo on the same two variables gives mean 2.861728 V and 46.04 ± 0.23 mV. Nine solves matched twenty thousand to within about one standard error of the latter. The coefficient table also shows *where* the nonlinearity is: the $\beta_F$ curvature term is five times the $V_{th}$ one.

**Intrusive versions.** Instead of sampling, substitute the expansion into the circuit equations and solve one large coupled system for all coefficients at once (stochastic Galerkin, or the "stochastic testing" collocation variant of Zhang and co-authors, who report speed-ups of hundreds to thousands over Monte Carlo on their test circuits). These need access to the simulator's residual and Jacobian.

**The limit.** The number of basis terms for $d$ variables at degree $p$ is $\binom{d+p}{p}$; a tensor grid needs $3^d$ solves at three points per variable. Six variables: 729 solves. Sixty variables: hopeless without sparse grids or other structure. And if the output is not smooth in a parameter (a comparator flipping, a region boundary), the polynomial fit is poor however many terms are used.

## 4. Comparison

| | Sensitivity (DC match) | Monte Carlo | Polynomial chaos |
|---|---|---|---|
| Solves for this example | 1 + 1 adjoint | 20,000 | 9 (two variables), 729 (six variables, tensor grid) |
| Captures nonlinearity | no | yes | yes, if smooth |
| Many parameters | excellent | unaffected | poor (curse of dimensionality) |
| Tails, yield | no | yes, slowly | limited |
| Works with any analysis | where an adjoint exists | yes | yes (non-intrusive) |

## 5. How formulations differ

| Formulation | Monte Carlo | Sensitivity-based | Intrusive PCE |
|---|---|---|---|
| NA, MNA, f/q, tableau | yes | native | f/q residual interface makes it practical |
| Acausal | yes; ensemble solvers | automatic differentiation | possible symbolically |
| State-space, WDF, pH | yes: re-run with new parameters (recompute matrices if a linear element varies) | only through automatic differentiation | not practical |

## 6. Strengths and weaknesses

| Method | Strengths | Weaknesses |
|---|---|---|
| Monte Carlo | No assumptions; any analysis; any distribution; handles discontinuities | Error falls only as $1/\sqrt M$; rare events need special sampling |
| Sensitivity | Nearly free; ranks contributors | Linear and small-variation only; no mean shift, no skew |
| PCE | Few solves for few variables; gives a formula for the output | Exponential growth with the number of variables; needs smoothness |

## 7. Complexity

$M$ samples, $P$ random parameters, degree $p$.

**CPU.**

| Method | Time | Memory |
|---|---|---|
| Monte Carlo | $M \times$ (cost of the wrapped analysis); samples are independent | one run's worth, plus $M$ results |
| Sensitivity | one analysis + one adjoint solve + $O(P)$ | as one analysis |
| PCE, tensor collocation | $(p+1)^P \times$ analysis cost | results at all nodes |
| PCE, sparse grid / regression | roughly a few times $\binom{P+p}{p}$ solves | same |
| PCE, intrusive Galerkin | one solve of a system $\binom{P+p}{p}$ times larger; coupling makes it much more than that many times the work | $\binom{P+p}{p}\times$ |

**GPU.** This is where a GPU is most clearly useful in circuit simulation.

- All $M$ samples share one topology and therefore one sparsity pattern and one symbolic factorisation.
- Device evaluation runs over devices × samples in one kernel.
- Numeric factorisation and solves run as a *batch* over samples: wall time about $M \times \text{LU}/p$.
- Samples that converge early drop out; the rest continue (masking).
- Memory, $M \times z_{LU}$ values, sets the batch size.

A research simulator aimed at exactly this exists (TinySPICE: massively parallel simulation of many small circuits, such as cells and memories, on a GPU); its author argued at the time that general-purpose single-circuit simulation on a GPU remained impractical by comparison. Xyce's *embedded sampling* applies the same idea on CPUs: all samples are propagated together through the inner solver.

## 8. Where to see it

ngspice (Monte Carlo through scripting with random-number functions); Xyce (`.SAMPLING`, `.EMBEDDEDSAMPLING`, and three polynomial-chaos variants: regression, non-intrusive spectral projection, intrusive); Cadnip.jl (differentiable MNA for gradient-based studies).

Primary references: Pelgrom, Duinmaijer & Welbers, "Matching properties of MOS transistors," *IEEE J. Solid-State Circuits* 24(5):1433–1440, 1989; Zhang, El-Moselhy, Elfadel & Daniel, "Stochastic testing method for transistor-level uncertainty quantification based on generalized polynomial chaos," *IEEE Trans. CAD* 32(10):1533–1545, 2013; Xyce Users' Guide (sampling and PCE chapters).
