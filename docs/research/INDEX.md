# Research: start here

Everything the project has researched, in one place: what the best simulator should do, what was tried, why each idea was taken or discarded, and what nobody has tested. Built on 2026-12-22 from 125 documents (about 470,000 words): the owner's teaching collection, ESpice's performance notes, research rounds 1 to 5, the measurements on real cores and cards, and the builders' decisions.

**How to use it.** Find your question below and read that topic's "The answer". Before proposing an idea, run `python3 find.py <words>`, then `python3 find.py -v <id>` for its reasoning. The same search reads every decision ([DECISIONS](../DECISIONS.md)) and every line of the [log](16-log.md) where they stand, and `-v NL23` opens the decision of that number. An idea has one row and one full verdict; its other names are in the `also` column, and `-v` accepts them (`B5` opens `r2-B5`). If it was discarded, answer the recorded reason first. If its assumptions are out of date, say which.

## By question

| Question | Read |
|---|---|
| What does a run cost, and what stays sequential? | [01 cost model](01-cost-model.md) |
| Which equations: NA, MNA, charge/flux, tableau, MONA, state space? | [02 formulations](02-formulations.md) |
| How to reach the operating point; Newton, limiting, sweeps | [03 operating point and Newton](03-operating-point-and-newton.md) |
| Steps, events, skipping, windows of steps, parallel in time | [04 transient and time](04-transient-and-time.md) |
| AC, noise, sensitivity, pole-zero, periodic, envelope, Monte Carlo, digital | [05 other analyses](05-other-analyses.md) |
| Ordering, factor, solve, lanes, many right-hand sides | [06 linear solver](06-linear-solver.md) |
| Extracted layouts, supply meshes, torn Krylov, wire reduction | [07 large and post-layout](07-large-and-post-layout.md) |
| When a card wins; launches, layouts, what is missing | [08 GPU](08-gpu.md) |
| Zig, Gompute, lanes, f32, bitwise rules | [09 toolchain and precision](09-toolchain-and-precision.md) |
| BSIM4 and PSP cost, model compilation, math functions | [10 device evaluation](10-device-evaluation.md) |
| Layout, cache, prefetching, threads, allocators, the five properties | [11 CPU architecture](11-cpu-architecture.md) |
| Planner, machine file, scheduler, bench, oracles | [12 planner, scheduler and tests](12-planner-scheduler-and-tests.md) |
| How fast are we against ngspice, and what is each number worth? | [13 against ngspice](13-against-ngspice.md) |
| Which circuits do we lose, get wrong or refuse? | [the coverage table](../../research/coverage/table.tsv), [read with](verdicts/13-against-ngspice.md#ng-coverage-circuits-of-every-category-against-ngspice-taken) |
| What did ESpice do faster? | [the race](verdicts/13b-espice-race.md) |
| Why does a circuit stop, or come out wrong, and how do we keep it from happening? | [15 robustness](15-robustness.md) |
| Papers and patents, and our rule for each | [14 references and patents](14-references-and-patents.md) |
| What do we not build because of a patent? | [BLOCKED_OPTIMIZATIONS](../BLOCKED_OPTIMIZATIONS.md) |
| What was decided, by which number, and why? | `python3 find.py <words>`, or [DECISIONS](../DECISIONS.md) |
| Did we ever try that, and on which day; what is a lead with a number and nobody on it? | [16 log](16-log.md) |

**Asked often, answered in one line**

| Question | Answer | Reasoning |
|---|---|---|
| What makes a run of steps faster? | Solve a window of steps together. 1.45 to 3.75x on 16 real threads with stand-in arithmetic; being built in the core since 2026-12-22 (branch `window`) | [r5w-W](verdicts/04b-parallel-in-time.md#r5w-w-newton-over-a-window-of-time-steps-taken-building-with-ce-publish) |
| Why is MONA out? | Same voltages and same Newton work as MNA for 2.5x the unknowns; steps stay as coupled as before. Re-judged under independence: still out | [cF06](verdicts/02a-formulations.md#cf06-mona-magnetic-oriented-nodal-analysis-discarded) |
| When a card for one circuit? | For a layout from some 4,000 transistors, whose solve is over half: an H100 takes a third of four cores' time, `evaluate=cuda`. Not for logic of 10,000 on a gaming card | [08](08-gpu.md#the-answer), [WIN](verdicts/08a-gpu-runtime-and-evaluation.md#win-a-window-of-time-steps-as-the-cards-batch-taken-planned-for-cards-loop-written-never-run-on-one) |
| What about prefetching? | One stream of a dozen paid (x0.93 of a run). Lay data out so that nothing needs it. What the hardware fetches for nothing is unmeasured | [pl-prefetch](verdicts/11b-cpu-memory.md#pl-prefetch-prefetching-the-whole-question-taken-one-stream) |
| What attacks the matrix on real layouts? | TICER, one device-free factor (Y5c), a stale factor, threads on wide fronts, block low-rank | [07, Open](07-large-and-post-layout.md#open) |
| May the planner choose B5 and N2 by itself? | N2 yes, since 5d61a87. B5 was taken out on 23 December (SC15) | [r2-B5](verdicts/04a-steps-and-skipping.md#r2-b5-step-machine-tr-bdf2-chosen-by-cost-discarded), [N2](verdicts/07-large-and-post-layout.md#n2-torn-krylov-with-coupling-capacitors-lumped-in-the-preconditioner-registered-item-5-taken) |

## By factor of the cost

`time = set-up + steps x (passes + iterations x (evaluations x ns / workers + assembly + factor + solve + barriers))`

| To reduce | Search | Topics |
|---|---|---|
| the length of the chain (steps x iterations) | `find.py -f steps`, `-f iterations` | 03, 04 |
| evaluations | `find.py -f evaluations` | 04, 10 |
| time per evaluation | `find.py -f "ns per evaluation"` | 10 |
| assembly, factor, solve | `find.py -f assembly`, `-f factor`, `-f solve` | 02, 06, 07 |
| set-up, memory | `find.py -f set-up`, `-f memory` | 11, 12 |

**The bottleneck depends on the circuit.** Small and pre-layout: evaluation today, then the serial chain. Extracted layouts: the matrix, 10 to 100 times the evaluation once kernels land (counted, not timed; topic 07).

## Paths to the next speed

Research of 28 December 2026, a row an idea: the bound counted before any code, what was measured, the price, the verdict. Ranked by gain over cost within a path. *Independent* says what in it does not wait for anything else, and what it would run on: lanes, cores, a card.

| Idea | Bound | Measured | To build | Independent | Verdict |
|---|---|---|---|---|---|
| **Repeated blocks** ([rep-fold](verdicts/04a-steps-and-skipping.md#rep-fold-a-circuit-folded-by-its-symmetry-taken-build-now-off-for-the-analyses-that-see-one-of-many)): a circuit folded by its symmetry before the run, one element a class with a multiplier | elements over classes: arrays, trees and rings of equal cells 12 to 5,000; 4 chips from outside 1.5 to 2.8; logic, layouts, unlike transistors 1.0 | exact on folded netlists; with reading and refinement 9 to 200 times fewer instructions on the first, 2.5 on `ram2k`; costs 0.04 to 0.66% where nothing folds | some 300 lines, a new file and three places; bytes stay where nothing folds; the halves of a latch must be kept apart | within a round of the refinement every element and every node: lanes and cores; the rounds wait for each other, 2 to 31 where cells repeat, 302 on `chip2`, thousands on a chain, where the work list on one core is better (2.5 ms for 10,000 elements). The folded run is cut as today's, over fewer elements; a card gets the same smaller tables | **build now**, unless only unlike transistors count: it gives them nothing |
| [r3-dedup](verdicts/04a-steps-and-skipping.md#r3-dedup-unique-state-evaluation-p2-discarded-ruled-out-by-the-owner-a-patent-lies-near): among awake transistors one evaluation a state of 1 uV | 1.85 times on a memory, random data too; 1.4 on a column with sense amplifiers; 1.01 to 1.07 on logic, layouts, samplers; 1.00 unlike | states 92 to 367 times fewer on memories (counted); 72 instructions to find a double, for 1,500 to 2,100 an evaluation | some 120 lines in `replay.zig`; answers move within the budget; a patent shown active lies near | every transistor's key: lanes; a table a card of the model, so batches on cores, the lowest number standing for its state at every worker count; the evaluations and the copies as today. On a card the sort is four launches in a row and costs more than it saves | **not built**: ruled out by the owner, a patent lies near ([BLOCKED_OPTIMIZATIONS](../BLOCKED_OPTIMIZATIONS.md)) |
| [rep-fingers](verdicts/04a-steps-and-skipping.md#rep-fingers-transistors-side-by-side-at-the-same-four-nodes-as-one-discarded-comes-with-the-fold): fingers at the same four nodes as one transistor | 4 to 17% of a layout's transistors, 19 to 22% of its run is evaluation | 0 and 3% of two layouts' transients | 60 lines | every transistor's key, once, at the build: lanes, cores | **not worth it** alone; comes with rep-fold |
| [rep-factor](verdicts/04a-steps-and-skipping.md#rep-factor-equal-blocks-of-the-matrix-factored-once-discarded): equal blocks of the matrix factored once | rows that repeat: 1.00 to 1.01 on layouts, whose matrix is over half; memories' is 5 to 16% | none needed | a second factor path | the blocks are independent already and run on cores by subtree; sharing them would add a wait | **not worth it** |
| **Nearly equal parts, post-layout** ([rep-start](verdicts/03-operating-point-and-newton.md#rep-start-an-operating-point-begun-from-the-circuit-without-its-wires-taken-build-now)): the operating point of a layout begun from the same circuit without its wires | the settling in time is 85% of `digital_pll`'s run and 68% of `caravel_clocking`'s; nothing where the ladder finds the point | whole transients 2.59 and 1.79 times fewer instructions, the points alone 4.2 to 10.2 and 2.5 to 2.8 over six orders; `layout_rw`'s point found, where none ended in 1,500 s; the same point in every order, where today's strays | some 150 lines, a new file and one call; bytes move only where a layout settles, within Newton's tolerance but where today's level is wrong | the wireless circuit's evaluations: lanes, cores; its factor by subtrees; the whole circuit's Newton waits for it. A card's run begins sooner by the same | **build now** |
| [rep-near](verdicts/04a-steps-and-skipping.md#rep-near-nearly-equal-parts-one-solved-the-others-as-its-small-deviations-open-the-owner-decides-first-small-where-cells-hold-unlike-data): a group's mean evaluated, its members to first order | 1.72 times on a memory with one bit in every cell, 1.10 with random data; sampler 1.21; the rest 1.00 to 1.09 | how near they stay, over whole runs with 2%, 5 mV and 20% | some 200 lines in `replay.zig` (estimated); answers move within the budget; an evaluation is shared, so the owner decides first | every member's distance: lanes, cores by group; the group's one evaluation comes before | **not worth it**: small, and near what the owner ruled out |
| [rep-monte](verdicts/05b-ensembles-and-mixed-signal.md#rep-monte-samples-of-a-mismatch-run-as-deviations-from-the-nominal-one-discarded-for-logic-amplifiers-and-converters-by-ca05-tradj): samples of a mismatch as deviations from the nominal run | one right-hand side a step in place of a run | a sample's delay off by up to 98% of sigma on logic, 1 to 2% on an amplifier and a converter at the median; sigma within 2% at the median node of all six | needs a transient's sensitivities, planned as cA05-tradj | every sample: lanes, cores, a card by the thousand | **not worth it** for logic; the spread of analogue circuits **after cA05-tradj** |
| [rep-held](verdicts/04a-steps-and-skipping.md#rep-held-one-factor-for-blocks-that-are-nearly-equal-discarded), [rep-guess](verdicts/04a-steps-and-skipping.md#rep-guess-each-time-step-begun-from-the-circuit-without-its-wires-discarded), [rep-wires](verdicts/07-large-and-post-layout.md#rep-wires-small-wires-merged-until-a-layout-folds-again-discarded): one factor for alike blocks; a wireless guess each step; small wires merged so that the fold applies | 0.4 to 2.5% of a layout's run; a third for 46 to 49%; 1.05 to 1.15 times fewer classes | the same, and 17 to 79 mV rms off where an array does fold | | blocks: cores; two runs a step apart; nothing | **not worth it** |

## What was never settled

The plan to settle all of it, and how one idea is tested: [CAMPAIGN.md](CAMPAIGN.md). It ends in a paper: [../paper/OUTLINE.md](../paper/OUTLINE.md).

`find.py` alone counts every idea by class. `find.py -s "waits for hardware"` (each names the run that decides it), `-s feature` (what the core must offer first), `-s "never tested"` (new ideas only), `-s hook` (the code holds a place, nothing is tested) and `-s "closed: argued"`. Verdicts headed `OPEN: re-judge` were discarded or shelved under costs or a question that has changed (evaluation 900 to 76 ns; waking threads 11-29 to 0.9 us; arithmetic then, independence now): `grep -h "^### .*re-judge" verdicts/*.md`.

## Files

| Path | Holds |
|---|---|
| `NN-*.md` | one topic each: the answer, what to do, measurements, closed, open, code, references |
| `ideas.tsv`, `find.py` | every idea on one row; the search |
| `paths.tsv` | each closed idea's verdict on the CPU and on a card; `find.py --half` lists what is open on one of them |
| `verdicts/` | each idea TAKEN, DISCARDED or OPEN, with reasoning, assumptions, lesson, and what would reopen it |
| [LESSONS.md](LESSONS.md), `lessons-*.md` | our mistakes and the rule each one gave |
| `examples/` | small programs that show a technique and check themselves |
| `coverage.tsv` | where every section of every source went |
| `check.py` | links, ledger against verdicts, coverage; `-x` also runs the examples. Prints only failures |
| `sources/`, `sources/MAP.tsv` | the original reports, unedited, and where they came from |

Standing documents: `../DECISIONS.md` (choices in the code), `../ARCHITECTURE.md`, `../BENCH.md`, `../DEVICE_INTERFACE.md`; measurements with their scripts in `../../research/`.

## Adding to it

1. Put the report, unedited, in `sources/<round>/<topic>/`, with a line in `sources/MAP.tsv` and a row a section in `coverage.tsv`.
2. Add or change its rows in `ideas.tsv` (tab-separated, sorted by id; ids are never reused).
3. If it closes the idea: its line in `paths.tsv`, judged on the CPU **and** on a card.
4. Write or amend the verdict in `verdicts/`. Amend with a dated line; never delete the old reasoning.
5. Update the topic's answer, and `LESSONS.md` if something went wrong.
6. Search for the ids it changes (`grep -rn "<id>"`): a finished study outdates topics, verdicts and lessons that say "running" or "never tested".
7. Handing an item to another writer or topic? Name the row that received it.
8. `python3 check.py` must print nothing.
