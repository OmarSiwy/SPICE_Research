# Batch `machine`: time per evaluation, assembly, memory, set-up, and 78 ideas that change no time

154 ideas, and 6 of its own. Loops and decks stand beside this file; every verdict is in the ledger, closed ones with a line for processor and card in `paths.tsv`. **Modal closed before the first run.** Times come from GitHub's runners, shared machines: variants interleaved in one job, three or more jobs, so ratios are *indicative*. `home` marks two loops run on our own Xeon, alone by the lock's own check. Nothing here was measured on 16 cores or on a card.

## The answer

1. **The kernel ran at width 4.** The planner had no row for it and took the factor's width. Width 8 gives x0.69 to 0.82 of the evaluate region with AVX-512 and x0.79 to 0.97 of a one-thread run, the same bits. Branch `kernel-rows`.
2. **Around the kernel there is nothing left; in assembly there is.** The kernel is 85 to 92% of its region at 1,000 transistors and up. Assembly is 18 to 24% of a run on chains and `logic_1k`, 20% on `sram_10k`, 10 to 12% on `logic_10k`, and can be 3 to 5 times cheaper. Branch `assembly`.
3. **Small blocks want each transistor's cells in three lines,** and few blocks in flight want mixed cards.
4. **Set-up will be the largest part of a 50x run.** At 10,000 transistors building and symbolic work take 25 ms (`sram_10k`), 37 (`tran_chain_10k`) and 120 (`logic_10k`), 3 to 6% of today's run. Of what 50x allows that is half on the chain and over a third on logic. The largest part is building the matrix pattern and its pull maps: 23 of 34 ms, 67 of 119, 22 of 25. Leaving the sources out (r5s-S3) cuts their terms 2.5 to 4 times. At 100,000 the ordering of the chain takes 1,230 ms against 10: not linear, cause not looked for.

## Table

| Idea | Measured | Line | Verdict |
|---|---|---|---|
| split of the region at 10,000, width 8, ns a transistor | gather 1.4 to 2.5, limit 6 to 10, kernel 86 to 91 (164 on AVX2), carry 2 to 3 | | |
| cm-groups with r5s-S3 | x0.17 to 0.36 of the core's loop, copied; home x0.19 to 0.32; equal bits | alone failed (1.1 to 1.5x), together passed | taken |
| cm-packed | a visit x0.29 to 0.36 at 8 blocks in flight, x0.20 to 0.32 at one; home x0.36 and 0.31 | passed | taken |
| r5-eval-K2, mixed cards | lists of 4 to 8: x0.51 to 0.58; of 64: x0.99 to 1.13 | passed | taken for lists; open for whole batches |
| cm-accept | the region is 1.13 to 1.28x `linearize`; suspect: a kernel pass at each accepted step | | with the kernel builder |
| fid-W2, `limitedLanes` | 41 to 55 us an iteration at 10,000, serial | | taken |
| cm-lanes-steps | 3.4 times the vectors in the relaxation; 2% to win in the core's window | counted | closed |
| cm-divide | 77 divides become 30: x1.01 to 1.10; estimates x0.99 to 1.21 | failed, on time and accuracy | closed |
| r5-eval-K6 | 798 bins of SkyWater's library: one set of flags | passed by the other tier | closed |
| es12-softplus, es12-small, r3-T2 | 2 pairs; no `pow`; no `log1p` | bound | closed |
| mem-align | 16 bytes past a line: 1.3 to 6.3% | passed on Intel | taken |
| one loop a block, tiles, pf-stage, mem-stream | 0 to 9% slower than the core's form | failed | closed; form kept |
| mem-pages | stage x0.99 to 1.00; cold `op_chain_100k` x0.84 | failed for the stage | taken for set-up |
| r5-check-denormal | x0.98 to 1.02 up to 1,000 V | failed | closed |
| ES-C7b, ES-colour, r5s-D8 | 0 to 9% of slopes; 18 and 68 colours at 10,000 | failed | closed |
| lin-symbolic-large, the elimination tree | 1.0 to 1.3 ms against 9.6 to 10.9 of the pruned walk, two layouts | passed | taken for layouts |
| ES-N10, 100,000 transistors | build 5 ms, symbolic 86 to 1,500 | | taken: the ordering |
| D-A3s, r5s-D10, small-D10 | after r5s-S3 | | open |
| D-A1p, D-C10, ES-reorder-inst, r5-eval-GaC | 1 to 2.6% | bound | closed |

