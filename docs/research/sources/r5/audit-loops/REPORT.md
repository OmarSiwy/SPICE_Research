# Hot-path audit, scope `loops`

Code: `cc-audit` at c7fc7d8, `src/` unchanged. Host: 2 vCPUs of one Sapphire Rapids class core at 2.3 GHz, L2 2 MiB. Drivers, scripts and logs are beside this file. Fixes were priced in a scratch copy (`lab/`) with run-time switches: one binary, interleaved runs, under the lock. Every switch except `noaccept` gave bitwise-identical results on the cases checked. "Multicore run" means `research/multicore/runs/run-2` (Zen 4, 32 cores, `main` before the parity work).

## 0. Bugs in the code

1. **Shooting fails at its own default.** `pss` with an even number of steps a period fails after 100 periods; with an odd number it converges. Three circuits out of three: `ac_amp_100` 100 and 200 steps fail, 101 and 201 converge in 1 iteration; `tran_chain_100` the same, 8 iterations; `ac_cs_1001` the same, 1 iteration. The default is 100. Likely cause, argued and not proven: under the trapezoid a stiff or algebraic mode has a one-step factor of -1, so an even count gives a monodromy eigenvalue of +1 and `I - M` is singular. `analysis/pss.zig`, `periodic/flow.zig`.
2. **Cancelled rows run anyway.** `sched/run.zig` says a cancelled lane "never ran" and tells `runBatch` to skip it; `run/root.zig`'s `batch` calls `A.run` regardless. With the operating point forced to fail, `tran_chain_100` still made 86,200 device evaluations and took 105 ms; a `pnoise` whose `pss` failed ran 14 s (87 s at twice the frequencies), then reported `cancelled`. Fix: drop cancelled lanes in `Spine.batch`, return when none is left.
3. **A debug check runs in ReleaseFast, and compiles badly for Zen 4.** See section 1.

Smaller: pinning `initialiser` for a session's operating point refuses the transient that depends on it (integrator and steady pins are filtered per family; this one is not).

## 1. The lead's questions

**The 245 ns a device per accepted step is the assertion in `acceptStep`, not `settle`.** `device/assembly/root.zig:267` asserts `std.mem.eql(pending, committed)` over the whole state plane. `std.debug.assert` evaluates its argument in ReleaseFast. Built for `znver4`, Zig compares 64-byte vectors and assembles each vector one byte at a time (64 masked `vpbroadcastb` a vector, seen in the disassembly).

| Per 8-byte entry (`zen/settle.zig`, run on this host) | `znver4` build | native build |
|---|---|---|
| `settle` | 3 to 6 cycles | 2.9 to 4.9 |
| the assertion | 29 to 35 cycles | 0.35 to 2 |

BSIM4 has 22 state fields, so the Zen 4 build costs about 840 cycles a device, about 230 ns at 3.7 GHz; the multicore run shows 242 to 250 ns at every size. I could not run on Zen 4: the match is by code generation and arithmetic. It is serial, so its share grows with workers: at 16 workers the unclaimed time is 707 of 2,792 ms on `tran_chain_10k`, 147 of 1,048 on `tran_post_2k`, 73 of 577 on `tran_chain_1k`. On this host the two together cost 31 ns a device-step in cache and 88 ns at 10k.

**Is the work needed?** No. The copy: `accept` writes every pending field, so with one lane a pointer swap replaces commit, copy-back and check (tested, bitwise). The evaluation before it: see F2. For an element whose voltages did not change, the update returns the committed state, by the generated code (argued).

**Does BSIM4's `evaluate` read committed state?** Yes, but only in its 5 charge outputs of 142, where it cancels: `q = pq + s (Q(v) - pb)`, a telescoping sum. Test: 256 random points under default, moved and NaN state.

| Model | State fields | Outputs changed by a moved state | By NaN |
|---|---|---|---|
| `bsim4va` | 22 | 5 charges, at most 4.1e-14 relative | the same 5 |
| `mos1` | 48 | none | 6 charges (read, never moves under the DC `SimState`, request 28) |
| `psp103`, `diode` | 0 | none | none |

