# Fewer steps at the same error, by instructions (28 December 2026)

What is asked: how much of a transient's work is saved if a program is told an error and not a longest step, and whether anything better than ngspice's rule is worth building. The campaign judged this by iterations; since then an evaluation costs a tenth, and replay leaves out what rests.
`front.py` turns the built program's own knobs (7040abab, one thread) on 36 circuits of 12 kinds, 31 of 10 kinds judged. Nothing in `src/` was changed. Work is the loop's instructions, set-up and operating point taken off.

## The references, checked before any saving was read

Ours: a sixteenth of the longest step, tolerances a hundredth (a tenth on `logic_1k_rc`, where the program stops at a hundredth). Against ngspice 47's own careful run it lies within 1.6% of the error of the default run, `pulse_train` 2.8%; `clocktree`, `logic_1k_t50` and `logic_1k_rc` have none that keeps the same nodes.
Left out of every verdict, and named: `crystal_oscillator` (the two careful runs differ by 39% of what is judged), `load_switch` and `charge_pump` (15 and 11%, and no shorter step lowers their error), `lc_vco` and `colpitts` (at the defaults the phase is lost, rms 0.5: no error there is equal to another).

## The line, committed when the runs were made and their errors at the defaults known, but no saving read

Families: *cap*, the longest step times 4 to a quarter; *free*, no longest step, `trtol` 7 to 0.03; *charge*, no longest step and `chgtol` 1e-16, so that the test acts on a gate, `trtol` 70 to 0.2.
Work at equal error: a family's instructions at the error of the default run, read off its curve in logarithms; of the rms over all nodes and the worst node's, at the run's own points and along the lines between them, the reading that saves least counts.

1. *A free step at equal error* is worth a prototype if one family takes at most 0.85 of the default's work on the geometric mean over kinds, and no kind over 1.00.
2. *As a default* it needs one setting for all circuits with no circuit over 1.05 of the default's error: nothing may become less accurate than ngspice.
3. *As an option told an error* it needs that the error asked for is the error made, within a factor of 3 either way on nine circuits of ten.
Under 3% everywhere closes an idea.

## The bounds ([front.txt](logs/front.txt), 660 runs)

- **Line 1 is missed.** Without a longest step the default's error costs at least 1.14 of its work on the mean over kinds, 1.13 with `chgtol` 1e-16, where 0.85 was asked: logic 1.34, wires 1.52, ring 1.46, FinFETs 1.90, the layout 1.51. Less only for amplifiers 0.58, memory 0.73, sampler 0.87. The first reading said 0.25 for amplifiers: twelve curves ended above the default's error and were read as if they had reached it; seven tighter settings closed all but `filter_bank_1k`'s, `opamp_loop`'s and `opamp_two_stage`'s.
- **Line 2 is missed** by every single setting. The mildest that saves anything, `trtol` 0.3 without a longest step, saves 2% and is over 1.05 of the error on 19 of 31; `trtol` 1 saves 25% and is over on 22, the longest step doubled 29% and 28.
- **Line 3 is missed.** At one setting the errors made spread over two orders of magnitude; at best 18 of 31 circuits lie within 3 times the median. ngspice's knobs cannot be told an error.
- **What an asked error would save, the best knob of each circuit known beforehand:** 0.73 of the default's work at 1% rms, 0.84 at 0.5%, 0.98 at 0.1%, 1.74 at 0.01%. Three of four amplifiers 0.12 to 0.23 at 0.1%, the fourth, `chain_analog`, 2.02; chains, trees and wires 0.23 to 0.47 at 1%; circuits that are over it today cost more.
- **The clock tree that began this:** with no longest step at all 52 points for 265, 0.21 of the work, at 33 to 63 times the error; at equal error 0.95.
- **What holds the steps,** mean of 31: the longest length 56%, the growth behind a corner 24%, a corner ahead 12%, the truncation test 8%. On logic with many edges and on the layout corners hold 70 to 97%.
- **Refused steps, not looked for.** Of the 103 transients of the coverage table that end (held-out ones not opened) 18 refuse over 5% of the steps they try and 10 over 10%: `soi_ring` 34%, `pchip` 23%, `ecl_chain_1k` 21%, `g1310` 20%, `mux8`, `smult20` 19%. ngspice's rule takes the whole of its bound as the next step. Half the longest step on `soi_ring` has no refusal, 0.72 of the work and 0.61 of the error.

## The second line, committed before the patch is built

Two trials behind a patch of the core that stays a patch (`trial.patch`), at one thread, by instructions, each at five tolerances from 0.999 to 1.001 and averaged.

**A margin.** An accepted step held by the truncation test is followed by `safe` times the bound, not the whole; what is accepted does not change. `safe` 0.95, 0.9, 0.8, 0.7, one for all circuits. Judged on the 31 circuits and on those of the table that refuse over 5%.
Worth building as the default if at one `safe`: the circuits that refuse over 5% take at most 0.90 of the work on the geometric mean; no circuit over 1.03 of its work; none over 1.02 of its rms error at its own points or along the lines.

