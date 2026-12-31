# More arithmetic in fewer rounds: where work waits, and what a wider method brings

28 December 2026, branch `research-parallel`, base 67e62320. Programs: `work/bin/main-230f9ee8/circuit-spice`, and
`work/bin/unlike-i` where it says so. On a shared machine: instructions and rounds are counted, times are rough.

**In short.** The first thing to build is **a run beside another run**: the steps of a `.step`, the runs of an `.mc` and the slopes of a search each
build their circuit anew, 24 to 65 times the work of one more point of a circuit that is kept. For a search that alone is 1.7 to 5 times less time
on 16 cores and 2.6 to 11 on one. A window of steps on 16 cores is dead at today's prices. A card pays for many runs of a large circuit, on an H100, not
on a consumer card.

**Where the code breaks the rule** that what is independent runs in parallel, loop by loop: [RULE.md](RULE.md).

## 1. The map: what waits for what

S: the op-amp of `research/sizing`, 8 transistors. M: 666 to 1,000 transistors. L: the extracted `digital_pll_use`, 4,343. "Bound" is all work over
(what stands in a row + the rest over the cores), against one core. *Measured* on this loaded machine, 16 threads; *est.* is arithmetic.
An evaluation takes 76 to 164 ns on a core, 17 ns of an RTX 3070 (double precision is its weak side), 1.1 ns of an H100; a meeting of cores 1 us, a
launch and a wait on a card 7 to 15 us ([cards](../../docs/research/08-gpu.md)).

| Analysis | What waits for what | Rounds in a row | Items a round, and what one costs | 8 and 16 cores | A card |
|---|---|---|---|---|---|
| `.op` | an iterate for the last one | 3 to 60 | transistors: 0.1 us each; behind them one factor and solve, 1 us (S), 20 (M) | S: 1, a round is one meeting long. M: 3.6 and 4.4 (est.) | no: a round is shorter than a launch |
| `.dc` of K points | a point for its start only | 2 to 3 a point in a piece, the pieces side by side (ST12) | points, 75 thousand instructions (S), 1.4 million (M) | pieces over cores | lanes; no path |
| `.ac`, `.noise` | nothing, after the operating point | 1 | frequencies: 31 thousand instructions each for S, nearly all of it fresh factors | S: 2.9 and 3.4 (est.), for the point before is a quarter | no: a thin complex factor is one chain a lane (ES-FREQ) |
| `.tran`, step by step | an iterate for the last, a step for the step before | steps x 2.4: 508 to 1,180 (M), 3,268 (L) | transistors awake, 0.14 ms a round at M | measured at the best of 4 to 16: 1.4 to 1.8 (M) | no (card-step) |
| `.tran`, 16 steps at once | a round for the last; one sweep of solves | 42 to 124 (M) | 16 steps x transistors; 2.6 to 3.4 times the work | bound 4.7 to 6 (M); measured **0.60 to 0.96 of the loop** | L: 326 rounds, 2,212 applications: H100 0.40 of four cores |
| `.pss`, `.hb` | Newton's rounds; shooting: every step of every period | all steps at once 851, 295, 3,152, nearly all of it the warm-up; `.hb` some 4 to 10 | samples x devices | est. 8 and 16 behind the warm-up | the best-shaped case; no path |
| `.step`, corners, `.mc` | nothing: the first run goes ahead to show its size | 1 | runs: 0.29 ms (S at rest), 0.9 (`.ac`), 13 (in time); 12 ms and 0.7 to 1.1 s (M) | S 5.3 and 5.9 to 9.5 at rest, 6.1 and 10.3 in time; M 4.1 and **4.6** at rest, 5.4 and 6.9 in time (measured) | L: each more run 53 ms on an H100 behind 363 that do not grow; 385 on an RTX 3070 |
| a search | a generation for the last | 9, 27, 9, 61 (section 3) | 4 (n + 1) runs, five of six or more for slopes | 8 to 14 of 16 while four ways live | the rounds alone; no path |
| `.sens` | nothing, after the point | 1 solve turned round | parameters | over cores | more right sides |
| a yield of 1 in 10,000 | the search for the failing point, run by run | some 20, then 1 | 4,000 runs (li-IS) | as `.mc` | as `.mc` |

## 2. Many runs of one circuit

