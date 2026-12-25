# Where a card's waiting goes: `layout_rw`, 25 December 2026

**In short.** What bound the solve was one thread's walk down a row of 98,652 entries; `card-long-rows` mends it: 56.1 to 47.5 s on the RTX 3070, of which 3.9 s are the kernel and the rest a count that fell by chance (`card`). Of four further levers none is built: the basis in f32 and a looser stop are out, sleeping transistors are out by their line, held products in slices are a lead of some 2 s here and 0.6 to 1.0 on an H100 (estimates).

Measured on an RTX 3070 and a Ryzen 9 3950X at 0e6be8f4 with `trial.diff`, what stands on `card-long-rows` with `trial-2.diff` on d1cbd7b7; the H100 is the paid run's log (`../core/paid`, branch `run/layout`) and arithmetic. The same question by `card`, with its own timers: `../core/README.md`, section 11, on `card-h100-record`.

## The parts here

Every launch waited for alone (`trial=launches`, `launches.py`, ALONE): 525 rounds, 5,505 applications, 70,076 launches, 47.7 s.

| Kernel | s | Launches | us each |
|---|---|---|---|
| the transistors | 17.5 | 526 | 33,344 |
| held down, held up | 9.4, 3.9 | 12,986 each | 726, 301 |
| correct, apply, right | 2.9, 2.4, 2.1 | 11,010, 5,505, 11,010 | 265, 439, 189 |
| dots, update | 2.9, 2.3 | 6,030 each | 476, 382 |
| sites | 1.8 | 526 | 3,398 |
| the other seven | 2.4 | | |

An application takes 4.7 ms. The 8.4 of the brief had the rounds' transistors in it, which run inside the solve's first wait.

**The long rows** (`rows.py`, the inverse in use in round 200): 7.50 million entries, 98,652 in the longest row, 114 in the longest column. A row is cut into at most 32 pieces, so its pieces reach 3,289 entries; the median piece has 5. The longest 1,000 rows hold 68% of the entries.

## What binds a kernel

One recorded round replayed launch by launch on fewer processors (`replay.cpp`, `replay.sh`, an MPS daemon of its own). **DISTURBED, so void as a time; not repeated yet, and `layout_100k` is missing.** us:

| Processors | 46 | 32 | 22 | 16 | 8 | Read as |
|---|---|---|---|---|---|---|
| held down | 766 | 816 | 927 | 1,095 | 1,810 | some 490 us no processor shortens, one thread's walk |
| held up | 287 | 399 | 568 | 773 | 1,519 | 27 + 11,930 / processors |
| dots, 10 vectors before | 677 | 649 | 726 | 734 | 802 | memory |

## The H100: a model, and where it fails

`model.py`: the part that falls with the processors by 132 for 46, the walk as long as here, the rest by the memory both reach (397 GB/s read here, 2,600 assumed there), double precision from the first paid run. It says 14.1 s for the 11.43 waited, **24% too much**, and is 23% off on the average of seven kernels of the first run. So the long walk is 4.4 to 7.1 s there, 4.4 if the whole error is its; `card` has 2.5 to 3.7 by other arithmetic. Not settled.

What was wrong in the prediction of 4.6 to 9.5 s: all work was scaled by the memories. The walk does not follow memory, the product up follows processors.

**Floor (estimate).** By count 5.4 TB: 1.6 s at 3.35 TB/s, 2.1 at 2.6. With transistors (0.6 to 1.1) and launches (0.13) 2.3 to 3.3 s at today's 5,505 applications; 0.3 to 0.4 s for each 1,000 of them.

## Fewer applications by a looser stop: out

`trial=stop:`, `trial=under:`; counted, the watched nodes against today's card path (`apart.py`).

| Stop, as a share of the first residual | Applications | Rounds | Farthest |
|---|---|---|---|
| 1e-3, today | 5,505 | 525 | |
| 1e-2 | 5,050 | 596 | 1.1e-3 V, other times |
| 1e-3, or a residual under 0.1 of Newton's tolerance | 4,594 | 645 | 8.7e-5 V |
| 1e-2 with that floor | 4,356 | 761 | 1.1e-3 V, other times |

A residual over its row's own diagonal does not bound the update.

**Lever 3, a stop by the update still missing: out by a reading, its deciding run not spent.** On `card-long-rows` (5,016 applications, 542 rounds) one run wrote down, after every application, what is left of the residual times the farthest any direction so far moves an unknown in Newton's tolerances. Where that estimate would have ended each solve, the rounds taken as they were, so an upper bound:

| The missing update under, in tolerances | Applications | Rounds that end sooner |
|---|---|---|
| 0.001 | 4,959, 0.989 | 8 of 542 |
| 0.01 | 4,834, 0.964 | 23 |
| 0.1 | 4,615, 0.920 | 44 |
| 1 | 4,173, 0.832 | 78 |

A tenth of a tolerance is up to 1.8e-4 V at 1.8 V, and the answers are held to 1e-5; what that leaves, under 0.01, saves at most 182 applications. The largest update of the median round is 1,200 tolerances: the solves are long because the circuit moves, not because they are too exact.

## Lever 1, held products in slices: a bench

`held.cu`, `held.txt`: the four products of one application, one inverse, on 46, 22 and 8 processors (MPS), ALONE; two earlier runs, disturbed, agree within 1%. A thread takes one entry and every step of the stage, which lie side by side; short rows in slices of 32 of like length, long ones in chunks of 64 deep whose sums a second launch adds. Against it the rows as `card-long-rows` cuts them, rebuilt in the bench with whole indices; not the program's own kernel. The largest difference from today's result is 4.6e-11 of 9.7e-5.

