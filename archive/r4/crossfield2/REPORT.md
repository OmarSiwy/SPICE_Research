# Round 4, lane `crossfield2`: the five cross-field leads round 3 did not reach

Scope: hierarchical matrices, tensor trains and reduced bases, Koopman / dynamic mode decomposition, structural analysis of DAEs, implicit-explicit splitting. Seven scripts were run here (2 cores, no GPU). Labels: **[M]** measured here, **[P]** published and opened this session, **[E]** ESpice-measured, **[A]** argued. Every count is a multiply-add or iteration count; nothing is a wall time and nothing ran on a GPU. "Real designs" are round 3's three sky130 matrices: real R, C, coupling and connectivity from SPEF and DEF, **synthetic device conductances** (15% of gates mid-transition), one step size (10 ps) unless stated.

## 0. Verdicts

| Lead | Verdict | One-line reason |
|---|---|---|
| 1 Hierarchical matrices | **dead** as a direct factor (HODLR, HSS, H2). Block low-rank: dead at 1e-8 and tighter, marginal at 1e-4, **hook** at 1e-2 as a preconditioner | Off-diagonal rank of the two widest real pivot blocks is 46 to 60% of the block at 1e-4 and 79 to 85% at 1e-8; pivot blocks at least 128 wide hold under 5% of factor flops [M] |
| 2 Tensor trains, reduced bases | Reduced basis: **dead** for mismatch, a duplicate of X11 for corners. Tensor-train / cut-HDMR surrogate: **hook** under X5, up to about 10 parameters | 400 mismatch parameters give a snapshot matrix of full rank; a pair-wise HDMR surrogate leaves 0.010 mV at 577 solves where X5's cubic leaves 0.10 mV at 500 [M] |
| 3 Koopman / DMD | Driven steady state: **dead** (it is reduced-rank extrapolation, and no better than a few warm-up periods before shooting). Oscillator start and envelope predictor: **hooks** | DMD and RRE agree to 1e-4..1e-10; an a^-2 observable turns a failed oscillator start into 3 iterations; envelope Newton 2.21 to 1.47 per slow step [M] |
| 4 Structural analysis | **register** a build-time index check | Correct on all three index cases from patterns alone; 39 ms at 152,974 unknowns; the signature method flags its own failure on a floating capacitor [M] |
| 5 IMEX / splitting | One-pass IMEX: **dead**. Fixed two-pass with a device-free factor: **dead** on real structure. Device-free symmetric factor as a Krylov preconditioner: **hook** in the torn-Krylov family | One pass is first order with 40 to 80x the trapezoid's error; the contraction factor on two real designs is 1.3 at 1 ps and 12.8 at 10 ps; GMRES on it takes 16 iterations at 1 ps [M] |

Ranking by expected gain times confidence: **4, 5, 1, 3, 2**. No sixth lead from the reading beats these; one note is in section 6.

## 1. Hierarchical matrices (HODLR, HSS, H2, block low-rank)

**What the mathematics guarantees.** Off-diagonal blocks of a Schur complement have rank bounded independently of size when the underlying operator is elliptic and the two clusters are geometrically separated: about constant for a 2D mesh separator, growing like the square root of the block for a 3D one. Weak-admissibility formats (HODLR, HSS) need this for every sibling pair. Nothing is guaranteed for a graph with long-range couplings.

**Method** (`y1_hier.py`) [M]. METIS nested dissection, one SuperLU factorisation with diagonal pivots (zero off-diagonal pivots on every matrix), fundamental supernodes read from L. The fully summed pivot block of a supernode is `L11 U11`; borders are `L21 U11` and `L11 U12`. Each pivot block is scaled to unit diagonal and clustered by recursive METIS bisection of its own 10-nearest-neighbour graph in magnitude, which sees the numbers and so favours the low-rank formats. Thresholds are absolute, `eps * ||block||_2`.

**A correction first.** Round 3's "fronts 615 to 2,200 wide" is the front order (pivot plus border). The pivot blocks are much narrower [M]:

