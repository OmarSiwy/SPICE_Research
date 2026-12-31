# The card path in the core: design, line and verdict (23 December 2026)

**The path is in the core since 24 December 2026: sections 8 and 9, docs/DECISIONS.md TW12.** Sections 5 to 7 are the RTX 3070's verdict on a program outside it (`card-window`, last at da6aabc7), sections 1 to 4 the design as it was written before any of it.

Measured: RTX 3070 and Ryzen 9 3950X, `timed.sh`; counts: the testbed. **Estimates are called so.** Programs: `graph.cu`, `row.cu` with `row.zig`, `own-diagonal.diff` (on `../first/layout.cu`), option `own=1` of `cg-couple`.

**In short.** One structure survives: a window of 12 to 16 steps, solved by GMRES behind one held inverse and each row's own diagonal, in Zig kernels, each solve step recorded as a graph. This morning's patches are out: a plain diagonal needs fewer applications. About 1,000 lines in `src/`. On this card a layout should take three quarters of four cores' time, logic 1.4 times theirs.

## 1. The smallest whole path

One transient, one lane: BSIM4 on a straight-line kernel, R, C and grounded sources; everything else is refused and runs on the CPU as today. Pinned by `evaluate=cuda window=12`. The planner prices it and answers `oracle_pending` until the line below holds. The one seam is `tran.runWindow`, which calls `window.run` or `window.card.run` with the same `Problem` and `Outcome`.

**Reused:** the clock and the grid run ahead (`integrate.clock`, `window/grid.zig`, the rule in `grade.zig`); the reduced system without source nodes; the pull maps; the held solver's thinned factor (4 to 6 a run, 4 to 7 ms each on one core); the straight-line kernel with its limiter and card tables; `exec` columns and launches; the oracle. `src/device/model/contract.zig` does not change.
**Not reused:** the 31 exported entries; they belong to the hand-written models and to other solvers.

New kernels, with the bytes of `digital_pll_use` at width 12 (4,343 transistors, 4,091 rows, 29,961 entries):

