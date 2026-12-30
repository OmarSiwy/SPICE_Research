# Harmonic balance on circuits of 1,000 to 100,000 devices: the lines, written before the trials ran (28 December 2026, 17:50)

Counted on build-periodic b1cfc62a (P16 to P21), ReleaseFast. The decks are the public suite's `hb_amplifier_*` and the 64 of `research/balance/decks.py`. "Today" is that commit.
Instructions, one thread; where a time is asked, pairs in turns, the least of each. An error is over the swing of a column.

**What was counted first** (`logs/phases-today.txt`). 450 evaluations a transistor: 4 rounds of 65 samples and 190 in the run in time that checks the answer. In the first round all 65 samples are the operating point.
Harmonics fall by themselves: 1e-5 of the swing at the 8th, 1e-7 at the 16th, 1e-13 at the 32nd. Six phases (assembly, `C` and charges, factor, solve, `G v`, `C v`) take 38% of the time with 8% of the instructions.

**A. Lanes read in the order they lie (hb-order).** Those six go through the whole matrix once for each 8 of the 65 samples or 33 harmonics, 520 bytes from one read to the next. Either all samples of a row at once, or
a factor for each 8 harmonics with planes of its own. Holds if every byte stays, the phases touched take at most 0.5 of their time on `hb_amplifier_10000` and `_100000`, and the whole run at most 0.85.

**B. The samples grow with the rounds, and the last residual is the check (hb-grow).** From the operating point one evaluation for all samples; then 17 samples; if the harmonics there fall fast enough, rounds of 17 until a step is small, then the residual
on 65 (or 33) samples of the wave between them, which nothing was fitted to, and one more step from it: how far that step goes is the error of what was found. Else today's way from where the first round had ended, with today's bytes.
Holds if (1) no deck that has an answer loses it; (2) a deck that does not take the short way keeps its bytes and pays at most 1.02 of its instructions; (3) an answer of the short way is at most 1e-6 of the swing further from the equations solved with 64 harmonics and `reltol` 1e-9
than today's; (4) what `kept.py` calls wrong is told as often as today; (5) `hb_amplifier_10000` and `_100000` take at most 0.35 of today's instructions and 0.6 of its memory.

**C. The run in time that checks a period begins each step at the wave that was found (hb-known).** Now each step begins at the last point and takes 2.9 iterations. Holds if every warning of `kept.py`'s decks stays, no answer changes a byte, and the check's evaluations are at most 0.6 on the median of the 64 decks.

**D. One evaluation for the first round.** All samples start at one point. Holds if every byte stays; the bound is 64 evaluations a transistor of 450 on the amplifiers, less on circuits of many rounds.

# Results so far, and the one correction of B, written at 19:20 before its run

*Corrected:* the six phases take 33 to 37% of the time on one thread and 44% on four, not 38; and the assembly reads its lanes in order already, so A is about four: factor, solve, `G v`, `C v`.

**A.** The same bytes on the suite's decks at 1 and 8 threads. On the quiet machine after its restart (18:16, load under 8), 10,000 devices, one thread: factor with its filling 42.7 to 15.3 ms, solve 36.9 to 18.8 with the copies, the products 27.4 to 18.6; together 0.49. The run
0.847. 100,000 devices in pairs on a machine at work: 0.76 on one thread, 0.69 on four. **Holds.**

