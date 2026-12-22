# F11 · Complementarity (LCP) and nonsmooth formulations

**Idea.** Model switching devices as *ideal*: a diode either conducts with zero voltage drop or blocks with zero current. That "either/or" is written as a complementarity condition, and each time step solves a small problem that decides the on/off pattern directly. No exponentials, no stiffness from very steep curves, no event detection.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

## 1. The math

**Ideal diode.** With current $i$ and reverse voltage $w = -v_D$:

$$0 \le i\ \perp\ w \ge 0\qquad\text{meaning}\qquad i \ge 0,\quad w \ge 0,\quad i\cdot w = 0$$

**Time step.** Discretise the linear rest of the circuit (backward Euler or a θ-method). Eliminating everything except the complementarity variables gives a **Linear Complementarity Problem**:

$$w = M\,z + q,\qquad 0 \le z \perp w \ge 0$$

- $z$: the diode currents (and other "switch" variables) at the new time.
- $M$: the discretised impedance the switches see.
- $q$: what $w$ would be if all switches were open; it holds the history and the sources.

For one diode this is a two-case check. For many, algorithms such as Lemke's pivoting method find the consistent on/off pattern. If the element laws stay inside MNA rather than being eliminated, the result is a *mixed* LCP of the same sparsity as MNA.

## 2. Representing the custom models

| Model | In a complementarity formulation |
|---|---|
| RT, LRS, linear capacitor | part of the linear system that defines $M$ and $q$ |
| CNL | nonlinear storage breaks linearity; either linearise per step or use a nonlinear complementarity solver |
| EM1 | approximate by ideal diodes plus controlled sources: base–emitter as an ideal diode with a fixed drop $V_{on}$ and series $r_e$; collector current $\beta_F i_b$ |
| SQL | piecewise-linear: cutoff / saturation / triode become complementarity pairs between segments |

Smooth exponential or quadratic device laws do not fit. A custom model must be given as **piecewise-linear segments**. That is the central trade: exact switching in exchange for simplified device curves.

## 3. Walk-through: an ideal-diode peak detector

A mini-circuit from the shared parts: source $u(t) = 3\sin(2\pi\cdot 1\text{ kHz}\cdot t)$, an ideal diode, then C = 100 nF (linear) in parallel with R = 10 kΩ to ground. Step $h$ = 50 µs, backward Euler, $v_0 = 0$.

**Derive the scalar LCP.** KCL at the output with diode current $i$:

$$\frac{C}{h}(v_1 - v_0) + \frac{v_1}{R} = i\ \ \Rightarrow\ \ v_1 = M\Big(\frac Ch v_0 + i\Big),\qquad M = \frac{1}{C/h + 1/R} = 476.19\ \Omega$$

Reverse voltage: $w = v_1 - u_1 = M\,i + q$ with $q = 0.952381\,v_0 - u_1$. (The factor 0.952381 is $M\,C/h$: one step of RC decay.)

**Solve it.** If $q \ge 0$: diode off, $i = 0$, $w = q$. Otherwise: diode on, $w = 0$, $i = -q/M$.

| $n$ | $u_n$ (V) | $q$ (V) | $i$ (mA) | $w$ (V) | $v_n$ (V) | diode |
|---|---|---|---|---|---|---|
| 1 | 0.927051 | −0.927051 | 1.946807 | 0 | 0.927051 | on |
| 2 | 1.763356 | −0.880450 | 1.848945 | 0 | 1.763356 | on |
| 3 | 2.427051 | −0.747665 | 1.570096 | 0 | 2.427051 | on |
| 4 | 2.853170 | −0.541692 | 1.137554 | 0 | 2.853170 | on |
| 5 | 3.000000 | −0.282696 | 0.593661 | 0 | 3.000000 | on |
| 6 | 2.853170 | +0.003973 | 0 | 0.003973 | 2.857143 | **off** |
| 7 | 2.427051 | +0.294037 | 0 | 0.294037 | 2.721088 | off |
| 8 | 1.763356 | +0.828157 | 0 | 0.828157 | 2.591513 | off |
| 9 | 0.927051 | +1.541056 | 0 | 1.541056 | 2.468107 | off |
| 10 | 0.000000 | +2.350578 | 0 | 2.350578 | 2.350578 | off |

