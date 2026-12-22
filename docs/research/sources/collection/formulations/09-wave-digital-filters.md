# F09 · Wave Digital Filters (WDF), with SIM and wave-domain Newton iteration

**Idea.** Replace each port's voltage and current by two *wave* variables. Each element then becomes a tiny rule "reflected wave = function of incident wave", and connections become small scattering junctions called adaptors. With the right choice of port resistances the whole linear network is computed by two sweeps through a tree, with no matrix solve.

This file uses the **linear-C variant** (C1 = 128.640 nF) for the transient example, and $h$ = 2 µs.

Circuit, models and symbols: see [`00-shared-example.md`](../00-shared-example.md).

## 1. The math

For a port with voltage $v$, current $i$ (into the element) and a freely chosen **port resistance** $R$:

$$a = v + R\,i\ \ (\text{incident}),\qquad b = v - R\,i\ \ (\text{reflected}),\qquad v = \tfrac{a+b}{2},\quad i = \tfrac{a-b}{2R}$$

**Elements** (trapezoidal rule built in):

| Element | Choose $R$ = | Rule | Why |
|---|---|---|---|
| Resistor $R_0$ | $R_0$ | $b = 0$ | matched: nothing reflects |
| Capacitor $C$ | $h/(2C)$ | $b_n = a_{n-1}$ | a one-sample delay |
| Inductor $L$ | $2L/h$ | $b_n = -a_{n-1}$ | a delay with sign flip |

The special $R$ values make each $b$ independent of the *current* $a$. That is what removes implicit loops.

**Adaptors** connect ports. With port resistances $R_k$ (conductances $G_k$):

- Series (all ports share one current $i = \sum a_j/\sum R_j$): $b_k = a_k - 2R_k\,i$.
- Parallel (all ports share one voltage $v = \sum G_ja_j/\sum G_j$): $b_k = 2v - a_k$.

Make one port **reflection-free** by choosing its resistance as the sum (series) or the parallel combination (parallel) of the others. Its reflected wave then does not depend on its own incident wave, and adaptors can be chained into a tree.

**One time step:**

1. *Up-sweep:* leaves send their $b$; each adaptor combines them and sends a wave up through its reflection-free port.
2. *Root:* the single element at the top receives $a$ and must return $b$. A nonlinear element can sit here, because one implicit equation at the root is allowed.
3. *Down-sweep:* each adaptor computes the waves going back to its children; capacitors and inductors store them for the next step.

## 2. Representing the custom models

| Model | In a WDF |
|---|---|
| RT | matched leaf, $b = 0$ |
| CNL | leaf with $R = h/(2C)$ and a delay. Needs constant $C$: linearised here. Nonlinear reactances require special wave definitions and are a research topic |
| LRS | a series adaptor joining an inductor leaf ($R = 2L/h$) and a resistor leaf ($R_s$) |
| SQL, EM1 | nonlinear, multi-terminal: cannot be leaves. They go to the **root** |

In the shared circuit the two transistors, RD and both supplies form one nonlinear block attached to the rest at node `e`. That block is the root: a nonlinear one-port with one internal unknown ($v_d$).

## 3. The tree for the shared circuit

```
                 ROOT: {VDD, Vin, RD, M1, Q1} seen from node e
                                  |
                 P_e  (parallel, 3 ports: root / RE / S)
                  /                      \
               RE = 1 kΩ            S  (series, 4 ports: up / L / Rs / P_o)
                                   /        |          \
                           L: 2L/h = 1000 Ω  Rs = 10 Ω   P_o (parallel: up / C / RL)
                                                         /         \
                                             C: h/(2C) = 7.773648 Ω   RL = 1 kΩ
```

**Port resistances, bottom-up:**

- $R_{Po} = 1/(1/7.773648 + 1/1000) = 7.713684$ Ω
- $R_{S} = 1000 + 10 + 7.713684 = 1017.713684$ Ω
- $R_{root} = 1/(1/1000 + 1/1017.713684) = 504.389544$ Ω

$R_{root}$ equals the entry $K_{22}$ of the K-method in F08. Both are the discretised impedance the transistor block sees.

**Sign note.** A series adaptor enforces $\sum v_k = 0$ around a loop, so element voltages below it carry the opposite sign to the "node to ground" convention. Here $v_o = -v_{Po}$. The inductor current equals the series adaptor's common current.

## 4. Walk-through: the first time step

