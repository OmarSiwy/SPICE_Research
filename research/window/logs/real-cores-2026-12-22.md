# `modal/window_team.c` on real cores, 2026-12-22

16 threads. The arithmetic of evaluation and factor is a stand-in timed to the measured cost; thread hand-offs, flags and data motion are real, and the counts are those of the study. Speed-up over the plan (1A, 1B and 1C) at its best thread count, median of 5.

| Case | Intel Xeon 6975P-C, W = 8; 16, walking | AMD EPYC 9755 (two L3s), W = 8; 16, walking | AMD, phased, best W |
|---|---|---|---|
| `sampler_100` | 1.90; 2.80 | 1.89; 2.72 | 1.53 |
| `logic_100` | 1.86; 2.59 | 2.03; 2.70 | 1.49 |
| `sram_100` | 1.66; 2.25 | 1.73; 2.28 | 1.20 |
| `ring_100` | 2.41; 3.72 | 2.48; 3.75 | 2.03 |
| `sampler_1k` | 1.20; 1.61 | 1.03; 1.46 | 0.92 |
| `logic_1k` | 1.75; 2.14 | 1.69; 2.16 | 1.07 |
| `sram_1k` | cut off by the time limit | 1.04; 1.45 | 0.84 |
| `ring_1k` | cut off by the time limit | 1.05; 1.70 | 1.04 |

**Kill line** (1.5x at 16 threads on at least two of eight cases): passed on both, 6 of 6 and 6 of 8. The gain is in the walking sweep, not the window alone: phased, it is worth little at 1,000 transistors. The best window is as wide as the core count here, not half of it as the model said. The plan's side has never run in the core either.

Two containers of 32 CPUs, about 600 and 240 s; they overlapped for some minutes, against the one-at-a-time rule (the lead's mistake). Round 5 total with the earlier batch: about 1,610 of 1,800 s.
