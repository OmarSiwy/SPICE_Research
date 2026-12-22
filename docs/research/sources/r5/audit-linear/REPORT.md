# Hot-path audit, scope `linear`

Code: `cc-audit` at c7fc7d8 (`main` + parity + factor stage 2 + ordering); nothing in `src/` changed. Host: 2 vCPUs of one Sapphire Rapids core, 3.8 GHz when quiet, 2 MB L2, shared with six other agents. Times are the least of several alternated processes unless marked. Tools: `cc-audit/research/hotpath/linear/` (uncommitted) and the scripts and `logs/` beside this file.

**Not measured: simulated branch mispredictions and D1/LL miss rates.** My callgrind command was refused by the session's auto-mode permission check, and there is no `perf` on this host. I did not route around the refusal. Branch verdicts therefore rest on disassembly, and cache verdicts on layout plus timed A/B. If the lead wants those two numbers, someone with permission must run valgrind on a `-Dcpu=x86_64_v3` build.

## 0. Bugs in the code (these outrank the rest)

1. **`tf` crashes and `sens` is refused on circuits where P4 is admitted.** Both declare `family = .operating_point`, so `plan/place.zig:185` gives them `initialiser = wave_order`; neither context has an `initialiser` field, so `run/root.zig:396` refuses the query. `sens` comes back `failed`, `not_built = .initialiser`: seen at 2, 4, 6, 8, 10, 12, 16, 20, 50 and 100 BSIM4 transistors. For `tf`, `run` then calls `tf.publish` (`tf.zig:193`) on zero points, its assertion `points.len == 3` is undefined in ReleaseFast, and the process dies with SIGSEGV (gdb backtrace: `runSession` root.zig:555, `tf.publish`, `dupe`). Pinning `initialiser=continuation` makes both run. `main` has the same `proven` entry in source; I did not run it there. Fix: admit P4 only where the analysis's context carries it, and publish nothing for a row that did not run. `noise.publish` and `sp.publish` hold the same kind of assertion (read, not triggered).
2. **`pz` fails on any cascade of three or more stages.** The zeros' pencil is shifted by sigma = |A|/|B|, and its last pivot is the transfer function at that very high frequency. Each stage attenuates, so it falls under the `1e-12 * largest` test at all four shifts, and `SingularPencil` discards the row, valid poles included. The core completes at 1 and 2 inverting stages and fails at 3, 4, 5, 6, 8, 10 and 50. `pz_cascade.py`, a linear model of the same rule, breaks at the same count (least zeros' pivot 1.5e-10 at two stages, 9.9e-15 at three; poles never below 4e-2). Fix: publish poles independently of zeros; for zeros use QZ, or a pivot test relative to each column.
3. **AC sensitivity evaluates devices for parameters it then reports as NaN.** `sens.respond` makes `1 + 2 * total` operating points over every parameter, declared or not. At 20, 50 and 100 transistors: 0.21, 0.56 and 1.29 s, peak 208, 532 and 1,110 MB. At 100 transistors the published columns are 2,798, of which about 150 (sources, R, C) can be declared. Fix: lanes for declared parameters only, about 18x fewer.

## 1. Heavy functions and their shares

Percent of the run, 1 worker, this host (median of 3 processes under load; `shares.py`):

| Case | factor | solve | symbolic | | Case | factor | solve | symbolic |
|---|---|---|---|---|---|---|---|---|
| op_chain_100 | 0.4 | 1.7 | 28.6 | | tran_post_2k | 5.1 | 3.7 | 1.1 |
| op_chain_1k | 0.1 | 2.2 | 26.2 | | dc_sweep_64 | 1.1 | 0.9 | 2.4 |
| op_chain_10k | 0.1 | 3.5 | 21.8 | | dc_sweep_1024 | 1.0 | 1.1 | 0.4 |
| tran_chain_100 | 0.8 | 0.8 | 0.9 | | ac_cs_1001 | 10.6 | 5.6 | 9.0 |
| tran_chain_1k | 0.6 | 0.4 | 1.0 | | ac_amp_100 | 23.7 | 13.1 | 10.4 |
| tran_chain_10k | 0.7 | 0.4 | 0.8 | | **op_mesh_1k** | 0.8 | **84.2** | 3.7 |
| tran_post_200 | 5.3 | 3.6 | 0.9 | | | | | |

