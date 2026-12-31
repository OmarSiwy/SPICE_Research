# Is the core faster than ngspice? Measured on this machine

**No time against a rival before its waveform has been looked at.** `compare.py` and `fastest.py` refuse a pair in which one run moves a watched node less than half as far as the other (`compare.py check`).

**No single factor holds.** On the same circuits, BSIM4 cards, tolerances and analyses, with the answers agreeing, the core ranges from 10x slower (a 1,024-point DC sweep) to 10x faster (the cold operating point of a 10,000-transistor chain). In transient time stepping, the bulk of real work, it runs at 0.52 to 0.92 of ngspice's speed on one worker and 0.52 to 1.14 on two. Whole transients, operating point included, turn faster only at size: 1.39x on one worker and 1.72x on two for 2,000 transistors with RC wires, and 0.79x and 1.40x for a 10,000-transistor chain, largely because ngspice's own operating point is slow there.

**Setup.** ngspice side:

- ngspice 45.2 from round 4 (KLU, no OpenMP) and its C BSIM4 (LEVEL=54).
- `.options klu` (this build defaults to Sparse 1.3); every other option at its default: reltol 1e-3, abstol 1e-12, vntol 1e-6, chgtol 1e-14, trtol 7, trapezoid, bypass off.

Core side:

- The core at `bedcaed`, built `-Drelease`.
- VerA's `bsim4va` on the bench's cards, with `core.Accuracy` at the same defaults.
- The planner priced on the bench's machine file.

Method:

- One description per case (`compare.py`) writes both inputs. Every transistor is round 4's inverter cell.
- Seven fresh processes per simulator, interleaved.
- Each program's own clock: ngspice's "Total analysis time" (setup, temperature, analysis) against the core's circuit build plus `run.run` (plan, symbolic, solve). No parsing on either side.

Machine: Xeon at 2.30 GHz, 2 vCPUs shown as two cores. Earlier rounds measured them as one shared core; here a second worker gained at most 1.77x. Load average 0.1 to 1.3, the benchmark itself.

## 1. The table

Ratio = ngspice time / core time (above 1: the core is faster). Medians in ms; every run is in `logs/<case>.json`, ranges in `logs/tables.md`.

| Case | Transistors; unknowns | ngspice | core 1w | core 2w | Ratio 1w; 2w | Answers; counts | Rests on |
|---|---|---|---|---|---|---|---|
| `op_chain_100` | 100; 54 | 2.02 | 2.21 | 2.12 | 0.92; 0.95 | 7.9e-15 V; iterations 30 vs 2 | P4 pass + 2 Newton: 9 evaluations a transistor vs 31 |
| `op_chain_1k` | 1,000; 504 | 63.5 | 20.9 | 20.8 | 3.0; 3.0 | 4.4e-16 V; 101 (gmin) vs 2 | 9 vs 102 |
| `op_chain_10k` | 10,000; 5,004 | 2,423 | 250 | 232 | 9.7; 10.5 | 4.4e-16 V; 412 (gmin) vs 2 | 9 vs 413 |
| `tran_chain_100` | 100; 54 | 40.2 | 75.1 | 74.9 | 0.54; 0.54 | 1.9e-11 V; same 232 points, 0 rejected, 589 iterations | 822 vs 589 evaluations a transistor; 864 vs 577 ns each |
| `tran_chain_1k` | 1,000; 504 | 520 | 773 | 742 | 0.67; 0.70 | same | as above; ngspice's OP 12% of its run |
| `tran_chain_10k` | 10,000; 5,004 | 7,638 | 9,658 | 5,470 | 0.79; 1.40 | same | ngspice's OP 33%; second worker 1.77x |
| `tran_post_200` | 200 + 990 RC; 1,094 | 121 | 151 | 157 | 0.80; 0.77 | 7.8e-12 V; same 232 / 0 / 476 | 709 vs 476 evaluations |
| `tran_post_2k` | 2,000 + 9,990 RC; 10,994 | 2,308 | 1,657 | 1,344 | 1.39; 1.72 | same | ngspice's OP 35%; core's non-device work half of ngspice's |
| `dc_sweep_64` | 100; 54 | 14.6 | 68.7 | 61.3 | 0.21; 0.24 | 1.5e-4 V; differ by design | ngspice warm, 3.5 evaluations a transistor a point; core cold lanes, 9.0 |
| `dc_sweep_1024` | 100; 54 | 134 | 1,386 | 856 | 0.10; 0.16 | 3.7e-4 V; differ by design | 2.1 vs 9.1 |
| `ac_cs_1001` | 1; 5 | 0.88 | 0.40 | 0.55 | 2.2; 1.6 | 5.6e-12 relative | fixed costs |
| `ac_amp_100` | 100 + 100 R; 104 | 17.9 | 24.5 | 15.4 | 0.73; 1.17 | 4.5e-8 relative | complex factors 12.9 ms vs KLU's 4.5 |
| `op_mesh_1k` | 1,152 + 4,416 R; 3,940 | 183 | 681 | 662 | 0.27; 0.28 | 2.3e-13 V; 26 vs 50 iterations | iterations; 11.5 ms a factor vs KLU's 4.3 |

Tolerances, all met:

- **Operating points:** within ngspice's acceptance on every node (reltol |v| + vntol; the worst is 8e-8 of it).
- **Waveforms and sweeps:** within 1.2 mV.
- **AC:** within 1e-3 relative.
- **Transient steps:** each transient takes ngspice's accepted points, rejections and iterations exactly.
- **Workers:** one and two workers are bitwise equal.

