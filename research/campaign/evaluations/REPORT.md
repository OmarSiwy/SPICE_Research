# Batch `evaluations`: what helps busy circuits

43 ideas, and 9 that came out of them. Counts are from the testbed: real BSIM4, 28 shared cases, five large ones (four of 10,000 transistors), twelve made afterwards. Times are modelled from counts unless they say *timed*. Decks, harnesses and logs stand beside this file; every verdict is in the ledger, closed ones with a line for processor and card in `paths.tsv`.

## The answer

Evaluation is no longer what a large run waits for. On 16 cores a replay makes `logic_10k` 1.01x faster, `sram_10k` 1.04 to 1.10x and `ring_10k` 1.14 to 1.22x; the factor and the chain of steps are the rest. On one core it is 1.05, 1.17 to 1.58 and 1.5 to 2.0x. What this batch gives that matters more is **accuracy**: a free way to remove Newton's error, and the test that found it missing in the window.

## Table

`Share` is the added error over its limit on the worst case; over 1 is class `worse`.

| Idea | Measured | Line | Verdict |
|---|---|---|---|
| **ce-publish**: publish x + dx, charge and current with it | share 0.001 on 33 cases; no evaluation, factor or solve | passed | taken |
| **ce-budget** with ce-publish: replay on a budget per terminal | 6.7, 2.2, 5.1x fewer evaluations on unseen logic, SRAM, rings of 10,000; share 0.04 | failed twice alone, passed on twelve unseen circuits | taken |
| r5t-R1: replay within 1 uV | 4.4, 1.4, 2.1x; 348x on a chain | passed at 1,000 transistors | taken; the plainer choice |
| ce-certify: no system when all replay | 1.04 to 1.16x fewer systems; exact | passed beside ce-trust only | taken, small |
| ce-early: accept on an estimate of what is left | 1.14x on `logic_1k`, 1.12 to 1.37x at 10,000 | failed by 0.01; patent flag | the owner's option |
| r3-P3 with ce-publish: one factor a step | 0.35 of the factor work on unseen logic of 10,000; share 0.16 | passed on twelve unseen | the owner's option |
| ce-trust: radius from the last slope change | 31x on `logic_10k`, share 20 | first line passed | out: `worse` |
| ce-confirm: all evaluated at acceptance | rms 1.58 times ngspice's | failed | out |
| ce-tight, ce-partial | 13% more systems; 1.12 to 1.39x less factor work, nothing in a window | failed; passed beside ce-trust only | out |
| cA11-latency: wake lists | *timed*: 3.7x less test on a chain, 0.15 to 0.31x (slower) on busy circuits | failed | out where busy |
| r3-dedup: one evaluation a state | 146x on `sram_10k`, 1.02x on logic | passed | open: the array holds one bit everywhere |
| src-memo, r3-P1, r3-P2, D-RM4, D-D17, r4-M1 | at most 3% beyond a replay; bits never repeat | failed | closed |
| D-RM2 in place, r5-eval-freeze | *timed*: 22 to 28 ns to move a device; packed lanes 97 to 100% full | | closed for packing |
| r5-accept, D-ML7a | no evaluation at an accepted step, ngspice's counts | passed | taken; nothing left to share |
| r5-kink | without it a remainder is 550 times its budget | | taken |
| r3-S1, r4-D1, r4-D2, R2-B5m: multirate | at most 1.06 to 2.1x fewer device-steps at ngspice's defaults, 6.5x without its longest step | bound | open |
| NG-Batch, D-A2 | one region a round: 1.07 to 2.0x; a sleeping pool wastes 9 to 27 ms a run | | taken |
| NG-Par | 7.7x of a pass on 8 cores, but the memo leaves 36 of 10,444 devices | passed | closed |
| D-ST5, r5s-S4, V22 | 10,444 devices to solve become 36; probing a card, not an instance: 20,888 evaluations to 8 | passed | taken |
| CORE-COMPACT, ES-FBYP, D-ML4 | packing on a card pays above 25,000 to 50,000 devices a launch; a mask never | | taken; closed; needs a card |
| es-ltra | *timed*: 1,230 ns a step to 59, at any length | passed | taken, as exponentials |
| r4-D6 | 24 to 29 times the envelope's phase error | failed | closed |
| r1-A5, r3-X5, r3-X4, D-R16, R3-X4o | ring's mean 1,000x, 35x more, 6,400x; sigma in 120 dimensions only 1.4 to 2.8x | passed, but for A5's shift and that sigma | taken |
| li-IS with a centre a region | 2,900 to 5,900x fewer runs at 4e-5, unbiased | passed | taken |
| li-block, r2-adj2, r2-B4, cA13-pce | biased 12 to 16%; 1.4x; level ratio 0.49 to 1.35 against 0.25; r3-X5 without an error bar | passed; failed; failed; mixed | closed; B4 as a default |
| r4-Y2c | 1.5x at 120 parameters, 5x at 20 | on it | open |
| ES15-Tan | *timed*: 20 derivatives for 1.07 of a run | passed | taken |

## The survivors together

Against ngspice's own loop with our kernels, 16 cores; every row is `no worse`.

| Set | logic_10k | chain_10k | sram_10k | ring_10k |
|---|---|---|---|---|
| ce-budget, ce-certify, ce-publish | 1.05x | 1.47x | 1.20x | 1.23x |
| the same with r5t-R1 for ce-budget | 1.05x | 1.46x | 1.10x | 1.15x |
| window of 16, ce-publish | 3.29x | 1.47x | 1.87x | 1.54x |
| the same, r5t-R1 | 3.40x | 3.49x | 1.92x | 1.78x |
| the same, ce-budget | 3.42x | 3.49x | 2.06x | 1.96x |
| and ce-early | 3.68x | 3.70x | 2.21x | 2.13x |

The window without ce-publish is 13.9 times over the limit on `logic_10k`.

## What surprised me

- Passing ngspice's own convergence test does not make a method as accurate as ngspice, whose last updates are far smaller than its test asks. The window, quadratic prediction and a held factor all pass the test and all lose accuracy. One line cures the three.
- Solving ngspice's steps better can raise the total error: 8.8% on `latch`.
- Total error on busy circuits hid what an amplifier showed at once.
- The replay's test costs 2 to 5 ns a device, not 10; that is what beat the wake lists.
- One shift of an importance sampler misses half the failures and its spread does not say so.

## New ideas, with bounds

- **ce-publish first, then cheaper Newton**: chord, held factor, quadratic prediction, wider replay, each judged again behind it. r3-P3 went from 17 times over (its twin) to 0.2.
- **A card needs no replay**: every device of a window of 8 in one launch is 2.5 to 5.4 ms a run at 10,000 transistors, against 4.5 to 20 on 16 cores with r5t-R1. Bound: evaluation alone.
- **Second centre by symmetry** for li-IS on any cell with two states.
- **Sharing across an array** behind ce-budget: at most the evaluation, under 10% of `sram_10k` on 16 cores.

## What I distrust

- Modelled times. The testbed's factor is scalar and its own; Y5c will shift every ratio.
- BSIM4 only. Another model's corners are unknown to ce-budget. `digital_pll` was not run: we hold its matrices, not its devices.
- ce-budget's proof bounds each term, and the terms are estimates: ten devices in 41 million replays passed their own share (by up to 2.43), no node its budget (0.46 at worst).
- The gains of the best estimators on the ring are lower bounds: the truth is the less exact there.
- My own errors, all caught by a count or a known answer: a harness that visited every device, a publish that forgot a current, differences too coarse to judge tangents, a kill line first written against total error.
