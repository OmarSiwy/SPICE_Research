# Round 4, lane `dynamics`: multirate with nonlinear devices, and a PLL

Agent `dynamics`, candidate prefix `D`. Everything here is a **count** (steps, Newton iterations, unknown-solves, device evaluations, digital events) from Python prototypes on a 2-core CPU. No wall time, no GPU, no production device model, no MNA source branches. Label on every number unless stated otherwise: **measured here**. Where a number rests on one circuit it says so.

Item 3 of the brief (phase noise of the locked loop by A6 against Monte Carlo) was **not run**; section 4 says what the event record would have to carry (argued).

## 0. Verdicts

| Question | Answer | Data behind it |
|---|---|---|
| Does S1 survive nonlinear devices? | Yes as a mechanism, with a different audit. At the single-rate tolerance it saves 5.3-10.0x unknown-solves and 5.0-9.8x device evaluations at 0.7-0.9x of the single-rate error on event-local logic with an ideal rail, 3.2-3.8x / 1.8-2.5x on a logic block with 12-18% mean activity, 5.0-6.9x / 4.3-6.0x on a ring beside a slow bias network. | 5 circuits of 97-489 rows, bench MOSFET, reltol 1e-3, two absolute tolerances |
| Where does it fail? | Sample-and-hold: 4.2-5.2x the single-rate error at equal tolerance; 2.08x unknown-solves and 1.44x evaluations at matched error (one setting). Shared supply rail: device-evaluation saving falls to 0.5-2.5x in all 9 rail cases on the two circuits whose activity starts at a source edge (chains, logic); on the travelling front D1 keeps 4.6-4.9x (3 cases) and round 3's rule 2.0-2.8x. SPICE's default vntol of 1 uV: rows near 0 V are promoted by microvolt rail coupling. | 1 S/H circuit; 3 circuits, 12 rail cases |
| ESpice's rail finding | **Reproduced** on chains and logic. With the rail in the fast set every device on it is evaluated in every fine Newton iterate (chain blocks: evaluation saving 9.8x -> 2.3-2.5x), and round 3's audit evaluates every rail-adjacent row (45% of its evaluations on the 200-stage chain). | chains, front, logic with a resistive rail |
| Does "the rail as its own block" fix it? | **Only when rail noise is under the tolerance**: 9.80x / 9.55x against 10.02x / 9.78x with an ideal rail (one circuit, one regime). At 1 ohm / 2 pF (dips near 2 mV) it gives 3.8x / 2.2x; at 5-40 ohm 0.5-1.6x. Followers of a noisy rail really move. | chains, 4 rail strengths |
| S1: hook or registration? | **Hook.** Section 2.7. | |
| PLL: which solver? | S4 with phase events (D5): 127-178x fewer steps, 168-215x fewer Newton iterations, 12.6-16x fewer VCO evaluations, 22-29x fewer unknown-solves than the best transient run, at 97-290x lower control-voltage error. Plain transient predicted a wrong number of cycle slips in all 3 configurations (at reltol 1e-3 in two, at 1e-4 in the third). | one behavioural PLL, 3 configurations (N = 16 slipping, N = 64, fast loop filter) |
| B5 on a PLL | Does not pay: 1.28x fewer steps, 1.62x **more** Newton iterations than the trapezoid at reltol 1e-5; event rejections are 0.08-0.36% of steps. The step is set by the oscillation, not by events. | same PLL, N = 16 |
| Unwarped envelope on a PLL | Works at the forced carrier N f_ref (it does not collapse as on round 3's bare VCO, because pump corners bound the slow step), at 6.4x the evaluations of the warped form at matched error. | N = 16; N = 64 gives at least 6.5x |

## 1. What was built

`d1_mr.py`: trapezoid in charge form on `bench.py`'s nodal MOSFET bench (copied unchanged), per-row third-divided-difference LTE with a per-row history, full Newton, single-rate driver and a slab multirate driver sharing every kernel. Reference: single-rate at reltol 3e-5 (cached). Error: maximum node error against the reference at every accepted point (fast rows at fine points, the rest at slab ends); for the ring circuit the ring rows are excluded and the ring is judged by the shift of its last crossing.

Slab scheme (S1 as round 3 defined it): compound macro step of all rows; F0 = rows failing the macro LTE + rows in the scope of a local source corner inside the slab; F is re-integrated on a sub-system (devices touching F only) with its own LTE while every other row is its quadratic macro interpolant; a ledger per non-F row; promotion on the fly.

Variants:

- **S1-r3**: round 3's rule ported. The complete KCL defect of every interface row is evaluated at each fine substep with the neighbours' actual values (values-only device evaluations), integrated to a charge, promotion when |Q|/c exceeds the row tolerance, charge carried between slabs, F0 rebuilt each slab.
- **D1**: the ledger assembled from the fast devices' own stamps (section 2.1), leaky, sticky fast set with demotion, redo on overshoot.
- **D3**: D1 with the macro step solved only for rows not known to be fast.
- **D2**: high-degree rows (rails) as a linearised shadow block.
- `lte`: no promotion (negative control). `-app`: ledger applied at the slab end instead of carried.

Circuits (all `bench.py` devices; sizes are rows / MOS):

| Name | Content | Size |
|---|---|---|
| chains | 40 chains of 8 inverters, one chain pulsed (rise 0.1 ns, fall 1.0 ns), 39 static | 320 / 640 |
| front | one chain of 200 inverters, an edge travels all of it | 200 / 400 |
| logic | 300 random gates (inverter, NAND, NOR), 8 of 32 inputs toggle (`logic2`: 2 of 32) | 489 / 978 |
| ring | 5-stage current-starved ring (226 ps period, 34 cycles) beside a 24-section RC ladder under a slow ramp and 48 mirror cells with 100 fF loads; the ladder end drives the ring's tail | 126 / 203 |
| sh | 1 GHz clock on an NMOS switch, 50 fF hold node, 16 unity OTA buffers (150 fF), 48-section RC load, 60 MHz input | 97 / 81 |

Rail variants replace the ideal supply by one unknown node feeding every PMOS source and bulk: `vstiff` 0.2 ohm + 50 pF (dips about 0.1 mV), `stiff` 1 ohm + 2 pF (about 2 mV), `mid` 5 ohm + 0.2 pF, `weak` 40 ohm, no decap (about 20 mV).

Two absolute tolerances were run: vntol 1e-6 V (SPICE default; the promotion test then has its own floor of 1e-4 V) and vntol 1e-4 V (round 3's value, used by every driver).

## 2. Multirate on nonlinear circuits

### 2.1 D1: the free leaky ledger

Three changes to round 3's audit, each forced by a measured failure.

1. **No audit evaluations.** A device that touches no fast row has every terminal on its interpolant, so it contributes nothing to what multirate changed. The deviation-induced defect of a non-fast row i is therefore a sum over the devices already evaluated in the fast solve:
   `Qdef_i(tau) = sum over d in D(F) touching i of [ q_d->i(y(tau)) - qbase_d->i(tau) + integral( I_d->i(y) - Ibase_d->i ) ]`,
   where the base is the linear-in-time interpolation of the device's terminal current and charge between the slab's two macro states. That base is exactly what the macro trapezoid step assumed, so `Qdef_i` is zero when the fast rows equal their macro values. Cost: per-device currents and charges kept at the two slab ends (they exist after the macro solve); no evaluation.
2. **Leaky.** A driven node does not keep a charge defect; it relaxes through its own conductance. The row's deviation obeys `c_i d' + g_i d = -dQdef_i/dt`, integrated exactly per substep: `d <- d exp(-h g/c) - (dQdef/c) phi(h g/c)`, `phi(z) = (1-exp(-z))/z`, with `g_i`, `c_i` the smaller of the macro Jacobian's diagonal at the two slab ends. With g = 0 this is round 3's `-Q/c`. Promotion when |d| exceeds the row tolerance; the promoted row starts at interpolant + d.
3. **Redo on overshoot.** If |d| jumps past 3x the tolerance inside one substep, the substep is undone, the row promoted at its start and the substep repeated. Without this the logic block showed a 37.6 mV error at one row (3.7x single-rate) in every D1 run; with it 9.7-14.6 mV (0.96-1.43x).

Plus a sticky fast set: rows in F at a slab's end stay in F0 unless the fine result equals the macro result within a quarter of the tolerance and the macro LTE passes.

### 2.2 Results, ideal rail

"US" = unknown-solves saved, "ev" = device evaluations saved (with-derivative plus values-only, rejected attempts included), "err" = maximum error over the single-rate run's maximum error. Single-rate at the same tolerance is 1.00.

vntol 1e-4 V (log `out_v4.txt`):

| Circuit (single-rate steps, error) | S1-r3: US / ev / err | D1 | D3 |
|---|---|---|---|
| chains (158, 21.8 mV) | 6.41 / 6.34 / 0.73 | 6.30 / 6.27 / 0.73 | 10.02 / 9.78 / 0.73 |
| front (941, 231 mV) | 5.38 / 5.01 / 0.70 | 5.35 / 5.08 / 0.89 | 9.15 / 8.20 / 0.89 |
| logic (401, 23.4 mV) | 3.15 / 1.81 / 0.89 | 3.26 / 2.33 / 1.06 | 3.79 / 2.46 / 0.97 |
| ring (1,650, 3.78 mV on slow rows) | 5.02 / 4.31 / 0.98 | 6.90 / 6.03 / 0.42 | not run at this tolerance |
| sh (208, 0.64 mV) | 3.59 / 2.26 / **4.26** | 2.88 / 1.59 / **4.20** | not run |

vntol 1e-6 V (log `out_final.txt`, ring from `out_ring6.txt`):

| Circuit (single-rate steps, error) | S1-r3 | D1 | D3 | `lte` control: err |
|---|---|---|---|---|
| chains (249, 9.5 mV) | 9.26 / 9.22 / 1.04 | 9.18 / 9.16 / 1.07 | 12.82 / 12.42 / 1.04 | 1.17 |
| front (1,454, 89.9 mV) | 5.47 / 4.65 / 0.75 | 5.76 / 5.17 / 0.89 | 8.23 / 6.76 / 0.84 | **3.98** |
| logic (718, 10.2 mV) | 2.35 / 1.23 / 1.39 | 2.98 / 2.08 / 1.43 | 3.38 / 2.20 / 1.28 | **48.6** |
| logic2 (95, 1.44 mV) | 4.94 / 4.93 / 2.40 | 4.96 / 4.94 / 1.89 | 5.57 / 5.53 / 1.89 | 1.89 |
| ring (1,999, 3.04 mV) | 4.53 / 3.80 / 1.09 | 7.44 / 6.52 / 0.74 | 2.94 / 2.63 / **2.36** (earlier run, before the redo and floor fixes; the final run did not finish in 100 s) | 0.79 |
| sh (208, 0.75 mV) | 3.38 / 2.32 / **5.24** | 3.51 / 2.30 / **4.30** | 1.59 / 0.73 / **6.31** | 21.6 |

Ring phase (shift of the 34th rising crossing against the reference, in cycles): single-rate +0.043 to +0.057; S1-r3 +0.049 to +0.052; D1 -0.011 to -0.032; D1-app +0.005 to +0.044.

Readings:

1. **The front error is a timing error.** 90-231 mV at one row is a sub-picosecond shift of a 1.2 V edge; it is the single-rate run's own figure. Error ratios on `front` compare edge timing.
2. **A travelling logic front is a multirate workload**, against round 3's finding for an RC diffusion front. The single-rate run needs 941-1,454 steps here (65-77 on the RC ladder), and the active set is 13-24 rows of 200.
3. **Round 3's audit loses its evaluation saving as activity grows**: on `logic` 22-25% of S1-r3's evaluations are audit evaluations (185k of 756k; 441k of 2.0M) and its evaluation saving is 1.23-1.81x where D1 keeps 2.08-2.33x. On `chains` and `front` (few interface rows) the two are level.
4. **LTE-only acceptance** is 3.98x (front) and 48.6x (logic) in error: round 3's "dead" stands on nonlinear circuits. On chains, logic2 and ring it stays within 0.8-1.9x: promotion matters where activity propagates.
5. **Sample-and-hold fails the 2x bound** in every variant. The single-rate run is over-accurate on the slow buffer chain (0.64-0.75 mV against an LTE tolerance near 4 mV) because clock edges force small steps on all rows; multirate gives the slow rows the error their own tolerance allows. Matched error needs reltol 1e-4 in the multirate run: 2.08x unknown-solves, 1.44x evaluations at 0.82x error (vntol 1e-6). At vntol 1e-4 the same tightening left the error at 4.4x (2.08x / 1.13x). One circuit, 97 rows.
6. **Carry or apply** (the audit's open decision 11): with the leaky ledger, carry is as accurate and cheaper. logic: 2.98 / 2.08 / 1.43 carried, 3.00 / 1.96 / 1.41 applied. ring: 7.44 / 6.52 / 0.74 against 5.78 / 5.14 / 0.49 (vntol 1e-6); 6.90 / 6.03 / 0.42 against 6.71 / 5.78 / 0.89 (vntol 1e-4). Applying costs one values-only evaluation of every device per refined slab.
7. **Without the leak** (D1-nolk, run before the last two fixes): ring 5.15 / 4.63 against 6.15 / 5.43; logic 2.14 / 1.34 against 2.41 / 1.58.

### 2.3 Promotions, demotions, fast-set size

vntol 1e-4, D1 (S1-r3 in brackets):

| Circuit | Macro steps | Fine substeps | Promotions | Demotions | Distinct fast sets | Mean / max fast set |
|---|---|---|---|---|---|---|
| chains | 22 [24] | 148 [149] | 3 [6] | 16 [0] | 6 [10] | 1.2% / 8 rows |
| front | 64 [103] | 1,207 [1,195] | 116 [232] | 148 [25] | 168 [301] | 6.2% / 16 |
| logic | 22 [24] | 415 [506] | 181 [374] | 289 [134] | 102 [237] | 15.0% / 150 (31%) |
| ring | 36 [133] | 1,681 [1,815] | 21 [192] | 16 [11] | 19 [75] | 9.7% / 19 |
| sh | 24 [36] | 206 [269] | 47 [106] | 36 [7] | 47 [52] | 20.7% / 37 |

"Distinct fast sets" is the number of sub-system patterns built: one per 2-10 substeps on front and logic. Their symbolic cost is not in any count above. The mean fast set here (1-21% of rows) is larger than ESpice's probe (0.005-2.9%) because it counts promoted and sticky rows over refined slabs, not rows under a 2x step bound.

### 2.4 D3: do not solve known-fast rows in the macro step

The compound macro step costs most of what is left: on `front` 61% of D1's unknown-solves were macro Newton iterates in the first run (about 8 per macro step, because the aliased front makes Newton work). D3 holds the rows known to be fast (the sticky set and rows in the scope of a corner inside the slab) at their start value in the macro solve; the ledger's base cancels whatever value they are given. Macro Newton iterates fell from 433-584 to 106-145 on `front` (runs before the last two fixes).

- Gains on event-driven sets: chains 10.0-12.8x against 6.3-9.2x; front 8.2-9.2x against 5.4-5.8x; logic 3.4-3.8x against 3.0-3.3x.
- **Fails on oscillating or analog fast sets**: ring 2.94x at 2.36x error (5.79x at 13.95x with the looser threshold; both from runs before the last two fixes); sh 1.59x / 0.73x at 6.3x error. A compound trapezoid step across many periods lands near the cycle average; a held value does not, and the first-order ledger cannot repair a base that far off.
- So D3 is a per-partition choice (hold rows whose activity is an edge), not a default.

### 2.5 The supply rail

US / ev / err; vntol 1e-4 unless marked; "-" not run or not finished in 100 s.

| Circuit, rail | S1-r3 | D1 | D3 | D3 + D2 |
|---|---|---|---|---|
| chains, ideal | 6.41 / 6.34 / 0.73 | 6.30 / 6.27 / 0.73 | 10.02 / 9.78 / 0.73 | = D3 |
| chains, vstiff | 2.10 / 1.19 / 0.68 | 6.11 / **2.49** / 0.68 | 9.63 / **2.28** / 0.68 | **9.80 / 9.55 / 0.68** |
| chains, stiff | 1.55 / 1.11 / 0.68 | 6.21 / 2.10 / 0.68 | 9.57 / 1.68 / 0.68 | 3.79 / 2.19 / 0.69 |
| front, vstiff | 5.59 / 2.84 / 0.76 | 5.02 / 4.60 / 0.92 | 4.99 / 3.12 / 0.90 | - |
| front, stiff | 4.01 / 2.03 / 0.60 | 5.34 / 4.88 / 0.91 | 3.84 / 2.96 / 0.87 | - |
| logic, vstiff | - | 2.88 / 1.27 / 0.98 | 3.64 / 1.33 / 1.21 | - |
| chains, vstiff (vntol 1e-6) | 2.78 / 1.22 / 0.70 | 2.82 / 1.28 / 0.99 | 9.45 / 1.55 / 0.92 | D1 + D2: 2.59 / 1.54 / 1.08 |
| chains, stiff (1e-6) | 1.11 / 0.71 / 1.28 | 2.48 / 1.09 / 0.99 | 5.96 / 1.37 / 0.78 | D1 + D2: 2.39 / 1.47 / 0.89 |
| chains, mid (1e-6) | 1.06 / 0.76 / 0.82 | 1.68 / 0.96 / 0.95 | 3.11 / 1.13 / 1.93 | D1 + D2: 1.56 / 1.06 / 0.77 |
| chains, weak (1e-6, before the promotion floor) | 1.25 / 0.74 / 1.34 | 0.93 / 0.70 / 0.49 | - | D1 + D2: 0.63 / 0.47 / 0.74 |
| logic, vstiff (1e-6) | 1.12 / 0.53 / 1.48 | 1.86 / 0.83 / 0.94 | 3.26 / 1.19 / 1.30 | - |
| logic, weak (1e-6, before the floor) | 1.02 / 0.52 / 1.59 | 1.32 / 0.80 / 2.50 | - | D1 + D2: 1.01 / 0.56 / 6.98 |

Three mechanisms, each seen in a trace:

1. **Scope closure.** The rail is in the scope of every source that drives a PMOS gate, so it joins F0 at every input edge, and the fast sub-system then evaluates every device on the rail in every fine iterate. On `chains, vstiff` D1's fast set is at most 9 rows and it still evaluates 141k devices against 58k with an ideal rail. This is ESpice's one-hop closure (its 33% of instances; here PMOS are 50%).
2. **Audit closure** (S1-r3 only). Every row adjacent to a fast rail is an interface row; its complete KCL is evaluated at every substep. `front, vstiff`: 243k audit evaluations beside 293k solve evaluations; evaluation saving 2.84x where D1 has 4.60x.
3. **Followers.** A PMOS that is on ties its output to the rail through about 1 mS. When the rail moves by more than the tolerance, every such output moves with it and is promoted: 286-613 promotions and a fast set of 144-321 rows on `chains, stiff`.

**The absolute tolerance decides it.** At vntol 1e-6 V the tolerance of a node near 0 V is 1 uV in the promotion test and 7 uV in the macro LTE test. A 0.1 mV rail dip couples microvolts onto every low node; 138 of 320 rows were promoted in the first refined slab of `chains, vstiff` (traced: the rail deviated by under 0.1 mV and a rail follower by 0.7 uV; the promoted rows were the low ones). A 1e-4 V floor in the promotion test alone leaves them failing the macro LTE instead (D1: 0 promotions, fast set 140 rows). With vntol 1e-4 V throughout the fast set is 9 rows. A single-rate run does not show this sensitivity: its step counts barely move with the rail (242-254 against 249).

**D2, the rail as its own block.** Rows of degree above max(16, N/6) are never promoted and never solved in the fast sub-system. They carry the scalar leaky ledger of 2.1 (the linearised integration of that one row); fast devices see interpolant + deviation; devices on the rail that touch no fast row are replayed from their stored `g` and `C` (a multiply, no evaluation). Result: on `chains, vstiff` with D3 it restores 9.80x / 9.55x (ideal rail 10.02x / 9.78x). It needs D3 (with the compound macro step D1 + D2 gives 2.59x / 1.54x) and a rail whose noise is under the tolerance. At `stiff` it gives 3.79x / 2.19x with 286 promotions; at `mid` and `weak`, run only under the earlier settings, 0.47-1.06x in evaluations.

**D4 (killed).** Letting followers stay linear up to 5 mV or 25 mV of deviation, applied at the slab end: 0.02-0.63x of single-rate work at 2.4-7.1x error on chains and logic with `mid` and `weak` rails.

### 2.6 What a real rail means for the class (argued)

Dynamic supply noise budgets are tens of millivolts, far above reltol x Vdd = 1.2 mV. On a design with an extracted grid every gate output is a follower in the sense of 2.5: the rows that ESpice's probe counted as latent (0.005-2.9% fast) were measured with source-held rails. Multirate on such a design needs either a tolerance that ignores rail-borne motion on quiet nodes (an accuracy decision of the owner's) or a linear treatment of followers that D4 did not deliver. Confidence that the incumbent single-rate path stays the default on rail-coupled digital blocks: medium (toy circuits, one rail node, no grid).

### 2.7 S1: hook, not registration

- For registering: 5.0-10.0x in both counts at 0.7-1.1x error on four of five circuits with ideal rails, both absolute tolerances; the nonlinear travelling front pays; promotion is necessary and sufficient on these circuits.
- Against: (a) the gain in device evaluations is 0.5-2.5x in all 9 rail cases on chains and logic, and the one fix that works needs rail noise under tolerance; (b) the classification depends on the absolute tolerance in a way single-rate stepping does not; (c) sample-and-hold misses the 2x error bound and gives 1.44x in evaluations at matched error; (d) round 3's own rule loses its evaluation saving on logic (1.2-1.8x) and D1, which replaces it, was tuned on the five circuits it is judged on; (e) up to 417 distinct fast sets per run and their sub-factor cost are uncounted; (f) one device model, nodal formulation, known-voltage sources, no wall time.
- **Verdict: S1 stays a hook, in D1's form.** The hook needs: per-device terminal currents and charges retained at the two ends of a macro step; a residual kernel over the devices touching a row subset; the macro Jacobian's diagonal of G and C; per-row LTE history; source scopes (4.7 has them); a degree flag for hub rows.
- Reopen as a registration when ESpice's `scaling_inverter_chain_256`, `two_timescale_1000` and `mixed_tff_ladder` (MNA, source-held rail, production model) each give at least 3x in device evaluations at no more than 2x the single-rate error, with sub-factor rebuilds counted.

## 3. A charge-pump PLL

### 3.1 The model (`d2_pll.py`)

- VCO: LC Van der Pol in charge form, `q = C(vc) v`, `C(vc) = C0/(1 + 0.4 (vc - 0.6))^2`; 0.9978 GHz at 0.6 V, 400 MHz/V, amplitude 0.499 V.
- Divider: counts rising zero crossings of the VCO voltage; one edge per N (discrete state).
- PFD: tri-state, reset 0.2 ns after both outputs are high (discrete state, events).
- Pump: 100 uA, up and down as 50 ps ramps started by the PFD (corners).
- Filter: C2 on the control node, R1 + C1 in series.
- Stimulus: locked at t = 0; the reference frequency steps by +12%.
- Configurations: `slip` (R1 2 kohm, C1 400 pF, C2 25 pF, N = 16, 5 us = 349 reference cycles: 3 cycle slips, within 1 mV of final after 3,651 ns); the same with N = 64 over 100 reference cycles (5.73 us, about 6,400 VCO cycles, no slip, not yet settled); `fast` (C2 1 pF, so the control voltage steps 0.2 V within two VCO cycles; 2 us, 1 slip).
- Reference: DOP853 at rtol 1e-10 between events, events at their exact times.

**The two levels share one trajectory.** In VerA both a Verilog-A block with `cross` and `transition` and a `.v` module are contract devices with discrete state, breakpoints and reject requests (brief 2.4). The levels differ only in how an event reaches the solver, which is the difference between methods T and B below. Level (a) is therefore "T or B on this model", level (b) "B on this model"; no separate smooth all-analog divider was built. A circuit-level PFD and divider were not simulated.

Methods:

- **T** (incumbent): trapezoid, divided-difference LTE, corners landed with a restart (backward Euler at a tenth of the step), the divider's waking crossing landed by reject-and-retry inside 1 ps.
- **B** (B5): TR-BDF2 with its embedded estimate, corners clipped without restart, the divider edge located as a root of the step's quadratic dense output and the step truncated there.
- **EU**: unwarped envelope. VCO states on a 13-sample collocation fast axis at the fixed carrier N f_ref (the loop's forced frequency), slow axis by B.
- **EW**: S4 (local frequency unknown, one phase condition) with **D5** phase events.
- **PM**: **D6**, a phase macromodel.

### 3.2 D5: phase events on a warped envelope

S4 as registered cannot hold a divider: its state is not periodic on the fast axis. D5 keeps every digital block out of the fast axis.

- Unknowns per slow step: the VCO's samples on the warped axis (2 states x 13), the local frequency `w`, the phase `phi` with `dphi/dt = w`, and the loop filter's two voltages, which have no fast-axis dependence: 30 unknowns.
- The pump current is a piecewise-linear source in slow time; its corners are slow-axis breakpoints.
- The VCO's rising zero crossing sits at `tau_z(t)` on the warped axis (read from the samples; two Newton steps on the trigonometric interpolant, no device evaluation). The k-th crossing in real time is the root of `G(t) = phi(t) - tau_z(t) = k`.
- **The divider declares its next output edge as a count of clock edges** (N minus its count). The solver locates the single root `G = N m` on the slow step's dense output, truncates there (B5's machinery), and delivers one event. The PFD stays an ordinary event device.
- Cycle slips need nothing special: they are PFD state, in real time.

### 3.3 Results

`slip`, N = 16, 5 us (log `out_pll.txt`). Error is on the control voltage against the reference: maximum over the run / RMS / maximum over the last quarter (locked).

| Method, reltol | Steps | Newton its | Unknown-solves | VCO evaluations | Digital events | Error max / RMS / locked (mV) | Slips (ref: 3) |
|---|---|---|---|---|---|---|---|
| T, 1e-3 | 94,011 (+339 event rejections) | 330,088 | 1.32M | 330,088 | 6,217 | 116 / 40 / 37 | **4** |
| T, 1e-4 | 190,957 | 617,771 | 2.47M | 617,771 | 6,234 | 101 / 13.5 / 7.9 | 3 |
| T, 1e-5 | 395,332 (+320) | 1,095,821 | 4.38M | 1,095,821 | 6,234 | 48.0 / 4.25 / 1.78 | 3 |
| B, 1e-3 | 70,754 | 520,779 | 2.08M | 521,124 | 6,217 | 113 / 34.6 / 26.9 | **4** |
| B, 1e-4 | 146,744 | 959,106 | 3.84M | 959,452 | 6,234 | 43.6 / 7.2 / 6.1 | 3 |
| B, 1e-5 | 308,283 | 1,773,869 | 7.10M | 1,774,215 | 6,234 | 48.4 / 4.1 / 1.37 | 3 |
| EU, 1e-3 | 3,362 | 23,996 | 720k | 316,446 | 1,041 | 1.54 / 0.67 / 0.005 | 3 |
| EU, 1e-5 | 10,233 | 69,422 | 2.08M | 906,984 | 1,041 | 0.076 / 0.035 / 0.003 | 3 |
| **EW, 1e-2** | **2,431** | **10,526** | **316k** | **141,336** | 1,041 | **0.052 / 0.018 / 0.005** | 3 |
| EW, 1e-3 | 2,898 | 19,842 | 595k | 262,444 | 1,041 | 0.019 / 0.008 / 0.003 | 3 |
| PM, 1e-2 | 2,431 | 9,879 | 29.6k | 468 (table) | 1,041 | 0.054 / 0.017 / 0.005 | 3 |
| PM, 1e-3 | 2,558 | 12,616 | 37.8k | 468 | 1,041 | 0.018 / 0.008 / 0.004 | 3 |

N = 64, 100 reference cycles (log `out_pll2.txt`; reference: no slip):

| Method, reltol | Steps | Newton its | VCO evaluations | Error max (mV) | Slips |
|---|---|---|---|---|---|
| T, 1e-3 | 101,159 | 365,871 | 365,871 | 180 | **1** |
| T, 1e-4 | 213,969 | 701,019 | 701,019 | 12.8 | 0 |
| B, 1e-4 | 168,777 | 1,098,348 | 1,098,448 | 9.7 | 0 |
| EU, 1e-4 | 5,009 | 33,953 | 442,689 | 0.34 | 0 |
| EW, 1e-2 | 949 | 5,106 | 67,678 | 0.100 | 0 |
| EW, 1e-3 | 1,571 | 9,595 | 126,035 | 0.018 | 0 |
| PM, 1e-2 | 953 | 4,697 | 468 | 0.069 | 0 |

`fast` (reference: 1 slip): T at 1e-4 gives 2 slips and 213 mV; EW 0.80 / 0.25 / 0.25 mV at 1e-2 / 1e-3 / 1e-4; PM 0.83 / 0.29 / 0.30 mV. Both stall near 0.25 mV; the cause was not found.

Readings:

1. **Time-domain integration puts its phase error into the control voltage.** The loop cancels the integrator's frequency error with an offset on vc: 27-37 mV at reltol 1e-3, 6-8 mV at 1e-4, 1.4-1.8 mV at 1e-5, falling 4.4x per 2.1x in steps (second order). The fast axis of an envelope has no such error. The transient runs never reached the envelope's accuracy; on their measured trend they would need about 1.6M steps for 0.05 mV (extrapolated, argued).
2. **Matched accuracy was not reachable, so the comparison is one-sided**: EW at 1e-2 against B at 1e-5 (N = 16) is 127x fewer steps, 168x fewer Newton iterations, 22x fewer unknown-solves and 12.6x fewer VCO evaluations at 290x lower locked error; against B at 1e-4 (N = 64) 178x, 215x, 29x, 16x at 97x lower error.
3. **Envelope steps per reference cycle do not depend on N**: 7.0 (N = 16) and 9.5 (N = 64); they are set by the pump's corners. Transient steps grow with N. At N = 16 an envelope step spans under two VCO cycles: the gain there is the spectral fast axis, not cycle skipping.
4. **B5 against the trapezoid**: 1.28-1.33x fewer steps, 1.55-1.62x more Newton iterations, similar error. Event rejections are 320-339 per run. The brief's cost rule (trapezoid when digital share is low) gives the right answer; the PLL is its example.
5. **Wrong slip counts** from plain transient: reltol 1e-3 on both `slip` runs (4 for 3), T at 1e-3 on N = 64 (1 for 0), T at 1e-4 on `fast` (2 for 1). No envelope run got a slip count wrong.
6. **Unwarped envelope**: 907k evaluations for 0.076 mV against EW's 141k for 0.052 mV (6.4x); at N = 64, 443k for 0.34 mV against 68k for 0.10 mV. Its error during acquisition is the beat it must resolve.
7. **Digital events**: 6,217-6,603 for T and B (every VCO crossing wakes the divider), 300-1,041 with phase events. A counter that declares its next output in clock edges would give plain transient the same saving in engine runs and no saving in analog work (D7, argued).
8. **PM equals EW's accuracy with 468 VCO evaluations in total** (nine autonomous HB solves) and 3 unknowns. It did not break in the `fast` configuration, so its limit was not found here. It should break where frequency depends on amplitude and the control moves within the amplitude's settling time (argued).

### 3.4 ESpice's period-boundary failure

`TODO.md` Part B 5.2 (read): a `.v` output edge exactly on the period boundary fails `.pss` with `DigitalStateNotPeriodic` because the restored operating-point state holds no ramp; `.hb` and `.qpss` refuse `.v` devices. A locked PLL is that case by construction when the period starts on the reference edge: both pump ramps straddle the boundary.

- With D5 the discrete state is never asked to be periodic on any axis; ramps live in slow time. The failure has no place to occur (argued from the formulation; the 3 configurations ran without a special case).
- For `.pss` of a locked loop the fix ESpice names (restore the end-of-period device state) is the general one; moving the boundary half a reference period away from the edges avoids it for a PLL (argued, not run).

## 4. Noise on a mixed-signal trajectory (not run)

A6 was not run on the PLL. What the derivation needs from an event record, for a state-triggered event with event function g and vector fields f- and f+:

1. `dg/dx` and `f-` at the event, so a state perturbation maps to an event-time perturbation `dt_e = -(dg/dx . dx)/(dg/dx . f-)`.
2. The jump of the vector field, `f+ - f-`, for the saltation term `(f+ - f-) dt_e`.
3. For every consequence scheduled from the event (a ramp start, a reset TRST later), the derivative of its source waveform with respect to the event time. A ramp that starts dt_e late injects a charge of minus (level change) x dt_e spread over the ramp; this term is absent from a jump matrix evaluated only at t_e.

Item 3 is the addition to round 3's statement. With D5 the event function is `phi - tau_z`, so `dg/dx` is available from the envelope unknowns. Evidence: argued.

## 5. Candidates

**D1. Free leaky ledger for multirate (new form of S1's audit).** Idea and equations: 2.1. Wins on H0 only (fewer unknowns and fewer instances per fine iterate); the fast set is 8-176 rows, below any batch threshold on H1 and H2 (argued; ESpice's 100-instance rule). Breaks: 2.5, 2.2 item 5. Class: mode. ESpice verdict: multirate is WIP with a red ladder oracle (`dev/research/multirate.md`; nothing in `07-prior-work.md` or `18-lever-verdicts.md` beyond "waveform relaxation ... as the default: closed"). Needs: 2.7. Prior art: Savcenco et al. 2007 and Verhoeven's compound-fast BDF (both through ESpice's note and round 3; not re-opened); a self-adjusting TR-BDF2 multirate scheme (Bonaventura et al., abstract only). Novelty of the device-stamp ledger and the leak: not searched beyond these. Kill: 2.7's reopen test; dead if the 256-stage chain with a source-held rail gives under 2x in evaluations.

**D2. Rail shadow block.** 2.5. Wins only with D3 and rail noise under tolerance (one circuit). Class: mode. Needs a hub flag and a replay kernel over stored `g`, `C`. Kill: a sky130 block with its extracted grid; dead if more than 10% of rows are promoted at reltol 1e-3. Hook only.

**D3. Hold known-fast rows in the macro step.** 2.4. Class: mode. Wins on edge-driven partitions (1.2-1.7x over D1), fails on oscillating ones. Prior art: slowest-first multirate (Gear and Wells, unverified). Hook only, as a per-partition flag.

**D4. Linear followers.** Killed (2.5).

**D5. Phase events on a warped envelope (S4 for circuits with counters).** 3.2. Wins on H0 (host-bound; 30 unknowns). Breaks: sharp VCO waveforms (S4's own limit: harmonics), a divider clocked by something that is not a phase of the envelope, logic that reads the VCO level between edges. Class: analysis (part of S4). ESpice: `envelope.zig` is a coarse-skip driver, `.hb` refuses `.v` devices; no verdict. Needs: the envelope solver exposes `phi(t)` and `tau_z(t)` on its dense output; a digital input can be bound to that phase clock; the consumer declares its next event in clock edges; slow-only unknowns and slow-time PWL sources beside the fast-axis block. Prior art: the warped multitime method (Narayan and Roychowdhury 2003, opened in round 3); a time-domain envelope with two phase conditions tested on LC, ring and crystal oscillators and no PLL (Mei and Roychowdhury 2008, opened); a PPV phase macromodel of a PLL with a mixer detector (Lai, Wan and Roychowdhury 2005, opened). A divider driven by located phase roots was not found in these; novelty unverified. Kill: a ring-VCO PLL with a production model and a circuit-level PFD; dead if steps per reference cycle exceed 5N or the slip count differs from a tight transient.

**D6. Quasi-static phase macromodel from HB solves.** 3.3 item 8. Class: analysis (a reduced model with its own validity range). Prior art: the 2005 PPV macromodel (about 150x over SPICE-level simulation, 14 states to 3, slipping reproduced; opened); event-driven PLL models (seen in search, not read). Kill: a VCO with strong AM-to-PM under a fast control; dead if its error exceeds 10x D5's. Hook.

**D7. Edge-count lookahead for counters.** A digital block declares its next output in input-clock edges. In plain transient it would cut divider wake-ups by N (6,234 to about 1,041 delivered events here); no analog saving. S2's lookahead in the count domain. Class: mode. Evidence: argued from counts. Hook, as part of the `min_response_delay` request to VerA.

## 6. GPU statements (no measurement possible)

| Claim | Confidence | Basis | Measurement that would settle it |
|---|---|---|---|
| Multirate does not belong on a GPU | high | fast sets of 8-176 rows; ESpice's 100-instance rule | none needed |
| The PLL envelope is host-bound | high | 30 unknowns per solve | none needed |
| A corner or mismatch sweep of a PLL by D5 is a lane batch that could pay on H2 | low | every lane has the same 30-unknown pattern but its own event times, so lanes step apart; ESpice measured PSS and HB lanes at 0.27-0.39x | 8,192 lanes of the 30-unknown envelope with per-lane events, card against CPU lanes |

## 7. Killed or refuted here

- D4 linear followers.
- D3 as a default (ring, sample-and-hold).
- D2 with the compound macro step, and D2 at rail noise above tolerance.
- "A travelling front is not a multirate workload" for a logic front (it holds for RC diffusion).
- "The unwarped envelope collapses" for a forced loop with event-bounded slow steps.
- B5's TR-BDF2 on an oscillator-dominated mixed-signal circuit.
- Round 3's audit (complete interface rows evaluated) as the form to build.

## Experiments

All in `/home/claude/work/r4/dynamics/`, run with `python3 -I`.

| Script | Measures | Key numbers | CPU |
|---|---|---|---|
| `d1_mr.py <chains\|front\|logic\|logic2\|ring\|sh> <ideal\|vstiff\|stiff\|mid\|weak> [variants]`, env `VNTOL` | unknown-solves, device evaluations, promotions, demotions, fast-set size, error against a cached reltol 3e-5 run, for single-rate and the multirate variants (`VARIANTS` in the file; `@rt` runs a variant at another reltol) | sections 2.2-2.5; logs `out_v4.txt` (vntol 1e-4), `out_final.txt` and `out_ring6.txt` (vntol 1e-6 with the 1e-4 promotion floor), `out_rail.txt` (mid and weak rails before the floor) | 0.1-4 s per variant with an ideal rail; 0.5-10 s with a rail; `mid` and `weak` at vntol 1e-4, the `front` and `logic` runs with D2, and `logic weak` did not finish in 100-110 s |
| `d2_pll.py [tstop_us] [methods] [reltols]`, env `PLL=slip\|fast`, `NDIV` | steps, rejections, Newton iterations, VCO evaluations, digital events, control-voltage error, slips, lock time, last-edge shift for T, B, EU, EW, PM against DOP853 | section 3.3; logs `out_pll.txt`, `out_pll2.txt` | reference 10-29 s (cached); T and B 5-37 s per run; envelopes 0.2-4.4 s |
| `bench.py` | round 3's bench, copied unchanged | | |

Development history that changed numbers: (1) redo on overshoot removed a 37.6 mV error on `logic`; (2) the absolute promotion floor and then vntol 1e-4 changed every rail result. `out_mr.txt`, `out_rail2.txt`, `out_rail3.txt` predate these and are quoted only where marked.

Not done: phase noise (item 3); a circuit-level PFD and divider; a smooth all-analog PLL; S1 with MNA source branches, a production model, or a power grid; D3 + D2 on `front` and `logic`; any wall time.

## Sources

**Opened this session**
- Repository files: `/home/claude/work/r4/SHARED.md`; the build brief (sections 2.5, 4.4-4.7); `/home/claude/work/r3/audit/AUDIT.md` section 5 and its `timescales` remarks; `/home/claude/work/r3/timescales/REPORT.md` and `s1_multirate.py`; `/home/claude/work/r3/prelayout/bench.py`; ESpice `dev/research/multirate.md`, `TODO.md` Part B 5.1-5.3 and 5.10, greps of `docs/perf_research/07-prior-work.md` and `18-lever-verdicts.md`.
- [Lai, Wan, Roychowdhury, ASP-DAC 2005, PPV macromodels for PLLs](https://jaijeet.github.io/research/PDFs/2005-ASPDAC-Lai-Wan-Roychowdhury-PPVforPLLs.pdf) (read through a summarising fetch).
- [Mei, Roychowdhury, IEEE TCAD 27(1), 2008, multiple-phase-condition envelope following](https://jaijeet.github.io/research/PDFs/2008-01-TCAD-Mei-Roychowdhury-MPCENV.pdf) (same).
- [Bonaventura, Casella, Delpopolo, Ranade, arXiv 1801.09118](https://arxiv.org/abs/1801.09118) (abstract only).

**Seen in search results, not read**
- [Verhoeven, BDF compound-fast abstract](https://grandmaster.colorado.edu/copper/2006/abstract/Verhoeven) (opened by round 3, not here); [implicit multirate GARK, arXiv 1910.14079](https://arxiv.org/pdf/1910.14079); [Wuppertal preprint 19/12](https://www.imacm.uni-wuppertal.de/fileadmin/imacm/preprints/2019/imacm_19_12.pdf).
- [Event-driven model of a voltage-switched charge-pump PLL, HAL](https://hal.archives-ouvertes.fr/hal-01815667); [Hanumolu et al., TCAS-I 2004](https://eecs.oregonstate.edu/~moon/research/files/cas1_sep_04.pdf); [TU/e, time-domain simulation of integer-N PLLs](https://research.tue.nl/en/publications/fast-and-accurate-time-domain-simulations-of-integer-n-plls/).
- [Narayan and Roychowdhury 2003](https://jaijeet.github.io/research/PDFs//2003-TCAS1-Narayan-Roychowdhury.pdf) (opened by round 3); [Bittner and Brachtendorf, arXiv 1604.07215](https://arxiv.org/pdf/1604.07215); [Lai and Roychowdhury, ICCAD 2006](https://jaijeet.github.io/research/PDFs//2006-ICCAD-Lai-Roychowdhury-TP-PPV.pdf); [US 6,518,742](https://patents.google.com/patent/US6518742).

**Not verified (from memory or second hand)**
- Savcenco, Hundsdorfer, Verwer 2007 (through ESpice's note); Gear and Wells 1984 and the "slowest-first" name.
- Hedayat et al. on fully event-driven charge-pump PLL models; Gardner's pull-out formulas.
- The TR-BDF2 embedded estimate and its error constant as coded; the second-order extrapolation of the transient error in 3.3.
- Saltation matrices for hybrid systems as the source of section 4's first two items.
- Novelty of D1, D2, D5 and D7.
