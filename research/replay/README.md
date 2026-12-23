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

## What came of it, on `main` without `held`

Parts 1 to 3 hold on all 25 cases (`counts.py`, cb682cd). **Parts 4 and 5 failed** at 003721c: `tran_chain_10k` 1.86x, but
`logic_10k` 1.02x, `logic_100` 0.91x and `sampler_100` 0.92x (`logs/home-003721c.txt`). At cdc12b0 part 4 still fails, on
`logic_10k` at 1.09x, and part 5 on `sram_10k`, whose turns ran from 0.80 to 1.17 (`logs/home-cdc12b0.txt`); the chain has 2.17x.

**Prices**, fitted to that second table: a transistor tested and carried costs some 20 ns an iteration; a woken one 125 ns in
all up to 1,000 transistors and 277 at 10,000; the plain loop's 100. `a-timed` pays 236 to 273 for a woken one.

**Why the campaign's leave-one-out promised more.** `a-timed replay=none` still learns the curvature of every transistor it
evaluates (`evaluate` calls `learn` whatever the rule), so its loop without replay pays 274 ns an evaluation where the
core's pays 100. Its 2.3x on `logic_10k` is over that loop. The core has less to win.

**The 100 ns.** At 003721c a woken transistor cost about 100 ns beyond its evaluation at every size. By samples (`profile.sh`,
on a runner), of 424 that replay saved on `sram_10k` in the kernel and the limiter 406 went elsewhere: 181 into packing and
learning, most of it the curvature table's 24 numbers written one at a time, element by element; some 145 into the updated
point, a pull of the whole capacitance matrix and a scalar loop over every transistor once a step; 80 into the test and the
carry. The table is now turned eight by eight and the published charges are read off the kept lines. It was not cache
misses, my first guess: working in blocks changed nothing by itself, and fetching a pack's lines ahead nothing at 10,000.

## The line on `held` and `main` (committed before the first run there; the old one's failure stands)

The lead's: **at least 1.4x on `logic_10k` and on `digital_pll`, no case slower than 1.03**, whole runs on one core, the
machine alone, loop and replay alternating, on the four cases of 10,000, both layouts from their settled start and the small
ones; parts 1 to 3 as before. With it, mine: at least 1.5x on `tran_chain_10k` and 1.15x on `ring_10k`. By the median of the
pairs' ratios over at least 11 turns. Under 500 transistors the planner leaves replay off (35 to 60% wake there); those cases
are timed under the pin all the same.

What I expect of it: `held` brings `logic_10k` to some 0.87 s, of it 0.30 in 2,986,984 evaluations. With replay 352,000 woken at
277 ns and 2,986,984 tested at 25 are 0.17 s: 0.87 over 0.74 is 1.18x, and 1.24x if the woken cost 125. So I expect the 1.4x
to fail on `logic_10k` unless evaluation is a larger part there than that.

**Result** at 582ec73 (`logs/home-582ec73.txt`): fails on `digital_pll`, 1.03x where 1.4 was asked; every other part holds, `logic_10k` at
1.40x. My expectation for `logic_10k` was too low: its loop without replay took 1.04 s, not 0.87.
