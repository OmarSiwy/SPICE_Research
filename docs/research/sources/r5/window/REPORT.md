# Topic `window`: Newton over a window of time steps

**Answer.** The counts hold on real BSIM4 with ngspice's limiting, breakpoints, truncation test and grid rule: a window of 8 steps needs 5.2 to 6.9 times fewer sequential rounds on busy circuits, for 1.3 to 1.6 times the evaluations (4.0 to 4.4 times, for about double, where the truncation test sets the steps). Against plan items 1A, 1B and 1C together, the **modelled** loop at 16 cores is 2.7 to 3.1 times faster at 100 busy transistors and 1.7 to 2.3 times at 1,000. That needs a sweep that walks from core to core; with ordinary barriers it is 1.2 to 1.8. On one core the window loses 7 to 21%. The kill line is passed **on the model only**, so the verdict is **build if** `modal/window_team.c` passes on real cores. Cards stay closed for one circuit of 1,000 transistors.

**Three warnings first.**

1. No time in this report was measured by me. My timing job never got the shared lock (over 25 minutes in the queue). Linear costs are counted; everything else comes from the kernel and barrier batch.
2. The nearest thing already tried on real cores, R4's hand-off (`pipe.c`), ran at 0.67x across EPYC L3s although its counts promised a gain.
3. A patent in force reads close to this method: US 10,282,498 (section 6). The owner should read its claims before anything is built.

**Basis.** [C] counted here, [M] modelled here, [S] from a source, [A] argued.

## 1. The lead's toy

Its counts are real. What it hides:

- **It accepts a step on one iterate** (1.95 a step at W = 1); ngspice needs two. Small.
- **It publishes the updated point**, where ngspice publishes the point it linearised at. Hence its 2e-7 V agreement. On real decks the difference is the acceptance tolerance: 0.1 to 1.4 mV.
- **It clips voltages near the rails.** I copied that, and random logic collapsed to 1.7 times fewer rounds: a node between two stacked transistors truly sits at 1.67 V on a 1.2 V supply. With a wide clip the same deck gives 6.0. *No clip near the rails.*

## 2. Counts on real circuits (question 1)

`win.cpp`: VerA's BSIM4, a general sparse LU, and `dctran.c`, `cktterr.c`, `devsup.c` and `niconv.c` rewritten from ngspice 45.2. **At W = 1 it is ngspice**: the same accepted, rejected and iteration counts on all of the cases below (`logic_1k` 417; 5; 1,180. `sram_1k` 142; 3; 346. `sampler_1k` 259; 0; 662). Waveforms agree to 1e-8 V, or 1.5e-6 V on two logic decks.

Grid not known in advance, replay on. Fewer rounds; times the evaluations [C]:

| Case | W = 4 | W = 8 | W = 16 | W = 32 |
|---|---|---|---|---|
| `ring_100` | 3.6; 1.15 | 6.9; 1.28 | 12.4; 1.51 | |
| `logic_100` | 3.4; 1.15 | 6.0; 1.33 | 9.2; 1.76 | 12.6; 2.53 |
| `sram_100` | 3.5; 1.21 | 5.4; 1.58 | 8.0; 2.05 | |
| `sampler_100` | 3.6; 1.10 | 6.3; 1.28 | 9.9; 1.62 | 15.6; 1.95 |
| `ring_1k` | 3.6; 1.15 | 6.9; 1.29 | 12.4; 1.53 | 20.3; 1.74 |
| `logic_1k` | 3.3; 1.22 | 5.2; 1.61 | 7.4; 2.41 | 9.1; 4.12 |
| `sram_1k` | 3.5; 1.18 | 5.7; 1.48 | 8.2; 2.06 | 9.9; 3.19 |
| `sampler_1k` | 3.7; 1.10 | 6.4; 1.30 | 10.2; 1.61 | 16.1; 1.96 |
| **Steps set by truncation** (`tmax` 20 to 40 ps) | | | | |
| `logic_1k_t50` | 2.9; 1.42 | 4.0; 2.18 | 5.5; 3.25 | |
| `sram_1k_t50` | 2.7; 1.61 | 4.0; 2.29 | 4.7; 3.83 | |
| `sampler_1k_t50` | 2.9; 1.38 | 4.4; 1.88 | 7.6; 2.15 | |

