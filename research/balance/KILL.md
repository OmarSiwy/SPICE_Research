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

# Results so far, and three more lines, written at 12:50 on 28 December before their runs

**A.** Same bytes on 62 of 62 answers of `.hb` and 14 of 14 small-signal ones. `.pac` 0.331: holds. `.hb` on `hb_amplifier_1000` 0.548: the line of 0.50 is
**missed**. 0.50 on the median of all decks. **C.** Lines 1 and 2 hold; line 3 is **missed** (1.02 on the median: it ends by itself only on smooth waves, 0.21 to 0.52
there) and line 4 too (1.34 at most), after its one correction. **D.** 0.28 on the median of the 21 decks with 15 steps a round or more, 0.01 at best: holds. On the
others 1.066 at most, on three linear decks of 1.2 M instructions where nothing marched (the trial's own allocations): over 1.05 by the letter.

**G. A period in time as the start,** where Newton has not ended after 8 rounds from the operating point: one period of the flow in as many steps as there are samples.
Holds if, against D, the evaluations a device (the start's among them) are at most 0.6 on the median of the decks with over 12 rounds, no deck that ends today is lost, and
decks of 8 rounds or fewer keep their bytes.

**H. The march in independent segments,** each from rest, so that they are lanes or tasks. Holds if with 8 segments the Krylov steps are at most 1.4 of the whole march's on
the median of the hard decks. (Ten decks were seen at 4 and 8 segments before this line: 1.03 to 1.40. The line is for all 21, and for 16.)

**E, counted first:** the Krylov steps on `I - M` with the engine's own period map `M` of every deck of `shoot.py`, to a thousandth of the mismatch. Matrix-free shooting is worth
building if they are at most 20 on the median and at most 40 from 300 unknowns up.

**G.** 1.09 on the median: **missed**, closed. **H.** 1.24 at 8 segments: holds; 1.53 at 16. At 8 one deck of the 21 (the BSIM4 switch on 20 fF, 32 harmonics, 28 rounds with the
whole march) no longer converges. **E.** Counted, 1 to 6 Krylov steps (`logs/e-krylov.txt`), and built as a prototype: 0.034, 0.035, 0.011 and 0.078 of today's `.pss` from 300
unknowns up, 0.48 to 0.98 below, the same orbit: holds. The largest difference, 3.4e-3 of the ripple of a rectifier with a slow output, is under `reltol` of its level.
*Corrected:* the buck converter has no answer by `.pss` either (`logs/today-pss.txt` says so); a message of mine to the lead had it otherwise.

**B.** After A and D the transforms and `derive` are 27 to 29% of `.hb` at 65 samples and 63 to 66% at 129 and 257 (`logs/b-shares-after-a-and-d.txt`): over both limits, so it stays open. A kernel
alone (`fast_transform.zig`) takes 0.18, 0.13 and 0.10 of the products of rows at 75, 135 and 225 samples: its line, that share halved, holds there; it was not run in the core.
**F.** 0.23 of the products on the median at 41 frequencies, 0.08 at 121, errors no larger than today's but on the ring mixer (1e-11 for 4e-12): holds, counted in numpy on the core's own matrices.

**The patches,** each against the tree of this branch (6a54b8a3 under `src/`): `a-lanes.patch` alone is what would be built, and `test-solver`, the suites' `balance.`, `steady.` and
`periodic` tests and the style check end with 0 on it (`research/hotpath/linear`, which no build step names, still makes the old table). `counts.patch` prints rounds and steps.
`d-march.patch` holds A, the counts and the march (`BAL_MARCH`, `BAL_SEGMENTS`); `g-start.patch` that and the start; `c-ladder.patch` A and the ladder; `e-free.patch` the counts and shooting by
products (`BAL_FREE=1`; one driven lane); `dump.patch` the counts and the matrices for `krylov_shooting.py` and `sweep.py` (`BAL_MAP`, `BAL_ORBIT`).
