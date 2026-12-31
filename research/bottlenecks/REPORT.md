# Where the bench's time goes, and what to change

Branch `bottlenecks` (worktree `/home/claude/work/cc-bottlenecks`). Raw logs are in
`logs/`, the scripts in `scripts/`, and the microbenchmarks in `eval/`, `pool/` and `stream/`.

**Host and method.** Intel Xeon at 2.30 GHz (Sapphire Rapids class, AVX-512), 2 vCPUs,
2 MiB L2 per core, 8 GB, Firecracker VM. The VM has no PMU and `perf` is absent. Valgrind
3.22 rejects AVX-512, so callgrind runs use `-Dcpu=x86_64_v2` builds. Another builder held
about one core most of the session (load 1 to 3.3), so comparisons interleave their
variants (`scripts/ab_cases.sh`) and report the median of 2 to 4 runs; single runs are
marked. Bench figures are `zig build bench -Dprobe` at 2 workers unless marked.

## 1. Each runnable case

"main" is 8708735 (median of 4 runs), "branch" is 9e2ce89 (median of 2), taken at
different times; §2 cites the interleaved comparisons. Ceilings are this host's rates
(§5); distance is ns/item over the ceiling.

**prelayout_bsim4_small** (54 unknowns): wall 7.2 → 6.9 ms
| region | share | ns/item | ceiling | distance | cause | evidence |
|---|---|---|---|---|---|---|
| evaluate | 84% | 996 | 1,146 (16 el.) | 0.9× | BSIM4 per element, one batch per card. 50 instances are one chunk at any chunk size worth waking a worker for | eval microbench; `pool_bench_idle` |

**prelayout_bsim4_large** (5,004): wall 2,357 → 1,410 ms
| region | share | ns/item | ceiling | distance | cause | evidence |
|---|---|---|---|---|---|---|
| evaluate | 85% → 78% | 1,179 → 645 | 1,103 | 1.07 → 0.58× | on main, 4,096 + 904 elements per batch: 2 unequal chunks | `proto2_w2` |
| assemble | 7.5% | 26 | – | – | iteration pulls over every slot | callgrind |

**prelayout_bsim4_sweep** (54 × 64): wall 574 → 292 ms
| region | share | ns/item | ceiling | distance | cause | evidence |
|---|---|---|---|---|---|---|
| evaluate | 93% → 76% | 1,366 → 570 | 1,022 | 1.3 → 0.56× | one chunk per 3,200-element batch on main; library writes 142 column streams per element | eval, `proto2_w2` |

**postlayout_bsim4_dc** (5,494): wall 325 → 188 ms
| region | share | ns/item | ceiling | distance | cause | evidence |
|---|---|---|---|---|---|---|
| evaluate | 72% → 61% | 1,591 → 781 | 1,022 | 1.6 → 0.76× | as above |  |
| assemble | 15% → 18% | 9.6 → 6.7 | 2.4 (1 lane) | 2.8× | 990 RC unknowns: the iteration pull reduces linear-only slots | slot counts |

**tran_prelayout_bsim4_single** (504): wall 939 → 860 ms
| region | share | ns/item | ceiling | distance | cause | evidence |
|---|---|---|---|---|---|---|
| evaluate | 88% → 76% | 990 → 781 | 1,019 | 0.97 → 0.77× | 598 linearize plus 233 accept per transistor; 500-instance batches | ledger counts |
| assemble | 6% → 14% | 15 → 30 | – | – | next binding once evaluate splits |  |

**tran_prelayout_bsim4_sweep** (29 × 16): 612 → 443 ms; evaluate 94% → 80%, 807 → 499 ns. Same causes.

**tran_postlayout_bsim4** (1,094): 190 → 164 ms; evaluate 67% → 65%, 893 → 757 ns; assemble 13% → 15%.

**postlayout_thick_dc** (73,731): 1,500 → 1,474 ms
| region | share | ns/item | ceiling | distance | cause | evidence |
|---|---|---|---|---|---|---|
| factor | 84% | 1.23 | 0.66 ns/pair | 1.9× | each batch's first factor is a fresh pivoted one (4 to 9 replays' cost) plus 6 column-walk replays | BENCH 8; depth BENCH 15 |
| symbolic | 10% | 394/slot | 45 ns per nnz(L+U) | – | minimum degree on dense fill (3.2M nnz(L+U)) | |

