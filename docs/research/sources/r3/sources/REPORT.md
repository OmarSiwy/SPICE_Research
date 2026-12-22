# Round 3, agent `sources`: unread project sources and a fact-check of the build brief

No new candidates. Nothing was built or run; every finding is a read of the trees at ESpice `development` a5364cd / `main` 9578555 / `dev/integration` 6ff136e, VerA d26fe7f, Gompute abd75e4 and c88f108.

Labels: **[E-meas]** ESpice-measured, **[E-model]** ESpice's A100 model, **[E-est]** ESpice arithmetic on measured inputs, **[src]** read in source or docs this session, **[argued]** mine.

Limits. All local clones are shallow, so branch ancestry could not be checked. Coverage is in "Sources" at the end: several notes were read by section or by search, not in full.

---

## 1. Fact-check of brief sections 2, 3 and 4

Verdicts: correct / imprecise / wrong / not found.

### 1.1 Section 2.2 (ESpice)

| # | Claim in the brief | Checked against | Verdict | Corrected wording |
|---|---|---|---|---|
| 1 | "Zig 0.18.0-dev.349, about 132k lines under `src/`" | `build.zig.zon`; line count per branch | imprecise | 132,426 lines is `main` (385 files). `development` is 206,185 lines (634 files). ESpice is version 0.20.0 |
| 2 | Branch ids 9578555, a5364cd, 6ff136e | `git log -1` per ref | correct | Dates 2026-11-04, 2026-12-03, 2026-11-04 |
| 3 | `development`: "Everything in `main` plus the research" | path diff of `src/` | wrong | `development` is a merged tree with a different frontend. By path it lacks 40+ of `main`'s `src/frontend/*.zig`, `analysis/eigen/{arnoldi,qz}.zig` and `post/mosra.zig` (they may have moved), and it has `frontend/Circuit/`, `Netlist/`, `core/{design,plan,expr_lanes}.zig`. Solver files differ too: `sparse_lu.zig` is 901 lines on `main`, 490 on `development` |
| 4 | "19 notes", "6 notes", "5 unmerged patch series" | directory listing | correct | Series: blr, gpuhost, gpulutab, multirate, perstep, each a `format-patch` on fdb6ca6 |
| 5 | `development` also holds "TR-BDF2, nonlinear matex, TICER, nested dissection, stale-LU GMRES, the placement price and machine file" | `git show` per file | correct | `tran/trbdf2.zig` 354, `tran/exprb.zig` 456, `frontend/Circuit/ticer.zig` 430, `solver/nd.zig` 986, `solver/reuse.zig` 396, `analysis/price.zig` 139, `lu_price.zig` 184, `machine.zig` 938. None is on `main` |
| 6 | `dev/integration`: `device/points.zig`, `solver/kernels/lane_lu.zig`, first `calibrate` | `git show` | correct | 272, 185 and 339+524 lines. `points.zig` and `lane_lu.zig` are on no other branch |
| 7 | "Read first ... `main:TESTING.md` and `AGENTS.md`" | both branches | correct, with a note | `main`'s AGENTS.md (192 lines) is the clean copy. `development`'s (329 lines) holds "Skills to load first" and "The method" twice, a merge artefact |
| 8 | "about a third of the P-cores' FP64 rate"; "120× slower ... under about 100 instances stays on the CPU" | README:70; 05:18-25; `docs/using/gpu.md`:53-55 | correct | 207 against 576 GFLOP/s nominal [E-meas / nominal]. 08 §1 notes the 120× constant is the pre-`p1` rule |
| 9 | Fixed costs: 40 µs, 1.3–1.5 ms, 11–13 GB/s, 311 ms, JIT 15 s to 1,001 s | per-step-speed:211-216; 08:258-261 | correct | Launch and sync alone is 7.6 µs; start moved 299 to 471 ms between runs; psp103 JIT 35 s |
| 10 | "1k–2k-instance decks tie" | 08 §2 table | imprecise | Seven decks of 1k to 4k instances: tie or CPU (0.76–1.23×); `logic_p103_1k` goes to the GPU by 1.32× |
| 11 | "crossover near 2,700–4,800" | 08:280-286; 15 §5 | imprecise | A two-point affine fit [E-est]: 2,700 lanes raw, 4,800 with margin 1.3. With the margin the tree recomputes (3.3) the GPU never wins |
| 12 | Other placement figures (1.89×, 0.51×, 1.54×, 0.27–0.39×) | 08 §2 | correct | [E-meas], one 26-device circuit for the lane rows |
| 13 | "Device LU pays only on thick factors: n ≥ 10,000 and F ≥ 50M, or F/n ≥ 500 with F ≥ 5M" | 08:69 | imprecise | n ≥ 10,000 **and** (F ≥ 50M **or** (F/n ≥ 500 and F ≥ 5M)). These are source constants, not a measured break-even. 08 replaces them with rent-or-buy |
| 14 | "Host LU runs 0.4–0.8 ns per multiply-add" | per-step-speed:248 | correct | A code comment's figure |
| 15 | "the host LU is 50–76% of wall" | per-step-speed:300-302 | imprecise | "At least 73%, 76% and 50%": a lower bound by subtraction, host LU on one thread, on older runs (237, 357, 52 s) |
| 16 | CPU evaluation threads 3.3×, 1.8×, flat past 8; bypass 3% and 85% | per-step-speed:245-247, 280-283 | correct | Both are code-comment records |
| 17 | "`exp`, `log`, `pow` are 9–26%"; "bookkeeping 16–20%" | README:94-95; 09:144-152 | correct | 16–20% on three of four decks; 4.5% on `logic_bsim4_1k` |
| 18 | Flip-flop 15% more, 8% fewer; 7.00 to 1.00 | TODO B §4.1; bridge README:62-73, 99-101 | correct | 974, 774 and 844 iterations, one deck, Debug counts. The two VerA patches are not on VerA main per TODO B §2 (newer VerA branches not checked) |
| 19 | TR-BDF2 165 against 583; refuses stateful devices | TODO B §4.2, §5.3 | correct | Also 664 against 1,168 Newton iterations, at 3.8 mV against 1.9 mV error (not matched accuracy). Scalar CPU path only |
| 20 | TICER 1,004 to 128; mesh little; ND 9.87e9 to 4.10e9 | TODO B §4.3, §5.4 | correct | Mesh 903 to 429. ND critical path −79% |
| 21 | "Block low-rank: 0.13–0.26 of dense flops" | blr note:40-52, 70-73 | wrong | 0.13–0.20 of flops and 0.19–0.26 of bytes, at eps 1e-4 with 8 to 11 GMRES iterations (m = 1,000–2,000). 3D: 0.47 bytes, 0.68 flops. At m = 256 it costs 1.2–1.9× dense. TODO §4.3 carries the same slip |
| 22 | Multirate 0.005–2.9%, 24.5×, fails on the ladder | TODO B §5.10; multirate.md:164-181 | correct, source imprecise | The range is TODO's wording. The 24.5× run had 2.1e-2 V error against 1.2e-2 V single-rate, under an oracle loosened to twice the larger |
| 23 | "Why events are slow" | TODO B §4.2 | correct | |
| 24 | Closed list sourced to `07-prior-work.md` | 07; TODO B §5.5, §5.9, §5.12 | imprecise | "2g+4", "one LU across two GPUs" and "one-solve linear steps" are in TODO Part B, not 07. 07's own reopen bar for stale-LU GMRES is "the factor costs more than about 10 solves" |
| 25 | "one-solve linear steps (unsound)" | TODO B §5.9; 13 wave 3; 03 | imprecise | Unsound is the perstep form that skips the second iterate. ESpice's C3 (one confirm per factor on linear circuits, class exact, bitwise test, counts 1,1,1 against 2,2,2) is written and open. Do not close C3 with it |
| 26 | Lever classes; published-iterate rule | README:33-42; 07:45-62 | correct | Publishing `x_k+1` failed 10 corpus decks at rtol 3e-3 |

