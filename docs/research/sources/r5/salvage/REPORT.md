# Salvage: what in ESpice is faster than our core

ESpice `development` a5364cd against `main` 90ee4a2 and `cc-factor` 0a5be80 (its solver files are unchanged up to a1ea558). Drivers, logs and patches are in `/home/claude/work/r5/salvage/` (`race/`, `timed1.log`, `timed2.log`, `ours/lab.patch`). No repository was changed.

**What was run.** ESpice builds with our Zig 0.17.1 after pruning a copy (28 models of 73, no VPI, one unused parameter; its own toolchain, 0.18.0-dev.349, is not on PyPI), so there are whole runs as well as kernel races. In the races, ESpice's solver and ours are compiled into one binary and run on the same ngspice matrices. All timed under the heavy lock, one thread, interleaved, answers compared; the host was never idle.

**Order of work.** The plan now holds every new optimisation until round 6 decides the architecture. Every take below tightens code and changes no architecture, so they wait, unless a builder is still finishing that item.

## 1. The race

**Whole runs, one worker, median milliseconds** (first run of a process: circuit build plus analysis, parsing excluded; ngspice's analysis time):

| Case (runs) | ngspice | ESpice | ours, `cc-base` | ours, `cc-vera` |
|---|---|---|---|---|
| `op_chain_100` / `1k` (7) | 3.1 / 71 | 6.7 / 93 | 3.2 / 26 | **1.2 / 6.1** |
| `op_chain_10k` (3) | 3,080 | 13,040 | 366 | **88** |
| `op_mesh_1k` (3) | 205 | 568 | 40 | **25** |
| `dc_sweep_64` (7) / `1024` (3) | 21.7 / 139 | 69 / 881 | 39 / 309 | **8.2 / 44** |
| `ac_cs_1001` (7) | 2.0 | 3.1 | 1.1 | 1.1 |
| `ac_amp_100` (7) | 32 | **5.1** | 9.9 | 7.8 |
| `tran_chain_100` (7) / `1k` (3) / `10k` (1) | 43 / 664 / 10,460 | 65 / 843 / 19,550 | 80 / 1,122 / 14,050 | **15 / 192 / 1,624** |
| `tran_post_200` (7) / `2k` (1) | 135 / 2,625 | 133 / 1,847 | 156 / 1,809 | **51 / 667** |
| `ring_100` (7) / `1k` (3) / `10k` (1) | 35 / 564 / 5,049 | 49 / 600 / 4,004 | 65 / 832 / 6,773 | **13 / 156 / 1,033** |
| `logic_100` (7) / `10k` (1) | 110 / 16,610 | 113 / 11,710 | 202 / 9,763 | **43 / 3,212** |

ESpice landed on ngspice's grid in every transient, within 1.1e-6 V (`logic_10k` 2.7e-6; `dc_sweep_1024` 2.2e-4). `cc-base` stands for `main` plus its own work; the `cc-vera` binary is from 06:27 and carries probes, so it is slightly slow. **Open:** `logic_1k` and all `sram` and `sampler` cases: the batches stopped on a driver too old for their decks. `whole3.sh` is queued for all but `sram_10k` and `sampler_10k`; results go to `whole3.log`.

So ESpice beats our core before the kernels by 1.2x to 1.8x on small and medium transients, mostly in evaluation (it is 60-90% of ESpice's own time there). **With the kernels in, it leads on one case of 18: `ac_amp_100`, by 1.5x.**

**Kernels.** Factor (replay on a known pattern) and solve, one matrix, microseconds, median / least. "General" is the path on `main`; "lanes" is `cc-factor`'s thin factor; "patched" is ours with takes 2 and 3 applied in my copy.

| Case | Ours, general | Patched | Ours, lanes | ESpice |
|---|---|---|---|---|
| `op_chain_100` | 0.88 / 0.84 + 0.61 | 0.67 / 0.61 + 0.61 | 0.50 / 0.48 + 0.29 | 1.00 / 0.90 + 0.60 (tape); 0.73 by columns |
| `dc_sweep_64` | 1.30 / 0.86 + 0.72 | 0.67 / 0.61 + 0.61 | 0.50 / 0.48 + 0.29 | 1.00 / 0.92 + 0.62 |
| `tran_post_200` | 22 / 13.6 + 12.8 | 9.5 / 9.4 + 11.4 | 5.9 / 5.8 + 3.0 | 15.1 / 14.7 + 12.0 |
| `ring_1k` | 11.5 / 11.4 + 5.6 | 7.6 / 7.5 + 4.0 | 3.3 / 3.2 + 1.8 | 9.1 / 8.8 + 4.3 |
| `sampler_1k` | 15.6 / 15.3 + 5.5 | 10.1 / 9.9 + 3.7 | 4.6 / 4.5 + 2.4 | 14.3 / 13.9 + 4.3 |
| `sram_1k` | 18.4 / 18.2 + 4.1 | **12.6 / 12.4 + 2.7** | refused | 14.6 / 14.3 + 3.1 |
| `logic_1k` | 39 / 36 + 8.7 | 38 / 36 + **5.5** | refused | 48 / 38 + 7.4; 40 / 38 + 6.2 by columns |
| `sram_10k` | 253 / 239 + 51 | 229 / 224 + 35 | refused | 243 / 230 + 40; 226 / 213 + 33 by columns |
| `logic_10k` | 5.4 / 3.9 ms + 0.54 ms | same | refused | 18.1 / 14.5 ms + 0.6; by panels 9.1 / 7.8 |
| `op_mesh_1k`, our fallbacks included | 6.6 / 5.5 ms + 0.32 ms | same | refused | 7.2 / 4.6 ms + 0.32; by panels **4.1 / 2.5** |

Cells are factor median / least + solve median, from the quietest round; loaded rounds had medians up to 2x higher and the same least (all in the logs). "Patched" is takes 2 and 3 (first three rows: take 2 only). "By panels" is a lever ESpice leaves off by default. Answers agreed to 1e-4 tolerances or better.

Fresh pivoted factor, against `cc-factor`'s pruned and resumed one:

| Case | Ours | ESpice | ESpice ahead by (least) |
|---|---|---|---|
| `sram_1k` | 104-112 / 94 | 78-85 / 69 | 1.4x |
| `logic_1k` | 363-414 / 320 | 306-345 / 265 | 1.2x |
| `sram_10k` | 1,278-1,962 / 1,115 | 1,022-1,658 / 943 | 1.2x |
| `logic_10k` | 35.7-43.0 / 24.3 ms | 18.7-19.6 / 13.2 ms | **1.8x** |
| `op_mesh_1k` | 10.5-18.7 / 9.75 ms | 6.9-10.5 / 6.26 ms | **1.6x** |

Frequency lanes, microseconds a frequency, factor + solve, least:

| Case | Ours, 64-lane planes (in flight) | Ours, eight planes of 8 lanes | the same, 64-byte aligned, reciprocal pivots | ESpice |
|---|---|---|---|---|
| `ac_amp_100` | 0.90 + 0.66 | 0.72 + 0.57 | 0.64 + 0.38 | 0.68 + 0.26 |
| `ac_amp_1k` | 29 + 22 | 8.7 + 11.5 | 6.9 + 8.4 | 7.8 + 9.1 |

Dense LU and solve, one system:

| Unknowns | 8 | 17 | 33 | 65 | 130 | 201 | 400 |
|---|---|---|---|---|---|---|---|
| Ours, us | 0.24 | 1.13 | 5.48 | 34.9 | 282 | 1,077 | 7,324 |
| ESpice, us | 0.28 | 1.19 | 5.44 | 21.1 | 124 | 437 | 2,545 |
| ESpice ahead by | 0.86x | 0.95x | 1.0x | 1.65x | 2.3x | 2.5x | 2.9x |

Pool, two chunks of no work, overhead only (the second CPU was busy, so this says nothing about speed-up): ours 1.31-1.66 us, and 7-52 us with 8 workers on 2 CPUs; ESpice's gate 0.05-0.2 us, worst 0.77.

**Reading it.** On factor plus solve (least), ESpice is up to 1.3x ahead of our `main` at 1k transistors; `cc-factor`'s lanes beat it 1.9x to 3x where admitted; our tiles beat its panels 2x on `logic_10k`. Left for it: circuits the lanes refuse, fresh factors (hence its lead on the mesh, where a pure replay by our tiles takes 1.3-1.4 ms by the plan), frequency batches, dense systems past 64 unknowns, the pool's idle cost.

## 2. Take

**1. Planes per 8-lane group, not per 64-lane batch (`factor`).**
ESpice: `solver/lane/clu.zig` gives each group its own contiguous planes of vectors. Ours: `analysis/ac.zig:89` (`segment_lanes = 64`) lays 64 lanes beside each entry, and every group of 8 strides through them.
*Gain:* 2.5x on factor plus solve at 1,004 unknowns, 1.2x at 100 transistors; with 64-byte alignment and reciprocal pivots 3.3x and 1.5x. That takes `ac_amp_100` from 1.56 to 1.02 us a frequency. It is the one whole case ESpice wins: factor and solve are 2.3 ms of our run there. The plan's row "64 lanes an entry" helps the *driver* (one assembly, fewer calls); the *planes* should be 8 wide.
*Fits:* `Batch` in `sparse_lu/root.zig`: keep 64 lanes a segment, allocate eight aligned planes, hand each to one group. No contract changes.
*Left behind:* ESpice's own pattern copy a width.
*Oracle:* the width suite, bitwise. *Kill:* under 1.3x on `ac_amp_1k`.
*Bits:* the layout keeps them; the reciprocal pivot (Smith's scaling, `clu.zig:185`; we divide twice for each L entry) moves the last bits (rounding class) and must move at every width at once.

**2. Pass the replay's slices by value (`factor`).**
ESpice: `lu_replay.zig:35-60`: otherwise the compiler reloads each slice after every store, since it cannot prove the two apart. Ours passes `*Numeric` and `*Symbolic`.
*Gain:* 1.4x to 1.55x on the general factor where columns are short, 1.4x to 1.5x on the 1k solves, nothing on thick ones.
*Fits:* about ten lines at `replayPlanes` and the solve call in `sparse_lu/root.zig`; see `ours/lab.patch`.
*Oracle:* bitwise. *Kill:* under 1.15x on `sampler_1k`.
*After the lanes land* it still pays for what they refuse: SRAM, logic, single operating points, batches.

**3. Admit supernode runs by their share of the work, and never in the solve (`factor`).**
ESpice: `lu_runs.zig:33-60`: runs of at least 4 steps must hold at least 0.7 of the pairs. It built a supernodal solve, measured it 1.1x to 4.2x slower on every deck, and deleted it. Ours: `bySupernodes` (`root.zig:765`, K12) asks only for one supernode of 16 steps, and sends the solve down the same path.
*Gain:* `sram_1k` factor 18.4 to 12.6 us and solve 3.8 to 2.7; `logic_1k` solve 9.4 to 5.5, factor unchanged; `sram_10k` solve 43 to 33-35 (least). With take 2, ours is then 1.15x ahead of ESpice on `sram_1k` and level on the other two.
K12 measured 1.02x *for* runs at width 27, but against the slow column walk.
*Oracle:* bitwise (K11 guarantees it). *Kill:* any comparison case slower by 3%. Set the share from our own timings; `logic_10k` must keep its tiles.

**4. Supernodal panels in the fresh factor (`factor`).**
ESpice: `lu_panel.zig:46-202`: the depth-first search enters a supernode once (`enter`), 32-row panels grow as columns are pivoted, and `panelRun` updates by the block. K6 left it out as "not needed for a correct factor".
*Gain:* 1.2x to 1.8x on top of our pruning (table above). It moves operating points and the mesh, where every fallback pays a fresh factor.
*Fits:* inside `pivot.zig`, behind the same `Symbolic`. Values pass through a work vector, so O-NV holds. Part of the gap is our sort of U by step (K11), which stays; I did not split the two.
*Oracle:* L and U equal to today's factor to rounding, same pivots; residual test. *Kill:* under 1.3x on `logic_10k` and the mesh.
*Priority:* the torn-rail start removes most fresh factors on the mesh. Re-count them first.

**5. The pool's gate (`base`, plan item 1B).**
ESpice: `par_eval.zig:491-560` and `604-680`, `par_lanes.zig:45-100`. The caller waits only for helpers that *entered* the region, not for all of them; a waiter counts itself as a sleeper before parking, and the waker pays for a system call only if someone sleeps; every counter has its own cache line. Ours has every helper acknowledge every run (`exec/pool.zig:115`), so a helper that is not scheduled holds up the caller.
*Gain:* about 8x to 20x less overhead for an empty region here; real cores must confirm it (K2's rerun).
*Fits:* `Pool.run` keeps its signature. An epoch checked on entry keeps out stale runs.
*Left behind:* the 4,096-pause spin (their finding 3: 23.8 CPU-seconds for 3.2 s of wall). Take the later 256 pauses, then park.
*Oracle:* 1 and N workers bitwise; a stress test with 4 workers a CPU. *Kill:* over 0.9 us at 16 workers.

**6. Dense LU by panels of eight (`factor`, plan step 4's dense row).**
ESpice: `dense_lu.zig:208-358`. *Gain:* none to 33 unknowns, then growing with size (table above); the plan's prototype has 2.1x. Moves harmonic balance, shooting and dense pole-zero.
*Fits:* `solveDense` in `linear/dense_lu.zig`, same signature. Divide by the pivot, as ours does, rather than multiply by its reciprocal, to stay in today's class.
*Oracle:* Higham's residual bound, already our test. *Kill:* under 1.8x at 130.

**7. QZ for pole-zero (step 5).**
ESpice: `core/qz.zig` in place of `dense_eigen.finite`. *Gain:* accuracy, not time: 4x to 50x closer on an RC ladder's known poles (at 192 unknowns 7.5e-13 against 3.8e-11), at about equal speed, with no shift and no magnitude cut-off. Above 200 unknowns, `eigen/pz_sparse.zig` with `solver/arnoldi.zig` is the sparse shift-invert that step 5 asks for.

**8. Guards, small and cheap (`factor`, `parity`).**
- Fill cap, `sparse_lu.zig:264-310`: a re-pivot that fills past 3x the base factor goes back to the previous pivots. A diverging iterate once gave it 34x the fill. We have no cap.
- Reorder when pivots drift (`lu_reorder.zig`): by ESpice's own record `logic_bsim4_10k` went from 42.2 to 30.3 s. Not raced. The plan's "match on the diagonal first" may already cover it.

**For step 5, sources to read:** `dc/op_ladder.zig` and `op_ladder_steps.zig` (every rung, the pseudo-transient one included), `pss/Shoot.zig` (matrix-free Krylov shooting), `tran/tran_noise.zig` (covariance noise, flicker as a sum of relaxation processes), `ac/noise.zig:135-141` (flicker). ESpice has no Sobol sampling, only Latin hypercube.

### The card path, file by file (read, not run)

| ESpice file | Take | Goes to |
|---|---|---|
| `gpu/driver.zig` | one door to the driver, and a counter of touches that a test can assert | `exec/device.zig` |
| `gpu/context_batch.zig`, `context_eval.zig` | columns uploaded once and kept; only x goes up, one contiguous block comes down | request 45, `exec/launch.zig` |
| `gpu/context_scatter.zig` | two-level reduction in fixed order, chunks of 64, the trash cell never summed (their record: 104 of 170 us saved) | the staged reduction |
| `gpu/context_matrix.zig` | the matrix stays on the card between assembly and factor | after 45 |
| `kernels/lu.zig`, `lu_device.zig`, `lu_tables.zig`, `lu_tail.zig`, `gpu/lu.zig` | LU without level barriers, bitwise the host's; resident solves; the check mode that compares with the host | later; costs 1.3-1.5 ms a call before any work |
| `lu_price.zig`, `lu_admit.zig` | rent or buy; bars of 5M and 50M flops, F/n of 500, from an RTX 4060: calibrate again | `plan/cost.zig` (rules already there) |
| `kernels/lane.zig`, `lane_step.zig`, `lanes_newton.zig`, `lane_color.zig` | whole Newton steps on the card for sweeps; failed lanes peeled off to the host | the first real win: batches |
| `kernels/frequency.zig`, `gmres.zig` | bodies per lane | after the batch path |

Order: driver, columns, evaluation, reduction, then lane Newton; device LU last. Leave multi-GPU (`devices.zig`, `multi.zig`), the cost cache that probes at run time (`context_cost.zig`: placement would depend on timing), and the price model's history. Their record: a cold BSIM4 kernel took 14.5 s to load, and cards with 1/64-rate double precision lose.

## 3. Leave

| Idea | Why |
|---|---|
| Flat slot tape for tiny factors | writes the matrix into the zeroed L+U: **barred by O-NV**. Also slower: 0.90 us against 0.72 by its own columns and 0.48 by our lanes |
| Replay limit of 1e-12 | how ESpice gets fewer re-pivots. On the mesh its worst answer was 7.5e4 tolerances off against our 1e3, before refinement (SO4) |
| Panel replay on thick factors | our tiles are 2x faster on `logic_10k` |
| Subtree lanes, ticketed multicore LU | thin graphs are paths; closed in the plan |
| BSIM4 through dual numbers, with its bypass | ESpice's lead over `main`, but the kernels are 2.6x to 12x faster on whole transients |
| Its operating-point ladder as a start | 52 to 1,315 iterations against our 2 |
| Held factor for the confirming solve | not the exact matrix; rejected by the owner |
| Latency for limit and charge passes (N6) | lost in their own test |
| Single-precision factors, TICER, MATEX, bordered-block and tridiagonal solvers | approximate, lost, or without a case |
| Pre-summed constant stamps | too close to O-BA |
| Skipping an unchanged matrix | never fired in `tran_post_200`, `sram_1k` or `logic_1k`; only linear circuits at a fixed step |

## 4. Ports that lost speed on the way

`PROVENANCE.md` records the replay, the fresh factor, the runs and minimum degree as ported from ESpice `main`, rewritten rather than copied (the by-value comment was already in that file). The dense LU and the pool have no ESpice row. What went missing:

| Ours | The missing piece | Cost |
|---|---|---|
| `sparse_lu/replay.zig`, from `lu_replay.zig` | slices by value (take 2) | 1.4x to 1.55x |
| `bySupernodes`, from `lu_panel.zig` | admission by share; no supernodal solve (take 3) | up to 1.45x factor, 1.3x to 1.7x solve |
| `sparse_lu/pivot.zig` | supernodal search and panels (take 4) | 1.2x to 1.8x |
| Lane batches, from `lane/lu.zig` | contiguous planes a group, aligned, reciprocal pivots (take 1) | 1.5x to 3.3x |
| `exec/pool.zig` (not a port) | wait for those who entered; wake only sleepers (take 5) | 8x or more on an empty region |
| Symbolic step | minimum degree runs twice (SO2): 14.3 against 5.0 ms on `logic_10k`, 5.6 against 2.4 on the mesh | set-up only |

## 5. Traps worth copying as tests

1. **An operating point can be a lottery.** ESpice's 10k BSIM4 chain needs 75 to 139 iterations with `itl1` at 100; moving gmin by 1% decides whether the ladder runs (their finding 29). Judge start-up changes by a sample of perturbed runs, never one time.
2. **A replayed operating point.** An error of 1.6e-6 of the voltage tolerance became 60x the current tolerance at the first transient point, through C/dt. Test 1C and the values-only iteration on parallel inverters of 100 and 2,000 devices.
3. **Publish the iterate that was linearised**, not the next one: 9 or 10 of their decks fail otherwise.
4. **Replay with tied terminals:** generate every tie (drain to gate, bulk to source, all four) and compare each row.
5. **A skip that never happens.** Eleven models never bypassed because the list used file names and the lookup registry names. Assert that each eligible model skips at least once.
6. **A bypass review that fires during the operating point** and never re-arms (finding 11). Judge a window, then try again.
7. **Fill cap:** feed the factor a diverging iterate's values; fill must stay bounded.
8. **A void column whose multiplier is NaN** must leave the work vector clean for the next factor; and a maximum taken on bit patterns ranks NaN above infinity.
9. **The matrix order after a reset** must give the bytes of a fresh solver.
10. **Metamorphic decks:** rename, reorder, split a resistor, scale, add a zero source.
11. **Benchmarks must check answers.** My first `tran_post_2k` and `ring_1k` races showed ESpice 3x ahead because a misread dump made it skip repeated matrices; those rows are void (`ring_1k` re-run, `tran_post_2k` dropped).

## What I distrust

- Medians come from a loaded two-CPU machine; ratios of least times are better.
- The pool numbers show overhead only. Speed on real cores is unmeasured.
- Matrices come from ngspice's iterates, not our Newton's.
- Whole runs at 10k are single runs; the `cc-vera` binary was mid-work and its answers were not compared here, only its step and iteration counts.
- Figures marked "their record" are ESpice's documents, not re-measured.
- Takes 1 to 3 were timed in a patched copy, checked by comparing answers in the race, not by our gates.
