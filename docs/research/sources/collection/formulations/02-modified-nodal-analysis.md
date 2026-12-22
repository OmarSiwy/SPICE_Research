# F02 · Modified Nodal Analysis (MNA)

**Idea.** Keep the KCL equations of nodal analysis, and for every element that cannot be written as "current = function of voltages", add its branch current as an extra unknown together with the element's own equation as an extra row.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

## 1. The math

Unknown vector $x = [\,e;\ i_x\,]$: node voltages plus the currents of the "awkward" branches (voltage sources, inductors, anything current-controlled). The system is

$$
\begin{bmatrix} Y & B\\ D & Z\end{bmatrix}\begin{bmatrix}e\\ i_x\end{bmatrix} = \begin{bmatrix}J_s\\ E_s\end{bmatrix}
$$

- top rows: KCL at each node. $B$ has ±1 where an extra branch current enters or leaves a node.
- bottom rows: one branch equation per extra unknown.

Newton works exactly as in nodal analysis, on the bigger vector.

## 2. Representing the custom models: MNA stamps

| Model | Unknowns added | Rows it touches |
|---|---|---|
| RT | none | KCL rows of its two nodes: $\pm 1/R$ |
| CNL | none | KCL rows: $\pm\, dq/dt$ (DC: nothing) |
| LRS | $i_L$ | KCL rows get $\pm i_L$; new row: $v_a - v_b - R_s i_L - d(L i_L)/dt = 0$ |
| SQL | none | row d, columns g, d, s (and row s if not grounded) |
| EM1 | none | rows c, b, e; columns c, b, e |
| V source | $i_V$ | KCL rows get $\pm i_V$; new row: $v_a - v_b = V$ |

The LRS stamp shows the point of MNA. A custom element with its own equation in $v$ and $i$ goes in as one extra row and column, with no internal node:

```
             a     b     iL       RHS (backward Euler)
   a      [  .     .    +1  ]
   b      [  .     .    -1  ]
   iL     [ +1    -1   -(Rs + L/h) ]   [ -(L/h)·iL_old ]
```

## 3. The full system for the shared circuit

Order: $[\,v_g,\ v_{vdd},\ v_d,\ v_e,\ v_o\ \mid\ i_{Vin},\ i_{VDD},\ i_L\,]$. Linearised DC Jacobian:

```
            vg      vvdd        vd              ve             vo    | iVin iVDD  iL
KCL g    [  0        0          0               0              0     |  1    0    0 ]
KCL vdd  [  0      1/RD     -1/RD + gF         -gF             0     |  0    1    0 ]
KCL d    [  gm    -1/RD   1/RD + gds + gπ      -gπ             0     |  0    0    0 ]
KCL e    [  0        0      -(gF + gπ)     1/RE + gF + gπ      0     |  0    0    1 ]
KCL out  [  0        0          0               0            1/RL    |  0    0   -1 ]
Vin      [  1        0          0               0              0     |  0    0    0 ]
VDD      [  0        1          0               0              0     |  0    0    0 ]
L1       [  0        0          0               1             -1     |  0    0   -Rs ]
```

Things to notice:

- **Zero diagonal entries.** Row "KCL g" has a zero in the $v_g$ column, and the source rows have zeros in their own current columns. Plain Gaussian elimination down the diagonal fails; the solver must pivot. This is the price of MNA.
- **Size.** 8 unknowns, 19 nonzeros, against 3 unknowns in nodal analysis.
- **Grounded sources can be removed by hand.** The Vin and VDD rows say $v_g = u$, $v_{vdd} = 5$. Substituting them leaves the reduced system used in the rest of this collection, with $x = [v_d, v_e, v_o, i_L]$:

$$
G = \begin{bmatrix}
\tfrac1{R_D}+g_{ds}+g_\pi & -g_\pi & 0 & 0\\
-(g_F+g_\pi) & \tfrac1{R_E}+g_F+g_\pi & 0 & 1\\
0&0&\tfrac1{R_L}&-1\\
0&-1&1&R_s
\end{bmatrix}
$$

(the L1 row is written with its sign flipped, which changes nothing.)

## 4. Walk-through: first Newton step, reduced 4×4

Guess $x^0 = (3.5,\ 2.8,\ 2.8,\ 2.8\text{ mA})$. Device values are the same as in F01 §4.

$$
G(x^0)=\begin{bmatrix}
2.485750\text{e-3} & -2.223250\text{e-3} & 0 & 0\\
-0.2245482 & 0.2255482 & 0 & 1\\
0&0&1.0\text{e-3}&-1\\
0&-1&1&10
\end{bmatrix},\qquad
f(x^0)=\begin{bmatrix}-2.377454\text{e-5}\\ -2.050211\text{e-4}\\ 0\\ 0.028\end{bmatrix}
$$

Companion form: RHS $= Gx^0 - f = (2.498799\text{e-3},\ -0.1513787,\ 0,\ 0)$.

Solving gives $x^1 = (3.592397,\ 2.892612,\ 2.863973,\ 2.863973\text{ mA})$.

The node voltages match nodal analysis digit for digit. Eliminating $i_L$ from rows 2–4 by hand reproduces the F01 matrix exactly: MNA and NA are the same Newton iteration, with MNA keeping the branch current visible.

Converged: $x = (3.592396546,\ 2.892613149,\ 2.863973415,\ 2.863973415\text{ mA})$.

## 5. What the extra unknowns buy

- $i_L$ is available as an output and as a state for transient analysis.
- $R_s \to 0$ is harmless: the L1 row becomes $v_e - v_o = 0$ at DC.
- $i_{VDD} = -6.051492$ mA comes out of the solve; that is the supply current.
- Current-controlled sources and mutual inductors can reference branch currents directly.

## 6. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| Handles every lumped element with a stamp | Zero diagonals: needs pivoting, which complicates sparse factorisation |
| Still assembled by inspection, device by device | The matrix is not symmetric or definite once sources and transistors are in |
| The standard in SPICE-family simulators | The DAE index is fixed by the topology and can be 2 (see F05) |
| Exposes branch currents | Slightly larger than nodal analysis |

## 7. Complexity

**CPU.**

| Item | Cost |
|---|---|
| Unknowns | $N = n + n_V + n_L$ (here 5 + 2 + 1 = 8, or 4 after removing grounded sources) |
| Nonzeros | $z \approx$ 5 to 10 per unknown in typical circuits (here 19 in the 8×8, 10 in the 4×4) |
| Symbolic analysis (ordering, pattern) | once per topology |
| Numeric refactorisation per Newton iteration | proportional to the flop count of the factors for left-looking LU such as KLU; near-linear in $N$ for typical circuit matrices, $O(N^3)$ worst case |
| Memory | $O(z_{LU})$; circuit matrices usually fill in by less than about 4× |

**GPU.**

| Item | Behaviour |
|---|---|
| Device evaluation and stamping | parallel across devices; the usual first target |
| Refactorisation | columns are grouped into dependency levels and each level runs in parallel. Wall time is at least the number of levels. Circuit matrices are so sparse that there is little work per level |
| Triangular solves | same level structure, same limit |
| Pivoting | dynamic pivoting changes the pattern and is awkward on a GPU; GPU solvers usually reuse a pivot order found on the CPU |

## 8. Where to see it

ngspice (`src/spicelib/devices/*/…load.c` are the stamps), Xyce, Qucsator, VACASK and Cadnip.jl all build MNA systems.

Primary reference: Ho, Ruehli & Brennan, "The modified nodal approach to network analysis," *IEEE Trans. Circuits and Systems* 22(6):504–509, 1975.
