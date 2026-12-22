# A05 · Noise and sensitivity: the adjoint method

**What they compute.** *Noise analysis:* the output noise spectrum and each device's share of it. *Sensitivity analysis:* how an output changes when each parameter changes. Both ask "how does the output respond to a small disturbance at many different places?", and both are answered with one extra solve of the **transposed** system.

> **Requirements.** R2 (Jacobians). R5: a transposed solve with the existing factors. Noise adds R1 and R6 (the complex matrix $G + j\omega C$) and R7 (each device declares its noise sources). Sensitivity adds parameter derivatives $\partial f/\partial p$ from each device.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

## 1. The adjoint idea

Let $Y$ be the system matrix ($G$ at DC, $G + j\omega C$ in AC). A disturbance $s$ on the right-hand side changes the solution by $Y^{-1}s$. The change at the output is

$$\delta v_{out} = e_{out}^T\,Y^{-1}s = \big(Y^{-T}e_{out}\big)^Ts = y^Ts$$

Solve $Y^Ty = e_{out}$ **once**. Then the effect of any disturbance is a dot product with $y$. One solve replaces one solve per source.

Entry $y_k$ is the transfer from a unit disturbance in equation $k$ to the output: a transimpedance for a current injected at a node, a voltage gain for a voltage inserted in a branch.

## 2. Noise analysis

**Algorithm, per frequency.**

1. Factor $Y = G + j\omega C$. Solve $Y^Ty = e_{out}$.
2. For each noise source with spectral density $S_k$ connected between rows $a$ and $b$: its transfer is $y_a - y_b$ (or $y_a$ if one end is at AC ground).
3. Sources are uncorrelated, so powers add: $S_{out} = \sum_k |T_k|^2S_k$.
4. Input-referred noise $= \sqrt{S_{out}}/|H|$.

**Noise sources of the shared circuit** ($4kT = 1.6568\times10^{-20}$ J):

| Source | Density | Injected at |
|---|---|---|
| RD thermal | $4kT/R_D = 4.1419\text{e-24}$ A²/Hz | row d |
| RE thermal | $4kT/R_E = 1.6568\text{e-23}$ A²/Hz | row e |
| RL thermal | $4kT/R_L = 1.6568\text{e-23}$ A²/Hz | row out |
| Rs thermal | $4kTR_s = 1.6568\text{e-19}$ V²/Hz | branch row of L1 |
| M1 channel | $4kT\gamma g_m = 1.3029\text{e-23}$ A²/Hz | row d |
| Q1 collector shot | $2qI_C = 1.8264\text{e-21}$ A²/Hz | row e (collector is at AC ground) |
| Q1 base shot | $2qI_B = 1.8264\text{e-23}$ A²/Hz | between rows d and e |

**Walk-through at 1 kHz.** The adjoint solution:

$$y = (3489.35 - j157.21,\ \ 38.661 - j1.742,\ \ 48.478 + j3.826,\ \ 0.95461 - j0.04301)$$

| Source | $S_k$ | $\lvert T_k\rvert^2$ | contribution (V²/Hz) | share |
|---|---|---|---|---|
| RD thermal | 4.1419e-24 | 1.2200e7 | 5.0533e-17 | 11.74% |
| RE thermal | 1.6568e-23 | 1.4977e3 | 2.4814e-20 | 0.01% |
| RL thermal | 1.6568e-23 | 2.3647e3 | 3.9178e-20 | 0.01% |
| Rs thermal | 1.6568e-19 | 0.91314 | 1.5129e-19 | 0.04% |
| M1 channel | 1.3029e-23 | 1.2200e7 | 1.5896e-16 | 36.94% |
| Q1 collector shot | 1.8264e-21 | 1.4977e3 | 2.7354e-18 | 0.64% |
| Q1 base shot | 1.8264e-23 | 1.1931e7 | 2.1791e-16 | 50.64% |
| **Total** | | | **4.3035e-16** | |

