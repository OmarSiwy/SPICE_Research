# F05 · Loop, cutset and hybrid analysis, and the DAE index

**Idea.** Nodal methods use node voltages and KCL. The dual uses *loop currents* and Kirchhoff's voltage law (KVL). Hybrid analysis mixes the two, choosing voltages for some branches and currents for others. The choice of unknowns changes the **index** of the resulting DAE, which is the second topic of this file.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

## 1. The math of loop analysis

1. Draw the circuit graph and pick a **spanning tree**: branches that connect all nodes without forming a loop. The remaining branches are **links**.
2. Each link closes exactly one loop through the tree. That is its **fundamental loop**, and the link current is the loop current.
3. Unknowns: the link currents. Every tree-branch current is a signed sum of link currents.
4. Equations: KVL around each fundamental loop.

For $b$ branches and $n$ nodes there are $b - n$ loops. Every element must be expressible as "voltage = function of current". A current source therefore has to be a link, and its loop current is known rather than solved for.

**Cutset analysis** is the mirror image: tree-branch voltages are the unknowns and KCL is written on fundamental cutsets. Nodal analysis is the special case where every cutset isolates one node.

## 2. Representing the custom models: Thévenin companions

Loop analysis wants current-controlled laws, the opposite of nodal analysis.

| Model | Current-controlled form | Linearised companion |
|---|---|---|
| RT | $v = R\,i$ | resistor |
| LRS | $v = R_s i + L\,di/dt$ | natural: the inductor is current-controlled |
| CNL | $v = v(q)$, $q = \int i\,dt$ | open at DC; charge-controlled in transient |
| SQL (saturation, $v_{gs}$ known) | invert $I_D = \tfrac K2 v_{ov}^2(1+\lambda v)$: $v = \big(i/I_{D0} - 1\big)/\lambda$, with $I_{D0} = \tfrac K2 v_{ov}^2$ | source in series with $r_o = 1/(\lambda I_{D0})$ |
| EM1, b–e branch | $v_{be} = V_T\ln(\beta_F i_b/I_S + 1)$ | source in series with $r_\pi = V_T/i_b$ |
| EM1, c–e branch | $i_c = \beta_F i_b$ (forward active) | a current-controlled current source: must be a link |

The MOSFET inversion needs $\lambda \ne 0$. With $\lambda = 0$ it is an ideal current source and would also have to be a link with a known current. The BJT, awkward in nodal form because of its exponential, is *natural* here: its base–emitter law inverts to a logarithm and its collector is "β times a loop current".

## 3. Loop equations for the shared circuit (DC)

At DC, C1 and the gate carry no current. The remaining graph has nodes {vdd, d, e, out} and 8 branches, so $8 - 4 = 4$ loops.

**Tree:** VDD, RD, Q1 b–e, L1. **Links:** M1 channel, Q1 c–e, RE, RL.

| Loop | Link | Path |
|---|---|---|
| $i_1$ | M1 | ground → VDD → RD → M1 → ground |
| $i_2$ | Q1 c–e | vdd → Q1 c–e → e → back through Q1 b–e and RD |
| $i_3$ | RE | ground → VDD → RD → Q1 b–e → RE → ground |
| $i_4$ | RL | ground → VDD → RD → Q1 b–e → L1 → RL → ground |

Loop 2 is the controlled current source: $i_2 = \beta_F\, i_{be}$. The base–emitter branch carries $i_{be} = i_3 + i_4 - i_2$, so

$$i_2 = \frac{\beta_F}{1+\beta_F}(i_3 + i_4),\qquad i_{be} = \frac{i_3 + i_4}{1+\beta_F},\qquad i_{RD} = i_1 + i_{be}$$

KVL on the three remaining loops:

$$
\begin{aligned}
F_1 &= -V_{DD} + R_D\,i_{RD} + v_M(i_1) = 0\\
F_3 &= -V_{DD} + R_D\,i_{RD} + v_{be}(i_{be}) + R_E\,i_3 = 0\\
F_4 &= -V_{DD} + R_D\,i_{RD} + v_{be}(i_{be}) + (R_s + R_L)\,i_4 = 0
\end{aligned}
$$

