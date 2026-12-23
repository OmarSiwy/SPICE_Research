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

## Part by part, and on two real cores

`gap.py` on the reference machine, alone, 11 turns, af87d1b (`logs/gap-af87d1b.txt`), ms:

| `digital_pll` | core, loop | core, replay | `a-timed` | replay less `a-timed` |
|---|---|---|---|---|
| evaluate | 258 | 157 | 214 | -58 |
| assemble | 230 | 231 | 79 | 152 |
| factor and solve | 258 | 257 | 231 | 19 |
| step control | 103 | 58 | 38 | 19 |
| set-up | 41 | 41 | 48 | -6 |
| rest | 20 | 20 | -14 | 34 |
| whole | 908 | 778 | 598 | 160 |

On `caravel_clocking` replay takes evaluate from 257 to 136 and assembly is 241 against 78: 164 of the 232 ms between the two programs.
So replay does what it should there, and the assembly is what the core has left to win. (The loop here publishes the updated
point, whose step control is dearer without replay; the line's loop publishes ngspice's.)

Two real cores, a GitHub runner, 9 turns (`cores.py`, `logs/cores-af87d1b.txt`): the bits of one worker in every turn. One worker
over two under replay, evaluate: 1.59 on `ring_10k`, 1.51 on `sram_10k`, 1.46 on the chain, **1.11 on `logic_10k` and
`digital_pll`, 1.00 on `caravel_clocking`**; plain, 1.80 to 1.91 at 10,000 transistors and 1.4 on the layouts. Assembly 1.18 to 1.62; the linear part 0.97 to
1.29; step control 1.03 to 1.17; set-up and the rest 1.

**Expected of one parallel run over all batches' blocks of 256** (written before its first run): evaluate one over two at least 1.5 on
all six cases, bits equal, and no case's replay slower than now on one core by more than 3%.

**The lead's line for the same change** (branch `replay-crew`; stricter, and committed after the run `replay8` of 559dcf3 had been
started and before anyone had read it): evaluate one worker over two at least 1.6x on `logic_10k` and on both layouts, equal bits, one worker
within 2% of before.

**Result, 559dcf3: the lead's line holds, and mine.** Two real cores, a runner's EPYC 9V74, 9 turns (`logs/cores-559dcf3.txt`): evaluate one worker
over two 1.85x on `logic_10k`, 1.74 on `digital_pll`, 1.66 on `caravel_clocking`, 1.84 on `ring_10k`, 1.88 on the chain, 1.51 on `sram_10k`;
whole runs 1.26 to 1.48x; the bits equal in every turn. One worker on the reference machine, alone, new over old in 15 pairs
(`logs/one-worker-559dcf3.txt`): 1.003 on `digital_pll`, 0.994 on `caravel_clocking`, 1.000 on `logic_10k`, 0.989 on `sram_10k`.

**Who writes what the assembly reads** (`owners.py`, a count): the share of a transistor's terminals whose row another worker owns.

| Case | 2 workers: today; 16 parts | 16 workers: today; 16 parts |
|---|---|---|
| `digital_pll` | 52%; 4.4% | 93%; 17% |
| `caravel_clocking` | 50%; 2.4% | 92%; 16% |
| `logic_10k` | 2%; 3.2% | 37%; 23% |
| `sram_10k` | 8%; 8.7% | 27%; 16% |
| `ring_10k`, `tran_chain_10k` | 0%; 0% | 1%; 0.3% |

Our generated circuits come in an order that is a partition already, so they cannot show what one would gain. The simple
halving used here puts 1.36 times an equal share on the busier of two workers on `sram_10k`: transistors must be balanced too.


## Chosen by itself (branch `replay-on`; the line, committed before its first run)

The planner chooses replay for a transient of enough transistors that can replay, and steps back, naming why, from what it was not judged
with (DECISIONS RB5). Whether it may, since it publishes the updated point, is the owner's to say. For the numbers:

1. **Counts and added error on what the core has not been judged on**: `digital_pll_use`, `caravel_clocking_use`, `c_chip`, 30,000
   transistors of logic and rings, 100,000 of a chain, and the fast cases at tolerances ten times tighter and ten times looser. Steps and
   rejections equal the loop's; the added error, worst and root mean square, at most ngspice's own distance on its grid, or a microvolt (`unseen.py`).
2. **Whole runs**, one worker, the machine alone, the default against `bypass=none` in turns: no testbed case slower than 1.03, by the
   median of the pairs' ratios.
3. **The floor of 500**: circuits of some 200, 350, 500 and 700 transistors of every kind, under the pins. The floor moves to the least size from which
   none is slower than 1.03, if that is not 500.

### Result: all three parts hold

**Part 1 holds on every case** (`logs/unseen-2c47570.txt`, `logs/unseen-ad81f58.txt`, a runner): the loop's steps and rejections everywhere, and the added error,
over the stricter limit:

| Case | Transistors | Woken | Added error, worst uV | Share of the limit |
|---|---|---|---|---|
| `digital_pll_use` | 4,343 | 20% | 1.20 | 0.025 |
| `caravel_clocking_use` | 4,624 | 17% | 0.52 | 0.0022 |
| `c_chip` | 1,744 | 33% | 1.63 | 0.0004 |
| `logic_30k` | 31,478 | 12% | 1.32 | 0.022 |
| `ring_30k` | 30,132 | 28% | 0.03 | 0.0002 |
| `tran_chain_100k` | 100,000 | 0.01% | 0.04 | 0.0002 |
| 19 fast cases, tolerances ten times tighter | 2 to 1,046 | | at most 0.36 | at most 0.019 |
| the same, ten times looser | | | at most 19 | at most 0.79, `opamp_open` (7 transistors); 0.044 the next |

The chain's first run, 0.1 ns, ended before anything switched and is no evidence; it ran again for 0.6 ns. The two jobs of the fast cases end in an
error after their last case: I had named two groups of cases, `gain` and `attack`, as cases; the cases of both are in the tables.

**Part 3: no size is slower.** The machine alone, 11 pairs, pinned (`logs/default-floor-d3b4a35.txt`): from 1.07x on 208 transistors of the sampler to 3.17x on 700 of the
chain; the line would move the floor to 200, the least size here. **It stays at 500** by the lead's decision: under it accuracy and not speed was the
worry. The older reason, that nothing is left at 100, is out of date for speed too.

**Part 2 holds**: whole runs, the machine alone, 11 pairs, d3b4a35 with the default against `bypass=none` (`logs/default-1k-d3b4a35.txt`, `logs/default-10k-d3b4a35.txt`):

| Case | None over default (least; most) | Case | None over default (least; most) |
|---|---|---|---|
| `tran_chain_1k` | 3.33x (3.23; 3.48) | `tran_chain_10k` | 2.88x (2.29; 3.96) |
| `tran_post_2k` | 1.36x (1.29; 1.50) | `logic_10k` | 1.53x (1.30; 1.67) |
| `ring_1k` | 1.57x (1.29; 1.67) | `ring_10k` | 1.41x (1.10; 1.68) |
| `logic_1k` | 1.41x (1.38; 1.48) | `sram_10k` | 1.26x (1.10; 1.47) |
| `sram_1k` | 1.25x (1.18; 1.30) | `digital_pll` | 1.11x (0.83; 1.19) |
| `sampler_1k` | 1.15x (1.10; 1.32) | `caravel_clocking` | 1.14x (0.87; 1.69) |
| `logic_1k_t50` | 1.39x (1.21; 1.63) | `logic_1k_rc` | 1.33x (1.22; 1.56) |
| `sampler_1k_t50` | 1.04x (0.76; 1.09) | `mesh_600` | 1.03x (0.91; 1.13) |

Cases under 500 transistors have the same plan and bytes with the default and without replay. The first run of the 1,000s stopped at `mesh_600`,
whose deck watches more nodes than the reader takes (64), and was disturbed; the second is above, without that line of the deck. The two decks in use
gave 1.27 and 1.29x in 7 pairs, but others used the machine: void.
