# VACASK, Xyce and today's ngspice against our core

23 December 2026, Ryzen 9 3950X, our core at `main` b9c08d6c. Whole programs in turns (`../espice/whole.py`), medians of three to five, every program bound by ngspice's own longest step; every time below comes
from a run that `timed.sh` called ALONE (`logs/`). `build.sh` says how each was built and from which commit. ngspice 45.2 is our oracle, "head" is pre-master-48, 5314f238.

**What it says.** No rival is faster than our core on any circuit we could run. Three things are better elsewhere: ngspice's error since release 46, VACASK's on SRAMs, and, on the one public
benchmark, how little we gain where the transistor is PSP103. Three times ngspice everywhere does not hold: six circuits below are under it.

## One core: times over ours, and rms error over ngspice 45.2's

| Circuit | Ours, s | 45.2 | head | VACASK | Xyce | Error: head | VACASK (its steps) | Xyce (its steps) |
|---|---|---|---|---|---|---|---|---|
| `pulse_train` | 0.004 | 1.1 | 1.0 | 2.3 | 15.4 | 0.93 | 1.47 (1.48) | 0.05 (3.77) |
| `crossing` | 0.004 | 1.8 | 1.8 | 3.1 | 5.8 | 1.01 | 4.92 (0.84) | 0.42 (1.11) |
| `opamp_open` | 0.004 | 1.6 | 1.6 | 2.7 | 4.0 | 0.81 | 5.16 (1.00) | 0.78 (1.00) |
| `opamp_loop` | 0.004 | 1.8 | 1.7 | 2.5 | 4.4 | 0.92 | 3.54 (0.98) | 1.23 (1.00) |
| `latch` | 0.003 | 3.1 | 3.0 | 4.1 | 6.2 | 0.90 | 3.93 (0.99) | 0.83 (1.01) |
| `chain_analog` | 0.004 | 3.8 | 3.7 | 6.5 | 9.5 | 1.00 | 1.19 (1.16) | 0.57 (1.30) |
| `sram_100` | 0.008 | 4.0 | 3.8 | 7.4 | 8.7 | 0.70 | 0.38 (1.30) | 0.20 (1.57) |
| `ring_100` | 0.010 | 4.8 | 4.6 | 10.1 | 7.3 | 0.45 | 0.79 (1.43) | 0.57 (1.10) |
| `sampler_100` | 0.014 | 4.5 | 4.3 | 7.6 | 9.2 | 0.55 | 0.82 (1.12) | 0.20 (1.50) |
| `logic_100` | 0.023 | 4.4 | 4.3 | 8.1 | 10.4 | 0.51 | 0.86 (1.26) | 0.26 (1.74) |
| `logic_100_rc` | 0.025 | 4.3 | 4.2 | 7.5 | 10.0 | 0.51 | 1.12 (1.22) | 0.25 (1.74) |
| `mesh_100` | 0.016 | 4.3 | 3.8 | 7.8 | 5.9 | 0.93 | 0.94 (1.16) | 1.06 (1.17) |
| `ring_1k` | 0.056 | 9.1 | 9.5 | 18.9 | 11.9 | 0.45 | 0.85 (1.43) | 0.57 (1.07) |
| `sram_1k` | 0.054 | 6.4 | 6.2 | 10.8 | 9.9 | 0.65 | 0.41 (1.28) | 0.75 (1.28) |
| `logic_1k` | 0.160 | 7.7 | 7.3 | 15.4 | 12.8 | 0.64 | 1.08 (1.45) | 0.66 (1.46) |
| `mesh_600` | 0.081 | 13.9 | 11.4 | 14.3 | 9.5 | 0.94 | 0.86 (1.14) | 1.07 (1.04) |
| `tran_chain_1k` | 0.025 | 23.9 | 23.2 | 95.0 | 37.7 | 0.80 | 3.27 (1.34) | 1.11 (1.02) |
| `ring_10k` | 0.301 | 15.0 | 16.3 | 30.4 | 29.2 | 0.46 | 0.55 (1.41) | 0.31 (1.11) |
| `sram_10k` | 0.530 | 11.8 | 10.6 | 15.4 | 19.1 | 0.66 | 0.22 (1.17) | 0.69 (1.16) |
| `logic_10k` | 0.317 | 40.9 | 39.6 | 88.1 | 61.9 | 0.61 | 1.04 (1.84) | 0.70 (1.35) |

