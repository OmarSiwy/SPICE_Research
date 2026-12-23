# 13. Against ngspice

## The answer

- **Target:** 3x stock ngspice 45.2, OpenMP on, same core count, every case, same answers ({plan|The build plan}).
- **Last full table on real cores** (32-core EPYC, 2026-12-21, core 8e39dfe): 3x or more on 2 of 13 cases against OpenMP ngspice at its best count, 5 against serial ngspice ({mc|Summary}).
- **Since then on `main`**, one worker, shared 2-core host: mesh operating point 0.27x to 4.4x, AC amplifier 0.73x to 3.2x, sweeps 0.10 to 0.21x to about 0.5x. The transients of 100 to 1,000 transistors have not moved: 0.5 to 0.8x.
- **One cause holds the transients:** an evaluation costs 720 to 1,155 ns against ngspice's 466 to 695, and 28% more of them are made. The straight-line kernel (76 ns, prototype) and no evaluation at acceptance attack both.
- **Counts now agree:** points and rejections equal ngspice's on all 18 transients, iterations within 5.
- **What the core already does better:** starts (2 iterations against 26 to 412), no restamping of wires, a second worker.

## What to do

1. Compare counts first: accepted points, rejections, iterations, evaluations a transistor. A count that differs is explained before any time is read ([example](examples/counts_before_time.py)).
2. Then answers: operating points within ngspice's own acceptance; same grid, compare directly; different grid, judge both against ngspice at 1 ps steps and a tenth of the tolerances (`reference.py`).
3. Then time: fresh processes, interleaved, medians of 7, each program's own analysis clock, no parsing, load recorded.
4. Name the opponent: `.options klu` (the default Sparse 1.3 is 2.7 to 6.3x slower on extracted decks, {oracle|3.2}), OpenMP threads set by `set num_threads` in the deck ({mc|2. What was built}).
5. Run both sets: 13 quiet cases, 12 busy, 2 shuffled. A claim about skipping, step control or starts needs the busy set.
6. Do not use ngspice through OSDI above 100 transistors: it returned 1.3e39 V and called it complete ({vs|4. Like for like}).

## What we measured

**Every comparison so far, and what each is worth.**

