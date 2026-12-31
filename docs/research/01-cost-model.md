# 01 The cost model

What a run costs, which lever attacks which factor, and what stays sequential. Verdicts in depth: [verdicts/01-cost-model.md](verdicts/01-cost-model.md). Runnable: [examples/solve_cost_model.py](examples/solve_cost_model.py).

## The answer

```
time = set-up
     + steps x ( per-step passes
               + iterations x ( evaluations x ns / workers + assembly + factor + solve + 2 barriers ) )
```

1. **Evaluations x ns** was 85% of a small transient. Two levers take it: the straight-line kernel (900 to 76-87 ns) and first-order replay (3.5 to 218 times fewer evaluations when quiet, 1.4 to 3 when busy).
2. What is left is per-step passes, assembly, factor and solve: microseconds each, and serial.
3. **Steps x iterations is the length of the chain, and no taken lever shortens it.** It is 589 for a 2 ns chain and 1,185 for a busy block of 1,000 transistors. ngspice's rule needs two iterates a step, so better Newton methods save at most 1.3x (quiet) to 1.4x (busy).
4. Threads divide only the evaluations inside one iteration. Under about 1,000 transistors an iteration is a few microseconds and they stop helping.
5. What waits for what in every analysis, how many rounds that is and what 8, 16 cores and a card can make of it: [the map](../../research/parallel/README.md#1-the-map-what-waits-for-what), 28 December 2026. Three ideas shorten the chain: many steps iterated together ([r5w-W](verdicts/04b-parallel-in-time.md#r5w-w-newton-over-a-window-of-time-steps-taken-building-with-ce-publish); counted on real BSIM4 and timed at 1.45 to 3.75x the planned loop on 16 real threads, stand-in arithmetic), one solve a step ([r1-A14](verdicts/04a-steps-and-skipping.md#r1-a14-one-solve-a-step-linearly-implicit-methods-taken-as-c-ros3p)), and blocks relaxed over a window ([cA11-WR](verdicts/04b-parallel-in-time.md#ca11-wr-waveform-relaxation-taken)).
6. **A run of milliseconds is start and frames** (28 December 2026, [small](../../research/small/README.md)). Of the smallest runs 0.75 ms is a start that need not be ([small-start](verdicts/01-cost-model.md#small-start-the-start-without-what-a-small-deck-never-uses-taken)). Of an iteration some 4,000 instructions are the same at 3 unknowns as at 37 ([small-flat](verdicts/02b-assembly-and-reductions.md#small-flat-one-circuits-iteration-as-one-flat-list-taken-planned-under-32-unknowns-its-line-missed-at-32-and-37)). Neither pays alone: of 81 circuits under 3 times ngspice 5 to 16 pass by the start, 9 by the frames, 25 to 36 by both.

## What to do

**Price every idea with this equation at today's costs, on a quiet and a busy case.**

| Term | Today in the core | Target | Basis |
|---|---|---|---|
| one evaluation | 900 to 1,111 ns | 76 to 87 | prototype [r5 evaluation 1. Where the nanoseconds](sources/r5/evaluation/REPORT.md#1-where-the-nanoseconds-go), real cores [r5 modal-batch Kill lines](sources/r5/modal-batch/REPORT.md#kill-lines) |
| replay test, a quiet device | none | 8 to 11 ns; 18 at 10,000 devices | prototype [r5 small 2. Independent](sources/r5/small/REPORT.md#2-independent-check-of-timeloops-r1) |
| assembly, 100 transistors | 8.5 us an iteration | 0.24 | prototype [r5 small S2 and S3](sources/r5/small/REPORT.md#s2-and-s3-root-staging-and-source-elimination) |
| factor and solve, 54; 1,094 unknowns | 1.9; 28 us | 0.6; 6.0 | prototype [r5 check 2. Solver](sources/r5/check/REPORT.md#2-solver-s1-and-s6) |
| step passes, 54; 1,094 unknowns | about 10; 53 us | 0.6-1.4; 3.5-6.5 | prototype [r5 small 1. Where](sources/r5/small/REPORT.md#1-where-the-time-goes-today-and-the-floor) |
| barrier at 16 workers | 21.5 us fork and join | 0.90 | real cores [r5 modal-batch Kill lines](sources/r5/modal-batch/REPORT.md#kill-lines) |

**Which lever attacks which factor.**

| Factor | Taken | Quiet circuit | Busy circuit | Would do more |
|---|---|---|---|---|
| Steps | ngspice's grid; no second integrator (SC15) | capped by the deck's largest step on 182 of 231 | set by edges and error | [r2-B5](verdicts/04a-steps-and-skipping.md#r2-b5-step-machine-tr-bdf2-chosen-by-cost-discarded), [r3-S1](verdicts/04b-parallel-in-time.md#r3-s1-multirate-with-a-charge-ledger-open) |
| Iterations | prediction, wave-order start, torn rails | 2.06 to 2.55 a step | 2.4 to 2.8 a step | [r1-A14](verdicts/04a-steps-and-skipping.md#r1-a14-one-solve-a-step-linearly-implicit-methods-taken-as-c-ros3p), [r5t-C7](verdicts/03-operating-point-and-newton.md#r5t-c7-skip-the-confirming-iterate-on-an-estimate-of-curvature-discarded) |
| Dependent rounds | none | 476 to 589 | up to 1,185 | [r5w-W](verdicts/04b-parallel-in-time.md#r5w-w-newton-over-a-window-of-time-steps-taken-building-with-ce-publish), [cA08-ms](verdicts/04b-parallel-in-time.md#ca08-ms-multiple-shooting-taken) |
| Evaluations | replay; none at acceptance | 3.5x to 218x fewer | 1.4x to 3x fewer | [cA11-latency](verdicts/04a-steps-and-skipping.md#ca11-latency-latency-idle-regions-cost-nothing-discarded-on-busy-circuits-an-option-where-nearly-all-sleep) |
| ns an evaluation | straight-line kernel in lanes | 10x | 10x | see file 10 |
| Assembly | root staging, source elimination | 35x | same | |
| Factor, solve | lane factor | 3x to 5x | same | [r5s-S7](verdicts/02a-formulations.md#r5s-s7-ladder-condensation-open) |
| Set-up | static pattern, memo, arenas | decides `op_chain_100` | small | |

**Rules.**

- Under about 1,000 devices run one worker ([r5 check 7. Interactions](sources/r5/check/REPORT.md#7-interactions)).
- Do not multiply gains from different reports: replay, the kernel and threads all spend the same evaluation time, and each report measured from a different base ([r5 check 6. Evaluation](sources/r5/check/REPORT.md#6-evaluation-k1)).
- An idea that reduces work and one that shortens the chain are different purchases. Say which.

## The sequential floor

Three levels, from the inside out.

1. **Inside an iteration**: devices are independent; assembly is by row; a thin factor has 12 levels ([r5 timeloop 2.4 R5 and R6](sources/r5/timeloop/REPORT.md#24-r5-and-r6)); then a barrier.
2. **Iterations of one step**: each needs the last one's voltages. Two is the least the acceptance rule allows ([r5-floor2](verdicts/01-cost-model.md#r5-floor2-two-iterates-a-step-the-floor-of-the-acceptance-rule-taken)).
3. **Steps**: step n+1 needs step n's charge and current. But after linearising, that need is **one linear recurrence**. Evaluation and factorisation of many steps do not depend on each other; only a sweep of solves does.

Level 3 is why a window can work. Its floor is the sweep: every solve of the run stays in series, 589 x 0.2 us at 54 unknowns and 476 x 2.7 us at 1,094.

**Superseded 2026-12-22 by real cores** ([log](../../research/window/logs/real-cores-2026-12-22.md)): at 16 threads 2.3 to 3.8x at 100 transistors, 1.5 to 2.2x at 1,000, with the sweep walking from core to core. The estimate before it (model: the toy's gain in rounds, measured costs, no replay; the example computes it):

| Case | Cores | Threads inside a step | Window | Ratio |
|---|---|---|---|---|
| `logic_100` | 16; 64 | 3.44; 2.98 ms | 1.54; 0.87 | 2.2; 3.4 |
| `logic_1k` | 16; 64 | 14.3; 9.1 | 11.1; 5.2 | 1.3; 1.7 |
| `tran_post_200` | 16; 64 | 4.3; 3.9 | 2.7; 2.2 | 1.6; 1.8 |

So a window pays most where threads fail: small busy circuits on many cores. It has not run on a real circuit. The model divides evaluation perfectly over the cores; the kernel at 1,000 transistors and 16 threads measured 12.1 us an iterate where the arithmetic gives about 5 ([r5 modal-batch The BSIM4 kernel](sources/r5/modal-batch/REPORT.md#the-bsim4-kernel-us-an-iterate-epyc-median)), and a window would meet the same loss.

## What we measured

| What | Number | Basis | Source |
|---|---|---|---|
| Evaluation's share, `tran_chain_100` | 64.5 of 76 ms | core, 1 worker | [r5 small 1. Where](sources/r5/small/REPORT.md#1-where-the-time-goes-today-and-the-floor) |
| Evaluation's share of ngspice, pre-layout | 83-88% at 1k, 77-81% at 10k | ngspice 45.2 | [build brief 2.2](sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice) |
| Iterations; steps, chain; post-layout | 589; 231 and 476; 231 | core equals ngspice | [r5 timeloop 2.3 R4](sources/r5/timeloop/REPORT.md#23-r4-forward-pipelining-bitwise-or-discard) |
| Iterations; attempts, `logic_1k` | 1,185; 422 | core | [vs-ngspice 8.](../../research/vs-ngspice/REPORT.md#8-the-step-bounded-on-the-devices-own-charges-docsdecisionsmd-sc1-to-sc3) |
| Prototype loop, replay with VerA's code | 13.4 ms | prototype, 1 core | [r5 small 1. Where](sources/r5/small/REPORT.md#1-where-the-time-goes-today-and-the-floor) |
| Replay and kernel together | 1.72 ms | prototype, 1 core, evaluation stage | [r5 check 1. Corrections](sources/r5/check/REPORT.md#1-corrections-by-what-they-cost-the-plan) |
| Best worker count, `tran_chain_100` | 1 | prototype | [r5 check 7. Interactions](sources/r5/check/REPORT.md#7-interactions) |
| What dominates after all of it | time no region claims, step passes, convergence test | model | [r5 check 8. Combined](sources/r5/check/REPORT.md#8-combined-estimate-16-cores-against-stock-ngspice-at-16-threads) |
| Low; high estimate at 16 cores, 13 cases | 2.8-16x; 5.9-52x ngspice at 16 threads | model | [r5 check 8. Combined](sources/r5/check/REPORT.md#8-combined-estimate-16-cores-against-stock-ngspice-at-16-threads) |

## Closed, and why

- [r5s-S6](verdicts/01-cost-model.md#r5s-s6-lockstep-team-discarded) lockstep team: 7% at 8 workers, and one core suffices.
- [r5s-D1](verdicts/01-cost-model.md#r5s-d1-straight-line-code-generated-for-one-circuit-discarded) code generated for one circuit: saves 0.2 ms, costs 0.4 s. Reopens above about a million iterations.
- [r5s-D3](verdicts/01-cost-model.md#r5s-d3-eight-wide-groups-that-mix-regions-of-veras-code-discarded), [r5s-D8](verdicts/01-cost-model.md#r5s-d8-colouring-stamps-so-that-threads-can-write-the-matrix-directly-discarded), [r5s-D9](verdicts/01-cost-model.md#r5s-d9-asynchronous-newton-discarded): regions mixed in VerA's code, coloured stamps, asynchronous updates.
- [r5s-D10](verdicts/01-cost-model.md#r5s-d10-topology-cache-on-disk-taken-the-order-alone-for-thick-circuits-run-again), [r5s-D11](verdicts/01-cost-model.md#r5s-d11-warm-process-taken-planned-for-cards): caches between runs, a warm process: too little on these cases.
- Better Newton rates ([r5t-C8](verdicts/03-operating-point-and-newton.md#r5t-c8-chord-broyden-anderson-aspin-raspen-inexact-newton-discarded)): bounded by the two-iterate floor.

## Open

- **Discards priced with old costs.** [r5s-D2](verdicts/01-cost-model.md#r5s-d2-simd-across-transistors-in-small-transients-open-re-judge) (SIMD across transistors) was reversed by the kernel. The parallel-in-time family is re-judged in [04b](verdicts/04b-parallel-in-time.md), the formulations in [02a](verdicts/02a-formulations.md).
- The busy set has no combined estimate: the plan says so ([PLAN What it should reach](sources/lead/PLAN.md#what-it-should-reach)).
- At 10,000 devices the replay test costs 60 ms a run against under 3 for the awake evaluations (arithmetic from [r5 check 7. Interactions](sources/r5/check/REPORT.md#7-interactions)).
- No model here has run inside the core with kernel, replay and lane factor together ([r5 check 10. Not settled](sources/r5/check/REPORT.md#10-not-settled)).

## Where it lives in the code

| Piece | Where | State |
|---|---|---|
| Regions and counts | `src/base/probe/`, `bench/` | built |
| Prices for placement | `src/session/plan/cost.zig`, `src/session/plan/machine.zig` | built; prices predate the kernel |
| Kernel, awake threads, replay | PLAN 1A, 1B, 1C | 1A building (branch `vera`), others planned |
| Passes, assembly, set-up | PLAN step 2 | partly landed |
| Window of steps | branch `window`; study programs in `research/window/` | building |

## References

- Collection, [complexity](sources/collection/complexity/01-cpu-and-gpu-complexity.md): formulas per formulation and analysis (read).
- Gulati, Croix, Khatri, Shastry, ASP-DAC 2009: 30-40x on evaluation gave 2.36x on the run, the arithmetic of this file (read in round 3, [r3 literature 2. Novelty](sources/r3/literature/REPORT.md#2-novelty-verdicts)).
- Benk, Denk, Waldherr, J. Math. Industry 7:12, 2017, [doi](https://doi.org/10.1186/s13362-017-0042-z): partition bypass worth about 20% (read, [r3 literature 1.2 Preconditioned](sources/r3/literature/REPORT.md#12-preconditioned-krylov-for-transistor-level-jacobians-bears-on-b1)).