### 1.2 Section 2.3 (Gompute)

| # | Claim | Checked against | Verdict | Corrected wording |
|---|---|---|---|---|
| 27 | "v1.4.0, commit abd75e4 (2026-10-23), 0.17.0 exactly" | `build.zig.zon`, README:27 | correct | The same commit's `docs/reference.md` Versions table still says 1.0.0 |
| 28 | main c88f108, v1.0.0, b8a2213 removed the spec layer | main README, CHANGELOG | correct | |
| 29 | Loop vectorizer off on 0.16 and 0.17 | SKILL.md:97, OVERHEAD.md:27 | correct | |
| 30 | "`Context.info()` reports the FP64 ratio and memory" (from SKILL and OVERHEAD) | docs and `src/runtime` at abd75e4 | correct, wrong source | The abd75e4 docs name only `context.fp64Ratio()`. `info`, `DeviceInfo`, `deviceCount` and `GOMPUTE_FAKE_DEVICES` are in its source (`cuda.zig:490`, `compute.zig:25,122`) and undocumented until main |
| 31 | "Launch arguments are not checked against the kernel signature" | advanced.md:136-143 | imprecise | True of raw kernels, whose launch takes an untyped `[]g.interface.Arg`. The docs never state it. Spec-layer `launch` is typed per kind |
| 32 | "`g.math` gives the same bits on CPU, GPU and at comptime" | SKILL.md:125-128; main CHANGELOG | correct at abd75e4 | On main only within one FMA class. At abd75e4, f32 math on a GPU computes in f64, so it runs at the f64 rate |
| 33 | Vector `exp`, `log`, `pow` 1.7–2.6× | OVERHEAD.md table | correct | 2.12×, 1.68×, 2.62× |
| 34 | Costs 220–255 ms, 0.29 ms, 12.3 µs, 834 µs, 4.8 µs, 1.5 µs | OVERHEAD.md:39-45 | correct | 4.8 µs is at n = 1,024; 11.8 µs at 1M |
| 35 | 1/64; scatter nondeterministic; by-value params; HIP never run | SKILL.md:107-118, 156; reference.md | correct | ESpice measured 1/60.6 on the 4060 |
| 36 | "It has no thread pool" | docs searched | correct | One handle must not `run` from two threads; give each thread its own |

