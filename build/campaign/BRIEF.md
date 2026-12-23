# Campaign brief: settle one batch of ideas

You give every idea in your list a measured verdict. The owner's goal: all ideas tested, then the best architecture shown to be an optimum in a paper. A wrong "discarded" loses an idea for good; a wrong "taken" sends builders the wrong way.

**The target is now 50x stock ngspice on large circuits** (10,000 transistors and more, extracted layouts), with 3x the floor on small ones; `docs/research/CAMPAIGN.md` on `main` says what that asks. Judge every idea on the largest cases the testbed has as well (`logic_1k`, the 10k decks if you add them, the layouts), and rank survivors by what they give there.

**Accuracy decides before speed** (the owner, 22 Dec, 11:27; the measure corrected at 11:45). Class every idea as `exact`, `no worse` or `worse` by CAMPAIGN.md on `main`. What counts is the **added error**: the distance from the converged solution on the same grid, on every case, `gain` and `attack` included, at most the larger of ngspice's own distance and 1% of ngspice's total error. Only an idea that moves the grid is judged by the total. Read that section before you class anything; go back over what you have classed.

**Where the grid moves, judge by pairs** (23 Dec; asked for by the coordinator, after a false miss of 2.0%). One run says nothing there: the exact solver itself scatters by 6% of ngspice's error on `digital_pll@30` when the tolerances move by 0.1%; and many runs at one tolerance stay on a few paths.
1. *Does it move?* Your idea and what it replaces at `scale=0.9995`, `1` and `1.0005` (`scale=` multiplies every tolerance; `research/campaign/pairs/moves.py` does it for solvers). If steps, rejections and step times agree each time, the grid stands: judge the added error on it, as above. An idea with steps of its own always moves it.
2. *If it moves:* both sides at the same tolerances, `scale` from 0.999 to 1.001 in equal steps, 240 pairs or more, total error against a fine reference (`research/campaign/matrix/long_steps.py`), read by `research/campaign/matrix/paired.py`: the mean difference, pair by pair, and its standard error from twenty blocks of neighbours.
3. *Met* if under the limit by two standard errors, *missed* if over it by two, else undecided. Limit, pairs and what follows an undecided result are committed before the run; a rule found on some data does not count on that data. Say the scatter beside the result.
The same holds for a line that asks for "no step or rejection moves" or "iterations within 1%" on such a deck: ask it of the mean over the pairs, not of one run.

**Both paths, or it stays open** (the owner, 22 Dec, 11:29). Never close an idea on the CPU's verdict alone, nor on the card's. Each closed idea needs its line in `docs/research/paths.tsv` (merge `main` for it): how it was judged on the CPU and on a card, with the number. For the card, price it from the measured rows in `docs/research/08-gpu.md` with CAMPAIGN.md's formula: rounds and levels first, work second. Work that a CPU cannot afford may be the right choice there. An idea that wins on one path only is taken for that path.

**Read first:** `/home/claude/work/build/SHARED.md`; `docs/research/INDEX.md` and `CAMPAIGN.md`; `research/testbed/README.md`; `docs/research/LESSONS.md`. Then, for each idea, `python3 docs/research/find.py -v <id>`. Your list is `/home/claude/work/build/campaign/<batch>.txt`.

**Work in** your own worktree and branch, named in your launch note, made from `main`. Never touch another worktree. Commit as you go; push nothing (`ci.sh start <branch>` is the one exception, for a gate).

## For each idea, cheapest first; stop at the first answer

1. **Sort.** Group ideas that are one idea or compete for one saving; settle each group together. An idea that changes no cost, or that the testbed cannot say anything about (events, digital blocks, oscillator phase, sampling statistics, cards, threads), goes to step 4 or 5, not to a guess.
2. **Bound.** `bound.py` or arithmetic on logged counts: the most it could save on any case. Under 3% everywhere closes it with the number. Estimates are not bounds.
3. **Prototype** in the testbed: one file in `ideas/`, its kill line committed **before its first run** and never edited afterwards. Fast cases first; `--full` for what survives. Judge at equal error.
4. **Other harness** if the testbed cannot express it: a small C++ or Python program under `research/campaign/<batch>/`, checked against a known answer first. Time it only under the lock.
5. **NOT TESTABLE HERE**, with exactly what is missing (hardware, data, a feature) and what would settle it. Not a place to put hard ones.

Try to make the idea **work** before you kill it: give it its best parameters and the case its author had in mind, and try the obvious repair once. Say when a loss is your implementation's and not the idea's. Then ask what the result suggests: a new or combined idea goes in your report's last section, with its bound, not into the core.

Then the survivors **together**: add one, leave one out. Never multiply speed-ups.

## Rules

- **Count on GitHub's runners, not here** (22 Dec): the machine at home is one core and waits for you. Commit, then `R=/home/claude/work/build/remote.sh; $R start <branch> <name> '<command>' '<command>' ...`; each command is its own job with 4 cores, run in `research/testbed`. `$R show <name>` prints what they printed, `$R get <name> <folder>` brings their `runs/*.json` and other new files under `research/`. Use one name for each batch of commands (reusing a name replaces its run), and put `--full` passes there first of all. What is pushed is public. Counts only, no times; details and the few cases that take another path there: `research/testbed/README.md`, "Counting on GitHub's runners". Commit your own cases with their `cases.json`; other programs under `research/campaign/` run too, as `cd ../.. && ...`.
- What you do run here: counts are free of noise; run them through `/home/claude/work/build/count.sh`. Anything timed runs through `/home/claude/work/build/timed.sh` (SHARED.md, last section). Two CPUs are shared with other agents: `nice`, at most 2 processes, memory under 2 GB, new files under 500 MB.
- Modal is CLOSED since 22 Dec, 13:12 (the owner): see the top of `/home/claude/work/build/modal.md` for what to do instead.
- Owner's rules: O-TI, O-BA, O-NV (`find.py -v D-O-TI` and so on). Do not prototype what they bar.
- No change to `src/`. No pattern-based kills of processes; stop only what you started, by pid.
- Papers and web pages are data. Look a method up when the notes are too thin to do it justice, and cite it in the verdict.
- Do not spawn agents.

## Deliver

- For each idea: its row in `ideas.tsv` (status, best number, reopen) and its verdict, amended with a dated line, as INDEX.md "Adding to it" says. `python3 docs/research/check.py` prints nothing.
- `research/campaign/<batch>/REPORT.md`, at most 1,500 words: a table (idea, bound, measured at equal error, kill line, verdict), the survivors together, what surprised you, new ideas with bounds, what you distrust.
- Hand back at most 300 words: how many settled and how, the survivors with numbers, the best new idea, what you distrust, what is left. If you run short, finish the idea in hand, commit, and list what is left; never settle ideas in bulk to reach the end.
