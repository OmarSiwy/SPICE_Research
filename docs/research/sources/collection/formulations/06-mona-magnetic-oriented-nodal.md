# F06 · MONA: magnetic-oriented nodal analysis

**Idea.** MNA uses node *voltages* and inductor *currents*. MONA uses the time integrals instead: a **magnetic node potential** $\psi$ at every node, with $\dot\psi = e$ (the node voltage), plus the **charges** on capacitors and through voltage sources. The same circuit then yields a DAE whose index is usually one lower.

Status: a research formulation (Shashkov, Cortes Garcia and Egger, 2022). It is not in any production simulator. The extension to transistors below is this collection's own illustration, not a claim from the paper.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

## 1. The math

Split the incidence matrix by element type: $A_R, A_C, A_L, A_V, A_I$. Unknowns: $\psi$ (one per node), $q_C$ (one per capacitor), $q_V$ (one per voltage source). The system is

$$
\begin{aligned}
A_R\,g(A_R^T\dot\psi) + A_C\,\dot q_C + A_V\,\dot q_V + A_L\,i_L(A_L^T\psi) &= -A_I\,i_{src}\\
-A_C^T\dot\psi + v_C(q_C) &= 0\\
-A_V^T\dot\psi &= -v_{src}
\end{aligned}
$$

Reading it:

- Row 1 is KCL. Resistor currents depend on $\dot\psi$ (voltages). Capacitor and source currents are $\dot q$. Inductor currents depend on $\psi$ itself, because the branch flux is $\phi = A_L^T\psi$.
- Row 2 says each capacitor's voltage equals its charge-controlled law $v_C(q_C)$.
- Row 3 fixes the voltage across each source.

**Inductors need no extra unknown.** Their current is an algebraic function of $\psi$.

**Index** (as stated in the paper, for resistors, capacitors, inductors and sources):

| Topology | MNA index | MONA index |
|---|---|---|
| no loops of V-sources, no cutsets of I-sources | ≤ 2 | ≤ 1 |
| additionally no CV-loops and no LI-cutsets | ≤ 1 | 0 (an ODE) |

## 2. Representing the custom models

MONA needs each element in a specific causality.

| Model | Required form | For the shared models |
|---|---|---|
| RT | current from voltage: $i = g(\dot\psi_a - \dot\psi_b)$ | as is |
| CNL | **voltage from charge**: $v_C(q)$ | invert $q = C_0(v + \tfrac a2 v^2)$: $v_C(q) = \big(-1 + \sqrt{1 + 2aq/C_0}\big)/a$ |
| LRS | **current from flux**: $i_L(\phi) = \phi/L$ | the series loss $R_s$ must be a separate resistor, which needs an internal node `m` |
| SQL, EM1 | static, voltage-controlled: treated like (multi-terminal) resistors | $I_D(\dot\psi_g, \dot\psi_d)$, $I_B, I_C, I_E$ as functions of $\dot\psi$ differences |
| V source | adds a charge unknown $q_V$ | $i_V = \dot q_V$ |

Two things to notice. The capacitor law must be *inverted* compared with MNA, which is possible in closed form for CNL but not for every model. And the lossy inductor, a single branch in MNA, needs an extra node here.

## 3. Equations for the shared circuit

Nodes: g, vdd, d, e, m, out. Unknowns: six $\psi$'s, $q_C$, $q_{Vin}$, $q_{VDD}$: nine in total.

$$
\begin{aligned}
\text{g:}\quad & \dot q_{Vin} = 0\\
\text{vdd:}\quad & (\dot\psi_{vdd} - \dot\psi_d)/R_D + I_C + \dot q_{VDD} = 0\\
\text{d:}\quad & (\dot\psi_d - \dot\psi_{vdd})/R_D + I_D(\dot\psi_g, \dot\psi_d) + I_B = 0\\
\text{e:}\quad & \dot\psi_e/R_E - I_E + (\psi_e - \psi_m)/L = 0\\
\text{m:}\quad & -(\psi_e - \psi_m)/L + (\dot\psi_m - \dot\psi_{out})/R_s = 0\\
\text{out:}\quad & -(\dot\psi_m - \dot\psi_{out})/R_s + \dot\psi_{out}/R_L + \dot q_C = 0\\
\text{C1:}\quad & \dot\psi_{out} = v_C(q_C)\\
\text{sources:}\quad & \dot\psi_g = u(t),\qquad \dot\psi_{vdd} = V_{DD}
\end{aligned}
$$