### 1.3 Section 2.4 (VerA)

| # | Claim | Checked against | Verdict | Corrected wording |
|---|---|---|---|---|
| 37 | Version 0.23.0, Zig 0.18.0-dev.349 | `build.zig.zon`, `contract.zig:90` | correct | ESpice pins 0bc0092b from `github.com/OpenFAT/VerA`; the local main is d26fe7f |
| 38 | Five required declarations and `eval` signature | `docs/host/device.md` | correct | |
| 39 | "`Model`, `Instance` and `State` are plain structs the host lays out" | device.md; rt/device.zig | imprecise | The device declares them, every field defaulted. The host owns the storage and writes the fields ending `__` |
| 40 | "`validate` and `validateHost` turn a broken device or host into a compile error" | `validate.zig:228-236`; `contract.zig:202-208` | imprecise | Only when the program opts in (`validating`). The version equality check always runs |
| 41 | "`batch_ok` ... denied today by any model using `ddx()`" | `codegen/float/lanes.zig`, `file.zig:355`; `batching.md`; ESpice 12:466-477 | imprecise | `batch_ok` is dropped by any pinned lane, a per-timepoint cache or a status latch. `ddx()` is one pin (31 of 88 models per ESpice 12); operator history, held arrays and `$limit`'s previous value are others. The brief omits `batch_lead` and `batch_inst` |
| 42 | State protocol list | `state.md` | correct, incomplete | Add `stateCtl(.query)`, `pendingBreakpoint`, `delays`. `revert` is exact only when at most one `updateState` ran since the last commit or revert |
| 43 | "Digital ... There is no second engine" | `lib/sim/rt/device.zig:1-37` | imprecise | The host sees none. Inside the device an event engine runs behind `updateState` and `stateCtl`, rebuilt from a saved tick boundary whenever it has work |

