# Letter b: the kill lines and what came of them

The lines stand as they were committed (e94aeadf, aa207391), before their runs.

## The lines

Seen before writing them: small cases only (`logic_100`, `logic_1k`, `ring_100`, `sampler_100`, `race_100`), on which the form was chosen and then frozen: table of 0.05 V read by its eight nearest knots, walk in steps of 0.4 of the longest step, two visits a step, one way through the blocks, `rest=0.1`. Program: `testbed/ideas/r7b-whole.cpp`; counts, prices and classes: `round7/count.py` (its header holds the price formula, fixed before the runs). Circuits: `logic_10k`, `sram_10k`, `digital_pll_use`, and `race_3k`, my own: 47 pairs of paths of nearly equal delay race into latches, so that a crude copy lets some fall to the wrong side. Today's window (`r5w-W`, `cg-couple`, `strict=1`, `ce-publish`) runs beside it at its best of widths 16, 32, 64, both by plain GMRES to 1e-3.

- **K1, the ghost** (idea 1; widths 64, 128, all). Dead unless, at its best width and with its walk paid, the middle of its H100 price is at most 0.6 of today's window's on two of the four, over 1.0 on none, and its class is `no worse` on all four. A run without an end is a death.
- **K2, the family** (idea 2; the start is the converged run of the same circuit with 5% more current in every transistor; widths 64, all). A card with 100 circuits is full: only work counts, not waits. Dead unless evaluations a transistor and step **and** applications a step are both at most 0.75 of today's window's at width 4 on two of the four.
- **K3, the session** (idea 3; one transistor resized, the old run and its devices' lines still on the card; widths 64, all). Dead unless it evaluates at most 0.3 of a transistor a step on three of the four and its price is at most half of K1's best on the same three.
- **Bending the ghost** (idea 5) was tried on the small cases first and gives nothing: 7 rounds for 7 on `logic_100`, 3 for 2 on `ring_100`. It runs along on the four for the record; it is dead unless it saves 30% of the rounds on two.
- **Patches** (from letter c; asked for by the coordinator while K1's layout runs were still out). Counted inside the card's own form for a layout (one thinned held inverse, width 12, pairs of steps), with and without, on `digital_pll_use` and `caravel_clocking_use`; set-up and inversion of the patches every round are in the price. Worth building on a card if the middle of the price falls by 10% on both and the class stays `no worse`; closed there under 5% on either; between, said so.

## Results (counted on runners; `logs/b-counts.txt`)

Price in ms, low to high. "Work" is evaluations a transistor and step / applications a step.

| | `logic_10k` | `sram_10k` | `race_3k` | `digital_pll_use` |
|---|---|---|---|---|
| Today, best width | 32: 22 to 27, 198 waits | 16: 37 to 54, 264 | 32: 19 to 21, 275 | 8: 311 to 379, 4,603 |
| Today, width 4, work | 3.88 / 31 | 2.91 / 14 | 2.89 / 20 | 3.13 / 21 |
| **Ghost**, best of the line's widths | all: 9 to 12, 46 waits | 128: 17 to 31, 25 | 128: 14 to 17, 100 | 64: 904 to 1,598, 3,441 |
| middle over today's | **0.43** | **0.52** | 0.77 | **3.6** |
| **Family**, best work | 1.45 / 26 | 2.19 / 16 | 3.52 / 79 | 9.34 / 1,041 |
| **Session**, evaluations; price | 0.00; 2.4 to 3.1 | 0.23; 9 to 13 | 0.18; 10 to 11 | 0.01; 412 to 566 |

**K1: dead as a rule for every circuit.** It passes 0.6 on two of four, but the layout costs 3.6 times today's window (3.2 times against the line's own widths 16 to 64), and at width 128 its added error there is 2.4 times the limit. On circuits of short blocks it is the cheapest form counted so far, by plain GMRES and with its walk paid: below the kept polynomial's published 16 to 20 ms (`logic_10k`) and 35 to 55 (`sram_10k`). That needs a line of its own on unseen circuits before anyone builds it. Narrower ghost windows on the layout, run after the line: width 12, 291 to 698; 24, 372 to 838. No gain.

**K2: dead**, on all four: applications a step never fell to 0.75. A finished run 5% off is no better a start than the crude table.

**K3: alive by its line** (evaluations on all four, price on three; `race_3k` misses it, 0.67). The line was too kind on the layout: 412 to 566 ms is half of a bad ghost but **more** than today's window from nothing. Width 12, run after the line, gives 152 to 194, half of today's. One resized transistor is also the easiest edit there is.

**Bending: dead.** No round saved on the three circuits that finished (7, 3, 5 with and without).

**Patches: worth building on a card**, by their line. Applications fall 1.54x on `digital_pll_use` (4,005 to 2,605) and 1.47x on `caravel_clocking_use` (4,540 to 3,080), more than the 1.28 and 1.34 of one step at a time. Price: 325 to 417 becomes 254 to 344 (middle 19% lower), and 367 to 462 becomes 309 to 415 (13%). Clusters are tiny: 484 and 637 a step, mostly of one row, 15 rows at most. Rounds on `caravel_clocking_use` rose from 377 to 448, which I cannot explain; without that the gain would be larger.

**What failed or is missing.** All steps at once on the layout has no count: the runners shut down in the middle, probably out of memory. The layout's bend run had not finished. Classes on the layouts rest on the distance from the converged solution alone, for they have no fine run. No kernel of this has run on a card; prices of this kind were once 6 times too low.

**What it taught.** (1) The window's ceiling at width 32 was its guessed steps: with the steps and a rough waveform given, width 128 works, on fewer evaluations. (2) Newton over all time forgives wrong guesses: latches started on the wrong side (1.3 V off) still closed in 8 rounds. (3) Rounds are not what a layout pays for. Its solve needs 12 applications a round at width 12 and 48 at 64, each over all open steps: there the wall is the preconditioner in time, and a better guess does not touch it. (4) A stop that is a share of the whole window's residual gets looser as the window grows; a wide window needs one a step.

## The ghost's second line (23 Dec, before any run of it on these circuits)

K1 died on a layout and halved the price on circuits of short blocks. That claim stands or falls on two circuits of that kind it has never seen: `adders_9k`, made for this, eight 32-bit ripple adders of NAND gates at 0.8 V (9,216 transistors, a carry through 64 gates, another supply), and `u_ring_10k`, 190 free rings of 11 to 41 stages (10,000 transistors, letter evaluations' deck). The form is K1's, frozen, at **one** width fixed now: 128. Alive when the middle of its H100 price, the walk paid, is at most 0.6 of today's window's at its best of widths 16, 32 and 64 on **both**, with class `no worse` on both and an end to every run. Over 0.8 on either: dead for good. Between: a gain worth stating, not worth building. Widths 64 and all are counted beside it for information.

**Read, 23 Dec** (`logs/b-ghost2.txt`). Middle of the price at width 128 against today's best (width 32 on both): `adders_9k` 21.7 against 41.3 ms, **0.52**; `u_ring_10k` 10.8 against 16.2, **0.67**. Class `no worse` on both, at most 0.02 of the limit, every run ended. One of two passes, so by its line it is **not alive: a gain worth stating, not worth building**. Waits fell 5.4 and 3.3 times (348 to 65, 143 to 43), evaluations 2.6 and 2.1 times. Free rings need few rounds already, so there is less for the ghost to take. Over the five circuits of short blocks counted (not the layout): 0.43, 0.52, 0.52, 0.67, 0.77. It buys waits; if the card run finds that launches and waits cost more than priced, this line is worth asking again.
