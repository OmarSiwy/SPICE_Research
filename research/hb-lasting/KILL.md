# A period that solves its equations and does not last: the lines, written before the program that decides them (29 December 2026)

*The task* (the lead's): `.hb` and `.pss` find periods that a real circuit would not keep, and say nothing: a latch at its middle, a divider by two answered with the input's period, a ring at its rest point.
130 such answers of `research/balance-next/logs/g-fooled.txt` are silent. Counted against main 1e002c26, ReleaseFast, every model, one thread.

## What the research chose

From the matrices the balance ends with, `G` and `C` at its samples, the trapezoid from sample to sample: `x = (G + w C)^-1 b`, `b' = 2 w C x - b`, `w = 2 / h`. One period of it is a product with the period's map in the state `b = w q + q'`.
Arnoldi from one fixed uneven vector finds the largest multiplier. `.pss` has the factors and the `C` of its steps already (P17), and the same walk reads them. An oscillator's value nearest one is its phase and is left out.
A walk along the vector found reads each sample's own rate `s`, `|x| . q' / |x| . |q|` with the signs of `q`, and the logarithm that the trapezoid made of it, `ln |(w + s) / (w - s)|`, is replaced by `s h`: exact for a state that is much faster than a step, nothing for one that is not.
Told: a growth over 1e-3 a period (natural logarithm) after that; walked at all from 2.5e-4. A period that P15 has told already, or could not compare, is not asked. At most 24 products; undecided is silent.

Tried in numpy on 313 answers of the list and of the 64 decks, 790 drawn with seed 101 and 279 strobed latches: 1 to 7 products; every silent answer that grows was found but two, for which the first number above was then lowered; none that lasts was accused. Those runs decide nothing here.

| Looked at | What it says |
|---|---|
| Backward Euler for the trapezoid | loses what grows faster than a step: 14 of the list by its sign, for the trapezoid's 5, of which 2 are silent today and were an unended reference |
| The trapezoid without the correction | the same verdicts on silent answers; one told answer accused; on paper it accuses a latch that parts and is reset within a period, for a rate 30 times a step weighs as little as one of 30 the other way |
| The map asked again with steps a quarter as long | the same verdicts, four times the memory |
| A second run from a pushed start | not run: a growth of 1.007 a period is under what `reltol` leaves of a step, and Newton in a step stays on the branch it begins at |
| Poles about the mean of the period | the same on all but one of 900, that one a false alarm; the rightmost pole of a large circuit has no safe search |
| The operating point's own test | there is none: `near.isAlone` asks whether a circuit has a second state, not whether it leaves the one it has |

*Patents,* by the rule of `docs/research/14-references-and-patents.md`: three searches, 29 December 2026, found none on the stability of a period found; US 6,151,698, 6,636,839 and 6,493,849 (expired) are what P17 has. Nothing here is near US 8,209,154, 9,507,894 or 8,131,521.
The method is the textbook's: Aprille and Trick, Proc. IEEE 60(1), 1972; Peletan and others, Nonlinear Dynamics 2013, who find the rule of constant mean acceleration, the trapezoid, the best of those they compare for the map.

## The truth

A transient begun at the point that was found (`uic`), pushed by 100 nA for a fifth of its window: first a window of a millionth of the period in 10,000 steps, then a thousandth in 10,000 steps, each begun where the last one ended, then whole periods of 1,000 steps. The short windows are there because a step much longer than a state's own time stays on a branch no circuit stays on.
The last period is held against the found one by mean and first harmonic over the swing (`waves.compare`). Over 1e-2 it has *parted*. 600 periods, and 12 over the growth told where that is more, 6,000 at most.
For the list `g-fooled.txt` is the truth, as the lead has it: its transient begins at the operating point.

## The lines

1. **Warned:** of the answers of `g-fooled.txt` that are silent there and over 1e-2 off, at least nine in ten, each miss named with its reason. Of circuits drawn with **seed 2912** (`judge.py drawn`: the families of `fooled.py drawn`, and rings, tanks, dividers, strobed and shorted latches), the first 200 answers that P15 lets pass and that part: at least nine in ten.
2. **Not warned, no exception:** the 236 decks of `research/balance-next/bytes.py`, but for an answer whose own transient parts; and every drawn answer whose transient comes back, all that are met on the way to those 200. An oscillator's own phase and a slow stable state are such.
3. No answer moves by a byte and none is refused, on the 236 decks at one and four threads. A warning names the node or the pair that grows, the factor a period, and what to do.
4. **Cost,** instructions less the reading and the operating point: at most a quarter of the analysis's own on the median of the 236 decks, never over once. The same words at 1, 3 and 16 threads.
5. The same for `.pss` of 256 steps on the list's circuits: at least nine in ten of its answers that part are told, none that lasts.

# One correction of the way, 29 December 2026, before any run that decides; the lines are unchanged

**An existing test accused the first program** (`tests/frontend/periodic.zig`, a band of noise: a hold, a tank of Q 10 and a slow RC behind amplifiers; all of it lasts), which none of the 1,300 trial answers had done. In a row of stages where each hears the one before alone, a push comes through larger and larger and then is gone:
the map is far from normal, and Arnoldi gives values that are none long before it is done. Of 3,000 rows drawn at random, each of which lasts by construction, one start accuses 1,912 (`twice.py`); with a tolerance of 1e-9 and a scale of the state still 174, among them all rows of equal stages, whose values rounding itself moves.
*So a value over one is asked twice,* from two starts, each solved to 1e-5 of its distance from one, and is one only where the two agree to 1e-4 of that. 0 of the 3,000 are accused, and none of the 409 of the trial that grow is lost. A period that lasts pays nothing; one that does not, twice 1 to 6 products. At most 16 products a start, not 24.
**Rows of stages are drawn too** (`judge.py`): one-way stages behind a drive, some of them switched, with gains of 0.1 to 1,000 a stage. They count for line 2.
A node with a charge and nothing else on it had been left out of the state by the trial as well: the first test by hand found that.

**The truth compares every harmonic that is published** (`judge.apart`; of a `.pss` the first 16), not the mean and the first alone. The list, judged first, shows why: six tanks driven at 1 MHz swing at 5 MHz, 6 to 7 times larger from one period to the next, and the log has them 4e-3 off. Written before the drawn circuits were judged. An answer of which nothing is told and that has parted after 600 periods is run for 6,000: a row of slow stages with gains of 1,000 is still on its way back (seed 78, on which the judge was tried).
