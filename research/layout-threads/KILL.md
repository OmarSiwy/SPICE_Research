# The lines, each written before its code and never edited

## own-vectors, 29 December 2026, 11:40, before the first line in `src/`

**What it is.** Behind a factor of a solve's own matrix (HF4) the two sweeps stay with one worker. The rest of a direction is shared by rows, as behind a held factor: the matrix and the vectors taken in, the product, the sums, the updates.

**Why it stood alone, and whether that holds.** HF6 lists it under "serial still": "a factor of a solve's own matrix and its solves (it may join parts)", and HF8 lays such a factor out for one worker. An entry that joins two parts matters to the sweeps, which go by the tree.
The product reads the whole vector anyway, and every other loop is a row's own. So the reason holds for the sweeps and never held for the rest. The bytes are today's by construction: one worker already adds each sum part by part of the tree, in the parts' order (HF6), and a crew adds the same parts in the same order.

**The bound, counted on `layout_rw`** (8 workers, `logs/split.txt`). Of the 342.6 G instructions behind own factors the sweeps are 129.7, 38%. The other 212.9, over eight workers with 7.5 of them at work, are 28.4. A direction goes to 0.46 of its chain, not 0.4; the run's chain from 524.0 to some 340 G, 1.54 times; over one core 2.9 at eight, 2.3 at four, 3.4 at sixteen.
By the fitted rates (`seconds.py`) some 77 s for 132 on the Ryzen, 2.5 times one core.

**The line.**
1. `layout_rw` at eight workers: the chain at least 1.40 times shorter than main's, both counted by the same clocks.
2. One worker: instructions 1.00 +- 0.005 on `layout_rw`, `digital_pll_use`, `digital_pll`, `caravel_clocking`, `drawn_10k` and the grid; by the clock 1.00 +- 0.005 with main's own copy in the same turns, when there is a quiet slot.
3. The bytes of main 6b53facc on the seven circuits of `logs/others.txt` and `logs/layout_rw.txt` at 1, 2, 4, 8 and 16 workers.
4. At most 40 lines more in `src/`, tests not counted.

**What came, by counts** (first form, 29 December 2026, 12:20). Line 1 holds: 524.0 to 359.0 G, 1.46 times; over one core 2.18, 2.73 and 3.14 at 4, 8 and 16. Lines 2 and 3 hold: one worker 980.0 for 980.0 G on `layout_rw`, the others alike, and main's bytes on all seven circuits at all five counts. Line 4: 20 lines net, comments among them. No clock.
Less than the 1.54 foretold: 23 G of the chain is worker 0's beside the sweeps. It is the division by the pivots between them, 153,020 products one by one, six instructions each.

## The two loops of a direction that stayed scalar, 29 December 2026, 12:25, before their code

**What it is.** A direction turns the residual out of Newton's units before the sweeps and divides by the pivots between them. Both loops are `for` over slices and were never vectorized (6.0 instructions a row, counted): 58 of `layout_rw`'s 980 G on one core. In lanes of sixteen they are one or two a row. No sum is in them, so no byte moves.

**The line.** The chain at eight at least 1.50 times shorter than main's; one worker at most 0.97 of main's instructions on `layout_rw` and never over 1.000 on the other six; main's bytes everywhere; at most 10 lines net.

**What came, by counts** (29 December 2026, 12:50; `logs/built.txt`, `logs/ledger.txt`). The chain at eight 334.3 G, 1.57 times shorter than main's 524.0. One worker 0.947 on `layout_rw`; 0.962, 0.953, 0.961 and 0.974 on `digital_pll`, `digital_pll_use`, `caravel_clocking` and `drawn_10k`, 0.97 and 0.94 on the unlike transistors and the grid. Main's bytes on all seven at 1, 2, 4, 8 and 16. 6 lines net.
The speed ledger against main 6b53facc: 18 lines red, every one for 1.1 to 3.8% fewer instructions, no line with more, all answers the same. No clock.

## own-kept, 29 December 2026, 13:10: the code drafted, nothing of it compiled or run yet

**What it is.** A factor of a solve's own matrix that has tired is made again on the pattern it has: every row worked out in a working row of the worker's own, its finished numbers stored (O-NV). No search, no thinning, no sort. All circuits of the coverage decks but `logic_10k_mos1`, and `layout_rw` and `digital_pll_use`, make no such factor and keep their bytes.

**When the pattern is made anew,** by counts alone: when a solve ran out of its directions or stalled behind the factor it had; and after a number of makings on one pattern that is chosen on `layout_rw` and `digital_pll_use` before the errors are read, and written here.