| Matrix | n | widest pivot block | flop share, pivot width 1-15 / 16-63 / 64-127 / 128-255 / 256+ | flop share, front order 512-1023 / 1024+ | pivot blocks >= 128 wide, share of all flops |
|---|---|---|---|---|---|
| housekeeping | 125,541 | 786 | 0.14 / 0.25 / 0.14 / 0.18 / 0.29 | 0.33 / 0.56 | 0.046 |
| RAM128 | 152,974 | 428 | 0.23 / 0.57 / 0.08 / 0.03 / 0.08 | 0.16 / 0.00 | 0.048 |
| digital_pll | 4,091 | 139 | 0.39 / 0.43 / 0 / 0.18 / 0 | 0 / 0 | 0.176 |

The work is in tall, narrow fronts (24 to 741 pivots under borders of 500 to 1,600): Schur updates, not big square pivot blocks.

**Rank of the widest real pivot blocks** [M] (max rank of a HODLR off-diagonal block at the top level / block size):

| Pivot block | kinds: wire / device terminal / cell / mesh | 1e-2 | 1e-4 | 1e-8 | 1e-12 | HODLR bytes / w^2 at 1e-4 | BLR (b<=64) bytes, flop model at 1e-4 | at 1e-8 |
|---|---|---|---|---|---|---|---|---|
| housekeeping, w = 786 | 559 / 85 / 3 / 139 | 41/393 | 181/393 | 312/393 | 352/393 | 0.955 | 0.70, 0.68 | 1.00, 1.30 |
| housekeeping, w = 741 | 503 / 109 / 7 / 122 | 78/370 | 221/370 | 314/370 | 355/370 | 1.000 | 0.80, 0.84 | 1.00, 1.32 |
| RAM128, w = 428 | 283 / 21 / 0 / 124 | 37/214 | 106/214 | 189/214 | 206/214 | 0.951 | 0.68, 0.73 | 1.00, 1.50 |
| RAM128 without the mesh, w = 275 | 268 / 6 / 1 / 0 | 26/137 | 82/137 | 128/137 | 137/137 | 0.944 | 0.65, 0.71 | 1.00, 1.53 |
| control: 2D grid 300x300, w = 431 | | 4/215 | 12/215 | 27/215 | 40/215 | 0.253 | 0.20, 0.095 | 0.36, 0.26 |
| control: 3D grid 24^3, w = 634 | | 37/317 | 76/317 | 158/317 | 220/317 | 0.545 | 0.35, 0.22 | 0.82, 0.92 |

HSS block-row ranks reach the full block size by the second level on every real block (190 of 197, 183 of 186). The supply mesh of RAM128 on its own has no pivot block wider than 24. Calibration: the 2D control's top block gives 0.095 to 0.17 by the flop model, against ESpice's measured 0.13 to 0.20 on its 2D RC blocks [E].

**Whole factor** [M ranks, A flop model]. Ten whole fronts per matrix at the flop-weighted quantiles 5%, 15%, ..., 95%, border blocks included, each capped at dense:

| Matrix | 1e-2 | 1e-4 | 1e-8 | 1e-12 |
|---|---|---|---|---|
| housekeeping | 0.10 | 0.60 | 0.90 | 0.90 |
| RAM128 | 0.37 | 0.74 | 0.96 | 0.97 |
| digital_pll | 0.58 | 0.99 | 1.00 | 1.00 |
| 2D grid control | 0.15 | 0.35 | 0.61 | 0.77 |
| 3D grid control | 0.22 | 0.66 | 0.96 | 0.98 |

Real post-layout fronts behave like the 3D control or worse at 1e-4 and tighter. At 1e-2 the big fronts compress hard (mean border-block rank 1 to 5% of the block on housekeeping); that is closer to dropping weak coupling blocks than to a smooth low-rank kernel, and it only serves as a preconditioner.

**As a solver** [M, single pivot blocks with an exact remainder]. One solve with the HODLR-truncated block leaves a residual near eps (1.1e-2 to 2.5e-2, 1.2e-4 to 3.2e-4, 6e-9 to 3e-8). GMRES with it converges to 1e-10 in 6 to 7 / 3 / 2 / 1 iterations at 1e-2 / 1e-4 / 1e-8 / 1e-12. Iterations for a whole compressed factor were not measured.

