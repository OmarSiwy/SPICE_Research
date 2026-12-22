# 00 · The shared example: one circuit, five custom models

Every file in this collection works on the same small circuit, so that numbers can be compared across formulations and analyses. All numbers were computed with a short Python script and copied here; they are not estimates.

## 1. The circuit

A common-source MOSFET stage drives an emitter follower, which drives an LC low-pass filter and a load.

```
 VDD = 5 V ───┬──────────────────────┐
              │                      │ C
            [RD] 4 kΩ             B ┌┘
              │                     │  Q1  (custom "EM1" npn)
     d ───────┼─────────────────────┤
              │ D                   └┐
 Vin ── g ──G┤  M1 (custom "SQL" nMOS)│ E
              │ S                    e ──┬──[ L1: 1 mH + Rs 10 Ω ]── out ──┬───────┐
             GND                         │                                 │       │
                                       [RE] 1 kΩ                         [C1]    [RL] 1 kΩ
                                         │                            q(v) nonlinear │
                                        GND                               GND     GND
```

```
VDD vdd 0   5
VIN g   0   u(t)                         ; 1.0 V at the operating point
RD  vdd d   rt   r0=4k  tc1=1m
M1  d g 0   sql  k=2m vth=0.5 lambda=0.05 gamma=0.667
Q1  vdd d e em1  is=1e-14 bf=100 br=2
RE  e 0     rt   r0=1k
L1  e out   lrs  l=1m rs=10
C1  out 0   cnl  c0=100n a=0.1
RL  out 0   rt   r0=1k
```

Unknowns used almost everywhere: $x = [\,v_d,\ v_e,\ v_o,\ i_L\,]^T$ (node voltages of `d`, `e`, `out`, and the inductor current flowing from `e` to `out`). The two ideal sources fix $v_g = u(t)$ and $v_{vdd} = V_{DD}$. Temperature is 300 K, so $V_T = kT/q = 25.852$ mV.

## 2. The five custom models

A "custom model" here means: we write the equations ourselves instead of using a simulator built-in. Each model must hand the simulator the same five things. This is the **device contract**:

| What the device returns | Symbol | Used by |
|---|---|---|
| Static (resistive) current | $f$ | every analysis |
| Stored charge or flux | $q$ | transient, AC, HB, PSS |
| Conductance $\partial f/\partial v$ | $g$ | Newton, AC, sensitivities |
| Capacitance $\partial q/\partial v$ | $c$ | Newton in transient, AC, HB |
| Noise power spectral density | $S$ | noise, PNOISE |

| Model | Equations | Derivatives | Noise (one-sided) |
|---|---|---|---|
| **RT** resistor | $i = v/R$, $R = R_0[1 + TC_1(T - T_{nom})]$ | $g = 1/R$ | $S_i = 4kT/R$ |
| **CNL** capacitor | $q(v) = C_0\,(v + \tfrac{a}{2}v^2)$, $i = dq/dt$ | $c(v) = C_0(1 + a v)$ | none |
| **LRS** inductor | $v = d\phi/dt + R_s i$, $\phi = L\,i$ | $d\phi/di = L$ | $S_v = 4kTR_s$ in series |
| **SQL** nMOS | cutoff ($v_{ov}\le 0$): $I_D = 0$. Saturation ($v_{ds}\ge v_{ov}$): $I_D = \tfrac{K}{2}v_{ov}^2(1+\lambda v_{ds})$. Triode: $I_D = K(v_{ov}v_{ds} - \tfrac12 v_{ds}^2)(1+\lambda v_{ds})$. Here $v_{ov} = v_{gs} - V_{th}$. | saturation: $g_m = K v_{ov}(1+\lambda v_{ds})$, $g_{ds} = \tfrac{K}{2}v_{ov}^2\lambda$ | $S_i = 4kT\gamma g_m$, drain to source |
| **EM1** npn | $I_F = I_S(e^{v_{be}/V_T}-1)$, $I_R = I_S(e^{v_{bc}/V_T}-1)$, $I_C = I_F - I_R(1+1/\beta_R)$, $I_B = I_F/\beta_F + I_R/\beta_R$, $I_E = I_C + I_B$ | $g_F = I_S e^{v_{be}/V_T}/V_T$, $g_R = I_S e^{v_{bc}/V_T}/V_T$ | $2qI_C$ (c–e), $2qI_B$ (b–e) |

Notes on the models:

- **RT** is linear in voltage. Temperature only rescales $R$. At 300 K, $R = R_0$.
- **CNL** is charge-based on purpose. The current is the time derivative of a charge function, not $C(v)\,dv/dt$. File `formulations/03` shows that this choice decides whether charge is conserved.
- **LRS** is a branch model: one equation relating its own voltage and current, with no internal node. At DC it is a 10 Ω resistor, not a short.
- **SQL** is continuous with continuous first derivatives across the region boundaries, but its second derivative jumps. That is enough for Newton and too little for Volterra distortion exactly at a boundary.
- **EM1** is the Ebers–Moll transport model without charge storage. The transistors here are static; the only energy storage in the circuit is C1 and L1.