| Processors | Before the long rows were cut | Long rows cut | Slices, 16 and 64 deep | Best over long rows cut |
|---|---|---|---|---|
| 46 | 2,593 us | 1,457 | 1,044, 1,093 | 0.72 |
| 22 | 3,350 | 2,173 | 1,142, 1,126 | 0.52 |
| 8 | 7,058 | 5,671 | 2,685, 2,645 | 0.47 |

- **RTX 3070, estimate from the bench:** 413 us an application, 2.1 s of `layout_rw` at 5,016 applications, up to 2.5 with the 1.18 inverses a stage has in use on average.
- **H100, estimate:** 0.6 to 1.0 s, from the lines through 22 and 8 processors carried to 132. The same way of reckoning missed the paid run by 24%.
- **Price:** some 60 to 80 lines (guessed), 126 MB an inverse for 90, and the sorting into slices on the host for every inverse. Not built.

## Lever 4, sleeping transistors: the count

`trial-2.diff`, `trial=awake`: every transistor at every step of every round of `layout_rw`, 542 rounds, 1.06 billion in all. Awake is one with a terminal that moved by more than the threshold since it was last evaluated under that threshold; a step that enters takes over what the nearest evaluated step before it knows.

| Moved by more than | 1 uV | 10 uV | 0.1 mV | 1 mV | 10 mV |
|---|---|---|---|---|---|
| Awake at 12 steps | **59%** | 41% | 25% | 13% | 5% |

**Out by its line, over half awake**, at 1 uV, the only fixed threshold whose added error is known (r5t-R1). The CPU evaluates 26.6% on this deck by another rule, a budget a terminal (ce-budget), one step at a time. What that rule would give at 12 steps was not counted: the run at one step that was to tie the two together was not made.

## Lever 2, the basis in f32: its line, before its code (25 December 2026)

On top of `card-long-rows` (4a8439b9). The basis `v` and the vector in the making `w` in f32, their sums still in f64: `Apply` makes `w` in f32 as it is, `Right` reads `v` in f32 already, so what changes is how the basis is kept, and `Update` takes the parts away in f32, which this card has 64 times the pipes for. It goes in if, on the RTX 3070:

1. `layout_rw` takes at most 1.02 of the applications of the base, the same steps, reads 0xa5a5a5a5, and every node stands within 1e-5 V of the base; the same bytes from two runs;
2. it saves at least 1.5 s of `layout_rw`, ALONE;
3. `digital_pll_use`, `caravel_clocking_use`, `logic_10k` and `sram_10k` take at most 1.005 of their time, or less.

One miss and it is out.

*Clauses 1 and 2 are read otherwise than first written; replaced before any run, with the lead's yes.* The first line asked one run for 2% of the applications and one pair for 1.5 s. It could not judge either: the long rows changed nothing but the order of some sums, and `layout_rw` went from 5,505 applications and 14 inverses to 5,016 and 9 (`card`). The thresholds stay, what they are held against is this:

- *Applications.* Base and change each run `layout_rw` at three stops that lie close together, 0.98e-3, 1e-3 and 1.02e-3; the mean of the change's applications is at most 1.02 of the mean of the base's. The spread over the three, of applications, rounds and inverses, is the error of any count on this deck.
- *Time.* The change is in every `Dots`, `Update` and `Right`. Each launch waited for, ALONE, base and change: the time of each by the number of vectors before it, the change's less the base's, over the launches of the base's own run at 5,016 applications. That is at least 1.5 s. The whole runs, in turns, stand beside it, with their applications and inverses.

**The verdict: out, by clause 1** (`f32.diff`, 25 December 2026, `layout_rw`, RTX 3070).

| Stop | Base: applications, rounds, inverses | f32: applications, rounds, inverses | f32's farthest watched node from the base at 1e-3 |
|---|---|---|---|
| 0.98e-3 | 5,241, 533, 8 | 5,460, 526, 19 | 1.5e-5 V |
| 1e-3 | 5,016, 542, 9 | 5,334, 533, 19 | 2.2e-5 V |
| 1.02e-3 | 5,307, 527, 8 | 5,233, 535, 15 | 1.1e-5 V |
| Mean | 5,188, 534, 8.3 | 5,342, 531, 17.7 | |

- Applications 1.030 of the base's where 1.02 was the line.
- **Twice the inverses, which no line asked about, is the larger loss:** 8 to 11 solves of a run pass 25 applications and have the inverses made again, for 2 or 3 on the base, at some 0.6 s of the host an inverse. Why is not looked into; one pass of orthogonalisation on a basis in f32 is the first guess.
- Every run took 1,015 steps and read 0xa5a5a5a5.
- *Not judged:* the time saved and the same bytes twice. Those three runs were refused for want of memory, another program being on the card, and were not taken again. The small four were not run.
- The clause of 1e-5 V could not have judged either: the base at 0.98e-3 stands 1.6e-5 V from itself at 1e-3.

**The error of a count on this deck.** The base over three stops within 2%: 5,016 to 5,307 applications (5.8%), 527 to 542 rounds (2.8%), 8 or 9 inverses. So one run of `layout_rw` tells nothing under some 6% of applications.

A lead, not tried: f32 with a second pass of orthogonalisation, or f64 for the first vectors alone.