Instructions a run (`logs/counts.txt`, one thread, tree 67e62320), and the floor: a point of a `.dc` in the same circuit, which builds nothing.

| Circuit | a run of `.mc` | the circuit kept | what the run spends it on |
|---|---|---|---|
| op-amp at rest | 1.78 M | 0.075 M | 33% cards, two thirds of that names looked up; 21% planning and tables; 17% the reader; 7% memory; 23% solving |
| op-amp, `.ac` of 161 points | 7.06 M | | 46% factors, 21% memory: frequencies take **fresh pivoted factors**, 31 thousand instructions each with the coil that opens the loop at rest, 19 without |
| op-amp in time, 1,013 steps | 97.6 M | | 63% transistors, one at a time, for a `delvto` makes each a card of its own |
| 666 transistors at rest | 89.6 M | 1.4 M | 43% cards, 20% planning and tables, 21% solving |
| 666 transistors in time | 5,750 M | | alike transistors: 607 M |

- **`.mc 10000` on 16 threads here**, from `logs/scale.txt`: the op-amp 0.3 s at rest, 0.8 in `.ac`, 13 in time; 666 transistors 27 s at rest, 15 to 17 minutes in time.
- **A run beside another**, est.: change the cards that differ (25 thousand instructions a transistor, its set-up by the C's formulas), start from the
  other's answer: 0.28 M for 1.78 at rest (S), 18 M for 90 (M). It also ends what stops M at 4.6 times on 16 cores: a run writes and reads 24 MB, a
  core has 4 of L3, and a run's own processor time grows from 12 ms alone to 34 beside 15 others.
- **In time, M is the mend of unlike transistors and nothing else**: with a card a lane it costs what alike ones cost, 9.5 times less. Lanes over
  runs add to it only where a circuit cannot fill a vector by itself: 16 alike op-amps in one deck take 0.34 of the instructions of 16 decks, 64
  take 0.14, because from 500 transistors on quiet ones are skipped.
- **Lanes need no clocks of their own.** 32 runs each of the op-amp and the tree (3 mV of mismatch), the tree with chips 30 mV and 10% apart, at two
  print steps, and a ring with a period of its own: the same time points to the last bit. A clocked latch: 193 or 194 points, at times of its own.
- **A card.** The matrix without its devices is one for all runs, and so are its held inverses, so more runs are more lanes of the window that is in
  the core: `args.card[instance]` becomes a card a lane. On `digital_pll_use` an H100 spends 363 of 416 ms on what does not grow: some 53 ms a further
  run, where 16 desk cores need 150 to 300: 3 to 6 times (est. from our record). An RTX 3070 needs some 385: it loses. For S it is pointless: 16
  cores are done in a second. Published: over 70 times one processor's program on memories of a few cells ([TinySPICE Plus](https://doi.org/10.1145/2966986.2967081)).
- **Built, 28 December** (KR14, KR15): the pattern kept, and a common start at the circuit that the runs spread about: 1.16 M a run at rest for 1.79 (op-amp), 52 M for 90 (666 transistors, the undrawn circuit's own 108 M apart). Which circuits may
  start so: `states.py`, `logs/states.txt`.
- A run made of the values that its draws reach against its deck read whole, over any decks with numbers drawn at random: `listed.py`, `listed.zig` (`run-listed`), `logs/listed.txt`.
- Two builds of the optimizer on the sizing problems and on 200 drawn beside them: `searches.py`. How far a search's slopes are from right: `search_slopes.py`, and whether that costs rounds:
  `search_rounds.py`. The table is in section 6.
- **Handed out as they finish** (section 5): 0.94, 0.93, 0.87 and 0.97 of the time, the same bytes. **Line missed** (0.90 on two of four asked).

## 3. Sizing by rounds

`table.txt` has every method. Medians of ten starts to within 1% of the best; time in runs, on 16 cores.

| | climb (built): rounds, runs, time | climb with free slopes | surface-16 then climb | surface-256 | CMA-ES, best of 16, 64, 256 | Bayesian, 16 or 64 |
|---|---|---|---|---|---|---|
| `miller5` | 9, 233, 19 | 89, **11** | 4, 64, **4** | 2, 512, 32 | 63.5, 1,016, 64 | 1 start of 10 |
| `miller12` | 27, 1,449, 111 | 253, **33** | 21.5, 312, **22**, 8 starts of 10 | 13.5, 3,456, 216 | 350, 5,608, 350 | none |
| `corners12` | 9, 2,565, 167 | 725, **47** | 9, 770, **49** | 4, 5,120, 320 | 102, 8,200, 512 | 6 of 10, 510 |
| `folded22`, under 1e-4 | 61, 5,697, 372 | 537, **72** | none | none | 2 starts of 10 | none |

**Corrected, 29 December 2026.** The ten starts of `climb` here are nearly one search: its first round is a fixed spread of 1 + 8n points and the start is one point more, so that from round 2 on they take two different ways at 22 sizes and over the corners. Its columns, and what
the lines below say of all its starts and of 9e-5 at 22 sizes, hold for that one spread. With a spread of its own for each start (`climb-s`) it arrives from 10, 5, 10 and 0 of ten: section 7.

**By the lines:**
1. *For 16 cores:* **missed.** `surface-16` and `joint-16` take 0.21, 0.20 to 0.41 and 0.29 of `climb`'s time on the first three, but from 7 and 8
   starts of ten on the second, and at 22 sizes they stop at 0.25 and 0.42 where `climb` goes on to 9e-5.
2. *For a card:* **met** by `surface-256`, with half the rounds or fewer on three problems, from every start. No card runs these analyses.
3. *Slopes that cost no run:* 0.30 and 0.28 of the time, 0.19 on `folded22` where 1e-4 counts as met (by the line's own 1e-6 nobody gets there, so
   on the third problem the line has no verdict). The way is `climb`'s own, so the answers are the same.
4. *A better answer:* **missed.** CMA-ES meets every goal of `folded22` from two starts of ten, `climb` stops at 9e-5; on no other problem is a
   heavier method better. `climb` came to the same end from all ten starts of every problem.

- **What a slope costs beside its point**, est. from the counts: 0.075 M at rest, 0.05 for the cards of two transistors, 0.1 for the three or four
  frequencies that the measures read: 3% of a run of 7.06 M. So 1.5 runs for a point with 22 slopes is dear, and no derivative of a model is wanted.
- **Measured, 28 December** (`slopes.py`, `logs/slopes.txt`; instructions, one thread): 1.19 runs with 5 slopes, 1.40 with 12, 1.67 with 22; one slope is 3.2% of a
  run of 7.3 M, 2.9% of one of 12.5 M. Of a slope's 0.24 M the two evaluations with their solves are 0.093, the noise's sources 0.044, a card
  set up again 0.060, the phasors and the adjoint 0.023. The expressions are not in it. At `climb`'s step, a thousandth, the worst of 195 slopes is
  4% off a whole run's, at a hundredth of that step 0.035% (`logs/slopes-1e-5.txt`): no tolerance of a run stands in it, so it may be short.
- **Trying four lengths of step at once** (`climb-t4`): 2 to 3 times the runs, no fewer rounds but on `miller5`, and on `miller12` a worse end nine
  times of ten.
- **What surprised us:** a model of each *measure* is worth far more than one of the score. Bayesian optimization, which sees the score alone, never
  comes near the valley; the same 16 runs a round, five measures seen, are there in four rounds.
- Next, not tried: the surface for the first ten rounds and then all four ways of `climb`, not one.

## 4. One transient, wider

- **The window on 16 cores: dead at today's prices.** Its work on one core is 1.7 (`ring_100`), 2.0, 2.3, 2.6 to 3.4 (M), 2.9 (L), 4.8 (`logic_10k`) times the loop's
  (`logs/window-work.txt`), for replay went into the loop. `kill_line.py` on this loaded machine: at W 16 it takes the loop's place on none of eight
  circuits, 0.60 to 1.02 of the loop at its best; at W 8 0.80 to 1.12 (`logs/window-loaded.txt`; load 19 to 22, so an indication). Alone
  (29 December, `logs/window-alone.txt`): 1.33 to 1.53 at 100 transistors, 0.52 to 0.86 at 1,000, one circuit of eight at the line of 1.5 for four. Final.
- **Stages in parallel** (Radau by its diagonal form, peer methods, PIRK; [van der Houwen and Sommeijer 1990](https://doi.org/10.1016/0377-0427(90)90200-J),
  [Schmitt and Weiner 2004](https://doi.org/10.1137/S0036142902411057)): closed by arithmetic. Such a method keeps the deck's longest step, 200 of them
  on `logic_1k` and 1,000 on L, and needs two rounds a step at least: 400 and 2,000, where the window has 124 and 326. The corners alone, 66 on
  `logic_1k`, are 132.
- **Parareal with a cheap coarse run:** two sweeps are 2 (1 + c) times the work and 2 c of it in a row. At c = 0.1 that is at most 3.1 on 16 cores, before
  any loss, and at an error of 1.2 mV, which is not equal error. The window had a bound of 4.7 to 9.6 and came to 1.
- **Domains with a coarse solve on a card** (`domains.py`): **not decided.** At most 1.57 times on `layout_rw` on an H100, whose 7.6 of 21.0 s go to
  inverses made on the host. The count ran on stand-in transistors and was void: 77 to 236 applications behind the whole inverse, where the core
  takes 7. It wants matrices from a run. Domains of 1,024 rows would read 627 MB an application for today's 82, so 256 is the size to ask for.
- **The other recorded reasons hold**: colouring saves a stamp that is 1.6% of a card's loop; block Jacobi without the wires took 2.3 times the waits
  on two layouts; independent sets and the tree's branches are in the factor since SO9 and stop at the four cores of one L3.

## 5. The lines, written before any run of `rounds.py`

**The question.** The search that is built (`climb`, NL42) was chosen for few runs. On P cores its time is the sum over its rounds of
`ceil(runs of the round / P)` runs; on a card with lanes for all it is its rounds. Does a method with more runs in fewer rounds end sooner?

**The problems** (`problems.py`): `miller5`, the op-amp of `research/sizing`, best 0.127948; `miller12`, the same with twelve sizes and every
transistor's room above saturation; `corners12`, that at five corners, 55 goals; `folded22`, a folded cascode with a second stage, 22 sizes.
Ten starts each: the deck's guess, nine drawn. **Reached** means a score within 1% of the least that any method found.

**The methods** (`methods.py`): `climb`, a port of `src/text/control/climb.zig` and `search.zig`, right only if it takes the program's 347 runs in 18
rounds on `miller5` to 0.127948; `climb-t4`, each way trying four lengths of step a round, each with its slopes; `surface-N`, a model of every
measure through all points so far (cubic radial functions and a plane), N points a round where models of it are least and around there; `cma-N`,
CMA-ES with N a generation; `bo-N`, Bayesian optimization of the score alone, N Thompson draws in a trust region.

1. **For 16 cores:** a method takes `climb`'s place if on three of the four problems the median time to reach is at most 0.67 of `climb`'s and it is
   reached from as many starts. A start that does not reach counts as the longest.
2. **For a card:** the same with at most half of `climb`'s rounds.
3. **Slopes that cost no run:** a point with all its slopes priced at 1.5 runs. Worth building if the time on 16 cores is at most 0.6 of `climb`'s on
   all three problems with twelve sizes and more.
4. **A better answer, not only a sooner one:** a heavier method finds it if it reaches from two starts of ten more than `climb`, on two problems.

**Added after `miller5` and `miller12` had run, before the two methods below did.** (a) A score of 0 has no 1%: *reached* is within 1% of the
least, or under 1e-6, where the program itself says that every goal is met. (b) On `miller12` the surface is far ahead for ten rounds and slow in
the last few per cent, where `climb` is quick. `joint-N` is the one correction allowed: the surface until two rounds together take under a fifth
off the score, then one way of `climb` from its best point, a point and its slopes a round, its bends begun from the model's. It is held to lines
1 to 4 as they stand. Priced with free slopes (`+`), a round of its way is 1.5 runs.

**Runs handed out as they finish** (`handed.diff`, 9 lines in `src/text/control/runs.zig`; the line written before its build). Today each worker of a
`.step`, an `.mc` or a generation of a search gets an equal, fixed part of the runs. The patch gives a worker the next run that nobody has. Paired
turns, A B B A, sixteen workers, on this machine as it is, loaded: so it asks what unequal cores cost, and not what a quiet machine of
equal ones would gain. **To be worth building:** the same bytes; the median time at most 0.90 of today's on two of four decks (8,001 op-amps at
rest, 4,001 in `.ac`, 321 in time, 65 of 666 transistors at rest); none over 1.02.

**Domains with a coarse solve in place of one held inverse, for a card** (`domains.py`; the line written before its run). An H100 spent 7.6 of 21.0 s
on `layout_rw` waiting for the host to make eleven inverses of the whole device-free matrix, and 11.4 on its own work. Dense inverses of small
domains could be made on the card, all at once. That pays while the applications stay under (21.0 - 1.9) / 11.4 = 1.65 times today's, if one costs
the same. **Worth a prototype on a card:** at most 1.5 times the whole inverse's applications on `digital_pll_use`, `caravel_clocking_use` and
`layout_rw`, with domains of at most 1,024 rows. Over it, closed for cards; for processors it was closed before (chapter 07: A1, N1 to N3).

## 6. How far a search's slopes are off (29 December 2026)

Points of rounds 1, 3, 6, 12, 24, 48 and the last, all four ways, of four op-amps with 5 sizes, four with 12 and three folded cascodes with 22; 14,385 slopes. The oracle is a
central difference over a ten-thousandth at tolerances a millionth as large and 200 frequencies a decade. An error is a share of the largest slope that the measure has at that point
by any size: 95 of 100 slopes are no further off than the first number, none than the second.

| Sizes | Measure | Whole | The step (a thousandth, to one side) | The operating point's tolerance | The crossing's straight line |
|---|---|---|---|---|---|
| 5 | bandwidth | 3.6%, 4.8% | 0.01%, 3.2% | 3e-11, 7e-11 | 3.7%, 4.8% |
| 5 | phase margin | 2.4%, 3.1% | 0.03%, 1.1% | 2e-11, 4e-11 | 2.5%, 3.1% |
| 5 | gain, noise, supply | 0.05%, 0.09% | the same | 2e-10, 5e-10 | none |
| 12 | bandwidth | 4.1%, 100% | 0.07%, 97% | 3e-11, 19% | 4.0%, 54% |
| 12 | phase margin | 4.7%, 100% | 0.09%, 97% | 4e-11, 19% | 4.1%, 49% |
| 12 | gain, noise, supply | 0.05%, 0.15% | the same | 1e-10, 1.5e-7 | none |
| 22 | bandwidth | 2.2%, 9.7% | 0.7%, 9.3% | 7e-6, 6.3% | 1.9%, 11% |
| 22 | phase margin | 3.9%, 69% | 1.3%, 40% | 2e-5, 4.9% | 2.5%, 35% |
| 22 | gain, noise, supply | 0.6%, 21% | the same | 4e-5, 6.2% | none |

What there is comes from the crossing: a straight line between two of twenty frequencies a decade, whose slope jumps where the crossing passes a frequency. The tolerance counts at 11 of
69 points of the folded cascode and nowhere else. **It costs a search nothing.** Rounds on the mean, 100 at the most:

| Sizes, problems | As it is | Without the tolerance's part | Without the line (200 a decade) |
|---|---|---|---|
| 5, 40 | 20.1 | 20.1 | 20.0 |
| 12, 83 | 45.8 | 46.7: fewer in 27, more in 38 | 47.0: fewer in 29, more in 42 |
| 22, 20 | 98.1 | 97.6: fewer in 2, more in 1 | 94.7: fewer in 4, more in 2 |

**What "still going" means, and what it costs.** With 22 sizes 18 of 20 searches had not stopped by themselves at round 100, the most that these decks allow (`itropt=100`). They are not at their goal and going on for nothing: they come within 1% of the score they end on at round
88 of 97 on the mean, and 7% of their runs lie behind that. The other sizes do go on: 25% of the runs with 12 sizes lie behind it, 50% with 5. These are the 143 drawn problems; the named one of section 7 is not among them.

| | 5 sizes, 40 | 12 sizes, 83 | 22 sizes, 20 |
|---|---|---|---|
| round where it is within 1% of its end, of all | 7.7 of 19 | 27 of 45 | 88 of 97 |
| `relout=1e-3`, the default (the default `itropt=20` is another matter: section 9), for the 1e-6 of these decks: runs, mean score | 0.84, the same | 0.84, 0.0786 for 0.0774; 11 end over 1% higher | 0.43, **1.12 for 0.42**; 18 end higher |
| `relout=1e-2` | 0.79, the same | 0.58, 0.098; 36 higher | 0.24, 1.49; 20 higher |

So the stop that the search has, a round that takes less than `relout` off the score, ends it sooner and in the wrong place: a round of little gain is followed by one of much. No line of code here. More rounds do help: with `itropt=200` the mean score is 0.316 for 0.416, with 400 0.296, and
by round 1,000 all twenty have stopped. The slopes stay as they are.

## 7. The four ways to size, side by side (29 December 2026)

`python3 rounds.py ways`: ten starts each, every one another search. **"Arrives" means a score within 1% of the least that any way found, or under 1e-4 where every goal can be met; it does not mean that the search stops there.** Medians of the starts that arrive, up to the round where they do.
The problems are those of `problems.py`, where every transistor's room above saturation is a goal too; the program's own decks (`searches.py`) have the five measures alone. A whole run costs 0.79, 0.75 and 1.31 ms with 5, 12 and 22 sizes, a slope 0.24, 0.24 and 0.82, on one core through
`timed.sh`. Sixteen cores are computed, a round's runs dealt out sixteen at a time; what they leave out is below.

| Problem | Way | Arrives | Rounds | Runs | ms, one core | ms, sixteen | Where the others end |
|---|---|---|---|---|---|---|---|
| 5 sizes | climb (built) | 10 of 10 | 9 | 233 | 96 | 12.5 | |
| | surface, 16 a round | 10 of 10 | 4 | 64 | **51** | **3.2** | |
| | CMA-ES, 16 | 10 of 10 | 63.5 | 1,016 | 803 | 50 | |
| | Bayesian, 16 | 1 of 10 | 54 | 864 | 683 | 43 | 2 to 34% over the least |
| 12 sizes | climb | 5 of 10 | 33 | 1,761 | 537 | 52 | 1.6 to 14% over |
| | surface | 7 of 10 | 41 | 666 | **500** | **31.5** | 1.4 to 4% over |
| | CMA-ES | **9 of 10** | 347 | 5,552 | 4,164 | 260 | 1.4% over |
| | Bayesian | none | | | | | 2.5 to 10 times the least |
| 12 sizes, five corners | climb | 10 of 10 | 10.5 | 2,955 | 1,053 | 72 | |
| | surface | 10 of 10 | 8 | 690 | **518** | **33** | |
| | CMA-ES | 10 of 10 | 97.5 | 7,800 | 5,850 | 366 | |
| | Bayesian | none | | | | | 1e-4 to 0.11 |
| 22 sizes | climb | none | | 7,509 at round 100 | 6,401 | | 0.0007 to 0.31, the middle 0.014 |
| | surface | none | | | | | 0.034 to 0.79 |
| | CMA-ES | none | | 6,400 at round 400 | 8,384 | | 0.0006 to 0.11, the middle 0.011 |
| | Bayesian | none | | | | | 0.065 to 0.85 |

The surface's and the Bayesian way's starts differed already on 28 December, by their guess and their draws, and so did CMA-ES's; only the climb was run anew.

**No way arrives from every start, and none at all with 22 sizes.** (On the program's own five goals, at equal runs and from twenty starts, CMA-ES is the better one with 22: section 8.) There the climb and CMA-ES end alike, the climb in three quarters of the time; the surface is far behind. With 5 sizes and over the corners the surface is twice as fast on one core and as sure. With 12 it arrives more often than
the climb and as fast on one core, and CMA-ES most often of all, for eight times the time. The program itself, on the named goals of the folded cascode without the rooms, ends under 1e-4 in none of twenty: from ten guesses at 0.25 eight times, and between 0.0013 and 0.53 with the ends of
its ranges moved by up to 5%. An earlier table here had the climb arrive from all forty starts; they were four searches, one a problem.

**Where the time goes on sixteen threads** (a search of the program from its first deck; clocks in a throwaway build, the least of seven, on a machine that others used too, load 5; milliseconds):

| | 5 sizes | 12 sizes | 22 sizes | 22 sizes with KR20 |
|---|---|---|---|---|
| all runs, at one core's price, shared evenly | 8 | 37 | 285 | 285 |
| a round's runs do not divide by sixteen | 13 | 28 | 125 | 125 |
| runs slower beside others (1.34 times with 22 sizes), and parts of unequal length | 7 | 35 | **535** | 187 |
| the ways work out their next points | 1 | 22 | **265** | 170 |
| one core about the runs, waking, waiting | 4 | 6 | 18 | 11 |
| reading, the last run, writing | 6 | 5 | 6 | 6 |
| the whole | 38 | 133 | 1,234 | 785 |

With 22 sizes some 140 of the 535 are runs that are slower, memory and clock together; the rest was waiting for the worker with the longest part. That is row 11 of `RULE.md`, now built (KR20), with the ways' own work beside it. What row 15 would mend is the second line: more searches fill the rounds.

## 8. The climb against CMA-ES, and several climbs against one (29 December 2026)

**The line, written before any run of `equal.py`.** Two problems of the program's own decks, 12 and 22 sizes, their named goals, the same ranges for all; twenty starts, each with a guess of its own, a spread of its own for the climb and draws of its own for CMA-ES. The same number of runs for each way: 2,000 with
12 sizes and 8,000 with 22, about what a climb takes there today; twice that is told beside it and decides nothing. The score that counts is within 1% of the least that anyone finds with 12 sizes, and 0.01 with 22, where every goal can be met; under 1e-4 is told too.
- *A way is better* on a problem where at least five more of its twenty starts come under that score **and** its middle end is at most 0.8 of the other's. All else is no difference.
- *Another way is recommended* with 22 sizes if it is better there, and for all sizes only if it is also not the worse one with 12.
- *Several climbs* (two or four that share the runs, or a new one whenever one has stopped) are held to the same line against one climb; where they and CMA-ES both pass, the one with fewer lines of code goes first.

**Came** (`equal.tsv.xz`, main with KR19 and KR20; the climb by a throwaway build that moves its spread, `equal.diff`). A climb's own score and the one CMA-ES is told agree to 3e-5 at all forty ends.

| | runs | starts under the score that counts | under 1e-4 | middle end | best quarter under | ms, sixteen cores |
|---|---|---|---|---|---|---|
| **12 sizes** (within 1% of 0.02219): one climb | 2,000 | **11 of 20** | | **0.0223** | 0.0222 | 63 |
| CMA-ES, 16 a round | 2,000 | 0 of 20 | | 0.0372 | 0.0321 | 94 |
| two climbs of 1,000; four of 500 | 2,000 | 10%; 0% | | 0.031; 0.154 | | 60; 62 |
| a new climb when one has stopped | 2,000 | 56% | | 0.0223 | 0.0222 | 70 |
| **22 sizes** (0.01): one climb | 8,000 | 0 of 20 | 0 | 0.180 | 0.051 | 571 |
| CMA-ES, 16 a round | 8,000 | **6 of 20** | 2 | **0.0134** | 0.0089 | 655 |
| two climbs of 4,000; four of 2,000 | 8,000 | 0%; 0% | 0% | 0.26; 0.54 | | 584; 581 |
| a new climb when one has stopped | 8,000 | 0% | 0% | 0.184 | 0.051 | 627 |
| *Twice the runs, which decide nothing:* 12 sizes, one climb; CMA-ES; a new climb | 4,000 | 12 of 20; 1 of 20; 82% | | 0.0223; 0.0232; 0.0222 | | 67; 188; 140 |
| 22 sizes, one climb; CMA-ES; a new climb | 16,000 | 3 of 20; 20 of 20; 17% | 0; 5; 0% | 0.096; 0.0034; 0.038 | | 796; 1,310; 1,246 |

Several climbs are drawn from the twenty, 4,000 times, so their shares are in per cent. The time is computed: a round's runs dealt out sixteen at a time, so rounds times one run for CMA-ES, and for a climb a run and then as many slopes as follow each other. On one core a slope costs less than a run: in
the 6.8 s of the climb's 8,000 runs CMA-ES has 5,200, and its middle end is 0.037 for 0.180, with 3 of 20 under 0.01 for none.

**By the line:** with 22 sizes CMA-ES is better, by six starts and thirteen times in the middle; with 12 the climb is, by eleven starts and 1.7 times. Several climbs that share the runs are worse on both, for each is cut off before it comes anywhere; a new one after a stop changes nothing at these runs.
**What it does not say.** It is one circuit a size, and nothing between 12 and 22 was asked. And it hangs on the goals: in section 7, with each transistor's room above saturation as a goal too, thirteen more, the climb and CMA-ES end alike on this same folded cascode, 0.014 and 0.011 in the middle.

## 9. The default end, and several spreads against one long climb (29 December 2026)

`search_ends.py`, the program with `equal.diff`, by counts: the drawn problems of section 6 with the named one of each size, 41, 84 and 21. A score is the program's own.

**What a user gets who sets nothing** is not `relout=1e-3` alone but `itropt=20` with it, and it is the 20 rounds that end the search. Runs and mean score; in brackets how many end over 1% higher than with the first line:

| `itropt`, `relin`, `relout` | 5 sizes | 12 sizes | 22 sizes |
|---|---|---|---|
| 100, 1e-5, 1e-6 | 406, 0.2630 | 1,955, 0.0767 | 6,822, 0.408 |
| **20, 1e-3, 1e-3: nothing set** | 339, 0.2630 (0) | 991, 0.1092 (58) | 1,616, **1.594** (21) |
| 20, 1e-3, 1e-6: a smaller `relout` alone | 376, 0.2630 (0) | 1,002, 0.1092 (58) | 1,713, 1.527 (21) |
| 20, 1e-3, 1e-3, two rounds of little gain in a row | 363, 0.2630 (0) | 1,001, 0.1092 (58) | 1,695, 1.527 (21) |
| 100, 1e-3, 1e-3: more rounds alone | 339, 0.2630 (0) | 1,623, 0.0779 (11) | 2,927, 1.094 (19) |
| 100, 1e-3, 1e-3, two in a row; three | 365; 382, 0.2630 (0) | 1,783; 1,817, 0.0768 (3; 2) | 4,189; 4,505, 0.910; 0.693 (13; 12) |
| 100, 1e-3, 1e-4 | 356, 0.2630 (0) | 1,824, 0.0767 (1) | 4,802, 0.477 (11) |
| 400, 1e-3, 1e-4 | 356, 0.2630 (0) | 1,824, 0.0767 (1) | 5,113, 0.449 (11) |
| **400, 1e-4, 1e-4** | 358, 0.2630 (0) | 1,834, 0.0767 (1) | 5,663, **0.418** (7; 6 end lower) |
| 400, 1e-3, 1e-6 | 382, 0.2630 (0) | 1,882, 0.0767 (0) | 6,001, 0.408 (8; 5 end lower) |

One number does not mend it, and the condition is worth less than the number: a way may gain little for three rounds and then much. `itropt=400 relin=1e-4 relout=1e-4` ends where the tight words end, for 1.06, 1.85 and 3.5 times the runs of today's default. A deck that names its words keeps them. The defaults are HSPICE's.

**Several spreads,** the named problem and the first twenty drawn, four climbs of at most 100 rounds against one of at most 400:

| | 12 sizes: runs, middle, mean, worst | 22 sizes |
|---|---|---|
| one climb, 400 rounds | 2,180, 0.0222, 0.0655, 0.201 | 9,792, 0.173, 0.294, 1.01 |
| four of 100 rounds | 7,827, 0.0222, 0.0648, 0.201 | 26,880, 0.130, 0.162, 0.62 |
| the four with the runs of the one | 2,180, 0.163, 0.231, 0.643 | 9,792, 0.514, 0.494, 1.01 |
| two with the runs of the one | 2,180, 0.066, 0.119, 0.643 | 9,792, 0.325, 0.427, 1.28 |

The one stops by itself long before its 400 rounds, so that four of 100 cost 3.6 and 2.7 times its runs. At equal runs they are worse with both sizes. Only who has time left after the one has stopped gains from more spreads, and only with 22 sizes.

**Recommended, for the owner to decide; nothing of it is built:**
1. *The default end:* `itropt=400 relin=1e-4 relout=1e-4` in place of 20, 1e-3, 1e-3. Three numbers in `src/text/control/search.zig`, two lines of the guide, and any test that leans on the old ones. It leaves HSPICE's habit on purpose; decks that name their words keep them.
2. *Several starts:* no. At equal runs they are worse with 12 and with 22 sizes.
3. *The surface up to 12 sizes:* no. On one core it saves 45 ms of 96 with 5 sizes and 37 of 537 with 12 (section 7), little for some 200 lines and a second method.
4. *CMA-ES for some twenty sizes:* only as a method that the deck names (`method=`), with a limit of its own, and only after two more circuits with 15 to 25 sizes: section 8 has one circuit a size, and with more goals on it the two ways end alike. Some 150 lines, a guess.
