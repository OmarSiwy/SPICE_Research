# One loop a step, and the patches: counted, built, timed (letter c, 23 Dec)

Lines and readings in the order they were written: [c-lines.md](c-lines.md). Programs: `r7c-one.cpp`, `r7c-rate.cpp` (counts), `a-one.cpp` with `engine/one/` (the timed one). (c) counted on runners, (m) measured at home, (p) priced.

**In short.** The bet is lost. The one loop makes 0.76 and 0.80 of candidate A's directions on the two layouts in use, where 0.7 was asked and I had guessed a half. The patches passed their line in counts and gain nothing by the clock. What is left is a stop of a few lines: the loop 1.05x faster on both layouts and logic_10k, no gain on sram_10k.

## The method, and why it is not the chord or Anderson

Flexible GCR over a whole step. Its residual is replaced by the true one between directions; the step's directions are kept, their images brought exactly to the present matrix through the awake transistors' cells. Chord and Anderson took one full evaluation for each application and guessed the matrix from differences; here a refresh evaluates awake transistors only, comes about three times a step, and every image is that of the exact Jacobian. Kept as they were: Newton's test, the published updated point, ce-budget's test of each transistor, each device's own cells read in every refresh.

## Counts (c), against candidate A's solve

A direction is a sweep; a refresh is a round: test, evaluate the awake, assemble, residual.

| | `digital_pll_use`: directions, refreshes a step | `caravel_clocking_use` | logic_10k | sram_10k | ring_10k | c_chip |
|---|---|---|---|---|---|---|
| Candidate A | 25.4, 3.04 | 21.4, 2.84 | 16.1, 2.83 | 8.7, 2.35 | 12.2, 2.37 | 19.3, 2.35 |
| **One loop** (judged) | 19.3, 3.23: **0.76** | 17.1, 3.09: **0.80** | 0.75 | 0.77 | 0.73 | 0.79 |
| without the kept space | 20.0, 3.24: 0.79 | 17.5, 3.04: 0.82 | 0.76 | 0.86 | 0.79 | 0.82 |
| second form: stop wherever ngspice's test refuses | 21.2, **4.04**: 0.84 | 16.7, 3.05: 0.78 | 0.75 | 0.84 | 0.78 | 0.79 |
| One loop with patches | 15.0, 3.26: 0.59 | 13.1, 3.19: 0.61 | 0.65 | 0.74 | 0.69 | 0.60 |

| Line | Result |
|---|---|
| Directions at most 0.7 on both layouts | **failed**, in both forms |
| Evaluations at most 1.15 | held: 1.005 and 1.002 on the layouts, 1.044 at worst (chain_analog) |
| Steps and rejections equal | held on all 24 circuits of the judged form, and on 7 more of the second |
| Added error inside ngspice's own distance | held, 0.107 of it at worst (opamp_open) |
| Patches on top add 1.15x | passed: 1.28 and 1.30x. They add, they do not eat the same gain |
| Patches alone, on circuits they had not seen | passed: 1.18 and 1.25x on the toggling layouts, iterations within 0.2% |

## The price of a direction and of a refresh, and the clock

One core. EPYC 7763, from a-timed's parts (m, matrix batch): a direction 63 us; a refresh 170 us without its evaluations. Our Xeon: about 45 us and 200 us. So a refresh is 2.7 directions there and 4.4 here. Priced on the EPYC, `digital_pll_use` goes from 3,312 ms to about 2,990 with the stop alone (p).

a-one has a-timed's bits with its switches off, on eleven circuits. Gain of the whole loop over it, medians of 15 pairs, alone on the Xeon (m; quartiles for the first column):

| | `digital_pll_use` | `caravel_clocking_use` | logic_10k | sram_10k | Line |
|---|---|---|---|---|---|
| Patches | 1.00 (1.00 to 1.04) | 0.94 | 0.95 | 0.98 | 1.05: **failed** |
| Stop and patches | 1.09 (1.01 to 1.13) | 0.95 | 1.01 | 0.99 | 1.10, none under 0.98: **failed** |
| **Stop alone** | **1.05** (0.98 to 1.09) | 1.06 | 1.05 | 1.00 | 1.05, none under 0.98: just met |

The linear part alone gains 1.23, 1.18, 1.19 and 1.13 with the stop. The patches make a direction about a quarter dearer (45 to 57 us on `digital_pll_use`): 14% of the rows are compared, refilled and applied one by one, beside a sweep that runs sixteen rows at once.

## What it taught

1. **Work cut into rounds is not saved.** The second form cut the first two rounds to 5.3 and 6.6 directions and got 5.7 and 3.8 in the rounds behind. A step needs its five decades, and each restart gives away what the Krylov space had learned.
2. **Keeping the space is worth 3 points** on the layouts and moves four times as many vector places as the plain directions of a run without it. The hard directions belong to the residual that is new, not to the one before.
3. **Knowing that a round will be refused is not a reason to leave it early.** On `digital_pll_use` round 2 is accepted once in 1,013 steps, with no update over 3 tests (which test refuses it, a voltage or a source current, I did not count). Stopping it early for that cost a fourth round a step.
4. **Counts misled me again**, as they did the thinned inverse: 1.28x fewer directions, 1.00x in time. Entries reached through lists cost several times those in slices.
5. My 13 directions a step came from the first round alone. That was a guess written like a price.

## Not known

The stop's 1.05 has no margin: its lower quartile on `digital_pll_use` is under 1. It was timed on one machine and one thread, and on several threads it is not built (the test needs no meeting of its own). On small amplifiers it costs 17 to 28% more rounds; candidate A solves those exactly, so it should stay off there. Patches in slices, chosen once a step, might gain some percent (a guess); I would not build them.
