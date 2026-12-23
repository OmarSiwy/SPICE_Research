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
5. Three ideas shorten the chain: many steps iterated together (<<r5w-W>>, study running), one solve a step (<<r1-A14>>), and blocks relaxed over a window (<<cA11-WR>>).

## What to do

**Price every idea with this equation at today's costs, on a quiet and a busy case.**

| Term | Today in the core | Target | Basis |
|---|---|---|---|
| one evaluation | 900 to 1,111 ns | 76 to 87 | prototype {evl:1. Where the nanoseconds}, real cores {mod:Kill lines} |
| replay test, a quiet device | none | 8 to 11 ns; 18 at 10,000 devices | prototype {sm:2. Independent} |
| assembly, 100 transistors | 8.5 us an iteration | 0.24 | prototype {sm:S2 and S3} |
| factor and solve, 54; 1,094 unknowns | 1.9; 28 us | 0.6; 6.0 | prototype {ck:2. Solver} |
| step passes, 54; 1,094 unknowns | about 10; 53 us | 0.6-1.4; 3.5-6.5 | prototype {sm:1. Where} |
| barrier at 16 workers | 21.5 us fork and join | 0.90 | real cores {mod:Kill lines} |

**Which lever attacks which factor.**

| Factor | Taken | Quiet circuit | Busy circuit | Would do more |
|---|---|---|---|---|
| Steps | ngspice's grid; TR-BDF2 where a step costs more than its solves | capped by the deck's largest step on 182 of 231 | set by edges and error | <<r2-B5>>, <<r3-S1>> |
| Iterations | prediction, wave-order start, torn rails | 2.06 to 2.55 a step | 2.4 to 2.8 a step | <<r1-A14>>, <<r5t-C7>> |
| Dependent rounds | none | 476 to 589 | up to 1,185 | <<r5w-W>>, <<cA08-ms>> |
| Evaluations | replay; none at acceptance | 3.5x to 218x fewer | 1.4x to 3x fewer | <<cA11-latency>> |
| ns an evaluation | straight-line kernel in lanes | 10x | 10x | see file 10 |
| Assembly | root staging, source elimination | 35x | same | |
| Factor, solve | lane factor | 3x to 5x | same | <<r5s-S7>> |
| Set-up | static pattern, memo, arenas | decides `op_chain_100` | small | |

**Rules.**

- Under about 1,000 devices run one worker ({ck:7. Interactions}).
- Do not multiply gains from different reports: replay, the kernel and threads all spend the same evaluation time, and each report measured from a different base ({ck:6. Evaluation}).
- An idea that reduces work and one that shortens the chain are different purchases. Say which.

## The sequential floor

Three levels, from the inside out.

1. **Inside an iteration**: devices are independent; assembly is by row; a thin factor has 12 levels ({tl:2.4 R5 and R6}); then a barrier.
2. **Iterations of one step**: each needs the last one's voltages. Two is the least the acceptance rule allows (<<r5-floor2>>).
3. **Steps**: step n+1 needs step n's charge and current. But after linearising, that need is **one linear recurrence**. Evaluation and factorisation of many steps do not depend on each other; only a sweep of solves does.

Level 3 is why a window can work. Its floor is the sweep: every solve of the run stays in series, 589 x 0.2 us at 54 unknowns and 476 x 2.7 us at 1,094.

An estimate (model: the toy's gain in rounds, measured costs, no replay; the example computes it):

| Case | Cores | Threads inside a step | Window | Ratio |
|---|---|---|---|---|
| `logic_100` | 16; 64 | 3.44; 2.98 ms | 1.54; 0.87 | 2.2; 3.4 |
| `logic_1k` | 16; 64 | 14.3; 9.1 | 11.1; 5.2 | 1.3; 1.7 |
| `tran_post_200` | 16; 64 | 4.3; 3.9 | 2.7; 2.2 | 1.6; 1.8 |

So a window pays most where threads fail: small busy circuits on many cores. It has not run on a real circuit. The model divides evaluation perfectly over the cores; the kernel at 1,000 transistors and 16 threads measured 12.1 us an iterate where the arithmetic gives about 5 ({mod:The BSIM4 kernel}), and a window would meet the same loss.

## What we measured

| What | Number | Basis | Source |
|---|---|---|---|
| Evaluation's share, `tran_chain_100` | 64.5 of 76 ms | core, 1 worker | {sm:1. Where} |
| Evaluation's share of ngspice, pre-layout | 83-88% at 1k, 77-81% at 10k | ngspice 45.2 | {br:2.2} |
| Iterations; steps, chain; post-layout | 589; 231 and 476; 231 | core equals ngspice | {tl:2.3 R4} |
| Iterations; attempts, `logic_1k` | 1,185; 422 | core | {vs:8.} |
| Prototype loop, replay with VerA's code | 13.4 ms | prototype, 1 core | {sm:1. Where} |
| Replay and kernel together | 1.72 ms | prototype, 1 core, evaluation stage | {ck:1. Corrections} |
| Best worker count, `tran_chain_100` | 1 | prototype | {ck:7. Interactions} |
| What dominates after all of it | time no region claims, step passes, convergence test | model | {ck:8. Combined} |
| Low; high estimate at 16 cores, 13 cases | 2.8-16x; 5.9-52x ngspice at 16 threads | model | {ck:8. Combined} |

## Closed, and why

- <<r5s-S6>> lockstep team: 7% at 8 workers, and one core suffices.
- <<r5s-D1>> code generated for one circuit: saves 0.2 ms, costs 0.4 s. Reopens above about a million iterations.
- <<r5s-D3>>, <<r5s-D8>>, <<r5s-D9>>: regions mixed in VerA's code, coloured stamps, asynchronous updates.
- <<r5s-D10>>, <<r5s-D11>>: caches between runs, a warm process: too little on these cases.
- Better Newton rates (<<r5t-C8>>): bounded by the two-iterate floor.

## Open

- **Discards priced with old costs.** <<r5s-D2>> (SIMD across transistors) was reversed by the kernel. The parallel-in-time family is re-judged in [04b](verdicts/04b-parallel-in-time.md), the formulations in [02a](verdicts/02a-formulations.md).
- The busy set has no combined estimate: the plan says so ({pl:What it should reach}).
- At 10,000 devices the replay test costs 60 ms a run against under 3 for the awake evaluations (arithmetic from {ck:7. Interactions}).
- No model here has run inside the core with kernel, replay and lane factor together ({ck:10. Not settled}).

## Where it lives in the code

| Piece | Where | State |
|---|---|---|
| Regions and counts | `src/probe/`, `bench/` | built |
| Prices for placement | `src/plan/cost.zig`, `src/plan/machine.zig` | built; prices predate the kernel |
| Kernel, awake threads, replay | PLAN 1A, 1B, 1C | 1A building (branch `vera`), others planned |
| Passes, assembly, set-up | PLAN step 2 | partly landed |
| Window of steps | none | study running, `/home/claude/work/r5/window/` |

## References

- Collection, [complexity](sources/collection/complexity/01-cpu-and-gpu-complexity.md): formulas per formulation and analysis (read).
- Gulati, Croix, Khatri, Shastry, ASP-DAC 2009: 30-40x on evaluation gave 2.36x on the run, the arithmetic of this file (read in round 3, {li:2. Novelty}).
- Benk, Denk, Waldherr, J. Math. Industry 7:12, 2017, [doi](https://doi.org/10.1186/s13362-017-0042-z): partition bypass worth about 20% (read, {li:1.2 Preconditioned}).