| Date, commit | What ran | Result | Worth |
|---|---|---|---|
| 2026-11-10, ESpice 9bbd4d7f | ESpice, RSpice, ngspice, 45 decks, laptop | ESpice beats RSpice 1.3 to 25x; ngspice wins 3 decks of MOS1 and MOS2 | another engine; shows ngspice's C models are hard to beat ({es03|Wall time}) |
| 2026-12-19, ngspice alone | 151 runs, 16 generated decks | where ngspice spends time: BSIM4 78 to 88% before layout, factor 41 to 79% on thick decks | sound shares; one card, a 2 ps step cap, idle gates ({oracle|3. Where the time goes}) |
| 2026-12-21, core bedcaed | 13 cases, 2 vCPUs, ngspice serial | 0.10x to 9.7x at one worker | first fair table; quiet cases, one core, serial opponent ({vs|1. The table}) |
| 2026-12-21, core 8e39dfe | same 13, 1 to 32 workers, OpenMP and serial | table below | **the reference table** until PLAN step 6 ({mc|3. The core as built}) |
| 2026-12-21, core cfffb9b | mesh with torn start | 175.9 against 40.3 ms, 4.4x | one worker, 7 runs, interleaved ({BENCH|24.}) |
| 2026-12-22, core debfe13 | 12 busy, 2 shuffled, the 13 again | 0.45 to 1.27x at one worker; up to 24% more iterations | shows what the 13 hid ({vs|7. The busy set}) |
| 2026-12-22, main 12c8d9b | step bound on device charges | counts equal on 14 of 18 transients, within 5 iterations on the rest | counts only, no times ({vs|8. The step bounded}) |
| 2026-12-22, branch `start` e92fe5c | memo, static pattern, short segments | chain 100: 2.1x; 1k: 7.3x; mesh: 8.5x; sweeps 0.71 and 0.59x | not merged; one worker (branch's BENCH 25) |
| 2026-12-22, branch `factor` | lanes in the thin factor | 26.2 to 9.6 us on `tran_post_200`; no change in the run | not merged; evaluation hides it |

**The reference table** (measured, EPYC 9654; ratio above 1: core faster). "Expected" is the independent check's low and high estimate for PLAN at 16 cores, not a bound ({r5|8. Combined estimate}).

| Case | Best core ms | Against best OpenMP | Against serial | Expected |
|---|---|---|---|---|
| `op_chain_100` | 2.24 | 0.94 | 1.12 | 2.8 to 6.5 |
| `op_chain_1k` | 21.1 | 1.50 | 3.35 | 5.1 to 16 |
| `op_chain_10k` | 190 | 4.36 | 14.9 | 16 to 52 |
| `tran_chain_100` | 83.8 | 0.32 | 0.63 | 3.6 to 8.8 |
| `tran_chain_1k` | 567 | 0.40 | 1.00 | 5.4 to 20 |
| `tran_chain_10k` | 2,772 | 1.08 | 5.17 | 6.3 to 40 |
| `tran_post_200` | 180 | 0.46 | 0.80 | 4.1 to 12 |
| `tran_post_2k` | 1,060 | 0.97 | 3.06 | 6.0 to 22 |
| `dc_sweep_64` | 54.2 | 0.21 | 0.35 | 3.1 to 7.1 |
| `dc_sweep_1024` | 467 | 0.22 | 0.38 | 3.1 to 5.9 |
| `ac_cs_1001` | 0.55 | 3.12 | 3.12 | 3.8 to 8.4 |
| `ac_amp_100` | 14.3 | 1.65 | 1.65 | 3.6 to 8.2 |
| `op_mesh_1k` | 494 | 0.35 | 0.37 | 4.8 to 18 |

**Cost of one evaluation** (measured, 2-vCPU host, {vs|3. Where it loses}): ngspice 466 to 512 ns at DC, 577 to 695 in a transient, stamps included. Core 951 to 1,155 and 722 to 935, stamps excluded; 1,546 to 1,753 inside the wave start, two devices a call. Kernel prototype 76 here, 80.5 on the EPYC at width 8.

**ngspice's own weak points** (measured, {oracle|3. Where the time goes}): 21 to 28% of thin extracted runs restamping R and C; about 5.6 steps at each edge of a pulse; 65 of 67 s of one SRAM start on nodesets; gmin stepping from 200 to 1,000 stages up (291 to 552 iterations).

**OpenMP in ngspice** threads the model loads only: 1.5 to 3.6x at 16 threads, 4.8x at 32 on 10,000 transistors, nothing on AC or the mesh ({mc|4. Stock ngspice}).

## Closed, and why

- "The core is N times faster": no single factor holds; it ran from 10x slower to 10x faster in one table ({vs|Is the core faster}).
- Lanes as the reason to win sweeps: BSIM4 took one point a call, so cold lanes only added evaluations (D:SS5).
- 14x evaluation from 16 cores: measured 1.0, 2.4 and 8.1x; the premise of a sub-microsecond fork was off 10 to 30x ({mc|8. FIDELITY.md section 2}).
- ngspice's tolerance-keyed bypass: 8 to 15% before layout, up to 43% more iterations on a large SRAM ({oracle|3.5}).
- A restart-free trapezoid opened by one TR-BDF2 step after each edge: 0.96 to 1.36x fewer steps, up to 8% more iterations (prototype, {r2|A9}).

## Open

1. **One evaluation call a wave** (NG-Wave): FIDELITY's W7, x0.62 argued, dropped from PLAN without a line. The memo helps repeated stages, random logic keeps the loss.
2. **Blocks of one wave on several cores** (NG-Par): independent, never counted.
3. **One card family** (R4-Card): every number above is one BSIM4 card pair.
4. **No mesh transient and no extracted design** has ever been compared; the only mesh transient fails in the core (RQ-38).
5. **The busy set has never run on real cores or against OpenMP**, and PLAN has no estimate for it. Replay gains 1.4 to 2x there, not 200.
6. **The sweeps miss 3x on one worker even after the new starts** (0.71 and 0.59x): the model is 86% of the time.
7. **The samplers' start loses**: 23 iterations against 22 with the wave order, 31 evaluations a transistor (branch `start`). Junction start may cure it.
8. **ngspice itself is up to 67 mV from the fine run** on `sram_100` where the core was 22 mV before the step bound was matched to ngspice's. Now that the grids are equal the core should show the same 67 mV (not re-measured). Nobody has said which one the owner wants.

*Contradictions.* `ac_amp_100` is 0.73x in the first table and 3.2x later: segments of 64 frequencies and one width rule (PA6) came between. `op_mesh_1k` needs 50 iterations in one table and 41 in the next, before the torn start made it 2.

## Where it lives in the code

`research/vs-ngspice/` (`compare.py` writes both inputs, `driver.zig`, `reference.py`, `table.py`, logs per case), `research/multicore/` (container, pool probe, runs), `tests/ngspice_transient.zig` and `tests/fixtures/` (four decks in the merge tier). State: built; the rerun on 16 and 32 real cores is PLAN step 6.

Verdicts: [against ngspice](verdicts/13-against-ngspice.md).

## References

- ngspice 45.2 source, commit 724dc77 (read: `cktload.c`, `cktop.c`, `dctran.c`, `b4ld.c`, `klusmp.c`; {oracle|Sources}).
- Nagel, SPICE2, UCB/ERL M520, May 1975 (index only): the stamps and the step control ngspice inherits.
- Davis and Palamadai Natarajan's KLU is the opponent's solver; its paper is topic 06's.