**Stored states at the operating point.** Capacitor: $a_C = -v_o = -2.863973$. Inductor: $a_L = -R_L^{port}\,i_L = -2.863973$.

**Up-sweep.**

- $b_C = a_C = -2.863973$; $b_L = -a_L = +2.863973$
- $P_o$: $a_{Po} = \dfrac{b_C/7.773648 + 0}{1/7.773648 + 1/1000} = -2.841882$
- $S$: $a_S = -(b_L + 0 + a_{Po}) = -0.022092$
- $P_e$: $a_{root} = \dfrac{0 + a_S/1017.713684}{1/1000 + 1/1017.713684} = -0.010949$

(The same −0.010949 V is the second entry of $p$ in the K-method.)

**Root.** Unknowns $v_d, v_e$; two equations:

$$(v_d - V_{DD})/R_D + I_D(1.1, v_d) + I_B = 0,\qquad v_e - R_{root}\,I_E = a_{root}$$

The second is the wave definition $a = v + Ri$ with the root's port current $i = -I_E$. Newton converges in five iterations: $v_d = 3.140972$, $v_e = 2.445512$, $I_E = 4.870166$ mA. Reflected wave: $b_{root} = v_e + R_{root}I_E = 4.901972$.

**Down-sweep.**

- $P_e$: junction voltage $v_e = \tfrac{1}{2}R_{root}\big(b_{root}/R_{root} + a_S/R_S\big) = 2.445512$; wave to $S$: $2v_e - a_S = 4.913115$
- $S$: common current $i = (4.913115 + 2.863973 + 0 - 2.841882)/(2\cdot 1017.713684) = 2.424654$ mA
  - to the inductor: $b_L - 2\cdot 1000\cdot i = -1.985334$ (stored as the new $a_L$)
  - to $P_o$: $a_{Po} - 2\cdot 7.713684\cdot i = -2.879288$
- $P_o$: $v_{Po} = -2.860585$; to the capacitor: $2v_{Po} - b_C = -2.857196$ (stored as the new $a_C$)

**Outputs.** $v_o = 2.860585$ V, $i_L = 2.424654$ mA.

| $n$ | $v_d$ | $v_e$ | $v_o$ | $i_L$ (mA) |
|---|---|---|---|---|
| 1 | 3.140972 | 2.445512 | 2.860585 | 2.424654 |
| 2 | 3.170151 | 2.479265 | 2.847507 | 1.601082 |
| 3 | 3.195174 | 2.508981 | 2.822824 | 0.894046 |
| 4 | 3.215689 | 2.534101 | 2.788591 | 0.313636 |
| 5 | 3.231537 | 2.554170 | 2.746945 | −0.135411 |

Identical to the K-method (F08) and to trapezoidal MNA. All three are the same discretisation.

## 5. When the tree is not enough

- **Topologies that are not series/parallel**, or that contain multiport linear elements, need an **R-type adaptor**: a junction with a dense scattering matrix. Werner, Smith and Abel derive that matrix from an MNA description of the junction.
- **Several nonlinear elements** cannot all sit at one scalar root. Werner, Nangia, Smith and Abel collect them into a vector root behind an R-type adaptor, which is what §4 did informally. The alternatives below keep each nonlinearity as a leaf and iterate.

## 6. SIM and wave-domain Newton–Raphson, by hand

Take the DC bias problem at node `d`. Seen from that node there are two nonlinear one-ports:

1. the MOSFET channel: $i_1 = I_D(1.0,\ v_1)$;
2. the base input: a diode $i_2 = (I_S/\beta_F)(e^{v_2/V_T} - 1)$ in series with $R_b = (\beta_F + 1)\,R_E'$, where $R_E' = R_E \parallel (R_s + R_L) = 502.4876$ Ω, so $R_b = 50751.24$ Ω.

The linear network seen from the two ports is $v = e - R\,i$ with

$$e=\begin{bmatrix}5\\5\end{bmatrix},\qquad R=\begin{bmatrix}R_D & R_D\\ R_D & R_D + R_b\end{bmatrix}$$

**Scattering Iterative Method (SIM).** Give each nonlinear port a resistance $Z_k$; $Z = \mathrm{diag}(Z_1, Z_2)$.

