# Monte Carlo and mismatch: the plan

What a designer asks: "build this circuit a thousand times, and tell me how my measurement spreads". The owner chose it as
part b, 24 December 2026. This page comes before the code.

How many runs: SkyWater's own script (`test/run_montecarlo.py`, the threshold of a transistor) takes 100, the corpus' deck on
that kit 1,000, ESpice's `.mc` decks up to 4,096. By the rule of a sample, a sigma of n runs is known to 1 in sqrt(2 n): 7%
of 100 runs, 2% of 1,000.

## What the kits write

Both kits draw their numbers with `agauss` and `gauss`, in ordinary expressions behind a switch. No kit has a statistics
block of another kind. The reader evaluates every one of these today, and gives the nominal value.

| | SkyWater 130 nm (`combined/continuous`) | GlobalFoundries 180 nm (`sm141064.ngspice`) |
|---|---|---|
| Between two devices | `mc_mm_switch`, or the corner `tt_mm` | `sw_stat_mismatch` |
| what is drawn, a device | 1 number for 24 kinds of device, 2 for 4, 3 for 3 | 2 for a transistor (11 kinds), 4 to 12 for some others |
| where it goes | `delvto`, `deltox` of a transistor; `rsh`, `r` of a resistor; `is`, `bf` of a bipolar's own card | `delvto`, `mulu0`; `r`; `is`, `bf` |
| Between two chips | `mc_pr_switch` | `sw_stat_global` |
| what is drawn, a run | 36 numbers (`.param`: 10 for transistors, 21 resistors, 5 capacitors) | 71 numbers (`.param` of the statistical section) |
| where it goes | into the cards, through a hundred expressions | into the cards |

So: mismatch moves values of an instance, and for bipolars a card's. Process moves cards. A run that is not nominal is, for
the reader, the deck read with other numbers: nothing new has to be parsed, and `.step` already runs a deck again with
values changed.

## The card

`.mc runs [seed=n]`: the whole deck, that many times. ngspice has no card for it, its users write a loop in `.control` with
`reset`; HSPICE has `sweep monte=n` on an analysis. ESpice's own `.mc runs sigma`, by which every R, C, L and source of a
deck without statistics is scattered by one relative sigma, is read too: ten decks of the corpus ask it.

The switches stay the kit's: a deck that sets none gets the same circuit every time, and a warning says so.

## A draw

A number of its own for every (seed, run, path of the call, place of the function in the text), by a hash; no generator whose
state runs through the deck. Then a run is the same on any number of threads and in any order; run 512 can be repeated
alone (`.mc 1 first=512`), which is what one does with the worst; and a transistor keeps its draws when another part of the
deck is changed. ngspice's own draws cannot be had: they hang on the order of a parse. So ngspice is the oracle of mean and
sigma, not of a run.

`gauss(m, r, s)` is `m (1 + r/s g)`, `agauss(m, a, s)` is `m + a/s g`, `unif`, `aunif` and `limit` as in ngspice's
`xpressn.c`. A `.param` is drawn once, where it is worked out; a call of a subcircuit works its own out, so each
transistor of a kit has its own. The reader shares one circuit between calls with the same values, and must not share one
that has drawn: that is the one place where the reading changes.

## What comes out

- Every operating point and every `.meas` as one table, a row a run: `Monte Carlo`. On the screen per column mean, sigma,
  the least and the greatest and in which run.
- Waves are kept for a deck that measures nothing, as a `.step` keeps them, named `(mc=17)`. With a `.meas` they are not:
  1,000 runs of 5,000 points of 50 columns are 2 GB.
- A run that fails to converge is counted, named and left out of the sums.

## What it costs

A further run of a deck, measured with a `.step` that changes nothing, on one thread of a desk that others used (load 5 to
16; so read them to a digit). A chain of SkyWater's inverters; "transient" is 2 ns with two edges, in steps of 1 ps at most.
With mismatch every transistor has a card of its own, which the second column is.

| | transistors of one size share a card | a card each, as with mismatch | 1,000 runs with mismatch, one thread | the same on 16 workers, if they scale (an estimate) |
|---|---|---|---|---|
| 10 transistors, at rest | 0.9 ms | 3.3 ms | 3.3 s | 0.2 s |
| 10 transistors, transient | 65 ms | 75 ms | 75 s | 5 s |
| 1,000 transistors, at rest | 11 ms | 356 ms | 6 min | 22 s |
| 1,000 transistors, transient | 5.8 s | 8.1 s | 2.2 h | 8.5 min |

The kit is read once, 10 ms. ngspice 47 takes 0.35 s for a run of ten transistors at rest, 11 of them in 3.83 s: it reads
the kit again every time.

Of the 356 ms, 345 are the thousand cards: 0.35 ms each to work out a kit's card and prepare it, though between two of
them only `delvto` differs. That is where step 3 has its worth, 32 times for an operating point; for a transient it is 1.4
times, and threads give more. Lanes: a batch of 8 runs of one topology shares its order and its walk over the matrix; what
that gives is not measured, for the core has no lane with instance values yet.

## The order

1. The reader alone: draws, the card, the table. Runs one after another. *Held by:* mean and sigma of closed forms (a
   divider, a source; the threshold of SkyWater's transistor, whose sigma the kit writes as `A / sqrt(w l)`), ngspice 47's
   own loop on the bench of the kit's script within the error of a sample, the same bytes on 1 and 8 threads, and one run
   repeated alone.
2. Runs side by side, one a worker, each on one thread. No contract changes; a deck is read once and built by each.
3. What the core could give, asked for only when 2 is measured: a card with values of its own per instance. Today each
   transistor that differs by a millivolt has a card and a batch of its own, so 10,000 transistors with mismatch are
   10,000 batches. `delvto`, `mulu0` and `deltox` as columns of the instance would make them one again, and then runs
   are lanes of one batch.

Not in it: `.dcmatch` (7 decks), which answers the same question for an operating point from one solve and the
sensitivities (request 78); correlated draws; yield by importance sampling.
