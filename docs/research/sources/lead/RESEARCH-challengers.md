# Challengers to the incumbent simulator core

Research pass of 2026-12-19. Scope: techniques (formulations), solvers and analyses that could beat the incumbent on at least one problem class, including ideas invented here.

**Incumbent:** charge/flux MNA + damped Newton with junction limiting + KLU-style sparse LU + trapezoidal/Gear-2 with LTE control; AC/noise/sensitivity on the same G, C; HB or shooting for PSS; batched device kernels.

**Inputs read:** `circuit-sim-by-hand/` (README, shared example, complexity, parts of A03, A11, A12, A13, F12) and the ESpice performance research (`docs/perf_research/07-prior-work.md`, `README.md`, `14-precision.md`, parts of `09`, `18`; `TODO.md` Part B; `dev/research/per-step-speed.md`, `multirate.md`, `matex-nonlinear.md`, headings of the rest). Nothing in either tree was executed.

**Experiments:** six Python scripts in `experiments/`, each under 8 s on 2 CPU cores, no GPU. They measure iteration counts, sample counts, fill and multiply-add counts, and accuracy. **No wall time and no GPU number was measured.** Every speed statement below is a count or an argument, and says which.

## How to read each candidate

- **Evidence label:** *measured* (by the scripts here, on the shared 4-unknown example or on a synthetic matrix), *published* (a source opened in this session), *ESpice-measured* (a number from the ESpice research tree), *argued*.
- **Class** follows ESpice's four: *exact*, *rounding*, *tolerance*, *mode*. A *mode* changes the published iterate, the acceptance test or the time grid, so it needs its own oracle. Two more are used here for things that are not levers on one run: *analysis* (a new analysis with its own oracle) and *estimator* (changes which runs are made and how they are combined, not any run).
- **ESpice prior verdict** quotes the closed-ideas table and says why the candidate is, or is not, a different form.

Platform facts used throughout (from the ESpice tree): the RTX 4060 Laptop has about a third of the host P-cores' FP64 rate; one GPU thread runs one instance about 120x slower than a CPU core; device evaluation has about 40 us fixed cost; a device LU call has 1.3 to 1.5 ms fixed cost and wins only on thick factors (F/n above about 500); bypass hits range from 3% (BSIM4 post-layout) to 85% (CMOS chain); the multirate fast set is 0.005 to 2.9% of rows; the host LU is at least 50 to 76% of wall on thick post-layout decks; refactor flops over nnz(L+U) is 0.66 to 1.4 on every (thin) deck ESpice measured.

---

## A. Candidates

### A1. Rail-torn block-triangular Krylov (RTK)

- **Kind:** hybrid solver. **Status:** invented here as a Krylov preconditioner; a relaxation form is patented (see prior art).
- **Idea.** Post-layout matrices are thick because large linear meshes (supply, ground, substrate, clock mesh) touch every cell. Split the unknowns at netlist-compile time into `G` (nodes of large purely linear meshes) and `L` (everything else). With `A = [[A_LL, A_LG],[A_GL, A_GG]]`:
  1. Per Newton iteration, refactor only `A_LL` (thin once the meshes are removed).
  2. Factor `P_GG` = the mesh block *without device stamps* = `G_mesh + alpha*C_mesh`. It is constant for a given step-size rung, symmetric positive definite for an RC mesh, and is factored once per rung.
  3. Solve `A dx = -F` with GMRES on the exact `A`, right-preconditioned by `M = [[A_LL, 0],[A_GL, P_GG]]`: one `A_LL` solve, one sparse product, one `P_GG` solve per iteration.
  4. Fall back to the full direct factor when GMRES stagnates or the preconditioned vector grows (see "breaks").
- **Why it wins (post-layout, linear-solve bound).** The coupling through a healthy rail is weak: the Gauss-Seidel coupling matrix `P_GG^-1 A_GL A_LL^-1 A_LG` has spectral radius about the IR-drop fraction. Measured on a synthetic deck (`e4_rails.py`, `e5_limiter.py`; 1,600 to 4,900 linearised inverter cells on two supply meshes, RC ladders between stages, coupling caps):

  | Case | Full LU F/n | F/nnz(L+U) | L-block F/n | coupling rho | GMRES its (1e-6 / 1e-10) | Multiply-adds vs full refactor+solve |
  |---|---|---|---|---|---|---|
  | 40x40, coupling caps on 30% of neighbours | 3,099 | 50.7 | 16 | 0.006 | 2 / 4 | 56.8x / 31.6x fewer |
  | 40x40, no coupling caps | 2,594 | 48.3 | 1 | 0.006 | 2 / 4 | 67.9x / 34.3x |
  | 40x40, rails 10x weaker, pads sparser | 3,099 | 50.7 | 16 | 0.065 | 3 / 6 | 40.6x / 21.9x |
  | 40x40, rails 100x weaker | 3,099 | 50.7 | 16 | 0.125 | 4 / 7 | 31.6x / 19.0x |
  | 40x40, half the cells in the high-gain region | 3,212 | 51.7 | 18 | 0.007 | 3 / 4 | 41.1x / 32.1x |
  | 40x40, coupling caps on every neighbour pair | 5,071 | 57.1 | 429 | 0.006 | 2 / 4 | 13.8x / 11.7x |
  | 40x40, step 100x larger | 3,211 | 51.7 | 17 | 0.007 | 2 / 4 | 58.1x / 32.5x |
  | 70x70 | 6,706 | 83.5 | 21 | 0.004 | 2 / 4 | 99.3x / 55.7x |

  Cost model: `F_L + g*(nnz(LU_L) + nnz(LU_G) + nnz(A))` against `F_full + nnz(LU_full)`; the rail factor (2.1e6 to 1.6e7 multiply-adds, 16 to 31 times the L factor) is paid once per rung and is not in the per-iteration figure. Block-Jacobi instead of block-triangular needs 6 to 15 iterations.
- **Where it loses or breaks.**
  - Thin decks: there is nothing to tear; ESpice measured refactor/solve at 0.66 to 1.4 there, so any Krylov wrapper loses.
  - A long cascade with every stage in its high-gain region makes `A_LL^-1` astronomically large. Measured: with all 1,600 cascaded cells in saturation GMRES ended with a true relative residual of 3.4e3, while direct LU of the full matrix gave 6.0e-8 (with |x| up to 7e11). A fallback is mandatory.
  - If the thick part is not a mesh (dense coupling between signal nets), the L block thickens (F/n 429 in the dense-coupling row) and the gain shrinks.
  - The numbers are fill counts from SuperLU with COLAMD on a synthetic structure. KLU with AMD on a real extracted netlist will differ.
