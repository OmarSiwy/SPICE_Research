# What a large layout's transient reads from memory, and what of it it does not need

30 December 2026, main c08d824b, Ryzen 9 3950X, `layout_rw` (162,890 transistors, 3,280 Newton systems, 1,016 steps). The lines and what came of each: [KILL.md](KILL.md). In: RB13 and GA5. Out: the awake evaluated at once ([at-once.patch](at-once.patch)).

**By plane,** bytes a transistor and system, or MB a system, from the code and the sizes; a simulated cache gives 94 to 102 MB for the assembly, the counters say 95.

| What | Read | Not needed |
|---|---|---|
| evaluation, every transistor | 280 B: indices 16, iterate copied 32, test 72, slopes and lines 96, row entries 32, previous point 32 | 64: both copies are `x` (RB13) |
| evaluation, the awake in a second pass | 616 B a transistor in a touched line, 44% of the lines | 320 just read; but they are in L3 still, so nothing is won |
| assembly, 95 MB | cells 37, indices 18, linear plane 19, matrix 9, vectors 10, to and from 7 | the linear plane's zeros and names, and slots without a device (GA5) |
| step control, 129 MB a step | copies 13, charges moved and summed 45, step charges 15, their rates 26, their bounds 32 | three passes over the same planes, in L3 as well |

**For whoever comes after**

1. Count first touches. A second reading inside one system is in L3 at eight workers here (64 MB); one of my estimates of 75 GB was nothing but that.
2. Judge by function (`by.sh`, `group.py`), not by the sum: the solver's bytes move by 20 of 50 GB with what other programs leave of the L3. On a group of cores of its own (`timed.sh`) the sum tells the same.
3. The ledger found what ten decks had not: 2.4% on unlike transistors, 0.9% on circuits of a few nodes. Run it before the records.
4. The largest gain left is forbidden: sums of slots that nobody woke (O-BA). Every sleeper's 16 entries, 128 bytes, are read in every system.
5. Turn GB into seconds before you build: 33.5 GB are one second at eight cores. The two parts here are 3 to 3.6 s of some 90 by that rate, and no quiet clock has shown them yet.
6. Nothing left is worth its lines. `tran-single`, the blocks in single precision, is a no: 90 GB, 3 s in 100, for other bytes in every answer that replays. The signs of terms, the charges' tables in reading order and the charges' multipliers are 4 to 6 GB each, under 0.2 s.
7. A count says how many workers and how much L3 they had: main brings 1,824 GB on one worker, 1,477 on eight that share two caches, 1,150 to 1,280 on eight with four ([KILL.md](KILL.md#which-count-is-of-how-many-workers)).