Three unknowns, the same count as nodal analysis for this circuit.

## 4. Walk-through: one Newton iteration

**Guess** $(i_1, i_3, i_4) = (0.29,\ 2.8,\ 2.8)$ mA.

**Evaluate.** $I_{D0} = 0.25$ mA. $i_{be} = 5.6/101 = 55.4455$ µA.

- $v_M = (0.29/0.25 - 1)/0.05 = 3.2$ V, $r_o = 1/(0.05\cdot 0.25\text{ mA}) = 80$ kΩ
- $v_{be} = 0.025852\,\ln(100\cdot 55.4455\text{e-6}/10^{-14} + 1) = 0.699070$ V, $r_\pi = V_T/i_{be} = 466.26$ Ω

**Residual (volts).**

$F_1 = -5 + 4000(0.29\text{ mA} + 0.0554455\text{ mA}) + 3.2 = -0.418218$
$F_3 = -5 + 1.381782 + 0.699070 + 2.8 = -0.119147$
$F_4 = -5 + 1.381782 + 0.699070 + 1010\cdot 2.8\text{ mA} = -0.091147$

**Jacobian (ohms).** With $k = 1/(1+\beta_F)$:

$$
J=\begin{bmatrix}
R_D + r_o & R_D k & R_D k\\
R_D & (R_D + r_\pi)k + R_E & (R_D + r_\pi)k\\
R_D & (R_D + r_\pi)k & (R_D + r_\pi)k + R_s + R_L
\end{bmatrix}
=\begin{bmatrix}
84000 & 39.604 & 39.604\\
4000 & 1044.220 & 44.220\\
4000 & 44.220 & 1054.220
\end{bmatrix}
$$

**Solve and update.** $\Delta i = (4.905,\ 92.604,\ 63.964)$ µA.

| $k$ | $i_1$ (mA) | $i_3$ (mA) | $i_4$ (mA) | largest residual |
|---|---|---|---|---|
| 0 | 0.290000 | 2.800000 | 2.800000 | 0.42 V |
| 1 | 0.294905 | 2.892604 | 2.863964 | 9.9e-6 V |
| 2 | 0.294905 | 2.892613 | 2.863973 | 1.3e-13 V |

**Recover the voltages.** $v_d = v_M(i_1) = 3.592397$ V, $v_e = R_E i_3 = 2.892613$ V, $v_o = R_L i_4 = 2.863973$ V, $i_b = 56.9959$ µA, $i_c = 5.699591$ mA. The same operating point as F01–F04.

## 5. The DAE index, and why the formulation changes it

**What the index is.** The index of a DAE is, loosely, how many times some equation must be differentiated before every unknown's derivative can be written down. Index 0 is an ODE. Index 1 means "solve some algebraic equations, then integrate". Index 2 means some unknown equals a *derivative of an input*, which numerical integrators handle badly.

**Topological rule for MNA** (Estévez Schwarz and Tischendorf). For circuits of resistors, capacitors, inductors and independent sources, MNA has index 1 only when there is

- no loop made only of capacitors and voltage sources (a **CV-loop**), and
- no cutset made only of inductors and current sources (an **LI-cutset**);

otherwise it has index 2. The shared circuit has neither, so its MNA system is index 1: nodes `d` and `e` are algebraic, $v_o$ and $i_L$ are differential.

### By-hand example: a CV-loop

Add $C_{gs}$ = 10 pF from gate to ground, directly across Vin. MNA gets one new unknown that matters, $i_{Vin}$:

$$\text{KCL at g:}\quad i_{Vin} + C_{gs}\frac{dv_g}{dt} = 0,\qquad\text{source:}\quad v_g = u(t)$$

So $i_{Vin} = -C_{gs}\,du/dt$: an unknown equal to the derivative of an input. Index 2.

