# A04 · AC small-signal, pole-zero and S-parameters

**What they compute.** The circuit's response to a *small* sinusoid added to a source, at each frequency; the natural frequencies (poles) of that linearised circuit; and its description as a multi-port (Y, S, H parameters).

> **Requirements.** R1 and R2: the matrices $G$ and $C = \partial q/\partial x$ at the operating point. $C$ must be the derivative of the charge, not an ad-hoc capacitance. R6: complex factorisation at each frequency. S-parameters add R11 (ports with a reference impedance). Pole-zero needs a well-posed matrix pair $(G, C)$.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

## 1. AC analysis

**Algorithm.**

1. Find the DC operating point.
2. Each device returns $G$ and $C$ there.
3. For each $\omega$ solve the complex linear system $(G + j\omega C)\,X = B$, where $B = -\partial f/\partial u$ times the source phasor.

No Newton iteration: the system is linear.

**Setup for the shared circuit.** $B = (-g_m, 0, 0, 0) = (-1.179620\text{e-3}, 0, 0, 0)$ for a 1 V input phasor.

$$
G + j\omega C = \begin{bmatrix}
2.467200\text{e-3} & -2.204700\text{e-3} & 0 & 0\\
-0.2226747 & 0.2236747 & 0 & 1\\
0 & 0 & 10^{-3} + j\omega\,(128.640\text{ nF}) & -1\\
0 & -1 & 1 & 10 + j\omega\,(1\text{ mH})
\end{bmatrix}
$$

**Solve by hand in two stages.**

*Stage 1: eliminate the algebraic nodes.* Rows 1–2 contain no $\omega$. Solving them for $v_e$ in terms of the input and $i_L$ gives a Thévenin source at node `e`:

$$v_e = A_{th}\,u - R_{th}\,i_L,\qquad \Delta = G_{11}G_{22} - G_{12}G_{21} = 6.091931\text{e-5}$$

$$R_{th} = G_{11}/\Delta = 40.4995\ \Omega,\qquad A_{th} = G_{21}\,g_m/\Delta = -4.311794$$

*Stage 2: the filter.* With $R_t = R_{th} + R_s = 50.4995$ Ω:

$$H(j\omega) = \frac{v_o}{u} = \frac{A_{th}}{a_0 + j\omega a_1 - \omega^2a_2}$$

$$a_0 = 1 + R_t/R_L = 1.050499,\quad a_1 = L/R_L + R_tC = 7.496239\text{e-6 s},\quad a_2 = LC = 1.286397\text{e-10 s}^2$$

**At 10 kHz** ($\omega = 62831.85$): $j\omega C = j\,8.082673$ mS, $j\omega L = j\,62.8319$ Ω.

Denominator $= 1.050499 - 0.507849 + j\,0.471003 = 0.542650 + j\,0.471003$, magnitude 0.718549.

$|H| = 4.311794/0.718549 = 6.0007$; phase $= 180° - \arctan(0.471003/0.542650) = 139.04°$.

**Sweep.**

| $f$ | $v_o/u$ | magnitude | dB | phase |
|---|---|---|---|---|
| 100 Hz | −4.10463 + j0.01840 | 4.10467 | 12.27 | 179.74° |
| 1 kHz | −4.11610 + j0.18545 | 4.12028 | 12.30 | 177.42° |
| 10 kHz | −4.53174 + j3.93340 | 6.00070 | 15.56 | 139.04° |
| 13.5 kHz | −1.28294 + j6.52902 | 6.65387 | 16.46 | 101.12° |
| 14.5 kHz | 0.15940 + j6.30942 | 6.31144 | 16.00 | 88.55° |
| 20 kHz | 2.28675 + j2.19608 | 3.17049 | 10.02 | 43.84° |
| 100 kHz | 0.08593 + j0.00814 | 0.08631 | −21.28 | 5.41° |

The closed form and the full 4×4 complex solve agree to all printed digits. The response peaks at 6.724 near 12.8 kHz.

## 2. Pole-zero analysis

**Algorithm.** Poles are the values of $s$ where $\det(G + sC) = 0$: a generalised eigenvalue problem for the pair $(-G, C)$.

**By hand.** From the closed form, the poles are the roots of $a_2s^2 + a_1s + a_0 = 0$:

$$s = \frac{-a_1 \pm \sqrt{a_1^2 - 4a_0a_2}}{2a_2} = -29136.56 \pm j\,85541.07\ \text{rad/s}$$

- Natural frequency $\omega_0 = \sqrt{a_0/a_2} = 90367$ rad/s → $f_0 = 14.382$ kHz
- Quality factor $Q = \sqrt{a_0a_2}/a_1 = 1.5508$ (damping ratio 0.3224)
- No finite zeros: the numerator is constant.

