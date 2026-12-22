# Challengers, round 2: critique, better candidates, precision representations, lower bounds

Research pass of 2026-12-19, second agent. Input: `RESEARCH-challengers.md` (round 1, candidates A1 to A14), the build brief, the `circuit-sim-by-hand` collection, and the ESpice research tree (`docs/perf_research/05, 07, 08, 09, 10, 14`, `TODO.md` Part B, `dev/research/blr-circuit-matrices.md`). Nothing in those trees was executed.

**Experiments:** eight scripts in `experiments2/`, 2 CPU cores, no GPU. They measure multiply-add counts, fill, dependency depth, iteration counts, sample counts and accuracy. **No wall time and no GPU number was measured.** Every GPU statement is published, ESpice-measured, ESpice's model, or argued, and says which.

**Evidence labels:** *measured here* (counts on the shared 4-unknown example or on round 1's synthetic post-layout matrix), *published* (a source opened in this session), *ESpice-measured*, *ESpice-model* (the A100 predictions of `tools/gpu_extrapolate.py` quoted in pages 05, 08, 09, 10; their own held-out error is up to 30% of a deck wall), *argued*.

## Hardware classes used throughout

| | H0: CPU only | H1: FP64-poor consumer GPU | H2: full-rate-FP64 datacenter GPU |
|---|---|---|---|
| Reference machine | i9-14900HX, 8 P-cores, AVX2 | RTX 4060 Laptop | A100 80 GB; H100 SXM / NVL |
| FP64 | 576 GFLOP/s nominal (ESpice) | 207 GFLOP/s (ESpice-measured) | A100 9.7 TFLOP/s (ESpice, datasheet); H100 34 / 30 TFLOP/s (published) |
| FP32 | 2x FP64 | 12,550 GFLOP/s; ratio 60.6 at the pipe, 27 at the rate real bodies reach (ESpice) | A100 19.5; H100 67 / 60 TFLOP/s: **ratio 2** |
| Tensor cores | none | present; INT8 / FP16 rates of the 4060 **not found** | H100: FP16 and BF16 1,979 / 1,671, FP8 3,958 / 3,341 TFLOP/s, INT8 3,958 / 3,341 TOPS, all footnoted "with sparsity" (published) |
| Memory | about 23 GB/s per core out of L3 | 227 GB/s; bus 12.5 GB/s | A100 2,039 GB/s, bus 25 GB/s; H100 80 / 94 GB at 3.35 / 3.9 TB/s (published) |

H100 figures: the NVIDIA H100 product page, opened. A100 and 4060 figures: ESpice `05-levers-gpu.md`.

**The fact that reorganises round 1.** Full-rate FP64 does not make a kernel FP64-bound. ESpice's A100 model says every recorded kernel there is bound by a *chain of dependent steps* or by *bytes through index tables*: the refactor uses 0.4 to 2.8% of the FP64 pipe, one chain step costs about 0.85 us against 8 cycles of arithmetic, and an H100 "buys nothing further" on the refactor. The per-thread latency that made one GPU lane about 120x slower than a CPU core is a clock-and-chain property and stays on H2. What changes on H2 is that **arithmetic riding on an existing chain is nearly free**: ESpice computes that FP64 work equals chain time only at 55 lanes (`logic_bsim4_10k`) to 263 lanes (`sram_bsim4_10k`) of a batched refactor. So on H2 the design rule is: *flops are free, depth and bytes are what cost; a candidate wins if it turns depth into width (lanes, dense blocks) or removes bytes.* Round 1's laptop rule ("one lane is 120x slower, so lanes lose") is replaced by this one in sections A, B and E.

---

## A. Critique of round 1

Format: steelman, attack, weakest assumption and the experiment that breaks it, verdict.

### A1. Rail-torn block-triangular Krylov: **stands, at about half the claimed ratio; superseded by B1**

- *Steelman.* Post-layout matrices are thick because of a few large linear meshes; tearing them out leaves a thin block that is cheap to refactor and a constant block that is factored rarely, and Krylov on the exact Jacobian repairs the tear.
- *Attack 1, the baseline was unfair.* Round 1 factored everything with SuperLU and COLAMD. Re-measured (`x1_orderings.py`) with minimum degree on A+A^T (the AMD analogue) and METIS nested dissection:

  | Case | Full F, COLAMD | Full F, min. degree | Full F, nested dissection | A1 vs best-ordered full, at 1e-6 / 1e-10 | Round 1 claimed |
  |---|---|---|---|---|---|
  | 40x40, coupling on 30% | 3.47e7 | 1.34e7 | **1.22e7** (2.85x less) | **28.0x / 15.2x** | 56.8x / 31.6x |
  | 40x40, coupling on every pair | 5.68e7 | 2.48e7 | **2.22e7** | **15.8x / 11.8x** | 13.8x / 11.7x |
  | 70x70 | 2.30e8 (round 1) | 9.56e7 | **7.43e7** (3.1x less) | **48.4x / 26.3x** | 99.3x / 55.7x |

  A1's own blocks were re-ordered too (L block 1.28e5 to 7.09e4, rail 2.06e6 to 8.42e5 multiply-adds under minimum degree), so the dense-coupling row did not fall. The advantage does not collapse; it halves. It still grows with size: best-ordered full F/n goes 1,089 to 2,167 from n = 11k to 34k (about n^0.6), while A1's cost stays at 15 to 17 times nnz(A).
- *Attack 2, amortisation.* The rail factor (8.4e5 multiply-adds at 40x40) costs about one A1 solve at 1e-10 (8.3e5), so it is repaid within one Newton iteration. And measured here (`x1b_mesh_solvers.py`): a rail factor built at a step size 1.41x, 2x and 4x away costs 4, 5 and 5 outer iterations against 4. On this mesh the rail block is conductance-dominated (cond_2 = 757 in transient, 790 at DC), so the "once per rung" cost of round 1 is really once per topology. This strengthens A1.
- *Attack 3, depth.* Dependency depth in columns: full COLAMD 1,009, full nested dissection 291; A1 needs per Krylov iteration one L solve (depth 147, or 56 under nested dissection) and one rail solve (154, or 112), times 4 iterations: about 700 to 1,200. **A1 cuts flops and bytes 15 to 48x but does not cut the chain.** On H2, where the chain binds, a single run gains little from A1; its saving turns into lane capacity instead (B2).
- *Attack 4, what the GPU was good at is removed.* The remaining per-iteration factor has F/n of 9 to 16; ESpice admits a device LU only at F/n of 500 or more. On H1 and H2 A1 is a host algorithm unless the mesh solve becomes multigrid-shaped and the cell block is batched over lanes.
- *Attack 5, prior art is closer than stated.* ESpice's own table lists Li and Shi (DATE 2005, tables read there, not re-opened here): stale-LU GMRES on a power/ground mesh plus a 20-stage chain, 3.05 to 7.61x over SPICE3. The block-triangular exact-Jacobian form remains unverified as new.
- *The cascade failure is not A1's.* The all-cells-high-gain matrix has kappa_1 of about 2.2e15 (measured here); an f32-factor GMRES-IR fails on it in the same way. It is a conditioning limit that any iterative path meets, and the fallback to a direct f64 factor is the right response.
- *Weakest assumption:* the thick part of a real extracted netlist is a torn-off linear mesh. Round 1's kill experiment (F_LL/F_full > 0.3 or median g > 15 on an extracted netlist) is still the one to run; it must now use a nested-dissection baseline.

### A2. f32 SpMV-only PCG on the rail block: **dead as written; survives as an f32 factor or an AMG V-cycle inside B1**

Round 1's own kill experiment, run here (`x1b_mesh_solvers.py`, outer flexible GMRES to 1e-10):

| Rail solve | Outer its | Inner work | Total, in units of nnz(A) |
|---|---|---|---|
| exact f64 factor | 4 | — | 14.0 |
| **f32 factor, no refinement** | **4** | — | 14.0 |
| f32 Jacobi-PCG to 1e-2 / 1e-3 | 5 / 4 | 45 / 68 CG iterations per outer | 141.7 / 167.1 |
| 1 / 2 AMG V-cycles (cycle complexity 2.68) | 8 / 5 | — | 22.4 / 17.8 |
| AMG-PCG to 1e-3 | 4 | 3.0 PCG iterations per outer | 24.4 |

Jacobi-PCG breaks the stated limit (30 inner products per outer) and costs 10x the exact factor. A multigrid cycle is within 1.3 to 1.6x of the direct factor at this size and is the only form that scales linearly and has SpMV shape. An f32 factor is free of any penalty.

### A3. Delta-anchored device contract: **stands on H1 only, as a tolerance-class kernel; dead on H0 and H2; one part is promoted (B8)**

- *Steelman.* Never form `F` or `q` in f32; form their change since an f64 anchor.
- *Measured here* (`x2_precision_eval.py`, 4,000 points within 1e-9 to 1e-2 V of the anchor, 80-bit reference):

  | Arithmetic | Bits of the row's sum of terms | Max error, KCL row (A) | Narrow operations per evaluation |
  |---|---|---|---|
  | f64 | 51.6 | 1.7e-19 | 62 (f64) |
  | plain f32 | 20.0 | 5.6e-10 | 62 |
  | pair of f32, exact FMA products | 44.9 | 1.8e-17 | 1,420 (22.9x; series `exp` without tables) |
  | delta-f32 on an f64 anchor | 26.3 | 7.5e-12 | about 72 (1.2x on this toy) |

  The delta error is `u_f` times the change: 2.5e-17 A for |dv| below 1e-7 V (as good as the pair), 3.1e-13 A at 1e-5 to 1e-3 V, 7.5e-12 A at 1e-3 to 1e-2 V. The pair is flat at 1.5e-17 A. The pair's 44.9 bits agree with ESpice's 44.7 to 47.
- *Charge difference at h = 1 ns* (C0 = 100 nF): the pair's error current is 2.7 to 4.4e-12 A at every dv (above `abstol`), f64's is 1.1e-13 A, the delta form's is 1.1 to 1.7e-7 of the capacitor current: 4.3e-8 A at dv = 1 mV and **2.8e-14 A at dv = 1 nV, better than plain f64**, because it never subtracts two charges.
- *Attack.* (1) The 1.2x operation count is an artefact of a model that is two exponentials and affine terms; a product costs 5 operations in delta form, so round 1's 3 to 5x for a multiply-heavy model stands, against a budget of 2 on H0 and H2. (2) On H1 ESpice found the lane kernel chain-bound once FP64 is removed; the delta form adds anchor loads to a kernel whose memory term is already second. (3) A region change between anchor and evaluation needs an f64 fallback, which breaks straight-line bodies. (4) It is a tolerance-class path by construction (error `u_f` times the change), so ESpice's `C/dt` amplification warning applies; untested.
- *Weakest assumption:* changes since the anchor stay small on the nodes that matter. Round 1's kill experiment stands.
- *Promoted:* the delta charge in **f64** removes the cancellation that leaves f64 "one digit to spare" in ESpice's precision page. See B8.

### A4. Shared-factor ensemble Newton: **strengthened on H2; fused into B4**

- *Steelman.* One nominal factor serves every lane; memory falls from `M z_LU` to `z_LU + M N`.
- *Attack.* The toy contracts at rho = 0.014 (measured here), which says nothing about a transient in which lanes switch at different instants. Round 1 itself measured a stale factor at 9, 22 and 46 GMRES iterations after 1%, 5% and all cells change state. So the robust form is *the nominal factor as the preconditioner of a per-lane Krylov solve*, with chord iteration as its cheapest special case, and per-lane refactor as the fallback.
- *Re-cost for H2 (argued from ESpice's roofline).* Lanes with their own factors end bound by L2 traffic at about a quarter of the FP64 pipe, because each lane loads its own L values (ESpice G9). With one shared factor every loaded L value feeds W lanes, which crosses the A100's balance point at W of 5 or more (ESpice: one loaded value must feed at least 4.3 pairs). This is the one workload in the whole study that makes an H2 card FP64-bound. Model arithmetic for a `logic_bsim4_10k`-class deck (`x4_mlmc_h2.py`): 1,172 us per sample for per-lane Newton with own factors against 43 us for shared-factor chord, 27x. Not measured.

### A5. Control-variate and importance-sampled Monte Carlo: **stands; fused into B4**

- *Attack.* Six parameters and a smooth DC output; the gain is `1/(1 - rho^2)` and falls to 10x at a correlation of 0.95 and 5x at 0.9. Importance sampling along the linear model's failure direction assumes one dominant failure region. Prior art is forty years old and still unread (Hocevar, Lightner, Trick 1983).
- *Not attacked:* it is unbiased whatever the correlation, so a wrong surrogate costs efficiency only.
- *Re-measured* in B4: 305x fewer passes for the mean (round 1: 313x).

### A6. Adjoint sampled noise: **stands on all three classes**

- *Attack.* The backward sweep is sequential in time, so it gains nothing from lanes, and storing `G_n`, `C_n` for a large deck needs checkpointing (two to three transients of work). On H2 a noise Monte Carlo is the natural batch: ESpice's model puts an 8,192-lane transient sweep of a small circuit at 3.1 to 4.1x the CPU. The adjoint still needs two transients where the Monte Carlo needs hundreds to thousands of lanes for a sampling error of a few percent, so the adjoint wins by one to two orders in arithmetic on every class, and has no sampling error.
- *Weakest assumption:* small-noise linearisation near a metastable decision. The kill experiment (StrongARM latch against 1,000 lanes) stands.
- *Improvement:* K outputs or K observation instants are K backward lanes over the same stored step factors (multi-right-hand-side transposed solves), which is the same H2-friendly shape as A4.

### A7. Load-line junction limiter: **weakened in scope; keep the hook**

- *Attack.* The evidence is a 4-unknown circuit with two junctions. ESpice's census says internal nodes lead only 8.6% of hard operating-point iterates, and the decks where the operating point is 23 to 44% of wall are MOSFET logic, whose limiters (`fetlim`, `limvds`) this does not replace. The addressable share is diode and BJT analog. Not re-measured here. Independent of hardware class.

### A8. ParaDiag transient: **verdict changed for H2: a conditional win; still loses on H0 and H1. Superseded by B6**

Round 1 multiplied 8 to 32x more arithmetic by a 120x slower lane. On H2 the arithmetic is not the cost; the chain is. A time window of W complex-shifted systems of one circuit is a batched refactor with W value sets, and ESpice's model says W of 55 to 263 ride on one chain. Re-cost (argued, `x4_mlmc_h2.py`, round 1's pass counts, a factor 2 for complex values):

| Deck class | Free lanes W | Linear window (3 passes) | Mildly nonlinear (15 passes) | A transistor cuts off (319 passes) |
|---|---|---|---|---|
| `logic_bsim4_10k` | 55 | 11.9x | 7.3x | 0.38x |
| `sram_bsim4_10k` | 263 | 57x | 35x | 1.8x |

Limits of this re-cost: the pass counts come from a 4-unknown toy at 100 to 256 steps; the "linear" row compares against a sequential run that would need only solves, not refactors; one pivot tape is assumed valid for every complex shift; the window is only W steps long. On H1 the refactor is arithmetic-bound at one lane (3.0 ms of FP64 on `logic`), so there are no free lanes and round 1's verdict stands.

### A9. TR-BDF2 with a commit/rollback protocol: **weakened: the protocol stands, the speed claim does not survive matched accuracy**

Round 1 quoted 165 steps against 583 and 664 Newton iterations against 1,168, at unequal accuracy. Measured here at matched accuracy (`x5_step_machine.py`, shared example, 52 pulse edges, both methods on the same error estimate and weights, Newton converged tightly in both):

| Regime | Steps, trapezoid / TR-BDF2 | Newton iterations, trapezoid / TR-BDF2 |
|---|---|---|
| Circuit settles between edges (period 2 ms) | **2.0 to 2.6x fewer** with TR-BDF2 | 0.99 to 1.19x (parity) |
| Circuit never settles (period 200 us, LC ringing) | 1.5 to 1.75x fewer | **0.70 to 0.81x: TR-BDF2 needs 1.2 to 1.4x more** |

So TR-BDF2 buys steps, not solves. It is the right choice when a step costs more than its solves (digital engine, state commit, events, output), and the wrong one on an analog-active deck. Also verified numerically: both stages use the same matrix scaling, 3.414214/h, which round 1 stated from memory. A starter-only variant (one TR-BDF2 step after each breakpoint, trapezoid elsewhere) was tried and **did not pay**: 0.96 to 1.36x in steps, 0.92 to 1.23x in iterations. See B5.

### A10. Event-scoped multirate: **stands as blocked; scoped to H0**

Nothing new measured in either round, and ESpice's oracle failure is open. Added attack: a fast set of 0.005 to 2.9% of rows removes the batch dimension that lets a GPU pay (under about 100 instances per model type stays on the CPU by ESpice's rule), so multirate competes with H1 and H2 batching rather than adding to it. B5 proposes the acceptance contract that could unblock it.

