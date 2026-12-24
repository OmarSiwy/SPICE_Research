# ESpice's solvers against ours

ESpice `main` 9578555 and `development` a5364cd7, our core at 2db1854a, KLU from ngspice 45.2's sources. One Newton system
in some twenty to ninety of each deck's transient, dumped from our core (`dump.patch`: the matrix our own factor reads, supplies taken
out), read by three programs that measure alike (`ours.zig`, `theirs.zig`, `klu.c`; `build.sh`).

## Lines, before the runs

1. A piece of ESpice is ported where its refactor and solve together take at most 0.95 of ours on a deck that our core solves by the
   piece it would replace, or where it takes no longer and is shorter; then judged on whole runs with `ab.py`.
2. Recycling in the held solve goes on to the clock if, for some number kept, directions swept plus `p` times directions given are at
   most 0.9 of today's directions on both `digital_pll` and `caravel_clocking`; `p` is the share of a direction that is not its sweeps,
   from the present core's own clock on this machine.
3. (Added after the parallel table, before any code.) ESpice's subtree refactor is ported to our tile replay if, in at most 100 lines
   of `src/` without tests, whole runs of `sram_10k` take at most 0.92 of the time at 4 workers and 0.95 at 2, with the same bytes at
   1, 2, 4, 8 and 16 workers, and no deck takes over 1.01 at any of them.

## What came out (23 December 2026, Ryzen 9 3950X)

