# F01 · Nodal Analysis (NA)

**Idea.** Write Kirchhoff's current law (KCL) at every node except ground, with node voltages as the only unknowns. Every element must be expressible as "current = function of node voltages".

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

## 1. The math

For a circuit with $n$ non-ground nodes:

1. Unknowns: $e = [e_1 \dots e_n]$, the node voltages.
2. For node $k$: sum of currents leaving through every attached element = 0.
3. Nonlinear elements make this a nonlinear system $F(e) = 0$. Solve with Newton–Raphson:

$$J(e^k)\,\Delta e = -F(e^k),\qquad e^{k+1} = e^k + \Delta e,\qquad J = \partial F/\partial e$$

SPICE writes the same step as a *linear circuit* solve, $J\,e^{k+1} = J e^k - F(e^k)$. Each nonlinear device becomes a conductance in parallel with a current source: its **companion model**.

## 2. Representing the custom models: stamps

A stamp is the pattern a device adds to $J$ and to the right-hand side (RHS). For a two-terminal device between nodes $a$ and $b$ with conductance $g$ and equivalent source $I_{eq} = i(v^k) - g\,v^k$:

```
          a    b      RHS
     a [ +g   -g ]   [-Ieq]
     b [ -g   +g ]   [+Ieq]
```

| Model | DC stamp | Notes |
|---|---|---|
| RT | $g = 1/R$, $I_{eq} = 0$ | linear |
| CNL | nothing (open) | in transient: $g = c(v)/h$ plus a history source, see §5 |
| LRS | $g = 1/R_s$ | only possible because $R_s \ne 0$ |
| SQL | $g_{ds}$ between d and s; $g_m$ in row d, column g; $I_{eq} = I_D - g_m v_{gs} - g_{ds} v_{ds}$ | a voltage-controlled current source |
| EM1 | two junction conductances and two controlled sources, built from $g_F$, $g_R$ | 3 terminals → a 3×3 stamp |

**What NA cannot stamp.** An ideal voltage source or an ideal inductor at DC has no "current as a function of voltage". Here the two sources are grounded, so their nodes are simply *known* and move to the RHS. An ungrounded ideal source, or $R_s = 0$, would need MNA (file F02).

## 3. Equations for the shared circuit

Known: $v_g = 1.0$ V, $v_{vdd} = 5$ V. Unknown: $e = [v_d, v_e, v_o]$. At DC the capacitor is open and L1 is the conductance $1/R_s$.

$$
F(e)=\begin{bmatrix}
(v_d - 5)/R_D + I_D(1.0,\ v_d) + I_B\\
v_e/R_E - I_E + (v_e - v_o)/R_s\\
(v_o - v_e)/R_s + v_o/R_L
\end{bmatrix}=0
$$

$$
J=\begin{bmatrix}
\tfrac1{R_D}+g_{ds}+g_\pi & -g_\pi & 0\\
-(g_F + g_\pi) & \tfrac1{R_E}+\tfrac1{R_s}+g_F+g_\pi & -\tfrac1{R_s}\\
0 & -\tfrac1{R_s} & \tfrac1{R_s}+\tfrac1{R_L}
\end{bmatrix},\qquad g_\pi = g_F/\beta_F
$$

(The reverse-junction terms $g_R$ are about $10^{-36}$ S here and are left out of the display.)

## 4. Walk-through: one Newton iteration by hand

**Guess** $e^0 = (3.5,\ 2.8,\ 2.8)$ V.

**Step 1: evaluate the devices.**

- M1: $v_{ov} = 0.5$, $v_{ds} = 3.5 \ge 0.5$ → saturation.
  $I_D = \tfrac12(2\text{m})(0.25)(1 + 0.05\cdot 3.5) = 0.29375$ mA, $g_m = 1.175$ mS, $g_{ds} = 12.5$ µS.
- Q1: $v_{be} = 0.7$, $v_{bc} = -1.5$.
  $I_F = 10^{-14}(e^{0.7/0.025852} - 1) = 5.747546$ mA, $g_F = I_F/V_T = 222.325$ mS,
  $I_B = 57.4755$ µA, $I_E = 5.805021$ mA, $g_\pi = 2.22325$ mS.

**Step 2: residual.**

$F_1 = -0.375 + 0.29375 + 0.0574755 = -0.0237745$ mA
$F_2 = 2.8 - 5.805021 + 0 = -3.005021$ mA
$F_3 = 0 + 2.8 = 2.8$ mA

