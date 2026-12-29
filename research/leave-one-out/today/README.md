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

## A criterion for `budget`, written before its first run (29 December, 06:23)

After the first round (below) `budget` alone may not go: four circuits of eight are 7 to 14% slower without it on one core. Two are 10 and 21% faster. Of the counts a run already has, the iterations a step takes tell most of it over 48 decks that replay (`screen.py`): at 2.16 and below all four are faster without the budget (0.795 to 0.996 of the instructions), from 2.26 on 34 of 44 are slower. The share of transistors awake tells nothing: `filter_bank_1k` 0.795 at 40% awake, `sram_10k` 1.094 at 41%.
So the trial's criterion: from the sixteenth accepted step on ngspice's own test, and nothing learnt, while the run so far took at most 2.2 iterations a step. What the budget knows of a transistor evaluated meanwhile counts as unmeasured.
It is judged by line 3 as it stands and by one more: no deck of the 48 takes over 1.02 of its instructions with it.

## What came out (29 December 2026, Ryzen 9 3950X, `main` 1cc14f34)

**Both stay. `guess` by line 1, `budget` by line 3; the pair falls with `guess`; the criterion misses its line and is dropped.** Nothing in `src/` changed.

**1. Accuracy.** 38,897 runs on 97 circuits, the five of Meyer's kind left out; three say nothing (`pll_1k`, `crystal_oscillator`, `n_sampler_100`). Rms over that with everything in, mean over families ([every circuit](kinds.txt)):

| Without | ngspice's mode | Replay pinned | No pin, as a user has it |
|---|---|---|---|
| `guess` | 1.006, over 1.10 on 14 of 88 | 0.999, none of 86 | 1.002, **over 1.10 on 11 of 88** |
| `budget` | - | 0.993, none of 86 | 1.000, none of 87 |
| both | - | 0.990, none of 86 | 1.002, over 1.10 on 11 of 88 |

- **`latch` holds `guess`**, one of the five built to break skipping: 0.88 to 1.07 mV rms, 5.6 to 6.9 mV at worst. With it `adder_monte_carlo` 1.18, `opamp_open` 1.32, `opamp_loop` 1.22, `tran_post_200` 1.14 and six of rings: four at 1.11 to 1.27, and two at 0.6 and 0.7 V at 2.5 and 3.0 times, of 5 and 21 uV. Better without it: `w_tank` 0.19, `snap` 0.84, `cell_corners` 0.86.
- All eleven publish the point before Newton's last update, as every circuit under 500 transistors does. Where replay runs and the point after it is published, the guess moves no error over 1.10. A reading: what is left of Newton's error is then second order in the last update, and no longer of the first.
- **`budget` holds none of the five:** 0.999 to 1.000 each, on the same steps, and the test in its place did skip: four evaluate 0.52 to 0.91 of the transistors that the budget does, `crowd` 2.4 times as many. The worst of all circuits is under 1.02; `opamp_open` has 0.73 of its error.
- `soi_ring` ends as `failed` with replay pinned, with either piece or without: the pin's, not the trial's.

**2. Instructions without `budget`,** one worker: 0.978 on the mean of the five circuits that meet it as they come, 0.991 on the eight unfolded; the error of each equal or, on `filter_bank_1k`, a third. The same bytes on four cores as on one. The ledger's 120 lines: 22 of those counted on one worker move, 0.877 to 1.116 ([list](ledger.txt)). The 48 decks that replay by default: 0.795 to 1.243, fourteen under 1 ([screen](screen.txt)); the layouts pay for it, `digital_pll_use` 1.17, `caravel_clocking_use` 1.13.

**3. The clock without `budget`,** median of 15 turns on one core and 18 on four (`drawn_10k_2ns` 5 and 6); the copy within 0.8% on one core, and on four within 0.8% but for `drawn_10k_2ns`, 2.7%, which decides nothing:

| | `logic_10k` | `drawn_10k_2ns` | `logic_10k_awake`, unfolded | `pll_settled` | `filter_bank_1k` | `ring_10k`, unfolded | `sram_10k`, unfolded | `tran_chain_10k` | Mean, unfolded | As they come |
|---|---|---|---|---|---|---|---|---|---|---|
| One core | 1.068 | 0.978 | 0.898 | **1.128** | 0.790 | 1.105 | **1.137** | 0.986 | 1.004 | 0.983 |
| Four | 1.032 | 0.979 | 0.913 | **1.079** | 0.847 | 1.085 | **1.117** | 0.989 | 1.001 | 0.982 |

The means hold their line. The line of a single circuit does not: `pll_settled`, which does not fold, takes 1.13 and 1.08 of its time without the budget, `sram_10k` and `ring_10k` unfolded as much. As they come those two and `logic_10k_awake` are folded, and there nothing replays: the budget costs and saves nothing.
To learn costs about a fifth of an evaluation (estimated from the instructions of `logic_10k_awake`), so the budget pays where it saves more evaluations than that: `pll_settled` 741,000 for 1,173,000, but `logic_10k_awake` 2,094,000 for 2,063,000.

**The criterion** ([patch](pick.patch), on top of the first): `filter_bank_1k` 0.799 of its instructions, `sense_amp_column` 0.981, and it missed its own line on three decks: `tran_chain_10k_rail` 1.057, `sram_10k` 1.026 twice. A run's count so far is not its count at the end: both take few iterations a step at first and more later. So it was not clocked. No other limit was tried, for it would have been found on the decks that judge it; one circuit of the twelve would gain.

**Not tested:** the budget's code really gone. The trial still keeps and writes its three weights and three ways a transistor, so its times without it are a little too long; the evaluations, by which it loses, are not. More cores than four; the card; SkyWater's cards in line 1; `guess` by the clock, since line 1 ended its question; `guess` left out only where the point after the last update is published, which line 1 would allow.

**Run again:** `switches.patch` on 1cc14f34, `programs vs-driver -Dmodels=all`, then `trial.py` and `screen.py` as their heads say (`clock.jsonl.xz`, `twelve.jsonl.xz`: the runs of 2 and 3).