- *Local step:* for each port solve $v + Z_k\,g_k(v) = a_k$ for $v$ (a scalar problem; closed-form for the quadratic MOSFET, Lambert-W or scalar Newton for the diode), then $b_k = 2v - a_k$.
- *Scattering step:* $a = S\,b + c$, with $S = (R - Z)(R + Z)^{-1}$ and $c = 2Z(R + Z)^{-1}e$.
- Repeat until the waves stop changing.

The $Z_k$ are free parameters that decide how fast this converges:

| Choice of $Z$ | Iterations to $10^{-12}$ | Behaviour |
|---|---|---|
| $Z = (R_D, R_D) = (4\text{ k}\Omega, 4\text{ k}\Omega)$ | 63 | linear convergence, error shrinks by about 0.68 per sweep |
| $Z = (80\text{ k}\Omega, 450\ \Omega)$, near the devices' small-signal resistances | 5 | fast |
| **WD Newton–Raphson:** update $Z_k = 1/g_k'(v_k)$ every sweep | 5 | quadratic; ends at $Z = (80000,\ 453.576)$ Ω |

For the first choice, $S = \begin{bmatrix}-0.035242 & 0.070483\\ 0.070483 & 0.859034\end{bmatrix}$ and $c = (4.823792,\ 0.352415)$. The entry 0.859 is the diode port reflecting most of its wave back, which is why convergence is slow.

Why adapting helps: for a one-port $i = g(v)$, the local wave map has slope $db/da = (1 - Zg')/(1 + Zg')$. Setting $Z = 1/g'$ makes that slope zero, so errors in $a$ are not passed on. That is the wave-domain Newton–Raphson method of Bernardini, Bozzo, Fontana and Sarti.

All three variants converge to $v_1 = v_d = 3.592396546$ V and $v_2 = v_{be} = 0.699783397$ V: the operating point of file 00.

## 7. Strengths and weaknesses

| Strengths | Weaknesses |
|---|---|
| No global matrix: two sweeps of $O(1)$ work per element | Tree structure needs series/parallel topology; otherwise R-type adaptors with dense matrices |
| Passive elements stay passive after discretisation; robust in fixed-point arithmetic | One nonlinearity is free; several need a vector root or iteration (SIM, WD-NR) |
| Modular: swap one element without touching the others | Fixed step, trapezoidal only in the basic form; frequency warping |
| Parameter changes are local (one port resistance and its ancestors) | Nonlinear capacitors and inductors do not fit the basic rules |
| Excellent for real-time audio | No access to $G$, $C$, noise: AC, noise, HB, PAC are not available |

## 8. Complexity

Let $E$ be the number of elements, $n_v$ the size of the root nonlinearity, $r$ the port count of the largest R-type adaptor.

**CPU.**

| Item | Cost |
|---|---|
| Per sample, tree sweeps | $O(E)$ (here 5 leaves, 3 adaptors: about 30 multiply–adds) |
| Per sample, root | $O(I\,n_v^3)$ dense (here 2×2) |
| R-type adaptor | $O(r^2)$ per sample for the scattering product; $O(r^3)$ once to build it |
| SIM / WD-NR | sweeps × (local scalar solves + one scattering product); WD-NR also rebuilds $S$ each sweep, $O(r^3)$ |
| Memory | one delay per reactive element, plus scattering matrices |

**GPU.** The same verdict as F08 for one instance: strictly sequential in time, tiny per-sample work, so a GPU is slower than a CPU. Inside one sample the local nonlinear solves of SIM are independent and could run in parallel, but there are too few of them to matter. Batches of many instances are the only good GPU use.

## 9. Where to see it

chowdsp_wdf (C++), RT-WDF (C++), pywdf (Python), Faust `wdmodels`.

Primary references: Fettweis, "Wave digital filters: theory and practice," *Proc. IEEE* 74(2):270–327, 1986; Werner, Smith & Abel, "Wave digital filter adaptors for arbitrary topologies and multiport linear elements," *Proc. DAFx-15*, 2015; Werner, Nangia, Smith & Abel, "Resolving wave digital filters with multiple/multiport nonlinearities," *Proc. DAFx-15*, 2015; Bernardini, Bozzo, Fontana & Sarti, "A wave digital Newton–Raphson method for virtual analog modeling of audio circuits with multiple one-port nonlinearities," *IEEE/ACM Trans. Audio, Speech, and Language Processing* 29:2162–2173, 2021; Chowdhury, "chowdsp_wdf: an advanced C++ library for wave digital circuit modelling," arXiv:2210.12554, 2022.