**postlayout_thin_dc** (73,339): 73 → 75 ms (interleaved: 79.0 → 75.1)
| region | share | ns/item | ceiling | distance | cause | evidence |
|---|---|---|---|---|---|---|
| factor | 44% | 19.3/pair | 0.66 | 29× | the item is wrong: 2.5 pairs per column, so per-column work prices it. Level order costs 3.3× step order (locality); one fresh first factor | depth K12, BENCH 15.3; callgrind |
| symbolic | 30% | 96/slot | – | – | technique patterns and pull maps plus minimum degree | callgrind |

**tran_postlayout_thin** (73,339): 1,834 → 1,716 ms
| region | share | ns/item | ceiling | distance | cause | evidence |
|---|---|---|---|---|---|---|
| factor | 41% | 19.5 | 0.66 | 30× | as the DC case; depth's step-order walk halves it | depth BENCH 15 |
| assemble | 21% → 23% | 3.5 | 2.4 | 1.5× | 9 passes a Newton iteration over pattern-sized planes; about 88% of slots are linear-only and are still pulled and summed | slot counts |
| step_control + commit | 18% | | | | the bound per row; 8 planes moved per accepted step | ledger |

After merging main with depth (7e0c118, one run, `logs/merged_main_check.txt`), the thick
factor runs 0.480 ns/pair, 1.11× this host's ceiling: change the algorithm. The thin
transient (1,292 ms) is bound by assemble (27.4%) ahead of factor (24.0%): fix #4.

**prelayout_single_large** (10,003): interleaved 13.4 → 10.7 ms
| region | share | ns/item | ceiling | distance | cause | evidence |
|---|---|---|---|---|---|---|
| symbolic | 32% → 37% | 117/slot | – | – | once per topology; 67% the technique's `matrix` and `pullOf`, 18% minimum degree | `callgrind_prelayout_single_large.txt` |
| evaluate | 23% → 10% | 30 → 15 | – | – | the gather's `memcpy` call per entry, one pool run per column | a08cf38 |
| factor | 19% | 13.5 | 0.66 | 20× | the first factor is fresh: 45% of the factor's instructions | callgrind |

**prelayout_single_small** (27): 0.041 ms. Symbolic 36% (15 µs), factor 23%. The case is
too small to name a region (§4).

**tran_prelayout_single** (335): 135 → 108 ms
| region | share | ns/item | ceiling | distance | cause | evidence |
|---|---|---|---|---|---|---|
| assemble | 25% → 28% | 3.1 → 2.8 | 2.4 | 1.2× | 4 reduces, 3 maps, scatter, SpMV and residual per iteration; reduce.run is 14% of all instructions | `callgrind_tran_prelayout_single.txt` |
| evaluate | 17% → 10% | 8.5 → 3.9 | – | – | the gather | a08cf38 |
| factor | 19% | 9.3 | 0.66 | 14× | 335 columns, 2.7 pairs each: per-column overhead | |

**tran_prelayout_sweep** (27 × 64): 560 → 496 ms at 2 workers, but **301 ms at 1 worker**
| region | share | ns/item | ceiling | distance | cause | evidence |
|---|---|---|---|---|---|---|
| assemble | 46% | 3.45 (2 w) / 0.66 (1 w) | 0.66 | 5× | pool runs of a few µs wake the second worker (20 µs on an idle vCPU), 7 to 9 runs per call | `pool_bench_idle`, `main_w1` |

**two_time_scales** (104): 43 → 39 ms. Assemble 23%, factor 21%, evaluate 17%. Same cause
as the 335-stage ring. The print step caps every step, so step_control never binds (BENCH 12).

**prelayout_sweep, dc_sweep** (27 × 64): `prelayout_sweep` interleaved 0.71 → 0.53 ms
| region | share | ns/item | ceiling | distance | cause | evidence |
|---|---|---|---|---|---|---|
| factor | 38–47% | 9–11 | 0.33 per pair-lane at w4 | 30× | from iterate 2 every lane is on its own pivot sequence. Each replays alone at width 1, and the shared planes still replay all 64 lanes (pairs counted twice: 5,888 against 2,944) | `trace_lane_factors.txt` |
| assemble | 29% | 5 (2 w) / 0.7 (1 w) | 0.66 | 7× (2 w) | pool wake | `main_w1` |

**ensemble_op** (27 × 1,024): 14.3 → 14.9 ms (interleaved 15.9 → 14.9). Factor 39%: the same
lane fallback, with 1,024 fresh pivoted factors (allocating) at iterate 2 of each run. Solve 19%.

**ac_sweep** (1,113 × 101): 9.3 ms. Factor 61% at 16.9 ns per complex pair. Width 8 gives
1.27× over width 4 (`width_*.tsv`). A complex pair is about 3 to 4 real multiply-adds, so
its ceiling is about 2 ns per pair at one lane. There is no isolated complex measurement.

