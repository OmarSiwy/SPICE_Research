# A03 · Transient analysis

**What it computes.** The waveforms $x(t)$ for given source waveforms, by stepping through time and solving a nonlinear system at each step.

> **Requirements.** R1 (f/q split, for charge conservation), R2 (both Jacobians), R4 (index ≤ 1 and a consistent starting point, normally the DC solution). Step-size control needs error estimates on $q$ or on $x$.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md). Stimulus: the input ramps 1.0 → 1.1 V in the first 2 µs. Step $h$ = 2 µs unless stated.

## 1. The algorithm

The circuit is $\dot q(x) + f(x, t) = 0$. An integration formula replaces $\dot q$ at the new time point by a combination of known and unknown values:

| Method | $\dot q_{n+1} \approx$ | Order | Jacobian | Character |
|---|---|---|---|---|
| Backward Euler (BE) | $\dfrac{q_{n+1} - q_n}{h}$ | 1 | $C/h + G$ | very stable, damps everything |
| Trapezoidal (TR) | $\dfrac{2(q_{n+1} - q_n)}{h} - \dot q_n$ | 2 | $2C/h + G$ | no damping at all |
| Gear-2 / BDF2 | $\dfrac{3q_{n+1} - 4q_n + q_{n-1}}{2h}$ | 2 | $3C/2h + G$ | stable, damps fast modes |
| TR-BDF2 | a TR stage to $t_n + \gamma h$ ($\gamma = 2 - \sqrt2$), then a BDF2 stage to $t_{n+1}$ | 2 | as above | second order *and* damps stiff modes |

Each step: Newton on the resulting algebraic system, starting from a prediction. For TR the stored derivative is updated after each step as $\dot q_{n+1} = -f(x_{n+1})$ on the differential rows; algebraic rows are enforced exactly at every time point.

**Companion-model view.** The same thing seen per device: under BE a capacitor is a conductance $c/h$ in parallel with a history current source; an inductor is a resistance $L/h$ in series with a history voltage source (F01 §5, F02 §2).

## 2. Walk-through: the first backward-Euler step

Done in detail in F03 §4. Summary: the residual at the old point is only the MOSFET's extra current, 0.129758 mA; the Jacobian is $C/h + G$; Newton converges in 5 iterations to

$$x_1 = (3.154515,\ 2.461078,\ 2.851391\text{ V},\ 2.042497\text{ mA})$$

## 3. Walk-through: five steps with three methods

$v_o$ in volts and $i_L$ in mA. "Reference" is a trapezoidal run with a step 100 times smaller.

| $n$ | $t$ (µs) | BE $v_o$ | TR $v_o$ | Gear-2 $v_o$ | reference $v_o$ | BE $i_L$ | TR $i_L$ | reference $i_L$ |
|---|---|---|---|---|---|---|---|---|
| 0 | 0 | 2.863973 | 2.863973 | 2.863973 | 2.863973 | 2.863973 | 2.863973 | 2.863973 |
| 1 | 2 | 2.851391 | 2.860584 | 2.851391 | 2.861719 | 2.042497 | 2.424654 | 2.425894 |
| 2 | 4 | 2.828204 | 2.847496 | 2.831280 | 2.848449 | 1.339618 | 1.601093 | 1.598991 |
| 3 | 6 | 2.796429 | 2.822759 | 2.802319 | 2.823476 | 0.760893 | 0.894127 | 0.889842 |
| 4 | 8 | 2.758069 | 2.788375 | 2.765380 | 2.788827 | 0.307362 | 0.313974 | 0.308631 |
| 5 | 10 | 2.715058 | 2.746431 | 2.722101 | 2.746612 | −0.024017 | −0.134417 | −0.139782 |

Error in $v_o$:

| $n$ | BE | TR | Gear-2 |
|---|---|---|---|
| 1 | −1.03e-2 | −1.14e-3 | −1.03e-2 |
| 5 | −3.16e-2 | −1.8e-4 | −2.45e-2 |
| 10 | −5.1e-3 | +6.6e-4 | −1.85e-2 |

- TR is roughly 10 to 170 times more accurate than BE at this step size, depending on the time point.
- Gear-2 has to start with a BE step (it needs two past points) and inherits that step's error.
- Newton took 4–5 iterations per step for all three methods.

The run settles at the new operating point $(3.141087,\ 2.445642,\ 2.421428\text{ V},\ 2.421428\text{ mA})$ after ringing through a minimum of $v_o = 2.2713$ V at $t = 38$ µs.

## 4. Step-size control by local truncation error (LTE)

A simulator does not know the reference. It estimates the error of each step from differences of past values, preferably of the *charges*.

**BE.** The error per step is about $\tfrac{h^2}{2}\ddot q$, estimated by a second difference:

$$\text{LTE} \approx \tfrac12\,(q_{n+1} - 2q_n + q_{n-1})$$

Capacitor charges from the BE run: 327.4091, 325.7913, 322.8141, 318.7430, 313.8416 nC.

