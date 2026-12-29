# Results: the final measurement, 28 December 2026

Our `circuit-spice` of commit 7040abab against ngspice 47, on one Ryzen 9 3950X (16 cores, four groups of four with 16 MB of cache each). The numbers are worked out from the record, `research/final/final.jsonl.xz`, by `research/final/results.py`, and `check.py` beside it works them out again by code of its own; what is said of single nodes is from `looks.txt` there, ngspice's whole run of `layout_rw` from `night/`. They stand in `numbers.tsv` with their spread. Where an older speed of the same circuit stands there or in `HANDOFF.md`, it is of another engine, and this one counts, better or worse.

**How to read it.** A time is the whole process from its start to its end, with the deck read and the answer written, on both sides; the median of the turns that count. In each time are some 1.2 ms of the harness, the same on both sides (`taskset`, Python's subprocess, caches emptied by a fresh copy of the program): nothing beside a second, but it draws the ratio of a run of milliseconds towards 1, against us. `final.py` has started both bare since. *One core*: ours with `threads=1`, ngspice's serial build. *Up to four*: ours with `threads=4`, ngspice's fastest setting on one core or four threads. *As typed*: the command with no option, on the four or eight cores that it would be given, against ngspice's fastest on up to eight. ngspice runs with KLU, with KLU and `bypass=1`, and with Sparse 1.3 (`n1`, `n1b`, `s1`; `n4`, `n4b`, `s4` on four threads, `n8` on eight), and **the fastest setting whose answer is right counts**. `bypass=1` was often the fastest and is out wherever its answer is wrong.

**The machine was shared.** Another session of the owner's worked on it, and nothing of theirs was halted. A turn counts only if others took less than a tenth of a core beside it (0.3 for one of over 30 s), on its own cores and their second threads. Of 1,698 runs for the headlines 370 were thrown out for that, of 3,969 for all circuits 772. In every turn ours ran twice; where the copy lies over 1% from the first, the row says NOT DECIDED.

## 1. Headlines

Seconds: the median, in brackets the least and the most of the turns that count; then ngspice's fastest right setting; then how many times faster ours is, and in brackets the same by the processors' seconds. *Switching* is the share of the transistors with a terminal that moves by half the supply. A row that was not decided or not compared in its first pass ran once more, whatever its number said; the last pass counts and the first stays in view.

| Row | Switching | Pass | One core: ours; ngspice; times | Up to four cores | As typed; ngspice on any count | Turns counted, thrown out | Verdict |
|---|---|---|---|---|---|---|---|
| `logic_10k` | 10% | 1 of 2 | 0.335 (0.335 to 0.336); n1 12.4 (12.3 to 12.5); **37.0** (37.2) | 0.157 (0.156 to 0.159); n4 10.7 (10.5 to 11.3); **68.2** (38.2) | 0.2 (0.197 to 0.222); n8 10.2 (10.1 to 10.6); **51.0** (23.1) | 55, 51 | NOT DECIDED: the copy of t4 1.064 |
| `logic_10k` | 10% | 2 of 2 | 0.333 (0.332 to 0.335); n1 12.1 (12.1 to 12.5); **36.4** (37.5) | 0.155 (0.154 to 0.157); n4 10.4 (10.3 to 10.7); **67.3** (38.5) | 0.185 (0.175 to 0.21); n4 10.4 (10.3 to 10.7); **56.4** (17.4) | 57, 4 | decided |
| `drawn_10k` | 21% | 1 of 2 | 1.15 (1.15 to 1.21); n1 23.8 (23.4 to 24.3); **20.6** (20.7) | 0.513 (0.511 to 0.54); n4 20.9 (20.6 to 24.9); **40.7** (20.2) | 0.528 (0.478 to 0.559); n8 20.2 (19.7 to 21.6); **38.2** (15.1) | 57, 3 | NOT DECIDED: the copy of t1 0.986; NOT DECIDED: the copy of t4 1.038 |
| `drawn_10k` | 21% | 2 of 2 | 1.16 (1.16 to 1.16); n1 23.5 (23.5 to 23.7); **20.3** (20.3) | 0.511 (0.51 to 0.518); n4 20.5 (20.3 to 21.3); **40.2** (20.0) | 0.57 (0.533 to 0.67); n8 19.8 (19.6 to 20.7); **34.7** (15.3) | 57, 6 | NOT DECIDED: the copy of t1 0.980 |
| `drawn_10k_2ns` | 58% | 1 of 2 | 8.16 (6.74 to 8.59); n1 77 (76.8 to 87.6); **9.4** (9.5) | 3.54 (3.54 to 3.54); NOT COMPARED, no setting of ngspice on four threads has a turn that counts | 4.02 (4.02 to 4.02); NOT COMPARED, no setting of ngspice on four threads has a turn that counts | 19, 89 | NOT DECIDED: the copy of t1 0.949 |
| `drawn_10k_2ns` | 58% | 2 of 2 | 5.6 (5.59 to 5.67); n1 74.1 (73.3 to 88.9); **13.2** (13.2) | 2.44 (2.41 to 2.47); n4 62.5 (62.5 to 62.5); **25.6** (12.3) | 2.56 (2.2 to 2.69); n8 62.2 (61.4 to 70.8); **24.3** (9.9) | 33, 1 | decided |
| `logic_10k_awake` | 75% | 1 of 1 | 0.52 (0.518 to 0.534); n1b 3.3 (3.26 to 3.33); **6.4** (6.4) | 0.162 (0.16 to 0.163); n4b 2.14 (2.08 to 2.16); **13.2** (12.5) | 0.138 (0.13 to 0.222); n8 1.87 (1.74 to 2.11); **13.6** (12.9) | 135, 15 | decided |
| `asap7_4000` | 100% | 1 of 2 | 1.62 (1.59 to 1.66); s1 22.4 (22.3 to 22.4); **13.8** (13.9) | 0.482 (0.476 to 0.595); n4b 10.2 (10.2 to 10.3); **21.2** (21.2) | 0.489 (0.481 to 0.579); n4b 10.2 (10.2 to 10.3); **20.9** (20.7) | 72, 6 | NOT DECIDED: the copy of t1 0.979; NOT DECIDED: the copy of t4 1.176 |
| `asap7_4000` | 100% | 2 of 2 | 1.62 (1.62 to 1.78); s1 22.3 (22.2 to 22.4); **13.7** (13.7) | 0.521 (0.481 to 0.571); s4 10 (9.96 to 10.2); **19.3** (19.1) | 0.522 (0.489 to 0.541); s4 10 (9.96 to 10.2); **19.2** (19.2) | 72, 2 | NOT DECIDED: the copy of t4 1.065 |
| `asap7_1000` | 100% | 1 of 2 | 0.431 (0.43 to 0.476); s1 4.46 (4.42 to 4.66); **10.3** (10.3) | 0.139 (0.138 to 0.152); n4b 1.81 (1.75 to 2.02); **13.0** (13.3) | 0.139 (0.138 to 0.145); n4b 1.81 (1.75 to 2.02); **13.0** (13.3) | 127, 7 | NOT DECIDED: the copy of t4 1.056 |
| `asap7_1000` | 100% | 2 of 2 | 0.432 (0.431 to 0.518); s1 4.42 (4.39 to 4.45); **10.2** (10.2) | 0.139 (0.138 to 0.143); n4b 1.78 (1.74 to 2.01); **12.9** (13.1) | 0.138 (0.138 to 0.14); n4b 1.78 (1.74 to 2.01); **12.9** (13.3) | 127, 11 | decided |
| `pll_settled` | 19% | 1 of 1 | 0.526 (0.524 to 0.55); n1 5.42 (5.38 to 5.85); **10.3** (10.4) | 0.231 (0.23 to 0.232); n4 4.3 (4.23 to 4.49); **18.6** (17.0) | 0.262 (0.262 to 0.264); n4 4.3 (4.23 to 4.49); **16.4** (16.4) | 101, 9 | decided |
| `pll` | 7% | 1 of 1 | 3.13 (3.1 to 3.18); n1 11.6 (11.4 to 12.5); **3.7** (3.7) | 1.67 (1.63 to 1.71); n4 9.38 (9.14 to 9.82); **5.6** (5.4) | 1.71 (1.62 to 1.73); n4 9.38 (9.14 to 9.82); **5.5** (5.3) | 57, 2 | decided |
| `grid_1m` | at rest | 1 of 2 | 14.9 (13.9 to 16.1); n1 67.1 (67 to 67.3); **4.5** (4.5) | 11.7 (10.2 to 11.7); n1 67.1 (67 to 67.3); **5.7** (3.8) | 11 (10.9 to 12); n1 67.1 (67 to 67.3); **6.1** (4.1) | 33, 0 | NOT DECIDED: the copy of t1 1.037 |
| `grid_1m` | at rest | 2 of 2 | 11.3 (11.1 to 11.9); n1 66.9 (66.8 to 67.5); **5.9** (5.9) | 7.95 (7.72 to 8.58); n1 66.9 (66.8 to 67.5); **8.4** (5.2) | 7.99 (7.74 to 8.32); n1 66.9 (66.8 to 67.5); **8.4** (5.2) | 33, 0 | NOT DECIDED: the copy of t4 1.010 |
| `ibmpg6` | at rest | 1 of 2 | 7.55 (7.46 to 7.64); n1 69.5 (69.2 to 69.8); **9.2** (9.2) | 6.78 (6.65 to 7.6); n1 69.5 (69.2 to 69.8); **10.3** (7.7) | 6.71 (6.68 to 6.72); n1 69.5 (69.2 to 69.8); **10.4** (7.8) | 33, 1 | NOT DECIDED: the copy of t4 1.011 |
| `ibmpg6` | at rest | 2 of 2 | 6.97 (6.74 to 7.12); n1 69.6 (69.4 to 69.6); **10.0** (10.0) | 6.44 (6.28 to 6.45); n1 69.6 (69.4 to 69.6); **10.8** (8.1) | 6.4 (6.39 to 6.52); n1 69.6 (69.4 to 69.6); **10.9** (8.0) | 33, 2 | NOT DECIDED: the copy of t4 0.975 |
| `layout_rw` | 95% starting, 49% after 1 ns, 12% after 5 ns | 1 of 1 | 195.5 (196 to 196) | 140.9 (141 to 141) | 131.9 (131 to 133) | 13, 0 | ours alone |
| `asap7_4000_right` | 100% | 1 of 2 | 2.43 (2.3 to 2.48); n1 36.6 (35.6 to 39.4); **15.0** (15.1) | 0.737 (0.737 to 0.737); NOT COMPARED, no setting of ngspice on four threads has a turn that counts | 0.686 (0.686 to 0.773); NOT COMPARED, n4, n4b, s4 ran faster than n8 and has no turn that counts | 33, 153 | NOT DECIDED: the copy of t1 0.973; NOT DECIDED: the copy of t4 0.902 |
| `asap7_4000_right` | 100% | 2 of 2 | 2.3 (2.25 to 2.34); s1 33.7 (33.6 to 33.8); **14.6** (14.7) | 0.759 (0.694 to 0.785); s4 15.4 (15.2 to 15.5); **20.2** (20.1) | 0.77 (0.689 to 0.852); s4 15.4 (15.2 to 15.5); **19.9** (19.9) | 62, 2 | NOT DECIDED: the copy of t4 1.030 |
| `asap7_1000_right` | 100% | 1 of 1 | 0.612 (0.611 to 0.63); s1 6.72 (6.63 to 7.76); **11.0** (10.9) | 0.193 (0.193 to 0.2); n4b 2.66 (2.63 to 3.3); **13.8** (14.1) | 0.193 (0.193 to 0.196); n4b 2.66 (2.63 to 3.3); **13.8** (14.1) | 108, 6 | decided |

**Not decided, also after the second pass: `drawn_10k`, `asap7_4000`, `grid_1m`, `ibmpg6`, `asap7_4000_right`.** They are quoted as a range: both passes, with their spread. Where a row was repeated the passes can lie further apart than the copies within one: `drawn_10k_2ns` on one core took ours 8.16 s in the first pass and 5.6 s in the second, `grid_1m` 14.9 and 11.3. In the second pass of `drawn_10k_2ns` ngspice's fastest on up to four, `n4`, has one turn that counts.

**What the command chooses by itself is not always its best.** On `logic_10k`, `drawn_10k`, `drawn_10k_2ns`, `pll_settled`, `pll` the command as typed is slower than with `threads=4`. The three of 10,000 transistors were given eight cores, `pll_settled` and `pll` four; why was not looked into.

**`layout_rw`, 162,890 extracted transistors over 19.4 ns, was not timed in turns with ngspice.** ngspice's side is a run of its own, once, on one core, in the night of 29 December, with other work on 1.9 of the sixteen: 5,171 s as it comes. Ours takes 195.5 s on one core, 140.9 on four and 131.9 as typed. On one core that is 26.4 times; on more there is no ratio, for ngspice never ran it on four threads. That is likely still too high, by how much is not known: our own run took 279.8 s just before ngspice's and 204.0 just after it, 195.5 on the quiet machine. A first run, on the afternoon of 27 December beside far more work, took 7,795 s, and 8,208 with `bypass=1`; what we quoted from it until 29 December, 39.9 times, was half too high.

## 2. All circuits

The coverage table has 174 rows, each an analysis of a circuit. 159 are measured here.

| | One core | Up to four cores | As typed |
|---|---|---|---|
| **Median, times faster than ngspice** | **2.28** | **2.44** | **2.29** |
| Circuits in it | 154 | 152 | 152 |
| Half of them lie between | 1.43 and 4.66 | 1.26 and 5.13 | 1.38 and 5.15 |
| The median by drawing the circuits anew, 95% | 1.77 to 2.97 | 1.68 to 2.98 | 1.73 to 2.94 |
| Under 3 times, the lost ones among them | 90 | 90 | 91 |
| Under 1, all of them lost for a wrong answer | 2 | 2 | 2 |
| Over 10 times | 21 | 19 | 19 |

**The median is below our own floor of 3 times on every count of cores,** and more than half of the circuits are under it. No circuit that we get right is slower than ngspice. The nearest on one core is `ab_integ.tran` with 1.02; none lies nearer to 1 than two runs of ours lie apart. 15 circuits, those of over 30 s a turn, have one turn or two and the others three.

**Lost: `logic_1k_line.tran`, `buck_converter.tran`.** `logic_1k_line`: ours is 0.53% rms off, over the limit of 0.5%, and ngspice 0.09%. Its 66 times on one core is no win: ours went through the run in 423 points, ngspice in 5,723. `buck_converter`, held out: one node's swing is 36% off in ours and 8% in ngspice, so ours is wrong; ngspice is wrong there as well, 10.0% rms for our 2.7.

**Right by a hair:** `logic_10k_mos1`, the third largest gain on one core (79 times). Ours is 4.46% rms off and its swing 15%, ngspice 2.57% and 10%. Both miss the limits, so the rule calls neither wrong. Do not quote its gain. 30 circuits in all are over 0.5% in ours and count, because ngspice is about as far off: `logic_100_t50.tran`, `logic_1k_coil.tran`, `colpitts.tran`, `sampler_100_t50.tran`, `sram_100.tran`, `arom.tran`, `lc_vco.tran`, `logic_1k_pwl.tran`, `ring.tran`, `sram_10k.tran`, `ecl_chain_1k.tran`, `logic_10k_awake.tran`, `logic_1k_rc.tran`, `chain_1k_psp.tran`, `logic_1k_resistive.tran`, `pulse_train.tran`, `sampler_1k_t50.tran`, `chain_analog.tran`, `crystal_oscillator.tran`, `logic_10k_mos1.tran`, `pump.tran`, `schmitecl.tran`, `todd3.tran`, `logic_1k_t50.tran`, `ring_pss_1k.tran`, `soi_ring.tran`, `add32.tran`, `logic_100_rc.tran`, `mux8.tran`, `sram_1k.tran`.

**Measured and in no median.** No setting of ngspice right: `caravel_clocking.tran`, `caravel_clocking_use.tran`, `logic_1k_switch.tran`, `ram2k.tran`, `mcnc_latch.tran`. Not compared, for too few turns count: `grid_1m.op`, `power_grid_ibm.op` (up to four and as typed). `mcnc_latch` belongs there because both settings of ngspice miss the limit (0.59% rms for our 0.13%). On `caravel_clocking` and `caravel_clocking_use` the two programs start from different points, some nets 1.2 V apart, and which is at rest is open; we claim nothing there. On `grid_1m.op`, `power_grid_ibm.op` ngspice was asked on one core alone here, for the old table had no run of it on four threads; the headlines `grid_1m` and `ibmpg6` have them.

**In the median and not judged: `pchip.tran`, `line_driver.tran`.** Their careful run stops short, so no waveform says who is right. The two programs' answers lie 0.39% and 0.04% rms apart. Without them the medians are 2.28, 2.44, 2.29.

**The 15 rows that are not here.**

- 8 that ngspice does not end: `chip2.tran`, `e1480.tran`, `mem_plus.tran`, `pc_frame.tran`, `power_grid_ibm_tran.tran`, `smult20.tran`, `soi_ring.op`, `voter.tran`. Ours ends them, by our program of ad266708 on 26 December, not asked again; they are in no median.
- 3 that neither ends: `digital_pll_use.tran`, `gan_half_bridge.tran`, `logic_1k_psp.tran` (section 5).
- 4 held out, whose decks lie elsewhere: `logic_1k_flipflop.tran`, `opamp_741.ac`, `opamp_741.dc`, `timer_555.tran`.

Piece 3 of the eight that `all` runs in, 20 circuits, ran at another hour, from 07:14 on, for its first run had ended in a fault of the harness.

## 3. Accuracy

Against a careful run: tight tolerances and a tenth to a fortieth of the longest step, by both programs, which agree within 0.05% (`ngspice` alone for the circuits of the table). An error is over a node's own swing, the worst saved node's: the root mean square over the run, and the most. At rest it is in volts.

| Row | Ours: rms, most | ngspice as it comes | One delay: ours, ngspice | ngspice with `bypass=1` |
|---|---|---|---|---|
| `logic_10k` | 1.2e-03, 7.5e-03 | 1.1e-03, 7.2e-03 | -0.03%, -0.03% of 149 ps | 9.5e-02, 2.5e-01, WRONG, out |
| `drawn_10k` | 8.5e-03, 6.6e-02 | 8.4e-03, 6.6e-02 | +0.20%, +0.20% of 133 ps | 1.3e-01, 3.0e-01, WRONG, out |
| `drawn_10k_2ns` | 1.7e-02, 1.4e-01 | 1.7e-02, 1.4e-01 | +0.06%, +0.06% of 1297 ps | 6.3e-02, 2.1e-01, WRONG, out |
| `logic_10k_awake` | 7.0e-03, 3.2e-02 | 6.8e-03, 3.2e-02 | -0.19%, -0.19% of 86 ps | 6.5e-03, 3.2e-02 |
| `asap7_4000` | 1.5e-01, 9.7e-01 | 1.5e-01, 9.7e-01 | +3.66%, +3.66% of 786 ps | 1.5e-01, 9.7e-01 |
| `asap7_1000` | 1.5e-01, 9.7e-01 | 1.5e-01, 9.7e-01 | +3.66%, +3.66% of 786 ps | 1.5e-01, 9.7e-01 |
| `pll_settled` | 3.6e-03, 1.5e-02 | 3.6e-03, 1.5e-02 | +0.00%, +0.00% of 827 ps | 3.6e-02, 6.9e-02, WRONG, out |
| `pll` | 1.9e-03, 1.9e-03 | 3.3e-03, 3.3e-03 |  | 1.3e-02, 1.3e-02, WRONG, out |
| `grid_1m` | 2.6e-13, 2.6e-13 | 0.0e+00, 0.0e+00 |  |  |
| `ibmpg6` | 2.7e-12, 2.7e-12 | 0.0e+00, 0.0e+00 |  |  |
| `asap7_4000_right` | 6.7e-02, 8.3e-01 | 6.7e-02, 8.3e-01 | +0.92%, +0.92% of 786 ps | 6.7e-02, 8.3e-01 |
| `asap7_1000_right` | 6.7e-02, 8.3e-01 | 6.7e-02, 8.3e-01 | +0.92%, +0.92% of 786 ps | 6.7e-02, 8.3e-01 |

- **The FinFET rows have the same error on both sides.** At the deck's own step of 5 ps both are 3.7% late after 125 stages. In the `_right` rows both take half the step, and both are 0.9% late.
- **`bypass=1` is out where it is wrong:** `logic_10k`, `drawn_10k`, `drawn_10k_2ns`, `pll_settled`, `pll` among the headlines, and 17 of all circuits.
- **Every node, and not the saved ones alone** (`research/final/looks.txt`; one run of each program): the most that the two lie apart at any node and time is 2.6 mV on `logic_10k`, 2.4 mV on `drawn_10k_2ns`, 0.3 mV on `logic_10k_awake`, 3.8 mV on `asap7_4000`, 2.4 mV on `pll_settled`.
- **`drawn_10k`:** 28 of 5,231 nodes lie over 10 mV apart for a moment, the most 40 mV, where ngspice takes one point more. Against a careful run at every node the two are equally far off (1.99 and 1.98 mV rms, 167 mV at the most on both), but on those 28 nodes ngspice is the nearer one.
- **`layout_rw`:** no careful run exists, so nobody judges it but ngspice's own run. All 37 nodes that it kept agree with ours, at most 3.0 mV apart. One of them, `n703`, is a race: it falls at 17.15 ns in ours and in ngspice as it comes, and at 6.80 ns in ngspice with `bypass=1`. So ours goes the way of the first, and ngspice is no judge of that node.
- **`pll`:** the two programs start from different points, and each is held against the careful run from its own start. 124 of 4,127 nodes lie over 10 mV apart, up to 361 mV. Mostly it is ngspice whose start is not at rest (`HANDOFF.md`, 27 December), but one is our fault: net `n1614` stands at 0.38 V for ngspice's 0.49, behind a wire that is 5 mV off (`ISSUES.md`). The saved nodes hardly swing, so the small error in the table hides this. Quote its speed only with this sentence.

## 4. Each circuit

`c1` and `c4`, the copies, say how far two runs of ours lie apart, on one core and on four. Most circuits here take milliseconds, so a few hundredths mean nothing; the median distance is 1.1%, the most 14%.

| Circuit | One core, ms: ours; ngspice; times | Up to four | As typed | rms error: ours, ngspice | Copies | Turns | Remark |
|---|---|---|---|---|---|---|---|
| `ab_integ.tran` | 145.4; s1 147.9; **1.02** | 99.26; s1 147.9; **1.49** | 99.46; s1 147.9; **1.49** | 9.3e-06, 3.5e-05 | -1%, +1% | 3 |  |
| `ab_opamp.tran` | 76.94; s1 79.82; **1.04** | 54.29; s1 79.82; **1.47** | 54.44; s1 79.82; **1.47** | 8.2e-06, 7.7e-06 | -0%, -1% | 3 |  |
| `ac_amp_100.ac` | 7.94; s1 22.37; **2.82** | 7.974; s1 22.37; **2.81** | 8.029; s1 22.37; **2.79** | 2.5e-13, 2.2e-16 | +1%, -3% | 3 |  |
| `ac_cs_1001.ac` | 4.113; n1 6.617; **1.61** | 4.807; n1 6.617; **1.38** | 4.081; n1 6.617; **1.62** | 1.9e-13, 1.9e-16 | -1%, -1% | 3 |  |
| `active_filter.ac` | 3.683; s1 5.532; **1.50** | 4.414; s1 5.532; **1.25** | 3.771; s1 5.532; **1.47** | 8.4e-15, 1.1e-15 | -3%, -1% | 3 | held out |
| `active_filter.tran` | 6.28; s1 10.8; **1.72** | 6.843; s1 10.8; **1.58** | 6.272; s1 10.8; **1.72** | 4.0e-04, 4.0e-04 | -3%, +4% | 3 | held out |
| `add20.tran` | 522.3; n1 1558; **2.98** | 296.2; n1 1558; **5.26** | 301.6; n1 1558; **5.16** | 4.2e-03, 4.2e-03 | -0%, +0% | 3 |  |
| `add32.tran` | 2.194e+04; n1b 4.887e+04; **2.23** | 9325; n1b 4.887e+04; **5.24** | 9252; n1b 4.887e+04; **5.28** | 1.7e-02, 1.8e-02 | +0%, -1% | 1 | held out |
| `adder_monte_carlo.op` | 4.511; s1 14.97; **3.32** | 5.128; n4 13.24; **2.58** | 5.085; n4 13.24; **2.60** | 2.2e-16, 2.2e-16 | +2%, -3% | 3 |  |
| `adder_monte_carlo.tran` | 20.49; s1 93.66; **4.57** | 12.36; s4 43.85; **3.55** | 12.51; s4 43.85; **3.50** | 1.4e-03, 1.4e-03 | -1%, -2% | 3 |  |
| `arom.tran` | 179; s1 409.4; **2.29** | 122.1; s1 409.4; **3.35** | 123; s1 409.4; **3.33** | 8.6e-03, 8.3e-03 | -0%, -0% | 3 | held out |
| `bandgap.dc` | 4.706; s1 6.068; **1.29** | 5.079; s1 6.068; **1.19** | 4.941; s1 6.068; **1.23** | 4.7e-06, 2.2e-03 | +0%, -3% | 3 |  |
| `bandgap.tran` | 8.144; s1 10; **1.23** | 9.123; s1 10; **1.10** | 8.291; s1 10; **1.21** | 6.4e-05, 6.4e-05 | -2%, -3% | 3 |  |
| `behavioural_limiter.tran` | 4.59; s1 6.322; **1.38** | 5.313; s1 6.322; **1.19** | 4.695; s1 6.322; **1.35** | 5.8e-04, 6.0e-04 | -7%, -4% | 3 |  |
| `buck_converter.tran` | 76.78; ours wrong | 86.35; ours wrong | 77.03; ours wrong | 2.7e-02, 1.0e-01 | -0%, +0% | 3 | held out; t1: ours wrong; t4: ours wrong; typed: ours wrong; s1 wrong; s4 wrong |
| `bus_32.tran` | 107; n1 479.2; **4.48** | 89.24; n4 396.5; **4.44** | 89.79; n4 396.5; **4.42** | 2.5e-03, 2.5e-03 | -0%, -1% | 3 |  |
| `bus_package.tran` | 99.36; n1 294.4; **2.96** | 73.14; n4 153.8; **2.10** | 73.24; n4 153.8; **2.10** | 1.4e-03, 1.4e-03 | -0%, -0% | 3 | held out |
| `caravel_clocking.tran` | 1698; no setting of ngspice right | 1019; no setting of ngspice right | 1049; no setting of ngspice right | 2.4e-03, 2.0e-02 | +0%, +2% | 1 | t1: no setting of ngspice right, in no median; t4: no setting of ngspice right, in no median; typed: no setting of ngspice right, in no median; n1 wrong; n4 wrong; n1b wrong; n4b wrong |
| `caravel_clocking_use.tran` | 4135; no setting of ngspice right | 2283; no setting of ngspice right | 2217; no setting of ngspice right | 1.6e-03, 1.1e+03 | -0%, -5% | 1 | t1: no setting of ngspice right, in no median; t4: no setting of ngspice right, in no median; typed: no setting of ngspice right, in no median; n1 wrong; n4 wrong; n1b wrong; n4b wrong |
| `cell_corners.tran` | 9.408; s1 21.22; **2.26** | 7.912; n4 14.14; **1.79** | 9.194; n4 14.14; **1.54** | 6.5e-04, 6.5e-04 | -4%, -4% | 3 |  |
| `chain_1k_psp.tran` | 1744; s1 4062; **2.33** | 575.3; n4b 1984; **3.45** | 506.3; n4b 1984; **3.92** | 3.7e-01, 3.7e-01 | -4%, -2% | 3 |  |
| `chain_analog.tran` | 7.601; s1 19.86; **2.61** | 8.022; s4 13.7; **1.71** | 7.687; s4 13.7; **1.78** | 8.0e-03, 8.0e-03 | -1%, +1% | 3 |  |
| `charge_pump.tran` | 157.3; s1 221; **1.40** | 159.8; s1 221; **1.38** | 158.9; s1 221; **1.39** | 1.8e-04, 1.8e-04 | +2%, +1% | 3 |  |
| `clock_tree.tran` | 256.4; n1b 1104; **4.31** | 151.7; s4 693.4; **4.57** | 156.7; s4 693.4; **4.42** | 2.4e-04, 4.0e-04 | -0%, +1% | 3 | held out |
| `colpitts.op` | 3.67; s1 5.07; **1.38** | 4.647; s1 5.07; **1.09** | 3.782; s1 5.07; **1.34** | 1.2e-05, 4.3e-06 | -0%, -5% | 3 |  |
| `colpitts.tran` | 12.11; s1 15.55; **1.28** | 12.84; s1 15.55; **1.21** | 12.48; s1 15.55; **1.25** | 6.2e-03, 5.8e-03 | -0%, +1% | 3 |  |
| `cram.tran` | 53.53; s1 111.3; **2.08** | 38.43; s1 111.3; **2.90** | 38.72; s1 111.3; **2.87** | 2.4e-03, 1.7e-03 | -0%, +1% | 3 | held out |
| `crossing.tran` | 7.581; s1 12.91; **1.70** | 7.961; s4 11.84; **1.49** | 7.746; s4 11.84; **1.53** | 2.5e-04, 2.5e-04 | +4%, -2% | 3 |  |
| `crowd.tran` | 65.4; s1 732.3; **11.20** | 40.36; s4 302.5; **7.50** | 40.94; s4 302.5; **7.39** | 1.4e-03, 1.4e-03 | +0%, +0% | 3 |  |
| `crystal_oscillator.tran` | 173.4; s1 267.6; **1.54** | 173.3; s1 267.6; **1.54** | 172.5; s1 267.6; **1.55** | 1.3e-02, 1.3e-02 | +0%, +1% | 3 |  |
| `dac.tran` | 666.5; n1b 3179; **4.77** | 361.1; n1b 3179; **8.80** | 360.6; n1b 3179; **8.81** | 1.9e-04, 1.9e-04 | -0%, +0% | 3 |  |
| `dc_sweep_1024.dc` | 33.5; s1 190.6; **5.69** | 13.63; s4 76.94; **5.65** | 13.09; s4 76.94; **5.88** | 3.3e-07, 1.0e-05 | +0%, -1% | 3 |  |
| `dc_sweep_64.dc` | 6.573; n1 26.34; **4.01** | 5.764; s4 14.73; **2.56** | 6.659; s4 14.73; **2.21** | 4.2e-07, 1.9e-05 | +5%, -2% | 3 |  |
| `digital_pll.tran` | 3195; n1 1.242e+04; **3.89** | 1692; n4 9965; **5.89** | 1634; n4 9965; **6.10** | 1.9e-03, 3.3e-03 | -2%, -3% | 1 | n1b wrong; n4b wrong |
| `ecl_chain_1k.op` | 212.5; n1 628.9; **2.96** | 124; n1 628.9; **5.07** | 213.3; n1 628.9; **2.95** | 1.5e-14, 3.3e-14 | +0%, +1% | 3 |  |
| `ecl_chain_1k.tran` | 606.4; n1b 1193; **1.97** | 310.5; n4b 1182; **3.81** | 309.1; n4b 1182; **3.82** | 1.1e-01, 1.3e-01 | -0%, -0% | 3 |  |
| `filter_bank_1k.ac` | 9.904; s1 36.84; **3.72** | 10.33; s1 36.84; **3.57** | 9.764; s1 36.84; **3.77** | 1.9e-12, 1.2e-06 | -2%, -6% | 3 |  |
| `filter_bank_1k.noise` | 31.32; s1 72.02; **2.30** | 31.5; s4 70.99; **2.25** | 31.57; s4 70.99; **2.25** | 8.5e-10, 3.2e-07 | +0%, -2% | 3 |  |
| `filter_bank_1k.op` | 5.491; s1 23.2; **4.23** | 5.952; s4 22.35; **3.75** | 5.456; s4 22.35; **4.10** | 1.1e-13, 6.8e-08 | +2%, -1% | 3 |  |
| `filter_bank_1k.tran` | 211.4; s1 1416; **6.70** | 111.2; n4 683; **6.14** | 110.6; n4 683; **6.17** | 7.0e-05, 2.2e-05 | -0%, +14% | 3 |  |
| `finfet_sram.tran` | 2213; s1 2807; **1.27** | 733.6; n4 1420; **1.94** | 697; n4 1420; **2.04** | 3.9e-04, 3.8e-04 | +3%, +1% | 3 |  |
| `g1310.tran` | 11.44; s1 15.28; **1.34** | 9.597; s1 15.28; **1.59** | 9.759; s1 15.28; **1.57** | 2.9e-03, 3.1e-03 | -1%, +1% | 3 |  |
| `gilbert_mixer.noise` | 3.874; s1 5.487; **1.42** | 4.753; s1 5.487; **1.15** | 4.014; s1 5.487; **1.37** | 4.6e-07, 3.0e-07 | +3%, -5% | 3 |  |
| `gilbert_mixer.tran` | 33.12; s1 47.21; **1.43** | 35.8; s1 47.21; **1.32** | 32.91; s1 47.21; **1.43** | 6.3e-04, 6.3e-04 | -0%, -0% | 3 |  |
| `gm17.tran` | 7.169; s1 12.06; **1.68** | 7.311; s1 12.06; **1.65** | 7.263; s1 12.06; **1.66** | 2.6e-03, 2.6e-03 | +2%, +1% | 3 |  |
| `gm6.tran` | 5.496; s1 7.119; **1.30** | 6.355; s1 7.119; **1.12** | 5.683; s1 7.119; **1.25** | 3.3e-03, 3.2e-03 | +0%, +1% | 3 |  |
| `grid_1m.op` | 1.198e+04; n1 6.71e+04; **5.60** | 8731; not compared | 8259; not compared | 3.2e-13, 8.1e-14 | +0%, +1% | 1 | t4: not compared, for too few turns count, in no median; typed: not compared, for too few turns count, in no median |
| `grid_ac_1k.ac` | 22.43; n1 69.21; **3.09** | 18.16; n1 69.21; **3.81** | 17.8; n1 69.21; **3.89** | 1.1e-13, 1.2e-15 | -1%, -0% | 3 |  |
| `hussamp.tran` | 6.088; s1 6.921; **1.14** | 6.708; s1 6.921; **1.03** | 6.291; s1 6.921; **1.10** | 1.4e-03, 1.5e-03 | +3%, -8% | 3 |  |
| `jfet_preamp.ac` | 3.725; s1 5.498; **1.48** | 4.714; s1 5.498; **1.17** | 3.929; s1 5.498; **1.40** | 2.5e-09, 2.5e-09 | -5%, -6% | 3 |  |
| `jfet_preamp.noise` | 3.603; s1 5.4; **1.50** | 4.418; s1 5.4; **1.22** | 3.758; s1 5.4; **1.44** | 5.5e-08, 1.1e-09 | -2%, +2% | 3 |  |
| `jfet_preamp.op` | 3.636; s1 5.057; **1.39** | 4.517; s1 5.057; **1.12** | 3.638; s1 5.057; **1.39** | 1.4e-08, 1.4e-08 | -4%, -4% | 3 |  |
| `jfet_preamp.tran` | 9.568; s1 11.11; **1.16** | 10.4; s1 11.11; **1.07** | 9.73; s1 11.11; **1.14** | 1.2e-04, 1.2e-04 | +4%, +3% | 3 |  |
| `jge.tran` | 899.5; n1 1627; **1.81** | 546.3; n1 1627; **2.98** | 565.6; n1 1627; **2.88** | 3.1e-04, 3.1e-04 | -1%, -0% | 3 |  |
| `ladder_20.tran` | 3.793; s1 5.505; **1.45** | 4.967; s1 5.505; **1.11** | 3.984; s1 5.505; **1.38** | 6.3e-04, 6.3e-04 | -2%, -8% | 3 |  |
| `latch.tran` | 6.821; s1 15.69; **2.30** | 7.307; s4 11.99; **1.64** | 6.932; s4 11.99; **1.73** | 2.0e-03, 2.0e-03 | -1%, -4% | 3 |  |
| `latches_1k.op` | 5.978; s1 27.66; **4.63** | 6.286; s4 27.17; **4.32** | 6.127; s4 27.17; **4.43** | 1.8e-15, 1.8e-15 | -1%, -1% | 3 |  |
| `layout_100k.tran` | 1.512e+04; n1b 2.878e+05; **19.03** | 7743; n4 2.767e+05; **35.74** | 8080; n4 2.767e+05; **34.25** | 7.6e-04, 1.1e-03 | +0%, -0% | 1 |  |
| `lc_vco.tran` | 18.5; s1 31.85; **1.72** | 19.4; s4 29.08; **1.50** | 18.79; s4 29.08; **1.55** | 8.0e-03, 8.0e-03 | +0%, +0% | 3 |  |
| `ldo_load_step.ac` | 3.899; s1 5.495; **1.41** | 4.854; s1 5.495; **1.13** | 4.21; s1 5.495; **1.31** | 3.7e-05, 1.1e-13 | +1%, +0% | 3 |  |
| `ldo_load_step.noise` | 3.824; s1 5.487; **1.43** | 5.004; s1 5.487; **1.10** | 4.034; s1 5.487; **1.36** | 2.1e-05, 7.7e-15 | +1%, -7% | 3 |  |
| `ldo_load_step.op` | 3.732; s1 5.327; **1.43** | 4.912; s1 5.327; **1.08** | 3.903; s1 5.327; **1.36** | 2.8e-06, 5.9e-13 | -1%, +2% | 3 |  |
| `ldo_load_step.tran` | 12.41; s1 15.11; **1.22** | 13.35; s1 15.11; **1.13** | 12.55; s1 15.11; **1.20** | 1.5e-03, 1.5e-03 | -2%, +3% | 3 |  |
| `line_driver.tran` | 40.47; s1 59.78; **1.48** | 29.11; s4 46.66; **1.60** | 41.18; s4 46.66; **1.13** | ,  | +0%, -1% | 3 | held out; not judged: the careful run stops short |
| `linear_supply.tran` | 10.36; s1 12.78; **1.23** | 11.79; s1 12.78; **1.08** | 10.59; s1 12.78; **1.21** | 6.1e-04, 6.4e-04 | +1%, +2% | 3 |  |
| `lna_sige.ac` | 3.974; s1 5.263; **1.32** | 4.995; s1 5.263; **1.05** | 4.32; s1 5.263; **1.22** | 8.6e-12, 1.5e-10 | +4%, +2% | 3 |  |
| `lna_sige.noise` | 3.979; s1 5.431; **1.36** | 4.667; s1 5.431; **1.16** | 3.931; s1 5.431; **1.38** | 5.4e-04, 2.5e-10 | -1%, -1% | 3 |  |
| `lna_sige.op` | 3.749; s1 5.358; **1.43** | 4.732; s1 5.358; **1.13** | 3.869; s1 5.358; **1.38** | 0.0e+00, 0.0e+00 | +3%, -7% | 3 |  |
| `load_switch.tran` | 10.63; s1 13.59; **1.28** | 12.15; s1 13.59; **1.12** | 10.62; s1 13.59; **1.28** | 3.9e-05, 1.3e-04 | -0%, -1% | 3 |  |
| `logic_100.tran` | 29.36; s1 113.5; **3.87** | 16.53; n4 53.41; **3.23** | 16.62; n4 53.41; **3.21** | 3.8e-03, 3.8e-03 | -5%, -0% | 3 |  |
| `logic_100_m4.tran` | 28.27; s1 113; **4.00** | 16.62; s4 51.37; **3.09** | 16.63; s4 51.37; **3.09** | 3.7e-03, 3.7e-03 | -1%, -0% | 3 |  |
| `logic_100_rc.tran` | 30.82; s1 119.7; **3.88** | 19.59; s4 58.03; **2.96** | 19.49; s4 58.03; **2.98** | 5.5e-03, 5.5e-03 | +0%, -2% | 3 |  |
| `logic_100_t50.tran` | 23.68; s1 94.34; **3.98** | 14.7; s4 43.83; **2.98** | 14.95; s4 43.83; **2.93** | 1.4e-02, 1.4e-02 | +1%, -1% | 3 |  |
| `logic_10k.tran` | 333.7; n1 1.245e+04; **37.32** | 155.5; n4 1.11e+04; **71.35** | 210.2; n4 1.11e+04; **52.78** | 9.5e-04, 9.4e-04 | -0%, -1% | 1 | n1b wrong; n4b wrong |
| `logic_10k_asleep.tran` | 225; n1 9124; **40.54** | 114.3; n4 7457; **65.22** | 153.9; n4 7457; **48.46** | 2.2e-03, 2.2e-03 | -0%, +4% | 3 | n1b wrong; n4b wrong |
| `logic_10k_awake.tran` | 521; n1b 3341; **6.41** | 162.5; n4b 2139; **13.16** | 182.1; n4b 2139; **11.75** | 7.0e-03, 6.5e-03 | -0%, +5% | 3 |  |
| `logic_10k_coil.tran` | 619.7; n1 1.868e+04; **30.14** | 299.5; n4 1.541e+04; **51.45** | 342; n4 1.541e+04; **45.04** | 1.4e-03, 1.4e-03 | +3%, +0% | 1 | n1b wrong; n4b wrong |
| `logic_10k_mos1.tran` | 1475; n1b 1.16e+05; **78.64** | 772.2; n1b 1.16e+05; **150.19** | 896.3; n1b 1.16e+05; **129.39** | 4.5e-02, 2.6e-02 | -2%, +4% | 1 |  |
| `logic_1k.tran` | 165.7; n1 1275; **7.70** | 97.78; n4 624.2; **6.38** | 97.58; n4 624.2; **6.40** | 3.4e-03, 3.4e-03 | +0%, +0% | 3 | n1b wrong; n4b wrong |
| `logic_1k_ammeter.tran` | 168.3; n1 1278; **7.60** | 99.74; n4 577.6; **5.79** | 99.36; n4 577.6; **5.81** | 3.7e-03, 3.7e-03 | -0%, -0% | 3 | n1b wrong; n4b wrong |
| `logic_1k_coil.tran` | 234.5; n1 1373; **5.85** | 133.7; n4 684.9; **5.12** | 133.8; n4 684.9; **5.12** | 5.6e-03, 5.6e-03 | +0%, +1% | 3 | n1b wrong; n4b wrong |
| `logic_1k_line.tran` | 172.8; ours wrong | 101.7; ours wrong | 100.1; ours wrong | 5.3e-03, 9.2e-04 | -3%, -2% | 3 | t1: ours wrong; t4: ours wrong; typed: ours wrong |
| `logic_1k_pwl.tran` | 199.8; n1 1438; **7.20** | 112.1; n4 615.9; **5.49** | 112.7; n4 615.9; **5.47** | 6.2e-03, 6.2e-03 | -1%, +1% | 3 | n1b wrong; n4b wrong |
| `logic_1k_rc.tran` | 214.1; n1 1400; **6.54** | 131.7; n4 655.6; **4.98** | 132.2; n4 655.6; **4.96** | 5.7e-03, 5.7e-03 | -1%, +0% | 3 | n1b wrong; n4b wrong |
| `logic_1k_resistive.tran` | 315.5; n1b 1185; **3.76** | 153.8; n4 761.8; **4.95** | 153.8; n4 761.8; **4.95** | 5.2e-03, 4.9e-03 | -0%, +0% | 3 |  |
| `logic_1k_switch.tran` | 364.7; no setting of ngspice right | 161.6; no setting of ngspice right | 167.9; no setting of ngspice right | 9.1e-03, 8.0e-03 | -5%, -0% | 3 | t1: no setting of ngspice right, in no median; t4: no setting of ngspice right, in no median; typed: no setting of ngspice right, in no median; n1 wrong; n4 wrong; n1b wrong; n4b wrong |
| `logic_1k_t50.tran` | 145.9; n1 1073; **7.35** | 86.22; n4 465.4; **5.40** | 86.08; n4 465.4; **5.41** | 2.2e-02, 2.2e-02 | +0%, +0% | 3 | n1b wrong; n4b wrong |
| `mcnc_latch.tran` | 7.641; no setting of ngspice right | 9.157; no setting of ngspice right | 7.928; no setting of ngspice right | 1.3e-03, 5.9e-03 | +2%, +2% | 3 | t1: no setting of ngspice right, in no median; t4: no setting of ngspice right, in no median; typed: no setting of ngspice right, in no median; s1 wrong; s4 wrong |
| `mcnc_opampal.tran` | 71.67; s1 140.9; **1.97** | 56.91; s1 140.9; **2.48** | 57.08; s1 140.9; **2.47** | 2.0e-04, 2.2e-04 | -0%, -0% | 3 |  |
| `mcnc_rca.tran` | 5.537; s1 7.216; **1.30** | 6.308; s1 7.216; **1.14** | 5.726; s1 7.216; **1.26** | 1.8e-03, 1.8e-03 | -3%, -1% | 3 |  |
| `mesh_100.tran` | 20.93; n1 81.23; **3.88** | 17.96; n4 62.55; **3.48** | 17.95; n4 62.55; **3.48** | 3.8e-03, 3.8e-03 | -0%, +0% | 3 |  |
| `mesh_16.tran` | 7.776; n1 18.03; **2.32** | 7.824; n4 14.44; **1.85** | 7.83; n4 14.44; **1.84** | 3.2e-03, 3.2e-03 | +2%, +2% | 3 |  |
| `mesh_16_stiff.tran` | 7.849; n1 17.84; **2.27** | 7.797; n4 14.04; **1.80** | 7.751; n4 14.04; **1.81** | 1.4e-03, 1.4e-03 | -3%, -2% | 3 |  |
| `mesh_600.tran` | 88.85; n1 1132; **12.74** | 56.58; n4 973.7; **17.21** | 56.84; n4 973.7; **17.13** | 4.1e-03, 4.2e-03 | -0%, +7% | 3 |  |
| `mosrect.tran` | 8.352; s1 13.06; **1.56** | 9.346; s1 13.06; **1.40** | 8.569; s1 13.06; **1.52** | 7.5e-05, 4.6e-05 | +1%, -1% | 3 | held out |
| `mux8.tran` | 382.2; n1 851.4; **2.23** | 262.3; n1 851.4; **3.25** | 261.2; n1 851.4; **3.26** | 5.6e-03, 6.2e-03 | -0%, -1% | 3 |  |
| `nand.tran` | 21.95; s1 38.17; **1.74** | 18.92; s1 38.17; **2.02** | 21.86; s1 38.17; **1.75** | 1.4e-03, 1.4e-03 | +1%, -0% | 3 |  |
| `one_transistor.tran` | 4.098; n1 5.775; **1.41** | 4.961; n1 5.775; **1.16** | 4.237; n1 5.775; **1.36** | 3.7e-03, 3.7e-03 | -2%, +5% | 3 |  |
| `op_chain_100.op` | 3.977; s1 8.587; **2.16** | 4.824; s1 8.587; **1.78** | 4.126; s1 8.587; **2.08** | 4.4e-16, 7.9e-15 | -4%, -6% | 3 |  |
| `op_chain_10k.op` | 18.69; n1 3833; **205.07** | 16.04; n4 2375; **148.10** | 16.65; n4 2375; **142.68** | 4.4e-16, 2.2e-16 | +1%, +1% | 3 |  |
| `op_chain_1k.op` | 5.061; n1 92.7; **18.32** | 5.713; n4 51.8; **9.07** | 5.435; n4 51.8; **9.53** | 4.4e-16, 2.2e-16 | +0%, -2% | 3 |  |
| `op_mesh_1k.op` | 17.11; n1 280.5; **16.39** | 16.56; n4 251.2; **15.16** | 17.19; n4 251.2; **14.61** | 2.3e-13, 1.8e-14 | +0%, +1% | 3 |  |
| `op_mesh_1k_shuffled.op` | 21.7; n1 352.8; **16.26** | 20.71; n1 352.8; **17.04** | 20.7; n1 352.8; **17.05** | 2.0e-13, 1.4e-14 | -1%, +0% | 3 |  |
| `opamp_loop.tran` | 7.241; s1 12.67; **1.75** | 7.174; s4 10.84; **1.51** | 7.405; s4 10.84; **1.46** | 3.6e-04, 3.6e-04 | -1%, +1% | 3 |  |
| `opamp_macromodel.ac` | 3.822; s1 5.342; **1.40** | 4.627; s1 5.342; **1.15** | 4.518; s1 5.342; **1.18** | 1.8e-15, 2.0e-16 | -6%, -2% | 3 |  |
| `opamp_macromodel.op` | 3.877; s1 5.143; **1.33** | 4.498; s1 5.143; **1.14** | 3.715; s1 5.143; **1.38** | 0.0e+00, 0.0e+00 | -8%, -4% | 3 |  |
| `opamp_macromodel.tran` | 4.847; s1 6.847; **1.41** | 5.598; s1 6.847; **1.22** | 4.967; s1 6.847; **1.38** | 3.7e-04, 3.7e-04 | +0%, -3% | 3 |  |
| `opamp_open.tran` | 7.186; s1 11.95; **1.66** | 7.078; n4 10.73; **1.52** | 7.893; n4 10.73; **1.36** | 3.9e-04, 3.9e-04 | +0%, -0% | 3 |  |
| `opamp_two_stage.ac` | 4.098; s1 7.314; **1.78** | 5.163; s1 7.314; **1.42** | 4.143; s1 7.314; **1.77** | 1.1e-12, 1.5e-14 | +1%, -6% | 3 |  |
| `opamp_two_stage.noise` | 4.433; s1 7.574; **1.71** | 5.272; s1 7.574; **1.44** | 4.522; s1 7.574; **1.68** | 7.0e-10, 7.0e-16 | -1%, +4% | 3 |  |
| `opamp_two_stage.op` | 3.969; s1 6.749; **1.70** | 4.68; s1 6.749; **1.44** | 4.505; s1 6.749; **1.50** | 1.1e-15, 4.6e-15 | +1%, +3% | 3 |  |
| `opamp_two_stage.tran` | 23.97; s1 41.83; **1.74** | 17.05; s4 27.62; **1.62** | 24.42; s4 27.62; **1.13** | 8.8e-05, 8.8e-05 | +1%, -0% | 3 |  |
| `pchip.tran` | 4779; s1 1.715e+04; **3.59** | 2922; s1 1.715e+04; **5.87** | 2887; s1 1.715e+04; **5.94** | ,  | +0%, +6% | 1 | not judged: the careful run stops short |
| `pll_1k.tran` | 783.7; n1b 6192; **7.90** | 435.9; n4b 3028; **6.95** | 437.1; n4b 3028; **6.93** | 2.8e-04, 2.0e-04 | -5%, +4% | 3 |  |
| `pll_with_loop.tran` | 2004; s1 7656; **3.82** | 1244; s4 3247; **2.61** | 1168; s4 3247; **2.78** | 4.1e-04, 4.1e-04 | -1%, -8% | 3 | held out |
| `power_grid_ibm.op` | 6676; n1 7.859e+04; **11.77** | 6429; not compared | 6138; not compared | 2.5e-12, 2.4e-13 | +13%, -4% | 1 | held out; t4: not compared, for too few turns count, in no median; typed: not compared, for too few turns count, in no median |
| `pulse_train.tran` | 6.742; s1 9.206; **1.37** | 7.425; s1 9.206; **1.24** | 6.925; s1 9.206; **1.33** | 1.2e-02, 1.2e-02 | -3%, -0% | 3 |  |
| `pump.tran` | 5.803; s1 7.266; **1.25** | 6.596; s1 7.266; **1.10** | 5.999; s1 7.266; **1.21** | 9.4e-02, 9.3e-02 | -1%, +5% | 3 | held out |
| `ram2k.tran` | 2.592e+04; no setting of ngspice right | 1.364e+04; no setting of ngspice right | 1.515e+04; no setting of ngspice right | 2.2e-03, 1.8e-01 | -1%, +2% | 1 | held out; t1: no setting of ngspice right, in no median; t4: no setting of ngspice right, in no median; typed: no setting of ngspice right, in no median; n1 wrong; n4 wrong; n1b wrong; n4b wrong |
| `rc.tran` | 3.658; n1 5.338; **1.46** | 4.305; n1 5.338; **1.24** | 3.737; n1 5.338; **1.43** | 6.9e-04, 6.9e-04 | -5%, -1% | 3 |  |
| `relay_flyback.tran` | 23.53; s1 31.55; **1.34** | 24.45; s1 31.55; **1.29** | 24; s1 31.55; **1.31** | 2.5e-03, 2.5e-03 | -0%, +0% | 3 | held out |
| `rich3.tran` | 182.2; n1 354.6; **1.95** | 119.1; n1 354.6; **2.98** | 119.6; n1 354.6; **2.97** | 4.5e-03, 4.9e-03 | +0%, -0% | 3 |  |
| `ring.tran` | 44.38; n1 3244; **73.10** | 33.36; s4 3073; **92.14** | 33.27; s4 3073; **92.38** | 8.6e-03, 1.0e-02 | -3%, +1% | 3 | held out |
| `ring_100.tran` | 14.13; n1 55.04; **3.89** | 9.571; n4 27.98; **2.92** | 9.605; n4 27.98; **2.91** | 6.8e-04, 6.8e-04 | +0%, +1% | 3 |  |
| `ring_10k.tran` | 302; n1b 3748; **12.41** | 110.5; n4b 2433; **22.02** | 121.6; n4b 2433; **20.01** | 2.7e-03, 2.7e-03 | -0%, -2% | 3 |  |
| `ring_1k.tran` | 58.69; n1 575.8; **9.81** | 33.41; n4 242.3; **7.25** | 33.87; n4 242.3; **7.15** | 6.9e-04, 6.8e-04 | +0%, +4% | 3 |  |
| `ring_pss_1k.tran` | 27.15; n1b 242.1; **8.92** | 20.83; n4b 144.2; **6.93** | 21.03; n4b 144.2; **6.86** | 1.3e-01, 1.3e-01 | -2%, -0% | 3 |  |
| `rlc.tran` | 3.646; s1 5.453; **1.50** | 4.483; s1 5.453; **1.22** | 4.088; s1 5.453; **1.33** | 4.9e-03, 4.9e-03 | -2%, -2% | 3 |  |
| `sampler_100.tran` | 17.79; s1 70.44; **3.96** | 11.86; s4 34.32; **2.89** | 11.9; s4 34.32; **2.88** | 5.0e-03, 5.0e-03 | +0%, -1% | 3 |  |
| `sampler_100_t50.tran` | 12.81; s1 44.13; **3.45** | 9.128; s4 23.27; **2.55** | 9.358; s4 23.27; **2.49** | 8.3e-03, 8.3e-03 | -3%, +1% | 3 |  |
| `sampler_10k.tran` | 449.4; n1b 5046; **11.23** | 167.4; n4b 3858; **23.04** | 195.5; n4b 3858; **19.73** | 3.4e-03, 3.8e-03 | -0%, +10% | 3 |  |
| `sampler_1k.tran` | 106.4; n1 656.5; **6.17** | 51.8; n4 273.4; **5.28** | 51.9; n4 273.4; **5.27** | 3.7e-03, 3.7e-03 | -0%, +5% | 3 |  |
| `sampler_1k_t50.tran` | 71.22; n1 384.2; **5.39** | 35.71; n4 172.6; **4.83** | 35.49; n4 172.6; **4.86** | 5.3e-03, 5.3e-03 | +0%, -0% | 3 |  |
| `schmitecl.tran` | 4.303; s1 6.049; **1.41** | 5.252; s1 6.049; **1.15** | 4.629; s1 6.049; **1.31** | 5.2e-02, 5.2e-02 | +5%, +5% | 3 |  |
| `schmitfast.dc` | 14.61; s1 15.65; **1.07** | 8.066; s1 15.65; **1.94** | 14.79; s1 15.65; **1.06** | 4.0e-07, 8.5e-07 | -0%, -1% | 3 |  |
| `schmitt_sweep.dc` | 4.825; s1 6.274; **1.30** | 5.236; s1 6.274; **1.20** | 5.14; s1 6.274; **1.22** | 8.3e-07, 4.2e-06 | -2%, -1% | 3 |  |
| `schmitt_sweep.down` | 5.145; s1 6.614; **1.29** | 5.609; s1 6.614; **1.18** | 5.331; s1 6.614; **1.24** | 9.7e-07, 3.8e-06 | -2%, -6% | 3 |  |
| `sense_amp_column.op` | 42.82; n1 7234; **168.92** | 27.64; n1 7234; **261.76** | 28.59; n1 7234; **253.00** | 3.5e-14, 1.9e-14 | -0%, -1% | 3 |  |
| `sense_amp_column.tran` | 422.1; n1 1.555e+04; **36.83** | 172.5; n4 1.166e+04; **67.58** | 206.7; n4 1.166e+04; **56.39** | 2.0e-03, 2.0e-03 | -4%, -0% | 1 | n1b wrong; n4b wrong |
| `sleeper.tran` | 8.368; s1 23.6; **2.82** | 9.041; s4 15.52; **1.72** | 8.429; s4 15.52; **1.84** | 5.6e-04, 5.6e-04 | -1%, +5% | 3 |  |
| `slowlatch.tran` | 11.92; s1 18.17; **1.52** | 10.94; s1 18.17; **1.66** | 12.26; s1 18.17; **1.48** | 5.1e-04, 1.3e-03 | +0%, +2% | 3 |  |
| `snap.tran` | 6.174; s1 10.75; **1.74** | 6.354; s4 9.031; **1.42** | 6.08; s4 9.031; **1.49** | 2.5e-03, 2.5e-03 | -4%, +4% | 3 |  |
| `soi_ring.tran` | 148.1; n1b 331.8; **2.24** | 56.23; n1b 331.8; **5.90** | 55.61; n1b 331.8; **5.97** | 8.6e-02, 8.6e-02 | +1%, -1% | 3 |  |
| `sqrt.tran` | 7218; n1b 1.722e+04; **2.39** | 4017; n1b 1.722e+04; **4.29** | 3995; n1b 1.722e+04; **4.31** | 9.0e-04, 8.7e-04 | +0%, +0% | 1 |  |
| `sram.tran` | 1.041e+04; n1b 2.453e+04; **2.36** | 5931; n1b 2.453e+04; **4.14** | 5911; n1b 2.453e+04; **4.15** | 2.4e-04, 3.1e-03 | -0%, +1% | 1 | held out |
| `sram_100.tran` | 12.12; s1 37.63; **3.10** | 8.846; n4 21.2; **2.40** | 9.072; n4 21.2; **2.34** | 7.1e-03, 7.1e-03 | -8%, -1% | 3 |  |
| `sram_10k.tran` | 493.2; n1b 4954; **10.05** | 177.9; n4b 3332; **18.73** | 185.2; n4b 3332; **17.99** | 5.7e-03, 6.4e-03 | -0%, +13% | 3 |  |
| `sram_1k.tran` | 53.71; n1b 328.1; **6.11** | 31.19; n4b 159.9; **5.13** | 30.84; n4b 159.9; **5.19** | 7.2e-03, 8.4e-03 | +0%, -1% | 3 |  |
| `strongarm_offset.tran` | 8.166; s1 13.36; **1.64** | 7.309; s4 10.83; **1.48** | 8.448; s4 10.83; **1.28** | 4.9e-04, 4.9e-04 | +1%, +2% | 3 |  |
| `todd3.tran` | 6.322; s1 9.11; **1.44** | 6.611; s1 9.11; **1.38** | 6.624; s1 9.11; **1.38** | 1.3e-02, 1.3e-02 | -1%, +7% | 3 |  |
| `toronto.tran` | 24.5; s1 27.81; **1.14** | 19.22; s1 27.81; **1.45** | 19.56; s1 27.81; **1.42** | 3.8e-03, 3.8e-03 | -1%, -0% | 3 | held out |
| `tran_chain_100.tran` | 15.69; s1 62.76; **4.00** | 10.24; s4 30.38; **2.97** | 11.02; s4 30.38; **2.76** | 1.6e-03, 1.6e-03 | -2%, +1% | 3 |  |
| `tran_chain_10k.tran` | 223.5; n1 1.076e+04; **48.13** | 104.2; n4 6429; **61.68** | 138.3; n4 6429; **46.50** | 1.6e-03, 1.6e-03 | +0%, +1% | 3 | n1b wrong |
| `tran_chain_1k.tran` | 29.52; n1 627.7; **21.26** | 23.5; n4 262.4; **11.16** | 23.78; n4 262.4; **11.03** | 1.6e-03, 1.6e-03 | -1%, -1% | 3 | n1b wrong; n4b wrong |
| `tran_post_200.tran` | 35.22; s1 147.6; **4.19** | 25.99; s4 85.28; **3.28** | 25.92; s4 85.28; **3.29** | 8.5e-04, 8.5e-04 | -0%, -1% | 3 |  |
| `tran_post_200_shuffled.tran` | 37.23; s1 145; **3.89** | 28.18; s4 89.88; **3.19** | 27.27; s4 89.88; **3.30** | 8.5e-04, 8.5e-04 | -1%, -1% | 3 |  |
| `tran_post_2k.tran` | 181.8; n1 2273; **12.51** | 100.1; n4 1750; **17.49** | 118.3; n4 1750; **14.80** | 8.5e-04, 8.5e-04 | +1%, +1% | 3 |  |
| `v_ring_0v6.tran` | 94.52; n1 389.7; **4.12** | 44.89; n4 167.9; **3.74** | 45.54; n4 167.9; **3.69** | 1.7e-04, 1.7e-04 | +1%, +1% | 3 |  |
| `vreg.dc` | 4.635; s1 5.986; **1.29** | 5.366; s1 5.986; **1.12** | 4.84; s1 5.986; **1.24** | 7.9e-08, 1.2e-03 | -1%, +0% | 3 |  |

## 5. Where ngspice wins, and what we refuse or fail

- **ngspice is the more accurate** on `logic_1k_line`, `logic_10k_mos1` and the 28 nodes of `drawn_10k`, and its swing is the nearer on `buck_converter`.
- **We refuse** `gan_half_bridge.tran`: its model, ASM-HEMT, is in neither program.
- **We stop** in `logic_1k_psp.tran`, 0.96 ns into a run of 2 ("time step too small"). ngspice does not end it either: the deck gives its PSP transistors no capacitance and has no capacitor (`docs/research/16-log.md`).
- **We find no operating point** for `digital_pll_use.tran`. Its message warns that no direct current reaches `n1793`, the wire that stands off in `pll`. ngspice did not end the circuit in 900 s.
- **ngspice is nowhere faster** on a circuit that is measured here and that both get right, but on 46 of 154 circuits we are less than 1.5 times as fast on one core.
