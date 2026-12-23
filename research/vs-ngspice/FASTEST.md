# The core against the fastest ngspice, on one core and on two

23 December 2026, commit 4e65e1b6 (the core as main was, 65938dcb or before; `fastest.py`, `runner.sh fastest`). Nine jobs
on GitHub's runners, each with two real cores, all programs in turns in one job; raw output in `logs/fastest-4e65e1b6`. The
runners are shared machines: times are indicative, ratios of one job are what to read.

- *ngspice* 45.2: the faster of KLU and Sparse 1.3; on one core its serial build, on two its OpenMP build with two threads
  (the serial one was in the race and never won). Both with its own flags, `-O2`,
  for any x86-64; the core is compiled for the machine it runs on. What that is worth: "Did we choose a weak rival?" below.
- *default*: the core as its planner runs it. *replay*: with `bypass=budget published=updated` pinned.
- Transient against transient; gains are ngspice's median time over the core's. "Whole run" adds set-up and operating point.

## By size: geometric mean over the circuits (least to most of any run)

| Group | default, 1 core | default, 2 | replay, 1 | replay, 2 |
|---|---|---|---|---|
| 1k (10 circuits) | 5.51 (4.41 to 7.8) | 3.89 (3.16 to 7.35) | 7.93 (5.97 to 20) | 6.36 (4.95 to 13.3) |
| layouts (4 circuits) | 6.92 (5.62 to 7.78) | 7.96 (6.68 to 9.52) | 8.77 (7.05 to 10.5) | 10.5 (8.55 to 14.2) |
| 10k (4 circuits) | 7.65 (5.27 to 16.1) | 9.39 (5.83 to 21.6) | 12.7 (6.63 to 26.8) | 13.7 (6.09 to 31.5) |

Each circuit counts once, whatever the number of its jobs. `logic_10k` is the top of its group by far (ngspice needs two to four
times as long for it as for its neighbours with KLU, and far longer with Sparse) and `tran_chain_*` with replay is mostly idle: quote both by name.

## Every case and job: ms and **gain**