**Depth.** A HODLR solve of the 786-wide block is 4 levels, about 9 dependent batched products, against 786 columns or one product with X1's inverted block. With no compression at 1e-4 and tighter it saves no bytes, so depth buys nothing.

**Published.** A multifrontal BLR study reports no compression on the two circuit matrices it tried (scircuit, memchip), because neither has a separator above 512, and about 2x from lossy floating-point compression of the factor [P, Claus et al.]. ESpice: the BLR kernel is verified and unwired; 2D RC 0.13 flops, 3D 0.68, "transistor Jacobians: not measured" [E]. This section is that measurement, with synthetic device values.

- **Y1a, hierarchical direct factor: dead.** Hardware: none. Reopen: a design whose top separator has rank under a quarter of the block at 1e-8.
- **Y1b, BLR at 1e-2 as a preconditioner: hook**, tolerance class, inside the torn-Krylov registration. Wins on H0 by flops if it holds; on H2 uncertain (irregular ranks against batched dense kernels). Needs: a factor object with low-rank blocks, owner decision 6.2. GPU confidence: low. **Kill:** run a BLR multifrontal code (MUMPS or STRUMPACK) on housekeeping and RAM128; dead if factor flops at 1e-2 exceed 0.3 of the nested-dissection factor or GMRES needs more than 20 iterations to 1e-10.

Limits: three designs, two of useful size; one ordering; one step size; synthetic device values; the clustering saw the numbers; the flop figure is a model.

## 2. Tensor trains and reduced bases across parameters

**Guarantees.** A reduced basis works when the solution manifold has fast-decaying Kolmogorov width, which holds for a few smooth global parameters and fails when every parameter moves a different part of the state. A tensor train stores a d-variable function in d n r^2 numbers when its separation rank r is small; additive functions have rank 2. A control variate with a known mean keeps the estimator unbiased whatever the surrogate's quality.

**A. Six parameters, 20,000 lanes** (`y2_tt_rb.py`) [M]. The state has 4 unknowns, so a reduced basis is vacuous (singular values 1, 3.4e-3, 7.9e-4, 0). Surrogates of the output on a 7^6 Gauss-Hermite grid, residual standard deviation on the 20,000 lanes (sigma is 51.7 mV):