**C.** 64 of 64 answers keep their bytes, every warning stays. The check's evaluations 0.66 on the median, where 14 linear decks without a check count as 1: the line of 0.6 is **missed**. 0.37 on the suite's amplifiers, 0.50 to 0.55 behind smooth waves under a pulse, 1.0 on BSIM4 switches.
(The first run of this table was void: a field of the trial's flow was not set, and programs crashed at random.)

**D.** The same bytes on 64 of 64. With C 0.71 of all evaluations on the median, 0.99 at most; instructions 0.969, 1.14 at most (a linear filter of 12 M). Holds.

**B, first form** (`logs/b-first.txt`). (1), (3) and (4) hold: none lost, 7 of 64 decks take the short way and end within 2e-9 of the solved equations at 0.17 of the evaluations and 0.243 of the instructions; the other 57 have their bytes. (2) is **missed**: 1.046 at most, on one transistor under a pulse.

**B, corrected.** (a) Where a source has corners the short way is not tried. (b) Where 17 samples are too few by a little (the last harmonics between 3e-3 and 1e-1 of the swing), one round on 33 decides: the harmonics at 7 to 8 and at 13 to 16 give the rate, and where that puts the 29th to 32nd under 1e-5
the rounds go on with 33 and the last residual is on 65. The lines are the five of B, unchanged. Besides, to be worth its lines (b) must bring at least three more of the 64 decks to at most 0.6 of today's evaluations.

# After the correction, and one more line, written at 19:28 before its run

**B, corrected** (`logs/b-corrected.txt`). (1), (3), (4) hold again, and three more decks come in at 0.26, 0.31 and 0.35 of the evaluations, as many as were asked: a Gilbert cell, a switched capacitor, the amplifier at 0.3 V. 10 of 64 grown, evaluations 0.19 and instructions 0.31 on their median.
(2) is **missed** again by the letter: 1.093 at most, on circuits of 9 to 110 M instructions; evaluations are never more than today's. `hb_amplifier_100000` in time, one thread: 0.18 of main 7cb4ef76. (5) in part: instructions 0.19, memory 0.79, **missed**.
600 circuits drawn at random (`drawn.py`, `logs/b-drawn-600.txt`): 385 grown at 0.194 of the evaluations, none lost, none further off by 1e-6, none untold; 215 with their bytes. `kept.py` says the same lines to the digit with and without the switches.

**E. What the first worker still did alone, handed out (hb-owner):** means, right-hand side, scaling, the sums of the Krylov space in blocks added in order, acceptance by sample, the measures; and all workers woken. Same bytes at 1, 3 and 8 threads. Its line: at least 4 times on 8 cores over one at 100,000 devices.

**F. Harmonics in eights (hb-eights):** 7 and 15 harmonics in place of 8 and 16, so that 8 and 16 lanes fill their vectors, 15 and 31 samples; and the low level's memory given back before the next is taken. Holds if every deck and drawn circuit that takes the short way still does, or as many do, (1), (3) and (4) of B hold,
factor and solve take at most 0.7 of their time in B, and `hb_amplifier_100000` at most 0.6 of today's memory.

# The end, 28 December 2026, 20:00

**A, corrected.** Alone on the machine (`logs/alone.txt`) factor, solve and products take 0.43 of their time at 100,000 devices and 0.57 at 10,000, the run 0.83 and 0.92 by the phases, 0.84 and 0.94 whole: the line holds at 100,000 and is **missed at 10,000**. The "holds" above came from a machine at work.

**E.** The same bytes at 1, 3 and 8 threads. 888, 540 and 482 ms on 1, 4 and 8 threads at 100,000 devices: 1.8 times for a line of 4, **missed**; by the first worker's instructions it is 3.6 to 4.1 (`logs/e-phases.txt`).

**F.** As many decks take the short way, (1), (3) and (4) hold, but `hb_amplifier_*` goes on to 65 samples: 127 evaluations for 68 and 1,860 MB. **Missed.** The low level's memory given back, by itself: 1,008 MB of 1,460, 0.69 for a line of 0.6, **missed**.

**All together,** alone on the machine, main 7cb4ef76 and then the trials: 100,000 devices 4,502 and 888 ms on one thread, 3,072 and 540 on four, 3,089 and 482 on eight; 10,000 devices 378 and 88, 249 and 53, 250 and 51; 10,000 all unlike 577 and 121, 338 and 79, 336 and 73.

**Small signals about such a period** (`about.py`): `.pac` within 6.1e-6 of a column and `.hbnoise` within 3.6e-8 on 14 decks, 0.31 to 0.41 of the instructions on amplifiers and a switched capacitor.

**The files.** `trials.patch` applies to main 7cb4ef76 and holds everything, with counters: A without a switch, `HB_ONCE`, `HB_KNOWN`, `HB_GROW`, `HB_CREW`, `HB_EIGHTS` = 1 for the others. `growth.py` judges on the 64 decks, `drawn.py` on circuits drawn at random, `about.py` small signals, `ticks.py` times phases, `whole.py` whole runs.
The bytes with `HB_CREW` are its own: sums in blocks.

**Later that evening.** hb-grow waits for the owner: two active patents lie near, claim by claim in its verdict. No form of it takes a count from a run in time, and none is to. A, C, D and E choose no count of harmonics.

# C once more, 29 December 2026: the wave hides what it is to judge

The lead asked before the build whether a run begun at the found wave can agree with it for that reason alone. `fooled.py` holds circuits with several answers a step, or whose period does not last, and draws bistable ones at random. Its line, the lead's: no circuit that main warns of passes in silence.
**The wave misses it:** 7 of 1,850 on 8,000 drawn circuits, seed 3, and one of 311 on another 1,500; none of the 64 decks and none of the list of 391 showed it. **The run's own points hold it:** 0 of 3,655 on two samples of 8,000. By form, on the amplifiers' check: 194 iterations from the last point, 71 from the wave, 80 from up to six points. `logs/g-fooled.txt`; every form tried is in `guesses.patch`, on 829ff774, chosen by `HB_FIRST` and `HB_SECOND`.

# For whoever comes after (29 December 2026, build-balance)

1. On main since 1e002c26: P22 (`Balance.evaluateOnce`), P23 (`eights.zig`, `rows.zig`, `spectral.Cut`), P24 (`ahead.zig`, `Flow.foretells`). 100,000 devices 4.46 to 3.10 s on one thread, 3.10 to 1.83 on eight: `logs/h-clock.txt`.
2. The same bytes are the test: `bytes.py <before> <now> [threads]` runs 236 periodic decks through two programs, 49 of which neither answers. It takes some minutes; run it on one and on four threads.
3. Whoever touches the check behind `.hb` runs `fooled.py`, `list` and `drawn` with 8,000 and two seeds. The 64 decks agree with anything, and a check that knows the wave agrees with the wave.
4. An eight with a harmonic that has left the order begins anew each round. Keep its planes and the last digits move; `tests/steady.zig` draws matrices that show it.
5. A new field of `Flow` or `Balance` is set in `init` by hand, for both begin as `undefined`.
6. Four threads and eight take the same time, for the plan wakes four. What the first worker does alone is hb-owner, and its sums in blocks move bytes once.
7. Where the time of a run goes was last measured in the trial (`logs/alone.txt`), not on what is built. Measure it again before the next idea.
8. The factors of `.pac` over 129 samples and shooting's map still read their lanes as `.hb` did. `Eights` takes any count of harmonics, but its solve is forward and its transforms are for real waves.
9. `Flow.foretells` serves the check alone, with one lane. The periods of `.pss` and an oscillator's way in begin their steps at the last point; not tried there, and every byte would move.
10. `.hb` says nothing of a period that does not last (ISSUES.md, with what a check would need). hb-grow waits for the owner.
