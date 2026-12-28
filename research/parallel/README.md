# More arithmetic in fewer rounds: where work waits, and what a wider method brings

28 December 2026, branch `research-parallel`, base 67e62320. Programs: `work/bin/main-230f9ee8/circuit-spice`, and
`work/bin/unlike-i` where it says so. On a shared machine: instructions and rounds are counted, times are rough.

**In short.** The first thing to build is **a run beside another run**: the steps of a `.step`, the runs of an `.mc` and the slopes of a search each
build their circuit anew, 24 to 65 times the work of one more point of a circuit that is kept. For a search that alone is 1.7 to 5 times less time
on 16 cores and 2.6 to 11 on one. A window of steps on 16 cores is dead at today's prices. A card pays for many runs of a large circuit, on an H100, not
on a consumer card.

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
- **Handed out as they finish** (section 5): 0.94, 0.93, 0.87 and 0.97 of the time, the same bytes. **Line missed** (0.90 on two of four asked).

## 3. Sizing by rounds

`table.txt` has every method. Medians of ten starts to within 1% of the best; time in runs, on 16 cores.

| | climb (built): rounds, runs, time | climb with free slopes | surface-16 then climb | surface-256 | CMA-ES, best of 16, 64, 256 | Bayesian, 16 or 64 |
|---|---|---|---|---|---|---|
| `miller5` | 9, 233, 19 | 89, **11** | 4, 64, **4** | 2, 512, 32 | 63.5, 1,016, 64 | 1 start of 10 |
| `miller12` | 27, 1,449, 111 | 253, **33** | 21.5, 312, **22**, 8 starts of 10 | 13.5, 3,456, 216 | 350, 5,608, 350 | none |
| `corners12` | 9, 2,565, 167 | 725, **47** | 9, 770, **49** | 4, 5,120, 320 | 102, 8,200, 512 | 6 of 10, 510 |
| `folded22`, under 1e-4 | 61, 5,697, 372 | 537, **72** | none | none | 2 starts of 10 | none |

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
- **Trying four lengths of step at once** (`climb-t4`): 2 to 3 times the runs, no fewer rounds but on `miller5`, and on `miller12` a worse end nine
  times of ten.
- **What surprised us:** a model of each *measure* is worth far more than one of the score. Bayesian optimization, which sees the score alone, never
  comes near the valley; the same 16 runs a round, five measures seen, are there in four rounds.
- Next, not tried: the surface for the first ten rounds and then all four ways of `climb`, not one.

## 4. One transient, wider

- **The window on 16 cores: dead at today's prices.** Its work on one core is 1.7 (`ring_100`), 2.0, 2.3, 2.6 to 3.4 (M), 2.9 (L), 4.8 (`logic_10k`) times the loop's
  (`logs/window-work.txt`), for replay went into the loop. `kill_line.py` on this loaded machine: at W 16 it takes the loop's place on none of eight
  circuits, 0.60 to 1.02 of the loop at its best; at W 8 0.80 to 1.12 (`logs/window-loaded.txt`; load 19 to 22, so an indication). A quiet run,
  `timed.sh all`, 30 seconds, no rented machine, would make it final; `real_cores.sh` need not be run for it.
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

## 6. Where the code breaks the rule today

The owner, 28 December 2026: what is independent runs in parallel, in lanes, then on cores, then on a card; a serial loop over independent items
needs its reason and its number. Found by reading `src/` at 67e62320 and by `alone.py`, which asks what the first of eight threads does alone
(`logs/serial-alone.txt`, `logs/serial-wall.txt`; the program is `unlike-q`, which has UC1, KR13; a loaded machine).

**On eight threads these take as long as on one:** `.pac`, `.pnoise`, `.pss`, `.hb`, `.noise`; `.dc temp` and a deck of several analyses gain a fifth at most.

Gains are bounds, 4, 8 and 16 cores over today's time on eight threads: the serial rest plus the fullest worker's items, no loss for memory or meetings.
"Lines" are guesses. The bytes stay in every row, for no item reads another; where that wants care it is said. Sorted by gain at 8 cores over lines.

