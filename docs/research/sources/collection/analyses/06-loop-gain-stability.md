# A06 · Loop gain and stability (Tian's two-injection method)

**What it computes.** The loop gain $T(j\omega)$ of a feedback circuit, without physically opening the loop, and from it the phase and gain margins.

> **Requirements.** The AC matrices $G$ and $C$ (R1, R2) and complex solves (R6). Two AC solutions per frequency with the same factorisation. A probe point that every feedback loop passes through.

This file uses the **feedback variant**: R1 = 10 kΩ from Vin to the gate, RF = 10 kΩ from `out` back to the gate, Vin = −0.8 V. The gate node `g` is now an unknown. See [`00-shared-example.md`](../00-shared-example.md) for the base circuit.

## 1. Why not just cut the loop?

Cutting a wire changes the DC bias and removes the loading each side places on the other. The classical fixes (a huge inductor in the cut, a huge capacitor to inject) only approximate. Injection methods leave the loop closed, add a tiny test source at a point in the loop, and infer the loop gain from the responses.

## 2. The definition

Break the loop at one wire. Call the two ends terminal 1 and terminal 2, each referred to ground, and let $Y$ be the 2×2 admittance matrix of everything else, seen from those two terminals. Reconnecting the wire forces $v_1 = v_2$ and $i_1 + i_2 = 0$, which has a nonzero solution only if

$$Y_{11} + Y_{12} + Y_{21} + Y_{22} = 0$$

That is the characteristic equation of the closed loop. Tian, Visvanathan, Hantgan and Kundert define the loop gain so that $1 + T = 0$ expresses exactly this condition:

$$\boxed{T = \frac{Y_{12} + Y_{21}}{Y_{11} + Y_{22}}}$$

Properties: it is symmetric in the two terminals, so the probe's orientation does not matter; it reduces to the textbook $T = Y_{21}/(Y_{11} + Y_{22})$ when signal flows one way only; and the zeros of $1 + T(s)$ are the closed-loop poles.

## 3. Measuring it with two injections

Insert a probe in the wire: a series voltage source with $v_2 - v_1 = V_{inj}$ and a current source $I_{inj}$ feeding the junction on the terminal-1 side. Let $i_p$ be the current through the series source toward terminal 2. Run two AC analyses:

| Run | Sources | Record |
|---|---|---|
| A | $V_{inj} = 1$, $I_{inj} = 0$ | $a = v_1$, $c = i_p$ |
| B | $V_{inj} = 0$, $I_{inj} = 1$ | $b = v_1$, $d = i_p$ |

Then

$$X = 2(ad - cb) - a + d,\qquad T = \frac{X}{1 - X}$$

**Derivation in brief.** Write the two runs in terms of $Y$ with $\Sigma = Y_{11} + Y_{12} + Y_{21} + Y_{22}$. Run A gives $a = -(Y_{12} + Y_{22})/\Sigma$, $c = (Y_{11}Y_{22} - Y_{12}Y_{21})/\Sigma$. Run B gives $b = 1/\Sigma$, $d = (Y_{21} + Y_{22})/\Sigma$. Substituting, $ad - cb = -Y_{22}/\Sigma$, hence $X = (Y_{12} + Y_{21})/\Sigma$ and $X/(1 - X) = (Y_{12} + Y_{21})/(Y_{11} + Y_{22})$. The signs of $a$ and $c$ depend on the probe's polarity conventions; published versions of the formula differ in those signs for that reason.

## 4. Walk-through on the feedback variant

**Operating point** (Newton, 4 iterations): $v_g = 1.009012$, $v_d = 3.548200$, $v_e = 2.848014$, $v_o = 2.818025$ V, $i_L = 2.998926$ mA. Small-signal values: $g_m = 1.198633$ mS, $g_{ds} = 12.955$ µS, $g_F = 223.930$ mS, $C = 128.180$ nF.

Closed-loop DC gain $v_o/V_{in} = -0.674259$. Closed-loop poles: $-29284 \pm j\,156268$ rad/s (25.30 kHz, damping ratio 0.184).

### Probe in the gate wire (a one-way point)

The gate draws no current, so $Y_{11} = Y_{12} = 0$.

- **By the definition** at DC. $Y_{22}$ is the admittance looking into the R1/RF junction with the gate grounded: $1/R_1 + 1/(R_F + R_{out}) = 0.199523$ mS. $Y_{21}$ is the current returned through RF per volt on the gate: $-(v_o/v_{gate})/R_F = 4.14461/10\text{ k}\Omega = 0.414461$ mS, where $-4.14461$ is the forward gain with RF loading the output. So $T = 0.414461/0.199523 = 2.0773$.
- **By two injections** at DC. Run A: $a = -0.324964$, $c = 0$. Run B: $b = 1628.71$ Ω, $d = 1$.
  $X = 2(-0.324964\cdot 1 - 0) + 0.324964 + 1 = 0.675036$, so $T = 0.675036/0.324964 = 2.0773$.

