# Verdicts: factors, solves and time windows on a card

Topic: [08-gpu](../08-gpu.md). The host these ideas must beat has moved: thin factors in 6 us and mesh factors in 1.3 to 1.4 ms on one core (PLAN step 4, prototypes), and a barrier of 0.9 us. No card kernel here has run against that host. "Argued here" marks arithmetic on the cited rows.

### cg-couple The window solved at once: Krylov over all steps, small blocks as preconditioner: TAKEN (in the core)

**2026-12-24, in the core (docs/DECISIONS.md TW12), and on an H100.** `evaluate=cuda` runs it: every step of the CPU's window on four circuits, at most 5e-6 V apart. Against four cores of this desk an RTX 3070 takes 0.80 and 0.77 of the time on the layouts, 1.33 to 1.45 and 1.15 to 1.23 on `logic_10k` and `sram_10k`; an H100 0.40 and 0.34, 0.83 to 0.93 and 0.74 to 0.79 (against its own slower host 0.11 to 0.49). On the H100 363 of 416 ms do not grow with the width: launches, not work, so a larger circuit should cost little more. [Record](../../../research/campaign/card/core/README.md).

**Campaign, 2026-12-22 (batch `card`): new.** The exact Newton system of a window of steps is solved by GMRES over all steps together. The preconditioner is the matrix inside small blocks (nodes joined by channels and resistors, cut at the supply, whose meshes are blocks of their own), each coupled in time and nothing between them. So one application has no levels in space, and its chain of steps is short work for one thread of a card.

| Case, width 32, stop 1e-3 | Rounds + applications | The same at width 1 |
|---|---|---|
| `logic_10k` | 23 + 175 = 198 | 2,549 |
| `tran_chain_10k` | 27 + 225 = 252 | 4,630 |
| `sram_10k` | 30 + 174 = 204 | 1,839 |
| `tran_post_2k` | 22 + 104 = 126 | 2,349 |
| `digital_pll` | 44 + 956 = 1,000 | 7,080 |
| `caravel_clocking` | 29 + 381 = 410 | not run |

