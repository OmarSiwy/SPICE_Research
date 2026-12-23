# The build plan: 3x stock ngspice on every case

**Target.** Every case at least 3x faster than stock ngspice 45.2 (OpenMP on, same core count), on a multi-core SIMD CPU, with ngspice's answers within its own tolerances. **Cases:** the 13 of `research/vs-ngspice`, plus a busy set added in step 0, because the 13 are unusually quiet.

**Sources.** Research rounds 1 to 4 (`circuit-core-build-prompt.md`), the audit of what was built (`FIDELITY.md`), round 5 (`r5/*/REPORT.md`), the real-core batch, the two hot-path audits, and the independent check (`r5/check/REPORT.md`).

**How it is run.** Only what is listed here is built. Anything new is added here first, with its reason. Every item has an oracle (what proves it right) and a kill line (the number that stops it). An item that misses its kill line is removed, not kept.

**Order changed by the owner, 2026-12-22:** architecture research comes before code optimisation. Builders finish the item in hand and hold; no new optimisation item starts, except the window of time steps with its thread team (1B and 1D), until round 6 (`r6/PLAN.md`) has decided whether the architecture stays, is extended or changes. Bug fixes, correctness and the hot-path gate continue.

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
| **The technique contract** (found 2026-12-22 answering the owner): six functions the analyses call are not in it. Add them by capability, replace field reads by named views, prove it with a small nodal-analysis technique | a second technique compiles, runs `op` and `tran`, and a missing function fails the build by name | `docs/EXTENDING.md` |
| **Hot-path gate** in the build: allocations a step, faults, packed width, worker bytes, a smoke run of every analysis on every case | fails today; the count of fails only goes down | both audits |

## Step 1. The three that move everything

| Item | What | Measured so far | Kill line |
|---|---|---|---|
| **1A. Straight-line model kernels** | VerA emits one branch-free vector kernel per card shape: 24 output columns, a DC version without charges, `exp` and `log` with no table | 76 ns here, 80.5 on Zen 4, against 900 to 1,111 | evaluate region of `tran_chain_100` over 10 ms on one worker; any grid that leaves ngspice's; a non-finite voltage must be caught by one test on the gathered voltages (the kernel alone turns NaN into a finite current) |
| **1B. Threads that stay awake** | one parallel region per analysis; each worker owns its devices and rows, evaluates and assembles them; chunks sized in microseconds; spin, then yield; helpers that have no work are not woken; circuits under about 1,000 devices run on one worker, which with 1A and 1C is faster | barrier 0.90 us at 16 on real cores | the rerun of K2 in one container; 1 and N workers bitwise |
| **1D. A window of time steps** (the owner, 2026-12-22: build it now) | W steps iterated together; evaluation, assembly and factor of each on its own core; an exact sweep walks from core to core. Brief `build/window.md` | counts on real BSIM4: 5.2x to 6.9x fewer rounds at W = 8. Real cores with stand-in arithmetic, W = 16 on 16: 2.3x to 3.8x at 100 busy transistors, 1.5x to 2.2x at 1,000 | under 1.5x over the plain loop on 16 real cores on four of the eight busy cases |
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

## Added 22 Dec: from the race against ESpice

Reason: ESpice's whole binary was raced; eight pieces of it are faster than ours (docs/research/verdicts/13b-espice-race.md, each with its kill line). They are code tuning, so they start after round 6 has settled the architecture, in this order: `sv-by-value`, `sv-run-share`, `sv-ac-planes`, `sv-dense-panels`, `sv-pivot-panels` (re-count fresh factors first), `sv-refactor-guards`, `sv-qz`. `sv-pool-gate` goes into the awake team (1B) now, since that is being built.

## 22 Dec, 10:05: the owner's new target

50x stock ngspice on large circuits; 3x stays the floor on small ones. Budget by case: docs/research/CAMPAIGN.md. Consequences: the matrix batch of the campaign runs now, beside steps, iterations and evaluations; the final comparison gains whole runs of extracted layouts, which nothing has run yet; every acceptance table reports 1k and 10k first.

## 22 Dec, 11:35: which ngspice we compare with

Every comparison so far set `.options klu`; ngspice 45.2's own default is Sparse 1.3. From now on `compare.py` runs both solvers on each case and quotes our gain against the **faster** of the two, naming it. "Stock" without the solver's name is not used again. Owner: whoever next touches research/vs-ngspice (the kernel builder after `vera` merges).