### 1.4 Section 2.5 where it cites ESpice

| # | Claim | Checked against | Verdict | Corrected wording |
|---|---|---|---|---|
| 44 | H2 rule: "0.4–2.8% of the FP64 pipe"; "55–263 lanes" | 10 §2 table, M4 row | correct | Two decks. Past those widths throughput ends at L2, 4.3× under the FP64 pipe; the A100 L2 rate is an estimate |
| 45 | "evaluation on the card 0.86–1.65×"; lanes 3.1–4.1×; 0.27–0.40× | 08:144-146 | correct | [E-model] |
| 46 | "Nested-dissection direct on the card (1.5–4.5× by ESpice's model)" | 08:144; 05:141-152 | wrong | 1.5–4.5× is ESpice's model of device evaluation plus today's AMD-ordered device LU against the 8-lane CPU. ESpice has no model of nested dissection on a card |
| 47 | "Pre-layout ... about 1.4× its floor after ESpice's planned levers" | 09:396-401 | imprecise | 09 puts the evaluation phase at 1.4× its own floor on the thick-factor class, as an estimate with no round-3 or round-4 lever built. It gives no such ratio for pre-layout |
| 48 | "`14-precision.md` already closed pairs of f16 and pairs and triples of f32" | 14:30-55 | correct, incomplete | The same page closes an f32 factor under an f64 residual "on both machines" and rules its growth and condition guard out as an accuracy number. That bears on item 5 of the brief's precision list |
| 49 | "An H100 SXM lists 34 TFLOPS in FP64 against 67" | project sources | not found | ESpice uses the A100 80 GB datasheet: 9.7 and 19.5 TFLOPS |

### 1.5 Sections 3 and 4

| # | Claim | Checked against | Verdict | Corrected wording |
|---|---|---|---|---|
| 50 | §3.2 "nothing auto-vectorizes on 0.17" as the reason for generic bodies | Gompute main SKILL.md:139-145 | imprecise | On 0.18 the vectorizer still does not widen a loop that calls `g.math`. Device evaluation needs the lane family on either toolchain |
| 51 | §4.3 lanes surface in `main:src/solver/lane/lanes.zig`, uses `@Int` | file read (183 lines, same on both branches) | correct | `Lanes(W)` with `V`, `Mask`, `none`, `every`, `Iter`, `Of(V)`. The `splat/select/cmp/any/all` names were not checked |
| 52 | §4.3 `ReduceKernel` in `main:src/device/kernels.zig` | line 174 | correct | |
| 53 | §4.6 files to port | `git show` | correct | All exist on the branch named |
| 54 | §4.7 "exactly what stops TR-BDF2" | TODO B §5.3 | correct | It refuses `update_state`, `commit_state`, `state_ctl`, `bound_step` |
| 55 | §4.7 digital block "is evaluated outside Newton" | rt/device.zig:8-11 | imprecise | The engine is. The D2A bridge is a ramped conductance stamp in `eval`, inside Newton |
| 56 | §4.7 "1.30× its run time" | TODO B §5.1 | correct | 3.93 before the patches, on a 2,000-flip-flop device |
| 57 | §4.8 `session_sched.zig`; one job and N jobs the same bytes | 15 §1, §7 | correct on the CPU | On the GPU a lane's bytes depend on its batch-mates at seven sites |
| 58 | §4.9 Rule 1 and the probe flip | 08:153-182 | correct | 439 µs then 1,074 µs |
| 59 | §4.9 "f64 FLOPS ... and memory bandwidth, which ESpice's price lacks and names as its weakness" | 08:327-336 | not found; contradicted | 08 leaves raw rates out on purpose: "a FLOP rate would mis-price" the device LU. The weakness the price names is non-determinism. `p_cpus` and `e_cpus` are already in the file |
| 60 | §4.10 "`placement.tsv`: each recorded deck lands on its measured winner" | 08:76-86; 13 wave 3 | imprecise | `src/analysis/gpu/placement.tsv`, 13 decks. Ties inside the margin pass; decks marked `known` must miss; it holds no post-layout, device-LU, lane or tiny deck; it is replayed against a hand-written machine fixture because `calibrate` has never run |