### Verilog-A sketches of the same models

This is how the contract looks to a Verilog-A compiler such as OpenVAF, which derives $g$ and $c$ automatically. These sketches were **not compiled** for this collection.

```verilog
`include "disciplines.vams"
`include "constants.vams"

module rt(p, n);                       // resistor with temperature coefficient
  inout p, n; electrical p, n;
  parameter real r0 = 1k, tc1 = 0.0, tnom = 300.0;
  real r;
  analog begin
    r = r0 * (1.0 + tc1 * ($temperature - tnom));
    I(p, n) <+ V(p, n) / r;
    I(p, n) <+ white_noise(4.0 * `P_K * $temperature / r, "thermal");
  end
endmodule

module cnl(p, n);                      // charge-based nonlinear capacitor
  inout p, n; electrical p, n;
  parameter real c0 = 100n, a = 0.0;
  analog I(p, n) <+ ddt(c0 * (V(p, n) + 0.5 * a * V(p, n) * V(p, n)));
endmodule

module lrs(p, n);                      // inductor with series loss
  inout p, n; electrical p, n;
  parameter real l = 1m, rs = 0.0;
  analog begin
    V(p, n) <+ ddt(l * I(p, n)) + rs * I(p, n);
    V(p, n) <+ white_noise(4.0 * `P_K * $temperature * rs, "thermal");
  end
endmodule

module sql(d, g, s);                   // square-law nMOS, vds >= 0 assumed
  inout d, g, s; electrical d, g, s;
  parameter real k = 2m, vth = 0.5, lambda = 0.0, gamma = 0.667;
  real vov, vds, id, gm;
  analog begin
    vov = V(g, s) - vth;  vds = V(d, s);
    if (vov <= 0.0)       begin id = 0.0; gm = 0.0; end
    else if (vds >= vov)  begin id = 0.5*k*vov*vov*(1.0+lambda*vds); gm = k*vov*(1.0+lambda*vds); end
    else                  begin id = k*(vov*vds-0.5*vds*vds)*(1.0+lambda*vds); gm = k*vds*(1.0+lambda*vds); end
    I(d, s) <+ id;
    I(d, s) <+ white_noise(4.0 * `P_K * $temperature * gamma * gm, "channel");
  end
endmodule

module em1(c, b, e);                   // Ebers-Moll transport model, no charge storage
  inout c, b, e; electrical c, b, e;
  parameter real is = 1e-14, bf = 100.0, br = 2.0;
  real ifw, irv;
  analog begin
    ifw = is * (limexp(V(b, e) / $vt) - 1.0);
    irv = is * (limexp(V(b, c) / $vt) - 1.0);
    I(b, e) <+ ifw / bf;
    I(b, c) <+ irv / br;
    I(c, e) <+ ifw - irv;
    I(c, e) <+ white_noise(2.0 * `P_Q * abs(ifw - irv), "shot_c");
    I(b, e) <+ white_noise(2.0 * `P_Q * abs(ifw / bf), "shot_b");
  end
