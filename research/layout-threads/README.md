# Where the threads of a large layout's transient go

29 December 2026, main 6b53facc, Ryzen 9 3950X. `layout_rw`: 162,890 extracted transistors, 153,020 unknowns in the held solve, 1,015 steps, 3,284 Newton systems.

**The answer.** 85% of the longest chain on eight threads is one thing: the factor that a solve gets of its own matrix once the memory switches (HF4, `held/thinned.zig`).
One worker makes it, 324 times a run, and one worker alone then does every solve behind it, the matrix's product and the vectors too: 2,842 of the 3,284 solves.
The smaller layouts never showed it. `digital_pll` and `caravel_clocking` make no such factor, `digital_pll_use` seven in 3,084 solves.

## How it was counted

The machine was full of other work all morning (load 20 to 70), so no clock of that morning counts, and none is given here; the evening's stand under "In seconds". `trial.patch` gives every thread a counter of its own instructions, read in user space, and every flag a virtual time:
who waits takes the later of his own and the raiser's. At a run's end that is its critical path, the instructions of the longest chain. Other work does not move it: two runs on eight workers, half an hour apart, gave 530.3 and 530.4 G, their clocks 200 and 316 s. It leaves out what waiting, meetings and memory cost.
`region.sh` is one line: `vs-driver <deck> <out> workers=N repeats=1`, built with `-Dprobe` from the patched tree (there a transient wakes as many workers as it is given). `show.py`, `brief.py` and `path.py` read its log. Same bytes at 1, 2, 4, 8 and 16 workers on all seven circuits.

## `layout_rw` by region

G instructions of the longest chain; in brackets what of it the first thread does alone. "At work": all work over the chain, the mean number of cores that have something to do.

| Region | 1 | 2 | 4 | 8 | 16 | at work at 8 |
|---|---|---|---|---|---|---|
| evaluation | 266.5 | 134.7 | 69.4 | 35.6 (0.6) | 18.4 | 7.5 |
| assembly | 115.9 | 58.4 | 30.6 | 16.1 (0.0) | 8.1 | 7.2 |
| factor | 105.7 | 103.4 | 102.2 | 101.7 (100.0) | 101.4 | 1.04 |
| solve | 443.5 | 398.3 | 376.1 | 365.6 (350.7) | 360.1 | 1.2 |
| step control | 46.5 | 25.3 | 14.4 | 7.5 (0.0) | 4.0 | 6.2 |
| structure, tests, sources, writing | 8.3 | 5.0 | 4.2 | 3.8 (0.8) | 3.5 | |
| **all** | **986.5** | **725.0** | **596.9** | **530.3 (452.1)** | **495.5** | 1.9 |
| gain by counts | 1 | 1.36 | 1.65 | 1.86 | 1.99 | |

There is no operating point to speak of: the deck starts from given voltages. Reading is outside the driver's run. The pieces of factor and solve:

| Piece | Times | 1 | 8 |
|---|---|---|---|
| a factor of a solve's own matrix, made | 324 | 102.7 | 102.7, alone |
| solves behind one | 2,842; 25,341 directions | 342.6 | 342.6, alone |
| solves behind the held factor | 454; 6,459 directions | 92.8 | 14.9, 6.4 cores at work |
| held factors: matrix filled, made, laid out | 9 | 6.8 | 2.7, of it 1.05 alone (the filling) |

## The others, gain by counts

| | 2 | 4 | 8 | 16 | at 8 alone, and what it is |
|---|---|---|---|---|---|
| `digital_pll` | 1.78 | 2.76 | 3.97 | 5.02 | 7%; the solve is half the chain, 4.1 cores at work |
| `caravel_clocking` | 1.68 | 2.73 | 3.95 | 5.09 | 8%, alike |
| `digital_pll_use` | 1.77 | 2.77 | 3.97 | 5.07 | 9%, 0.31 of 6.1 G for its seven own factors |
| `drawn_10k` | 1.84 | 3.10 | 4.64 | 6.11 | 17%; the order and the pattern |
| 10,000 unlike transistors | 1.69 | 2.48 | 3.12 | 3.56 | 25%; a run of 3 G, its set-up |
| IBM's grid, 1 of its 10 ns | 1.48 | 1.92 | 2.26 | 2.46 | 64%; the exact factor of its operating point, once |