**The line** (the lead's; "today" is 321b26e5, with own-vectors).
1. A making on the kept pattern takes at most a third of a full one's instructions on `layout_rw`.
2. Directions behind own factors a solve at most 1.03 of today's 8.92 there. If makings are so cheap that they are worth more often, the directions of the whole run at most 1.03 of 31,800.
3. One worker at most 0.95 of today's instructions on `layout_rw`, never over 1.00 on the six others.
4. The same bytes at 1, 2, 4, 8 and 16 workers. They move against today's where an own factor is made, nowhere else.
5. The total error against careful runs no further off than today's, by pairs at moved tolerances (`research/tran/judge.py`): `digital_pll_use`, `logic_10k_mos1`, and decks with stretched times, which make many such factors, memories among them, since no memory of the kinds makes one as it is. On the mean rms and worst at most 1.01, on one circuit at most 1.03 or within two standard errors. `layout_rw` on its saved nodes against one careful run, if it can be had in an hour.
6. At most 90 lines net in `src/`, tests not counted.

**The rule's numbers, chosen by counts, 29 December 2026, 13:30, before any error was read** (`logs/kept-choice.txt`). A pattern serves nine makings, the whole one and `refills_max` = 8 by the numbers alone; a making by the numbers alone is priced at 12 directions, a whole one at 25 as before; a solve that fails gets a whole one at once.
On `layout_rw` a pattern hardly ages: 8.9 directions a solve behind its first factor and behind its thirtieth. On layouts and logic with times stretched ten- and thirtyfold it does, up to 1.2 times the directions if it is never made anew, so those six decks were asked too, which the line did not foresee.
All instructions there and on `layout_rw`, over those without refills: 4 makings 0.972 and 0.951, **8 makings 0.978 and 0.940**, 16 on `layout_rw` 0.936, 12 on the six 0.981. Since the six helped to choose, the errors are read on other stretched decks as well.

**What came, by counts** (29 December 2026, 14:20; `logs/kept.txt`, `logs/kept-error.txt`).
1. Holds: 80 M instructions for 297, 0.27.
2. Holds: 0.988 of today's directions a solve behind own factors on `layout_rw`, 31,373 in the run for 31,800.
3. Holds, by a hair: 0.947 on `layout_rw`; `digital_pll_use` 0.997, the others 1.00001, 34 thousand instructions, and their bytes. `logic_10k_mos1` 0.982 in the ledger.
4. Holds: the same bytes at 1, 2, 4, 8 and 16 on all seven. Of them `layout_rw` and `digital_pll_use` moved against today.
5. Holds: rms and worst 1.0000 on each of sixteen circuits, 24 pairs each, among them two memories, `sram_10k` ten- and thirtyfold. The two arms differ by 3e-9 to 5e-7 V, looked at on three, where the error is millivolts. `layout_rw`: kept and today's lie under 0.01 uV apart at all 37 saved nodes and have the same points, so its careful run was begun and stopped: it could tell nothing.
6. Holds: 87 lines net.
The chain at eight 334.3 to 291.2 G, 1.15 times; over one core of its own 3.02, over main's before both changes 3.4. The ledger against 321b26e5: one line of 120 red, `logic_10k_mos1.tran`, 1.8% fewer instructions and other bytes, as meant.

## own-awake, 29 December 2026, 15:55, before its code

**Why a millisecond.** `flag.Patience` pauses for 32 polls, then yields between polls, then sleeps after 1 ms: "past the longest serial stretch between two parallel ones of a time step, and far under a wasted second" (`src/base/exec/flag.zig`; D-A2, D-F5; OPTIMIZATIONS "Awake team with patience"). The yields are for a host whose cores have other work: round 5 measured 8 to 40 ms a barrier for a spin that never yields where threads outnumber cores.
More workers than the process may use sleep at once (`Pool.awake`). The sleep after 1 ms is for a pool with nothing to do. None of this is touched: only a wait inside a held solve, where the other is at work, goes on yielding for 20 ms before it sleeps. Worker 0's sweeps are 1.5 to 3 ms on `layout_rw`; twenty hold for a circuit ten times as large.

**The line** (the lead's).
1. On a full machine, eight workers: `layout_rw` no more than 1.02 of the time without it, in turns. And four workers on four cores that four spinning programs share: no more than 1.02.
2. By the quiet clock, `layout_rw` at eight at most 0.95. The lead's slot.
3. The same bytes; one worker the same instructions, for it never waits.
4. At most 12 lines.

## held-window, 29 December 2026, 15:55, before its code

The rows of the held solve's matrix are sorted by length inside 1,024 and not 64 (`slices.window`). **The line:** the same bytes everywhere; one worker's instructions at most 1.000 on the six other circuits and 0.99 on `layout_rw`; the ledger red only for fewer.

**What came of both** (29 December 2026, 16:45; `logs/awake.txt`).
*held-window* holds: the same bytes on eight circuits, one worker's instructions 0.984 to 0.998 on seven.
*own-awake.* 3 and 4 hold. 1 is not decided: at eight workers on a full machine six turns each on the whole deck gave a mean of 1.05, a median of 1.02 and a least of 0.99, single runs 88 to 167 s; on 1.6 ns of it 0.90 over six each; four workers beside four spinning programs 0.97. 2 waits for the slot. It is expected to miss: in two pairs at a load of 11 to 13 it took 0.989 of the time, though it slept a tenth as often.

## held-short, 29 December 2026, 16:20: closed before its code

The line asked for 4 of 99 s by the model, 50 lines, today's bytes, no circuit slower. The count of how far apart the sixteen indices of a step lie leaves 2 (`logs/reach.txt`). Nothing was written.
The ledger, main 1e002c26 against the branch, `own-kept`, the constant and the patience together: 9 of 120 lines red, each for fewer instructions, `sram_10k.tran` 5.4%, `logic_10k_mos1.tran` 2.2 with other bytes (own-kept), the others 0.5 to 1.2.

**The lead's slot, 29 December 2026, evening** (`logs/clocks.txt`), `layout_rw` on eight workers, s: main with own-vectors 112.3, own-kept 102.9 (0.916, 0.93 asked: **in**), the constant 100.5 (0.977: **in**), the patience 101.5 (1.010, 0.95 asked: **out**, taken back). All DISTURBED by one to one and a half cores of other work, the slots alike.

**On the offer,** batch-126 taken in (17:45): `zig build test`, the solver's tests with the probe and in ReleaseFast, the held and window suites with every model, style and the index at 0. Corpus: 0 worse, 0 moved. Ledger against batch-126: 9 of 122 lines red, all for fewer instructions, as listed above; `logic_10k_mos1.tran` alone has other bytes, from own-kept. `layout_rw` and `digital_pll_use` keep the bytes that were judged.
