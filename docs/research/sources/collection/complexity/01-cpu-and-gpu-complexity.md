# Space and time complexity: CPU first, then GPU

Every formulation and analysis file ends with its own complexity section. This file puts them side by side and states the general principles once.

Symbols: see §7 of [`00-shared-example.md`](../00-shared-example.md). In short: $N$ unknowns, $m$ devices, $z$ Jacobian nonzeros, $z_{LU}$ factor nonzeros, $I$ Newton iterations, $T_s$ time steps, $S = 2K+1$ fast samples, $N_f$ frequencies, $P$ parameters, $M$ samples, $p$ parallel GPU lanes. "LU" stands for the cost of one numeric sparse factorisation.

---

## Part 1 · CPU

### 1.1 Where the time goes

A SPICE-type simulator repeats three operations inside every Newton iteration:

| Operation | Time | Space | Scales with |
|---|---|---|---|
| Device evaluation | $O(m)$, large constant per transistor | $O(m)$ device states | number and complexity of models |
| Matrix assembly | $O(z)$ | $O(z)$ | number of stamps |
| Sparse LU + triangular solves | LU + $O(z_{LU})$ | $O(z_{LU})$ | circuit size and structure |

For small circuits, device evaluation dominates: a published measurement puts it at up to three quarters of the run time. For large circuits the factorisation takes over, because it grows faster than linearly.

### 1.2 What "LU" costs for circuit matrices

- Circuit matrices are extremely sparse and stay sparse when factorised with a good ordering. A commonly quoted property is a fill ratio $z_{LU}/z$ below about 4.
- KLU, the solver written for this problem class, permutes the matrix to block triangular form, orders each block to reduce fill, and factorises column by column with the Gilbert–Peierls algorithm, whose run time is proportional to the number of floating-point operations actually needed.
- Consequences: in practice LU time grows near-linearly to mildly super-linearly with $N$. The worst case (a dense matrix) is $O(N^3)$ time and $O(N^2)$ space, and coupled or mesh-like structures such as power grids move toward it.
- The symbolic analysis (ordering, pattern) is done once per topology and reused by every Newton iteration, time step, frequency point and sample.

### 1.3 Formulations on a CPU

Per Newton iteration or per time step, for a circuit with $n$ nodes, $b$ branches.

| Formulation | Unknowns | Time per iteration / step | Space | Shared circuit |
|---|---|---|---|---|
| F01 Nodal | $n$ | $O(m)$ + LU | $O(z_{LU})$ | 3 unknowns |
| F02 MNA | $n + n_V + n_L$ | $O(m)$ + LU (needs pivoting) | $O(z_{LU})$ | 8 unknowns, 19 nonzeros; reduced: 4 and 10 |
| F03 f/q MNA | same | same; devices also return $q$ and $C$ | two value arrays + factors | same |
| F04 Sparse tableau | $2b + n$ | LU of the MNA core + $O(b)$ trivial pivots | $O(b)$ + factors | 27 unknowns, 62 nonzeros |
| F05 Loop / hybrid | $b - n$ or partition-dependent | LU of a *denser* matrix; up to $O(N^3)$ with a poor tree | up to $O(N^2)$ | 3 unknowns, full 3×3 |
| F06 MONA | $n + n_C + n_V$ | as MNA, plus capacitor-law inversions | as MNA | 9 unknowns |
| F07 Acausal DAE | reduced states + torn variables | compile: matching $O(E\sqrt V)$, sorting $O(V+E)$. Run: $O(V)$ + $\sum I_jk_j^3$ for torn loops | symbolic expressions can blow up; generated code $O(V)$ | 2 states, one loop torn to 1 variable |
| F08 State-space / DK | $n_x$ states, $n_v$ nonlinear ports | precompute $O((n_x+n_v)^3)$ once; per sample $O(n_x^2 + n_xn_v) + O(I\,n_v^3)$ | $O((n_x+n_v)^2)$ dense | 2 states, 2×2 nonlinear solve |
| F09 WDF | one wave pair per port | $O(E)$ per sample + root $O(I\,n_v^3)$; R-type adaptor $O(r^2)$ | $O(E)$ + $O(r^2)$ | 5 leaves, 3 adaptors |
| F10 Port-Hamiltonian | $n_x + n_w$ | $O(I\,(n_x+n_w)^3)$ dense per step | $O((n_x+n_w)^2)$ | 4 unknowns per step |
| F11 LCP | $n_c$ complementarity pairs | about $O(n_c^3)$ typical, exponential worst case | $O(n_c^2)$ dense, or MNA-sparse in mixed form | 1 pair |
| F12 LIM | $n + b$ | $O(n + b)$ per step, **no solve**; but many small steps | $O(n + b)$ | 1 node + 1 branch |
| F12 Symbolic | — | expression count can grow factorially | the binding limit | one 2nd-order formula |

