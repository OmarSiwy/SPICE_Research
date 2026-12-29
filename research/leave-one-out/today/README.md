# May `budget` and `guess` leave today's `main`?

[The record beside this one](../README.md) speaks of 7040abab. This is the same question put to `main` 1cc14f34, which folds equal parts, for two of its pieces and for both together:

- `budget`: what replay may leave out is bounded by a budget per node ([ce-budget](../../../docs/research/verdicts/04a-steps-and-skipping.md)). In its place ngspice's own test of `reltol` and `vntol`, along the same linear model.
- `guess`: a step's first iterate lies on the line through the last two points ([r3-pred](../../../docs/research/verdicts/03-operating-point-and-newton.md)). In its place the last point.

`switches.patch` on 1cc14f34 makes the trial's program, which is never merged: the variable LEAVE names what is out. The two are measured by one program against itself.

## The lines, committed on 29 December 2026 before any run

**1. Accuracy, no clock.** The circuits of `research/kinds/circuits.tsv`, the five built to break skipping among them, each against its careful run, 40 pairs of runs at which the four tolerances move together from 0.999 to 1.001 and the time grid with them. Four settings, each with the piece and without it: ngspice's mode (`A` of `research/kinds`; there only `guess` acts), replay pinned (`C`), no pin (what a user gets), and both pieces out of the last two.
A piece **stays**, and its question ends, if without it

- a run is refused or does not end that ends with it; or
- on one circuit the rms or the worst error is over 1.10 times that with it, by two standard errors, in one of the settings; or
- the mean over all families is over 1.02 in either, by two standard errors; or
- on one of the twelve circuits of the record beside this one the error by `final.py`'s judge is over 1.10 times, or wrong by its rule.

A circuit under 10 uV rms on both sides says nothing, nor does one whose error eight times the care does not lower, as in `research/kinds`; Meyer's kind is left out there, and here.

**2. Instructions**, one worker. The twelve circuits as they come and, those that fold, with `.option fold=0` as well; the ledger's lines beside them, which decide nothing but name what moves. A piece goes on to the clock if the geometric mean over the circuits that meet it is at most 1.02 without it, as they come or unfolded. Or, for a criterion, if at least two circuits take under 0.95 without it. Else it stays.

**3. The clock**, one core and four, seconds without the piece over seconds with it, the control beside it. A circuit counts once as it comes; the unfolded ones are a second mean, for a user's circuit seldom has equal parts.

- **It goes** if both means are at most 1.005 on one core and on four, and no circuit is over 1.05 beyond what its control shows.
- **A criterion** is worth its line if with it both means are at most 0.98 on one core or on four and over 1.00 on neither, and no circuit is over 1.02 beyond its control. It reads a count that is there already and adds nothing to a transistor.
- **Else it stays.** A mean between the lines after two rounds is "stays, undecided by so much".

**Both together** go only by the same lines, measured as a pair.

## A criterion for `budget`, written before its first run (29 December, 06:35)

After the first round (below) `budget` alone may not go: four circuits of eight are 7 to 14% slower without it on one core. Two are 10 and 21% faster. Of the counts a run already has, the iterations a step takes tell most of it over 48 decks that replay (`screen.py`): at 2.16 and below all four are faster without the budget (0.795 to 0.996 of the instructions), from 2.26 on 34 of 44 are slower. The share of transistors awake tells nothing: `filter_bank_1k` 0.795 at 40% awake, `sram_10k` 1.094 at 41%.
So the trial's criterion: from the sixteenth accepted step on ngspice's own test, and nothing learnt, while the run so far took at most 2.2 iterations a step. What the budget knows of a transistor evaluated meanwhile counts as unmeasured.
It is judged by line 3 as it stands and by one more: no deck of the 48 takes over 1.02 of its instructions with it.
