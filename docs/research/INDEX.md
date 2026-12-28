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
| What makes a run of steps faster? | On a card, a window of steps solved together. Not on processors: since quiet transistors are skipped it takes 1.7 to 4.8 times the loop's work, and 16 threads bring 0.60 to 1.02 of the loop at its best (28 December 2026) | [r5w-W](verdicts/04b-parallel-in-time.md#r5w-w-newton-over-a-window-of-time-steps-taken-building-with-ce-publish) |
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

**More arithmetic in fewer rounds** ([record, with the map of what waits for what in every analysis](../../research/parallel/README.md)). Times are counted in runs of the circuit unless a clock is named; the machine was loaded.

| Idea | Bound | Measured | To build | Independent | Verdict |
|---|---|---|---|---|---|
| [run-beside](verdicts/05b-ensembles-and-mixed-signal.md#run-beside-a-run-beside-another-run-the-circuit-kept-the-cards-that-differ-changed-taken-planned): the runs of `.mc`, `.step` and corners and the slopes of a search keep the circuit, change the cards that differ and start from the other run's answer | at rest 5 to 6.5 times fewer instructions a run; a search 1.7, 3.4, 3.6, 5.2 times less time on 16 cores with 5, 12, 12 and 22 sizes, 2.6 to 11 on one | a run of `.mc` 1.78 and 89.6 M instructions with 8 and 666 transistors, a point of a kept circuit 0.075 and 1.4 | 250 to 400 lines (guess) in the reader's runs and the session; last digits move; every run must start from the nominal one, or the bytes hang on the workers | the runs: cores; the points beside one point: lanes too | **build now** |
| [run-lanes](verdicts/05b-ensembles-and-mixed-signal.md#run-lanes-runs-of-a-small-circuit-as-lanes-of-one-transient-open): runs of a small circuit as lanes of one transient | 3 to 7 times in time under some 50 transistors, nothing above, nothing at rest | 16 alike op-amps in one deck 0.34 of the instructions of 16 decks; the runs take the same time points to the bit in five circuits of six | the reader's runs into the core's lanes; some 200 lines (guess) | the runs: lanes, and their groups on cores | **build after** a kernel with a card a lane (`unlike-transistors`), which alone is worth 9.5 times to a Monte Carlo of 666 transistors in time |
| [search-surface](verdicts/12b-planner-and-scheduler.md#search-surface-a-search-on-a-surface-through-every-measure-open): a surface through every measure, 16 runs a round | over the built search with slopes for nothing 11 to 4 runs' time at 5 sizes, 33 to 22 at 12, none at five corners | 0.21, 0.20, 0.29 of the built search's time on 16 cores and of its runs at 5 and 12 sizes; **line missed**: 8 starts of 10 on one problem, stops short at 22 sizes | some 200 lines in `climb.zig`; every search ends in other digits | the runs of a round: cores | **prototype first**: ten rounds of it, then the built search's four ways |
| [run-handed](verdicts/05b-ensembles-and-mixed-signal.md#run-handed-runs-handed-out-as-they-finish-discarded-its-line-missed): a worker takes the next run that nobody has | the idle end of the slowest worker | 0.94, 0.93, 0.87, 0.97 by the clock, the same bytes; **line missed** (0.90 on two of four) | 10 lines, written | the runs: cores | **not worth it** by its line; ask again on a processor with unequal cores |
| [run-card](verdicts/05b-ensembles-and-mixed-signal.md#run-card-many-runs-of-one-circuit-as-more-lanes-of-the-cards-window-open): runs as more lanes of the card's window | 3 to 6 times 16 desk cores on an H100, for layouts; a loss on an RTX 3070 (from our record) | nothing new | some 150 lines (guess) and a paid run | runs and steps: lanes of a card | **build after** run-beside, when somebody has the runs |
| [card-domains](verdicts/08b-gpu-factor-and-solve.md#card-domains-domains-with-a-coarse-solve-in-place-of-the-held-inverse-open): inverses of domains made on the card | 1.57 times on an H100 on 160,000 transistors, nothing below | its count was void | a card kernel and a coarse solve | the domains: lanes of a card | **prototype first**, on matrices from a run |
| [r5w-W](verdicts/04b-parallel-in-time.md#r5w-w-newton-over-a-window-of-time-steps-taken-building-with-ce-publish): 16 steps at once on 16 cores | 4.7 to 9.6 times one core up to 1,000 transistors, 3.3 on `logic_10k` | 0.60 to 1.02 of the loop at its best, 1.7 to 4.8 times its work | it is there, under a pin | evaluation and factor of each step: cores, a card | **not worth it** on processors |
| [search-crowd](verdicts/12b-planner-and-scheduler.md#search-crowd-a-search-by-large-generations-discarded): CMA-ES, Bayesian batches, several lengths of step | rounds under the built search's 9 to 61 | 3.1 times its time and more; a better end on one problem of four | | the runs of a round: cores | **not worth it** |
| [r5t-C3](verdicts/04b-parallel-in-time.md#r5t-c3-parareal-open-re-judge), [stage-par](verdicts/04b-parallel-in-time.md#stage-par-the-stages-of-a-step-in-parallel-discarded): a cheap coarse run; Radau, peer methods | 3.1 times on 16 cores before any loss; 400 rounds where the window has 124 | counts alone | a second time loop | segments, stages: cores | **not worth it** |

**Where the code breaks the rule that what is independent runs in parallel** ([serial-loops](verdicts/11a-cpu-threads.md#serial-loops-loops-over-independent-items-that-run-in-a-row-taken-planned)): [sixteen loops by gain over lines](../../research/parallel/README.md#6-where-the-code-breaks-the-rule-today), and those too small to hand out with their number. First the periodic analyses and the sweeps by passes: on eight threads they take as long as on one, and 2.9 to 5.2 times less is there at 8 cores.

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
