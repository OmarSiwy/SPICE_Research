# A12 · Exponential integrators and model-order reduction

Two techniques that attack the cost of transient and AC analysis from a different side. Exponential integrators take much larger time steps by solving the *linear* part of the dynamics exactly. Model-order reduction replaces a large linear network by a small one with nearly the same terminal behaviour.

> **Requirements.** Both need the linearised pair $(G, C)$ (R1, R2). Exponential integrators need an ODE-like form (a regular $C$, or a reformulation that handles a singular one) and a way to apply $e^{hJ}$ to a vector (R9: usually Krylov, matrix-free). Model-order reduction needs ports (R11); passivity-preserving reduction needs a specific symmetric structure that linearised *active* circuits do not have.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

---

## Part 1 · Exponential integrators

### 1.1 The idea

For a linear system $\dot x = Ax + b$ the exact solution over a step is known:

$$x(t + h) = e^{hA}x(t) + h\,\varphi_1(hA)\,b,\qquad \varphi_1(Z) = Z^{-1}(e^{Z} - I)$$

No step-size error at all. For a nonlinear system $\dot x = F(x)$, linearise at the current point and apply the same formula to the linearisation. This is the **exponential Rosenbrock–Euler** method:

$$x_{n+1} = x_n + h\,\varphi_1(hJ_n)\,F(x_n),\qquad J_n = \frac{\partial F}{\partial x}\Big|_{x_n}$$

One Jacobian per step, no Newton iteration. The error comes only from how much the *nonlinearity* changes across the step, not from how fast the solution oscillates.

### 1.2 Walk-through: the reduced two-state circuit

Use the state-space form of F07/F08 with the true nonlinear capacitor: $s = [v_o, i_L]$,

$$F(s) = \begin{bmatrix}\big(i_L - v_o/R_L\big)/C(v_o)\\ \big(v_e(i_L) - v_o - R_si_L\big)/L\end{bmatrix}$$

where $v_e(i_L)$ comes from the two algebraic node equations. Input steps to 1.1 V at $t = 0$.

**At $t = 0^+$:** the algebraic nodes have jumped ($v_e$ fell by 0.465 V) but the states have not moved.

$$F(s_0) = (0,\ -464.823\text{ A/s}),\qquad J_0 = \begin{bmatrix}-7773.65 & 7.77365\text{e}6\\ -1000.00 & -50149.9\end{bmatrix}$$

Eigenvalues of $J_0$: $-28962 \pm j\,85585$ rad/s, the ringing mode.

**One step of $h$ = 20 µs** (more than a quarter of the 70 µs ringing period):

$$\varphi_1(hJ_0) = \begin{bmatrix}0.5977728 & 42.42016\\ -5.456918\text{e-3} & 0.3665292\end{bmatrix}$$

$$s_1 = s_0 + 20\text{ µs}\cdot\varphi_1(hJ_0)\,F(s_0)$$

- $v_o$: $2.863973 + 2\text{e-5}\cdot 42.42016\cdot(-464.823) = 2.863973 - 0.394357 = 2.469616$ V
- $i_L$: $2.863973\text{e-3} + 2\text{e-5}\cdot 0.3665292\cdot(-464.823) = -0.543$ mA

**Error in $v_o$ at $t$ = 40 µs** (reference 2.279282 V):

| $h$ | backward Euler | trapezoidal | exponential Rosenbrock–Euler |
|---|---|---|---|
| 2 µs | +3.1e-2 | −1.2e-3 | −7.0e-5 |
| 10 µs | +1.1e-1 | −2.6e-2 | −2.0e-3 |
| 20 µs | +1.6e-1 | −5.9e-2 | −1.1e-2 |

At every step size the exponential method is 5 to 17 times more accurate than the trapezoidal rule, with no nonlinear solve.

**Why.** Compare how each method treats the linear ringing mode over one 20 µs step. The true amplitude factor is $|e^{hp}| = 0.558$.

| Method | amplitude factor per 20 µs step |
|---|---|
| exact / exponential | 0.558 |
| backward Euler | 0.429 (over-damps) |
| trapezoidal | 0.717 (under-damps) |

### 1.3 The practical obstacles

