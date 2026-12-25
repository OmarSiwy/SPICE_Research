# The host's part of a card's run

A card's run of `layout_rw` (162,890 extracted transistors, 1,015 steps, `../core/ram128.py`) has the host make 14 held inverses, one after another, while the card stands still: 8.35 of 56.3 s beside an RTX 3070 and 16 cores of a Ryzen 9 3950X, 7.64 of 21.0 s beside an H100. Another 1.96 and 1.92 s are the host's too. The card's own waiting is another page's (`card-wait`).

## What it consists of

One inverse on 16 cores of the desk, milliseconds (`../core/README.md`, section 10; DISTURBED, two turns within 10%):

| Part | ms | Of it |
|---|---|---|
| Factor | 335 to 356 | 85% the elimination up the tree, 8% filling the matrix, 7% a layout for the CPU's sweeps that no card reads |
| Its inverse, by columns | 193 | falls with every core |
| Cutting into pieces and sending | 75 to 81 | one core, pinned memory asked for and given back each time |

Five are wanted before the first round, for five lengths of step. The nine others are renewals, in groups of 1, 1, 2, 1, 2, 1, 1.

The other 1.92 s beside the H100: the symbolic step 0.76, tables 0.46, evaluating at a renewal 0.17, the rest points written down and decisions.

## The ways

| | Way | Would save, RTX 3070 and H100 | Known |
|---|---|---|---|
| A | **The host always has the next inverse in the making.** It starts from the state at round `r` and hands over at round `r + K`, the same `K` on every machine, so that no byte depends on how fast it was; the round waits if it is not done | the nine renewed: 5.4 and 4.9 s | the host stands idle for 46 and 11 s of the runs. **Not known: what an inverse of a state `K` rounds old costs in applications.** Priced before with worn ones, where it gained nothing |
| B | The factor by more cores: its crew is the size that repays the CPU's solves (`crewSize` in `held/root.zig`) | nothing: **out, by reading** | a direction here is priced at 2.6 ms and a core at 4 us of it, so the crew is already the most there are parts for, 16. It takes 531 ms on one core, 340 to 385 on four and no less on sixteen: what stops it is the chain at the tree's top |
| C | No layout for the CPU's sweeps | 0.3 and 0.3 | 7% of the factor |
| D | Cutting by the pool, pinned memory kept | up to 0.8 and 0.8 | 14 times 76 ms, by one core |
| E | The first five at once, a few cores each | 1.5 and 1.4 | estimated from the times on 4 cores |
| F | The renewed ones by sweeps on the card | 5.4 and 4.9 | up to 200 lines; its count is odd (`../core/README.md`, section 10). Only if A fails |

## When an inverse no longer fits under its rounds

A making has to end within the `K` rounds between its state and its handover; else the round waits for it. The shortest round at which it still fits, in ms:

| One inverse takes | `K` 12 | 25 | 40 | 60 |
|---|---|---|---|---|
| 0.55 s, the H100's host on 16 cores | 46 | 21.8 | 13.7 | 9.1 |
| 0.60 s, the desk on 16 | 50 | 24 | 15 | 10 |
| 0.93 s, the desk on 4 | 78 | 37 | 23 | 16 |
| 1.05 s, the desk on 4 with other work | 88 | 42 | 26 | 18 |

A round of `layout_rw` takes 87.6 ms on the RTX 3070 and 21.8 on the H100 today. So here even 12 rounds are enough, by four cores just so. On the H100 25 rounds are exactly enough and leave nothing; the long rows alone (`../core/README.md`, section 11, lever 1) take 5 to 7 ms from its round, and then it needs 40. Two lengths at a time need twice as many. **The faster the card gets, the older the state must be:** that is what the count below has to allow.

## The line (25 December 2026, before any code)

**Counted first, by a trial outside `src/`.** A goes on if `layout_rw`, with every renewed inverse made of a state `K` rounds old, takes at most 1.03 times its 5,505 applications. `K` must be at least 25, what a making of 0.55 s takes at the H100's 22 ms a round.

Then, in `src/`, it goes in if:

1. `layout_rw` takes at most 0.91 of its time on the RTX 3070 beside 16 cores (51.2 s for 56.3), and at most 1.00 beside 4;
2. the same steps, the word it wrote, and the same bytes from run to run and at 4 and 16 workers;
3. `digital_pll_use`, `caravel_clocking_use`, `logic_10k` and `sram_10k` take at most 1.01 of theirs;
4. at most 80 lines of `src/` for A, and none of C to E costs over 15.