- On the chains `symbolic` is mostly `charge_flux_mna.unknowns` (55 ms on op_chain_10k), not this scope: minimum degree with its walk is 0.66 ms there. For `audit-loops`.
- Outside the 13: `noise` (output 43-49%, factor 27%), `sp` (factor 42%, solve 34%), harmonic balance (solve 51-63%), shooting (solve 28-61%), `pac`/`pnoise` (solve 40-63%), `pz` (factor 75%), `tf` (symbolic 46%), DC `sens` (output 24-35%, solve 16%).

## 2. Verdicts

P pass, R pass with reason, **F** fail, - not applicable. "Pf" is software prefetch.

| Function | Branch | Layout | Pf | SIMD | Threads | Alloc |
|---|---|---|---|---|---|---|
| Tile replay (`tile`, `tileRectangle`) | P | P | R: +1 to 6% past L2, -2 to 3% inside | R: kernel at peak, whole at 15-21% | **F**: serial (`parallel.zig` in progress) | R: alignment |
| Column walk, 1 lane (`refactorLanes`) | P | **F**: reloaded pointers | R: no gain | R: serial chain | R: depth = n | P |
| Supernode runs, 1 lane (`front.subtract`) | P | P | R: no gain | **F**: triangle scalar, rectangle 4 wide | as tiles | P |
| Lane replay and solves (W8, 64+ lanes) | P | **F**: strided groups | R: layout fixes it | P: 100% packed | P: segments (AC); **F** (noise, sp) | **F**: 16-byte aligned |
| Fresh pivoted factor (`pivot.factor`) | **F**: DFS | **F**: walks every edge | R: hurts, 0.89-0.94x | **F**: scalar | **F**: serial | **F**: per fallback |
| Solves, 1 lane | P | P | R: no gain | R: serial chain | R: 0.06-0.2 ms | P |
| Symbolic walk (`Walk.reach`) | **F** | **F**: no pruning | R: 0.83-1.04x | - | R: 0.6-7 ms once | R |
| Minimum degree | R: graph | R | R: 0.97-1.14x, noise | - | R: once | P: one slab |
| Nested dissection | R: graph | not A/B'd | not A/B'd | - | R: chosen rarely | not counted |
| Torn Krylov (own iterations) | P | P | - | **F**: f32 mesh factor scalar at 1 lane | **F**: serial at 1 lane | P |
| GMRES | P | P | R: sequential | R: 1-lane dot is strict-order scalar | **F**: under 64 lanes | P |
| `apply` | P | **F**: a pass per lane group | R: 0.95-1.05x | P at 8+ lanes | **F**: under 64 lanes | P |
| `admittance.fill` | P | R | - | **F**: scalar per lane | P in AC; **F** in noise, sp | P |
| Spectral transforms, `derive` | P | **F**: `(k*n) % S` per term | - | **F**: scalar + integer divide | **F** | P |
| `solveDense`, `dense_eigen` | P | R: column strides in QR | - | **F**: scalar | R: n <= 200 (pz) | P |
| `dense_lu.factorLanes` | P | P | - | P at 8 lanes, **F** at 1 | P | P |
| `noise` output | P | **F**: strided by frequency | R: transpose | **F**: scalar | **F** | **F**: faults |
| AC / `sp` sweeps | P | P / **F** | - | P | P / **F** | **F**: 16 per segment / faults |
| `sens` DC | P | R | - | **F** | **F**: one solve per parameter | P |
| Shooting `carry` | P | **F**: one column at a time | - | **F** | **F** | P |
| Harmonic balance | P | as above | - | **F** | **F**: 17-33 lanes is one chunk | **F**: ~16 per Newton iteration |

**Evidence common to rows**

