# F04 · Sparse Tableau Analysis (STA)

**Idea.** Do no algebra by hand at all. Keep *every* branch current, *every* branch voltage and *every* node voltage as an unknown, and write KCL, KVL and each element's own law as separate rows. The matrix is large but almost empty.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

## 1. The math

Let $A$ be the node-to-branch incidence matrix ($+1$ where a branch leaves a node, $-1$ where it enters). With branch currents $i$, branch voltages $v$ and node voltages $e$:

$$
\begin{bmatrix} A & 0 & 0\\ 0 & I & -A^T\\ K_i & K_v & 0\end{bmatrix}
\begin{bmatrix} i\\ v\\ e\end{bmatrix} =
\begin{bmatrix}0\\0\\s\end{bmatrix}
$$

- Row block 1: KCL, $A\,i = 0$.
- Row block 2: KVL, $v = A^T e$.
- Row block 3: one constitutive equation per branch, $K_i i + K_v v = s$ (linearised at the current Newton iterate if the element is nonlinear).

Size: $2b + n$ unknowns for $b$ branches and $n$ nodes.

## 2. Representing the custom models

Each device contributes only rows in block 3. No stamping into node equations is needed, and *any* relation between a branch's $v$ and $i$ is allowed.

| Model | Branch row(s) |
|---|---|
| RT | $R\,i - v = 0$ |
| CNL | DC: $i = 0$. Transient (BE): $i - [q(v) - q_{old}]/h = 0$ |
| LRS | DC: $R_s i - v = 0$. Transient: $(R_s + L/h)\,i - v = (L/h)\,i_{old}$ |
| SQL | gate branch: $i = 0$. Channel branch: $i - g_m v_{gs} - g_{ds}v_{ds} = I_D - g_m v_{gs}^k - g_{ds}v_{ds}^k$ |
| EM1 | two branches (b–e and c–e), each with a row in $v_{be}$ and $v_{ce}$ |
| V source | $v = V$ |

## 3. The tableau for the shared circuit

Nodes: g, vdd, d, e, out ($n$ = 5). Branches ($b$ = 11):

| # | Branch | From → to |
|---|---|---|
| 1 | Vin | g → 0 |
| 2 | VDD | vdd → 0 |
| 3 | RD | vdd → d |
| 4 | M1 gate | g → 0 |
| 5 | M1 channel | d → 0 |
| 6 | Q1 base–emitter | d → e |
| 7 | Q1 collector–emitter | vdd → e |
| 8 | RE | e → 0 |
| 9 | L1 | e → out |
| 10 | C1 | out → 0 |
| 11 | RL | out → 0 |

$$
A=\begin{array}{c|ccccccccccc}
 & 1&2&3&4&5&6&7&8&9&10&11\\\hline
g   & 1&0&0&1&0&0&0&0&0&0&0\\
vdd & 0&1&1&0&0&0&1&0&0&0&0\\
d   & 0&0&-1&0&1&1&0&0&0&0&0\\
e   & 0&0&0&0&0&-1&-1&1&1&0&0\\
out & 0&0&0&0&0&0&0&0&-1&1&1
\end{array}
$$

Unknowns: 11 currents + 11 voltages + 5 node voltages = **27**. The assembled matrix has **62 nonzeros**, a density of 8.5%. Compare: reduced MNA has 4 unknowns and 10 nonzeros.

## 4. Walk-through: the same Newton step as F01 and F02

Linearise at $(v_d, v_e, v_o) = (3.5, 2.8, 2.8)$ and fill block 3:

| Branch | Row |
|---|---|
| 1 | $v_1 = 1.0$ |
| 2 | $v_2 = 5.0$ |
| 3 | $4000\,i_3 - v_3 = 0$ |
| 4 | $i_4 = 0$ |
| 5 | $i_5 - 1.175\text{e-3}\,v_4 - 1.25\text{e-5}\,v_5 = 0.29375\text{e-3} - 1.175\text{e-3} - 4.375\text{e-5}$ |
| 6 | $i_6 - 2.22325\text{e-3}\,v_6 = 57.4755\text{e-6} - 2.22325\text{e-3}\cdot 0.7$ |
| 7 | $i_7 - 0.222325\,v_6 = 5.747546\text{e-3} - 0.222325\cdot 0.7$ |
| 8 | $1000\,i_8 - v_8 = 0$ |
| 9 | $10\,i_9 - v_9 = 0$ |
| 10 | $i_{10} = 0$ |
| 11 | $1000\,i_{11} - v_{11} = 0$ |

Solving the 27×27 system gives

- node voltages $e = (1.0,\ 5.0,\ 3.592397,\ 2.892612,\ 2.863973)$,
- branch currents $i_3 = 0.351901$ mA, $i_5 = 0.294905$ mA, $i_6 = 56.9959$ µA, $i_7 = 5.699589$ mA, $i_8 = 2.892612$ mA, $i_9 = i_{11} = 2.863973$ mA, $i_2 = -6.051490$ mA.

The node voltages are identical to the first iterate of nodal analysis and MNA. The tableau also hands back every branch current and voltage with no extra work.

## 5. How the tableau collapses to MNA

For voltage-controlled branches, block 3 reads $i = Y_b v + J_b$. Substituting block 2 ($v = A^T e$) and then block 1 ($Ai = 0$):

$$A\,Y_b\,A^T\,e = -A\,J_b$$

That is nodal analysis. Leaving the non-voltage-controlled branch currents un-eliminated gives MNA. A good sparse solver performs these eliminations automatically, because the trivial rows of the tableau are picked first as pivots. STA and MNA therefore do about the same arithmetic; STA simply postpones the choice of what to eliminate.

## 6. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| Any element whatsoever: no restriction on the form of the branch law | Largest system: $2b + n$ unknowns |
| All branch currents and voltages are outputs | Depends completely on a good sparse solver and ordering |
| Sensitivity to any element parameter is immediate, since each parameter sits in one row | Many structurally zero diagonal entries: pivoting is unavoidable |
| Good for symbolic and theoretical work | Rarely used directly in production simulators today |

## 7. Complexity

**CPU.**

| Item | Cost |
|---|---|
| Unknowns | $2b + n$ (here 27) |
| Nonzeros | about $2\,\mathrm{nnz}(A) + b + $ (branch-law entries) $= O(b)$ (here 62) |
| Factorisation | with a Markowitz-style ordering the trivial rows are eliminated at $O(1)$ each, leaving a core the size of the MNA matrix. Total work is MNA's plus $O(b)$ |
| Memory | $O(b)$ for the matrix; factors comparable to MNA plus $O(b)$ |

**GPU.** The many trivial pivots all belong to the first few dependency levels and can be eliminated in parallel, so the tableau is not worse than MNA on a GPU in principle. In practice the larger index arrays and the irregular access pattern cost memory bandwidth, and there is no published GPU simulator built on the tableau. Treat a GPU tableau as a research idea.

## 8. Where to see it

Historically: IBM's ASTAP. Today the idea survives inside equation-based tools (F07), which also start from "all equations, all variables" and reduce symbolically instead of numerically.

Primary reference: Hachtel, Brayton & Gustavson, "The sparse tableau approach to network analysis and design," *IEEE Trans. Circuit Theory* 18(1):101–113, 1971.