---

## 2. What the brief should add

### 2.1 Rules the owner set (13, 16, 18, 19)

- **No accuracy number of the simulator's own.** A tolerance lever ships only if it decides on SPICE's own options. C2 (confirm on a held factor) was rejected on this: 15, 10 and 3 corpus failures at successive bounds, clean only at 1e-6 [E-meas]. 14 applies the same ruling to an f32 factor's growth and condition guard. B1's GMRES tolerance and fallback guard are such numbers; they are legal here only through decision 6.2, and the brief should say so.
- **Nothing is CPU-only** (2026-11-11). A feature lands with its GPU form and a host-instantiation test, or a written blocker.
- **No environment variable makes a choice** (13 step 5; 19 inventories them).
- **Per-model constants that change bits never go in the machine file**: two machines would publish different bits. They are comptime integer tables (13, C4's break-even).
- **Exact means byte-identical raws.** 18 found the corpus runner compares within tolerance, so "no deck moved" had not shown it.

### 2.2 Closed with measurements, missing from the brief's list

C2 above. C5, the triangular solve at lane scale: every form lost; 28 task launches and about 2,000 cross-core hand-offs on `sram_bsim4_10k`; supernode solve ceiling 1.2–1.3×. "A solve with several right-hand sides is another lever." N6 exact latency: ±1–2%. The operating-point rung budget and cycle watch. Level-structure nested dissection: 116× fill against AMD's 2.6×. Right-looking GLU with float atomics: nondeterministic stamp, Newton did not converge. LaneLu(8): instructions −22%, wall 3–7%; reopens with AVX-512. f32 factor with refinement: 2.20 refinement steps a solve over 530 decks, 35% fallback on `vacask_graetz` [all E-meas].

### 2.3 03-rspice

ESpice is 1.3× to 25× faster in wall on all 45 shared decks [E-meas]; RSpice's outputs were checked by exit code and row count only. Lanes buy 2.1–3.1× wall for 2.1–4.1× the CPU-seconds. Transferable mechanisms: one solve per step on a strictly linear deck (C3, exact); accept at iteration 0 (a mode; the confirming iteration is half of all Newton work, 2.0 iterations a step); growth 4× on linear decks (mode); a per-instance two-entry bit-exact evaluation memo. Certificates and residual proofs belong in tests, not in the run. ngspice still wins three latent MOS decks.

### 2.4 15-design-sweeps

- The batch primitive exists three times (`.data`/`.step` with measures, `SWEEP OPTIMIZE`, the C points API). A generation is a loop outside the DAG; the fix is one row kind.
- **Seven sites make a GPU lane's bytes depend on its batch-mates** (lane 0's pivot tape, retape, dense peel pool, waves, host share, device slices, whole-batch fallback). Six rules remove them: tape from the template's nominal circuit, a failed lane peels alone, peel chosen by n, per-lane fallbacks, a batch placed whole and once, draws keyed by (generation, candidate).
- Lane cost is affine: `G(R) = W·F + R·m`, F = 2.54 s, m = 0.844 ms, CPU c = 1.78 ms [E-est on two measured points]. A faster or second card lowers m only; "only width beats F". A100 crossover 1,000–1,900 lanes [E-est on model].
- Eight cores return two to three times more as eight runs than as eight lanes of one run [E-est]. 24 processes gave 11.1–17.0× [E-meas, older engine]. CPU SIMD lanes across sweep points: 1.05× end to end, off by default.

### 2.5 16-gpu-parity

Eighteen refusal sites. The lanes refuse 23 built-in models: 9 delay lines, 11 `.history` operators, 2 `bound_step`-only, `hfet1`. HB sample lanes refuse 63 of 86. No lane form: envelope, qpss, pnoise, pac, pxf, tran_noise, matex, tf, pz, sens, dcmatch, acmatch, disto, mc and temp sweeps. Tangents are CPU-only. A device reject sends the lane back to the CPU from its start. Contract requests named: a state kernel for `.history` and delay history (20 models), and a static flag where a setup caches homotopy knobs.