| | Loop | Items, and what one costs | Runs on now | Should run on | Gain at 4, 8, 16 | Lines |
|---|---|---|---|---|---|---|
| 1 | `.pss`: a sensitivity column a step, `flow.zig:444` | as many as unknowns (447), 92% of 2.3 s | one core, one right side a solve | lanes of 8 right sides on the step's factor, then cores | `pss_1000` 3.2, 5.2, 7.3; `pss_100` 2.0, 2.4, 2.7 | 30 |
| 2 | `.dc` over `temp` or a resistor, a pass a point, and the outer values of a nested one, `runs.zig:225` | points (166); 1.2 ms (666 transistors), 0.2 (8) | one after the other | cores, as the steps go | `dc_temp` 2.9, 5.2, 8.4 | 40 |
| 3 | `.hb`: transforms and `D q` of each unknown, `balance.zig:371`, `spectral.zig:106,130`, `samples.zig:27` | unknowns (447), three quarters of the run | one core, the transforms without lanes | lanes (`research-balance` has the patch), then cores | `hb_1000` 2.3, 2.9, 3.4 | 25 |
| 4 | `.trannoise`: the instants, `tnoise.zig:112` | 20; 0.08 to 1.6 s each, the later the longer | one after the other, each on small loops over cores: 8.0 s for 19.8 on one, and 9.8 s of the system's | cores, the latest first | `noise_in_time` 1.7, 3.3, 4.2 | 35 |
| 5 | `.pac`, `.pnoise`, `.hbac`, `.hbnoise`: the frequencies, `pac.zig:122`, `pnoise.zig:153`, and the six trial solves of `settle.zig:114` | 41; 0.60 s (1,000 devices), 0.06 (100) | one core | cores, a stretch of frequencies each | 26.4 s of `pac_1000`: 3.2, 5.0, 7.6 | 70 |
| 6 | the first run of a `.step`, `.mc` or set of corners goes alone, `runs.zig:77` | runs | one, then the rest | cores, with the others: since KR13 its circuit is built before | as many values as cores: 2.0; 100 runs 1.04, 1.08, 1.14 (rounds) | 25 |
| 7 | several analyses of one deck, `sched/run.zig:113` | analyses (4) | one after the other while they are fewer than the threads | cores, each a part of them | `several` 2.2 from 4 cores on, where the longest is 0.4 of all | 40 |
| 8 | frequencies of `.noise`, `.sp` with noise, `.sens`, the harmonics' factors: 64 lanes are one piece, `groups.zig:23` | 26 to 101 frequencies; 1.7 ms each at 100,000 devices | one core under 65 | lanes on cores, by `.ac`'s driver of segments (`ac.zig:186`), which has the filling in it | `sp_100000` 1.15, 1.18, 1.19; `noise_100000` 1.12, 1.15, 1.16 | 10, or fewer than today |
| 9 | `.pz`: poles, then zeros, `pz.zig:198` | 2; 3.5 ms (1,000 nodes) | one core | two cores | 1.6 | 35 |
| 10 | the numbers of a text file, `csv.zig:28` and its like | 18 to 45 ns a number; `noise_100000` 14.7 million, 513 ms; a transient with every node 5% | one core | cores, by rows into buffers written in order | `noise_100000` 1.3, 1.35, 1.4 | 40, in `src/output`, a frozen copy: the owner's word |
| 11 | runs in equal parts, `runs.zig:125` | runs | cores, parts fixed before | cores, the next run to who is free | measured 1.03 to 1.15 on 16 | 10, written |
| 12 | `.noise`: the sum over the sources, `noise.zig:207` | frequencies x sources, 4 to 18 ns | one core | cores by frequency, the running integral after | `noise_100000` 1.13, 1.16, 1.17 | 30 |
| 13 | cards prepared before the pool is there, `spice.zig:151` | cards; 4 us | the reader's one worker under 2 MB of deck | cores, from some 1,000 cards | 10,444 unlike transistors 1.04 of 0.84 s | 8 |
| 14 | the factor's structure, `symbolic.zig:533` | branches of the elimination tree; 1 us a row | one core; the order beside the tables on two | cores, by branch, joined in the old order | at rest `mesh` 1.55, 1.7, 1.8, a grid of 100,000 1.3, 1.35, 1.4; a long transient nothing | 150 |
| 15 | the searches of a `.step`, `search.zig:208` | steps | one after the other | cores, all their generations in one | four searches 1.04, 1.08, 1.43 (rounds) | 70 |
| 16 | a held factor's filling, branches, own factor and slices, `passive.zig:74`, `branches.zig:40`, `shelf.zig:210`, `slices.zig:171` | rows (153,020); 0.79 of 13.0 s in all | one core, beside loops that are shared | cores, by the parts of the tree that is there | `layout2n` 1.03, 1.06, 1.09 | 130; a row's sums must keep their order |

`.sens` by an element's value (`sens.zig:229`) comes after `sens-rows` of `research/small`, which leaves some 13 us an item at 10,000 resistors: then
ten lines, 8 times on 8 cores. `.ac` with several sources and `.sp` with several ports factor one matrix once a source (`ac.zig:111`): one factor and
as many right sides is work saved, not work shared, 1.2 times with four ports on one core. The reader has no `.alter`.

