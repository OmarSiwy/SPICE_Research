# A02 · DC sweep and DC transfer function (.TF)

**What they compute.** A sweep repeats the operating-point solve while a source or parameter changes. The transfer-function analysis extracts three small-signal DC numbers at one operating point: gain, input resistance, output resistance.

> **Requirements.** Sweep: the same as A01 (R2, R3), plus a good predictor between points. `.TF`: R2 and one factorisation of $G$; an adjoint solve (R5) gives every input-to-output gain at once.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

## 1. DC sweep

**Algorithm.** For each sweep value, run Newton starting from the previous solution. This is the simplest continuation method: the parameter is the homotopy variable.

**Walk-through.** Sweep $u$ from 0 to 3 V in 0.25 V steps, starting at the known point $u = 1$ and stepping outward.

| $u$ (V) | $v_d$ | $v_e$ | $v_o$ | $I_D$ (mA) | $I_E$ (mA) | M1 region | local gain | Newton its |
|---|---|---|---|---|---|---|---|---|
| 0.00 | 4.68644 | 3.97842 | 3.93902 | 0 | 7.91744 | cutoff | 0 | 1 |
| 0.50 | 4.68644 | 3.97842 | 3.93902 | 0 | 7.91744 | cutoff | 0 | 5 |
| 0.75 | 4.40354 | 3.69741 | 3.66080 | 0.07626 | 7.35822 | saturation | −2.1997 | 6 |
| 1.00 | 3.59240 | 2.89261 | 2.86397 | 0.29490 | 5.75659 | saturation | −4.1045 | — |
| 1.25 | 2.35373 | 1.66817 | 1.65166 | 0.62870 | 3.31983 | saturation | −5.4939 | 8 |
| 1.50 | 0.87343 | 0.23819 | 0.23583 | 1.02695 | 0.47402 | triode | −2.8018 | 10 |
| 1.75 | 0.55596 | 0.00811 | 0.00803 | 1.11085 | 0.01614 | triode | −0.1557 | 7 |
| 2.00 | 0.43549 | 0.00010 | 0.00010 | 1.14113 | 0.00021 | triode | −0.0014 | 5 |
| 3.00 | 0.24695 | 0.00000 | 0.00000 | 1.18826 | 0 | triode | 0 | 4 |

Reading the table:

- Below $u = 0.5$ V the MOSFET is off and the output sits at 3.939 V.
- Of the listed points, the gain magnitude is largest at $u = 1.25$ V.
- M1 leaves saturation at $u = 1.47617$ V, where $v_d = u - V_{th} = 0.97617$ V.
- By $u = 1.75$ V, Q1 is essentially off and the output is at ground.
- Iteration counts rise where a device changes region. That is where a real simulator shortens its sweep step.

**When simple sweeping is not enough.** If the transfer curve folds back (a Schmitt trigger, a latch), $dv/du$ becomes infinite and no solution exists just beyond the fold. *Pseudo-arclength continuation* treats $u$ as an unknown too and steps along the curve's arc length, so it can turn the corner. The shared circuit has a single-valued curve, so this is not needed here.

## 2. DC transfer function (.TF)

**Algorithm.** At the operating point, with $G = \partial f/\partial x$:

- **Gain:** $\partial x/\partial u = -G^{-1}\,\partial f/\partial u$. Pick the output component.
- **Output resistance:** inject a unit current at the output node, $G\,z = e_{out}$; then $R_{out} = z_{out}$.
- **Input resistance:** the source voltage divided by the change in source current.

**Walk-through.** $\partial f/\partial u = (g_m, 0, 0, 0) = (1.179620\text{e-3}, 0, 0, 0)$.

Solve $G\,d = (-1.179620\text{e-3},\ 0,\ 0,\ 0)$ by hand:

- Rows 3 and 4: $i_L = d_o/R_L$ and $d_e = d_o + R_si_L = 1.01\,d_o$.
- Row 2: $-0.2226747\,d_d + 0.2236747\,(1.01\,d_o) + d_o/1000 = 0$, so $d_d = 1.019027\,d_o$.
- Row 1: $2.467200\text{e-3}\cdot 1.019027\,d_o - 2.204700\text{e-3}\cdot 1.01\,d_o = -1.179620\text{e-3}$, so $(2.514142 - 2.226747)\text{e-3}\;d_o = -1.179620\text{e-3}$.

Result: $d_o = -4.1045$. In full, $\partial(v_d, v_e, v_o)/\partial u = (-4.182613,\ -4.145563,\ -4.104518)$.

| Quantity | Value | Meaning |
|---|---|---|
| Gain $v_o/u$ | −4.104518 | matches the slope in the sweep table at $u = 1$ |
| $R_{out}$ at `out` (including $R_L$) | 48.0719 Ω | emitter follower plus $R_s$, in parallel with $R_L$ |
| $R_{in}$ at the gate | infinite | the static MOSFET draws no gate current |

**The adjoint shortcut.** Solve $G^T\lambda = e_{out}$ once:

$$\lambda = (3479.526,\ 38.55259,\ 48.07187,\ 0.9519281)$$

Then the gain from *any* source is a dot product: $\partial v_o/\partial u = -\lambda^T\,\partial f/\partial u = -3479.526\cdot 1.179620\text{e-3} = -4.1045$. Each entry of $\lambda$ is a transfer resistance: 1 A injected at node `d` moves the output by 3479.5 V; at node `e` by 38.55 V; at `out` by 48.07 V (that is $R_{out}$ again). This one vector is reused for noise and for sensitivities in A05.

## 3. How formulations differ

| Formulation | Sweep | .TF |
|---|---|---|
| NA, MNA, f/q, tableau | native | native; tableau returns all branch quantities too |
| Loop / hybrid | native | natural for input/output *resistances* |
| Acausal | parameter sweeps by re-initialisation | by symbolic or automatic differentiation |
| State-space, WDF | run to rest for each value: slow | not available without rebuilding |
| Port-Hamiltonian | equilibrium solve per value | linearise the structured form |

## 4. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| Each sweep point is cheap: 1–10 Newton iterations from the neighbour | Plain sweeps fail at folds; arc-length continuation is not in the open-source SPICE programs |
| Shows regions, gain and clipping at a glance | Step size must shrink near region changes |
| `.TF` costs one factorisation and two or three solves | `.TF` is linear and valid only at one point |

## 5. Complexity

**CPU.** Sweep of $N_p$ points: $N_p \times I \times (O(m) + \text{LU})$ with small $I$ because of warm starts; the symbolic factorisation is shared. `.TF`: one LU plus two or three triangular solves, $O(z_{LU})$ each.

**GPU.** Sweep points are sequentially dependent if warm-started, which defeats parallelism. Solving all points *simultaneously* as a batch (with a common, poorer starting guess and more iterations) trades iterations for parallel throughput: all points share one sparsity pattern, so device evaluation and refactorisation run across the batch. `.TF` is too small to matter.

## 6. Where to see it

ngspice `.dc` and `.tf`; Xyce `.DC` and `.STEP`; VACASK `dc`, `dcinc`, `dcxf`.