- *Branches.* Pair loops hold only back edges and, in the unrolled bodies, trip-count tests (empty column, odd tail). Pivot checks fold into masks. The value- or graph-dependent branch is the depth-first search's `mark[child] == stamp`.
- *SIMD.* No FMA (bitwise rule), so peak is 16 flops a cycle. The 8x8 tile kernel is 8.1 cycles for 128 flops by llvm-mca: 99%. The complex W8 pair loop is 15.7 flops a cycle in the core. Zig 0.17.1 left every plain `for` over f64 that I disassembled scalar: that is the cause of most SIMD fails here.
- *Bytes.* 1 and 2 workers give the same answer hash on ac, noise, sp, hb, pss, pac, pnoise, sens, both mesh solvers and tran_post_200.
- *Working set.* 12 bytes per L or U entry and lane (8 value, 4 index). Post-layout 2k 0.4 MB, mesh 2.5 MB, 4k mesh 16 MB; 64 complex lanes of amp_1k are several MB.

## 3. The fails, by cost

**1. The fresh pivoted factor: about 80% of `op_mesh_1k`.** The planner now picks torn-Krylov. Its 41 solves take 221 iterations and **10 fall back** to the direct factor inside the `solve` region (478 of 570 ms). Pinned to sparse LU, the mesh takes 16 successful fresh factors in 51 iterations, and 1,090 of 1,290 ms is factor. One fresh factor costs 24 ms against 1.3-1.4 ms for a tile replay (17x); on a 4k-transistor mesh 280 against 14 ms. So **neither the tiles nor `parallel.zig` touch what dominates the mesh today.**
   - Cause: cycle counters inside `pivot.factor` put 66-73% in `Walk.reach`, which visits every L entry of every reached column: as many visits as pairs.
   - Fix A, measured: symmetric pruning (Eisenstat and Liu; what KLU does). Fresh factor and its trial **1.84x** (mesh), **2.44x** (4k mesh); symbolic step 1.84x and 2.47x; L bit-identical on all four patterns tried. It costs 5-10% on thin chains, so gate it on pairs per step. An exact tie in the pivot search could resolve differently, because the finish order changes.
   - Fix B, argued: a replay is bitwise the fresh factor up to the step that fails, so resume there instead of starting again.
   - Fix C, policy: ngspice's `SMPluFac` calls `klu_refactor` and reports only a singular matrix, with no threshold test on a reused pivot. The core re-pivots at `pivrel` 1e-3. Count which steps fail before deciding.
   - Also: a new seat rebuilds the tile plan (2.5 ms, two replays) and its planes.

**2. Lane groups stride through a wide batch: 2 to 6x on everything over 8 lanes that leaves L2.** Planes interleave all lanes, but `groups.run` sweeps the whole structure once per 8 lanes, so each pass touches one line in 8 (64 lanes) or in 125 (1,001). Same body at `Lanes(f64, 64)`, which the lane family already allows, µs per lane:

| 64 lanes | W8 (today) | W64 | |
|---|---|---|---|
| amp_1k complex factor / solve | 36.2 / 17.5 | 8.4 / 7.1 | 4.3x / 2.5x |
| tran_post_2k real factor / solve | 245 / 202 | 79 / 34 | 3.1x / 5.9x |
| ac_amp_100 complex factor / solve | 1.02 / 0.80 | 0.87 / 0.51 | 1.2x / 1.6x |

   On the 1,000-transistor AC sweep, factor and solve are 39 + 25 of about 147 µs a frequency. `noise` and `sp` never got AC's 64-lane segments and pay 94 + 39 and 93 + 78 µs. Fix: add W64 to `exec.Width` (or loop lanes innermost), and give noise, sp and sens the AC segment driver. I did not hash the W64 output; the width suite must cover it.
   `apply` has the same fault: lanes innermost gives 2.5x at 17 lanes and 4.5x at 64, bits equal.