**Step 3: Jacobian** (siemens).

$$J=\begin{bmatrix}2.48575\text{e-3} & -2.22325\text{e-3} & 0\\ -0.224548 & 0.325548 & -0.1\\ 0 & -0.1 & 0.101\end{bmatrix}$$

**Step 4: solve $J\Delta e = -F$ by elimination.**

- Row 3: $\Delta_o = 0.990099\,\Delta_e - 0.0277228$.
- Into row 2: $-0.224548\,\Delta_d + 0.226538\,\Delta_e = 2.32741\text{e-4}$.
- Row 1: $\Delta_d = 0.00956433 + 0.894398\,\Delta_e$.
- Combine: $0.025703\,\Delta_e = 2.38039\text{e-3}$ → $\Delta_e = 0.092612$, $\Delta_d = 0.092397$, $\Delta_o = 0.063972$.

**Step 5: update.** $e^1 = (3.592397,\ 2.892612,\ 2.863973)$ V.

**The same step in companion form.** RHS $= Je^0 - F = (2.498799\text{e-3},\ -0.1513787,\ 0)$. The first entry is three sources added by hand: $V_{DD}/R_D = 1.25$ mA, minus the MOSFET's $I_D - g_{ds}v_d = 0.25$ mA, plus the base junction's $g_\pi v_{be} - I_B = 1.498799$ mA.

**All iterations.**

| $k$ | $v_d$ | $v_e$ | $v_o$ | largest residual |
|---|---|---|---|---|
| 0 | 3.500000000 | 2.800000000 | 2.800000000 | 3.0e-3 A |
| 1 | 3.592396609 | 2.892612314 | 2.863972588 | 2.0e-7 A |
| 2 | 3.592396546 | 2.892613149 | 2.863973415 | 3.5e-12 A |
| 3 | 3.592396546 | 2.892613149 | 2.863973415 | 8e-17 A |

The residual roughly squares each time. That is Newton's quadratic convergence.

## 5. NA in transient

Discretise in time first, then each storage element becomes a conductance plus a history source, and the DC machinery is reused. With backward Euler and step $h$ = 2 µs:

- CNL: $i^{n+1} = [q(v^{n+1}) - q(v^n)]/h$ → conductance $c(v)/h$ = 128.64 nF / 2 µs = 64.32 mS.
- LRS: $i_L^{n+1} = \dfrac{v_e - v_o + (L/h)\,i_L^n}{R_s + L/h}$ → conductance $1/510$ = 1.9608 mS, with a history source of $0.98039\,i_L^n$.

The first step of the step response gives $(v_d, v_e, v_o) = (3.154515,\ 2.461078,\ 2.851391)$ V, identical to MNA (see `analyses/03`).

## 6. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| Smallest system: one unknown per node | No ideal voltage sources (unless grounded), no ideal inductors at DC, no current-controlled elements |
| Matrix is assembled by inspection | Inductor currents are not unknowns, so anything that needs them (flux-based models, current-controlled sources) needs extra work |
| For RC circuits $J$ is symmetric and diagonally dominant | Floating nodes make $J$ singular |

## 7. Complexity

**CPU.**

| Item | Cost |
|---|---|
| Unknowns | $N = n$ (here 3) |
| Device evaluation per iteration | $O(m)$; the expensive part for small circuits |
| Assembly | $O(z)$, with $z \approx$ a few entries per device |
| Sparse LU | about linear in $z_{LU}$ when fill is low; worst case $O(N^3)$ time, $O(N^2)$ memory |
| Memory | $O(z_{LU})$ for factors, $O(N)$ for vectors |

**GPU.**

| Item | Behaviour |
|---|---|
| Device evaluation | data-parallel: all instances of one model in one kernel, about $O(m/p)$ wall time |
| Assembly | scatter-add; needs precomputed index maps and conflict handling when two devices hit the same matrix entry |
| Sparse LU | limited by the dependency depth of the elimination, not by $p$ |
| This circuit | 3 unknowns: kernel-launch overhead exceeds the entire solve. A GPU only pays off across many copies (Monte Carlo, corners) |

## 8. Where to see it

Gnucap's manual describes its core as nodal analysis with Newton iteration and LU. Lcapy and SLiCAP use nodal forms for symbolic work.

Primary references: Chua & Lin, *Computer-Aided Analysis of Electronic Circuits* (1975); Nagel, *SPICE2*, UCB ERL-M520 (1975).
