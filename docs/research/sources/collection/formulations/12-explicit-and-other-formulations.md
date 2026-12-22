# F12 · Other formulations from the literature: LIM, TLM, symbolic/nullor, compiled

Four more ways of writing circuit equations. Each gets the idea, how a custom model fits, a small worked example on parts of the shared circuit, and its trade-offs.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

---

## A. Latency Insertion Method (LIM)

**Idea.** If every node has a capacitor to ground and every branch has an inductor, voltages and currents can be updated *alternately and explicitly*, like a finite-difference wave simulation. No matrix is ever formed.

**Math.** Voltages live at half steps, currents at whole steps (leapfrog). For a node with capacitance $C$, conductance $G$ to ground and branch currents $I$ flowing in:

$$V^{n+1/2} = \frac{(C/h - G/2)\,V^{n-1/2} + \sum I^n}{C/h + G/2}$$

For a branch from node $a$ to node $b$ with inductance $L$ and series resistance $R$:

$$I^{n+1} = \frac{(L/h - R/2)\,I^n + V_a^{n+1/2} - V_b^{n+1/2}}{L/h + R/2}$$

**Custom models.** LRS is exactly a LIM branch. A capacitor to ground is exactly a LIM node. Nodes without capacitance (`d` and `e` here) and branches without inductance need small *fictitious* reactances inserted, which is the "latency insertion" of the name. A nonlinear device at a node turns that node's update into a scalar nonlinear solve.

**Worked example.** The output network alone: a 1 V step at node `e`, branch L1 (1 mH, 10 Ω), node `out` with C = 100 nF (linear) and G = 1 mS. $h$ = 2 µs, so $C/h$ = 0.05 S and $L/h$ = 500 Ω. Start from rest.

- $V^{1/2} = (0.0495\cdot 0 + 0)/0.0505 = 0$
- $I^{1} = (495\cdot 0 + 1 - 0)/505 = 1.980198$ mA
- $V^{3/2} = (0.0495\cdot 0 + 1.980198\text{e-3})/0.0505 = 0.039212$ V
- $I^{2} = (495\cdot 1.980198\text{e-3} + 1 - 0.039212)/505 = 3.843537$ mA

| $n$ | $V^{n+1/2}$ LIM | exact | $I^{n+1}$ LIM (mA) | exact (mA) |
|---|---|---|---|---|
| 0 | 0.000000 | 0.004963 | 1.980198 | 1.967024 |
| 1 | 0.039212 | 0.043782 | 3.843537 | 3.818361 |
| 2 | 0.114545 | 0.118429 | 5.520804 | 5.485476 |
| 3 | 0.221600 | 0.224554 | 6.952868 | 6.909792 |
| 4 | 0.354892 | 0.356733 | 8.092628 | 8.044612 |
| 5 | 0.508115 | 0.508728 | 8.906409 | 8.856498 |

**Stability.** Explicit, so conditionally stable: here $h < 2\sqrt{LC} = 20$ µs. Small fictitious reactances force small steps.

| Strengths | Weaknesses |
|---|---|
| No matrix, no factorisation; $O(1)$ work per node and branch | Step limited by the smallest $\sqrt{LC}$ in the circuit |
| Linear cost and memory in circuit size; suited to huge RLC grids | Needs reactance everywhere; inserted latency alters the circuit |
| Trivially parallel | Stiff nonlinear devices fit poorly |

**Complexity.** CPU: $O(n + b)$ per step, $O(n + b)$ memory, but many steps. GPU: an excellent fit. All node updates are independent of each other, as are all branch updates, so each half-step is one data-parallel kernel with wall time about $O((n+b)/p)$. This is the one formulation here whose single-instance transient maps cleanly onto a GPU.

Reference: Schutt-Ainé, "Latency insertion method (LIM) for the fast transient simulation of large networks," *IEEE Trans. Circuits and Systems I* 48(1):81–89, 2001.

---

## B. Transmission-Line Modelling (TLM) with link and stub elements

**Idea.** Replace each capacitor and inductor by a short transmission-line stub whose round-trip delay is one time step. Pulses travel, scatter at nodes and return. The network between reactive elements is then purely resistive at each step.

**Math.** A capacitor becomes an open-circuit stub of impedance $Z_C = h/(2C)$; an inductor a short-circuit stub of $Z_L = 2L/h$. At each step every stub presents a Thévenin source (twice its incident pulse) behind its impedance; the resistive network is solved; reflected pulses become the next incident pulses.

**Worked example.** For the shared circuit at $h$ = 2 µs: $Z_C = 2\text{ µs}/(2\cdot 128.640\text{ nF}) = 7.7736$ Ω and $Z_L = 2\text{ mH}/2\text{ µs} = 1000$ Ω. These are exactly the port resistances of the wave digital filter in F09. The stub pulses are the wave variables up to a factor of 2, so a TLM step is algebraically the same trapezoidal update as an F09 step and gives the same result: $v_o = 2.860585$ V after the first step. (No separate TLM run was made for this collection.)

