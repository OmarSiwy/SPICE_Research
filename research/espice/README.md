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

Nothing of ESpice's went in as it is, but it beat us twice, and both times the fault was ours: in the plain loops of a lone circuit's
factor and solve, and in having no exact factor of middling size on several cores. Both are mended. Now ESpice leads on one deck of eleven, by 5%.

### One core: a refactor and a solve, microseconds

The way our core takes on that deck, before (2db1854a) and now. Medians of three turns, `logs/one-core.txt`; set-up is ordering and
symbolic step (for lanes both orders, as the core makes them), first the first factor. Residuals are 1e-16 to 3e-14 on every side.

| Deck | Ours before | Ours now | ESpice `main` | `development`, runs on | KLU | ESpice over ours | Set-up and first factor, ms: ours, ESpice, KLU |
|---|---|---|---|---|---|---|---|
| `logic_1k`, tiles | 52.9 | 43.8 | 41.8 | 41.1 | 55.2 | **0.95** | 0.53, 0.52, 0.35 |
| `sram_100`, columns then lanes | 1.5 | 0.7 | 0.9 | 0.8 | 1.5 | 1.3 | 0.03, 0.02, 0.01 |
| `sram_1k`, tiles then lanes | 20.3 | 10.3 | 15.4 | 14.8 | 20.8 | 1.5 | 0.37, 0.26, 0.16 |
| `mesh_100`, tiles | 74.6 | 64.5 | 82.1 | 82.5 | 88.6 | 1.3 | 0.60, 0.58, 0.41 |
| `sram_10k`, tiles | 270 | 232 | 244 | 241 | 315 | 1.05 | 3.7, 3.8, 2.3 |
| `ring_10k`, lanes | 48.4 | 48.1 | 120 | 113 | 172 | 2.5 | 3.3, 1.3, 1.1 |
| `tran_chain_10k`, lanes | 48.5 | 48.4 | 54.5 (tridiagonal) | the same | 138 | 1.13 | 3.1, 0.1, 0.9 |
| `tran_post_2k`, lanes | 110 | 111 | 120 (tridiagonal) | the same | 308 | 1.08 | 4.3, 0.3, 2.0 |
| `digital_pll`, exact | 2281 | 1700 | 4153 | 2126 | 5073 | 2.4 | 11.7, 11.6, 11.0 |
| `caravel_clocking`, exact | 2198 | 1738 | 3282 | 1858 | 3920 | 1.9 | 12.4, 12.2, 9.0 |
| `logic_10k`, exact | 10130 | 5743 | 16245 | 6783 | 20371 | 2.8 | 19.4, 21.5, 26.0 |

The last three are held in a run (GCR behind one factor), and their exact factor stands for the operating point and the way back.

- **Two faults ESpice's loops showed.** A lone circuit's solve multiplied every index by a lane count of one and read its slices anew
  after every store: 0.68 of the time on `sram_10k` without. A tile's masked difference became a masked store, which Zen 2 runs in
  microcode; masking the product gives the same bits: 0.53 of the factor's time on `logic_10k`. Neither shows on AVX-512.
- **Lanes to 32 pairs a row, from 8.** Our own thin factor was kept from the circuits where ESpice led. The error of `sram_100` and
  `sram_1k` does not move: 0.000% of ngspice's own over 100 pairs at tolerances moved by up to 0.2% (`paired.py`).
- **Its tridiagonal solver** takes decks numbered along a chain. Lanes are faster, whatever the numbering; only its set-up is less.
- **Its bordered blocks** can cut 4 of the 11 and take 3 to 23 times its own flat factor (`logic_1k`, `ring_10k`, `sram_1k`, `sram_10k`).
- **Its ordering** (block form, minimum degree) gives our fill within 6%; KLU's set-up alone is the fastest, 2.1 ms of our
  10.0 on `logic_10k`; with the first factor it is 26.0 of our 19.4. Dense LU and GMRES were not timed: no deck uses the first (closed: K7), and with one
  preconditioner the second takes the directions ours takes.

### Several cores: the refactor alone, microseconds (`logs/cores.txt`)

| Deck | Who | 1 | 2 | 4 | 8 | 16 |
|---|---|---|---|---|---|---|
| `sram_10k` | ESpice, better of subtrees and ticket | 216 | 289 | 93 | 100 | 287 |
| | ours | 200 | 125 | **86** | 81 | 134 |
| `logic_1k` | ESpice (ticket) | 36 | 45 | 42 | 106 | 243 |
| | ours | 37 | 28 | **25** | 24 | 25 |
| `mesh_100` | ESpice (ticket) | 75 | 86 | 51 | 113 | 230 |
| | ours | 56 | 39 | **39** | 39 | 41 |
| `digital_pll` | ESpice | 4021 | 1971 | 1419 | 2338 | 3418 |
| | ours | 1570 | 917 | **735** | 750 | 757 |
| `caravel_clocking` | ESpice | 3141 | 1525 | 1050 | 2056 | 2951 |
| | ours | 1589 | 1023 | **824** | 824 | 1208 |
| `logic_10k` | ESpice | 16012 | 8843 | 5663 | 4653 | 6871 |
| | ours | 5525 | 2859 | **2958** | 2952 | 2991 |

Ours never takes more than four. On `main` it took one. Subtrees alone, our first try, gave nothing: 64 to 85% of the work is a trunk
of 50 to 120 heavy columns.

### Whole runs against `main` 0077b012 (`logs/runs.txt`)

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

## The lines, read

1. ESpice's refactor and solve take 0.954 of ours on `logic_1k` and more elsewhere: just short of the line. Its code is a plain column loop, which ours
   already has and which is slower there than the lanes the admission turns down by 3%. Not ported.
2. Fails, by count.
3. Read against 34fde753, the `main` it was written on: speed and bytes hold (`sram_10k` 0.78 at four workers, 0.90 at two; two of 29
   readings over 1.01 in seven turns, 0.991 and 0.997 in 25). **The size is missed**: 103 lines of code against 100, without comments and
   tests. On today's `main` the speed clause would fail too: `sram_10k` is held there and stays at 0.99.