**3. `noise`: the output loop is 43-49% of the sweep and page faults about 37%, overlapping.** For amp_1k at 1,001 frequencies the output is 175 of about 400 µs a point: scalar, and `adjoint[row * frequencies + f]` jumps a line per source. The planes for all frequencies at once cost **115,500 page faults**; at the 1.3 µs measured per fault (32 ms of system time over 24,400 faults) that is about 150 ms of 405, overlapping the regions above. Fix: per-segment sweep, output computed while the segment is in cache with frequencies as lanes, density read once per source.

**4. Harmonic balance, PAC, PNOISE: scalar O(S²) transforms with an integer remainder per term.** `forwardReal` runs at about 1 flop a cycle. A precomputed table and harmonics as lanes give **9.3x** at 17 samples and **13.8x** at 65, bits equal (sums stay in sample order). By flop counts, the transforms and `derive` are about 60% of the solve region, so hb_100 would go from 907 to roughly 580 ms (estimate). Everything in it is serial: 17-33 lanes is under one 64-lane chunk.

**5. Shooting carries one sensitivity column at a time.** `flow.carry` calls the 1-lane solve n times a step; solve is 61% of pss_100 (50 of 82 ms). `solveShared` already solves many right-hand sides on one factor. Per right-hand side, 1 lane costs 118 µs on tran_post_2k's pattern against 45 at 8 lanes and 34 at 64 (per-lane factors, so shared is a bound): about 2.5-3.4x. The same applies to `sens`.

**6. Scalar dense kernels.** `solveDense` 0.95-1.4 flops a cycle; an 8-wide row update gives 2.1x, bits equal. `dense_eigen` the same (75% of pz_100, 10 ms).

**7. Pointers reloaded in the innermost loop.** `replayPlanes` passes `*Numeric` and `*Symbolic`, whose slice headers the f64 stores may alias, so the thin factor reloads `lower_steps.ptr` and `lower.ptr` for every pair and multiplies by a run-time lane count (disassembly, 0x1108be0). Copying the headers to locals and calling with a constant lane count of one: **1.22-1.24x** on three thin patterns, bits equal. About 1% of tran_post_2k, for ten lines.

**8. Alignment.** `gpa` is glibc malloc, so large planes start 16 bytes past a line and every 64-byte vector crosses one. Aligned to 64: tiles 1.06-1.08x, 8-lane factor 1.06-1.34x, solves 1.02-1.05x.

**9. Tile replay, second order.** 2.4 (mesh) to 3.4 (4k mesh) flops a cycle, against 15.8 in the kernel. A quarter of the mesh's lane-pairs are outside the register-blocked rectangle (triangle 13%, tail rows 6%, the tile's own steps 6%) and L is divided one entry at a time. Packing the divide gives 1.07x, bits equal. Supernode runs at one lane: four 8-wide registers and a packed triangle give 1.12-1.18x.

**10. Small allocations.** Below.

## 4. Prefetching

**Software prefetch earns nothing in this scope on this host.** Unchanged copies ran at both ends of each series; the 1-lane copies were also timed after a 12 MB flush.

| Stream | Case past L2 | Result |
|---|---|---|
| Next source column, 1, 2 or 4 ahead (replay) | 4k mesh, post_20k | 0.95-1.01x |
| Target entries, 8 or 16 ahead (replay) | 4k mesh | **0.57x**: the extra load, bound and prefetch per pair cost more than the pair |
| the same, thin | post_20k | 1.0-1.02x |
| Triangular solve, columns 4-16 or targets 8-32 ahead | 4k mesh; post_20k | targets 0.72x on the mesh; otherwise within noise |
| The whole factor streamed in first, after a flush | 10k chain, post_2k | 0.83-0.88x |
| Tile target rows | 4k mesh / mesh | 1.01-1.06x / 0.97-0.98x |
| Tile source columns | both | 0.99x |
| Fresh factor's targets | both | 0.89-0.94x |
| Depth-first search: child list, or mark 8 ahead | four patterns | 0.96-1.04x / 0.83-1.03x |
| Minimum degree, next member's list | four patterns | 0.97-1.14x; the 1.14 is noise (medians disagree) |
| `apply` | post_20k | 0.98-1.05x |

