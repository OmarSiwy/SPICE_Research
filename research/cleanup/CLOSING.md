# The cleanup, closed

26 December 2026, on `main` fa0a0c51, held against 9d88913e, the last `main` before the first package. Lines are code lines as [README.md](README.md) counts them: a file of `src` up to its first test, one of `tests` whole, no empty lines and no comments; of a model file the lines without `//`. In between other work went in as well, so the sum of the packages is not the difference of the two days; the last row of table 2 says how much it was.

## 1. Before and now

| | Before | Now | |
|---|---|---|---|
| `src`, without its tests | 57,902 in 382 files | 54,145 in 364 | -3,757, 6.5% |
| `tests` | 23,973 in 120 | 23,407 in 115 | -566 |
| `tools` | 2,373 in 33 | 2,361 in 32 | -12 |
| `bench` | 634 | 634 | 0 |
| `build`, `build.zig` | 1,070 | 1,038 | -32 |
| `models` | 123,013 in 74 | 116,639 in 59 | -6,374 |
| `circuit-spice` with every model: code and constants | 52.65 MB | 47.39 MB, of a3e76ab8 | -10.0% |
| the same as a file, with its symbols | 340.6 MB | 307.5 MB | -9.7% |
| Rows of the register ([OPTIMIZATIONS.md](../../docs/OPTIMIZATIONS.md)), by `docs/optimizations.py` | 534 | 540: 527 stand, 13 are marked as taken out | 8 new, 2 written anew under other names |
| of them: whose loss nothing shows; held by the ledger's counts; by its clock alone | 324; 19; 40 | 327; 24; 35 | |

The program shrank by one thing: the second entry of every model, 5.73 MB (V5). The 3,022 lines of the first package were 0.07 MB of it, for the compiler had left most of them out already. Between the two came IHP's resistor and varactor, `r3_cmc` and `mosvar`: with all else up to 5fd8ed93 0.56 MB more. A program with the default models was not measured.

## 2. By package

| Package | Branches | On `main` | `src` | `tests` | Other | Rows of the register taken out |
|---|---|---|---|---|---|---|
| 1, by `espice`, `steps`, `vera` | `clean-estimate` | ae7444d4 | -241 | -74 | | 1: sampling over levels |
| | `clean-run-1`, `-3`, `-4`, `-5` | | -980 | -548 | `tools` -74 | none |
| | `clean-output` | | -1,862 | -1 | | 5: crossings in one scan, a waveform by bisection, passes laid out for a card, rows streamed, measures row by row |
| | `clean-models` | | 0 | 0 | `models` -6,377, `build` -15 | none |
| 2, by `solver`, `steps` | `clean-solver-1`, `clean-run-2` | held back, see table 3 | | | | |
| 3a, by `analyses` | `clean-analyses-1` | 5fd8ed93 | -199 | 0 | | none |
| 3b, by `analyses` | `clean-techniques-2` | 9fc660f3 | -110 | -57 | `build` -8 | none |
| 3c, by `vera` | `clean-values` | 0887686e | -168 | -40 | | 1: values without slopes (V5) |
| 3d and after, by the reader's session | `reader-clean`, `reader-approved`, `one-output` | 5fd8ed93, 01a3f154, fa0a0c51 | -80 | +10 | `research` -362, a prototype | 1: paths halved in the search for a loop |
| 4, by `analyses` | `clean-bypass` in `clean-assembly` | fa0a0c51 | -404 | -206 | `build` -2 | 5: bit-equal bypass P1 and P2, and three that served it |
| **All packages** | | | **-4,044** | **-916** | | **13** |
| Other work in the same time | the seventh optimization +99 and +123, what a deck saves in one walk +61, a dump's refusals +81, eight mends | | +287 | +350 | | none; 8 rows new |

Each row that went keeps its place in the register, marked with who took it out and the number at which it would be wanted again. The owner's worry was an optimization that a cleanup takes along unseen: the judge is red where a row, a guard or a line of the ledger is gone without such a mark (`judge.py`).

## 3. What the lists named and what was not done