**The numerical route.** A generalised eigensolver on the 4×4 pair returns four eigenvalues: the same complex pair, and two at **infinity**. $C$ has rank 2 (two rows are algebraic), so only two finite natural frequencies exist. Infinite eigenvalues must be recognised and discarded. This is the recommended method (the QZ algorithm). SPICE3's `.pz` instead searches for determinant roots with Muller's method, which its own manual calls sub-optimal and which the ngspice developers describe as not free of bugs.

## 3. Two-port parameters

Treat the gate as port 1 and `out` as port 2.

**Y-parameters** (short-circuit admittances), from two AC solves:

| | 1 kHz | 10 kHz |
|---|---|---|
| $y_{11}$ | 0 | 0 |
| $y_{12}$ | 0 | 0 |
| $y_{21}$ | 84.081 − j10.461 mS | 33.509 − j41.692 mS |
| $y_{22}$ | 20.500 − j1.618 mS | 8.771 − j1.587 mS |
| $Z_{out} = 1/y_{22}$ | 48.48 + j3.83 Ω | 110.39 + j19.97 Ω |

$y_{11} = y_{12} = 0$ because the static SQL model draws no gate current and has no path from drain to gate.

**S-parameters** with $Z_0$ = 50 Ω, from $S_{21} = -2y_{21}Z_0/(1 + y_{22}Z_0)$ and $S_{22} = (1 - y_{22}Z_0)/(1 + y_{22}Z_0)$ (valid here because $y_{11} = y_{12} = 0$):

| | 1 kHz | 10 kHz |
|---|---|---|
| $S_{11}$ | 1 (open circuit) | 1 |
| $S_{12}$ | 0 | 0 |
| $S_{21}$ | −4.166 + j0.350 (magnitude 4.181) | −2.482 + j2.761 (magnitude 3.713) |
| $S_{22}$ | −0.014 + j0.039 | 0.386 + j0.076 |

**H-parameters do not exist for this model.** $h_{11} = 1/y_{11}$ is infinite at every frequency. Adding a gate capacitance $C_{gs}$ to the model would give $h_{11} = 1/(j\omega C_{gs})$, finite but unbounded as $\omega \to 0$. This is the structural reason simulators report S, Y and Z for FET circuits and leave H to post-processing: Y comes straight out of nodal equations, while H needs the input port open-circuited.

## 4. How formulations differ

| Formulation | AC | Poles |
|---|---|---|
| NA, MNA, f/q, tableau | native | generalised eigenproblem of $(G, C)$ |
| Loop / hybrid | native with impedance matrices | same |
| Symbolic (F12 C) | exact $H(s)$ as a formula | exact roots, for small circuits |
| Acausal | linearise the reduced model (automatic differentiation) | eigenvalues of the reduced state matrix |
| State-space | $H(z)$ of the discretised model: frequency-warped | eigenvalues of the reduced matrix (requires linearising the nonlinear block) |
| WDF | only the discrete-time response, by running it | not available |
| Port-Hamiltonian | linearise the structured form | eigenvalues of $(J - R)\nabla^2H$ |

The state-space warning in numbers: the trapezoidal rule maps an analog frequency $f$ to $f_d = \tfrac{1}{\pi h}\arctan(\pi fh)$. At $h$ = 2 µs the 14.382 kHz resonance appears at 14.343 kHz, 0.27% low.

## 5. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| One linear solve per frequency; no convergence issues | Valid only for small signals around one operating point |
| Exact frequency response of the linearised circuit, including phase | Says nothing about distortion, clipping or mixing |
| Poles give stability and damping directly | Pole-zero is numerically delicate for widely spread poles and singular $C$ |
| S/Y/Z parameters connect to measurement | H-parameters ill-defined for FET inputs at low frequency |

## 6. Complexity

**CPU.**

| Item | Cost |
|---|---|
| AC, per frequency | one complex numeric LU (same pattern as DC) + one solve |
| AC, whole sweep | $N_f \times \text{LU}$; frequencies are independent |
| S-parameters, $n_p$ ports | per frequency: one LU + $n_p$ solves |
| Poles, dense QZ | $O(N^3)$ time, $O(N^2)$ memory: small circuits only |
| Poles, large circuits | shift-and-invert Arnoldi for a few poles: one LU per shift plus $O(k\,z_{LU})$ |
| Memory | complex factors: twice the real storage |

**GPU.** Frequency points are independent and share one sparsity pattern, so the whole sweep can be factorised as a **batch**: this is the ideal case for a GPU, with wall time about $N_f \times \text{LU}/p$ until memory runs out. Dense eigenvalue problems are well supported by GPU libraries but the $O(N^3)$ cost limits them to small $N$ regardless.

## 7. Where to see it

ngspice `.ac`, `.pz`, `.sp`; Xyce `.AC`; VACASK `ac`, `acxf`, S-parameter analysis; Qucsator AC and S-parameters. Lcapy and SLiCAP for symbolic poles and zeros.