- **The benchmark set flatters the idea.** Its print step holds most steps at 10 ps, so the grid is easy to guess. The last three rows are the honest case for a user who leaves the step to the truncation test.
- **Replay combines.** A joining step copies the linear models of the step before it, so idle transistors stay free in every lane.

**How the grid is guessed.** Each lane holds a copy of the step-control state. ngspice's own rule proposes the next lane from the bounds of the present iterates. When a step is accepted its bound is exact; a next lane whose time or order then differs is moved, and starts from interpolation of the window's own trajectory. A step predicted to be rejected is shortened before it reaches the front.

**Closed: keeping the guessed grid** when a step merely passes its own test. It saves few rounds and breaks accuracy: 431 mV of error on `logic_100` where ngspice has 46.

## 3. Answers (question 2)

- **Each step passes ngspice's own test, exactly.** Once step k-1 is published, step k is solved against that published point, so the test is the one ngspice would apply. Two iterations minimum and the `pnjlim` flag are kept. This costs nothing.
- **Not bitwise ngspice, and it cannot be.** A step's iterates start elsewhere. The class is tolerance. The grid follows ngspice's rule from slightly different points: at W = 8 the same grid on 8 of 14 cases, and within a few points on the others.
- **About as accurate** [C, `out/acc.log`]:

| Worst error | `ring_100` | `logic_100` | `sram_100` | `sampler_100` | `tran_chain_100` |
|---|---|---|---|---|---|
| Against the converged solution on the same grid, mV: W = 1; 8 | 2.46; 1.96 | 0.83; 0.73 | 0.16; 0.25 | 0.16; 0.17 | 1.40; 0.78 |
| Against ngspice's fine run, mV: W = 1; 8 | 10.4; 10.5 | 45.9; 45.6 | 66.6; 66.6 | 32.3; 32.3 | not run |

  `ring_1k` at W = 16 moves 1.35 mV from ngspice, over the comparison's 1.2 mV bound. Judge windows by the fine run.
- **Workers: bitwise.** One and two threads gave equal bytes on two cases. **W: not bitwise.** So W must come from the circuit and the plan, never from the number of free cores, and be recorded with the result.

## 4. Critical path (question 3)

`model2.py`, a discrete-event model on the real per-round logs. A lane is evaluated, assembled and factored by one owner core (or 16/W cores).

- **Phased:** barrier, sweep on the lanes' owners, barrier.
- **Walking:** the sweep passes from owner to owner, and a lane starts its next evaluation as soon as its own update is known. The answers are the same as phased.

Inputs: 80.5 ns an evaluation in blocks of eight and 0.92 us a barrier at 16 (both measured on EPYC), 10 ns a cache line moved, 0.25 us a flag, 15 ns a transistor for replay test and assembly [A]. Linear solver: 0.35 ns a pair and 1.2 ns an entry for the factor, 1.0 for the solve, 0.5 for the carry. That gives 3.5 us for factor and solve on `tran_chain_1k` (`solver` measured 3.3) and 7.6 on `tran_post_200` (6.0).

Speedup over 1A + 1B + 1C, each side at its best thread count, phased / walking [M]:

| Case | 1 core | 4 | 8 | 16 | W at 16 |
|---|---|---|---|---|---|
| `ring_100` | 0.91 | 1.10 / 1.45 | 1.43 / 2.15 | 1.78 / **3.13** | 16 |
| `logic_100` | 0.90 | 1.04 / 1.29 | 1.30 / 1.90 | 1.59 / **2.77** | 8 |
| `sram_100` | 0.86 | 1.06 / 1.34 | 1.30 / 1.88 | 1.48 / **2.67** | 8 |
| `sampler_100` | 0.92 | 1.19 / 1.46 | 1.35 / 1.95 | 1.60 / **2.72** | 16 |
| `ring_1k` | 0.90 | 0.96 / 1.14 | 1.07 / 1.41 | 1.25 / **1.82** | 8 |
| `logic_1k` | 0.88 | 1.15 / 1.41 | 1.34 / 1.76 | 1.49 / **2.27** | 8 |
| `sram_1k` | 0.89 | 1.00 / 1.13 | 1.14 / 1.37 | 1.28 / **1.73** | 8 |
| `sampler_1k` | 0.93 | 1.01 / 1.14 | 1.12 / 1.37 | 1.24 / **1.76** | 8 |
| `sram_10k`; `ring_10k` | 0.82; 0.84 | 1.21; 1.12 (walking) | 1.49; 1.32 | 1.96; 1.64 | 16; 8 |
| `logic_1k_t50`; `sram_1k_t50` | 0.86; 0.81 | 1.28; 0.98 | 1.58; 1.09 | 1.86; 1.32 | 8; 4 |
| `tran_chain_100`; `tran_post_200` | 0.87; 0.79 | 1.78; 1.45 | 2.83; 1.83 | 4.17; 2.12 | 16 |

- **Why.** At 100 transistors an iteration is 3 to 9 us of work, and two barriers eat the 16 cores; the window hands each core a whole time step with no meeting inside. At 1,000 the factor is serial inside an iteration, and W factors are not.
- **Fixed W is enough:** cores / 2 is within 10% of the best window in 19 of the 20 rows checked.
- **How it breaks** (`sens.py`, 16 cores, walking). Doubling or halving any cost leaves 1.5 or better on every busy case with the usual grid. The one assumption that hurts: if the plan's factor itself ran 3x faster on 16 cores and the window's did not, `logic_1k` falls to 1.45, `sram_1k` to 1.37, `sram_1k_t50` to 1.05. The 100-transistor cases keep 2.5.

### The sweep is the floor, and it cannot be cut

The lead's argument (the sweep caps the gain) is **right**.

| Way to shorten it | Result |
|---|---|
| Cut it into independent pieces of S steps | **closed** [C]. `sampler_100`, W = 8: 100 rounds whole, 155 with S = 4, 551 with S = 1. W = 16, S = 8: 94 against 63. A window cut in pieces of S does about as well as a window of S |
| Reduce to the few unknowns that carry state | **closed** [C, `rank.py`]. There are no few. Every node has capacitance: one step passes on 523 of 523 directions above 1e-3 on `logic_1k`; seven steps still pass 430, and 324 above 0.1 |
| Parallel scan or cyclic reduction in time | **closed** [C]. It needs dense products: 1.4e8 multiply-adds a merge at 523 unknowns, against about 11,000 for one step of the sparse sweep, so 13,000x. At 49 unknowns, 168x |
| Pipeline two solves through the elimination tree | **closed** [A]. One step's back pass gives the leaves last; the next step's forward pass needs them first |
| Overlap the sweep with the next evaluations | **the one that works**: the walking sweep above |

So the time per accepted step cannot fall below about (iterates a step, 3 to 4) x (one solve, one carry, one hand-off).

## 5. Cards (question 4)

`card.py`: the card evaluates and assembles every lane, sixteen host cores factor, the host sweeps. Card times are round 4's stand-in kernel (38 us up to 4,096 evaluations on an A100, 27 on an H100), not a real BSIM4. ms of the loop [M]:

| Case | Plan, 16 cores | Window, 16 cores | A100; H100 | Sweep overlapped, H100 | Card infinitely fast |
|---|---|---|---|---|---|
| `logic_1k` | 49.6 | 21.8 | 41.0; 34.6 | 19.8 | 14.6 |
| `sram_1k` | 7.9 | 4.6 | 7.8; 6.2 | 3.2 | 2.5 |
| `sampler_1k` | 13.9 | 7.9 | 13.6; 10.7 | 5.9 | 4.9 |
| `ring_1k` | 8.2 | 4.5 | 7.8; 5.8 | 3.4 | 3.0 |
| `sram_10k` | 89.5 | 45.6 | 54.0; 44.0 | 25.9 | 25.8 |

- **An infinitely fast card gives 1.5 to 1.8x over the same window on 16 cores.** The lead's message says 1.4; same conclusion. A card cannot reach 2x at 1,000 transistors.
- An overlapped H100 does pass 2x against 16 cores *without* a window (2.3 to 2.5). That is the window's gain, not the card's.
- **200 transistors:** closed. 3,200 evaluations take 16 us on 16 cores; the card's floor alone is 27.
- **Factoring on the card:** closed. A card thread is 113 times slower than a core, and one thread walks a lane's whole factor.
- **ESpice's real kernel** costs 15 ns an instance in bulk, above the 5 ns of 16 cores, so a window cannot save it.
- Best chance, untested: about 10,000 transistors on an H100 with a straight-line kernel, 1.4 to 1.8x with the sweep overlapped.

## 6. Convergence (question 5)

- **Why it works.** The sweep is exact, so the front step does ordinary Newton and cannot do worse than SPICE. A step's error passes to the next almost unchanged: one step multiplies it by at most 1.04 to 1.5, seven by 1.1 to 2.4 [C]. Theory agrees: conditioning is good when the largest Lyapunov exponent is not positive ([2508.16817](https://arxiv.org/html/2508.16817v4)), and at most T iterations are ever needed for T steps ([2407.19115](https://arxiv.org/html/2407.19115v3)).
- **When it fades.** Iterates a step grow with W: 2.4 to 2.8, 2.8 to 4.3 and 3.0 to 6.0 at W = 1, 8 and 16. The cause is distance ahead: a far step starts from a straight line across an edge it has not seen. Moved lanes (256 on `logic_1k` at W = 8) add to it.
- **Positive feedback, long chains, latches:** no trouble. SRAM writes, StrongARM comparators, rings and a 500-stage chain all converged; no run in `log/` failed a step for non-convergence.
- **Limiting** matters more than in SPICE (3 limited evaluations at W = 1 on `sram_100`, 168 at W = 16). Without it `sampler_1k` takes 94 rounds, not 65.
- **Chord Jacobians: closed.** `sampler_1k` goes from 65 rounds to 752.
- **Start:** line or flat is within 12% either way; the other toy's divergence on a line did not appear. A perfect predictor could save at most the iterates over 2: 1.4 to 2.1x at W = 8.
- **Joining only when the last step is near converged: closed.** A fixed W = 4 needs fewer rounds for about the same evaluations.
- **Rule:** W = half the cores, at most 16. Halve it when evaluations per accepted step pass 1.6 times the two-iteration cost over 16 rounds, double it back below 1.3. The decision reads counts only, so workers do not change it. Not tried.

## 7. Prior art and patents (question 6)