| Case | Transistors | Processor | ngspice, 1 core | default | replay | ngspice, 2 cores | default | replay | Whole run: default 1, 2; replay 1, 2 |
|---|---|---|---|---|---|---|---|---|---|
| `mesh_600` | 648 | Xeon 6975P-C | 601.5 KLU | 77.11, **7.8** | 73.5, **8.18** | 558.1 KLU | 75.91, **7.35** | 68.52, **8.15** | 10, 9.95, 10.5, 10.9 |
| `mesh_600` | 648 | Xeon 6975P-C | 601.1 KLU | 78.48, **7.66** | 75.61, **7.95** | 564.6 KLU | 77.12, **7.32** | 69.87, **8.08** | 9.89, 9.91, 10.2, 10.8 |
| `sampler_1k` | 962 | Xeon 6975P-C | 474.4 KLU | 81.93, **5.79** | 69.44, **6.83** | 320.7 KLU | 89.48, **3.58** | 59.86, **5.36** | 5.76, 3.64, 6.72, 5.27 |
| `sampler_1k` | 962 | Xeon 6975P-C | 473.7 KLU | 82.67, **5.73** | 70.46, **6.72** | 322.2 KLU | 89.85, **3.59** | 60.19, **5.35** | 5.68, 3.61, 6.6, 5.22 |
| `sampler_1k_t50` | 962 | Xeon 6975P-C | 263.5 KLU | 46.18, **5.71** | 43.61, **6.04** | 177.1 KLU | 50.39, **3.51** | 35.59, **4.98** | 5.61, 3.57, 5.94, 4.87 |
| `sampler_1k_t50` | 962 | Xeon 6975P-C | 263.3 KLU | 46.62, **5.65** | 44.07, **5.97** | 179 KLU | 50.5, **3.54** | 35.94, **4.98** | 5.56, 3.58, 5.85, 4.86 |
| `ring_1k` | 972 | Xeon 6975P-C | 342.9 KLU | 58.39, **5.87** | 35.93, **9.54** | 232.5 KLU | 58.57, **3.97** | 30.38, **7.65** | 6.28, 4.33, 9.75, 7.98 |
| `ring_1k` | 972 | Xeon 6975P-C | 344.5 KLU | 59.67, **5.77** | 36.86, **9.35** | 234.4 KLU | 59.63, **3.93** | 30.64, **7.65** | 6.16, 4.28, 9.57, 7.86 |
| `tran_chain_1k` | 1,000 | Xeon 6975P-C | 392.8 KLU | 69.69, **5.64** | 19.66, **20** | 263.4 Sparse | 66.51, **3.96** | 19.9, **13.2** | 6.24, 4.48, 20.6, 14.1 |
| `tran_chain_1k` | 1,000 | Xeon 6975P-C | 394 KLU | 69.86, **5.64** | 19.74, **20** | 265.4 Sparse | 66.81, **3.97** | 19.94, **13.3** | 6.21, 4.5, 20.3, 14 |
| `sram_1k` | 1,032 | Xeon 6975P-C | 268.4 KLU | 47.79, **5.62** | 37.09, **7.24** | 183 KLU | 53.72, **3.41** | 34.97, **5.23** | 5.53, 3.41, 6.99, 5.17 |
| `sram_1k` | 1,032 | Xeon 6975P-C | 267.7 KLU | 48.9, **5.47** | 37.86, **7.07** | 183.7 KLU | 54.48, **3.37** | 35.01, **5.25** | 5.44, 3.42, 6.81, 5.15 |
| `logic_1k` | 1,046 | Xeon 6975P-C | 992.2 KLU | 190.9, **5.2** | 132.2, **7.51** | 681.2 KLU | 207.4, **3.28** | 120.1, **5.67** | 5.32, 3.36, 7.52, 5.76 |
| `logic_1k` | 1,046 | Xeon 6975P-C | 991 KLU | 193.2, **5.13** | 133.3, **7.43** | 683.7 KLU | 207.9, **3.29** | 120.2, **5.69** | 5.21, 3.36, 7.48, 5.7 |
| `logic_1k_rc` | 1,046 | Xeon 6975P-C | 1,096 KLU | 228.4, **4.8** | 167.2, **6.56** | 778 KLU | 244.9, **3.18** | 156.7, **4.96** | 4.81, 3.22, 6.45, 4.96 |
| `logic_1k_rc` | 1,046 | Xeon 6975P-C | 1,095 KLU | 231, **4.74** | 168.6, **6.49** | 777.9 KLU | 246.3, **3.16** | 157.1, **4.95** | 4.75, 3.22, 6.39, 4.92 |
| `logic_1k_t50` | 1,046 | Xeon 6975P-C | 869.4 KLU | 169.3, **5.14** | 115.9, **7.5** | 599.1 KLU | 181.9, **3.29** | 105.1, **5.7** | 5.26, 3.39, 7.57, 5.75 |
| `logic_1k_t50` | 1,046 | Xeon 6975P-C | 868.5 KLU | 168.8, **5.15** | 117.3, **7.4** | 598.5 KLU | 181.4, **3.3** | 105.5, **5.67** | 5.23, 3.36, 7.45, 5.68 |
| `tran_post_2k` | 2,000 | Xeon 6975P-C | 1,104 Sparse | 244.7, **4.51** | 178, **6.2** | 870.9 Sparse | 182.2, **4.78** | 144.5, **6.03** | 6.6, 6.98, 9.03, 8.76 |
| `tran_post_2k` | 2,000 | Xeon 6975P-C | 1,104 Sparse | 250.1, **4.41** | 184.2, **5.99** | 871.5 Sparse | 187.3, **4.65** | 149.9, **5.81** | 6.44, 6.86, 8.69, 8.45 |
| `digital_pll` | 4,343 | EPYC 7763 | 6,146 KLU | 888.6, **6.92** | 745.1, **8.25** | 4,957 KLU | 610.7, **8.12** | 473.4, **10.5** | 6.6, 7.57, 7.74, 9.57 |
| `digital_pll` | 4,343 | Xeon 8573C | 5,387 KLU | 711.9, **7.57** | 619.8, **8.69** | 4,664 KLU | 550.5, **8.47** | 457.8, **10.2** | 7.04, 7.88, 7.98, 9.31 |
| `digital_pll_use` | 4,343 | Xeon 6975P-C | 25,090 KLU | 3,226, **7.78** | 2,504, **10** | 22,020 KLU | 2,593, **8.49** | 1,972, **11.2** | 7.65, 8.54, 9.85, 11.2 |
| `digital_pll_use` | 4,343 | EPYC 7763 | 40,220 KLU | 5,273, **7.63** | 3,845, **10.5** | 33,700 KLU | 3,541, **9.52** | 2,365, **14.2** | 7.57, 9.41, 10.4, 13.8 |
| `caravel_clocking` | 4,624 | EPYC 7763 | 5,015 KLU | 892.4, **5.62** | 711.7, **7.05** | 4,121 KLU | 616.9, **6.68** | 478.5, **8.61** | 5.33, 6.16, 6.54, 7.73 |
| `caravel_clocking` | 4,624 | Xeon 8573C | 4,645 KLU | 727.2, **6.39** | 611.4, **7.6** | 3,876 KLU | 548.7, **7.06** | 453.5, **8.55** | 6.02, 6.44, 6.95, 7.61 |
| `caravel_clocking_use` | 4,624 | Xeon 6975P-C | 30,990 KLU | 4,576, **6.77** | 3,494, **8.87** | 26,590 KLU | 3,592, **7.4** | 2,755, **9.65** | 6.6, 7.42, 8.72, 9.63 |
| `caravel_clocking_use` | 4,624 | EPYC 7763 | 51,470 KLU | 7,379, **6.98** | 5,266, **9.77** | 41,380 KLU | 4,973, **8.32** | 3,439, **12** | 6.99, 8.24, 9.65, 11.7 |
| `tran_chain_10k` | 10,000 | Xeon 6973P-C | 3,732 Sparse | 694.8, **5.37** | 238.1, **15.7** | 2,492 Sparse | 398.5, **6.25** | 163.6, **15.2** | 7.78, 9.27, 21.8, 21.3 |
| `tran_chain_10k` | 10,000 | Xeon 8370C | 7,382 Sparse | 1,198, **6.16** | 420.4, **17.6** | 5,436 Sparse | 623.3, **8.72** | 295.1, **18.4** | 9.25, 13.4, 25, 26 |
| `ring_10k` | 10,044 | Xeon 6973P-C | 1,827 KLU | 322.6, **5.66** | 217.3, **8.41** | 1,228 KLU | 196.1, **6.26** | 140.2, **8.76** | 6.59, 7.19, 9.41, 9.45 |
| `ring_10k` | 10,044 | Xeon 8370C | 3,760 KLU | 548.5, **6.86** | 390.9, **9.62** | 2,693 KLU | 305.5, **8.82** | 233.4, **11.5** | 7.99, 9.78, 11.3, 12.5 |
| `sram_10k` | 10,216 | Xeon 6973P-C | 2,606 KLU | 494.2, **5.27** | 393, **6.63** | 1,814 KLU | 310.9, **5.83** | 298.1, **6.09** | 6.12, 6.99, 7.54, 7.26 |
| `sram_10k` | 10,216 | Xeon 8370C | 5,730 KLU | 765.5, **7.49** | 654.5, **8.75** | 4,091 KLU | 547.1, **7.48** | 520.7, **7.86** | 8.01, 8.26, 8.99, 8.62 |
| `logic_10k` | 10,444 | Xeon 6973P-C | 7,439 KLU | 462.4, **16.1** | 277.9, **26.8** | 6,626 KLU | 307.4, **21.6** | 210.2, **31.5** | 16.6, 21.4, 25.6, 28.1 |
| `logic_10k` | 10,444 | Xeon 8370C | 12,540 KLU | 870.9, **14.4** | 623.2, **20.1** | 11,140 KLU | 522.3, **21.3** | 373.2, **29.8** | 15.5, 21.6, 21, 28.3 |

