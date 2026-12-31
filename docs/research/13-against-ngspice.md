# 13. Against ngspice

## The answer

- **Which number may be quoted:** one with its circuit, both waveforms looked at, ALONE, and our engine's commit. `python3 research/final/quotable.py <words>` finds it and says what a number lacks; the newest set is [REPORT, 12](../../research/vs-ngspice/REPORT.md).
- **Which ngspice:** 47 since 23 December 2026 (DECISIONS SC13, NG-Equal). Figures before that are against 45.2 and say so. Whether 47 is as fast has not been timed.
- **A fault of 47, not ours:** BSIM4 with `ku0` set and `sa`, `sb` given. One transistor at 1.0 and 0.8 V, `sa=sb=0.15u`: the core 27.90563 uA, ngspice 45.2 27.90563, ngspice 47 17.05133; without `sa` and `sb` all three 35.25633. Mended upstream after 47 (51741af74). Judge such a card by 45.2. The deck: [stress.py](../../research/vs-ngspice/stress.py), its answers [stress.txt](../../research/vs-ngspice/logs/release-47/stress.txt).
- **Three more faults of 47, in what follows the circuit** (DECISIONS NL19; upstream has all three still at 5314f23 of 23 December 2026). (1) `tc1`, `tc2` on a capacitor by formula divide it (`inpcom.c` 6945 to 6982, `reciproctc=1`), where the manual multiplies (equation 3.13) and a plain one does: 1 pF with 1e-3 at 127 degrees is 1.1 pF plain and 0.909 by formula. (2) The coefficients of a B count from 27 degrees whatever `tnom` is (`asrcload.c`, marked FIXME there), where the manual says TNOM (5.1). (3) The small signal of a power of a negative number is not the slope of its value: `v^3` at -2 V gives -12, and its values rise by 12. Ours has the manual's in (1) and (2), with a notice where a deck uses it, and the slope in (3).
- **By category, 24 December 2026** (becf724b against 47, one core, [table](../../research/coverage/table.tsv)): with BSIM4 5.2 times ngspice's speed in the middle of 79 rows, none lost; with every other model 0.94 over 56 rows, 31 lost. **Every other figure on this page holds for one category, CMOS blocks in one BSIM4 card family.** [NG-Coverage](verdicts/13-against-ngspice.md#ng-coverage-circuits-of-every-category-against-ngspice-taken)
- **Target:** 3x stock ngspice 45.2, OpenMP on, same core count, every case, same answers ([PLAN, The build plan](sources/lead/PLAN.md#the-build-plan-3x-stock-ngspice-on-every-case)).
- **Last full table on real cores** (32-core EPYC, 2026-12-21, core 8e39dfe): 3x or more on 2 of 13 cases against OpenMP ngspice at its best count, 5 against serial ngspice ([multicore, Summary](../../research/multicore/REPORT.md#summary)).
- **Since then on `main`**, one worker, shared 2-core host: mesh operating point 0.27x to 4.4x, AC amplifier 0.73x to 3.2x, sweeps 0.10 to 0.21x to about 0.5x. The transients of 100 to 1,000 transistors have not moved: 0.5 to 0.8x.
- **One cause holds the transients:** an evaluation costs 720 to 1,155 ns against ngspice's 466 to 695, and 28% more of them are made. The straight-line kernel (76 ns, prototype) and no evaluation at acceptance attack both.
- **Counts now agree:** points and rejections equal ngspice's on all 18 transients, iterations within 5.
- **What the core already does better:** starts (2 iterations against 26 to 412), no restamping of wires, a second worker.

## What to do

1. Compare counts first: accepted points, rejections, iterations, evaluations a transistor. A count that differs is explained before any time is read ([example](examples/counts_before_time.py)).
2. Then answers: operating points within ngspice's own acceptance; same grid, compare directly; different grid, judge both against ngspice at 1 ps steps and a tenth of the tolerances (`reference.py`).
3. Then time: fresh processes, interleaved, medians of 7, each program's own analysis clock, no parsing, load recorded.
4. Name the opponent: `.options klu` (the default Sparse 1.3 is 2.7 to 6.3x slower on extracted decks, [r4 oracle, 3.2](sources/r4/oracle/REPORT.md#32-post-layout)), OpenMP threads set by `set num_threads` in the deck ([multicore, 2. What was built](../../research/multicore/REPORT.md#2-what-was-built-and-how-it-ran)).
5. Run both sets: 13 quiet cases, 12 busy, 2 shuffled. A claim about skipping, step control or starts needs the busy set.
6. Do not use ngspice through OSDI above 100 transistors: it returned 1.3e39 V and called it complete ([vs-ngspice, 4. Like for like](../../research/vs-ngspice/REPORT.md#4-like-for-like-size-and-what-is-not-comparable)).

## What we measured

**Every comparison so far, and what each is worth.**

| Date, commit | What ran | Result | Worth |
|---|---|---|---|
| 2026-11-10, ESpice 9bbd4d7f | ESpice, RSpice, ngspice, 45 decks, laptop | ESpice beats RSpice 1.3 to 25x; ngspice wins 3 decks of MOS1 and MOS2 | another engine; shows ngspice's C models are hard to beat ([03-rspice, Wall time](sources/espice/03-rspice.md#wall-time)) |
| 2026-12-19, ngspice alone | 151 runs, 16 generated decks | where ngspice spends time: BSIM4 78 to 88% before layout, factor 41 to 79% on thick decks | sound shares; one card, a 2 ps step cap, idle gates ([r4 oracle, 3. Where the time goes](sources/r4/oracle/REPORT.md#3-where-the-time-goes)) |
| 2026-12-21, core bedcaed | 13 cases, 2 vCPUs, ngspice serial | 0.10x to 9.7x at one worker | first fair table; quiet cases, one core, serial opponent ([vs-ngspice, 1. The table](../../research/vs-ngspice/REPORT.md#1-the-table)) |
| 2026-12-21, core 8e39dfe | same 13, 1 to 32 workers, OpenMP and serial | table below | **the reference table** until PLAN step 6 ([multicore, 3. The core as built](../../research/multicore/REPORT.md#3-the-core-as-built-from-the-archive-r2)) |
| 2026-12-21, core cfffb9b | mesh with torn start | 175.9 against 40.3 ms, 4.4x | one worker, 7 runs, interleaved ([BENCH, 24](../BENCH.md#24-the-torn-start-on-supply-meshes-plan-step-3)) |
| 2026-12-22, core debfe13 | 12 busy, 2 shuffled, the 13 again | 0.45 to 1.27x at one worker; up to 24% more iterations | shows what the 13 hid ([vs-ngspice, 7. The busy set](../../research/vs-ngspice/REPORT.md#7-the-busy-set-before-the-round-5-work-logsstep0)) |
| 2026-12-22, main 12c8d9b | step bound on device charges | counts equal on 14 of 18 transients, within 5 iterations on the rest | counts only, no times ([vs-ngspice, 8. The step bounded](../../research/vs-ngspice/REPORT.md#8-the-step-bounded-on-the-devices-own-charges-docsdecisionsmd-sc1-to-sc3)) |
| 2026-12-22, branch `start` e92fe5c | memo, static pattern, short segments | chain 100: 2.1x; 1k: 7.3x; mesh: 8.5x; sweeps 0.71 and 0.59x | not merged; one worker (branch's BENCH 25) |
| 2026-12-22, branch `factor` | lanes in the thin factor | 26.2 to 9.6 us on `tran_post_200`; no change in the run | not merged; evaluation hides it |

**The reference table** (measured, EPYC 9654; ratio above 1: core faster). "Expected" is the independent check's low and high estimate for PLAN at 16 cores, not a bound ([r5 check, 8. Combined estimate](sources/r5/check/REPORT.md#8-combined-estimate-16-cores-against-stock-ngspice-at-16-threads)).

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

**Cost of one evaluation** (measured, 2-vCPU host, [vs-ngspice, 3. Where it loses](../../research/vs-ngspice/REPORT.md#3-where-it-loses-and-why)): ngspice 466 to 512 ns at DC, 577 to 695 in a transient, stamps included. Core 951 to 1,155 and 722 to 935, stamps excluded; 1,546 to 1,753 inside the wave start, two devices a call. Kernel prototype 76 here, 80.5 on the EPYC at width 8.

**ngspice's own weak points** (measured, [r4 oracle, 3. Where the time goes](sources/r4/oracle/REPORT.md#3-where-the-time-goes)): 21 to 28% of thin extracted runs restamping R and C; about 5.6 steps at each edge of a pulse; 65 of 67 s of one SRAM start on nodesets; gmin stepping from 200 to 1,000 stages up (291 to 552 iterations).

**OpenMP in ngspice** threads the model loads only: 1.2 to 3.6x at 16 threads, 4.8x at 32 on 10,000 transistors, nothing on AC or the mesh ([multicore, 4. Stock ngspice](../../research/multicore/REPORT.md#4-stock-ngspice-with-openmp)).

## Closed, and why

- "The core is N times faster": no single factor holds; it ran from 10x slower to 10x faster in one table ([vs-ngspice, Is the core faster](../../research/vs-ngspice/REPORT.md#is-the-core-faster-than-ngspice-measured-on-this-machine)).
- Lanes as the reason to win sweeps: BSIM4 took one point a call, so cold lanes only added evaluations ([DECISIONS SS5](../DECISIONS.md#the-small-signal-analyses-plan-phase-3)).
- 14x evaluation from 16 cores: measured 1.0, 2.4 and 8.1x; the premise of a sub-microsecond fork was off 10 to 30x ([multicore, 8. FIDELITY.md section 2](../../research/multicore/REPORT.md#8-fidelitymd-section-2-against-the-measurement)).
- ngspice's tolerance-keyed bypass: 8 to 15% before layout, up to 43% more iterations on a large SRAM ([r4 oracle, 3.5](sources/r4/oracle/REPORT.md#35-bypass)).
- A restart-free trapezoid opened by one TR-BDF2 step after each edge: 0.96 to 1.36x fewer steps, up to 8% more iterations (prototype, [round 2, A9](sources/lead/RESEARCH-challengers-v2.md#a9-tr-bdf2-with-a-commitrollback-protocol-weakened-the-protocol-stands-the-speed-claim-does-not-survive-matched-accuracy)).

## Open

1. **One evaluation call a wave** (NG-Wave): FIDELITY's W7, x0.62 argued, dropped from PLAN without a line. The memo helps repeated stages, random logic keeps the loss.
2. **Blocks of one wave on several cores** (NG-Par): independent, never counted.
3. **One card family** (R4-Card): every number above is one BSIM4 card pair.
4. **No extracted design** has ever been compared. Mesh transients are cases since the bug that failed them was fixed (RQ-38, DECISIONS SC6).
5. **The busy set has never run on real cores or against OpenMP**, and PLAN has no estimate for it. Replay gains 1.4 to 2x there, not 200.
6. **The sweeps miss 3x on one worker even after the new starts** (0.71 and 0.59x): the model is 86% of the time.
7. **The samplers' start loses**: 23 iterations against 22 with the wave order, 31 evaluations a transistor (branch `start`). Junction start may cure it.
8. **ngspice itself is up to 67 mV from the fine run** on `sram_100` where the core was 22 mV before the step bound was matched to ngspice's. Now that the grids are equal the core should show the same 67 mV (not re-measured). Nobody has said which one the owner wants.

*Contradictions.* `ac_amp_100` is 0.73x in the first table and 3.2x later: segments of 64 frequencies and one width rule (PA6) came between. `op_mesh_1k` needs 50 iterations in one table and 41 in the next, before the torn start made it 2.

## Where it lives in the code

`research/vs-ngspice/` (`compare.py` writes both inputs, `driver.zig`, `reference.py`, `table.py`, logs per case), `research/multicore/` (container, pool probe, runs), `tests/ngspice_transient.zig` and `tests/fixtures/` (four decks in the merge tier). State: built; the rerun on 16 and 32 real cores is PLAN step 6.

Verdicts: [against ngspice](verdicts/13-against-ngspice.md).

## References

- ngspice 45.2 source, commit 724dc77 (read: `cktload.c`, `cktop.c`, `dctran.c`, `b4ld.c`, `klusmp.c`; [r4 oracle, Sources](sources/r4/oracle/REPORT.md#sources)).
- Nagel, SPICE2, UCB/ERL M520, May 1975 (index only): the stamps and the step control ngspice inherits.
- Davis and Palamadai Natarajan's KLU is the opponent's solver; its paper is topic 06's.
