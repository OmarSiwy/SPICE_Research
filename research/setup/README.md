# The set-up of a run: the symbolic step (branch `setup`)

What the core does once a topology before the first iteration (`src/run/topology.zig`, region `symbolic`), on one thread. Main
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