- Output noise: $\sqrt{4.3035\text{e-16}} = 20.74$ nV/√Hz.
- Gain at 1 kHz: 4.1203. Input-referred noise: 5.035 nV/√Hz.

One row by hand (RD): $|y_1|^2 = 3489.35^2 + 157.21^2 = 1.2200\text{e}7$; times 4.1419e-24 gives 5.053e-17.

**Reading the result.** Node `d` has a transimpedance of 3.5 kΩ to the output; nodes `e` and `out` only about 40–50 Ω. So anything injecting current at the high-impedance node dominates: the base shot noise (half the total), then the MOSFET channel, then RD. The collector shot noise is 100 times larger as a current but lands on a low-impedance node and contributes under 1%.

At 13.9 kHz, near the response peak, the total rises to 32.98 nV/√Hz but the input-referred value stays at 5.036 nV/√Hz: the filter amplifies signal and noise alike.

Summing the contributions computed the slow way (one forward solve per source) gives the same totals, 4.3035e-16 and 1.0876e-15 V²/Hz.

## 3. Sensitivity analysis

**Algorithm (DC).** Differentiate the converged equations $f(x, p) = 0$:

- **Direct:** $G\,\dfrac{\partial x}{\partial p} = -\dfrac{\partial f}{\partial p}$. One solve per parameter; gives the sensitivity of *every* unknown.
- **Adjoint:** solve $G^T\lambda = e_{out}$ once; then $\dfrac{\partial v_o}{\partial p} = -\lambda^T\dfrac{\partial f}{\partial p}$ for every parameter. One solve per *output*.

The adjoint vector is the one from A02: $\lambda = (3479.526,\ 38.55259,\ 48.07187,\ 0.9519281)$.

**Walk-through.** Each device supplies $\partial f/\partial p$ for its own parameters.

- $R_D$: only row 1 depends on it. $\partial f_1/\partial R_D = -(v_d - V_{DD})/R_D^2 = 1.407603/1.6\text{e}7 = 8.7975\text{e-8}$. So $\partial v_o/\partial R_D = -3479.526\cdot 8.7975\text{e-8} = -3.0611\text{e-4}$ V/Ω.
- $V_{th}$: $\partial I_D/\partial V_{th} = -g_m$, so $\partial f_1/\partial V_{th} = -1.17962\text{e-3}$ and $\partial v_o/\partial V_{th} = +4.1045$ V/V. (The same magnitude as the gain, as it must be: shifting the threshold is the same as shifting the gate voltage the other way.)

| Parameter | $\partial v_o/\partial p$ (adjoint) | finite-difference check | normalised $p\cdot\partial v_o/\partial p$ |
|---|---|---|---|
| $R_D$ | −3.061120e-4 V/Ω | −3.061120e-4 | −1.2245 V |
| $R_E$ | +1.115177e-4 V/Ω | +1.115177e-4 | +0.1115 V |
| $R_L$ | +1.376766e-4 V/Ω | +1.376766e-4 | +0.1377 V |
| $R_s$ | −2.726297e-3 V/Ω | −2.726297e-3 | −0.0273 V |
| $K$ | −513.0647 V/(A/V²) | −513.0647 | −1.0261 V |
| $V_{th}$ | +4.104518 V/V | +4.104518 | +2.0523 V |
| $\lambda$ | −3.124959 V/(1/V) | −3.124959 | −0.1562 V |
| $I_S$ | +2.361258e12 V/A | +2.361258e12 | +0.0236 V |
| $\beta_F$ | +1.961214e-3 V | +1.961214e-3 | +0.1961 V |
| $V_{DD}$ | +0.869882 V/V | +0.869882 | +4.3494 V |

The normalised column reads as "volts of output change per 100% parameter change". The output is most sensitive to the supply, the threshold voltage, $R_D$ and $K$; almost indifferent to $I_S$ and $R_s$. The direct method gives identical numbers.