**A known grid,** the bound of every estimator and controller. The engine is given its points beforehand, spread so that each step makes the same error by the third derivative of the careful run, corners landed on, at several counts of points. If at the default's error it saves under 1.2 times on the mean over kinds, no better estimate and no better controller is worth a line, and Soderlind's filters, embedded pairs and a global goal are closed with that number for the trapezoid.

## Result of the second line ([second.txt](logs/second.txt))

**The margin is out, by every condition.** 45 circuits, 1,125 runs. Best at `safe` 0.9: the circuits that refuse over 5% take 0.964 of the work (0.90 asked), `soi_ring` 0.87 and `colpitts` 0.88 alone more than a few per cent. At every setting some circuit is over 1.02 of its error; `gm17` 7 times. `smult20`, `chip2` and `pc_frame` were stopped unread, over a minute a run on a full machine, when the error had already failed at every setting.

**The known grid is over its line, so estimators and controllers are not closed; for the circuits we are after they are.** The first run was void: a divided difference behind a corner, where the careful run steps 1e-16 s, was rounding, 1e40 for a third derivative, and the points lay there. The derivative now comes from a cubic fitted over a sixth of the longest step.
Today's own points fed back as a known grid give today's error in every digit for 1.001 to 1.009 of the instructions (eight circuits), so what follows is the grid's doing.
| Work at today's error, 23 circuits | all kinds | logic | wires | memory | amplifier | sampler | ring | FinFET | bipolar |
|---|---|---|---|---|---|---|---|---|---|
| as committed, equal error at each step | 0.73 | 1.03 | 0.86 | 0.54 | 0.43 | 0.74 | 0.69 | 0.93 | 0.78 |
| the least of some 100 grids a circuit, by hindsight | 0.68 | 0.90 | 0.76 | 0.55 | 0.33 | 0.69 | 0.75 | 0.91 | 0.74 |

The second row was added after the first was read, and can only flatter: the start behind a corner was too long, since the wrong charge current that backward Euler leaves is carried on by the long steps behind it. It is no proof of a least: a goal at one instant is not in it, and a few circuits end at the edge of what was tried.
On logic and FinFETs a tenth is all there is with the answer known beforehand; the trapezoid needs its points there.

## The third line, committed before its runs: a third order at today's prices

`c-ros3p` (one factor, three solves, two evaluations a step, no Newton) stands as taken for accuracy, on prices of an engine without replay. Asked here: its cost at the error of today's default run.
The testbed counts both sides on 47's steps: today's algorithm as `ce-budget` with `ce-publish`, and `c-ros3p` at `loose` 25, 60, 150, 400 and `cap` 1, 2, 4, the cheapest that reaches the error, by hindsight. The counts are priced by the shares of today's instructions (`shares.py`) circuit by circuit: evaluation by evaluations, a values-only one at 0.75; assembly by evaluations a round; factor and solve by their numbers; the rest by steps.
Twice: *replayed*, as if it left out the same share of evaluations as today's loop does, and *full*, as the testbed runs it.
It is worth a prototype in the core if *replayed* it takes at most 0.80 on the geometric mean of the circuits of 600 transistors and more, and none is over 1.00. If *replayed* is over 0.95 on the mean, it is no speed idea at today's error, with that number.

## Result of the third line ([third.txt](logs/third.txt))

**Passed as written, and no speed idea for the default all the same.** `c-ros3p` at the rms error of today's run, 195 runs, one refused (`chain_analog`, `loose` 400): *replayed* 0.61 of today's work on ten circuits of 600 transistors and more, the most 0.80; *full* 1.40, the most 5.55.
*The first reading was void and said the opposite:* 0.62, but `logic_10k` 1.01 where none may be over 1.00. The formula took the set-up off one group alone and priced today's own run at 1.28 there. The set-up is now measured and taken off group by group, today prices at 1 on every circuit, and the program asserts it. Both readings are in the log.
*What it leans on, read afterwards.* (1) How many devices it wakes: 0.67 if its two evaluations hold all that a step wakes today, 0.89 at twice that, 1.40 at all of them. (2) **The setting is the best for each circuit by hindsight.** Of twelve settings one never errs over 1.05 of today, `loose` 25 `cap` 1, and costs 1.21; every one that saves is over on two circuits or more, `ring_1k` up to 39 times.
So it buys accuracy, as the index says, not time. Nor can it be told an error: at one setting 8 or 9 of 15 circuits lie within 3 times the median, today's rule 9.

## An error asked for, and the iterations ([ask.txt](logs/ask.txt))