## The cures, on `layout_rw`

| Cure | Chain at 4, 8, 16 | Gain over one core at 4, 8, 16 | What was counted |
|---|---|---|---|
| none | 597, 530, 496 | 1.65, 1.86, 1.99 | |
| **`own-tree`**: a solve's own factor made and swept by the parts of the tree that is there | 279, 164, 104 | **3.5, 6.0, 9.5** | An entry that would join two branches is left out: 442 of a million. Directions behind it 25,381 for 25,341, iterations 3,284 for 3,284. Making it by nodes: 2.99, 4.17, 5.20 (`logs/making.txt`); its solves taken to share as the held ones do, 3.7, 6.4, 10.2 |
| `own-branches`: the device-free factor made again, whose code is parallel already | 256 at 8 | 3.9 at 8 | 47,229 directions for 31,800, all work 1,349 G for 987: **one core 1.37 times slower.** Out |
| the own part shared perfectly | 263, 141, 78 | 3.8, 7.0, 12.6 | the most that any cure of it can give |
| *by counts all of this table; in seconds, with memory, see below* | | | |
| **`own-vectors`, built** (HF18, [KILL.md](KILL.md)): all but the sweeps shared | 420, 334, 289 | 2.3, 2.9, 3.4 over one core of before | the same bytes; 2.21, 2.78, 3.21 over its own one core (928 G) |
| **`own-kept`, built** behind `own-vectors` (HF19, [KILL.md](KILL.md)): a tired own factor's numbers made anew on its pattern | 376, 291, 247 | 2.6, 3.4, 4.0 over one core of before | 2.34, 3.02, 3.56 over its own one core (879 G); a making 80 M instructions for 297; error 1.0000 of before |
| a wider tree by another order | | | HF7's trial stands: 5 to 25% more entries on one core, no gain at 2 to 16 parts. The sixteen parts here hold 79% of the making's work, the fullest 1.19 times their mean; the rest is the nodes above them |
| the held matrix filled by workers (row 16 of `parallel/RULE.md`) | 1.05 of 530 | 1.002 | not worth it here |

## In seconds: it waits for memory

*This part was wrong twice on 29 December.* First one rate for all instructions said 3.3 times at eight, then two rates, for serial and shared work, 5.9. Both had memory hidden in them. The clock of `own-vectors` showed it: 0.87 of main's time at eight workers where the rates had said 0.58.

**The bytes.** The processor counts the lines that it takes from memory (`clocks.py`, `bytes.py`; the counters give 93% of a known read). `layout_rw` takes 1.77 TB on eight workers and 1.94 on one, whatever its instructions do. MB a direction behind an own factor, and what the arrays add up to:

| | By the arrays | 1 worker | 4 | 8 | 16 |
|---|---|---|---|---|---|
| the two sweeps: L and U, 1.26 M places of 8 bytes, their rows | 11.7 | 12.3 | 11.8 | 12.0 | 12.0 |
| the product: 1.37 M places of 8 bytes for 1.11 M entries, its rows | 11.6 | 11.7 | 10.8 | 10.0 | 8.1 |
| sums, update, size, entering: some 11 vectors of 0.61 | 6.7 | 5.9 | 6.6 | 5.5 | 3.8 |
| matrix and right-hand side taken in, the end: once a solve | 3.7 | 4.6 | 3.8 | 3.5 | 3.8 |
| in all | 34 | 34.5 | 33.0 | 31.1 | 28.0 |

A direction behind the held factor, whose sweeps are shared too: 37.2, 35.5, 26.6 and 20.2, for each group of cores keeps its own part in its own cache. The rest of the run, a Newton system: evaluation 86 MB, assembly 95; a step 129 for its control. That is 0.73 of the 1.77 TB.

