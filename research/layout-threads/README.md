# Where the threads of a large layout's transient go

29 December 2026, main 6b53facc, Ryzen 9 3950X. `layout_rw`: 162,890 extracted transistors, 153,020 unknowns in the held solve, 1,015 steps, 3,284 Newton systems.

**The answer.** 85% of the longest chain on eight threads is one thing: the factor that a solve gets of its own matrix once the memory switches (HF4, `held/thinned.zig`).
One worker makes it, 324 times a run, and one worker alone then does every solve behind it, the matrix's product and the vectors too: 2,842 of the 3,284 solves.
The smaller layouts never showed it. `digital_pll` and `caravel_clocking` make no such factor, `digital_pll_use` seven in 3,084 solves.

## How it was counted

The machine was full of other work all morning (load 20 to 70), so no clock here counts, and none is given. `trial.patch` gives every thread a counter of its own instructions, read in user space, and every flag a virtual time:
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
| **`own-vectors`, built** (HF18, [KILL.md](KILL.md)): all but the sweeps shared | 420, 334, 289 | 2.3, 2.9, 3.4 over one core of before | the same bytes; 2.21, 2.78, 3.21 over its own one core (928 G) |
| **`own-kept`, built** behind `own-vectors` (HF19, [KILL.md](KILL.md)): a tired own factor's numbers made anew on its pattern | 376, 291, 247 | 2.6, 3.4, 4.0 over one core of before | 2.34, 3.02, 3.56 over its own one core (879 G); a making 80 M instructions for 297; error 1.0000 of before |
| a wider tree by another order | | | HF7's trial stands: 5 to 25% more entries on one core, no gain at 2 to 16 parts. The sixteen parts here hold 79% of the making's work, the fullest 1.19 times their mean; the rest is the nodes above them |
| the held matrix filled by workers (row 16 of `parallel/RULE.md`) | 1.05 of 530 | 1.002 | not worth it here |

## In seconds

Counts leave out memory and meetings, but quiet clocks can be read by them. Two rates, seconds a G instruction of what the first thread does alone and of the shared runs' chain, fitted by least squares (`seconds.py`):

| Machine | Alone | Shared | Told and read |
|---|---|---|---|
| Ryzen 9 3950X (`docs/paper/results.md`): 1, 4, 8 workers | 0.267 | 0.140 | 195, 141, 132 s for 195.5, 140.9, 131.9 |
| the lead's, 29 December: 1 worker; 8 at the deck's longest step, at half of it, at 1/500 of the run | 0.304 | 0.345 | 321, 163, 152, 106 s for 319, 163, 156, 105 |

So the shared parts lose hardly anything, and on the Ryzen the serial part is dearer than its count says: some 120 of the 132 s on eight. By these rates `own-tree` takes 33 s there, **5.9 times one core**, and 6.2 on the other machine.
Memory may take some of it back: the solves behind own factors read some 735 GB (29 MB a direction, by arithmetic), 16 to 21 s at an assumed 35 to 45 GB/s where the rates say 14. That makes some 5 times. No clock of `own-tree` exists.

*Corrected the same day.* This page first said 3.3 times: it took one rate for all instructions, and what then did not fit, some 25 s, for waiting in the shared parts. The three clocks deny that.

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
With `own-tree` half the step would lose: a chain of some 297 G for 164.

## Others' work

- Aliaga, Bollhöfer, Martín and Quintana-Ortí, "Exploiting thread-level parallelism in the iterative solution of sparse linear systems", Parallel Computing 37(3), 2011 (abstract as a search shows it): an incomplete factor with thresholds, made and swept by the task tree of a nested dissection. The same shape.
- Karypis and Kumar, "Parallel threshold-based ILU factorization", SC 1997 (abstract): rows inside a domain first, the ones between by independent sets.
- Patents: US 8,302,076 and US 7,783,465, their elements beside ours in [chapter 14](../../docs/research/14-references-and-patents.md). For the owner before `own-tree` is built; nothing is concluded here.
