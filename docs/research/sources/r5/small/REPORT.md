# Round 5, `small`: is 3x possible on 100 to 200 transistors?

**Yes, for all five cases, but only under stated conditions.** I built a prototype of the two small transients: VerA's BSIM4, ngspice's accepted time points, ngspice's Newton rules. It takes exactly ngspice's 589 and 476 iterations and lands within 1.3e-10 V and 7.8e-12 V of ngspice's waveforms. On **one worker** its time loops take 13.4 to 15.5 ms (`tran_chain_100`; the core today: 76) and 6.5 to 8.5 ms (`tran_post_200`; today: 149).

What must be true, in order of weight:

1. **Transistors that did not move are not evaluated** (`timeloop`'s R1, confirmed here on our own model). This alone carries `tran_post_200` and both sweeps past 3x on one worker.
2. **The work around the model falls about 20x**, from 18 and 91 us an iteration to about 1 and 4 to 6. That needs 45 stamped values a transistor instead of 142, sources eliminated, and no copied planes.
3. **`tran_chain_100` also needs 2 to 8 workers meeting in 2 us or less.** One worker gives about 2x. With today's 21.5 us fork and join, no worker count beats one.
4. **`op_chain_100` needs a memo of solved stages and a symbolic step near 0.1 ms** (0.6 today). The second number is an estimate.

A better SIMD kernel is not on the list: after rule 1 the transistors left sit in different regions, and widths 4 and 8 are no faster than width 1.

**Basis.** "Here" is the shared 2-vCPU host. "Quiet" times take the minimum over repetitions of every iteration, under the lock. Ratios use the 32-core host's ngspice at 16 threads (`multicore`, run 2). One evaluation costs the core about the same on both hosts (784 and 795 ns).

## 1. Where the time goes today, and the floor

Core today, one worker, parity branch, medians of 5 runs here, ms:

| Case | Serial ngspice | Core | evaluate | symbolic | assemble | factor + solve | converge | steps, commit, output | not in a region |
|---|---|---|---|---|---|---|---|---|---|
| `op_chain_100` | 2.24 | 2.40 | 1.42 | 0.60 | 0.04 | 0.06 | 0.01 | 0.02 | 0.22 |
| `tran_chain_100` | 41.5 | 76.0 | 64.5 | 0.60 | 5.0 | 1.1 | 2.3 | 0.85 | 1.5 |
| `tran_post_200` | 124 | 149 | 104 | 1.7 | 13.5 | 13.2 | 4.2 | 9.6 | 2.7 |
| `dc_sweep_64` | 14.7 | 28.8 | 24.5 | 0.59 | 1.4 | 0.57 | 0.89 | 0.01 | 0.64 |
| `dc_sweep_1024` | 135 | 273 | 239 | 0.84 | 13.2 | 5.2 | 8.3 | 0.39 | 4.7 |

A program-counter sampler (`sampler.c`) found two costs hidden inside these regions:

- **The shift after limiting** (`library.shift`) is 17% of samples in the operating point and 5% in the transients. It rewrites every `f` from every `g`, although limiting almost never moves a point.
- **The symbolic step is not ordering.** Sorting and mapping 142 entries a transistor takes nearly all of it; minimum degree took about 20 of 4,613 samples.

The prototype (`engine.c`), one worker, quiet, ms:

| | evaluate | assemble | solve + test | step passes | total |
|---|---|---|---|---|---|
| `tran_chain_100`, all evaluated, width 1 | 41.6 | 0.14 | 0.19 | 0.15 | 42.0 |
| same, width 4 with odd regions run alone | 28.5 | 0.14 | 0.19 | 0.27 | 29.1 |
| **with replay, width 1** | **12.9** | 0.14 | 0.19 | 0.18 | **13.4** |
| `tran_post_200`, all evaluated, width 1 | 68.3 | 0.28 | 0.56 | 0.81 | 69.9 |
| **with replay, widths 1 to 8** | **4.7 to 6.2** | 0.28 to 0.42 | 0.55 to 0.68 | 1.0 to 1.5 | **6.5 to 8.5** |

- **Step passes** hold the predictor, charge history (a ring of planes, so commit copies nothing), ngspice's truncation test on every charge site and wire capacitor, and the waveform archive. That is 0.6 to 1.4 us a step on the chain and 3.5 to 6.5 on the RC chain; the core's step control, commit, output and unclaimed time take about 10 and 53.
- **Not in the prototype:** step-size selection (the grid is ngspice's), limiting, events, probes and generality. Expect a real core to be slower around the model.

**Floor by workers** (`floor.py`): the measured count of moving transistors per iteration, 0.74 us each, plus the measured serial rest. Time in ms, with the ratio to ngspice at 16 threads:

| | Meeting cost | 1 worker | 2 | 4 | 8 | 16 |
|---|---|---|---|---|---|---|
| `tran_chain_100`, all evaluated | 1 us | 44.7 (0.6) | 23.5 (1.2) | 12.6 (2.3) | 7.4 (3.9) | 4.7 (6.1) |
| `tran_chain_100`, replay | 1 us | 13.6 (2.1) | 8.0 (3.6) | 4.9 (5.8) | 3.4 (8.5) | 2.6 (10.9) |
| | 2 us | 13.6 | 8.5 (3.4) | 5.5 (5.3) | 3.9 (7.3) | 3.2 (9.0) |
| | 21.5 us (today) | 13.6 | 19.3 (1.5) | 16.3 (1.8) | 14.7 (1.9) | 14.0 (2.1) |
| `tran_post_200`, replay | 1 us | 6.8 (13.8) | 5.3 | 4.4 | 4.0 | 3.7 (25) |

The model ignores cross-core data cost and clock drop. The team shape needs the Modal run.

## 2. Independent check of `timeloop`'s R1

The same idea, reached separately, on another model (VerA's BSIM4) and engine. Threshold 1e-6 V (`vntol`):

| | `tran_chain_100`: here; timeloop | `tran_post_200`: here; timeloop |
|---|---|---|
| Transient evaluations left | 16,904 of 58,900; 17,040 | 5,274 of 95,200; 5,483 |
| Iterations | 589; 589 | 476; 476 |
| Worst waveform change | 3.9e-13 V; 3.9e-13 V | 2.1e-13 V; 2.2e-13 V |
| Worst over acceptance | 2.0e-7; 2.0e-7 | 1.2e-7; 1.2e-7 |
| Change at 1e-4 V | 2.2e-8 V; 2.2e-8 V | 3.8e-9 V; 3.6e-9 V |

The timeloop column is my rerun of its binary. **Confirmed**, with four additions:

1. **Its written algorithm lacks a condition its code has.** The ngspice hook also refuses replay when the sign of Vds changed. The report's steps 2 and 3 do not say so. Charges kink at Vds = 0, where every resting transistor sits. Without the rule my error at 1e-6 V was 5.2e-8 V (0.017 of acceptance), and it fell only in step with the threshold rather than its square. With it, 3.9e-13 V. The rule costs 1.2% more evaluations. The core cannot know a model's kinks, so VerA must declare them.
2. **The committed-state question is answered: it does not matter for BSIM4.** The five path latches enter as `pq + c (A(x) - pb)` with `c` a constant of the card, so commits cancel. Tested on both cards (`kern/latch.zig`): 200 random commits against none, 4,000 points. Currents, conductances and capacitances are identical; charges differ by at most 4e-31 C. So the evaluation per accepted step (28% of today's) can go entirely, quiet or not. VerA should drop such latches itself. A model whose latch coefficient depends on bias still needs the commit.
3. **Cost of the test and replay:** 8 to 11 ns a transistor up to 2,000 transistors, 18 ns at 10,000, including the charge currents. Timeloop's bench gives 2.3 to 3.2 and 17 for a smaller kernel.
4. **The truncation estimate is untouched** where anything moves. The step limit changed by over 0.1% on one step, the 18th, where it is a million times larger than the step.

Results are bitwise equal at widths 1, 4 and 8, and with 1 and 2 workers.

**How far it carries.** Share of transistors with a terminal moving over 1 uV between accepted points (`activity.py`, round 4's 1k decks): chain 16%, rings 35%, logic 67%, SRAM 72%. Our 13 cases are unusually quiet. A busy 100-transistor circuit is the "all evaluated" row above, and needs 8 workers.

**Patent flag, as timeloop's:** US 10,002,217 (Primarius, listed active to 2037-03-19). By a page summary, all four independent claims recite preloading a skipped device's conductance or capacitance into an aggregation matrix. The design must keep none. The owner should read the claims.

## 3. Candidates

| # | Candidate; field it comes from | Class | Moves | Effect | Verdict |
|---|---|---|---|---|---|
| S1 | **Sleeping transistors** (game physics' sleeping bodies) = R1 | tolerance | transients, sweeps | section 2 | **build**, with the kink rule |
| S2 | **Root staging**: stamp a collapsed transistor's 4 terminals, not its 18 unknowns (ML's operator fusion) | rounding (sums in another order) | all | 142 to 45 outputs; assemble 5.0 to 0.14 ms and 13.5 to 0.3 with S3 (measured in the prototype) | **build** |
| S3 | **Source elimination**: known node voltages leave the matrix | rounding | all chains and logic | 6 stamped values a transistor remain; its branch currents must still be tested | **build** with S2 |
| S4 | **Stage memo** in P4 (hash-consing; database result caches) | start only | `op_chain_*` | pass evaluations 300 to 20 | **build** |
| S5 | **Fixed costs**: skip the shift when nothing moved, no state commit, symbolic on S2's pattern | bitwise; last part rounding | `op_*`, small cases | about 0.5 ms of `op_chain_100` (estimated) | **build** |
| S6 | **Lockstep team** (deterministic lockstep in network games): every worker solves the small system itself | bitwise | `tran_chain_100` | one meeting an iteration, not two | **build if** `modal/small_team.c` passes |
| S7 | **Ladder condensation** (robotics' articulated-body O(n) recursion): wire interiors eliminated once a step, 8 equal ladders a vector | rounding | `tran_post_*` | solve + test 1.2 us an iteration; `solver`'s lane tape 6.0 | **build if** the tape still shows after S1; about 2 ms of `tran_post_200` |
| D1 | Generated straight-line factor and solve (compiled database engines, CVXGEN) | bitwise | small cases | section 5 | **closed** |
| D2 | SIMD across transistors in the small transients (vectorised databases) | bitwise | small transients | 1.4x with all evaluated; none after S1 | **closed there**; keep it for operating points and large circuits |
| D3 | Eight-wide groups that mix regions | bitwise | chains | 16.5 ms against 13.2 with odd regions run alone | **closed** |
| D4 | Predict from one stimulus period ago (video motion compensation) | tolerance | transients | iterations 589 to **626**, 476 to **491** | **closed** |
| D5 | Quadratic predictor (signal processing) | tolerance | transients | 589 to 519, 476 to 479; moves waveforms 1.4 mV | **closed**, agrees with timeloop |
| D6 | Accept the first iterate | mode | transients | already within tolerance on 17 and 19 of 231 steps | **closed** |
| D7 | Many small steps, one iteration each (game physics' sub-stepping) | approximate | transients | 2.2x error on logic (round 3) | **closed**, no new evidence |
| D8 | Conflict colouring for stamps (constraint graph colouring) | rounding | small cases | assembly is 0.24 us an iteration | **closed** |
| D9 | Asynchronous Newton (machine learning's Hogwild) | approximate | transients | breaks 1 worker = N workers | **closed**, argued |
| D10 | Topology cache on disk (compiler caches) | bitwise | `op_chain_100` | would save about 0.1 ms after S5, less the file's own cost | **closed**, argued |
| D11 | Warm process, faults taken early (trading systems) | bitwise | `op_chain_100` | a first run costs about 0.35 ms more than a repeat | **closed** for the comparison, which starts processes; good for an embedded library |
| D12 | Linear predictor along a sweep | tolerance | sweeps | evaluations 0.047 to 0.059 a point; error 0.95 of acceptance | **closed** |

## 4. What to build

### S2 and S3: root staging and source elimination

**Algorithm.**

1. `src/vera/tables.zig`: per card, after `collapse`, list outputs per *root*: 4 currents, 16 conductances, 5 charges, 20 charge partials for BSIM4. The library entry adds the rows of one root before it stores (`kern/lib.zig` shows it). Keep today's list for cards that do not collapse.
2. `technique/charge_flux_mna.zig` and `core/pattern.zig`: build the pattern and pull maps from root outputs.
3. At the symbolic step, mark nodes tied to ground through ideal sources. Drop their rows and columns, and read their voltage from the source table. A transistor on a rail then stamps two currents and four conductances.
4. **Keep testing the source currents.** ngspice tests branch rows too. Without that test my loop took 571 iterations, not 589. The current is a sum over the rail's transistors plus its first-order change.
5. On the first iterate of a step the device sees the *predicted* source voltage and the linear step carries the rest, as an MNA source row does.
6. Publish the point the last iterate was linearised at (ngspice's `CKTrhsOld`). Publishing the final solve moved waveforms by 87 uV.

**Oracle:** ngspice's points, rejections and iterations exactly; waveforms within 1e-9 V.
**Admission:** always for collapsed cards. Elimination only for grounded sources, or trees of them.
**Kill line:** assembly over 1 us an iteration on `tran_chain_100`, or any count that differs.
**Could be wrong:** current-controlled elements and output columns read source rows. Floating sources were not tried.

### S4: a memo of solved stages in P4

Timeloop's R3 copies a component whose boundary is bit-equal to a solved one. This version uses the memo only as a **start**, so it need not be exact.

1. `operating_point/waves.zig`: key each component by its device cards, its local wiring and its boundary voltages.
2. Same class, all boundaries within `vntol` of a solved one: copy its solution, no evaluation.
3. Same wiring otherwise: start Newton from the solved component with the nearest boundary.
4. Ordinary Newton then accepts or refuses, as today.

Measured on VerA's BSIM4, chain of 50 stages (`op.c`, `memo.c`):

| | Pass evaluations | Pass, ms | Pass + Newton, ms |
|---|---|---|---|
| P4 today's way, input 0 V | 300 | 0.20 | 0.31 |
| Memo, input 0 V / 0.55 V | 20 / 32 | 0.015 / 0.024 | 0.13 / 0.16 |
| Memo, 10,000 transistors | 20 | 0.042 | 18 (34.6 without) |
| Every stage a different size (up to 20% width, 40 mV threshold) | 116 to 126 (300 to 306 cold) | | |

All reached the answer in 2 Newton iterations. The Newton part is one wide batch, so workers now help the operating point, which they could not before.

**Oracle:** the present acceptance test. **Kill line:** under 2x fewer pass evaluations on `op_chain_1k`, or one more Newton iteration on any fixture. **Could be wrong:** at DC a gate draws nothing, so load does not enter the key; with gate leakage it must.

### S5: the fixed costs of `op_chain_100`

| ms here | Today | After | Basis |
|---|---|---|---|
| evaluate | 1.42 | 0.13 | measured, `op.c` |
| symbolic | 0.60 | about 0.10 | estimated: entries fall 142 to 45 or fewer, plus about 0.02 of ordering |
| everything else | 0.38 | 0.35 | assumed unchanged |
| **total** | **2.40** | **about 0.58** | ratio to ngspice at 16 threads (2.12 ms): 3.7 |

Without the symbolic fix the ratio is 2.0. This is the thinnest pass of the five.

### Sweeps

A warm sweep with sleeping transistors on **one worker, one segment**, with the memo start (`op.c`):

| | Evaluations a transistor a point | ms | Worst against threshold 0 |
|---|---|---|---|
| `dc_sweep_64` | 0.23 | 1.6 to 2.1 (7.3 to 9.9 without) | 9.4e-13 V |
| `dc_sweep_1024` | 0.047 | 7.8 to 8.1 (66 to 108 without) | 5.1e-9 V |

Segments across workers become optional. `runtime`'s failing warm point did not appear: the whole 64-point sweep averages 3.1 iterations a point. I did not find why the parity branch hits it.

### S6: the lockstep team

Each worker evaluates its share of the pending list, writes one cache line a transistor, meets once, then assembles and solves the 50-unknown system on its own copy. The answer is the same on every worker, so nothing is broadcast. Outputs need two buffers.

- **Experiment:** `gcc -O3 -march=native -pthread small_team.c -o small_team -lm && ./small_team 1,2,4,6,8,12,16` in `modal/`. It replays the measured pending counts, with a 740 ns stand-in for BSIM4.
- **Kill lines:** dead if the best count up to 8 leaves `tran_chain_100` over 9.5 ms. Lockstep is dead if it does not beat fork and join at 8.
- Here it is only checked for correctness: bitwise equal at 1 and 2 workers. This host's two CPUs share one core and cannot time it.

## 5. Compiling the circuit (question 2)

**Closed.** The same operations in the same order, as a flat tape against straight-line C (`straight.py`):

| Unknowns | Statements | Tape | Straight-line, `-O3` | Code | gcc |
|---|---|---|---|---|---|
| 50 | 457 | 0.52 us | 0.15 us | 11 kB | 0.40 s |
| 199 | 1,927 | 2.06 us | 0.56 us | 52 kB | 3.1 s |
| 1,092 | 10,852 | 9.97 us | 5.90 us | 286 kB | 57 s |

- At 50 unknowns it saves 0.37 us an iteration: 0.2 ms of the run, against 400 ms of compiling.
- Copy-and-patch compiles about 100 times faster than LLVM -O0 on database queries, by [its abstract](https://arxiv.org/abs/2011.13127). It would repay itself, but still for 0.2 ms.
- At 1,092 unknowns the code outgrows the instruction cache. `solver`'s lane tape needs no compiler and matches it (5.96 us).
- Prior art hits the same wall. CVXGEN's flat code stops at 4,000 nonzeros in its linear system, and a generated loop-based solver beat it at every size compared ([CVXPYgen paper](https://arxiv.org/pdf/2203.11419), read through a summary).

What paid was *removing* work: fewer outputs, fewer unknowns, no copies.

## 6. Same-shape batching (question 3)

- **Linear parts: yes.** The 99 identical ladders condense 8 to a vector (S7).
- **Transistors: only for operating points and large circuits.** They split by region, not by hierarchy.
- **How much of a real netlist is isomorphic: not counted.** S4's mismatch rows suggest exact isomorphism is not needed for a start.

## 7. Effect on the 13 cases

**One worker**, prototype loops plus estimated fixed costs, against ngspice at 16 threads. These are floors shown by a prototype, not forecasts for the core.

| Case | ngspice 16t, ms | Floor, 1 worker, ms | Ratio | With workers |
|---|---|---|---|---|
| `op_chain_100` | 2.12 | 0.58 | 3.7 | little |
| `op_chain_1k` | 33.6 | about 5 | about 6.6 | more |
| `op_chain_10k` | 998 | about 42 | about 24 | more |
| `tran_chain_100` | 28.7 | 14 to 16 | **1.8 to 2.0** | 5.8 at 4, 8.5 at 8 (1 us meeting) |
| `tran_chain_1k` | 247 | about 30 | about 8 | more |
| `tran_chain_10k` | 4,012 | about 220 | about 18 | more |
| `tran_post_200` | 93.6 | about 8.3 | about 11 | little |
| `tran_post_2k` | 1,562 | about 41 | about 38 | more |
| `dc_sweep_64` | 11.2 | about 2.6 | about 4.3 | optional |
| `dc_sweep_1024` | 103 | about 8.7 | about 12 | optional |
| `ac_*`, `op_mesh_1k` | | not studied | | |

The prototype ran the larger chains too, loop only, one worker: 24 ms, 29 ms (`tran_post_2k`) and 176 ms (`tran_chain_10k`), with the same iteration counts. Their waveforms were compared with ngspice only on the first 50 or 100 stages.

If the real core runs at half the prototype's speed, `op_chain_100` and `dc_sweep_64` fall to about 2 on one worker. `tran_chain_100` would then need 4 to 8 workers.

**Against timeloop's table.** It gives 2.8 and 3.2 for the two small transients because it keeps today's step passes and state settling. Section 1 shows those passes can take 1 to 6 us a step instead of 10 to 53, and section 2 that settling can go.

## 8. Not settled

- **Any speedup from real cores.** Only `modal/small_team.c` can settle S6 and the 2 us condition.
- **Generality.** The solver in `engine.c` handles path-shaped circuits only.
- **Limiting** never had to act in these runs and is not in the prototype. S1 must treat a limited transistor as awake.
- **The symbolic estimate** (0.6 to 0.1 ms) decides `op_chain_100`.
- **PSP103** was not run. It has no `updateState`, but its kinks are unknown.
- **Noise.** Six agents shared one physical core. Quiet times still varied by up to 40% between batches (`tran_post_200`: 6.5 to 8.5 ms).

`README.txt` lists every script and how to run it.