| Surrogate | Residual | Solves |
|---|---|---|
| linear sensitivities (B4's control variate) | 2.963 mV | 1 adjoint |
| cut-HDMR order 1 | 0.913 mV | 37 |
| X5 quadratic / cubic (round 3) | 0.59 / 0.10 mV | 56 / 500 |
| cut-HDMR order 2 | 0.0100 mV | 577 |
| tensor train rank 2 / 3 | 0.137 / 0.0010 mV | 140 / 294 parameters; a cross method needs a small multiple, not run |
| full grid interpolant | 0.0009 mV | 117,649 |

The pair-wise HDMR is constructive: 100x less residual variance than X5's cubic at 1.15x the pilot. The tensor-train rows come from a truncated SVD of the full tensor, so they are the floor for a cross method, not a result of one.

**B. 400 mismatch parameters** (round-3 bench `ota_cascade(40)`: 120 unknowns, 200 MOSFETs, a threshold shift and a gain factor per device, 500 lanes) [M]. Snapshot modes above 1e-2 / 1e-4 of the first: 101 / 120 of 120. Reduced-basis Galerkin, basis from 200 lanes, tested on 300: r = 20 leaves 79 mV rms (worse than nothing), r = 80 leaves 14 mV, with residual certificates of 7.5e-3 and 2.1e-5 A that correctly say "not converged"; only r = 120 = n is exact. Against that: the adjoint-linear model leaves 0.62 mV, chord level 3 leaves 0.028 mV. **B4's telescope at 400 parameters: 590x fewer passes than plain Monte Carlo**, bias 2.8 uV after four levels (round 2 measured 581x at 6 parameters). A reduced iteration still evaluates every device, so it saves no device work.

**C. Five corner parameters** on the same circuit (150 corners, state moves up to 0.17 V) [M]. Snapshot modes above 1e-2 / 1e-4 / 1e-6: 3 / 5 / 10. A basis from 8 corners (r = 8) predicts the state to 0.045 mV worst case, after which full Newton passes the SPICE test in 1.00 iteration, against 3.25 from the nominal point and 1.87 from a linear predictor. The reduced solve itself costs 5.0 Jacobian passes without a sparse solve, so it pays only where the factor dominates the evaluation. X11's quadratic predictor already reached 1.00.

**Published.** A hierarchical ANOVA plus tensor-train method handled an oscillator with 184 random parameters in ten minutes of MATLAB [P, abstract]; tensor recovery reached over 50 parameters with about 500 samples [P, abstract]. Neither abstract gives accuracy.

- **Y2a, reduced basis for mismatch: dead.** Reopen: a deck whose mismatch snapshots have under n/10 modes above 1e-3.
- **Y2b, reduced basis as a corner or sweep start: no new candidate** (same count as X11).
- **Y2c, cut-HDMR or tensor-train surrogate as a second surrogate family under X5: hook**, estimator class, all hardware. Breaks past roughly 10 to 20 parameters (pairs grow as d^2 n^2 / 2; 400 parameters would need 801 lanes for order 1 alone). Needs X5's "surrogate with known mean" interface, nothing else. ESpice prior: none found. **Kill:** dead if at the deck's parameter count the pilot exceeds 10% of the lanes or the residual variance is over a quarter of X5's.

Limits: one 4-unknown circuit and one 120-unknown analog cascade; DC only; transient snapshots across corners (moving edges) were not tested and are the known hard case for a reduced basis [A]. Part A used 40 s of CPU, over the lane budget.

## 3. Koopman operators and dynamic mode decomposition

**Guarantees.** DMD fits a linear map to snapshots; on the stroboscopic sequence of a driven circuit its fixed point is, in exact arithmetic, the reduced-rank extrapolation of that sequence, and those extrapolations contain the Arnoldi and GMRES connections as special cases [P, Sidi, abstract]. A Koopman eigen-observable evolves linearly even when the state does not; for the averaged Van der Pol amplitude `da/dt = s a - b a^3` the observable `a^-2` obeys `d(a^-2)/dt = -2 s a^-2 + 2 b` exactly [A].

**(a) Driven diode ladder, shooting** (`y3_dmd.py`; work in period sweeps, one transient period or one GMRES product each) [M]:

| N | largest Floquet multiplier | cold shooting | 4 warm-up periods, then shooting | RRE / DMD from m periods, then shooting |
|---|---|---|---|---|
| 12 | 0.765 | 3 its, 18 sweeps | 2 its, 15 | m = 4: 1 it, 10 |
| 24 | 0.868 | 3 its, 25 | 1 it, 11 | m = 4: 13; m = 16: 0 its, 17 |
| 48 | 0.895 | 3 its, 37 | 1 it, 15 | m = 4: 17; m = 16: 0 its, 17 |

Extrapolation from 8 to 16 periods reaches 1e-8 to 3e-11 V without a Jacobian. DMD and RRE differ by 1e-4 to 1e-10 V and give the same iteration counts. Against a plain warm-up followed by matrix-free shooting the difference is within 5 sweeps either way.

**(b) Autonomous oscillator, shooting with unknown period** [M]. Start amplitude from a short transient that begins at 50 mV:

| Pump | cycles | last cycle | Aitken (linear DMD) | observable a^-2 |
|---|---|---|---|---|
| strong | 6 | 59% off, shooting fails | negative, invalid | 0.1% off, 3 its |
| strong | 12 | 5.2% off, 4 its | 1.6% off, 4 its | 0.0%, 3 its |
| weak (envelope 32 cycles) | 6, 12, 24 | 67 to 80% off, fails each time | negative, invalid | 0.0%, 3 its each |

A blind start (0.2 V) fails on the strong pump and takes 8 iterations on the weak one.

**(c) Warped envelope of the tuned oscillator** [M]. Newton iterations per slow step at a 1e-6 test, 100 slow steps: 2.21 with no predictor, 1.78 with a linear predictor, 1.47 with a rank-1 DMD predictor on the slow axis; at 40 slow steps 2.34 / 2.16 / 1.82.

**Published.** Higher-order DMD extrapolates transient waveforms of linear grids and one nonlinear line 4.8 to 8.2x faster at 0.03 to 0.56% error, with nearly all the time spent producing training data in a circuit simulator; it does not address steady state [P, Liu et al.].

- **Y3a, DMD start for driven steady state: dead** as a technique of its own; keep "a few warm-up periods" as the default start.
- **Y3b, amplitude-observable start for LC-type oscillators: hook** under S4 and autonomous shooting. A start only; the accepted orbit passes the unchanged test. Expected to fail on ring and relaxation oscillators [A]. **Kill:** on a cross-coupled LC oscillator with production models, dead if the predicted amplitude after 10 cycles is more than 10% off.
- **Y3c, slow-axis predictor for the envelope solver: hook** under S4 (1.2 to 1.5x fewer Newton iterations). ESpice closed the time-axis quadratic predictor because it moved the time grid; a fixed slow grid does not move. **Kill:** dead if under 1.15x on a converter envelope.

All hardware classes; these analyses are host-bound. Limits: three toy circuits; the buck converter of round 3 was not run.

## 4. Structural analysis of charge/flux MNA

**Guarantees.** For MNA with positive definite capacitance, inductance and conductance matrices the index is 1 exactly when there is no loop of capacitors and voltage sources and no cutset of inductors and current sources, otherwise 2, and the same holds in charge-oriented form [P, Estévez Schwarz and Tischendorf]. Pryce's signature method gives index and degrees of freedom from the pattern alone, valid only when its system Jacobian is non-singular; it cannot see cancellations that Kirchhoff structure forces [A]. A port-Hamiltonian circuit form with index at most 1 exists [P, abstract]; like MONA it is another formulation, not a check.

**Measured** (`y4_struct.py`; full MNA with source and inductor currents, unit-scale values, patterns as the device contract declares them: which rows hold d/dt of which unknowns) [M]:

| Circuit | Signature method | Topological test | Numerical truth |
|---|---|---|---|
| shared example (8 unknowns) | index 1, 2 degrees of freedom; initial values for `v_o`, `i_L` | no loop, no cutset | index 1, 2 |
| CV-loop variant | index 2, 2; row "`v_in` = source" must be differentiated once | `i_Vin` | index 2, 2 |
| LI-cutset variant | index 2, 2; the KCL row of the bare node must be differentiated | node `m` | index 2, 2 |
| floating capacitor between two resistive nodes | index 1, **4**, success check **failed** | index <= 1 | index 1, **3** |

Rows with no d/dt entry (algebraic by pattern): 6 of 8, 5 of 8, 7 of 10, 4 of 8.

What an integrator does with the index-2 unknown [M]: after a slope corner of the source the trapezoid's `i_Vin` error stays at 100% of the jump at steps 1, 5 and 50; backward Euler and TR-BDF2 have zero error from the first step, so B5's step machine already removes the ringing. A perturbation of 1e-6 on each accepted state (a Newton tolerance) moves `i_Vin` by 5e-5, 5e-4, 5e-3 at h = 1e-2, 1e-3, 1e-4, against 1e-6 to 1e-5 for an index-1 voltage: the error grows as 1/h and no integrator removes that.

Cost on a real design (RAM128, 152,974 unknowns, sources eliminated) [M]: 632 rows with no d/dt entry; 9,346 capacitor-connected components, none floating; topological pass 39 ms; structural rank of C in 10 ms (152,342, equal to n minus the 632); the signature method's transversal by sparse assignment 5.7 s, same count.

**Y4, build-time index check: register.** Exact class (it changes no accepted number). Steps: (1) union-find over capacitor-like stamps, then voltage-defined branches must form a forest; (2) delete inductor-like and current-source stamps, every node must reach ground; (3) for devices that declare patterns only, the signature method with its success check, failing closed to "unknown: use an L-stable step and no h-scaled test". Output: a diagnostic that names the loop or cutset; the list of index-2 unknowns, which the convergence and error tests then exclude or scale by h; the mask of rows algebraic by pattern; the unknowns that take initial conditions (an `.ic` on a capacitor in a CV-loop is refused unless it equals the source). Optional repair, untested: a capacitor directly across an ideal source becomes a current `C dE/dt` from the source's analytic derivative [A]. Hardware: all; host, build time. Needs from the device contract: for each stamp, the class capacitor-like / inductor-like / voltage-defined / current-defined / other. ESpice prior: no entry found in `07-prior-work.md` or `18-lever-verdicts.md` (search). Against MONA (round 3: index lowered, no speed, 2.5x unknowns, needs a charge-controlled law): the check gives the same safety information for 39 ms and no change of formulation, but does not lower the index. Note: eliminating ideal sources, as round 3's matrices do, removes the index-2 current from the unknowns; it then reappears when the source current is asked for as an output. **Kill:** dead if on the ESpice corpus it flags a deck that runs correctly today, or misses one whose source current rings.

Limits: four small linear circuits; one real pattern without sources or inductors; controlled sources were not exercised.

## 5. Implicit-explicit and operator-splitting integrators

**Guarantees.** An IMEX scheme is stable when the explicit part's eigenvalues times h stay in the explicit method's region; treating the wires implicitly removes their stiffness (here up to 1.1e16 1/s) but leaves `h g_device / C_node`. Published IMEX Runge-Kutta schemes assume a constant mass matrix; in charge-form MNA the mass matrix is the device capacitance, which depends on the state at exactly the device nodes, so the split reduces to k passes with a frozen factor: k = 1 is the semi-implicit BDF2 [A].

**Toy** (`y5_imex.py`: 8 inverters with charge-storing MOSFETs, each driving a 6-segment RC wire, 5 to 316 ohm and 0.02 to 1 fF per segment; 56 unknowns; two input edges in 0.8 ns; reference TR-BDF2 at 0.156 ps) [M]:

| Method | 2.5 ps | 1.25 ps | 0.625 ps | 0.3125 ps | factorisations |
|---|---|---|---|---|---|
| trapezoid + Newton, max error mV | 9.5 | 2.4 | 0.58 | 0.14 | 766 to 4,099 |
| TR-BDF2 + Newton | 4.7 | 1.2 | 0.28 | 0.055 | 1,240 to 7,869 |
| chord to SPICE tolerance, frozen factor | 53 | 16 | 4.4 | 3.1 (stalls) | 1 |
| one pass, wires-only factor | 374 | 94 | 48 | 24 | 1 |
| two passes, wires-only factor | 143 | 8.7 | 1.3 | 0.51 | 1 |

At 5 ps the wires-only variants blow up; the contraction factor of the wires-only factor along the reference trajectory is 1.66, 0.91, 0.50, 0.28 at 5, 2.5, 1.25, 0.625 ps. The adaptive incumbent takes 309 steps and 947 factorisations for 12.4 mV. At matched accuracy the two-pass scheme needs **2.0x the steps and 2.0 to 2.1x the device evaluations (value-only) of the trapezoid, with one factorisation**. Priced with real-matrix counts (housekeeping: refactor 7.21e9, solve 2.07e7, evaluation 6.4e8 with Jacobian and 2.4e8 without; RAM128: 8.75e8, 9.4e6, 9.3e8, 3.4e8) that is 9.6 to 12.5x and 1.7 to 2.2x [M counts on the toy, A prices].

**Real structure** (`y5b_devfree.py`: `P = G_wires + (2/h) C`, symmetric, no device conductance) [M]:

| Matrix | h | spectral radius of I - P^-1 A | GMRES(A, P^-1) to 1e-6 / 1e-10 | per Newton iteration against refactor + solve |
|---|---|---|---|---|
| RAM128 | 10 ps | 12.9 | no convergence in 60 | loss |
| | 2.5 ps | 3.2 | 16 / 28 | 2.2x |
| | 1 ps | 1.30 | 10 / 16 | 4.3x |
| housekeeping | 10 ps | 12.8 | 32 / 53 | 4.9x |
| | 1 ps | 1.29 | 9 / 16 | 19.3x |

Fixed passes contract only below about 0.8 ps on both designs, and need about 0.4 ps for the toy's factor of 0.5. The toy's 9.6 to 12.5x does not transfer.

**Published and prior.** An exponential-integration simulator with a block-Jacobi preconditioner reports 1.95 to 3.27x over backward Euler with inexact Newton and 61% fewer steps [P, abstract]. ESpice: stale-LU GMRES is closed, to reopen when a factor costs more than about 10 solves; here a factor costs 93 solves (RAM128) and 348 (housekeeping) [M]. Rosenbrock or TR-BDF2 as default is closed, to reopen as a named mode with its own oracle set [E].

- **Y5a, one-pass IMEX (semi-implicit BDF2): dead.** First order in practice, 40 to 80x the trapezoid's error at equal step. Round 3's "2.2x error" for single-solve steps was the favourable case.
- **Y5b, fixed two-pass with a device-free factor: dead as a general mode** (stability on real structure); a hook only where the planner can show `h g / C` under about 0.5.
- **Y5c, device-free symmetric factor as a constant Krylov preconditioner: hook**, tolerance class, a member of the torn-Krylov registration. Why H2: the factor depends on the step size and on nothing else, so there is no refactor chain, inverted pivot blocks (X1) are built once, every lane and device corner shares it, and it is symmetric (Cholesky, f32 candidates). Why H0: 2.2 to 19x by counts at 2.5 ps and below. Breaks at long steps (10 ps on RAM128) and needs a factor per step size (open decision 5.6.5). Needs: stamps split into linear and device parts at assembly; a Jacobian-vector product. GPU confidence: low to medium; settling measurement: on an A100, one level-scheduled solve with P's factor at 16 to 64 lanes against one refactor of A for housekeeping. **Kill:** on a flattened real deck with production models at the steps the error control picks, dead if median GMRES iterations exceed 30 or the count ratio against nested-dissection direct is under 2.

Limits: one toy circuit with a synthetic device; fixed steps; real matrices carry synthetic device values; iteration counts for one right-hand side.

## 6. Notes outside the five

- Lossy floating-point compression of factor entries halved factor bytes on two circuit matrices where BLR gave nothing [P, Claus et al.]. Bytes bind on H2; this belongs to the precision lane next to the f32 factor. Not tested.
- X1 and B3 should read "front" as tall and narrow: the dense work on real designs is the Schur update of fronts with 24 to 741 pivots, not the factorisation of 2,000-wide pivot blocks [M].

## Experiments

All in `/home/claude/work/r4/crossfield2/`, run with `python3 -I <file>`. `lib.py`, `bench.py`, `shared.py`, `s2_envelope.py`, `s3_periodic.py` are unmodified copies of round-2 and round-3 files; the `.pkl` caches are read in place.

| Script | Measures | Key numbers | Run time |
|---|---|---|---|
| `y1_hier.py <case> [ntop]` | Rank structure of real pivot blocks and whole fronts; HODLR, HSS, BLR bytes; BLR flop model; solve and GMRES with the truncated block. Logs `log_y1b_*.txt`, `log_y1_*.txt` | Tables in section 1 | housekeeping 8.4 s wall, 779 MB; RAM128 3.8 s; controls 1 to 2 s |
| `y2_tt_rb.py` | Tensor train, cut-HDMR, reduced basis, chord levels as predictors and control variates at 6, 400 and 5 parameters. Log `log_y2.txt` | 0.010 mV at 577 solves; snapshot rank 101 of 120; B4 590x; corners 3.25 to 1.00 iterations | 46 s CPU (part A 40 s: over budget) |
| `y3_dmd.py` | Extrapolated starts for shooting, oscillator start from amplitude observables, envelope predictors. Log `log_y3.txt` | 18 to 37 sweeps cold against 10 to 17; fail to 3 iterations; 2.21 to 1.47 | 3.6 s CPU |
| `y4_struct.py` | Signature method, topological test and pencil index on four circuits; integrator behaviour of an index-2 unknown; cost on RAM128. Log `log_y4.txt` | Table in section 4; 39 ms; 5.7 s | 3.4 s CPU |
| `y5_imex.py` | Trapezoid, TR-BDF2, chord and k-pass frozen-factor schemes on a parasitic-heavy inverter chain: error against step, counts, matched-accuracy cost. Log `log_y5.txt` | Table in section 5 | 15.8 s CPU |
| `y5b_devfree.py` | Device-free factor on RAM128 and housekeeping: spectral radius, GMRES iterations, count ratio. Log not saved; numbers are in section 5 | 1.29 to 12.9; 9 to 53 iterations | 22.8 s CPU, 53 s wall |

## Sources

**Opened this session**
- Claus, Ghysels, Liu, Nhan, Thirumalaisamy, Bhalla, Li, "Sparse Approximate Multifrontal Factorization with Composite Compression Methods", ACM TOMS 49(3), 2023. https://par.nsf.gov/servlets/purl/10493947 (read through a summarising fetch)
- Estévez Schwarz, Tischendorf, "Structural analysis for electric circuits and consequences for MNA". https://core.ac.uk/download/301533759.pdf (summarising fetch)
- Nedialkov, Pryce, Scholz, "An Energy-based, always Index <= 1 and Structurally Amenable Electrical Circuit Model", arXiv:2108.05106 (abstract)
- Zhang, Yang, Oseledets, Karniadakis, Daniel, "Enabling High-Dimensional Hierarchical Uncertainty Quantification by ANOVA and Tensor-Train Decomposition", arXiv:1407.3023 (abstract)
- Zhang, Weng, Daniel, "A Big-Data Approach to Handle Many Process Variations: Tensor Recovery and Applications", arXiv:1611.02256 (abstract)
- Sidi, "Minimal Polynomial and Reduced Rank Extrapolation Methods Are Related", arXiv:1503.02552 (abstract)
- Liu, Dai, Wu, Li, Cai, "Model Order Reduction for Large-scale Circuits Using Higher Order Dynamic Mode Decomposition", arXiv:2508.03131
- Zhang, Lin, Chen, Cai, "An Efficient Transient Nonlinear Circuit Simulator Using Exponential Integration and Block-Jacobi Preconditioner", arXiv:2509.16219 (abstract)
- Local: ESpice `dev/research/blr-circuit-matrices.md`, `TODO.md`, `docs/perf_research/07-prior-work.md` (by search); the collection's F05, F06, F07 and `00-shared-example.md` (by search); round 3 reports of `crossfield`, `netlists`, `formulations` and the audit, section 5.

**Seen in search results, not read**
- Scholz, Steinbrecher, "The Signature Method for DAEs arising in the modeling of electrical circuits" (host refused the fetch); arXiv:1608.06691, 1505.03445, 2111.08160, 2403.10260 (repairs of structural analysis); arXiv:1901.02971, 1403.5337, 2007.00202 (sparsified nested dissection, BLR, butterfly); Mary's BLR slides; Springer s00034-024-02780-5 (fetch failed); arXiv:2508.13159, 1511.04515; Berkeley ERL-92-102; US patents 6,151,698, 6,493,849, 6,636,839 (iterative steady state); arXiv:1004.0357, 2206.07572, 2602.01301.

**Not verified (from memory; do not cite)**
- Pryce 2001 on the signature method; Pantelides 1988; Mattsson and Söderlind on dummy derivatives; Reissig, Martinson, Barton on structural index against true index; Ascher, Ruuth, Spiteri on IMEX Runge-Kutta; Skelboe on extrapolation to steady state; Amestoy et al. on BLR complexity; Oseledets and Tyrtyshnikov on tensor-train cross approximation; the Stuart-Landau normal form.
