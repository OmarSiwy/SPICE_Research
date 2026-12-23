# The card path in the core: design (stage 1, 23 December 2026)

Nothing here is built. Measured: RTX 3070 and Ryzen 9 3950X, `timed.sh`; counts: the testbed. **Estimates are called so.** Programs: `graph.cu`, `row.cu` with `row.zig`, `own-diagonal.diff` (on `../first/layout.cu`), option `own=1` of `cg-couple`.

**In short.** One structure survives: a window of 12 to 16 steps, solved by GMRES behind one held inverse and each row's own diagonal, in Zig kernels, each solve step recorded as a graph. This morning's patches are out: a plain diagonal needs fewer applications. About 1,000 lines in `src/`. On this card a layout should take three quarters of four cores' time, logic 1.4 times theirs.

## 1. The smallest whole path

One transient, one lane: BSIM4 on a straight-line kernel, R, C and grounded sources; everything else is refused and runs on the CPU as today. Pinned by `evaluate=cuda window=12`. The planner prices it and answers `oracle_pending` until the line below holds. The one seam is `tran.runWindow`, which calls `window.run` or `window.card.run` with the same `Problem` and `Outcome`.

**Reused:** the clock and the grid run ahead (`integrate.clock`, `window/grid.zig`, the rule in `grade.zig`); the reduced system without source nodes; the pull maps; the held solver's thinned factor (4 to 6 a run, 4 to 7 ms each on one core); the straight-line kernel with its limiter and card tables; `exec` columns and launches; the oracle. `src/device/contract.zig` does not change.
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
| `src/window/card/kernels.zig`: the kernels above, one body for host and card | 340 |
| `src/window/card/tables.zig`: tables up, the inverse from the thinned factor | 170 |
| `src/vera/card_entry.zig`: the transistor's entry | 70 |
| `src/exec/launch.zig`, `device.zig`: stream, graph, pinned copy; barrier, shared memory | 110 |
| `tran.zig`, `grade.zig`, `run/unbuilt.zig`, `plan/place.zig` | 40 |
| **`src/` in all** | **about 1,000** |
| `build/`: the transistor as an image of its own, so that no edit of the core compiles it again | 45 |
| `tests/`: oracle entries, one suite that runs the bodies on the host and compares steps with the window | 140 |

Order: the inverse; `exec`; the kernels on the host against the CPU window; the oracle; the loop on the card; the line. If it passes 1,200 lines in `src/`, I stop and ask.
