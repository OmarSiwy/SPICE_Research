# Kill lines of `research/tran`, each committed before its run and never edited

## 1. `kernel-phases`: a transistor's kernel cut into pieces that fit the processor's instruction stores (28 December 2026)

**Why.** `bsim4va.Kernel(8).transient` is 51.6 KB of code on AVX2 (7,897 instructions a call of eight transistors, the bench card), 47 to 112 KB on other cards, and the
first instruction cache holds 32 KB. By samples on `sram_10k` its instructions come from the decoder and not from the store of decoded ones (1,355 of 1,398 M), and
the back end holds dispatch up in under a tenth of its cycles. The record's word that the kernel fits (r5 evaluation: 23 KB) was of AVX-512, or of four lanes.

**The idea.** The body is straight-line code, every value written once. Cut it into P pieces at places where few values live; run piece 1 over a pack of transistors, then piece 2, ...,
what lives across a cut in a buffer of the pack. Each piece then stays in the decoded store or the first cache while it loops. The same operations in the same order: the same bits.

**The line** (a program of its own, one core with its sibling idle, `timed.sh`, least of many turns; the bench card's table out of a running program, 64 transistors a pack, points of 0 to 1.2 V):
the best cut takes at most **0.80** of the cycles a transistor of the better of today's `Kernel(4)` and `Kernel(8)`, every bit the same. Over it: closed.

**What came, 28 December 2026 (both runs ended DISTURBED by others' work, so no time here is final):** the best cut takes 1.02 and 1.06 of the better of today's two, where 0.80 was asked; 72 variants, all the
same bits. The reason given above is refuted: with 0.13 to 0.8 of its instructions from the decoded store a cut kernel still does 1.4 to 1.8 instructions a cycle, as the whole one does. Constants kept as whole
vectors, so that nothing spreads them, 1.10 to 1.14. Sixteen lanes in place of eight: the same. One quiet run is owed before this is closed.

## 2. `cmg-replay`: FinFETs may sleep too (28 December 2026)

**Why.** Replay takes a model whose name begins with `bsim4va` and no other (`kept_shape.judged`), because the corners of other models were unknown to the rule (RB3). So every BSIM-CMG transistor is evaluated in every
iteration, at 94% of a run. The trial: the same rule, unchanged, takes `bsimcmg` kernels, which have no limiter; two places in a copy of the tree (`finfet-replay.patch`).

**Circuits:** the chains `asap7_500` and `asap7_2000` of the paper, and logic, rings, memory and a sampler of the campaign as FinFETs (`finfets.py`): seven. **Arms:** A today's; B today's with the updated point published; C replay.

**The line.** Speed: instructions of the whole run, one worker, C over A at most **0.60** on the mean, none over 1.00. Accuracy, as `research/kinds` judged BSIM4: rms and worst error against a careful run of our own
(no replay, a tenth of the tolerances, an eighth of the longest step), C over B at most **1.02** on the mean and **1.10** on any one. BSIM4 circuits keep every byte. One miss: it needs a rule of its own before it is offered.

## 3. `cmg-width`: BSIM-CMG at eight lanes (28 December 2026)

It has no row in the machine file, so it runs at the build's default of four, where BSIM4's kernel has a measured row that says eight. **The line:** whole runs of `asap7_500` and `asap7_2000`, one core, ALONE, pinned to
eight over four: at most **0.95**, the same bytes.

## 4. `cmg-units`: its shapes with the cards' zeros and ones folded (28 December 2026)

112 of 358 constants of the n card's table are 0, 1 or -1, and the shapes are built with `units = false`. **The line:** at most **0.85** of the kernel's instructions and of its time an evaluation, currents and charges within
1e-12 of today's, relative to the row. Its price is a shape more a card where zeros differ, and 146 s of one processor each in a build that has the model.

## What came of 2, 3 and 4 (28 December 2026)

**A change to the circuits after the first look at an answer, said openly:** `finfets.py` first gave a p channel as many fins a micrometre as an n channel. ASAP7's p is nearly as strong as its n, so the memory's cells could hardly be written, and *today's* two published points
ended with cells in opposite states. The p channels have half the fins since. The memory is marginal still (ngspice's point lies 556 mV rms from the same steps solved to rounding), so it judges no accuracy here; its speed is counted.
And a careful run cannot show replay's share on the chains and rings, whose 5 ps steps err by 94 and 189 mV rms against edges of some picoseconds: the campaign's added error, on the same grid, was asked instead (`added.py`).

**2, `cmg-replay`: held.** Instructions over today's 0.42, 0.42, 0.54, 0.54, 0.60, 0.62, 0.84, mean **0.57** (0.60 asked), none over 1. Added error over its limit: 0.001 at most on chain, logic and ring, 0.67 on the sampler, where today's updated point has 0.44.
The same iterations and points. By pairs C over B 1.0000 on chain, logic and ring, 0.952 rms and 1.009 worst on the sampler, 24 pairs each. BSIM4's bytes stand on three circuits. Awake in an iteration: 12% on the chains, 26 to 58% elsewhere. Not asked: other cards than ASAP7's, a card with inner nodes, a resonator.
**3, `cmg-width`: not decided.** 0.880 and 0.886, the same bytes, where 0.95 was asked, but the run was DISTURBED and its copy 1.1 and 2.9% off.
**4, `cmg-units`: missed by the letter.** The kernels take 0.755 and 0.790 of the instructions and, in a disturbed run, 0.78 and 0.82 of the cycles at eight lanes (0.85 asked); charges lie within 5e-15 of today's, currents within 5.8e-12 and 1.05e-11, where 1e-12 was asked.
The line was tighter than the project's own for a kernel, 1e-9 of VerA's evaluation (`tests/model_kernels.zig`), which it would have to pass. 17 of 44 exponentials and 7 of 31 logarithms go: four corrections of the surface potential that a zero of the card switches off were worked out and thrown away.

**All three together,** whole runs, one core, nine pairs, DISTURBED: 0.278, 0.272, 0.385, 0.365, 0.456, geometric mean **0.345** (`logs/finfet-all-three.txt`).

## 5. `replay-tiles`: looking and evaluating a tile at a time (28 December 2026)

**Why.** From 10,000 to 100,000 transistors the clock tree takes 9.2 times the instructions and 17.1 times the cycles (one thread, one run, a machine at work). Replay looks at every transistor, and only then evaluates the awake; the second walk finds the first one's
columns gone from the cache. **The bound,** from those samples, each function at the instructions a cycle it has at 10,000: carrying columns to and from the packs, learning and limiting would save 10.1 of 52.7 G cycles, 19%. The pull is another 12% and is not in this trial.
**The form.** The two runs over all blocks become one loop over tiles of blocks, look then evaluate; 15 lines in `replay.zig`. Same elements, same arithmetic: the same bytes.
**The line.** At the best tile, one thread, pairs: cycles at most **0.90** on the mean of `logic`, `sram` and `ring` of 100,000 transistors (ten copies of the 10,000 side by side, `copies.py`), none over 1.00; circuits of 1,000 and 10,000 at most 1.01 each; every byte the same.

## 6. `wake-tight`: fewer evaluations for nothing (28 December 2026)

**Why.** On 19 circuits of BSIM4 22 to 76% of the evaluations, 52% on the median, would have stayed inside replay's own budget on the old line (`trace.patch`, `logs/trace.txt`), on seven of FinFETs 32 to 53%. The rule's estimate of the remainder is too large.
**What is tried,** on top of research-four's trial (its line D: a row at ground has no budget; an iteration in which nobody woke ends the step): the rule's three constants, each by itself and then the best together. `safety` 2, tried at 1; `scale` 0.3 V, the floor under a curvature, tried at 1 and
at none; `theta` 0.03, the share of ngspice's tolerance, tried at 0.1. No new memory, no new line of arithmetic.
**The line.** Of the settings with an added error (`added.py`, the same grid, rms and worst) of at most **0.5** of the campaign's limit on every circuit, the one with the least instructions takes at most **0.93** of those of research-four's trial by itself, on the mean of logic, memory, ring, sampler, amplifier, wires,
layout and FinFETs, none over 1.005. A setting that saves less is not worth moving every byte for.
**Found on** the circuits of `$W/decks` and the FinFETs; **judged on** circuits not looked at while choosing: `u_*`, `v_*`, `w_*` of `research/testbed`, the coverage table's `clock_tree`, `pll_1k`, `filter_bank_1k`, `sense_amp_column`, `ram2k`, rings and a resonator among them, at the same two limits.

**What came of 5 (28 December 2026): missed.** Every byte the same, at five lengths of tile and at one and four workers. Cycles over today's, medians of three turns, DISTURBED: at 32 blocks 1.08 on logic, 1.01 on memory, 0.77 on rings, mean 0.95 where 0.90 was asked (`logs/tiles-1.txt`).
Fetches from memory, which no neighbour hides, say why (`logs/tiles-fetches.txt`): none fewer on logic, some 25 and 30% on memory and rings. The bound had taken the second walk for what misses. By function (`logs/memory-by-function.txt`) it is the circuit that decides: on logic the pull makes 43% of all
fetches from memory, at 0.34 instructions a cycle, on rings the columns to and from the packs.

## 7. `pull-ahead`: the pull fetches what its tables say it will read (28 December 2026)

**Why.** The pull gathers a row's terms from the columns of transistors that lie anywhere. At 100,000 transistors that is memory, and what comes next stands in the tables. `pf-read` closed a prefetch there at 1.00 to 1.04, at 10,000 transistors, where all of it lies in the third cache, and said that larger ones are not covered.
**The bound:** at the instructions a cycle it has at 10,000 the pull would save 7.5 of 42.4 G cycles on logic of 100,000 (18%), 2.9 of 36 on rings (8%).
**The line.** At the best distance, one thread, pairs: whole runs at most **0.93** of the cycles on the mean of logic, memory and rings of 100,000, none over 1.00; at 10,000 at most 1.005, or only where the stage outgrows the third cache. The same bytes.

# What came, the runs that count (28 December 2026, evening; every clock here ended ALONE)

- **1, `kernel-phases`: missed.** The best cut takes 1.06 of `Kernel(8)`, 0.80 asked (`logs/kernels-alone.txt`). Closed.
- **3, `cmg-width`: held.** 0.895 and 0.878 of the time, the same bytes, 0.95 asked (`logs/cmg-width.txt`).
- **2, 3 and 4 together:** 0.278, 0.269, 0.382, 0.370, 0.396, 0.451 of the time, geometric mean 0.352, one core (`logs/finfet-all-three.txt`).
- **5, `replay-tiles`: missed.** At the best length, 32 blocks, 0.993 on logic, 0.976 on memory, 0.850 on rings of 100,000 transistors, mean 0.94, 0.90 asked; 0.998 and 1.001 at 10,000 and 1,000 (`logs/tiles-2.txt`).
- **7, `pull-ahead`: missed.** At the best distance, 8 groups, 1.03 on logic, 0.94 on memory, 1.00 on rings, mean 0.99, 0.93 asked (`logs/ahead-1.txt`). The bound was wrong: what the pull of 100,000 waits for is not scattered cells but the length of its tables and columns.
- **6, `wake-tight`: missed by the letter, by little, and offered all the same with that said.** The setting is `scale` gone, the floor under the curvature. On the circuits it was found on 0.919 over kinds, 0.93 asked; on 42 not looked at 0.937. An added error of 0.5 of the limit at most was asked on every circuit:
  `fin_sampler_1k` has 0.72 and `filter_bank_1k` 5.04, but today's rule has 0.67 and 5.04 there; no other is over 0.34. `safety` at 1 beside it saves 2% more and is out, 0.504 on the resonator `t_tank` and 0.60 on a ring at 0.6 V.
  *These runs had research-four's early end in both arms, which waits for the owner (US 9,002,692).* **So all was run again without it** (`logs/wake-no-early-end.tsv`, 51 circuits, nine kinds, instructions over today's): the floor gone 0.931, the ground row without a budget 0.955, **both 0.884**, none over 0.988.
  By the clock, over today's rule as it stands, one core: 0.88, 0.93, 0.88, 0.88, 0.88, 0.88, 0.91, 0.95 on eight circuits (`logs/wake-clock.txt`). Where the grid moves, by 40 pairs over no replay at all, ten circuits: rms 1.0001 on the mean and 1.0035 at most for the floor, 1.0003 and 1.0037 with the ground row (`logs/wake-pairs.txt`).
  *These pairs were first run with the early end, 1.0003 and 1.0037, and my report to the lead said they had not been. Run again without it the same evening; the log is the second run's.*
- *A figure above put right:* awake in an iteration are 10% of the FinFETs on the chains and 21 to 43% elsewhere, by the evaluations of whole runs; the 12 and 26 to 58 were read off the first iterations.

## 8. `cmg-sides`: a circuit that begins undecided, sixteen starts (29 December 2026, the lead's test; the line stands here before the run)

**Why.** Of 226 circuits of FinFETs held against their own grid, 18 have an added error over its limit with replay. Five are over by at most 2.1 uV, where nothing moves (accepted by the lead for four; the fifth, `hot_chain_analog`, I had counted among the others by mistake).
Thirteen were explained after they were seen: cells or latches that begin between their two states multiply any error. An explanation found afterwards is no line, and thirteen single tosses decide nothing.

**The circuits,** all thirteen: `slvt_`, `cold_`, `example_` and `long_sense_amp_column`; `lvt_` and `slvt_sampler_1k`; `hot_v_sram_0v8`, `slvt_v_sram_0v8`, `lvt_w_sram_1v1`, `hot_w_sram_1v1`, `hot_u_sram_500`, `fin_u_sram_500`, `hot_sram_1k`.
**The starts,** sixteen each (`sides.py`): the deck's operating point, every node that no source holds moved by up to 1 uV, evenly drawn, seed `"<circuit> <start>"`, starts 1 to 16; the same numbers for every run of a start, none of which solves an operating point.
**The runs:** the careful one (tolerances a ten-thousandth), ngspice's point, today's updated point, replay (`bypass=budget`), and as control a run at a hundredth.
**What is counted:** the cells (`q`, `qb` or `q`, `n`; a sense amplifier's `s`, `t`) whose difference has another sign than the careful run's at the end of the run, or at the first point at which all the careful run's cells are over half the supply apart: a comparator's latch is overwritten by the clock, so its end alone would show nothing.

**The line.** (a) Replay's share of wrong cells is above that of ngspice's point by at most two standard errors, over all circuits together; a start is one draw, for its cells hang together. The same with every circuit weighing alike, for a column of 2,048 cells would outvote the rest: both have to hold.
(b) No circuit has replay wrong, in one cell or more, in at least 12 of 16 starts where ngspice's point is wrong in at most 4.
Held: replay for FinFETs goes in as it is. Missed: the kind is named and shut out, or the rule is thought through again.
Tried before this line was committed: the operating point of `hot_u_sram_500`, to learn the cells' names; the script on two circuits that are not of the thirteen, `lvt_sram_100` and `hot_sampler_1k`, four starts each, no cell wrong in any run; no start of the thirteen.

**What came, 29 December 2026: held, and it says less than it was meant to.** No cell is on the wrong side in any run of any of the 208 starts, not with replay, not with ngspice's point, not with the control: 0 against 0, with no spread to weigh.
The starts do decide: between two of them 26 to 76 cells of a memory fall to other sides. But 1 uV is so much more than any arm's error that all arms follow it. So replay does no harm to a cell that begins even a microvolt from its balance, and the thirteen circuits were off for beginning in balance to the last digits. Whether it is wrong more often than ngspice's point where the push is as small as the errors, this run cannot say.

**8b, written before its run:** the nine circuits of the thirteen that take seconds (all but the sense amplifiers), the same sixteen seeds, pushes of 1 nV and of 1 pV. The same two lines, (a) and (b), at each push. This is beside the lead's test and does not replace it; a miss is told as one.

**What came of 8b, 29 December 2026.** *At 1 nV: held, again 0 against 0.* The push decides there: between two starts 26 to 76 of a memory's cells fall to other sides; 9,153 of 15,872 cells are decided at the end of the run, none on the wrong side in any arm.
*At 1 pV: void as a test.* Nobody is wrong either, but the sides are the same for every seed and with no push at all: a run told to `start` from given numbers gets a push of its own that is larger. So no push here was as small as the arms' errors, and which arm errs more often there stays unknown.
What it does say: with one start for all arms, even the unmoved one, no arm puts any cell on another side. The thirteen differed only where the run solved its operating point itself and began in balance to the last digits, which rounding then breaks. What pushes a real cell, 1 nV and more, replay follows as the careful run does.

## 9. `ground-row` and `wake-floor`, as they are built (29 December 2026, `build-replay`; this line stands before its runs)

**The builds,** `vs-driver` with every model, on main 1e002c26, where FinFETs replay: *today's*; *ground*: a row whose terminal is ground has no budget, told by the wiring and not by 0 V as in the trial; *floor*: the floor under a curvature is gone; *both*. No early end in any.
**What is asked,** `both` over today's, replay pinned, one worker, nothing folded:
1. *Instructions* of the 51 circuits of `logs/wake-no-early-end.tsv` by `wake.py`: at most **0.884** on the geometric mean over the nine kinds (`clock_tree` counts as logic, `u_sram_10k` as memory), none over 1.005. The package's own line, 0.90, stands beside it and is told apart.
2. *Added error* on the same grid, the larger of rms and worst over the campaign's limit, on those 51, on every circuit of `research/kinds` that keeps the grid, and on FinFETs, all that `build-finfet` left decks of: at most **0.34**.
   Circuits where today's rule is itself over 0.34 are not judged by that number, for none could pass; there `both` may be at most 1.05 times today's or 2.1 uV further off, whichever is more, and each is named. (0.67 on `fin_sampler_1k` and 5.0 on `filter_bank_1k` were known when this was written.)
3. *Total error,* the 102 circuits of `research/kinds`, 60 pairs each, by its judge, over today's replay (arm C) and over none (arm B): at most **1.02** on the mean over families and **1.10** on any circuit, each by two standard errors, as verdict 2 of that study.
4. *Circuits that begin undecided* are not judged by 2 or by single runs but by `sides.py`: the thirteen of section 8, sixteen starts each, pushes of 1 uV and of 1 nV (the sense amplifiers at 1 uV alone), `both` as the arm "replay": lines (a) and (b) of section 8 at each push. A circuit over its number in 2 counts as undecided only if `doubt.py` says so: a run of every transistor at a hundredth of the tolerances is as far off as the arm.
5. The same bytes at 1, 3, 4 and 8 workers.

**How it is read.** `both` holds all five: both go in. Else `ground` alone is asked 2 to 5, and in 1 to save anything on the mean with none over 1.005: held, it goes in by itself, and the package's 0.90 is told as missed if it is. `floor` alone goes in on no result: it missed its own line of 0.93 in section 6. `ground` and `floor` are run through 1, 2 and 3 all the same, so that the record has each part.

**What came of 9, 29 December 2026: 2 is missed, by both and by the ground row alone. Neither goes in.** 341 circuits by four builds, 336 of them with an answer from each; `logs/ground-floor-kinds.tsv`, `ground-floor-finfets.tsv`, `ground-floor-pairs.txt`, `ground-sides.txt`.
1. *Held:* `both` 0.879 on the nine kinds (0.884 asked), none over 0.987; the floor 0.925; the ground row 0.961, most 1.002. On the 233 FinFET circuits that ran 0.913, 0.969 and 0.967.
2. ***Missed.*** On BSIM4 the ground row is at most at 0.19 of the limit on the 79 circuits that keep their grid and where today's rule is under 0.34, and `both` at 0.41 on one, the ring at 0.6 V (1.4 uV, today's 0.21), as is the floor. On FinFETs `both` is over on resonators, 2.05, 1.07 and 0.96 of the limit where today's rule has 0.20, 0.03 and 0.06.
   The ground row is over on FinFETs too: the chain of 200 with its wires, 0.58, 0.40, 0.40, 0.40 and 0.40 with five sets of cards or nodes where today's rule has 0.05 to 0.10, 1.2 to 2.1 uV at worst; every transistor evaluated is exact there (`doubt.py`), so it is the rule.
   And on three memories and samplers that multiply errors but not as much as the arm's, so that they count as missed: `cold_u_sram_500` 0.76 for 0.31, `nominal_sampler_1k` 0.66 for 0.60, `hot_sampler_1k` 0.36 for 0.32.
3. *Held:* over today's replay 1.0003 rms and 1.0004 worst on the mean of 46 families for `both`, 1.0002 and 1.0001 for the ground row, 1.0000 and 1.0000 for the floor; over no replay at most 1.0005; no circuit of 82 over 1.02. `soi_ring` fails under these pins with every build, today's too.
4. *Held for the ground row,* the only arm asked: no cell on another side than the careful run's, thirteen circuits at 1 uV and nine at 1 nV, sixteen starts each; nor with ngspice's point.
5. *Held:* the same bytes at 1, 3, 4 and 8 workers, eleven circuits, `ground` and `both`.
*The research had seen neither miss:* it had 0.09 for today's rule on that ring and 0.336 for the floor, on the engine of 28 December, and FinFETs only as logic, a ring, a sampler and the paper's chain. The changes stand as `ground-row.patch`, with its test seen red, and `wake-floor.patch`.
*What nobody has asked:* the ground row for BSIM4 alone, which passes every one of these lines on these circuits. It was seen after the runs and is no result.

## 10. `ground-row` for BSIM4 alone (29 December 2026, the lead's line; it stands here before the runs, it decides, and there is no third)

**The change:** `ground-row.patch` with one condition more: a terminal counts as ground for a transistor of BSIM4 alone; BSIM-CMG keeps today's rule. Over today's, `vs-driver` with every model, main 1e002c26, replay pinned, one worker, nothing folded.
**The circuits:** the 44 of `fresh.py`, none among the 341: the bench's cards and SkyWater's, whose transistors have three nodes inside; 26 with a width of its own for every transistor; 42 of 500 to 1,206 transistors, and two wired chains of 200, for there FinFETs failed. Nine kinds: 8 amplifiers and biased circuits, 7 supplies of 0.5 to 0.7 V, 5 resonators and circuits with coils,
5 rings, 6 wired chains, 2 samplers, 4 memories, 2 charge pumps, 5 of logic.
*Done before this line:* they were run with every transistor evaluated, by today's build alone, to see that they end and move; eleven were given more time or other values for it, for they stood still. No run of replay, of either build, on any of them.
**The line:**
1. Instructions at most **0.97** on the geometric mean of the kinds, at most **0.80** on that of the 8 amplifiers, none over **1.005**.
2. Added error (`builds.py`) at most **0.34** of its limit wherever today's rule is under 0.34, and nowhere above today's by more than a tenth of the limit where it is over.
3. Total error over today's replay in 40 pairs (`judge.py`, a careful run of our own as reference) at most **1.02** on every circuit, rms and worst, by two standard errors. As in `research/kinds`, a circuit whose error is under 10 uV rms in both says nothing and is named.
   A circuit that begins undecided, which `doubt.py` says (a run of every transistor at a hundredth of the tolerances as far off as the arm), is judged by `sides.py` in place of 2 and 3: pushes of 1 uV and 1 nV, sixteen starts, lines (a) and (b) of section 8.
4. The same bytes at 1, 3, 4 and 8 workers on all 44; and every one of the 237 circuits of FinFETs has the bytes of main.
A circuit that moves the grid, so that 2 cannot be asked, is judged by 3 and named.
Held in all four: it goes in, with its test, its row and its guard. Missed in one: out.

**What came of 10, 29 December 2026: missed, in 1 and in 2, each by little. It is out, for good.** All 44 circuits ran; `logs/ground-bsim4.tsv`, `ground-bsim4-pairs.txt`.
1. ***Missed.*** 0.930 on the mean of the nine kinds (0.97 asked) and none over 1.000, but 0.824 on the eight amplifiers, where 0.80 was asked: 0.67, 0.77 and 0.79 on three of them, 0.83 to 0.91 on four, 0.98 on SkyWater's alike five-transistor followers with a large swing (`sky_ota_a`).
2. ***Missed on one circuit of 35.*** The current mirrors: 0.69 of the limit for today's 0.57, 0.12 more where 0.10 was allowed, 0.69 uV for 0.57. Every other is at most at 0.20 where today's rule is under 0.34. `latches_u` has 1.00 with both builds. The nine others move the grid with one build or both and are judged by 3.
3. *Held:* no circuit over 1.02 of today's total error in 40 pairs, the most 1.012; nine circuits, eight of them amplifiers, are under the floor of 10 uV, so of amplifiers this line says nothing.
4. *Held:* the same bytes at 1, 3, 4 and 8 workers on all 44; every FinFET circuit has the bytes of main (four of the 237 have no answer from either).
The change stands as `ground-row-bsim4.patch`.