### Probe in the emitter wire (a two-way point)

Now both sides load each other and current flows both ways through the cut.

- **By the definition** at DC: $Y = \begin{bmatrix}23.767 & 53.607\\ 0 & 2.039\end{bmatrix}$ mS, so $T = (53.607 + 0)/(23.767 + 2.039) = 2.0773$.
- **By two injections** at DC. Run A: $a = -0.700713$, $c = 0.6102733$ mS. Run B: $b = 12.592296$ Ω, $d = 0.025677$.
  $ad - cb = -0.017992 - 0.007685 = -0.025677$.
  $X = 2(-0.025677) + 0.700713 + 0.025677 = 0.675036$, so $T = 2.0773$.

Both probe points give $T(0) = 2.077264$, as they must for a single-loop circuit.

### Over frequency

| $f$ | $T$ | magnitude | phase |
|---|---|---|---|
| 100 Hz | 2.07732 − j0.00931 | 2.0773 | −0.26° |
| 1 kHz | 2.08307 − j0.09377 | 2.0852 | −2.58° |
| 10 kHz | 2.29330 − j1.97806 | 3.0285 | −40.78° |
| 15 kHz | −0.36895 − j3.04654 | 3.0688 | −96.91° |
| 20 kHz | −1.15872 − j1.12547 | 1.6153 | −135.83° |
| 30 kHz | −0.53694 − j0.21700 | 0.5791 | −157.99° |
| 100 kHz | −0.04374 − j0.00416 | 0.0439 | −174.56° |

- $|T|$ peaks at 3.40 near 12.8 kHz: the LC filter's resonance sits inside the loop.
- $|T| = 1$ at **24.04 kHz**, where the phase is −148.67°. **Phase margin = 31.3°.**
- The phase approaches −180° only as $|T| \to 0$, so there is no finite gain-margin crossing: with two poles in the loop the circuit is stable but lightly damped.

**Consistency checks.**

1. Evaluating $1 + T(s)$ at the closed-loop poles $s = -29284 \pm j\,156268$ gives $2\times10^{-15}$ (gate probe) and $3\times10^{-11}$ (emitter probe): zero to rounding.
2. A 31° phase margin predicts a damping ratio of roughly 0.3 by the usual rule of thumb (phase margin in degrees ÷ 100); the actual closed-loop poles have 0.18. The rule assumes a smooth roll-off, and this loop has a resonant peak just below crossover. The exact poles are the trustworthy number.

## 5. What this method does not see

Without RF, the emitter follower still has *local* feedback through its own base–emitter voltage. A probe in the emitter wire of the original circuit returns $T = 0$, because cutting that wire leaves two unconnected halves: $Y_{12} = Y_{21} = 0$. Wire probes measure loops in the wiring. Feedback internal to a device needs a device-based method that nulls the controlled source itself.

Multi-loop circuits have no single wire through which all loops pass; the result then depends on the probe location and must be interpreted loop by loop.

## 6. How formulations differ

| Formulation | Loop-gain analysis |
|---|---|
| MNA, f/q | native: the probe is two ordinary sources; both runs share one factorisation per frequency |
| NA | needs the series voltage source, hence MNA or a source transformation |
| Sparse tableau, loop/hybrid | native |
| Symbolic | $T(s)$ as a formula for small circuits |
| Acausal | possible on the linearised model |
| State-space, WDF, pH | not available: no access to a wire inside the precomputed structure |

## 7. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| The loop stays closed: correct bias and loading | Needs a wire that all loops cross; undefined otherwise |
| Exact for two-way (bilateral) probe points | Device-internal feedback is invisible to wire probes |
| Two solves per frequency with one factorisation | Small-signal, time-invariant only (the periodic version is PSTB, see A09) |
| Independent of probe orientation | Margins are heuristics; poles are the ground truth |

## 8. Complexity

**CPU.** Per frequency: one complex LU and two solves, $O(\text{LU} + 2z_{LU})$. A stability sweep is $N_f$ times that. Pole computation as a cross-check: see A04.

**GPU.** Identical to AC: frequency points batch. The two injections are two right-hand sides of the same factors.

## 9. Where to see it

VACASK lists an AC small-signal stability analysis. In ngspice the two runs are set up by hand with probe sources and combined in a `.control` script. Commercial: Spectre `stb`.

Primary references: Middlebrook, "Measurement of loop gain in feedback systems," *Int. J. Electronics* 38(4):485–512, 1975; Tian, Visvanathan, Hantgan & Kundert, "Striving for small-signal stability," *IEEE Circuits and Devices Magazine* 17(1):31–41, 2001.