### The rest, briefly

| Candidate | Verdict | Reason |
|---|---|---|
| A11 lane-parallel envelope | weak on every class | On H2 the P one-cycle lanes ride free, but the all-at-once Newton and its matrix-free inner solves set the depth: argued 3 to 5x at P = 64 and about 1x at P = 16. No experiment. |
| A12 piecewise-linear exponential engine | unchanged | Still argued; prior art still unread. |
| A13 pull-style assembly | stands | Unchanged. On H2 its index streams are the bytes that bind, so the contribution map is also where index compression belongs. |
| A14 linearly implicit steps for ensembles | stands as a mode; gains a role | It becomes level 1 of B4: the telescoping sum removes its bias, so it no longer needs matched accuracy to be useful. |

### Round-1 statements that were decided by laptop arithmetic, redone for H2

| Round-1 statement | On an A100 or H100 | Basis |
|---|---|---|
| "One GPU lane is about 120x slower than a core, so lanes lose" | The per-thread latency is unchanged (the A100's clock is lower than the 4060's). What changes is throughput: 17x the eight P-cores' FP64 on an A100, 59x nominal on an H100 SXM (34 TFLOP/s over 576 GFLOP/s, computed here). Lanes win once there are thousands of elements: transient lanes 0.55 to 0.95x at 1,024 points, 3.1 to 4.1x at 8,192 | ESpice-model |
| OP, AC, PSS and HB lanes lose (0.27 to 0.39x) | **Unchanged: 0.27 to 0.40x.** These paths are 80 to 100% host time, so the card's FP64 rate is irrelevant. The fix is software (host work on the pool, a batched dense LU, a resident loop), not hardware | ESpice-model |
| The device LU pays only on thick factors | Still true, and it is chain-bound, not FP64-bound: 5.8 to 10.7 ms per call with today's kernels, 1.2 to 4 ms with supernode chunks and a reworked solve tail, against about 34 ms per CPU iteration on `logic_bsim4_10k`; evaluation plus LU 1.5 to 4.5x. An H100 does not improve the refactor over an A100 | ESpice-model |
| "Nothing wins parallel-in-time" | A conditional win (A8, B6) | argued |
| A11 is sunk by lane arithmetic | The lanes ride free; the outer Newton and its matrix-free inner solves set the depth | argued |
| A2 and A3 as FP64-avoidance levers | Nothing to avoid: the budget is 2 narrow operations per f64 operation | ESpice |