Every equation determines a derivative ($\dot\psi$ or $\dot q$), possibly through a nonlinear solve. Nothing is purely algebraic in the unknowns themselves. In MNA, nodes `d` and `e` are algebraic constraints (index 1). Here the same equations are an *implicit ODE* in $\psi_d$, $\psi_e$ (index 0). That is the "index smaller by one".

## 4. Walk-through: one backward-Euler step

Backward Euler replaces $\dot\psi^{n+1}$ by $(\psi^{n+1} - \psi^n)/h =: e^{n+1}$. The inductor term becomes

$$\frac{\psi_e^{n+1} - \psi_m^{n+1}}{L} = \underbrace{\frac{\psi_e^n - \psi_m^n}{L}}_{i_L^n} + \frac hL\big(e_e^{n+1} - e_m^{n+1}\big)$$

which is exactly the backward-Euler inductor companion of MNA. Likewise $\dot q_C \to (q_C^{n+1} - q_C^n)/h$ with $q_C^{n+1} = q(e_{out}^{n+1})$.

So one MONA step solves the *same* nonlinear system for the voltages as one MNA step. For the standard step input ($h$ = 2 µs):

- $e^{1} = (v_d, v_e, v_o) = (3.154515,\ 2.461078,\ 2.851391)$ V, as in `analyses/03`;
- then update the potentials, for example $\psi_{out}^1 = \psi_{out}^0 + h\cdot 2.851391$ V, and $q_C^1 = q(2.851391) = 325.791$ nC.

For ordinary circuits the numbers do not change. What changes is the structure, which shows on index-2 configurations.

## 5. Walk-through: the CV-loop from F05 in MONA

Add $C_{gs}$ = 10 pF across Vin. The MONA equations at node g:

$$\dot q_{Cgs} + \dot q_{Vin} = 0,\qquad \dot\psi_g = q_{Cgs}/C_{gs},\qquad \dot\psi_g = u(t)$$

- The last two give $q_{Cgs} = C_{gs}\,u(t)$: algebraic, no differentiation.
- The first integrates to $q_{Vin} = -C_{gs}\,u(t) + \text{const}$: also no differentiation of $u$.

The unknown is the *charge* that has flowed through the source, not the current. Charge is one integration smoother than current, so the troublesome derivative of the input never enters the system. With the standard ramp, $q_{Vin}$ changes by $-10\text{ pF}\cdot 0.1\text{ V} = -1$ pC during the first step and stays put, with either backward Euler or the trapezoidal rule. Compare F05 §5, where the trapezoidal rule made $i_{Vin}$ ring at ±1 µA indefinitely.

If the current itself is wanted, it is obtained by differentiating an output, outside the solver.

## 6. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| Index lower by one than MNA in most configurations | Research only; no production implementation |
| Passive by construction for RLC circuits (generalised gradient structure) | Capacitors must be charge-controlled $v(q)$: an inversion many compact models do not provide |
| Inductor currents need no unknowns; fluxes and charges are directly available | Voltages and currents are derivatives of the unknowns, so outputs are one order less accurate |
| Removes the classic source-current ringing | Theory in the paper covers two-terminal RLC elements; transistors are an extrapolation |

## 7. Complexity

**CPU.** Unknown count: $n + n_C + n_V$ (here 9, against 8 for full MNA and 4 reduced). Sparsity is the same order as MNA: one KCL row per node. Per step: one Newton solve of the same cost class as MNA. The capacitor inversion $v_C(q)$ adds a scalar solve per capacitor when no closed form exists.

**GPU.** No implementation is known. Structurally it would behave like MNA on a GPU: parallel device evaluation, level-limited sparse factorisation.

## 8. Reference

Shashkov, Cortes Garcia & Egger, "MONA: A magnetic oriented nodal analysis for electric circuits," *Int. J. Circuit Theory and Applications* 50(9):2997–3012, 2022; preprint arXiv:2108.05143.