Of the hand-written models only `toggle` and `nand` declare state. So a BSIM4 element at unchanged voltages needs no evaluation for its currents or Jacobian; its charge moves by rounding only.

**Step control, commit and output on `tran_post_200`: 47 us a step here, by cycle counters.** They are one-lane scalar loops over 1,094 unknowns (F5).

| Pass, us a step | now | vectorised | What it does |
|---|---|---|---|
| commit moves (`Past.accept`) | 18.2 | 1.7 | copies 8 planes, one branch an entry; a pointer rotation would cost nothing |
| record | 9.7 | 6.5 | appends one value at a time; the rest is probably page faults of a growing array |
| bounds (truncation error) | 9.6 | 5.6 | about 7 divides a row |
| charges | 3.7 | 3.3 | sparse product |
| predict | 2.2 | 0.4 | one integer division an entry |
| rates; seed limits; other | 1.9; 1.2; 0.5 | 0.9; 1.1; 0.3 | |

## 2. Heavy functions and their shares

Region shares, % of one-worker run (`audit-linear/logs/shares`, 3 runs, same commit; `tran_chain_10k` ran under load):

| Case | evaluate | assemble | converge | step control + commit | output | set-up (symbolic, schedule) | factor + solve | unclaimed |
|---|---|---|---|---|---|---|---|---|
| `op_chain_100` / `1k` / `10k` | 63 / 66 / 65 | 2 / 2 / 3 | <1 | 0 | <1 | 29 / 27 / 24 | 2 / 2 / 2 | 3 / 3 / 6 |
| `tran_chain_100` / `1k` / `10k` | 85 / 85 / 78 | 7 / 8 / 14 | 3 | 1 | <1 | 1 | 2 / 1 / 1 | 2 |
| `tran_post_200` / `2k` | 68 / 69 | 10 | 3 | 5.5 | 1.8 / 1.2 | 1 | 9 | 2 |
| `dc_sweep_64` / `1024` | 85 / 86 | 6 | 3 | 0 | <1 | 2 / 1 | 2 | 2 |
| `ac_cs_1001` / `ac_amp_100` | 12 / 12 | 6 / 12 | <1 | 0 | 17 / 15 | 29 / 12 | 17 / 39 | 18 / 11 |
| `op_mesh_1k` | 10 | 2 | <1 | 0 | 0 | 4 | 85 | 0 |

Inside `evaluate` on `tran_chain_100` (cachegrind instructions, whole run = 100): `evalQ` 44, `hexp` 8, `hlog` 6, the `linearize` entry 7, library chunk with `shift` 6, `accept` entry 3.5, `limit` 1.6, `gather` 1.

Outside the 13 cases, one run each: mixed-signal counter: assemble 25%, step control 14, unclaimed 18. Two time scales: factor 26, assemble 24. Shooting (ring): solve 21, assemble 20. Harmonic balance: solve 81. Noise and S-parameters: factor 73 to 80. Transfer function: evaluate 83. Sensitivity: evaluate 70. Pole-zero: dense eigenvalues 37, output 46.

Not measured: `bypass`, B4, B5's audit, warped envelope (not built), the calibration's kernels, `src/output/` encoders under load.

## 3. Verdicts

P pass, R pass with reason, F fail, n not applicable, ? read but not measured. "Pf" is prefetching.