Drive it with the standard stimulus: $u$ ramps by 0.1 V during the first 2 µs, then holds. The exact current is $-10\text{ pF}\cdot 5\times10^4\text{ V/s} = -0.5$ µA during the ramp and 0 afterwards. Integrate by hand with $h$ = 2 µs:

| Step | exact $i_{Vin}$ | backward Euler: $-C\,\Delta u/h$ | trapezoidal: $-2C\,\Delta u/h - i_n$ |
|---|---|---|---|
| 1 (ramp) | −0.5 µA | −0.5 µA | −1.0 µA |
| 2 | 0 | 0 | +1.0 µA |
| 3 | 0 | 0 | −1.0 µA |
| 4 | 0 | 0 | +1.0 µA |

The trapezoidal rule rings at ±1 µA forever. Nothing damps it, because the rule has no numerical damping and the variable has no dynamics of its own. Node voltages stay correct; the error lives entirely in the index-2 variable. This is the classic "trapezoidal ringing" on source and capacitor currents, and it also wrecks step-size control based on those variables.

### What hybrid analysis does differently

Put the voltage source in the tree. $C_{gs}$ then closes a loop through the tree, so it is a link, and its voltage is fixed by the tree: $v_{C} = u(t)$. The hybrid equations are written only for tree capacitor voltages and link inductor currents. $C_{gs}$ is neither, so it drops out of the system to be integrated. Its current is computed afterwards as an output.

Results from the literature, stated as their authors state them:

- For linear time-invariant RLC circuits, the hybrid equations have index at most 1 for any admissible partition, and index 0 exactly when a "resistor-acyclic" condition holds (Takamatsu and Iwata).
- For linear time-invariant circuits with dependent sources, a suitable hybrid partition never gives a higher index than MNA; they show a circuit where MNA is index 3 and hybrid analysis index 2.

The cost: choosing the partition is a combinatorial optimisation problem, where MNA needs no choices at all.

## 6. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| Natural for current-controlled elements: inductors, ideal voltage sources, β-controlled sources | Needs a tree and loop search; not assembled by simple stamping |
| Few unknowns for circuits with many nodes and few meshes | Voltage-controlled devices need inversion or Thévenin conversion |
| Hybrid partitions can lower the DAE index | Partition choice is extra work and theory for nonlinear circuits is harder |
| Clarifies *why* some MNA variables ring | Almost no production simulator uses it |

## 7. Complexity

**CPU.**

| Item | Cost |
|---|---|
| Spanning tree and fundamental loops | $O(b + n)$ for the tree; loop matrix has $O(b\cdot\text{depth})$ entries |
| Unknowns | $b - n$ loops (minus known current-source loops); here 3 |
| Matrix density | each loop equation touches every loop sharing a tree branch. Long shared tree paths (like VDD–RD here, shared by all loops) make the matrix **denser** than MNA |
| Factorisation | can approach dense $O(N^3)$ for large circuits with a poor tree |
| Index-minimising hybrid partition | Takamatsu and Iwata give an $O(n)$ algorithm for the index-zero test in the RLC case |

**GPU.** Nothing specific is published. Device evaluation parallelises as in any formulation. The denser loop matrix is friendlier to dense GPU linear algebra than MNA's very sparse one, but it is also larger in nonzeros, so there is no clear win. Treat it as unexplored.

## 8. Where to see it

Textbooks (Chua & Lin; Vlach & Singhal). Research: Takamatsu & Iwata, "Index characterization of differential-algebraic equations in hybrid analysis for circuit simulation," *Int. J. Circuit Theory and Applications* 38(4):419–440, 2010 (technical report METR 2008-10); Iwata, Takamatsu & Tischendorf, *Mathematics of Computation* 81:923–939, 2012; Estévez Schwarz & Tischendorf, "Structural analysis of electric circuits and consequences for MNA," *Int. J. Circuit Theory and Applications* 28(2):131–162, 2000.
