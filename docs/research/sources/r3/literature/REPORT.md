# Round 3, agent `literature`: the unread literature and novelty checks

Scope: the sources rounds 1 and 2 named but did not read, a prior-art search for ten inventions, a check of the dagger entries in `REFERENCES.md`, and what the measured literature says about the win table.

Evidence labels used: **measured here** / **published** (source opened this session) / **ESpice-measured** / **argued**. "Not found" always means "not found in the searches listed in Sources", never "does not exist". Most pages were read through a fetch tool that returns a digest of the page, so "read in full" means the full text was served and digested, not that every table was seen; where tables were not rendered this is said.

## 0. Summary

1. **No invention of rounds 1 and 2 was found already published in its circuit form.** Three are known ideas under another name outside circuits (B4, B5, A6's mathematics), one has a 2020 near neighbour (A11), one acquired a dense-matrix sibling eleven days ago (B3), and B1 is a new combination of four published parts.
2. **Published wall-clock gains for preconditioned Krylov on post-layout Jacobians are 3 to 18×** against direct solvers (three independent groups). The brief's 15 to 48× for B1 is a multiply-add count against a nested-dissection factor and should not be read as a wall-time expectation.
3. **B1's "plain f32 is free" has a measured limit.** On a weakly grounded mesh the f32 factor stops being free between κ ≈ 1e7 and 1e9: 2 to 4 GMRES iterations become 11 to 15 and plain refinement diverges, in line with Carson and Higham's κ ≤ 1e8 bound. A diagonal shift before the f32 factorisation plus one f64 constant-vector correction restores 3 iterations (measured here, toy). Power-grid matrices are reported at κ 1e6 to 1e10; the round-2 synthetic mesh sits at 7.6e2.
4. **The "nothing shortens post-layout depth" cell has a published partial answer for solves:** the partitioned-inverse (W-matrix) form cut the number of dependent steps of a triangular solve about sixteen-fold with no extra storage (Pothen and Alvarado 1992). It applies to every factor-once, solve-many block the brief has (B1's mesh, B2, B4, adjoints). Factorisation depth stays open.
5. **Ensembles need two rows.** For moments B4 stands. For tails the dedicated literature reports 1e3 to 7e7 fewer runs at failure probabilities of 1e-5 to 1e-9, far beyond the brief's "about 120× at 3 sigma".
6. **A6 is strengthened and gains a requirement.** The published non-Monte-Carlo method carries m(m+1)/2 unknowns per time step; A6 carries m. But on mixed-signal trajectories the backward sweep must cross events with a saltation (jump) matrix, which neither round listed.
7. **Dagger check:** only 5 of 45 dagger entries could be confirmed against an opened source, with one publisher discrepancy and one page-number conflict on an entry the collection marks as checked. The bulk route failed (see section 5).

## 1. What was read, by topic

### 1.1 Power-grid and circuit multigrid

| Source | What it measured (all **published**) | Bearing |
|---|---|---|
| Kozhaya, Nassif, Najm, "A multigrid-like technique for power grid analysis" (author PDF) | Coarse-grid correction without smoothing, four reduction levels, reduced system solved directly. Grids of 318,074 and 671,088 nodes. DC: 456.8 s to 21.6 s and 1,114 s to 69.3 s (about 21× and 16×). Transient: 921 s to 28.3 s (33×); the 600× figure is against an iterative baseline. DC node error up to about 1%; worst-case transient voltage-drop error about 16% | A multigrid hierarchy used as a *solver* without smoothing carries percent-level error. Supports B1's rule that the mesh solve is only ever a preconditioner |
| Cheng and Zhu, US 7,765,497 (Google Patents; listed as expired for non-payment) | AMG with Gauss-Seidel smoothing as a standalone solver for linear RLC supply and clock networks; region-adaptive smoothing. 40,842 nodes: DC 708 s (SPICE3) to 3.9 s; transient 5,048 s to 155 s. Residual tolerance 1e-10 | Linear networks only; no coupling to transistor blocks in this patent (that is the companion US 7,555,416 read in round 1) |
| Yang, Li, Cai, Zhou, PowerRush, IEEE TVLSI 22(10):2103-2116, 2014 (abstract page) | Aggregation AMG with K-cycles preconditioning CG: a 60-million-node static grid in 150 s and 21.99 GB at a 0.01 mV target | Bytes-per-node reference: about 370 bytes per node all-in. A direct factor cannot do this; an AMG mesh block in B1 can |
| Rai, "A technical survey of sparse linear solvers in EDA", arXiv:2504.11716 | No measurements. Quotes ranges from its references: supply-grid condition numbers 1e6 to 1e10; direct methods to about 1e6 to 1e7 unknowns | The κ range is what makes experiment 1 matter. Second-hand: the survey's own source was not opened |

### 1.2 Preconditioned Krylov for transistor-level Jacobians (bears on B1)

| Source | What it measured (**published**) | Bearing |
|---|---|---|
| Li and Shi, DATE 2005 (proceedings PDF, read in full) | Preconditioner = LU (or an incomplete LU) of the **whole** matrix at a basis step size, kept until the step ratio leaves 0.625 to 2.5; device region changes handled by low-rank updates. The nonlinear loop is **successive variable chord on piecewise-weakly-nonlinear models, not Newton**. Supply mesh plus 20-stage chain, 4,002 / 34,802 / 61,602 elements: 3.05 / 4.47 / 7.61× over SPICE3 with full LU factors, up to 18.02× with the sparser incomplete factor; LU count 4,377 to 63; 3.2 to 4.75 GMRES iterations per solve at 1e-8, 6.6 to 8.4 at 1e-10; nonlinear iterations about 1.5× SPICE3's, up to 2.4× on small circuits | ESpice's row for this paper is confirmed number for number. Two corrections: the gains include a chord iteration, and the baseline has no refactor replay. It is not a block preconditioner and does not separate the mesh. Its refresh band (a factor of 4 in step size) is the only published number for B1's "how often must the mesh factor be rebuilt" |
| Zhao and Feng, GPSCP, ICCAD 2012, pp. 429-435 (abstract page) | Jacobian split into a graph Laplacian plus source terms; the Laplacian is sparsified (support-graph theory) and used as preconditioner for Krylov iterations on the exact Jacobian; dynamic update in transient. Up to 14.0× runtime and 6.7× memory, DC and transient | The closest published relative of B1. It needs no mesh identification |
| Zhao, Han, Feng, IEEE TCAD 34(10):1639-1651, 2015 (abstract page) | Same family with a performance model choosing the sparsification: up to 18× runtime and 7× memory against direct solvers | Same |
| Benk, Denk, Waldherr, J. Math. Industry 7:12, 2017 (open access; prose read, tables not rendered) | Infineon TITAN. Graph-partitioned bordered-block-diagonal form; per-partition LU; the border (Schur) system solved by GMRES with a threshold incomplete LU and a direct fallback. **Bypass:** from the second Newton iteration a partition's factors and Schur contribution are reused when its evaluation point moved less than 1e-6 or its residual is already converged. Nine circuits, mid-sized below 1e6 unknowns. Semiconductor-dominated mid-size: sequential parity with KLU plus about 20% from a bypass rate near 30%, about 3× on 8 threads. Large circuits: tenfold or better sequentially, above 4× more from 8 threads. RC-dominated: the border is large and threads give about 2×. Start-up ramps: bypass in single digits. The authors call the bypass threshold delicate (loose values gave wrong results) and note that factors are not reusable across steps because the integration coefficient changes | Confirms ESpice's abstract-level row and adds the mechanism. Two things the brief can use: partition-level bypass is worth about 20% on device-dominated decks (ESpice's instance-level bypass hit 3% on BSIM4), and RC-dominated borders are exactly what B1's torn mesh block removes |
| Zhang, Chen, Hong, Cai, arXiv:2509.09139 | Block-Jacobi GMRES with f32 products and Arnoldi, f64 residuals and preconditioner build, 13 SuiteSparse matrices up to 150,102 unknowns: converges where ILU-GMRES fails on G2_circuit; slower than its baseline on 2 of the reported rows; hardware description unclear | Weak evidence either way. Note it puts f32 in the Krylov basis, which B1 does not |

### 1.3 Carson and Higham (bears on B1, B3, ESpice's closed f32 factor)

Carson and Higham, SIAM J. Sci. Comput. 40(2):A817-A847, 2018 (MIMS EPrint 2017.24, read in full). **Published:** with factors in single and working precision double, plain LU refinement converges for κ∞(A) up to about 1e8; GMRES-based refinement with the same factors and residuals in quad extends this to about 1e16. With half-precision factors the limits are 1e4 and about 1e12. Their examples at n = 100: at κ∞ = 2e10 LU refinement with single factors fails while GMRES refinement needs five GMRES iterations in total.

Bearing: B1's mesh block is a preconditioner under an f64 flexible GMRES, which is the favourable case, but the theorem's working assumptions (preconditioned products in extra precision) are not B1's. Experiment 1 measures B1's actual shape.

### 1.4 Parallel in time

| Source | Measured (**published**) | Bearing |
|---|---|---|
| Dong, PhD dissertation, Texas A&M 2010 (first half read; WavePipe is also Dong, Li, Ye, DAC 2008, title seen) | Time pipelining for SPICE transient: extra threads compute adjacent time points, backward (to enable a larger next step) or forward (speculative). Eight circuits of 8 to 680 unknowns. Over serial backward Euler: 1.33× (2 threads, backward), 1.62× (2 threads, forward), 1.89× (3 threads), 2.26× (4 threads, three forward; range 2.08 to 2.46) | The only measured parallel-in-time result on nonlinear transistor circuits found. It contradicts the H0 cell "Nothing" for tiny decks with idle cores, at a modest factor |
| Sarpe, Klaedtke, De Gersem, arXiv:2307.00802 | Parareal applied to the **adjoint** (linear) transient sensitivity problem of a B6 bridge supply circuit in MNA form: 51.08 s sequential; 4.18 s on 24 subintervals, 2.16 s on 48 (my arithmetic: 12× and 24×, efficiency about 0.5); two iterations | A linear circuit problem parallelises in time at half efficiency. Consistent with B6's "linear or mildly nonlinear windows only". The forward nonlinear solve is listed there as future work |
| Goulet, M.Eng. thesis, McGill 2021 | Time-parallel solution of the noise covariance (Lyapunov) equation: 2.03× on 8 processors | See 1.6 |
| Bolten, Friedhoff, Hahne, Schöps, arXiv:1912.03106; Pels, Kulchytska-Ruchka, Schöps, arXiv:2006.06544 (abstracts only) | MGRIT on an induction machine; parareal with a multirate-PDE coarse solver on a PWM converter. No numbers in either abstract | The second is prior art for A11 |

No ParaDiag or MGRIT result on a transistor-level circuit was found. B6 remains **argued**.

### 1.5 Defect control, dense output, event location (bears on B5)

- Fang, US 8,437,988 (Texas Instruments, priority 2008; first half read). **Published:** it describes conventional practice as reject, then search, at typically 2 to 4 trial time points per crossing, each a full circuit solve. Its claim: detect the violation during Newton with a quadratic through the current and two previous points, predict the crossing, then solve the crossing condition **jointly** with the circuit equations with the step as an extra unknown. One solve at the crossing remains.
- SUNDIALS IDA documentation, rootfinding section (read). **Published:** sign changes of user functions are checked after every step and the root is narrowed by a modified secant iteration to a bracket of 100 unit roundoffs times (|t| + |h|). The page does not say how the functions are evaluated inside the step; that IDA uses its interpolant for this is my recollection, **unverified**.
- Not opened (titles seen): Shampine and Thompson, "Event location for ordinary differential equations"; Park and Barton, "State event location in differential-algebraic models". Enright's defect-control papers were not reached. No source applying defect control or a published defect audit to circuit simulation was found.

### 1.6 Noise in the time domain (bears on A6)

| Source | Method and numbers (**published**) |
|---|---|
| Demir, Liu, Sangiovanni-Vincentelli, ICCAD 1994 (compendium PDF, read in full) | Forward matrix equation for the full covariance, m(m+1)/2 unknowns per time step where m counts nodes with capacitance. A mixer with 14 BJTs: 2,145 unknowns per step, 250 time points, about 17 hours on a DECstation. White sources only; flicker by sums of Lorentzians. The paper mentions adjoints only as the frequency-domain method for time-invariant circuits |
| Goulet, McGill 2021 (read to the last 4%) | Same forward equation, parallel in time. LNA: 60,000-run Monte Carlo 27,395 s; serial 193.9 s; parallel 95.6 s. No adjoint |
| Biggio, Bizzarri, Brambilla, Storace (Politecnico di Milano repository copy; venue not shown) | Forward variational method for non-periodic mixed analog/digital circuits: the transition matrix is carried along the transient and **multiplied by a saltation matrix at every switching or reset event**. Output is a sampled noise realisation, then a spectrum estimate. A PLL: 200 µs, about 350,000 oscillator cycles, 237 s. States that Demir's method cannot cross events because it needs a continuous Jacobian |
| Hellums and Hochschild, US 6,671,663 (TI, priority 1997) | Random noise currents injected per element per step: transient-noise Monte Carlo, not a variance method |
| Kim, Jones, Horowitz, IEEE TCAS-I 57(7):1746-1755, 2010 (City repository copy, read) | See 1.7; it is the periodic adjoint applied to mismatch |

### 1.7 Variance reduction, mismatch, high sigma (bears on B4 and A5)

| Source | Measured (**published**) |
|---|---|
| Kim, Jones, Horowitz 2010 | Mismatch as low-frequency pseudo-noise through PSS + PNOISE. 100 to 1,000× faster than a 1,000-point Monte Carlo on a comparator offset, a logic-path delay and a ring-oscillator frequency. Gives sigma and correlations only; Gaussian by construction. **Loses accuracy as mismatch grows:** ring-oscillator sigma error passes 10% once the 3-sigma current mismatch exceeds about 39%, and is 15.9% low at 44%. Needs a periodic steady state |
| Jonsson and Lelong, "Rare event simulation for electronic circuit design", arXiv:2109.08393 (Siemens EDA) | Adaptive Gaussian mean-shift importance sampling, multilevel variant, stratification along the shift. Runs for 10% relative accuracy against plain Monte Carlo: VCO, 28 variables, P = 8e-5: 5,000 runs (1.2e3×); 6T SRAM write delay, 36 variables, P = 9.2e-6: 8,000 runs against about 4e7 (5.2e3×); standard cell, 66 variables, P = 1.2e-9: 7,000 runs (6.8e7×); memory cell, 2,096 variables, P = 3.5e-8: 9,000 runs (1.5e6×). Failed to converge near 1e5 variables. Cites Hocevar et al. for the warning that a poor sampling density raises variance |
| Singhee and Rutenbar, statistical blockade (CMU author PDF; DATE 2007 per its file name) | Classifier blocks samples unlikely to reach the tail; generalised Pareto fit. SRAM cell, 9 parameters: 5,379 simulations stand in for 100,000. 64-bit column, 403 parameters reduced to 11: 6,314 for 100,000. Claimed 10 to 100×. Biased if the classifier misses tail points; one classifier per metric |
| Martínek, Carson, Scheichl, arXiv:2503.05533v3 (HTML read) | Levels are **meshes**; the solver tolerance or precision is then set per mesh level by formula. Up to about 3.5× in memory references (low-precision direct solver with refinement) and about 1.5× in flops (loosely converged MINRES). No telescoping over iteration counts or tolerances is proposed or cited |
| Beatson and Adams, arXiv:1905.07006 (abstract) | "Randomized telescope" estimators: unbiased gradients for objectives defined by an inner loop of many steps or a limit of increasingly costly approximations, by sampling terms of a telescoping series |
| Hocevar, Lightner, Trick, IEEE TCAD 1983 | **Not reachable** (publisher page served empty). DOI 10.1109/TCAD.1983.1270035 resolves to the IEEE record; nothing else is confirmed. Scaled-sigma sampling (Sun's CMU thesis seen in results) was not opened |

### 1.8 Piecewise-linear and event-driven analog (bears on round 1's A12)

- SIMPLIS help pages (SIMetrix 8.1, body read). **Published:** every nonlinear characteristic is a sequence of straight segments (resistors in the i-v plane, capacitors in q-v, inductors in flux-i); the simulator therefore solves a linear system at every step; more segments cost time; a three-segment diode is poor near the knee. How segment crossings are located and any speed figure are **not disclosed on the pages reached**.
- Kim, FAC 2014 slides on XMODEL (read). **Published:** signals carried in functional form (steps, ramps, exponentials, sinusoids) rather than samples; linear blocks evaluated in the s-domain by partial fractions; events only when a parameter changes; switching converters as a system switching between linear systems; weak nonlinearity by Volterra series. Claims: 100 to 1,000× over Verilog-AMS or SPICE; a boost converter at about 110× over SPICE (attributed to Jang 2013, not opened).
- Verdict for A12: its two halves are both commercial products. It is **known**, and its value in this core is only as a technique registered behind the same contract.

### 1.9 W-matrix and partitioned inverse

Pothen and Alvarado, SIAM J. Sci. Stat. Comput. 13(2):645-653, 1992 (author PDF, read; table garbled). **Published:** the inverse of a triangular factor is stored as a product of m sparse factors that together fit in the storage of L (no fill); a solve is m sparse products. For Cholesky factors the minimum m follows from the elimination tree and column counts in linear time. On eleven Boeing-Harwell problems m is typically 10 to 40 against elimination-tree heights of roughly 150 to 550: about sixteen times fewer dependent steps on average. No parallel timing and no stability analysis in that paper. The power-systems original (IEEE Trans. Power Systems 7(3), abstract only) gives no numbers. A stability paper on the approach was seen as a title and not read.

### 1.10 Commercial GPU SPICE: what is actually disclosed

Three vendor sources were read; no patent text was reachable (the patent office PDFs came back without a text layer). Everything below is **published, vendor-stated, no independent benchmark**.

| Vendor source | Disclosed |
|---|---|
| Synopsys and NVIDIA, sponsored article, April 2021 | One device instance per GPU thread for model evaluation; a sparse solver on the card; 4 to 12× over multi-core CPUs (core count not given); large post-layout and long transients |
| Synopsys blog, February 2022 | First release on V100, A100 added in 2021.09; A100-40GB averages 50% over V100; FP64 called essential (19.5 against 7.8 TFLOPS quoted); **tensor cores are credited with solving the dense matrices that large parasitic networks produce**; CPU-GPU hybrid |
| Cadence blog, July 2023 (Spectre X) | Up to 8× against a 16-thread CPU run, reached with 4 or 8 threads plus one GPU; gain by accuracy mode 1.9× / 3.2× / 5× from loosest to tightest; large post-layout; other circuit types "less consistent"; multi-GPU when memory overflows |
| SemiWiki on Empyrean ALPS-GT, May 2019 | V100; an in-house GPU matrix solver stated as 5.8× faster on average than NVIDIA's; 10× against 16 cores |

Academic context, from Jin et al., ASP-DAC 2024 survey (read): on G3_circuit, dense products are 73.4% of a supernodal numeric factorisation; PanguLU on one A100 averages 6.54× over SuperLU.

Reading: three vendors independently land on 4 to 12× for large post-layout against 4 to 16 CPU threads, and none claims a pre-layout win. That agrees with the brief's pre-layout cells and makes ESpice's modelled 1.5 to 4.5× for a direct factor on H2 look conservative. **Confidence that a direct post-layout factor on H2 beats 16 CPU threads by at least 3×: medium** (three sources, all vendors). Settling measurement: one extracted deck of at least 1e6 elements, nested-dissection supernodal refactor and solve on an A100 or H100 against the same on 16 cores.

## 2. Novelty verdicts

| Candidate | Closest prior art found, and what it measured | Verdict | Evidence label |
|---|---|---|---|
| **A3** delta-anchored device contract | Gulati, Croix, Khatri, Shastry, ASP-DAC 2009 (read): BSIM3 evaluated in plain f32 on a GPU, average relative current error 4.8e-5 over 1e6 evaluations, waveforms reported to overlap, 2.36× overall. No differencing, no f64 residual. FX-SCORE (fixed-point device evaluation) and US 7,979,814 seen as titles | **New** as far as two searches went (low to medium confidence). The plain-f32 error of 5e-5 is the published number the delta form must beat | Unchanged: measured (toy) for accuracy, argued for speed |
| **A6** adjoint sampled noise | Demir 1994 and Goulet 2021 (forward covariance, m²/2 unknowns per step); Biggio et al. (forward variational with saltation matrices); Kim, Leibowitz, Ren, Madden 2009 (round 1) and Kim, Jones, Horowitz 2010 (adjoint, periodic only); Sarpe et al. (transient adjoint sensitivities on MNA, so the backward machinery exists for circuits) | **New for non-periodic trajectories in circuit simulation; known in the periodic case** (PNOISE is the periodic adjoint). Mathematically it is the dual of Demir's covariance equation; that this dual is textbook in linear-systems theory is my recollection, **unverified** | Unchanged (measured, toy). Strengthened by the published cost of the forward alternative |
| **A7** load-line junction limiter | Grasser thesis §6.2.4 (TU Wien, 1999): logarithmic projection of the Newton update using the device's own voltage only. Synopsys US 7,302,375: Newton with a diagonal shift; a single-diode example falls from 363 to 73 iterations | **New** as a limiter (low confidence: two searches). Structurally it is a one-device nonlinear elimination, a relative of multilevel Newton and the K-method, which are in the collection | Unchanged (measured, toy) |
| **A11** lane-parallel envelope | Pels, Kulchytska-Ruchka, Schöps 2020 (abstract): parareal whose coarse solver is a multirate-PDE model, PWM converter. Dong's parallel harmonic-balance preconditioner is stated to cover envelope following | **Partly known**: the slow axis has been parallelised by parareal. All-at-once collocation with shooting lanes was not found | Unchanged (argued) |
| **B1** mesh-once torn Krylov | Li and Shi 2005 (stale whole-matrix factor, 3 to 18×); GPSCP 2012/2015 (sparsified-Laplacian preconditioner, up to 14 to 18×); Cheng and Zhu patents (multigrid for the linear network, LU for cells, coupled by relaxation); Benk et al. (Schur border solved by preconditioned GMRES) | **New combination of four known parts.** No source tears the mesh into a factor-once block inside a block-triangular preconditioner | Unchanged (measured, synthetic counts). Add the κ limit of experiment 1 |
| **B2** lane-shared mesh factor | Nothing specific. Two patent titles seen, neither readable | **Not found** (one search; unverified) | Unchanged (argued) |
| **B3** exact-product fronts in a sparse factor | Carson and Ma, arXiv:2612.11504, 8 December 2026 (read): the same scheme inside a **dense** block LU, trailing update emulated, panel native. n = 256, block 32, κ 1e2 to 1e12: 6 to 16 moduli, backward error at unit-roundoff level, and the count falls from 13 to 8 across updates for some spectra. Simulated in MATLAB; no GPU, no timing; sparse not mentioned | **New for sparse and circuit use; a dense sibling now exists.** Its accuracy target is a stable factorisation, not the bits of a native product, which needs fewer products than round 2's 15 to 20 | Unchanged. Add: 8 to 14 products per update may suffice (published, simulated) |
| **B4** iteration-level multilevel Monte Carlo | Martínek et al. (inexact solves, but levels are meshes); Beatson and Adams (telescoping over loop length); Rhee and Glynn (title seen); Kim, Jones, Horowitz (the linear level alone) | **Known under another name in general form; the circuit instance (chord iterations on a shared nominal factor) was not found** | Unchanged (measured, toy) |
| **B5** defect audit and dense-output event location | TI US 8,437,988 (quadratic predictor, then a joint solve); IDA root finding; defect control for ODEs (titles only) | **Known under other names** in ODE and DAE software. **New only as a circuit-simulator contract**: accept the interpolated crossing with a defect check and no solve | Unchanged (measured, toy) |
| **B8** cancellation-free charge differences | Kundert, *Designer's Guide to SPICE and Spectre*, §4.2.5 (forum-hosted excerpt, read): the incremental form C(v₀)·Δv **loses charge** (worked example: 0.1 nC after one up-down step); the charge form subtracts two charges. Round-off cancellation is not discussed | **Not found.** The nearest known form is **known to fail** for a different reason, which fixes a requirement on B8: the per-step differences must telescope to q(v_N) − q(v_0) | Unchanged |

No candidate was found to be "known to fail" as specified.

## 3. Measured results against the win table

| Cell | Finding | Effect |
|---|---|---|
| Post-layout single run, all classes (B1) | Published wall-clock gains of this family: 3.05 to 7.61× and up to 18× (Li and Shi), up to 14× and 18× (GPSCP) | **Weakens the size** of the claim, not its direction. Quote 3 to 18× as the published expectation |
| Post-layout, H1 ("mesh factor in f32") | f32 factor free only to κ ≈ 1e7 (**measured here**, toy; agrees with **published** κ ≤ 1e8). Supply grids reported at κ 1e6 to 1e10 | **Qualifies** the cell: needs a condition test and the repair or an f64 or multigrid fallback |
| Post-layout depth ("nothing shortens it") | Partitioned inverse: about 16× fewer dependent steps per solve (**published**, SPD test set, 1992) | **Contradicts for solves**, not for factorisation |
| Post-layout, H2 | Vendors: 4 to 12×, up to 8×, 10× for large post-layout against 4 to 16 threads; dense blocks credited to FP64 tensor cores | **Strengthens** "direct on the card"; ESpice's model looks conservative |
| Pre-layout single circuit | No vendor claims a pre-layout GPU win. Partition bypass: about 20% at a 30% bypass rate, single digits during ramps | **Strengthens** "incumbent on the host" |
| Ensembles (B4) | Linear model degrades past about 39% 3-sigma current mismatch. Tails at 1e-5 to 1e-9: 1e3 to 7e7× by mean-shift importance sampling | **Split the row** into moments and tails |
| Noise at one instant (A6) | Forward alternative: 2,145 unknowns per step for a 65-node mixer; 17 hours in 1994; 2.03× from 8 processors in 2021 | **Strengthens** A6 |
| Mixed-signal (B5) | Conventional practice 2 to 4 solves per crossing; the patented improvement needs one | **Strengthens** the baseline figure; B5's zero-solve location is beyond published practice |
| Parallel-in-time, H0 ("Nothing") | WavePipe: 1.3 to 2.3× on 2 to 4 threads, circuits up to 680 unknowns | **Contradicts mildly.** A mode for tiny decks with idle cores |
| Parallel-in-time, H2 (B6) | Linear adjoint problem: parareal efficiency about 0.5 at 48 subintervals. No nonlinear forward result | **Supports the "linear window" condition only** |

## 4. Techniques the rounds missed, and three candidates

Missed entirely: the partitioned inverse; support-circuit preconditioners; partition-level bypass; mean-shift importance sampling, stratification and blockade as estimator plug-ins; pseudo-noise mismatch through the periodic adjoint; time pipelining; saltation matrices for carrying a linearisation across an event; adaptive modulus selection for exact products.

### L1. Partitioned-inverse solve form for factor-once blocks

- **Idea.** After factoring a block that will be solved many times, regroup its elementary factors into the minimum number m of groups whose inverses have no fill, invert each group in place, and solve as m sparse products per triangle. Storage equals the factor's.
- **Wins.** H2 and H1: turns a dependent chain of several hundred columns into 10 to 40 products, each a gather-multiply-reduce kernel of the SpMV shape (depth into width). H0: no gain expected (same flops, worse locality). Batch dimension: lanes ride each product, so it multiplies B2 and B4.
- **Breaks.** A factor that changes every Newton iteration (regrouping and inversion cost is not repaid). Ill-conditioned groups lose accuracy when inverted explicitly: acceptable for a preconditioner (B1's mesh block), needs a residual check where the solve is the answer (B4's nominal factor, adjoint sweeps). Published level counts are for SPD test matrices under minimum degree; nested dissection on a mesh is not measured.
- **Class.** Rounding (summation order changes).
- **ESpice prior verdict.** None found by a text search of `07-prior-work.md`; `18-lever-verdicts.md` was not searched. Reopen condition: not applicable.
- **Needs.** A factor object with three solve forms (column replay, level schedule, product of inverse factors) chosen per backend; the elimination tree and column counts kept after symbolic analysis.
- **Prior art.** Pothen and Alvarado 1992 and the power-systems W-matrix line. Not new; new to this design.
- **Kill experiment.** On the synthetic 70×70 mesh factor under nested dissection, compute m and compare with the 517-column chain; dead if m exceeds a quarter of the chain or if the explicit inverse factors lose more than six digits. GPU confidence: **low to medium**; settling measurement: m products against a level-scheduled triangular solve for a 1e6-node mesh factor on an A100.
- **Evidence.** Published (step counts); argued (GPU benefit).

### L2. Shifted f32 mesh factor with an f64 constant-vector correction

- **Idea.** Before casting the mesh block to f32, add a small diagonal shift (1e-5 of the rail conductance in the test) so that weak ties to ground are not rounded away; apply one f64 rank-one coarse correction per connected mesh component on its constant vector, before and after the f32 solve.
- **Measured here** (experiment 1, n = 2,304): at κ = 9e8 to 9e10 the plain f32 factor needs 15 and 11 GMRES iterations and plain refinement diverges; shifted, 5; shifted with the correction, 3. Below κ = 1e7 all variants need 2 to 4.
- **Wins.** H1, where the f32 mesh factor is the whole point of B1; costs two dot products and two axpys per application.
- **Breaks.** Ill-conditioning that is not a near-floating component (conductance contrast between metal layers and vias, very large meshes): the constant vector is then not the troublesome mode and a multigrid hierarchy is the remedy. Not tested.
- **Class.** Tolerance, as B1. **ESpice prior verdict:** none found. **Needs:** per-block near-null vectors in the operator contract (component indicator vectors come free from the tearing pass); a condition or diagonal-range test before choosing f32. **Prior art:** deflation and coarse correction are standard; not claimed as new. **Kill experiment:** a real extracted mesh; dead if iterations still exceed twice the f64-factor count. **Evidence:** measured here (toy).

### L3. Saltation in A6's backward sweep

- **Idea.** When the stored trajectory crosses a state event, the adjoint must be multiplied by the transpose of that event's saltation matrix (the jump in the linearised flow caused by the shift of the event time). The event machinery already knows the event function, its gradient and the vector field on both sides.
- **Why.** Without it A6 is wrong on exactly the workloads it was proposed for when they include digital blocks or resets. Biggio et al. make the same point about the forward method.
- **Class.** Analysis. **Needs:** each event record stores gradient of the event function, the pre- and post-event right-hand sides, and the reset map's Jacobian. **Prior art:** saltation matrices in the forward noise method (Biggio et al.); the transposed use was not found. **Kill experiment:** a sampled comparator with a digital reset, A6 with and without the factor against noise Monte Carlo. **Evidence:** argued.

## 5. The dagger entries of `REFERENCES.md`

Bulk verification failed three ways: the bibliographic API query exceeded the fetch tool's URL limit, publisher pages served no text, and GitHub code search was unauthenticated. The fallback was the bibliography file of the Xyce documentation (github.com/Xyce/Xyce, `doc/Common_Guide_Files/circuit.bib`), an independent secondary source.

| Entry | Result |
|---|---|
| Hachtel, Brayton, Gustavson 1971 | **Confirmed**: IEEE Trans. Circuit Theory CT-18(1):101-113 |
| Rohrer, Nagel, Meyer, Weber 1971 | **Confirmed**: IEEE JSSC SC-6(4):204-213 |
| Hocevar, Yang, Trick, Epler 1985 | **Confirmed** to volume and issue: IEEE TCAD CAD-4(4); pages not in the source |
| Chua and Lin 1975; Najm 2010 | **Confirmed**: Prentice-Hall; Wiley |
| Kundert, *Designer's Guide* 1995 | Year confirmed; the source lists the successor imprint (Springer) |
| Vlach and Singhal, 2nd ed., 1994 | **Discrepancy**: the source gives Chapman and Hall, the collection Van Nostrand Reinhold. Unresolved |
| Ho, Ruehli, Brennan 1975 (marked as checked in the collection, pp. 504-509) | **Conflict**: the source gives pp. 505-509. Unresolved; check the publisher |
| The other 38 dagger entries | **Not reached.** They remain as cited from memory |

Confirmed in passing, for sources the brief or ESpice cite: Carson and Higham (SISC 40(2):A817-A847, 2018); Benk, Denk, Waldherr (J. Math. Industry 7:12, 2017); Kim, Jones, Horowitz (TCAS-I 57(7):1746-1755, 2010); Li and Shi (DATE 2005); Zhao, Han, Feng (TCAD 34(10):1639-1651, 2015); PowerRush (TVLSI 22(10):2103-2116, 2014); Pothen and Alvarado (SISSC 13(2):645-653, 1992).

## 6. Corrected bibliography with status

**Read in full** (full text served; digest read)
- Li, Shi, "An efficiently preconditioned GMRES method for fast parasitic-sensitive deep-submicron VLSI circuit simulation", DATE 2005.
- Benk, Denk, Waldherr, "A holistic fast and parallel approach for accurate transient simulations of analog circuits", J. Math. Industry 7:12, 2017 (tables not rendered).
- Carson, Higham, "Accelerating the solution of linear systems by iterative refinement in three precisions", SIAM J. Sci. Comput. 40(2):A817-A847, 2018.
- Carson, Ma, "Adaptive accuracy-driven parameter selection for the Ozaki-II scheme and its application to block LU factorization", arXiv:2612.11504, 2026.
- Demir, Liu, Sangiovanni-Vincentelli, "Time-domain non-Monte Carlo noise simulation for nonlinear dynamic circuits with arbitrary excitations", ICCAD 1994.
- Biggio, Bizzarri, Brambilla, Storace, "Efficient transient noise analysis of non-periodic mixed analogue/digital circuits" (repository copy; venue not shown).
- Kim, Jones, Horowitz, "Fast, non-Monte-Carlo estimation of transient performance variation due to device mismatch", IEEE TCAS-I 57(7):1746-1755, 2010.
- Jonsson, Lelong, "Rare event simulation for electronic circuit design", arXiv:2109.08393, 2021.
- Singhee, Rutenbar, "Statistical blockade: a novel method for very fast Monte Carlo simulation of rare circuit events, and its application" (author PDF).
- Kozhaya, Nassif, Najm, "A multigrid-like technique for power grid analysis" (author PDF; its file name suggests IEEE TCAD 2002; venue not shown on the page).
- Pothen, Alvarado, "A fast reordering algorithm for parallel sparse triangular solution", SIAM J. Sci. Stat. Comput. 13(2):645-653, 1992.
- Gulati, Croix, Khatri, Shastry, "Fast circuit simulation on graphics processing units", ASP-DAC 2009.
- Sarpe, Klaedtke, De Gersem, "A parallel-in-time adjoint sensitivity analysis for a B6 bridge-motor supply circuit", arXiv:2307.00802.
- Martínek, Carson, Scheichl, "Exploiting inexact computations in multilevel Monte Carlo and other sampling methods", arXiv:2503.05533v3.
- Zhang, Chen, Hong, Cai, "Hybrid-precision block-Jacobi preconditioned GMRES solver for linear system in circuit simulation", arXiv:2509.09139.
- Jin, Li, Bai, Wang, Lu, Liu, "Machine learning and GPU accelerated sparse linear solvers for transistor-level circuit simulation: a perspective survey", ASP-DAC 2024.
- Rai, "A technical survey of sparse linear solvers in electronic design automation", arXiv:2504.11716.
- Kim, slides on XMODEL, FAC 2014 workshop (slide title not captured).
- Grasser, PhD thesis, TU Wien, 1999, §6.2.4.
- SUNDIALS IDA documentation, mathematical considerations (rootfinding).
- SIMPLIS help, "Piecewise linear, all the time" (SIMetrix 8.1).
- Vendor pages: Synopsys/NVIDIA (Semiconductor Engineering, 22 April 2021); Synopsys blog (8 February 2022); Cadence Spectre tech tips (31 July 2023); SemiWiki on Empyrean (27 May 2019).

**Read in part**
- Dong, "Parallel algorithms for time and frequency domain circuit simulation", PhD, Texas A&M, 2010 (first half: WavePipe tables; not the projective-integration or harmonic-balance results).
- Goulet, "Parallel non-Monte Carlo transient noise simulation", M.Eng., McGill, 2021 (all but the last 4%).
- Fang, US 8,437,988; Kucherov and Moroz, US 7,302,375; Cheng and Zhu, US 7,765,497; Hellums and Hochschild, US 6,671,663 (Google Patents, first 100,000 characters each).
- Kundert, *The Designer's Guide to SPICE and Spectre*, §4.2.5 (excerpt hosted on the Designer's Guide forum; author not shown on the page).

**Abstract only**
- Zhao, Feng, GPSCP, ICCAD 2012, pp. 429-435. Zhao, Han, Feng, IEEE TCAD 34(10):1639-1651, 2015.
- Yang, Li, Cai, Zhou, PowerRush, IEEE TVLSI 22(10):2103-2116, 2014.
- Bolten, Friedhoff, Hahne, Schöps, arXiv:1912.03106. Pels, Kulchytska-Ruchka, Schöps, arXiv:2006.06544.
- Beatson, Adams, arXiv:1905.07006.
- "A W-matrix methodology for solving sparse network equations on multiprocessor computers", IEEE Trans. Power Systems 7(3) (authors and year not shown).

**Not reachable**
- Hocevar, Lightner, Trick, IEEE TCAD 1983 (DOI 10.1109/TCAD.1983.1270035): publisher page empty.
- US 9,348,957 "Repetitive circuit simulation": fetch error. Patent office PDFs in general: no text layer.
- The SIMPLIS "What is SIMPLIS" page body.

## Experiments

| Script | What it measures | Key numbers | Run time |
|---|---|---|---|
| `exp1_f32_mesh_precond.py` | On a 48×48 resistive mesh (2,304 nodes, 5 S between neighbours) with grounding swept from the round-2 synthetic values down to one pad of 1e-10 S: the condition number; plain refinement steps and f64 GMRES iterations to 1e-10 with an f32 sparse LU as the only solve; the same with a shifted f32 factor; the same plus an f64 constant-vector correction. Right-hand side b = A·x for a 1 V rail with 5% variation, so the target is attainable | Round-2 synthetic mesh: κ = 7.6e2, 2 iterations in every variant. κ = 9.3e6: 4 / 4 / 3. κ = 9.2e8: refinement fails, 15 / 5 / 3. κ = 9.2e9 and 9.2e10: refinement fails, 11 / 5 / 3. At κ ≥ 9e12 the pad vanishes in f32 and the consistent right-hand side hides it (2 / 3 / 3): the residual converges but the common-mode level is undetermined | 9.7 s |

A first version used a random right-hand side and reported 80-iteration stagnation above κ = 1e9. That was an artefact: with a solution of order κ the 1e-10 residual target is below what f64 can reach. The table above is from the corrected script; the earlier numbers are withdrawn.

`bibgrep.py` extracts matching entries from the Xyce, PETSc and SUNDIALS bibliography files (blobless clones under `bibsrc/`); it produced section 5.

## Sources

**Opened this session** (all listed in section 6 with status). URLs:
link.springer.com/10.1186/s13362-017-0042-z · past.date-conference.com/…/DATE05/PDFFILES/06F_1.PDF · eprints.maths.manchester.ac.uk/2629/1/cahi18.pdf · arxiv.org/pdf/2612.11504 · cecs.uci.edu/~papers/compendium94-03/papers/1994/iccad94/pdffiles/09c_3.pdf · re.public.polimi.it (11311/969656) · openaccess.city.ac.uk/id/eprint/1968 · arxiv.org/pdf/2109.08393 · users.ece.cmu.edu/~rutenbar/pdf/rutenbar-date07.pdf · eecg.utoronto.ca/~najm/papers/tcad02-kozhaya.pdf · cs.purdue.edu/homes/apothen/Papers/PFI-Cholesky.pdf · people.engr.tamu.edu/sunilkhatri/projects-web/papers/kanu-cktsim.pdf · arxiv.org/html/2307.00802v1 · arxiv.org/html/2503.05533v3 · arxiv.org/html/2509.09139v1 · aspdac.com/aspdac2024/archive/pdf/1E-4.pdf · export.arxiv.org/pdf/2504.11716 · em.informatik.uni-frankfurt.de/FAC14/slides/FAC14_JaehaKim.pdf · iue.tuwien.ac.at/phd/grasser/node73.html · sundials.readthedocs.io/en/latest/ida/Mathematics_link.html · help.simetrix.co.uk/8.1/simplis/…/simplis_is_all_pwl_all_the_time.htm · semiengineering.com/heterogeneous-computing-model-delivers-order-of-magnitude-performance-breakthrough · synopsys.com/blogs/chip-design/nvidia-gpu-circuit-simulation.html · community.cadence.com/…/spectre-tech-tips-gpu-integration-in-analog-circuit-simulation · semiwiki.com/eda/empyrean/259440 · oaktrust.library.tamu.edu (DONG-DISSERTATION.pdf) · escholarship.mcgill.ca/downloads/gh93h4628 · patents.google.com/patent/US8437988, /US7302375, /US7765497, /US6671663 · designers-guide.org/Forum/Attachments/chg-cons.pdf · researchwith.stevens.edu (GPSCP) · digitalcommons.mtu.edu/michigantech-p/1141 · research.buaa.edu.cn (PowerRush) · arxiv.org/abs/1912.03106v2, /2006.06544, /1905.07006 · osti.gov/biblio/7102346 · tdl-ir.tdl.org (Dong abstract) · github.com/Xyce/Xyce (circuit.bib).

**Seen as a title or link, not read:** Dong, Li, Ye, WavePipe, DAC 2008; Rhee and Glynn, "Unbiased estimators and multilevel Monte Carlo"; Shampine and Thompson, "Event location for ordinary differential equations"; Park and Barton, "State event location in differential-algebraic models"; "The stability of the partitioned inverse approach to parallel sparse triangular solution"; Sun, CMU thesis 2015 (scaled-sigma sampling); Kapre and DeHon, FX-SCORE; US 7,979,814; US 9,348,957; US 8,954,908; US 10,380,290; "Ozaki 2.5", arXiv:2609.09095; arXiv:2511.13778; Peherstorfer et al. multifidelity theory preprint; Garyfallou et al., combinatorial multigrid preconditioner; Jang et al. 2013 on XMODEL converters.

**Not verified**
- That IDA evaluates root functions on its interpolant (recollection).
- That A6's backward form is a textbook dual in systems theory (recollection).
- The Kozhaya paper's venue and year; the Biggio paper's venue.
- The supply-grid κ range 1e6 to 1e10 at its primary source.
- Every vendor GPU figure (no independent benchmark exists in what was read).
- Any GPU behaviour of L1; any real-netlist behaviour of L2.
- 38 dagger entries of `REFERENCES.md`.
- Topics in the lane not reached for lack of an open source or budget: Enright's defect control, scaled-sigma sampling, successive chord (SILCA) beyond Li and Shi's account of it, MGRIT or ParaDiag on circuits (none found), sampled or comparator noise beyond round 1's source.