- **Needs from the core.** R10 (partition metadata), R9 (operator interface). A linear/nonlinear split of matrix values (constant-per-rung plane, per-iteration device plane). A factor cache keyed by (topology epoch, rung, block). A direct-solve fallback. A rule for the GMRES tolerance: run to about 1e-10 (4 to 7 iterations measured) so that no new accuracy number is exposed.
- **Class:** *tolerance* at a loose inner tolerance; close to *rounding* at 1e-10 or tighter. The time grid is untouched.
- **ESpice prior verdict.** None for this form. Related closed rows: partial refactor (redo reach holds 99.2 to 99.4% of flops; re-opens for "a deck whose changed columns do not reach the supply tail", which this constructs by tearing the tail out); BTF (every post-layout deck is one SCC; tearing the meshes is what breaks the SCC); stale-LU GMRES (net loss at refactor/solve 0.66 to 1.4; pays above about 2g+4, and the synthetic thick structure here sits at 48 to 84).
- **Closest prior art.** US 7,555,416 B2 (Cheng and Zhu, UC San Diego, priority 2005), read on Google Patents: linear networks (power, ground, clock, interconnect) solved by algebraic multigrid, nonlinear cells by LU, coupled by Norton equivalents and iterated to interface agreement under a contraction condition. RTK differs by using the split as a preconditioner for GMRES on the exact Jacobian (no contraction condition), and by tearing only meshes. BBD with block bypass (Benk, Denk, Waldherr 2017) is in ESpice's published table, abstract only.
- **Kill experiment.** On one extracted netlist of 1e5 to 1e6 nodes (or `logic_bsim4_10k`): mark nodes reachable through resistors from a supply pin without crossing a device as `G`; print F and nnz(L+U) for the full matrix and for `A_LL` under the production ordering, and GMRES iterations to 1e-10 over a transient's matrices. Dead if `F_LL/F_full > 0.3` or median g > 15.
- **Evidence:** measured (synthetic matrix, counts only).

### A2. Rail block on the GPU in f32: SpMV-only PCG inside f64 flexible GMRES