| Kernel | Reads, writes | Depth | Launched |
|---|---|---|---|
| `transistor`: limit, evaluate, carry to the iterate; one a card table | 3, 10 MB | 1 | 4 a round |
| `pull`: currents, charges in f64; G, C in f32 | 12, 4 MB | longest row | 1 |
| `bounds`: charge currents and the step's bound | 5, 1 MB | 5 meetings in a group | 1, 1 after publishing |
| `system`: right side, scale, diagonal | 2, 1 MB | 5 | 1 |
| `solution`: update, Newton's tests; the start's `dots` and `update` | 1, 0.4 MB | 1 | 3 |
| `after`: terminal currents, published charges | 10, 3 MB | 1 | 1 |
| `publish`, `move`, `keep` | under 1 MB | 1 | 3 |
| `held` (Y, then Y') and `right`, `correct` (own diagonal) | 9 MB in all | 2 stages in a row | 8 an application |
| `product` with its time chain | 3 MB | 5 | 1 an application |
| `dots`, `update` | 5 MB | 8 | 2 an application |

So 15 launches a round and 11 an application: **29 a step on the layout, 42 on `logic_10k`**, the applications' inside graphs. One wait an application, two a round. An application's 17 MB would take 38 us at this card's bandwidth; measured 143, so most of it is latency and launches.

## 2. The options

| Option | Verdict | Reason |
|---|---|---|
| One step at a time (the CPU's method moved over) | **out** | 3,268 rounds and 15,429 applications on the layout, against 326 and 2,212: 7 times the waits. `loop.cu` on `logic_10k`: 285 ms against 153 |
| Patches chosen each round | **out** | Choosing rows and clusters needs a walk in the matrix each round, which `layout.cu` never paid for. Every row's own diagonal instead: 2,338 applications for 2,605, and 2,629 for 3,080 on `caravel_clocking_use`; no choice, no inverse. The layout's solve here, both in graphs, the patches' inverses inside: 335 ms for 375 |
| Blocks of two unknowns (`loop.cu`) | **out** | Better on logic alone (277 applications for 334, some 10 ms here). A second preconditioner for circuits already past 50x |
| **Held inverse and own diagonal** | **kept** | One form for all nine circuits counted. At most 8.9e-8 V from the exact window on the layout, 8.4e-7 on logic |
| A kept polynomial in place of GMRES | out for now | Saves dots, updates and waits, at most 30% of the solve; needs its own guard. Same kernels, so it can come later |
| One kernel that lives | **out** | A launch inside a graph costs **0.94 to 0.99 us** here, queued 2.2, a meeting 1.2 to 1.4. The transistor's 255 registers would also leave such a kernel one group a processor |
| Replay on the card | **out** | An H100 evaluates everything in 13 ms of about 200 on the layout: nothing to win for lists and a budget. Here the transistor is a third to a half of the time, which says nothing about an H100 |
| Evaluate on the CPU, solve on the card | **out** | 7.9 MB a round over the bus: 0.3 ms at best, where an H100 evaluates in 0.04 |
| CUDA C++ | **out** | `row.zig` takes 28.0 us, nvcc 27.7, the same bits. C++ would put several GB of compiler into the build. Shared memory and barriers replace warp shuffles at no cost, so AMD's 64-wide waves are no special case |

## 3. The line

**To stay, on this machine, in turns with the CPU's default on four cores** (pinned: the driver of `main` 4a3d5657, since the CPU gets faster meanwhile; the newest `main` is reported beside it) (set-up of the path inside, driver start outside and reported beside it). The CPU's side is pinned: the driver of `main` 4a3d5657. The newest `main` is reported beside it, without a verdict.
1. `digital_pll_use` and `logic_10k`: every step of the CPU's window of the same width, no node over 1e-5 V from it; the same bytes on a second run; every new entry equal to its host run in every bit.
2. `digital_pll_use`: at most **0.85** of that driver's time (`main` 183905d0 took 1.03 s on four cores, 2.41 on one).
3. `logic_10k`: at most **220 ms**; `loop.cu` takes 153 at width 16. It will not beat four cores (140 ms) here: some 86 ms are the transistor's double precision.

**Expected here** (estimate): layout 2,212 x 0.16 + 326 x 1.12 ms + inverses 60 = 0.78 s (0.16: the measured 0.143 with the finer inverse that saves applications). Logic 0.15 + 0.03 = 0.18 s.

**Expected on an H100** (estimate; low and high end). An application: 11 launches at 1.5 to 3.3 us, a wait of 7, work 140 us here over 6.6 (bandwidth) or 3.5 (part of it latency) = 45 to 83 us. A round: transistors 41 us (run 1), other work 33 to 60, launches 23 to 50, waits 15 = 110 to 165.
Layout: 2,212 x 45 to 83 + 326 x 110 to 165 us + inverses = **0.18 to 0.31 s, 120 to 210 times ngspice's one thread (37.9 s), 3 to 6 times our four cores**. Logic: 70 to 85 ms, over half of it inverses. The driver's start (0.26 s) and, once a machine, compiling the transistor (0.6 s there, 0.36 here, 1 ms after) come on top: one short run gains nothing.

**Only the paid run can settle:** what a graph's launch and a wait cost there; how much of the 140 us is latency, which does not shrink; whether double precision at full rate brings the transistor to 0.8 ns a piece in the loop. `graph.cu` should join it.

**What could have killed it, proved first:** the inverse of the held factor. The testbed takes 163 ms for one (from an exact factor, in complex numbers); the path needs 10 on four cores, by columns from the core's thinned factor, and counts that hold with that factor.

### The inverse's line, committed before its prototype was written

`inverse.zig`, linked to the core's modules, takes the core's own device-free matrix (`Linearised.passive`) at the operating point, has the core's held solver make its thinned factor, and inverts the factor's triangle by columns. Both, or it is dead:

1. **Time: at most 10 ms a held inverse on four cores of one L3 group**, the median over the lengths of step of a run, for each of `digital_pll_use`, `caravel_clocking_use` and `logic_10k`. Inside: the thinned factor, the inverse, and both orders of its entries as the card's two products read them. Outside: filling the device-free matrix, reported beside it, and the copy to the card. Medians of at least 7 runs, `timed.sh`.
2. **Counts: at most 5% more applications** than with the testbed's inverse, read back by the testbed for the same lengths of step (`near=0.5`): 2,212 on `digital_pll_use` and 2,408 on `caravel_clocking_use` at width 12, 334 on `logic_10k` at 16. So at most **2,322, 2,528 and 350**. Same steps, every node within 1e-5 V of the exact window.

One setting for the three circuits. It may be chosen on them; `sram_10k`, `tran_post_2k` and `ring_1k` are then run once with it and reported.

**The verdict: it holds** (`inverse.sh`, `cut=1e-5`, `thin=1e-2`; a Ryzen 9 3950X, four cores of one group, ALONE, medians of 9).

| Circuit | An inverse: median (range), ms | One, two cores | Applications | Farthest from the exact window |
|---|---|---|---|---|
| `digital_pll_use` | **8.1** (6.2 to 8.9) | 22.8, 15.0 | 2,252 for 2,212: **+1.8%** | 1.4e-7 V |
| `caravel_clocking_use` | **7.9** (6.4 to 8.9) | 23.2, 14.9 | 2,422 for 2,408: **+0.6%** | 3.0e-7 V |
| `logic_10k` | **2.9** (2.6 to 2.9) | 4.9, 3.5 | 332 for 334: **-0.6%** | 9.4e-7 V |
| Unseen, once: `sram_10k` | 0.6 | | 304 for 330 | 3.3e-6 V |
| `ring_1k` | 0.1 | | 303 for 303 | 3.2e-7 V |
| `tran_post_2k` | **76** | | 284 for 285 | 4.4e-7 V |

- A second run, all by `inverse.sh`, ALONE on the other group: 8.4, 8.6 and 3.4 ms, the same counts and distances; the longest single length took 10.0. The line holds with little to spare on layouts.
- **The setting was chosen on the first three.** With the core's own cut of 1e-3 the time is a third, but `digital_pll_use` takes 60% more applications: what the *factor* leaves out counts, what the inverse leaves out hardly does. A finer factor for the card is one number.
- About 40% of the time is the core's factor. Filling the device-free matrix comes on top, 0.6 to 0.9 ms. A run needs 7 or 8: some 60 ms on a layout, 30 on `logic_10k`, less if a length is made while the card works.
- The inverse has fewer entries than the testbed's (203,000 for 228,000 on `digital_pll_use`). The bytes are the same on 1, 2, 3, 4 and 8 workers.
- **`tran_post_2k` needs a repair in stage 2.** Its inverse takes 1 ms; 75 are the core's factor. The cut into parts leaves 10,958 of 10,990 rows in the top node, and `held/nodes.zig: invert` walks that node's whole triangle for every column, for sweeps the card does not use. No session pays this today: the planner solves that circuit exactly. This file's walk over the rows that are met would serve both, and is the shorter one.

## 4. The size

| File | Lines (estimate) |
|---|---|
| `src/window/card/root.zig`: rounds, GMRES's small part, acceptance, what is refused | 270 |
| `src/analysis/window/card/kernels.zig`: the kernels above, one body for host and card | 340 |
| `src/analysis/window/card/tables.zig`: tables up, the inverse from the thinned factor | 170 |
| `src/vera/card_entry.zig`: the transistor's entry | 70 |
| `src/exec/launch.zig`, `device.zig`: stream, graph, pinned copy; barrier, shared memory | 110 |
| `tran.zig`, `grade.zig`, `run/unbuilt.zig`, `plan/place.zig` | 40 |
| **`src/` in all** | **about 1,000** |
| `build/`: the transistor as an image of its own, so that no edit of the core compiles it again | 45 |
| `tests/`: oracle entries, one suite that runs the bodies on the host and compares steps with the window | 140 |

Order: the inverse; `exec`; the kernels on the host against the CPU window; the oracle; the loop on the card; the line. If it passes 1,200 lines in `src/`, I stop and ask.

## 5. The verdict

`line.sh`, committed before its run (b722cba9), under `timed.sh`, ALONE on four cores, five turns of three runs each, the first of every process left out; medians. A run is the operating point and the transient, set-up inside.

| Clause | Asked | Found |
|---|---|---|
| 1. Steps and distance | every step of the CPU's window of the same width, under 1e-5 V | `digital_pll_use` 1,013 of 1,013, 2.9e-6 V; `logic_10k` 101 of 101, 1.2e-6 V: **holds** |
| 1. Bytes | a second run's; every entry's bits as on the host | both; and a whole run publishes the same bytes on the host as on the card: **holds** |
| 2. `digital_pll_use`, W 12 | 0.85 of the pinned driver | 791.5 ms (781.5 to 807.7) for 1,011.2 (966.6 to 1,039.5): 0.783, **holds** |
| 3. `logic_10k`, W 6 | 220 ms | 205.1 ms (202.3 to 240.5): **holds**; four cores take 169.9 |
| Beside it, no verdict | newest `main` b9c08d6c | 999.4 and 144.2 ms: the card path takes 0.792 and 1.422 of them |

After `main` b9c08d6c was merged, three turns, ALONE: 799.0 ms for 1,002.0 (0.797) and 195.9 ms; the same published bytes.

**On the final tree**, after `main` 719563d0 (SC13: the last two steps before a corner are equal), five turns, ALONE: `digital_pll_use` 784.2 ms (779.1 to 787.0) for the pinned driver's 987.8, **0.794**, and 0.788 of the newest `main`; `logic_10k` **192.4 ms** (192.2 to 215.0), 1.200 of the newest `main`. Every step of the CPU's window (1,013 and now 105), 4.3e-7 and 7.3e-7 V. The pinned driver keeps the old rule and takes 101 steps on `logic_10k`.

**What it does not say.**
- The first run of a process opens the card: 1,077 and 374 ms in all. One short run gains nothing over four cores.
- `logic_10k` holds at a width of 6. The design said 16, which takes 261 ms here: a wide window evaluates more often, and double precision is this card's weak side. The width was chosen on this card, on the two circuits of the line. A card with full double precision will want another.
- The program builds the system the session's operating point has built before it. In the core that is done once; nothing was taken off for it.
- Clause 1's distance was set for two circuits. Of ten others run with this code at W 12, each with every step of the CPU's window, one is over it: `sampler_1k`, 1.9e-5 V on a held node.

**From 4.6 s to 0.79 s**, on `digital_pll_use`:

| Change | s |
|---|---|
| The first whole loop | 4.6 |
| `view.products[i]`, `i` of the run, put the whole view on every thread's stack, in the card's DRAM: 170 MB a launch. A held product 406 to 26 us | |
| Every card of a kernel in one launch, not 11 launches that each filled under half of the processors: 2.7 to 1.0 ms a round | 1.00 |
| Only the inverses in use launched; a round's start and end recorded; points written down while the card works | 0.89 |
| Partials in f32, `G + w C` kept as a third matrix, a bound tested in f32 before it is divided; four inverses, not seven | 0.80 |
| A transistor's 16 entries found once, its lists filled on four workers | 0.79 |

- **The inverses stand on a lattice**, a factor of 4 apart from the longest step's weight, in place of the design's "a new one when none is within a half". Four a run for seven or eight; applications 2,077 to 2,121 on the layout and 300 to 353 on logic at W 16. 3 and 6 were tried too.
- **Where the time goes now**: the card is busy for some 640 ms of the 790, nearly half of it with the transistors (0.89 ms a round, 17 ns each; groups of 32 to 256 threads differ by a tenth). The host alone: system 30, inverses 45, tables 9.
- **Launching ahead of the look** (`ahead.diff`): all but the last application of the round before go without a wait between them. 1,700 waits saved, 85 applications wasted: 803 ms for 795, nothing here. It belongs in the paid run, where a wait is a tenth of an application.
- **`tran_post_2k` still needs its repair**: 319 of its 454 ms are the core's thinned factor (section 3).

## 6. What binds it, and what another card would take

`digital_pll_use`, every launch waited for alone (`kernels=1`, ALONE), at widths 6, 12 and 16. What grows with the width fills the card; what does not is latency: the longest row or piece, one load after another. A line through the three gives both parts. The last column is that kernel's time in a run at W 12, less the 8 us a wait costs. **Measured on the RTX 3070.**

| Kernel | us a launch at 6, 12, 16 | Bound by | ms in a run: fixed + growing |
|---|---|---|---|
| `transistor` | 491, 879, 1,166 | double precision, 1/64 here | 25 + 265 |
| `held`, both products | 17.7, 18.8, 18.9 | **latency** | 82 + 14 |
| `sites` | 107, 111, 113 | not told by the width: a chain runs its 16 threads whatever the window. Double precision by its operations (judged) | 34 |
| `correct` | 15.6, 18.5, 19.7 | half and half | 22 + 21 |
| `apply` | 19.4, 24.7, 27.5 | as `sites`, but for its products, which grow | 14 + 21 |
| `right`, `dots`, `update` | 11, 13, 15 | what it adds up, and a launch's start and end | 5 + 46 |
| `rows`, `entries` | 50, 54, 56 and 50, 57, 58 | **latency** | 25 + 6 |
| the other five | 17 to 31 | small | 8 + 12 |

- **Double precision is some 320 of the 640 ms the card is busy.** An H100 takes 13 ms for the same transistors (run 1: 46 us for 65,536). Without that penalty this card would need some 0.48 s for the layout.
- **Of the other 275 ms, 156 are latency**, which a faster memory does not shorten. A first form of this section had judged the held product to be bound by memory; the widths say otherwise. It is the first thing to shorten: pieces of 64 entries are walked one by one.

**Estimates** from these counts. Growing work shrinks by 6.6 to 3.5 on an H100 and 3.7 to 2 on an A100; latency halves at best and stays at worst (a guess: nobody has timed it there); a recorded launch costs 1.5 us at best, a queued one's 3.3 and 4.0 at worst; a wait 6.9 and 5.9 (run 1).

| | An application | A round | The card | With the host's 82 to 139 ms | Against four cores' 988 ms |
|---|---|---|---|---|---|
| RTX 3070, measured | 107 us of work | 1,140 us | 640 ms | **784 ms** | 1.26 times faster |
| H100 | 62 to 119 us | 144 to 249 | 178 to 334 ms | **0.26 to 0.47 s** | 2.1 to 3.8 |
| A100 | 66 to 136 us | 175 to 310 | 198 to 390 ms | **0.28 to 0.53 s** | 1.9 to 3.5 |

Section 3 said 0.18 to 0.31 s for an H100. That was too hopeful: it counted 60 ms of host and let nearly all latency shrink with bandwidth.

**The host's time**, of the 784 ms. On an H100 it is a third of the run or more.

| Part | ms | Now | Could go to |
|---|---|---|---|
| The system: unknowns, elimination order, structure | 30 | one core, nearly all | the core, which builds it once for the operating point too; the order, 7 ms, is sequential |
| Four held inverses | 43 | four cores, one after another | 16 cores, four each: some 11 ms (estimate). All are wanted before the first round, so none can be made meanwhile |
| Tables | 9 | four cores in part | |
| The loop: points written down, launches, decisions | up to 57 | one core, partly while the card works | the copy of the points to a second core |

## 7. Each change alone, and the size

Five builds in turns, three turns of two runs each, ALONE; operating point and transient; `logic_10k` at W 16.

| Change | Lines, net | `digital_pll_use`, ms | `logic_10k`, ms |
|---|---|---|---|
| The first whole loop (a04ad15f) | | 990.9 | 280.8 |
| Groups of 128 for the transistor | 6 | 957.7: **-33** | 279.9: -1 |
| Only the inverses in use; a round's ends recorded; points written while the card works | 35 | 906.4: **-51** | 295.3: **+15** |
| f32 partials, the third matrix, the bound's look in f32, the lattice | 32 | 812.1: **-94** | 266.6: -29 |
| A transistor's entries found once, lists on four workers | 59 | 803.5: -9 | 265.2: -1 |

The second row costs logic 15 ms. Probably because its inverses in use change every fourth round and each change records every application again; not measured apart.

### The smallest form that keeps the line

Net lines over all of `src/`, comments included. Now: 1,087 in `src/`, and outside it `tables.zig` 496, `loop.zig` 771 and 162 of `inverse.zig`: **2,516**. Lines that go are counted, lines that take their place estimated. ms on `digital_pll_use`; the line is 861, the path takes 784.

| What goes | Lines | ms |
|---|---|---|
| `exec/launch.zig` (316): only the calibration, the oracle and three compile tests use it. `queue.zig` learns to check an entry's arguments, some 70 | -246 | 0 |
| The time by kernel and its counters | -42 | 0 |
| What the window's own `Problem`, `Outcome` and context say already | -30 | 0 |
| Comments that repeat this file, of 508 lines of comment and blank | -150 | 0 |
| The rows' currents made in the chain that reads them: a kernel and a launch a round less | -15 | -10 (estimate) |
| The lists on four workers: 1.1% of the layout, 2.5% of `logic_10k` at W 6 (207 to 202 ms) | -59 | +9 (measured) |
| A round's start and end recorded: 799.8 ms with, 801.8 without; `logic_10k` 198.3 and 198.2 | -25 | 0 (measured) |
| The verdict and the grid shared with the CPU's lanes: `pass.zig` and `grade.zig` change with it | -40 | 0 |
| *Added:* the seam in `tran.zig`, the plan's pin, why a circuit is refused | +45 | 0 |
| **So far** | **about 1,955** | **about 785** |
| The core's pull maps in place of lists of our own: the partials are then f64 again | -175 | +30 (estimate) |
| **The smallest I see** | **about 1,780** | **about 815** |

- **Not in it:** the system and the operating point. The core builds them once, `card.zig` twice; none of its 196 lines goes into the core, and some 10 ms go from both circuits' time (estimate).
- **What cannot go:** the kernels and their view (some 500 without comments' excess), the transistor's body, the held inverse, GMRES and the rounds. A layout takes all of them.
- AMD costs four lines.
- **`launch.zig` for `main` alone is worth less.** The 246 lines count on `queue.zig` being there already. Without the card path it would have to come along: 316 lines for some 227. Dropping `Launch` and its check and keeping `EntryLaunch` takes some 100 out of `main` now, at no cost in time, with one compile test (estimates).
- **Two more numbers tried, both out:** parts of a source's row of 4 terminals for 16 (799.3 ms for 799.8; `logic_10k` 203 for 198), and pieces of 32 or 16 entries (`paid/README.md` on `run/card-window`). So what holds `held` and `rows` is not the length of a piece; the longest rows are cut into 32 pieces whatever the number says.

### What only a card uses on `main`

Counted, not estimated: two scratch trees from `one-launch` (4d8660ae), each compiled (`zig build`, `programs`), its suite passed, its style clean. Net lines of `src/` that go, against dc86468e. "Yes" is what the new path replaces or never reads; "no" takes the card out of the core altogether.

| Part | Yes | No | Files (yes/no) |
|---|---|---|---|
| Entries of the hand-written models, limits, sums, reduce, gather | 713 | 713 | `kernel/evaluate/entries.zig` 373, `limit.zig` 154, `root.zig` 46, `evaluate/root.zig` 38, `reduce.zig` 29, `sum.zig` 29, `exponential.zig` 25, `gather.zig` 19 |
| Entries of the solvers | 167 | 167 | `sparse_lu/replay.zig` 76, `dense_lu.zig` 37, `newton.zig` 29, `apply.zig` 18, two roots 7 |
| Launch, backends | 323 | 498 | `launch.zig` 316 (118 of them on `one-launch`), `backend.zig` 0/114, `device.zig` 0/48, `root.zig` 7/20 |
| The card's calibration | 745 | 769 | `card/solver.zig` 283, `card.zig` 197, `card/models.zig` 173, `timing.zig` 48, `root.zig` 44, `hardware.zig` 0/24 |
| `.meas` on a card's lanes | 439 | 439 | `passes.zig` 156, `device_scans.zig` 156, `Stream.zig` 125, `root.zig` 2 |
| The planner's prices | 671 | 799 | `cost.zig` 300, `place.zig` 154/209, `machine.zig` 151/187, `plan.zig` 32/63, `estimate.zig` 24/26, others 10/14 |
| Forecast, adviser, run | 60 | 111 | `forecast.zig` 58/59, `ask.zig` 0/33, `unbuilt.zig` 0/8, others 2/11 |
| **`src/`** | **3,118** | **3,496** | |
| Test code; test data; tools and build | 1,567; 2,936; 43 | 1,650; 2,944; 74 | the oracle, `placement/replay.zig`, six machine files |

- **3,118 of the 3,496 go either way.** No simulation reaches them: `run/unbuilt.zig` refuses a card.
- **The core, all told.** Yes: 2,271 new lines (1,955 above with `launch.zig`'s 316 put back, which stand in this table) less 3,118: **some 850 fewer** than today at about 785 ms, some 1,020 fewer at about 815. No: **3,496 fewer**. So the path itself costs some 2,650 lines, or 2,470.
- **The 439 lines of `.meas`** are called by their own test alone; `solver/lane_device.zig`, which they name, is not here.
- **`transfer_bytes` and `device_bytes_per_lane` are set by tests alone.** Today's price of a card leaves the bus out and its memory gate never closes.
- **Given up in both:** a lane batch priced for a card, and the calibrated rows of three rented cards. In "yes" a card is reached by a pin only.
- **Not in the count:** documents, the front's unbuilt `exact_product`, and `kernel/exponential.zig`, which the host's own tests use. Gompute stays in both: `exec.math` is its. Results against `main` were compared by the suites alone, not on the large circuits.

**This machine draws its desktop on the same card.** The owner's browser stood on it through every run above (211 MB, some 30% of a low clock while it draws).

## 8. In the core: the line (24 December 2026, before any code)

The H100 of 24 December decides that the path goes in (`paid/results/H100.txt`, `paid/README.md`). What it must be in the core, held against `main` at f4cfb88b, on this machine's RTX 3070 and four of its cores, ALONE.

**Part 1, the path.** `evaluate=cuda` pinned, the session's own transient, no program beside it.

1. **Answers.** `digital_pll_use`, `caravel_clocking_use`, `logic_10k` and `sram_10k`: every step of the CPU's window of the same width, each unknown within 1e-5 of it. The same bytes from run to run, and from the kernels run on the host.
2. **Time.** `digital_pll_use`, a session's run after the process's first: at most 1.05 of the program outside (`card-window` of da6aabc7, in turns with it), and at most 0.85 of `main` at its best width.
3. **Size.** `src/`, comments and all, ends at least 850 lines under `main`, the price of part 2 counted in.
4. **Nobody else pays.** Without a pin the same bytes on 13 circuits at 1 and 4 workers, and no driver is opened.

A miss of 1 or 4 keeps it out. A miss of 2 or 3 goes to the lead with its number.

**Part 2, the price.** With this machine calibrated and nothing pinned, over every deck of `decks/` a card can take: whole processes, start-up in. The way the planner picks is at most 1.05 of the better of the two. `logic_10k` stays on the CPU here. A card is not opened to decide.

**Part 3, the size of a circuit.** `layout_100k` on the RTX 3070: whether it fits 8 GB, and its time over four cores'. No line: a question.

**Part 3, the index (24 December 2026, before its code).** Counted on the host first: `layout_100k` leaves 152,974 unknowns in the matrix, its held inverse 6.8 to 7.3 million entries (45 to 48 a row, the longest column 105), and its columns but the inverses take 1.73 GB for 12 steps. So it is the 16-bit index that refuses it, not the memory. Proposed: a piece of a row carries the upper half of its columns' numbers, and a row is cut where that half changes; an entry stays 6 bytes. It goes in if:

1. circuits under 65,536 unknowns keep their bytes, and `digital_pll_use` and `caravel_clocking_use` take at most 1.01 of their time before on the RTX 3070;
2. a circuit wider than 65,536 takes the steps of the host's window and stands within its tolerances, in a test seen red with the upper half left out;
3. it costs at most 12 lines of `src/`.

If 1 fails, four bytes an index are measured in its place; if both do, the limit stays and the refusal names it.

## 9. In the core: what held

**Part 1 holds.** Merged on `main` at 1bd95cf9; ALONE on four cores of one group.

| Clause | Asked | Read |
|---|---|---|
| Answers | every step; each unknown within 1e-5 | every step of four circuits; at most 5.0e-6 V (`sram_10k`), 2.2e-8 A |
| Bytes | run to run, and as the host's kernels | the same, twice each on four circuits; a chain of 24 transistors whole against the host's kernels |
| Time | at most 1.05 of the program outside, 0.85 of `main` | 1.019 and 0.804 over 6 turns (18 runs each) |
| Size | 850 lines under | 809 under, against the merge base, the index of part 3 and the renewal in it; the price of part 2 is not in it |
| Nobody else | the same bytes without a pin | 13 circuits, 1 and 4 workers; the corpus of 1,097 decks: 0 worse |

**The H100** (`paid/results/H100.txt`, the program outside, 957ad5bb). The line asked for its own host's CPU at its best of 4, 8 and 16 workers: 0.114 and 0.124 on the layouts (0.40 asked), 0.436 and 0.485 on the logic and the memory (1.0 asked). **It went in by that line, and the line stands.** But that host was 1.8 to 3 times slower than this desk on the same circuits. **What we tell people is the card against this desk's four cores: 0.40 and 0.34 on the layouts, 0.83 to 0.93 and 0.74 to 0.79 on the other two.** The estimate before the run was 240 to 500 ms for `digital_pll_use`; it took 395.

- A process's first run there took 830 ms, 435 more than its others.
- 363 of some 416 ms do not grow with the width. A graph takes a launch from 2.0 to 0.9 us.
- Launching ahead gave 0.996 and 0.998: out.

**This desk's truth for a price** (whole processes, start-up in, medians of 7): `digital_pll_use` 1,048 ms on the CPU and 1,207 with the card, `caravel_clocking_use` 1,379 and 1,474, `digital_pll` 233 and 565, `logic_10k` 165 and 537. The card must save some 400 ms before it wins one run. Its warm time follows the unknowns `n` left in the matrix within some 10% on eight circuits: `0.023 n + rounds (0.71 + 0.35 n / 1000)` ms; `sram_10k` takes 28% more.

**Part 3, the index: clauses 2 and 3 hold, clause 1 by its bytes only.** The 16 bits were how an index is stored, never what the method needs.

| Clause | Read |
|---|---|
| 1, bytes | `digital_pll_use`, `caravel_clocking_use`, `logic_10k`, `sram_10k`, the card's kernels on the host, before and after: the same waveforms, digit for digit |
| 1, time | not run: the card is lent |
| 2 | both products of 70,000 rows equal the definition to the bit (`tests/card_oracle.zig`), red with the upper half left out and red with the cut left out. A whole run that wide takes minutes in a Debug build, so it is not in the suite: the first 20 ps of `layout_100k`, the card's kernels on the host in ReleaseFast, take the 62 steps of the host's window, 2.7e-6 V apart at the farthest of 24 nodes, in 18 rounds for its 19 |
| 3 | 12 lines |

By this desk's price the card would take 0.023 ms an unknown and 54 ms a round. That stretches a line drawn under 11,000 unknowns 14 times: a guess until it is run.

## 10. A large layout: `layout_100k`

162,890 transistors of 10 BSIM4 cards, 170,129 capacitors, 79,572 resistors, 45 pulses, 300 ps, its start given. 152,974 unknowns stay in the matrix, with 1,112,512 entries; 658,799 sites bound a step.

**Memory, counted** (each column of the queue as a run on this circuit asks for it), in MB:

| Steps at once | 4 | 8 | 12 | 16 |
|---|---|---|---|---|
| Tables: the matrix, its sums, the sites, the devices | 102 | 102 | 102 | 102 |
| The shape: iterates, charges and rates, the sites', the limiter's points | 139 | 216 | 294 | 372 |
| The stage: currents, charges, partials, `G`, `C` and `G + w C` | 120 | 242 | 362 | 483 |
| GMRES: 41 vectors f64, 40 directions f32, eight planes | 319 | 637 | 955 | 1,273 |
| What goes up and down | 5 | 10 | 15 | 20 |
| Held inverses: room for 16, 82 to 88 MB each | 2,109 | 2,109 | 2,109 | 2,109 |
| **On the card** | **2,794** | **3,315** | **3,837** | **4,359** |
| Pinned on the host | 209 | 411 | 514 | 524 |

So 8 GB hold it whole at every width, and under the 6 GB we allow ourselves beside the desktop, with nothing given up. An H100's 80 GB hold some 18 of it.

**The index, by the bytes read.** An application reads both orders of an inverse once: 13.7 million entries, 82 MB at six bytes, 109 at eight. That is 0.18 against 0.24 ms at the RTX 3070's 448 GB/s, 0.025 against 0.033 at an H100's 3.35 TB/s. The upper half stands once a piece (section 9), so the 16 bits stay and nothing smaller pays for them.

**The first run here: its line, before it (24 December 2026).** The whole circuit on the RTX 3070 at 12 steps, against the host's own window of 12: the same steps, taken and rejected; every node at every step within 1e-5 V; two runs of the same bytes. If a step or a node fails, that is found before anything is timed.
**What it should take, before it ran:** 4 to 8 s after the process's first run, by the line of section 9 (3.5 s to build, 33 to 40 rounds of 54 ms). Over 8 s that line does not hold for large circuits, and the part that broke it is found first.

**The first run, 24 December 2026: its answers hold, its time does not.** The program of 925a355d, four cores of a Ryzen 9 3950X beside the card.

| | Read |
|---|---|
| Steps | 78 taken, 1 rejected, as the host's window; 40 rounds for its 33 |
| Every node | 153,020 nodes at 79 points: at most 9.5e-6 V apart (`n126209`, the last point), none over 1e-5; the 46 sources' currents at most 2.6e-6 A |
| Bytes | two processes, the same 254 MB |
| On the card | 4.6 GB at most, the desktop's in it |
| Time, ALONE | 13.1 s for a process's first run, 11.9, 12.2 and 12.6 for its next; the CPU as the planner has it, in the same turn, 12.3 and 12.8 |

**A tie with four cores, where 4 to 8 s stood above.** The line of section 9 does not reach this size. Timers around the parts, one run of 11.6 s in the loop and 13.5 in all (DISTURBED, so read the shares):

| Part | Seconds | |
|---|---|---|
| Five held inverses, on the host | 5.3 | each 0.44 to factor, 0.51 to invert, 0.10 to cut and send |
| The card's solves | 5.6 | 40 rounds, 676 applications: 8 ms each with the round's evaluation in it, where 2.5 was assumed |
| Before the loop: the plan, the symbolic step, the first point | 1.9 | |
| Tables, closing, judging, writing down | 0.8 | |

So over half of the run is the host's, and a faster card leaves that as it is.

**ngspice 47 with KLU**, the same deck, one thread, beside other work: 1,015 s of analysis, 966 s of processor time, 858 s of it in the factor; 79 points, 186 iterations, 1.6 GB.

**The kernels at this size** (each waited for, RTX 3070, 6.0 s in all): the held products 2.37 s in 6,056 launches, the transistors 1.41 (34 ms for 1.95 million, 17.6 ns each), dots 0.54, updates 0.39, `Correct` 0.37, `Apply` 0.30, `Right` 0.27, the sites 0.14, the rest 0.2. A held launch walks a whole inverse for the steps that use it, and 2.2 lengths are in use on average.

**A deck that works, `layout_rw`** (`ram128.py`): the same circuit, its 45 pins driven by their names. 0xa5a5a5a5 is written to address 0x7f and read back in two cycles of 12 ns, 19.4 ns, 1,015 steps, 13 times the short deck. It judges itself: the word stands on Do0 at the end, every bit at its level, on the CPU and on the card. (At 1.25, 3 and 8 ns a cycle with a short low phase it does not: a read settles some 6 ns behind the clock, and the latches take a word while it is low.)

**What it showed: the held inverses tire.** They are made from the matrix at the start, every transistor off, each conductance the mean of its card's (`technique/mna/passive.zig`), and never again. Over the first 3.5 ns of an earlier form of the deck, once the memory switches, the solve ends at its cap of 40 applications nearly every round:

| First 3.5 ns | Steps | Rounds | Solves | Inverses made | Of them on the host |
|---|---|---|---|---|---|
| As it is | 283, 29 rejected | 757 | 253 s | 5 | 5 s |
| Each transistor's own conductance, made again after a solve of over 20 applications | 205, 1 rejected | 119 | 12 s | 24 | 31 s |

The CPU has had this rule from the start (`held/root.zig`: a factor of its own matrix, 324 of them in `layout_rw`'s 3,288 solves). The four small circuits and 300 ps never went far enough to miss it. A trial, not in the core. `layout_rw` whole with it: 1,015 steps and 1 rejected as the CPU's, 519 rounds, 5,034 applications, 17 renewals, 35 inverses; **85 s, 43 in solves and 38 in making inverses, for the CPU's 198 on four cores** (both beside other work: DISTURBED). ngspice by its 12.7 s a step: 3.6 hours, not run.

**The inverses, by arithmetic.**

| Way | Read or priced |
|---|---|
| Fewer lengths | Of 575 uses on the short deck the longest length has 290, then 175, 72, 34 and 4. A length that waits for 24 uses saves one inverse of five for 30% more applications; lengths 16 apart, or one inverse for all, cost 1.9 to 2.7 times the applications |
| A thinner factor | A cut of 1e-3 in place of 1e-5: 0.3 s an inverse for 1.05, but 1.46 times the applications here and 1.6 on `digital_pll_use`; renewed five times as often |
| Made while the card works | An inverse is good for some 12 to 30 rounds. Here that is as long as the host takes for one; on an H100 a round is some 20 ms and the inverse would be old before it is there |
| Made on the card, a row at a time | Out: 10,000 rows of 128 to 32,768 entries hold 6.0 of the 7.3 million. Only the columns are short, at most 105 |
| Made on the card, from the factor before | Open: every entry of the factor improved at once by the others' last values (Chow and Patel's sweeps), then each column inverted by itself. Priced at some 0.1 s on this card and 0.02 on an H100 for the host's 1.05. Its convergence is not known |

**The renewal in the core: its line (24 December 2026, before its code).** The first inverses stay as they are, from the matrix at the start with each card's mean. A solve of over 20 applications that also costs more than the mean since the inverses were made, their making counted as 100 applications, drops them; the next round makes what it needs from the matrix at the last published point, each transistor by its own conductance. It goes in if:

1. `digital_pll_use`, `caravel_clocking_use`, `logic_10k` and `sram_10k` keep their bytes, for none of their solves passes 20, and their time within 1.01;
2. `layout_rw` takes the CPU's steps, reads the word it wrote, gives the same bytes twice, and takes at most 0.6 of four cores' time on the RTX 3070;
3. a test holds a circuit that needs it to the host window's steps in at most 5/4 of its rounds, seen red without it;
4. it costs at most 50 lines of `src/`.

**On a quiet machine, 24 December, 21:05** (`timed.sh all`; four workers on one L3). It corrects the tie above: the CPU's times there were beside other work.

| | Card, a process's first run and its next | Four cores | One core |
|---|---|---|---|
| `layout_100k`, 78 steps, ALONE | 11.6 s; 11.3, 11.3, 11.4 | **7.97, 7.88, 7.89 s** | **15.97 s** |
| `layout_rw`, 1,015 steps, DISTURBED (89% of a core) | 79.1 s, the renewal as a trial | 143.0 s | not run |

So the card loses the short deck by 1.43 and wins the long one by 0.55. ngspice's 1,015 s on one thread are 64 of ours on one core and 129 on four. Peak memory of the host: 1.5 GB and 5.5 GB on the CPU's way, 2.5 and 5.7 with the card.

**The split index's clause 1**, after over before, medians of 5 turns: 1.007 `digital_pll_use`, 1.010 `caravel_clocking_use`, 1.004 `logic_10k`, 0.998 `sram_10k` (DISTURBED, but in turns). It holds.

**What an inverse costs the host, by its workers** (`layout_100k`, five of them, two turns, ms each; DISTURBED, the turns within 10%):

| Workers | Factor | Invert | Cut and send | In all |
|---|---|---|---|---|
| 1 | 531 | 1,563 | 74 | 2,170 |
| 4 | 340 to 385 | 470 to 505 | 76 | 890 to 965 |
| 8 | 340 to 356 | 287 to 292 | 76 | 700 to 725 |
| 16 | 335 to 356 | 193 | 75 to 81 | 604 to 630 |

Inverting falls with every core. The factor stops at four: 85% of it is the tree's own elimination, 8% the filling of the matrix, 7% a layout for the CPU's sweeps that a card never reads. The H100's host of the morning made `digital_pll_use`'s four in 48 to 67 ms for 42 here.

**The renewal in the core: what held** (24 December, 23:00).

| Clause | Asked | Read |
|---|---|---|
| 1 | the four small circuits keep their bytes, 1.01 | the same 1,018, 1,402, 106 and 141 rows; the program differs from the one timed only where a solve passes 25, and none there does |
| 2 | `layout_rw`: the CPU's steps, its word, the same bytes, 0.6 of four cores | 1,015 taken and 1 rejected, 0xa5a5a5a5, the same rows from five processes; 56.2 s for four cores' 148 in one quiet run, ALONE: **0.38**; 136 s in another, 0.41 |
| 3 | a test in the suite | **missed.** Seven chains of 4 to 48 transistors on wires of 3 to 24 pieces need at most 26 applications, and it shows in the rounds only past the cap of 40; the largest took 26 s in a Debug build. `layout_rw` stands in its place, outside the suite |
| 4 | 50 lines | 42 |

Two things came out otherwise than the line said. **The limit is the held solver's own, 25 applications, the price a card's:** at the CPU's 25 the short deck makes 14 inverses for 5; from 200 to 400 the count is flat (`layout_rw`: 10 inverses and 5,178 or 5,533 applications; 15 and 5,227 at 25; 10 and 10,631 at 1,000). **A transistor's own conductance is not needed:** renewed with the cards' means, as at the start, the long deck takes 5,042 applications and 9 inverses for 5,178 and 10. What cures is that they are made again.

**Where a card had no room the host ran it, silently for a script:** twice that night `layout_rw` came back with 3,287 rounds and the host's time, for another run held the card's memory. Such a run is refused since, with the bytes it asked for and those that were free.

**The sweeps, counted on the host** (25 December 2026; branch `card-sweeps-trial`). A renewed factor is improved in place: the pattern and the values of the last one, every entry computed from the sweep before, so that the bytes are the same run after run. Its line: at most 5 sweeps for at most 1.10 times the applications, on `layout_rw` after the memory has switched.

*Do they settle?* Written for `L D L'` unscaled they do not: from the second renewal on they ran to infinity. Scaled to a unit diagonal they do. Distance to the exact factor on the pattern, over it, the range of eleven renewals:

| Start | 1 sweep | 2 | 5 | 10 |
|---|---|---|---|---|
| 2.3e-3 to 2.1e-2 | 6.6e-4 to 7.8e-3 | 1.7e-4 to 2.3e-3 | 8.0e-5 to 8.2e-4 | 9.4e-6 to 1.1e-4 |

A start from the matrix itself is 0.34 off and takes ten sweeps to 6e-3.

*What are they worth?* The whole deck, at three prices of a making (200 and 400 gave the same run):

| Making of a renewed inverse | Applications at 200, 100, 400 | Mean | Made by the host, by sweeps |
|---|---|---|---|
| The host's, as in the core | 4,947, 5,116, 4,947 | 1 | 11, 0 |
| 2 sweeps, the pattern of the start | 5,003, 5,372, 5,003 | 1.025 | 5, 4 |
| 1 sweep | 5,290, 5,532, 5,290 | 1.073 | 5, 6 |
| 2 sweeps, the pattern of the first renewal | 5,162, 5,629, 5,162 | 1.063 | 7, 4 |
| 3 sweeps; 5 sweeps; the exact factor on the pattern, at 200 alone | 5,858; 5,946; 5,922 | 1.18 to 1.20 | 5, and more |

**The line holds at one and two sweeps, and not at three and five.** Five give what the exact factor on the pattern gives, so what is left there is the pattern's. That fewer sweeps do better has no explanation here, and one circuit was counted.

*What kernels would save.* Only the renewed inverses: five of the eleven are wanted at the start, before there is a factor to improve. A sweep is 194 to 369 million products. On an H100 the run's prediction goes from 17 to 41 s down to 13 to 30; on the RTX 3070 beside four cores some 5 of 56 s.

## 11. The H100 on the large layout: why 11.4 s, and what comes next

The run and its line: `paid/README.md`. The card's part of `layout_rw` was priced at 4.6 to 9.5 s and took 11.43. Every kernel was timed for it on the RTX 3070, each launch waited for (25 December, by a trial build on `main` 8b200776, branch `card-kernel-timers`; 525 rounds, 5,505 applications, 70,076 launches, 6,558 waits).

**None of the three suspects.** Launches at 1.2 us and waits at 6.9 (this card's first runs) are 0.13 s. All that the kernels read and write, counted, is some 5.7 TB: 1.7 s of an H100's 3.35 TB/s. The transistors take 1.1 s, at 1.10 ns each by the first run's widths of 6 and 16.

**It is latency: threads that wait for one load after another.**

| Seconds of `layout_rw` | RTX 3070, waited for | H100, by arithmetic | Shrinks by |
|---|---|---|---|
| Transistors, double precision | 18.1 | 1.1 | 16 |
| The rest of a round | 4.4 | 0.6 to 1.3 | assumed, 3.4 to 7.5 |
| **The longest pieces of the held product down** | **5.9** | **2.5 to 3.7** | 1.6 to 2.3 |
| The other products and vectors | 21.7 | 5.9 to 6.3 | 3.4 to 3.7 |
| Launches and waits | | 0.13 | |
| In all | 50.0; 46.0 in graphs | 11.43 | 4.0 |

The H100's column solves two equations, its two decks, for the two shrinks, with this card's kernels as weights; how it moves with the one assumption is the range. *It is arithmetic, not a measurement.* I had priced everything but the transistors at 3.5 to 7.5, the two memories' ratio, and those at 0.45 to 0.75 ns, though the first run's own log says 1.10.

**The longest pieces.** The two held products read the same bytes, and the one down takes 779 us a launch for the 326 of the one up. A column of `L^-1` has at most 116 entries here; a row has up to 99,798. A row is cut into at most 32 pieces, those of one group, so its pieces are 3,300 entries long, and the whole launch waits for the thread that walks one. On `digital_pll_use` the longest piece is 127 entries and the two products take 24 and 17 us; so shorter pieces did nothing when they were tried there (1.002 and 1.024). The number of steps hardly moves a held product either: 390, 381, 418 and 443 us at 4, 8, 12 and 16.

**The other products.** They shrink by 3.5 and not by the memory's 7.5. That is about how many more threads an H100 keeps in flight; this is my reading, not a measurement. A faster memory does not help a thread that waits.

### The next levers, a number each

Of 56.3 s on the RTX 3070 beside 16 cores (46.0 the card, 8.4 the inverses, 2.0 the rest) and 21.0 on the H100 (11.4, 7.6, 1.9). None is written.

| | Lever | RTX 3070 | H100 | The number rests on |
|---|---|---|---|---|
| 1 | **Rows longer than a group's 32 pieces go on into further groups, and their sums are added after**: no piece over 64 entries | at most **5.9 s**, 10% | 2.5 to 3.7, 12 to 18% | the two products' difference, measured here; the H100 by the arithmetic above |
| 2 | **Transistors that sleep are not evaluated**, as the CPU does it | at most **13.3 s**, 24% | at most 0.8, 4% | the CPU evaluates 26.6% of them on this deck (142 million of 535, counted). A card must test them, pack the awake, and keep the others' stamps; a window's guesses may wake more |
| 3 | The inverses: a) the nine renewed ones by sweeps on the card | 5.4 s, 10% | 4.9, 23% | nine of 14 at 0.6 s. Up to 200 lines, and the odd count of section 10 |
| | b) several lengths at once, a few cores each | 2.4 s, 4% | 2.2, 10% | the factor stops at four cores; five are wanted at the start, then groups of 1, 1, 2, 1, 2, 1, 1. Estimated |
| | c) made beside the window, which goes on behind the worn ones | nothing | loses | in the 0.6 s of a making this card does 7 rounds, the H100 25, each with 15 to 20 applications too many: 0.5 and 0.7 s |
| 4 | The basis in f32: half the bytes of dots and updates | 2.7 s, 5% | some 0.8, 4% | dots and updates 5.4 s here. Whether GMRES still reaches its stop at 1e-3 is not known |
| 5 | Fewer applications | each tenth 2.7 s, 5% | 0.9, 4% | 5,505 of them. Nothing in hand would do it: a looser stop pays in rounds (mx-window), earlier renewals did not (section 10) |

**1 first**: it is the smallest, it serves both cards, and it grows with the circuit. Then 2 for a card like this one, where double precision is 1/64 of single; an H100 gets little from it. With 1 and 2 whole, this card would take some 37 s and the H100 some 17.

The two cards' ratio on the solve is 4.0 here (45.98 s for 11.43), not 5: 16 for the transistors, 1.6 to 2.3 for the long pieces, 3.4 to 3.7 for the rest.

### Lever 1, long rows over several groups: its line (25 December 2026, before its code)

A row of over 4,096 entries, for which a group's 32 pieces would be over 128 long, is cut into parts of at most 32 pieces of 64. A part is a row of its own in the product, its sum laid behind the unknowns; a second launch of the same kernel adds a row's parts. Shorter rows are cut as before, so a circuit without such a row keeps its bytes and its launches. It goes in if:

1. `layout_rw` takes at least 3 s less of the 56.3 on the RTX 3070, in turns with the program before it, alone on the machine;
2. it takes the same 1,015 steps and 1 rejected, reads 0xa5a5a5a5, and gives the same bytes run after run;
3. every node of `layout_100k` stands within 1e-5 V of the host's window, as before; how far the sums' new order moves a node is written down;
4. `digital_pll_use`, `caravel_clocking_use`, `logic_10k` and `sram_10k` give the bytes they gave, in at most 1.01 of the time;
5. a test holds a product with such a row to its definition, seen red without the second launch;
6. it costs at most 40 lines of `src/`.

**The result (25 December 2026): in, with one clause missed.** Program before and after in turns on the RTX 3070, the whole machine halted, both halts ALONE; 4a8439b9 against `main`'s 03cf17f3.

| Line | Found | |
|---|---|---|
| 1. At least 3 s less | `layout_rw` 56.07 and 56.18 s before, 47.69 and 47.41 after: 8.6 s, 0.847; **3.9 s of them by the kernel, the rest by chance** (below) | holds |
| 2. Steps, word, bytes | 1,015 and 1 rejected, 0xa5a5a5a5, both turns the same bytes; 542 rounds for 525 | holds |
| 3. `layout_100k` against the host's window | 153,020 nodes at 79 points: at most 9.5e-6 V (`n126209`, the last point), as before; the new order of sums moved a node by at most 3.5e-8 V; two processes the same bytes | holds |
| 4. Time of the small four, five turns | 1.002, 0.993, 1.000, 0.999 | holds |
| 4. Bytes of the small four | three keep theirs; **`caravel_clocking_use` does not**: its longest row is 4,620 entries, and two of its four inverses have two or three such rows, cut into 6 and 9 parts. The longest of the others is 4,052 (`digital_pll_use`), 48 entries under the bound. Its 64 watched nodes moved by at most 7.3e-11 V; all 5,152 stand within 1.6e-7 V of the host's window | **missed** |
| 5. A test, red without the second launch | `tests/card_oracle.zig`, a last row of 7,000 entries: 7 for 140,056 | holds |
| 6. Lines | 39 | holds |

The line of bytes was written on the belief that no small circuit has a row over 4,096 entries. The lead took it on the distance (25 December).

**What of the 8.6 s is the kernel's: 3.9.** The new order of sums moved the count too, at the same steps: 5,016 applications for 5,505 and 9 inverses for 14. Another circuit may fall the other way. So one program ran `layout_rw` with the long rows uncut and cut, in turns, twice each, every kernel waited for (branch `card-beside-trial`; three turns ALONE, the fourth DISTURBED on the host at 63% of a core, its kernels within 1% of the second's):

| Held product down, by length of step | Uncut, us a launch | Cut, parts added | Launches of the cut run | Saves, s |
|---|---|---|---|---|
| the longest | 775.5 | 412.9 | 9,484 | 3.44 |
| a 4th of it | 577.2 | 344.8 | 1,422 | 0.33 |
| a 16th | 454.7 | 320.4 | 642 | 0.09 |
| a 64th and a 256th | 337.3, 291.0 | 293.8, 276.9 | 416, 78 | 0.02 |
| **all** | 8.63 s | 4.76 s | 12,042 | **3.87**, second turns 3.90 |

*The control:* the product up, whose code is the same, takes 3.26 s both ways at these launches, and the transistors 32.1 to 32.3 ms a launch in all four runs.

*The other 4.7 s, by arithmetic:* five inverses fewer are 3.0 s, 489 applications fewer some 2.2, 17 rounds more cost 0.7.

*How far a count spreads* (`cardwait`, the same code, the stop of GMRES moved by 2%): 5,241, 5,016 and 5,307 applications, 533, 542 and 527 rounds, 8, 9 and 8 inverses at stops of 0.98e-3, 1e-3 and 1.02e-3. So 5,016 is the low end and 5,188 the number to reckon with. The uncut rows were counted at one stop only, so whether their 14 inverses were a bad draw is not known.

*Two readings that were wrong first.* The whole 8.6 s were credited to the kernel; then 779 us of one morning's run were set against 392 of a run hours later, which gave 4.0 to 4.7 s. Kernels nobody had touched were 5 to 18% faster in that second run.

The down product still takes 413 us where the one up takes 275. The H100 has not run this: 2.5 to 3.7 of its 21 s stand as an estimate of the kernel alone.

## 12. For the cleanup: what may go, and the traps

`src/analysis/window/card` is 1,701 code lines (25 December 2026). By a search for names no declaration in it is unused, so what can go is said twice, not dead. By reading, not tried; lines are estimates.

| What | Where | Lines |
|---|---|---|
| ngspice's verdict is written twice: `passed`, `converged`, the limit, and a step taking over its predecessor's exact grid | `judge.zig` `judge`, `../pass.zig` `pass` and `judge` | 8, and one rule in one place |
| `near_tolerances`, 30, twice | `judge.zig`, `../sweep.zig` | 2 |
| Fifteen fields given one by one that could be defaults | `loop.zig` `init` | 10 |
| A struct around `apply` that only carries the direction's number, which could be a field as the round's is | `loop.zig` `solve` | 6 |
| Which chain a chain is, asked by comparing the name of its count | `kernels.zig` `Chain` | 2 |

*Looks double and is not:* the GMRES in `solve` and `solver/linear/matrix/gmres.zig` (that one is over lanes on the host and owns its basis); `L^-1` by rows and by columns (each product reads its own); `card_on_host` and `host_room`, which only tests set, and without which no test can have a card refuse or stop.

**The traps.** The first one happened; the others are what the code leans on without saying it twice:

- **`view.products[i]` by a number of the run.** Every thread then copies the whole view onto its stack in the card's memory: 406 us a launch for 26. Choose with an `if`. No test sees it, only the clock or `.local` in the PTX.
- **The order 0, 2, 1 in `apply`.** The product up reads what the added parts leave in `middle`.
- **`renew` clears `in_use`.** That drops the recorded launches, which hold the old inverses' groups by value. Without it the card replays groups that are gone.
- **`held_rows` is the stride** of the pivots and the length of `middle`, not the unknowns.
- **The bound of 4,096 entries.** `digital_pll_use` has a row of 4,052. Other pieces or another share of a group move its bytes, and `caravel_clocking_use`'s.
- **The basis stays f64.** It is orthogonalised in one pass; in f32 the applications went up (1.030, `card-wait`).
- **In `Sites` a step before this one is read where the threads share it**, for the plane is being written by the thread beside.
- **Four doublings, for 16 threads a chain.** Another `lanes_max` leaves the sums on the other side.
- **After any change:** `tests/card_oracle.zig` and `tests/card_window.zig` on a real card and on the host's kernels, then `layout_rw` in turns, old and new in one program: the bytes say nothing about the time.

## 13. FinFETs, folded circuits, devices without an image: the line (30 December 2026, before any run on a card)

What is new: thirteen more images (three of BSIM4, ten of BSIM-CMG), a circuit folded by its equal parts, and the host evaluating what has no image (DECISIONS TW13). Everything goes through the loop of section 9. The runs are
`research/campaign/card/clocks.py`, the same on this desk and on a rented card. It goes in if:

1. **Answers.** On its eleven decks every step of the host's window of 12, taken and rejected, every watched unknown within 1e-5 of it, the same bytes from two processes, `layout_rw` its own word; every image the library's bits on 37 random transistors at six steps (`zig build oracle`).
2. **Nobody pays.** The five BSIM4 decks that ran before keep their bytes and at most 1.01 of d73698ca's time on the RTX 3070, in turns; a process's first run no longer than before, though the program holds more images.
3. **The build.** The three images in a default build at most 30 s of one core, once, and 0.8 MB.
4. **The host's part.** `logic_10k` with one diode for each hundred transistors at most 1.05 of its time without them on the RTX 3070.

**What should come out** (estimates; the card over the host's best at the same cores):

| | RTX 3070, 4 cores | 8 cores | H100 |
|---|---|---|---|
| layouts of 4,300 to 4,600 BSIM4 transistors | 0.8 to 1.0 | 1.0 to 1.2 | 0.4 |
| logic and memory of 10,000 | 1.3 to 1.6 | over 1.5 | 0.8 to 1.0 |
| 4,000 FinFETs in chains, nine in ten asleep | over 2 | over 2 | about 1 |
| 40,000 of them | about 2 | over 2 | under 0.5 |
| the layout of 4,343 as FinFETs | 1.0 to 1.2 | over 1.2 | 0.4 |
| `layout_rw` | 0.35 | 0.5 | 0.2 |

An RTX 3070 evaluates a BSIM4 transistor in 17 ns (measured) and should take some 40 for BSIM-CMG, by its operations; a core of this desk some 285. **No clause asks that a FinFET circuit win on the RTX 3070:** where it loses the guide says so, and nothing picks a card unasked.


**What came of the FinFETs** (the same day; RTX 3070, four cores of a Ryzen 9 3950X, `clocks.py`, ALONE).

| Circuit | Steps, card and host's window | Farthest apart | Rounds | Card, s | Host's plan, s | Card over host |
|---|---|---|---|---|---|---|
| `asap7_2000`, 4,000 in chains | 219, 219 | 5.2e-8 V | 148, 155 | 0.363 | 0.102 | 3.54 |
| `asap7_20000`, 40,000 | 219, 219 | 5.2e-8 V | 148, 155 | 2.720 | 1.456 | 1.87 |
| `fin_digital_pll_use`, a layout as FinFETs | 2,017, 2,017 | 1.3e-6 V | 803, 796 | 2.818 | 3.604 | **0.78** |

1. **Answers: hold** on what was run: these three, `logic_10k`, `sram_10k` and `digital_pll_use`, every step of the host's window and the same bytes from two processes each; `caravel_clocking_use` has the bytes that `../fold` judged; all 14 images have the library's bits on this card. Not run: `fin_logic_10k`, both `layout_100k` and `layout_rw`.
2. **Nobody pays: the bytes had moved before, with the weighed solve** (`../fold/KILL.md`); against that build they stay on all four decks, and the time is 1.003, 1.012, 0.997 and 1.005 of it (`digital_pll_use`, `logic_10k`, `sram_10k`, `caravel_clocking_use`; six turns in pairs), a process's first run 0.997 to 1.006. `logic_10k` is over the 1.01.
3. **The build: 8 s of one core, once, and 0.85 MB** in a default build, the new code in it, for the 0.8 allowed: over by a twentieth. The ten of BSIM-CMG take some 35 s of one core where that model is built, nine tenths of it for AMD's cards.
4. **The estimates were too kind to the chains** (over 2, about 2) **and too hard on the layout** (1.0 to 1.2). Where nine transistors in ten sleep the host skips them and the card does not.

**What came of the host's part** (the same day). `logic_10k` with 104 diodes at the outputs of its gates, one for each hundred transistors (`diodes.py`), beside itself without them, six turns of three runs in pairs, ALONE on four cores: **1.020** where they block (1.019 to 1.087), **1.053** where they conduct (1.044 to 1.083).
So clause 4, at most 1.05, holds for the first and is **missed** by the second. Two clocks before it, both disturbed, had said 1.029 and 1.019, 1.027 and 1.057. The same 105 steps, at most 8.7e-10 V from the host's window.