*Added on 30 December (`tran-bytes`):* these 1.77 TB are eight workers on a very full machine. The day after, main c08d824b brought 1.15 to 1.28 TB with eight workers free over the four L3 caches, 1.48 held to two of them, and 1.82 on one worker, where this page has 1.94. What differs is the solver; evaluation, assembly and step control are the same within a tenth.
The caches explain some 210 GB of it; the rest is not known. Where this page says that 51 of 100 s are memory's, it is some 36 with all four caches. [Both counts side by side](../tran-bytes/KILL.md#which-count-is-of-how-many-workers).

**The rate** (`rate.c`, 1 GB, the lead's slot, evening of 29 December): 24.7 GB/s read on one core, 33.2 on four, 33.5 on eight. Eight cores have 1.36 of one core's memory. That is the ceiling of everything that reads.

**The clocks** (`logs/clocks.txt`), `layout_rw` on eight workers, all our jobs halted, one to one and a half cores of other work beside it, so DISTURBED but alike:

| Program | s | Over the one before |
|---|---|---|
| main 6b53facc, this morning | 126.0, 128.1 | |
| `own-vectors` (HF18) | 109.7, 109.9 | 0.86 |
| the same in the evening's slots | 112.3 | |
| and `own-kept` (HF19) | 102.9 | 0.916 |
| and the matrix's rows sorted inside 1,024 (HF20) | **100.5** | 0.977 |
| and 20 ms of patience, tried and taken back | 101.5 | 1.010 |

On one and four workers every slot was void or beside other work; there the counts stand, one core 0.947 by `own-vectors` and 0.947 again by `own-kept`.

**The model** (`memory.py`, `logs/memory.txt`): a piece of the run takes its chain of instructions at one rate, fitted, and its bytes at the memory's, measured, added or with some overlap. It tells main's three clocks of before within 5% and is 8 to 15% too quick for the four programs of the evening. What it lacks there, some 10 s at eight workers, is not explained; it was not sleep (below). So it is good for ratios, not for seconds.

| | Told over the time without it, at 4, 8, 16 workers |
|---|---|
| `own-tree` | 0.8, **0.7**, 0.6; with the 10 s that the model lacks some 0.73 at eight |
| `own-levels` | 0.9, 0.86, 0.83 |
| evaluation, assembly and step control at half their bytes (`tran-bytes`) | 0.9, 0.88, 0.86 |

**Why it is not 60 s.** The run brings 1.70 TB from memory on eight workers. At 33.5 GB/s that is 51 of its 100 s, whatever the cores do. `own-tree` would leave 1.55 TB, 46 s, if its bytes a direction fall as the held factor's do; its gain is the serial sweeps and makings shared, not the reading. Nothing on this machine goes under some 50 s without fewer bytes. No rate was taken on sixteen cores.
On the lead's other machine the four clocks fit without any limit by memory; there the counts hold.

**Fewer bytes,** what was asked and what came:
- *Rows sorted inside 1,024 and not 64:* 1.16 M places for 1.37, one constant, the same bytes of the answer. Built.
- *Indices of two bytes* from a base for a step of sixteen: a tenth to a half of the steps reach too far; 2 s where 4 were asked. Closed (`held-short`).
- *Factors in half precision:* 3 s for other bytes. Closed on the lead's word (`held-half`).
- *A factor cut later:* at 3e-4 7% fewer directions for a factor a quarter larger, at 1e-4 13% for one three quarters larger, the same bytes (`logs/cuts.txt`). Closed (`own-cut`).
- *Single precision* is there already: matrix, factors and vectors are `f32` since HF3. *One pass over the rows* would save some 2 of 31 MB a direction, for its sums must be known before its update (`mx-one-meeting`, closed).
- *Evaluation, assembly and step control* bring 0.73 of the 1.77 TB, 530, 580 and 790 bytes a transistor each time, with 27% of them evaluated. Nobody has looked at what of it is read twice. The next thing to look at (`tran-bytes`).

**It was not sleep.** A worker that waits sleeps after 1 ms, and worker 0's sweeps of an own factor can take longer. With 20 ms of patience inside a solve 174 thousand sleeps a run became 16, and the time stayed: 0.989 in two pairs, 1.010 in the lead's slot. Taken back.

## Why half the step keeps the threads busy

The lead saw half the longest step make twice the points in the same time, with 5.5 cores at work for 2.55, and asked whether the lengths of step are the cause. **They are not** (`logs/steps.txt`, 8 workers, counts):

| Longest step | Points | Different lengths | Solves at the longest | Factors: held, own, exact | Solves behind own ones | Directions a solve at the longest, held and own | Chain, of it alone | All work |
|---|---|---|---|---|---|---|---|---|
| half the deck's, 10 ps | 1,987 | 20 | 97% | 9, 175, 0 | 22% | 13.2 and 8.0 | 465, 216 G | 1,880 G |
| the deck's, 20 ps | 1,015 | 22 | 94% | 9, 324, 0 | 87% | 16.3 and 8.9 | 524, 446 G | 983 G |
| 1/500 of the run, 38.8 ps | 554 | 45 | 88% | 9, 226, 0 | 89% | 15.8 and 9.5 | 340, 292 G | 623 G |

The longest step binds at the deck's own too, nine held factors serve every length at all three, and no solve is exact. What moves is how long the factor without the devices' state lasts. The shorter the step, the more the capacitances rule the matrix,
and a solve behind it seldom reaches the 25 directions at which it is given up. At 20 ps, once the memory switches, it does nearly always; from there on all is one worker's. So half the step trades serial work for twice as much shared work.

The three cures that would have followed: fewer lengths, and held factors shared by near ones (done already, within 2.1 times): all making of held factors is 6.8 of 983 G, 2.7 of the chain's 524, so at most 0.5% on eight. Their making on more threads: the same 0.5%. The branch `fewer-widths` is of SIMD widths in the program (ML12), not of steps.
With `own-tree` half the step would lose: a chain of some 297 G for 164, and 3.4 TB from memory for 1.6.

## Others' work

- Aliaga, Bollhöfer, Martín and Quintana-Ortí, "Exploiting thread-level parallelism in the iterative solution of sparse linear systems", Parallel Computing 37(3), 2011 (abstract as a search shows it): an incomplete factor with thresholds, made and swept by the task tree of a nested dissection. The same shape.
- Karypis and Kumar, "Parallel threshold-based ILU factorization", SC 1997 (abstract): rows inside a domain first, the ones between by independent sets.
- Patents: US 8,302,076 and US 7,783,465, their elements beside ours in [chapter 14](../../docs/research/14-references-and-patents.md). For the owner before `own-tree` is built; nothing is concluded here.

## For whoever comes after

1. `layout_rw` went from 126 to 100.5 s on eight workers on 29 December. 51 of the 100 are 1.7 TB from memory at the 33.5 GB/s that eight cores get here; no sharing out takes them away.
2. Next, by gain over effort: `tran-bytes`. Count first: which planes evaluation, assembly and step control each read, and what a sleeping transistor is read for. `clocks.py` gives bytes by region with `RAW=2115`, `2138`, `65394` in the environment, 64 bytes each, added.
3. `own-tree` and `own-levels` wait for the owner. Only one of them is needed: both share the sweeps of a solve's own factor. Two patents stand in chapter 14 beside `own-tree`. Its counts are here (`logs/making.txt`, `trials.txt`): the 442 entries that join two parts may be left out.
4. If `own-tree` is built, `thinned.refill` goes by the same nodes as `whole`: each reads only rows of its node and those under it.
5. Counting instructions along the longest chain works on a full machine and says nothing of memory. Count bytes beside it, before the first line of code. Three of my forecasts in seconds were wrong for want of that.
6. No cure on numbers from a DISTURBED slot: the patience was built on one, and taken back.
7. Not explained: some 10 s at eight workers that the model lacks. Not tried: workers kept on their cores, sixteen workers by the clock, huge pages for the factors.
8. A making is still one worker's, 53 G instructions a run. The rows of a level of L are independent there too.
9. `parts_max` is 16 (`sparse_lu/tree.zig`): on more cores than that the held solve stops gaining.