- Step 3: $\tfrac12(318.7430 - 2\cdot 322.8141 + 325.7913) = -0.547$ nC.
- Tolerance (relative $10^{-3}$ of the charge): 0.319 nC.
- The step is too coarse. New step: $h\sqrt{0.319/0.547} = 0.76\,h$.

**TR.** The error is about $\tfrac{h^3}{12}\dddot q$, estimated by a third difference:

$$\text{LTE} \approx \tfrac1{12}\,(q_{n+1} - 3q_n + 3q_{n-1} - q_{n-2})$$

At step 4 this gives 0.0221 nC against a tolerance of 0.318 nC. The step may *grow*: $h\,(0.318/0.0221)^{1/3} = 2.4\,h$.

On the same waveform and tolerance, BE needs a step about three times smaller than TR. This is why SPICE defaults to the trapezoidal rule.

**Breakpoints.** Source corners (here $t$ = 0 and 2 µs) are forced to be time points, and the first step after one is taken short and usually with BE, because the stored $\dot q_n$ of TR is unreliable across a corner.

## 5. Known failure: trapezoidal ringing

TR has no numerical damping. Any variable with no dynamics of its own that is hit by a discontinuity alternates in sign from step to step and never settles. F05 §5 works an example by hand on the CV-loop variant: the source current rings at ±1 µA forever where the true value is 0. Remedies: BE or Gear for a few steps after a breakpoint, TR-BDF2, or a formulation in which that variable is not an unknown (F05 hybrid, F06 MONA).

## 6. How each formulation does transient

| Formulation | Method | Step control | Reference |
|---|---|---|---|
| NA, MNA, f/q, tableau | any formula above, Newton per step | variable, LTE-based | this file, F03 |
| Acausal DAE | hand the reduced ODE/DAE to a general integrator (BDF, Runge–Kutta, Rosenbrock) | variable order and step | F07 |
| State-space / DK | trapezoidal, precomputed matrices | fixed | F08 §4 |
| WDF | trapezoidal, wave sweeps | fixed | F09 §4 |
| Port-Hamiltonian | discrete gradient (midpoint-like), exact power balance | fixed | F10 §4 |
| LCP | BE or θ-method with a complementarity solve | fixed, event-free | F11 §3 |
| LIM | explicit leapfrog | fixed, stability-limited | F12 A |

For the linear-C variant, MNA-trapezoidal, the K-method and the WDF agree to $10^{-15}$: they are one discretisation computed three ways.

## 7. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| Works for any circuit Newton can solve; handles strong nonlinearity and switching | Cost is proportional to simulated time ÷ smallest time constant |
| Adaptive step concentrates work where the waveform moves | Slow for circuits with a fast carrier and slow envelope (see A08, A10) |
| Charge-based integration conserves charge exactly | TR rings; BE and Gear damp real oscillations (oscillator amplitudes come out low) |
| | Index-2 variables defeat error control |

## 8. Complexity

**CPU.**

| Item | Cost |
|---|---|
| Per step | $I \times (O(m) + \text{numeric LU} + \text{solve})$, $I \approx$ 3–5 |
| Whole run | $T_s \times$ that; here 400 steps × 4 iterations × a 4×4 solve |
| Rejected steps | add 5–20% typically |
| Memory | $O(z_{LU})$ working storage; $O(T_s \times \text{saved signals})$ for output |
| Scaling with circuit size | device evaluation dominates small circuits; the linear solve dominates large ones |

**GPU.**

| Item | Behaviour |
|---|---|
| Time | inherently sequential: step $n+1$ needs step $n$. A GPU can only speed up the work *inside* a step |
| Device evaluation | the classic win. One study measured 30–40× on BSIM3 evaluation alone, but only about 2.4× on the whole simulation, because the rest stayed serial |
| Linear solve | GPU sparse LU exists (the GLU family) but is limited by dependency levels in very sparse circuit matrices |
| Data movement | keeping matrix values and device states on the GPU avoids per-step transfers |
| Small circuits | a batch of many small transient runs (cells, corners) is the workload that fits best |
| Parallel-in-time | methods such as parareal split the time axis; research for circuits, with limited gains on stiff nonlinear problems |

## 9. Where to see it

ngspice (trapezoidal and Gear), Xyce (variable-order BDF and trapezoidal), VACASK, Gnucap (event-driven step control), Cadnip.jl (through DifferentialEquations.jl).

Primary references: Gear, "Simultaneous numerical solution of differential-algebraic equations," *IEEE Trans. Circuit Theory* 18(1):89–95, 1971; Brayton, Gustavson & Hachtel, "A new efficient algorithm for solving differential-algebraic systems using implicit backward differentiation formulas," *Proc. IEEE* 60(1):98–108, 1972; Bank et al., "Transient simulation of silicon devices and circuits," *IEEE Trans. CAD* 4(4):436–451, 1985 (TR-BDF2); Gulati, Croix, Khatri & Shastry, "Fast circuit simulation on graphics processing units," *ASP-DAC* 2009.
