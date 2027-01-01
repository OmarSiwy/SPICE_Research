# The accurate answer by default, for less than `trtol=1` costs (1 January 2027)

What is asked: at SPICE's default tolerances a fifth of the circuits that people type are off by over 1% of a swing, since ngspice's truncation test counts an error six times too small and lets seven times that pass. `trtol=1` mends most of it for 1.16 of the work on typed circuits, 1.37 on converters, 1.11 on bipolars and 1.19 on large ones. Can the same be had for less?

**Answer:** in part, and it is built (DECISIONS SC28, SC29, SC30): 1.027 on the large circuits for 1.19, 1.05, 1.30 and 1.03 on typed ones, converters and bipolars for 1.20, 1.40 and 1.12, the error of bipolars at a third of what `trtol=1` leaves, no charge lost. What is saved on small circuits is saved within the step, for their steps are needed.

## Judges

- **Small:** 222 typed circuits of 12 kinds (an oscillator by the larger of its period's and its swing's error, any other by the worst node's rms distance over its swing), 120 drawn converters, 100 drawn bipolars, each against a careful run of ngspice 47 (a twentieth of the longest step, `reltol=1e-6`), where our own careful run agrees with it within 0.3%: 375 of 442. Work is instructions in user space at one thread, on all that end.
- **Large:** the 103 open transients of the coverage table that run in a minute and a half; 92 have two careful runs of ours that agree within 1%.
- **What rings:** tanks, crystals and coupled coils over a thousand periods, with and without devices beside them, and currents switched into coils and capacitors.
- `quick` tables hold the 370 that have a truth and take under 1.5 G instructions.

"Left" is the geometric mean of the error over today's where that was over 1%; "work" that of the instructions over today's.

## What was tried, each behind a knob of one throw-away build ([trial.patch](trial.patch), against 3fbd031d; [tables](logs/tables.txt))

| Idea | What it came to |
|---|---|
| **The trapezoid fitted to what moves:** both charge weights times `1 + r h^2 / 12`, `r` one number for the circuit, the ratio of third to first derivative of its charges by least squares over the last steps. Exact for one exponential and one sine, stable for any `r` within its clip, and charge is kept because the number is one for all | a pair of tuned coils 19 to 3.2% at the same steps, and with `trtol=1` 1.2% for 14; on all circuits 0.87, 1.05 and 0.95 left at 1.05 of the work, 27 circuits leave their 1%. Circuits have many rates at once, and a wrong `r` adds the error it was to take away. With the error that remains as the step's measure no better. **Out** |
| **The leading error taken from the charges kept** (`h^2` times their third difference, in the step's history) | on paper a free swing grows 2.1 times in a thousand periods at 56 steps each, and a mode that the steps do not resolve by up to 1.15 a step; on the coils 184% off. **Out** by the line on free swings, as [r7-third-own](../../docs/research/verdicts/04a-steps-and-skipping.md#r7-third-own-third-order-from-the-last-three-currents-on-ngspices-own-steps-discarded) was |
| **The corrected point given out, the plain one carried on** | not run: what is taken off is the last step's error, and what a swing has gathered since its start stays. It also gives points whose currents do not balance |
| **The second step behind a corner begun at the corner again,** backward Euler's point used as a stage | 0.98, 0.99 and 1.05 left at 1.01 of the work: the first step is a tenth of the one before, and its error is not what stays. **Out** |
| **A charge judged by its swing and not by its size** (300 V with 1 V of ripple) | 0.98, 1.00, 0.96 left; beside `trtol=1` nothing. Swings are as large as levels in what people type. **Out** |
| **The third derivative from two currents and three charges,** which looks half as far back | the error behind a fast stretch is seen sooner: at 2 for 7 0.38, 0.14 and 0.33 left at 1.19, 1.38 and 1.13; but an unresolved node's currents go to and fro undamped and hold the steps short for good (a follower 3.0 times the work). Told apart and damped, by a step of Gear or of backward Euler, 5 to 8 circuits still move out of their 1%, three oscillators stop. **Out** |
| **The error as the circuit feels it:** the current that the formula leaves out, sent through the step's own matrix, one more solve a step; a node held by a conductance forgets it | at equal error 1.1 to 1.9 times the work of `trtol=1` on ten circuits; judged by each node's swing it lets the error of a charge pump grow. **Out** |
| **Newton left early in a step that the error will refuse** | 0.96 to 1.05 of the work, and the bound of an unfinished iterate sends the step too far down: one converter 2.6% off for 0.4%. **Out** |
| **A step that grows four times** | 0.985 of `trtol=1`'s work, 7 circuits leave their 1%. **Out**, as [RS-Grow](../../docs/research/verdicts/12f-time-loop-and-skipping-decisions.md#rs-grow-let-the-step-grow-four-times-on-linear-circuits-discarded) |
| **The next step by the bound's own powers** (the charge's part of the tolerance grows as the step shrinks, so its bound goes by the cube root and not by the square root) | 0.999 of the work at 1.02 of the error. **Out** |
| **The floor of a charge at the one ngspice's test had** | the large circuits 1.19 to 1.05, and the small ones keep their gain. What is lost on them is the gain on transistor chains, whose error at these steps is mostly the longest step's: 0.83 left for 0.68. **In** |
| **A guess through three points** | nothing on small circuits' work, 0.985 on large ones, and the error of bipolars 0.35 to 0.23, for a better guess leaves less of Newton's error. Where a node alternates it foretells sevenfold what it should not: such an unknown is taken to go back to where it was. **In** |
| **The point after Newton's last update** | bipolars 0.31 to 0.13. Only where the update is over three tenths of its tolerance bipolars keep 0.16, and a floating node goes on losing what is left out, and how much hangs on the guess: a bridge behind the mains 0.15 or 2.3% off for 0.005. Between two shut junctions a node loses 21% of its charge in a thousand periods in ngspice 47, 9.5% in the program before, 1.2% with that threshold, 1e-8 with the update always. Always cost 6 to 17% more than with the threshold as the code stood, and 0 to 2% once the charges are summed behind the update and not before it. **In**, always |
| **A step that ends after its first iteration,** where its update passes the test of every later one and nothing was begun anew | 0.89, 0.96 and 0.90 of the work, 0.96 on large ones, the error left the same in the median. One circuit within 1% leaves it: `converters/48/buck/mos1`, 0.96 to 1.31% (2.56 before). **In**, the lead having accepted that one |

## What holds the steps of small circuits

Of `trtol=1`'s 14% more points on typed circuits nearly all are steps that the test holds, and each takes the 2.4 iterations of any other. The engine around the devices is the cost there, not the models: assembling, factoring and solving 5 unknowns, and a pass of twenty over them. So fewer points is the only saving, and where the trapezoid is at its error there are none to save: 32 typed circuits that were wrong take 1.38 times their work, the 96 that were within 0.1% take 1.09.

## Where the rest of the price is

Converters, 1.30: all of it where the switches are transistors, `vdmos` 1.55 and `mos1` 1.54, and nothing with ideal switches (1.00). By kind: flybacks 1.59, doublers 1.43, half bridges 1.34, bucks and buck-boosts 1.15. 46 of 120 take over 1.5 times. What holds their steps is the charge of the transistors and diodes at the edges: with it taken out of the cards of eight of the heaviest, the error test holds 0.2 to 24% of the steps it held on seven, and the eighth, a buck whose coil then has nothing to be cut off into, rings. Of all the steps tried on these eight 15 to 33% are refused and solved again, which is where a next saving would begin.

## Not known

- Twelve of the judged typed circuits stay over 1%: rings of a stray capacitance over thousands of turns, whose phase no setting keeps.
- A rectifier behind a transformer whose stray capacitance rings at a megahertz through 100 ms takes 11 times its points and has no truth here; both careful runs end at other places.