### 2.6 13-implementation and 09-after-the-levers

- Written on `dev/performance`, uncommitted, with host tests: supernode panels (C1), C3 both stages, lane-affine staging (N8), one charge evaluation per step (N3), the pure `price.place`, rent-or-buy for the device LU, `calibrate` (never run), the `dv` Newton clamp, and lane forms of the operating-point ladder, Gear 3–6 and HB samples. None of the GPU-side work has run on a card.
- Counters [E-meas]: one thread is core-bound (42–58% of slots retire on the nonlinear decks, 6–13 points lost to memory); eight lanes drop IPC to about 1. At 8 lanes the staged-stamp reduce is 18% of cycles plus 11% spin on `chain_bsim4_10k`, because a staging cell is written and reduced on different cores. The charge core runs up to three times per accepted step (6–18% of one thread). On a 99%-latent circuit two thirds of the run is work for instances that did not move.
- End state [E-est]: thick factors 50 s to about 6 s; then the rules cost more than software: two iterations a step, ngspice's grid, unfused multiply-subtract (up to 2×).
- Build cost [E-meas]: the first GPU type-check took 41 minutes of `ptxas`, 10–11 GB per kernel.

### 2.7 A2-contract and A3-lanes are frontend specifications

A2 defines `Design`, `Plan`, `Report`, `Diag` and the `Variants` builder: the contract between the frontend and the engine, plain rows and ids (`NodeId` u32, `ParamId` u16, `ModelId` u32, batches as columns, run-time `Tape`s). This is the nearest thing to the brief's "in-memory circuit description built through an API". A3 is the lane evaluator of parameter expressions: W = 1 is the oracle, default width 32, 22.6× on an arithmetic tape, at most 2.3× on a tape bound by library calls because those run lane by lane to keep bits [E-meas].

### 2.8 VerA: the lead protocol and the digital device

- Three flags: `batch_ok`, `batch_lead`, `batch_inst`. Under the lead protocol one point decides each comparison; points that disagree are marked, and the entry point reruns per distinct path. Results are bit-equal to scalar. `region()` gives a 16-bit path signature; `LeadState(W, true)` returns the signatures of a batched call for free.
- Measured in VerA's notes (not opened; quoted from `batching.md`): netlist-order batches take 1.8–3.5 runs each, slower than scalar; bucketing on the previous call's signatures gives 1.06–1.30 runs at W = 4; W = 8 spills. `updateState`, `stateCtl`, `setupInstance`, `initState` have no batched form.
- Digital device: one unknown per port bit; D2A is a `transition`-ramped conductance; A2D is a threshold with hysteresis. `request_reject_at` in a static solve means "iterate again".
- `field_use` and `limit_sim_reads` exist on branch `field-use-limit-reads-134` (33cba34), not on main.

### 2.9 VerA remote branches (17)