- **The longest step alone, times 1, 2 or 4, the cheapest that keeps an rms error asked for, today's run where none does:** 0.67 of the work at 1%, 0.73 at 0.5%, 0.87 at 0.1%, on the mean over ten kinds; 22, 19 and 4 of 31 circuits gain. One run cannot know which; the first of many runs of one circuit can.
- **Two iterations a step, a perfect guess,** saves at most 26 to 32% on logic and the PLL, 45% on 1,000 FinFETs (3.69 a step), 34 and 38% on the ECL chain and the SOI ring, 11 to 21% on awake logic, chains, memory, samplers, rings and the mesh, 2 to 5% on the clock tree and the chain with wires. `ring_pss_1k`, 4.16 a step, was not priced.

## The fourth line, committed before the patch is built: the guess by three points, behind a guard

`r5t-C5` and `ES-qpred` were closed for the distance from ngspice's run (1.4 mV) and for two decks that broke at source edges. Since then the updated point is published where replay runs, which by the campaign's own table cures the first; the second lacked a guard. Trial (`guess.patch`): the first iterate of a step goes on by the parabola through the last three accepted points where all three lie on this side of the last corner, else by the line as today; `curve` 1 and 0.5 of the parabola's bend.
Five tolerances from 0.999 to 1.001, the circuits of `front.py` that the build's models hold. Worth building if at one `curve`: at most 0.95 of the work on the geometric mean of the circuits of 600 transistors and more, none over 1.01, and no circuit over 1.02 of its rms error in either reading.

## Result of the fourth line: the guess is out ([guess.txt](logs/guess.txt))

435 runs on 29 circuits; with the guess off the program gives the bytes of 7040abab on ten circuits, and with it `tran_chain_1k` falls from 589 iterations to 518, the campaign's own count.
| | Work, 19 circuits of 600 and more (0.95 asked) | Over 1.01 of the work | Over 1.02 of the error |
|---|---|---|---|
| the whole bend | 0.973 | `asap7_500` 1.17, `ring_pss_1k` 1.11, `tran_post_2k` 1.03 | `adder_monte_carlo` 1.10 |
| half of it | 0.967 | `tran_post_2k` 1.08, `asap7_500` 1.07, `ring_pss_1k` 1.02 | `adder_monte_carlo` 1.05, `latch` 1.04 |

All three conditions are missed. Where it helps it helps by 3 to 17%: `drawn_10k` 0.83, `sampler_1k` 0.93, `logic_10k_awake` and `sram_1k` 0.94 to 0.95. The FinFETs, which had the most to win, lose: at a step as long as their edge a parabola leads further astray than a line.
**Iterations are not work.** `tran_post_2k` has the same iterations for 1.08 of the instructions, `drawn_10k` 1.05 of them for 0.86: a guess decides which devices wake and which factors are renewed. No scatter: eight equal runs of 31 circuits lie within 0.1% in instructions ([repeat.txt](logs/repeat.txt)).

## What all of it says

1. **For one run, as typed, nothing here is faster at the same error on logic, layouts or FinFETs.** Where edges are many corners hold 70 to 97% of logic's steps, on chains and trees the longest step 75 to 87%, and with the answer known beforehand the trapezoid still needs 0.90 of the work.
2. **Nothing can be told an error in one run:** ngspice's knobs, the charge test and the third order all spread over one to two orders of magnitude at one setting.
3. **Many runs of one circuit can,** by its first: 0.67 of the work at 1% rms, 0.73 at 0.5%, 0.87 at 0.1%, with the longest step alone. That is the one thing to prototype. Not yet known: how well the comparison of a run with one of half its step tells the error, without a careful run; and that the choice holds for the other samples. Finding it costs three runs more, at 4, 2 and a half of the step, 3.0 of today's: paid back after some 9 runs at 1% and 11 at 0.5%.
4. Multirate, by the counts of December and today's shares: an event's scope at most 21% on `logic_1k`, 16% on `sram_1k`, 4% on `sampler_1k`, 1% on chains; every device at its own step at most 52, 30, 22 and 14%, 6% on `ring_1k`, if nothing else were needed.

## Files

| | |
|---|---|
| `front.py`, `judge.py` | the runs at every knob, and their judge: `held`, `equal`, `setting`, `told`, `margin`, `known`, `guess` |
| `refused.py`, `repeat.py`, `ask.py`, `oneway.py` | refused steps of the coverage table; the scatter of equal runs; an error asked for and what iterations could save; one way of spreading for all |
| `known.py`, `third.py`, `shares.py` | the known grid, with `check`; the third order at today's prices; instructions by function |
| `clocktree.py`, `decks/` | the suite's clock tree as a description |
| `trial.patch`, `guess.patch` | against 6a54b8a3, never merged: the margin and the known grid; these with the guess |

All of it is instructions on one thread, not a clock, and circuits of up to 10,000 transistors.
**Transistors all unlike** were asked of one circuit alone, the clock tree with every width off by up to 2%: the same 265 steps, held by the same things, 2.14 iterations a step for 2.12, and without a longest step 0.88 of the work at equal error for 0.95 ([unlike.jsonl.xz](logs/unlike.jsonl.xz)).
