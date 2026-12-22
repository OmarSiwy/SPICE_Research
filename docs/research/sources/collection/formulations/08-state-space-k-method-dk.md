# F08 · State-space, the K-method and the nodal DK method

**Idea.** Do all the linear algebra *once*, before simulation. Reduce the circuit to a small state vector (capacitor voltages, inductor currents), a set of nonlinear device currents, and constant matrices connecting them. Each time step is then a few small matrix–vector products plus one small nonlinear solve. This is how real-time audio "virtual analog" models are built.

This file uses the **linear-C variant** (C1 = 128.640 nF, its operating-point value). These methods assume linear storage elements; see §6.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

## 1. The math

Separate the circuit into a linear part and the nonlinear device currents $i$:

$$\dot x = A\,x + B\,u + C\,i,\qquad v = D\,x + E\,u + F\,i,\qquad i = f_{nl}(v)$$

- $x$: states. $u$: sources. $v$: the voltages the nonlinear devices need. $i$: the currents they return.
- The middle equation says: device voltages are a linear function of states, sources and the device currents themselves.

**Discretise** the first equation with the trapezoidal rule (step $h$) and substitute into the second. With $H = (I - \tfrac h2 A)^{-1}$:

$$
x_n = H\big[(I + \tfrac h2 A)\,x_{n-1} + \tfrac h2 C\,i_{n-1}\big] + \tfrac h2 H C\, i_n \quad(\text{plus source terms})
$$

$$
v_n = p_n + K\,i_n,\qquad K = \tfrac h2\,D\,H\,C + F
$$

$p_n$ collects everything already known at step $n$. The only implicit equation left is

$$v = p_n + K\,f_{nl}(v)$$

whose size is the number of device voltages, not the number of nodes. This is the **K-method** (Borin, De Poli and Rocchesso). The **nodal DK method** (Yeh, Abel and Smith) reaches the same form by discretising the capacitors first (the "D") and then building $K$ from nodal analysis. Holters and Zölzer later generalised the derivation so that almost arbitrary element equations fit; the Julia package ACME.jl implements their method.

## 2. Representing the custom models

| Model | Role | How it enters |
|---|---|---|
| RT | linear part | inside $A$, $D$, $F$ |
| CNL (linearised) | state | one row of $A$; $x_1 = v_o$ |
| LRS | state | one row of $A$; $x_2 = i_L$, with $R_s$ in the diagonal |
| SQL | nonlinear | one entry of $i$: $I_D(u, v_d)$ |
| EM1 | nonlinear | two entries of $i$: $I_B$ and $I_C$, both functions of $(v_d, v_e)$ |

A custom nonlinear model only has to provide $i = f_{nl}(v)$ and its derivative. A custom *linear* element changes the precomputed matrices.

## 3. Matrices for the shared circuit

States $x = [v_o,\ i_L]$. Device currents $i = [I_D,\ I_B,\ I_C]$. Device voltages $v = [v_d,\ v_e]$.

From KCL at `d` and `e`:

$$v_d = V_{DD} - R_D(I_D + I_B),\qquad v_e = R_E(I_B + I_C) - R_E\,i_L$$

From the two storage elements:

$$C_{op}\,\dot v_o = i_L - v_o/R_L,\qquad L\,\dot i_L = v_e - v_o - R_s i_L = R_E(I_B + I_C) - (R_s + R_E)\,i_L - v_o$$

So

$$
A=\begin{bmatrix}-\tfrac1{R_LC_{op}} & \tfrac1{C_{op}}\\[2pt] -\tfrac1L & -\tfrac{R_s+R_E}{L}\end{bmatrix}
=\begin{bmatrix}-7773.65 & 7.77365\text{e}6\\ -1000 & -1.01\text{e}6\end{bmatrix},\quad
C=\begin{bmatrix}0&0&0\\ 0&10^6&10^6\end{bmatrix}
$$

$$
D=\begin{bmatrix}0&0\\0&-1000\end{bmatrix},\quad E\,u=\begin{bmatrix}5\\0\end{bmatrix},\quad
F=\begin{bmatrix}-4000&-4000&0\\0&1000&1000\end{bmatrix}
$$

A side remark: the eigenvalues of this $A$ are $-15591$ and $-1.002\times10^6$ s⁻¹, both real. With the transistor currents frozen, the filter sees the 1 kΩ of $R_E$ and is overdamped. The complex pole pair of the real circuit (`analyses/04`) appears only once the emitter follower's low output resistance is included through $i = f_{nl}(v)$.

**Precompute for $h$ = 2 µs:**

$$
H=\begin{bmatrix}0.9884928 & 3.822983\\ -4.917875\text{e-4} & 0.4956105\end{bmatrix},\qquad
H(I+\tfrac h2A)=\begin{bmatrix}0.9769856 & 7.645965\\ -9.835749\text{e-4} & -8.779087\text{e-3}\end{bmatrix}
$$

$$
\tfrac h2HC=\begin{bmatrix}0&3.822983&3.822983\\0&0.4956105&0.4956105\end{bmatrix},\qquad
K=\begin{bmatrix}-4000&-4000&0\\0&504.3895&504.3895\end{bmatrix}
$$

Read $K$: node `d` sees 4 kΩ; node `e` sees 504.39 Ω, which is $R_E$ in parallel with the discretised filter. The same number reappears as the root port resistance of the wave digital filter in F09.

## 4. Walk-through: the first time step

Start at the operating point: $x_0 = (2.863973\text{ V},\ 2.863973\text{ mA})$, $i_0 = (0.294905,\ 0.0569959,\ 5.699591)$ mA. Input goes to $u$ = 1.1 V.