- **Accuracy: no worse** by `run.py` at full scope on `gain`, `attack`, `quiet`, `busy`, `truncation`, `linear`, `edges`, `shuffled` and `large`: at most 0.07 of the limit, with `strict=1` and [ce-publish](../ideas.tsv). The layouts and the 10,000-transistor logic and chain were not run through it; their added error by the batch's own table is far under 1% of ngspice's total.
- **The stop is a share of the start, 1e-3, and nothing else.** With "or under 0.1 of tolerance" added, `opamp_open` is 4,117 times over the limit at width 1 and 147 at width 32.
- **Priced, not run:** `logic_10k`'s loop 23 to 27 ms on an H100, 34 to 41 on an A100 ([bytes](../../../research/campaign/card/bytes.txt)): every load and store of the written loop counted, its own 25 rounds and 192 applications, launches and evaluation measured ([run 1](../../../research/campaign/card/kernel/run1.txt)). The first price, 17.5 and 25.9, counted bytes roughly and 9 kernels a round where the loop has 27. Scattered reads and the kernels themselves are not measured; the processor's block method came out six times slower than its price.
- **The loop is checked on the processor**, against the testbed: `logic_100`, `logic_1k` and `logic_10k` at widths 1 and 32 take the same steps and rejections; voltages within 7.8e-7 V on `logic_10k` at width 32, 6.3e-5 V at worst (`logic_100`, width 1) ([log](../../../research/campaign/card/kernel/loop_host.txt)). Driver start, 260 and 152 ms, is outside the price.
- **Variants.** `net` (one matrix for all steps of one length, no device's state in it) needs 295 on `logic_10k`, 1,307 on `digital_pll`, the same on chains: the fallback where a block grows large. Signal order inside an application: 110 + 2 x 726 waits against 943 on `logic_1k`; worth it only if a level costs under a tenth of an application. One matrix a supply mesh for the whole run: 1.15 to 1.38 times the waits in the three pairs counted (`block` on `digital_pll` was not), failed by count, open by price.
- **Time must stay in the preconditioner, where blocks have more than two unknowns.** Left to the Krylov product (`chain=2`), waits rise 5.6 times on `sram_10k`, 6.5 on `tran_post_2k`, 3.1 on `caravel_clocking`, 2.1 on `digital_pll`; the line was 2.5. Kept only in blocks of up to 8: 2.4 and 1.7 on the layouts, no help on the other two ([counts](../../../research/campaign/card/chain.txt)).
- **For layouts the matrix is the whole device-free one**, supply mesh included, held for each step length as a thinned inverse in f32, with time coupled only in stretches of two steps. `caravel_clocking` 45 + 464 waits at width 12, 40 to 50 ms priced on an H100 against 58 allowed; `digital_pll` 86 + 653 at width 8, 56 to 66 against 65: undecided. Confirmed with the setting frozen on `gpio_control_block`, unseen: 510 waits against 417 of the exact matrix; blocks need 1,166. No worse on all three, at most 0.015 of the limit. The driver's start, 260 ms, is outside: at the lower prices 50x needs a kept process of 15 runs on the first and 29 on the second, at the higher 31 and none ([report 7](../../../research/campaign/card/REPORT.md), [prices](../../../research/campaign/card/layouts-price.txt)).
- **Kill lines.** Passed: under 2,000 on `logic_1k` (943); under 25 applications a round on two layouts (21.7, 13.1). `block` FAILED two: 720 against 711 at stop 1e-1 on `logic_1k`, and 252 against 255 where 0.8 was asked on `tran_chain_10k`.
- **Lesson.** The coupling in time was called the floor of a card's window. It is not: levels in space are, and small blocks have none.
- **Reopen or kill.** Run 2: over 100 us an application on an H100. Run 3: the loop over 80 ms, or not the testbed's steps.
- **Evidence.** [tables](../../../research/campaign/card/couple-2.txt), [layouts](../../../research/campaign/card/layouts.txt), `research/testbed/ideas/cg-couple.cpp`.

**2026-12-23, run on an RTX 3070.** The whole loop runs, with every step of the CPU's window and the same bytes on the host and on the card: `digital_pll_use` in 792 ms, 0.783 of our four cores, `logic_10k` in 205 ms, 1.21 of them, at a width of 6. The preconditioner is one thinned held inverse and each row's own diagonal (card-own), no longer small blocks. [Report](../../../research/campaign/card/core/README.md). Its price on an H100 is still a price.

### card-upper The upper half of an index once a piece: TAKEN

**2026-12-24, both paths.** On the CPU: not asked. On a card: taken.

- **What it is.** The held inverse's entries are read in pieces of a row. Its columns ascend, so the upper 16 bits of their numbers are nearly always one value a piece: the piece carries them, an entry carries the lower 16.
- **Reasoning.** The index bound the size of a circuit, not the memory: `layout_100k` needs some 3.8 GB. Four bytes an index would cost a third more reading at every size. This costs a cut more in rows that lie over a multiple of 65,536.
- **Measured.** The same bytes on four circuits under 65,536 unknowns; both products of 70,000 rows to the bit; 62 steps of the host's window on 152,974 unknowns, at most 2.7e-6 V apart. No time on a card yet.
- **What would improve or reopen it.** A time over 1.01 on the circuits under 65,536.
- **Evidence.** [card report, section 9](../../../research/campaign/card/core/README.md).

### card-renew A card's held inverses made again: TAKEN

**2026-12-24, both paths.** On the CPU: the held solver does it from the start. On a card: in the core (TW12).

- **What it is.** The inverses are made again of the matrix at the last published point, when a solve takes over 25 applications and more than the mean since they were made, their making counted as 200.
- **What was not the cause.** Each transistor's own conductance in place of its card's mean: 5,178 applications for 5,042.
- **Measured** on an extracted memory of 162,890 transistors that switches: 757 to 119 rounds, solves 253 to 12 s over 3.5 ns; a write and a read whole in 57 to 59 s for four cores' 136, the right word at the end of both; the 300 ps deck 11.3 s for 7.9.
- **What would improve or reopen it.** The host's making of 10 inverses is some 9 s of the 57: card-sweeps.
- **Evidence.** [card report, section 10](../../../research/campaign/card/core/README.md).

### card-stop A looser stop for the window's solves: DISCARDED

**2026-12-25.** Counted on `layout_rw`, RTX 3070.

- **What it is.** GMRES ends at 1e-2 of its first residual in place of 1e-3, or once the residual is under 0.1 of Newton's tolerance.
- **Counted.** Today 5,505 applications in 525 rounds. At 1e-2 5,050 in 596, other times and 1.1e-3 V away; with the floor alone 4,594 in 645, 8.7e-5 V; with both 4,356 in 761.
- **Reasoning.** What an application saves comes back as rounds, each with every transistor evaluated. A residual over its row's own diagonal does not bound the update behind it, so the floor stops solves that still had to move something.
- **The better measure saves little too.** The update still missing, the residual left times the farthest a direction moves an unknown, under 0.01 of a tolerance: at most 4,834 applications for 5,016, by a reading of one run. Looser than that it gives up the 1e-5 V. The median round moves an unknown by 1,200 tolerances.
- **What would reopen it.** A circuit whose rounds mostly begin near their answer.
- **Evidence.** [Report](../../../research/campaign/card/wait/README.md).

### card-f32-basis The window's GMRES basis in f32: DISCARDED

**2026-12-25.** Counted on `layout_rw`, RTX 3070; its time was not measured.

- **What it is.** The basis and the vector in the making are kept in f32; dot products are still summed in f64. Half the bytes of `Dots` and `Update`.
- **Counted** at three stops within 2% of each other: 5,342 applications for 5,188 on the mean, 1.030 where 1.02 was the line, and 17.7 inverses for 8.3. The same steps, the right word each time.
- **Reasoning.** The inverses are the larger loss, some 0.6 s of the host each. More solves run past 25 applications; one pass of orthogonalisation in f32 is the likely cause, not looked into.
- **What would reopen it.** A second pass, or f64 for the first vectors alone, at no inverse more.
- **Evidence.** [Report](../../../research/campaign/card/wait/README.md).

### card-slices Held products a thread an entry: OPEN

**2026-12-25.** A bench outside the program, ALONE, RTX 3070.

- **What it is.** A thread takes one entry of a held inverse and all steps of the stage, which lie side by side; short rows lie in slices of 32 of like length, long ones in chunks whose sums a second launch adds.
- **Measured,** one application's four products, against long rows cut as in card-long-rows: 1,044 us for 1,457 on 46 processors, 1,126 for 2,173 on 22, 2,645 for 5,671 on 8. Its kill line, 0.7 on 8 processors, holds at 0.47.
- **Worth, estimated:** some 2 s of 47.5 on this card, 0.6 to 1.0 s on an H100.
- **Reasoning.** With the long rows cut, both products are bound by processors, and a thread that loads for all steps at once does less. On this card memory takes over soon after.
- **Not built:** 60 to 80 lines, 126 MB an inverse for 90, and a sorting on the host for every inverse.
- **Evidence.** [Report](../../../research/campaign/card/wait/README.md).

### card-sweeps The held factor improved on the card: DISCARDED for now

**2026-12-25.** Counted on the host, no kernel written.

- **What it is.** Every entry of the thinned factor is computed at once from the others' last values, a few sweeps from the factor before, which is close (Chow and Patel, fine-grained parallel incomplete factors, 2015). Each column of the inverse, at most 105 long on the largest layout, is then a small solve by itself.
- **Reasoning.** A factor up the tree is a chain of levels. The sweeps have none, and the last inverse is a near start. A solve for each row (FSAI) does not fit: 10,000 rows of over 128 entries hold 6.0 of 7.3 million.
- **Counted** on `layout_rw` after it switches, over three prices of a making: two sweeps take 1.025 times the applications of the host's making, one 1.073; three and five 1.18 and 1.20, and so does the exact factor on the kept pattern. The matrix must be scaled to a unit diagonal, else they diverge.
- **What it would save.** The renewed inverses, 6 of 11; five are wanted before there is a factor to improve. On an RTX 3070 some 5 of 56 s, for up to 200 lines: no kernels (the lead, 25 December).
- **Odd, and not explained.** Fewer sweeps do better than more, though more come closer to the exact factor at every renewal.
- **What would reopen it.** A run on a card whose host spends most of its time on renewed inverses.
- **Kill line.** More than 5 sweeps for a factor within 10% of the applications, counted on the host before any kernel.
- **Evidence.** [card report, section 10](../../../research/campaign/card/core/README.md).

### card-long-rows Long rows of a held inverse over several groups: TAKEN

**2026-12-25.** On the CPU: cannot exist. On a card: taken, 3.9 s of `layout_rw` on an RTX 3070; not run on an H100.

- **What it is.** The product down reads `L^-1` by rows, in pieces that one thread each walks. A row has at most the 32 pieces of one group, so a row of 99,798 entries has pieces of 3,300. A row of over 4,096 is now cut into parts of 32 pieces of 64, rows of their own behind the unknowns; a second launch of the same kernel adds a row's parts. 39 lines.
- **Measured** (RTX 3070, `layout_rw`): 779 us a launch down, 326 up, where columns end at 116 entries and the bytes are the same; 5.9 of 56 s. On `digital_pll_use` the longest piece is 127 and shorter ones gave nothing (1.002, 1.024).
- **Argued.** On an H100 2.5 to 3.7 of 21 s: a chain of loads shrinks by about two between the cards, not by their memories' 7.5.
- **Taken** (RTX 3070). The product down 776 to 413 us a launch at the longest step, 3.9 s of `layout_rw`, in turns in one program whose untouched kernels stayed within 1%. The whole run went from 56.1 to 47.5 s, ALONE: the other 4.7 s are 5 inverses and 489 applications fewer, which another order of sums gave by chance. The small four 0.993 to 1.002. `layout_100k` moved by at most 3.5e-8 V. One clause of its line is missed: `caravel_clocking_use` has such a row and gives other bytes, at most 7.3e-11 V from the old on its 64 watched nodes.
- **Kill line.** Under 3 s gained on `layout_rw`, or over 1.01 of the time on the small layouts.
- **Evidence.** [card report, section 11](../../../research/campaign/card/core/README.md).

### card-next-inverse A held inverse made while the card goes on: DISCARDED

**2026-12-25.** On the CPU: cannot exist. On a card: counted on an RTX 3070, no code in `src/`.

- **What it is.** Inverses wear out as the circuit moves, and the host makes the next ones while the card waits, 0.6 s each. Here a solve of over 15 applications begins the next, of the last published point; it is handed over 25 or 40 rounds later on every machine alike.
- **Counted** on `layout_rw` with the long rows in: 1.01 and 0.98 of the applications, 16 and 14 inverses for 9. An inverse may be 60 rounds old and costs no more applications: 0.89 to 0.99 at every age.
- **Why not.** Only four of today's makings stop the card after the first five, and it takes one of them away: 0.6 of 47.5 s, where its line asked 4.3. A second length of step that comes into use stops the card all the same.
- **Lesson.** 14 inverses became 9 by another order of sums, at the same steps: what one run makes of them is chance.
- **What would reopen it.** A run that spends over a tenth of its time on renewed inverses.
- **Evidence.** [the host's part of a card's run](../../../research/campaign/card/host/README.md).

### CORE-LEVEL A card refactor scheduled by level or by column: DISCARDED (for blocks under GMRES)

**2026-12-22, campaign, both paths.** On the CPU: cannot exist: it is how a card's threads share one factor; a processor's form is ES-subtree and r5-S5. On a card: closed, priced: for one circuit a launch a level is 490 launches a factor on logic_10k, 1.6 ms on an H100, against 0.51 ms for a round's whole solve in the card's loop, which factors no large matrix. For lanes the measured stand-in lost to one core at one lane and tied at 64. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**What it is.** A card refactor in which many threads work inside one lane: one launch per dependency level, a thread per (row, lane), each row subtracting its sources in the host's order.

**Reasoning.** The core's card entry `lu_replay` is one thread per lane walking the whole factor. That form is right for thousands of small matrices and wrong for everything else: ESpice's kernel of the same shape took 130 ms at 4 lanes on a 1k post-layout matrix the host refactors in 0.58 ms. The stand-in's level form did 64 lanes for 0.56 to 1.25 single calls on an A100 and an H100. It still lost to one core at one lane on every matrix.

**What it assumed.** The core's pair price (18.1, 8.3 and 58.4 ps on an A100, H100 and L4) was measured at 16,384 to 131,072 lanes. The planner's rule therefore prices a regime no real query reaches, and the single-call term is 48 to 113x the host's.

**Lesson.** The bitwise oracle proves a kernel right, not useful. Its thread shape was never judged against round 4's finding.

**Next.** Time a level form at 16, 64 and 256 lanes on `tran_post_2k`'s matrix. Thin chains have hundreds of levels, and each queued launch costs 2 to 3.5 us, so levels x 3 us must stay below the host's time for the batch.

**Evidence.** [r4 gpu2: 6. The device LU, single call and batched](../sources/r4/gpu2/REPORT.md#6-the-device-lu-single-call-and-batched), [r4 gpu: T6. Lanes: batched refactor, level kernel, lanes](../sources/r4/gpu/REPORT.md#t6-lanes-batched-refactor-level-kernel-lanes-of-one-nonzero-adjacent-seconds-median-of-5-spread-under-3-unless-noted-and-time-relative-to-one-lane), [core gpu: 3. Calibration rows against round 4's](../../../research/gpu/REPORT.md#3-calibration-rows-against-round-4s); [card_lane_factor.c](../examples/card_lane_factor.c)

### U1 Lanes of one entry adjacent: TAKEN

**What it is.** In every batched value array the lanes of one matrix entry are adjacent: `v[entry * W + lane]`.

**Reasoning.** The same refactor kernel ran in both layouts. At saturation adjacent lanes cost 11.3 to 12.3 ps a pair against 94 to 112 on an A100, 5.9 to 6.7 against 38 to 49 on an H100, and 69 to 76 against 204 to 313 on an L4. A warp's 32 threads then read one run of memory instead of 32 lines. The host wants the same order for a SIMD load.

**What it assumed.** A stand-in kernel. The effect comes from the memory system, so it carries over.

**Next.** Settled. One accessor owns the rule.

**Evidence.** [r4 gpu: 5. Consequences for the brief](../sources/r4/gpu/REPORT.md#5-consequences-for-the-brief), [r4 gpu: T6. Lanes: batched refactor, level kernel, lanes](../sources/r4/gpu/REPORT.md#t6-lanes-batched-refactor-level-kernel-lanes-of-one-nonzero-adjacent-seconds-median-of-5-spread-under-3-unless-noted-and-time-relative-to-one-lane); code `core.lanes.laneIndex`

### U2 Lane count by bytes: TAKEN

**What it is.** Price a lane batch as max(one call, W x F x price of a pair-lane), with F the factor's multiply-subtract pairs.

**Reasoning.** On the stand-in's SRAM matrix the rule gives 0.162, 0.547 and 2.186 s at 256, 1,024 and 4,096 lanes, against 0.197, 0.575 and 2.192 measured. It replaced every "free lanes" count, which had been read off the wrong ceiling (R3-55).

**What it assumed.** It assumes the batch keeps the single call's schedule. ESpice's per-lane replay missed it by 1.5x at 64 lanes, because its call is a dependent chain.

**Lesson.** Round 4 said the brief's price was "three times too low". The audit corrected that: 24 bytes a pair were measured, 8 were modelled, and the constants agree. Compare prices only for the same bytes.

**Next.** Calibrate the price per kernel form. Kill line: off by more than 1.5x at 256 lanes.

**Evidence.** [r4 gpu: 2. Claims: expected, measured, verdict](../sources/r4/gpu/REPORT.md#2-claims-expected-measured-verdict), [r4 audit: 2. `gpu`, from its files](../sources/lead/round4-AUDIT.md#2-gpu-from-its-files), [core gpu: 3. Calibration rows against round 4's](../../../research/gpu/REPORT.md#3-calibration-rows-against-round-4s); code `plan/cost.zig` `lanePrice`

### U3 Solve form by right-hand sides: DISCARDED (no triangular solve is left on a card)

**2026-12-22, campaign, both paths.** On the CPU: won there for few right sides: one to 16 of them belong on the host (measured), which its solve forms by width already do. On a card: closed, priced: a rule to choose between forms of a triangular solve, and the card's loop has none; with a held matrix for 28 steps the best of these forms costs 206 us of launches an application against 7 for an inverse's two products. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**What it is.** Choose the card's solve form by the number of right-hand sides: host below 4, inverted supernode blocks from 4 to 16, plain rows only past 16 to 64.

**Reasoning.** One right-hand side is 9 to 30x slower on a card than on one core with a row schedule, and 2.2 to 8.9x slower with inverted blocks. The card passes one core at 4 to 16 right-hand sides with inverted blocks and at 16 to 64 with rows.

**What it assumed.** The thresholds are against one core. Against 16 cores solving 8 right-hand sides at once (about 4e9 pairs/s a core) the crossing moves to about 256 to 1,024 (argued here from T7). They are also this kernel's thresholds, not the card's: the audit says not to adopt them.

**Next.** Needed only with B2, B4 or a window. Calibrate then.

**Evidence.** [r4 gpu: T7. Triangular solve with a shared factor: (nonz](../sources/r4/gpu/REPORT.md#t7-triangular-solve-with-a-shared-factor-nonzero-right-hand-side-pairs-per-second-u-solve-unless-noted), [r4 audit: Do not adopt](../sources/lead/round4-AUDIT.md#do-not-adopt)

### F1 Inverted supernode blocks as a solve form: DISCARDED (for whole inverses)

**2026-12-22, campaign, both paths.** On the CPU: closed, counted: levels fall from 1,691 to 301, and one core does not wait for levels; the inverse adds entries and has to be made (core-K16). On a card: closed, measured and priced: 2.0 to 8.8x faster than rows and still 2.2 to 8.9x behind one core at one right side; for 28 steps on one held factor its 31 levels are 206 us of launches an application on an H100 against 7 for an inverse's two products. Taken to its end, whole blocks inverted, it is the card's loop. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**Settled 2026-12-22 (check): `hook`.** Lanes disagreed (linear: never tested). Same idea, same evidence; the status above is the one the code and the sources support.

**What it is.** Replace each supernode's pivot block by its inverse, so a whole supernode's rows come from one matrix product and depth falls from rows to supernodes. Bits change once (rounding class).

**Reasoning.** Levels fell from 404 to 1,003 down to 31 to 68 on four factors, and time by 2.0 to 8.8x on three cards. That is still 2.2 to 8.9x behind one host core at one right-hand side.

**What it assumed.** The baseline of 1 right-hand side is the wrong use. The gain matters for shared factors with many of them, and for thin factors, where depth is all there is.

**Lesson.** The level ratio (up to 30x) was quoted before the time ratio (up to 8.8x) existed. Count, then time.

**Next.** Host side: `linear` owns it. Card side: only after CORE-45, on a factor with fronts wider than 454.

**Evidence.** [r4 gpu: 2. Claims: expected, measured, verdict](../sources/r4/gpu/REPORT.md#2-claims-expected-measured-verdict), [r4 hardware2: 1.3 Solve depth with inverted blocks or partitio](../sources/r4/hardware2/REPORT.md#13-solve-depth-with-inverted-blocks-or-partitioned-inverses), [r3 audit: (a) Post-layout depth: F1, X1, L1 and the real m](../sources/lead/round3-AUDIT.md#a-post-layout-depth-f1-x1-l1-and-the-real-matrices); [card_solve_inverted_blocks.py](../examples/card_solve_inverted_blocks.py); code `sparse_lu/solve_forms.zig` (host)

### L1 Partitioned inverse solve: pointer to L1

**Settled 2026-12-22.** One idea, one verdict: [L1](06c-linear-solver-reuse-solve-sweeps.md#l1-partitioned-inverse-products-only-discarded-for-mx-inverse). Below is this lane's reading, kept for its numbers. Its ledger row said: status hook; built on the host without reordering: 12,868 factors against 1,691 levels; best number 12.4x over cuSPARSE on a V100 (published).

**What it is.** Partitioned inverse: write the inverse of L as a product of a few sparse factors, so a solve is that many sparse products.

**Reasoning.** Published at 12.4x over cuSPARSE on a V100, on structural and grid matrices, never a circuit. The core built the host form without reordering and got 12,868 factors against 1,691 levels: worse, because the method needs an ordering chosen for it.

**Lesson.** Half a method ported. The partition only shortens depth after a reordering that groups columns, and that half was left out.

**Next.** Add the reordering of Alvarado and Schreiber on the host and count factors on `tran_post_2k` and the mesh. Kill line: more factors than F1 has supernode levels.

**Evidence.** [r4 hardware2: 1.3 Solve depth with inverted blocks or partitio](../sources/r4/hardware2/REPORT.md#13-solve-depth-with-inverted-blocks-or-partitioned-inverses), [r4 audit: 1. Rerun](../sources/lead/round4-AUDIT.md#1-rerun), [FIDELITY: 1. The fidelity table](../sources/lead/FIDELITY.md#1-the-fidelity-table)

### R4-PANEL 16-row panels in the card solve: DISCARDED

**2026-12-22, campaign, both paths.** On the CPU: cannot exist: threads of a card holding rows in registers; a processor's form is its tiles. On a card: closed, priced: 1.7 to 2.7x on row solves with thousands of right sides. A window brings 28, and there the levels cost 206 us an application at best against 7 for an inverse's two products. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**What it is.** In a card's triangular solve, one thread loads each `x[k]` once and applies it to up to 16 rows of a supernode held in registers.

**Reasoning.** 1.7 to 2.7x the row form at 16,384 right-hand sides (3.3 to 6.0e11 pairs/s). It is the cheap half of F1 and keeps the bits if each row keeps its own order.

**Next.** Comes with U3.

**Evidence.** [r4 gpu: 3. Notes on the measurements (tables T1 to T9 ar](../sources/r4/gpu/REPORT.md#3-notes-on-the-measurements-tables-t1-to-t9-are-at-the-end)

### ES-G2 Supernode chunks as the card LU's ticket unit: DISCARDED

**2026-12-22, campaign, both paths.** On the CPU: cannot exist: how a card's threads take columns of one factor. On a card: closed, priced: even at its model's best, 0.4 ms a factor on an A100, the solves of the same kernel stay at 4.5 ms (measured), against 0.71 ms for a round's whole solve in the card's loop. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**What it is.** The card's LU hands out chunks of consecutive columns of one supernode instead of single columns. Runs of source columns are applied with no barrier inside, then a short sweep finishes the chunk. One loaded L value feeds every column of the chunk, and every slot keeps the host's subtraction order, so bits hold.

**Reasoning.** Today's kernel spends about 3,000 dependent steps at 1.6 to 2.0 us each on datacenter cards and moves 84 bytes a pair where 8 are needed. Chunks attack both. The model says 2.3 to 4.6 ms becomes 0.4 to 1.2 ms.

**What it assumed.** That model was already wrong once: the call measured 11.9 ms on an A100 where it said 4.5 to 8.3. Compare the target with 16 host cores running tiles (1.3 to 1.4 ms on the bench's mesh, PLAN step 4), not with ESpice's 8-lane host at 11.5 ms.

**Next.** ES-M0 first. Then the offline count: go if H x hand-off + (S - H) x in-chunk step is under half of today's chain.

**Evidence.** [espice 05: G2 Supernode panels in the device LU](../sources/espice/05-levers-gpu.md#g2-supernode-panels-in-the-device-lu), [espice 10: 5. Mapping onto `kernels/lu.zig` and `lu_tables.](../sources/espice/10-device-lu-chain.md#5-mapping-onto-kernelsluzig-and-lu_tableszig), [r4 gpu2: 6. The device LU, single call and batched](../sources/r4/gpu2/REPORT.md#6-the-device-lu-single-call-and-batched)

### ES-G7 Dense tail of the card's triangular solves: DISCARDED

**2026-12-22, campaign, both paths.** On the CPU: cannot exist: the last blocks of a card's own triangular solve. On a card: closed, priced: it shortens the solves behind a whole factor, and that factor alone is 7.2 to 7.4 ms on an A100 (measured), ten times a round's whole solve in the card's loop, 0.71 ms. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**What it is.** The last 2,048 to 3,072 rows of a thick factor are solved in blocks of 64, each waiting for the one before. Stage 1 loads the block before waiting and sweeps by dependency level; stage 2 stores the tail dense; stage 3 inverts the 64x64 diagonal blocks.

**Reasoning.** The tail is 3.3 of 8.8 ms on a 4060 and the solves are 4.5 of 11.9 ms on an A100, for microseconds of arithmetic. Stages 1 and 2 keep bits. Stage 1 is written and bitwise on host threads; no card ran it.

**What it assumed.** A card should not solve one right-hand side at all (U3). Worth it only if the whole Newton loop stays on the card.

**Next.** Fold into a level or chunk refactor if ES-G5 reopens.

**Evidence.** [espice 05: G7 The dense tail of the device solves](../sources/espice/05-levers-gpu.md#g7-the-dense-tail-of-the-device-solves), [r4 gpu2: 6. The device LU, single call and batched](../sources/r4/gpu2/REPORT.md#6-the-device-lu-single-call-and-batched)

### ES-G9 Lanes of a thick circuit on the card: OPEN

**2026-12-22, campaign, both paths.** On the CPU: the rival: W corners on W cores, each its own run. On a card: open, run B, for corners of one thick circuit only: the loop with corners as more lanes of the same launch is timed first.

**What it is.** Lanes of a thick circuit: a block of threads takes one target column for W lanes with shared index tables.

**Reasoning.** Tables, tickets and barriers are paid once for W lanes, and each load is contiguous. ESpice never built it. Its batched refactor is one thread per lane, and that measured 130 ms at 4 lanes against 0.58 ms on the host.

**What it assumed.** The measured loss is of the other form. It says nothing against this one.

**Next.** Same experiment as CORE-LEVEL.

**Evidence.** [espice 05: G9 Lanes of a thick circuit](../sources/espice/05-levers-gpu.md#g9-lanes-of-a-thick-circuit), [r4 gpu2: 6. The device LU, single call and batched](../sources/r4/gpu2/REPORT.md#6-the-device-lu-single-call-and-batched)

### ES-M0 Attribute one chain step: OPEN

**2026-12-22, campaign, both paths.** On the CPU: cannot exist: a processor has no such step. On a card: open, run C, not urgent: it explains the step of a whole factor on a card, which no plan makes any more.

**What it is.** Three tiny kernels that split one chain step into barrier, hand-off and work: the refactor without its growth test, two blocks passing a done stamp back and forth, and K barrier steps through shared and through global memory.

**Reasoning.** The step was modelled at 0.85 to 1.23 us and measured at 2.0 (A100), 1.6 (H100) and 1.4 (4060). Nobody knows what it consists of, and every plan for a card LU rests on it.

**Lesson.** Named in the ESpice note, in round 3's plan as item 6 and in round 4's leftovers. Three rounds rented cards without running it, because there was "no entry point without writing kernels".

**Next.** Half an hour on one card, together with CORE-LEVEL.

**Evidence.** [espice 05: G2 Supernode panels in the device LU](../sources/espice/05-levers-gpu.md#g2-supernode-panels-in-the-device-lu), [r3 hardware: 3. GPU measurement plan (ten measurements)](../sources/r3/hardware/REPORT.md#3-gpu-measurement-plan-ten-measurements), [r4 gpu2: 8. Not measured, and why](../sources/r4/gpu2/REPORT.md#8-not-measured-and-why)

### B2 Lane-shared mesh, lane-own cells: pointer to B2

**Settled 2026-12-22.** One idea, one verdict: [B2](07-large-and-post-layout.md#b2-one-mesh-factor-for-all-lanes-thin-cells-per-lane-open-re-judge). Below is this lane's reading, kept for its numbers. Its ledger row said: status never tested; counts only; best number 2.0 to 2.7x less work a lane on real designs (counts).

**What it is.** A mismatch or corner ensemble of one extracted design: one f32 factor of the metal mesh for all lanes, a thin factor per lane for the transistors, and a Krylov loop per lane whose mesh solve handles all lanes at once.

**Reasoning.** On real designs the thin part is not thin: the saving fell from 46x (synthetic) to 2.0 to 2.7x less work a lane (counts). The shared solve runs at 3.3 to 6.9e11 pairs/s on datacenter cards.

**What it assumed.** Assumes all lanes take the same step, since the mesh factor holds C/h.

**Lesson.** The 46x came from a synthetic family with exact 5x5 cell blocks. Real wire interiors hold 59 to 82% of the pivots' work.

**Next.** 64 lanes of one extracted deck with production models, after N2 passes its own test. Kill line: under 1.5x over per-lane N2 on the same card.

**Evidence.** [round 2: B2. Lane-shared mesh, lane-own cells (new; fuses](../sources/lead/RESEARCH-challengers-v2.md#b2-lane-shared-mesh-lane-own-cells-new-fuses-b1-with-a4), [r3 audit: (b) B1 on real designs, and the work built on B1](../sources/lead/round3-AUDIT.md#b-b1-on-real-designs-and-the-work-built-on-b1), [r4 gpu: T7. Triangular solve with a shared factor: (nonz](../sources/r4/gpu/REPORT.md#t7-triangular-solve-with-a-shared-factor-nonzero-right-hand-side-pairs-per-second-u-solve-unless-noted)

### B6 Time lanes on a chain-bound factor: pointer to r2-B6

**Settled 2026-12-22.** One idea, one verdict: [r2-B6](04b-parallel-in-time.md#r2-b6-time-lanes-on-a-chain-bound-factor-discarded). Below is this lane's reading, kept for its numbers. Its ledger row said: status never tested; re-priced from 7-57x to 0.8-12x (model); best number 0.8 to 12x (model).

**What it is.** Solve a window of 55 to 263 time steps as complex lanes of one factor, on a circuit whose factor is bound by its dependency chain (ParaDiag as a preconditioner).

**Reasoning.** The free lanes behind it were a misreading (R3-55). Re-priced by bytes, 7 to 57x became 0.8 to 12x. Its kill line, 64 lanes above 4 single calls, passes with one kernel's slow chain and fails with another's.

**What it assumed.** One averaged Jacobian for the window fails when a transistor cuts off: 319 passes against 11 to 18 on mild input.

**Lesson.** The gain was multiplied out from a lane count nobody had measured.

**Next.** Superseded in shape by WIN, which couples the steps exactly. Keep ParaDiag for linear windows only, one 64-lane complex refactor deciding it.

**Evidence.** [round 2: B6. Time lanes on a chain-bound factor (supersed](../sources/lead/RESEARCH-challengers-v2.md#b6-time-lanes-on-a-chain-bound-factor-supersedes-a8-h2-only), [r3 hardware: 1.10 The model numbers behind B2, B4 and B6](../sources/r3/hardware/REPORT.md#110-the-model-numbers-behind-b2-b4-and-b6), [r4 gpu: 5. Consequences for the brief](../sources/r4/gpu/REPORT.md#5-consequences-for-the-brief)

### A8 ParaDiag transient window: pointer to r1-A8

**Settled 2026-12-22.** One idea, one verdict: [r1-A8](04b-parallel-in-time.md#r1-a8-paradiag-a-window-as-shifted-complex-solves-open-re-judge). Below is this lane's reading, kept for its numbers. Its ledger row said: status closed: measured; loses on CPU and FP64-poor cards; best number 8 to 32x the arithmetic (toy counts).

**What it is.** ParaDiag: an FFT over a window of equal steps splits it into independent complex systems `(lambda C/h + G) y = r`, used to precondition the whole window.

**Reasoning.** 2 to 3 passes when linear, 11 to 32 when mildly nonlinear, 319 to 540 once a transistor cuts off. It does 8 to 32x the arithmetic of stepping even in the mild cases.

**What it assumed.** Judged at one card lane = 1/120 of a core. The convergence failure on switching inputs does not depend on that.

The discard covers this preconditioner, not windows in general. WIN's exact sweep needs 1.1 to 1.4x the evaluations on a toy where this needed hundreds of passes.

**Lesson.** "Nothing wins parallel in time" was written from this one method.

**Next.** Nothing for switching circuits. For linear windows see X6.

**Evidence.** [round 1: A8. ParaDiag transient: a time window as batched](../sources/lead/RESEARCH-challengers.md#a8-paradiag-transient-a-time-window-as-batched-complex-shift-solves), [round 2: A8. ParaDiag transient: **verdict changed for H2](../sources/lead/RESEARCH-challengers-v2.md#a8-paradiag-transient-verdict-changed-for-h2-a-conditional-win-still-loses-on-h0-and-h1-superseded-by-b6)

### X6 Rational window solver: pointer to r3-X6

**Settled 2026-12-22.** One idea, one verdict: [r3-X6](04b-parallel-in-time.md#r3-x6-rational-one-shot-window-taken-circuits-without-a-transistor). Below is this lane's reading, kept for its numbers. Its ledger row said: status never tested; solve counts on source-free windows; best number 4 to 5 parallel against 6 to 16 sequential solves (counts).

**What it is.** A rational approximation of the matrix exponential turns a linear window into 4 to 5 independent complex solves instead of 6 to 16 steps.

**Reasoning.** Solve counts on windows with no sources and no edges, 1,009 to 1,600 unknowns. It fits the memory-bound lane count on one deck and is marginal on another.

**Next.** Add sources and one pulse edge on the RC cases, host only. Kill line: more solves than steps.

**Evidence.** [r3 audit: (c) `hardware` against round 2](../sources/lead/round3-AUDIT.md#c-hardware-against-round-2), [r3 audit: 4. Overclaims](../sources/lead/round3-AUDIT.md#4-overclaims)

### F2 Front refresh across Newton passes: DISCARDED

**2026-12-22, campaign, both paths.** On the CPU: closed, counted: 4.2 to 4.8 times the factor's arithmetic at three iterations, and arithmetic is what a processor pays for. On a card: closed, priced: refreshing the inverse of one mesh of 962 nodes for 28 steps by three iterations is 5.2 ms a round on an H100 at the rate of its dense products (18 on an A100), where caravel_clocking may spend 2.0 on everything. One matrix a mesh for the whole run costs 1.15 to 1.38 times the waits and no refresh (counted). Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**Settled 2026-12-22 (check): `never tested`.** Lanes disagreed (solve: hook; solve: hook). Same idea, same evidence; the status above is the one the code and the sources support.

**What it is.** Keep the inverse of the widest front and refresh it each Newton pass by a few Newton-Schulz products instead of factoring again.

**Reasoning.** It is the only idea in five rounds that shortens the refactor's own chain, and it trades depth for arithmetic, which a datacenter card has. 2 to 6 iterations; at three it costs 4.2 to 4.8x the factor's arithmetic, at six 8 to 9x.

**What it assumed.** One root front, with exact children, at one bias change.

**Next.** Host prototype on the mesh's root front over a real Newton sequence. Kill line: more than 3 products a pass. Card only if ES-G2 leaves the root on the critical path.

**Evidence.** [r3 audit: 4. Overclaims](../sources/lead/round3-AUDIT.md#4-overclaims), [brief: 2.5 The state of the research](../sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research)

### F3 Chain-free solves of one block: TAKEN (on a card, with r3-product; counted, not timed)

**2026-12-22, campaign, both paths.** On the CPU: closed for sweeps, measured: 10 to 98 outer iterations against 4. As a thinned inverse of a held factor it is the matrix batch's mx-inverse, two products for 0.75 to 3.9 times the entries of the sweeps (counted there). On a card: won there, counted and priced: the blocks' solves are products with their inverses (cg-couple), and between them a kept polynomial (r3-product): 74 waits against 198 on logic_10k, 18.6 ms against 21.5 for the loop on an H100. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**What it is.** Replace a block's triangular solves by Jacobi sweeps, approximate inverses or local inverses, to remove the chain.

**Reasoning.** Divergence, or 10 to 98 outer iterations against 4.

**What it assumed.** An outer iteration costs more than the chain it removes on every size tried. Cheaper evaluation does not change that.

**Next.** None for one block; F1 removes depth exactly. The other use, a chain-free preconditioner for the whole torn system, is round 3's X3: untested on real designs and kept open by `linear` in [06d](06d-linear-solver-on-a-card.md).

**Evidence.** [r3 audit: 5.4 Dead (measured, and reproduced here unless m](../sources/lead/round3-AUDIT.md#54-dead-measured-and-reproduced-here-unless-marked), [round 2: C.1 Techniques](../sources/lead/RESEARCH-challengers-v2.md#c1-techniques)

### A2 f32 PCG on the rail block on a card: pointer to A2

**Settled 2026-12-22.** One idea, one verdict: [A2](07-large-and-post-layout.md#a2-mesh-solve-by-conjugate-gradients-or-multigrid-discarded). Below is this lane's reading, kept for its numbers. Its ledger row said: status closed: measured; 45 to 68 inner iterations an outer; best number 10x the cost of an exact factor (counts).

**What it is.** Solve the supply mesh in f32 on the card by conjugate gradients, inside an f64 Krylov loop on the host.

**Reasoning.** 45 to 68 inner iterations an outer one; 10x the work of an f32 factor, which costs no extra outer iteration. A multigrid cycle was 1.3 to 1.6x on a toy mesh and 225 direct solves on a real grid.

**What it assumed.** Counts, so the discard is independent of the machine for meshes up to 76k nodes.

**Next.** Grids too large to factor (millions of nodes). Not one of our cases.

**Evidence.** [round 2: A2. f32 SpMV-only PCG on the rail block: **dead](../sources/lead/RESEARCH-challengers-v2.md#a2-f32-spmv-only-pcg-on-the-rail-block-dead-as-written-survives-as-an-f32-factor-or-an-amg-v-cycle-inside-b1), [brief: 2.5 The state of the research](../sources/lead/circuit-core-build-prompt.md#25-the-state-of-the-research)

### B7 Order for depth on a card: pointer to ES-M6

**Settled 2026-12-22.** One idea, one verdict: [ES-M6](06d-linear-solver-on-a-card.md#es-m6-an-ordering-that-shortens-the-trunk-b7-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status built; measured on synthetic and real structure; best number depth 1,009 to 291 columns (counts).

**What it is.** Order the matrix by its critical path, not its fill, when a card factors it.

**Reasoning.** Nested dissection gives 291 columns of depth against 507 (minimum degree) and 1,009 (COLAMD) on the synthetic mesh, with the least fill as well. The planner prefers the shallower order when the factor is pinned or placed on a card.

**What it assumed.** No card factors anything yet, so the branch has never mattered.

**Next.** Nothing until CORE-LEVEL.

**Evidence.** [round 2: B7. Order for depth on H2 (ESpice's M6, now meas](../sources/lead/RESEARCH-challengers-v2.md#b7-order-for-depth-on-h2-espices-m6-now-measured-on-the-synthetic-family); code `plan/place.zig`

### R2-IDX Index compression in card kernels: DISCARDED

**2026-12-22, campaign, both paths.** On the CPU: cannot exist: it packs the index tables of a card's kernels. Narrower indices in the host's scalar walk, 4 of its 12 bytes a pair, are another idea and untested. On a card: closed, counted: with 28 steps of a value side by side an index is 0.6% of the bytes of a product, so half of it is nothing. The 12 of 44 bytes were at one lane of a whole factor.

**What it is.** Store a card kernel's index tables narrower: 16-bit relative destinations, or one row map per run of columns.

**Reasoning.** The rounds keep saying bytes bind on cards, and in the counted refactor kernel 12 of 44 bytes a pair-lane are indices at one lane. Lanes share them, so the gain shrinks with W. ESpice's `dmap` is already 2 bytes and still streams 311 MB from memory on one deck.

**Next.** `lu_replay` with u16 offsets at 64 lanes. Kill line: under 1.1x.

**Evidence.** [round 2: C.2 Fit to each simulator kernel](../sources/lead/RESEARCH-challengers-v2.md#c2-fit-to-each-simulator-kernel), [r4 hardware2: 1.1 Lanes a batched sparse factorisation carries](../sources/r4/hardware2/REPORT.md#11-lanes-a-batched-sparse-factorisation-carries), [espice 10: 2. Roofline for the refactor](../sources/espice/10-device-lu-chain.md#2-roofline-for-the-refactor)

### R2-SHARE A shared factor makes a card FP64-bound: DISCARDED

**2026-12-22, campaign, both paths.** On the CPU: cannot exist: a claim about a card's f64 pipe. That one factor serves many right sides is taken on a CPU, 7 to 15 times faster than copies (lin-shared-factor, measured).

**What it is.** The claim that a factor shared by many right-hand sides fills a card's FP64 pipe.

**Reasoning.** Best rate 6.9e11 pairs/s on an H100, 4% of its pipe. Each right-hand side still loads and stores its own value, so bytes bind at any width.

**What it assumed.** Measured on cards.

**Next.** None. Price such solves by bytes.

**Evidence.** [r4 gpu: 2. Claims: expected, measured, verdict](../sources/r4/gpu/REPORT.md#2-claims-expected-measured-verdict), [r3 audit: (c) `hardware` against round 2](../sources/lead/round3-AUDIT.md#c-hardware-against-round-2)

### R3-55 55 to 263 free lanes on one chain: DISCARDED

**2026-12-22, campaign, both paths.** On the CPU: cannot exist: lanes that ride free on another's chain are a card's; a processor's lanes are the width of its vector.

**What it is.** "55 to 263 lanes ride free on one chain."

**Reasoning.** That is where arithmetic equals chain time. The same source says bytes bind first, at 4 to 13 and 20 to 61 lanes.

**Lesson.** Two rounds quoted one line of a table row and skipped its next sentence. B6's 57x came from it.

**Next.** Use U2.

**Evidence.** [r3 hardware: 1.7 "55 to 263 lanes ride one chain"](../sources/r3/hardware/REPORT.md#17-55-to-263-lanes-ride-one-chain), [r3 audit: (c) `hardware` against round 2](../sources/lead/round3-AUDIT.md#c-hardware-against-round-2)

### R3-H2 Three-ceiling lane price: DISCARDED (replaced)

**2026-12-22, campaign, both paths.** On the CPU: cannot exist: a price for a card's lanes; a processor's batch has its own rows in the machine file.

**What it is.** Free lanes as the smallest of three ceilings: pipe, L2 and HBM.

**Reasoning.** Right in structure. U2 with a measured price a pair says the same with one number instead of three rates.

**Evidence.** [r3 hardware: 5. Candidates](../sources/r3/hardware/REPORT.md#5-candidates)

### R4-K1 Two free-lane counts: DISCARDED (replaced)

**2026-12-22, campaign, both paths.** On the CPU: cannot exist: as R3-H2, a count of a card's free lanes.

**What it is.** Two free-lane counts, one for lanes that own their factor and one for solves on a shared factor.

**Reasoning.** The solve's formula predicted 40 to 140 free right-hand sides; the row solve stayed flat to about 4,096, because its level time is 16 to 57 us where 1 to 5 was assumed.

**Lesson.** The formula was fine and its latency input was a guess.

**Next.** Calibrate the level time if a card ever solves.

**Evidence.** [r4 hardware2: 1.2 Shared factor with many right-hand sides](../sources/r4/hardware2/REPORT.md#12-shared-factor-with-many-right-hand-sides), [r4 gpu: T7. Triangular solve with a shared factor: (nonz](../sources/r4/gpu/REPORT.md#t7-triangular-solve-with-a-shared-factor-nonzero-right-hand-side-pairs-per-second-u-solve-unless-noted)

### R4-CUDSS cuDSS as the card's solver: OPEN

**2026-12-22, campaign, both paths.** On the CPU: cannot exist: a library for cards. On a card: open, run D, a yardstick: it would have to factor and solve 28 steps in a row in 2.1 ms a round on an H100 to matter for a layout of 4,000 unknowns (priced). Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

**What it is.** NVIDIA's closed sparse direct solver, with batches of one pattern.

**Reasoning.** 64x the lanes for 4.1x the time on a small grid. It has a 40x cliff at batch 16 and NaN reports above about 160 in version 0.8.0, and its bits differ from run to run unless a slower mode is set.

**Next.** Not as a dependency. One run on `tran_post_2k`'s matrix would say how far CORE-LEVEL is from NVIDIA's own.

**Evidence.** [r4 hardware2: 1.1 Lanes a batched sparse factorisation carries](../sources/r4/hardware2/REPORT.md#11-lanes-a-batched-sparse-factorisation-carries), [espice 10: 3.2 Supernodal and multifrontal on GPUs](../sources/espice/10-device-lu-chain.md#32-supernodal-and-multifrontal-on-gpus)

### card-own Each row's own diagonal behind the held inverse: TAKEN for cards
Correcting a few rows exactly behind the held solve needs those rows chosen, and clustered, in every round. Correcting every row by its own diagonal needs no choice and takes fewer applications on both layouts counted. It costs one product with `G + w C` a stage. On logic alone blocks of two unknowns count better (277 applications for 334); a second preconditioner was not worth its code there.

### card-lattice Held inverses on a lattice of step lengths: TAKEN for cards
The first window's steps double, so "a new inverse when none is within a half" made one a step: seven or eight, all wanted before the first round. A step twice as long as its inverse's costs few applications, because where the capacitors rule the held matrix is off by a factor alone. The lattice starts at the longest step, which most steps of a layout have exactly. Ratios of 3 and 6 were tried: 3 makes a fifth inverse, 6 takes 361 applications for 353 on `logic_10k`. Tuned on three circuits; ten others gave every step with it.

### card-ahead Applications launched before the last one was looked at: DISCARDED

**2026-12-24, on an H100:** 0.996 and 0.998 of the time on the two layouts, against a line of 0.97. Out of the program too.
Nothing is gained on a card where a wait costs some 6 us and an application 100: what the waits give the wasted applications take. The bytes do not change, since what was launched too much is not read.

### card-group Smaller groups for the transistor's launch: DISCARDED below 128 threads
From 256 to 128 threads a tenth is won; below that nothing changes, so the processor is full and its two double-precision units a clock are the limit. What helped was elsewhere: all cards of a kernel in one launch, 2.7 to 1.0 ms a round, where eleven launches had each filled under half of the processors.

### card-step One step at a time on a card: DISCARDED
- **What it is.** The CPU's own method moved over: each Newton iteration of each step solved alone behind the held inverse.
- **What closed it (2026-12-23).** 3,268 rounds and 15,429 applications on `digital_pll_use` against 326 and 2,212 in a window of 12 (counted); `loop.cu` on `logic_10k` 285 ms against 153 (measured, RTX 3070).
- **Reasoning.** A card pays by the wait and by the launch, and both come once a round and once an application. Twelve steps at once make seven times fewer of either for a tenth more evaluations.
- **What would reopen it.** A card that needs no wait to read a verdict.

### card-patch Exact patches on the rows the held matrix misses: DISCARDED for card-own
- **What it is.** After the held solve, a few rows chosen each round are solved exactly in small clusters.
- **What closed it (2026-12-23).** 2,605 applications for 2,338 with every row's own diagonal on `digital_pll_use`, 3,080 for 2,629 on `caravel_clocking_use` (counted); the layout's solve 375 ms for 335 (measured, RTX 3070).
- **Reasoning.** Nine of ten clusters were a single row. For those the patch is the diagonal, with a choice, an inverse and a clustering a round on top.
- **What would reopen it.** Rows that leave the held matrix together, in clusters a diagonal cannot stand for.

### card-poly A kept polynomial in place of GMRES on a card: DISCARDED for now
- **What it is.** The polynomial of an earlier round's directions is applied without dot products and without a wait.
- **What closed it (2026-12-23).** Saves at most 30% of the solve: dots, updates and waits (argued from the parts of an application, RTX 3070); one product with it in f32 takes 0.72 of f64's time (measured there).
- **Reasoning.** It is a second way to solve with its own test for when it no longer fits. The first way had to stand before it.
- **What would reopen it.** The paid run, if waits and dots are over a third of an application on an H100; it uses the same kernels.

### card-domains Domains with a coarse solve in place of the held inverse: OPEN

- **What.** The device-free matrix cut into domains of 256 rows that overlap, each inverted whole, all at once and on the card, with a coarse solve that joins them.
- **The bound.** An H100 waits 7.6 of its 21.0 s on `layout_rw` for inverses that the host makes: at most 1.57 times, on circuits of that size alone. Domains of 1,024 rows would read 627 MB an application for today's 82.
- **The count of 28 December 2026 is void.** Its transistors were drawn, not taken from a run, and even the whole inverse then took 77 to 236 applications where the core takes 7. It says nothing for or against.
- **Independent:** the domains, lanes of one launch; the coarse solve waits for all of them. **Next.** Matrices dumped from a run, then `research/parallel/domains.py`; kill over 1.5 times the whole inverse's applications. On processors the family is closed (A1, N1, N3). [Record](../../../research/parallel/README.md).
