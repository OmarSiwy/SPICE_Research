# Round 3, lane `timescales`: separated time scales, periodic/RF, mixed-signal at scale

Agent `timescales`, candidate prefix `S`. Everything here is a count on a small synthetic circuit run in Python on a 2-core CPU. No wall time, no GPU, no production model. Labels: **measured here** / **published** (source opened this session) / **ESpice-measured** / **ESpice-model** / **argued**.

## 0. Verdict per class

| Class | Does the incumbent still win? |
|---|---|
| Multirate (latent/active partition) | **No, on H0**, when the fast set is small and its events are local: S1 gives 8.3-10.8x (ladder with a fast node) and 47-69x (coupled two-timescale) fewer unknown-solves at the single-rate error. **Yes** on a travelling diffusion front (ESpice's failing shape): single-rate needs 65-77 steps there and no multirate variant beats 1.5x. **Yes** on H1/H2 (round 2's argument stands: a fast set of a few rows has no batch dimension). |
| Modulated carrier, forced | **Yes** (HB-fast-axis envelope, the collection's A10). Not re-measured. |
| Modulated carrier, autonomous (VCO, PLL) | **No**: the unwarped envelope fails (amplitude collapses at the slow step that suffices for WaMPDE; needs 50x the Newton iterations to recover). S4 (WaMPDE, published 2003) is the right envelope mode. |
| Switching converters | **Yes** (plain transient). Cycle-map envelope following gave 0.33-1.6x in cycle evaluations at 0.8-42 mV error on a buck with a per-cycle digital controller. |
| Periodic steady state (HB, shooting, oscillators) | **Yes.** Nothing tried beats block-diagonal-preconditioned HB or matrix-free shooting in solves. S7 is a tie in solves. |
| PAC / PXF / PNOISE | **Yes.** The collection's unverified PNOISE number is now verified by two independent routes (section 3.4). |
| Mixed-signal | **No**: round 2's B5 is confirmed at 10 to 10,000 gates (2.0-3.7x fewer steps, 0.93-1.62x fewer Newton iterations, zero event rejections, 3-5x lower waveform error). S2 (lookahead) adds 1.8-5.5x fewer engine runs on top. |

## 1. Multirate on the case that fails

**What ESpice has** (`dev/research/multirate.md`, `TODO.md` Part B 5.10; ESpice-measured): fast set = rows failing a per-row LTE bound, slow columns interpolated, a slow re-solve; two_timescale_1000 (no interface) passes with 24.5x fewer unknown-solves; rc_ladder_1000 fails, 0.385 V against 0.018 V. Its diagnosis: the macro trapezoid step leaves slow nodes wrong while their macro LTE passes.

**Prototype** (`s1_multirate.py`, measured here). Linear RC circuits, 400-401 unknowns, **exact reference** by eigen-decomposition. Slab scheme: macro step of all rows; F0 = rows failing the macro LTE, plus rows with a scoped source corner inside the slab (A10's event scope); F is re-integrated with its own LTE; latent rows are the cubic Hermite interpolant of the macro step. Five acceptance rules:

- `lte`: nothing else (ESpice's acceptance, without its slow re-solve).
- `audit` (B5 iv as proposed): for each latent row adjacent to F, the KCL defect `d_i = c_i x~_i' + sum_j G_ij y_j - b_i` is evaluated at every fine substep with the neighbours' **actual** values and integrated to a charge `Q_i`. When `|Q_i|/c_i` exceeds the row's own LTE tolerance, the row is promoted **on the fly**: it joins F from that substep, starting at `x~_i - Q_i/c_i`. Its neighbours become interface rows (their earlier defect by Simpson on the macro interpolant). No slab is redone.
- `audit+apply`: surviving interface rows get `-Q_i/c_i` at the slab end.
- `audit+ledger`: `Q_i` is carried into the next slab instead.
- `lte+apply`: the correction without promotion (negative control).

Results, reltol 1e-3 / abstol 1e-4, slab cap 1024x the smallest fine step ("err" = max node error over the error of the single-rate run at the same tolerance; "save" = unknown-solves saved):

| Circuit, integrator | `lte` save / err | `audit` save / err | `audit+apply` | `audit+ledger` | `lte+apply` err |
|---|---|---|---|---|---|
| Ladder + fast node, TR-BDF2 | 12.4x / **31.7** (35.8 mV) | 9.78x / 1.02 | 8.61x / 0.98 | 9.58x / 1.01 | 150 |
| Ladder + fast node, trapezoid | 13.4x / **33.7** (43.7 mV) | 9.78x / 1.00 | 8.26x / 0.99 | 9.44x / 1.11 | 63 |
| Ladder + fast node, TR-BDF2, reltol 1e-4 | 9.56x / **23.7** | 10.8x / 1.03 | 10.2x / 1.00 | 10.2x / 1.01 | 102 |
| Two-timescale (coupled), TR-BDF2 | 66.1x / **39.5** (46.4 mV) | 69.5x / 0.98 | 59.3x / 0.96 | n/a | 1.71 |
| Two-timescale, trapezoid | 50.5x / **14.6** | 46.7x / 0.99 | 49.4x / 1.00 | 49.3x / 0.99 | 1.03 |
| Two-timescale, TR-BDF2, reltol 1e-4 | 59.6x / **79.7** | 66.3x / 1.00 | 64.6x / 1.00 | 64.0x / 1.00 | 2.10 |

Single-rate unknown-solves: 10.1M (trapezoid) to 14.3M (TR-BDF2) at 1e-3, 26.8-26.9M at 1e-4. Mean fast set 0.25-0.5% of rows (two-timescale) and 2.0-3.6% (ladder); 4,000-7,200 promotions per ladder run.

Findings:

1. **The failure is reproduced and located.** With LTE-only acceptance the error is 14.6-79.7x the single-rate error, and it sits on the latent row next to the fast set (ladder node 300-301, two-timescale node 1): the macro solve fed that row the fast neighbour's aliased macro value, and the row's own LTE passed. It is not an L-stability problem: TR-BDF2 macro steps fail the same way (31.7x against the trapezoid's 33.7x), so ESpice's planned repair "take the macro step with backward Euler" would not fix this mode.
2. **The promotion rule fixes it**: 0.98-1.03x the single-rate error at 9.8-10.8x (ladder) and 46.7-69.5x (two-timescale) fewer unknown-solves, both integrators, two tolerances. B5's kill condition ("dead if the audit misses the ladder failure") is not met.
3. **One failure of the rule as proposed, and the repair.** With a small slab cap (64x) the per-slab audit fails the two-timescale circuit: 2.34x (TR-BDF2) and 4.73x (trapezoid). Cause: a defect below threshold is thrown away at every slab end, and 1,500-2,500 slabs of it add up as a bias. Repair: keep the charge. Applying it at the slab end gives 0.99-1.09x; carrying it as a ledger gives 2.00x at cap 64 (inside ESpice's 2x bound by a hair) and 0.99-1.11x at cap 1024. Applying is the more accurate; it costs on a diffusive front (next point).
4. **Correction without promotion is harmful** on diffusive coupling: 9-150x error on the ladder. Promotion is the necessary part.
5. **A travelling diffusion front is not a multirate workload.** On ESpice's failing shape (400 sections, 1 ps each, driven at one end, no persistent fast node) the single-rate run needs 65-77 steps; multirate ranges 0.26-1.53x, and `audit+apply` is the worst (0.26-0.31x: each correction perturbs the next slab). ESpice's 0.385 V failure was **not** reproduced on this shape: with a macro controller that respects the latent rows' LTE, even LTE-only stays at 0.52-2.3x of the single-rate error. So the planner needs a feature that says "persistent local fast set" before choosing multirate; the fraction of slabs whose F0 repeats is one.
6. The count is unknown-solves. Device evaluations of interface rows at fine times, a fresh symbolic factor per fast-set change, and nonlinear devices are not in it.

## 2. Separated time scales beyond multirate

`s2_envelope.py`, measured here.

**VCO** (Van der Pol LC, 15.9 to 20.5 kHz while the capacitor falls 40% over 4 ms; 186.03 cycles; reference RK4, 83,832 steps):

| Method | Slow steps | Newton its (unknowns) | Max amplitude error | Phase error at 10 ms |
|---|---|---|---|---|
| Quasi-static autonomous HB per control value | 40 | 88 (27) | 3.0e-2 V (9.5%) | 2e-4 cycle |
| Unwarped MPDE, fixed fast frequency (A10's form), H1 = 250 us | 40 | 107 (27) | amplitude collapses to 0 | - |
| Unwarped MPDE, H1 = 5 us | 2,000 | 6,281 (27) | 6.4e-3 V | - |
| **WaMPDE**, K = 6, H1 = 250 us | 40 | 127 (27) | 3.8e-4 V | < 1e-4 cycle |
| WaMPDE, K = 3 | 40 | 127 (15) | 3.9e-4 V | < 1e-4 cycle |
| Cycle-map envelope, Heun over m = 8 cycles | 24 | 48 cycles integrated | 2.3e-3 V | 0.032 cycle |

WaMPDE converges at second order in H1 (5.0e-3, 1.5e-3, 3.8e-4, 1.1e-4 V for 10, 20, 40, 80 steps). The unwarped form needs 49x the Newton iterations for 17x worse amplitude, because the bivariate solution undulates at the beat frequency; that matches the published argument (Narayan and Roychowdhury 2003, opened: the unwarped form needs sample counts of the order of the modulation index, and transient needed 1,000 points per cycle to match, two orders slower). The quasi-static sweep gets the phase of this oscillator right (its frequency is set by L and C) and misses the amplitude transient.

A correctness trap found on the way: skipping m cycles with the differential trapezoid weights (m/2, m/2) is biased, because a sum of m cycle increments is not an integral. The exact sum of a linearly varying increment has weights ((m+1)/2, (m-1)/2). Phase error at m = 8: 0.145 cycle with the first, 0.032 with the second; buck error at rtol 1e-3: 46 mV against 6.5 mV.

**Buck converter** (2 MHz, saturating inductor, per-cycle digital PI controller whose duty is discrete state, soft start, load step; 4,000 cycles; LC ringing period 187 cycles). Cycle-map envelope, implicit trapezoid on the cycle index, chord Newton:

| rtol | Envelope steps | Cycle evaluations | Saving against 4,000 | Max v_out error |
|---|---|---|---|---|
| 1e-2 | 408 | 2,483 | 1.61x | 42 mV |
| 1e-3 | 1,151 | 5,172 | 0.77x | 6.5 mV |
| 1e-4 | 2,812 | 12,299 | 0.33x | 0.78 mV |

It does not pay: the envelope has its own dynamics at 100-200 cycles, and each envelope step costs 3-5 cycle evaluations. One crude controller; a better one would move the numbers but not the structure. A HB fast axis is worse still for a PWM waveform: collocation at S samples quantises the duty to 1/S, about 92 mV of 12 V at K = 32 (argued, arithmetic only). ESpice's `envelope.zig` (coarse trapezoid steps over skipped periods, then one fine period) was not emulated; its accuracy on a PWM input is unknown.

## 3. Periodic and RF

### 3.1 Harmonic-balance preconditioners (`s3_periodic.py` a, measured here)

Driven diode-RC ladder, time-spectral (collocation) basis; GMRES to 1e-8 per Newton step at full drive, median / max:

| N, K, drive | gd_max/g | none | P1 block-diagonal in harmonics (incumbent) | P2 time-domain BE sweep, two passes | P12 = P1 then P2 |
|---|---|---|---|---|---|
| 12, 8, 0.3 V | 0.0 | 195 / 196 | 2 / 2 | 48 / 52 | 2 / 2 |
| 12, 16, 1 V | 0.8 | >250 | 6 / 7 | 58 / 60 | 5 / 6 |
| 24, 16, 1 V | 0.8 | >250 | 6 / 7 | 65 / 67 | 5 / 6 |
| 12, 24, 2 V | 34 | >250 | 40 / 73 | 50 / 59 | 15 / 25 |
| 12, 24, 4 V | 103 | >250 | 52 / 53 | 62 / 63 | 22 / 24 |

P1 is unbeatable while conductances swing less than the series conductance, and degrades to 40-73 iterations when a junction swings 34x. P2 alone is flat near 50-65 (first-order sweep against a spectral derivative). P12 cuts iterations 2.4-2.9x at strong drive, but one application costs about 3S block solves against S, so **solves tie** (45S against 40S at the median). What P12 saves is Krylov vectors (25 against 73). The time-spectral form is the same linear system in another unitary basis (argued: GMRES is unitarily invariant), so it brings no count of its own; its value is that sample-wise preconditioners like P2 are natural in it.

### 3.2 Shooting, matrix-free (`s3_periodic.py` b, measured here)

Same ladder, 200 trapezoid steps per period: 4 shooting-Newton iterations at every size; GMRES on (I - M) took 4-5, 7 and 11 iterations for N = 12, 24, 48, against N dense sensitivity columns. The count tracks the number of Floquet multipliers above 0.1 (2, 4, 7), not N. ESpice already switches from dense differences to JFNK GMRES above a threshold (`Shoot.zig`), so nothing changes.

### 3.3 Oscillators (`s3_periodic.py` c, measured here)

Van der Pol LC, eight starting guesses. Autonomous HB (K = 8) reached the orbit from 7 of 8 in 4-8 Newton iterations; shooting with unknown period from 4 of 8 (three landed on the trivial solution, one on a spurious 829 us period). Both fall to the trivial solution from a 0.2 V amplitude guess. An integral (orthogonality) phase condition in place of the pointwise one gave **identical** iteration counts on every guess: killed.

### 3.4 The PNOISE figure is verified (`s3_pnoise.py`, measured here)

The collection's A09 section 3: 20.999 nV/rtHz at 1 kHz with the 10 kHz pump A = 0.1, checked there only against the no-pump limit.

| Route | Result |
|---|---|
| 0. Re-implemented from the text (HB, conversion matrix, one adjoint solve, fold) | 20.9988 for K = 8, 12, 16, 24; shares RD 11.43, M1 35.14, Qb 52.72, Qc 0.66 %; no pump 20.7449. All equal to the collection. |
| 1. Deterministic brute force on the nonlinear circuit: 147 lanes, one per (source, sideband -10..10), each injecting `eps sqrt(S_s(x(t))) cos(2 pi (f + k f0) t)`; 1 kHz component of v_out | 20.9991 at 200 steps per pump period, 20.9989 at 400 (+0.0006%); worst single transfer 0.003% of the largest |
| 2. Paired transient-noise Monte Carlo on the trapezoid LPTV system, 20,000 Hann periodograms, common random numbers | no pump 20.725 +- 0.073 (theory 20.745); pump 21.023 +- 0.074; ratio 1.0144 +- 0.0014 against 1.0122 (1.5 sigma) |

Route 1 shares neither the conversion matrix, the adjoint, nor the linearisation with route 0; route 2 tests the folding premise (sidebands add in power) that route 1 assumes. **The figure stands.** New fact from route 1: with only the k = 0 sideband the output is 20.176 nV/rtHz, so the pump lowers the direct noise by 2.7% and folding adds back 7.7% of the output power; sidebands |k| >= 2 carry 0.19%. Cost: route 1 took 24,912 lane-batched Newton iterations against one adjoint solve, so the adjoint method is not challenged; route 1 is an oracle.

## 4. Mixed-signal at scale

### 4.1 What was read

- **VerA** (`lib/sim/rt/device.zig`): a `.v` module is a contract device with one pin per port bit. D2A is `g (V - level(t))` with level and conductance as linear ramps (`transition`); A2D is a hysteresis threshold sampled at accepted points with a secant crossing time. The engine is rebuilt from a saved tick boundary whenever it has work. A late waking crossing returns `request_reject_at`; an output that moved starts its ramp at the accepted time; `pendingBreakpoint` reports the next digital event or ramp end. `ttol` defaults to min(trise, tfall)/50.
- **ESpice** (`dev/digital-bridge/README.md`, ESpice-measured): rejections per waking crossing 7.00 to 1.00; outputs closer than ttol land once (144 to 18 landings on an 8-bit bus); (rebuild + restore + save)/run = 1.30; 2,000 one-flop processes overflow the stack in `initState`.
- **GPU logic simulators (published).** GATSPI ([arXiv 2203.06117](https://arxiv.org/abs/2203.06117), full text opened): levelized, two-value, delay-annotated **re-simulation of combinational logic with register waveforms known in advance**; parallel over gates of a level and over 32 cycles per gate; 1k to 2.3M gates; kernel speed-ups 92x (1k-gate adder) to 1,198x against one Xeon core, application 5x to 680x; activity factors 0.0008 to 1.2. GEM ([NVIDIA page](https://research.nvidia.com/publication/2025-06_gem-gpu-accelerated-emulator-inspired-rtl-simulation), [repository](https://github.com/NVlabs/GEM), both opened): the design is synthesised to an and-inverter graph and mapped onto a virtual Boolean processor; 5-40x (repository) or up to 64x (publication page) over CPU RTL simulators; the mapping is a slow one-time step. A third ([arXiv 2304.13398](https://arxiv.org/abs/2304.13398), abstract only): four-value timing-aware, combinational, one transfer; no numbers in the abstract.
- **Real-number modelling (published, vendor sources).** XMODEL ([SNU wiki](https://mics.snu.ac.kr/wiki/xmodel), [Kim's FAC'14 slides](https://www.em.informatik.uni-frankfurt.de/FAC14/slides/FAC14_JaehaKim.pdf), both opened): signals are functional forms (steps, ramps, exponentials, sinusoids) and an event is a change of coefficients; a linear block is an s-domain transfer function whose response is computed algebraically by partial fractions; weak nonlinearity by Volterra series; switching supplies as switching between linear systems; claimed 100-1,000x over Verilog-AMS or SPICE, one quantified case (boost converter, about 110x over SPICE). wreal: a [Cadence blog](https://community.cadence.com/cadence_blogs_8/b/cic/posts/fred-discovers-1000x-10000x-speedup-using-wreal-models) (opened) claims 1,000-10,000x over SPICE with no data and says analog detail is given up. All of these are vendor claims; none is a measurement against a matched-accuracy SPICE run.

### 4.2 Can the device contract host RNM and XMODEL-style blocks?

Yes, with three additions. VerA's digital device already is an RNM block in miniature: discrete state, outputs that are **functions of time between events** (ramps), inputs sampled at events. What is missing: (1) an output-waveform descriptor richer than a ramp (basis, coefficients, next corner, and the exact integral over an interval), so the integrator can treat the source exactly and know where it is not smooth; (2) real-valued sampling of an input at a located event time, not only a threshold bit; (3) a declared minimum response delay per device (S2). With these, a block whose internals are linear can be advanced algebraically between events and costs the analog solver only its pins. A block that must sit inside Newton (a strongly nonlinear load on its own output) cannot be hosted this way; that is the same boundary XMODEL has.

### 4.3 Prototype (`s4_mixed.py`, measured here)

N flops + 4N gates clocked by an **analog** clock (the edge is a crossing the solver must find). M = 1.5 sqrt(N) + 2 pins (Rent-like exponent 0.5, assumed) drive 100 ps ramps into nonlinear RC nodes; pin j toggles with probability 1/2 at t_clk + 50 ps + W j/(M-1); M/4 nodes are sensed by thresholds whose crossings wake logic that answers 150 ps later. Eight clocks, reltol 1e-3, ttol 2 ps. Strategies: **A** incumbent (trapezoid, restart after each breakpoint, reject and land a late crossing); **B** = B5 (TR-BDF2, crossing located on the Hermite interpolant, step truncated there, corners clipped); **C1** = B + lookahead (S2); **C2** = C1 + charge-exact ramps, only a cluster's first corner clipped (S3).

Skew window W = 100 ps (every clock's edges fall inside about one ramp time):

| N | pins | events | A: steps / event rej. / Newton / engine runs | B | C1 | C2 |
|---|---|---|---|---|---|---|
| 10 | 7 | 10 | 646 / 12 / 1,587 / 49 | 317 / 0 / 1,714 / 37 | 314 / 0 / 1,721 / 10 | 335 / 0 / 2,284 / 10 |
| 100 | 17 | 26 | 1,298 / 35 / 2,994 / 140 | 481 / 0 / 2,495 / 104 | 463 / 0 / 2,406 / 26 | 447 / 0 / 3,149 / 26 |
| 1,000 | 49 | 49 | 3,042 / 55 / 6,536 / 318 | 867 / 0 / 4,197 / 261 | 835 / 0 / 4,030 / 49 | 512 / 0 / 3,547 / 49 |
| 10,000 | 152 | 161 | 4,915 / 119 / 10,341 / 612 | 1,323 / 0 / 6,386 / 490 | 1,215 / 0 / 5,781 / 161 | 611 / 0 / 4,161 / 161 |

Other windows, N = 1,000: W = 0 (all edges at once) A 923 / 51 / 2,327, B 445 / 0 / 2,474, C1 407 / 0 / 2,273, C2 417 / 0 / 2,992. W = 2 ns: A 2,984 / 38 / 6,772, B 1,018 / 0 / 5,562, C1 994 / 0 / 5,437, C2 965 / 0 / 8,570. N = 10,000, W = 2 ns: A 8,450 / 58 / 17,448, B 2,465 / 0 / 12,101, C1 2,318 / 0 / 11,419, C2 1,361 / 0 / 11,712.

Waveform error against a reltol 3e-6 run: A 3.6-6.0 mV, B and C 0.9-1.6 mV. Clock-edge time error: A 1.5-1.6 ps (the ttol/2 landing offset), B and C 0.55 ps. Step truncations per run: B 10-150, C1 6-8.

### 4.4 Cost model of the boundary (from the counts above)

- The boundary scales with **pins and edge spread, not gates**. Per clock there are E state events and about 2R ramp corners, merged to L landings (corners closer than ttol land once; L saturates near 2W/ttol).
- Incumbent: 6.9-12 accepted steps per landing (restart: backward Euler at a tenth of the step, then doubling) and 0.74-1.35 rejected attempts per event. B: 1.9-5.9 steps per landing, no rejection.
- **Locating the event is the small part**: A's event rejections are 1.8-2.6% of its attempts. Not restarting after a breakpoint is the large part: 2.0-3.7x fewer steps. Because a TR-BDF2 step is two solves, Newton iterations fall only 0.93-1.62x, the larger figure at many pins. This is round 2's cost rule seen at scale.
- Engine runs per event: A 3.8-6.5, B 3.0-5.3 (one per crossing step plus one per due output tick), C1 exactly 1. With ESpice's measured rebuild overhead of 1.30x the run, engine runs are the digital cost that grows.
- Logic evaluation itself is cheap at this scale: per clock at N = 10,000, levelized 40,000 gate evaluations, event-driven 2,477 (activity 0.062 on this synthetic netlist; published designs span 0.0008 to 1.2), against 1,293 Newton iterations on 191 unknowns for the incumbent. Levelized, bit-parallel evaluation packs 64 lanes into one word pass, so a sweep's digital side is nearly free on the CPU.
- Clusters: when many crossings fall in one analog step, B truncates at the first and rediscovers the rest (150 truncations); C1 consumes all that precede the first consequence (7). When many corners fall in one ramp time (N >= 1,000, W = 100 ps), C2 halves the steps and saves 1.14-1.39x Newton iterations; with few pins or a wide window its LTE estimator trips on unclipped corners (109-805 rejections) and it loses or ties (0.63-0.98x).

## 5. Candidates

### S1. Charge-ledger promotion multirate (new: on-the-fly promotion, charge kept; prototypes B5 iv)

- **Idea.** Section 1. Promotion test `|Q_i|/c_i > tol_i` on interface rows with the neighbours' actual values; promote at that substep from `x~_i - Q_i/c_i`; surviving `Q_i` applied or carried; sources with corners inside a slab scope their rows into the fast set.
- **Wins on** H0 (fewer unknowns per solve; 8.3-69x measured). Not H1/H2: the fast set is 2-48 rows, below any batch threshold (argued, high confidence; ESpice-measured rule of about 100 instances per model type).
- **Breaks** on a travelling front (no persistent fast set; 0.26-1.5x), on chargeless interface rows (`Q/c` undefined: such a row must take its fastest neighbour's class, as ESpice's probe does), and where every device touches a fast rail (ESpice's 33% figure). Nonlinear devices and factor reuse are unmeasured.
- **Class** mode. **ESpice verdict**: WIP, ladder oracle red (`dev/research/multirate.md`; not in `07-prior-work.md`). Reopen condition met here on linear circuits.
- **Needs**: row classes as index sets; per-partition step bound and event scope (4.7 already); the residual kernel on a row subset at an interpolated state; a sub-factor keyed by partition set; a per-row charge ledger in the state planes.
- **Prior art**: Savcenco et al. 2007 (via ESpice's note; no interface correction). Verhoeven et al., BDF Compound-Fast ([abstract opened](https://grandmaster.colorado.edu/copper/2006/abstract/Verhoeven)): interpolates latent interface variables and controls that interpolation error with its own tolerance; speed-up 13 on 5 x 10 inverters; the partition is given, not promoted by a charge defect. Novelty of the ledger and on-the-fly promotion: unverified.
- **Kill experiment**: ESpice's `two_timescale_1000` and `mixed_tff_ladder` with nonlinear devices. Dead if the error exceeds 2x the single-rate error, or if device evaluations for the audit plus sub-factor rebuilds exceed half of the saved solves.
- **Evidence**: measured here (linear, toy).

### S2. Lookahead validity window at the analog/digital boundary (new)

- **Idea.** A device declares its minimum response delay d_min from any input event to any analog-visible change. After an accepted step, all crossings are located on the dense output and delivered in time order while they precede the earliest consequence `min(t_c + d_min)`. The step is truncated only if that time lies inside it. The engine stays alive and runs once per input event, draining its own queue up to the next analog-dependent time.
- **Wins on** every class (host-bound): engine runs 3.0-5.3 per event down to 1 (1.8-5.5x fewer in total); truncations 10-150 down to 6-8; Newton iterations 0-9% below B.
- **Breaks** when d_min = 0 (VerA's default: a ramp starts at the accepted point). Then it degenerates to B.
- **Class** mode. **ESpice verdict**: none found. **Needs**: `min_response_delay` in the device contract (request to VerA); a persistent engine (4.7 already asks); events evaluable on the dense output.
- **Prior art**: lookahead in conservative parallel discrete-event simulation (not opened; unverified). **Kill**: `d5_bus` and `d4_tff100` with a 10 ps clock-to-output delay; dead if engine runs per event stay above 1.5.
- **Evidence**: measured here.

### S3. Charge-exact PWL sources with cluster-first clipping (new; hook only)

- **Idea.** A D2A level is piecewise linear in time and enters the row linearly. Give each stage the source value that makes the stage's quadrature exact: for TR-BDF2, `b~_gamma = 2 mean[t, t+gamma h] - b_n` and `b~_1 = (mean[t, t+h] - w (b_n + b~_gamma)) / w_1`, w = 1/(2(2-gamma)), w_1 = (1-gamma)/(2-gamma). Then only the first corner of a cluster of overlapping ramps is a hard breakpoint.
- **Wins** when at least about 50 ramps overlap within one ramp time: 2x fewer steps, 1.14-1.39x fewer Newton iterations at equal error. **Loses or ties** otherwise (0.63-0.98x): the LTE estimator is blind to interior corners and rejects.
- **Class** mode. **ESpice verdict**: none; the nearest is "a larger cut after digital-only landings", rejected. **Needs**: the waveform descriptor with exact interval integrals (4.2). **Kill**: a corner-aware error estimate; dead if it still loses at 17 pins.
- **Evidence**: measured here.

### S4. WaMPDE as the envelope mode for autonomous circuits (new to the catalogue; published)

- **Idea.** `dq/dt1 + omega(t1) dq/dtau + f = b(t1)` with omega an unknown per slow step and one phase condition; HB on tau, BDF2 on t1. **Wins**: section 2 (127 against 6,281 Newton iterations). **Breaks**: sharp waveforms (HB fast axis), dividers whose state is not periodic per cycle, cycle slips.
- **Class** analysis (a second solver under `envelope`). **ESpice**: `envelope.zig` is a coarse-skip driver and `hb.zig` has the oscillator column; no warped envelope. **Needs**: round 1's window residual API plus one scalar unknown and one extra row.
- **Prior art**: Narayan and Roychowdhury 2003 ([opened](https://jaijeet.github.io/research/PDFs//2003-TCAS1-Narayan-Roychowdhury.pdf)). **Kill**: a ring VCO with BSIM4; dead if K above 30 is needed for 1% in frequency.
- **Evidence**: measured here (2-state toy); published.

### S5. Sum-exact weights for cycle-map envelope following (new detail)

Weights ((m+1)/2, (m-1)/2) in place of (m/2, m/2); section 2. Class exact-in-intent (it removes a bias). It does not rescue cycle-map envelope following on converters. Evidence: measured here.

### S6. Sideband-injection lanes as the PNOISE/PXF oracle (new oracle, not a solver)

One transient lane per (source, sideband), section 3.4. Class: oracle. On H2 it is a natural lane batch (147 lanes here), but the adjoint needs one solve, so it is never the production path. Evidence: measured here.

### S7. Two-level HB preconditioner P12 (hook only)

Section 3.1. A tie in block solves, 2.9x fewer Krylov vectors at strong drive. Class tolerance. ESpice: `mhb_newton.zig` uses the block diagonal only. Reopen when Krylov memory or orthogonalisation binds (large N x S on a card). Prior art for time-domain HB preconditioners exists but was not opened (unverified). Evidence: measured here.

## 6. GPU statements (no measurement possible)

| Claim | Confidence | Basis | The one measurement that settles it |
|---|---|---|---|
| Multirate does not belong on a GPU | high | fast set 2-48 rows here, 0.005-2.9% in ESpice; ESpice's 100-instance rule | none needed |
| GPU logic evaluation does not pay inside a mixed-signal loop below about 1e5 gates | medium | published speed-ups come from batching cycles (GATSPI: 32 per gate, registers known in advance) on 1e4-2.3M gates, and GATSPI's smallest design gets its smallest gain; here each clock depends on the analog state, so there is no cycle batch; Gompute's 4.8 us launch-plus-sync against about 40,000 gate evaluations per clock | one levelized pass per clock of a 1e5-gate netlist at 1 lane and at 8,192 lanes, card against CPU bit-parallel |
| A lane sweep's digital side is free on the CPU | medium | 64 lanes per word; 625 word operations per clock at 40,000 gates (argued) | none (CPU) |
| HB, PSS, PAC lanes lose on H1/H2 | unchanged | ESpice-measured 0.27-0.39x; not re-examined | as in the brief |

## 7. Killed or refuted here

- Integral phase condition for oscillator HB: identical counts.
- Time-domain sweep preconditioner alone: 48-65 iterations at any drive.
- Correction without promotion in multirate: 9-150x error on diffusive coupling.
- Cycle-map envelope following on a converter with 187 cycles per ringing period.
- "The macro step must be L-stable" as the multirate fix: TR-BDF2 fails like the trapezoid.
- Not reproduced: ESpice's 0.385 V failure on the pure travelling-front ladder.

## Experiments

All in `/home/claude/work/r3/timescales/`, run with `python3 -I`.

| Script | Measures | Key numbers | CPU |
|---|---|---|---|
| `s1_multirate.py <ladder\|twoscale\|front> <trap\|trbdf2> [reltol abstol cap]` | Unknown-solves and max error against the exact solution for single-rate and five multirate acceptance rules | Section 1 table; front: single 34,000-55,200 solves, multirate 0.26-1.53x | 13-33 s per call |
| `s2_envelope.py` | VCO: quasi-static, unwarped MPDE, WaMPDE, cycle-map envelope against RK4; buck: cycle-map envelope against 4,000 cycles | WaMPDE 127 its, 3.8e-4 V; unwarped 6,281 its, 6.4e-3 V; buck 0.33-1.61x | 3 s |
| `s3_periodic.py` | GMRES iterations under four HB preconditioners; matrix-free shooting; oscillator Newton counts from eight guesses | P1 2 to 73, P12 2 to 25; GMRES 4-11 against N = 12-48; HB 7 of 8, shooting 4 of 8 | 21 s |
| `s3_pnoise.py [steps/period lanes windows]` | PNOISE by conversion matrix, by 147-lane sideband injection, by paired Monte Carlo | 20.9988; 20.9989-20.9991; ratio 1.0144 +- 0.0014 against 1.0122 | 22 s |
| `s4_mixed.py N [W nclk]` | Steps, rejections, Newton iterations, engine runs, error for strategies A, B, C1, C2; levelized against event-driven gate counts | Section 4.3 table | 1-4 s per call |

## Sources

**Opened this session**
- Repository files: the build brief; both research reports; `circuit-sim-by-hand` `00-shared-example.md`, `analyses/09`, `analyses/10`, parts of `07` and `08`, `scripts/models.py`, `scripts/s08_sup.py`; ESpice `dev/research/multirate.md`, `TODO.md` Part B 4 and 5.10, `dev/digital-bridge/README.md`, headers of `src/analysis/pss/*.zig`, `tran/envelope.zig`, greps of `docs/perf_research/07` and `18`; VerA `lib/sim/rt/device.zig` (about 300 lines), `engine.zig` header, `docs/learn/mixed-signal.md`.
- [GATSPI, arXiv 2203.06117](https://arxiv.org/abs/2203.06117) and [its full text](https://ar5iv.arxiv.org/html/2203.06117).
- [GEM, NVIDIA publication page](https://research.nvidia.com/publication/2025-06_gem-gpu-accelerated-emulator-inspired-rtl-simulation) and [repository README](https://github.com/NVlabs/GEM).
- [Fang et al., arXiv 2304.13398](https://arxiv.org/abs/2304.13398) (abstract only).
- [XMODEL wiki](https://mics.snu.ac.kr/wiki/xmodel); [J. Kim, FAC'14 slides](https://www.em.informatik.uni-frankfurt.de/FAC14/slides/FAC14_JaehaKim.pdf).
- [Cadence blog on wreal](https://community.cadence.com/cadence_blogs_8/b/cic/posts/fred-discovers-1000x-10000x-speedup-using-wreal-models) (vendor, no data).
- [Verhoeven et al., BDF Compound-Fast abstract](https://grandmaster.colorado.edu/copper/2006/abstract/Verhoeven).
- [Narayan and Roychowdhury, IEEE TCAS-I 50(7), 2003](https://jaijeet.github.io/research/PDFs//2003-TCAS1-Narayan-Roychowdhury.pdf).

**Seen in search results, not read**
- Wuppertal preprints [imacm 19/32](https://www.imacm.uni-wuppertal.de/fileadmin/imacm/preprints/2019/imacm_19_32.pdf) and [19/12](https://www.imacm.uni-wuppertal.de/fileadmin/imacm/preprints/2019/imacm_19_12.pdf) on multirate; [arXiv 2405.02139](https://www.arxiv.org/pdf/2405.02139).
- [Liao, Stanford 2014, Verilog models for mixed-signal circuits](https://smartmemories.stanford.edu/people/alum/pdf/1405_Liao_VerilogModelForMixedSignalCircuits.pdf); [DVCon real-number modelling paper](https://dvcon-proceedings.org/wp-content/uploads/real-number-modeling.pdf); [SemiWiki on real-number modelling](https://semiwiki.com/eda/siemens-eda/3181-speeding-up-ams-verification-by-modeling-with-real-numbers/).
- [US 6,518,742](https://patents.google.com/patent/US6518742); [Roychowdhury 2001 MPDE paper](https://jaijeet.github.io/research/PDFs//2001-TCAS-Roychowdhury-MPDE.pdf); [Zhu, Lakehead thesis 2005](https://knowledgecommons.lakeheadu.ca/items/288c9567-77e2-4b6f-bd29-573f3793daae).
- [GATSPI on NVIDIA Research](https://research.nvidia.com/publication/2022-03_gatspi-gpu-accelerated-gate-level-simulation-power-improvement).

**Not verified (from memory or second hand)**
- Savcenco, Hundsdorfer, Verwer 2007 (as quoted in ESpice's note); Gear and Wells 1984.
- Telichevesky, Kundert, White 1995 and 1996; Kundert, White, Sangiovanni-Vincentelli on envelope following; Petzold 1981.
- The TR-BDF2 embedded error estimate (Hosea and Shampine; Bank et al.) as used in the scripts.
- Lookahead in conservative discrete-event simulation (Chandy, Misra, Bryant).
- Time-domain preconditioners for harmonic balance; integral phase conditions in continuation codes.
- Novelty of S1, S2, S3 and S5: no search was made beyond the sources above.
