# Round 3, lane `prelayout`: device evaluation, Newton modes and cold operating points

Scope: pre-layout single-circuit simulation and hard DC convergence. Everything below labelled *measured here* is a **count** on a numpy bench (no wall time, no GPU, no production model). The bench model is a smooth EKV-style MOSFET with nonlinear inversion and junction charges and hand-written derivatives (checked against central differences to 1.2e-7 relative). It is far cheaper than BSIM4, so cost statements for production models use ESpice's flop counts and are labelled so.

## 0. Verdict in one table

| Candidate | Verdict | Wins on | Class | New vs rounds 1-2 |
|---|---|---|---|---|
| **P1** bypass that admits the first iterate | Beats the incumbent's bypass: evaluated instances fall a further 1.6 to 19x | H0 (host evaluation; applies on H1/H2 wherever evaluation stays on the host) | tolerance | partly (ESpice listed it as C11c, never measured) |
| **P2** unique-state evaluation (de-duplication across instances) | Beats the incumbent on quiescent digital: 6 to 13x fewer evaluations with bit-identical results; nothing on analog | H0; H2 unknown (low confidence) | exact at bit-equal keys, tolerance otherwise | yes |
| **P3** residual-confirmed Newton step | Beats the incumbent rule at matched error: 0.69 to 0.79 of the evaluation cost of predictor-Newton, half the factors | H0, H1, H2 | mode | yes (ESpice's C2 in a form that needs no tolerance of its own) |
| **P4** SCC wave initialiser for the operating point | Beats every continuation rung tried: 4 to 9 evaluations per instance where the ladder takes 92 to 1,531 or fails | H0 (the operating point is host work on every class) | mode (path only; acceptance unchanged) | new to the brief; the idea is 1982 relaxation DC |
| **P5** deflated Newton, "all operating points" | New analysis, no incumbent: 3 of 3 solutions on a latch cell and on a self-biased loop | any | analysis | yes |
| Tables and splines (3-D) | **Killed** on H1 and H2; no win on H0 | none | tolerance | examined for the first time |
| 1-D fused Chebyshev kernels | Not worth a registration (bounded by the transcendental share) | H0, marginal | rounding | yes, and killed |
| Cell isomorphism | Subsumed by P2 for pre-layout (evaluation-bound); block-factor sharing is B2's ground | none beyond P2 | - | measured |
| A7 extended to MOS | **Killed**: fails 7 of 9 circuits, slower on the other 2 | none | mode | measured |
| One-iterate accept (ESpice C1b) | **Killed**: fires on at most 10% of steps and publishes the predictor | none | mode | measured |
| Linearly implicit step | Unsound alone (2.2x the error on logic); P3 is its sound form | none | mode | measured |
| Chord, Broyden, Anderson | No reliable win; decided by the cost ratio of a values-only evaluation | none | mode | ESpice's verdict carries over |

## 1. Device evaluation alternatives

### 1.1 Tables and splines: killed (measured here + argued)

Cubic B-spline table of drain current over three bulk-referenced voltages, 40,000 random test points, error measured against SPICE's own current tolerance (reltol 1e-3, abstol 1e-12 A):

| Grid per axis | Table per output | Points outside tolerance | Worst error / tolerance | gm relative error, median / max |
|---|---|---|---|---|
| 33 | 0.29 MB | 42.5% | 5.7e3 | 1.6e-3 / 13 |
| 65 | 2.2 MB | 12.8% | 10.2 | 1.4e-5 / 2.0e-2 |
| 129 | 17 MB | 0.01% | 1.24 | 1.7e-6 / 1.8e-3 |
| 193 | 58 MB | 0 | 0.45 | 4.7e-7 / 6.5e-4 |

- Interpolation error meets reltol 1e-3 near 129 points per axis (15.6 mV pitch). The weak-inversion exponential sets the pitch. Error scales as pitch^4, so memory scales as tol^(-3/4): one decade of reltol costs 5.6x the table (argued from the order). An `asinh` compression of the current made it worse (worst error 1.3e3 to 2.6e3 times tolerance at every size), because `sinh` multiplies the absolute error back up in strong inversion.
- Cost per evaluation with gradient, counted by inspection: 64 coefficients = **512 bytes gathered per output** and about 264 flops per output. The bench's analytic kernel is about 140 arithmetic operations and 7 transcendentals for values and derivatives, reading a few tens of bytes per instance. The table loses to this model on every class.
- Against BSIM4 (11,382 flops, ESpice-measured) a table of about 8 outputs would be about 2.1k flops but 4 KB gathered from about 140 MB per geometry (argued). On **H2** bytes cost and flops are nearly free: a gather-bound kernel replacing a compute-bound one is the wrong trade (confidence high, from the brief's own rule; the settling measurement is one A100 timing of a 64-point gather per instance against ESpice's BSIM4 kernel). On **H1** it is the same gather in f64. On **H0** the table is not cache-resident and every post-layout instance with its own stress parameters is its own geometry.
- Published claims exist the other way: Gupta's thesis abstract reports cubic-spline tables "multiple orders of magnitude" faster than compact models and near machine precision with Chebyshev tables, for models with few inputs (published, abstract only, no table size given). Wei (1982) notes 1-D and 2-D tables as the norm in timing simulators (published). Neither contradicts the cost rule above; both predate or ignore the bytes rule.
- **1-D fused kernels.** The univariate piece `softplus(x)^2` (an `exp`, a `log1p`, a multiply) fits a piecewise Chebyshev polynomial to 8.4e-13 relative with 160 segments of degree 9 (12.8 kB, 80 bytes gathered) and to 1e-14 with 320 segments (measured here). The gain is bounded by the transcendental share, 9 to 26% of a thread (ESpice-measured), which Gompute's vector math already cuts 1.7 to 2.6x. Not worth a contract change.
- Device contract if anyone reopens it: monotone table axes, a declared input dimension of 3 or less, a geometry class id. Kill experiment: BSIM4 through VerA at one geometry, 129 points per axis, time against the analytic kernel with the table larger than L2.

### 1.2 Duplicate states and bypass (measured here)

Baseline transients, ngspice-style Newton. "Duplicate" = another instance of the same (type, W, L) at the same quantised (vg, vd, vs) in the same Newton iterate.

| Circuit (devices) | First-iterate share | Bypass hits, ESpice rule | Hits if the first iterate were eligible | Device duplicates: exact bits / 1 uV / 100 uV / 1 mV | Cell duplicates at 1 uV |
|---|---|---|---|---|---|
| Inverter chain, 2,000 stages (4,000) | 0.336 | 0.661 | 0.996 | 0.966 / 0.992 / 0.994 / 0.995 | 0.992 |
| SRAM, 256 cells (1,536) | 0.425 | 0.550 | 0.966 | 0.982 / 0.986 / 0.990 / 0.990 | 0.986 |
| Ring oscillator, 101 stages (202) | 0.333 | 0.595 | 0.923 | 0.173 / 0.828 / 0.879 / 0.905 | 0.828 |
| Random logic, 1,000 gates (3,354) | 0.330 | 0.567 | 0.877 | 0.009 / 0.641 / 0.786 / 0.867 | 0.604 |
| OTA cascade, 20 stages (100) | 0.337 | 0.216 | 0.512 | 0 / 0 / 0.014 / 0.117 | 0 |

Then the same transients with the accelerators switched on (smaller instances of the same circuits). Fraction of the baseline's device evaluations that remain; step sequence, iteration counts were **unchanged in every row**, and the error against a tight reference moved by at most 0.4% (for example chain 3.54e-2 V, logic 8.16e-3 V with and without):

| Circuit | Bypass, ESpice rule | **P1** bypass incl. first iterate | **P2** dedup, exact bits | P2 dedup, 100 uV | P1 + P2 (100 uV) |
|---|---|---|---|---|---|
| Chain 400 stages | 0.354 | 0.019 | 0.169 | 0.030 | 0.019 |
| SRAM 64 cells | 0.527 | 0.128 | 0.075 | 0.043 | 0.014 |
| Ring 101 | 0.405 | 0.077 | 0.828 | 0.121 | 0.076 |
| Logic 300 gates | 0.598 | 0.316 | 0.993 | 0.593 | 0.280 |
| OTA 20 | 0.787 | 0.488 | 1.003 | 0.989 | 0.485 |

Replay is first-order in both current and charge. A tighter key (1e-4 relative, 0.1 uV, dedup at 10 uV) keeps 0.016 to 0.59.

**Why ESpice saw 3% to 85%.** Its notes give three causes (ESpice-measured): the first iterate is 25 to 50% of all evaluations and is never eligible (here 33 to 43%); BSIM4 and MOS2 miss on the whole-row byte compare because eleven latch fields move each step; PSP103 and diodes miss on tolerance. The first cause is the largest single term on this bench.

#### P1. Bypass that admits the first iterate
- **Idea.** Key on the read set only, and test every iterate including the first: an instance whose terminal voltages at the predicted point are within the bypass tolerance of its last evaluated point is replayed with a first-order correction.
- **Wins.** H0, by element count: 1.6x (OTA) to 19x (chain) fewer evaluations than the ESpice rule. On H1 and H2 it applies to evaluation kept on the host.
- **Breaks.** Models whose evaluation branches on the iteration index (ESpice bars iterate 1 for Meyer models for this reason); always-active analog (half the evaluations remain).
- **ESpice verdict.** C11c, "would be redundant if C1b wins"; C1b does not win (section 2), so it is not redundant. C4 holds the read-set key.
- **Needs.** Evaluation pure in the iteration index; a declared read set (`field_use`); a per-instance write generation.
- **Prior art.** SPICE bypass; latency in Wei 1982 (30 to 40% saved on 1982 circuits, published).
- **Kill.** ESpice `logic_bsim4_1k` and `chain_psp103_1k`: dead if evaluated instances fall under 30% or a deck leaves tolerance.

#### P2. Unique-state evaluation
- **Idea.** Per batch and iterate, hash (instance class, quantised controlling voltages), evaluate one representative per key at its own exact voltages, and let every other member read the representative's record through one index (`rep[i]`) with a first-order correction for its own offset inside the bin. With bit-equal keys no correction exists and the result is bitwise the full evaluation.
- **Wins.** H0, by element count, on quiescent digital and arrays: 6x (chain) and 13x (SRAM) at exact bits; after P1 it still removes 9x on the SRAM (0.128 to 0.014). It also acts where bypass cannot: the operating point, the first step, and a batch whose history was reset. On lanes it is the inverse of batching (fewer elements, not wider ones) and composes with it: the key space is lane x instance, so a source sweep shares states across lanes (argued, not measured).
- **Breaks.** Analog: zero duplicates. Random logic at exact bits: 0.9%. Mismatch or per-instance parameters: every instance is its own class. On H2 flops are free and compaction is a sort plus gather, so the expected gain is nil or negative (confidence low; the settling measurement is the evaluation kernel at I and I/10 instances through a gather index on an A100).
- **Class.** Exact at bit-equal keys (measured: identical iterates); tolerance otherwise.
- **ESpice verdict.** None found in 07 or 18. Nearest: the per-instance two-entry bit-exact memo noted for rspice.
- **Needs.** An instance-class id (bitwise-equal `Model` and `Instance` rows) built once; a declared list of inputs that determine the outputs; committed `State` in the key; one more indirection in the pull-style assembly map.
- **Prior art.** HSIM-style isomorphism, US 6,577,992 (priority 1999): instances share a dynamic state "Only if the voltages are identical", and the matrix solution is then computed once (published, description read). P2 is that idea at device granularity with a tolerance and a correction.
- **Kill.** Count unique keys per iterate on `scaling_parallel_inverters_2000` and `sram_bsim4_10k`: dead if exact-bit duplicates are under 30% once P1 is on, or if the hash and gather exceed 10% of one evaluation.

**Hierarchical isomorphism.** Cell-level duplicates never exceed device-level ones (table), and cells equal in state and in previous-step state are 0.98 (chain), 0.91 (SRAM), 0.88 (ring), 0.72 (logic), 0 (OTA) at 100 uV. In the pre-layout class the bound is evaluation, which P2 already removes at finer grain; sharing a block factor pays only where the factor binds, which is B2's class.

## 2. Newton-level modes (measured here)

Four circuits, two LTE tolerances, error against a tight reference. Costs are device evaluations, with a values-only evaluation priced at rho = 0.37 (BSIM4, 4,231 of 11,382 flops, ESpice-measured) or 0.62 (this bench's kernel, timed).

| Mode | Full evaluations per attempt | Cost at the baseline's error, rho 0.37 / 0.62 | Error |
|---|---|---|---|
| ngspice rule, no predictor (baseline) | 2.7 to 3.0 | 1.00 | - |
| ngspice rule, linear / quadratic predictor | 2.3 to 2.5 / 2.0 to 2.4 | 0.74 to 0.87 / 0.63 to 0.76 | equal |
| One-iterate accept (C1b) | as the quadratic predictor | 0.63 to 0.79 | within 5%; it fired on 0 to 10% of steps |
| **P3** residual-confirmed, quadratic predictor | 1.0 to 1.37, plus as many values-only | **0.43 to 0.61 / 0.51 to 0.72** | equal (same published point) |
| Linearly implicit, one solve | 1.0 | 0.24 to 0.37 | equal on three, **2.2x on logic** |
| Chord / Broyden / Anderson, values-only residuals | 1 to 47 Jacobians per run, 2.7 to 4.5 residuals per attempt | 0.36 to 0.88 / 0.59 to 1.48 | 2.5 to 4.8x worse at the tight tolerance on ring and chain |

Against predictor-Newton, P3 costs 0.69 to 0.79 (rho 0.37) or 0.81 to 0.93 (rho 0.62) and halves the factor count.

#### P3. Residual-confirmed Newton step
- **Idea.** Predict; one full evaluation, factor and solve gives x1. Evaluate **values only** at x1, form the exact residual, solve once more on the held factor, and apply SPICE's own delta test (reltol, vntol) to that chord update. Accept x1 with its exactly evaluated charges, or take the chord step and continue. No new tolerance: the test is the user's, applied to an update computed from an exact residual.
- **Wins.** H0 by flops (one evaluation in two becomes values-only); H2 by depth (one refactor chain per step instead of two); per lane on lane batches.
- **Breaks.** The first step after the operating point and after a breakpoint, where a tiny step amplifies a difference (ESpice's C2 failure: 1.6e-6 of tolerance became 60x the current tolerance); use the full rule there. Gain falls as rho rises: nothing above about 0.9.
- **ESpice verdict.** C2 rejected by the owner because each build needed its own bound (`held_eps`); its stage 2 (values-only confirm) fell with it. Reopen condition for a changed published iterate: a named mode with its own oracle, which decision 6.2 grants. The owner's ruling that accuracy is SPICE's option set is respected in form but must be re-put to the owner.
- **Needs.** A residual-only entry point returning f and q, bit-consistent with the value lane of the full evaluation.
- **Prior art.** Modified Newton in stiff ODE codes; ESpice C2.
- **Kill.** As a mode on ESpice's corpus against ngspice at reltol 1e-6: dead if matched-error cost exceeds 0.9 of predictor-Newton or a values-only BSIM4 evaluation exceeds 0.7 of a full one.

**Verdicts that carry over.** Chord and Anderson: carry over; in pre-layout the deciding term is rho, not the factor. Quadratic predictor: reopens as a mode, and ESpice's edge guard is necessary (this bench diverged until history was reset at breakpoints and extrapolation past 4x the last step was refused). One-iterate accept: closed here by measurement, because an LTE-bound step is by construction one whose predictor error exceeds the Newton tolerance. In an earlier run whose source had 801 corners (every step breakpoint-bound) it published the previous point step after step and reached 2.5e-2 V of error against 6.6e-6 V. One-solve steps: still unsound.

## 3. Hard operating points (measured here)

Device evaluations per instance to converge from x = 0 (FAIL = not converged, overflow or cap). `itl1` = 100.

| Circuit | Plain | Update scaled | Node clamp 0.3 V | fetlim* | A7-MOS | gmin step | Source step | Pseudo-transient | Arclength | **P4** |
|---|---|---|---|---|---|---|---|---|---|---|
| Chain 50 | FAIL | 56 | 10 | 30 | FAIL | 113 | 396 | FAIL | 88 | **4** |
| Chain 200 | FAIL | FAIL | 10 | FAIL | FAIL | 364 | 297 | FAIL | FAIL | **4** |
| Chain 2,000 | FAIL | FAIL | FAIL | FAIL | FAIL | FAIL | 432 | FAIL | FAIL | **4** |
| Logic 1,000 gates | FAIL | FAIL | 92 | FAIL | FAIL | 176 | 1,531 | 379 | 271 | **8.8** |
| OTA cascade 20 | 39 | 21 | 8 | 33 | FAIL | 29 | 77 | FAIL | 199 | 7 |
| SRAM 256 | 5 | 5 | 5 | FAIL | FAIL | 21 | 18 | FAIL | 23 | 6 |
| Ring 51 | 4 | 4 | 4 | 4 | 52 | 20 | 17 | FAIL | 24 | 5 |
| Stack 12 | 8 | 8 | 8 | 8 | FAIL | 28 | 25 | FAIL | 229 | 9 |
| Self-biased loop | 16 | 16 | 17 | 16 | 36 | 27 | 42 | 76 | 31 | 18 |

*fetlim and limvds are ported from ngspice `devsup.c` (opened) but applied in normal mode only, so that column understates the incumbent on reversed devices. Pseudo-transient uses switched-evolution-relaxation on the real device capacitances, capped at 400; arclength is a fixed-point homotopy with a 1 mS shunt.

- Plain Newton dies on chains by **overflow of the first linear solve**: at x = 0 each stage has gain near 30, so the update grows geometrically with depth. ESpice saw the same mechanism (a first update of 4e17 V, then 75 to 139 iterations; ESpice-measured). No limiter that acts after the solve can help once the solve overflows.
- P4 on a 10,000-stage chain: 3.00 evaluations per instance in the sweep plus one confirming Newton iteration; the count does not depend on depth.
- **A7 on MOS is dead.** Each iteration adds three device evaluations for the scalar load-line solves, and it failed 7 of 9 circuits (ring and the self-biased loop converged, 13x and 2.3x slower than plain Newton). Round 2's doubt is confirmed; keep the `limit` hook for junctions only.
- **Deflation.** Latch cell: 3 of 3 solutions in 6, 5, 9 iterations. Self-biased loop: 3 solutions (16 mV, 52 mV and 504 mV on the bias node: the dead state, the unstable one, the operating one) in 19, 13, 11. Three-stage ring: 1. Three latch cells: 9 of 27 before the search stalled.

#### P4. SCC wave initialiser
- **Idea.** Build the DC signal-flow graph (gate to drain and source; drain and source both ways; resistors both ways). Contract strongly connected components, level the DAG, and solve level by level: all components of a level form one batch, Newton on their own nodes with everything upstream final. Then run the ordinary Newton from that point and accept by the ordinary test.
- **Wins.** H0: each device is evaluated only in its own level, so the cost is a few evaluations per instance, independent of depth; 10x under the best rung on logic, 28 to 108x under the ladder on chains. ESpice reports the operating point at 23 to 44% of wall on three 10k decks, so a 10x cut there is worth about 1.25 to 1.65x on those runs (argued from ESpice's shares).
- **Breaks.** One big component gains nothing (ring: 5 against 4). Post-layout decks are one component unless the supply meshes are torn (B1's index sets give the cut); not measured. Levels are sequential and narrow, so it stays on the host. One or two iterations per level are not enough: the following Newton overflowed.
- **Class.** Mode for the path; the published point passes the unchanged acceptance test.
- **ESpice verdict.** None. Nearest: nonlinear elimination of internal nodes (closed by census) and the bounded-update owner decision in C8.
- **Needs.** The structural DC Jacobian pattern per device (which ports carry no DC current); a sub-batch evaluation entry; class index sets.
- **Prior art.** Wei, "Large-Scale Circuit Simulation" (1982): DC subcircuit by subcircuit in analysis order with a fixed number of Newton iterations, and SCC contraction named as an option (published, opened). Not new as an idea; new here as an initialiser under a full Newton check, measured against continuation.
- **Kill.** ESpice's operating-point decks (`chain_bsim4_10k`, `logic_bsim4_10k`, `chain_psp103_10k`, `logic_psp103_1k`): dead if evaluations fall less than 3x or the largest component holds over half the unknowns after tearing the rails.

#### P5. Deflated Newton: all operating points
- **Idea.** After a root r, solve m(x)F(x) = 0 with m = prod(1/|x - r_i|^2 + 1). The deflated Newton step is the ordinary step times the scalar 1/(1 - grad(m).dx/m), so it reuses the ordinary factor and costs one dot product per known root (derived and exercised here).
- **Use.** Start-up verification of self-biased loops, latch and Schmitt states. A new analysis, not a faster one.
- **Breaks.** Counts grow as 3^k for k latches; scope it to loops of about 100 unknowns.
- **Prior art.** Farrell, Birkisson and Funke (arXiv 1410.5620; abstract read).
- **Needs.** Nothing from the device contract.

## 4. Other fast-SPICE ideas

Read: HSIM's patent and Wei's thesis only. Event-driven analog (ACES, XMODEL), explicit latency-insertion and partitioned multirate were not opened and are **unverified**; multirate belongs to another lane.

## Experiments

All in `/home/claude/work/r3/prelayout/`, run with `python3 -I`.

| Script | Measures | Key numbers | Run time |
|---|---|---|---|
| `bench.py` | The model, circuit builders, assembly, trapezoid with LTE control, Newton modes, bypass and dedup, `wave_init`, `dc_newton` | - | library |
| `p0_smoke.py` | Derivatives against central differences; kernel timing | 1.2e-7; values-only 105 ns against 169 ns per instance | 5 s |
| `p1_tables.py` | Spline table error against size; 1-D Chebyshev fits | 129 per axis and 17 MB per output for reltol 1e-3 | 8 s |
| `p1_dedup.py <circuit> stats` | Duplicate and bypass shares over a transient | Section 1.2, first table | 0.1 to 15 s |
| `p1_dedup.py <circuit> acc` | Realised evaluations and error with accelerators on | Section 1.2, second table | 1 to 55 s |
| `p2_newton.py <circuit>` | Ten Newton modes at two tolerances | Section 2 | 1 to 34 s |
| `p3_op.py <circuit>`, `p3_op.py deflate` | Twelve operating-point methods; deflation | Section 3 | 0.1 to 14 s |

Known limits: counts only; one cheap model; random logic has no pass gates or tri-states; the reference runs are the same integrator at tighter tolerance; `logic acc` and `logic` in p2 exceed the 20 s guideline.

## Sources

**Opened this session**
- ESpice `development`: `docs/perf_research/02-baseline.md` (bypass census), `04-levers-cpu.md` (C2, C4, C8), `07-prior-work.md`, `13-implementation.md` (bounded update), `18-lever-verdicts.md`, `dev/research/per-step-speed.md`.
- ngspice `src/spicelib/devices/devsup.c` (GitHub mirror `imr/ngspice`): `DEVfetlim`, `DEVlimvds`.
- [Farrell, Birkisson, Funke, arXiv 1410.5620](https://arxiv.org/abs/1410.5620): abstract only.
- [US 6,577,992, Nassda, priority 1999-05-07](https://patents.google.com/patent/US6577992): first 100k characters of the description; claims not read.
- [Y.-P. Wei, "Large-Scale Circuit Simulation", UIUC CSL R-977, 1982](https://apps.dtic.mil/sti/tr/pdf/ADA125941.pdf): first 100k of 153k characters.
- [A. Gupta, UCB/EECS-2018-66](https://www2.eecs.berkeley.edu/Pubs/TechRpts/2018/EECS-2018-66.html): abstract only.
- ["Implementation issues and performance evaluation of table models in SPICE3", 2001](https://research.ucc.ie/en/publications/implementation-issues-and-performance-evaluation-of-table-models/): abstract only, no numbers in it.

**Seen in search results, not read**
- "MOS table models for circuit simulation" (UCC); IBM "on demand Hermite spline interpolations"; US 9,135,383 and US 8,849,643 (table model caching); US 5,181,179 (artificial-parameter homotopy); SIMetrix operating-point documentation; US 7,415,403 and 8,069,024 (hierarchical and replicant simulation).

**Not verified (from memory, not opened)**
- Kelley and Keyes on pseudo-transient continuation; Roychowdhury and Melville on DC homotopy; Kelley's Broyden recursion (used in `bench.py`, behaved as expected); Walker and Ni on Anderson acceleration; ACES, XMODEL; the exact limiting sequence in ngspice's `mos1load.c`.
