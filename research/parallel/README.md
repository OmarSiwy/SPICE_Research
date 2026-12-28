# More arithmetic in fewer rounds: where work waits, and what a wider method brings

28 December 2026, branch `research-parallel`, base 67e62320. Programs: `work/bin/main-230f9ee8/circuit-spice`, and
`work/bin/unlike-i` where it says so. On a shared machine: instructions and rounds are counted, times are rough.

## The lines, written before any run of `rounds.py`

**The question.** The search that is built (`climb`, NL42) was chosen for few runs. On P cores its time is the sum over its rounds of
`ceil(runs of the round / P)` runs; on a card with lanes for all it is its rounds. Does a method with more runs in fewer rounds end sooner?

**The problems** (`problems.py`): `miller5`, the op-amp of `research/sizing`, best 0.127948; `miller12`, the same with twelve sizes and every
transistor's room above saturation; `corners12`, that at five corners, 55 goals; `folded22`, a folded cascode with a second stage, 22 sizes.
Ten starts each: the deck's guess, nine drawn. **Reached** means a score within 1% of the least that any method found.

**The methods** (`methods.py`): `climb`, a port of `src/frontend/climb.zig` and `search.zig`, right only if it takes the program's 347 runs in 18
rounds on `miller5` to 0.127948; `climb-t4`, each way trying four lengths of step a round, each with its slopes; `surface-N`, a model of every
measure through all points so far (cubic radial functions and a plane), N points a round where models of it are least and around there; `cma-N`,
CMA-ES with N a generation; `bo-N`, Bayesian optimization of the score alone, N Thompson draws in a trust region.

1. **For 16 cores:** a method takes `climb`'s place if on three of the four problems the median time to reach is at most 0.67 of `climb`'s and it is
   reached from as many starts. A start that does not reach counts as the longest.
2. **For a card:** the same with at most half of `climb`'s rounds.
3. **Slopes that cost no run:** a point with all its slopes priced at 1.5 runs. Worth building if the time on 16 cores is at most 0.6 of `climb`'s on
   all three problems with twelve sizes and more.
4. **A better answer, not only a sooner one:** a heavier method finds it if it reaches from two starts of ten more than `climb`, on two problems.

**Added after `miller5` and `miller12` had run, before the two methods below did.** (a) A score of 0 has no 1%: *reached* is within 1% of the
least, or under 1e-6, where the program itself says that every goal is met. (b) On `miller12` the surface is far ahead for ten rounds and slow in
the last few per cent, where `climb` is quick. `joint-N` is the one correction allowed: the surface until two rounds together take under a fifth
off the score, then one way of `climb` from its best point, a point and its slopes a round, its bends begun from the model's. It is held to lines
1 to 4 as they stand. Priced with free slopes (`+`), a round of its way is 1.5 runs.

**Runs handed out as they finish** (`handed.diff`, 9 lines in `src/frontend/runs.zig`; the line written before its build). Today each worker of a
`.step`, an `.mc` or a generation of a search gets an equal, fixed part of the runs. The patch gives a worker the next run that nobody has. Paired
turns, A B B A, sixteen workers, on this machine as it is, loaded: so it asks what unequal cores cost, and not what a quiet machine of
equal ones would gain. **To be worth building:** the same bytes; the median time at most 0.90 of today's on two of four decks (8,001 op-amps at
rest, 4,001 in `.ac`, 321 in time, 65 of 666 transistors at rest); none over 1.02.

**Domains with a coarse solve in place of one held inverse, for a card** (`domains.py`; the line written before its run). An H100 spent 7.6 of 21.0 s
on `layout_rw` waiting for the host to make eleven inverses of the whole device-free matrix, and 11.4 on its own work. Dense inverses of small
domains could be made on the card, all at once. That pays while the applications stay under (21.0 - 1.9) / 11.4 = 1.65 times today's, if one costs
the same. **Worth a prototype on a card:** at most 1.5 times the whole inverse's applications on `digital_pll_use`, `caravel_clocking_use` and
`layout_rw`, with domains of at most 1,024 rows. Over it, closed for cards; for processors it was closed before (chapter 07: A1, N1 to N3).