- **Kind:** hybrid solver, an extension of A1. **Status:** invented here as a combination.
- **Idea.** In A1 the `P_GG` solve is a third to 60% of the per-iteration multiply-adds, and for meshes of 1e6 nodes or more a direct factor fills. `P_GG` is symmetric positive definite, constant per rung, and only ever applied inside a preconditioner. So solve it loosely (1e-3 to 1e-4) by conjugate gradients with a Jacobi, Chebyshev or aggregation-multigrid preconditioner, in f32, on the GPU, and make the outer solver flexible GMRES in f64 on the host. Every kernel is a sparse product, an axpy or a dot: `gather` + `map` + `reduce`, no triangular solve, no level schedule, no FP64.
- **Why it wins.** It is the one place where a consumer card's f32 rate applies to single-circuit post-layout work without touching any published number: the f64 outer residual sets the answer; the f32 inner solve only changes how many outer iterations are needed. For a pure RC mesh the rung mismatch is provably benign: for `G, C` positive semidefinite, the eigenvalues of `(G + a'C)^-1 (G + aC)` lie between `min(1, a/a')` and `max(1, a/a')`, so one stored preconditioner serves neighbouring rungs.
- **Where it loses.** Small meshes (kernel launches and bus traffic exceed a host triangular solve). Meshes with inductance (not SPD). An inner tolerance that is too loose inflates outer iterations.
- **Needs.** Everything in A1, plus precision as a kernel type parameter, a resident copy of the mesh matrix on the device, and FGMRES.
- **Class:** *tolerance* (same remark as A1).
- **ESpice prior verdict.** f32 host refactor with GMRES-IR: deleted, lost 2 to 32% on every deck. f32 factor on the GPU: closed, the kernel's verdict is "host". This is a different form: no factorisation in f32, only an SPD block, only inside a preconditioner. It does not meet any stated re-open condition; it is argued as new.
- **Closest prior art.** Algebraic-multigrid PCG for power grids (in the patent above). CUTh-Solver (arXiv:2606.17850, abstract read): a GPU PCG with mixed precision for SPD thermal systems, reporting up to 25.8x over GPU COMSOL 6.4 and over 3x over AmgX, cuSPARSE and cuDSS. That is thermal, not circuits, and its baseline is other GPU solvers.
- **Kill experiment.** Host-only first: replace the `P_GG` direct solve in `e4_rails.py` by f32 PCG at 1e-3 and count outer FGMRES iterations and inner products. Dead if outer iterations more than double or inner products exceed about 30 per outer iteration.
- **Evidence:** argued.

### A3. Delta-anchored device contract (delta-MNA)

- **Kind:** technique (formulation and device contract). **Status:** invented here.
- **Idea.** Keep an f64 *anchor* per instance (the last accepted point: terminal voltages, the model's exponential and charge intermediates, and the residual contribution). Evaluate only *differences from the anchor* in f32:
  - `df = f(x_a + d) - f(x_a)` and `dq = q(x_a + d) - q(x_a)`, with rules a compiler can apply mechanically: `d(a+b) = da + db`; `d(ab) = a db + b da + da db`; `d(exp a) = exp(a) expm1(da)`; `d(log a) = log1p(da/a)`; `d(a/b) = (da - (a/b) db)/(b + db)`; `d(sqrt a) = da/(sqrt(a+da) + sqrt(a))`.
  - Residual: `F = F_a (f64) + df + dq/h`. With the anchor at the previous time point, the backward-Euler charge term *is* `dq`: the subtraction `q_n+1 - q_n` that destroys f32 never happens.
  - Branch-voltage differences are formed in f64 before the cast (a handful of f64 subtractions per instance). Linear elements stay an f64 sparse product.
  - On acceptance the anchor is advanced in f64 by accumulation; every K steps it is recomputed in f64 to bound drift.
- **Why it wins (FP64-poor GPUs only).** It attacks the quantities ESpice's precision page says must be f64 (`F`, `q`, the charge history) by never forming them in f32. Measured on the shared example (`e2_delta_f32.py`, 2,000 backward-Euler steps of a 10 kHz, 0.2 V tone, f64 Jacobian in every variant):

  | h | Variant | max error in vo | Relative error of the third charge difference (the LTE estimator) | Anchor residual drift |
  |---|---|---|---|---|
  | 100 ns | f64 at SPICE tolerances | 1.4e-7 V | 7.5e-8 | n/a |
  | 100 ns | all values in f32 | 6.6e-6 V | 1.0 | n/a |
  | 100 ns | delta f32, f64 branch dv, f64 anchor every 64 steps | 1.3e-7 V | 1.6e-3 | 3.8e-10 A |
  | 10 ns | f64 | 1.2e-6 V | 4.6e-6 | n/a |
  | 10 ns | all values in f32 | 5.2e-6 V | 8.6e2 | n/a |
  | 10 ns | delta f32, as above | 1.2e-6 V | 3.3e-2 | 1.9e-11 A |
  | 1 ns | f64 | 1.0e-11 V | 2.1e-3 | n/a |
  | 1 ns | all values in f32 | 1.0e-9 V | 5.6e5 | n/a |
  | 1 ns | delta f32, as above | 9.2e-12 V | 3.6e-2 | 3.9e-13 A |

  Newton iteration counts were identical in all variants. At 1 ns the error in vd was 2.8e-10 V for the delta form, 8e-13 V for f64 and 5.9e-7 V for plain f32. Without the f64 branch-voltage step the drift is 10 to 80 times larger (4.4e-9 A at 100 ns), because `d(vd) - d(ve)` cancels in f32.
- **Cost (argued).** About 3 to 5 f32 operations per original operation (delta rules plus the f32 anchor intermediates), against ESpice's hand count of 6 to 10 for pairs of f32 (25k to 44k against 4,231 for BSIM4's value path). ESpice also found the 4060 lane kernel stops being FP64-bound once the instruction chain grows, so the expected kernel gain is modest until that chain is shortened (their G8). On a full-rate card or the CPU it loses outright.
- **Where it breaks.** Error is `u_f` times the change since the anchor, divided by the node conductance: a high-impedance node that swings its full current between anchors gets about the same error as plain f32. Model branches that change region between anchor and evaluation need both sides or an f64 fallback (not exercised: the test MOSFET stays in saturation). Multiplicative accumulation in exponentials drifts like `u_f * sqrt(steps)`; the periodic f64 anchor bounds it. Published linearisations (AC, noise) must still be f64.
- **Needs.** A second generated kernel per model, `eval_delta(anchor_state, dv) -> (df, dq)`; per-instance anchor arrays in f64; f64 branch-voltage formation; precision as a type parameter; an anchor cadence. R1.
- **Class:** *tolerance*. It also separates CPU and GPU bits.
- **ESpice prior verdict.** Pairs of f32: closed (6 to 8 bits short, 6 to 10x operations). f32 Jacobian planes: open P2, lost two decks. `-Dgpu-jac-f32`: failed four decks. This form is different in kind (values are never f32; differences are) and has no row. It inherits the page's warning that an error inside the Newton tolerance is amplified by `C/dt` at the next step: that amplification was not tested here.
- **Closest prior art.** Double-single and compensated arithmetic (ESpice's precision page); incremental formulations in nonlinear finite elements. Nothing circuit-specific was found; not searched exhaustively. **Unverified as new.**
- **Kill experiment.** Host-only: generate the delta kernel for one production model (bsim4va) and replay recorded terminal trajectories from three corpus decks; compare `F_a + df` against f64 `F` per step, in units of `abstol`, with K = 64. Dead if any deck exceeds its own Newton current tolerance or if the generated kernel exceeds 5x the f32 value-path operation count.
- **Evidence:** measured for accuracy on a toy; argued for speed.

### A4. Shared-factor ensemble Newton

- **Kind:** hybrid solver for ensembles. **Status:** new hybrid (chord Newton plus embedded-ensemble ideas).
- **Idea.** For a Monte Carlo or mismatch ensemble of M lanes around a nominal: factor the *nominal* Jacobian once per Newton stage (f64, host), and iterate every lane with it: `x_i <- x_i - J_nom^-1 F(x_i; p_i)`. The first iteration from the nominal solution equals the first-order sensitivity prediction. Each iteration is a residual-only device kernel over devices x lanes plus one multi-right-hand-side triangular solve: one pass over the factor values updates all lanes. Acceptance must be rate-aware (estimate the contraction rho from successive updates and require `rho/(1-rho) * |dx| < tol`), or confirmed by one residual check.
- **Why it wins.** Memory falls from `M * z_LU` to `z_LU + M*N`, which is the limit the research folder names for GPU ensembles. On the CPU the factor stream is read once for W lanes, unlike LaneLu(8), where each lane carried its own factor. On thick factors (refactor/solve about 50 on the synthetic structure of A1) per-lane Newton costs about `3.1 * 51` solve-equivalents and this costs about 5.1.
- **Measured** (`e1_noise_mc.py`, 20,000 lanes, DC of the shared example, sigma: Vth 10 mV, K 2%, beta 10%, resistors 1%):

  | Solver | Tolerance | Iterations mean / max | Error in vo at acceptance, median / max |
  |---|---|---|---|
  | per-lane Newton | SPICE (1e-3, 1 uV) | 2.00 / 2 | 9.3e-11 / 5.7e-6 V |
  | shared nominal factor | SPICE | 2.01 / 3 | 2.2e-6 / 3.8e-4 V |
  | per-lane Newton | tight (1e-9) | 3.09 / 4 | 0 / 8.9e-16 V |
  | shared nominal factor | tight | 5.14 / 7 | 3.9e-12 / 5.1e-10 V |

  So the plain delta test under a linear rate accepts points up to 65 times further from the root than Newton's; with a proper test it needs about 1.7 times the iterations, each without a Jacobian or a factorisation.
- **Where it loses.** Thin circuits (factor about as cheap as a solve): more iterations, no saving. Corners or large perturbations (rate near 1 or divergence): fall back to per-lane factors for those lanes. Lanes that change region or switching instant relative to the nominal in transient.
- **Needs.** Factor ownership as a property (shared or per-lane); a multi-RHS solve; a residual-only device kernel (ESpice's C10); per-lane masks and a per-lane rate estimate; parameter lanes.
- **Class:** *mode* (iterates and acceptance differ).
- **ESpice prior verdict.** Chord Newton for one circuit: retired (iterations +22 to 80%, 0.55 to 0.97x cost on factor-heavy decks, 1.06 to 1.54x on always-active ones, nine oracle failures from the published-iterate rule). LaneLu(8): closed (wall 3 to 7%). OP/DC lanes on the 4060: do not pay. This form shares one factor across lanes, which none of those did; in the new core it is a planner-selectable mode with its own oracle. It does not answer the rejection of the held-factor confirm: the answer here is the rate-aware test.
- **Closest prior art.** Xyce embedded sampling (cited in the research folder; not re-read). Simplified Newton.
- **Kill experiment.** A 1k-instance post-layout deck, 256 mismatch lanes, DC and a short transient: count iterations and lanes that fall back; compare multiply-adds with per-lane refactor. Dead if more than 10% of lanes fall back or the mean iteration ratio exceeds 3.
- **Evidence:** measured (toy, DC only).

### A5. Adjoint control-variate Monte Carlo with linear-model importance sampling

- **Kind:** analysis (estimator layered on `mc`, `sens`/`dcmatch`). **Status:** new combination for this core; control variates for circuit yield are old.
- **Idea.** One adjoint solve gives `s = dy/dp` for every parameter. Use the linear model `y_lin = y0 + s.dp` three ways:
  1. Mean: `E[y] ~ y0 + mean(y_i - y_lin,i)` (the mean of `y_lin` is exact).
  2. Variance: `Var[y] = s' Sigma s (exact) + Var(e) + 2 Cov(y_lin, e)` with `e = y - y_lin` sampled.
  3. Tails: sample from the nominal distribution shifted to the linear model's most probable failure point, `mu = Sigma s (y_spec - y0)/(s' Sigma s)`, and weight each sample by the density ratio.
- **Why it wins (ensembles).** It cuts the number of runs, which multiplies with any speed-up per run. Measured (`e1_noise_mc.py`, same ensemble as A4): correlation of `y` with `y_lin` 0.9984; residual standard deviation 2.93 mV against 51.7 mV. Samples needed for the same standard error: **313x fewer for the mean, 110x fewer for sigma, about 120x fewer for a 3-sigma tail probability** (500 importance samples gave 2.24e-3 +- 1.9e-4; plain Monte Carlo over 20,000 gave 2.45e-3).
- **Where it loses.** Outputs that are not smooth in the parameters (a comparator decision, a bistable, a failing lane); many competing failure regions; strongly nonlinear responses (gain falls as `1 - rho^2` rises). It is unbiased regardless, so the loss is efficiency, never correctness.
- **Needs.** R5; parameter-derivative kernels `df/dp`, `dq/dp` from VerA; for transient or PSS measures, an adjoint of that analysis (A6's machinery); an estimator layer above the analysis DAG (sample generator, weights, combiner).
- **Class:** *estimator*. Each run is unchanged.
- **ESpice prior verdict.** None found (searched the tree for "control variate", "importance sampl").
- **Closest prior art.** Hocevar, Lightner and Trick, "A study of variance reduction techniques for estimating circuit yields", IEEE TCAD 1983, and "Efficient tolerance analysis using control variates": **titles seen in search results only, not read.** Kim, Jones and Horowitz on non-Monte-Carlo mismatch: the repository blocked the fetch; **unverified**.
- **Kill experiment.** An op-amp offset and a ring-oscillator frequency with BSIM4 mismatch, 2,000 runs: report `Var(y)/Var(e)`. Dead as a default if under 5 on both.
- **Evidence:** measured (toy, DC, 6 parameters).

### A6. Adjoint sampled-noise analysis

- **Kind:** analysis. **Status:** invented here as a combination (backward adjoint over a stored transient, used for noise at one instant).
- **Idea.** For the noise variance of one output at one observation time T on an arbitrary large-signal trajectory (comparator decision, sample-and-hold, a jittered edge):
  1. Run the transient once, storing `G_n`, `C_n` and the bias-dependent source densities `S_k,n` (or checkpoints to rebuild them).
  2. One backward sweep with transposed solves. For backward Euler: `lam_N = A_N^-T l`, `lam_n-1 = A_n-1^-T (C_n-1^T lam_n / h)`, with `A_n = C_n/h + G_n`.
  3. `var(y_T) = sum_n sum_k (b_k' lam_n)^2 S_k,n / (2h)`. The inner sum is a `map` over sources and a `reduce`; the per-source terms are the contribution table.
- **Why it wins.** Two transients' worth of work replace a transient-noise Monte Carlo of hundreds to thousands of lanes, with no fmax or noise-step choice and with the contribution breakdown. Measured (`e1_noise_mc.py`, shared example on the 0.2 V tone, 600 steps): adjoint 2.8666 uV, equal to a forward full-covariance recursion to 3.9e-16 relative; noise Monte Carlo gave 2.994 uV at 200 lanes, 2.843 uV at 2,000, 2.862 uV at 20,000.
- **Where it loses.**
  - **Stationary integrated noise of a time-invariant circuit: the incumbent wins.** The same script computed integrated output noise by one adjoint impulse response and Parseval's identity: it agreed with the AC sweep to 1.5e-5 per source, but needed 350 sequential solves for 0.8% where the AC sweep needed 91 frequency points for 0.9%, and frequencies batch while time steps do not.
  - One output and one instant per sweep; a spectrum needs PNOISE.
  - Flicker noise needs a shaping filter (a sum of first-order sections per source).
  - It is a linearised (small-noise) analysis, as PNOISE is.
- **Needs.** R5, R7, R8; a trajectory store with checkpointing; noise sources exposed as incidence plus `S(x)`; the transposed solve on stored or rebuilt factors.
- **Class:** *analysis*. Oracle: the covariance recursion on small circuits, noise Monte Carlo on larger ones.
- **ESpice prior verdict.** None. ESpice has `noise`, `tran_noise`, `pnoise`.
- **Closest prior art.** Kim, Leibowitz, Ren and Madden, IEEE TCAS-I 56(8), 2009 (read): comparator noise from an LPTV model and impulse sensitivity functions obtained with PSS, PAC and PNOISE; needs periodicity; no backward time-domain sweep is described. Demir, "Time domain non-Monte Carlo noise simulation for nonlinear dynamic circuits with arbitrary excitations", UCB/ERL M94/39, 1994: **title page only**; from memory it propagates the full covariance forward, which is O(N^2) state. **Novelty unverified.**
- **Kill experiment.** A StrongARM latch with BSIM4 noise: input-referred sigma from this analysis against a 1,000-lane transient-noise run and against PSS+PNOISE. Dead if it disagrees beyond the Monte Carlo error or if the stored trajectory does not fit in memory with checkpointing.
- **Evidence:** measured (toy).

### A7. Load-line junction limiter

- **Kind:** technique (Newton globalisation). **Status:** hybrid invented here (the K-method's local solve used as SPICE's limiter).
- **Idea.** SPICE's `pnjlim` limits a junction voltage using only its old and proposed values. The Newton solve already knows more: the proposal `(v_N, i_lin(v_N))` lies on the load line of the linearised rest of the circuit. Given that line's slope `kappa` (the Thevenin resistance seen by the junction), the limited voltage is the exact intersection of the load line with the device curve: solve the scalar equation `v + kappa*phi(v) = v_N + kappa*i_lin(v_N)` (monotone for `kappa > 0`; a few safeguarded Newton steps or Lambert W). Use `v` as the next linearisation point, exactly where `pnjlim`'s output goes. `kappa` is estimated locally from the diagonal of the Jacobian without the junction's own stamp, so the limiter is a per-instance `map` kernel with no extra solves.
- **Why it wins (cold operating points).** Measured (`e5_limiter.py`, shared example from x = 0):

  | Limiter | Iterations, SPICE tolerance | Iterations, tight |
  |---|---|---|
  | none | 15 | 18 |
  | pnjlim | 8 | 11 |
  | load line, local diagonal kappa | 4 | 5 |
  | load line, exact 2x2 Thevenin matrix | 4 | 4 |

  The 18 and 11 reproduce the research folder's figures. Over inputs of 0.6, 1.0, 1.5 and 2.5 V: 4 to 5 iterations against 4 to 8 for pnjlim.
- **Where it breaks.** A 4-unknown circuit with two junctions is weak evidence. The diagonal estimate ignores coupling between junctions (stacked or anti-parallel junctions, junctions in a feedback loop); `kappa <= 0` must fall back to pnjlim. MOSFET `fetlim`/`limvds` have no equivalent here. Transient steps start close and gain nothing.
- **Needs.** A `limit` hook that receives `(v_proposed, i_tangent, kappa)` instead of `(v_new, v_old)`; the diagonal of the non-junction Jacobian per junction (a gather).
- **Class:** *mode* (the iterate path changes; the converged point does not).
- **ESpice prior verdict.** Nonlinear elimination of internal nodes: closed by census (internal nodes lead 8.6% of hard-OP iterates), re-opens with a three-deck prototype. This acts on every limited junction port, not on internal nodes, so it is a different form; the same three decks (`vacask_ring`, `vacask_graetz`, `bench_mos_series_r`) are the natural test. The operating point is 23 to 44% of wall on three 10k decks, which is why this class matters.
- **Closest prior art.** K-method and DK (research folder F08). Lambert-W diode solutions. Not searched; **unverified as new**.
- **Kill experiment.** Add the hook to a diode and a BJT model, run the hard-OP decks: total OP iterations and continuation rungs against pnjlim. Dead if iterations fall less than 20% or any deck stops converging.
- **Evidence:** measured (toy).

### A8. ParaDiag transient: a time window as batched complex-shift solves

- **Kind:** hybrid solver/analysis. **Status:** ParaDiag is published; its use as "transient = AC-style lanes" for circuits is, as far as the searches here went, new. **Measured verdict: loses on the target hardware.**
- **Idea.** Write a window of `Nt` uniform backward-Euler steps as one system. Its Jacobian is block-bidiagonal in time. Replace the time-difference matrix by an alpha-circulant one and the per-step Jacobians by their window average; an FFT over the time axis then splits the preconditioner into `Nt` independent complex systems `(lam_k * C/h + G) y_k = r_k`, `lam_k = 1 - alpha^(1/Nt) * exp(-2*pi*i*k/Nt)`: the batched kernel an AC sweep already has. Use it inside Newton-GMRES on the exact all-at-once system; the residual is a device kernel over devices x time samples.
- **Measured** (`e3_paradiag.py`, shared example):

  | Case | Sequential Newton iterations | ParaDiag batched passes to 1e-6 |
  |---|---|---|
  | linearised circuit, Nt = 64 to 1,024 | 128 to 1,373 | 2 to 3 (plain iteration; at most 4 to 1e-9, also with a complex64 preconditioner) |
  | nonlinear, 0.1 V step, Nt = 256 | 697 | 11 (Newton-GMRES); plain iteration 15, rate 0.53 |
  | nonlinear, 0.1 V tone, Nt = 100 / 400 | 400 / 1,605 | 18 / 32 |
  | nonlinear, 0.2 V tone (Q1 cuts off), Nt = 100 / 400 | 446 / 1,763 | 319 / 540; the plain iteration does not converge |

- **Why it loses here.** Each pass is `Nt` complex solves (taken as 2 to 4 real solves each), so total arithmetic is 8 to 32 times the sequential run's even in the mild cases. With one GPU thread about 120x slower than a CPU core per lane, the mild 400-step tone is about `32*120*2/1605` = 4.8 times slower than one core, and the pass count grows with the window. Strong nonlinearity removes the gain entirely.
- **Where it could win.** Long uniform windows of linear or mildly nonlinear circuits on a full-rate FP64 card with thousands of idle lanes. For periodic problems (alpha = 1) it reduces to the harmonic-balance preconditioner the incumbent already has.
- **Needs.** A window residual API (devices x time samples), an FFT on the time axis, batched complex shifted solves. All three already serve HB, PSS and AC.
- **Class:** *mode* (uniform grid per window).
- **ESpice prior verdict.** Parareal, MGRIT and waveform relaxation: closed as defaults because they move the grid; re-open as named modes. This is back in play by that rule, and closed again here by the lane arithmetic.
- **Closest prior art.** Gander, Liu, Wu, Yue and Zhou, "ParaDiag: parallel-in-time algorithms based on the diagonalization technique", arXiv:2005.09158 (abstract read: direct and iterative families; advection-diffusion and wave examples; no circuits). The rate and round-off formulas were not in the abstract and are not quoted.
- **Kill experiment.** Done for the laptop class. For a datacenter card: one linear post-layout window of 4,096 steps, wall time of batched complex solves against sequential steps.
- **Evidence:** measured (iteration counts); argued (wall time).

### A9. Restart-free one-step integration with a commit/rollback device-state protocol

- **Kind:** technique. **Status:** TR-BDF2 and ESDIRK are published; the protocol is the contribution.
- **Idea.** Mixed-signal runs are slow because every digital edge is a breakpoint, after which a multistep method drops to order 1 and cuts the step to a tenth. A one-step L-stable method with an embedded error estimate (TR-BDF2: a trapezoidal stage to `t + gamma*h`, `gamma = 2 - sqrt(2)`, then a BDF2 stage) needs no history and no restart. ESpice's version refuses stateful devices because a stage point must not commit device state and a rejected step must restore it. So make that a property of the device interface from the first line of the new core:
  - `evaluate(x, t, state_committed) -> (f, q, g, c, state_proposed)` is pure;
  - `commit` runs only on an accepted step; `snapshot`/`restore` are array copies of structure-of-arrays state;
  - digital blocks are kernels over the same state arrays, so "rebuild the engine from a snapshot" becomes a copy.
- **Why it wins (mixed-signal).** ESpice-measured: 165 accepted steps against the trapezoid's 583 on a 52-edge PULSE RC, 664 Newton iterations against 1,168; and with digital modules, (rebuild + restore + save)/run was 1.30 after patches, 3.93 before. Caveat from the same source: 3.8 mV error against 1.9 mV, so the comparison is not yet at matched accuracy.
- **Where it loses.** Smooth analog runs with few breakpoints: two solves per step instead of one (with `gamma = 2 - sqrt(2)` both stages use the same scaling of C; stated from memory, not checked here).
- **Needs.** The state protocol above; an integrator object separate from the time-grid policy; per-stage matrices in the rung cache.
- **Class:** *mode*.
- **ESpice prior verdict.** TR-BDF2: merged, opt-in, scalar path, refuses stateful devices; closed as a default only because it moves the grid. In the new core it is a planner-selectable combination, and the natural default for decks with digital blocks.
- **Kill experiment.** The ESpice twins (`d2_plain`, `d2_twin`) plus a bus and a divider, trapezoid against TR-BDF2 with both tightened to the same worst-point error: accepted steps and Newton iterations.
- **Evidence:** ESpice-measured (counts), argued (protocol).

### A10. Event-scoped multirate

- **Kind:** technique. **Status:** multirate is published and prototyped in ESpice; the scoping rule is argued here.
- **Idea.** Give every event a scope: the set of partitions its output can reach within one step (its fan-out cone through non-latent elements). A breakpoint then cuts the step only for partitions in scope; the rest keep their step and are interpolated at the event time. The step bound per partition is a `reduce(min)` over its devices' LTE bounds and next-event times, which is also how lanes get their own steps.
- **Why it wins.** ESpice-measured: the fast set is 0.005 to 2.9% of rows; the estimated saving is 2.2x to 28x once the LTE rather than the step ceiling sets the step; on the mixed deck 966 steps serve 20 clock edges and the note says local events are a precondition for any saving.
- **Where it breaks.** Diffusive coupling: ESpice's RC-ladder deck failed its oracle (0.385 V against a 0.018 V bound). A chargeless supply rail drags every device touching it into the fast set (their 33% figure); A1's tearing of rails gives the multirate partitioner the same cut.
- **Needs.** R10; an event queue whose entries carry a partition scope; per-partition step and history; interface interpolation with an error term in the acceptance test.
- **Class:** *mode*.
- **ESpice prior verdict.** Probe verified, driver unmerged, one oracle fails. Nothing new is measured here.
- **Kill experiment.** ESpice's own: the ladder deck with a buffer of graph hops around the fast set.
- **Evidence:** ESpice-measured (estimates), argued (scoping).

### A11. Lane-parallel envelope: all-at-once collocation on the slow axis

- **Kind:** analysis. **Status:** invented here; envelope following and multi-time methods are published.
- **Idea.** Let `Phi(X)` be the one-cycle map (a shooting integration of one fast period from state `X`). The envelope obeys `dX/dT ~ (Phi(X) - X)/T_c`. Put P collocation nodes on the slow axis and solve all of them at once: unknowns `X_1..X_P`, equations `sum_j D_ij X_j = (Phi(X_i) - X_i)/T_c` with `D` a BDF or Chebyshev differentiation matrix. The P one-cycle integrations are independent lanes on one topology; the slow-axis Jacobian needs `dPhi/dX` times a vector, which is P more lanes of linearised transient (matrix-free, as in shooting).
- **Why it could win (PLL lock, converter start-up).** A march on the slow axis is sequential; this makes the slow axis the batch dimension. The fast axis stays a time-domain shooting, which tolerates switching nonlinearity where harmonic balance needs many harmonics.
- **Where it breaks.** Circuits whose fast period changes along the envelope (needs a warped time axis), digital dividers whose state is not periodic per cycle, and the same lane arithmetic that sank A8 on the laptop: P lanes each 120x slower per lane must beat a sequential march of P slow steps, so it only pays when each lane's work is itself wide (many devices) or on a full-rate card.
- **Needs.** Lanes with independent initial states on one topology; the JVP of a transient; the collocation solve on top. R8, R9.
- **Class:** *analysis*.
- **ESpice prior verdict.** None; `envelope` exists as a march.
- **Kill experiment.** The research folder's AM-carrier case (142 Newton iterations by MPDE against 75,562 brute force): count one-cycle integrations to the same envelope error for a march and for P = 16 collocation nodes. Dead if all-at-once needs more than about 3x the integrations of the march.
- **Evidence:** argued.

### A12. Mode-cached piecewise-linear exponential engine

- **Kind:** formulation plus analysis. **Status:** the approach exists commercially (SIMPLIS; only page titles were seen here, not read).
- **Idea.** For switching converters, let VerA emit switches, diodes and gate drivers as discrete-state kernels with linear branches. Between events the circuit is linear time-invariant, so the state advances exactly by `x(t+h) = e^{Ah} x + phi_1 terms` for piecewise-linear inputs, with no LTE-driven stepping; steps per switching period equal the number of events. Cache the propagator or the factor per (discrete mode, rung); events are located by root-finding on the closed-form segment.
- **Why it could win.** Step count: 2 to 4 events per cycle against tens to hundreds of LTE steps. Modes repeat every cycle, so the cache hit rate is high.
- **Where it breaks.** Accuracy is bounded by the piecewise-linear device model; any smooth nonlinear device forces the general path. ESpice measured the linear MATEX route wrong on pulse edges by 50 to 89,000 times tolerance and up to 3x more work, and nonlinear `.matex` taking 1.06 to 8.1 times the steps of `.tran`.
- **Needs.** Discrete-state device kernels; a mode hash; event root-finding on linear segments; the exponential kernels already behind `.matex`.
- **Class:** *mode*, and a modelling choice the user makes.
- **ESpice prior verdict.** MATEX routing for linear decks: closed; re-opens when `.matex` handles a fast edge and `uic`. This candidate does not meet that condition; it is listed because the device-as-discrete-kernel contract makes it nearly free to leave room for.
- **Kill experiment.** A buck converter with ideal switches: accepted steps and worst-point error against `.tran` at matched accuracy.
- **Evidence:** argued; prior art unverified.

### A13. Pull-style assembly from a contribution map

- **Kind:** technique (data layout). **Status:** standard in finite-element GPU codes; argued here for the kernel shapes.
- **Idea.** At compile time build, for every matrix slot and every right-hand-side row, the sorted list of device outputs that contribute to it. Assembly is then `gather` (device outputs into slot order) followed by a segmented `reduce` with a fixed order. No scatter with duplicate indices, no atomics, bitwise reproducible at any thread count. Keep two value planes: constants per rung (linear elements times alpha) and per-iteration device values.
- **Why.** GPU scatter with duplicates is nondeterministic, and ESpice closed the float-atomic stamp because Newton stopped converging. The two-plane split is what A1, A2 and A4 rely on.
- **Where it loses.** One extra indirection per contribution against push-style stamping on one CPU thread.
- **Needs.** The contribution map; structure-of-arrays device outputs.
- **Class:** *exact* for a fixed order (*rounding* once, if the order differs from the incumbent's).
- **ESpice prior verdict.** Consistent with its standing rules (no float atomics; one reduce pass, C7). Graph-coloured stamping is in its published table (45x at low conflict, under 1x at high).
- **Evidence:** argued.

### A14. Linearly implicit steps for ensembles (fixed work per lane)

- **Kind:** solver/integrator. **Status:** Rosenbrock-W methods are published; ESpice has `exprb32`.
- **Idea.** A linearly implicit method does a fixed number of solves per step and no Newton loop, so every lane does identical work and no convergence mask idles lanes. With W-methods the matrix may be stale, which combines with A4's shared factor.
- **Where it loses.** Step size is then held by the nonlinearity's error estimate: ESpice measured 1.06x to 8.1x the steps of `.tran` for `exprb32` at equal nominal tolerance (and 130 to 870x better accuracy, so matched-accuracy numbers are missing). Index-1 DAEs restrict which W-methods keep their order.
- **Class:** *mode*. **ESpice prior verdict.** Rosenbrock: closed as a default for moving the grid; back in play as a mode.
- **Kill experiment.** ESpice's own open item: `.matex` against `.tran` at matched accuracy, then the same with 256 lanes.
- **Evidence:** ESpice-measured (step counts), argued (lane benefit).

---

## B. Win table

| Problem class | Winning combination | Runner-up | Evidence |
|---|---|---|---|
| 1. Pre-layout analog, device-evaluation bound | **Incumbent** (f/q MNA, Newton, KLU, batched evaluation, bypass). No challenger beats it in transient. | A7 load-line limiter for cold operating points (4 against 8 iterations); A3 delta contract on FP64-poor GPUs only | incumbent: ESpice-measured; A7, A3: measured on a toy |
| 2. Post-layout, linear-solve bound | **A1 rail-torn Krylov** on f/q MNA: thin `A_LL` refactor per iteration, constant mesh factor per rung, GMRES 2 to 7 iterations, 12x to 99x fewer multiply-adds | Incumbent with a better ordering and supernodal panels (ESpice C1, nested dissection); a rung-cached stale factor as preconditioner (5 to 8 GMRES iterations at a 9% step mismatch, 11 to 18 at 2x) | measured on a synthetic matrix; needs an extracted netlist |
| 3. Widely separated time scales | **Incumbent** (envelope, HB, shooting, QPSS already in ESpice) | A10 multirate (ESpice estimates 2.2x to 28x); A11 lane-parallel envelope; A12 for hard-switched converters | incumbent: research folder; challengers: ESpice-measured estimates or argued |
| 4. Mixed-signal | **A9**: TR-BDF2 with the commit/rollback state protocol, digital blocks as discrete-state kernels, plus ESpice's digital bridge. The incumbent's trapezoid/Gear-2 loses here. | A10 event-scoped multirate | ESpice-measured counts (165 against 583 steps), not at matched accuracy |
| 5. Ensembles | **A5 control-variate and importance-sampled Monte Carlo** on batched lanes (110x to 313x fewer runs); with **A4 shared-factor Newton** when the factor is thick | Incumbent batched per-lane Newton, which stays the choice for corners, large perturbations and non-smooth outputs | measured on a toy |
| 6a. Noise at an instant (comparators, samplers) | **A6 adjoint sampled noise** | Transient-noise lanes; PSS + PNOISE when periodic | measured on a toy |
| 6b. Integrated noise of a time-invariant circuit | **Incumbent** AC/noise sweep | — | measured: the adjoint route needed 350 solves where the sweep needed 91 points |
| 6c. Very large power grids | A2's solver (f32 PCG on the GPU under f64 FGMRES) or a factor-once direct solve | Explicit latency insertion | argued; one published analogue from thermal simulation |
| 6d. Parallel-in-time | **Nothing wins on the laptop.** A8 only for linear-dominated long windows on a full-rate card | — | measured iteration counts, argued wall time |

Where the incumbent still wins, plainly: single-circuit pre-layout transient; thin post-layout decks; periodic steady state and envelopes; stationary noise; any deck where the factor costs about one solve.

**Ideas closed in ESpice only for moving the time grid, and their status in a core that treats the grid as a per-combination class:** TR-BDF2 (back, A9, the mixed-signal default candidate); multirate (back, A10, blocked by its own oracle failure); Rosenbrock and exponential Rosenbrock (back as modes, A14, awaiting a matched-accuracy count); chord Newton (back only in the shared-factor ensemble form, A4); the quadratic predictor (back as a mode with its edge guard; not studied here); parareal, MGRIT and ParaDiag (formally back, closed again by lane arithmetic, A8); waveform relaxation (superseded by A1, which uses the same partition as a preconditioner and keeps the grid).

---

## C. Architecture hooks

1. **Unknown and element classes at compile time.** Every unknown tagged linear-only or device-touched; every large linear mesh identified as a block; element lists per partition. Stored as index sets, not baked into the ordering.
2. **Two value planes.** `A = A_lin(alpha) + A_dev(x)`: a plane that changes only with the step-size rung and a plane that changes every iteration, assembled by a contribution map with a fixed summation order (A13).
3. **A linear-operator interface around the solver.** `apply(A)`, `apply(M^-1)`, with direct LU as one implementation, GMRES/FGMRES as another, and a mandatory fallback from iterative to direct on stagnation or growth.
4. **A factor cache keyed by (topology epoch, rung, block).** Rungs are for reuse as preconditioners; the time grid need not snap to them.
5. **Factor ownership as a property:** per lane, or shared by a lane group. With a multi-right-hand-side triangular solve.
6. **Per-lane everything else:** step, rung, time, convergence mask, contraction-rate estimate, event time, discrete state, parameter set.
7. **Precision as a type parameter per kernel and per quantity role** (anchor f64, delta f32, preconditioner f32, residual f64), not one global float type.
8. **Device contract beyond f/q/g/c/S.** (a) a residual-only kernel; (b) a Jacobian-vector kernel; (c) `eval_delta(anchor, dv)` with per-instance anchor arrays; (d) parameter derivatives `df/dp`, `dq/dp`; (e) noise as incidence plus `S(x)`; (f) a `limit` hook that receives the proposed voltage, the tangent current and a load-line slope; (g) the event triple: zero-crossing function, next-event-time bound, discrete update, with a fan-out scope.
9. **Device state protocol.** Evaluation is pure with respect to committed state; `commit` only on acceptance; `snapshot`/`restore` are array copies. Digital blocks use the same arrays.
10. **Integrator separate from time-grid policy.** ngspice's grid is one policy object among several.
11. **A class tag per planner combination** (exact, rounding, tolerance, mode, analysis, estimator) with an oracle per class.
12. **A trajectory store** for `G(t)`, `C(t)`, `S(t)` or the checkpoints to rebuild them, with transposed solves on it (A6, transient sensitivities, A5 on transient measures).
13. **A window residual API:** devices x time samples in one kernel, plus an FFT on the time axis and batched complex shifted solves. One implementation serves HB, PSS, envelope, AC and A8.
14. **An estimator layer above the analysis DAG:** sample generation, a linear surrogate from sensitivities, importance weights, control-variate combination.
15. **An event queue with partition scope** and a per-partition step bound computed by `reduce(min)`.

---

## D. Considered and rejected

- **Integrated noise of a time-invariant circuit by one adjoint transient (Parseval):** measured correct to 1.5e-5, but 350 sequential solves for the accuracy 91 batched frequency points give.
- **Exact Schur condensation of all linear nodes onto device ports (port-condensed Newton, dense K-method at scale):** supply meshes make the port block dense (ports squared); A1 keeps the mesh as a block instead.
- **Woodbury updates for the active device set:** ESpice's verdict stands (stale-factor GMRES does the same in at most r+1 iterations without bookkeeping).
- **Stale full factor across device-state changes:** measured 9 GMRES iterations after 1% of cells change state, 22 after 5%, 46 after all; by ESpice's 2g+4 rule that pays only up to about 5% changed, even at refactor/solve of 50.
- **f32 factor with f64 refinement (a seed of this task):** ESpice measured a loss of 2 to 32% on every deck and deleted it; nothing here changes that. Only the SPD mesh block survives, as A2.
- **Plain ParaDiag iteration with an averaged Jacobian:** measured non-convergent when a transistor cuts off within the window.
- **ParaDiag, parareal, MGRIT on a consumer GPU:** 8 to 32 times the arithmetic, and one lane is 120x slower than a core.
- **Partitioned-inverse (W-matrix) or Jacobi-sweep triangular solves on the GPU:** the inverse of a chain-like factor is dense; depth has to come from the ordering. Not measured; the W-matrix literature was not verified.
- **Jacobian-free Newton-Krylov as the default:** ESpice closed it (slower on every fixture).
- **Jacobi waveform relaxation as a general GPU engine:** the research folder measured 0.857 per sweep across an algebraic two-way cut.
- **Table or spline device surrogates:** gather-bound on a GPU where the analytic kernel is compute-bound; bypass already covers latency.
- **Pairs of f32 for device values:** ESpice closed it (6 to 8 bits short, 6 to 10x operations). A3 is the different form.
- **Speculative retry lanes, CUDA graph capture, LU across two cards, one-solve linear steps:** ESpice census or measurement; no new argument.
- **Latency insertion for grids:** the step is bound by the smallest sqrt(LC) and inserted reactance changes the circuit; no measurement here.
- **Randomised sketching for many-port mesh reduction:** no verified source; ESpice's TICER and block-low-rank numbers show meshes compress only moderately.
- **Snapping the time grid to step-size rungs:** unnecessary; a neighbouring rung's factor is a good preconditioner without it (measured), and ESpice lists snapping under "do not".

---

## E. Experiments

All under `experiments/`, run with `python3 -I <file>`. `shared.py` re-implements the shared example; its operating point, G, C and the six sensitivities match the research folder to the printed digits.

| Script | What it measures | Run time |
|---|---|---|
| `e1_noise_mc.py` | A6 (adjoint sampled noise, and the Parseval variant), A5 (control variate, importance sampling), A4 (shared factor) | 1.8 s |
| `e2_delta_f32.py` | A3 | 7.7 s |
| `e3_paradiag.py` | A8, plain and Newton-GMRES | about 2 s |
| `e4_rails.py` | A1; rung reuse; stale device stamps | 3.8 s |
| `e5_limiter.py` | A7; A1 follow-ups (half switching, dense coupling, the degenerate cascade) | 1.0 s |

Rung reuse (exact LU of the full synthetic matrix at `alpha'` preconditioning `alpha`), GMRES iterations to 1e-6 / 1e-10: ratio 1.09: 5 / 8; 1.19: 6 / 10; 1.41: 8 / 12; 2: 11 / 17; 4: 17 / 27; 16: 37 / 60.

Limits: counts, not time; one 4-unknown circuit with static transistor models; one synthetic matrix family with linearised cells; SuperLU with COLAMD, not KLU; no GPU; no production compact model.

## F. Sources

Opened in this session:

- Gander, Liu, Wu, Yue, Zhou, "ParaDiag: parallel-in-time algorithms based on the diagonalization technique", arXiv:2005.09158 (abstract). https://arxiv.org/abs/2005.09158
- Kim, Leibowitz, Ren, Madden, "Simulation and analysis of random decision errors in clocked comparators", IEEE TCAS-I 56(8), 2009. https://people.engr.tamu.edu/spalermo/ecen689/simulation_analysis_clocked_comparators_kim_tcas1_2009.pdf
- Cheng and Zhu, US 7,555,416 B2, "Efficient transistor-level circuit simulation". https://patents.google.com/patent/US7555416
- Wang et al., "CUTh-Solver: GPU-accelerated sparse matrix solver for high-resolution thermal simulation of 3D ICs", arXiv:2606.17850 (abstract). https://arxiv.org/abs/2606.17850
- The ESpice research tree and the circuit-sim-by-hand collection (local files).

Seen as a title only, not read: Demir, UCB/ERL M94/39 (1994); Hocevar, Lightner, Trick, IEEE TCAD 1983; "Efficient tolerance analysis using control variates"; the SIMPLIS help pages.

Could not be opened: Kim, Jones, Horowitz on non-Monte-Carlo mismatch estimation (access denied).

Not searched, so novelty is unverified: A3 (delta contract), A7 (load-line limiter), A11 (lane-parallel envelope), the W-matrix method, XMODEL-style event-driven analog.
