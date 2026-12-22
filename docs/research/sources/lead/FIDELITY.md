# Fidelity: what the research chose, what `main` built, and the way to 3x

Audit of `/home/claude/work/circuit-core` at `main` 8e39dfe, read-only, 2026-12-21. Every measured time below is already on file (`research/vs-ngspice/logs/*.json`, whose `profile` holds each case's 1-worker region split, and `docs/BENCH.md`); no new run was needed. The 16-core figures are estimates; `/home/claude/work/fidelity/amdahl.py` recomputes them from those logs.

**Short answer.** It is partly a cheap version, in three places:

- **The sparse factor.** ESpice's lever C1 (`perf_research/04-levers-cpu.md`) specified stage 1 (a supernode's run into one target column) and stage 2, "tiles" (SuperLU's bitwise supernode-panel update, "4x or more"). Only stage 1 was built, and ESpice's threaded and subtree refactors were left out (K6): one circuit's factor runs on one thread at 2.7x KLU's time on the mesh.
- **Nested dissection.** The research's 0.38-0.55 came from METIS. The built partitioner gives 1.03-1.40x minimum degree's pairs.
- **Reachability.** N2, B4, P2 and harmonic balance run only when pinned; B5 is never chosen; ND's counts lose on real blocks; A6 cannot run on any transient; S4 is missing.

The formulation and step control are faithful, the ladder nearly so, and P4 beats its research. Device evaluation is VerA's limit, not a shortcut.

## 1. The fidelity table

Notes: r1 to r4 are the research rounds; the brief is `out/circuit-core-build-prompt.md`; IDs in brackets are `docs/DECISIONS.md` entries; "req" is `docs/REQUESTS.md`.

| # | Algorithm | Research specified (source; why it won) | Built (files) | Verdict: what is missing, and its cost | Complete version (reference) |
|---|---|---|---|---|---|
| 1 | Charge/flux MNA, linear elements stamped once per step, pull assembly | Brief 3 and 4.2-4.4. F03 is the only technique that registered: tableau costs 4.7-6x the factor work (r3). ngspice spends 21-29% of thin decks restamping RC | `technique/charge_flux_mna.zig`, `kernel/pull.zig` [T2, T4, A1] | **complete** | n/a |
| 2 | Newton with junction and MOS limiting | ngspice `niiter.c`, `*load.c` (start at MODEINITJCT) | `nonlinear/newton.zig`, `kernel/limit.zig` [C6, C7] | **simplified.** No junction start: the contract has no `seed` (req 29). Ladder pinned, plain Newton quits after 2-3 iterations where ngspice converges in 30 (finding 3) | `niiter.c` INITJCT/INITFIX; a contract `seed` (VerA) |
| 3 | Continuation ladder | `cktop.c`: dynamic gmin, then Gillespie source stepping | `nonlinear/continuation.zig`, `homotopy.zig` [C1-C10] | **simplified.** No 100-iteration floor (C2); no `new_gmin` or OPtran (C3). On ngspice's own ladder the core runs at 0.28-0.89x ngspice | `cktop.c` as written |
| 4 | Gilbert-Peierls LU, frozen-pattern replay (numeric kernel) | Brief 3 and 4.6. ESpice C1: stage 1 runs, stage 2 tiles, bitwise, compute-bound, ">=4x". Real fronts 615-3,521 wide, rank-k with k 24-741 (r4) | `sparse_lu/replay.zig`, `front.zig` [K6, K11, K12] | **simplified.** Stage 1 only: one target column per pass, 4 rows a vector even on AVX-512. Fundamental supernodes only, used only when one is at least 16 wide. No tiles, no threads, no flat tape (K6). Each batch's first factor is a fresh pivoted one (K2). Cost: 11.5 ms a mesh factor at 1.16 ns/pair against KLU's 4.3 ms; at best 0.48 ns/pair (thick); 8-20 ns/pair on thin factors | C1 stage 2 (Demmel et al. 1999, 2-D blocking); ESpice `subtree.zig`; NICSLU and Basker for threads |
| 5 | Ordering and symbolic step | KLU's BTF + AMD; ESpice `order.zig` | `transversal.zig`, `minimum_degree.zig`, `symbolic.zig` [K1, K5] | **simplified.** Leading block only, not Tarjan's BTF (consistent: the research closed BTF on post-layout). Symbolic step: 69 of the 10k chain's 250 ms, against KLU's 1.1 ms reorder (finding 4; parity) | KLU `btf`, `amd` |
| 6 | Trapezoid and Gear-2, ngspice step control | `cktterr.c`, `dctran.c` | `integrate/policy.zig`, `coefficients.zig` [T3] | **complete.** The same points, rejections and iterations as ngspice on every case | n/a |
| 7 | Work per accepted step | ngspice accepts on its last iteration's load | `analysis/tran.zig`, `assembly.acceptStep` | **different.** One more device evaluation per accepted step: 28% of evaluations (822 against 589 a transistor) (parity) | the last load's charges |
| 8 | DC sweep | `dctrcurv.c`: each point starts from the last | `analysis/dc.zig` [SS5] | **different.** Every point is a cold lane: 9.0-9.1 evaluations a transistor against 2.1-3.5, so 0.10-0.21x (req 31; parity) | warm segments, one per worker |
| 9 | AC | A04: `G + jwC` on the operating point's order | `analysis/ac.zig`, `small_signal/` [SS1, SS3] | **complete** in method. Factor plus solve take 12.9 + 4.9 ms against KLU's 4.5 + 2.5. Cause not profiled; likely lanes leaving the `G` order, since complex lanes replay on trial only where no pivot deviates (K23) | KLU `klu_z_refactor` |
| 10 | Noise | A05; noise as incidence plus S(x) | `analysis/noise.zig` [SS9] | **simplified.** Thermal and shot noise only; no flicker, because the contract's `noise` takes no frequency | VerA V18 |
| 11 | Sensitivity | A05 adjoint | `analysis/sens.zig` [SS10] | **simplified.** Linear elements only; device fields read NaN (req 33) | contract `df/dp` |
| 12 | Pole-zero | A04: QZ | `analysis/pz.zig`, `dense_eigen.zig` [SS8] | **different.** Dense shift-and-invert QR, refused above 200 unknowns | QZ (Moler-Stewart); shift-invert Arnoldi on the sparse factor |
| 13 | Transfer function, S-parameters | A04 | `tf.zig`, `sp.zig` [SS7] | **complete** | n/a |
| 14 | Shooting | A08; matrix-free Newton-Krylov | `steady/shooting.zig`, `periodic/flow.zig` [P2, P3] | **simplified.** Dense monodromy update (up to 2,000 unknowns), trapezoid only (stiff modes near -1), no matrix-free GMRES | Telichevesky, Kundert, White 1995; `linear/gmres.zig` exists |
| 15 | Harmonic balance | A07 §7, r3 P1 | `periodic/balance.zig` [P4] | **complete** in method: FGMRES with a mean-Jacobian preconditioner. Runs only when pinned | n/a |
| 16 | **Item 1, nested dissection** | 0.38-0.55 of AMD's flops on six sky130 designs of 73k-795k unknowns, with METIS (`pymetis.nested_dissection`, r4 `bigdesigns/lib.py`) | `nested_dissection/` [K14] | **different** (a weaker partitioner). 1.03-1.40x minimum degree's pairs on six real blocks (lower only on one synthetic array, 0.88x); symbolic step 3x minimum degree's. Pinned on the mesh: 1,165 against 681 ms | METIS 5.1 `ometis.c`: two-sided node-FM refinement, several initial separators, graph compression, MMD leaves |
| 17 | **Item 2, B5** | TR-BDF2 chosen by cost; events on the dense output; defect audit with a charge ledger. 2.0-3.7x fewer steps (toy) | `integrate/step_machine.zig`, `dense_output.zig`, `defect.zig` [T10, T11, R5-R7] | **simplified.** All parts built; 1.53-1.91x fewer steps at matched accuracy. Never chosen: admission needs `Features.digital_share`, which nothing fills | fill `digital_share` from the digital instances |
| 18 | **Item 3, A6** | A backward sweep over a stored transient, with event records (r1 A6; brief 2.5) | `integrate/adjoint_noise.zig`, `trajectory.zig` [SS11] | **simplified.** Backward Euler only (the transient is trapezoid or Gear-2); no event jumps; the transient records no trajectory (req 32), so nothing runs it | r1 `e1_noise_mc.py`; a trapezoid adjoint; saltation matrices |
| 19 | **Item 4, B4** | Multilevel Monte Carlo on a shared factor, point sets, an importance-sampling plug-in, Sobol as an option (X4) | `estimate/`, `operating_point.Batch.chord` [R9, R16, RM8] | **simplified.** Estimator and shared-factor chord built, pinned only. No Sobol; importance sampling is one weight function | Giles 2008; Owen scrambling; mean-shift IS |
| 20 | **Item 5, N2** | Torn mesh factored in f32 as a preconditioner, lumped coupling, f64 FGMRES, direct fallback. 6.8-17.5x by counts | `torn_krylov/` [TK1-TK8] | **simplified.** Every part built and proven: 2.5-2.9x wall over minimum degree on the bench's BSIM4 mesh. Runs only when pinned: g and the scaled condition are never measured before planning (TK8). The comparison's pinned run: 764 against 681 ms | TK8's trial solve at the symbolic step |
| 21 | **Item 6, P1 and P2** | Bit-equal keys; P2 13x and 2.1x fewer evaluations (toy) | `nonlinear/bypass.zig`, `assembly/bypass.zig` [RM1-RM4] | **complete.** Pinned by its own kill lines: P1 skips 0.06-4.7% on BSIM4; P2 takes 12% off a transient chain and adds 8-11% on sweeps | n/a |
| 22 | **Item 7, P4** | Strongly connected components in wave order, then Newton; 4-9 evaluations an instance (toy) | `nonlinear/wave_order.zig`, `operating_point/waves.zig` [RM5, RM6] | **complete.** The DC graph comes from two probe evaluations, not the device's DC pattern (+2 evaluations an instance; 22b). 0.92x, 3.0x and 9.7x ngspice on chains of 100, 1k and 10k. Its rule picks it on the mesh, where the ladder is 1.4x faster (parity) | contract DC pattern (VerA) |
| 23 | **Item 8, S4** | Warped envelope: 127 against 6,281 iterations (VCO toy) | `integrate/warped_envelope.zig` | **missing** (`NotBuilt`, P13) | Narayan and Roychowdhury 2003; r3 `s2_envelope.py`; `periodic.Balance` plus a slow BDF2 term |
| 24 | **Item 9, H1 gate** | Decided 9 of 20 ESpice decks | `plan/place.zig` | **complete** | n/a |
| 25 | Solve forms (hook to build) | F1, X1, L1; partitioned inverse with 16x fewer steps | `solve_forms.zig`, `schedule.zig` [K16, K17, TK7] | **simplified.** Partitioned inverse without reordering: 12,868 factors against 1,691 levels. The planner's choice never reaches a session | Alvarado and Schreiber 1993 |
| 26 | Dense-front kernel | Native, f32 and exact-product versions behind one interface (4.6) | `front.zig` | **simplified.** A matrix-vector product per target column (row 4). Exact product is a known gap, as the brief allows | BLIS-style register-blocked microkernel |
| 27 | Factor cache | Brief 4.6 | `linear/cache.zig` [K15] | **complete** for one block (req 36) | n/a |
| 28 | Trajectory store | Brief 4.6 | `integrate/trajectory.zig` [R8] | **simplified.** Built; nothing fills it | req 32 |
| 29 | SIMD lanes and the pool: "every FLOP" | Brief 1 and 4.3 | `exec/pool.zig`, `run.zig`, `kernel/library.zig` [A2] | **simplified.** Evaluation and assembly use the workers; one circuit's factor and solve use one thread. Waking a worker takes 20-24 µs. BSIM4 chunks are 57 elements, so 100 transistors use at most 2 workers | `subtree.zig`; A2's spin body (9c2599b) |
| 30 | Events, dense output, defect | Brief 4.7, O-TI | `events/`, `integrate/` | **complete** | n/a |
| 31 | Circuit classes as index sets | Brief 4.2 | `core/classes.zig` [TK1] | **complete** | n/a |
| 32 | Planner, machine file, calibration | Brief 4.9 | `plan/`, `calibrate/` | **complete.** `threads` has no measured row | n/a |
| 33 | Bench and probe | Brief 4.11 | `bench/`, `probe/` | **complete** | n/a |
| 34 | Contract requests of the registered items | Brief 4.4: residual-only entry, class id, DC pattern, latch-free charge, per-point `ddx`, region signature | `DEVICE_INTERFACE.md` §7 | **missing** (VerA's side) | VerA V6, V20, 22b |
| 35 | Production-model evaluation | r4: dual `evalQ`; values-only 0.56-0.62; sorted batches 1.9-2.7x at width 4 once `ddx` is per point | `src/vera/`, `kernel/library.zig` [M7; req 44] | **simplified**, forced by VerA: width 1, dual numbers. Per evaluation: 951-1,155 ns at DC and 722-935 ns in a transient, against C BSIM4's 466-695 ns including its stamps | V6, V20; symbolic derivatives in place of full dual lanes |

**Counts:** 13 complete, 16 simplified, 4 different, 2 missing (35 rows).

## 2. The 3x plan

**Assumptions.** Target: 16 physical cores without SMT siblings, AVX-512 with two FMA ports, about 8 DDR5 channels. Baseline: single-threaded ngspice 45.2 with KLU, as measured; ngspice built with OpenMP parallelises BSIM4 loading, which would shrink every transient margin below. Ratios measured on this 2-vCPU host carry over. Each case's 1-worker region times are scaled to its median and multiplied by the factors below; time no region claims counts as serial.

**Fixes and their factors** (the work list's numbers):

- **W0 (parity, in flight):** evaluations ×0.72 on chains and ×0.68 post-layout (finding 1's counts); sweeps warm at 2.3 or 3.9 evaluations a point instead of 9, each segment's first point cold; mesh iterations 50→26 (40 if only the planner's rule is fixed); symbolic ×0.33.
- **W1, evaluation across 16 cores:** 14x at 1k or more instances, 10x at 100-200. Basis: BSIM4 evaluation is compute-bound (about 1 µs and 1 KB an element); a second vCPU gave up to 1.77x here; the pull design removes the 18% reduce and 11% spin that held ESpice to 3.3x at 8 threads. It needs a sub-µs fork and join (A2 measured a spinning run at 0.93 µs).
- **W2, converge** ×0.1: `limitedLanes` walks every device unknown each iteration (285 ms of the 10k transient).
- **W3, thick factor (mesh):** tiles at 0.2 ns/pair (0.48 with stage 1 today; C1's ">=4x"), METIS-quality ordering at 0.7x the pairs, tree-parallel factor 3x. **W5**, thin factor, ×0.5. Lane-parallel factors 8x for sweeps and AC; **W6**, the complex factor at KLU's rate.
- **W7, P4:** one call per wave, ×0.62 per evaluation (951 against 1,546 ns). **W8:** sweep per-lane costs across cores; `ac_cs_1001`'s fixed costs ×0.5. **W9:** step passes 4x at 1k or more unknowns. **W10:** assembly 8x (3x on small circuits).
- **W11, VerA:** evaluation ×0.45 (sorted batches 1.9-2.7x; one divide per `div`).

| Case | ngspice; core 1w, ms (ratio) | Measured split, 1 worker, ms | 16 cores, core fixes: ms (ratio) | + W11 VerA | 3x? |
|---|---|---|---|---|---|
| `op_chain_100` | 2.02; 2.21 (0.95) | evaluate 0.94, symbolic 0.55, assemble 0.22, unattributed 0.20 | 0.95 (2.1) | 2.7 | **No**: P4's 5 sequential evaluations a transistor plus fixed costs. Honest target 2-2.5x; 3x also needs symbolic and set-up near KLU's scale |
| `op_chain_1k` | 63.5; 20.8 (3.0) | evaluate 14.5, symbolic 4.8 | 7.8 (8.1) | 12.9 | yes: W0, W7, W1 |
| `op_chain_10k` | 2,423; 249 (9.7) | evaluate 158, symbolic 69 | 90 (27) | 41 | yes, already |
| `tran_chain_100` | 40.2; 75.0 (0.54) | evaluate 63.0, assemble 5.6, converge 2.3 | 9.6 (4.2) | 5.7 | **thin**: W0 plus W1 at 10x on 100 instances; at 5x it is 2.85x. W11 makes it safe |
| `tran_chain_1k` | 520; 773 (0.67) | evaluate 664, assemble 55, converge 22 | 62 (8.4) | 12.0 | yes: W0, W1, W2 |
| `tran_chain_10k` | 7,638; 9,657 (0.79) | evaluate 7,648, assemble 1,261, converge 285, unattributed 188 | 827 (9.2) | 12.5 | yes: W0, W1, W10, W2 (7.0x if evaluation scales only 8x) |
| `tran_post_200` | 121; 151 (0.80) | evaluate 105, assemble 13.4, factor 8.7, solve 6.5 | 32 (3.7) | 4.3 | **thin**: W0 plus W1. Thin factor and solve (8.9 ms after W5) and step passes stay serial |
| `tran_post_2k` | 2,308; 1,656 (1.39) | evaluate 1,151, assemble 169, factor 89, solve 66 | 176 (13.1) | 15.8 | yes |
| `dc_sweep_64` | 14.6; 68.6 (0.21) | evaluate 62.0 | 3.4 (4.3) | 7.2 | yes: W0 warm segments across cores |
| `dc_sweep_1024` | 134; 1,386 (0.10) | evaluate 1,153, assemble 131, solve 30, unattributed 22, schedule 21 | 40 (3.4) | 4.9 | **thin**: needs W8. With the unattributed 22 ms and the lane gather serial, 1.8x |
| `ac_cs_1001` | 0.88; 0.40 (2.2) | factor 0.08, schedule 0.06, assemble 0.05, output 0.04, symbolic 0.03 | 0.12 (7) | 7.8 | yes, by trimming fixed costs (W8), not by threads; under a millisecond, so noisy |
| `ac_amp_100` | 17.9; 24.4 (0.74) | factor 13.0, solve 5.0, assemble 3.5 | 4.3 (4.1) | 4.8 | yes: W6 and frequencies across cores |
| `op_mesh_1k` | 183; 681 (0.27) | factor 570 (50 factors), evaluate 69, symbolic 16, solve 12 | 25 (7.4) | 7.9 | **yes, only with all of W3** |

The mesh builds up as Newton parity alone 312 ms (0.59x), + tiles 67 ms (2.7x), + METIS ordering 52 ms (3.5x), + tree-parallel factor 25 ms (7.4x); with only the ladder rule fixed (40 iterations) and all the factor work, 35 ms (5.3x).

**Summary.** On a 16-core AVX-512 host, 12 of 13 cases reach 3x with core work alone; `op_chain_100` (a 2 ms run) does not. Three margins hang on one fix each: `tran_chain_100` on the pool's fork and join, `tran_post_200` on the thin factor and step passes, `dc_sweep_1024` on per-lane fixed costs. VerA's batching (W11) adds margin everywhere. Every 16-core number is an estimate until measured on such a machine.

## 3. Ordered work list

| # | Scope | Files | Expected gain (basis) | Oracle | Depends on |
|---|---|---|---|---|---|
| W0 | Parity's five items: one evaluation fewer per accepted step, warm sweeps, the P4 rule and Newton's start, symbolic cost, AC across workers | `cc-parity` | Above; transients ×0.68-0.72 evaluations | ngspice's grid exactly; tolerance-class sweep check | in flight |
| W1 | Pool for real cores: a bounded spin (A2's 9c2599b body); chunks sized from the measured fork and join, so 100 instances split 16 ways; `threads` priced from measured scaling rows | `exec/pool.zig`, `kernel/library.zig`, `plan/machine.zig`, `calibrate/host.zig` | Evaluation 10-14x on 16 cores (basis above) | 1 against N workers bitwise (existing) | **owner: rent a 16-core AVX-512 host** |
| W2 | Limit kernels emit a per-chunk "moved" flag; delete `limitedLanes`' per-entry walk | `device/assembly/root.zig`, `kernel/limit.zig`, `kernel/library.zig` | converge 3%→0.3% (285→about 30 ms, 10k chain) | bitwise; converge counts | none |
| W3 | Thick factor: (a) C1 stage 2 tiles, bitwise because each entry's subtractions stay in step order with no FMA, at AVX-512 width 8; (b) relaxed supernodes, exact up to the sign of a zero (log it as A1 did); (c) ESpice `subtree.zig` for thin and separator-level parallelism for thick | `sparse_lu/front.zig`, `replay.zig`, `symbolic.zig`, new `parallel.zig` | Mesh factor 11.5→about 0.5 ms; thick post-layout 4x+ (C1) | the column walk bitwise; width 1 | none (W4 adds to it) |
| W4 | METIS-quality nested dissection: two-sided node-FM refinement, several initial separators, compression, MMD leaves; then the admission by counts | `nested_dissection/` | Pairs 1.03-1.40x→0.49-0.55x of minimum degree's on the six sky130 blocks (r4); about 0.7x on the mesh (argued) | fill against r4's pymetis counts on `gpio_control_block.pattern` and the six designs | none |
| W5 | Thin factor: ESpice's flat slot tape under about 2k pairs | `sparse_lu/replay.zig` | Thin factor and solve ×0.5 (argued: 8-20 ns/pair is per-column overhead) | bitwise | none |
| W6 | Complex factor: count fallbacks on `ac_amp_100`; an exact trial for complex lanes (the deviation test inside the replay, K23's alternative); lane blocks for more than 64 lanes | `sparse_lu/root.zig`, `pivot.zig`, `small_signal/order.zig` | 12.9→about 4.5 ms (KLU) | each frequency bitwise its one-point sweep | profile first |
| W7 | P4: one evaluation call per wave (1,546→951 ns per evaluation) | `operating_point/waves.zig` | op chains: evaluation ×0.62 | the acceptance test unchanged | none; the DC pattern (22b) is VerA's |
| W8 | Fixed costs: attribute the sweep's unattributed 22 ms; per-lane gather (21 µs a lane) across cores; trim the session, schedule, symbolic and output on tiny circuits | `run/root.zig`, `sched/`, `analysis/dc.zig` | `dc_sweep_1024` 1.8→3.4x; `ac_cs_1001` and `op_chain_100` about 1.5x | counts; bytes | W0 |
| W9 | Step passes (charges, rates, bound, the 8 planes committed, output) fused into fewer sweeps, all on the pool | `analysis/tran.zig`, `integrate/` | 6-7% of post-layout transients→about 2% | bitwise, 1 against N | none |
| W10 | Assembly: reduce each chunk's slots on the worker that evaluated it, or a wider slot pass | `kernel/pull.zig`, `reduce.zig` | assemble 7-13%→1-2% | the existing reference suite | W1 |
| W11 | VerA: `ddx` per point (V6) for `batch_ok` and sorted batches; one divide per `div` (V20); symbolic derivatives in place of full dual lanes; `seed` (MODEINITJCT); DC pattern (22b) | VerA | evaluation ×0.45 (r4: 1.9-2.7x sorted; 16-19% divides) | width 1 bitwise; finite differences | **owner: VerA and device interface** |
| W12 | The rest of §1's rows, made complete and reachable: N2's trial solve (TK8), B5's `digital_share`, A6 on a recorded trapezoid/Gear-2 trajectory with events (req 32), S4 (P13), B4's Sobol and IS, matrix-free shooting, sparse pole-zero, flicker, device `df/dp` | as in §1 | Off the 3x path, except N2: 2.2-2.9x on meshed post-layout | each item's own oracle (brief 4.10) | W4 before ND becomes a default |
| W13 | Ladder parity: NIiter's floor as an option, `new_gmin` | `continuation.zig` | Iterations on hard operating points (the mesh at 26 rather than 40) | ngspice 45.2 fixtures | W0 item 3; W11 `seed` |
| W14 | Measure: the comparison at 1, 4, 8 and 16 workers on the rented host; `klu_flops` on `op_mesh_1k`, to split ordering from kernel rate | `research/vs-ngspice/` | Turns every estimate here into a number | n/a | **owner: machine** |

**Order:** W0 → W2, W7 (small, local) → W3 with W5, then W4 (the mesh and post-layout) → W6 → W1, W10, W9 and W8 (they need the 16-core host to tune) → W14 → W12 and W13. W11 runs in parallel, at VerA.

## Decisions for the owner

1. **Rent a 16-core AVX-512 host (W1, W14).** Nothing here was measured on separate cores; this host's two vCPUs behave as one core's two threads, on which A2's spin lost.
2. **The VerA changes (W11).** They are the only route to `op_chain_100` at 3x and the margin everywhere else. They change the device interface: `ddx` per point, `seed`, the DC pattern, symbolic derivatives.
3. **The comparator.** Is it single-threaded ngspice as measured, or ngspice with OpenMP BSIM4 loading? The second makes the device-bound transients depend on W11.
4. **Pinned-only items.** Should N2, B5 and B4 stay pinned-only until W12 measures their inputs, or may the planner choose them at their registered admission now?