**cold_op_deep_chain** (204): 3.9 → 3.3 ms. Assemble 24%, evaluate 24%, factor 21% (0
pairs: 298 replays of a triangular pattern), converge 12%. The ladder costs iterations
(298), not per-iteration work.

The 3 known-gap cases (`mixed_signal_counter`, `noise_one_instant`,
`periodic_steady_state`: 13 to 24 unknowns, 0.02 to 0.07 ms) are listed and not named, as
the bench does.

## 2. Ranked fixes

Gains are measured unless marked "argued". Bitwise is the class against main.

| # | Change | Where | Expected gain (basis) | Bitwise | Phase | Prototype |
|---|---|---|---|---|---|---|
| 1 | Library chunks sized by cost: 8,192 / outputs elements (57 for BSIM4) | `kernel/library.zig` `run`, `elementsPerChunk` | BSIM4 cases at 2 workers, load 1.0: sweep 1.92×, 10k chain 1.73×, post-layout DC 1.46×, transients 1.15–1.20× wall. Scales with cores | exact (each element alone) | 1, 2 | c06f724 |
| 2 | Library writes 16 elements' outputs at a time | `src/device/vera/evaluate.zig` `evaluate` | BSIM4 entry −30 to −34% (1,241 → 872 ns at 64 elements), PSP103 −21 to −24%; in situ evaluate −11 to −21% at one worker | exact (store order only) | 1 | 9d65a5d |
| 3 | Lane batches keep SIMD after a re-pivot: when lanes fall back onto one common new sequence, re-key the planes to it; skip own-factor lanes in the planes' replay and solve; no allocation per fallback | `sparse_lu/root.zig` `factor`, `freshFactor`, `solveWith` | factor ÷5–10 on op sweeps and the ensemble (argued: the planes replay 64 lanes of 46 pairs at width 4 in a few µs; today 50–70 µs a call), so wall −30 to −45% on `prelayout_sweep`, `dc_sweep`, `ensemble_op` | exact if each lane's sequence is its own fresh choice (as K10) | 4 (depth's files) | ba1f821, 150ad9e (K22, K23): factor 3.7 to 3.9x, wall 1.8 to 2.1x on the op sweeps and the ensemble (docs/BENCH.md 18.1) |
| 4 | Assembly by existence: the iteration pull over device-touched slots only (J = J_step + 0, then device slots), and the transient's 9 passes fused into one slot pass and one row pass | `technique/charge_flux_mna.zig` `assembleTransient`, `assemble`; pull maps | thin transient assemble (27.4% after depth, the binding region) −50 to −70% (argued from about 88% linear-only slots), so −14 to −19% wall; rings −10 to −15% wall | exact (adding +0 keeps signed zeros) | 2 | e4fbc26 (A1): thin transient assemble 2.08x, wall 1.25x (BENCH 18.2) |
| 5 | The pool wakes a worker only for work worth 20 µs: chunk every map by cost, or spin about 20 µs before the futex | `exec/run.zig` `mapAt`, `exec/pool.zig` | lane sweeps at 2 workers back to 1-worker speed or better: today 0.54× (`tran_prelayout_sweep` 301 vs 560 ms) | exact | 1 | 9c2599b, reverted in 1f023be (A2): a spin before sleeping and bigger chunks measured, no gain on this host; items 3 and 4 took the 0.54x away (BENCH 18.3) |
| 6 | Gather one pool run per batch; plain copy at one lane | `device/assembly.zig` `gather`, `kernel/gather.zig` | evaluate of hand-written rings −43% (18.2 → 10.4 ms), 10k ring 2.0 → 0.72 ms; wall −9 to −25% | exact | 1 | a08cf38 |
| 7 | Step-order column walk, trial replay of first factors on the symbolic structure, supernode runs, factor cache | sparse LU | thick factor 2.76×, thin 1.66–2.00× (depth BENCH 15) | exact | 4 | **covered by depth** (K12, K13) |
| 8 | `ddx` as a per-point family primitive, so BSIM4 and PSP103 declare `batch_ok` | VerA (round 4 M2) | 1.9–2.6× per point at width 4 with sorted batches; 0.55–0.76× unsorted (round 4) | exact | 1 | no (VerA: request V6, docs/DEVICE_INTERFACE.md; docs/REQUESTS.md 44) |
| 9 | Bypass (registered item 6) | – | ngspice's bypass is 8–15% of a pre-layout transient (brief 2.5) | exact at bit-equal keys | 2 | no |
| 10 | One divide per `div` in the lanes (round 4 M3) | VerA `RefFamily` | 247 `divsd` + 8 `divpd` + 32 `sqrtsd` per BSIM4 dual `evalQ` (callgrind); at most the divide share, 16–19% (round 4) | rounding (Jacobian only) | 1 | no (VerA: request V20, docs/DEVICE_INTERFACE.md; docs/REQUESTS.md 44) |
| 11 | Cheaper pattern and pull-map build | `charge_flux_mna.zig` `matrix`, `pullOf` | symbolic on the 10k ring is 1,300 instructions per slot, 67% of it there (argued: −20 to −30% of symbolic) | exact | 1 | 05449f6 (A3): symbolic 1.15x on the 10k ring, 1.01 to 1.16x elsewhere (BENCH 18.4) |
| 12 | Suites as 2 test binaries; slow tier | build.zig, tests/ | edit loop 104.9 → 39.5 s | – | 7 | on main (3d80771, 6065d98) |

## 3. The questions of the brief

**Q2, device evaluation** (`eval/eval_bench.zig`, one thread pinned, BSIM4 n card,
18 unknowns, 142 outputs; `logs/eval_*`):

| ns per element, at 64 / 512 / 4,096 elements | BSIM4 | PSP103 |
|---|---|---|
| VerA `evalQ`, dual, called directly | 787 / 819 / 819 | 1,303 / 1,343 / 1,346 |
| values only | 453 / 459 / 471 | 907 / 936 / 931 |
| the mapping's own work, outputs as rows | 837 / 873 / 897 | 1,336 / 1,377 / 1,400 |
| main's `linearize` entry | 1,241 / 1,314 / 1,452 | 1,763 / 1,832 / 2,068 |
| blocked writes (9d65a5d) | 872 / 908 / 963 | 1,391 / 1,428 / 1,581 |

The mapping's own work (`vera_map.zig`'s one table call per chunk, plus the library's
point and value gathers, `instanceOf`, `$mfactor`, constant partials) costs 4 to 6% over
the generated code; inline against library is −1 to −5% (BENCH 14). On main the entry was
55 to 77% over it, almost all from writing 142 outputs per element into 142 columns.
Widths 4 and 8 are unavailable: neither model declares `batch_ok` (BSIM4 has 25 `ddx`
sites). Callgrind (SSE4 build): a dual `evalQ` is 10,024 instructions; 23.2 `exp` and 11.9
`log` calls make 17.5% of them; 255 divides and 32 square roots are 2.9% of instructions
but hold the divider about 1,000 cycles at a 4-cycle throughput. Agreement with research:
evaluate is 76–94% of the BSIM4 cases (ngspice 77–88%), `evalQ` 0.79–0.82 µs (round 4:
0.77–0.86).

