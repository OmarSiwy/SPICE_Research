# Rest and step control on the layouts

What a time step costs beside evaluating, assembling and solving. The order named 35 ms of "rest" and 20 of step control that the core
spends over `a-timed` on `digital_pll` at af87d1b. Both are older than the kernels for the step's bound and the convergence test
(DECISIONS GA1), and `a-timed`'s own rest was -14 ms, its notes overlapping; so every region of today's main was measured first.

`regions.sh`, main 66e829c, a runner's Xeon 8573C, one worker, replay on, a cold run, ms (`logs/regions-main-66e829c.txt`):

| Region | `digital_pll`, 164 steps | `digital_pll_use`, 1,013 steps | `caravel_clocking` | `caravel_clocking_use` |
|---|---|---|---|---|
| step_control | 34.5 | 207.7 | 37.4 | 311.2 |
| commit_snapshot | 5.3 | 33.1 | 6.6 | 56.1 |
| output | 7.3 | 35.6 | 8.0 | 61.0 |
| converge | 1.2 | 7.8 | 1.3 | 11.2 |
| in no region | 6.8 | 8.5 | 7.5 | 10.2 |
| **sum** | **55** | **293** | **61** | **450** |
| whole run | 561 | 2,668 | 562 | 3,744 |

So at most 10 to 12% of a run can be won here, and none of it by a better convergence test.

**The line, committed before the first change.** One worker, replay on, the machine alone, medians of pairs against main 66e829c, on the
old decks and on the ones in use of both layouts:

1. the sum of the five rows above at most 0.55 of main's on every one of the four;
2. the whole run at least 1.04x as fast on `digital_pll_use` and `caravel_clocking_use`, and no testbed case slower than 1.03;
3. the bytes of every answer and every step as main's, in every case, at every worker count and width.

## The pieces of a step

A throwaway build (branch `rest-probe`, 46f53e6; the first change below in it), a runner's EPYC 7763, so not comparable with the table above; ms (`logs/pieces-46f53e6.txt`):