### 1.4 Analyses on a CPU

| Analysis | Time | Space |
|---|---|---|
| A01 DC operating point | $I \times (O(m) + \text{LU})$; $I$ = 3–5 warm, 10–50 cold, more with continuation | $O(z_{LU})$ |
| A02 DC sweep, $N_p$ points | $N_p \times I \times (O(m) + \text{LU})$, small $I$ | $O(z_{LU})$ |
| A02 .TF | LU + 2–3 solves | $O(z_{LU})$ |
| A03 Transient | $T_s \times I \times (O(m) + \text{LU})$ | $O(z_{LU})$ + output $O(T_s\times\text{signals})$ |
| A04 AC | $N_f \times$ complex LU | $2\times$ real factor storage |
| A04 Poles | dense QZ: $O(N^3)$; or a few shift-invert LUs | $O(N^2)$ dense |
| A05 Noise | $N_f \times (\text{LU} + 1\text{ adjoint solve} + O(n_{src}))$ | as AC |
| A05 Sensitivity, direct | LU + $P$ solves | $O(z_{LU} + NP)$ |
| A05 Sensitivity, adjoint | LU + 1 solve + $O(P)$ | $O(z_{LU})$ |
| A05 Transient adjoint | forward run + backward sweep $O(T_sz_{LU})$ | **$O(T_s\,z)$** Jacobian history (or checkpointing) |
| A06 Loop gain | $N_f \times (\text{LU} + 2\text{ solves})$ | as AC |
| A07 HB, direct | per Newton iteration about $S^3\times$ the DC flop count | $O(z_{LU}S^2)$ |
| A07 HB, matrix-free | per Krylov iteration: $O(mS) + O(NS\log S)$ + $S$ block solves | $O(NS\times\text{Krylov vectors})$ |
| A07 Volterra | 3 complex LUs (second order) | as AC |
| A08 Shooting, direct | per iteration: $T_p$ steps × ($I$ LUs + $N_s$ extra solves) + $O(N_s^3)$ | $O(N_s^2)$ |
| A08 Shooting, matrix-free | per Krylov iteration: $T_p$ triangular solves | **$O(T_p\,z_{LU})$**: factors of the whole period |
| A08 Phase noise (PPV) | one eigenvector + one backward sweep | same stored factors |
| A09 PAC / PNOISE | per frequency: one $NS$-sized complex solve (direct $\sim S^3\times$ AC; or Krylov with recycling) | $O(z_{LU}S^2)$ or Krylov vectors |
| A10 MPDE envelope | $T_1 \times I \times$ (one HB iteration) | one HB problem at a time |
| A11 Waveform relaxation | $W \times \sum_b T_{s,b}\,I\,\text{LU}(N_b)$ | coupling waveforms $O(T_s\times\text{interface})$ |
| A11 Bypass / latency | device work ∝ active fraction | cached device outputs $O(m)$ |
| A12 Exponential integrator | per step: LU (often reusable) + $m_K$ solves | $O(Nm_K)$ |
| A12 MOR | LU + $q$ solves + $O(Nq^2)$ | $O(Nq)$; reduced model $O(q^2)$ |
| A13 Monte Carlo | $M \times$ (wrapped analysis) | one run + $M$ results |
| A13 PCE, collocation | $(p+1)^P$ or sparse-grid count × analysis | results at nodes |

**Measured on the shared circuit** (for scale, not as benchmarks):

| Run | Work |
|---|---|
| DC from a good guess | 3 Newton iterations |
| DC from zero | 18 plain, 11 with junction limiting |
| Transient, 200 steps | 371 Newton iterations, 742 device evaluations (145 with bypass) |
| HB, $K$ = 8 | 68 unknowns, 8 Newton iterations |
| Shooting | 3 iterations × 100 steps |
| MPDE, 200 µs | 40 slow steps, 142 Newton iterations (brute force: 20,000 steps, 75,562 iterations) |
| Monte Carlo | 20,000 DC solves against 2 solves for the sensitivity estimate |

---

## Part 2 · GPU

### 2.1 Principles

