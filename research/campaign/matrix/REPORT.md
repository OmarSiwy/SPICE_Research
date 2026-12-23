# Batch `matrix`: what a thick matrix costs, and what is left of it

One factor an iteration was the wall on large circuits. It is gone: a transient needs 12 to 24 factors, and those can be sparse. What is left is a chain of short solves, and for small layouts that chain is still too long for 50x.

## 1. The denominator

Stock ngspice 45.2, one thread, real sky130 layouts with BSIM4 (EPYC 9655P, each twice; `logs/real_1_stock.jsonl`). KLU is an option; Sparse 1.3 is the default.

| Transient | Iterations | KLU: whole; factor and solve | Sparse 1.3: whole |
|---|---|---|---|
| `logic_10k` | 292 | 7.1 to 7.3 s; 4.0 | 57 s |
| `digital_pll`, 4,343 transistors | 492 | 3.2 to 3.3; 1.7 | 21 to 22 |
| `caravel_clocking`, 4,624 | 458 | 2.9; 1.3 | 17 to 18 |
| `mgmt_protect`, 48,356, to 1 ps only | 116 | 655; 634 (5.5 s a system) | not run |

One factor, one Intel core, ms: KLU 8,247 on `mgmt_protect`, the core's tiles 937, dense fronts 657; `RAM128` 3,362, 290, 184 (`logs/baseline.jsonl`). A factor an iteration in the core's tiles would be 8.7 times KLU's whole linear part there: not enough.

## 2. What was settled

"At equal accuracy" means ngspice's grid kept and the added error inside its limit on every case run, `gain` and `attack` included.

| Idea | Bound or line | Measured | Verdict |
|---|---|---|---|
| **Y5c**, one device-free factor for each length of step | over 10 sweeps an iteration, or dearer than es-stale | 12 to 24 factors a run; 4.4 sweeps an iteration, 5.8 on `logic_10k`, 6.8 on `digital_pll` | taken |
| **mx-incomplete** (new), that factor thinned as it is made | 3x cheaper than Y5c on `mgmt_protect` | 3.2x at a cut of 1e-3 (1.8x at 1e-2) | taken |
| **mx-inverse** (new), its thinned inverse | under 4x the entries read | 0.75x on `logic_10k`, 3.0x on `digital_pll`; timed later: 1.1 to 5.8x slower on one or two cores | for cards; open on 8 cores and more |
| R1-Drung, one factor for steps within 4x | | 3 factors for 13, up to 6% more sweeps | taken |
| r5-S13, one sweep on many cores | | 2.3x at 8 cores, 3.1x at 16 on `mgmt_protect` | taken |
| D-K16s, lin-shared-factor | | 8 right sides in one sweep: 3.5x cheaper each | taken |
| es-stale | 10 iterations a factor | 7.7 | discarded, but the way out at long steps |
| lin-drop | 0.67 of Y5c's time | 1.0 to 1.6 (priced) | discarded |
| mx-squeeze (new), Y1b, L1, D-K17 | | beaten by the two above | discarded |
| TICER | 1.5x fewer unknowns and work | 1.37x and 1.53x fewer nodes; work 5% less at best | discarded |
| mx-window (new), 8 or 16 steps at once | 40 ms on `digital_pll`, rounds within 5% | 45 ms priced, 29% more rounds; 28 ms on `caravel_clocking` | discarded |
| lin-relaxed-exact, merged supernodes | 1.05x | 1.3 to 3.6x a dense-front factor; core's tiles not timed | taken |
| R1-Dwood, r5t-R5, ES-silca | counts | nothing left to save: factors are 6 to 9% of the linear part | discarded |
| D-K1, D-K14, lin-many-orderings | 3% | under 0.4% of an iteration; ours within 5% of METIS; at most 1% of the linear part | discarded |
| `sv-*` | | order: by-value, run-share, the fill cap, ac-planes, dense-panels, pivot-panels | decided |

## 3. The survivors together

Whole transients, linear part alone, one EPYC 9654 core, **one host, one container** (`logs/real_1_linear.jsonl`; `logic_10k` and the small layouts best of three, `mgmt_protect` once):

| | Full L (Y5c) | Thinned L | 50x over KLU allows, all included |
|---|---|---|---|
| `logic_10k` | 398 ms | 157 to 176 | 144 |
| `digital_pll` | 543 | 383 | 65 |
| `caravel_clocking` | 632 | 373 | 58 |
| `mgmt_protect` | 32.2 s | 10.1 s | about 55 s (scaled from 1 ps) |

- Iterations with the thinned L: 15,986 against 15,985 with exact solves on 21 cases, 7,683 against 7,683 on twelve circuits no setting had seen (line committed first).
**On one machine, interleaved, three rounds** (our Intel, one core; `logs/same_host.txt`): ngspice's factor and solve over our linear part is **22 to 32x on `logic_10k`**, 3.4 to 4.6x on `digital_pll`, 3.4 to 3.8x on `caravel_clocking`. Linear parts only, not whole runs.

- **`mgmt_protect` leaves room for 50x. `logic_10k` needs several cores**: its loops price at 23 to 46 ms on 8 to 16. **The small layouts do not reach it one step at a time**: 85 ms on 16 cores is the best price found for `digital_pll`, and 45 ms in a window of 8, where 39 to 65 are allowed.

## 4. What surprised us

