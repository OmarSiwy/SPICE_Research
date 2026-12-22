# A01 · DC operating point

**What it computes.** The steady state with constant sources: capacitors carry no current, inductors have no voltage. Solve $f(x) = 0$. Every other analysis starts from this point.

> **Requirements.** R2 (analytic Jacobian $G$) and R3 (continuous first derivatives). The f/q split (R1) is not needed for the basic solve but is needed for the pseudo-transient fallback. Junction limiting needs the previous iterate's junction voltages from each device.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

## 1. The algorithm

Newton–Raphson on $f(x) = 0$:

1. Guess $x^0$.
2. Evaluate every device at $x^k$: currents and conductances.
3. Assemble $G(x^k)$ and $f(x^k)$.
4. Solve $G\,\Delta x = -f$.
5. Apply limiting or damping to $\Delta x$ if needed; update.
6. Stop when both the update and the residual are within tolerance.

## 2. How each formulation does it

| Formulation | DC procedure | Walk-through |
|---|---|---|
| Nodal (F01) | Newton on 3 KCL equations | F01 §4: 3 iterations from a good guess |
| MNA (F02), f/q (F03) | Newton on $f(x) = 0$; inductor row reads $v_e - v_o = R_si_L$ | F02 §4 |
| Sparse tableau (F04) | Newton on 27 equations; same iterates | F04 §4 |
| Loop (F05) | Newton on 3 KVL equations in loop currents | F05 §4: 2 iterations |
| Acausal (F07) | BLT order, then scalar Newton on the torn loop | F07 §4: 2 iterations |
| State-space, WDF (F08, F09) | no native DC: either iterate the recursion to rest or solve $v = p + Kf_{nl}(v)$ with $\dot x = 0$ | F09 §6 solves this bias point with wave iteration |
| Port-Hamiltonian (F10) | set $\dot x = 0$: $(J - R)\nabla H + gu = 0$ | — |
| LCP (F11) | find a consistent segment pattern | F11 §4 |

All of them reach $x = (3.592397,\ 2.892613,\ 2.863973\text{ V},\ 2.863973\text{ mA})$.

## 3. Walk-through: starting from zero, and why limiting exists

A simulator has no good guess. Start at $x^0 = 0$ and run plain Newton on the nodal system.

**Iteration 0.** At $v_d = 0$ the MOSFET is in triode with $g_{ds} = K v_{ov} = 1$ mS and Q1 is off. $F_1 = -V_{DD}/R_D = -1.25$ mA and $J_{11} = 0.25 + 1 = 1.25$ mS, so $\Delta v_d = +1.0$ V. New point: $(1.0,\ 0,\ 0)$.

**Iteration 1.** Now $v_{be} = 1.0$ V. The model returns $I_F = 10^{-14}e^{1/0.025852} = 636$ **amperes**. The residual is 636 A. Newton's linear step lands at $(3.61,\ 2.64,\ 2.61)$, where $v_{be}$ is still 0.97 V.

**Iterations 2 onward.** Each iteration lowers $v_{be}$ by about one $V_T$ (24 mV): the residuals go 234 A, 86 A, 32 A, 12 A, … It takes **18 iterations** to converge. On a larger circuit or with $v_{be}$ a little higher, $e^{v/V_T}$ overflows and the solve fails.

Three standard remedies, with the measured iteration counts on this circuit:

| Method | Rule | Iterations from zero |
|---|---|---|
| Plain Newton | none | 18 (residual peaks at 636 A) |
| Damping | scale $\Delta x$ so no voltage moves more than 0.3 V | 15 |
| Junction limiting (`pnjlim`) | limit each junction voltage's change logarithmically | 11 |

**Junction limiting by hand.** With critical voltage $V_{crit} = V_T\ln\!\big(V_T/(\sqrt2 I_S)\big) = 0.729912$ V: if the proposed $v_{new} > V_{crit}$ and it moved by more than $2V_T$, replace it by

$$v_{lim} = \begin{cases} v_{old} + V_T\ln\!\big(1 + (v_{new} - v_{old})/V_T\big) & v_{old} > 0\\ V_T\ln(v_{new}/V_T) & v_{old} \le 0\end{cases}$$

The device is then evaluated at $v_{lim}$. The idea: a junction's *current* is the well-behaved quantity, so take the step in current and convert back to voltage through the logarithm.

| $k$ | proposed $v_{be}$ | limited to | largest residual |
|---|---|---|---|
| 0 | 1.0000 | 0.09450 | 1.25e-3 |
| 1 | 3.8095 | 0.22310 | 9.1e-2 |
| 2 | 3.8095 | 0.35081 | 3.6e-1 |
| 3 | 3.8089 | 0.47757 | 3.5e-1 |
| 4 | 3.7365 | 0.60282 | 3.4e-1 |
| 5 | 1.4217 | 0.69295 | 3.2e-1 |
| 6 | 0.7008 | (none) | 7.4e-2 |
| 7 | 0.6998 | (none) | 2.2e-4 |
| 8–10 | 0.6998 | (none) | 4e-6 → 1e-16 |