- **$e^{hJ}$ of a large sparse matrix is dense.** It is never formed. Only its action on a vector is computed, by projecting onto a small Krylov subspace. For stiff circuits the *invert* or *rational* Krylov variants are used, and those need a linear solve with $G$ or $(C/\gamma + G)$ per Krylov vector.
- **$C$ is singular** in MNA (algebraic nodes). Either reduce to the states first, as done here, or use formulations of the exponential that work with $G^{-1}C$ instead of $C^{-1}G$.
- **Strong nonlinearity** still limits the step, through the neglected change of $J$.

### 1.4 Complexity

**CPU.** Per step: one device evaluation, one factorisation (of $G$ or a shifted matrix, reusable over many steps for linear networks), and $m_K$ Krylov vectors each costing one sparse solve: $O(\text{LU} + m_K z_{LU})$, with $m_K$ typically 10–30. Against an implicit method's $I$ Newton iterations each with a re-factorisation. The method wins when it takes far fewer steps, and on large *linear* networks (power grids), where one factorisation serves the whole run. Memory: $m_K$ vectors of length $N$.

**GPU.** The inner work is sparse matrix–vector products, triangular solves and small dense matrix exponentials. Explicit-Krylov variants (products only) parallelise well; the rational variants inherit the triangular-solve bottleneck. With a factorisation fixed for the whole run, repeated solves are the best case for a GPU triangular solver.

---

## Part 2 · Model-order reduction (MOR)

### 2.1 The idea

For the linear system $(G + sC)\,x = b\,u$, $y = l^Tx$, expand the transfer function around $s = 0$:

$$H(s) = m_0 + m_1s + m_2s^2 + \dots,\qquad m_k = l^T\big(-G^{-1}C\big)^kG^{-1}b$$

The $m_k$ are the **moments**. A reduced model is a small system whose first several moments are the same.

### 2.2 Walk-through: moments by hand

One factorisation of $G$, then repeated solves:

- $r_0 = G^{-1}b = (-4.182613,\ -4.145563,\ -4.104518,\ -4.104518\text{e-3})$, so $m_0 = -4.104518$ (the DC gain).
- $r_1 = -G^{-1}Cr_0$: third component $2.928935\text{e-5}$, so $m_1 = 2.928935\text{e-5}$ s.
- $r_2 = -G^{-1}Cr_1$: $m_2 = 2.936166\text{e-10}$ s².
- Once more: $m_3 = -5.681863\text{e-15}$ s³.

### 2.3 Asymptotic Waveform Evaluation (AWE): a Padé approximation

Find a second-order denominator $1 + b_1s + b_2s^2$ that reproduces four moments. Matching the $s^2$ and $s^3$ coefficients gives two linear equations:

$$\begin{bmatrix}m_0 & m_1\\ m_1 & m_2\end{bmatrix}\begin{bmatrix}b_2\\ b_1\end{bmatrix} = -\begin{bmatrix}m_2\\ m_3\end{bmatrix}$$

Solution: $b_1 = 7.135881\text{e-6}$ s, $b_2 = 1.224558\text{e-10}$ s². Numerator: $a_0 = m_0 = -4.104518$, $a_1 = m_1 + b_1m_0 = 0$.

Poles: roots of $b_2s^2 + b_1s + 1$: $-29136.56 \pm j\,85541.07$ rad/s. **Exactly the poles of A04.** The circuit has only two finite poles, so a second-order Padé model is exact. Check against A04's closed form: $b_1 = a_1/a_0 = 7.496239\text{e-6}/1.050499$ and $b_2 = a_2/a_0$ ✓.

For large circuits AWE breaks down beyond roughly eight poles, because high moments are dominated by the slowest pole and lose all other information in rounding.

### 2.4 Projection methods (PVL, PRIMA)

Instead of computing moments explicitly, build an orthonormal basis $V$ of the Krylov space $\{r_0, r_1, \dots\}$ and project:

$$\hat G = W^TGV,\quad \hat C = W^TCV,\quad \hat b = W^Tb,\quad \hat l = V^Tl$$

| Variant | $W$ | Moments matched with $q$ vectors | Result on this circuit |
|---|---|---|---|
| One-sided, $q$ = 2 ($W = V$) | $V$ | $q$ = 2 | **poor**: poles at $-1230 \pm j\,5577$ rad/s; gain at 1 kHz 8.61 instead of 4.12 |
| One-sided, $q$ = 3 | $V$ | 3 | exact: the Krylov space has become invariant |
| Two-sided, $q$ = 2 | Krylov space of $G^{-T}C^T$ started from $G^{-T}l$ | $2q$ = 4 | exact |