## Accuracy

By default the core takes ngspice's iterations and has its errors against the fine tables to four digits, in every case near
1,000 and 10,000 transistors that says anything: the watched nodes of `tran_chain_10k` and `tran_post_2k` are idle. On the
layouts it takes 164 steps to ngspice's 169; worst error 1.000 and 0.955 of ngspice's, root mean square 1.019 and 0.903
(`caravel_clocking`, `digital_pll`). With replay: worst error 0.968 to 1.010 of ngspice's, rms 0.886 to 1.019. Its greatest distance from
ngspice along the waveform, in nine circuits near 1,000 transistors: 5.6 mV (`logic_1k_t50`, node `g2_22_x`, 0.519 ns, an
edge where ngspice is 14.6 mV off the truth and the core 12.4), 2.5 mV in `ring_1k`, 1.1 mV in `tran_chain_1k`, under
0.3 mV in the other six. 
The two `_use` decks have no fine table. `tenth.py` judges the first tenth of their full runs against ngspice at steps of
at most 1/2 ps and tight tolerances (open in it: 0.002 and 0.007 mV; the core refined alike is within 0.05 and 0.18 mV at
worst, both in its first row, and 0.0006 mV rms):

| Deck, part | ngspice: worst, rms | default over ngspice's | replay over ngspice's |
|---|---|---|---|
| `digital_pll_use`, 1 of 10 ns | 0.413 mV, 0.0265 mV | 1.019, 1.040 | 1.019, 1.041 |
| `caravel_clocking_use`, 1.33 of 13.3 ns | 2.41 mV, 0.0834 mV | 1.056, 1.008 | 1.057, 1.009 |

