# F07 · Acausal, equation-based DAEs (Modelica style)

**Idea.** Write each component as raw equations between its pin voltages and currents, with no notion of input or output. Connect pins. A symbolic compiler then decides what to solve for what, in which order, and what must be differentiated, before any number is computed.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

## 1. The math: four symbolic steps

1. **Flatten.** Collect all component equations. A connection makes pin potentials equal and pin currents sum to zero.
2. **Match.** Assign each equation to one unknown it will be solved for (a matching in the bipartite equation–variable graph).
3. **Sort (BLT).** Order the equations so each one uses only already-computed unknowns. Groups that depend on each other in a circle are *algebraic loops*; they appear as diagonal blocks in the Block Lower Triangular form, found with Tarjan's strongly-connected-components algorithm.
4. **Tear.** Inside a loop of size $k$, guess a few "tearing" variables, compute the rest explicitly, and iterate only on the guessed ones.

If matching fails because some equation contains no highest derivative, **index reduction** (Pantelides' algorithm) differentiates equations until it succeeds.

## 2. Representing the custom models

Each model is a small class of equations. Example in Modelica:

```modelica
model CNL "charge-based nonlinear capacitor"
  extends Modelica.Electrical.Analog.Interfaces.OnePort;   // gives v, i
  parameter Real C0 = 100e-9, a = 0.1;
  Real q;
equation
  q = C0*(v + a*v^2/2);
  i = der(q);
end CNL;

model LRS "inductor with series loss"
  extends Modelica.Electrical.Analog.Interfaces.OnePort;
  parameter Real L = 1e-3, Rs = 10;
  Real phi;
equation
  phi = L*i;
  v = der(phi) + Rs*i;
end LRS;
```

The transistor models are the same equations as in file 00, written between three pins. No stamps, no Jacobians: the compiler derives what it needs. (Sketches; not compiled for this collection.)

## 3. Structural analysis of the shared circuit

After removing trivial equalities, six equations remain. Treat the charge $q$ and flux $\phi$ as states (known at each instant):

| Eq. | Equation | Unknowns appearing |
|---|---|---|
| e1 | $q = C_0(v_o + \tfrac a2 v_o^2)$ | $v_o$ |
| e2 | $\phi = L\,i_L$ | $i_L$ |
| e3 | $\dot q = i_L - v_o/R_L$ | $\dot q$, $i_L$, $v_o$ |
| e4 | $\dot\phi = v_e - v_o - R_s i_L$ | $\dot\phi$, $v_e$, $v_o$, $i_L$ |
| e5 | KCL at d: $(v_d - V_{DD})/R_D + I_D + I_B = 0$ | $v_d$, $v_e$ |
| e6 | KCL at e: $v_e/R_E - I_E + i_L = 0$ | $v_d$, $v_e$, $i_L$ |

**Matching:** e1 → $v_o$, e2 → $i_L$, e3 → $\dot q$, e4 → $\dot\phi$, and {e5, e6} → {$v_d$, $v_e$}.

**BLT order:** e1, e2, **{e5, e6}**, e3, e4.

- e1 is solved for $v_o$ by inverting the charge law: $v_o = (-1 + \sqrt{1 + 2aq/C_0})/a$.
- e2: $i_L = \phi/L$.
- {e5, e6} is the only algebraic loop: two nonlinear equations in two unknowns. This is the transistor pair.
- e3 and e4 are then explicit assignments of the state derivatives.

The result is an ODE $\dot q = \ldots$, $\dot\phi = \ldots$ with a 2×2 nonlinear solve inside each right-hand-side evaluation.

## 4. Walk-through: tearing the 2×2 loop

Choose $v_e$ as the tearing variable. Given a guess for $v_e$:

1. e6, solved explicitly for the junction voltage. Emitter current $I_E = v_e/R_E + i_L$. Neglecting the reverse-junction exponential ($I_R \approx -I_S$): $I_F = (I_E - I_S)/(1 + 1/\beta_F)$ and $v_{be} = V_T\ln(I_F/I_S + 1)$.
2. $v_d = v_e + v_{be}$.
3. e5 becomes the scalar residual $r(v_e) = (v_d - V_{DD})/R_D + I_D(u, v_d) + I_B$.

One scalar Newton iteration on $r$ replaces a 2×2 Newton iteration. At the operating point ($i_L$ = 2.863973 mA, $u$ = 1 V):

| it | $v_e$ | $v_{be}$ | $v_d$ | $r$ (A) |
|---|---|---|---|---|
| 0 | 2.800000000 | 0.699364103 | 3.499364103 | −2.53e-5 |
| 1 | 2.892609869 | 0.699783382 | 3.592393252 | −9.0e-10 |
| 2 | 2.892613149 | 0.699783397 | 3.592396546 | −9e-19 |

with $dr/dv_e = 2.7358\times10^{-4}$ S. The logarithm absorbed the exponential, so the scalar problem is nearly linear and converges in two steps.

## 5. Walk-through: index reduction on the CV-loop

Add $C_{gs}$ across Vin (the variant of F05). Three equations:

| Eq. | Equation | Contains |
|---|---|---|
| c1 | $q_g = C_{gs}\,v_g$ | $q_g$, $v_g$ |
| c2 | $\dot q_g = -i_{Vin}$ | $\dot q_g$, $i_{Vin}$ |
| c3 | $v_g = u(t)$ | $v_g$ |

Try to match each equation to one of the highest-derivative unknowns {$\dot q_g$, $v_g$, $i_{Vin}$}:

- c3 → $v_g$ (its only unknown).
- c2 → $\dot q_g$ or $i_{Vin}$.
- c1 contains $q_g$ (a state, not a highest derivative) and $v_g$ (already taken). **Unmatched.**

Pantelides' rule: differentiate the unmatched equation and everything it drags in.

- c1′: $\dot q_g = C_{gs}\,\dot v_g$ introduces $\dot v_g$.
- c3′: $\dot v_g = \dot u(t)$.

Now c3′ → $\dot v_g$, c1′ → $\dot q_g$, c2 → $i_{Vin}$, and the matching is complete. Consequences read off the result:

- $q_g$ is not a real state (a "dummy derivative"): it is fixed by c1.
- $i_{Vin} = -C_{gs}\,\dot u$ needs the derivative of the input. The original system had index 2, found symbolically before simulation starts.

The compiled model computes $\dot u$ analytically if the source is a known function, which avoids the ringing of F05.

## 6. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| Models are plain equations; any physical domain mixes freely (thermal, mechanical) | Symbolic processing grows quickly; circuits beyond roughly $10^4$–$10^5$ devices are impractical |
| Index problems are detected and repaired before simulation | No built-in device noise models or RF analyses (AC is possible by linearising; noise, HB, PAC are not standard) |
| Tearing can shrink nonlinear solves dramatically | Tearing choices can be numerically fragile (a torn equation solved for a variable it barely depends on) |
| Generated code is a plain ODE, usable with any integrator | Compile time before the first result |

## 7. Complexity

**CPU.**

| Stage | Cost |
|---|---|
| Matching | $O(E\sqrt V)$ with Hopcroft–Karp for $V$ variables and $E$ incidences |
| BLT (Tarjan) | $O(V + E)$ |
| Pantelides | polynomial; each differentiation enlarges the system |
| Choosing a minimal tearing set | NP-hard in general; heuristics are used |
| Runtime per right-hand side | $O(V)$ assignments plus $\sum_j I_j k_j^3$ for torn loops of size $k_j$ |
| Memory | symbolic expressions can blow up under differentiation; the generated code is $O(V)$ |

**GPU.** The generated code for *one* model is a long sequential chain of assignments: little to parallelise. The good fit is ensembles: many parameter sets or initial conditions of the same compiled model run as one batched ODE solve (the approach of GPU ensemble solvers in the Julia ecosystem). Symbolic preprocessing stays on the CPU.

## 8. Where to see it

OpenModelica, ModelingToolkit.jl. CedarSim/DAECompiler aimed this approach at circuits; its public repository has been inactive since 2024, and its successor Cadnip.jl replaced that backend with MNA.

Primary references: Pantelides, "The consistent initialization of differential-algebraic systems," *SIAM J. Sci. Stat. Comput.* 9(2):213–231, 1988; Mattsson & Söderlind, "Index reduction in differential-algebraic equations using dummy derivatives," *SIAM J. Sci. Comput.* 14(3):677–692, 1993; Tarjan, "Depth-first search and linear graph algorithms," *SIAM J. Comput.* 1(2):146–160, 1972.
