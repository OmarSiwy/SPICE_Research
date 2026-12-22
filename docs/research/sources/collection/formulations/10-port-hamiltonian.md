# F10 · Port-Hamiltonian (pH) formulation

**Idea.** Describe the circuit by its stored **energy** and by who exchanges power with whom. The equations are arranged so that "energy stored = energy supplied − energy dissipated" holds by construction, and a matching time-stepping rule keeps that balance exact at every step.

This file uses the true nonlinear capacitor (CNL with $a$ = 0.1); nonlinear storage is where this formulation is at its best.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

## 1. The math

Choose as state $x$ the *energy variables*: capacitor charges and inductor fluxes. Let $H(x)$ be the total stored energy. Then $\nabla H$ gives the *co-energy variables*: capacitor voltages and inductor currents. A pH system has the form

$$\dot x = (J - R)\,\nabla H(x) + g\,u,\qquad y = g^T\nabla H(x)$$

- $J = -J^T$: lossless exchange between storage elements (the wiring).
- $R = R^T \succeq 0$: dissipation.
- $u, y$: port input and output, chosen so that $u\cdot y$ is power.

Multiply by $\nabla H^T$: $\ \dot H = -\nabla H^TR\,\nabla H + y\,u$. The $J$ term vanishes because $J$ is skew-symmetric. This is the power balance.

**Discrete gradient time stepping.** Replace $\nabla H$ by a discrete gradient $\bar\nabla H(x_0, x_1)$ satisfying $\bar\nabla H\cdot(x_1 - x_0) = H(x_1) - H(x_0)$ exactly:

$$\frac{x_1 - x_0}{h} = (J - R)\,\bar\nabla H + g\,\bar u$$

For a separable energy, component by component:

$$\bar\nabla_k H = \frac{H_k(x_{1,k}) - H_k(x_{0,k})}{x_{1,k} - x_{0,k}}$$

For a quadratic energy this is the midpoint value, and the scheme reduces to the midpoint (trapezoidal-like) rule. For a non-quadratic energy it differs, and it is that difference which keeps the energy balance exact.

## 2. Representing the custom models