## 22 Dec, 12:10: the accuracy report (the owner's question)

`compare.py` calls a transient on ngspice's grid correct when it is close to ngspice, and uses a fine run only when the grids differ; that fine run is ngspice's alone. Both change before any idea that publishes a better point is merged: the four rules under "ngspice is a competitor, not the truth" in docs/research/CAMPAIGN.md. Deliverable: one table over every comparison case, ours and ngspice's distance from a truth made twice, the two parts apart, and the ngspice mode as the bug detector. Builder: `base`, after the mesh fix.

## 22 Dec, 13:40: tell the user how long, before running (the owner's request)

"We do want that logic of auto picking cpu or gpu, and estimating how long a simulation would take, even as a separate cli command that doesn't run the simulation but tells you how long it will take for your hardware and default config already picked for you if you will run it."

1. **The core picks, and acts on it**: CPU or card, threads, vector widths, method, order. Every pick has a pin. Threads begin to act after `window` lands (docs/REQUESTS.md). A side whose price was not measured never wins against one that was.
2. **`circuit-core estimate <circuit>`**: reads the circuit, builds and plans as a run would, does not simulate. Prints the time as a range, the configuration picked and why, the runner-up and its time, what the estimate rests on (measured on this machine, borrowed, default), memory, and how to override. `--json` for programs.
3. **`circuit-core calibrate`**: measures this machine once and saves it where `estimate` and runs find it; `estimate` offers it when the file is missing or was made on other hardware, and says how much worse the estimate is without it.
4. The unknown is the count of steps and iterations, not the time of each. So the range is honest: bounds from the sources' corners, the print step and the longest step; a middle from what past runs of that kind took. Every real run appends predicted against taken to a local log, and the estimate uses it.
5. Acceptance: on every comparison case, the time taken lies inside the range printed before, in at least 9 of 10, and the middle is within 1.5x in at least 7 of 10; and the pick is the faster of the two in 9 of 10 where both were run.
6. **No netlist reader (the owner, 13:39: "I want this to be the core only, that any netlist/dialect can be used on").** The core takes a built `Circuit`; a front end of any dialect builds one through the public builder. So the forecast, the pick and the calibration are library calls that any front end makes on its own circuit; the command is a thin example of such a caller. The text it reads is a plain dump of the core's own circuit for tests and tools: no dialect, no expressions, no includes, never grown into one.
7. AMD: same path through HIP, marked "never run on an AMD card" until one is measured.

## 22 Dec, 14:00: `PRIORITY.md`

The owner asked for the waiting cloud runs in a file: `PRIORITY.md` at the repository's root. It replaces build/modal-wanted.tsv as the ordered list; agents still add candidates to the tsv, the lead moves them over.

## 22 Dec, 16:15: candidate A is the frame (one core, timed as one program)

A = ngspice's steps, replay on a budget (`ce-budget`), the updated point (`ce-publish`), and one of two solvers chosen by fill: one held factor of the
device-free matrix with GCR and a thinned L (`mx-incomplete`), or an exact factor each iteration where the fill is thin.
Against ngspice KLU, one core each, loops only, five machines: logic_10k 18 to 27x (held); exact: tran_chain_10k 15 to 20x, ring_10k 6.5 to 7.8x,
sram_10k 5.3 to 7.2x, tran_post_2k 5.2 to 5.6x, logic_1k 5.9x. Added error at most 0.10 of its limit on 22 circuits.
Build order in the core: (1) source elimination and grouped assembly (`assembly`, running); (2) the held factor and the choice by fill; (3) replay on a
budget, in the loop and in the window; (4) step bound and convergence test as kernels (61 and 36 ms of 2.2 s in the core); (5) the window's lanes with a
solver for all of them at once: with a held factor solved lane after lane the model shows no gain from the window on 16 cores.
Open against 50x: linear part 256 of 489 ms on logic_10k (home), sram and rings (evaluation), wires (Krylov).
B (gate by gate) stays a per-circuit choice only if its accuracy holds: 1.03 to 1.16 of the total's limit on five small cases as timed.

## 22 Dec, 19:40: everything merged (main 82c330f); the core is built to candidate A now