**What to know before building.** (a) Lanes first, then cores: rows 1, 3 and 5 stand on the same transforms and solves. (b) `research-balance` makes rows 1 and 5
smaller by better methods: shooting without a matrix from 300 unknowns up, one space of directions for all frequencies. The second makes the
frequencies wait for each other; a stretch of them a worker, each with a space of its own, keeps both. (c) Row 5 takes some 90 MB a worker with 1,000 devices.
(d) Threads that are given and not used are not free: `.dc temp` burns 0.60 s of processor on eight for 0.20 on one, for a helper looks for work a
millisecond before it sleeps. (e) A run beside another (section 2) comes before row 11.

**Too small to hand out, or not independent** (a meeting is 1 us with helpers awake, 0.5 to 1 ms before they have begun):

| Loop | Its number |
|---|---|
| sources at a time, stamping them, the clocks of a step | some 10 ns a source, a handful of sources |
| `.meas` cards | one look over the points each, 1 to 5 us |
| `.four` | 10 harmonics over a period's points, 0.2 ms an output (est.) |
| the Monte Carlo's table, the search's next points | under 1 us a run of 290; 25 us a generation |
| names of a noise's sources | 70 ns each, 3 ms for 41,000 |
| ranking a deck's names, putting elements, their variation | 25, 7 and 5 ns a line: 19 ms of 412,641 lines, whose run takes a minute |
| supplies, the graph of waves, places in the pattern | 20 to 45 ns a device, 2 to 4 ms at 100,000; the first two are walks that wait for themselves |
| gains of controlled sources in `.sens` | one element's evaluation each, under 1 us |
| minimum degree | each pivot waits for the last: 381 ms at 153,020 nodes, beside the tables on a second core already |
| the first points of a sweep's pieces, `dc.zig` `walk` | each starts from the one before, on purpose (ST13) |
| steps, iterates, directions of a Krylov space | wait for the last one: sections 1 and 4 |

**First:** 1 to 5, the periodic analyses and the sweeps by passes. They are what a user waits for in seconds to minutes with eight cores idle, some 200 lines
in all, and none touches the transient. Then 6 and 7, which halve the commonest decks of corners and of several analyses.

## 5. The lines, written before any run of `rounds.py`

**The question.** The search that is built (`climb`, NL42) was chosen for few runs. On P cores its time is the sum over its rounds of
`ceil(runs of the round / P)` runs; on a card with lanes for all it is its rounds. Does a method with more runs in fewer rounds end sooner?

**The problems** (`problems.py`): `miller5`, the op-amp of `research/sizing`, best 0.127948; `miller12`, the same with twelve sizes and every
transistor's room above saturation; `corners12`, that at five corners, 55 goals; `folded22`, a folded cascode with a second stage, 22 sizes.
Ten starts each: the deck's guess, nine drawn. **Reached** means a score within 1% of the least that any method found.

**The methods** (`methods.py`): `climb`, a port of `src/frontend/climb.zig` and `search.zig`, right only if it takes the program's 347 runs in 18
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

**Runs handed out as they finish** (`handed.diff`, 9 lines in `src/frontend/runs.zig`; the line written before its build). Today each worker of a
`.step`, an `.mc` or a generation of a search gets an equal, fixed part of the runs. The patch gives a worker the next run that nobody has. Paired
turns, A B B A, sixteen workers, on this machine as it is, loaded: so it asks what unequal cores cost, and not what a quiet machine of
equal ones would gain. **To be worth building:** the same bytes; the median time at most 0.90 of today's on two of four decks (8,001 op-amps at
rest, 4,001 in `.ac`, 321 in time, 65 of 666 transistors at rest); none over 1.02.

**Domains with a coarse solve in place of one held inverse, for a card** (`domains.py`; the line written before its run). An H100 spent 7.6 of 21.0 s
on `layout_rw` waiting for the host to make eleven inverses of the whole device-free matrix, and 11.4 on its own work. Dense inverses of small
domains could be made on the card, all at once. That pays while the applications stay under (21.0 - 1.9) / 11.4 = 1.65 times today's, if one costs
the same. **Worth a prototype on a card:** at most 1.5 times the whole inverse's applications on `digital_pll_use`, `caravel_clocking_use` and
`layout_rw`, with domains of at most 1,024 rows. Over it, closed for cards; for processors it was closed before (chapter 07: A1, N1 to N3).