Why: supernodal rows are contiguous, thin factors walk nearly in step order, and the thin factor is bound by its dependence chain (divide, multiply, subtract, store forward), not by misses: flushed and warm differ by under 5%. **Layout is where the miss lives** (items 2 and 3). Huge pages gave the thin factor of 110k unknowns 1.03-1.26x and nothing elsewhere. If a prefetch is kept, only the tile's target rows qualify: put "tile plane larger than L2" and a distance in rows in the machine file, measured there. Zen 4 (1 MB L2, slower L3) may differ; `hotpath-variants` is ready to run on it.

## 5. Threads

- **Correctly serial:** thin one-circuit factor and solve. Depth is 10,991 of 10,994 steps on tran_post_2k and the whole factor is 0.1-0.2 ms, against 11-29 µs a fork and join.
- **Should be parallel:** the mesh's replay (1.4 ms, 50-130 fork-joins long); the noise and sp sweeps (whole segments); harmonic balance's transforms (about 0.6 ms a Krylov iteration on 201 unknowns); shooting's columns.
- **Pool misuse:** pss_100 is slower at 2 workers (111-119 against 82-83 ms).

## 6. Allocation

| Lifetime | Today | Should be |
|---|---|---|
| Transient step, Newton iteration | **0 calls** (201 calls at 119 and at 231 steps) | as is |
| DC sweep | **3.08 calls a point** | worker arena reset per segment |
| AC | 0.25 a frequency (16 a segment, 14 faults a frequency) | planes per worker, kept across segments |
| noise, sp | 0 a frequency, but one plane set for all: 115 and 53 faults a frequency | segments on worker scratch |
| Harmonic balance | ~16 a Newton iteration (`Order` and factor rebuilt) | keep `Order`, refactor in place |
| Fresh factor | ~20 calls and 2-3 MB a fallback; growing lists | per-circuit factor arena, reused |
| L, U, tile planes | malloc, 16-byte aligned | 64-byte aligned; huge pages only past L2 |
| Symbolic, minimum degree | one slab each, freed | as is |

Whole runs: op_chain_10k 21,445 faults and 123 MB peak; tran_chain_10k 21,461 and 123 MB; tran_post_2k 14,748 and 77 MB. At 1.3 µs a fault, op_chain_10k loses about 27 of 415 ms, mostly in set-up outside this scope.

## 7. Gates for every build

`research/hotpath/linear/gate.py <hotpath-linear> <cases>` runs in seconds and exits 1 on a fail. Today: 8 pass, 6 fail.

1. **Allocations per unit**: each analysis at N and 2N; the extra calls must be 0. tran, noise and sp pass; dc and ac fail.
2. **Vector width per symbol**, from the disassembly (`loops.py`): `tileRectangle` passes; `solveDense`, `dense_eigen`, `noise.run` and `pss.run` fail. It sees that a wide loop exists, not that it runs.
3. **Bytes at 1 and 2 workers**: ac, noise, harmonic balance pass.

Worth adding: faults per unit (`getrusage`, already printed), fresh factors and torn fallbacks per run (counts, so noise-free; the mesh regression would have shown), and a smoke run of every analysis on every case, which would have caught all of section 0. Mispredictions per element needs valgrind.

## 8. What I distrust

- The host is one shared physical core. Kernel A/Bs alternate and most are stable to 2-3%; whole-run shares and anything under 5% are soft. 16-core claims are arithmetic, not measurement.
- Kernel timings use synthetic diagonally dominant values on real patterns. The fresh factor was provoked by one bad pivot; real meshes may prune differently.
- The attribution of the torn solver's time to its 10 fallbacks is by subtraction (10 x about 45 ms), not a timer.
- Hot loops in place run slower than in the harness: tran_post_2k's factor takes 176 µs a call against 145 through the same entry. A flush does not explain it.
- Nested dissection was timed (3-15x minimum degree's time) but its loops were not audited; the `ordering` builder is changing them.