A nodeset goes to Xyce as an initial condition: by `.nodeset` it starts `sram_100` in the opposite state. Seconds are what each program itself reports without reading the deck; Xyce's leave its set-up out, in its favour.
Xyce is nixpkgs' serial 7.10 (generic x86-64) with KLU's pivots kept; VACASK 0.4 with KLU, for this processor. VACASK's bypass changed neither its time nor its counts here.

## Four cores: times over ours

| Circuit | Ours, s | 45.2 | head | VACASK | Xyce, 4 processes |
|---|---|---|---|---|---|
| `ring_1k` | 0.032 | 6.6 | 6.9 | 9.9 | 11.3 |
| `sram_1k` | 0.028 | 5.2 | 4.5 | 6.4 | 10.3 |
| `logic_1k` | 0.093 | 5.8 | 5.0 | 9.2 | 13.4 |
| `ring_10k` | 0.106 | 29.5 | 33.0 | 34.4 | 39.6 |
| `sram_10k` | 0.192 | 21.1 | 19.4 | 18.7 | 25.7 |
| `logic_10k` | 0.166 | 71.4 | 59.8 | 118.7 | 76.4 |

From one core to four VACASK gains 2.9 to 3.3x on the circuits of 1,000 transistors, we 1.7 to 1.9x; on 10,000 it gains 1.4 to 2.5x and we 1.9 to 2.8x.

## Where we gain least

- **c6288**, VACASK's 16x16 multiplier with 10,112 PSP103 transistors (`c6288.py`; the products and the last crossing agree): 50.9 s ours, 79.8 VACASK (1.57x), 102.3
  ngspice's head with the same model through OSDI (2.01x), medians of three turns. Our plan runs PSP103 one transistor at a time
  and without replay (`model_width` w1, `bypass` none); pinned, neither made it faster (under load, one run each). An evaluation took 2.3 us and all of them 77% of the run (the same run conditions). PSP103's kernel takes 180 ns
  against 1,440 in the core and waits for request 48 to VerA (r5-eval-PSP, DECISIONS VK7).
- **Tiny circuits**: `pulse_train` (2 transistors) 1.1 times ngspice 45.2 and 1.0 times its head, `opamp_open` 1.6, `opamp_loop` and `crossing` 1.8, `latch` 3.1. BSIM4's evaluation is 52 to 65% of the first four.
- **A linear one**: an RC under a million steps (VACASK's `rc`), 0.94 s ours, 1.26 VACASK, 1.82 ngspice 45.2. It takes two solves a step, of which ES-C3 spares one with the same bits.

## Failures

Xyce stops on `snap` ("time step too small"). Its `uic` start of `digital_pll` is not ours, so that layout is not compared. We found no circuit that a rival starts and we do not; 33 of the testbed's
untuned decks and operating points finish in our core.

## Not compared, and why

- **CUSPICE** (ngspice's CUDA branch, 2019, BSIM4v7): built for the RTX 3070, not run: the helper who has the card had not answered. Published: 3.7x the whole run of its serial self on a K20 (Lannutti, MOS-AK 2014).
- VACASK and Xyce have no GPU code (searched for CUDA, HIP, SYCL and Kokkos). `graetz` and `mul` need a diode, which our deck format does not hold. Periodic, harmonic-balance and noise analyses were read, not run.
- ngspice's `newtrunc` (truncation by voltages) is ignored unless ngspice is built with `--enable-predictor`. Built so (untimed, seven circuits): 1.00 to 1.19 times head's steps, 1.19 to 1.36 times
  its iterations, 0.51 to 1.30 of its error. No faster mode.
