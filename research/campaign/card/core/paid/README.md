# The paid run of a large extracted layout

`layout_100k` (162,890 transistors, 153,020 nodes) on one H100: 300 ps of it, and `layout_rw`, the same memory writing a word and reading it back (`../ram128.py`, 1,015 steps). **It ran once, on 25 December 2026, 10:12 to 10:27, with the owner's yes; what came is the first section. A further run needs the owner's word again.** What it needs is all in this folder; what ran is 035b2503, branch `run/layout`, kept by the tag `archive-branches-2026-12-25`. `run.py` clones a branch by its name, `BRANCH`: a later run puts one on GitHub for its hour and takes it away after. `run.py`, `run.sh` and `judge.py` replace those of the first run, which are in the history at 957ad5bb; its report is `window.md`.

## What came

`results/H100-layout.txt`: an H100 80GB HBM3 and 16 cores of its host, all five parts to their end in 145 s of card.

| | Asked or predicted | Came |
|---|---|---|
| Answers | the RTX 3070's rows to the bit, Do0 at 0xa5a5a5a5 | every row the same; 0xa5a5a5a5, 0 bits off |
| `layout_rw`, a process's second run | **34 s** at most; over 68 no way to run it | **20.58 s**, 21.83 the first: **the line is met** |
| In all, `layout_rw` with the probe | 17 to 41 s | 20.98 |
| - the card | 4.6 to 9.5 | **11.43: missed.** The price of work was wrong (`../README.md`, section 11) |
| - 14 inverses on the host | 10.2 to 25.4 | **7.64: missed.** 0.55 s each where the desk takes 0.60 |
| - the host's rest | 2.3 to 5.9 | 1.92: missed too |
| In all, `layout_100k` | 7.5 to 19 | 7.06, just under: missed; without the probe 7.00 and 6.71 |
| The first run's four circuits, over that run | none | 1.02, 1.00, 1.08, 0.84 |

54% of the long run is the card and 36% the inverses, not a quarter and three quarters: the two misses went opposite ways and the sum came out right.

**Against what?** `layout_rw` takes four cores of the desk 136 s and its RTX 3070 56.2: 6.6 and 2.7 times. That is a rented host and card against a desk. **The H100's own host was not timed on `layout_rw`.** On `layout_100k` it takes 5.58 s on 4 cores, 3.80 on 8, 4.02 on 16 and 15.7 on one, and beats its card's 6.71. By that deck's ratio to the desk (7.9 s) it would take `layout_rw` some 96 s on 4 cores and 65 on 8: *an estimate, not measured.* So the card is worth some 3 times its own host there, not 6.6.

By the clock and Modal's prices the run cost some $0.42, or $0.53 where the region costs a quarter more; the bill is the owner's to read.

## The line, written before any run

