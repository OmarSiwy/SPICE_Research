# 12. Planner, scheduler, bench and tests

## The answer

- **Decide by counts, then by price.** What is computed follows from the circuit and the accuracy asked; where it runs follows from measured prices. The two never mix, so a wrong price costs time and never an answer.
- **Give cores to independent work first.** Whole circuits and sweep segments side by side beat threads inside one circuit: 5.7 to 7.3x against 2.1 to 3.1x on eight cores (measured, ESpice, [15-design-sweeps, 6](sources/espice/15-design-sweeps.md#6-does-parallel-across-runs-always-beat-series)). Split one circuit only from about 1,000 devices up ([PLAN, Step 1](sources/lead/PLAN.md#step-1-the-three-that-move-everything)).
- **Bytes do not depend on workers, width or batch mates.** That property makes every other check cheap: counts are compared, not timed.
- **A ceiling must come from outside the program.** Our bench called a 900 ns evaluation "at its ceiling"; a prototype runs it in 76.
- **Every choice needs a writer for its input and a case that reaches it.** Four built features sat unused because nothing filled the number they read.

## What to do

**Planner** (`src/session/plan/`). `place(machine file, features, accuracy, pins)` is pure: no clock, no probe, no memory of an earlier run ([ARCHITECTURE, 14. Planner](../ARCHITECTURE.md#14-planner-srcsessionplan)). Rules, in order:

1. *Combination* from features and the accuracy contract alone. A registered item runs by itself when its features admit it, its class is allowed and its own check passes. `reference` allows exact items only.
2. *Host ceiling*: if what stays on the host takes over 1/1.3 of the run, no card is asked (9 of 20 ESpice decks decided, measured; [r3 audit, 5. Reconciled state](sources/r3/audit/AUDIT.md#5-reconciled-state)).
3. *Oracle bit*: a card that has not passed the bitwise suite is never chosen.
4. *Lane batch*: price = max(one call, lanes x pairs x pair price), once from the session's whole population.
5. *Factor*: rent until the missed saving is 1.3x the build, then buy.
6. *Ordering*: nested dissection if 0.38 of the pairs would repay ordering it, then if the counted pairs repay the walk by 1.3x ([DECISIONS K14](../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a); the rule itself is undocumented decision OR3).
7. *Lanes for a thin factor*: 32 unknowns and up, at most 8 pairs a row, 300 refactors and up, one circuit at a time (branch `factor`).
8. *Threads*: cheapest measured count. No machine file has the rows yet.

**Machine file**: ZON, each number with its evidence, an unknown number absent. A path with a missing row is not priced and stays on the host. Add: thread rows at 1 to 16 workers, throughput of J runs at once by size, the kernel's 76 ns as `evaluate`'s ceiling, an inner lane count from each analysis.

**Scheduler** (`src/session/sched/`). Requests form a graph; equal requests are one row; a row's wave is its longest prerequisite chain; rows of one analysis on one pattern form a batch. Six rules keep lanes independent ([ARCHITECTURE, 13. Scheduler](../ARCHITECTURE.md#13-scheduler-srcsessionsched)): pivots come from the pattern or the lane itself, a failed lane leaves alone, nothing depends on how many failed, fallbacks are per lane, a family is placed once, nothing is drawn in completion order. Change next: teams sized by need ([verdict D-S4](verdicts/12b-planner-and-scheduler.md)), and a ready queue keyed by wave and row once a case shows idle cores.

**Cuts**: a chunk is a function of the batch and the cost of an item, never of the worker count. At 76 ns an item and 20 us a chunk that is 263 devices ([example](examples/deterministic_chunks.py)).

**Bench** (`bench/`, `bench/bottleneck/`). Regions are the stages of the spine; calls and items are exact and must match between 1 and N workers. Weakest = share x (1 - ceiling / measured), among regions over a tenth of the run.

**Tests**: name the independent judge before the code. In order of strength used here: exact arithmetic or a closed form; the width-1 or one-worker run, bitwise; a second method; ngspice's counts; ngspice's values within a stated tolerance; a fine-step reference where grids differ.

**Gates in force**: 1 worker equals N; every width equals width 1; each lane equals its run alone; 100 random numberings within 1.3x and one answer; ngspice's points, rejections and iterations, or more by the known limiter iterations; known gaps fail as listed; allocations, faults and worker bytes counted by `zig build hotpath`.

## What we measured

| What | Number | Basis | Source |
|---|---|---|---|
| Fork and join, today's pool | 11 to 29 us at 2 to 16 workers; 58 to 85 after 1 ms idle | measured, 32-core EPYC | [multicore, 6. The pool](../../research/multicore/REPORT.md#6-the-pool) |
| Spinning barrier, 16 workers | 0.90 us, p90 under 1.03 | measured, two hosts | [r5 modal batch, Kill lines](sources/r5/modal-batch/REPORT.md#kill-lines) |
| BSIM4 on a million devices, 32 threads | 24 to 30x | measured | [multicore, 7. The calibrated machine file](../../research/multicore/REPORT.md#7-the-calibrated-machine-file) |
| Same model inside our transients, 16 workers | 1.0x, 2.4x, 8.1x at 100, 1k, 10k transistors | measured in core | [multicore, 3. The core as built](../../research/multicore/REPORT.md#3-the-core-as-built-from-the-archive-r2) |
| Outer against inner parallelism, 8 cores | 5.7 to 7.3x against 2.1 to 3.1x | measured, ESpice, different deck sets | [15-design-sweeps, 6](sources/espice/15-design-sweeps.md#6-does-parallel-across-runs-always-beat-series), [02-baseline, Thread scaling](sources/espice/02-baseline.md#thread-scaling) |
| Outer scaling with size, 24 processes | 17.0x at 855 unknowns, 11.1x at 8,505 | measured, ESpice laptop | [15-design-sweeps, 5](sources/espice/15-design-sweeps.md#5-cpu-or-gpu-for-a-batch-of-r-runs) |
| Card crossover for transient lanes | about 2,700 lanes, 4,800 with the margin | fitted to two points, ESpice, RTX 4060 | [15-design-sweeps, 5](sources/espice/15-design-sweeps.md#5-cpu-or-gpu-for-a-batch-of-r-runs) |
| Our planner on three calibrated card files | all 25 bench cases stay on the host | measured rows | [BENCH, 2. The cases](../BENCH.md#2-the-cases), [DECISIONS G7](../DECISIONS.md#gpu-the-bitwise-oracle-on-cards-the-calibration-tool-measured-machine-files-plan-phase-6) |
| Sweep priced as one lane | actual over estimate 1,194 | measured in core | [BENCH, 13](../BENCH.md#13-the-small-signal-cases) |
| Probe cost | 30 to 33 ns a region call | measured in core | [REVIEW, Notes](../REVIEW.md#notes) |
| Shuffled mesh before the matching fix | 0.6 s to 2.1 and 7.1 s; 32 to 39 s in the check | measured in core | [DECISIONS SO1](../DECISIONS.md#the-linear-solver-plan-step-4), [r5 check, 1. Corrections](sources/r5/check/REPORT.md#1-corrections-by-what-they-cost-the-plan) |
| Lane batch keeps SIMD after re-pivot | wall 1.8 to 2.1x | measured in core | [BENCH, 18.1](../BENCH.md#181-item-3-lane-batches-keep-simd-after-a-re-pivot-decisions-k22-k23) |
| Shared factor for 1,024 samples | 9.05 to 2.68 ms | measured in core | [BENCH, 21](../BENCH.md#21-b4s-shared-factor-registered-item-4-request-19-the-ensemble-against-the-per-lane-path) |

## Closed, and why

- One template factor for a whole sweep: a lane's bytes would depend on another lane ([DECISIONS K2](../DECISIONS.md#the-sparse-lu)). K22 and K23 gave the speed without it.
- Sleeping at once after each run: right for ESpice's report of spin, wrong at 20 us a wake ([DECISIONS F5](../DECISIONS.md#foundation)).
- Chunks cut by worker count: bytes move with the thread count ([DECISIONS F6](../DECISIONS.md#foundation)).
- Margin of 3.3: kept a 5.6x winner off the card ([DECISIONS P3](../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5)).
- Probing the machine at plan time: the verdict changed with the core the thread landed on ([build brief, 4. Architecture](sources/lead/circuit-core-build-prompt.md#4-architecture)).
- Prefetch between cores: slower by 10 to 22% at 100 lines; send a packed copy ([r5 modal batch, Kill lines](sources/r5/modal-batch/REPORT.md#kill-lines)).

## Open

Ordered by what they could be worth. Each has a verdict with its next experiment.

1. **Teams of workers sized by need** (D-S4, ES15-Outer, ES15-Job). Five circuits of 300 transistors on 16 cores fit neither of the scheduler's two modes. Independent by construction, no new mathematics.
2. **The planner cannot see the lanes inside a query** (BN-Inner), so sweeps and AC are priced 1,000 times too low.
3. **The bench needs a new ledger before threads stay awake** (BN-Probe). Stages will overlap; "one region at a time" ends.
4. **Thread rows are written by nobody** (D-P6), **right-hand-side counts by no analysis** (RQ-36, 7 to 15x unused).
5. **Thirteen decisions are cited in the code and exist nowhere** (D-Docs): K24, K25, OR2 to OR5, PA2, PA3, PA6, HG1 to HG4. BENCH "section 23", cited for the ordering's prices, is about bug fixes.
6. **A ready queue in place of waves** (D-S2): no case with unequal runs exists to decide it. [Example](examples/schedule_waves.py): 19 against 11 time units.
7. **Refactors are assumed to be 300 for every transient** (D-OR3), so long runs refuse the ordering that would repay them.
8. **Starts judged on one run** (ES06-29): move `gmin` by 1% thirty times and compare spreads.

9. **Internal nodes of BSIM4 were judged as currents** (D-L7) until HF12: a floor of 1e-12 V in place of 1e-6, and no gmin in the ladder. It cost 2 to 6% of the iterations of a transient and the held factor of the whole circuit; it was not the cause of the known gap `bsim4_resistance_modes`.
10. **No measured ensemble has device mismatch** (D-B11).

*Contradictions.* [ARCHITECTURE, 17. The time loop, events and the registered items](../ARCHITECTURE.md#17-the-time-loop-events-and-the-registered-items) still says N2 runs only when pinned; the code runs a trial solve since 5d61a87. `src/session/plan/registered.zig` counts B5 and N2 as proven; neither has a wall-time win on a case a user would run through the planner.

*Weak evidence.* Outer against inner scaling comes from two different deck sets and an old engine. The card crossover is a line through two points.

- [ES15-Stream](verdicts/12b-planner-and-scheduler.md#es15-stream-compute-measures-while-running-and-keep-no-waveforms-open) (added by the check, 2026-12-22): keep measures, not waveforms; 6.5 GB to 168 MB on 1,000 rows in ESpice.

## Where it lives in the code

| Part | Module | State |
|---|---|---|
| Planner, registered items, prices | `src/session/plan/`, `src/session/run/features.zig`, `admission.zig` | built |
| Machine files, calibration | `tests/placement/machines/`, `src/session/calibrate/` | built; no thread rows, no throughput rows, no pool latency |
| Scheduler | `src/session/sched/` | built; two worker modes only |
| Pool | `src/base/exec/pool.zig` | built; sleeps at once; replaced by PLAN 1B |
| Probe, bench | `src/base/probe/`, `bench/bottleneck/`, `bench/` | built |
| Hot-path gate | `tools/hotpath/` | built, first version |
| Known gaps | `tests/known_gaps.zig` | four: resistance modes, exact products, digital state in a period, warped envelope |
| Card path | request 45, 46 | missing; PLAN step 5 |

Verdicts: [tests and bench](verdicts/12a-tests-bench-and-foundation.md), [planner and scheduler](verdicts/12b-planner-and-scheduler.md), [starts and sweeps](verdicts/12c-newton-start-and-sweep-decisions.md), [order and factor](verdicts/12d-ordering-and-factor-decisions.md), [analyses](verdicts/12e-analysis-decisions.md), [devices](verdicts/12i-device-decisions.md), [time loop and skipping](verdicts/12f-time-loop-and-skipping-decisions.md), [solve, assembly, tearing](verdicts/12g-solve-assembly-and-torn-decisions.md), [all other recorded decisions](verdicts/12h-other-recorded-decisions.md). Examples: [placement](examples/place_by_price.py), [waves](examples/schedule_waves.py), [chunks](examples/deterministic_chunks.py), [weakest region](examples/weakest_region.py), [held factors](examples/rate_aware_acceptance.py).

## References

- ESpice `15-design-sweeps.md` (read): six lane rules, affine lane price, outer against inner. Its web sources (HSPICE, Xyce, Dakota manuals; Desautels et al., JMLR 15, 2014; Hansen, arXiv 1604.00772) were read by its author, not here.
- Graham's bound and ski rental are the known results behind waves and rent-or-buy; no source cites them, so neither is marked read.
- Higham, *Accuracy and Stability of Numerical Algorithms*: the backward-error bound of the solver tests (cited in [PROVENANCE, The slice](../PROVENANCE.md#the-slice), not marked read).