Check row 1: $q = 0 - 0.927051 < 0$, so on; $i = 0.927051/476.19 = 1.9468$ mA; $v_1 = 476.19\cdot 1.9468\text{ mA} = 0.927051$ V.
Check row 6: $q = 0.952381\cdot 3.0 - 2.853170 = +0.003973 \ge 0$, so off; $v_6 = 0.952381\cdot 3.0 = 2.857143$ V.

The switch-off between steps 5 and 6 needed no event location and no step-size reduction. The sign of $q$ decided it.

## 4. The shared amplifier in piecewise-linear form

For comparison with a smooth-model solution, take the DC bias with:

- Q1 base–emitter: off below $V_{on}$ = 0.65 V, otherwise $v_{be} = V_{on} + r_e i_e$ with $r_e$ = 8 Ω; $i_b = i_e/(\beta_F + 1)$;
- M1 in saturation with $v_{gs}$ fixed: $I_D = I_{D0}(1 + \lambda v_d)$, already linear in $v_d$.

Assume "diode on, MOSFET saturated". Then two linear equations in $(v_d, v_e)$:

$$
\begin{bmatrix}1.500124\text{e-3} & -1.237624\text{e-3}\\ -0.125 & 0.126990\end{bmatrix}
\begin{bmatrix}v_d\\v_e\end{bmatrix} = \begin{bmatrix}1.804455\text{e-3}\\ -0.08125\end{bmatrix}
$$

Solution: $v_d = 3.592140$, $v_e = 2.896033$, $v_{be} = 0.696107$, $i_e = 5.763392$ mA, $v_o = 2.867359$ V.

Check the assumptions: $v_{be} > V_{on}$ ✓, $v_{ds} = 3.59 \ge v_{ov} = 0.5$ ✓. The pattern is consistent, so this is the answer. Had a check failed, Katzenelson's algorithm would move to the neighbouring segment and solve again; an LCP solver does the same search by pivoting.

Against the smooth model's 3.592397 / 2.892613 / 2.863973 V the error is a few millivolts, set entirely by how well two straight lines fit the exponential.

## 5. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| Ideal switches and diodes are exact; no artificially stiff curves | Devices must be piecewise-linear: no exponential or compact-model accuracy |
| Switching instants need no event detection; state jumps are handled | Each step is a combinatorial problem; worst case grows exponentially with the number of switches |
| Fixed, fairly large steps work for power electronics | Low order of accuracy (first order around switching) |
| Well-developed theory (existence, uniqueness for passive circuits) | No small-signal analyses: there is no smooth operating point to linearise in general |

## 6. Complexity

Let $n_c$ be the number of complementarity pairs.

**CPU.**

| Item | Cost |
|---|---|
| Building $M$ | one factorisation of the linear part and $n_c$ solves when the topology is fixed: $O(\text{LU}) + O(n_c\,z_{LU})$ |
| Lemke's method per step | typically $O(n_c)$ pivots of $O(n_c^2)$ each, so about $O(n_c^3)$; worst case exponential |
| Warm start | reusing the previous on/off pattern usually confirms it in one pivot |
| Memory | dense $M$: $O(n_c^2)$; mixed-LCP form keeps MNA sparsity |

**GPU.** Pivoting methods are sequential and branch-heavy: a poor GPU fit. Projected iterative solvers (projected Gauss–Seidel, projected Jacobi, proximal methods) parallelise much better and are used on GPUs in rigid-body simulation, but they converge slowly and to low accuracy. For circuits this is unexplored territory; state it as such.

## 7. Where to see it

SICONOS (INRIA) implements this for switched circuits. Commercial power-electronics simulators use related piecewise-linear state-space switching.

Primary references: Acary, Bonnefon & Brogliato, *Nonsmooth Modeling and Simulation for Switched Circuits*, Lecture Notes in Electrical Engineering 69, Springer, 2011; Katzenelson, "An algorithm for solving nonlinear resistor networks," *Bell System Technical Journal* 44(8):1605–1620, 1965.