**Custom models.** Same position as WDF: linear reactances are stubs; nonlinear devices sit in the resistive network solved each step, with Newton if needed.

| Strengths | Weaknesses |
|---|---|
| Unconditionally stable for passive stubs; physical intuition | Equivalent to trapezoidal integration; nothing gained in accuracy |
| Variable elements are easy (change a stub impedance) | A resistive network solve remains at every step |
| Natural link to distributed (real transmission-line) models | Nonlinear reactances are awkward |

**Complexity.** CPU: per step, one resistive solve (the same sparse LU as MNA) plus $O(E)$ stub updates. GPU: stub scattering is data-parallel; the resistive solve has the usual sparse-LU limits.

References: Johns & Beurle, "Numerical solution of 2-dimensional scattering problems using a transmission-line matrix," *Proc. IEE* 118(9):1203–1208, 1971; Hui & Christopoulos, "Numerical simulation of power circuits using transmission-line modelling," *IEE Proc. A* 137(6):379–384, 1990.

---

## C. Symbolic analysis and nullors

**Idea.** Keep element values as symbols and derive a formula, not a number. For linear (or linearised) circuits, solve the nodal equations with computer algebra to obtain $H(s)$ exactly. A **nullor** (a nullator, which forces $v = 0$ and $i = 0$, paired with a norator, which allows anything) models an ideal amplifier and *removes* rows and columns from the nodal matrix.

**Worked example.** Linearise the shared circuit at its operating point. Eliminating the two algebraic nodes gives a Thévenin source at node `e`:

$$v_e = A_{th}\,u - R_{th}\,i_L,\qquad R_{th} = \frac{G_{11}}{G_{11}G_{22} - G_{12}G_{21}},\qquad A_{th} = \frac{G_{21}\,g_m}{G_{11}G_{22} - G_{12}G_{21}}$$

Then the filter, with $R_t = R_{th} + R_s$:

$$H(s) = \frac{v_o}{u} = \frac{A_{th}}{\big(1 + R_t/R_L\big) + s\big(L/R_L + R_tC\big) + s^2LC}$$

This formula *is* the analysis: DC gain, natural frequency $\omega_0^2 = (1 + R_t/R_L)/(LC)$ and damping are visible at a glance, and sensitivities follow by differentiating. With the numbers of file 00: $R_{th}$ = 40.4995 Ω, $A_{th}$ = −4.311794, DC gain −4.104518, $f_0$ = 14.38 kHz, $Q$ = 1.55 (`analyses/04` checks these against a numerical solve).

**Custom models.** Only their linearisation enters, as symbols ($g_m$, $g_{ds}$, $g_\pi$, $C$, …). Nonlinear behaviour is out of scope.

| Strengths | Weaknesses |
|---|---|
| Design insight: which element sets which pole | Expression size grows explosively; exact results only for small circuits |
| Exact poles, zeros and sensitivities | Linear or linearised circuits only |
| Ideal for teaching and for checking numerical tools | Large circuits need approximation techniques (term pruning) |

**Complexity.** CPU: the number of terms in a determinant grows factorially in the worst case; determinant decision diagrams share sub-expressions and tame this for many practical circuits, but not all. Memory is the binding limit. GPU: not applicable to the derivation. Once a formula exists, evaluating it over millions of parameter points is trivially data-parallel.

Where to see it: Lcapy (Python/SymPy), SLiCAP (Python/Maxima).

---

## D. Compiled simulation

**Idea.** Not a different set of equations but a different way of executing them: turn the netlist and models into specialised machine code instead of interpreting data structures at run time.

- **Model compilers.** OpenVAF compiles Verilog-A to native code through LLVM and generates the derivatives $G$ and $C$ automatically; the result is loaded through the OSDI interface by VACASK and by ngspice. For the five models of file 00 this is the path from the Verilog-A sketches to something a simulator can call.
- **Whole-circuit compilers.** CedarSim compiled netlist plus models into Julia code for a DAE compiler; that project is inactive, and its successor Cadnip.jl compiles the circuit to a plain Julia function that stamps MNA matrices, which also makes it differentiable.

| Strengths | Weaknesses |
|---|---|
| Removes interpretation overhead; models run as straight-line code | Compile time before the first result |
| Automatic differentiation gives exact Jacobians and parameter sensitivities | Toolchain complexity and fragility |
| The generated kernels are what a GPU needs | Each topology change may trigger recompilation |

**Complexity.** Same asymptotic cost as the underlying formulation; the constant factor in device evaluation drops. On a GPU, compiled branch-light model code is the prerequisite for data-parallel device evaluation.

References: Kuthe, Müller & Schröter, "VerilogAE: an open source Verilog-A compiler for compact model parameter extraction," *IEEE J. Electron Devices Society* 8:1416–1423, 2020; Bűrmen, VACASK presentations (MIDEM 2025, MOS-AK 2024–2026).