- **The idea is from 1988.** Saleh, White, Newton and Sangiovanni-Vincentelli ([MIT memo 88-481](https://apps.dtic.mil/sti/pdfs/ADA200774.pdf), section 4.4) evaluate and factor the linearised systems of M time points in parallel and leave "M matrix backsolves" serial. Saleh's [1987 thesis](https://www2.eecs.berkeley.edu/Pubs/TechRpts/1987/ERL-87-21.pdf), 7.5, says it too, and names the storage of one matrix a point as the cost. Neither gives a measured parallel speedup. They iterate whole windows inside relaxation; the sliding front with ngspice's rule is what I add, and I found no earlier circuit work with it.
- **DEER** ([2309.12252](https://arxiv.org/pdf/2309.12252)) is the same Newton for recurrent networks, with a parallel scan. Its scan costs n^3 a step and its gain falls from over 500x at n = 1 to 1.3x at n = 64, which agrees with section 4. A 2026 [thesis](https://arxiv.org/pdf/2603.16850) calls sliding windows best practice.

| Patent | Status | What its independent claims require, by page summary |
|---|---|---|
| **[US 10,282,498](https://patents.justia.com/patent/10282498)** (Ansys) | listed active to 2037-06-14 | **Close.** A nonlinear transient of a "physical system" as one block matrix over all time steps (claim 18: block bidiagonal, our matrix), a *master node* that splits the steps into *groups of several steps*, groups sent to at least two *slave nodes* and solved in parallel, and the physical system then built or changed |
| [US 10,984,163](https://patents.justia.com/patent/10984163) (same title as Ansys's 10,380,290) | status not checked | Two overlapping periods, with the overlap's results left out. We have neither |
| [US 8,543,360](https://patents.google.com/patent/US8543360B2/en) | listed expired for fees | Claims not read; the description is parallel within one time point |

  Its priority date is 2015, 27 years after the memo. This design gives a worker single steps, never a group of consecutive steps to solve, and has no master or slave nodes. Whether that is enough is for a lawyer. If it is built, one rule: **never hand consecutive steps to one worker as a group to solve**; deal lanes round-robin, with W at most the core count.

## 8. Architecture (question 7)

**What it becomes.** A lane is a time step. `tran.zig` already steps lanes with their own time, step, order and convergence; here the lanes share one history, and lane k's past is lane k-1.

1. `clock.zig`: the step state becomes a small value, `propose(state)` and `verdict(state, bounds)`, pure, one copy a lane.
2. The loop: fill; evaluate, assemble, factor each lane; sweep; retire from the front; move the lanes whose time changed. W = 1 must be today's loop, byte for byte.
3. The sweep carries two vectors, the updates of node charges and of their currents. They are zero after a published step.
4. **Committed state** lives in the lane and is copied from the step before; it is committed only on retirement. A model whose state feeds back needs re-evaluation when the lane before it changes, so refuse the window for such models at first.
5. **Events and digital blocks.** Source edges are ordinary breakpoints. A watched crossing is located on retired steps only, on their dense output (O-TI untouched); if it acts on the circuit, the lanes behind it are dropped. The window never passes the next scheduled digital event.
6. **Memory a lane:** 33 doubles a transistor plus matrix and factor: about 0.4 MB at 1,000 transistors, 4 MB at 10,000. One lane a core fits L2 at 1,000, not at 10,000.

**Decide now, or 1B and 1C will block it:**

- **1C:** the replay reference belongs to a (transistor, lane) pair, with one operation "copy the reference from another lane". Never a single global reference.
- **1B:** a unit of work must be able to be a whole lane, not only a range of devices; and the runtime needs point-to-point flags beside barriers.
- **Layout:** lanes stored together suit eight lanes on one core. A walking sweep needs each lane contiguous and owned. The time axis therefore uses W one-lane planes, not one W-lane plane. So the existing lane layout does not carry over.

**Verdict: build if**, after 1A, 1B and 1C, for transients from about 100 transistors, mostly awake, on 8 or more cores. `modal/window_team.c` decides (command and kill line in its head): under 1.5x the plan at 16 threads on fewer than two of eight cases closes it. None of the 13 cases needs it to pass 3x.

## 9. Not settled

- **Every time.** `win_bench.cpp` (`./win <case> W=1 bench=1`, under the lock) measures the linear costs; write its lines to `out/bench.log` and `model2.py` uses them.
- The walking sweep on real cores, where lanes cross L3s.
- The window inside the core, and models other than BSIM4.
- Claims were read through page summaries.

**Files:** `win.cpp` (`b.sh` builds `win2`), `win3.cpp` (cut sweep), `gen.py`, `gen2.py`, `acc.py`, `rank.py`, `model2.py`, `sens.py`, `card.py`, `log/`, `out/`, `modal/window_team.c`.
