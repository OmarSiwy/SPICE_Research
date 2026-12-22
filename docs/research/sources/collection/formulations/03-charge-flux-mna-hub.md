# F03 · Charge/flux-oriented MNA: the f/q split (hub chapter)

**Idea.** Write the MNA equations as

$$\frac{d}{dt}\,q(x) + f(x, t) = 0$$

where every device contributes a *static* part $f$ (currents) and a *stored* part $q$ (charges and fluxes), each with its own derivative. Nearly every analysis in this collection is a few lines on top of this form, which is why this chapter is the hub.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

## 1. The math

A device never integrates anything and never sees the time step. It returns four things, evaluated at the voltages it is given:

| Returned | Meaning |
|---|---|
| $f$ | static currents |
| $q$ | charges, fluxes |
| $G = \partial f/\partial x$ | conductances |
| $C = \partial q/\partial x$ | capacitances, inductances |

The simulator combines them differently for each analysis:

| Analysis | Equation solved | Jacobian |
|---|---|---|
| DC | $f(x) = 0$ | $G$ |
| Transient, backward Euler | $[q(x_{n+1}) - q(x_n)]/h + f(x_{n+1}) = 0$ | $C/h + G$ |
| Transient, trapezoidal | $2[q(x_{n+1}) - q(x_n)]/h - \dot q_n + f(x_{n+1}) = 0$ | $2C/h + G$ |
| AC | $(G + j\omega C)\,X = B$ | — |
| Harmonic balance | $f(x(t)) + \tfrac{d}{dt}q(x(t)) = 0$ in Fourier coefficients | $G$ and $C$ sampled in time |
| Shooting | transient over one period plus $\partial x(T)/\partial x(0)$ | products of step Jacobians |

Because the device code is the same in every row, adding a new analysis does not require touching any model. That separation is the design principle behind Xyce's DAE formulation and behind the OSDI interface that OpenVAF-compiled Verilog-A models expose.

## 2. Representing the custom models

| Model | $f$ contribution | $q$ contribution | $G$ | $C$ |
|---|---|---|---|---|
| RT | $v/R$ at the two node rows | — | $1/R$ | — |
| CNL | — | $C_0(v + \tfrac a2 v^2)$ at the two node rows | — | $C_0(1 + av)$ |
| LRS | $\pm i_L$ at nodes; branch row $-(v_a - v_b) + R_s i_L$ | branch row: $L\,i_L$ | $R_s$, ±1 | $L$ |
| SQL | $I_D(v_{gs}, v_{ds})$ at d and s | — (static model) | $g_m$, $g_{ds}$ | — |
| EM1 | $I_C$, $I_B$, $I_E$ at c, b, e | — (static model) | $g_F$, $g_R$ combinations | — |

In Verilog-A terms: everything outside `ddt()` is $f$, everything inside is $q$. The compiler differentiates both.

For the shared circuit:

$$
f=\begin{bmatrix}
(v_d - V_{DD})/R_D + I_D + I_B\\
v_e/R_E - I_E + i_L\\
-i_L + v_o/R_L\\
-(v_e - v_o) + R_s i_L
\end{bmatrix},\quad
q=\begin{bmatrix}0\\0\\C_0(v_o+\tfrac a2 v_o^2)\\L\,i_L\end{bmatrix},\quad
C=\mathrm{diag}(0,\ 0,\ C_0(1+av_o),\ L)
$$

## 3. Why charge and not capacitance: a by-hand demonstration

Suppose a model returned $C(v)$ and the simulator computed the capacitor current as $C(v_{n+1})\,(v_{n+1} - v_n)/h$. Drive C1 from 0 V up to 4 V and back down to 0 V in steps of 0.2 V, and add up the charge $i\cdot h$ delivered over the whole cycle.

**Charge form.** Each step delivers $q(v_{n+1}) - q(v_n)$. The sum telescopes to $q(0) - q(0) = 0$. Exactly zero, for any step size.

**Capacitance form.** Each step delivers $C_0(1 + a\,v_{n+1})\,\Delta v$.

- Going up, $v_{n+1}$ takes the values 0.2, 0.4, …, 4.0, which sum to 42.
- Going down, $v_{n+1}$ takes 3.8, 3.6, …, 0.0, which sum to 38.
- Net charge $= C_0\cdot 0.2\cdot a\cdot(42 - 38) = 100\text{ nF}\cdot 0.2\cdot 0.1\cdot 4 = 8$ nC.

The capacitor ended where it started, yet 8 nC appeared from nowhere: 1.7% of the 480 nC it holds at 4 V, every cycle. In a charge-pump or switched-capacitor circuit this error accumulates without bound. This is the charge-conservation problem that Ward and Dutton identified for MOSFET models in 1978, and the reason modern compact models return terminal charges.