**Q3, factor and solve.** This host's replay runs 0.66 ns per pair for one lane (0.434 by
supernode runs, depth) and 0.33 to 0.47 ns per pair-lane at width 4. That is the slow end
of ESpice's laptop range (0.4 to 0.8 ns). The thin case's "49×" breaks down three ways:
- The unit is wrong: F/n is 2.5, so the per-column walk prices it.
- Level order costs 3.3× step order through locality. The working set is about 7 MB
  against a 2 MiB L2, and the dependent latency is 13 ns at 4 MiB and 150 ns from DRAM
  (`stream.tsv`).
- One fresh pivoted first factor per batch.

It is not the ordering: nested dissection cuts depth from 36,671 to 133 but F only from
180k to 158k. The symbolic step runs once per session (`Spine.symbolic` asserts no
topology yet). Fresh pivoted factors still repeat in two places: each batch's first
factor, and every lane of the op sweeps at iterate 2 (fix #3). Solve runs 2.0 ns per
nnz(L+U) entry thick and 3.7 thin. Depth's solve forms cover the rest.

**Q4, assembly.** A slot of the reduce moves a 4-byte segment bound, 12 bytes per term
(term and cell) and an 8-byte store. The Sum2 that follows moves 24 bytes. A transient
Newton iteration makes about 9 passes over pattern-sized planes. The S17 gather mattered
(#6). The reduce is 14% of the 335-stage ring's instructions, and its open review items
(M14, S16: no codegen pair) still stand.

**Q5, set-up.** Symbolic is a real one-time cost (52M instructions per session on the
10k ring) that binds only the 5-iteration cases; sessions already share it across queries.
Per step the transient repeats: the step-size plane when the step changes, the sources and
two history passes, predictor and limit seed, the charge measure and bounds (step_control,
9–10% on rings), the commit of 8 planes (8–10%), and the stateful accept (233 of the BSIM4
chain's 831 evaluations per transistor).

**Q6, threads and lanes.** With 2 workers and the other vCPU idle, a pool run that wakes a
worker costs 22 to 24 µs; with that core busy it costs 1.2 µs. Sixteen chunks of 15 µs
gain 1.68×. On main, BSIM4 evaluation never split below 4,096 elements, and lane sweeps
ran 5 to 8× slower in `assemble` with 2 workers. Lane width 1 → 4 gives 3.8× on the
transient sweep, 1.6× on `prelayout_sweep` and 1.4× on the ensemble. Width 4 → 8 gives
1.2 to 1.3× on 101 and 1,024 lanes and nothing on 64 (`width_*`, one run each).

**Q8, build.** This was delivered first and is on main: a core edit went from 104.9 s to
39.5 s (merged suites 66.1 s); `-Dprobe` from 111.7 s to 44.4 s. Zig collects tests from
the root module only, so the 20 module roots stay. The self-hosted backend is already the
Debug default, and LLVM loses: 116.5 s. `check --watch -fincremental` re-checks in at
most 1 s after its 347 s first build. Cold `zig build test` was not re-measured: VerA's
compile (about 290 s) and the model libraries dominate it, and neither change touches
them.

## 4. Research against the bench

| Row (case) | Research | Bench | Why it differs |
|---|---|---|---|
| Pre-layout single (BSIM4) | evaluate 77–88% | evaluate 76–94% | agrees |
| Pre-layout single (hand-written rings) | evaluate | symbolic or assemble | five-line models: evaluate is 4–30 ns |
| Pre-layout sweeps (BSIM4) | evaluate | evaluate | agrees |
| Pre-layout sweeps (small ring) | evaluate | factor | the lane fallback (#3) |
| Cold OP | converge | spread | the ladder costs iterations |
| Post-layout thin | stamp_linear | factor, then assemble | two value planes removed restamping |
| Post-layout thick | factor 50–76% | factor 84% | agrees |
| Ensemble | solve | factor | the lane fallback |
| Time scales | step_control | assemble | the print step caps the step |
| AC | factor | factor | agrees |

## 5. The machine file and the bench

`bench/bottleneck/machine.zon` is now this host's file (9e2ce89):
- the factor at 0.66 ns per pair, width 4, 2 cores, one thread's DRAM rate at 14.8 GB/s;
- bsim4va evaluate rows at 16 / 64 / 512 / 4,096 elements: 18.3 / 65.6 / 523 / 4,518 µs;
- psp103 rows: 89 / 731 / 6,476 µs at 64 / 512 / 4,096.

Its comment holds the measured rates the schema cannot carry. Assemble is 0.66 ns per
slot-lane at 64 lanes and 2.4 at one lane. Solve is 2.0 to 3.7 ns per nnz(L+U), symbolic
45 to 53 ns per nnz(L+U), and the pool's wake 20 to 24 µs. With the file, the BSIM4
transient's evaluate reads 0.60× of its ceiling ("change the algorithm": #8 to #10).

Proposed bench changes:
- Items proportional to work: solve nnz(L+U) × rhs, converge unknowns × lane iterations,
  step_control unknowns × steps; evaluate's rate interpolated at instances × lanes.
- Weakest rule: rank a region with no ceiling as "unpriced" instead of infinitely far
  (once evaluate had a ceiling, assemble was named on the BSIM4 transient), and report
  once-per-topology regions (symbolic) apart from per-iteration ones.
- Record the load per run and time the 1-worker pass too: a second tenant flips verdicts.
- Drop or grow cases under 30 unknowns (0.02–0.07 ms, 4–13% probe clock reads, spreads
  of 40% or more); call the hand-written rings "solver-path" cases, since the BSIM4 cases
  now stand for their rows; set `postlayout_thin_dc`'s expected region to factor.

## 6. What could not be measured

- Hardware counters (no PMU in the VM): cycles, IPC, cache and branch misses. Callgrind
  instruction counts on SSE4 builds stand in, which inflates lane code (`movapd` is 26%).
- Clean 2-worker scaling: the other builder held a core except in a few short windows.
  The 2-worker gains above are lower bounds.
- An isolated complex-pair rate and the hand-written models' kernel rates: no
  microbenchmark.
- Cold `zig build test` after the changes, and a semantic edit under `-fincremental`:
  skipped after the out-of-memory kill at 13:54. The probe's first build took about 3.1 GB.
- Fixes #3 to #5 and #11 have no prototype. #3 and #7 sit in files depth is rewriting.