1. **A GPU needs a dimension of sameness.** It is fast when the same arithmetic is applied to many independent data items. The question for each method is: *what is the batch dimension?* Devices, time samples, harmonics, frequencies, parameter sets, circuit copies.
2. **Device evaluation has such a dimension.** All instances of one model run the same code on different voltages. Wall time falls from $O(m)$ toward $O(m/p)$. Branch-heavy models lose efficiency, because every lane executes both sides.
3. **Sparse LU mostly does not.** Columns depend on earlier columns. GPU solvers group columns into *levels* that can be processed together; wall time is at least the number of levels. Circuit matrices are so sparse that each level holds little work. One recent solver paper attributes the difficulty to exactly this: with so few nonzeros there is little to do in parallel, and the overhead of coordinating threads outweighs the arithmetic.
4. **Amdahl's law bites.** If 75% of a run is device evaluation, even infinite speed-up there gives at most 4× overall. In the study that reported those figures, device evaluation alone ran 30–40× faster on the GPU and the whole simulation 2.36× faster on average.
5. **Batching restores the dimension.** Many frequencies, samples, corners or harmonics share one sparsity pattern and one symbolic analysis. Factorising them together turns the weak fine-grained parallelism of one LU into strong coarse-grained parallelism across the batch.
6. **Time is sequential.** Step $n+1$ needs step $n$. A GPU accelerates the inside of a step, not the sequence.
7. **Latency and transfer.** A kernel launch and a host–device transfer each cost microseconds to tens of microseconds. A real-time audio sample period is about 20 µs. Small problems lose.
8. **Memory is the hard limit.** Batches multiply storage: $M \times z_{LU}$ or $N \times S \times$ (Krylov vectors) must fit on the device. Double precision is required throughout.

### 2.2 Formulations on a GPU

| Formulation | Batch dimension inside one instance | Verdict |
|---|---|---|
| F01–F03 Nodal / MNA / f/q | devices (evaluation, stamping) | device kernel pays off; LU limited by levels |
| F04 Sparse tableau | devices; many trivial first-level pivots | no published implementation; larger index traffic |
| F05 Loop / hybrid | devices | denser matrix suits dense GPU algebra but costs more flops; unexplored |
| F06 MONA | devices | unexplored; expect MNA-like behaviour |
| F07 Acausal DAE | none within one model (a sequential assignment chain) | use only for ensembles of parameter sets |
| F08 State-space / DK | none (tiny, sequential in time) | slower than a CPU for one instance; fine for many voices |
| F09 WDF | none worth using (a handful of local solves in SIM) | same as F08 |
| F10 Port-Hamiltonian | none | same; used as a differentiable layer in batched training |
| F11 LCP | pivoting: none. Projected iterations: all pairs | pivoting is a poor fit; iterative projected solvers parallelise but are low-accuracy |
| F12 LIM | **all nodes, then all branches** | the one single-instance transient method that maps cleanly: $O((n+b)/p)$ per step |
| F12 Symbolic | none for derivation; parameter points for evaluation | derive on a CPU, evaluate formulas in bulk on a GPU |
| F12 Compiled models | — | prerequisite: straight-line model code is what a device kernel needs |

### 2.3 Analyses on a GPU

Wall-time estimates assume the batch fits in memory.

| Analysis | Batch dimension | Wall time (idealised) | Device memory | Fit |
|---|---|---|---|---|
| A01 DC | devices | $I\,(O(m/p) + \text{LU}_{levels})$ | $O(z_{LU})$ | moderate |
| A02 DC sweep | sweep points, if solved together instead of warm-started | $I'\,(O(mN_p/p) + N_p\text{LU}/p)$, more iterations $I'$ | $N_p\,z_{LU}$ | good, as a batch |
| A03 Transient | devices only; steps are sequential | $T_s\,I\,(O(m/p) + \text{LU}_{levels})$ | $O(z_{LU})$ | limited; best for huge $m$ |
| A04 AC, A06 loop gain | **frequencies** | $N_f\,\text{LU}/p$ | $N_f\,z_{LU}$ complex | very good |
| A05 Noise | frequencies; sources | as AC | as AC | very good |
| A05 Sensitivity, direct | **parameters** (right-hand sides) | LU + $P\,z_{LU}/p$ | $z_{LU} + NP$ | good |
| A05 Transient adjoint | devices | sequential backward sweep | $T_s\,z$ history: a capacity problem | poor |
| A07 HB | **devices × samples**; harmonics for preconditioner blocks; FFT batches | per Krylov iteration $O(mS/p + NS\log S/p + S\,\text{LU}/p)$ | $NS\times$ vectors + $S\,z_{LU}$ | good; memory-bound |
| A08 Shooting | sensitivity right-hand sides; devices | sequential over the period | $T_p\,z_{LU}$ | limited; multiple shooting helps |
| A09 PAC / PNOISE | as HB, plus small-signal frequencies | as HB per frequency | as HB | good; memory-bound |
| A10 MPDE | as HB at each slow step | $T_1 \times$ HB | as HB | good on the fast axis |
| A11 Relaxation | **blocks** (Jacobi variant) | $W'\,\max_b(\ldots)$ with more sweeps $W'$ | all blocks at once | good for regular arrays; Seidel variant is sequential |
| A11 Bypass / latency | — | — | — | counter-productive: irregular work defeats the GPU |
| A12 Exponential | Krylov products; fixed-factor solves | $m_K$ products or level-limited solves | $O(Nm_K)$ | moderate to good |
| A12 MOR | orthogonalisation; reduced-model evaluations | dense kernels | $O(Nq)$ | good for using reduced models |
| A13 Monte Carlo, corners | **samples** | $M \times$ analysis$/p$ | $M\,z_{LU}$ | best case |
| A13 PCE collocation | nodes | as Monte Carlo with fewer runs | as above | best case |