| Piece of step_control | `digital_pll` | `digital_pll_use` | `caravel_clocking_use` |
|---|---|---|---|
| publishing the updated point (`moveTo`: every kept charge read again, the rows' sums, the charges) | 19.1 | 114.4 | 169.5 |
| rates of the rows' and the devices' charges | 8.8 | 52.1 | 76.8 |
| the bound | 8.7 | 48.1 | 71.4 |
| the limiter's points at the step's start | 1.3 | 8.0 | 11.9 |
| step_control in all | 38.7 | 227.0 | 337.7 |

**First change (36fd1b2, not gated, not timed against main):** an accepted step moved the stage point and the rejected lanes' iterate entry by entry although
no lane was flagged. `commit_snapshot` is 0.1 ms on `digital_pll_use` with it, 33.1 on main on the Xeon. Writing a point in one copy, in the same
commit, gained nothing to be seen: `output` is still 39.9 ms, so its time is not in the copying loop. Growing the waveform
is my next guess: a run has at least `end / longest step` points, which could be asked for at once.

What the line needs: half of step_control is publishing, so 0.55 of the sum cannot be met without making that cheaper.

## Result, f40bc9f: the line fails, a small gain stays

Reference machine, alone, one worker, replay on, 7 pairs against main 9531c65 (`logs/pairs-f40bc9f.txt`), ms:

| | `digital_pll` | `digital_pll_use` | `caravel_clocking` | `caravel_clocking_use` |
|---|---|---|---|---|
| step_control: old, new | 36.8, 29.8 | 215.3, 168.6 | 39.1, 31.3 | 316.7, 248.2 |
| commit_snapshot | 3.8, 0.0 | 23.6, 0.1 | 4.7, 0.0 | 39.6, 0.2 |
| output | 6.5, 5.7 | 37.4, 33.0 | 7.0, 6.6 | 53.2, 48.1 |
| **the five rows, new over old** (0.55 asked) | **0.80** | **0.76** | **0.79** | **0.74** |
| whole run, old over new (1.04x asked on the decks in use) | 1.01 | **1.03** | 1.03 | **1.03** |

Parts 1 and 2 fail. The other half of part 2 holds: over 13 cases of 100 to 10,000 transistors no whole run is slower, 1.00 to 1.06x (`logs/cases-f40bc9f.txt`).

What changed:

1. An accepted step moves nothing where no lane is flagged.
2. Publishing forms every row's charge in one grouped pull, `C x` and the devices' together; it was a scalar walk and a second product.
   Forming `x + dx` itself costs 1.5 us of some 180 a step, and the rows' charges all enter the next step's history, so leaving unwatched nodes for later saves nothing here.
3. Reading the devices' charges, forming their rates and taking the step's bound go stretch by stretch in one pass.
4. The last update is copied, not divided out number by number (8 us a step).

Tried and out again: asking for the output's memory at once. No gain; what a point costs is most likely the first touch of new pages, not copying (not measured).

**What is left of a step** on `digital_pll_use`, cycles of a throwaway build before changes 3 and 4 (branch `rest-probe`, indicative), us of 179: rows' charges 41, devices' charges and rates 41,
the bound 35, moving the kept charges 31, the limiter's points 8, the update's copy 8, the prediction 5, the rest 10. A wider vector did not help the bound (w4 against w8), which
suggests memory and not arithmetic: that is why it was joined to the pass before it. No single waste is left to remove; the five rows are now 8 to 9% of a run.

**On main with the transistors' blocks** (54118be against 650dc9c, DECISIONS GA4 on both sides; `logs/merged-54118be.txt`), alone, 7 pairs, replay on, which is the default plan from 500 transistors:
the five rows 0.75 to 0.81 of the old on the four layout decks and 0.80 to 0.90 on nine others; whole runs 1.03, 1.02, 1.00 and 1.04x on `digital_pll`, `digital_pll_use`,
`caravel_clocking` and `caravel_clocking_use`, 0.98 to 1.06x on the others. The line fails as before, and no case is slower than 1.03.

**Bytes.** Every unknown of the whole answer, 14 cases with replay and without, on one to three workers and at widths 1 and 8: 84 runs, none differs (18f5bc9 against main 9531c65,
`logs/bytes-18f5bc9.txt`; `tran_post_200` and `logic_1k_rc` had no deck there and were not run).

## Judged again on Zen 2, 23 December 2026: what carries the gain

`research/audit/decks.py`'s set, main 2db1854a against four builds of this branch, in rotation, fresh copies of every program each turn
(`logs/zen2-pieces.txt`, `logs/zen2-final.txt`). Time over main's, geometric means:

| Build | lines in `src/` | 7 decks to 2,000 transistors, 1 worker | 6 of 5,000 to 10,000 and layouts, 1 worker | the 13, 4 workers |
|---|---|---|---|---|
| *small*: unflagged lanes left alone, one lane copied whole | +9 | 0.967 | 0.985 to 0.988 | 0.956 |
| *publish*: small, and the grouped pull with its own table and dynamics | +53 | 0.952 to 0.954 | 0.975 to 0.979 | 0.943 |
| *bound*: small, and the bound stretch by stretch | +125 | 0.966 | 0.985 | not run |
| all of the branch | +169 | 0.955 | 0.979 | not run |
| **one, kept**: small, and the grouped pull instead of the two functions before it | **-28** | **0.956** | **0.977** | **0.944** |

The layouts in use, *one* alone: 0.972 and 0.975 on one worker, 0.941 and 0.933 on four. Every run of every build has main's bytes.
So the bound's pass is dropped: it gains nothing here once the moves are gone. The Xeon's figures above are of the whole branch.

*A trap found on the way:* the first reading said that *small* ran 1.25 to 1.36 times slower on three decks and 1.05 and 1.08 on two, in every pair. The same bytes copied to another
file did not: 3.31 G cycles against 2.38 on `ring_1k`, with 108 M instruction cache misses against 0.9. A program's file keeps its physical pages while it is cached,
and some placements make the models' long kernels miss. `ab.py` runs fresh copies every turn since.
