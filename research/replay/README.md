# Replay on a budget in the core (`ce-budget`; branch `replay`)

A transistor whose terminals moved little since its last evaluation keeps its linear model. The rule is the testbed's
(`research/testbed/engine/budget.hpp`), its verdict `ce-budget` in `docs/research/verdicts/04a-steps-and-skipping.md`.

**The line, committed before the first run** (the lead's words, 2026-12-22). One worker, against the loop without replay:

1. evaluations equal `a-timed`'s within 2% on the four cases of 10,000 transistors;
2. accepted and rejected steps equal;
3. added error within the rule on all of the testbed's 21 fast cases, `gain` and `attack` included: at most the larger of
   ngspice's own distance on its grid and 1% of ngspice's total error, as `research/window/added.py` judges;
4. the whole run on one core at least 1.5x faster on `tran_chain_10k` and on `logic_10k`;
5. no case slower than 1.03.

**What the numbers already said that day, so no surprise is claimed later.** Replay can win back evaluation and nothing
else. The core's own regions on `logic_10k` (`research/campaign/combined/logs/core_regions.txt`): 2.56 s in all, 0.52 s
in `evaluate`, 1.35 s in `factor`. With evaluation free the run is 1.25x faster, so part 4 cannot hold on `logic_10k`
on top of today's factor; it is judged as written, and again on top of `held` when that is merged.