ESpice's code beat ours in five places. A lone circuit's loops read their slices anew after every store: mended (and beside it a masked store in
our tiles, which AVX2 runs in microcode). Our solve by supernodes was slower than the plain one it had gone back to: deleted. An exact factor
on several cores: built, in another form. Its **first pivoted factor is 2 to 3.5 times faster than ours** and stays so: no run we have makes one.
Its dense LU is 2 to 4 times faster, and stays so where almost nothing uses ours. [Every idea of its solvers](#every-idea), won or lost, has its row, its reason and what would reopen it in `docs/research/`.

*Corrected on the same day.* The first version of this file had left the pivoted factor out, had timed ESpice's `main` alone in parallel and
called ours faster everywhere, and had read a lead of 5% on `logic_1k` from one pair of files. The programs are now copied afresh every turn
(the pages a file gets can cost 1.39 times), and `development` runs with its levers on.

### One core: a refactor and a solve, microseconds

The way our core takes on that deck. Medians of three to five turns, `logs/one-core.txt`. Residuals are 1e-16 to 3e-14 on every side.

| Deck | Ours, before | Ours, now | ESpice `main` | `development`, runs on | KLU | Better ESpice over ours |
|---|---|---|---|---|---|---|
| `logic_1k`, tiles | 52.9 | 42.4 | 41.4 | 41.5 | 56.5 | 0.98 |
| `sram_100`, columns then lanes | 1.5 | 0.7 | 0.9 | 0.9 | 1.5 | 1.3 |
| `sram_1k`, tiles then lanes | 20.3 | 10.3 | 15.1 | 15.1 | 21.3 | 1.5 |
| `mesh_100`, tiles | 74.6 | 63.5 | 84.4 | 83.6 | 90.2 | 1.3 |
| `sram_10k`, tiles | 270 | 231 | 241 | 248 | 320 | 1.04 |
| `ring_10k`, lanes | 48.4 | 47.1 | 114 | 115 | 173 | 2.4 |
| `tran_chain_10k`, lanes | 48.5 | 47.8 | 55.5 (tridiagonal) | the same | 140 | 1.16 |
| `tran_post_2k`, lanes | 110 | 108 | 122 (tridiagonal) | the same | 311 | 1.13 |
| `digital_pll`, exact | 2281 | 1694 | 4123 | 2075 | 4858 | 1.23 |
| `caravel_clocking`, exact | 2198 | 1727 | 3382 | 1879 | 4552 | 1.09 |
| `logic_10k`, exact | 10130 | 5505 | 16104 | 6696 | 20143 | 1.22 |

Under 5% either way is level. "Before" is 2db1854a. In a run the last three, and since HF9 `logic_1k` and `sram_10k`, are held.

### The set-up and the first factor, milliseconds

The first factor of ours replays the order's own pivots on trial, which has held on every one of these patterns; "pivoted" is what follows
where it does not, the failed replay included. ESpice and KLU always pivot.

| Deck | Order alone: ours, ESpice | Set-up: ours, ESpice, KLU | First factor: ours, ESpice, KLU | Ours, pivoted | ESpice's gain there |
|---|---|---|---|---|---|
| `logic_1k` | 0.20, 0.29 | 0.32, 0.34, 0.17 | 0.20, 0.19, 0.19 | 0.63 | **3.4** |
| `sram_1k` | 0.13, 0.16 | 0.17, 0.20, 0.10 | 0.06, 0.07, 0.07 | 0.21 | **3.0** |
| `mesh_100` | 0.15, 0.24 | 0.33, 0.30, 0.17 | 0.23, 0.30, 0.26 | 0.79 | **2.6** |
| `sram_10k` | 2.4, 3.0 | 2.8, 3.3, 1.5 | 0.66, 0.64, 0.71 | 2.24 | **3.5** |
| `ring_10k` | 0.57, 0.82 | 0.94, 0.94, 0.58 | 0.08, 0.37, 0.50 | 0.76 | **2.1** |
| `digital_pll` | 4.1, 3.7 | 7.1, 4.4, 2.2 | 3.8, 7.1, 7.2 | 15.5 | **2.2** |
| `caravel_clocking` | 4.7, 4.2 | 8.1, 4.9, 2.5 | 4.1, 7.5, 7.2 | 16.0 | **2.1** |
| `logic_10k` | 4.2, 3.8 | 9.6, 4.7, 2.1 | 9.0, 16.8, 23.9 | 42.0 | **2.5** |

### Several cores: the refactor alone, microseconds (`logs/cores.txt`)

ESpice's best form at each count, `main` or `development`: its subtrees, or on the two small decks its tickets.

| Deck | Who | 1 | 2 | 4 | 8 | 16 |
|---|---|---|---|---|---|---|
| `sram_10k` | ESpice | 213 | 287 | 81 | 154 | 319 |
| | ours | 206 | 126 | **73** | 134 | 87 |
| `logic_1k` | ESpice | 36 | 44 | 41 | 64 | 220 |
| | ours | 37 | 28 | **23** | 23 | 23 |
| `mesh_100` | ESpice | 76 | 68 | 47 | 106 | 320 |
| | ours | 56 | 40 | **38** | 37 | 69 |
| `mesh_600` | ESpice | | 506 | 437 | 533 | 1006 |
| | ours | 672 | 419 | **316** | 319 | 321 |
| `digital_pll` | ESpice | 1944 | 996 | 720 | 913 | 1732 |
| | ours | 1562 | 923 | **606** | 636 | 958 |
| `caravel_clocking` | ESpice | 1741 | **890** | **565** | 939 | 2305 |
| | ours | 1579 | 970 | 720 | 819 | 775 |
| `logic_10k` | ESpice | 6466 | 3714 | 2314 | 4472 | 5186 |
| | ours | 5268 | 2785 | **1872** | 1907 | 2158 |

Ours never takes more than four; the readings at 8 and 16 scatter by up to 1.8 times.

### Every idea

Each row is an id in `docs/research/ideas.tsv` (`python3 docs/research/find.py -v <id>`), with its reason in hardware and matrix, its verdict on
a card, and what would reopen it.

| ESpice's idea | Id | Against ours | Now |
|---|---|---|---|
| Slices by value, no lane arithmetic | `sv-by-value` | **better**, 1.3 to 1.5x | built |
| No supernodes in a solve | `sv-run-share` | **better**, 1.1 to 1.3x | built: ours deleted |
| Panels in the pivoted factor | `sv-pivot-panels` | **better**, 2.1 to 3.5x | not built: no run pivots afresh |
| Dense LU by panels of eight | `sv-dense-panels` | **better**, 2.3 to 3.9x from order 64 | not built: under 1% of what uses it |
| Subtrees on cores, then a pipelined tail | `ES-subtree` | better on one deck of seven at 2 and 4 cores | built as chunks |
| Columns by ticket | `ES-ticket` | 1.2 to 4 times ours | its rule, in chunks |
| The tail in tiles on every core | `ES-N1` | helps its tickets at 8 and 16 only | open for fronts of thousands |
| Supernode runs in the replay | `ES-C1a` | 1.10 to 1.25 times our tiles | tiles stay |
| Slot tape for small factors | `D-K6a` | beats our columns, loses to our lanes | closed |
| Thomas solver for chains | `ES-tridiag` | 1.13 to 1.16 times our lanes; set-up 20x less | closed |
| Bordered dense blocks | `ES-bbd` | 3 to 23 times its own flat factor | closed |
| Dense LU for tiny circuits | `ES-dense-small` | 4 to 5 times slower at 32 unknowns | closed |
| Block triangular form | `ES-BTF`, `D-K1` | one block on 8 of 12 decks | closed |
| Minimum degree, one numbering | `core-SO2` | pairs 0.86 to 1.10 of ours, a matter of ties | both stand |
| Dissection by levels | `ES-ND-level` | 1.8 to 4.3 times our pairs, 0.9 on one | closed |
| Skip a zero's column in a solve | `ES-zero-skip` | costs ESpice 3 to 11% | closed |
| The scatter loop in pairs | `ES-pair` | 4 to 13% on long columns, nothing on short | closed |
| No factor for an equal matrix | `ES-same` | up to 25% repeat, worth 1% | closed; reopens without the copy |
| Second chances, fill cap, probe, reorder | `core-K6`, `sv-refactor-guards`, `ES-C8` | never called on 12 patterns | as they stood |
| Recycled Krylov space | `lin-recycle` | keeps nothing, our solves never restart | closed |
| Stale factor under GMRES | `es-stale` | read, not run | ours holds another factor |
| AC as a doubled real system | `ES-stacked` | read, not run | closed |

### Whole runs against `main` 0077b012, the first merge (`logs/runs.txt`)

Medians of seven turns; the same bytes at 1, 2, 4, 8 and 16 workers, and `main`'s but on the two `sram` decks that now go in lanes.
Under 2% is no finding: `main` against itself gave 1.006 on `digital_pll`, single pairs 0.93 to 1.08.

| Deck | 1 worker | 2 | 4 | Exact factor pinned: 1 | 4 |
|---|---|---|---|---|---|
| `logic_1k` | 0.990 | 0.973 | 0.948 | 0.949 | 0.790 |
| `sram_100` | 0.957 | 0.946 | 0.965 | | |
| `sram_1k` | 0.947 | 0.948 | 0.924 | | |
| `mesh_100` | 0.998 | 1.009 | 1.003 | 0.919 | 0.796 |
| `sram_10k` | 0.999 | 0.999 | 0.991 | 0.986 | 0.767 |
| `logic_10k` | 0.983 | 0.931 | 0.896 | | |
| `digital_pll` | 1.011 | 0.998 | 0.997 | 0.816 | 0.459 |
| `caravel_clocking` | 1.010 | 0.994 | 0.997 | | |
| `tran_post_2k` | 0.996 | 0.996 | 1.006 | | |

**Read this before merging the crew.** Four hours earlier, against 34fde753, the same branch took 0.78 on `sram_10k`, 0.79 on `logic_1k` and
0.75 on `mesh_100` at four workers. Then the new prices (HF9) held those circuits, and a held run rarely needs the exact factor. The crew by
itself now earns 0.96 on `logic_1k` and `logic_10k` at four workers and nothing on the other four. It pays where a session must keep the exact
factor (the pinned columns): a contract without tolerance, a matrix with an unknown that is no node (a branch current, a device's internal
node), an operating point. That such circuits gain like the pinned decks is argued, not measured.

HF9's price of an exact factor (6.4 ns an entry, 0.105 a pair, from two Xeons) now fits this machine as well: 1.66 ms priced and 1.70
measured on `digital_pll`, 5.5 and 5.7 on `logic_10k`, where the old kernels took 2.28 and 10.1.

What came after, the solve by columns and the crew's stages, moves no whole run: 0.995, 0.991 and 0.999 of `main` 446bfc7e at 1, 2 and 4
workers over seven decks, the same bytes, with 46 code lines fewer.

### Recycling in the held solve: line 2 fails

ESpice's `gcrodr.zig` keeps directions only when a solve restarts. Ours take 6 to 9 and never restart: it would keep nothing. The campaign
had counted the form that does keep them, an invariant subspace, on these same solves (4,252 and 3,315 directions; the core takes 4,267
and 3,324): 0.82 and 0.96 of the directions swept. 0.96 on `caravel_clocking` fails the line at any price of a kept one. Not yet
counted was the cheapest form, each solve started on the updates of the last ones (`recycle.patch`). Directions swept, given ones free:

| Updates given | 0 | 1 | 2 | 3 | 4 | 6 | 8 |
|---|---|---|---|---|---|---|---|
| `digital_pll` | 4267 | 4338 | 4364 | 4341 | 4348 | 4347 | 4399 |
| `caravel_clocking` | 3324 | 3369 | 3378 | 3306 | 3333 | 3342 | 3390 |
| `logic_10k` | 1589 | 1638 | 1648 | 1628 | 1618 | 1648 | 1664 |

On the use decks 1.01 to 1.55 times as many, with up to 1,111 solves falling back, or the prices leave the held factor. Not taken to the clock.

### Whole programs, one core (`whole.py`, `logs/whole.txt`)

ESpice reads the decks written for ngspice. Seconds with set-up, median of three, the same tolerances.

| Deck | ESpice | Our core | ngspice, KLU | ESpice over ours | Rms error, mV: ESpice, ours, ngspice |
|---|---|---|---|---|---|
| `logic_1k` | 1.71 | 0.196 | 1.26 | 8.7 | 0.904, 0.902, 0.904 |
| `sram_10k` | 4.92 | 0.591 | 5.82 | 8.3 | 0.854, 0.854, 0.854 |
| `ring_10k` | 4.11 | 0.321 | 4.59 | 12.8 | 1.085, 1.053, 1.085 |
| `digital_pll` | 4.79 | 0.525 | 6.03 | 9.1 | 0.318, 0.287, 0.318 |

### Whole programs, one core and four (`logs/whole-f94d8910.txt`)

`main` f94d8910 against the same build of ESpice and ngspice 47's KLU: medians of three, alone on the cores, the lead's runs. Times are of our core.

| Deck | ESpice, 1 core | ngspice, 1 | ESpice, 4 cores | ngspice, 4 |
|---|---|---|---|---|
| `logic_1k` | 10.3 | 7.6 | 6.5 | 5.7 |
| `sram_10k` | 8.5 | 11.6 | 12.2 | 21.2 |
| `ring_10k` | 12.4 | 16.0 | 18.7 | 31.7 |
| `digital_pll` | 8.8 | 12.3 | 13.9 | 24.2 |
| `logic_10k` | 30.7 | 40.6 | 37.6 | 65.0 |

On `logic_1k` alone ESpice gains more from four cores than we do (2.6 times against 1.7). It shares out nothing that we do not: its evaluation
goes 1,150 to 419 ms (2.75 times), ours 105 to 42 (2.53), and neither factor gains at 542 unknowns (69 to 81 ms and 54 to 53). Evaluation is three quarters of its run and half
of ours, so the part that shares out weighs more there. (Its `dev/integration` 6ff136e5 and our probing build of the morning, one lock window, best of three.) What is left to share in ours is the factor, 53 of 130 ms, the solve, 13, and the step control, 11.

### The coverage circuits, one core and four (`logs/coverage-94aa91f7.1.tsv`, `.4.tsv`; 24 December 2026)

Our core at 94aa91f7 against ESpice's `main` 9578555 and `dev/integration` 6ff136e5, the faster of the two, on the 65 open circuits of
`research/coverage` (89 runs; the held-out ones are not looked at). `race.sh`: by turns in lock windows, least of three, other
work on the other cores. Times are without reading the deck. Errors are against ngspice at its most careful: over 1e-6 rms, ours is
the larger by more than 5% on three runs (3.2 times on `filter_bank_1k.tran`, 1.24 on two), ESpice's on 22.

| | 1 core | 4 cores |
|---|---|---|
| Runs both finish | 57 | 57 |
| ESpice's time over ours, median (geometric mean) | 1.89 (2.36) | 2.17 (2.27) |
| ESpice faster on | 19 | 9, five of them under 6 ms and so noise |
| Best and worst for us | 31 (`logic_10k_asleep`), 0.39 (`schmitfast.dc`) | |

*Where ESpice wins, and why.* `grid_ac_1k.ac` 0.45: 64 frequencies' factors at once are 24 MB; at 16 or 8 a segment ours takes 0.48 or 0.43 of the time
(measured, same bytes). `schmitfast.dc` 0.39, `bandgap.dc` 0.70: we take 7,499 iterations where ngspice takes 4,127 and ESpice 4,152, two a solve
like them, but 3,321 solves for 2,001 points: the pieces that start on the wrong branch are solved again (ST12). Its straight-line
guess is not the reason: in our core it saves 9% of a sweep's iterations at best and none here (six sweeps). Circuits under a dozen nodes, 0.7 to 0.95: an operating
point alone costs us 0.05 to 0.2 ms more; the transients were not looked into. `soi_ring` and `chain_1k_psp` are even on one core.

*What only ESpice finishes:* 19 runs. 14 we refuse for Meyer's gate charge (M6); five need a model we lack: FinFET, GaN, a transmission line,
a switch, a behavioural source. Only we finish `logic_1k_flipflop`. Neither finishes 12: eight of them our refusal, `dac`,
`pc_frame` and `smult20`, which find no operating point here (ngspice finishes `dac`), and `logic_1k_psp`, which stops in both.

## The lines, read

1. ESpice's refactor and solve took 0.79 of ours on `logic_1k`, 0.76 on `sram_1k` and 0.90 on `sram_10k` before: over the line. What made the difference
   was ported (`sv-by-value`, `sv-run-share`); now it is 0.98 and more.
2. Fails, by count.
3. Read against 34fde753, the `main` it was written on: speed and bytes hold (`sram_10k` 0.78 at four workers, 0.90 at two; two of 29
   readings over 1.01 in seven turns, 0.991 and 0.997 in 25). **The size is missed**: 103 lines of code against 100, without comments and
   tests. On today's `main` the speed clause would fail too: `sram_10k` is held there and stays at 0.99.