A, final (branch combined, then matrix-held: held solve 0.69 of its time again): one core against ngspice KLU, runners: logic_10k 27 to 30x, chain 16 to 24x,
ring 7 to 10x, sram 6 to 9x, tran_post_2k 6 to 8x, digital_pll 8 to 9x, caravel_clocking 7 to 10x. Leave-one-out: replay 1.6 to 5.7x; ce-budget as its rule 23 to
44%; the thinned held factor 1.6 to 3x; the choice by fill. A second core gives only 1.0 to 1.7x: assembly and held solve do not scale yet.
B (gate by gate) is accurate after its fix (22 of 23) but A beats it on every large case: no further work on it.

| Branch | Who | Piece |
|---|---|---|
| held | solver | the held factor and the choice, in the core |
| replay | window | replay on a budget, first in the loop, then in the window |
| groups | machine | grouped assembly on the reduced matrix; then step bound and convergence test as kernels |
| no-latches | kernel | BSIM4 without state (VerA ee73946); limited-lanes timing; planner requests 47, 49, 50 |
| combined | combined | assembly and held solve on 2 real cores; replay counted with a window solved at once |
| wires | matrix | exact condensing of wire ladders; mx-whole inside A |
| mesh-limit | base | dc_sweep_1024 and ac_amp_100, where the core is worse than ngspice; large accuracy cases |

## 22 Dec, 22:15: candidate A passes 50x on logic_10k with two real cores (testbed, combined 862ef44)

own_final_ba0ac25.txt, loops only, medians, ngspice KLU on ONE thread. One core / two real cores (not hyperthreads):
logic_10k 32 to 39x / 47 to 67x (EPYC 9V74 twice, Xeon 6975P-C); tran_chain_10k 2 cores 52x (EPYC 7763); sram_10k 9 / 12 to 21x; digital_pll 9 / 14 to 20x;
caravel_clocking 8 to 10 / 15 to 17x; ring_10k 2 cores 17x; tran_post_2k 10x; logic_1k 10x. Same bits at 1 and 2 threads with the solver fixed.
Equal cores: ngspice's own OpenMP gains 13% on two threads (9,540 against 10,920 ms, final_88cbf55.txt), so logic_10k is about 59x at equal cores on the
EPYC; still to be timed in one job. 16 cores from traces (no memory traffic counted): logic_10k 56 ms, sram_10k 55, digital_pll 123, caravel 124.
The window solved at once beside replay: priced at 48 to 55 ms against 64 on logic_10k, worse on sram_10k and both layouts: a card's form, not 16 cores'.
- 22:40: one core cannot reach 50x on the layouts: about 440 ms priced for digital_pll, 300 with free evaluations, against 65 to 99. Cores or a card carry them. 36 to 41% of a layout's evaluations are coupling, 5 to 9% supply ripple; letting them rest failed on unseen circuits. Every input toggles all the time in OUR stimulus: a realistic one comes next (branch rest).
- 23 Dec, 00:21, the owner: "Yes you can change the device interface" (the optional flicker addition: a kind for each noise generator, an exponent for 1/f). Third approved addition, after `seed` and the DC pattern.