**Known part $p$.**

- $H(I+\tfrac h2A)x_0$, second row: $-9.835749\text{e-4}\cdot 2.863973 - 8.779087\text{e-3}\cdot 2.863973\text{e-3} = -2.842075\text{e-3}$
- $\tfrac h2HC\,i_0$, second row: $0.4956105\cdot 5.756587\text{e-3} = 2.853024\text{e-3}$
- sum: $1.0949\text{e-5}$ A, so $p = (5,\ -1000\cdot 1.0949\text{e-5}) = (5,\ -0.010949)$ V

**Nonlinear solve** of $g(v) = v - p - K f_{nl}(v) = 0$ by Newton, $(I - K\,\partial f_{nl}/\partial v)\,\Delta v = -g$:

| it | $v_d$ | $v_e$ | largest $g$ |
|---|---|---|---|
| start | 3.592397 | 2.892613 | 0.52 |
| 1 | 3.140995 | 2.445196 | 3.3e-2 |
| 2 | 3.140972 | 2.445510 | 2.1e-4 |
| 3 | 3.140972 | 2.445512 | 8.9e-9 |

giving $i_1 = (0.416537,\ 0.0482195,\ 4.821946)$ mA.

**State update.** $x_1 = H(I+\tfrac h2A)x_0 + \tfrac h2HC(i_0 + i_1)$ = (2.860585 V, 2.424654 mA).

**Five steps.**

| $n$ | $v_d$ | $v_e$ | $v_o$ | $i_L$ (mA) |
|---|---|---|---|---|
| 1 | 3.140972 | 2.445512 | 2.860585 | 2.424654 |
| 2 | 3.170151 | 2.479265 | 2.847507 | 1.601082 |
| 3 | 3.195174 | 2.508981 | 2.822824 | 0.894046 |
| 4 | 3.215689 | 2.534101 | 2.788591 | 0.313636 |
| 5 | 3.231537 | 2.554170 | 2.746945 | −0.135411 |

A trapezoidal MNA simulation of the same linear-C circuit gives these numbers to within $10^{-15}$. The K-method is not an approximation of MNA: it is the same discretisation with the algebra done in a different order.

## 5. What changes when a parameter changes

- A device parameter ($K$, $\beta_F$, $I_S$): nothing is recomputed; only $f_{nl}$ changes.
- A resistor, capacitor, inductor or the step $h$: $H$ and $K$ must be recomputed (matrix inversions). Holters and Zölzer treat variable parts, such as potentiometers, by low-rank updates.
- A switch: one set of matrices per switch state.

## 6. The nonlinear capacitor

These methods precompute with constant $C$ and $L$. The true CNL model makes $A$ state-dependent, which defeats the precomputation. Options: linearise at the operating point (done here), or move the nonlinear charge into the nonlinear block as an extra unknown, which enlarges the implicit system. In this circuit, with $a$ = 0.1/V and a ±0.4 V swing, linearising changes $v_o$ by $10^{-6}$ V at the first step and by $5\times10^{-4}$ V at the fifth, growing as $v_o$ moves away from the operating point (compare the trapezoidal table in `analyses/03`).

## 7. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| Per-sample cost is tiny and fixed: ideal for real time | Fixed topology and fixed step; changes need recomputation |
| Implicit system has the size of the nonlinear ports only | Dense precomputed matrices: no benefit from sparsity for large circuits |
| The nonlinear map can be tabulated in advance for very small problems | Nonlinear storage elements do not fit the basic method |
| Same accuracy as trapezoidal MNA | No variable step, no error control; trapezoidal frequency warping |
| Custom nonlinear models are just a function $f_{nl}(v)$ | Device-level $G$, $C$ and noise are not exposed, so AC, noise, HB and PAC are unavailable |

## 8. Complexity

Let $n_x$ be the number of states and $n_v$ the number of nonlinear port voltages.

**CPU.**

| Item | Cost |
|---|---|
| Precomputation | dense inversions, $O((n_x + n_v)^3)$, once |
| Per sample, linear part | $O(n_x^2 + n_x n_v)$ multiply–adds (here 2×2 and 2×3) |
| Per sample, nonlinear solve | $I$ Newton iterations of a dense $n_v \times n_v$ system: $O(I\,n_v^3)$ (here 2×2, 3–4 iterations) |
| Memory | $O((n_x + n_v)^2)$; here a few dozen numbers |

**GPU.** One instance at audio rate is the worst case for a GPU: each sample depends on the previous one, the per-sample work is a few dozen flops, and a GPU kernel launch costs far more than that. CPU SIMD is the right tool. A GPU helps only for *many independent instances* (hundreds of voices, parameter sweeps, training a model by gradient descent), where the same small matrices are applied in a batch.

## 9. Where to see it

ACME.jl (Julia). Many commercial and open audio plug-ins use hand-derived DK models.

Primary references: Borin, De Poli & Rocchesso, "Elimination of delay-free loops in discrete-time models of nonlinear acoustic systems," *IEEE Trans. Speech and Audio Processing* 8(5):597–605, 2000; Yeh, Abel & Smith, "Automated physical modeling of nonlinear audio circuits for real-time audio effects, Part I," *IEEE Trans. Audio, Speech, and Language Processing* 18(4):728–737, 2010; Holters & Zölzer, "A generalized method for the derivation of non-linear state-space models from circuit schematics," *Proc. EUSIPCO* 2015, pp. 1078–1082.
