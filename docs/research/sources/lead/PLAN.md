# The build plan: 3x stock ngspice on every case

**Target.** Every case at least 3x faster than stock ngspice 45.2 (OpenMP on, same core count), on a multi-core SIMD CPU, with ngspice's answers within its own tolerances. **Cases:** the 13 of `research/vs-ngspice`, plus a busy set added in step 0, because the 13 are unusually quiet.

**Sources.** Research rounds 1 to 4 (`circuit-core-build-prompt.md`), the audit of what was built (`FIDELITY.md`), round 5 (`r5/*/REPORT.md`), the real-core batch, the two hot-path audits, and the independent check (`r5/check/REPORT.md`).

**How it is run.** Only what is listed here is built. Anything new is added here first, with its reason. Every item has an oracle (what proves it right) and a kill line (the number that stops it). An item that misses its kill line is removed, not kept.

## Binding rules

- **O-TI:** no joint solve for the state and the crossing time (US 8,437,988).
- **O-BA:** no pre-summed matrix of skipped devices' conductances or capacitances (US 10,002,217). A skipped device's stamps are read from its own cells.
- **O-NV:** a refactor never writes the new matrix into the zeroed L+U pattern and eliminates there (US 9,170,836). Values pass through a per-worker work buffer.
- **The device interface** gains `seed` and the DC pattern, nothing else. Everything new from VerA goes through the mapping layer.
- **Bytes:** 1 worker equals N workers; every width equals width 1.
- **The five properties** (branchless, data oriented including prefetching, SIMD, multithreaded, allocator) are pass marks, checked by the gate from step 0 on.

## What it should reach

Estimates from the independent check: 16 cores against stock ngspice at 16 threads, each surviving idea counted once. Neither column is a bound: the model kernels, replay and the lane factor have not run inside the core yet.

| Case | Today, at the core's best count | Low | High |
|---|---|---|---|
| `op_chain_100` / `1k` / `10k` | 1.2 / 1.9 / 6.8 | **2.8** (4.0 with the stage memo) / 5.1 / 16 | 6.5 / 16 / 52 |
| `tran_chain_100` / `1k` / `10k` | 0.67 / 0.44 / 1.45 | 3.6 / 5.4 / 6.3 | 8.8 / 20 / 40 |
| `tran_post_200` / `2k` | 0.84 / 1.5 | 4.1 / 6.0 | 12 / 22 |
| `dc_sweep_64` / `1024` | 0.25 / 0.22 | 3.1 / 3.1 | 7.1 / 5.9 |
| `ac_cs_1001` / `ac_amp_100` | 3.1 / 1.7 | 3.8 / 3.6 | 8.4 / 8.2 |
| `op_mesh_1k` | 0.35 | 4.8 | 18 |

The busy set has no estimate yet: replay helps little there, so it rests on the model kernels and threads.

## Step 0. A clean base

