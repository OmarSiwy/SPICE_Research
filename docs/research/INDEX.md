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
| What came of the research once it was built, and what was dropped? | [Built from these paths](#built-from-these-paths) |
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

## Paths to the next speed

Research of 28 December 2026, a table a path, ranked by gain over cost. The bound is arithmetic on counts, "measured" says on what.

**Small circuits, and the analyses without time** ([small](../../research/small/README.md)). The bound counts 81 of the 90 circuits under 3 times ngspice; two are wrong and seven the driver does not run. All counts of circuits are of runs timed bare.

| Path | The bound | Measured | Cost and risk | Verdict |
|---|---|---|---|---|
| [bare-clock](verdicts/13-against-ngspice.md#bare-clock-runs-of-milliseconds-timed-bare-taken): runs of milliseconds timed without the harness's own 1.25 ms | without it 36 circuits pass by the two rows below, with it 8 | `rc.tran` 1.46 in the record, 2.21 bare | some 10 lines in `final.py`; none for `src/` | **built** |
| [small-start](verdicts/01-cost-model.md#small-start-the-start-without-what-a-small-deck-never-uses-taken): no signal stack, one heap, no `libm`, a small first block | 0.75 ms of every run; alone 5 to 16 circuits | 0.40 to 0.50 ms on 56 circuits, large runs 1.000 | a patch of 71 lines in five files, and `pow` from VerA; the same bytes | **built**, KM9, without the small block and VerA's `pow` |
| [noise-singles](verdicts/05a-small-signal-periodic-envelope.md#noise-singles-the-share-of-every-single-noise-source-kept-only-where-it-is-asked-for-taken): a column a noise source only where asked | all storing and naming, 55% at 10,000 devices | against ngspice 1.04, 2.6, 3.3 to 3.09, 6.0, 10.0 times at 1,000, 10,000, 100,000 devices; one circuit over 3 | some 30 lines; the default file loses columns, as ngspice's: decided 28 December | **built**, NO6 |
| [sens-rows](verdicts/05a-small-signal-periodic-envelope.md#sens-rows-a-parameters-slope-by-the-rows-it-touches-taken): `.sens` by the rows a parameter touches | 1.6 GB and nearly all of the time at 10,000 resistors | 4,390 to 135 ms by the simpler half | some 20 lines; the same bytes | **built**, SN2 |
| [small-flat](verdicts/02b-assembly-and-reductions.md#small-flat-one-circuits-iteration-as-one-flat-list-taken-planned-under-32-unknowns-its-line-missed-at-32-and-37): the whole iteration as one flat list, under 32 unknowns | with the start, frames at a third: 25 to 36 circuits; at a fifth 31 to 42 | 0.170 of the cycles beside the models under 32 unknowns; its line missed at 32 and 37 (0.38) | 400 to 500 lines, a second path beside the lanes; the bytes can stay if every sum keeps its order | **build after small-start** |
| [small-lanes](verdicts/12c-newton-start-and-sweep-decisions.md#small-lanes-the-pieces-of-a-sweep-as-lanes-of-one-batch-open): the pieces of a `.dc` as lanes | five circuits, about 2.4 times on their loops (guess) | nothing | the sweep's driver and its seams; a branch of a hysteresis may change | **prototype first**: count the lockstep's loss |
| [small-static](verdicts/01-cost-model.md#small-static-the-command-without-the-c-library-open): the command without the C library | 0.23 ms of every run | on empty programs alone | a second program in every release build | **build after small-start**, if 0.15 ms show |
| [sens-twice](verdicts/05a-small-signal-periodic-envelope.md#sens-twice-sens-at-a-frequency-by-a-second-adjoint-open): `.sens` at a frequency by a second adjoint | from parameters times devices to devices | nothing | some 150 lines, guessed; new bytes | **not worth it** until a deck asks |
| [band-krylov](verdicts/05a-small-signal-periodic-envelope.md#band-krylov-a-band-of-ac-from-a-rational-krylov-space-discarded): a band of `.ac` from few factors | only from 10,000 unknowns, 100 points and few saved nodes | two of six kinds over the line; the residual does not bound the error | | **not worth it** |
| [r5s-D11](verdicts/01-cost-model.md#r5s-d11-warm-process-taken-planned-for-cards): a server for runs of milliseconds | the start alone, 0.5 ms after small-start | | a protocol and a life of its own | **not worth it** on a processor |

**Repeated blocks** ([repeats](../../research/repeats/README.md)). *Independent* says what in it does not wait for anything else, and what it would run on: lanes, cores, a card.

| Idea | Bound | Measured | To build | Independent | Verdict |
|---|---|---|---|---|---|
| **Repeated blocks** ([rep-fold](verdicts/04a-steps-and-skipping.md#rep-fold-a-circuit-folded-by-its-symmetry-taken-build-now-off-for-the-analyses-that-see-one-of-many)): a circuit folded by its symmetry before the run, one element a class with a multiplier | elements over classes: arrays, trees and rings of equal cells 12 to 5,000; 4 chips from outside 1.5 to 2.8; logic, layouts, unlike transistors 1.0 | exact on folded netlists; with reading and refinement 9 to 200 times fewer instructions on the first, 2.5 on `ram2k`; costs 0.04 to 0.66% where nothing folds | some 300 lines, a new file and three places; bytes stay where nothing folds; the halves of a latch must be kept apart | within a round of the refinement every element and every node: lanes and cores; the rounds wait for each other, 2 to 31 where cells repeat, 302 on `chip2`, thousands on a chain, where the work list on one core is better (2.5 ms for 10,000 elements). The folded run is cut as today's, over fewer elements; a card gets the same smaller tables | **build now**, unless only unlike transistors count: it gives them nothing |
| [r3-dedup](verdicts/04a-steps-and-skipping.md#r3-dedup-unique-state-evaluation-p2-discarded-ruled-out-by-the-owner-a-patent-lies-near): among awake transistors one evaluation a state of 1 uV | 1.85 times on a memory, random data too; 1.4 on a column with sense amplifiers; 1.01 to 1.07 on logic, layouts, samplers; 1.00 unlike | states 92 to 367 times fewer on memories (counted); 72 instructions to find a double, for 1,500 to 2,100 an evaluation | some 120 lines in `replay.zig`; answers move within the budget; a patent shown active lies near | every transistor's key: lanes; a table a card of the model, so batches on cores, the lowest number standing for its state at every worker count; the evaluations and the copies as today. On a card the sort is four launches in a row and costs more than it saves | **not built**: ruled out by the owner, a patent lies near ([BLOCKED_OPTIMIZATIONS](../BLOCKED_OPTIMIZATIONS.md)) |
| [rep-fingers](verdicts/04a-steps-and-skipping.md#rep-fingers-transistors-side-by-side-at-the-same-four-nodes-as-one-discarded-comes-with-the-fold): fingers at the same four nodes as one transistor | 4 to 17% of a layout's transistors, 19 to 22% of its run is evaluation | 0 and 3% of two layouts' transients | 60 lines | every transistor's key, once, at the build: lanes, cores | **not worth it** alone; comes with rep-fold |
| [rep-factor](verdicts/04a-steps-and-skipping.md#rep-factor-equal-blocks-of-the-matrix-factored-once-discarded): equal blocks of the matrix factored once | rows that repeat: 1.00 to 1.01 on layouts, whose matrix is over half; memories' is 5 to 16% | none needed | a second factor path | the blocks are independent already and run on cores by subtree; sharing them would add a wait | **not worth it** |

**Fewer steps at the same error** ([fewer-steps](../../research/fewer-steps/README.md)). *Independent* says what in it does not wait for anything else, and what it would run on: lanes, cores, a card.

| Idea | Bound | Measured | To build | Independent | Verdict |
|---|---|---|---|---|---|
| **Fewer steps** ([fs-ask](verdicts/04a-steps-and-skipping.md#fs-ask-an-error-asked-for-found-on-the-first-of-many-runs-open)): an error asked for, the longest step found on the first of many runs of one circuit | 0.67 of the work at 1% rms, 0.73 at 0.5%, 0.87 at 0.1%; 22, 19, 4 of 31 circuits; FinFETs nothing | the bound itself, by hindsight; that the first runs tell the error is not | some 100 lines beside the sweeps (an estimate), one option; no byte of today's runs | the first four runs, and all samples: cores, lanes, a card's batch | **prototype first** |
| [fs-control](verdicts/04a-steps-and-skipping.md#fs-control-better-estimators-and-controllers-of-the-step-open-not-for-logic): better estimators, controllers, a foretold edge | the answer known beforehand: 0.90 on logic, 0.91 on FinFETs; amplifiers 0.33, memory 0.55 | that bound, some 2,300 grids on 23 circuits | a step rule of our own; ngspice's points are lost | nothing: a step waits for the last | **not worth it** on logic; elsewhere after fs-ask |
| [r5t-C5](verdicts/03-operating-point-and-newton.md#r5t-c5-quadratic-prediction-discarded): a guess by three points | two iterations a step: 26 to 32% on logic, 45% on FinFETs | 0.967 of the work, 0.95 asked; FinFETs 1.07 to 1.17 | 15 lines; moves every byte | every unknown: lanes | **not worth it** |
| [c-ros3p](verdicts/04a-steps-and-skipping.md#c-ros3p-one-factor-three-solves-and-two-evaluations-a-step-taken-a-processors-accuracy-choice-not-the-default): third order, no Newton | 0.61 with each circuit's best setting by hindsight | 1.21 at the one setting that is nowhere over 1.05 of today's error | an integrator beside the trapezoid, some 600 lines by the last one's size | nothing from step to step | **not worth it** for speed; stays the choice for accuracy |
| [fs-margin](verdicts/04a-steps-and-skipping.md#fs-margin-a-margin-under-the-bound-of-the-step-discarded): a margin under the bound, for the 18 of 103 circuits that refuse over 5% | their refused steps, 5 to 34% | 0.964 of the work, 0.90 asked; the error up to 7 times | 2 lines; moves their bytes | nothing | **not worth it** |
| [c-cap](verdicts/04a-steps-and-skipping.md#c-cap-no-longest-step-truncation-alone-sets-the-step-discarded): no longest step | amplifiers 0.58, memory 0.73 | 1.14 at equal error, logic 1.34 | none, a knob today | nothing | **not worth it** |
| [r2-B5](verdicts/04a-steps-and-skipping.md#r2-b5-step-machine-tr-bdf2-chosen-by-cost-discarded), Gear 2, Radau | below 0.90 only by order | 1.39 and 1.63 times the stages on smooth stretches (arithmetic) | an integrator | Radau's stages: lanes | **not worth it** |
| [r3-S1](verdicts/04b-parallel-in-time.md#r3-s1-multirate-with-a-charge-ledger-open), [r1-A10](verdicts/04b-parallel-in-time.md#r1-a10-event-scoped-multirate-open): multirate, an event's scope | at most 52 and 21% on `logic_1k`, 30 and 16 on `sram_1k`, 14 and 1 on chains | counts of 22 December at today's shares | a ledger of charge, a clock a block | blocks between their meetings: cores | **not worth it** at today's longest step; after fs-ask |

**More arithmetic in fewer rounds** ([record, with the map of what waits for what in every analysis](../../research/parallel/README.md)). Times are counted in runs of the circuit unless a clock is named; the machine was loaded.

| Idea | Bound | Measured | To build | Independent | Verdict |
|---|---|---|---|---|---|
| [run-beside](verdicts/05b-ensembles-and-mixed-signal.md#run-beside-a-run-beside-another-run-the-circuit-kept-the-cards-that-differ-changed-taken-planned): the runs of `.mc`, `.step` and corners and the slopes of a search keep the circuit, change the cards that differ and start from the other run's answer | at rest 5 to 6.5 times fewer instructions a run; a search 1.7, 3.4, 3.6, 5.2 times less time on 16 cores with 5, 12, 12 and 22 sizes, 2.6 to 11 on one | a run of `.mc` 1.78 and 89.6 M instructions with 8 and 666 transistors, a point of a kept circuit 0.075 and 1.4 | 250 to 400 lines (guess) in the reader's runs and the session; last digits move; every run must start from the nominal one, or the bytes hang on the workers | the runs: cores; the points beside one point: lanes too | **building**, part 1 in, KR14 |
| [run-lanes](verdicts/05b-ensembles-and-mixed-signal.md#run-lanes-runs-of-a-small-circuit-as-lanes-of-one-transient-open): runs of a small circuit as lanes of one transient | 3 to 7 times in time under some 50 transistors, nothing above, nothing at rest | 16 alike op-amps in one deck 0.34 of the instructions of 16 decks; the runs take the same time points to the bit in five circuits of six | the reader's runs into the core's lanes; some 200 lines (guess) | the runs: lanes, and their groups on cores | **build after** a kernel with a card a lane (`unlike-transistors`), which alone is worth 9.5 times to a Monte Carlo of 666 transistors in time |
| [search-surface](verdicts/12b-planner-and-scheduler.md#search-surface-a-search-on-a-surface-through-every-measure-open): a surface through every measure, 16 runs a round | over the built search with slopes for nothing 11 to 4 runs' time at 5 sizes, 33 to 22 at 12, none at five corners | 0.21, 0.20, 0.29 of the built search's time on 16 cores and of its runs at 5 and 12 sizes; **line missed**: 8 starts of 10 on one problem, stops short at 22 sizes | some 200 lines in `climb.zig`; every search ends in other digits | the runs of a round: cores | **prototype first**: ten rounds of it, then the built search's four ways |
| [run-handed](verdicts/05b-ensembles-and-mixed-signal.md#run-handed-runs-handed-out-as-they-finish-discarded-its-line-missed): a worker takes the next run that nobody has | the idle end of the slowest worker | 0.94, 0.93, 0.87, 0.97 by the clock, the same bytes; **line missed** (0.90 on two of four) | 10 lines, written | the runs: cores | **not worth it** by its line; ask again on a processor with unequal cores |
| [run-card](verdicts/05b-ensembles-and-mixed-signal.md#run-card-many-runs-of-one-circuit-as-more-lanes-of-the-cards-window-open): runs as more lanes of the card's window | 3 to 6 times 16 desk cores on an H100, for layouts; a loss on an RTX 3070 (from our record) | nothing new | some 150 lines (guess) and a paid run | runs and steps: lanes of a card | **build after** run-beside, when somebody has the runs |
| [card-domains](verdicts/08b-gpu-factor-and-solve.md#card-domains-domains-with-a-coarse-solve-in-place-of-the-held-inverse-open): inverses of domains made on the card | 1.57 times on an H100 on 160,000 transistors, nothing below | its count was void | a card kernel and a coarse solve | the domains: lanes of a card | **prototype first**, on matrices from a run |
| [r5w-W](verdicts/04b-parallel-in-time.md#r5w-w-newton-over-a-window-of-time-steps-taken-building-with-ce-publish): 16 steps at once on 16 cores | 4.7 to 9.6 times one core up to 1,000 transistors, 3.3 on `logic_10k` | 0.60 to 1.02 of the loop at its best, 1.7 to 4.8 times its work | it is there, under a pin | evaluation and factor of each step: cores, a card | **not worth it** on processors |
| [search-crowd](verdicts/12b-planner-and-scheduler.md#search-crowd-a-search-by-large-generations-discarded): CMA-ES, Bayesian batches, several lengths of step | rounds under the built search's 9 to 61 | 3.1 times its time and more; a better end on one problem of four | | the runs of a round: cores | **not worth it** |
| [r5t-C3](verdicts/04b-parallel-in-time.md#r5t-c3-parareal-open-re-judge), [stage-par](verdicts/04b-parallel-in-time.md#stage-par-the-stages-of-a-step-in-parallel-discarded): a cheap coarse run; Radau, peer methods | 3.1 times on 16 cores before any loss; 400 rounds where the window has 124 | counts alone | a second time loop | segments, stages: cores | **not worth it** |

**Nearly equal parts, after layout and in a run with mismatch** ([record](../../research/near/README.md)).

| Idea | Bound | Measured | To build | Independent | Verdict |
|---|---|---|---|---|---|
| **Nearly equal parts, post-layout** ([rep-start](verdicts/03-operating-point-and-newton.md#rep-start-an-operating-point-begun-from-the-circuit-without-its-wires-taken)): the operating point of a layout begun from the same circuit without its wires | the settling in time is 85% of `digital_pll`'s run and 68% of `caravel_clocking`'s; nothing where the ladder finds the point | whole transients 2.59 and 1.79 times fewer instructions, the points alone 4.2 to 10.2 and 2.5 to 2.8 over six orders; `layout_rw`'s point found, where none ended in 1,500 s; the same point in every order, where main strayed | built: 190 lines, two new files and one call; bytes move only where a layout settles, within Newton's tolerance but where main's level was wrong | the wireless circuit's evaluations: lanes, cores; its factor by subtrees; the whole circuit's Newton waits for it. A card's run begins sooner by the same | **built**, 28 December, [C21](../DECISIONS.md) |
| [rep-near](verdicts/04a-steps-and-skipping.md#rep-near-nearly-equal-parts-one-solved-the-others-as-its-small-deviations-open-the-owner-decides-first-small-where-cells-hold-unlike-data): a group's mean evaluated, its members to first order | 1.72 times on a memory with one bit in every cell, 1.10 with random data; sampler 1.21; the rest 1.00 to 1.09 | how near they stay, over whole runs with 2%, 5 mV and 20% | some 200 lines in `replay.zig` (estimated); answers move within the budget; an evaluation is shared, so the owner decides first | every member's distance: lanes, cores by group; the group's one evaluation comes before | **not worth it**: small, and near what the owner ruled out |
| [rep-monte](verdicts/05b-ensembles-and-mixed-signal.md#rep-monte-samples-of-a-mismatch-run-as-deviations-from-the-nominal-one-discarded-for-logic-amplifiers-and-converters-by-ca05-tradj): samples of a mismatch as deviations from the nominal run | one right-hand side a step in place of a run | a sample's delay off by up to 98% of sigma on logic, 1 to 2% on an amplifier and a converter at the median; sigma within 2% at the median node of all six | needs a transient's sensitivities, planned as cA05-tradj | every sample: lanes, cores, a card by the thousand | **not worth it** for logic; the spread of analogue circuits **after cA05-tradj** |
| [rep-held](verdicts/04a-steps-and-skipping.md#rep-held-one-factor-for-blocks-that-are-nearly-equal-discarded), [rep-guess](verdicts/04a-steps-and-skipping.md#rep-guess-each-time-step-begun-from-the-circuit-without-its-wires-discarded), [rep-wires](verdicts/07-large-and-post-layout.md#rep-wires-small-wires-merged-until-a-layout-folds-again-discarded): one factor for alike blocks; a wireless guess each step; small wires merged so that the fold applies | 0.4 to 2.5% of a layout's run; a third for 46 to 49%; 1.05 to 1.15 times fewer classes | the same, and 17 to 79 mV rms off where an array does fold | | blocks: cores; two runs a step apart; nothing | **not worth it** |

**Periodic states: `.hb`, `.pss`, `.pac`, `.pnoise`** ([record](../../research/balance/KILL.md)).

| Idea | Bound | Measured | To build | Independent | Verdict |
|---|---|---|---|---|---|
| **Periodic states** ([lin-hb-tables](verdicts/06c-linear-solver-reuse-solve-sweeps.md#lin-hb-tables-harmonic-transforms-as-packed-tables-taken)): the transforms between samples and harmonics as products of rows, in lanes, where each term had an integer division | 61% of `.hb` on the suite's amplifier, 0.75 on the median of 64 decks, two thirds of `.pac` and `.pnoise` | `.hb` 0.34 of the instructions on the median, 0.48 on that amplifier, small signals 0.26 | built: P16; the same bytes on all 76 answers | every unknown: lanes, cores, a card | **built** |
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

## Built from these paths

What each path promised, what came of it, and what fell on the way. A row is written in the merge that brings the code, and `check.py` asks for it; what is still being built stands in [NEXT](../NEXT.md).

| Idea | Promised | Came | Dropped or learnt on the way | Decision |
|---|---|---|---|---|
| [rep-start](verdicts/03-operating-point-and-newton.md#rep-start-an-operating-point-begun-from-the-circuit-without-its-wires-taken): a layout begins without its wires | whole transients 2.59 and 1.79 times fewer instructions | **3.76** (`digital_pll`), **1.84** (`caravel_clocking`), 1.20 ten times as long; `layout_rw` has a point | the wrong level had a cause of its own: the settling added a wire's rounding times the step's length to an island's charge. Of 6,000 drawn stages 340 were over 2 mV off and 25 over half a volt, the worst 65.6 V, all called complete; now none. Not reached: wires that only shut devices hold | [C21](../DECISIONS.md), 28 December |
| [lin-hb-tables](verdicts/06c-linear-solver-reuse-solve-sweeps.md#lin-hb-tables-harmonic-transforms-as-packed-tables-taken): a period's transforms from packed tables | at most 0.55 of `.hb`, 0.4 of the small signals | **0.34** and **0.26** on the median, the same bytes on 76 answers | an oscillator that is mostly its start in time keeps 0.95; from 129 samples on the table leaves a core's second cache (hb-fast) | [P16](../DECISIONS.md), 28 December |
| [sens-rows](verdicts/05a-small-signal-periodic-envelope.md#sens-rows-a-parameters-slope-by-the-rows-it-touches-taken): `.sens` by the rows an element stands in | 4,390 to 135 ms at 10,000 resistors | 782 to **82 M** instructions, 1,554 to **28 MB**; 100,000 run, which had no answer | at a frequency the dense columns stay (sens-twice) | [SN2](../DECISIONS.md), 28 December |
| [noise-singles](verdicts/05a-small-signal-periodic-envelope.md#noise-singles-the-share-of-every-single-noise-source-kept-only-where-it-is-asked-for-taken): the share of a single noise source only where asked | 0.45 of the instructions at 10,000 devices | 462 to **205 M** instructions (0.44), 9,389 to 227 pages; the same bits in every column that stays, on 950 decks | the rule is ngspice's (a number at the card's end, 0 is none); beyond it a share that `.save`, `.print`, `.meas` or `.probe` names is given. Naming one still works out all of them, so such a deck gains nothing | [NO6](../DECISIONS.md), 28 December |
| [small-start](verdicts/01-cost-model.md#small-start-the-start-without-what-a-small-deck-never-uses-taken): nothing that a small deck does not use | 0.40 ms by the least, 0.50 by the median | **0.31 and 0.46 ms** of every run on 56 circuits, on a machine at work | two pieces of the patch: a small first block, which KM8 had turned from a gain into 40 to 94 us of loss, and VerA's `pow`, one result of 1,300 off | [KM9](../DECISIONS.md), 28 December |
| [run-beside](verdicts/05b-ensembles-and-mixed-signal.md#run-beside-a-run-beside-another-run-the-circuit-kept-the-cards-that-differ-changed-taken-planned): runs that stand on the first, **part 1 of 2** | 5 to 6.5 times at rest once all of it stands | pattern, orders and tables shared: 0.85 and 0.82 of the instructions at rest, 0.96 in `.ac`, 0.997 in time | a point with all its slopes costs 1.19 to 1.67 runs (1.5 assumed). A line's delay is a value. A run asked for alone keeps its bits, so the first is solved with it. What others stand on may not lie in memory that a run gives back: the gate found it by a crash | [KR14](../DECISIONS.md), 28 December |
| [cards-in-pairs](verdicts/07b-ideas-outside-the-linear-solver.md#cards-in-pairs-no-work-grows-with-the-pairs-of-cards-taken): transistors that are all unlike, **part 1 of 2** | found, not promised: every benchmark had equal transistors | `logic_10k` with every width its own 104 to **14.8 G** instructions, 522 to 194 MB | a clock tree of 6,660 unlike ones still takes 47.5 G for ngspice's 28.8, until unlike cards share a vector. The circuit was built twice (KR13) and huge pages halted the program (KM8) | [UC1](../DECISIONS.md), 28 December |
| [bare-clock](verdicts/13-against-ngspice.md#bare-clock-runs-of-milliseconds-timed-bare-taken): runs of milliseconds timed bare | 1.25 ms of the harness out of each side | in `final.py`; counts from the next final measurement on | it is no speed of ours: a ratio that rises by it is told apart from one that rises by the code | none, 28 December |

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

**Where the code breaks the rule that what is independent runs in parallel** ([serial-loops](verdicts/11a-cpu-threads.md#serial-loops-loops-over-independent-items-that-run-in-a-row-taken-planned)): [sixteen loops by gain over lines](../../research/parallel/RULE.md), and those too small to hand out with their number. First the periodic analyses and the sweeps by passes: on eight threads they take as long as on one, and 2.9 to 5.2 times less is there at 8 cores.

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
8. Built? In the same merge its row in [Built from these paths](#built-from-these-paths): promised, came, dropped or learnt, decision. A part of it counts, and is called one.
9. `python3 check.py` must print nothing.