| # | Function | Branch | Data | Pf | SIMD | Threads | Alloc |
|---|---|---|---|---|---|---|---|
| 1 | BSIM4 `evalQ` and `linearize` entry | R | F | F | F | R | P |
| 2 | `hexp`, `hlog` | F | P | n | F | n | n |
| 3 | `accept` evaluation (state) | P | F | R | F | R | P |
| 4 | `settle` and its assertion | P | F | R | F | F | P |
| 5 | `limit` and `shift` (library chunk) | F | F | R | F | R | P |
| 6 | terminal gather | P | P | R | R | R | P |
| 7 | pull assembly (`pull`, `reduce`) | R | F | R | F | F | P |
| 8 | `limitedLanes` | P | P | R | F | F | P |
| 9 | `newton.accept` | P | P | R | F | R | P |
| 10 | step passes (predict, history, rates, bounds) | F | P | R | F | R | P |
| 11 | commit moves, record | R | F | R | F | R | R |
| 12 | clock, events, locate | R | P | n | n | R | P |
| 13 | P4 waves | F | F | R | F | F | P |
| 14 | DC sweep segments | P | P | R | F | P | F |
| 15 | AC segments (fill, copy out) | P | R | R | R | P | F |
| 16 | noise, S-parameter, transfer loops | ? | ? | ? | ? | ? | P |
| 17 | sensitivity | ? | F | ? | ? | R | F |
| 18 | shooting, balance, PAC, PNOISE | ? | ? | ? | ? | ? | P |
| 19 | run set-up (`Spine.build`, `pattern.build`) | R | R | R | R | F | F |
| 20 | planner, schedule | P | P | n | n | R | P |
| 21 | pool | P | F | n | n | F | P |

Reasons for R:
- **Branches.** `evalQ` mispredicts 1.6% of its branches under cachegrind; they are model regions, and masking computes both sides. Pull loops over 1 to 6 terms a slot: 2.4 to 3.4%.
- **Threads.** 6, 9, 10, 11 and 12 take under 20 us a call on small circuits, under one fork and join (11 to 29 us). 1, 3 and 5 are threaded in chunks of 57 instances (about 43 us): right for BSIM4 at 1k, but 100 instances make 2 chunks.
- **SIMD of the gather.** One load and store an entry; 1.9 ns an entry at 10k.

**Bitwise equality of 1 and 2 workers** held on all 9 sessions tried (AC, DC, transients, operating point, noise, S-parameters, balance, mixed signal). Two vCPUs only.

**SIMD, counted by execution** (AVX2 build, callgrind): 65% of flops packed on `tran_chain_100`, 61% on `tran_post_200`. Only `evalQ` (81%) and its entry (96%) are packed. `hexp`, `hlog`, pull, shift, apply and `limit` are **0%**. On AVX-512, `evalQ` has 51 packed 512-bit instructions, 1,495 at 256 bits and 1,768 scalar ones. An iteration's evaluation does about 5,900 flops with its helpers in about 2,200 cycles: 2.7 flops a cycle against a peak of 32 (two 512-bit FMA units assumed).

**Working set.** A BSIM4 instance is about 1.7 KB: 1,136 bytes of staged outputs, 176 of unknowns, 352 of state. L1 holds 28, L2 about 1,200; 10k is 17 MB.

## 4. Prefetching, stream by stream

Timed on `tran_chain_10k` cut to 0.2 ns, 5 interleaved rounds a set. Noise is about 4%, so I call only the first row a result.

| Stream | Kind | Result |
|---|---|---|
| Staged outputs: 142 columns, 2 lines each per 16 instances | jumping; more streams than the hardware follows | write prefetch one block ahead: run **x0.93 to 0.94**, evaluate x0.92 to 0.93. Two blocks the same; four: no gain |
| The same, in tiles of 16 instances holding all outputs | sequential | evaluate x0.95, but assembly x1.28: net x0.97. With the prefetch x0.95 |
| Pull's staged cells | indexed | 16, 64 or 128 terms ahead: x1.00 to 1.04, nothing |
| Gather's solution reads | indexed | 16 or 32 ahead: x1.01 to 1.04, nothing: the solution of 10k transistors is 40 KB and fits L1 |
| History and state planes | sequential | hardware follows |
| P4 waves, 2 instances a call | restarts | tiles x0.97 on `op_chain_10k`; the cost there is F4, not misses |
| Data in L2 (`tran_post_200`, `op_chain_1k`) | | the write prefetch costs 3 to 4% |
| `tran_post_2k` (3.4 MB) | | write prefetch x1.04, nothing; tiles x0.94 |

**Rule.** Prefetch only the staged outputs, only when a batch's stage exceeds L2 (about 1,700 BSIM4 instances). The distance is one block because a block takes about 12 us, far above any latency. For a short loop it would be latency over time per element, so the machine file needs a measured memory latency; it has none.