**A consequence worth knowing.** A charge-based multi-terminal model such as BSIM4 returns terminal charges $Q_g, Q_d, Q_s, Q_b$. The capacitance matrix is $C_{ij} = \partial Q_i/\partial V_j$, and in general $C_{gd} \ne C_{dg}$. The matrix $C$ is then not symmetric. Integration by $q$ handles that without difficulty; methods that assume a symmetric $C$ (some model-order reduction and passivity arguments) do not.

## 4. Walk-through: one backward-Euler step

Input steps to $u$ = 1.1 V; $h$ = 2 µs; start from the operating point $x_0$, $q(x_0) = (0, 0, 327.409\text{ nC}, 2.863973\text{ µWb})$.

**Residual at the first guess $x = x_0$.** The $q$ difference is zero, so $r = f(x_0, 1.1)$. Only the MOSFET changed:

$\Delta I_D = \tfrac12 K(0.6^2 - 0.5^2)(1 + \lambda v_d) = 10^{-3}\cdot 0.11\cdot 1.17962 = 0.129758$ mA → $r = (1.297582\text{e-4},\ 0,\ 0,\ 0)$.

**Jacobian $C/h + G$.**

$$
\begin{bmatrix}
2.472700\text{e-3} & -2.204700\text{e-3} & 0 & 0\\
-0.2226747 & 0.2236747 & 0 & 1\\
0&0&0.06531987&-1\\
0&-1&1&510
\end{bmatrix}
$$

Entry (3,3) is $C(v_o)/h + 1/R_L = 64.32\text{ mS} + 1\text{ mS}$. Entry (4,4) is $L/h + R_s = 500 + 10$.

**Newton iterates.**

| it | $v_d$ | $v_e$ | $v_o$ | $i_L$ (mA) |
|---|---|---|---|---|
| 0 | 3.592397 | 2.892613 | 2.863973 | 2.863973 |
| 1 | 3.154585 | 2.460437 | 2.851378 | 2.041265 |
| 2 | 3.154516 | 2.461069 | 2.851391 | 2.042481 |
| 3 | 3.154515 | 2.461078 | 2.851391 | 2.042497 |

The algebraic nodes `d` and `e` jump by 0.44 V within one step because nothing stores charge there. The differential variables $v_o$ and $i_L$ move only slightly. More steps and the other integration formulas are in `analyses/03`.

## 5. Small-signal use

At the operating point the same two matrices give AC directly:

$$(G_{op} + j\omega C_{op})\,X = -\frac{\partial f}{\partial u}\,U = \begin{bmatrix}-g_m\\0\\0\\0\end{bmatrix}U$$

`analyses/04` solves this by hand; `analyses/05` reuses the transposed matrix for noise and sensitivity.

## 6. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| Charge and flux are conserved by construction | Models must be written in terms of charge; legacy capacitance-based models do not fit |
| One device interface serves DC, transient, AC, noise, HB, shooting, sensitivities | $C$ may be non-symmetric for multi-terminal charge models |
| Natural target for Verilog-A compilers | Same index behaviour as plain MNA (see F05) |
| Makes periodic and statistical analyses possible at all | Slightly more per-device work: four outputs instead of two |

## 7. Complexity

**CPU.** Same matrix sizes as MNA (F02). Per Newton iteration: one device pass that fills $f, q, G, C$ in $O(m)$, one sparse refactorisation, one solve. Memory: two value arrays with the same sparsity pattern ($G$ and $C$) plus the factors.

**GPU.** The four device outputs are independent across instances, so the device pass is a single data-parallel kernel per model type. Compiled models (OpenVAF-style) are straight-line arithmetic and vectorise well; models with many region branches lose efficiency because all lanes execute both sides of a branch. Keeping $G$ and $C$ separate also lets a GPU form $C/h + G$ or $G + j\omega C$ for many $h$ or $\omega$ values at once as a batched operation.

## 8. Where to see it

- Xyce: residual $F = \dot q + j - b$, with analytic $\partial j/\partial x$ and $\partial q/\partial x$ (Users' Guide and "Mathematical Formulation" report SAND2004-2283).
- OpenVAF / OSDI: resistive and reactive residuals and Jacobians per model; used by VACASK and by ngspice's OSDI loader.
- QUCS-COPEN writes the noisy circuit as $\dot q(x) + i(x) + s(t) + B(x)\xi(t) = 0$.

Primary references: Ward & Dutton, "A charge-oriented model for MOS transistor capacitances," *IEEE J. Solid-State Circuits* 13(5):703–708, 1978; Günther & Feldmann, "CAD-based electric-circuit modeling in industry," *Surveys on Mathematics for Industry* 8, 1999.