---

## B. Round-2 candidates

### B1. Mesh-once torn Krylov (supersedes A1 and A2; fusion)

- **Idea.** A1 with every measured improvement:
  1. Tear large linear meshes into block G, the rest into block L (index sets, as round 1).
  2. Factor the mesh block **once per topology**, at a mid step size, in **f32**, nested-dissection ordered, supernodal Cholesky when it is an RC mesh; or build an aggregation-multigrid hierarchy once. A ladder of factors (ratio 4 to 16 in `alpha`) is the hedge for capacitance-dominated meshes.
  3. Each Newton iteration: refactor the thin L block in f64 under minimum degree (F/n of 9 to 16 measured).
  4. Flexible GMRES in f64 on the exact matrix, right-preconditioned by `M = [[A_LL, 0],[A_GL, P_GG]]`, where the `P_GG` solve is the stored f32 factor or one to two V-cycles.
  5. Fallback to a nested-dissection direct f64 factor on stagnation or growth, triggered by the Krylov residual and a Hager condition estimate.
- **Ladder pair (new, hedge).** For `G`, `C` positive semidefinite, `w1 (G + a1 C)^-1 + w2 (G + a2 C)^-1` with `w1 + w2 = 1`, `w1/a1 + w2/a2 = 1/a` is exact at both ends of the spectrum. Scalar bound of the preconditioned spectrum at the geometric midpoint: [0.971, 1] at ladder ratio 2, [0.889, 1] at 4, [0.640, 1] at 16, against [1, 1.41], [1, 2], [1, 4] for the nearest rung alone. *Measured: no gain on the synthetic mesh* (4 vs 4, 4 vs 5, 6 vs 5 outer iterations), because that mesh is conductance-dominated and insensitive to the rung. Keep it as an option, not a default.
- **Numbers (measured here).** 15 to 48x fewer multiply-adds than the best-ordered direct refactor and solve (table in A1); total work 8 to 17 times nnz(A) per Newton iteration against 232 to 455 for nested-dissection direct; f32 mesh factor with no refinement costs zero extra iterations; an AMG V-cycle replaces the factor at 1.3 to 1.6x the work.
- **Where it wins.** H0: largest win, all of it bytes and flops. H1: the mesh factor and its solves are the one f32 kernel with no accuracy number (the outer f64 residual is the test); the cells stay on the host. H2: equal depth to a nested-dissection direct solve, so little single-run gain; its saving becomes lane capacity (B2).
- **Where it breaks.** Thin decks (nothing to tear). Thick parts that are not meshes (11.8x in the dense-coupling row, falling). Inductive package models (the mesh block is no longer positive definite: constant LU instead of Cholesky). Ill-conditioned cascades (kappa near 1e15: fallback).
- **Class.** Tolerance at a loose inner tolerance; four iterations reach 1e-10.
- **ESpice prior verdict.** As A1. The closed "f32 factor with refinement" was the whole Jacobian on the CPU with a guard number; this is one positive-definite block inside a preconditioner with no guard.
- **Needs.** Round 1's hooks 1 to 5, plus: preconditioner factors with their own precision and a topology-only cache key; an ordering choice per block; a condition estimate in the operator contract.
- **Prior art.** Li and Shi DATE 2005 (via ESpice's table); Cheng and Zhu US 7,555,416 (round 1); three-precision refinement (Carson and Higham, via ESpice). Novelty of the combination unverified.
- **Kill experiment.** A1's, with a nested-dissection baseline, plus the rail factor's sensitivity to step size on a real mesh. Dead if `F_LL / F_full(ND) > 0.3`, median g > 15, or the rail factor has to be rebuilt more than once per decade of step size.
- **Evidence:** measured here (synthetic counts).

### B2. Lane-shared mesh, lane-own cells (new; fuses B1 with A4)

- **Idea.** In a mismatch or corner ensemble of a post-layout deck, the metal mesh is the same in every lane and only the devices differ. So factor ownership is **per block**: one f32 mesh factor for all lanes and all step sizes; a thin cell factor per lane, refactored in a lane-major batch; per-lane flexible GMRES whose mesh solve is a multi-right-hand-side solve with the lane axis dense.
- **Why it wins on H2.** Per lane and Newton iteration at 70x70: own work `F_L + g (S_L + nnz A)` = 2.5e5 + 4 x 3.4e5 = 1.6e6 multiply-adds against 7.4e7 for a per-lane nested-dissection factor (46x fewer flops and L bytes per lane), and the shared mesh solve loads each factor value once per W lanes, which is the FP64-bound shape of A4. Because the per-lane work is 46x smaller, about 46x more lanes fit before work equals chain time (argued from measured counts and ESpice's M4 model).
- **Where it breaks.** Metal variation (the mesh is then per lane). Everything that breaks B1.
- **Class.** Tolerance, as B1. **Evidence:** argued from counts measured here. **Kill experiment:** B1's, then 64 lanes of one extracted deck on an FP64-class card (ESpice G9 step 1 is the same measurement).

### B3. Exact-product dense fronts on tensor cores (new; the owner's narrow-format lead applied)

- **Idea.** A supernodal or multifrontal factor spends its flops in `S <- S - L21 U12` on dense fronts. Compute that product without FP64 multipliers: scale rows and columns by powers of two, truncate to K-bit integers, take residues modulo N pairwise-coprime moduli of at most 256, run N INT8 matrix products with 32-bit accumulation on the tensor cores, rebuild by the Chinese remainder theorem, round once (the Ozaki line, section C).
- **Guarantee.** Every narrow product is exact; the only error is the input truncation and one final rounding. Because integer arithmetic is associative, the result does not depend on thread count, block order or device. That makes it the first GEMM-shaped kernel that can satisfy a "same bits on host and device" rule (the host runs the same integer pipeline as the oracle). It is *not* the bits of the incumbent column loop: class **rounding**, once.
- **Measured here** (`x3a_ozaki.py`, exact rational reference, error in units of 2^-53 of `|A||B|`):

  | Matrix (48 x 48 x 48) | Native f64 | Slices (7-bit): products to match | Residues: products to match |
  |---|---|---|---|
  | uniform | 2.5 u | 8 slices, **36** | **15** |
  | entries spanning 2^40 | 9.3 u | 11 slices, **66** | **20** |
  | rail-mesh front panel, nested-dissection order (91% zeros) | 1.9 u | 10 slices, **55** | **16** |

  So one f64 multiply-add costs 15 to 20 INT8 multiply-adds, more as the dynamic range widens; a circuit front with `gmin` beside 1e3 S spans 2^50 and will need more moduli or equilibration first.
- **Where it wins (published).** Where INT8 tensor throughput dwarfs FP64: about 16x over native DGEMM on an RTX 4090 at n = 8,192; 22 to 30x for complex products on an RTX 5080; up to 23x in cuBLAS on an RTX PRO 6000 Blackwell. On a Hopper-generation system (GH200) only 1.3 to 1.4x, at n = 16,384; slower than native at n = 4,096 and below. On Blackwell datacenter parts 1.3 to 3.9x, and 5.5x on a Rubin-generation system. All for large square products.
- **Where it applies in this workload.** Only where a front is at least 1k to 2k wide. On the synthetic family the widest column is 160 to 300 and 0 to 19% of F sits in columns 256 or wider, so it applies to nothing at ESpice's deck sizes. It applies to the exact fallback factor of a mesh of a million nodes or more, and to 3D-like extraction. Inside B1 the mesh factor is a preconditioner, where one native f32 product replaces 16 INT8 products; B3 is only for the path that must be f64-accurate.
- **Verdict by class.** H0: no (the published CPU figures are 26 GFLOP/s against a 1,073 GFLOP/s DGEMM). H1: the only way an FP64-poor card factors a thick front at f64 accuracy; 4060 rate unverified. H2: marginal on Hopper (the H100's generation), real on Blackwell and later.
- **Needs.** A dense-front kernel interface with three implementations (native f64, f32, exact-product); tensor-core rates in the machine file.
- **Prior art.** Section C. Use inside a sparse circuit factorisation: none found; unverified as new.
- **Kill experiment.** On the target card, time `cublasDgemm` with emulation on and off at the front sizes a nested-dissection factor of one extracted deck actually produces. Dead if under 2x at the median flop-weighted front size.
- **Evidence:** measured here (product counts), published (speed).

### B4. Iteration-level multilevel Monte Carlo on a shared factor (new estimator; fuses A4, A5, A14, and A6's adjoint)

- **Idea.** Let `y_l(p)` be a lane's output after `l` chord iterations from the nominal solution with the nominal factor. `y_0` is the nominal value, `y_lin` the adjoint linear model. Telescope:

  `E[y] = y_0 + E[y_1 - y_lin] + sum over l >= 2 of E[y_l - y_(l-1)]`

  with `N_l` proportional to `sqrt(V_l / C_l)` lanes at level l, `C_l = l` passes (one residual-only device pass and one multi-right-hand-side solve each). Almost every lane stops after one pass; a geometrically shrinking few run deeper and remove the bias. Tails: the same telescope under the importance-sampling shift of A5.
- **Measured here** (`x4_mlmc_h2.py`, round 1's 20,000-lane ensemble, std 51.74 mV, chord contraction 0.014):

  | Level difference | Std | Bias left after this level |
  |---|---|---|
  | `y_1 - y_lin` | 3.24 mV | 1.6e-4 V |
  | `y_2 - y_1` | 0.665 mV | 4.3e-7 V |
  | `y_3 - y_2` | 12.3 uV | 3.7e-8 V |
  | `y_4 - y_3` | 0.35 uV | 1.6e-10 V |

  | Estimator for the mean | Passes x eps^2 | Against plain Monte Carlo | Refactors |
  |---|---|---|---|
  | plain, per-lane Newton (3.83 iterations) | 1.03e-2 | 1x | every pass |
  | A5: control variate, per-lane Newton | 3.36e-5 | 305x | every pass |
  | A5 + A4: control variate, chord to convergence (4.32 passes) | 3.79e-5 | 270x | none |
  | **B4, four levels** | **1.77e-5** | **580x** | **none** |

  Optimal lanes per level: 1 : 0.145 : 0.0022 : 0.00005; 1.30 passes per level-1 lane against 4.32 for chord to convergence. Second moment (for sigma): 82x fewer passes than plain, 1.7x fewer than the control variate with per-lane Newton.
- **Distance from the floor.** With this control variate the floor is one pass per sample, `V_1 x 1` = 1.05e-5. B4 is 1.68x above it; A5 is 3.2x; plain Monte Carlo is 977x. The remaining lever is a better control variate, not a better solver.
- **Precision as a level (argued; the estimator-level answer to the narrow-format question).** The telescope is unbiased for the top level's quantity whatever the lower levels compute, provided each level's quantity is computed the same way in both of its roles. So level 1, which is 87% of all lanes and 77% of all passes, may run in f32 on H1 with one extra, tiny f64 correction level. No accuracy number is introduced. Published support for the principle: Martínek, Carson and Scheichl (2025) put low-precision and loosely converged solves on coarse *discretisation* levels. Levels indexed by solver iteration were not found: unverified as new.
- **Transient.** Level 1 is a linearly implicit step with the nominal factor (A14); the telescope corrects its bias.
- **When each piece switches off.** Control variate: correlation under about 0.9. Importance sampling: more than one failure region, or a spec that is not a tail. Shared factor: contraction above about 0.5 or a lane that changes region; then the nominal factor becomes a GMRES preconditioner for that lane, then a per-lane refactor. Deeper levels: when `V_2/V_1` is not small the allocation degenerates to chord-to-convergence by itself. Lanes on H2: at least 5 to cross the balance point.
- **Hardware.** H0: 4 to 8x per sample over per-lane Newton on a thick deck (argued from ESpice's 34 ms per iteration; my own flop model says 38x and is optimistic). H2: 27x per sample (model), then 1.3 passes instead of 4.3. The sample-count factors (305x, about 120x for a 3-sigma tail) multiply on top.
- **Class.** Estimator. **Needs.** Estimator layer with levels; per-lane iteration budgets; residual-only kernel; multi-right-hand-side solve; parameter derivatives. **Kill experiment.** Round 1's A4 and A5 decks: dead as a default if the level-2 variance is above a quarter of level 1's, or if more than 10% of lanes leave the shared factor. **Evidence:** measured here (toy, DC).

### B5. One step machine with dense output: a cost rule for the integrator, events located on the interpolant, a defect audit (fuses A9, A10, event prediction)

- **Integrator by cost, not by fashion.** With `sigma` the per-step overhead and `c` the cost of a Newton iteration, TR-BDF2 beats the trapezoid when `sigma (N_trap - N_tb) > c (I_tb - I_trap)`. From the matched-accuracy counts: on an edge-dominated deck the right side is about zero, so TR-BDF2 wins as soon as a step has any overhead; on an analog-active deck the measured counts give `(I_tb - I_trap) / (N_trap - N_tb)` = 4.1 to 6.3, so the per-step overhead must exceed the cost of 4 to 6 Newton iterations (about one whole nonlinear solve as converged in that experiment). A digital engine that costs 1.30 times its own run per active step (ESpice) qualifies; a pure analog deck with 16 to 20% bookkeeping does not. The planner decides from the digital share and the measured overhead.
- **Events on the dense output.** TR-BDF2's stage point is a second-order solution point, so every accepted step carries a quadratic interpolant at no cost. A state event (a threshold crossing) is located as a root of the interpolant, then checked by one device evaluation at that time. Measured: 51 of 51 crossings found at every tolerance; time error 5.1% of the step at reltol 1e-2 falling to 1.3% at 1e-4 (2.8e-7 s to 2.7e-8 s), with no rejected step and no extra solve. The incumbent's reject-and-land costs at least one rejection and one short step per event (7.00 rejections per waking crossing before ESpice's patches, 1.00 after). Events known in advance (breakpoints, `nextBreakpoint`) are landed by clipping, with no rejection.
- **Testable accuracy contract.** (i) Each step passes the usual error test. (ii) **Defect audit:** the KCL residual of the interpolant, `C(x~) x~' + f(x~, t)`, is evaluated at two interior points per step with the ordinary residual kernel and its maximum is published with the result. It needs no reference simulator and no new tolerance to *report*. Measured: 2.7e-4 A to 3.2e-5 A on the capacitor row as reltol goes 1e-2 to 1e-4, while the true error goes 8.5 mV to 0.37 mV; it tracks the error but is conservative (it scales like h^2 where the step error scales like h^3), so it is an audit, not the step controller. (iii) A located event is accepted only if the event function and the defect at the located time are within tolerance. (iv) **Multirate promotion rule (proposed, not prototyped):** a latent partition is represented at fast times by its interpolant; its interface rows are audited with the neighbour's actual values, and the partition is promoted to the fast set when that defect exceeds the row's current tolerance. This replaces graph-hop buffers and is exactly the quantity that was wrong in ESpice's failed RC-ladder oracle.
- **Tried and rejected:** TR-BDF2 as a starter only (see A9).
- **Class.** Mode. **Needs.** Round 1's hooks 9, 10, 15 plus a dense-output object per step and the defect kernel. **Kill experiment.** ESpice's `d2_plain`/`d2_twin` twins and the RC ladder: dead if the audit misses the ladder failure, or if located events differ from landed ones by more than the deck's tolerance. **Evidence:** measured here (toy) for the integrator counts, event location and defect; argued for (iv).

### B6. Time lanes on a chain-bound factor (supersedes A8; H2 only)

- **Idea.** A8's all-at-once window, restricted to the regime where it can win: an H2 card, a deck thick enough that its factor is chain-bound, a window of W = free-lane-count steps (55 to 263 by ESpice's model), linear or mildly nonlinear behaviour inside the window. Every pass is one batched complex refactor and solve on the existing chain plus a devices-by-time-samples residual kernel.
- **Numbers.** Table in A8: 7 to 57x for linear and mild windows, 0.4 to 1.8x when a device cuts off. Argued.
- **Where it breaks.** Switching circuits (most post-layout digital). Pivot sequences that differ between shifts. Memory: W complex value sets. H0 and H1: never.
- **Class.** Mode. **Kill experiment.** One 64-lane complex refactor of `sram_bsim4_10k` on an FP64-class card against one real lane; dead if the batch costs more than 4x one lane, or if Newton-GMRES on a recorded window of a real analog deck needs more than `W k / 4` passes.

### B7. Order for depth on H2 (ESpice's M6, now measured on the synthetic family)

Nested dissection gives both the least fill and the shortest chain here: depth 1,009 (COLAMD), 507 (minimum degree), **291** (nested dissection) at 40x40; 965 against **517** at 70x70; the thin cell block 147 against **56**. ESpice closed a level-structure dissection at 116x fill and listed a multilevel partitioner as the reopen condition; METIS meets it on this family. In a core that judges each combination against its own oracle, the ordering is a per-backend choice: fill on H0, depth on H2. **Evidence:** measured here (synthetic). **Class:** rounding or mode against a minimum-degree host.

### B8. Cancellation-free charge contract (new; all classes; accuracy, not speed)

- **Idea.** A device returns `dq`, the charge change since the committed state, built by the delta rules in **f64**; the integrator uses `dq` and never subtracts two charges.
- **Why.** Plain f64 leaves an error current `u |q| / h` (measured 1.1e-13 A for 0.3 uC at 1 ns; ESpice computes 0.11 `abstol` for 1 nC at 1 ps). The delta form leaves `u |dq| / h`: even its f32 version reached 2.8e-14 A at dv = 1 nV. It removes the one place where f64 has a digit to spare, and it is the precondition for any narrower charge path.
- **Cost.** The delta rules on the charge kernel only. **Class.** Rounding, strictly more accurate. **Needs.** An optional `dq_since_commit` declaration. **Evidence:** measured here (toy, the f32 form); the f64 form argued. **Kill experiment.** A deck with nanocoulomb charges at picosecond steps: dead if the published waveform does not move.

---

## C. Precision representations: what exists, what it guarantees, where it fits this workload

ESpice's `14-precision.md` was read first. Its verdicts on pairs of f16, pairs and triples of f32, f32 derivative lanes, f32 LTE and an f32 factor with refinement are taken as given and are not repeated; rows below say where this pass adds to or departs from them.

### C.1 Techniques

| Technique | What it guarantees | Kernel shape | Published result (source opened) | Measured here |
|---|---|---|---|---|
| **Ozaki scheme I**: slice both matrices into narrow integers, multiply slices, sum | Slice products are free of rounding; accuracy set by the number of slices and the precision of the final sum; reaches or exceeds FP64 with enough slices. Not the bits of any standard DGEMM | Dense GEMM on INT8 tensor cores with 32-bit accumulation (FP16 and FP8 carriers also) | About 6x at best over cuBLAS DGEMM and an FP16-based implementation on consumer cards; 4.33x on a ZGEMM-bound quantum-circuit simulation on an RTX 6000 Ada (Ootomo, Ozaki, Yokota, arXiv:2306.11975). With FP8 carriers 121 to 196 products are needed (Mukunoki, arXiv:2508.00441; one RTX 5060 Ti, no speed figure in the text). Shipped in cuBLAS since CUDA 13.0 Update 2 with automatic precision selection and a native fallback: up to 2.3x on GB200, up to 13x on an RTX PRO 6000 Blackwell (NVIDIA blog, Oct 2025) | 36 products (uniform), 55 (mesh front panel), 66 (2^40 range) to match native accuracy |
| **Ozaki scheme II**: residues modulo coprime moduli, Chinese remainder rebuild | Each modular product exact; error only from truncating inputs to K bits; DGEMM-level accuracy shown empirically, a full rounding analysis is listed by the authors as future work | Dense GEMM, INT8; one product per modulus instead of k(k+1)/2 | RTX 4090: about 16x over native at n = 8,192 (9.81 against 0.62 TFLOPS). GH200: 1.32x at n = 16,384, slower at n = 4,096 (arXiv:2504.08009). GH200: 1.4x and 43% better energy efficiency for DGEMM, 3.0x for SGEMM, large matrices only (Uchino, Ozaki, Imamura, arXiv:2508.03984). B200 with INT8: 1.3 to 3.5x at 16,384; FP8 carriers need about 2.5x more products (arXiv:2603.10634). Complex: 4.0 to 5.6x on B200, 1.7 to 2.4x on GH200, 22 to 30x on an RTX 5080, 0.8 to 1.1x on an MI300X (arXiv:2512.08321). cuBLAS 13.4: 3.9x on GB200, 5.5x on a Rubin-generation system, up to 23x on an RTX PRO 6000 Blackwell (NVIDIA blog, Nov 2026) | 15 to 16 products (uniform, mesh panel), 20 (2^40 range) |
| **Pairs and triples of f32** with FMA error-free transformations | Proven relative error 2u^2 to 9.8u^2 per operation: 44.7 to 47 bits; f32 exponent range (ESpice page 14 and its sources) | Elementwise | ESpice: 9 to 31 f32 operations per operation; BSIM4 value path 5.8 to 10.4x | 44.9 bits on a KCL row; 22.9x operations with a series `exp`; charge-difference error current 2.7 to 4.4e-12 A at 1 ns |
| **Delta against an f64 anchor** (round 1 A3) | Error `u_f` times the change since the anchor; no bound relative to the value | Elementwise | none found | 2.5e-17 A to 7.5e-12 A as the change grows 1e-9 to 1e-2 V; relative error of a charge difference 1.1 to 1.7e-7 |
| **Low-precision factor, f64 residual** (three-precision refinement, GMRES-IR) | Converges to working-precision backward error while `kappa u_f` is below 1: about 1e8 for f32 and 1e4 for f16 with plain refinement, further with GMRES (Carson and Higham, via ESpice) | Factorisation | ESpice: built, lost 2 to 32% on every deck on the CPU; published sparse gains reach 2x only on the largest problems | f32: 2 refinement steps to a backward error of 1e-12 on every matrix tried (kappa_1 from 1.5e3 to 2.2e15); GMRES-IR 2 to 4 iterations, except no convergence in residual at 2.2e15. f16: 9 to 22 refinement steps, GMRES-IR 7 to 13, at kappa_1 of 6e2 to 2e5 |
| **Adaptive-precision block-Jacobi** | Arithmetic stays f64; only the stored preconditioner blocks are half, single or double, so the solution is unaffected and only the iteration count can change | Preconditioner apply, memory-bound | Anzt, Dongarra, Flegar, Higham, Quintana-Ortí, CCPE 2019: abstract only, which gives a cost model and no speed figure | — |
| **Compressed-basis GMRES, FRSZ2** | Krylov basis stored compressed, arithmetic in f64; "little impact on convergence" is an observation, not a bound | Orthogonalisation, bandwidth-bound | Up to 50% faster than all-f64 GMRES on a V100 (Aliaga et al., arXiv:2009.12101, abstract). FRSZ2 decompresses at an H100's bandwidth rate; no speed figure in the abstract (Grützmacher et al., arXiv:2409.15468) | — |
| **FP8 and FP4 tensor formats** | Carriers only. FP8 can hold a slice; FP4 cannot (Mukunoki) | Dense GEMM | H100 lists FP8 tensor throughput equal to INT8's. cuBLAS also emulates SGEMM on BF16 tensor cores: up to 2.4 to 3x on GB200 | — |
| **Inexact lower levels in multilevel sampling** | The estimator stays accurate when coarse levels are computed loosely | Whole solves | Up to 3.5x fewer memory references (simulated) with a low-precision direct solver, 1.5x fewer flops with a loosely converged iterative one (Martínek, Carson, Scheichl, arXiv:2503.05533, abstract) | B4: precision as a level, argued |
| Error-bounded or lossless compression of factor values; bit-sliced elementwise arithmetic; residue arithmetic for anything but GEMM | — | — | **Not found or not opened: unverified.** ESpice prices exact f64 in the integer pipe at about 30 instructions per operation, which loses | — |

Three things follow from the table.

1. **"Narrow format, no loss of accuracy" exists for one kernel shape only: a large dense matrix product.** It works because a product of integers can be made exact and the Chinese remainder theorem recombines exact pieces. Nothing comparable exists for a transcendental function, a division or a sparse indexed update.
2. **It pays in proportion to tensor-core rate over FP64 rate.** That ratio is large on consumer cards (H1) and small on Hopper (H2): 16x to 30x published on the former, 1.3 to 1.4x on the latter. The owner's lead is therefore mostly an H1 lever and a Blackwell lever, not an H100 lever.
3. **Where a factor is only a preconditioner, plain f32 beats every emulation**: one product instead of 15 to 20, and no accuracy number, because the outer f64 residual is the test.

### C.2 Fit to each simulator kernel

| Kernel | Shape | What applies | What cannot |
|---|---|---|---|
| Device evaluation | elementwise, transcendental, forward-mode duals | H1 only: f32 derivative lanes on the confirming iteration (ESpice H2, no accuracy number, 1.09 to 1.45x on the kernel), delta-f32 or pairs as tolerance-class kernels. In an ensemble: f32 as an estimator level (B4) | Exact narrow evaluation. On H0 and H2 the budget is 2 narrow operations per f64 operation; the cheapest candidates cost 3 to 10 |
| Pull-style assembly | gather and segmented sum | Index compression (the bytes are indices). Values stay f64 | Any arithmetic trick: a slot sums a handful of terms |
| Sparse LU, column loop | indexed multiply-subtract, chain-bound | Nothing: narrow values save 4 of 12 bytes per pair on the CPU and 4 of 84 on the device (ESpice) | Exact-product schemes (not a dense product) |
| Supernodal panels, dense trailing block | dense GEMM, TRSM | Native f64 on H2; exact-product emulation on H1 and Blackwell when the front is 1k to 2k wide or more (B3); f32 when the factor is a preconditioner (B1) | Emulation on small fronts: published results are slower than native at n of 1k to 4k on datacenter cards |
| Triangular solves | chain of indexed updates | f32 storage halves the value bytes of a preconditioner factor; multi-right-hand-side form makes each loaded value feed W lanes (B2, B4) | Exact narrow schemes; depth is set by the ordering |
| GMRES basis | dense vectors | Compressed basis; small here, since B1 needs 4 to 8 vectors | — |
| Batched complex solves for AC, HB, ParaDiag | many small or medium factors | Lanes; f32 only inside a preconditioner (round 1 measured a complex64 ParaDiag preconditioner at no extra passes) | Complex product emulation: the blocks are far below the size where it pays |
| Dense Schur complement of a rail mesh | dense, m = all rail nodes | Do not form it: (2/3) m^3 is 2.2e10 at 40x40 against 1.2e7 for the nested-dissection factor | — |
| FFT | butterflies | f32 inside a preconditioner | No exact narrow form found |

### C.3 Verdict by hardware class

| | H0 | H1 | H2 |
|---|---|---|---|
| Exact-product dense fronts (B3) | no | **yes**, where fronts are wide; rate on a 4060 unverified | marginal on H100; yes on Blackwell |
| f32 mesh factor or V-cycle inside a preconditioner (B1) | yes (bytes) | **yes** | yes (bytes) |
| f32 factor of the whole Jacobian with refinement | closed (ESpice) | closed (ESpice: the kernel's verdict is "host") | no: FP64 is not what binds |
| Pairs of f32, delta-f32 for device values | no | tolerance class only; unproven | no |
| f32 lanes on the confirming iteration (ESpice H2) | no | yes, owner's call | no |
| f32 as an ensemble level (B4) | no gain | yes (argued) | no gain |
| f64 delta charges (B8) | yes, for accuracy | yes | yes |

---

## D. Lower bounds, and how far each stack is from them

A bound here is arithmetic that must be done, bytes that must move, or sequential depth that cannot be parallelised without paying extra arithmetic.

| Problem class | Bound | Incumbent | Best challenger | Distance |
|---|---|---|---|---|
| **Post-layout, per Newton iteration, work** | Any solver reads the matrix once: nnz(A) multiply-adds, 12 nnz(A) bytes. An optimal multilevel method is a small multiple of that | 651x nnz(A) under COLAMD; **232x (11k unknowns) to 455x (34k)** under nested dissection, growing like n^0.6 | B1: **8 to 9x** at an inner tolerance of 1e-6, **15 to 17x** at 1e-10 | B1's own structural floor is one preconditioner application per Krylov iteration, about 2.8x nnz(A), so two iterations are 5.6x: B1 is within 1.5 to 3x of its floor. The incumbent is 15 to 48x above B1 |
| **Post-layout, depth** | Elimination-tree critical path for a direct factor; levels times sweeps for multigrid | 1,009 columns (COLAMD), 291 to 517 (nested dissection) | B1: 670 to 1,200 with factor solves; a few hundred with a nested-dissection cell block and a V-cycle | **No challenger shortens the chain.** On H2, where one chain step costs 0.85 us, this is the binding term for a single run |
| **Pre-layout, per iteration** | One evaluation of every active instance: 11,382 flops for BSIM4, 4,231 for values only (ESpice) | H0: evaluation at 1.4x its floor after ESpice's planned levers. H2 (A100, ESpice-model): 0.8 to 1.6 ms per lane launch with today's kernel against 0.14 ms of arithmetic (6 to 11x), 0.16 ms with one thread per instance and lane; after that 87% of the wall is host | None. Precision cannot help: the FP64 terms are 2 to 144 us | The largest remaining factors are rules: two iterations per step and ngspice's grid (ESpice) |
| **Time** | `N_steps x k` dependent solves. `N_steps` is bounded below by the error estimate for the method's order, plus one landing per unpredicted event | Trapezoid with restart | B5: 1.5 to 2.6x fewer steps at equal accuracy, 0 extra solves per located event. B6: trades 6 to 640 batched passes for 72 to 1,157 sequential calls | Depth can be bought only with arithmetic. That purchase is nearly free on H2 in the chain-bound regime and nowhere else |
| **Ensembles, mean** | With a given control variate: one pass per sample, `Var(y_1 - y_lin)` | 977x the floor | B4: **1.68x** the floor; A5 alone 3.2x | The remaining lever is a better control variate (second-order adjoint), not a better solver |
| **Ensembles, per pass on H2** | FP64-bound: 2 flops per pair at the pipe rate | Own-factor lanes: L2-bound at about a quarter of the pipe (ESpice) | Shared factor: at the pipe once W is 5 or more (argued) | About 4x in rate, on top of the factor-to-solve ratio |
| **Noise at one instant** | One forward transient plus one linear sweep | Hundreds to thousands of noise lanes | A6: one forward and one backward sweep | Within 2x |
| **Mixed-signal events** | Zero solves to locate an event already bracketed by an accepted step | One rejection and one landing per event at best | B5: located on the interpolant, one evaluation to check | At the bound |

So "optimum" has a number in each class. Post-layout work is within a small factor of its floor with B1; post-layout *depth* is not addressed by anything in either round and is the open problem on H2. Ensembles are within 1.7x of the estimator's floor. Pre-layout is bounded by rules, not by software.

---

## E. Revised win table

| Problem class | H0: CPU | H1: FP64-poor GPU | H2: full-rate FP64 GPU |
|---|---|---|---|
| 1. Pre-layout, single circuit | **Incumbent** | **Incumbent on the host**; the card ties or loses below about 10k instances (ESpice-measured) | **Incumbent on the host**; evaluation alone on the card is 0.86 to 1.65x (ESpice-model). No precision lever exists |
| 1b. Pre-layout sweeps (the lane axis) | Incumbent lanes | Transient lanes win only past 2.7k to 4.8k points (ESpice-measured); f32 lanes on the confirming iteration | **Transient lanes**: 3.1 to 4.1x at 8,192 points, about 5x with one thread per instance and lane (ESpice-model). OP, AC, PSS, HB lanes still lose (0.27 to 0.40x) because the host binds, not FP64 |
| 2. Post-layout, single run | **B1** mesh-once torn Krylov: 15 to 48x fewer multiply-adds than nested-dissection direct (measured, synthetic). Runner-up: nested-dissection supernodal direct, 2.6 to 3.1x under COLAMD | **B1** with the mesh factor or V-cycle in f32 on the card, cells on the host. Exact fallback: B3 if fronts are wide | **Nested-dissection direct on the card** (ESpice-model 1.5 to 4.5x) or B1: equal depth, so no clear single-run winner. B1 moves 15 to 48x fewer bytes |
| 2b. Post-layout corners and mismatch | B1 per lane | B1 per lane on the host | **B2**: one shared mesh factor, thin per-lane cells (argued, 46x less per-lane work) |
| 3. Widely separated time scales | **Incumbent** (envelope, HB, shooting); A10 multirate once its oracle passes | Incumbent | Incumbent; A11 argued 3 to 5x at 64 slow nodes |
| 4. Mixed-signal | **B5**: TR-BDF2 when a step costs more than its solves (digital share), trapezoid otherwise; events on the dense output; defect audit | same (host-bound) | same (host-bound) |
| 5. Ensembles | **B4**: 580x fewer passes for the mean, 82x for the second moment, no refactors (measured, toy); 4 to 8x per sample on a thick deck (argued) | B4 with level 1 in f32 (argued) | **B4**: the workload that fills the card; 27x per sample over own-factor lanes (model) before the estimator's gain |
| 6a. Noise at an instant | **A6** | A6 | A6; K outputs as K backward lanes |
| 6b. Stationary noise | **Incumbent** AC sweep | Incumbent on the host | Incumbent; frequency lanes need ESpice's lane groups before they pay |
| 6c. Very large grids alone | B1's mesh solver (factor once, or V-cycles) | f32 V-cycles on the card | the same in f32 or f64; bandwidth-bound |
| 6d. Parallel-in-time | nothing | nothing | **B6, conditional**: 7 to 57x (model) for linear or mildly nonlinear windows of a chain-bound deck; loses on switching circuits |

Round-1 verdicts that changed: A1's ratio halved; A2 dead in its stated form; A8 from "loses" to a conditional H2 win; A9 from "wins mixed-signal" to "wins steps, not solves"; A4 from an add-on to the kernel that fills an H2 card; A3 confirmed H1-only.

---

## F. Architecture hooks: changes and additions to round 1's list

1. **Factor cache key (changes hook 4).** Preconditioner factors of constant blocks are keyed by topology only, optionally by a coarse ladder of step sizes; exact factors keep (topology, rung, block). A factor carries its own precision and a role tag.
2. **Precision roles (extends hook 7).** Add *preconditioner* (f32 or f16 allowed with no accuracy number, because the outer f64 residual is the acceptance test) and *estimator level* (a level of B4 may be f32). *Answer* quantities stay f64.
3. **Factor ownership per block (refines hook 5).** A block is shared by all lanes (the mesh) or owned per lane (the cells). The multi-right-hand-side solve is lane-major so that one loaded factor value feeds W lanes.
4. **Ordering is a planner choice per backend and per block**, with three objectives: fill, depth, front width. Problem features gain F, nnz(L+U), critical-path depth, widest front and the share of F in fronts above a width threshold.
5. **Dense-front kernel interface** with native-f64, f32 and exact-product implementations, selected from the machine file. The machine file gains: INT8 and FP16 tensor-core rates, the latency of one dependent chain step, and the free-lane count of a batched factor.
6. **Estimator layer (extends hook 14).** Levels are first class: iteration budget, precision, fidelity. It needs a pilot to estimate `V_l` and `C_l`, a per-lane iteration budget mask, a telescoping combiner, and the switch-off rules of B4.
7. **Integrator contract (extends hook 10).** Every accepted step exposes a dense-output object built from its stage points. A defect kernel (the residual kernel evaluated at an interpolated state and slope) feeds an audit value in the result.
8. **Event triple (extends hook 8g).** The zero-crossing function must be evaluable at an interpolated, uncommitted state, so that an event is located on the dense output and checked by one evaluation.
9. **Step-policy rule in the planner.** Integrator chosen from the digital share and the measured per-step overhead against the cost of a Newton iteration.
10. **Device contract addition.** Optional `dq_since_commit` in f64 (B8).
11. **Window residual API (extends hook 13).** The lane count of a time window is bounded by the machine file's free-lane model; a lane whose pivot test fails leaves the batch.
12. **Condition and growth estimate in the linear-operator contract**, as the trigger for the iterative-to-direct fallback (ESpice's H3 census turned into an interface).

---

## G. Experiments

All under `experiments2/`, run with `python3 -I <file>`. `rails.py` is round 1's generator copied verbatim; `shared.py` is round 1's shared example; `x1b_fgmres.py` is a flexible GMRES shared by the scripts.

| Script | What it measures | Key numbers | Run time |
|---|---|---|---|
| `x1_orderings.py` | Fill, flops, depth and wide-column share of the full matrix, the cell block and the rail block under COLAMD, minimum degree and METIS nested dissection; A1 restated against the best order | Full F at 40x40: 3.47e7 / 1.34e7 / 1.22e7. A1 advantage 28.0x and 15.2x (40x40), 15.8x and 11.8x (dense coupling), 48.4x and 26.3x (70x70). Depth 1,009 / 507 / 291. Share of F in columns 256 or wider: 0 to 19% | 12 s |
| `x1b_mesh_solvers.py` | What can replace the exact rail solve; step-size sensitivity of the rail factor; the weighted ladder pair | f32 factor: 4 outer iterations, same as exact. Jacobi-PCG: 45 to 68 inner iterations. One and two V-cycles: 8 and 5 outer iterations. Rail factor 1.41x, 2x, 4x off in step size: 4, 5, 5 | 2 s |
| `x2_precision_eval.py` | f64, f32, pairs of f32 and delta-f32 on the shared example's KCL rows and charge difference | Bits 51.6 / 20.0 / 44.9 / 26.3. Charge error current at 1 ns: 1.1e-13 A (f64), 2.7 to 4.4e-12 A (pair), 4.3e-8 to 2.8e-14 A (delta, shrinking with dv) | 1 s |
| `x3a_ozaki.py` | Narrow integer products needed to emulate an f64 GEMM at native accuracy, both schemes, exact rational reference | 36 / 66 / 55 products by slicing; 15 / 20 / 16 by residues (uniform / 2^40 range / mesh panel) | 2 s |
| `x3b_ir.py` | f32 sparse factor and f16 dense factor with an f64 residual: refinement steps to a backward error of 1e-12, GMRES-IR iterations | f32: 2 steps on every matrix, GMRES-IR 2 to 4 (fails in residual at kappa_1 = 2.2e15). f16: 9 to 22 steps, GMRES-IR 7 to 13 | 14 s |
| `x4_mlmc_h2.py` | Iteration-level multilevel Monte Carlo on round 1's ensemble; then model arithmetic for H0 and H2 with ESpice constants, and the ParaDiag re-cost | Passes x eps^2: 1.03e-2 plain, 3.36e-5 control variate, 1.77e-5 multilevel (580x). 1.30 passes per lane against 4.32. The re-cost part is argued, not measured | 1 s |
| `x5_step_machine.py` | Trapezoid with restart, TR-BDF2, and a starter-only hybrid at matched accuracy on a 52-edge pulse; defect of the dense output; event location | Settled regime: 2.0 to 2.6x fewer steps, 0.99 to 1.19x in iterations. Analog-active: 1.5 to 1.75x fewer steps, 0.70 to 0.81x in iterations. Hybrid: 0.92 to 1.23x. Events 51 of 51, located to 1.3 to 5.1% of a step | 19 s; the 2 ms variant (`x5_step_machine.py 2e-3 1e-2,1e-3,1e-4 1e-6`) took 23 s |

Limits. Counts, not time. One 4-unknown circuit with static transistor models; one synthetic matrix family with linearised cells and two disjoint, conductance-dominated supply meshes with a pad every eighth node. SuperLU with diagonal pivoting stands in for KLU; METIS for a production ordering. The f16 factor was run only on 449- and 512-unknown instances. The exact-product test uses 48x48 matrices, and its "mesh panel" is 91% zeros with a dynamic range of only 2^8, so it is a weak stand-in for a real front. In `x5` Newton is converged to 1e-10, which inflates iterations per solve to about 4.5 in every method; the step controllers are simple, with 15 to 30% rejections. The H0 flop model in `x4` is about 3x more optimistic than ESpice's measured 34 ms per iteration. No GPU, no production compact model, no extracted netlist.

---

## H. Sources

**Opened in this session**

- NVIDIA H100 product page (specification table). https://www.nvidia.com/en-us/data-center/h100/
- Ootomo, Ozaki, Yokota, "DGEMM on Integer Matrix Multiplication Unit", arXiv:2306.11975v4 (first half of the HTML). https://arxiv.org/abs/2306.11975
- Ozaki, Uchino, Imamura, "Ozaki Scheme II: A GEMM-oriented emulation of floating-point matrix multiplication using an integer modular technique", arXiv:2504.08009v1. https://arxiv.org/abs/2504.08009
- Uchino, Ozaki, Imamura, "High-Performance and Power-Efficient Emulation of Matrix Multiplication using INT8 Matrix Engines", arXiv:2508.03984v2 (first half). https://arxiv.org/abs/2508.03984
- Mukunoki, "DGEMM without FP64 Arithmetic: using FP64 Emulation and FP8 Tensor Cores with Ozaki Scheme", arXiv:2508.00441v1. https://arxiv.org/abs/2508.00441
- Uchino, Ozaki, Imamura, "Double-Precision Matrix Multiplication Emulation via Ozaki-II Scheme with FP8 Quantization", arXiv:2603.10634v1. https://arxiv.org/abs/2603.10634
- Uchino, Ma, Imamura, Ozaki, Gutsche, "Emulation of Complex Matrix Multiplication based on the Chinese Remainder Theorem", arXiv:2512.08321. https://arxiv.org/abs/2512.08321
- NVIDIA developer blog, "Unlocking Tensor Core Performance with Floating Point Emulation in cuBLAS" (Oct 2025). https://developer.nvidia.com/blog/unlocking-tensor-core-performance-with-floating-point-emulation-in-cublas/
- NVIDIA developer blog, "Faster Scientific Simulations with New FP64 Algorithms in NVIDIA cuBLAS" (Nov 2026). https://developer.nvidia.com/blog/faster-scientific-simulations-with-new-fp64-algorithms-in-nvidia-cublas/
- Grützmacher, Underwood, Di, Cappello, Anzt, "FRSZ2 for In-Register Block Compression Inside GMRES on GPUs", arXiv:2409.15468 (abstract). https://arxiv.org/abs/2409.15468
- Aliaga, Anzt, Grützmacher, Quintana-Ortí, Tomás, "Compressed Basis GMRES on High Performance GPUs", arXiv:2009.12101 (abstract). https://arxiv.org/abs/2009.12101
- Anzt, Dongarra, Flegar, Higham, Quintana-Ortí, "Adaptive precision in block-Jacobi preconditioning for iterative sparse linear system solvers", CCPE 31(6), 2019 (abstract page). https://icl.utk.edu/node/1319
- Martínek, Carson, Scheichl, "Exploiting Inexact Computations in Multilevel Monte Carlo and Other Sampling Methods", arXiv:2503.05533 (abstract). https://arxiv.org/abs/2503.05533
- Local: the ESpice research tree, the circuit-sim-by-hand collection, round 1's report and scripts.

**Seen as a title or link only, not read**

- Uchino, "Performance enhancement of the Ozaki scheme on integer matrix multiplication unit", arXiv:2409.13313.
- "Mixed-precision numerics in scientific applications: survey and perspectives", arXiv:2412.19322.
- CUDA Toolkit release notes 13.0 to 13.4 (the cuBLAS emulation API names were taken from the blogs, not from the documentation).
- A parallel-in-time circuit paper at Springer (s00034-024-02780-5): the fetch failed. Benk, Denk, Waldherr 2017 (s13362-017-0042-z) appeared in the same search and was not opened.

**Not verified**

- INT8 or FP16 tensor-core throughput of an RTX 4060 Laptop, and therefore any B3 speed-up on the reference H1 machine. The published consumer-card numbers are for an RTX 4090, 5060 Ti, 5080 and RTX PRO 6000.
- That the GH200's GPU behaves as an H100 for this purpose; no H100 or A100 measurement of DGEMM emulation was found (both appear only in a specification table of the scheme II paper).
- Whether the H100's "with sparsity" footnote halves the dense tensor-core rates.
- The H100's L2 bandwidth, used by scaling ESpice's A100 model by the FP64 ratio.
- Any parallel-in-time result for nonlinear circuits; every B6 number is ESpice's model combined with round 1's toy pass counts.
- Novelty of B1's combination, B3 inside a sparse circuit factor, B4's iteration-indexed levels, B5's defect audit for circuits (defect control for ODE solvers is an established idea that was not looked up), and B8.
- Power-grid multigrid literature, the W-matrix literature, and error-bounded compressors (zfp, fpzip): not searched.
- Li and Shi (DATE 2005) and the Carson and Higham results are quoted through ESpice's pages, not re-opened.