## 5. Fails, by cost

**F1. The assertion** (section 1): 6 to 7% of one-worker transients on Zen 4, up to 25% at 16 workers. Remove it, or guard it with `std.debug.runtime_safety`; swap the planes.

**F2. A device evaluation per accepted step that changes nothing.** `accept` costs 279 ns a device-step on `tran_chain_100`. Without it: same grid, same iteration counts, voltages within 6.4e-14 V.

| Case | run without `accept` |
|---|---|
| `tran_chain_100` | x0.905 |
| `tran_post_200` | x0.93 |
| `tran_post_2k` (cut) | x0.89 |
| `tran_chain_10k` (cut) | x0.92 |

It is tolerance class, not bitwise. BSIM4's state is a path sum that telescopes; left at zero it gives the charge directly. Fix in VerA: emit no state for a path charge whose integrand is exact. Until then, a per-model flag "state cancels", proven by the test in section 1. `toggle` and `nand` still need theirs.

**F3. Memory returned to the kernel between batches.** `smp_allocator` maps and unmaps every block above 32 KiB, so each batch faults its pages again.

| Case | faults, today | kept pages | kept, huge pages |
|---|---|---|---|
| `ac_amp_100` | 6,405 | run x0.60 | **x0.565** |
| `op_chain_100` | 308 | | x0.87 |
| `op_chain_10k` | 29,526 | | x0.87 (162 faults) |
| `op_mesh_1k` | 30,340 | x0.97 | x0.945 |
| `op_chain_1k` | 2,933 | | x0.92 |

These are first runs in a fresh process, so a one-shot command gains too. `op_chain_10k` allocates 157 MB (123 MB live), 68 MB of it in `core/pattern.zig`. Fix: section 6.

**F4. `shift` searches its layout on every call.** `kernel/library.zig` finds each partial's row by linear search, per output, per call. P4 calls it with 2 instances: 21.7% of `op_chain_10k`'s instructions, 38 ms measured. A table built once per model: `op_chain_10k` x0.91, `op_chain_100` x0.89, `dc_sweep_64` x0.95. With huge pages: **x0.77 and x0.75** on the two chains. Bitwise.

**F5. One-lane work is scalar.** Solver passes vectorise over lanes (`solver/groups.zig`), and transients, warm sweeps and operating points of one circuit have one lane. `limitedLanes` takes 3.3 ns an entry, 0.27 vectorised. All passes over entries at width 8: `tran_chain_100` x0.94, `tran_post_200` x0.95, `tran_post_2k` x0.96, `tran_chain_10k` x0.95, `dc_sweep_64` x0.95. Bitwise. Fix: `groups.run` takes a second axis, entries, when `lane_count == 1`.

**F2, F5 and the write prefetch together**, one worker: `tran_chain_100` x0.84 (no prefetch), `tran_post_2k` x0.845, `tran_chain_10k` x0.865; with tiles and huge pages `tran_chain_10k` x0.805. F4 is not in these.

**F6. What stays serial or splits too finely** (multicore run, `main`). At 16 workers of `tran_chain_10k`, converge takes 255 ms (245 at 1). Assembly on `tran_chain_1k` goes from 65 to 140 ms, step control from 3.6 to 30: chunks of 4,096 slots hold 10 to 30 us, about one fork and join. Fix: size chunks in microseconds; have the worker that evaluated a chunk compute its "limited" flag and its share of the pull (W2, W10).

**F7. Pool.** `run` wakes and waits for every helper even when 2 chunks need one (`exec/pool.zig`): 21.5 us against 10.9 for a pool of 2. That is `tran_post_200`'s case, 2 chunks a batch, and its evaluation ran x0.8 at 16 workers. No spin. `pending`, `generation` and the task share a cache line that every helper writes. Chunks of 57 are not whole cache lines, so neighbouring workers share a line in each of 142 columns; use 64.