**decide.txt**: 78 decided, 31 take, 25 not now, 21 discard, 1 the owner's (REF-P6: what carries the plan now has had no recorded patent search). Those that would have caught a real mistake:

| | Mistake |
|---|---|
| D-Docs, a gate that reads citations | eight ids are still cited in the code and written nowhere |
| D-P8o, refuse `pnoise` on an oscillator | a silent wrong answer today; one check |
| T-Codegen, and BN-Inner: say what ran and at what price | the 8-wide kernel existed, and the plan ran the 4-wide one unseen |
| R4-Card, a second transistor card | its kernels had no price row either |
| ES06-29, r5-critic | claims from one cold start; checks by their own author |

## Together

Not run together: the parts live in three branches. By shares of a one-thread run of `tran_chain_10k` on Zen 4, width 8 takes 21% off; of what is left, assembly is 24% and can lose four fifths, and `accept` is at most 9%. On `logic_10k` the factor is 55 to 61% and these ideas together stay under 15%.

## What surprised me

- A supply rail's slot sums 80,000 terms one after another. That, not the transistors, was most of the assembly.
- The divider, busy by every count, was not the bound.
- 40 to 58% of the slopes the kernel stores end nowhere once the sources are out.

## My mistakes

- I built a block's equation summed over replayed transistors before reading rule O-BA. The lead caught it; it is deleted.
- My first split was 1.39 times too low: the counter held `accept`'s elements. Found because the same kernel looked slower outside the core.
- I proposed lanes as steps and then counted against it.

## New ideas

| Idea | Bound |
|---|---|
| cm-tied: a kernel for bulk = source, Vds of the usual sign | 25% of its operations on 24 to 50% of awake blocks: at most 14% of evaluation |
| packed cells with single-precision slopes, two lines | x0.3 against x0.5 at 32 steps, synthetic net |
| one kernel shape a library instead of a card | folds 63 of the 85 values a bin could; no code generator |

## What I distrust

- Every time but the home ones. No second run on another day.
- The set-up times come from one or two runners each; `structure` and `ordering` are my own ticks.
- `assemble_loop` copies the core's loop and costs 1.1 to 1.6 times its ns a slot. It leaves out the source currents' rows.
- `cm-accept`: that the pass is all of the remainder, and that the point is the last evaluated one.
- `visit_loop` uses invented waveforms on the deck's real blocks, and every transistor has its own model at every step.

## Left

Not done: lin-compressed, the cause of the ordering's growth, first touch on more than one core. Waiting for real cores (`modal-wanted.tsv`): adm-awake, r5-run-R1, R2, R3, R13, D-D22, r4-bwcap, r4-numa, ES15-Outer. mem-stream's own line at 16 threads.

## Running it

`loops.sh <folder>` builds the kernel loops from the testbed's model folder; then `evaluate_loop`, `kernel_loop`, `block_loop`, `visit_loop` there. The assembly loop needs no model:

```sh
g++ -std=c++20 -O3 -march=native -mprefer-vector-width=512 -Wno-psabi research/campaign/machine/assemble_loop.cpp research/testbed/engine/circuit.cpp -o assemble_loop
./assemble_loop 15 logic_10k.txt        # the deck as compare.py's core_text() writes it
```

In the core: `split.sh`, `symbolic.sh`, `setup.sh`, each in a clean clone with `split.patch`, which fits commit e911fd4 and has to follow `main` when the time loop changes. All on a runner: `build/remote.sh start c-machine <name> 'cd ../.. && bash research/campaign/machine/github.sh <split|loops|kernels|visits|assemble|symbolic|setup>'`.