**Transient and AC sensitivities.** The same idea applied along a trajectory: the direct method integrates a sensitivity system alongside the circuit on the same time steps; the adjoint method integrates backwards in time after the forward run and needs the Jacobians of every step stored (R8). For AC the matrix is $G + j\omega C$ and both $\partial f/\partial p$ and $\partial q/\partial p$ are needed.

## 4. Direct or adjoint?

| | Direct | Adjoint |
|---|---|---|
| Solves needed | one per parameter | one per output |
| Best when | few parameters, many outputs or whole waveforms | many parameters, few scalar outputs (noise, optimisation objectives) |
| Transient memory | none extra | Jacobian history for the backward pass |

## 5. How formulations differ

| Formulation | Noise | Sensitivity |
|---|---|---|
| MNA, f/q | native: devices carry noise sources; the transposed solve reuses the factors | native |
| Sparse tableau | native; every element parameter sits in one row, so $\partial f/\partial p$ is trivial | the formulation was designed with this in mind |
| NA | works if noise stamps exist | works |
| Loop / hybrid | possible with voltage-noise sources in loops | possible |
| Acausal | no device noise models in the standard libraries | automatic differentiation, forward or adjoint |
| State-space, WDF, pH | not available: device-level $G$, $C$ and noise sources are not exposed | only by automatic differentiation through the time-stepping recursion |

## 6. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| Noise: one extra solve per frequency yields every contribution | Small-signal only: no noise folding from large signals (see A09) |
| Sensitivity: exact derivatives, no step-size tuning | Needs $\partial f/\partial p$ from every model: hand-coded models often lack it |
| Adjoint cost is independent of the number of parameters | Transient adjoint needs storage proportional to the number of time steps |
| Per-device breakdown tells the designer what to fix | Gradients are ill-defined across switching events |

A caution on tools: ngspice's `.sens` perturbs each parameter and re-solves, which is finite differencing rather than an analytic adjoint, and its manual warns that very small sensitivities may be missed. Xyce implements direct and adjoint sensitivities analytically for DC, transient and AC.

## 7. Complexity

**CPU.**

| Analysis | Cost |
|---|---|
| Noise | $N_f \times (\text{complex LU} + 1\text{ transposed solve} + O(n_{src}))$ |
| DC sensitivity, direct | $\text{LU} + P$ solves $= O(\text{LU} + P\,z_{LU})$ |
| DC sensitivity, adjoint | $\text{LU} + 1$ solve $+ P$ sparse dot products $= O(\text{LU} + z_{LU} + P)$ |
| Transient sensitivity, direct | $P$ extra solves per time step: $O(T_s\,P\,z_{LU})$ |
| Transient sensitivity, adjoint | one backward sweep, $O(T_s\,z_{LU})$ time, **$O(T_s\,z)$ memory** for stored Jacobians (or checkpointing: less memory, about twice the time) |

**GPU.** The $P$ right-hand sides of the direct method are a natural batch: one factorisation, many triangular solves in parallel. Noise sweeps batch over frequency as in A04. The transient adjoint's stored Jacobian history is a memory-capacity problem on a GPU; checkpointing schemes move the trade toward recomputation.

## 8. Where to see it

ngspice `.noise` (per-device contributions), `.sens` (perturbation-based); Xyce `.NOISE`, `.SENS` (direct and adjoint; transient adjoint as a backward post-process); Cadnip.jl (forward-mode automatic differentiation through the MNA stamps); Qucsator (noise through correlation matrices).

Primary references: Director & Rohrer, "The generalized adjoint network and network sensitivities," *IEEE Trans. Circuit Theory* 16(3):318–323, 1969; Rohrer, Nagel, Meyer & Weber, "Computationally efficient electronic-circuit noise calculations," *IEEE J. Solid-State Circuits* 6(4):204–213, 1971; Hocevar, Yang, Trick & Epler, "Transient sensitivity computation for MOSFET circuits," *IEEE Trans. CAD* 4(4):609–620, 1985.
