# The paid run of a large extracted layout

`layout_100k` (162,890 transistors, 153,020 nodes) on one H100: 300 ps of it, and `layout_rw`, the same memory writing a word and reading it back (`../ram128.py`, 1,015 steps). **Nothing here starts by itself: the lead starts it with the owner present.** `run.py`, `run.sh` and `judge.py` replace those of the first run, which are in the history at 957ad5bb; its report is `window.md`.

## The line, written before any run

1. **Answers.** The rows of either deck are those of the RTX 3070, to the bit (`rows.txt`; the first run's were), and Do0 ends at 0xa5a5a5a5 with every bit at its level. If one fails, the times say nothing.
2. **What the owner may be told:** `layout_rw` on the H100, a process's second run, over 136 s, what four cores of the desk's Ryzen 9 3950X take alone on the machine. And beside it, always, the time of the H100's own host.
3. **It was worth a card** if `layout_rw` takes at most 34 s, a quarter of the desk's four cores. Over 68 s, half of them, this card is no way to run such a circuit as the program stands. Between, the parts below say which side to work on.

`layout_100k` has no line: 78 steps do not earn five inverses, on any card.

## The prediction (25 December 2026, before the run)

From this card, each kernel waited for at this size (`../README.md`, section 10), and the first run's H100: 0.56 to 1.31 ns a transistor, 8 to 16 us of a launch that no width shortens. Work shrinks by 7.5, the two memories' ratio, at best and by 3.5 at worst; an application's fixed part is 62 to 119 us, as before. The host is 1.2 to 3 times slower than the desk: 1.2 is what its small inverses showed, 1.8 to 3 its whole runs on the CPU.
The method holds here: it gives 44.1 s for the RTX 3070's solves on `layout_rw`, and 41 to 44 were read.

| Seconds | `layout_rw`, best | worst | `layout_100k`, best | worst |
|---|---|---|---|---|
| Card: the transistors | 0.5 | 0.8 | 0.04 | 0.06 |
| Card: the rest of 525 and 40 rounds | 0.7 | 1.4 | 0.05 | 0.1 |
| Card: 5,100 and 677 applications | 3.2 | 6.8 | 0.6 | 1.3 |
| **The card** | **4.3** | **9.0** | **0.7** | **1.4** |
| Host: 11 and 5 inverses on 16 cores | 8.2 | 20.5 | 3.7 | 9.3 |
| Host: the plan, the symbolic step, tables | 2.8 | 7.1 | 2.8 | 7.1 |
| Host: points written down, decisions | 1.8 | 4.6 | 0.1 | 0.4 |
| **In all** | **17** | **41** | **7** | **18** |
| Desk, alone: four cores; RTX 3070 | 136 and 148; 56.2 | | 7.9; 11.3 | |

- **`layout_rw`: 3.3 to 8 times the desk's four cores**, by the better of their two quiet times, 136 s. The line of 34 s is likely to hold, and not sure to.
- **`layout_100k`: a tie at best.**
- **Launches are nothing here:** some 72,000 of 1 to 2 us, 0.1 s. The circuit costs hardly more of them than the PLL, as the lead guessed. What grew in their place is the host: two thirds to three quarters of the run.

**What would prove it wrong.** The card's part of `layout_rw` over 9 s or under 4.3 (the probe's `solve` and `launch_sync`): the price of work is wrong. An inverse over 1.9 s (`factor`): the host is worse than any seen. Rounds or applications other than here: the answers are not the same, and line 1 has failed already.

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

`python3 run.py --dry` on the desk's RTX 3070, from a clean clone of e84ded5c, 25 December 2026, 01:39 to 01:59. The image took 11.5 minutes from empty caches. The word was read back; both decks and the four circuits gave the rows of `rows.txt`, which are also those of the program built for this processor alone. **Its times are void: seven other jobs ran beside it.** `short` and `cpu` ran out of their time for that, and `wide` had none left.

**Sixteen steps at once are out of the script.** They ran here on 25 December: 471 rounds for 525, but 7,490 evaluations for 6,289, and 114 s for 91 on the same busy machine.