| Item | Oracle | Source |
|---|---|---|
| Merge the finished `parity`, `factor` stage 2 and `ordering` commits | full gates | done on branch `audit` |
| **Bugs:** shooting fails at even step counts; cancelled rows still run; assertion over the state plane runs in ReleaseFast; `sens` and `tf` get a start they cannot use, and `tf` crashes; a row that did not run is published; `pz` fails at 3 or more stages and drops valid poles; AC `sens` evaluates 18x too many lanes; pinning a start refuses the transient | a red test for each, then green | both audits |
| **Busy cases:** ring oscillators, random logic, SRAM, a switching analog block, 100 to 10,000 transistors, beside the 13 | ngspice's answers | `small`, `timeloop` |
| **Step control on device charges** (added 2026-12-22: the busy cases take up to 25 rejected steps against ngspice's 5 and up to 14% more iterations; the 13 quiet cases never showed it). Prove the cause first; expected: ngspice bounds the step on each device's own charges and their currents, the core on each row's summed charge | ngspice's accepted points, rejections and iterations on every busy case; the 13 unchanged | `base` item 2 |
| **Hot-path gate** in the build: allocations a step, faults, packed width, worker bytes, a smoke run of every analysis on every case | fails today; the count of fails only goes down | both audits |

## Step 1. The three that move everything

| Item | What | Measured so far | Kill line |
|---|---|---|---|
| **1A. Straight-line model kernels** | VerA emits one branch-free vector kernel per card shape: 24 output columns, a DC version without charges, `exp` and `log` with no table | 76 ns here, 80.5 on Zen 4, against 900 to 1,111 | evaluate region of `tran_chain_100` over 10 ms on one worker; any grid that leaves ngspice's; a non-finite voltage must be caught by one test on the gathered voltages (the kernel alone turns NaN into a finite current) |
| **1B. Threads that stay awake** | one parallel region per analysis; each worker owns its devices and rows, evaluates and assembles them; chunks sized in microseconds; spin, then yield; helpers that have no work are not woken; circuits under about 1,000 devices run on one worker, which with 1A and 1C is faster | barrier 0.90 us at 16 on real cores | the rerun of K2 in one container; 1 and N workers bitwise |
| **1C. First-order replay** | a device that moved at most `vntol` since its last evaluation keeps its linear model; re-evaluated when Vds changes sign (kinks declared by the model) or when limited | evaluations 3.5x to 218x fewer on the 13, 1.4x to 2x on busy logic; confirmed twice | under 1.3x fewer on random logic; any change of step or iteration count |

## Step 2. What is left around the model

| Item | Measured so far | Kill line |
|---|---|---|
| Source elimination, and the pattern built on the kernel's 24 columns plus 5 site charges (45 root outputs for models without a kernel) instead of 142 | assembly 5.0 to 0.14 ms (prototype) | over 1 us an iteration on `tran_chain_100` |
| No evaluation at acceptance; state planes swapped, not copied | run x0.89 to 0.93 | grid or iterations change |
| Passes over unknowns vectorised when there is one lane; history planes rotated | x0.94 to 0.96; commit 18.2 to 1.7 us | bitwise |
| Set-up: `charge_flux_mna.unknowns` and the pattern on root outputs (the ordering is a sliver of this region), `shift`'s table | `shift` x0.89 to 0.91; symbolic target 0.63 to 0.1 ms | `op_chain_100` symbolic over 0.2 ms |
| Memory: one arena a lifetime, kept between batches, huge pages from 2 MB, 64-byte alignment, a bump arena a worker | `ac_amp_100` x0.57, `op_chain_10k` x0.87 | page faults of a second run over 64 |
| Prefetch: the staged outputs only, only past L2; the distance from the machine file | x0.93 on `tran_chain_10k` | re-timed after 1A, which removes most of those columns |

## Step 3. Operating points and sweeps

| Item | Measured so far | Kill line |
|---|---|---|
| Torn-rail start for supply meshes: each node of a resistive net takes the source nearest by resistance | 2 iterations against 26; 2 to 4 with 7 to 341 mV of drop. This one item carries the mesh | over 5 on `op_mesh_1k` |
| DC pattern without capacitors, as cover where the torn start does not apply | mesh 695 to 216 ms | a node outside tolerance |
| Memo of solved stages in the wave-order start | 300 evaluations to 20 | under 2x fewer |
| Sweeps: short warm segments, an early fall to the wave-order start, replay along the segment | `dc_sweep_64` 2.1 ms, `_1024` 8.1 ms on one worker (prototype) | under 3x ngspice on either |

## Step 4. The linear solver

| Item | Measured so far | Kill line |
|---|---|---|
| **Match on the diagonal first**, off it only for source branches | with nodes declared in another order, our mesh goes from 0.7 to 32-39 s and KLU's factor from 4.9 to 94-280 ms | cost may not depend on node order |
| Thin factor in lanes with independent-set ordering, through a work buffer (O-NV); a row's level counts L and U both | 6.04 us against KLU's 30.1, with the buffer. The prototype took levels from U alone and gave wrong voltages on 5 of 9 shuffled numberings | over 10 us on `tran_post_200`; any wrong answer on 100 shuffled numberings |
| Mesh: the stage-2 tiles already built, 64-byte aligned, with a packed divide | 1.3 to 1.4 ms a replay against KLU's 4.7 | bitwise the column walk |
| Fresh pivoted factor: symmetric pruning, resume at the step that failed | 1.84x to 2.44x, same bits | L differs |
| Wide batches: 64 lanes an entry | 2.5x to 5.9x past L2 | the width suite |
| AC, noise, S-parameters, sensitivity on one segment driver | AC 0.83 us a frequency (8x KLU) | over 1.5 us |
| Harmonic balance transforms as packed tables; shooting's columns in lanes; dense kernels 8 wide | 9x to 14x; 2.5x to 3.4x; 2.1x | bits |

## Step 5. Close the gaps to the original architecture plan

The original plan is `circuit-core-build-prompt.md`. These items are required, not optional. They do not move the 13 cases, so they come after steps 1 to 4.

| Item | Today | Complete when |
|---|---|---|
| A6, noise of a transient | backward Euler only; no transient records a trajectory | runs on a recorded trapezoid trajectory with events, against the covariance recursion |
| S4, warped envelope | contract only | against the VCO case of round 3 |
| B4, Monte Carlo on a shared factor | runs only when pinned; no Sobol, one weight function | admitted by features; Sobol and mean-shift sampling; unbiased against plain Monte Carlo |
| Shooting | dense update | matrix-free Newton-Krylov above the size where it wins |
| Pole-zero | dense, 200 unknowns | sparse shift-invert above that, checked against the dense path |
| Noise and sensitivity | no flicker noise; linear elements only | flicker and device parameters, against ngspice |
| Continuation ladder | rungs missing against `cktop.c` | every rung of ngspice's ladder |
| **GPU path** (requests 45 and 46; it was missing from this plan until 2026-12-22) | the hand-written models' and solvers' kernels are proven bitwise on three cards, but the runtime refuses a plan that places work on a card, and production models have no card entry | a session runs a batch on a card end to end with the host's answers, chosen by the calibrated planner; BSIM4 through the straight-line kernels |
| Last pass | | every row of `FIDELITY.md` re-judged by someone who built none of it: complete, or replaced by something measured better, with the number |

**Features with no step of their own until 22 December 2026.** Nobody builds them now. Each line says what the core must offer first; the reasons are in the ideas' verdicts (`docs/research/find.py -v <id>`).

| Feature | What the core must offer |
|---|---|
| Loop gain (cA06) | in an AC run, a voltage in series with a named branch and a current from it to ground, two solves on one factor |
| Phase noise of an oscillator (cA08-ppv) | the noise densities of every device at each step of a period; `periodic.Flow` has the steps and the transposed solves |
| All operating points of a loop (r3-P5) | an operating point that starts from a list of known roots and scales Newton's step by them: the step-scale hook in `newton.zig` |
| Digital state in a periodic run (D-P9p) | the bits as part of the period's state, a ratio from the user, a check that they return |
| Counters that ask for their N-th edge (r4-D7, with r3-S2) | a second answer in the digital contract: wake me at the N-th edge, beside wake me at a time |
| Self-heating (SH-diode, and any other model) | an unknown that is a temperature and not a voltage, with its own tolerance; a model variant with one more port |
| Current density and voltage drop checks (ES-EMIR) | each device's terminal currents at accepted points, handed to a listener |
| Ideal delay lines (ES-DLINE) | a ring of past values an instance, its length set at the start, read by interpolation |

## Step 6. Check it again

1. A second hot-path audit by auditors who built none of it: the same five properties, a before and after table for every function. Every fail is fixed or given a measured reason.
   It also covers **cache pollution** (the owner, 2026-12-22: "sometimes the cache grabs stuff we don't want"): for each hot loop, the bytes used out of every cache line fetched (hot and cold fields sharing a line, sparse picks from wide records, lines the hardware prefetcher brings past the end of short runs), and whether streaming stores help for large write-only outputs. Pass mark: at least 75% of fetched bytes used in the loops that leave L2, or a measured reason. Prefetching is timed again there on the new code, on real cores.
2. The comparison on 16 and 32 real cores against stock ngspice, the 13 cases and the busy set.

## Not built, and why

| Idea | Why |
|---|---|
| Sorting transistors by region for SIMD | 0.75x to 1.01x where the plan assumed 0.45x; 1A replaces it |
| Tree-parallel factor of thin circuits | the graph is a path: 2x at most |
| Thin and mesh factors split over 16 cores | 4.6x to 4.9x and 2.5x on real cores, under their lines |
| Prefetch in the solver, the gather, the assembly and between cores | no gain or slower, measured in all four; layout is the fix |
| Padding to whole cache lines at 1,000 transistors | 0% |
| METIS ordering on our mesh | 1.27x the work of minimum degree there; kept for large designs, by counts |
| Starting the next step early; lockstep teams; new mesh fronts | an iteration falls to 3 to 4 us, too short to hand off; the tiles are as fast as the fronts |
| Generated code per circuit | saves 0.2 ms, costs 0.4 s |
| Parareal, quadratic predictor, chord steps, tables, f32 iterates | see `r5/*/REPORT.md` |
| Values-only last iteration | needs an accuracy number of our own: the owner's decision, off by default |