The sweeps' 0.15 to 0.37 mV lie at the switching threshold, where 50 stages of gain magnify Newton's stopping point. Operating points and sweeps iterate differently by design (P4's start; cold lanes against warm continuation), so those ratios compare native methods; section 4 has like-for-like rows.

## 2. Where the core wins, and why

- **Cold operating points of chains.** The planner picks P4: one stage-order pass and 2 Newton iterations, 9 evaluations a transistor. ngspice's `CKTop` takes 31, then 102 and 413 under dynamic gmin stepping after a singular first factor. The algorithm is the win. On ngspice's ladder the core runs at 0.28 to 0.89.
- **Work outside the model.** In `tran_post_2k` the core's time loop spends 441 ms outside device evaluation. ngspice spends 838 ms outside BSIM4: restamping 9,990 R and C every iteration, factoring, truncation and output.
- **A second worker.** It splits evaluation: `tran_chain_10k` drops from 9.66 to 5.47 s. ngspice has no counterpart.
- **Lanes do not win.** VerA's BSIM4 takes one point per call (DECISIONS M7, request 44), so sweep lanes run at width 1.

## 3. Where it loses, and why

- **BSIM4 per evaluation.** Core: one probe run per case. ngspice: round 4's instrumented binary, whose `DEVload` timer includes stamps.

  | Mode | ngspice C BSIM4 | Core VerA BSIM4 (`evaluate`) | Same `.va` via ngspice's OSDI |
  |---|---|---|---|
  | DC, chains, ladder pinned | 466-512 ns | 951-1,155 ns, plus 150 ns of assembly | 2,217-2,459 ns |
  | Transient | 577-695 ns | 722-935 ns | aborts |

- **More evaluations a step.** The core evaluates every device once more per accepted step: 822 = 589 + 233 a transistor against ngspice's 589, and 709 against 476 post-layout. ngspice reuses the last iteration's charges. On every chain the core's evaluation alone (0.07, 0.65, 7.7 s) exceeds ngspice's whole time loop (0.04, 0.46, 5.1 s).
- **Sweeps.** ngspice warm-starts each point (2.1 to 3.5 evaluations a transistor). The core solves each lane cold (9.0 to 9.1, at 1,050 to 1,250 ns). The warm start is request 31.
- **Meshed operating point.** The core takes 50 Newton iterations to ngspice's 26. Each factor costs 11.5 ms (9.9 M pairs at 1.16 ns) against KLU's 4.3 ms. P4 adds 10 iterations over the pinned ladder (681 vs 483 ms). Pinned nested dissection takes 1,165 ms, N2 764 ms.
- **AC at 100 transistors.** Complex factor and solve take 12.9 + 4.9 ms against KLU's 4.5 + 2.5 ms. ngspice reloads every device per frequency (8.0 ms) and still wins on one worker.

## 4. Like for like, size, and what is not comparable

| Row | 100 | 1k | 10k |
|---|---|---|---|
| OP on ngspice's ladder (`initialiser=continuation`): ratio, iterations | 0.28, 61 | 0.51, 106 | 0.89, 184; mesh 0.38, 40 |
| Transient time loop alone, OP removed on both sides, ratio 1w; 2w | 0.52; 0.52 | 0.60; 0.63 | 0.54; 0.95; post-layout 0.75; 0.72 (200), 0.92; 1.14 (2k) |

With size:

- Operating points climb from 0.92 to 9.7 with ngspice's iteration count.
- Chain transients go from 0.54 to 0.79 on one worker and to 1.40 on two, while their time loop alone stays near 0.55 on one worker.
- Sweeps fall from 0.21 to 0.10 as points grow.

Not comparable:

- **Parsing.** The core reads no netlist; ngspice's parse (2 to 208 ms) is logged, outside every ratio.
- **Two workers.** No ngspice counterpart.
- **Evaluation costs.** ngspice's per-evaluation figures include stamps (and charge integration in a transient); the core's `evaluate` excludes stamps.
- **ngspice through OSDI.** The same `.va` is unusable here:
  - `op_chain_100` takes 55 ms (27x the C model, 155 iterations) and agrees to 7.9e-15 V.
  - `op_chain_1k` "completes" with node `o474` at 1.3e39 V.
  - `tran_chain_100` aborts ("Timestep too small", initial point).
  - Its binary was built from the instrumented tree.
- **The development path** (ReleaseFast, model library) matches the release within spread:

  | Case | Development, ms | Release, ms |
  |---|---|---|
  | `op_chain_100` | 2.15 | 2.21 |
  | `op_chain_1k` | 20.6 | 20.9 |
  | `tran_chain_1k` | 771 | 773 |

## 5. Findings for the core (evidence in the logs; nothing changed)

1. One device evaluation per accepted step beyond Newton's: 28% of a transient's evaluations.
2. The planner picks P4 on the meshed operating point, where the ladder is 1.4x faster (`op_mesh_1k.json`, `core_1` against `core_1_continuation`).
3. On the pinned ladder, plain Newton gives up after 2 to 3 iterations on every chain (`gmin plain=2`), where ngspice's converges in 30 at 100 transistors. The likely cause, not verified, is the all-zero start against ngspice's `MODEINITJCT`.
4. Symbolic analysis takes 69 of the 250 ms of the 10k operating point; KLU's reorder takes 1.1 ms.
5. VerA's BSIM4 costs 2 to 2.5x the C model per DC evaluation, which bounds every BSIM4 row (request 44).

## 6. Reproduce

From `research/vs-ngspice/`, run `./build.sh` once: it builds three drivers from the core's own graph through a path dependency (no core edit) and the OSDI library, about 6 minutes on a warm cache. Then:

```sh
python3 -I compare.py op_chain_100 runs=7 +development +osdi
python3 -I compare.py op_chain_1k runs=7 +development +osdi
python3 -I compare.py op_chain_10k runs=7
python3 -I compare.py tran_chain_100 runs=7 +osdi
python3 -I compare.py tran_chain_1k runs=7 +development
python3 -I compare.py tran_chain_10k runs=7
python3 -I compare.py tran_post_200 runs=7
python3 -I compare.py tran_post_2k runs=7
python3 -I compare.py dc_sweep_64 runs=7
python3 -I compare.py dc_sweep_1024 runs=7
python3 -I compare.py ac_cs_1001 runs=7
python3 -I compare.py ac_amp_100 runs=7
python3 -I compare.py op_mesh_1k runs=7 +pin:ordering=nested_dissection +pin:linear=torn_krylov
python3 -I table.py > logs/tables.md
```

## 7. The busy set, before the round-5 work (`logs/step0`)

The thirteen cases above are quiet: a pulse walks down a chain and most transistors stand still. These keep most of theirs moving. Core at `debfe13` (the audits' bugs fixed, nothing sped up), ngspice 45.2 without OpenMP, medians of 7 interleaved runs (3 at 10,000 transistors, on the meshes and on `tran_chain_10k`), 2 shared vCPUs: spreads of 10 to 40% on the longer rows, in the records.

- `ring_*`: free-running rings of 21 to 31 stages behind an enabling NAND. `logic_*`: random NAND, NOR and inverter layers from eight clocks. `sram_*`: a 6T array, precharged, read, written. `sampler_*`: transmission gates, followers, StrongARM comparators and latches, a switching analog block.
- `*_shuffled`: the same circuit with every node and element declared in a random order, as an extractor writes it.
- `logic_*` and `sram_*` watch 15 to 24 nodes that swing over more than half the supply (`watch_swinging`).
- Where the grids differ, both simulators are judged against ngspice at 1 ps steps with tolerances a tenth (`reference.py`).

| Case | Transistors; unknowns | ngspice | core 1w | core 2w | Ratio 1w; 2w | Accepted; rejected; iterations, ngspice / core | Worst error against the fine run, ngspice / core |
|---|---|---|---|---|---|---|---|
| `ring_100` | 92; 50 | 35.4 | 77.7 | 66.6 | 0.46; 0.53 | 214; 0; 507 / 214; 0; 507 | same grid, 1e-07 V apart |
| `ring_1k` | 972; 490 | 458 | 701 | 727 | 0.65; 0.63 | 214; 0; 507 / 215; 1; 517 | 1.0e-02 / 1.0e-02 V |
| `ring_10k` | 10,044; 5,026 | 4,069 | 5,834 | 3,370 | 0.70; 1.21 | 114; 0; 268 / 115; 1; 283 | 1.0e-02 / 1.0e-02 V |
| `logic_100` | 98; 67 | 76.9 | 146 | 147 | 0.53; 0.52 | 420; 1; 1110 / 431; 11; 1165 | 4.2e-02 / 4.2e-02 V |
| `logic_1k` | 1,046; 541 | 1,210 | 1,962 | 2,064 | 0.62; 0.59 | 417; 5; 1180 / 444; 25; 1297 | 2.1e-02 / 1.8e-02 V |
| `logic_10k` | 10,444; 5,240 | 15,752 | 12,377 | 9,321 | 1.27; 1.69 | 102; 0; 286 / 121; 11; 355 | 9.8e-03 / 9.8e-03 V |
| `sram_100` | 92; 44 | 22.6 | 50.1 | 49.3 | 0.45; 0.46 | 141; 3; 352 / 149; 8; 400 | 6.7e-02 / 2.2e-02 V |
| `sram_1k` | 1,032; 366 | 334 | 522 | 501 | 0.64; 0.67 | 142; 3; 346 / 150; 9; 378 | 5.5e-02 / 1.6e-02 V |
| `sram_10k` | 10,216; 3,454 | 7,299 | 7,271 | 5,562 | 1.00; 1.31 | 142; 3; 341 / 148; 5; 354 | 3.1e-02 / 3.1e-02 V |
| `sampler_100` | 104; 66 | 48.5 | 96.9 | 95.2 | 0.50; 0.51 | 259; 0; 625 / 265; 6; 651 | 1.4e-02 / 1.0e-02 V |
| `sampler_1k` | 962; 528 | 599 | 937 | 893 | 0.64; 0.67 | 259; 0; 662 / 267; 12; 707 | 1.8e-02 / 8.0e-03 V |
| `sampler_10k` | 9,620; 5,190 | 8,130 | 6,944 | 5,015 | 1.17; 1.62 | 129; 0; 311 / 137; 6; 342 | 1.8e-02 / 7.9e-03 V |
| `tran_post_200_shuffled` | 200; 1,094 | 118 | 154 | 157 | 0.77; 0.76 | 232; 0; 476 / 232; 0; 476 | same grid, 8e-12 V apart |
| `op_mesh_1k` | 1,152; 3,940 | 186 | 563 | 580 | 0.33; 0.32 | 26 / 41 | 2e-13 V apart |
| `op_mesh_1k_shuffled` | 1,152; 3,940 | 272 | 2,420 | 2,326 | 0.11; 0.12 | 33 / 61 | 1e-11 V apart |
| `op_chain_100` | 100; 54 | 2.79 | 2.84 | 2.7 | 0.98; 1.03 | 30 / 2 | 8e-15 V apart |
| `op_chain_1k` | 1,000; 504 | 82.9 | 26.7 | 24.7 | 3.10; 3.36 | 101 / 2 | 4e-16 V apart |
| `op_chain_10k` | 10,000; 5,004 | 3,002 | 261 | 231 | 11.49; 13.00 | 412 / 2 | 4e-16 V apart |
| `tran_chain_100` | 100; 54 | 40.1 | 73.8 | 73.7 | 0.54; 0.54 | 232; 0; 589 / 232; 0; 589 | same grid, 2e-11 V apart |
| `tran_chain_1k` | 1,000; 504 | 535 | 802 | 808 | 0.67; 0.66 | 232; 0; 589 / 232; 0; 589 | same grid, 2e-11 V apart |
| `tran_chain_10k` | 10,000; 5,004 | 8,931 | 10,325 | 6,414 | 0.87; 1.39 | 232; 0; 589 / 232; 0; 589 | same grid, 2e-11 V apart |
| `tran_post_200` | 200; 1,094 | 121 | 147 | 161 | 0.82; 0.75 | 232; 0; 476 / 232; 0; 476 | same grid, 8e-12 V apart |
| `tran_post_2k` | 2,000; 10,994 | 2,325 | 1,685 | 1,556 | 1.38; 1.49 | 232; 0; 476 / 232; 0; 476 | same grid, 8e-12 V apart |
| `dc_sweep_64` | 100; 54 | 14.7 | 28.3 | 19.8 | 0.52; 0.74 | 226 / 236 | same grid, 4e-06 V apart |
| `dc_sweep_1024` | 100; 54 | 133 | 269 | 145 | 0.50; 0.92 | 2141 / 2166 | same grid, 8e-05 V apart |
| `ac_cs_1001` | 1; 5 | 0.895 | 0.385 | 0.414 | 2.33; 2.16 | - | 6e-12 relative apart |
| `ac_amp_100` | 100; 104 | 17.7 | 5.61 | 5.31 | 3.16; 3.34 | - | 5e-06 relative apart |

**The core leaves ngspice's grid on every busy case but `ring_100`**: up to 19% more points and 24% more iterations (`logic_10k`). It bounds the step on each row's summed charge, ngspice on each device's own (docs/DECISIONS.md SC1). The thirteen quiet cases cannot see it.

## 8. The step bounded on the devices' own charges (docs/DECISIONS.md SC1 to SC3)

**The cause, proven.** Both simulators logged the bound of every attempt: a copy of ngspice with a log in `cktterr.c` and `ckttrunc.c` (`logs/step-control/ngspice-steplog.patch`; it changes no number) and a build of the core that printed both of its bounds. Five cases, 1,260 attempts, each at the same time and step in both. The bound from the devices' charges equals ngspice's within 0.1% on 1,184; on the other 76 both exceed 1 ns, a hundred steps, and bind nothing. The bound from the rows' sums is off on 1,254.

`sram_100`, every attempt where the row sum gives the wrong verdict (all 142 in `logs/step-control/bounds_sram_100.tsv`); a step stands when its bound exceeds 0.9 of it:

| Time, ps | Step, ps | Order | ngspice | Devices' charges | Row sums |
|---|---|---|---|---|---|
| 271.00 | 1.000 | 1 | 1.1661, accept | 1.1661 | 0.4860, reject |
| 301.00 | 1.000 | 1 | 0.8124, reject | 0.8124 | 1.3049, accept |
| 640.70 | 0.697 | 1 | 0.9506, accept | 0.9506 | 0.5740, reject |
| 695.00 | 8.000 | 2 | 7.4499, accept | 7.4499 | 5.4733, reject |
| 990.69 | 0.690 | 1 | 0.9495, accept | 0.9495 | 0.5716, reject |

**The other candidates.** The first step (untested in both), the landing on an edge, the order's promotion, the tolerance on the previous current and the start of the history all agree: any difference would have parted the 1,260 attempts.

**Counts**, points; rejected; iterations. The operating points, sweeps and AC cases do not step and are unchanged by it.

| Case | ngspice | Core before | Core after |
|---|---|---|---|
| `ring_100` | 214; 0; 507 | 214; 0; 507 | 214; 0; 507 |
| `ring_1k` | 214; 0; 507 | 215; 1; 517 | 214; 0; **509** |
| `ring_10k` | 114; 0; 268 | 115; 1; 283 | 114; 0; **273** |
| `logic_100` | 420; 1; 1110 | 431; 11; 1165 | 420; 1; 1110 |
| `logic_1k` | 417; 5; 1180 | 444; 25; 1297 | 417; 5; **1185** (1180 at `fe3764f`) |
| `logic_10k` | 102; 0; 286 | 121; 11; 355 | 102; 0; 286 |
| `sram_100` | 141; 3; 352 | 149; 8; 400 | 141; 3; **355** (357 at `fe3764f`) |
| `sram_1k` | 142; 3; 346 | 150; 9; 378 | 142; 3; 346 |
| `sram_10k` | 142; 3; 341 | 148; 5; 354 | 142; 3; 341 |
| `sampler_100` | 259; 0; 625 | 265; 6; 651 | 259; 0; 625 |
| `sampler_1k` | 259; 0; 662 | 267; 12; 707 | 259; 0; 662 |
| `sampler_10k` | 129; 0; 311 | 137; 6; 342 | 129; 0; 311 |
| `tran_chain_100`, `1k`, `10k` | 232; 0; 589 | 232; 0; 589 | 232; 0; 589 |
| `tran_post_200`, shuffled, `2k` | 232; 0; 476 | 232; 0; 476 | 232; 0; 476 |

**The iterations left over are not step control.**

- `sram_100` (3 to 5) and `logic_1k` (0 to 5, both with the start's last digits): not a limiter's work, as this report first said, but rounding: a bulk the limiter rebuilt without moving it (docs/DECISIONS.md SC6). With that fixed they take 352 and 1,180, ngspice's counts.
- `ring_1k` (2) and `ring_10k` (5): a source current at rest, near `abstol`. With the core's continuation ladder pinned instead of the wave-order start, 507 and 269: the start's last digits decide. The one left at 10k is not explained.

## 9. What each grid costs and what it is worth

Every busy case against ngspice at 1 ps steps with tolerances a tenth (`reference.py`; every line in `logs/step-control/reference.txt`). That reference is within 0.8 mV of one at 0.25 ps on `sram_100`, `ring_100` and `sampler_100`, 2 mV at `sram_100`'s peak. Core before is `90ee4a2` (each row's summed charge), core now `fe3764f` (each device's own).

**Core now makes ngspice's error, to 0.1 mV on all twelve.** Shift: the one move in time, in ps, that fits the run's points on that edge best (positive: late); left: the mV that remain. "Level": under three of the run's points on the edge, so nothing says it moved. Edges: the largest shift, in ps, of any watched edge that swings over half the supply and through it.

| Case | Core | Worst error, mV | Shift | Left | Edges |
|---|---|---|---|---|---|
| `ring_100` | now, and ngspice | 10.4 at `r0s0`, 65 ps | +0.12 | 9.2 | -0.62 |
| `ring_100` | before | 10.4 at `r0s0`, 65 ps | +0.12 | 9.2 | -0.62 |
| `ring_1k` | now, and ngspice | 10.4 at `r0s0`, 65 ps | +0.12 | 9.2 | -0.62 |
| `ring_1k` | before | 10.4 at `r0s0`, 65 ps | +0.12 | 9.2 | -0.62 |
| `ring_10k` | now, and ngspice | 10.4 at `r0s0`, 65 ps | +0.12 | 9.2 | -0.62 |
| `ring_10k` | before | 10.4 at `r0s0`, 65 ps | +0.12 | 9.2 | -0.62 |
| `logic_100` | now, and ngspice | 42.0 at `g1_3_x`, 1485 ps | level | 42.0 | +2.28 |
| `logic_100` | before | 42.0 at `g1_3_x`, 1485 ps | level | 42.0 | +2.29 |
| `logic_1k` | now, and ngspice | 20.6 at `g0_20_x`, 900 ps | -0.74 | 0.7 | -2.08 |
| `logic_1k` | before | 18.3 at `g1_13_x`, 1070 ps | -0.37 | 0.2 | -1.60 |
| `logic_10k` | now, and ngspice | 9.8 at `g0_82`, 350 ps | -0.25 | 0.0 | -0.62 |
| `logic_10k` | before | 9.8 at `g0_82`, 352 ps | -0.25 | 0.0 | -0.40 |
| `sram_100` | now, and ngspice | 66.6 at `bl0`, 695 ps | -0.57 | 53.6 | -0.57 |
| `sram_100` | before | 21.9 at `wl1`, 720 ps | -0.63 | 0.5 | -0.63 |
| `sram_1k` | now, and ngspice | 55.5 at `bl9`, 695 ps | -0.60 | 44.6 | -0.78 |
| `sram_1k` | before | 16.1 at `bl9`, 695 ps | -0.16 | 13.7 | -0.59 |
| `sram_10k` | now, and ngspice | 31.1 at `bl10`, 695 ps | -0.65 | 24.9 | -1.01 |
| `sram_10k` | before | 31.1 at `bl10`, 695 ps | -0.65 | 24.9 | -0.82 |
| `sampler_100` | now, and ngspice | 13.8 at `t2`, 265 ps | level | 13.8 | - |
| `sampler_100` | before | 10.1 at `t2`, 1765 ps | level | 10.1 | - |
| `sampler_1k` | now, and ngspice | 18.5 at `t18`, 265 ps | level | 18.5 | - |
| `sampler_1k` | before | 8.0 at `t18`, 266 ps | level | 8.0 | - |
| `sampler_10k` | now, and ngspice | 18.3 at `t185`, 265 ps | level | 18.3 | - |
| `sampler_10k` | before | 7.9 at `t185`, 266 ps | level | 7.9 | - |

The logic errors at 1k and 10k are shifts almost whole. The SRAM's is mostly a level: one 8 ps step goes over the peak of a bitline, and the edge after it comes 0.6 ps early. The others are levels.

**A more careful grid** is `trtol`, the bound on a step's truncation error (7 by default in both). ngspice ran it here, since the core steps as ngspice does; the core has the option and was not run at it. Points; rejected; iterations (against `trtol` 7); worst error in mV:

| Case | `trtol` 7 | `trtol` 3.5 | `trtol` 1 | Core before |
|---|---|---|---|---|
| `ring_100` | 214; 0; 507; 10.4 | 214; 0; 507; 10.4 | 217; 3; 523 (+3%); 7.5 | 214; 0; 507; 10.4 |
| `ring_1k` | 214; 0; 507; 10.4 | 214; 0; 507; 10.4 | 217; 3; 523 (+3%); 7.5 | 215; 1; 517 (+2%); 10.4 |
| `ring_10k` | 114; 0; 268; 10.4 | 114; 0; 268; 10.4 | 117; 3; 282 (+5%); 7.5 | 115; 1; 283 (+6%); 10.4 |
| `logic_100` | 420; 1; 1110; 42.0 | 424; 6; 1130 (+2%); 42.0 | 475; 52; 1372 (+24%); 33.0 | 431; 11; 1165 (+5%); 42.0 |
| `logic_1k` | 417; 5; 1180; 20.6 | 433; 16; 1252 (+6%); 20.6 | 547; 76; 1664 (+41%); 23.4 | 444; 25; 1299 (+10%); 18.3 |
| `logic_10k` | 102; 0; 286; 9.8 | 107; 7; 319 (+12%); 10.3 | 121; 15; 373 (+30%); 7.0 | 121; 11; 355 (+24%); 9.8 |
| `sram_100` | 141; 3; 352; 66.6 | 152; 9; 394 (+12%); 17.8 | 181; 20; 492 (+40%); 4.4 | 149; 8; 400 (+14%); 21.9 |
| `sram_1k` | 142; 3; 346; 55.5 | 154; 9; 393 (+14%); 17.3 | 187; 21; 491 (+42%); 3.4 | 150; 9; 378 (+9%); 16.1 |
| `sram_10k` | 142; 3; 341; 31.1 | 162; 14; 408 (+20%); 11.4 | 189; 24; 484 (+42%); 2.8 | 148; 5; 354 (+4%); 31.1 |
| `sampler_100` | 259; 0; 625; 13.8 | 259; 1; 625; 13.8 | 293; 18; 739 (+18%); 3.8 | 265; 6; 651 (+4%); 10.1 |
| `sampler_1k` | 259; 0; 662; 18.5 | 259; 1; 659 (-0%); 18.5 | 299; 17; 790 (+19%); 6.5 | 267; 12; 707 (+7%); 8.0 |
| `sampler_10k` | 129; 0; 311; 18.3 | 129; 0; 311; 18.3 | 143; 8; 360 (+16%); 5.4 | 137; 6; 342 (+10%); 7.9 |

The rows' bound was more accurate on `sram_100`, `sram_1k` and the samplers, and barely on `logic_1k`; on the others it took up to 24% more iterations for the same worst error. It is not a setting: nothing about it says where it will be careful. `trtol` 1 lowers the worst error on every case but `logic_1k`, for 3 to 42% more iterations.

**Recommendation** (docs/DECISIONS.md SC5, pending the owner's word): ngspice's grid stays the default, and who needs more care lowers `trtol`.

## 10. Supply meshes under a switching input

`compare.py`'s `pulsed_mesh`: inverters on two RC meshes (0.5 ohm, 20 fF a point; `mesh_16_stiff` 0.005 ohm), rails that no source holds. All four failed until docs/DECISIONS.md SC6. Points; rejected; iterations:

| Case | Transistors | ngspice | Core before | Core now |
|---|---|---|---|---|
| `mesh_16` | 32 | 120; 0; 278 | failed at 39; 20; 316 | 120; 0; 278 |
| `mesh_16_stiff` | 32 | 120; 0; 276 | failed at 47; 23; 370 | 120; 0; 276 |
| `mesh_100` | 128 | 120; 0; 267 | failed at 51,884; 17,301; 377,587 | 120; 0; 267 |
| `mesh_600` | 648 | 120; 0; 269 | failed at 1,840; 620; 14,521 | 120; 0; 269 |

Counted at `5d86465` on an x86-64 server; no time was taken.

## 11. How far each simulator is from the truth

`accuracy.py`, 2026-12-22, the core at `666c309`, the 1k and 10k cases at `f94af3e`, those without a time step at `5ce0d72` (the driver; ngspice's point is its default at one step at a time). Records in `logs/accuracy/`. The truth is a closed form, or a fifth-order integrator of our own on the model's charges and currents (`exact.py`), or both simulators refined to a step of zero (`truth.py`). The refined two agree within 2.4 nV on the cases below, but for `logic_100_m4` (2.2 uV), `mesh_16_stiff` (1.5), `sram_10k` (0.93), `tran_chain_10k` (0.62), `tran_post_2k` (0.11) and `tran_chain_1k` (0.08); "sure to" is wider, since it also asks how far the last halving moved each.

In ten lines (the defaults; a tenth of the error by the cheapest of the settings tried, in Newton iterations against the default's):

| Case | Core, worst; rms | ngspice, worst; rms | A tenth of it costs |
|---|---|---|---|
| `op_chain_10k` | 2e-16; 2e-17 V | 4e-16; 3e-16 V | exact already |
| `op_mesh_1k_shuffled` | 1.0e-13; 5.8e-14 V | 1.3e-11; 4.6e-13 V | exact already |
| `dc_sweep_1024` | 0.0087; 0.00014 mV | 0.37; 0.0063 mV | x0.96 (`sweep=cold`: 1.2e-6 mV) |
| `ac_amp_100` | 1.4e-11 of the magnitude | 1.5e-11 | exact already |
| `tran_chain_10k` | 6.61; 1.50 mV | 6.61; 1.50 mV | x2.8 |
| `tran_post_2k` | 2.28; 0.72 mV | 2.28; 0.72 mV | not reached: a 7th for x3.5 |
| `ring_10k` | 10.8; 1.79 mV | 10.8; 1.79 mV | x3.1 |
| `logic_10k` | 9.99; 0.91 mV | 9.99; 0.91 mV | x2.1 |
| `sram_10k` | 31.9; 3.44 mV | 31.9; 3.44 mV | x1.6 |
| `sampler_10k` | 18.9; 1.13 mV | 18.9; 1.13 mV | x2.9 |

**On the same steps neither is more accurate.** The worst errors are equal to five digits on every transient. **Nearly all of the error is the steps' length.** The updated point (docs/DECISIONS.md SC7) takes Newton's part from up to 1,500 uV to at most 0.32 uV (`tran_post_2k`; 0.06 elsewhere) and hardly moves the total: the root mean square falls 5% on the two smaller rings and 2% on `one_transistor`, and moves by about 1% or less elsewhere.

**Two rows were worse in the core, and are not now** (docs/DECISIONS.md SC8). `dc_sweep_1024` was 0.93 mV off to ngspice's 0.37, `ac_amp_100` 5.4e-6 of the magnitude to 1.5e-11. The core dropped the update it had just computed: it starts nearer its answer than ngspice does, stops at the first iterate the test allows, and published the point before it. With the update kept the sweep is 0.0087 mV off and the amplifier 1.4e-11, for the same iterations. On all nine cases without a time step the core is now no further from the truth than ngspice, worst and root mean square, or both are inside the truth's own doubt. The other analyses at an operating point follow it.

**What a tenth of the error costs**: a quarter of the longest step on most cases, 2 to 3.4 times the iterations; `reltol` 1e-4 where the truncation test sets the steps (`sram_100`, 1.6 times). `reltol` alone does nothing where the longest step rules. Neither setting reaches a tenth on `tran_post`, `logic_1k`, `rc` and `ladder_20`: a quarter of the step divides their error by 3 to 8.

**The bug detector finds nothing.** Where the two part by more than 1 nV, it is at one steep step, in Newton's last iterate: solved equally far they are 2.5 nV apart or less, 8.9 on `sram_10k`. On `mesh_600` it did report a difference, of 0.3 mV, and that was the reference: at 1e4 times tighter and its own iteration limits ngspice fails on every one of its ladders and starts from an unsolved point. Its solved runs now have 1,000 iterations; with them the two starts are 1.4e-13 V apart. Run again so at `6123948`, it agrees: 2.7e-11 V apart with both solved.

Worst error in mV; its root mean square over time in mV; the largest delay error of an edge in ps.

| Case | Truth sure to, uV | Worst at | ngspice | Core, ngspice's point | Core, updated point | Closer |
|---|---|---|---|---|---|---|
| `tran_chain_100` | 5 (both simulators refined) | `o0`, 1645 ps | 6.608; 1.5; +0.45 | 6.608; 1.5; +0.45 | 6.63; 1.51; +0.45 | neither |
| `tran_chain_1k` | 5 (both simulators refined) | `o0`, 1645 ps | 6.608; 1.5; +0.45 | 6.608; 1.5; +0.45 | 6.63; 1.51; +0.45 | neither |
| `tran_chain_10k` | 5 (both simulators refined) | `o0`, 1645 ps | 6.608; 1.5; +0.45 | 6.608; 1.5; +0.45 | 6.63; 1.51; +0.45 | neither |
| `tran_post_200` | 15 (both simulators refined) | `o0`, 1653 ps | 2.276; 0.719; +0.90 | 2.276; 0.719; +0.90 | 2.282; 0.727; +0.92 | neither |
| `tran_post_2k` | 15 (both simulators refined) | `o0`, 1653 ps | 2.276; 0.719; +0.90 | 2.276; 0.719; +0.90 | 2.282; 0.727; +0.92 | neither |
| `ring_100` | 0.97 (both simulators refined) | `r0s0`, 65 ps | 10.78; 1.41; +0.65 | 10.78; 1.41; +0.65 | 10.84; 1.34; +0.66 | neither |
| `ring_1k` | 0.97 (both simulators refined) | `r0s0`, 65 ps | 10.78; 1.41; +0.65 | 10.78; 1.41; +0.65 | 10.84; 1.34; +0.66 | neither |
| `ring_10k` | 0.51 (both simulators refined) | `r0s0`, 65 ps | 10.78; 1.79; +0.65 | 10.78; 1.79; +0.65 | 10.84; 1.81; +0.66 | neither |
| `logic_100` | 57 (both simulators refined) | `g1_3_x`, 1485 ps | 43.29; 3.43; +3.93 | 43.29; 3.43; +3.93 | 43.28; 3.47; +3.94 | neither |
| `logic_1k` | 1.5e+02 (both simulators refined) | `g0_20_x`, 900 ps | 20.92; 1.75; +1.92 | 20.92; 1.75; +1.92 | 20.92; 1.75; +1.92 | neither |
| `logic_10k` | 12 (both simulators refined) | `g0_82`, 350 ps | 9.986; 0.914; +0.66 | 9.986; 0.914; +0.66 | 9.989; 0.914; +0.66 | neither |
| `sram_100` | 15 (both simulators refined) | `bl0`, 695 ps | 68.75; 4.27; +0.57 | 68.75; 4.27; +0.57 | 68.75; 4.28; +0.57 | neither |
| `sram_1k` | 2.2 (both simulators refined) | `bl9`, 695 ps | 57.2; 3.76; +0.77 | 57.2; 3.76; +0.77 | 57.21; 3.77; +0.78 | neither |
| `sram_10k` | 22 (both simulators refined) | `bl10`, 695 ps | 31.88; 3.44; +1.05 | 31.88; 3.44; +1.05 | 31.88; 3.44; +1.05 | neither |
| `sampler_100` | 13 (both simulators refined) | `t2`, 265 ps | 14.31; 0.827; +0.21 | 14.31; 0.827; +0.21 | 14.32; 0.828; +0.21 | neither |
| `sampler_1k` | 29 (both simulators refined) | `t18`, 265 ps | 19.03; 1.22; +0.99 | 19.03; 1.22; +0.99 | 19.04; 1.22; +0.98 | neither |
| `sampler_10k` | 5.1 (both simulators refined) | `t185`, 265 ps | 18.87; 1.13; +0.79 | 18.87; 1.13; +0.79 | 18.88; 1.13; +0.79 | neither |
| `mesh_16` | 20 (both simulators refined) | `o0_0`, 645 ps | 5.866; 1.64; +0.47 | 5.866; 1.64; +0.47 | 5.878; 1.66; +0.47 | neither |
| `mesh_16_stiff` | 20 (both simulators refined) | `o0_0`, 645 ps | 5.864; 1.64; +0.47 | 5.864; 1.64; +0.47 | 5.876; 1.66; +0.47 | neither |
| `mesh_100` | 1.9 (both simulators refined) | `w0_2_3`, 855 ps | 3.46; 0.997; +0.43 | 3.46; 0.997; +0.43 | 3.472; 0.992; +0.43 | neither |
| `mesh_600` | 5.1 (both simulators refined) | `w2_2_0`, 845 ps | 3.439; 1.02; +0.42 | 3.439; 1.02; +0.42 | 3.472; 1.01; +0.43 | neither |
| `rc` | 1e-06 (closed form) | `out`, 625 ps | 2.699; 0.808; +0.07 | 2.699; 0.808; +0.07 | 2.699; 0.808; +0.07 | neither |
| `rlc` | 1e-06 (closed form) | `out`, 775 ps | 24.57; 12.3; +0.44 | 24.57; 12.3; +0.44 | 24.57; 12.3; +0.44 | neither |
| `ladder_20` | 1e-06 (closed form) | `n0`, 651 ps | 1.742; 0.313; +0.03 | 1.742; 0.313; +0.03 | 1.742; 0.313; +0.03 | neither |
| `one_transistor` | 0.021 (collocation) | `drain`, 635 ps | 10.48; 1.29; +1.41 | 10.48; 1.29; +1.41 | 10.21; 1.26; +1.41 | neither |
| `logic_100_m4` | 57 (both simulators refined) | `g1_3_x`, 1485 ps | 43.29; 3.43; +3.93 | 43.29; 3.43; +3.93 | 43.28; 3.47; +3.94 | neither |
| `tran_post_200_shuffled` | 15 (both simulators refined) | `o0`, 1653 ps | 2.276; 0.719; +0.90 | 2.276; 0.719; +0.90 | 2.282; 0.727; +0.92 | neither |

Where the error comes from, and the bug detector.

| Case | Steps' part, mV, ngspice; core | Newton's part, uV, ngspice; core; updated point | ngspice mode, V: own start; ngspice's; both solved | |
|---|---|---|---|---|
| `tran_chain_100` | 6.63; 6.63 | 181; 181; 0.0311 | 1.9e-11; 1.9e-11; 1.9e-11 | agrees |
| `tran_chain_1k` | 6.63; 6.63 | 181; 181; 0.0311 | 1.9e-11; 1.9e-11; 1.9e-11 | agrees |
| `tran_chain_10k` | 6.63; 6.63 | -; 181; 0.0311 | 1.9e-11; 1.9e-11; other steps | agrees |
| `tran_post_200` | 2.28; 2.28 | 37.6; 37.7; 0.000954 | 7.8e-12; 7.7e-12; 7.8e-12 | agrees |
| `tran_post_2k` | 2.28; 2.28 | 35.7; 37.6; 0.318 | 7.8e-12; 7.8e-12; 7.8e-12 | agrees |
| `ring_100` | 10.8; 10.8 | 1.5e+03; 1.5e+03; 0.0511 | 1.5e-07; 1.5e-07; 8.4e-11 | agrees |
| `ring_1k` | 10.8; 10.8 | 1.5e+03; 1.5e+03; 0.0511 | 1.5e-07; 8.5e-11; 8.4e-11 | agrees |
| `ring_10k` | 10.8; 10.8 | 92.1; 92; 0.0148 | 1.3e-07; 6.5e-12; 5.2e-12 | agrees |
| `logic_100` | 43.3; 43.3 | -; -; - | 1.1e-06; other steps; 2.5e-09 | agrees |
| `logic_1k` | 20.9; 20.9 | -; -; - | 6.0e-11; 5.3e-05; 6.0e-11 | agrees |
| `logic_10k` | 9.99; 9.99 | -; -; - | 2.1e-11; 2.7e-06; 2.1e-11 | agrees |
| `sram_100` | 68.8; 68.8 | -; -; - | 1.3e-08; 1.3e-08; 8.7e-12 | agrees |
| `sram_1k` | 57.2; 57.2 | -; -; - | 9.3e-12; 4.9e-11; 9.3e-12 | agrees |
| `sram_10k` | 31.9; 31.9 | -; -; - | 8.9e-09; 8.9e-09; 8.9e-09 | agrees |
| `sampler_100` | 14.3; 14.3 | 40.9; 40.9; 0.0089 | 8.9e-09; 7.5e-10; 1.7e-12 | agrees |
| `sampler_1k` | 19; 19 | 49.6; 49.6; 0.00859 | 8.6e-09; 1.7e-12; 1.9e-12 | agrees |
| `sampler_10k` | 18.9; 18.9 | 54.8; 54.8; 0.00682 | 6.7e-09; 2.6e-12; 2.2e-12 | agrees |
| `mesh_16` | 5.88; 5.88 | 605; 605; 0.0117 | 3.6e-11; 2.8e-09; 3.6e-11 | agrees |
| `mesh_16_stiff` | 5.88; 5.88 | 614; -; - | 3.7e-11; 2.8e-09; other steps | agrees |
| `mesh_100` | 3.47; 3.47 | -; 153; 0.000532 | 5.7e-11; 1.0e-09; other steps | agrees |
| `mesh_600` | 3.47; 3.47 | 145; 145; 0.000948 | 1.4e-07; 1.4e-07; 2.7e-11 | agrees |
| `rc` | 2.7; 2.7 | 0; 0; 6.66e-10 | 1.3e-15; 1.3e-15; 1.3e-15 | agrees |
| `rlc` | 24.6; 24.6 | 1.08e-13; 2.78e-11; 1.05e-07 | 2.1e-14; 2.1e-14; 2.1e-14 | agrees |
| `ladder_20` | 1.74; 1.74 | 0; 0; 6.22e-09 | 2.0e-14; 2.0e-14; 2.0e-14 | agrees |
| `one_transistor` | 10.2; 10.2 | 549; 549; 0.00439 | 1.6e-12; 1.6e-12; 1.6e-12 | agrees |
| `logic_100_m4` | 43.3; 43.3 | -; -; - | 1.1e-06; other steps; 2.4e-09 | agrees |
| `tran_post_200_shuffled` | 2.28; 2.28 | 37.6; 37.7; 0.000954 | 7.8e-12; 7.8e-12; 7.8e-12 | agrees |

What a smaller error costs: worst in mV; rms in mV; points; Newton iterations against the default. `c-ros3p` is another method (research/campaign/steps), counted on every node and not on the watched ones: its worst error as a share of ngspice's there, and its factors against ngspice's.

| Case | Default | `reltol` 1e-4 | A quarter of the longest step | Cheapest to a tenth of the worst error | `c-ros3p` |
|---|---|---|---|---|---|
| `tran_chain_100` | 6.608; 1.5; 232; x1.00 | 6.628; 1.51; 232; x1.10 | 0.3322; 0.0745; 830; x2.83 | quarter_step, x2.83 | - |
| `tran_chain_1k` | 6.608; 1.5; 232; x1.00 | 6.628; 1.51; 232; x1.10 | 0.3322; 0.0745; 830; x2.83 | quarter_step, x2.83 | x0.21; factors x0.50 |
| `tran_chain_10k` | 6.608; 1.5; 232; x1.00 | 6.628; 1.51; 232; x1.10 | 0.3322; 0.0745; 830; x2.83 | quarter_step, x2.83 | - |
| `tran_post_200` | 2.276; 0.719; 232; x1.00 | 2.267; 0.723; 232; x1.05 | 0.3199; 0.0429; 830; x3.49 | neither | - |
| `tran_post_2k` | 2.276; 0.719; 232; x1.00 | 2.267; 0.723; 232; x1.05 | 0.3199; 0.0429; 830; x3.49 | neither | - |
| `ring_100` | 10.78; 1.41; 214; x1.00 | 10.93; 1.36; 216; x1.17 | 0.6001; 0.0847; 812; x3.21 | quarter_step, x3.21 | - |
| `ring_1k` | 10.78; 1.41; 214; x1.00 | 10.93; 1.36; 216; x1.17 | 0.6001; 0.0847; 812; x3.19 | quarter_step, x3.19 | x0.30; factors x0.49 |
| `ring_10k` | 10.78; 1.79; 114; x1.00 | 10.93; 1.82; 116; x1.20 | 0.6001; 0.114; 412; x3.05 | quarter_step, x3.05 | - |
| `logic_100` | 43.29; 3.43; 420; x1.00 | 19.3; 1.54; 522; x1.46 | 3.432; 0.204; 1004; x1.99 | quarter_step, x1.99 | - |
| `logic_1k` | 20.92; 1.75; 417; x1.00 | 13.61; 0.632; 585; x1.57 | 3.042; 0.139; 1004; x1.94 | neither | x0.08; factors x0.61 |
| `logic_10k` | 9.986; 0.914; 102; x1.00 | 8.271; 0.534; 134; x1.48 | 0.6991; 0.0949; 253; x2.05 | quarter_step, x2.05 | - |
| `sram_100` | 68.75; 4.27; 141; x1.00 | 4.168; 0.511; 197; x1.60 | 5.058; 0.316; 439; x2.64 | reltol_1e-4, x1.60 | - |
| `sram_1k` | 57.2; 3.76; 142; x1.00 | 2.949; 0.245; 192; x1.59 | 4.385; 0.291; 439; x2.64 | reltol_1e-4, x1.59 | x0.11; factors x0.45 |
| `sram_10k` | 31.88; 3.44; 142; x1.00 | 2.88; 0.343; 196; x1.61 | 2.495; 0.278; 439; x2.63 | reltol_1e-4, x1.61 | - |
| `sampler_100` | 14.31; 0.827; 259; x1.00 | 4.223; 0.325; 300; x1.33 | 0.9186; 0.0839; 857; x2.86 | quarter_step, x2.86 | - |
| `sampler_1k` | 19.03; 1.22; 259; x1.00 | 4.665; 0.454; 293; x1.25 | 1.324; 0.0954; 857; x2.73 | quarter_step, x2.73 | x0.18; factors x0.44 |
| `sampler_10k` | 18.87; 1.13; 129; x1.00 | 3.485; 0.267; 146; x1.23 | 1.304; 0.0753; 427; x2.85 | quarter_step, x2.85 | - |
| `mesh_16` | 5.866; 1.64; 120; x1.00 | 5.871; 1.65; 120; x1.13 | 0.4855; 0.0857; 418; x3.01 | quarter_step, x3.01 | - |
| `mesh_16_stiff` | 5.864; 1.64; 120; x1.00 | 5.869; 1.65; 120; x1.14 | 0.4911; 0.0857; 418; x3.03 | quarter_step, x3.03 | - |
| `mesh_100` | 3.46; 0.997; 120; x1.00 | 3.443; 0.985; 120; x1.18 | 0.1778; 0.0535; 418; x3.14 | quarter_step, x3.14 | - |
| `mesh_600` | 3.439; 1.02; 120; x1.00 | 3.442; 1.01; 120; x1.15 | 0.1772; 0.0552; 418; x3.11 | quarter_step, x3.11 | x0.14; factors x0.46 |
| `rc` | 2.699; 0.808; 120; x1.00 | 2.699; 0.808; 120; x1.00 | 0.3458; 0.0927; 418; x3.50 | neither | - |
| `rlc` | 24.57; 12.3; 125; x1.00 | 19.58; 10; 140; x1.28 | 1.649; 0.818; 419; x3.35 | quarter_step, x3.35 | - |
| `ladder_20` | 1.742; 0.313; 120; x1.00 | 1.742; 0.313; 120; x1.00 | 0.508; 0.0335; 418; x3.50 | neither | - |
| `one_transistor` | 10.48; 1.29; 120; x1.00 | 10.22; 1.26; 120; x1.07 | 0.7609; 0.115; 418; x3.38 | quarter_step, x3.38 | - |
| `logic_100_m4` | 43.29; 3.43; 420; x1.00 | 19.3; 1.54; 522; x1.46 | 3.432; 0.204; 1004; x1.98 | quarter_step, x1.98 | - |
| `tran_post_200_shuffled` | 2.276; 0.719; 232; x1.00 | 2.267; 0.723; 232; x1.05 | 0.3199; 0.0429; 830; x3.49 | neither | - |

| Case | Truth sure to | ngspice, worst; rms | Core, worst; rms |
|---|---|---|---|
| `op_chain_100` | 6.7e-16 V | 7.8e-15; 1.1e-15 | 2.2e-16; 3.4e-17 |
| `op_chain_1k` | 4.4e-16 V | 4.4e-16; 3.1e-16 | 2.2e-16; 2.1e-17 |
| `op_chain_10k` | 6.7e-16 V | 4.4e-16; 3.1e-16 | 2.2e-16; 1.6e-17 |
| `dc_sweep_64` | 9.5e-10 V | 1.5e-04; 1.0e-05 | 3.6e-08; 2.5e-09 |
| `dc_sweep_1024` | 1.2e-09 V | 3.7e-04; 6.3e-06 | 8.7e-06; 1.4e-07 |
| `ac_cs_1001` | 5.6e-12 of the magnitude | 2.8e-12; 9.2e-13 | 2.8e-12; 9.2e-13 |
| `ac_amp_100` | 2.8e-11 of the magnitude | 1.5e-11; 5.4e-12 | 1.4e-11; 5.5e-12 |
| `op_mesh_1k` | 2.5e-13 V | 1.3e-13; 7.3e-14 | 6.4e-14; 3.2e-14 |
| `op_mesh_1k_shuffled` | 2.2e-13 V | 1.3e-11; 4.6e-13 | 1.0e-13; 5.8e-14 |

## 12. The whole set again, 25 December 2026

Engine 0e6be8f4, ngspice 47, Ryzen 9 3950X. Every number here has its circuit, both waveforms looked at before the clock, a turn that `timed.sh` called ALONE, and its engine; `research/final/numbers.tsv` lists it. Records in `logs/main-25-dec`. The circuits of 10,000 in the first table ran once or twice, the others three times. *Alone* is said of the four cores a run has: others built on the rest of the machine, which slows whoever works in main memory.

**What a ratio at 10,000 transistors is made of.** *Switching* is the share of transistors with a terminal that moves by half the supply (`switching.py`, `logs/switching.tsv`). `logic_10k` stops at 0.36 ns, when 10% have. That alone does not make its ratio: to 2 ns 23% have, and it is 40 for 45. Two things do. **The matrix:** ngspice spends 52% of `logic_10k` in KLU's factor and 1 to 2% of `ring_10k`, `sram_10k`, `sampler_10k` and `tran_chain_10k`, where its time is the transistors' (80 to 87%). **Rest:** this core keeps the model of a transistor that does not move, which ngspice as it comes does not: it evaluates 14% of the transistors an iteration on `logic_10k`, 35 to 53% on the ring, the memory and the sampler, 1% on the chain. Where the matrix is thin and nearly all move, `logic_10k_awake`, 7.4 and 14.9 times are left. So no one number stands for 10,000 transistors.

| Circuit, 10,000 transistors | Switching | ngspice, 1 core | Ours | Times | ngspice, OpenMP, 4 threads | Ours, 4 cores | Times |
|---|---|---|---|---|---|---|---|
| `logic_10k`, 0.36 ns | 10% | 16.2 s | 0.364 s | **44.6** | 14.7 s | 0.164 s | **89.7** |
| the same to 2 ns | 23% | 56.3 s | 1.38 s | **40.8** | 47.2 s | 0.582 s | **81.1** |
| with SkyWater's transistors, 0.36 ns | 21% | 18.8 s | 1.08 s | **17.4** | 15.4 s | 0.446 s | **34.4** |
| those as drawn, 0.36 ns | 21% | 30 s | 1.69 s | **17.7** | 25.8 s | 0.678 s | **38.1** |
| those as drawn, to 2 ns | 58% | 90.9 s | 7.22 s | **12.6** | 85.7 s | 3.31 s | **25.9** |
| `logic_10k_awake` of the coverage table (1acd50ab): 1,250 chains of four on one clock | 75% | 4.48 s | 0.61 s | **7.35** | 2.7 s | 0.181 s | **14.9** |

**ngspice at its fastest.** `bypass` is off by default in ngspice 47 (`TSKbypass = 0`, cktntask.c:105); with `bypass=1` it keeps the currents of a device whose voltages stood still, as our replay does. It counts as the
rival where its answer is right by the rule that judges ours (wrong is over 0.5% of the swing and over twice as far from the careful run as the other); it is on every circuit here. Its rms error against the default's: `sky_1k` 1.989 and
1.975 mV, `drawn_1k` 1.980 and 1.964, `logic_10k` 0.113 and 0.031. Engine 2dcd1acd, KLU, windows that ended ALONE (`logs/bypass/pairs.txt`; the circuits of 10,000 ran once there but `logic_10k_awake`, three times).

| Circuit | Switching | 1 core: default | `bypass=1` | Ours | Times the faster | 4 threads: default | `bypass=1` | Ours, 4 cores | Times the faster |
|---|---|---|---|---|---|---|---|---|---|
| `ring_1k` | 68% | 0.542 s | 0.462 | 0.058 | 8.0 | 0.221 s | 0.205 | 0.033 | 6.1 |
| `sram_1k` | 39% | 0.369 s | 0.330 | 0.057 | 5.8 | 0.158 s | 0.146 | 0.029 | 5.0 |
| `logic_1k` | 38% | 1.34 s | 1.04 | 0.173 | 6.0 | 0.568 s | 0.497 | 0.094 | 5.3 |
| `sky_1k` | 68% | 2.18 s | 1.64 | 0.446 | 3.7 | 1.11 s | 0.977 | 0.204 | 4.8 |
| `drawn_1k` | 68% | 2.34 s | 1.91 | 0.577 | 3.3 | 1.32 s | 1.30 | 0.237 | 5.5 |
| `logic_10k_awake` | 75% | 4.63 s | 4.31 | 0.614 | 7.0 | 2.69 s | 2.65 | 0.185 | 14.4 |
| `sky_10k` | 21% | 18.9 s | 17.7 | 1.17 | 15.1 | 15.0 s | 15.1 | 0.449 | 33.3 |
| `drawn_10k` | 21% | 31.1 s | 27.9 | 1.60 | 17.5 | 27.0 s | 24.7 | 0.633 | 39.0 |

`logic_10k` waits for the last measurement: in two windows bypass changed ngspice's time by +4 and -3% on one core, but ours on four cores was 0.162 and 0.411 s.

**What our own skipping adds**, by instructions on one core (`bypass=none` over the default; the machine was full, so no time is given): `logic_10k` 1.88 times, to 2 ns 1.82, `sky_10k` 1.57, `ring_10k` 1.44, `drawn_10k` to 2 ns 1.30, `digital_pll`
1.27, `sram_10k` 1.17. **On `logic_10k_awake` it costs:** 5.10 G with it and 3.96 without, 0.78 times, at the same 267 iterations. The planner turns replay on from 500 transistors and does not ask how many rest.

Of 1,000 transistors: SkyWater's bare 4.9 and 5.4 times on one core and four, as drawn 4.1 and 5.2, with 68% of them switching (`two_decks.py`, which looks at two decks and then times them).

**Against the fastest ngspice** of KLU and Sparse 1.3, serial and OpenMP, on the same cores (`fastest.py`, medians of three; the circuits of 10,000 and the layouts were not run again by it). Its watched nodes are nodes that move now: `tran_chain_10k` and `tran_post_2k` had been timed on nodes that stood still on both sides.

| Case | Switching | Transient: 1 core | 4 cores | Whole run: 1 core | 4 cores | rms, mV: ours, ngspice |
|---|---|---|---|---|---|---|
| `mesh_600` | 39% | 9.9 | 14.8 | 13.9 | 22.5 | 1.002, 1.005 |
| `sampler_1k` | 37% | 5.9 | 5.3 | 5.8 | 4.5 | 1.156, 1.154 |
| `ring_1k` | 68% | 8.9 | 6.8 | 8.6 | 5.8 | 0.508, 0.417 |
| `tran_chain_1k` | 4% | 24.5 | 13.9 | 24.4 (ours 25.9 to 171 ms) | 4.1 (ours 22.4 to 399 ms) | 0.878, 0.855 |
| `sram_1k` | 39% | 6.7 | 6.7 | 6.3 | 4.4 | 2.494, 2.495 |
| `logic_1k` | 38% | 7.8 | 5.9 | 7.7 | 5.6 | 1.045, 1.045 |
| `tran_post_2k` | under 1% | 18.2 | 29.8 | 18.9 | 31.9 | 0.744, 0.736 |

**The 36 cases of `compare.py`**: ngspice's serial build with KLU against the core on one worker and on two; medians of three, ms. *Apart*: the farthest the two answers lie from each other, in volts, or as a share for AC.

| Case | Transistors | Switching | ngspice | Ours, 1 | 2 | Times, 1 | 2 | Apart |
|---|---|---|---|---|---|---|---|---|
| `op_chain_100` | 100 | - | 2.77 | 0.523 | 0.509 | 5.29 | 5.44 | 7.8e-15 |
| `op_chain_1k` | 1,000 | - | 74.5 | 1.67 | 1.27 | 44.61 | 58.43 | 4.4e-16 |
| `op_chain_10k` | 10,000 | - | 4,190 | 12.5 | 10 | 335.96 | 417.62 | 4.4e-16 |
| `tran_chain_100` | 100 | 36% | 58.5 | 11.9 | 8.21 | 4.91 | 7.12 | 1.9e-11 |
| `tran_chain_1k` | 1,000 | 4% | 622 | 25.4 | 20.5 | 24.44 | 30.28 | 1.8e-04 |
| `tran_chain_10k` | 10,000 | under 1% | 13,386 | 225 | 136 | 59.53 | 98.72 | 1.8e-04 |
| `tran_post_200` | 200 | 4% | 142 | 29 | 21.9 | 4.89 | 6.48 | 7.7e-12 |
| `tran_post_2k` | 2,000 | under 1% | 3,135 | 152 | 93.7 | 20.62 | 33.44 | 3.0e-05 |
| `dc_sweep_64` | 100 | - | 21 | 3.54 | 2.05 | 5.92 | 10.24 | 1.5e-04 |
| `dc_sweep_1024` | 100 | - | 193 | 36.4 | 18.3 | 5.30 | 10.55 | 3.7e-04 |
| `ac_cs_1001` | 1 | - | 1.53 | 1.77 | 0.62 | 0.87 | 2.47 | 5.6e-12 |
| `ac_amp_100` | 100 | - | 21.9 | 5.02 | 4.15 | 4.36 | 5.27 | 2.9e-11 |
| `op_mesh_1k` | 1,152 | - | 211 | 12.6 | 11.2 | 16.77 | 18.88 | 1.8e-13 |
| `ring_100` | 92 | 80% | 51.6 | 10.4 | 7.25 | 4.95 | 7.13 | 8.5e-11 |
| `ring_1k` | 972 | 68% | 542 | 58.4 | 38 | 9.27 | 14.26 | 1.5e-03 |
| `ring_10k` | 10,044 | 35% | 5,407 | 323 | 180 | 16.76 | 30.00 | 9.4e-05 |
| `logic_100` | 98 | 85% | 112 | 24.6 | 16.6 | 4.54 | 6.73 | 1.3e-10 |
| `logic_1k` | 1,046 | 38% | 1,316 | 169 | 117 | 7.77 | 11.26 | 1.0e-04 |
| `logic_10k` | 10,444 | 10% | 16,068 | 373 | 222 | 43.10 | 72.40 | 3.7e-04 |
| `sram_100` | 92 | 56% | 32.5 | 7.65 | 5.42 | 4.24 | 5.99 | 2.6e-08 |
| `sram_1k` | 1,032 | 39% | 360 | 56.5 | 40.8 | 6.37 | 8.82 | 1.1e-04 |
| `sram_10k` | 10,216 | 19% | 6,761 | 558 | 316 | 12.11 | 21.37 | 5.6e-05 |
| `sampler_100` | 104 | 36% | 67.5 | 14.5 | 9.94 | 4.64 | 6.79 | 1.7e-12 |
| `sampler_1k` | 962 | 37% | 649 | 112 | 68.8 | 5.79 | 9.44 | 8.2e-05 |
| `sampler_10k` | 9,620 | 35% | 6,868 | 497 | 277 | 13.81 | 24.76 | 1.1e-04 |
| `mesh_16` | 32 | 100% | 12.3 | 4.3 | 3.69 | 2.87 | 3.34 | 1.9e-07 |
| `mesh_16_stiff` | 32 | 100% | 12.3 | 4.26 | 3.62 | 2.89 | 3.40 | 3.2e-07 |
| `mesh_100` | 128 | 88% | 74.4 | 16.9 | 14 | 4.41 | 5.30 | 3.5e-07 |
| `mesh_600` | 648 | 39% | 1,225 | 91.5 | 67 | 13.39 | 18.28 | 1.4e-04 |
| `rc` | 0 | - | 0.346 | 0.654 | 0.505 | 0.53 | 0.69 | 8.9e-16 |
| `rlc` | 0 | - | 0.432 | 0.508 | 0.497 | 0.85 | 0.87 | 2.4e-15 |
| `ladder_20` | 0 | - | 0.744 | 0.584 | 0.556 | 1.27 | 1.34 | 2.3e-14 |
| `one_transistor` | 1 | - | 0.707 | 0.861 | 0.734 | 0.82 | 0.96 | 1.6e-12 |
| `logic_100_m4` | 98 | 85% | 116 | 25 | 17.2 | 4.63 | 6.74 | 1.3e-10 |
| `tran_post_200_shuffled` | 200 | 4% | 150 | 34.6 | 25.1 | 4.32 | 5.95 | 7.8e-12 |
| `op_mesh_1k_shuffled` | 1,152 | - | 312 | 19 | 17.7 | 16.42 | 17.61 | 1.3e-11 |

Slower than ngspice on one worker: `ac_cs_1001`, `rc`, `rlc`, `one_transistor`, all under 2 ms. `logic_1k`, `logic_10k`, `sram_10k` and `mesh_16_stiff` do not pass the strict mode in which the core is to publish ngspice's own points to 1e-9 V (one or two iterations apart, or a step that ends on a corner to the last digit, SC13); their answers lie as close as the last column says.