| $f$ | full $\lvert H\rvert$ | one-sided $q$ = 2 | one-sided $q$ = 3 | two-sided $q$ = 2 |
|---|---|---|---|---|
| 1 kHz | 4.12028 | 8.61285 | 4.12028 | 4.12028 |
| 10 kHz | 6.00070 | 0.15049 | 6.00070 | 6.00070 |
| 20 kHz | 3.17049 | 0.07336 | 3.17049 | 3.17049 |
| 100 kHz | 0.08631 | 0.01455 | 0.08631 | 0.08631 |

**The lesson of the failing row.** The one-sided projection ($W = V$) is the congruence transform used by PRIMA. For *passive RLC* networks written so that $C = C^T \succeq 0$ and $G + G^T \succeq 0$, it guarantees a stable, passive reduced model. Here $G$ contains a transistor: the symmetric part of $G$ has an eigenvalue of $-0.0446$, so the structure is absent, the guarantee is void, and a low-order projection is simply bad. Charge-based transistor models with non-symmetric $C$ break the structure in the same way. In practice, reduce the *passive interconnect* and leave the active devices alone.

### 2.5 Other reduction methods in one line each

- **Balanced truncation:** discards states that are both hard to reach and hard to observe; has an error bound; costs $O(N^3)$.
- **Trajectory piecewise-linear (TPWL):** a weighted set of linearisations along a training trajectory, each reduced by projection; for nonlinear blocks.
- **Vector fitting:** fits a rational function to *sampled* frequency data (measured S-parameters), followed by passivity enforcement.

### 2.6 Complexity

**CPU.**

| Method | Time | Memory |
|---|---|---|
| AWE, $2q$ moments | one LU + $2q$ solves | $O(z_{LU})$ |
| Krylov projection, order $q$ | one LU + $q$ solves + orthogonalisation $O(Nq^2)$ | $O(Nq)$ for the basis |
| Using the reduced model | dense $q\times q$: $O(q^3)$ per frequency or time step | $O(q^2)$ |
| Balanced truncation | $O(N^3)$ | $O(N^2)$ |

**GPU.** Building the basis is dominated by sparse triangular solves (limited) and dense orthogonalisation (well suited). The *reduced* model is small and dense: evaluating it over many frequencies, time steps or parameter values is an ideal batched GPU workload. Balanced truncation's dense factorisations run well on a GPU but remain $O(N^3)$.

## 3. How formulations differ

| Formulation | Exponential integrators | Model-order reduction |
|---|---|---|
| f/q MNA | needs handling of singular $C$ | native: $(G, C, b, l)$ is the standard input |
| State-space | natural: already an ODE | balanced truncation on $(A, B, C)$ |
| Acausal | the reduced ODE can use exponential solvers | linearise first |
| Port-Hamiltonian | structure-preserving exponential variants exist | structure-preserving reduction keeps passivity |
| WDF, LCP | not applicable | not applicable |

## 4. Where to see it

Exponential integrators for circuits: research codes (the MATEX and "SPICE-Diego" lines of work from UC San Diego). MOR: Xyce lists model-order reduction among its analyses; general-purpose libraries exist for PRIMA-type reduction.

Primary references: Zhuang, Yu, Kang, Wang & Cheng, "An algorithmic framework for efficient large-scale circuit simulation using exponential integrators," *Proc. DAC* 2015 (arXiv:1511.04515); Weng, Chen & Cheng, "Time-domain analysis of large-scale circuits by matrix exponential method with adaptive control," *IEEE Trans. CAD* 31(8):1180–1193, 2012; Pillage & Rohrer, "Asymptotic waveform evaluation for timing analysis," *IEEE Trans. CAD* 9(4):352–366, 1990; Feldmann & Freund, "Efficient linear circuit analysis by Padé approximation via the Lanczos process," *IEEE Trans. CAD* 14(5):639–649, 1995; Odabasioglu, Celik & Pileggi, "PRIMA: passive reduced-order interconnect macromodeling algorithm," *IEEE Trans. CAD* 17(8):645–654, 1998; Gustavsen & Semlyen, "Rational approximation of frequency domain responses by vector fitting," *IEEE Trans. Power Delivery* 14(3):1052–1061, 1999.