**F8. Sensitivity evaluates parameters it does not report.** `sens.zig` allots two lanes to each of 1,400 parameters, but only the 152 sources, resistors and capacitors have a derivative; the rest publish NaN. On `ac_amp_100`: 560,200 evaluations, 1.1 GB, 271,000 faults, 1.2 to 2.1 s. Lanes for declared parameters only would cut 89% of evaluations and memory (counted).

**F9. `hexp` and `hlog`** are scalar calls inside `evalQ`; `hlog` mispredicts 12 to 15% of its branches under cachegrind's simple predictor. At 20 cycles each, at most 2.7% of `tran_chain_100`. The `evaluation` topic owns the vector versions.

## 6. The allocator view

**Allocations inside loops, after warm-up**

| Analysis | Per step, iteration or point | Verdict |
|---|---|---|
| Transient (8 circuits, up to 7,588 steps) | 0 a step, 0 an iteration; the waveform grows by doubling | pass |
| Newton on the direct replay | 0 | pass |
| Warm DC sweep | 66 a 32-point segment, 31 of them one a point (`solveNext`) | fail; costs under 2% |
| AC | 16 a 64-frequency segment, about 11 of them mapped | **fail**, F3 |
| `op_mesh_1k` | about 24 a factorisation (`sparse_lu/root.zig:322` and `:615`, `pivot.zig:271`) | fail; `audit-linear`'s |
| Noise, S-parameters, transfer, PSS, PAC, PNOISE, balance | 0 a point or step | pass |
| Sensitivity | 0 a point, 1.1 GB at the start | fail, F8 |

**Lifetimes**

| Lifetime | Today | Should be |
|---|---|---|
| Circuit | arena in the builder | keep |
| Topology (patterns, maps, symbolic) | `gpa`, about 60 blocks, freed one by one | one arena a session on 2 MiB huge pages; a scratch arena for `pattern.build` |
| Plan, schedule | arena and `gpa` | keep |
| Analysis batch (planes, stage, numeric) | `gpa`, 25 to 40 blocks a batch | one block sized at `init`, 64-byte aligned planes, huge pages above 2 MiB |
| AC and DC segment | `gpa` on the worker (128 of 407 allocations on the helper) | a bump arena a worker, reset per segment, kept across segments |
| Factor values that may grow | `gpa` | the batch's arena with kept capacity |
| Waveform | `ArrayList` on `gpa`, doubling, then copied at publish | reserve from the step estimate; hand over instead of copying |
| Results | caller's arena | keep |

**Alignment and first touch.** Planes are 8-byte aligned by type. `Stage.init` fills the fields on the calling thread; cells are first touched by the worker that evaluates them. Unmeasurable on one core.

**Page faults, 10k cases:** operating point 29,526; transient 35,676, 0.6 to 2% of the run. Huge pages matter for operating points, AC and set-up. For the transient alone they were within noise.

## 7. Checks for every build

`scripts/gate.py <driver>` exits non-zero on a failure. Today: **16 of 23 checks fail**.

1. Allocations: a run twice as long may not allocate more (3 of 9 fail).
2. Page faults of a second run in one process at most 64 (9 of 9 fail).
3. A session whose operating point failed evaluates nothing after it (fails).
4. Named passes hold packed instructions (3 of 4 fail). `policy.bounds` is a wrapper: that check must name the inlined body.

Worth adding: packed share by execution (`scripts/packed.py`, floor 60%), mispredictions a thousand instructions (`scripts/cgtab.py`), even and odd `pss` steps, and a search for `assert(` on a slice comparison.

## 8. What I distrust

- Everything about 16 cores is the older multicore run or arithmetic. The Zen 4 explanation needs one run of `zen/settle_znver4` there: it should print about 30 cycles an entry for the assertion.
- The machine was shared. Ratios within 4% are noise; `tran_post_200` spread more (medians and minima differ by up to 14%).
- 10k and 2k transients were timed over 0.2 ns, not 2 ns. Start-up weighs more there.
- Cachegrind ran an AVX2 build with 5 instructions patched for valgrind 3.22. Its answers match on three cases; on `op_mesh_1k` the patched build took 41 iterations against 48, so I use no mesh figure from it.
- `pz` failed on `ac_amp_100`, under its size limit. I did not find out why.