Row 0 by hand: $V_T\ln(1.0/0.025852) = 0.025852\cdot 3.6554 = 0.0945$ V. The residual never exceeds 0.36 A, against 636 A without limiting.

Implementation note: in this table the limited junction voltage was imposed by moving $v_e$ in the iterate. SPICE instead evaluates the device at the limited voltage and leaves the solution vector alone. The iteration count can differ by one or two between the two variants.

## 4. Continuation methods (when Newton alone fails)

**Source stepping.** Scale all sources by $\lambda$ and walk $\lambda$ from 0 to 1, each solve starting from the last.

| $\lambda$ | $v_d$ | $v_e$ | $v_o$ | iterations |
|---|---|---|---|---|
| 0.1 | 0.499905 | 0.001211 | 0.001199 | 5 |
| 0.2 | 0.973968 | 0.330283 | 0.327013 | 19 |
| 0.3 | 1.439047 | 0.773366 | 0.765709 | 6 |
| 0.5 | 2.367456 | 1.681694 | 1.665043 | 5 |
| 0.7 | 3.123618 | 2.428357 | 2.404314 | 5 |
| 0.9 | 3.524532 | 2.825357 | 2.797383 | 4 |
| 1.0 | 3.592397 | 2.892613 | 2.863973 | 4 |

The hard step is $\lambda = 0.2$, where Q1 turns on (19 iterations without limiting). Everything after is easy.

**Gmin stepping.** Add a conductance $g_{min}$ from every node to ground, solve, reduce it, repeat.

| $g_{min}$ (S) | $v_d$ | $v_e$ | iterations |
|---|---|---|---|
| 1e-2 | 0.112180 | 0.000000 | 4 |
| 1e-3 | 0.787514 | 0.146969 | 8 |
| 1e-4 | 2.642083 | 1.950042 | 11 |
| 1e-5 | 3.467538 | 2.768632 | 5 |
| 1e-6 | 3.579506 | 2.879812 | 4 |
| 1e-8 | 3.592267 | 2.892485 | 3 |
| 0 | 3.592397 | 2.892613 | 2 |

**Pseudo-transient.** Integrate $C_{art}\,\dot x = -f(x)$ from zero with all sources ramped, until nothing moves. It follows a physical path and needs $q$ (R1).

**Homotopy.** Embed the problem in a family, for example $H(x, \lambda) = \lambda f(x) + (1 - \lambda)\,G_a(x - x_a) = 0$, and track the solution curve from $\lambda = 0$ (trivial) to $\lambda = 1$ with arc-length steps so that the path may turn back on itself. Needed for circuits with several operating points.

ngspice's documented fallback order is: plain solve, two kinds of gmin stepping, source stepping, then an operating-point search by transient simulation.

## 5. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| Quadratic convergence near the solution; cheap | No global convergence guarantee; needs limiting and fallbacks |
| Reuses one factorisation pattern throughout | Circuits with several stable states: the answer depends on the path taken |
| The result feeds every other analysis | Floating nodes give a singular $G$ |
| | Models with discontinuous derivatives make iterates oscillate between regions |

## 6. Complexity

**CPU.**

| Item | Cost |
|---|---|
| One Newton iteration | device evaluation $O(m)$ + assembly $O(z)$ + numeric LU + solve |
| Iterations $I$ | 3–5 from a good guess; 10–50 from zero; hundreds with continuation |
| Symbolic factorisation | once |
| Total | $I \times (O(m) + \text{LU})$; memory $O(z_{LU})$ |
| Continuation | multiplies $I$ by the number of continuation steps (here about 10) |

**GPU.**

| Item | Behaviour |
|---|---|
| Device evaluation | data-parallel across instances |
| Limiting | per device and local: fits in the same kernel, but it is branchy |
| Linear solve | level-scheduled sparse LU; the bottleneck for large circuits |
| Convergence check | a parallel reduction |
| Sequential dependence | Newton iterations cannot be parallelised across $k$; only the work inside each one can |
| Best use | many operating points at once (corners, Monte Carlo, sweep points) sharing one sparsity pattern, factored as a batch |

## 7. Where to see it

ngspice (`.op`), Xyce (`.DC`/`.OP`, with continuation options), VACASK (residual-based convergence tests and several homotopy strategies), Gnucap.

Primary references: Nagel, *SPICE2*, UCB ERL-M520, 1975 (limiting); Melville, Trajković, Fang & Watson, "Artificial parameter homotopy methods for the DC operating point problem," *IEEE Trans. CAD* 12(6):861–877, 1993.