C to E are judged one by one: each stays in only if `layout_rw` is faster with it by the clock.

## The count (25 December 2026, trial on branch `card-beside-trial`)

Every `K` rounds all inverses in use are made again, of the state saved `K` rounds before; so one is of a state `K` rounds old when it is handed over and `2 K` when it goes. Where a solve wears out all the same, today's rule renews on the spot. `layout_rw` once for each, on the RTX 3070; all take 1,015 steps and reject 1.

| `K` | Applications | Rounds | Inverses | Renewed on the spot |
|---|---|---|---|---|
| today's rule | 5,505 | 525 | 14 | 7 times |
| 12 | 4,898 (0.89) | 533 | 54 | 0 |
| 25 | 5,380 (0.98) | 533 | 31 | 3 |
| 30 | 5,458 (0.99) | 538 | 29 | 5 |
| 40 | 5,108 (0.93) | 532 | 24 | 3 |
| 60 | 5,414 (0.98) | 527 | 18 | 3 |

**The line of 1.03 holds at every age.** Between 25 and 60 rounds the count lies at 0.93 to 0.99, and no age is better than another: 30 takes 7% more than 40 and as many as 60, so *which moment* a state is taken at counts for more than how old it is. One deck does not choose a `K`. The rounds go up by 0.4 to 2.5%, which belongs into the price.

**Three to five renewals still stop the card**, so a beat does not free all nine. Open, one more count: begin a making when the solves begin to grow, at some 15 applications, and hand it over a fixed number of rounds later. It takes no state at a wrong moment and uses what is counted already.

**It is not free.** A making on four cores is 0.93 s: 14 inverses are 52 core-seconds, 24 are 89, 31 are 115, of the 184 that four cores have while the card works. Cores that another program wants are not idle.

## The second count and the line anew (25 December 2026, before both)

The long rows (`../core/README.md`, section 11, lever 1) brought `layout_rw` from 56.1 to 47.5 s, so 51.2 s says nothing any more. The share stays: **at most 0.91 of the time of the program before it, 43.2 s for 47.5** beside 16 cores, and at most 1.00 beside 4. Lines 2 to 4 stand as written above.

**The rule to be counted.** A solve of over 15 applications that costs more than the mean since the inverses were made begins a making, of the last published point; it is handed over a fixed number of rounds later, 25 and 40. What is worn while none is in the making is renewed on the spot, as today. Counted against today's rule in the same program, long rows in it. It goes into `src/` if, at 25 or at 40 rounds:

1. the applications are at most 1.03 times today's;
2. at most 2 renewals still stop the card: each costs 0.6 s for every length of step in use, and 4.3 s have to come from nine of them;
3. it makes at most 24 inverses, what a beat of 40 rounds makes.

## The second count, and the end of it: out before any code (25 December 2026)

`layout_rw` once for each, long rows in, 1,015 steps and 1 rejected in all three (trial, branch `card-beside-trial`):

| Rule | Applications | Rounds | Renewed on the spot | Begun ahead | Inverses | Makings the card stands still for, after the first five |
|---|---|---|---|---|---|---|
| today's | 5,016 | 542 | 3 | | 9 | **4**: rounds 49, 138, 156, 243 |
| begun at 15, handed over 25 later | 5,055 (1.01) | 541 | 3 | 5 | 16 | 6: 49, 231, 240, 258, 360, 365 |
| begun at 15, handed over 40 later | 4,920 (0.98) | 539 | 1 | 6 | 14 | **3**: 49, 240, 351 |

At 40 rounds the count's line holds: 0.98, one renewal on the spot, 14 inverses. At 25 it misses the second clause.

**It is out all the same, by arithmetic (the lead, 25 December).** The clock's line asks 4.3 s of 47.5. With the long rows in, the whole run makes 9 inverses, not 14, and only four of them after the first five: 2.4 s in all. The making ahead takes one of the four stops away, 0.6 s, for five inverses more. The two stops at rounds 240 and 351 are no wear: a second length of step comes into use, and nothing was in the making for it.

**The count of inverses is chance.** 14 became 9 by another order of sums alone, with the same steps. So one circuit cannot say how much the making is worth.

**What would reopen it:** a circuit, or a card, whose run spends over a tenth of its time on renewed inverses. The rule to begin with is this one, at 40 rounds, with every length in use made at once. C, D and E of the table above were not tried: at most 0.3, 0.5 and 1.5 s here, estimates.
