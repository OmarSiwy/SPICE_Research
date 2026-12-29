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
