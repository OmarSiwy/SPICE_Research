# Folding on a card, and each step of a solve weighed by its own residual: the lines, before the runs (30 December 2026)

**What.** A circuit with equal parts folds where a card is asked for, as on the host (FO1). And a card's solve, which has one end for the twelve steps of its window, weighs each step's rows by the largest residual up to it: unweighed, a thousandth of what the steps far ahead miss, thousands of tolerances, may stand in the front's rows, and a front solved to a thousandth of somebody else's residual is no solved step.

**Known when this was written.** By the kernels on the host, nine rows of three inverters behind wires: folded and unweighed the card stands 5.7e-5 V from the host's window at a node of 10 mV, five times Newton's tolerance there; weighed it is inside. The kill line on record for this path, "every circuit keeps its bytes", falls with it: the weights move the last digits of BSIM4 on a card.

**The lines.** `digital_pll_use`, `caravel_clocking_use`, `logic_10k`, `sram_10k`, on the RTX 3070.

1. **The host's window is the oracle.** The same steps, accepted and rejected, as `linear=held_factor window=12 bypass=none` on the host, and no watched unknown further from it at any point than Newton's own tolerance, `reltol |v| + vntol`.
2. **A careful run is the judge.** Against the host's loop at `reltol` 1e-6 and a tenth of the longest step, the root mean square and the worst of the watched unknowns: neither over 1.00 of what `main`'s card path has today, but for a hundredth.
3. **The clock.** At most 1.01 of `main`'s card path, the median of the four, in turns under `timed.sh`; none over 1.03. The rounds and the applications are told.
4. **The same bytes twice,** and those of the card's kernels on the host in the tests.
5. **Folding by itself:** the whole circuit's steps, no unknown further off than Newton's tolerance, on the card and on the host. No clock is promised: what is left of a folded circuit is mostly too small for a card.

**Kills it:** line 1 or 2. Line 3 goes to the lead with its number.

## What came (the same day, RTX 3070 and a Ryzen 9 3950X; `answers.py`, `timed.sh`, four cores)

| Circuit | From the host's window, share of Newton's tolerance: `main`, weighed | From a careful run, rms and worst in mV: both | Rounds | Applications | Time |
|---|---|---|---|---|---|
| `digital_pll_use` | 0.002, 0.001 | 0.1218, 3.4995 | 325, 317 | 2,136, 2,183 | 1.002 |
| `caravel_clocking_use` | 0.028, 0.015 | 0.0832, 3.2794 | 407, 398 | 2,335, 2,340 | 0.993 |
| `logic_10k` | 0.001, 0.000 | 0.0570, 1.0316 | 37, 37 | 504, 528 with the operating point's | 1.023 |
| `sram_10k` | 0.011, 0.001 | 0.5538, 20.2963 | 43, 41 | 326, 318 with the operating point's | 0.975 |

The host's own loop and window stand as far from the careful run as the card does, to the last digit written. All five lines hold; the median of the times is 0.998. The clock rests on ten turns of the two short circuits and five of the two long ones, a run of three each, both ALONE.
