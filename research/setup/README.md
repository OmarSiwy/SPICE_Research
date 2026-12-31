# The set-up of a run: the symbolic step (branch `setup`)

What the core does once a topology before the first iteration (`src/session/run/topology.zig`, region `symbolic`), on one thread. Main
111de12b, one worker, replay pinned, medians of 7, a clock around each part on a lab branch (`parts.py`, `logs/parts-111de12b-disturbed.txt`:
others used 40% of a core, so shares and not times), ms:

| Part | `logic_10k` | `digital_pll` | `caravel_clocking` | `tran_chain_10k` | `sram_10k` |
|---|---|---|---|---|---|
| **whole region** | 66 | 42 | 54 | 17 | 21 |
| nested dissection: its order | 21.3 | 16.2 | 21.3 | | |
| its counts beside minimum degree's | 1.6 | 1.7 | 1.9 | | |
| its L and U | 5.5 | (rejected) | 3.5 | | |
| minimum degree: transversal, order, postorder | 5.6 | 5.7 | 6.5 | 0.4 | 2.3 |
| its L and U | 5.8 | 2.9 | 3.3 | 0.2 | 0.3 |
| the technique: contributions | 5.4 | 2.3 | 2.6 | 5.0 | 5.1 |
| their slots (`pattern.locate`) | 6.0 | 3.8 | 4.1 | 4.5 | 5.6 |
| pull maps | 5.3 | 2.8 | 3.1 | 4.4 | 4.8 |
| the reduction and the assembly's tables | 3.3 | 3.0 | 3.4 | 1.5 | 2.5 |
| the blocks' tables | 4.5 | 2.7 | 3.1 | | |
| lanes; held structure; layout | 0.6 | 0.5 | 0.7 | 1.3 | 0.1 |

Outside the region but part of the set-up: the trial that counts a held factor's entries, 13, 7 and 8 ms on the first three.

**What is built for nobody.** On the three with a dissection the transient runs behind a held factor, whose structure takes minimum degree's
order. The exact factor is its fallback and never ran (`chosen_exact=0`, `fallbacks=0`, `own_factors=0` in all of them and in `digital_pll_use`). So the
dissection, 43, 42 and 50% of the region, serves no transient there. The operating point before `logic_10k` does factor under it: twice, 23.4 million
pairs each, where minimum degree has 33.7 (I first took them for minimum degree's; a run with each order pinned showed it, and that all three give the same
bytes). 20 million pairs are some 5 ms, against the 28 it takes to save them.

**What is done twice.** A transistor's 4 by 4 enters the lists as 36 places of G and as many of C, each written out with row, column, kind, term and value, then
each dealt to its column and its slot: 72 for 16. The iteration's terms are laid into one map and copied into another. The matching is made for each order, but costs 0.07 ms.

## The line, committed before any of it is built

One worker, at home, alone, replay pinned, against `main` 111de12b, medians of 11 pairs:

1. `symbolic` on `logic_10k` and on `digital_pll` at most **half** (the lead's);
2. the same bytes in every case whose held factor never falls back, and the same patterns, slots and term order everywhere (tested, not argued);
3. no case's whole run over 1.02;
4. on two real cores `symbolic` less than on one, at least 1.3 times as fast on `logic_10k` (mine).

What a session does without a dissection when its held factor does fall back is the price of this, and is to be measured and said: the fallback then has minimum degree's
order, up to 1/0.38 of the pairs by the planner's own best case.

**Expected.** Without the dissection 38, 24 and 27 ms remain of 66, 42 and 54. Writing each transistor's 16 places once should take some 9 of the 17 ms that contributions,
slots and maps cost on `logic_10k`: 29 of 66, 18 of 42, 20 of 54, and 9 of the chain's 17. On two workers the order and the tables have nothing to do with each
other once the pattern stands: 12 beside 13 ms on `logic_10k`.

## How little a dissection can give at this size

To leave the dissection out before it is made, the held factor must win whatever it would give. The planner's best case, 0.38 of minimum
degree's pairs, was seen at 73,000 to 795,000 unknowns. Pairs of one exact factor under each order, pinned (`ratio.sh`):

| Circuit | Unknowns | Minimum degree | Nested dissection | Ratio |
|---|---|---|---|---|
| `logic_1k` | 541 | 39,786 | 64,442 | 1.62 |
| logic, 24 by 62 | 2,609 | 2,454,148 | 3,026,405 | 1.23 |
| `sram_10k` | 3,454 | 248,639 | 613,782 | 2.47 |
| `digital_pll` | 4,163 | 5,554,261 | 5,466,761 | 0.98 |
| `tran_chain_10k` | 5,004 | 4,999 | 19,915 | 3.98 |
| `ring_10k` | 5,026 | 18,786 | 18,786 | 1.00 |
| `caravel_clocking` | 5,166 | 5,097,112 | 4,644,421 | 0.91 |
| logic, 96 by 31 | 5,191 | 1,698,828 | 2,933,354 | 1.73 |
| `logic_10k` | 5,240 | 33,420,189 | 23,135,383 | 0.69 |
| logic, 24 by 250 | 10,425 | 240,035,787 | 190,991,279 | 0.80 |
| `tran_post_2k` | 10,994 | 10,989 | 43,665 | 3.97 |
| logic, 24 by 500 | 20,934 | 2,619,537,827 | 1,752,951,153 | 0.67 |

So the bound up to 20,000 unknowns is 0.6. With it `digital_pll` (held at 0.55 of minimum degree's price) and `logic_10k` (0.09) make no dissection; `caravel_clocking`
(0.69) still does, since it could win there. A bound is not a proof: a matrix that dissects better than any of these would keep a held factor that costs up to
1/0.6 of the exact one it did not see.


## The line read, and what came after (23 December 2026, NixOS machine: Ryzen 9 3950X, Zen 2)

Measured, `timed.sh`, in pairs, replay as the planner chooses it (on from 500 transistors), cores of one L3 group up to 4 workers.
Log: `logs/zen2-setup.txt`. Region times: `cores.py`, probe drivers, first run of a process, medians of 11. Whole runs: `../audit/ab.py`.

**Point 4 was missed, by a hair.** The first valid run gave `symbolic` on `logic_10k` 29.67 ms on one worker and 22.59 on two: **1.293**
where 1.3 was asked. Less than on one worker, as asked, and 1.280 at four. Its runs on two workers fell in two heaps (least 20.05 ms). Two later valid
runs, made to compare programs, gave 1.474 and 1.465; void runs (1.33 and 1.39 among them) are not counted. The line stays as read.
Points 1 to 3 hold here too: `symbolic` 0.42 of main's time on `logic_10k` and 0.48 on `digital_pll` on one worker, same bytes, no case over 1.006.

**After it, four commits on the path itself, same bytes:** contributions are dealt to rows and then to columns, so the pattern is made without a
sort; a held factor's column comes out of byte flags in order, not out of a sorted list; minimum degree gathers and prunes without a branch (8.4 and 9.7
mispredictions a thousand instructions for 14.8 and 18.6) and sums its key on the way; the held tree keeps its lists in order, two sorts and a search fewer.

| `symbolic`, ms | main, 1 worker | branch as merged, 1 / 2 / 4 | after the four, 1 / 2 / 4 |
|---|---|---|---|
| `logic_10k` | 72.9 | 30.3 / 20.8 / 21.0 | 29.6 / 19.1 / 18.5 |
| `digital_pll` | 45.5 | 21.7 / 14.2 / 14.3 | 20.1 / 12.3 / 12.4 |
| `caravel_clocking` | 56.5 | 51.0 / 41.8 / 42.0 | 48.8 / 38.9 / 38.8 |

The first and last columns of the first two rows are of the merged program (fresh copies of the programs each run); the rest from the runs before, one file each.

Outside it the `factor` region of `digital_pll` went from 26.3 to 20.9 ms on one worker. `tran_chain_10k` and `ring_10k` gain nothing from a second
worker (0.96 and 0.98): their order is a millisecond, and the tables are one worker's.

**Whole runs against main** 1cde37c0, the last program (`ab.py` with fresh copies every turn; geometric means; 15 decks at 1 and 4 workers,
four of them at 2, 8 and 16; every one the same bytes). The older script gave the same means to 0.013.

| Workers | All | `logic_10k` | `digital_pll` | Slowest case |
|---|---|---|---|---|
| 1 | 0.977 (11 circuits), 0.980 (4 layouts) | 0.927 | 0.945 | 1.006 |
| 2 | 0.918 | 0.836 | 0.922 | 0.975 |
| 4 | 0.948, 0.940 | 0.799 | 0.893 | 0.991 |
| 8 | 0.925 | 0.869 | 0.907 | 0.966 |
| 16 | 0.919 | 0.871 | 0.897 | 0.967 |

**The price, measured.** Before `logic_10k`'s transient the operating point factors under minimum degree: its `factor` region 43.7 ms for main's 36.4 on one worker,
41.5 after the four commits.