So the core is up to 6% further from the truth than ngspice there, in 107 points to 110 and 146 to 149. Only 4 and 6 of
the 64 watched nodes move in that part, and nine tenths of each run are not judged.
The bits are equal on one core and two in every row.

## What OpenMP does in ngspice, and what our first table had wrong

Our first two jobs (`logs/fastest-ff762ae`) said that ngspice's OpenMP build was slower than its serial one in every case.
That was our build: `runner.sh` handed `configure` an empty `CFLAGS`, which is not the same as none. ngspice was then compiled
with `-fopenmp` alone, without optimisation. The runner now leaves it unset, prints the flags of each build and refuses one without
`-O`. The clock was not at fault: ngspice's analysis time is wall time in both builds (`omp_get_wtime`, `clock_gettime`,
`src/misc/misc_time.c`).

Built properly, the second core gives ngspice 1.41 to 1.49 on eight of ten circuits near 1,000 transistors, 1.27 on
`tran_post_2k` and 1.07 on `mesh_600`; 1.36 to 1.50 on three of 10,000 and 1.12 on `logic_10k`; 1.14 to 1.24 on
the layouts. The source says why it is not more. `BSIM4load` evaluates its transistors in one `omp parallel for`, each writing its
results into its own instance; then `BSIM4LoadRhsMat` adds them to the right side and the matrix in a serial loop over the
same transistors (`src/spicelib/devices/bsim4/b4ld.c`). Of the rest nothing is threaded: no pragma stands in either solver, in the
integration or in the convergence test. So the gain ends where evaluation does: least where the factor is large beside it,
as in `logic_10k`, or the resistors many, as in `mesh_600`. (The shares of evaluation were not measured; this is read from the source and
fits the numbers.) `num_threads` is read once in `CKTsetup` and is 2 unless set; `fastest.py` sets it.

## Did we choose a weak rival?

One job (EPYC 9V74; not in the tables above) ran ngspice with `-O3 -march=native` beside its own flags, six circuits,
KLU: one core 3 to 8% faster (`sram_1k` 1.03, `sram_10k` 1.08), two cores 0 to 6%. The core's gains against the fastest of
all these builds, geometric means of the six: default 8.51 and 8.29 on one core and two, replay 13.0 and 12.7.
**This is the comparison of equals:** `vs-driver` is built on the runner for that very processor (zig's native target),
ngspice in the tables above for any x86-64. Read those gains as 3 to 8% too high on one core and up to 6% on two for a user
who compiles ngspice for the machine at hand; as they stand they are for ngspice as it ships its flags.

## Where a second core does not help us

By default it costs the core 6 to 10% on six of the ten circuits near 1,000 transistors on this Xeon, while ngspice gains; hence
3.89 on two cores after 5.51 on one. On EPYCs it costs nothing there, and with replay it gains 7 to 23% on nine of the ten.
DECISIONS KR5 (a price by counts, not landed) and KR6 (a trial in the run) are about this.
