# Round 5, `timeloop`: fewer iterations, fewer steps, more steps at once

**Short answer.** The time loop evaluates devices that did not move. At any Newton iterate of the 10,000-transistor chain, 99.5% of the transistors sit within 1 uV of the point they were last evaluated at. Keeping their last linear model ("replay") leaves ngspice's grid, rejections and iteration counts unchanged on every case and moves no waveform of the seven by more than 5e-13 V. It removes 71% (`tran_chain_100`) to 99.5% (`tran_chain_10k`) of transient evaluations and 96% of a 1,024-point sweep's. Two more ideas survive: a torn-rail start (the mesh operating point in 2 iterations, not 26) and a bitwise form of forward pipelining (1.64x to 1.93x fewer sequential rounds). Everything else in the task died.

**How it was measured.** A private copy of ngspice 45.2 (round 4's tree, C BSIM4, KLU, no OpenMP) with experiment hooks: `exp/ng.patch`, binary `exp/bin/ngspice-tl`. The core takes ngspice's points and iterations exactly (`research/vs-ngspice`), so ngspice's log is the core's. With the hooks off, `tran_chain_100`'s output is byte-identical to stock. Decks come from `compare.py`, watching every node (the first 400 on large decks). All counts below are measured here unless marked.

## 1. Candidates

| # | Candidate; source | Class | Moves | Effect | Verdict |
|---|---|---|---|---|---|
| R1 | **First-order replay** of devices that moved at most `vntol` since their last evaluation; SPICE bypass, round 3's P1 with a tolerance key | tolerance, bound measured | 5 transients, 2 sweeps | evaluations 3.5x to 218x fewer (section 2.1) | **build**, after the owner reads the patent note |
| R2 | **Torn-rail start** for meshed operating points: P4 on the graph with resistive nets contracted | start only; acceptance unchanged | `op_mesh_1k` | 26 iterations to 2 (core today: 50) | **build** |
| R3 | **Memo in P4**: a component whose class and boundary values are bit-equal to a solved one copies its result | bitwise | 3 chain operating points | 3 distinct stages of 50 | **build** |
| R4 | **Forward pipelining, bitwise or discard**; WavePipe (Dong, Texas A&M dissertation 2009) restricted to the case that is exact | bitwise | 5 transients | rounds 589 to 360, 476 to 247 | **build if** `modal/pipe.c` passes on real cores |
| R5 | Partial refactor: replay only columns below a changed stamp | bitwise | transients | 10 to 14% of columns redone, 42% at 100 transistors | **build if** the factor still shows after `solver`'s thin kernel |
| R6 | Coarse scout sweep, then warm segments | tolerance | 2 sweeps | 16 scout points cost about 1,200 evaluations with R1 | **build** with W0's segments |
| C1 | Parallel truncation-error trials at several step sizes | exact | none | 0 rejections in 5 of 5 cases | closed |
| C2 | WavePipe backward pipelining | approximate grid | none | it buys a larger next step; 182 of 231 steps already sit at `tmax` | closed |
| C3 | Parareal | approximate | none | converges in 1 to 2 sweeps, bound 1.29x on 16 cores (section 3) | closed |
| C4 | PFASST, ParaExp | approximate | none | not run. Same coarse-cost limit; ParaExp needs linear windows (argued) | closed |
| C5 | Quadratic predictor | tolerance | transients | chain 589 to 526 iterations; post-layout 476 to **483** | closed: 1.43 mV from the reference, over the 1.2 mV bound |
| C6 | Accept on the first iterate | mode | none | the first update is within tolerance on 17 of 231 steps | closed |
| C7 | Skip the verifying iterate on a curvature estimate | approximate | post-layout | second update 0.018 of tolerance (median) post-layout, 1.14 on chains | closed: R1 and R4 take the cost; US 9,002,692 is close |
| C8 | Chord, Broyden, Anderson, ASPIN, RASPEN, inexact Newton | mode | none | 2.06 to 2.55 iterations a step, and the rule's floor is 2: at most 3 to 21% | closed |
| C9 | Static condensation of the linear RC | bitwise per step | `tran_post_*` | linear-first ordering plus R5 already leaves 1.4% of columns a normal iterate; what remains is the solve | closed as a separate item |
| C10 | TICER, PRIMA, exponential integrators | approximate | none | nothing left to save here once R5 or `solver`'s kernel lands; the grid is ngspice's | closed on these cases |
| C11 | Multirate, waveform relaxation, event-driven partitions | approximate | transients | R1 takes the evaluations; what stays is 3 ns a quiet device | closed for these cases |
| C12 | ngspice's own `bypass=1` | approximate | transients | skips 24 to 35% of evaluations, adds up to 8 iterations, moves waveforms 1.6 to 3.3 mV | closed |

## 2. What to build

### 2.1 R1: first-order replay

**Why the registered bypass lost and this does not.** P1 compared bits and skipped 0.06 to 4.7% on BSIM4. The bits move because each solve returns a few units of rounding noise. Evaluations left, by threshold on the terminal move since the last evaluation:

| Case (all) | 1e-15 V | 1e-14 | 1e-12 | 1e-9 | **1e-6** | 1e-4 |
|---|---|---|---|---|---|---|
| `tran_chain_100` (58,800) | 43,009 | 32,293 | 28,438 | 22,732 | **17,040** | 11,294 |
| `tran_chain_1k` (588,000) | 195,781 | 33,194 | 29,338 | 23,632 | **17,940** | 12,194 |
| `tran_chain_10k` (5,880,000) | | | | | **26,940** | 21,194 |
| `tran_post_200` (95,000) | 64,083 | 23,069 | 10,120 | 7,830 | **5,483** | 4,067 |
| `tran_post_2k` (950,000) | 604,328 | 141,428 | 11,920 | 9,630 | **7,283** | 5,867 |
| `dc_sweep_1024` (214,000 with its start) | 13,972 | 13,569 | 11,894 | 9,540 | **7,611** | 6,616 |
| `dc_sweep_64` (22,500 with its start) | | | | 4,618 | **4,352** | 4,215 |

**Error at 1e-6 V.** Same grid and iteration counts in all seven. The worst waveform difference is 4.6e-13 V (`dc_sweep_64`), and the worst against tolerance is 2e-7. Auditing each replay against a full evaluation (`TL_AUDIT`) on three cases gives a worst current remainder of 2.3e-4 of ngspice's own current tolerance, and a worst charge remainder of 4.6e-12 V equivalent. (The audit refreshes conductances where a real replay keeps them, so read it as an order of magnitude.) The remainder grows about as the square of the threshold: 0.026 of tolerance at 1e-5, 1.1 at 1e-4, 131 at 1e-3. So `vntol` is a safe default and needs no new accuracy number; 1e-4 and above is not.

The error does not accumulate. The reference is the last evaluated point, not the last replayed one, and charge is replayed as `q_ref + C dv`, so a node's charge error stays bounded.

**Other circuits, 1e-6 V.** Iteration and step counts were unchanged in all nine.

| Circuit | Evaluations left | Worst difference |
|---|---|---|
| Inverter chain, 1k (round 4 deck) | 15% | 1.6e-13 V |
| Random logic, 1k | 50% | 4.6e-13 V |
| Random logic with parasitics | 73% | 2.9e-12 V |
| Ring oscillators, 1k | 32% | 2.0e-13 V |
| SRAM, 1k | 53% | 4.4e-13 V |
| `tran_chain_100`, `reltol` 1e-5, `trtol` 1 (146 rejections) | 25% | 1.6e-8 V, interpolated between grids |
| `tran_chain_100`, `tmax` 100 ps (1 rejection) | 28% | 1.4e-13 V |
| `tran_post_200`, Gear | 5.8% | 2.4e-13 V |
| Analog: 50 inverting amplifiers, 20 mV pulse | 6.9% | 1.3e-12 V |

The 13 cases are quiet. Busy logic gains 1.4x to 2x, not 100x.

**Algorithm.**

1. Per batch, `device/assembly/stage.zig` gains `x_ref` (unknowns by elements), `f_ref`, `q_ref` and one `valid` flag per element. The staged `g` and `c` cells already hold the conductances of the last evaluation.
2. In `linearize`, after the gather, compute per element, in lanes, `m = max |x - x_ref|` over the unknowns it reads.
3. If `m <= vntol` (`abstol` for a current unknown): write `f = f_ref + g (x - x_ref)` and `q = q_ref + c (x - x_ref)` into the `f` and `q` cells, and set the limiter's previous point to `x`. Leave `g` and `c` alone.
4. Else append the element to a pending list. Evaluate the list in full lane groups, then store its references. A limited element is not made a reference.
5. The decision is per element, so bytes do not depend on workers. Selection replaces `bypass.changed` in `solver/nonlinear/bypass.zig`; `assembly/bypass.zig` keeps the ranges.
6. `acceptStep` commits state only for elements evaluated in the step. The accepted point is the last linearised point, so accepting costs no evaluation; this covers W0's first item too.

**Cost** (`exp/replay_bench.c`, one thread): 2.3 to 3.2 ns a device up to 2,000 devices, 17 ns at 10,000 (out of L2), against about 780 ns for an evaluation.

**Oracle.** Equal step, rejection and iteration counts against threshold 0 on every fixture, and waveforms within 1e-9 V. Debug builds audit a sample of replays.
**Admission.** Models that read no iteration index, time or random input.
**Kill line.** Below 1.3x fewer evaluations on `pre_logic_bsim4_1k` through VerA, or any step count that differs.

**What could be wrong.** The core's BSIM4 has a committed state plane that is part of today's key, and ngspice's C model has none. If `evaluate` reads that state, a quiet device whose state changed must be evaluated. Check this first. Circuits with a real fold (a latch at its trip point) were not tested beyond the SRAM deck.

**Patent flag: US 10,002,217** (ProPlus, now Primarius; listed active, adjusted expiry 2037-03-19). As summarised from Google Patents, its independent claims recite: a per-node voltage tolerance; a per-device bypass decision; and preloading bypassed devices' conductance or capacitance into a *bypass aggregation matrix* that is added to the subcircuit's matrix at each time step. Per-device bypass itself is older (SPICE). The design above keeps no such matrix, and one must not be added as an optimisation. I am not a lawyer; the owner should read the claims.

### 2.2 R2 and R3: starts for operating points

| Mesh (24 x 24 stages) | Worst rail drop | ngspice's start | Torn-rail start |
|---|---|---|---|
| `op_mesh_1k` as benched | 7e-7 mV | 26 | **2** |
| input 0.55 V, rails 0.5 ohm | 0.015 mV | 35 | 2 |
| input 0.55 V, rails 20 ohm | 0.6 mV | 55 | 2 |
| input 0.5 V, rails 100 ohm | 0.9 mV | 258, gmin stepping | 2 |
| input 0.55 V, rails 100 ohm | 2.8 mV | 62 | 3 |

Every answer is within 0.15 of ngspice's acceptance (1.8e-10 on the benched case).

**R2.** In `operating_point/waves.zig`, before building the wave graph:

1. Union-find over resistors whose ends lie in linear-only nets (`core/classes.zig`), giving contracted nodes.
2. A contracted node holding one source value is fixed at it. One holding two different source values is not contracted.
3. Run P4 on the contracted graph, then copy each value to its members.
4. Run ordinary Newton. If its first update exceeds 0.3 V anywhere, fall back to the ladder.

The parity branch excludes P4 from meshes; this lifts the exclusion. *Kill line:* more than 5 Newton iterations on `op_mesh_1k`. *Risk:* a rail that drops tens of millivolts, or a regulator output that is not an ideal source. Neither was tested.

I built the start by solving one 24-stage row on ideal rails, not by running P4 in the core. The count tests the idea, not that code.

**R3.** In a chain operating point the stage inputs take 3 distinct values of 50, bit for bit. On the mesh, 1,152 devices take 1,018 states at 1e-12 V but only 18 at 1e-9 V, so the memo works there only on the torn graph, where rows are exactly alike. Key: component class, boundary values and the start guess, all by bits; the copy carries staged outputs too. *Oracle:* bitwise against no memo. *Kill line:* under 50% hits on `op_chain_1k`.

From exact logic levels, all three chains converge in 2 global iterations.

### 2.3 R4: forward pipelining, bitwise or discard

ngspice publishes the point its last iterate was *linearised at*. So while iterate `j >= 2` of step `n` verifies point `y`, the next step's first iterate can start at the extrapolation of `y`. If `j` converges, that work is bitwise what the serial loop would do. If not, it is discarded. Only its right-hand side needs `q(y)`, which comes from `j`'s evaluation, not its solve.

| From the logs | Chains | Post-layout |
|---|---|---|
| Steps; iterations | 231; 589 | 231; 476 |
| Steps taking 2 iterations; 3 | 104; 127 | 217; 14 |
| Next step size known before the truncation test | 229 of 230 | 229 of 230 |
| Speculations discarded | 127 of 358 | 14 of 245 |
| Sequential rounds | 360 (**1.64x** fewer) | 247 (**1.93x** fewer) |

Because the step size is known in advance, the truncation test, commit and output of step `n` can overlap step `n+1`; a wrong guess discards one iterate.

- **Prototype.** `modal/pipe.c` (inverter chain, RC wires, two threads) is bitwise equal to its serial loop at 50 and 1,100 unknowns, with 346 and 476 discards exercised. This host cannot time it: both vCPUs share one core.
- **Layout.** Two copies of the planes, staging cells and numeric factor, swapped on success. `clock.zig` gains `guess()`.
- **With R1.** A pipelined first iterate must test against references that exclude the verifying iterate's, on one worker too, so the result does not depend on workers. That costs 156 more evaluations on `tran_chain_100`, 225 on `tran_post_200` and 10,056 on `tran_chain_10k`.
- **Kill line.** Below 0.8 of (iterations / rounds) on two real cores, or any differing bit.
- **Command.** `gcc -O3 -march=native -pthread -o pipe pipe.c -lm && ./pipe 100 10 6000 20 0 1 && ./pipe 50 0 8000 20 0 1`, then once more with CPUs `0 16`.

**Patents.** Three searches found no patent on WavePipe or on computing adjacent time points speculatively; that is not proof of absence. The dissertation text I could read (its first half) mentions none. Nearby:

- US 10,380,290 (Ansys, issued 2019) claims parallel time *segments* with discarded overlap. R4 does not do that.
- US 8,543,360 (Omniz) is listed as expired for fees. Its description is parallel within a time point; I could not read its claims.
- US 10,984,163, with the same title as the Ansys patent, could not be read.

### 2.4 R5 and R6

**R5.** With a shallow ordering (independent sets of degree at most 2, linear-only unknowns first), a normal iterate redoes 1.4% of columns on `tran_post_200`, 0.2% on `tran_post_2k`, 0.7% on `tran_chain_10k` and 35% on `tran_chain_100`. The step weight changes on 57 iterates, and those redo everything. The shallow ordering triples the pairs (2,178 to 6,490 on `tran_post_200`), but depth falls from 546 to 12. `solver`'s log already shows 6 us for a whole thin factor and solve on `tran_post_200`, so R5 matters mainly at 10,000 unknowns and up.

**R6 and the smallest number of evaluations a point.** ngspice needs 2.1 per transistor per point on `dc_sweep_1024` and the core's cold lanes 9.1. With R1 it is **0.07**. Verification is idle work there: the second update's median is 1.5e-6 of tolerance. With so few evaluations, cold segment starts would dominate (32 starts at 900 evaluations against 7,611 in all). So run a serial scout of 16 points (1,208 evaluations, 92 iterations, 54 of them at the one switching point), then one warm segment per worker from its scout point.

## 3. The deaths worth knowing

- **Parareal converges fast and still loses.** On a 30-stage chain with 16 windows, every window end is within 1.2 mV after 1 or 2 sweeps (`exp/parareal.py`). But the coarse solver's large steps take 174 to 274 Newton iterations against the fine solver's 550. The best bound is 1.29x on 16 cores; R4's is 1.64x or more on 2, bitwise.
- **ngspice already predicts.** Its device code extrapolates linearly from two points, so round 3's gain over "no predictor" does not apply. Switching the predictor off costs 682 iterations instead of 589, and 639 instead of 476.
- **"Tolerance class" is wider than it looks.** Changing only the predictor moves waveforms by 1.4 mV, more than the comparison's bound. R1 is safe because it leaves Newton's path alone.

## 4. Effect on all 13 cases

Model: `fidelity/amdahl.py`'s plan (W0 to W11) applied to the 1-worker regions measured on the 32-core host, then the counts above (`exp/est.py`). Milliseconds, with the ratio to stock ngspice at 16 threads in brackets. These are estimates.

| Case | ngspice 16t | Plan + W11 | + R1, R2, R3, R6 | + state settled for evaluated devices only | + R4 at 80% |
|---|---|---|---|---|---|
| `op_chain_100` | 2.12 | 0.60 (3.5) | 0.39 (5.4) | | |
| `op_chain_1k` | 33.6 | 5.44 (6.2) | 3.25 (10) | | |
| `op_chain_10k` | 998 | 52.6 (19) | 30.1 (33) | | |
| `tran_chain_100` | 28.7 | 11.7 (2.4) | 11.3 (2.5) | 11.3 (2.5) | 10.3 (2.8) |
| `tran_chain_1k` | 247 | 91.7 (2.7) | 79.7 (3.1) | 37.2 (6.6) | 32.6 (7.6) |
| `tran_chain_10k` | 4,012 | 978 (4.1) | 812 (4.9) | 273 (15) | 226 (18) |
| `tran_post_200` | 93.6 | 44.8 (2.1) | 42.2 (2.2) | 34.9 (2.7) | 28.9 (3.2) |
| `tran_post_2k` | 1,562 | 265 (5.9) | 240 (6.5) | 128 (12) | 100 (16) |
| `dc_sweep_64` | 11.2 | 2.52 (4.5) | 2.06 (5.4) | | |
| `dc_sweep_1024` | 103 | 30.8 (3.3) | 20.2 (5.1) | | |
| `ac_cs_1001` | 2.27 | 0.17 (13) | unchanged | | |
| `ac_amp_100` | 24.2 | 5.39 (4.5) | unchanged | | |
| `op_mesh_1k` | 173 | 19.8 (8.8) | 8.3 (21) | | |

These plan ratios differ from `multicore/REPORT.md` section 8 because they start from that host's own regions rather than carried-over ratios.

**What the table says.**

1. **R1 makes the transients nearly independent of W11.** Without VerA's cheaper evaluation, column 4 changes by 0 to 17%, and `op_chain_100` stays at 5.0.
2. **R2 alone lifts the mesh over 3x with today's factor.** Three iterations at today's rates and the 17 ms symbolic step come to about 47 ms, or 3.7x (counted).
3. **After R1 the wall is time no region claims.** On that host it is 5.7 ms of `tran_chain_100` and 577 ms of `tran_chain_10k`, about 245 ns a device per accepted step. The one per-device pass I found outside a probe region in the loop is `events/state.zig`'s `settle`, called by `acceptStep` (argued, not profiled). `tran_chain_100` misses 3x only because of it: a vectorised or skipped `settle` puts it near 6 ms (4.7).
4. **`tran_post_200` needs R4 or a faster rest.** Its step control, commit and output take 12.8 ms for 231 steps of 1,094 unknowns, 55 us a step. That looks far too slow for a few vector passes.

## 5. Not settled

- R1 in the core itself: every count is from ngspice's C BSIM4. The committed-state question is open. `r5/small` is building a "sleeping device" prototype on VerA's BSIM4, which should give an independent check and wall times.
- R4's speed on real cores (`modal/pipe.c`). The toy takes 3.4 to 3.9 iterations a step, so its own rounds ratio is only about 1.35 to 1.4.
- The estimate assumes about 30 pending devices split 4 ways, a sub-microsecond fork and join, and the plan's other fixes as stated. None is measured.
- R2 on rails with real voltage drop, and through the core's own P4.
- Patent claims were read through page summaries, not in full.

## Files (`exp/`)

- `ng.patch`, `bin/ngspice-tl`: the hooks (`TL_DELTA`, `TL_AUDIT`, `TL_PRED`, `TL_X0`, `TL_IT`, `TL_MASK`).
- `decks.py`, `run.sh`, `cmpw.py`, `steps.py`: decks, runs, waveform differences, iteration histograms. `out/*.it` and `out/*.log` hold the raw logs; waveforms and masks were deleted and rerun in seconds.
- `spec.py` (R4 counts), `partial.py` (R5), `mesh0.py`, `mesh1.py` (R2), `parareal.py` (C3), `replay_bench.c`, `est.py`, `split.py`.

**Sources opened.** [Dong's dissertation](https://oaktrust.library.tamu.edu/bitstream/1969.1/ETD-TAMU-2009-08-7021/3/DONG-DISSERTATION.pdf) (first half: 2.26x on 4 threads over serial backward Euler); [US 10,002,217](https://patents.google.com/patent/US10002217); [US 9,002,692](https://patents.justia.com/patent/9002692) (Synopsys: runs Newton only where a linearity value says so; in-force status not shown); [US 10,380,290](https://patents.justia.com/patent/10380290); [US 8,543,360](https://patents.google.com/patent/US8543360B2/en); [US 2008/0208553](https://patents.justia.com/patent/20080208553). Source code: ngspice 45.2 `niiter.c`, `dctran.c`, `dctrcurv.c`, `b4ld.c`.