- At steps of 10 ps capacitance rules the matrix: a held factor that knows no device state needs 4 to 7 sweeps. (Round 4's 17 to 42 for a torn solver were on synthetic device values, another preconditioner and a tighter stop, so the two do not compare.)
- 3 to 5% of the entries of L do the work. "Extracted layouts are thick" was a statement about exact factors.
- A linear stop with a floor at a tenth of ngspice's tolerance was 850 to 974 times over the accuracy limit on an open amplifier, while every busy case looked perfect. Our first counts used it and were withdrawn.
- ngspice was twice as fast on a quiet machine as the plan's denominator said.

## 5. New ideas, with bounds

| Idea | Bound |
|---|---|
| Lanes of like-shaped rows (D-SO5) in the thinned sweep | the sweep is half to two thirds of an application; 2x there is 1.4x |
| Wire ladders condensed exactly, once a step (r5s-S7) | linear part up to 4.6x less on `tran_post_2k`, about 3x with one pass over the wires a step, 1.4x on `logic_1k_rc` (counts; not built). Only our own generated wiring looks like this: ladder interiors are 3 to 7% of the nodes of the three layouts. The 1.4x once given for `mesh_600` and `mgmt_protect` is withdrawn (it moved coupling capacitors approximately) |

## 6. What we distrust

- The two EPYC models differ (9654 for ours, 9655P for ngspice): no ratio here comes from one machine. The interleaved turn on our own machine scatters by up to 1.7x between rounds.
- mx-inverse and every figure for 16 cores but the split sweep's own are prices. The split at a cut of 1e-2 was unbalanced and is not quoted.
- The layouts have real wires and cells, but another process's transistors, invented input pulses, and a start from a settling run.
- **Steps over about 100 ps on layouts.** Better, not closed: with a thinned whole matrix (mx-whole) no fallback and at most 36 directions a solve, 1.5 to 2.0 times the unstretched deck's cost an iteration; eleven decks of twelve pass, and `mgmt_protect` twice; `digital_pll@100` and `logic_1k_rc@100` magnify rounding and cannot judge (below, "Line for long steps").
- mx-inverse in `split.cpp`: checked and timed in the second sitting (below).
- The stop was chosen after six candidates had been seen; the twelve unseen circuits are its only clean test.
- A control must be shown to differ: one of ours compared a program with itself (`^100`) and read a perfect 0.

## 7. Not settled

27 of the 91 have a verdict from this batch on both paths (`ES-N2` and `lin-recycle` are the last two). 62 have a bound or a reason on both paths in `docs/research/paths.tsv` and **keep their status**: nothing was run for them but the wire counts. `r5s-S3` and `r5-S3` belong to the solver batch now. By bound, the first to build is `r5s-S7`; most of the others serve an exact factor made every iterate (at most 2.4% of a large held run), another analysis, or a batch of value sets, and were not judged on small circuits, where the core still factors every iterate.

# Rules and lines, as committed before the runs

## Rule for the one stop (committed before the runs that decide it, 2026-12-22 12:30)

Candidates: Y5c with ce-publish, `share` 1e-2, 1e-3, 1e-4, each flat and `relative=1` (the share is of the update where that is larger than Newton's test). On the fast cases, gain and attack included, a candidate stands if on **every** case (a) its added error is at most half its limit, and (b) its iterations are within 1% of ce-publish's with exact solves on the same machine. Of those that stand, the one with the fewest sweeps over all fast cases is taken. It is then run on the full cases and on `digital_pll`, `caravel_clocking`, `mgmt_protect`; there it must keep the limit on every case and (b). If it fails there, the next tighter of the same kind is run and both are reported; the rule is not changed.

Added 12:50, before its first run, from the `card` batch: a stop at 1e-3 of the scaled residual's own start, no floor, at least one sweep (`inner=0 forcing=1e-3`), judged by the same rule. The same for es-stale.

**Result of the rule, 13:05: no candidate stands.** (a) cannot be met on `logic_100`, `logic_100_t50`, `logic_100_rc`: ce-publish with exact solves is itself over the limit there, whatever solves the systems. (b) fails for all six; nearest, `share=1e-4`, flat and relative, on `latch` alone (+1.4% iterations). The rule stands as failed. Beside it, committed before the next run: (a') as (a), but where ce-publish with exact solves is itself over its limit, the added error may exceed ce-publish's by at most a tenth of the limit; (b) as before. Next run: `share=1e-5 relative=1`.

**Result of the corrected line, 13:20: `share=1e-5 relative=1` with ce-publish is taken.** Iterations 16,525 against 16,525 with exact solves on the fast cases, 15,986 against 15,985 on the full ones, none off by 1%; added error under 0.01 of the limit wherever ce-publish itself is inside; 4.47 and 4.44 sweeps an iteration. The card batch's stop (1e-3 of the start, no floor) passes the class on the full cases too, for 3.33 sweeps, but with 5% more iterations over all and up to 22% (`chain_analog`): it does not meet (b).

**Line for the unseen circuits, committed 13:35 before any of them has been run by this batch.** The twelve decks of `../evaluations/own.py` (`UNSEEN`), once, with Y5c, ce-publish, `share=1e-5 relative=1`. The stop holds if on every deck the added error is inside its limit (as run.py on `main` judges it now) and the iterations are within 1% of ce-publish's with exact solves on the same machine. If it fails on any, it is reported as failed on unseen circuits and no further stop is chosen on them.

**Line for the thinned L on the twelve unseen circuits, committed before it has been run on any of them (13:35).** `mx-incomplete`, ce-publish, `incomplete=1e-3`, `share=1e-5 relative=1`, once. It holds if on every deck the added error is inside its limit and the iterations are within 1% of ce-publish's with exact solves (run `mx-unseen-base`).

## Line for long steps (committed before any of these forms has run, 22 Dec, 15:20)

Decks: `digital_pll` and `caravel_clocking`, each `@10`, `@30`, `@100` (all times stretched), `^10`, `^100` (edges of 50 ps kept, the quiet between them and the longest step stretched), and as they are. Reference: `long_steps.py`, made twice, halved until it moves by under 0.5% of ngspice's error. All forms with ce-publish and `share=1e-5 relative=1`.

Forms: (a) mx-incomplete at 1e-3, which already makes a second factor for each length of step; (b) es-stale with one factor for each factor of two of the step (`same_a=2 shelf=8`): the whole matrix, refreshed when h leaves its band; (c) mx-whole with `whole` = 0, 0.7, 1, 1.5, 2, 3: a thinned whole matrix, chosen before the first sweep.

A form stands if on **every** deck: (1) no exact fallback and no solve over 40 directions; (2) steps, rejections and iterations within 1% of the exact solver's; (3) where the grid is kept, the added error is inside its limit (the larger of ngspice's own and 1% of its total error); where it moves, the total error, worst and rms, is at most the exact solver's plus 0.5% of ngspice's; (4) its cost an iteration, in sweeps (sweeps + 25 for a whole thinned factor + 10 for a device-free one + 60 for a full one, a full sweep counting as 3), is at most twice that on the unstretched deck. Of those that stand, the least cost summed over the decks is taken. It then runs **once** on circuits that had no part in the choice: `mgmt_protect@10`, `mgmt_protect^10`, `tran_post_2k@100`, `mesh_600@100`, `logic_1k_rc@100`, against (1) to (3).

### What the runs said, and the second line for long steps (committed before its forms have run, 22 Dec, 15:50)

No form of the first line stands: each has solves over 40 directions, and exact fallbacks, on a deck stretched 30 or 100 times (`run/mx-long`; eleven of the twelve decks were in when this was written). Accuracy, steps and iterations passed everywhere. The thinned whole matrix (`whole=1`) costs 1.5 to 2.1 times the unstretched deck's iteration, where one device-free factor a step length costs 1.8 to 4.9 times. What is left is one kind of solve: the switching step after which the held whole factor no longer fits, which then spends 100 sweeps before anything gives it up.

New, `renew=25`: a solve that has spent the price of a new thinned factor makes one, of its own matrix, and goes on from where it was. 25 is that price as counted before, not a fitted number, so such a solve costs at most twice what making the factor at once would have.

Forms: mx-whole with `renew=25` and `whole` = 1, 1.5, and 1e9 (never chosen ahead: is choosing ahead worth its rule?). Decks, criteria (1) to (4) and the choice are those of the first line, and so is the one run on the five unseen decks. Of (1), the count of directions of a solve includes those spent on the factor it gave up. On `digital_pll^100` and `caravel_clocking^100` and `@100` the reference still moved by 4%, 2% and 2% of ngspice's error at its last halving, against the 0.5% asked for: (3) is read there as the distance between two errors against one and the same reference, and said to be so.

Added before any result was read (15:50, asked for by the lead): on those three decks (3) is **undecided** until the reference holds still; `run/mx-fine` halves it further (`LEAST_STEP`). And each form is also read by its whole linear cost against ngspice with KLU on the same deck, since a quiet stretch has few steps: reported beside (4), which stays as committed.

**A control, committed before it ran (22 Dec, 16:55).** With `renew=25` nine of twelve decks are in; all pass but `digital_pll@100`, which fails (2) and (3), as it did for every form before, with and without fallbacks. There ngspice and our exact solver differ too (2,860 and 2,892 iterations, 1.47 and 1.48 V at the worst). Control: the exact solver against itself, with only the elimination order changed (`run/mx-control`), on `digital_pll@100`, `^100` and `@30`. If two exact solvers part on a deck by more than (2) or (3) allow, that deck cannot judge a linear solver by (2) or (3) and is named as such; if they do not, the form fails there and the line is not met.

**The choice, and the unseen decks (committed before their run, 17:25).** All twelve decks are in. `whole=1 renew=25` costs least of the three (157.6 against 158.0 and 370.4 summed), whatever the control says of `digital_pll@100`, so it is the form that now runs once on the five unseen decks, against (1) to (3) and nothing changed afterwards. One departure, for time: an exact solver would need about five hours for the reference of `mgmt_protect`, so its reference is solved by the held factor to 1e-12 V (`volts=1e-12`, no share), refined and compared with itself as the others are. If the 350 minutes of a runner do not suffice, (3) is undecided there.

**The control's answer (18:00): the line is not met.** On `digital_pll@100` two exact solvers in different orders part by one iteration of 2,892, no rejection and 1e-4 V in the error, far inside (2) and (3); on `@30` by 1e-10 V. (The control on `^100` was void: a deck named with `^` already ran in the AMD order. Repeated as `run/mx-control2`.) So `digital_pll@100` judges fairly, and the form fails (2) and (3) there: 108 rejections for 118, 2,819 iterations for 2,892, 9 mV more error at the worst node where 7.3 are allowed. It passes on the eleven others. What it leaves unsolved, 1e-5 of an update of up to a volt, is what differs from the control.

Next, before its run: `whole=1 renew=25` with `share` = 1e-6 and 1e-7 on the same twelve decks. A stop stands if it meets (1) to (3) on all twelve; (4) is then read against its own unstretched deck. The loosest that stands is taken. The unseen decks have then seen only 1e-5, so that they would run again for the new stop, and both are reported.

**Tighter stops do not help (18:40; `run/mx-long3`).** With `share` = 1e-6 and 1e-7 eleven decks pass (1) to (3) and `digital_pll@100` fails still: worst error 1.4877, 1.4949 and 1.4858 V at 1e-5, 1e-6 and 1e-7, 1.4780 with either exact order. We had blamed the stop; the error does not shrink with it, so that is not the whole story. 1e-5 stays the stop: the other two cost 13 and 24% more over the twelve decks and buy nothing.

**The references that moved (`run/mx-fine`).** Halved to 51,000 steps they hold still: 0.4% on `digital_pll^100`, 0.2% on `caravel_clocking^100`, 0.1% on `caravel_clocking@100`. (3) is decided there, and passes: the form's error is the exact solver's to 5 uV. On `digital_pll@100` the reference still moves by 5.8% of ngspice's error (85 mV), more than the 9 mV that fail it.

**The unseen decks, once each (`run/mx-unseen-long`).** `mesh_600@100` and `tran_post_2k@100` pass (1) and (2), and end within 5 uV of the exact solver's error; their references still move by 1.9 and 5.9%. **`logic_1k_rc@100` fails (2)**: 3,706 iterations for 3,792, 141 rejections for 136. `mgmt_protect@10` and `^10`: still running.

**Whole cost against ngspice with KLU, a price** (our count of sweeps times the measured time of one, 383 and 373 ms on the unstretched decks; ngspice's measured time an iteration; one EPYC core):

| Deck | Our linear part | ngspice's factor and solve over it | ngspice's whole run over it |
|---|---|---|---|
| `digital_pll`; `caravel_clocking` | 0.38 s; 0.37 s | 3.4 to 4.6; 3.4 to 3.8 | 8.5; 7.8 |
| `@10` | 0.84; 0.87 | 2.1 to 2.8; 2.0 to 2.2 | 5.2; 4.6 |
| `@30` | 1.60; 1.63 | 1.9 to 2.5; 1.9 to 2.1 | 4.7; 4.2 |
| `@100` | 3.97; 2.50 | 1.9 to 2.6; 1.7 to 1.9 | 4.8; 3.9 |
| `^10` | 1.17; 1.09 | 2.3 to 3.2; 2.3 to 2.5 | 5.8; 5.2 |
| `^100` | 4.31; 2.74 | 2.1 to 2.8; 2.2 to 2.4 | 5.1; 4.9 |

A quiet stretch does not excuse the dearer steps: with bursts kept and the quiet stretched, the ratio falls as it does with everything stretched. On one core the last column is the most these layouts can gain, transistors free.

**Next question, before its run (`run/mx-amplify`).** Do these two decks magnify whatever a solver leaves? The held factor converged to 1e-9 and to 1e-12 V, and for `logic_1k_rc@100` an exact solver in the rows' own order. If 1e-12 V passes and 1e-9 V fails, the deck magnifies by more than a million and no iterative solver can meet (2) and (3) there; ngspice's own stops then leave far more, and the fair measure is the spread of ngspice's runs. If both pass, the stop is at fault after all. If both fail, our solver is.

**The answer (19:20).**

`logic_1k_rc@100` cannot judge a linear solver. The same exact program gave 3,792 iterations on one runner and 3,706 on another; in another order 3,789, with 0.2 V more error at the worst node. By the rule of the control it is named as such: its failure of (2) counts neither way. (1) it passes.

`digital_pll@100` fails (2) at 1e-9 V (2,863 iterations, 116 rejections) and at 1e-12 V (2,915 and 123) as at every other stop, against 2,892 and 118. By the rule just written **our solver is at fault until shown otherwise.** What speaks against it: the same program ends within 5 uV of the exact solver on `@30` and `^100` of the same circuit, and rounding alone moves the exact solver's error by 0.1 mV there, so 1e-12 V, far above rounding, may already be magnified past the limit. What would decide it, not run: the exact solver with 1e-12 V of noise added to each solve. If that spreads as widely, the deck is a magnifier; if not, there is a fault to find.

So on long steps: twelve decks, eleven pass, one fails; of the five unseen, two pass, one cannot judge, two (`mgmt_protect`) are still running.

**The two `mgmt_protect` decks, 20:05: both pass.** `@10`: 191 steps, 28 rejections, 857 iterations for 858, no fallback, at most 29 directions; `^10`: 333, 20, 1,225 for 1,226, at most 28. The error is the exact solver's to 5 uV; the references hold still to 0.4 and 0.3% (they were solved by the held factor to 1e-12 V, as said before). So of the five unseen decks four pass and one cannot judge.

**The noise that decides `digital_pll@100` (`run/mx-noise`; reading committed before the run).** The exact solver with every answer moved at random by up to 1e-12 V, four seeds, and by up to 1e-9 V, two. If any seed at 1e-12 V breaks (2) or (3) against the exact solver without noise, the deck magnifies what no iterative solver can avoid leaving, and it cannot judge one; if none does at 1e-12 V, our solver has a fault to be found. The same on `digital_pll@30`, which every form passed, must break neither.

**The noise's answer (20:45): `digital_pll@100` cannot judge an iterative solver.** With 1e-12 V of noise on each answer the *exact* solver breaks (2) and (3) there in all four seeds: 114 to 116 rejections for 118, 2,862 to 2,869 iterations for 2,891, 1.0 to 1.2 mV more rms error where 0.5 is allowed. On `@30` the same noise moves no step, rejection or iteration, and the error by under 1 uV. So "our solver is at fault" above is withdrawn: **of the twelve decks eleven pass and one cannot judge.** The runs at 1e-9 V stopped with "singular matrix" on both decks; we did not look into why, and the reading does not use them.

## Blocks in time on 16 cores (22 Dec, second sitting): FAILS its line, by a floor

Line: the linear part of `digital_pll` under 40 ms on 16 cores. Counts are the `card` batch's (`layouts.txt`, `chain.txt`: ngspice's grid, stop 1e-3, ce-publish, added error under 1e-6 V); times are ours, one EPYC 9654 core and its 4-core split (`logs/real_1_split.jsonl`): product 16.4 us a step, orthogonalisation against six directions 8.4 us, sweep of the thinned L 32 us on one core and 18.4 us on four. Nothing coupled in time was timed here: this is a price, and its first column leaves out every barrier, the memory's limits and the preconditioner itself.

`digital_pll`, 32 steps on 16 cores, two steps a core:

| Preconditioner | Applications | Product and vectors alone | With its sweeps |
|---|---|---|---|
| blocks, each walked through time | 956 | 62 us each: **59 ms** | about 97 ms if the blocks balanced; the supply mesh is one block of 1,233 of the 4,091 unknowns and does not |
| device-free matrix, time kept | 414 | 49 us each: 20 ms | 32 sweeps in a row, 18.4 us each: 264 ms |
| device-free matrix, time left out | 1,417 | 92 us each: 130 ms | 221 ms |

`caravel_clocking` (pieces scaled by unknowns): blocks 381 applications, 24 ms before and about 48 ms with the block sweeps, where eight steps at once with a held factor (mx-window) are priced at 28.

Why a card gains and a processor does not: 32 steps at once cut the *waits* 7 times and raise the *work* 7 times (956 x 32 = 30,592 step-applications against 4,252 sweeps). A card pays for waits; 16 cores pay for a sixteenth of the work, and 30,592 / 16 = 1,912 is not enough under 4,252 to pay for the rest. It reopens on a processor when an application count under about 300 is found that needs no chain through time.

## The two doubts in our own programs (22 Dec, second sitting)

**Recycling: our fault, twice, and fixed.** `recycle_check.cpp` has an answer known by hand: matrices that differ from the held one in three dimensions, so once those are kept a solve takes one direction and the one that shows it is done. The old program kept three and still took 3 to 5. It kept the directions along which the two matrices differ most (singular vectors); these are not invariant, so what is projected out comes back. It now keeps the dominant invariant subspace of (A - P) P^-1, and takes 2 (3 once). Second, its branch ignored `relative`, so it was held to a stricter stop than the runs it was compared with. The 13 to 25 sweeps written above are void.

Line for `lin-recycle`, before its first sound run on a circuit: a kept direction costs a product and its place in the orthogonalisation, 20 of the 57 us of a whole direction (`logs/real_1_split.jsonl`). It stands if, for some number kept from 2 to 8, sweeps + 0.35 x kept directions are at most 0.9 of the sweeps without, on both `digital_pll` and `caravel_clocking`, with iterations within 1%. On a card a kept direction costs no wait but its product: there, applications alone at most 0.8.

**The thinned inverse: the program is right.** `split.cpp` against the sweep on `digital_pll`: 4.8e-7 off with nothing cut (f32), 2.3e-5 at 1e-4, 3.2e-4 at 1e-3.

**The thinned inverse by the clock** (`logs/fused_and_inverse.txt`, our Intel, alone, three rounds, medians, us an application; the held L cut at 1e-3):

| | Sweep, 1 core; 2 | Inverse cut 1e-3 | Inverse cut 1e-2 |
|---|---|---|---|
| `logic_10k` | 67 to 71; 38 to 43 | 139; 73 | 90; 43 |
| `digital_pll` | 66; 30 to 34 | 258; 161 | 188; 82 |

Ratios to the sweep, round by round, medians: 1.1 to 2.0 on `logic_10k`, 2.4 to 5.8 on `digital_pll`.

So counting entries misled us: "taken" on a processor was wrong for one or two cores. The inverse reads its entries through an index at both ends, the sweep mostly runs of neighbours. It has no chain, so on 16 cores it may still win (188 / 16 = 12 us against the best split sweep's 18.4 on an EPYC): a price, not a time. For a card nothing changes. The 2-core sweeps spread by up to 1.6x between rounds, so read that column as a range.

**ES-N2, fused products: discarded.** 1.10 to 1.15x in the median on the largest factor (`mgmt_protect`), line 1.15; the smaller factors' repeats spread over 1.3x and are not quoted.

## The held solve inside candidate A (22 Dec, 18:15; branch `matrix-held`, on top of `combined`)

**Where it stands before anything here.** The line handed to us was the linear part of `logic_10k` from 256 to under 160 ms at home. The `combined` batch's own slices (dca1110, 83298af: rows of like shape sixteen at a time, everything in f32) had met it before we began: 129 ms on the quiet machine, one run (97 in 286 solves, 32 in 14 factors). "Lanes of like-shaped rows" is therefore theirs, and nothing below claims it.

**Our line, before any change:** the linear part of `logic_10k` (`held_s`, factors included) at most 0.75 of `combined` at c152640, medians of five, both programs in one turn at home; steps and rejections equal, iterations within 1% on every case; added error inside its limit on every case where `combined`'s is.

What is tried, each by its own switch or commit:

1. *The stop by whether the solve can be the last.* What a solve leaves unsolved is solved by the next iteration, unless the step ends there. A solve whose update already reaches over 3 of Newton's test at some node cannot be the last (the reach is read after one or two directions, a tenth short of the end; Newton's own test takes the larger of the two voltages, which moves 3 by under a hundredth). Such a solve stops once the next correction is under `loose` of the test; the others keep `share=1e-5`. `loose` is chosen from 1e-3, 1e-2, 1e-1: the largest that keeps the line on every case of the testbed's fast set; then once on the full cases, the layouts and the twelve unseen circuits.
2. *The loops around the sweeps.* Maxima and the loading of the matrix, which the compiler leaves scalar. No count may change but for rounding.
3. *The factor.* Where its 2.3 ms go, first.

Added 18:40, before any run on another circuit than `logic_10k`, `sram_10k`, `digital_pll`: *leaning.* A new length of step first uses the nearest factor within 2.1 of it (one doubling), and gets its own once the directions beyond that factor's own mean add up to 40, about a factor's price (2 ms against 44 us). It is judged by the same line, alone (`near`) and with each `loose` (`held_rows.py`). `loose` is chosen on: logic_1k, tran_post_2k, opamp_loop, opamp_open, chain_analog, sleeper, latch, crossing, snap, crowd, logic_100, ring_100, sram_100, sampler_100, mesh_100, logic_100_rc, logic_1k_t50, pulse_train, tran_post_200_shuffled.

**The choice, 19:05 (`run/mh-choice`, 19 cases).** Steps and rejections never move. `loose` = 1e-1 and 1e-2 fail the line (+9.0% and +2.7% iterations on `chain_analog`: what is left over costs a round), 1e-3 stands: 69,339 directions to 68,086. Leaning stands: 323 factors to 183, 69,244 directions to 69,339. Taken: `near=2.1 loose=1e-3`. Next, once: the full cases, the two small layouts, the twelve unseen circuits; and the timed turn at home.

### Results (22 Dec, 20:50)

**The line is met: 0.69 of the linear part of `logic_10k`** (line 0.75). 25 back-to-back pairs at home, alone (`pairs.py`, `logs/mh-pairs.txt`; Xeon at 2.3 GHz, one core; medians, ms; gain is the median of the pairs' ratios, quartiles in brackets):

| | Linear part before | After | Gain | Whole loop, gain | Factors |
|---|---|---|---|---|---|
| `logic_10k` | 131 | 94 | 1.44 (1.34 to 1.52) | 1.12 | 14 to 8 |
| `digital_pll` | 257 | 211 | 1.22 (1.19 to 1.27) | 1.09 | 13 to 10 |
| `caravel_clocking` | 297 | 240 | 1.23 (1.18 to 1.29) | 1.11 | 13 to 9 |

A first turn (`mh-time-void.txt`) is void: alone on the machine, one program still spread by 2x, because the machine itself changes speed. Pairs do not mind that.

- *Vector loops and slices built by counting* give 1.17 of the 1.44 and change no count.
- *Leaning on the nearest factor* gives most of the rest: 43% fewer factors over 37 circuits, as many directions.
- *A looser stop where the solve cannot be the last* gives little. 1e-2 and 1e-1 cost Newton's iterations; 1e-3 stands and saves 2% of the directions (3% on `logic_10k`). **The lead as it was put, the last solve only until Newton's test is decided, does not work:** the last solve's answer is the point that is published, so it is the one solve that has to be good.
- *Fewer products:* none found. They are a fifth of what is left; without any, the linear part would gain 1.2x.
- *Lanes of like-shaped rows:* the `combined` batch's slices were already there, 2.4 and 2.8 times sooner than by columns (`sweeps.cpp`). Filling slices up with empty rows and laying the vector out by level were both slower, by 3 to 40%.

**Accuracy** (`held_rows.py`): steps and rejections equal on all 37 circuits (19 seen, 6 large, 12 unseen, these last once); iterations within 0.4%; at most 0.10 of the limit, as before. With the program's own choice between held and exact, and with four threads, 19 cases again: no worse, 0.10 of the limit at most, steps and rejections as in the `combined` batch's last run (`mh-program.txt`). Two rows with four threads differ from it by 4 and 10% in iterations, where the choice, which goes by the clock, took the exact factor for another share of the systems.

### `logic_10k` with all steps solved at once, on 16 cores

The `card` batch's counts (`by=block`, stop 1e-3, no worse): 32 steps at once, 23 rounds and 175 applications; 16 at once, 36 and 277. Its blocks have at most two unknowns, so nothing here is in a chain but time. `in_time.cpp` runs one core's share of an application for real (a row's 32 steps side by side in a vector, right to 1.4e-6 against plain loops): the slowest of 16 shares takes 70 to 104 us at home, three turns. Barriers and lines from other cores are **not** in that; we put them at 20 us an application, a guess.

| 16 cores, `logic_10k`, a price | Linear part | All else |
|---|---|---|
| one step at a time, held factor as above | about 45 ms (sweeps split 2.7x, factors on one core, vectors 16x, barriers) | 258 / 16 = 16 ms |
| 32 steps at once | 175 x (97 + 20) us = **about 20 ms** | evaluations 2.3 times as many: about 37 ms |
| 16 steps at once | about 277 x (55 + 20) us = 21 ms | 1.8 times: about 30 ms |

So solving all steps at once halves the linear part here, unlike on the layouts, whose blocks hold hundreds of unknowns. The window's extra evaluations then eat what it saves: about 57 and 51 ms against 61, no more than these prices can tell apart. It would pay where evaluations in a window cost little: most of them are of devices that hardly moved, and the replay was not counted together with it.

**Where the program is (23 Dec).** What follows was measured in `a-timed` on branch `wires`. That file went on in another direction (several cores), so this form is kept as the idea `a-wires` with its own headers in `engine/wires/`; `held_rows.py`, `pairs.py` and `wakings.py` run it.

## Why 733,000 evaluations (22 Dec, 19:50; branch `wires`)

`digital_pll`, 4,343 transistors, 164 steps, 485 iterations: one evaluation a transistor and step. Every waking recorded (`census=`, `wakings.py`, `logs/wakings-before.txt`). A net swings while it goes from 2 to 98% of a move of at least a tenth of the supply.

| Cause | `digital_pll` | `caravel_clocking` | `logic_10k` |
|---|---|---|---|
| its own switching, first iteration of the step | 21% | 21% | 24% |
| its own switching, a later iteration | 5% | 9% | 9% |
| a later iteration, moved less than one of Newton's tests | 29% | 24% | 29% |
| moved by coupling alone | 36% | 41% | 38% |
| moved by the supply's ripple | 9% | 5% | 0 |
| the step's length or order; the convergence test | 0; 0 | 0; 0 | 0; 0 |

The last row is nought by construction: a device keeps its conductances and charges apart, and no test forces an evaluation. **Floor**, a transistor once a step while its own gate or drain swings: 140,370; 116,533; 83,958 (0.19, 0.20, 0.24 of today's), 14, 12 and 8 ms at 100 ns each, 35, 29 and 21 at the 250 ns our own Xeon takes. With swings counted from a twentieth or a fifth of the supply: 0.24 and 0.15 on `digital_pll`. So evaluations do not forbid 50x on one core there (65 ms): what is left for everything else is about 50 ms, and everything else takes about 300 now.

**Corrected on 23 Dec: these floors, and the shares of own switching, were too high.** A swing had been counted from the turning point before an edge, so that a small undershoot made the whole quiet stretch a swing. With the usual rise time (10 to 90%, voltages read between the rails) the floors are 89,974, 67,076 and 38,083 evaluations: 0.12, 0.12 and 0.11 of today's, 9, 7 and 4 ms at 100 ns; own switching, first and later iterations, is 17, 20 and 17% in place of 26, 30 and 33, and coupling 45, 52 and 55%. What is said below stands: the floor is no obstacle, all else is.

**What sends them out is the budget, in places that need none.** 81% of the wakings on `digital_pll` break nothing but the replay budget, and three quarters move under 1 mV. Where it breaks (share of all wakings):

| The row that broke it is at | `digital_pll` | `caravel_clocking` | `logic_10k` |
|---|---|---|---|
| ground, which has no equation | 0 | 0 | **43%** |
| a supply net | 30% | 37% | 2% |
| a signal net, mostly near 0 V | 58% | 46% | 31% |

1. *Ground* cannot be off by a voltage; its budget protects nothing.
2. *The wires.* The rule holds a node's error under 3% of ngspice's voltage tolerance by giving each device its own part of the node's diagonal. The wires' part of that diagonal was given to nobody. Shared out evenly among the devices at the node, the bound on the node stays word for word the same, and a supply mesh stops being fragile.
3. *Nets near 0 V.* ngspice's tolerance is 1 uV + a thousandth of the voltage: 1.2 mV at the top, a few uV at the bottom. `low=` takes at least so many volts for the voltage. This loosens the bound; accuracy must decide it.

**Line, before the first run:** (1) and (2) together (`whole=1`), then with `low` = 0.01, 0.1 and 1 V. A setting stands if on every seen case and the layouts steps and rejections do not move, iterations stay within 1%, and the added error stays inside its limit (the rule of all rows), and in no case over 0.2 of it (twice today's worst). The setting with the fewest evaluations that stands is taken, then run once on the twelve unseen circuits. It is worth having if the whole loop gains 1.1x on `digital_pll` or `logic_10k`, by `pairs.py`.

**First result, 21:10 (`logs/wr-budget.txt`): no setting stands.** No step or rejection moves, iterations within 0.4%, all inside the limit; but `opamp_loop` goes to 0.52 of it with the wires shared (0.2 is this line's), `tran_post_2k` to 0.21, and with `low=1` `opamp_open` to 0.88. We had taken (2) for the safe one, since the bound at a node stays the same. It is not: the 3% was found with the wires' part left unused, and that unused part was doing work. It also saves the least: evaluations on `digital_pll` 0.86, with `low=0.1` besides 0.57.

Second try, committed before its run: (1) alone, and with `low` = 0.05, 0.1, 0.2, 0.4 V; (2) dropped. Same line, same cases.

**Second result, 21:35 (`logs/wr-budget2.txt`): `low=0.2` is taken.** Up to 0.2 V every setting stands (at most 0.185 of the limit, `opamp_open`); 0.4 V does not (0.28). No step or rejection moves on 25 circuits, iterations within 0.4%. Evaluations: `digital_pll` and `caravel_clocking` 0.58, `sram_10k` 0.62, `logic_10k` 0.68, `ring_10k` 0.69, `tran_chain_10k` 0.83. Ground alone gives 0.93 on `logic_10k`, not the 43% that broke there: with ground gone, another row of the same device breaks nearly as soon. Next, once, the twelve unseen circuits.


**By the clock, of the setting `low=0.2` that was withdrawn later** (25 back-to-back pairs, alone, `logs/wr-pairs.txt`; the machine changed speed much, so the quartiles are wide): the whole loop gains 1.16x on `digital_pll` (1.06 to 1.23), 1.11 on `caravel_clocking` (0.96 to 1.17), 1.10 on `logic_10k` (1.04 to 1.12). The line is met.

**What was left on `digital_pll` with it** (`logs/wakings-after.txt`): 424,656 evaluations, three times the floor in place of five. Own switching in the first iteration 34%, in later ones 8%; coupling 34%, ripple 5%; a later iteration with under one of Newton's tests 20%.

**Can one core reach 50x there?** Not by replay, however good, and not because of the floor: 140,370 evaluations are 14 ms at 100 ns (27 at the 191 ns that `digital_pll` takes an evaluation on an EPYC 9V45). It is everything else. On that machine, from the `combined` batch's profile and the gain of the held solve (a price, not a run), in ms, where 50x allows 72 to 99 by ngspice's 3.6 to 4.9 s there and 65 on the 9655P:

| Linear part | Evaluations | Assembly | Test of every transistor | Step control, publishing | Sum |
|---|---|---|---|---|---|
| 200, now about 165 | 140 | 52 | 50 | 30 | about 440 |

With evaluations free, the other four are still about 300. Assembly, test and step control alone (132) are over the budget. So one core needs the linear part, the assembly and the test each three to five times cheaper at once; cores or a card must carry these layouts.

- *Assembly and test touch every transistor in every iteration: 2.1 million visits for 0.42 million evaluations.* Four in five add up a model that has not changed. Blocks that rest whole would save up to four fifths of both, about 80 ms. The owner's rule O-BA (nothing is summed ahead over the devices that keep their model) forbids that for the assembly; it is his to lift, so nothing was built. For the test alone the bound is 40 ms.
- *The activity is ours.* All 35 inputs toggle all the time, with 50 ps edges and periods of 0.6 to 1.2 ns, in a run of one nanosecond: 810 of 2,893 signal nets swing. How active the block is in its real use is not known here, and it decides what resting is worth.

**Unseen circuits, 22:00: `low=0.2` FAILS and is withdrawn** (`logs/wr-unseen.txt`). Eleven of the twelve pass with at most 0.04 of the limit; `u_ring_0v7`, rings at a 0.7 V supply, goes from 0.012 of the limit to **1.174**. On `digital_pll^100` it also adds 3.7 mV to the rms error where 0.5 is allowed, and the exact control does not move. The gains above (1.10 to 1.16x of the loop) go with it. What misled us: every seen ring runs at 1.1 V, where 0.2 V is a sixth of the supply; an oscillator adds up what each transistor is off by, and at 0.7 V each is off by more for the same volts.

Next, committed before its run: smaller values, 0.02, 0.05 and 0.1 V without the freed ground, and 0.05 with it. The twelve circuits are spent and count as seen from now on. A value stands if it keeps the line (steps, rejections, 1% of iterations, 0.2 of the limit) on all 37 circuits; the one with the fewest evaluations is taken and run **once** on twelve new circuits (`unseen2.py`: supplies of 0.6 to 1.2 V, three kinds of rings, wires). Fails there, and the budget stays as it was.

**The choice, 00:50 (`logs/wr-budget3.txt`): `low=0.02`, without the freed ground.** On 37 circuits no step moves; at most 0.161 of the limit (`opamp_open`), 0.152 on `u_ring_0v7`. 0.05 V reaches 0.36 there, 0.1 V 0.81: both fall by the line. Now once on the twelve new circuits.

**The new circuits and the clock, 23 Dec: `low=0.02` is dropped too.** Once on the twelve (`logs/wr-unseen2.txt`): no step moves and all are inside the limit, but `v_ring_0v6` goes from under 0.04 to 0.52 of it, over this line's 0.2. And it is not worth having: 1.05x on `digital_pll` (0.95 to 1.22), 1.03 on `logic_10k` (`logs/wr-pairs-low.txt`), where 1.1 was asked. **The budget stays as it was; the switches `whole` and `low` are off.**

### What would let the transistors rest: the answer to the question

1. *The budget by terminal* is there already: it breaks at one row of one terminal, and freeing the row that breaks (ground, 43% on `logic_10k`) saves 7%, since the next row breaks nearly as soon.
2. *The small swings of coupling and ripple* are 45% of the evaluations on `digital_pll`, a later iteration under one of Newton's tests 29%. They are not idle work: letting them rest is what moved the rings at low supply. A rule that knows an oscillator from a settled gate might; one tolerance for all does not. Bound if all of both rested: 74% of the evaluations, some 100 of 440 ms on the 9V45.
3. *Blocks that settle.* In an iteration 35% of `digital_pll`'s transistors wake, but they sit in channel-connected blocks that hold 54% of all, and in 57% of the program's own groups of eight (`caravel_clocking` 27, 44 and 52%; `logic_10k` 12, 17 and 22%). So whole blocks at rest could spare the test and the assembly at most about half on the layouts, 50 of 440 ms there, and four fifths on `logic_10k`. For the assembly the owner's rule O-BA stands in the way.

All three together, at their bounds, leave `digital_pll` at some 280 ms on one core, where 50x allows 65 to 99. The layouts need cores or a card.

## Wire ladders condensed exactly (r5s-S7) in candidate A: the line (22 Dec, 22:20, before its first run)

A chain of nodes with two resistors each and capacitance to ground only is solved once a length of step (its response to its two ends) and once a step (its history); an iteration sees the ends alone. Every inner voltage is still made in every iteration and put to Newton's test, so the grid and the iterations must be the same. Chosen by structure before the run: used where at least a tenth of the unknowns are such nodes (`ladders=auto`).

Line: the whole loop of `tran_post_2k` at most 0.70 of today's on one core (`pairs.py`), no case slower than 1.03; steps, rejections, iterations equal on every case where it is used, added error inside its limit and at most 1.1 times today's or under 0.01 of the limit. No real layout here would use it: 3 to 7% of their nodes are ladders.

**First timing, void** (another process took 69% of a core): `tran_post_2k` 1.48x (1.47 to 1.49), `logic_1k_rc` 1.11x. To be repeated alone.

**Results.** *Line met, narrowly:* alone, 25 pairs (`wr-pairs-ladders.txt`), the whole loop of `tran_post_2k` 1.47x (1.42 to 1.49), 0.68 of today's (line 0.70), its linear part 5.4x; `logic_1k_rc` 1.07x (0.99 to 1.14). Steps, iterations and added error of `tran_post_2k` do not change in any digit shown (`wr-ladders.txt`): the elimination is exact. No layout uses it, so this is worth having for generated or lightly extracted wiring only.

## `mx-whole` in candidate A: the line (22 Dec, 20:40, before its first run)

As in the testbed (`whole=1 renew=25`): a thinned L U of the matrix itself in place of the device-free factor, chosen before the first sweep, renewed when it tires or when a solve has spent its price. Two changes for the clock: the comparison with the device-free matrix reads every eighth row, and only at a length whose last solve took 12 directions or more. One thread only.

What it must beat is not the held factor but the program as it stands, which goes over to the core's exact factor at a length where that is sooner (`factor=auto`). Decks: `digital_pll` and `caravel_clocking` `@10`, `@30`, `@100`, `^10`, `^100`, and as they are. Line: the whole loop, summed over the ten stretched decks, at most 0.85 of today's (`pairs.py`), no deck over 1.03; steps and rejections equal and iterations within 1% on every deck but `digital_pll@100`, which cannot judge; added error inside its limit on the plain ones.

**First look, 21:10, single runs beside others, no timing** (`wr-long-first.txt`, `wr-long-second.txt`). Forced on, the form took 12 to 27% off the loop of the stretched decks, but the program's own choice dropped it, and up to 309 solves a run went back to f64 on the device-free factor with 100 directions each. Both were our wiring: a solve that converges slowly now makes a factor of its own matrix instead, and the choice waits twelve solves at a length, not three, since the first pays for a factor that serves about eight. After that the loop is 1.4 to 1.8 times shorter on seven stretched decks out of ten looked at.

**(2) is broken on `digital_pll@30`:** 21 rejections for 28, 1,126 iterations for 1,164. The testbed's exact solver, without replay, takes 217 steps and 26 rejections there, today's program 221 and 28. Where the grid moves the class is judged by total error (CAMPAIGN.md). Reading, before the run (`run/wr-long`): all ten decks against the reference made twice, with today's program, the form, the form with the budget of this day (`whole=1 low=0.2`), and as a control today's program with every system solved exactly (`factor=exact`). A deck passes if the total error, worst and rms, is at most today's plus 0.5% of ngspice's own, or if the control itself moves by more than that, in which case the deck cannot judge. The line's word on equal rejections stays failed on `@30` whatever comes out, and is reported so.

**Results (23 Dec, 00:15).** *Time: met.* Alone, five pairs a deck (`wr-pairs-long.txt`), medians of the whole loop, ms:

| | `@10` | `@30` | `@100` | `^10` | `^100` |
|---|---|---|---|---|---|
| `digital_pll`, today | 1,513 | 2,994 | 7,720 | 1,835 | 8,848 |
| with the form | 1,005 | 1,805 | 4,757 | 1,569 | 5,027 |
| `caravel_clocking`, today | 1,511 | 2,749 | 4,141 | 1,873 | 5,537 |
| with the form | 1,224 | 1,829 | 2,925 | 1,438 | 3,503 |

Summed 0.65 of today's (line 0.85), each deck 1.17 to 1.76x by the median of its pairs; the plain decks do not use it.

*Accuracy: my line is not met, the project's rule is.* Rejections had to be equal and are not on `digital_pll@30` (21 for 28 at home, 28 for 26 on a runner), where the exact control moves them as much (22). By total error against the reference (`wr-long.jsonl`), nine decks pass, `@30` among them; on `digital_pll@100` the exact control moves by more than the form does (2.7 against 2.2 mV rms), so it cannot judge. The form is on by default on the strength of that rule.

One side effect, found on the ordinary cases and repaired: waiting twelve solves before choosing had kept small circuits on the held solver too long (`opamp_loop`, 5% more iterations). It now waits only at a length where such a factor was used.


## The two layouts as the chip uses them (23 Dec; branch `rest`)

All 35 and 13 inputs of the old decks toggle all the time; those decks stay, under their names, as the hard case. `digital_pll_use` and `caravel_clocking_use` have the same wires, cells and transistor cards and drive each port as the chip does. Sources: efabless/caravel at the commit the layouts come from (RTL, constraints, the pll's own test program) and its `digital_locked_loop.txt`; `in_use.py --table` prints this list.

| `digital_pll_use`, 10 ns | Value | Known or guessed |
|---|---|---|
| `resetb`, `enable` | high; reset once, before the deck begins | known, RTL |
| `dco` | low: the loop closed | known to be a mode in use (the test program's); after power-up it is 1, with the ring off |
| `div` | 9 | known: the documentation's example, 10 MHz to 90 MHz |
| `ext_trim` | all ones but bit 12 | known: the register's default; the ring ignores it while `dco` is low |
| `osc` | 10 MHz, one rising edge in the middle | frequency known (the board's). That an edge falls into the 10 ns: guess, one window in five has one |
| start | the ring free, trim at its fastest, as just after a reset | guess: a locked loop would have trim bits set and a slower ring |

| `caravel_clocking_use`, 13.3 ns | Value | Known or guessed |
|---|---|---|
| `porb`, `resetb`, `ext_reset` | high, high, low; reset once, before | known, RTL |
| `ext_clk_sel` | low: the pll's clock in use | a known mode; after power-up it is high |
| `pll_clk`, `pll_clk90` | 150 MHz, a quarter apart, edges of 150 ps | known, constraint file; which of the two leads: guess |
| `sel`, `sel2` | 2: divide by two | known, the registers' defaults |
| `ext_clk` | 10 MHz, one rising edge in the middle | as `osc` |

Guessed for both: the length, and steps of at most 10 ps as in the old decks. Not sky130's: the transistors, as before. The ring still comes out at about 165 MHz (its nets change every 3 ns), where the sources give 90 to 214.

**What it changes** (`logs/rest-wakings.txt`):

| | Steps | Evaluations a transistor and step | Transistors switching in a step | Floor over today's evaluations |
|---|---|---|---|---|
| `digital_pll`, old | 164 | 1.04 | 13% | 0.12 |
| `digital_pll_use` | 1,013 | 0.61 | 5% | 0.09 |
| `caravel_clocking`, old | 164 | 0.76 | 9% | 0.12 |
| `caravel_clocking_use` | 1,397 | 0.48 | 4% | 0.08 |

In use, two and a half times fewer transistors switch, but the program evaluates only 1.6 to 1.7 times fewer: coupling alone is 56 and 58% of the evaluations, ripple 13 and 7%, a later iteration under one of Newton's tests 18 and 22%. A quiet chip hardly rests in our program.

**Against ngspice, one job, one machine** (`logs/rs-use.txt`; EPYC 7763, two cores, medians of three; ngspice 45.2 with KLU, its OpenMP build on two threads; A is `a-timed` of main 21c0fb6):

| | ngspice, 1 thread; 2 | A, 1 core | A, 2 cores | A on 2 over ngspice on 2 |
|---|---|---|---|---|
| `digital_pll_use` | 37.0 s; 30.6 | 3.32 s, **11.2x** | 1.89 s, **19.6x** | 16.2x |
| `caravel_clocking_use` | 45.6 s; 36.5 | 4.55 s, **10.0x** | 2.64 s, **17.3x** | 13.8x |
| `digital_pll`, old | 5.81 s; 4.86 | 0.69 s, 8.4x | 0.40 s, 14.7x | 12.3x |
| `caravel_clocking`, old | 5.31 s; 4.24 | 0.62 s, 8.5x | 0.36 s, 14.8x | 11.8x |

(The x of the two columns of A are over ngspice on one thread.) Same steps as ngspice, no rejection, iterations within 3%; added error at most 0.017 of the limit. The chip in use is a better case for A than the toggling one, by a fifth to a third.

### Several kept models a transistor: no

Asked: does a quiet transistor wake again and again between the same few points, so that two to four kept models would answer without a new evaluation? Counted by doing it (`models=` in `a-wires`): a transistor that wakes first tries its older models by the unchanged budget, each with its own weights. Share of the wakings answered:

| Models kept | `digital_pll_use` | `caravel_clocking_use` | `logic_10k` | `digital_pll` | `caravel_clocking` |
|---|---|---|---|---|---|
| 2 | 1.4% | 3.1% | 6.3% | 3.6% | 3.1% |
| 4 | 2.4% | 5.8% | 8.0% | 4.9% | 5.2% |
| 8 | 3.2% | 7.7% | 8.6% | 5.8% | 6.5% |

A third was asked for a line; none is written. The reason (`drift.py`): **they do not ripple, they drift.** Of the wakings by coupling and ripple on the use decks, 46 and 48% are of voltages that creep one way, some 3 mV in 40 steps, and 11 and 13% come back to where they were. After an edge a net's tail lasts for nanoseconds, and near 0 V the budget is a few uV wide. What would answer a drift is a better model along it (the change of the partials between the last two points, a second order at no evaluation), with a bound on what is then left; not tried.

### The test by blocks: not built, its bound is under the line

The line was a loop of 0.9 at most on `logic_10k` and `digital_pll_use`, same bits. In A's own program, alone on our machine (`logs/rest-pieces.txt`):

| Share of the loop | Test | Step bound | Publishing | Transistors in blocks with none awake |
|---|---|---|---|---|
| `logic_10k` | 4.9% | 5.9% | 3.3% | 83% |
| `digital_pll_use` | 3.5% | 4.3% | 2.7% | 61% |
| `caravel_clocking_use` | 3.4% | 4.5% | 2.9% | 68% |

(Blocks joined by channels; in an iteration.) A test that costs nothing wherever a whole block rests saves at most 4.1, 2.1 and 2.3% of the loop. The step bound and the publishing cannot be skipped with the same bits: a resting transistor's charges still move with its voltages, and the next step reads its currents. Even all three free on resting blocks would leave 0.88 on `logic_10k` and 0.94 on `digital_pll_use`. The combined batch's own test of eight at once has taken what was here.

### One structure for both factors: the parts cost the whole matrix's factor nothing

For `mx-whole` on several threads: may the parts and tops that `combined` cuts from the thinned device-free L serve a thinned L U of the matrix itself? `crossing.cpp`, on two matrices each of `@30` and `@100` of both layouts, the parts cut once at the plain deck's first length as in a run, 2, 8 and 16 parts: at most 2 of 35,000 entries join two parts, under 1e-5 of the diagonal, and GMRES takes the same 3 to 8 directions with them left out (device-free: 16 to 43). Cut instead at each matrix's own length up to 628 entries cross, some larger than the diagonal, and it still costs at most one direction. So the cut may be kept for the run.

## `mx-whole` on the tree, for several threads: the line (23 Dec, before its first run)

In `a-timed` (from `combined` 796c9f40), on its tree and in its team: a thinned L U of the matrix itself where steps are long, chosen, renewed and dropped as in `a-wires` (`whole=1 renew=25 many=12`). What decides is counted, never timed, at a meeting of all threads.

What the tree leaves out of the exact matrices was counted again for the new tree, with 2 and 16 parts, in minimum degree and in a METIS order, on two systems each of `@10`, `@30`, `@100` of both layouts, the tree cut at an early step of the plain deck: at most 8 of 34,908 entries, none over 4e-5 of its row's diagonal, and the same 3 to 9 directions with and without them.

Line, against `a-timed` as it is at 796c9f40:

1. The loops of the ten stretched decks summed are at most 0.70 of its, on one core and on two; no deck over 1.03 on either.
2. The plain decks, the two in use, `logic_10k`, `sram_10k`: at most 1.03, and the counts unchanged where no such factor is made.
3. With `factor=held` the waveform is the same to the bit on one thread, two and four.
4. Accuracy as for `a-wires`: by total error where the grid moves, at most today's plus 0.5% of ngspice's own; `digital_pll@100` cannot judge. On the ordinary cases no step moves, iterations within 1% (but for what the clock's choice moves), at most 1.1 times today's share of the limit or under 0.01.

Added after the first counting run, before any timing: on plain `digital_pll` the distance of 1% of the rows is 0.87 to 1.15 at its longest step, so ten such factors were made there to save 239 directions of 4,231, less than they cost. When a factor tires, what a solve cost on it, its making included, is now compared with the mean on the device-free one at that length, both in directions; if it is no less, that length keeps the device-free one from then on (`dropped`). `digital_pll`: one such factor instead of ten.

### First result (23 Dec), with the comparison of rows: time and bits hold; its accuracy is overtaken below

Times are of the whole loop, the program with `whole_matrix=1` over `a-timed` at 796c9f40, back to back in seven pairs on a runner (AMD EPYC 9V74, AVX2, the quartiles of a deck within 3%). Both keep the clock's choice between held and exact. ms are the least of seven.

| long steps | one core, ms | gain | two cores, ms | gain |
|---|---|---|---|---|
| `digital_pll@10` | 1963 to 1255 | 1.56 | 1368 to 737 | 1.86 |
| `digital_pll@30` | 4201 to 2297 | 1.86 | 3478 to 1340 | 2.59 |
| `digital_pll@100` | 11261 to 5747 | 1.96 | 9725 to 3345 | 2.91 |
| `digital_pll^10` | 2366 to 1858 | 1.28 | 1488 to 1088 | 1.38 |
| `digital_pll^100` | 11752 to 6398 | 1.84 | 10091 to 3719 | 2.71 |
| `caravel_clocking@10` | 1887 to 1275 | 1.47 | 1521 to 752 | 2.02 |
| `caravel_clocking@30` | 3904 to 2263 | 1.74 | 3287 to 1338 | 2.48 |
| `caravel_clocking@100` | 5726 to 3486 | 1.62 | 5136 to 2329 | 2.19 |
| `caravel_clocking^10` | 2081 to 1634 | 1.28 | 1508 to 956 | 1.58 |
| `caravel_clocking^100` | 7158 to 3895 | 1.84 | 6267 to 2289 | 2.72 |
| **sum** | **52300 to 30108** | **0.58 of it** | **43870 to 17894** | **0.41 of it** |

| other decks | one core, ms | two cores, ms |
|---|---|---|
| `digital_pll` (old) | 549.5 to 556.7 | 322.2 to 326.1 |
| `caravel_clocking` (old) | 487.0 to 489.8 | 280.3 to 280.1 |
| `digital_pll_use` | 2670 to 2693 | 1592 to 1598 |
| `caravel_clocking_use` | 3570 to 3602 | 2079 to 2087 |
| `logic_10k` | 275.8 to 275.8 | 163.5 to 163.6 |
| `sram_10k` | 489.1 to 495.4 | 253.9 to 254.4 |

1. **Time, long steps: met.** At most 0.70 was asked; no deck is over 0.79. At home (Xeon, one core, undisturbed): 0.64.
2. **Time, elsewhere: met.** At most 1.013 by the least time and 1.023 by the median, with the counts unchanged but on `digital_pll`, which tries one such factor and drops it. What is paid is the look at each solve, about 1% on the layouts. None of these decks gains.
3. **Bits: met.** The same hash of every point on one thread, two and four on twelve layout decks, and before the last change of `make` on `logic_10k` and `sram_10k` as well (`bits.py`). Across machines the bits differ, as they did: the vector width decides them.
4. **Accuracy: met as judged then, by one run a deck; `digital_pll@30` was not decided by that (below).** Total error on nine of the long decks is at most today's plus 0.006% of ngspice's own (`digital_pll@30`: 0.0348 V rms against 0.0353, ngspice 0.0344); `digital_pll@100` cannot judge, its reference still moves by 6% of that error. Rejections move on `digital_pll` at `@30`, `@100` and `^100`, where two exact solvers differ among themselves by as much. On 27 ordinary cases and 12 unseen ones, with `factor=held`, no step moves, no iteration, and the worst share of the limit is what it was (0.099; 0.017 on the large ones; 0.039 unseen).

Why two cores gain more: an exact factor of a layout hardly speeds up on two, sweeps and products do, and there are now at most 265 exact factors a run in place of up to 2,677.

**The factor's price.** On `digital_pll@10` making one took 5.7 million ticks at home against 4.1 to 4.4 in the one-thread form; without two sorts of its lists, whose order the tree already fixes, and with what is small dropped before the rest is sorted, it takes 4.6, with the same bits. I had expected 40 directions to be its price; `whole_price=40`, that with `renew=40`, and that with `many=16` were 3 to 5% slower in the sum, so 25 stays.

**What it does not say.** The ten decks are two layouts whose times were stretched; `renew`, `many` and the rule for dropping were chosen on them. On layouts as the chip uses them (`_use`) and on the plain ones the steps are short and it does nothing. No other real layout has been timed at long steps on the tree.

Files: `engine/held_linear.hpp` (`PartLU`, `prepare`, `make_whole`), `ideas/a-timed.cpp`; `tree_pairs.sh`, `bits.py`, `held_rows.py --tree`; logs `ws-*.txt`.

### Two decks that nobody tuned on: the line (23 Dec, before their first run)

`logic_10k@30` and `gpio_control_block@30`: neither was stretched before, and no setting was chosen on them. Settings frozen (`whole=1 renew=25 many=12`, 25 as the price). Against `a-timed` at 796c9f40 with the clock's choice, one core and two: neither deck over 1.03 of its loop. A gain is hoped for, not asked: `logic_10k` has few wires, and its exact factor is cheap. Accuracy as for the ten: total error at most today's plus 0.5% of ngspice's own, or added error where the grid stays. If either misses, `whole_matrix` goes back to an option.

### What each part is worth, and what the plain decks paid (23 Dec)

The form above lost up to 1.3% on decks that never gain. With the option off, or called and never comparing (`many=1000`), the time is the old one to 0.3%. The rest was the comparison of rows (1,276 times on `digital_pll_use`, 5.6 ms of 1,790) and one or two factors tried there (4.7 ms). `sram_10k` never compared: its 2% on one core came and went with the options on the command line, at equal counts.

Each part was then left out, held factor pinned, three pairs, twelve long decks: the ten and the two nobody tuned on. Loop against the full form:

| left out | one core | two cores | by deck |
|---|---|---|---|
| the comparison of rows ahead of the first sweep | 0.975 and 0.982 | 0.976 and 0.978 | 0.96 to 0.99: better without it on every deck |
| the renewal of a solve that slows down before 25 directions | 1.01 and 1.02 | 1.01 and 1.02 | up to 1.06 (`caravel_clocking@100`) |
| the team: that factor made and swept by one thread | 1.00 | 1.22 on six decks | 1.14 to 1.26 |
| twelve solves before the clock may choose the exact factor, three instead | 1.03 and 1.00 | 1.00 | 1.28 on `caravel_clocking@10` (one machine, one core), else 0.99 to 1.02 |

(Two runs of six decks each, on an Intel Xeon 6975P-C and an EPYC 7763. On two threads the Xeon gained only 1.13 over one, so its two were one core's (`lscpu -e` in the later run says so); the team's worth is from the EPYC alone.)

So the comparison is gone, and `many` with it: after one renewal the length has a factor, the next matrix gives another when it tires, and that is all. One meeting decides where two did. In `a-wires` the comparison had been worth it only against renewal without keeping the factor.

### For the core's held member (HF4, HF6 on `held-crew`)

It has the renewal after 25 directions, one such factor for a doubling of the step, the rule that it tires, and the return to the device-free one where that is as cheap. HF4 left the choice ahead of the first sweep out: right, it costs 2 to 3%. What it lacks, by worth:

1. **The team for that factor.** HF6 says it is serial, made and swept. On two cores that costs 1.22 of the loop at long steps, and more on more: every other part of a direction is shared. It fits the tree as it is. `PartLU::make` is one node's elimination, unsymmetric (Crout: column and row j together, from two lists), with what it owes the nodes above on both sides; `nodes.zig` has the same shape for the symmetric one. L goes to the rising sweep and U over its pivots to the falling one, in the same sets. Entries that would join two branches are left out: at most 8 of 34,908 in the exact matrices of both layouts at `@10`, `@30`, `@100`, none over 4e-5 of its diagonal, directions unchanged. A node whose branch failed fails, and the root's flag says so to all. Bits are the same on 1, 2 and 4 threads.
2. **A solve that slows down renews at once**: from the 12th direction, where the last six did not halve what is left. 1 to 2% of the loop, up to 6%. The member waits for 25.
3. **Patience before exact for good.** `settle` judges a length after 3 solves (`tried_enough`). A length that has just made its own factor has paid 25 directions and more in its first solve and earns them back over some six. Twelve solves there, three elsewhere. Worth nothing on eleven decks and 1.28 on one, where the wrong choice was kept for the run. The member's prices differ from my clock, so count it there first: which lengths turn exact with 3 and with 12.
4. **The mean of the device-free factor, by length.** The member compares a tired factor with `Held.mean` of a factor within `same`; a length that leaned has none, so it cannot go back. I keep the mean by length, leaning included. Not priced alone.

**No warning after all.** An earlier state of this section said that such a factor leaves 2% more error on `digital_pll@30`. It does not; the way of judging did ("Why does `mx-whole` have 2% more error", at the end). The member may renew by default as it does. Its own long-step decks should be judged by pairs at moved tolerances, not by single runs.

Making costs 4.3 million ticks on `digital_pll@10`, some 25 to 40 directions; two sorts of lists whose order the tree fixes were a fifth of it. A higher price than 25 was slower.

### `digital_pll@30` misses the line in one run: scatter or shift? (reading fixed before the run)

Judged anew, the form without the comparison has 0.03643 V rms of total error on `digital_pll@30`; today's has 0.03525, ngspice 0.03444. That is 3.4% of ngspice's own, where 0.5% is allowed. Its worst error is lower (1.394 V for 1.424). Rejections there differ from run to run of the same form on two machines (26 and 22), so one run of each cannot tell a shift from scatter.

So thirty runs of each with the held factor, today's (`whole_matrix=0`) and the new one, `share` from 0.8e-5 to 1.2e-5 in equal steps. Reading: the difference of the two means, in rms, with its standard error. **Miss** if it is over 0.5% of ngspice's own error by more than two standard errors; **met** if it is under 0.5% by as much, or under zero; **undecided** between, and then more runs. If today's form alone scatters by more than 0.5%, no single run on this deck judges anything, which is then said of the earlier passes as well.

**Thirty each: undecided.** Mean rms 0.03504 V today, 0.03563 new: 1.70% of ngspice's own more, standard error 0.63%, so 1.9 standard errors over the 0.5% allowed. Worst error 0.30% more, standard error 0.62%. Today's form alone scatters by 3.0% (0.0326 to 0.0366): **no single run on `digital_pll@30` judges anything**, and the passes of `mx-whole` there so far, in this report, were luck.

Second and last lot, fixed before it runs: 90 more of each at other values of `share` in the same span, judged with the first thirty by the same rule; what is then still undecided is reported as such, and no third lot follows. Beside them 60 of the new form at a tenth of `share`: if the solve's own error made the difference, it goes there.

**120 each: a miss.** Mean rms 0.03495 V today, 0.03565 new (ngspice 0.03444): 2.04% of ngspice's own more, standard error 0.29%, where 0.5% is allowed. Worst error 0.54% more, standard error 0.30%. A tenth of `share` does not take it away: 0.03599 on 60 runs, 0.97% above the new form at the usual stop (standard error 0.27%). So it is not the solves' own error; the more exact the solves, the larger the total error on this deck.

A guess to be tested, which explains the miss and does not undo it: today's form is nearer to the reference because its looser solves err to the good side here. Then today's form at a tenth of `share`, and the exact factor, must both stand near 0.0360. Sixty runs of each: today's with `share` from 0.8e-6 to 1.2e-6, the exact one with every tolerance times 0.999 to 1.001, as it reads no `share`. If either stands within two standard errors of today's 0.03495 instead, the guess is wrong and the fault is the new form's.

**The guess is wrong.** Today's form at a tenth of `share`: 0.03534 V. The exact factor: 0.03485, standard error 0.00027, so level with today's 0.03495 and not near 0.0360. By the reading fixed before, the 2% are the new form's own, on this deck, and their cause is not known. What was seen beside it, and acquits nothing: tolerances moved by 0.1% scatter the exact solver by 6.0% of ngspice's error there (sd 0.0021 V), three times the difference and more.

### Final result, without the comparison of rows (`whole_matrix=1`, at 3bfabbef): three points of the line met, accuracy missed (overturned at the end of this report)

| ten long decks, sum of the loops | before, ms | now, ms | ratio | worst deck |
|---|---|---|---|---|
| one core, EPYC 9V74 | 34106 | 23036 | 0.68 | 0.86 |
| two cores, EPYC 9V74 | 28239 | 13523 | 0.48 | 0.70 |
| one core, at home (Xeon 2.3 GHz) | 37935 | 23786 | 0.63 | 0.80 |

| never tuned on (Xeon 6975P-C) | one core | two threads of one core |
|---|---|---|
| `logic_10k@30` | 1.16 | 1.23 |
| `gpio_control_block@30` | 1.30 | 1.50 |

1. **Time, long steps: met** (0.70 asked). The first form's 0.58 and 0.41 came from another host of the same model, where the exact factor was dearer; within one host the present form is the quicker.
2. **Time, elsewhere: met, and nothing is paid any more.** `digital_pll` and `caravel_clocking`, old and in use, `logic_10k`, `sram_10k`: 0.99 to 1.00 on one core, and on two threads. Counts unchanged but on the two in use, which renew once or twice.
3. **Bits: met.** The same on 1, 2 and 4 threads on sixteen decks.
4. **Accuracy: missed on `digital_pll@30`**, 2.04% of ngspice's own rms error more over 120 runs each, 0.5% allowed. Seven long decks and the two untuned ones: at most 0.0002% more, by one run each, their grid unmoved. `digital_pll^100` moved its grid and has 0.28% less, by one run, which by the lesson above decides little; `digital_pll@100` cannot judge. 27 ordinary cases and 12 unseen: no step moves, iterations within 0.03%, the worst share of the limit as before.

**So it is in the program and off** (`whole_matrix=0`). Turning it on is worth 1.16 to 1.61 times on long steps on one core and 1.43 to 2.31 on two, and costs, on one deck of twelve, 2% of ngspice's own error. Whoever decides that should know that the limit was mine (0.5%), and that the campaign's own for added error is 1%.

**Next, if it is to be on:** find what differs on `digital_pll@30`. Not the last solve's stop (a tenth of it made it worse). Left: the solves that cannot be the step's last (`loose=1e-3`), whose error a factor of another kind leaves in other directions, and replay, which reads the iterate they leave. `loose=0` and replay off, sixty runs each, would tell.

**A lesson for the other decks.** Where a deck's grid moves, one run judges nothing below its scatter. `scatter.py` reads many.

## Why does `mx-whole` have 2% more error on `digital_pll@30`? (branch `whole-why`, 23 Dec; all of this before the first run)

**First, one run each, no statistics.** After every held solve the same system is solved exactly, for today's form and the new one, each on its own path (`probe=<file>`, one thread).

- (a) *The error left in the update, node by node*, in Newton's tolerances, on solves that end a step and on the others. By its design it is at most 1e-5 on the first and 1e-3 times the update's reach on the others. The stop sees not the residual but the correction the factor makes of it, so a factor that is wrong at a weakly held node may call a solve done that is not. **Guilty** if the new form's error on closing solves is over 1e-2 at some node and ten times today's; **cleared** if it is under 1e-3 on both; the others then rest on (b) and (c).
- (b) *Devices that would be woken otherwise* at the exact point than at the one found. **Guilty** if the new form has over twice today's a solve; **cleared** if they are as many, or none.

**Then sixty runs each on `digital_pll@30`,** `share` moved as before. A difference is new less today's under the same setting; *gone* if under 0.5% of ngspice's own rms error by two standard errors, *still there* if over it by as much, else undecided.

- (c) `loose=0`, both forms. Gone: the solves that cannot be the last are the cause, and the new form gets a tighter `loose`. Still there: they are not.
- (d) `replay=none`, both forms, and the exact one. Gone: replay carries it, and the budget is to be looked at. Still there: replay has no part in it.

**And the yardstick itself.** (e) The held forms were disturbed by `share`, the exact one by its tolerances times 0.999 to 1.001, and those scattered it by 6.0%, the others by 1.7 and 2.6. A path is chosen early and `share` may leave it: then the groups differ by the path each happened to take, not by a bias. Both forms with the tolerances moved instead, 600 runs each, for a standard error of some 0.35%. If the difference is over 0.5% by two standard errors, the bias is real whatever is moved. If it is under 0.5% by two, the 2.0% was the path, and I say so as a correction of the yardstick, not as a pass: whether the line counts as met is then the coordinator's to say. Anything between is undecided.

**`digital_pll^100`:** 120 runs of each form, `share` moved, by the rule of `@30`; and 240 of each with the tolerances moved.

**(a) and (b), read** (`looked.py`, Xeon, `digital_pll@30`, 1,175 and 1,161 solves; `caravel_clocking@30` shows the same).

| | today's | new |
|---|---|---|
| closing solves, largest error at a node, tolerances | 1.3e-3 | 6.3e-4 |
| others: median, 90%, largest | 0.024, 0.31, 36 | 0.014, 0.36, **562** |
| devices woken by the found point or the exact one alone | 146 in 74 solves | 299 in 56 solves |

(a) The solves that close a step are not the cause: the new form's are the better ones. But among the others the stop has been blind some ten times in a run: at step 151 it allowed 0.06 tolerances and left 562 (1.3 mV at that node, 14 mV at another). All these are on a whole factor made at an earlier state, nearly all at a step's first iteration. A node that a device held then and holds no longer is firm in the factor and loose in the matrix: the correction the stop looks at is small there and the error is not. The device-free factor errs to the other side. (b) By its reading guilty, 0.26 devices a solve against 0.12, if by two in ten thousand of all that wake.

So a sixth reading, before its runs: (f) `by_row=1`, the stop also looks at the residual over the row's own diagonal, which is at hand. Sixty runs with `share` moved, against today's 120. *Gone* or *still there* as above. Gone: this was the cause. Still there: a defect mended all the same, and the cause is elsewhere.

**`by_row=1`, counted once before its sixty:** it hardly mends the tail. `digital_pll@30`: 13 solves left over three thousandths of their reach with it and without, the largest 247 tolerances for 562; on `caravel_clocking@30` 7 for 9. Today's form with the same stop always on (`by_row=2`) has 8 to 15 such solves too, up to 510 tolerances. So the picture above is incomplete: the error stands on whole nets, strong wires inside and little that holds them, which no row's own residual shows; and both forms have it.

**(c) to (f), read** (rms total error on `digital_pll@30`, % of ngspice's own against today's 120 with `share` moved; `scatter.py`).

| | today's form | new form | reading |
|---|---|---|---|
| as judged, 120 each | 0 | +2.04 ± 0.29 | the miss |
| (c) `loose=0`, 60 each | +0.83 ± 0.47 | +1.73 ± 0.35 | new less today's 0.90 ± 0.5: undecided |
| (d) `replay=none`, 60 each | -0.05, one path in 60 runs | -0.05, the same path | **gone**: 217 steps, 26 rejections, as the exact solver, to the digit |
| (f) `by_row=1`, 60 | | +1.87 ± 0.36 | still there; the option is taken out again |

So the solves are innocent: without replay both forms walk the exact solver's own path. With it, a device near its budget wakes or does not by the last digits of the update, and from there the paths part. Moving `share` gives few paths (14 to 38 kinds in 60 to 120 runs), so the runs were not independent and the standard errors above are too small. Today's form with a *better* solve was 1.13% ± 0.31 above itself by that yardstick: it would have failed the line against itself.

(e) **The yardstick was at fault.** With the tolerances moved by up to 0.1% (75 to 96 kinds of path), exact 300 runs, today's 540, new 600: rms 0.03475, 0.03474, 0.03473 V. New less today's: -0.04% ± 0.33. By the reading fixed before, that is still *undecided*: 1.6 standard errors under 0.5%, not two. The runs of both forms were made at the same tolerances, though, and compared run by run the path falls out: **+0.03% ± 0.02**, the same steps and rejections in 494 pairs of 540. That way of reading was chosen after the numbers were seen, so it does not count yet.

**The rule from here, before new runs.** `paired.py`: both forms at the same moved tolerances, the mean difference of rms total error, its standard error from twenty blocks of neighbours. *Met* if under 0.5% of ngspice's own by two standard errors, *missed* if over by two, else undecided. On:

1. `digital_pll@30` at tolerances not used so far, 0.998 to 0.999 and 1.001 to 1.002, 300 pairs;
2. `digital_pll@100`, which could not judge so far, 0.999 to 1.001, 240 pairs;
3. `digital_pll^100`, run once so far, the same, 240 pairs.

All three must be met for the accuracy line to be. The 120 runs of `digital_pll^100` with `share` moved, promised above, are not made: that yardstick is void.

### Judged again by pairs: met on all three

New less today's, rms total error in % of ngspice's own, at the same moved tolerances; 0.5 allowed.

| deck | pairs | difference | with two standard errors | the same steps and rejections |
|---|---|---|---|---|
| `digital_pll@30`, tolerances not used before | 300 | -0.03 ± 0.06 | 0.09 | 266 |
| `digital_pll@100` | 240 | -0.10 ± 0.14 | 0.19 | 13 |
| `digital_pll^100` | 240 | -0.04 ± 0.05 | 0.06 | 75 |
| `digital_pll@30`, the tolerances that suggested the rule (does not count) | 600 | +0.03 ± 0.02 | 0.07 | 550 |

Worst error: -0.11 to -0.01%. Against the exact solver on `digital_pll@30`, 300 tolerances: today's form -0.08 ± 0.12, the new one -0.05 ± 0.12.

**So where did the 2% come from?** From replay and from how I sampled. Replay asks at each iterate which devices to wake; one that stands at its budget wakes or not by the last digits of the update, and the paths part. Which way they part is not better or worse for either solver, but moving `share` by 20% changes only last digits, so all runs stayed at one point of the tolerances, among few paths, and each form got its own handful. Moving the tolerances by 0.1% takes the runs over a hundred paths, the same ones for both forms.

**What stands and what falls.** The miss was called by the rule fixed for it, and the rule was bad: by it today's form failed against itself with a better solve. The deck `digital_pll@100` "cannot judge" by single runs; by pairs it can.

**Left as it is:** the stop is blind in some ten solves a run, of both forms, up to 560 tolerances, never on one that closes a step (at most 1.3e-3 there). Newton's next iteration mends it. The remedy tried did little; one that sums the residual over a net was not tried.

**A caution for every idea judged on a deck whose grid moves:** one run says nothing under about 6% of ngspice's error on `digital_pll@30`, and many runs at one tolerance say little more. `long_steps.py` with `scale=`, then `paired.py`.

