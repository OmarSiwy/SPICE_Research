# A09 · Periodic small-signal analyses: PAC, PXF, PNOISE

**What they compute.** AC and noise analysis around a *periodically moving* operating point instead of a fixed one. This is what describes frequency conversion: mixers, samplers, switched-capacitor filters, and noise folding in any strongly driven circuit.

> **Requirements.** R8 is mandatory: $G(t)$ and $C(t)$ stored over one period of a converged periodic steady state (from A07 or A08). R1, R2, R6. PXF and PNOISE add R5 (adjoint solve). PNOISE adds R7 with *bias-dependent* noise densities along the period. R9 for large circuits.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

## 1. The idea

Linearise the circuit around the periodic solution $x_s(t)$:

$$\frac{d}{dt}\big(C(t)\,\delta x\big) + G(t)\,\delta x = b(t)\,\delta u,\qquad G(t) = \frac{\partial f}{\partial x}\Big|_{x_s(t)},\quad C(t) = \frac{\partial q}{\partial x}\Big|_{x_s(t)}$$

The coefficients repeat with the pump frequency $f_0$. A small input at frequency $f_s$ is multiplied by these periodic coefficients, so the response contains

$$f_s + k f_0,\qquad k = 0, \pm1, \pm2, \dots$$

Each $k$ is a **sideband**. Write $\delta x(t) = p(t)\,e^{j\omega_st}$ with $p(t)$ periodic. Then

$$\Big(\frac{d}{dt} + j\omega_s\Big)\big(C(t)\,p\big) + G(t)\,p = b(t)$$

Discretise $p$ at the same $S$ time samples as the steady state: one complex linear system of size $NS$. The Fourier coefficients $P_k$ of the solution are the gains to each sideband. Arranged by harmonics, the system matrix is the **conversion matrix**.

| Analysis | Question | Method |
|---|---|---|
| PAC | one input → all sidebands at all nodes | forward solve |
| PXF | all inputs at all sidebands → one output | adjoint (transposed) solve |
| PNOISE | total output noise including folding | PXF transfers × noise densities along the period |
| PSP, PSTB | S-parameters and loop gain of a periodically driven circuit | built on PAC |

## 2. Walk-through: PAC on the shared circuit

Pump: $u = 1 + 0.1\cos(2\pi\cdot 10\text{ kHz}\cdot t)$. Small signal: 1 kHz at the gate. Steady state from harmonic balance with $K$ = 8 (17 samples).

**What varies over the period.** The MOSFET transconductance $g_m(t)$ has mean 1.17717 mS and a 10 kHz component of 0.110314 mS (as a Fourier coefficient). Q1's $g_F(t)$ swings between 36 and 410 mS. C1's capacitance moves between 122.5 and 134.3 nF.

**Hand estimate of the mixing.** The MOSFET converts the gate signal to current through $g_m(t)$. Its 10 kHz coefficient shifts a 1 kHz input to 9 and 11 kHz with a conversion transconductance of 0.110 mS, about 9% of the direct path. Node `d` sees about 3.5 kΩ, so each sideband should appear at `d` with a gain near 0.39.

**Solve.** One 68×68 complex system at $\omega_s = 2\pi\cdot 1$ kHz.

| Sideband | Frequency | gain to $v_o$ | magnitude | brute-force transient |
|---|---|---|---|---|
| $k = 0$ | 1 kHz | −4.04385 + j0.18903 | 4.04826 | 4.04825 |
| $k = -1$ | 9 kHz | −0.35960 − j0.18204 | 0.40305 | 0.40304 |
| $k = +1$ | 11 kHz | −0.34413 + j0.31948 | 0.46957 | 0.46956 |
| $k = -2$ | 19 kHz | | 0.01708 | 0.01708 |
| $k = +2$ | 21 kHz | | 0.00535 | 0.00536 |

The brute-force column is a transient simulation with both tones present (a 1 mV signal at 1 kHz), run for 6 ms and Fourier-analysed over the last millisecond. It agrees with PAC to five digits and costs 24,000 time steps, against one linear solve.

**Reading the result.**

- The direct gain dropped from 4.1203 (ordinary AC, A04) to 4.0483: the pump lowers the *average* gain by 1.7%. Ordinary AC cannot see this.
- The 9 and 11 kHz sidebands are 10–12% of the direct output, in line with the hand estimate after the filter's gain near resonance is applied.

**The cost of a sharp steady state.** With the stronger pump $A$ = 0.2, where Q1 cuts off each cycle (A07 §3), the PAC result converges slowly with the number of harmonics:

| $K$ | 1 kHz gain | 9 kHz | 11 kHz |
|---|---|---|---|
| 8 | 2.926 | 0.519 | 0.677 |
| 20 | 3.018 | 0.467 | 0.633 |
| 30 | 3.001 | 0.484 | 0.647 |
| 40 | 2.998 | 0.487 | 0.650 |
| brute force | 3.003 | 0.482 | 0.645 |

Even 40 harmonics leave errors near 1%. A periodic small-signal analysis is only as good as the steady state under it.

## 3. Walk-through: PNOISE

**What changes compared with stationary noise (A05).**

1. Noise sources that depend on bias vary over the period: $S_k(t)$. Shot noise follows $I_C(t)$ and $I_B(t)$; channel noise follows $g_m(t)$. Such noise is **cyclostationary**.
2. Noise at frequencies $f + kf_0$ is converted to the output frequency $f$ by the same mixing mechanism: **noise folding**.

**Algorithm.** For each source, modulate its injection by $\sqrt{S_k(t)}$. For each sideband $k$, shift it by $e^{jk\omega_0t}$. The output noise at $f$ is the sum of squared magnitudes over sources and sidebands. All of these transfers come from **one adjoint solve** of the PAC matrix at the output frequency, exactly as in A05.

**Result at 1 kHz.**

| Case | Output noise | RD | M1 | Q1 base shot | Q1 collector shot |
|---|---|---|---|---|---|
| No pump (stationary, A05) | 20.745 nV/√Hz | 11.74% | 36.94% | 50.64% | 0.64% |
| Pump $A$ = 0.1 | 20.999 nV/√Hz | 11.43% | 35.14% | 52.72% | 0.66% |

The pump raises the output noise by 1.2% and shifts the balance toward the base shot noise, whose density follows the strongly varying base current.

**Checks made.** (1) With the pump amplitude set to $10^{-6}$ V the PNOISE code returns 20.7449 nV/√Hz, identical to the stationary analysis. (2) The $A$ = 0.1 result is the same for $K$ = 8, 12 and 16. No independent brute-force noise simulation was run; treat the 20.999 figure as verified by consistency only.

## 4. Autonomous circuits: a known limitation

For an oscillator, the periodic linearisation has a Floquet multiplier of exactly 1 (A08 §3). The conversion matrix becomes singular at the carrier, and PNOISE computed this way grows without bound as the offset goes to zero. The correct treatment is the phase-diffusion (PPV) analysis of A08 §4, which gives a finite Lorentzian. Conversion-matrix PNOISE remains usable at offsets well away from the carrier.

## 5. How formulations differ

| Formulation | Periodic small-signal |
|---|---|
| f/q MNA | the only practical basis: needs $G(t)$, $C(t)$ and noise densities per device along the orbit |
| Plain MNA with companion-only models | not possible without the charge derivative |
| Sparse tableau | possible in principle with the same data |
| Everything else (acausal, state-space, WDF, pH, LCP) | not available |

## 6. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| Conversion gain, image rejection and noise folding from linear solves | Requires an accurate PSS first; errors there pass straight through |
| One solve per input frequency replaces long two-tone transients | The matrix is $S$ times larger than the AC matrix and dense across harmonics |
| PXF/PNOISE reuse the adjoint trick: all sources at once | Singular at the carrier for oscillators |
| Works on top of either HB or shooting | Open-source support is thin (see below) |

## 7. Complexity

**CPU.**

| Approach | Time per small-signal frequency | Memory |
|---|---|---|
| Direct | factor an $NS\times NS$ complex matrix whose blocks are dense in the harmonic dimension: about $S^3 \times$ the AC flop count | $O(z_{LU}S^2)$ |
| Krylov with recycling | a few preconditioned iterations per frequency; Krylov vectors are reused across nearby frequencies | $O(NS \times$ vectors$)$ |
| PNOISE | one adjoint solve, then $O(n_{src}\,S^2)$ products | as above |

Telichevesky, Kundert and White reported up to 40× over optimised direct methods by recycling Krylov subspaces across frequencies.

**GPU.** The same ingredients as HB: batched FFTs, batched block-preconditioner solves, large dense blocks. Independent small-signal frequencies form a second batch dimension. A GPU implementation of harmonic-balance small-signal analysis has been published; no open-source one is known.

## 8. Where to see it

Open source: Qucsator has HB-based cyclostationary noise; VACASK lists HB-based small-signal analyses on its roadmap (check the upstream repository before relying on it); ngspice has no released PAC or PNOISE. Commercial: SpectreRF, where these analyses originated.

Primary references: Telichevesky, Kundert & White, "Efficient AC and noise analysis of two-tone RF circuits," *Proc. DAC* 1996; Kundert, "Introduction to RF simulation and its application," *IEEE J. Solid-State Circuits* 34(9):1298–1319, 1999; Demir, Mehrotra & Roychowdhury (2000) for the singularity at the carrier.