| Branch | Tip | Holds |
|---|---|---|
| `main` | d26fe7f, 11-03 | Release 0.23.0 |
| `sources/v0.23.0` | 1feab2b, 11-02 | Nix sources for the release |
| `field-use-limit-reads-134` | 33cba34, 11-11 | `field_use`, `limit_sim_reads` (ESpice's M7) |
| `impl-switch` | d4438b8, 12-04 | Switch to the new compiler modules; guards, `--certify` |
| `impl-mixed` | f70c99b, 12-04 | Mixed-signal work plus doc transcripts for "vera-next" |
| `doctest-next-transcripts` | dfcb642, 12-04 | Doc transcripts as the next compiler prints them |
| `impl-perf-a`, `impl-perf-b` | 4de381e, a427480, 12-04 | Generated-device build time, size and speed (cards CP1–CP8) |
| `impl-say-int` | d403155, 12-04 | Display and status on the new device; held arrays in place |
| `impl-lower-codes` | 064b3ae, 12-04 | Lowering and diagnostic codes, WIP |
| `impl-p13` | 40e75f4, 12-04 | Digital semantic backend, WIP |
| `impl-gate-cache`, `impl-fast-test` | 87c528b, 069ba21, 12-04 | Test-gate memoisation; a quick test tier |
| `l11b-timer-tol` | 46f128a, 12-03 | Timer deadline tolerance, WIP and unverified |
| `lane-b`, `claude/keen-brown-3l93e8` | 5d88c80, 12-05 | The same commit: an integration lane |
| `transition-rm` | 2ac8f2c, 12-06 | Fix list FX45–FX63 |

All still declare 0.23.0. Descriptions come from the last three commit subjects only.

### 2.10 Gompute: abd75e4 against main

| Topic | abd75e4 (pinned) | main |
|---|---|---|
| Kernel layers | Spec layer plus raw | Raw only |
| CPU path | Generic body widened by the library | Caller's own loop |
| Math bits | One body per function everywhere | One set per FMA class |
| Device info | In source, undocumented | Documented, with multi-device notes |

Facts for `src/exec/` at abd75e4 [src]:

- `sum`, `min`, `max` reassociate on the CPU too, so no preset serves an exact-class kernel.
- `AutoKernel` has only `run`, and can fall back to the CPU silently unless `initStrict()` is used.
- `.auto` probes the build machine's GPU. On a machine with none, pin `.cuda.gpu.name` or the CUDA kernel does not exist.
- `globalIdX(N)` must equal the launch block size: correct on CUDA, silently wrong on HIP.
- A device fault surfaces at the next `synchronize`. NVPTX `@atomicRmw` is always relaxed.
- Element types are fixed-width ints, f16, f32, f64; block size 1 to 1,024.
- ESpice's kernels are written against later Gompute commits (15ab581 on `main`, 70b722d on `development`), so porting one is a Gompute back-port as well as a Zig one [argued: both pins need Zig 0.18, and abd75e4 is the last 0.17 commit].

---

## 3. Porting map

Sizes are lines on `development` / `main`; 0 means absent.

| Brief part | Closest ESpice code | What must change |
|---|---|---|
| Execution layer | `analysis/gpu/driver.zig` 68/0, `context.zig` 792/776, `par_eval.zig` 748/779, `par_lanes.zig` 722/0, `exec_config.zig` 193/180 | Gompute calls are spread through `analysis/gpu/` (12.8k lines). Typed launches do not exist. Take lane-affine claims from `par_lanes.zig` |
| Lanes | `solver/lane/lanes.zig` 183/183, `lane/{lu,solver,system,clu}.zig`, `core/expr_lanes.zig` 282/0 | Back-port `@Int`. f64 only; add a precision parameter |
| Device batches, assembly | `device/batch.zig` 638/502, `stamp.zig` 340/316, `kernels.zig` 307/307, `dual.zig` 433/433, `abi.zig` 1185/1072, `batch_bypass.zig` 515/276 | `abi.zig` is a second, versioned device ABI (40 to 44 in a month). The brief wants one contract |
| Sparse LU, replay | `sparse_lu.zig` 490/901, `lu_replay.zig` 437/304, `lu_factor.zig` 427/409, `lu_runs.zig` 291/0, `subtree.zig` 434/518, `direct.zig` 967/923, `order.zig` 517/395, `nd.zig` 986/0, `kernels/lu*.zig` | Port from `development` (panels). `direct.zig` mixes policy and kernel. No per-block factor, no shared-across-lanes factor |
| Iterative | `gmres.zig` 442/388, `gcrodr.zig` 521/638, `reuse.zig` 396/0, `bbd.zig` 461/461 | `reuse.zig` is the nearest to B1: whole-matrix stale factor, f64, no tearing |
| Newton | `converger.zig` 811/686, `confirm.zig` 77/0, `newton_sys.zig` 97/97 | Encodes ngspice's published iterate; make that one acceptance policy |
| Step machine | `tran/Sim.zig` 784/689, `integrator.zig` 718/602, `trbdf2.zig` 354/0, `exprb.zig` 456/0, `device/breakpoints.zig` 103/103 | TR-BDF2 is scalar and refuses state. No dense output. Grid policy is fused with the integrator |
| Scheduler | `session.zig` 645/641, `session_sched.zig` 586/552, `session_jobs.zig` 294/294, `executor_lanes.zig` 484/453 | Apply 15's six lane-independence rules. Add the generation row |
| Planner, machine file | `price.zig` 139/0, `lu_price.zig` 184/0, `machine.zig` 938/0, `machine_keys.zig` 317/0, `gpu/context_cost.zig` 722/640, calibrate 582+353/0 | Already a pure function behind `p1`. LU half inert (`lu_host_key` = 0). Lane rows unread |
| Circuit input | `core/design.zig` 194/0, `core/plan.zig` 137/0 | Start here instead of a blank API |
| Tests | `TESTING.md` 119/91, `device/tests/jacobian_fd.zig`, `tests/metamorphic.zig`, `tests/stepmachine.zig` 354/0 | Corpus oracles are ngspice's; take the certificate and property layers |

---

## 4. GPU claims, with confidence

| Claim | Evidence | Confidence | The measurement that settles it |
|---|---|---|---|
| Host-bound lane families do not gain from a faster card | Host share 80–100% of GPU wall on the 4060 [E-meas]; model 0.27–0.40× | high | `hb_2048` and `ac_8192` under `cuda` on an FP64-class card (ESpice's GPU-4) |
| Device evaluation plus LU is 1.5–4.5× on an A100 | Two readings of one trace that disagree by 2× on `sram` | medium-low | Three timings of one chain step on an A100 (10's M0) |
| 55–263 lanes ride one refactor chain | Arithmetic on measured counts, datasheet rate, estimated L2 rate | medium | A 64-point sweep of a thick deck under `cuda` (G9 step 1) |

---

## Experiments

None. No script was written or run. Commands were `git` inspections, `wc`, `grep` and `sed`, plus one shallow, blobless clone of VerA's branch tips (depth 12) in the workspace, deleted after reading.

## Sources

**Opened in full:** brief; SHARED.md; perf_research README, 03, 07, 15, 16, 18; TODO.md Part B; VerA `lib/contract.zig`, `docs/host/batching.md`, `families.md`, `state.md`; Gompute abd75e4 `SKILL.md` (lines 60–244); Gompute main `CHANGELOG.md`.

**Opened in part:** 08 (§1–§3); 09 (lines 1–160, 340–430); 10 (§1–§2); 05 (lines 16–160); 13 (lines 1–85, 238–427); 14 (lines 28–72, 602–640); per-step-speed (lines 1–62, 200–330); A2 (lines 1–150, type surfaces); A3 (lines 1–92, 196–277); VerA `lib/sim/rt/device.zig` (header), `docs/host/device.md` (first 60 lines), `codegen/float/lanes.zig`, `file.zig`, `lead.zig`, `validate.zig` (excerpts); Gompute abd75e4 `reference.md`, `advanced.md`, `OVERHEAD.md` (sections); Gompute main README, `reference.md`, `advanced.md`, `runtime.md`, `SKILL.md` (excerpts); ESpice `TESTING.md` (first 40 lines), `docs/using/gpu.md` (two passages).

**Searched only (headings or keywords):** 01, 02, 04, 06, 11, 12, 19; `gpu-lu-memory`, `gpu-resident-and-multi-device`, `blr-circuit-matrices`, `matex-nonlinear`, `multirate`; `dev/digital-bridge/README.md`; ESpice AGENTS.md; Gompute abd75e4 `runtime.md`, `build.md`, `troubleshooting.md`, `REFERENCE.md`.

**Not opened:** 17; VerA `masks.zig`, `noise.zig`, `sim_state.zig`, `validate_*.zig`, `rt/State.zig`, `snapshot.zig`, `engine.zig`, `docs/host/tables.md`, `linking.md`; VerA's two batching measurement notes; ESpice source files beyond sizes and the top of `lanes.zig`.

**Not verified:** branch ancestry (shallow clones); the H100 figures; the `splat/select/cmp/any/all` names in `lanes.zig`; what each VerA branch holds beyond its last three commit subjects.