1. **Answers.** The rows of either deck are those of the RTX 3070, to the bit (`rows.txt`; the first run's were), and Do0 ends at 0xa5a5a5a5 with every bit at its level. If one fails, the times say nothing.
2. **What the owner may be told:** `layout_rw` on the H100, a process's second run, over 136 s, what four cores of the desk's Ryzen 9 3950X take alone on the machine. And beside it, always, the time of the H100's own host.
3. **It was worth a card** if `layout_rw` takes at most 34 s, a quarter of the desk's four cores. Over 68 s, half of them, this card is no way to run such a circuit as the program stands. Between, the parts below say which side to work on.

`layout_100k` has no line: 78 steps do not earn five inverses, on any card.

## The prediction (25 December 2026, before the run)

From this card, each kernel waited for at this size (`../README.md`, section 10), and the first run's H100: 0.56 to 1.31 ns a transistor, 8 to 16 us of a launch that no width shortens. Work shrinks by 7.5, the two memories' ratio, at best and by 3.5 at worst; an application's fixed part is 62 to 119 us, as before. The host is 1.2 to 3 times slower than the desk: 1.2 is what its small inverses showed, 1.8 to 3 its whole runs on the CPU.
The method holds here: for the dry run's 525 rounds and 5,505 applications it gives 45.9 s of this card, and the run waited 45.98 s for it.

| Seconds | `layout_rw`, best | worst | `layout_100k`, best | worst |
|---|---|---|---|---|
| Card: the transistors | 0.5 | 0.8 | 0.04 | 0.06 |
| Card: the rest of 525 and 40 rounds | 0.7 | 1.4 | 0.05 | 0.1 |
| Card: 5,505 and 679 applications | 3.5 | 7.3 | 0.6 | 1.3 |
| **The card** | **4.6** | **9.5** | **0.7** | **1.5** |
| Host: 14 and 7 inverses on 16 cores, 0.6 s each on the desk | 10.2 | 25.4 | 5.1 | 12.7 |
| Host: the plan, the symbolic step, tables, points, decisions; 2.0 and 1.5 s on the desk | 2.3 | 5.9 | 1.8 | 4.4 |
| **In all** | **17** | **41** | **7.5** | **19** |
| Desk, alone: four cores; RTX 3070 | 136 and 148; 56.3 | | 7.9; 11.4 | |

- **`layout_rw`: 3.3 to 8 times the desk's four cores**, by the better of their two quiet times, 136 s. The line of 34 s is likely to hold, and not sure to.
- **`layout_100k`: a tie at best.**
- **Launches are nothing here:** some 72,000 of 1 to 2 us, 0.1 s. The circuit costs hardly more of them than the PLL, as the lead guessed. What grew in their place is the host: some three quarters of the run, for 18% on the desk.

**What would prove it wrong.** The card's part of `layout_rw` over 9.5 s or under 4.6 (the probe's `launch_sync`; `judge.py` prints the split): the price of work is wrong. An inverse over 1.9 s (`factor`): the host is worse than any seen. Rounds or applications other than here: the answers are not the same, and line 1 has failed already.

## The parts, by what they decide

If it is cut off early, what it cost has bought the most it could: the long deck's whole time, its word and its rows first, then how that time falls to card and host, then the short deck.

| Part | Seconds at most | What |
|---|---|---|
| `long` | 200 | `layout_rw` twice in one process, its word |
| `regions` | 120 | both decks once with the probe, the long one first: what the card takes and what the host |
| `short` | 100 | `layout_100k` twice, 4 host cores and 16 |
| `cpu` | 120 | the host's own time on `layout_100k`, 4, 16, 8 and 1 cores |
| `control` | 60 | the first run's four circuits by today's program |

Expected some 5 minutes in all; cut off at 9.

## Cost, all of it

By modal.com/pricing, 23 December 2026, the higher of its two pages.

| | Expected | At most |
|---|---|---|
| The image: Modal's host, 16 cores and 32 GiB, no card, $0.00028 a second. The desk's 16 cores took 11.5 minutes from empty caches; 17 expected there, cut off at 20 | $0.29 | $0.34 |
| The card: one H100 with 16 cores and 32 GiB, $0.00147 a second; 5 minutes expected, cut off at 9 | $0.44 | $0.79 |
| A quarter more, where the region costs | $0.18 | $0.28 |
| **Sum** | **$0.91** | **$1.41** |

An image that is cut off costs its share and starts no card. The first run was estimated at $0.55 and cost $0.50.

## The dry run

From a clean clone of 34bcad55, on the desk's RTX 3070 and 16 cores of its Ryzen 9 3950X, 25 December 2026, 05:48 to 06:10: `dry-layout.txt`. The image took 12.3 minutes from empty caches beside other jobs. **All five parts ran to their end with nothing beside them**, in two calls of `timed.sh all`: `long`, `regions` and `short` DISTURBED (128% of a core), `cpu` and `control` ALONE. Together 290 s of the 510 there are. The word was read back; every row is that of `rows.txt`, which another build gave.

| | Seconds | Waiting for the card | The host's inverses | The host's rest |
|---|---|---|---|---|
| `layout_rw`, 16 cores | 56.3 to 57.1 | 46.0 | 8.4, 14 of them | 2.0 |
| `layout_100k`, 16 cores | 11.4 to 11.6 | 5.6 | 4.4, 7 of them | 1.5 |
| `layout_100k` on the CPU, 1, 4, 8 and 16 cores | 16.5, 9.5, 6.2, 6.5 | | | |

**Sixteen steps at once are out of the script.** They ran here on 25 December: 471 rounds for 525, but 7,490 evaluations for 6,289, and 114 s for 91 on the same busy machine.