endmodule
```

## 3. The circuit equations in one line

With the sum of currents *leaving* each node set to zero, the whole circuit is

$$\frac{d}{dt}\,q(x) + f(x, u) = 0$$

$$
f(x,u)=\begin{bmatrix}
(v_d - V_{DD})/R_D + I_D(u, v_d) + I_B(v_d - v_e,\ v_d - V_{DD})\\[2pt]
v_e/R_E - I_E(v_d - v_e,\ v_d - V_{DD}) + i_L\\[2pt]
-\,i_L + v_o/R_L\\[2pt]
-(v_e - v_o) + R_s\, i_L
\end{bmatrix},
\qquad
q(x)=\begin{bmatrix}0\\ 0\\ q_C(v_o)\\ L\, i_L\end{bmatrix}
$$

Rows 1–2 have no $q$: nodes `d` and `e` are **algebraic**. Rows 3–4 are **differential**. That mix is why circuits are differential-algebraic equations (DAEs), not ODEs.

The two Jacobians every analysis reuses:

$$
G=\frac{\partial f}{\partial x}=\begin{bmatrix}
\tfrac1{R_D}+g_{ds}+\tfrac{g_F}{\beta_F}+\tfrac{g_R}{\beta_R} & -\tfrac{g_F}{\beta_F} & 0 & 0\\
-g_F(1+\tfrac1{\beta_F})+g_R & \tfrac1{R_E}+g_F(1+\tfrac1{\beta_F}) & 0 & 1\\
0&0&\tfrac1{R_L}&-1\\
0&-1&1&R_s
\end{bmatrix},\qquad
C=\frac{\partial q}{\partial x}=\mathrm{diag}\big(0,\ 0,\ C_0(1+a v_o),\ L\big)
$$

## 4. Reference results

**DC operating point** at $u = 1.0$ V (derived step by step in `formulations/01` and `analyses/01`):

| Quantity | Value | Quantity | Value |
|---|---|---|---|
| $v_d$ | 3.592397 V | $I_D$ | 0.294905 mA |
| $v_e$ | 2.892613 V | $I_C$ | 5.699591 mA |
| $v_o$ | 2.863973 V | $I_B$ | 56.9959 µA |
| $i_L$ | 2.863973 mA | $I_E$ | 5.756587 mA |
| $V_{BE}$ | 0.699783 V | current in $R_D$ | 0.351901 mA |
| $g_m$ (M1) | 1.179620 mS | $g_F$ (Q1) | 220.470 mS |
| $g_{ds}$ (M1) | 12.5 µS ($r_o$ = 80 kΩ) | $g_\pi = g_F/\beta_F$ | 2.204700 mS |
| $C(v_o)$ | 128.640 nF | $q_C(v_o)$ | 327.409 nC |

$$
G_{op}=\begin{bmatrix}
2.467200\text{e-3} & -2.204700\text{e-3} & 0 & 0\\
-0.2226747 & 0.2236747 & 0 & 1\\
0&0&1.0\text{e-3}&-1\\
0&-1&1&10
\end{bmatrix}\ \text{(S, mixed units in the branch row)},\qquad
C_{op}=\mathrm{diag}(0,\,0,\,128.640\text{ nF},\,1\text{ mH})
$$

**Small-signal summary** (from `analyses/04`): DC gain $v_o/u = -4.1045$; two poles at $-29137 \pm j\,85541$ rad/s, which is $f_0 = 14.38$ kHz with $Q = 1.55$; gain peak 6.72 at 12.8 kHz.

## 5. Stimuli and variants used later

| Name | Definition | Used in |
|---|---|---|
| Step | $u$ ramps 1.0 → 1.1 V over 2 µs, then holds. Step size $h$ = 2 µs. | transient, state-space, WDF, pH, relaxation |
| Tone | $u = 1.0 + A\cos(2\pi\cdot 10\text{ kHz}\cdot t)$, $A$ = 0.1 (mild) or 0.2 (Q1 cuts off part of each cycle) | HB, shooting, PAC |
| AM carrier | $u = 1 + A(t)\cos(2\pi\cdot 1\text{ MHz}\cdot t)$, $A(t) = 0.3(1-e^{-t/50\,\mu s})$ | MPDE |
| Linear-C variant | C1 replaced by its operating-point value 128.640 nF ($a = 0$) | state-space, WDF |
| Feedback variant | add R1 = 10 kΩ (Vin → g) and RF = 10 kΩ (out → g), Vin = −0.8 V | loop gain |
| Diode bench | diode-connected Q1 and C1 to ground, fed by $1 + 0.5\cos\omega t$ through 1 kΩ | HB by hand |
| LC oscillator | L1 and a linear 100 nF capacitor, 1 mS loss, cubic negative-resistance device | oscillator PSS, phase noise |
| CV-loop variant | add $C_{gs}$ = 10 pF directly across Vin | index, MONA |

## 6. The requirement vocabulary

Each analysis file opens with a box listing which of these it needs from the formulation underneath.

| Code | Requirement | Meaning |
|---|---|---|
| R1 | f/q split | residual written as $f(x,t) + dq(x)/dt = 0$ with $q$ as charges and fluxes |
| R2 | Analytic Jacobians | $G = \partial f/\partial x$ and $C = \partial q/\partial x$ from each device |
| R3 | Smoothness | at least continuous first derivatives for Newton; higher for Volterra and for fast HB convergence |
| R4 | Index ≤ 1, consistent start | most integrators assume this; index-2 configurations need care |
| R5 | Adjoint solves | solve $A^T y = b$ with the same factors |
| R6 | Complex solves | factor $G + j\omega C$ at many frequencies |
| R7 | Noise definitions | per-device noise sources with bias dependence |
| R8 | Time-varying linearisation | store $G(t)$, $C(t)$ along a trajectory |
| R9 | Matrix-free operator | Jacobian-times-vector without assembling the matrix |
| R10 | Partitioning or events | split the circuit into blocks or latent regions |
| R11 | Port definitions | explicit ports with reference impedance |

## 7. Symbols used in the complexity sections

| Symbol | Meaning | Value for this circuit |
|---|---|---|
| $N$ | unknowns in the formulation | 3 (NA), 4 (reduced MNA), 8 (full MNA), 27 (tableau) |
| $m$ | devices; $m_{nl}$ nonlinear devices | 9; 3 (M1, Q1, C1) |
| $z$ | nonzeros in the Jacobian | 10 for the 4×4 |
| $z_{LU}$ | nonzeros in the LU factors | 10 (no fill) |
| $I$ | Newton iterations per solve | 3–5 |
| $T_s$ | time steps | 50–400 |
| $K$, $S$ | harmonics; time samples $S = 2K+1$ | $K$ = 3–30 |
| $N_f$, $P$, $M$ | frequency points; parameters; statistical samples | — |
| $p$ | parallel lanes available on a GPU | — |