### 2.4 Ranking

From most to least suited to a GPU:

1. **Ensembles of the same circuit:** Monte Carlo, corners, PCE nodes, optimisation trial points, AC and noise frequency sweeps.
2. **Harmonic balance and its small-signal relatives:** large regular arrays (devices × samples), FFTs, batched block solves.
3. **Explicit grid methods (LIM)** on very large RLC networks.
4. **Single large transient or DC:** device evaluation yes, linear solve only partly. Published GPU sparse-LU work reports gains mainly against earlier GPU solvers (one paper: 13× arithmetic mean, 6.7× geometric mean over its predecessor); gains over a tuned CPU solver on a real simulation are far smaller.
5. **Real-time single-instance methods (WDF, DK, pH):** not suited. Use CPU SIMD.
6. **Pivoting LCP solvers, event-driven bypass, symbolic derivation:** not suited.

### 2.5 Space on a GPU, in one table

| Stored item | Size | Appears in |
|---|---|---|
| Device parameters and states (structure-of-arrays) | $O(m)$ per instance | everything |
| Jacobian values ($G$ and $C$) | $2z$ | everything |
| LU factors | $z_{LU}$ real, $2z_{LU}$ complex | everything with a direct solve |
| Batch of factors | $\times M$, $\times N_f$, or $\times S$ | ensembles, AC, HB preconditioner |
| Sampled device data $g_n$, $c_n$ | $O(mS)$ | HB, PAC, MPDE |
| Krylov basis | $NS \times m_K$ | HB, PAC, exponential integrators |
| Period history of factors | $T_p\,z_{LU}$ | matrix-free shooting, PPV |
| Time history of Jacobians | $T_s\,z$ | transient adjoint |

The last two rows are the ones that exhaust device memory first.

---

## Sources for the general statements

- KLU design and properties: Davis & Palamadai Natarajan, "Algorithm 907: KLU, a direct sparse solver for circuit simulation problems," *ACM Trans. Mathematical Software* 37(3), 2010; KLU user guide (Gilbert–Peierls run time proportional to flops).
- Fill ratio of circuit matrices below about 4, quoted from Davis and Natarajan in: Booth, Rajamanickam & Thornquist, "Basker: a threaded sparse LU factorization utilizing hierarchical parallelism and data layouts," arXiv:1601.05725.
- Device evaluation up to three quarters of run time for small circuits; solver remains serial: Chen, Wang & Yang, "A fast parallel sparse solver for SPICE-based circuit simulators," *Proc. DATE* 2015.
- GPU device evaluation 30–40×, overall 2.36× average, 75% of run time in model evaluation: Gulati, Croix, Khatri & Shastry, "Fast circuit simulation on graphics processing units," *Proc. ASP-DAC* 2009.
- Low parallelism of sparse LU on circuit matrices: Chen, "CKTSO: high-performance parallel sparse linear solver for general circuit simulations," arXiv:2411.14082.
- GLU 3.0 speed-ups over GLU 2.0: Peng & Tan, "GLU3.0: fast GPU-based parallel sparse LU factorization for circuit simulation," *IEEE Design & Test*, 2020; arXiv:1908.00204.
- GPU harmonic balance, about 3× from parallel Jacobian construction: "A parallel harmonic balance method based on GPU for efficient periodic steady-state analysis," IEEE conference paper, document 10832069.
- GPU periodic Arnoldi shooting, up to 8×: GAPAS paper, Nanyang Technological University repository.
- Many-small-circuits GPU simulation (TinySPICE) and the remark on general-purpose GPU SPICE: Han, PhD dissertation, Michigan Technological University.

All speed-up figures are the cited authors' own measurements on their own test sets. None was reproduced here; the workspace used for this collection has no GPU.
