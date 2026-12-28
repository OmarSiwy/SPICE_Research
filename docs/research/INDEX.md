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
| **Periodic states** ([lin-hb-tables](verdicts/06c-linear-solver-reuse-solve-sweeps.md#lin-hb-tables-harmonic-transforms-as-packed-tables-taken)): the transforms between samples and harmonics as products of rows, in lanes, where each term has an integer division today | 61% of `.hb` on the suite's amplifier, 0.75 on the median of 64 decks, two thirds of `.pac` and `.pnoise` | `.hb` 0.50 of the instructions on the median, 0.55 on that amplifier (0.37 of its cycles; its line of 0.50 is missed), small signals 0.34 | 37 lines, 3 files; the same bytes on all 76 answers; the patch lies ready | every unknown: lanes, cores, a card | **build now** |
| [cA08-mf](verdicts/05a-small-signal-periodic-envelope.md#ca08-mf-matrix-free-shooting-taken): `.pss` without its dense update, by products with the period map | one column an unknown through every step: 19.6 G instructions on 449 unknowns, 63 G on 845, where five periods of `.tran` take 0.8 and 0.6 | 1 to 6 products do; 0.034, 0.078 and 0.011 of today from 300 unknowns up, 0.48 to 0.98 below; the same orbit | 130 lines, as many go once an oscillator is in; the last digits move | the factors of all steps: lanes; a product is a chain | **build now** |
| [hb-march](verdicts/05a-small-signal-periodic-envelope.md#hb-march-the-march-behind-the-mean-inside-harmonic-balances-newton-taken-build-now): `.pac`'s march through the period in `.hb`'s Newton too, from the 13th step of a round on | 40 to 100 steps a round on circuits that switch | 0.28 on the median of 21 hard decks, 0.05 on four, one more has an answer; the answers no nearer | 65 lines, or fewer with one body for `.pac`'s; smooth decks keep their bytes | in 8 segments, each from rest, at 1.24 times the steps: lanes, cores, a card | **build now**, behind lin-hb-tables |
| [hb-crew](verdicts/05a-small-signal-periodic-envelope.md#hb-crew-the-loops-of-a-balance-offered-to-the-crew-taken-with-lin-hb-tables): the loops of a balance offered to the crew | with 4 threads the calling one does 85%, 74% after lin-hb-tables: 1.17 and 1.36 times is all | counted, not run | 60 lines; the bytes stay if a sum adds its blocks in order | every unknown, harmonic and row: cores | **build after** lin-hb-tables |
| [pac-space](verdicts/05a-small-signal-periodic-envelope.md#pac-space-one-space-of-directions-for-all-frequencies-of-a-small-signal-about-a-period-taken-after-lin-hb-tables): one space of directions for all frequencies of a sweep | 172 G instructions for 41 frequencies about an amplifier whose `.hb` takes 1.9 | 0.23 of the products at 41 frequencies, 0.08 at 121, as exact; more than it saves on a dozen unknowns that switch | 150 lines, and the old way stays for those; the last digits move | the first frequencies; the small problems, one a frequency: cores | **build after** lin-hb-tables |
| [hb-fast](verdicts/05a-small-signal-periodic-envelope.md#hb-fast-a-fast-transform-between-samples-and-harmonics-taken-after-hb-march): a fast transform, 75, 135 or 225 samples for 65, 129 and 257 | what is left of transforms and derivative: 27% at 65 samples, 63% from 129 on | the kernel alone 0.18, 0.13 and 0.10 of the products of rows | 110 lines, two tables go; every answer's samples move | every unknown: lanes, cores, a card | **build after** hb-march, if more than 32 harmonics are asked often |
| [hb-look](verdicts/05a-small-signal-periodic-envelope.md#hb-look-a-found-period-held-against-its-equations-between-the-samples-open-prototype-first): a found period asked between its samples, not run in time | the check is 0.42 of all evaluations on the median, up to 0.94 | not run | 60 lines; warnings may change, no answer | all samples at once: lanes, cores, a card | **prototype first** |
| [hb-ladder](verdicts/05a-small-signal-periodic-envelope.md#hb-ladder-a-ladder-of-harmonics-discarded-as-a-rule-for-every-circuit): 8, 16, 32 harmonics, each from the answer before | 2.3 to 3.9 times fewer evaluations on amplifiers up to 0.1 V | 1.02 on the median, 1.34 of the instructions at worst: two lines missed | 80 lines | a level waits for the one before | **prototype first**: a rule on the first level's tail; not worth it as it is |
| [hb-start](verdicts/05a-small-signal-periodic-envelope.md#hb-start-harmonic-balance-started-from-a-period-in-time-discarded): `.hb` started from a period in time | up to 100 rounds where 5 would do | 1.09 of the evaluations, 0.6 asked | 20 lines | nothing: a chain of steps | **not worth it** |
| [hb-nodes](verdicts/05a-small-signal-periodic-envelope.md#hb-nodes-harmonics-by-node-and-the-linear-part-condensed-discarded): harmonics by node, or the linear part condensed | under 10% once hb-fast stands | none needed | a second layout |  | **not worth it** |
| [hb-four](verdicts/05a-small-signal-periodic-envelope.md#hb-four-four-answered-by-a-periodic-solve-discarded): `.four` by a periodic solve | 3.9 times where the circuit has settled | none needed: it answers another question than the deck's |  |  | **not worth it** |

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