| What | Lines | State | Why |
|---|---|---|---|
| **Solver.** Nested dissection, and its side of the planner | 1,660 | **stays** | Kept by measure, one step before `main`: a plain cube of resistors and capacitors needs 1.33 times the instructions without it at 22 a side, 1.46 at 28 (`cube.py`, K14). "Nobody gets it" had been said of our decks |
| Relaxed supernodes | 150 | waits, `clean-solver-1` | nothing calls them; they lie in one branch with the dissection and have to be taken out of it |
| The two inverted solve forms, their schedule, the planner's side, the machine file's rows | 753 | waits, `clean-solver-1`, `clean-run-2` | a pin alone, and slower on this host; the same branch |
| The torn solver N2, its trial, the rule that keeps the fixed nodes in for a mesh | 949 | **stays** | Kept by measure, 26 December: on 48 kinds of circuit drawn inside its condition sweeps of transistors on a supply mesh need 0.14 to 0.53 of the instructions with it (`torn.py`, [solver.md](solver.md) section 0). "Slower on three circuits of four" had been said of our four. What the measuring found was a fault of its admission, mended on 27 December: from 40 a side on it had been refused, and an operating point had paid up to 2.8 times for the asking, a cold one of MOS1 up to 22 times |
| Dense LU as a member | 267 | waits, `clean-solver-2` | a pin alone |
| The product stub, the cache's epoch, the step's scale, levels and depth, one union-find, and what tests alone call | 220 | waits, `clean-solver-3`, on top of the two | nothing lost |
| `Reduction.columnOf`; a nodeset's `Holds` beside the `.ic`'s `Anchor` | some 25 | stays | the first has a caller; the second, made one, would turn eight questions the wrong way (`solver`) |
| The chord on a nominal factor | 160 | stays | the owner: `prelayout_bsim4_sweep` 450 to 22.8 ms |
| One place where a current leaves the matrix; one factor behind one door; one graph for the start | 330 | not begun | the first moves bytes; the second needs the pins out first |
| **Run, planner, core.** The set-up of the two trial solves, once | 25 | not worth it | tried: 37 lines for 25 |
| `pattern.build` with `SlotMap` | some 20, a guess | stays | the calibration and tests call it |
| One command line for two | 165 | not taken, by the lead | `circuit-core` is the only one that takes pins, so the only way to a card, and the forecast's log is its |
| Whether `src/analysis/window` is worth its lines on a CPU | not counted | open | a question of `run.md`: `window_proven` is false, so only a pin runs it there |
| **Analyses and devices.** A sweep's record told twice in `dc`; `Sum(3)` | some 15 | not worth it | one function is as long as the two places; the sum holds a pair of `tests/codegen.zig` |
| `site_pattern`, `prefix` of the library's symbols | some 5 | forgotten | they lie in `src/device/vera`, where a cut compiles every model again, and were to go with V5; V5 went without them |
| `Task` beside `Transistors`, `run.gather` beside `gatherInstances`, `gathered` and `scattered`, `stateCount` | some 30, a guess | not done | small, and in the replay's hot files, where each needs a clock |
| The eight hand-written models as one family with VerA's: the small step 95 lines, the whole one 1,600 | 95 to 1,600 | not begun | the small one waits for a yes, the whole one moves the counts of every bench case built on them |
| The 55 functions that take the technique as a type | none | not done | shorter signatures, no line less; it touches the operating point, `solver`'s ground |
| What the core knows of a model by its name, in one table | 10 | on paper | [analyses.md](analyses.md), section 4 |
| Eleven of the 26 model files that `all` left out, and the eight that no deck can name | 55,976 of `models` in the nine still left out, 3,558 in the eight | stay | the owner's yes was to files that no build compiles, and these compile; `r3_cmc` and `mosvar` are judged since, for IHP's kit, and in `all` |
| **Reader.** A formula's functions mapped to their own names; `walk` with nothing given | 14 | not taken | the table is what one reads; five tests for three lines |
| The question whether a table is empty; a file's text on 64 bytes | 3 | stay | kept by measure: 0.8 to 1.0% of reading a row without the first; no line saved by the second |
| Powers of ten in a table | 8 | stays | nobody has measured a deck of a million numbers without it |
| Reading by four workers; cards side by side; bodies once a value set; limits of bins; names as keys; marks of words | 240 and more, a guess | stay | they reach users: a mesh of 330 by 330 in 72 ms for 95 |
| A transient's card read once | 12 | waits | with the next change to `.tran` |
| The four ways to add a column to a plot as one | 20 | not worth it | read side by side, they have no line in common |
| A `W` without an ammeter of its own where its source has one | some 10, a guess | open | it changes the matrix of every deck with a `W` |

What waits could take another **1,390 lines** of `src`, without the dissection and the torn solver, 267 of them behind a pin. The four lists together had estimated some 8,400 with every proposal in them, a few hundred counted twice; 4,044 went.