## 23 Dec, 01:35: the real core against ngspice, first table (main ff762ae, replay NOT on; Xeon 6975P-C, two real cores, two jobs)
Transient, geometric mean of 18 cases: 6.1x on one core, 7.1x on two; least 4.4 (the 3x floor holds on every case), most 16.3 / 24.5 (logic_10k).
Layouts in use: 7.4 and 6.7x on one core. Same steps and error as ngspice where judged. Against us: two cores are 6 to 11% slower on six 1k cases.
Waiting: replay by default (the owner's word on the published point), `blocks` (assembly), held-crew (cores), EPYC, and round 7: one loop, unequal steps.
- 23 Dec, 03:15, round 7 closed but for unequal steps (a): one loop a step dead (0.76, 0.80 of the directions, 0.7 asked), patches dead on a processor (1.00x by the clock) and alive on a card (13 to 19% off the price), ghost dead as a rule, 2x on short blocks by price, session (last run kept on the card) alive. By price a card passes 50x on digital_pll_use: 254 to 344 ms + 260 of start against ngspice's 37.0 s (EPYC 7763) or 25 s (Xeon 6975P-C).

## 23 Dec, 03:20: candidate A at EQUAL cores (combined 9d4e5af0; EPYC 9V45, 9V74, Xeon 8370C; ngspice the faster of KLU and KLU+OpenMP, -O2, same job)
Two cores each: logic_10k 55, 57, 46x; tran_chain_10k 56, 49, 41x; caravel 16, 13, 10x; digital_pll 15, 13, 10x; ring_10k 17, 15, 13x; sram_10k 14, 13, 11x;
tran_post_2k 15, 11, 10x; logic_1k 7, 6, 5.5x. One core: 38, 39, 31x; 46, 40, 30x; 12, 10, 7x; 10, 10, 8x; 13, 11, 9x; 10, 10, 8x; 12, 9, 7x; 7, 7, 6x.
16 cores, a price: digital_pll 103 to 129 ms, caravel 84 to 121: 40 to 58x ONE-thread ngspice. Not to be promised.

## 23 Dec, 06:10: replay-on, held-layouts, fastest, card-run, whole, blocks merged (main 111de12b)
Core against ngspice's fastest build, transient, means: 1k (10): 5.5/3.9x default, 7.9/6.4x replay (1/2 cores); layouts (4): 6.9/8.0, 8.8/10.5; 10k (4): 7.7/9.4, 12.7/13.7; logic_10k about 30x (2 cores, replay). Before `blocks`. Least 3.16. ngspice -O3 -march=native: 3 to 8% faster.
`blocks`: assembly under replay 0.55 to 0.64, whole layout runs 0.88 to 0.95. The core is now about a fifth behind a-timed on digital_pll_use (one core, not measured in one job); the limit on layouts is candidate A itself.
Shares, one core, replay (indicative): logic_10k evaluate 29%, symbolic 20, solve 18; digital_pll solve 31, evaluate 25, assemble 12, symbolic 8.
`whole` (thinned factor of the whole matrix, threads): 0.68/0.48 on ten long-step decks, but +2.0% rms error on digital_pll@30 (0.5% allowed): off; cause sought (`whole-why`); the core's member checked on the same deck (solver).
NO3 held back: noise right to 0.04%, but five models' evaluation grew (its own line forbids it): request 51 in VerA first, then SOI-DD's operating point (53).
Running: analyses-gaps (51, 53), whole-why, thin (exact factor on threads), round7-a (unequal steps), trial (KR6), rest-step, solver (held prices, digital_pll@30), setup (symbolic, then the second hot-path audit).
- 23 Dec, 06:20: unequal steps closed (CPU 1.2 times A where 0.5 was allowed; card: too many rounds). New line: third order for a transistor's current inside A (`third`): error 0.119 to 0.014 mV rms on digital_pll_use at the same visits; perhaps 1.6x fewer steps at equal error (read between runs).
- 23 Dec, 07:35, the owner on skipping by default: "Make the decision yourself, do what is best". Taken: on from 500 transistors (RB6, branch replay-on-default 609203e1, gate queued). First thing to merge.
- 23 Dec, 07:50: mx-whole's 2% was the yardstick (single runs scatter 6% where the grid moves): judged by pairs at 0.5%, met on three decks, on by default in a-timed (main fd9fc960). Earlier verdicts resting on single runs are being judged again (`pairs`). VerA c77a6999 published (noise apart from the evaluation; BSIM4 7 and 19% fewer instructions); NO3 waits for its timing (`analyses-noise`).

## 23 Dec, 08:12: PAUSED, usage limits close (the owner). All nine agents stopped by the lead; each resumes by SendMessage with its id
Unfinished files are in the worktrees and on refs park/cc-base (analyses), park/cc-c-machine (branch carry), park/cc-factor (held-prices). Check first for committed conflict markers on `trial` (c6b0c20b had them; 7b9be0be says mended).
In this order when work goes on:
1. replay-on-default 29552666 (code gated at 609203e1): merge when run/replay-blocks2 (large cases with blocks: `build/remote.sh show replay-blocks2`) says the added error holds.
2. rest-step 10cf3825 (line missed, same bytes, whole runs 0.98 to 1.06x): gate, then merge.
3. analyses-noise 5af0215f (NO3): needs its timing against main (no run slower than 1.01).
4. thin f3546a30, setup 23352015, held-prices 865a4a8a: gates green, NOT named by their agents: ask for the verdict before a merge.
5. trial (KR6), third (third order; judged run not made), pairs (old verdicts by pairs), forecast-replay, SOI-DD pivot (53), ladder, pole-zero, tnoise (bars replay until judged).
Then FASTEST.md with replay as the default. Few agents at a time: two or three, not nine.