| Model | Role | Contribution |
|---|---|---|
| CNL | storage, state $q$ | energy $H_C(q) = \int_0^q v(q')\,dq'$. With $v$ as parameter: $H_C = C_0(\tfrac12v^2 + \tfrac a3v^3)$ and $q = C_0(v + \tfrac a2v^2)$. Gradient: $\partial H_C/\partial q = v$ |
| LRS | storage, state $\phi$; plus dissipation | $H_L = \phi^2/(2L)$, gradient $i_L$; $R_s$ goes into $R$ |
| RT | dissipation | entry of $R$ |
| SQL, EM1 | static, nonlinear, and connected to supplies | a nonlinear relation between port variables. With the supplies attached they deliver power, so they sit on the *port* side here |

A custom storage element is defined by its **energy function**. A custom dissipative element by a relation $z(w)$ with $w\cdot z(w) \ge 0$.

## 3. The shared circuit in pH form

State $x = [q,\ \phi]$, energy $H = H_C(q) + \phi^2/(2L)$, so $\nabla H = [v_o,\ i_L]$.

$$\dot q = i_L - v_o/R_L,\qquad \dot\phi = v_e - v_o - R_s i_L$$

$$
\begin{bmatrix}\dot q\\ \dot\phi\end{bmatrix} =
\Bigg(\underbrace{\begin{bmatrix}0&1\\-1&0\end{bmatrix}}_{J} - \underbrace{\begin{bmatrix}1/R_L&0\\0&R_s\end{bmatrix}}_{R}\Bigg)
\begin{bmatrix}v_o\\ i_L\end{bmatrix} + \underbrace{\begin{bmatrix}0\\1\end{bmatrix}}_{g}\,v_e,
\qquad y = i_L
$$

The port is node `e`: input $u = v_e$, output $y = i_L$, power $v_e\,i_L$ flowing into the filter. The transistor block closes the port with a static relation $v_e = \text{driver}(i_L, u_{in})$, found from KCL at `d` and `e` (two algebraic equations).

Power balance: $\dot H = -v_o^2/R_L - R_s i_L^2 + v_e\,i_L$.

Energy at the operating point: $H_C = 4.884215\times10^{-7}$ J, $H_L = 4.101172\times10^{-9}$ J, total $4.925227\times10^{-7}$ J.

## 4. Walk-through: discrete-gradient steps

Step $h$ = 2 µs, standard step input. Unknowns per step: $q_1$, $\phi_1$ and the driver's two node voltages. Equations:

$$
\frac{q_1 - q_0}{h} = \bar y - \frac{\bar v}{R_L},\qquad
\frac{\phi_1 - \phi_0}{h} = \bar v_e - \bar v - R_s\,\bar y
$$

with

$$\bar v = \frac{H_C(q_1) - H_C(q_0)}{q_1 - q_0},\qquad \bar y = \frac{\phi_1 + \phi_0}{2L}$$

and $\bar v_e$ from the driver's two KCL equations evaluated with emitter load current $\bar y$ and the mid-step input voltage. Four nonlinear equations, solved by Newton.

| $n$ | $q$ (nC) | $\phi$ (µWb) | $v_o$ (V) | $i_L$ (mA) | $\bar v$ (V) | $\bar y$ (mA) | $\bar v_e$ (V) |
|---|---|---|---|---|---|---|---|
| 0 | 327.409060 | 2.863973 | 2.863973 | 2.863973 | — | — | — |
| 1 | 326.988579 | 2.440223 | 2.860704 | 2.440223 | 2.862339 | 2.652098 | 2.676985 |
| 2 | 325.334783 | 1.614525 | 2.847839 | 1.614525 | 2.854273 | 2.027374 | 2.461697 |
| 3 | 322.183379 | 0.905204 | 2.823286 | 0.905204 | 2.835566 | 1.259865 | 2.493504 |
| 4 | 317.798823 | 0.322591 | 2.789049 | 0.322591 | 2.806175 | 0.613897 | 2.521008 |
| 5 | 312.456883 | −0.128249 | 2.747211 | −0.128249 | 2.768141 | 0.097171 | 2.543693 |

**The energy audit**, the point of the method:

| $n$ | $H_n - H_{n-1}$ (J) | supplied $h\,\bar y\,\bar v_e$ (J) | dissipated $h(\bar v^2/R_L + R_s\bar y^2)$ (J) | mismatch |
|---|---|---|---|---|
| 1 | −2.327386e-9 | 1.419925e-8 | 1.652664e-8 | 8e-21 |
| 2 | −6.394385e-9 | 9.981564e-9 | 1.637595e-8 | 3e-21 |
| 3 | −9.829664e-9 | 6.282956e-9 | 1.611262e-8 | 4e-22 |
| 4 | −1.266150e-8 | 3.095280e-9 | 1.575678e-8 | 3e-22 |
| 5 | −1.483105e-8 | 4.943468e-10 | 1.532540e-8 | 1e-22 |

The stored energy changes by exactly supplied minus dissipated, to the last bit of double precision, even though the capacitor is nonlinear and the step is coarse. Standard trapezoidal integration (`analyses/03`) reaches almost the same $v_o$ values, 2.860584, 2.847496, …, but only satisfies this balance approximately.

Check row 1 by hand: $2\text{e-6}\cdot 2.652098\text{e-3}\cdot 2.676985 = 1.41993\text{e-8}$ J supplied; $2\text{e-6}\,(2.862339^2/1000 + 10\cdot(2.652098\text{e-3})^2) = 2\text{e-6}\,(8.192984\text{e-3} + 7.0336\text{e-5}) = 1.65266\text{e-8}$ J dissipated; difference $-2.3274\text{e-9}$ J.

## 5. The general structure

Falaize and Hélie build the model automatically from a schematic in a three-part form with storage $x$, dissipative variables $w$ with law $z(w)$, and ports $u, y$:

$$\begin{bmatrix}\dot x\\ w\\ -y\end{bmatrix} = S\begin{bmatrix}\nabla H(x)\\ z(w)\\ u\end{bmatrix},\qquad S = -S^T$$

The skew-symmetric $S$ encodes Kirchhoff's laws; passivity of the simulation follows from the structure, not from tuning. Transistors enter as multi-variable dissipative laws $z(w)$, with supplies as ports. In this file the transistor block was instead folded into the port relation to keep the example to two states.

## 6. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| Exact discrete power balance; simulations of passive circuits cannot blow up | An implicit nonlinear solve every step, including for the storage laws |
| Nonlinear storage elements are natural: just an energy function | Fixed-step in the available tools; second-order accurate |
| Multi-physics friendly (loudspeakers, pickups, mechanics) | Active devices with supplies need care to state what "passive" means |
| Structure survives model-order reduction if done structure-preservingly | No standard AC, noise, HB or PAC tooling built on it |

## 7. Complexity

Let $n_x$ storage elements, $n_w$ dissipative variables.

**CPU.**

| Item | Cost |
|---|---|
| Unknowns per step | $n_x + n_w$ (here 2 + 2) |
| Per step | Newton on a system that is sparse for large circuits but usually treated densely: $O(I\,(n_x + n_w)^3)$ |
| Discrete gradient | one extra energy evaluation per storage element per iteration; needs care when $x_1 \to x_0$ (0/0) |
| Memory | $O((n_x + n_w)^2)$ dense, or $O(z)$ sparse |

**GPU.** Sequential in time, small systems: the same conclusion as F08 and F09 for a single instance. The structured form does give a clean batched formulation, and energy-based models are popular as differentiable layers trained on a GPU, where the batch dimension is training examples rather than circuit size.

## 8. Where to see it

PyPHS (Python, by Falaize) generates simulation code from a netlist in this form.

Primary references: van der Schaft & Jeltsema, "Port-Hamiltonian systems theory: an introductory overview," *Foundations and Trends in Systems and Control* 1(2–3), 2014; Falaize & Hélie, "Passive guaranteed simulation of analog audio circuits: a port-Hamiltonian approach," *Applied Sciences* 6(10):273, 2016.
