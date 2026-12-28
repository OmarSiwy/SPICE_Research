# The lines of the periodic path, written before any of its trials ran (28 December 2026)

Counted, not timed: instructions of a run less those of the same deck's `.op`, one thread, ReleaseFast, on main 230f9ee8. "Today" is `logs/today-*.txt`.
The circuits are `decks.py`. An error is over the swing of the column, against `.pss` of 4,096 steps or a formula.

**A. The transforms in lanes, each sum in the order it has.** `spectral.zig` turns samples into harmonics by a division a product.
Holds if every answer has the same bytes, `.hb` on `hb_amplifier_1000` takes at most 0.50 of today and `.pac` about it at most 0.35. Else closed.

**B. A fast transform (n log n), and D applied through it.** Decided by what A leaves, no trial: built only if the transforms and `derive` are still over
a tenth of `.hb` at 65 samples or over a third at 129 and more. Then its line is that share halved.

**C. A ladder of harmonics:** the balance solved with 8 (or as many as are given out), then with twice as many from the last answer, until what is given out
moves by less than a millionth of its swing and the last quarter of the harmonics is under a hundred thousandth of it; at most today's number. Where it ends
by itself no run in time follows (P15 is asked where it does not). Holds if, over the decks that today's `.hb` ends on, (1) no answer is further from the truth than
today's by more than 1e-6 of the swing; (2) what `kept.py` calls wrong (over 1%, untold, or told under 0.1%) is no more often wrong than today; (3) the
evaluations a device, the check among them, are at most half of today's on the median of the driven nonlinear decks; (4) no deck takes over 1.25 of A's instructions.

**D. The march behind the mean inside `.hb`'s Newton** (r3-S7, which `.pac` has). Holds if the instructions over A's are at most 0.7 on the median of the
decks with 15 or more Krylov steps a round today, and at most 1.05 on the others where it is chosen by a count known before the solve or during it.

**E. All steps of a period at once** (cA08-ms on the difference grid, the march its solver) or **matrix-free shooting** (cA08-mf) in place of `.pss`'s dense update.
Holds if from 300 unknowns up the better of the two takes at most a fifth of today's `.pss`, on small circuits at most 1.1, with the same orbit to `reltol`.

**F. One Krylov space for all frequencies of a sweep.** Holds if the preconditioned products summed over 41 frequencies are at most a third of today's on
the median of the decks of `small.py`, to the same 1e-12.
