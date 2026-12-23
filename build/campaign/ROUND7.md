# Round 7: invent (22 Dec, 23:55)

The owner's words: "Trying to creatively research more ideas, by coming up with some from our vast domain knowledge"; "Round 7 ... pure creativity"; "Architecture is always king of performance". 760 ideas have a verdict. This round does not search papers first: it thinks first. Look a thing up only to see whether it exists or to get a number right.

## Where we stand (read research/campaign/*/REPORT.md, docs/research/README and lessons-*.md, docs/DECISIONS HF, RB, AS, TW)
Candidate A: ngspice's steps; replay on a per-terminal budget; the updated point; one thinned factor of a matrix without device state held over many steps, GCR on the exact Jacobian; exact factor where fill is thin. Loops against ngspice KLU on one core, runners:
| | 1 core | 2 cores | 16 cores (trace, meetings not all counted) |
|---|---|---|---|
| logic_10k | 30 to 40x | 47 to 67x | 55 ms |
| tran_chain_10k | 34x | 52x | 29 ms |
| sram_10k | 6 to 11x | 12 to 21x | 55 ms |
| ring_10k | 10x | 17x | 35 ms |
| tran_post_2k | 9x | 10x | 31 ms |
| digital_pll, caravel_clocking (real layouts) | 8 to 12x | 13 to 20x | 120 ms |
Goal: 50x on large circuits, layouts included, the same answer (added error inside the limit of CAMPAIGN.md).
digital_pll, one core, ms: linear 165 to 260, evaluation 140 to 210 (733,000 evaluations; 36% wake by coupling alone, 29% in a later iteration by under one Newton test, 26% by their own switching, 9% by supply ripple), assembly 50 to 80, test of every transistor 12 to 50, step control 30 to 40. Free evaluations leave about 300; 50x allows 65 to 99. As the chip uses it, 5% of the transistors switch in a step and 0.61 evaluations a transistor and step remain.
Card (H100, priced, never run): logic_10k loop 16 to 20 ms, caravel 40 to 50, digital_pll 56 to 66; about 75 to 650 waits a run; a launch 7.5 us, evaluation 0.555 ns a transistor (measured); driver start 260 ms. On a card work is cheap and dependence is dear.
Lessons that cost us: counts times kernel prices were 6 times too low (memory traffic); rank by price, not by waits; one unseen ring at 0.7 V killed a rule that 22 circuits had passed; ngspice's leftover error can cancel the steps' own.
Seed: a window that knew its accepted steps beforehand would need 16 rounds for 30 on sram_10k and 72 for 112 on logic_1k. Five guesses failed.

## Fixed
The device interface does not change. Never a matrix or right-hand side summed ahead over devices that replay or rest: each device's own cells are read. No joint solve for state and crossing time. No new matrix written into the zeroed L+U pattern. No lower accuracy: a rule must hold on circuits nobody has seen.

**Where the grid moves, judge by pairs** (23 Dec; asked for by the coordinator, after a false miss of 2.0%). One run says nothing there: the exact solver itself scatters by 6% of ngspice's error on `digital_pll@30` when the tolerances move by 0.1%; and many runs at one tolerance stay on a few paths.
1. *Does it move?* Your idea and what it replaces at `scale=0.9995`, `1` and `1.0005` (`scale=` multiplies every tolerance; `research/campaign/pairs/moves.py` does it for solvers). If steps, rejections and step times agree each time, the grid stands: judge the added error on it, as above. An idea with steps of its own always moves it.
2. *If it moves:* both sides at the same tolerances, `scale` from 0.999 to 1.001 in equal steps, 240 pairs or more, total error against a fine reference (`research/campaign/matrix/long_steps.py`), read by `research/campaign/matrix/paired.py`: the mean difference, pair by pair, and its standard error from twenty blocks of neighbours.
3. *Met* if under the limit by two standard errors, *missed* if over it by two, else undecided. Limit, pairs and what follows an undecided result are committed before the run; a rule found on some data does not count on that data. Say the scatter beside the result.
The same holds for a line that asks for "no step or rejection moves" or "iterations within 1%" on such a deck: ask it of the mean over the pairs, not of one run.

## What to hand in: research/round7/<your letter>.md, 3 pages at most
1. At least 25 raw ideas, one line each, before you judge any. Wild ones wanted: change what is unknown, what is a step, what is shared, what is stored, in which order time and space are walked, who decides, what the answer even consists of. Take from fields outside circuits (say which).
2. Merge and choose eight. For each: the idea in three sentences; which wall it removes (which ms above, on which circuit, processor or card or both); an upper bound by arithmetic from the measured parts; what must be true of real circuits for it to work; how it could break accuracy; the nearest idea among the 760 (`docs/research/find.py`) and what differs; the cheapest experiment that could kill it, with its line.
3. Run the kill experiment for your best three: counts only, on runners (`build/remote.sh`), on logic_10k, sram_10k, digital_pll_use and one circuit you make up yourself. Line committed before the run. Failures are as welcome as survivors: say what they taught.
4. One page: if you could rebuild the engine from nothing for 50x on a layout, what would it be?
Branch and worktree as told. No Modal. This machine's two cores are for timings. No agents of your own.
