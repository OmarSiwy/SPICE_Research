# VACASK, Xyce and today's ngspice against our core

23 December 2026, Ryzen 9 3950X, our core at `bin/main` (f94d8910). Whole programs in turns (`../espice/whole.py`), medians, every program bound by ngspice's own longest step; every time below comes
from a run that `timed.sh` called ALONE (`logs/`). `build.sh` says how each was built and from which commit. ngspice 45.2 is our oracle, "head" is pre-master-48, 5314f238.

**What it says.** No rival is faster than our core on any circuit we could run. Three things are better elsewhere: ngspice's error since release 46, VACASK's on SRAMs, and, on the one public
benchmark, how little we gain where the transistor is PSP103.

## One core: times over ours, and rms error over ngspice 45.2's

| Circuit | Ours, s | 45.2 | head | VACASK | Xyce | Error: head | VACASK (its steps) | Xyce (its steps) |
|---|---|---|---|---|---|---|---|---|
| `pulse_train` | 0.004 | 1.1 | 1.0 | 2.4 | 15.1 | 0.93 | 1.47 (1.48) | 0.05 (3.77) |
| `crossing` | 0.005 | 1.8 | 1.8 | 3.1 | 5.7 | 1.01 | 4.92 (0.84) | 0.42 (1.11) |
| `opamp_open` | 0.004 | 1.6 | 1.6 | 2.7 | 4.1 | 0.81 | 5.16 (1.00) | 0.78 (1.00) |
| `opamp_loop` | 0.004 | 1.8 | 1.8 | 2.5 | 4.4 | 0.92 | 3.54 (0.98) | 1.23 (1.00) |
| `latch` | 0.004 | 3.1 | 3.0 | 4.2 | 6.3 | 0.90 | 3.93 (0.99) | 0.83 (1.01) |
| `chain_analog` | 0.004 | 3.7 | 3.7 | 6.5 | 9.5 | 1.00 | 1.19 (1.16) | 0.57 (1.30) |
| `sram_100` | 0.008 | 3.9 | 3.8 | 7.3 | 8.5 | 0.70 | 0.38 (1.30) | 0.20 (1.57) |
| `ring_100` | 0.011 | 4.8 | 4.6 | 10.1 | 7.3 | 0.45 | 0.79 (1.43) | 0.57 (1.10) |
| `sampler_100` | 0.016 | 4.4 | 4.3 | 7.4 | 9.0 | 0.55 | 0.82 (1.12) | 0.20 (1.50) |
| `logic_100` | 0.025 | 4.4 | 4.3 | 8.1 | 10.5 | 0.51 | 0.86 (1.26) | 0.26 (1.74) |
| `logic_100_rc` | 0.027 | 4.2 | 4.1 | 7.5 | 9.9 | 0.51 | 1.12 (1.22) | 0.25 (1.74) |
| `mesh_100` | 0.034 | 2.2 | 1.9 | 3.9 | 3.0 | 0.93 | 0.94 (1.16) | 1.06 (1.17) |
| `ring_1k` | 0.063 | 8.6 | 9.0 | 18.3 | 11.4 | 0.45 | 0.85 (1.43) | 0.57 (1.07) |
| `sram_1k` | 0.063 | 5.9 | 5.6 | 10.1 | 9.2 | 0.65 | 0.41 (1.28) | 0.75 (1.28) |
| `logic_1k` | 0.208 | 6.3 | 6.1 | 13.0 | 10.6 | 0.64 | 1.08 (1.45) | 0.66 (1.46) |
| `mesh_600` | 0.132 | 9.3 | 7.6 | 9.9 | 6.7 | 0.94 | 0.86 (1.14) | 1.07 (1.04) |
| `tran_chain_1k` | 0.030 | 20.9 | 20.5 | 85.9 | 33.2 | 0.80 | 3.27 (1.34) | 1.11 (1.02) |
| `ring_10k` | 0.397 | 17.3 | 19.3 | 34.9 | 36.4 | 0.46 | 0.55 (1.41) | 0.31 (1.11) |
| `sram_10k` | 0.639 | 14.5 | 13.3 | 21.5 | 26.5 | 0.66 | 0.22 (1.17) | 0.69 (1.16) |
| `logic_10k` | 0.490 | 31.2 | 30.3 | 72.3 | 57.2 | 0.61 | 1.04 (1.84) | 0.70 (1.35) |
| `tran_chain_10k` | 0.270 | 59.7 | 58.2 | 191.8 | 146.8 | - | - (1.34) | - (1.00) |

A nodeset goes to Xyce as an initial condition: by `.nodeset` it starts `sram_100` in the opposite state. Seconds are what each program itself reports without reading the deck; Xyce's leave its set-up out, in its favour.
Xyce is nixpkgs' serial 7.10 (generic x86-64) with KLU's pivots kept; VACASK 0.4 with KLU, for this processor. VACASK's bypass changed neither its time nor its counts here.

## Four cores: times over ours

| Circuit | Ours, s | 45.2 | head | VACASK | Xyce, 4 processes |
|---|---|---|---|---|---|
| `ring_1k` | 0.042 | 5.3 | 5.5 | 7.8 | 8.7 |
| `sram_1k` | 0.046 | 4.0 | 3.7 | 4.9 | 6.8 |
| `logic_1k` | 0.133 | 4.2 | 3.8 | 6.3 | 9.8 |
| `ring_10k` | 0.170 | 31.3 | 30.3 | 39.2 | 40.9 |
| `sram_10k` | 0.365 | 16.3 | 16.2 | 16.5 | 24.6 |
| `logic_10k` | 0.292 | 49.6 | 44.7 | 82.6 | 61.2 |

VACASK gains 3.2x on `logic_1k` from four cores, we 1.6x.

## Where we gain least

- **c6288**, VACASK's 16x16 multiplier with 10,112 PSP103 transistors (`c6288.py`; the products and the last crossing agree): C6288. Our plan runs PSP103 one transistor at a time
  and without replay (`model_width` w1, `bypass` none); pinned, neither changes the time. 2.3 us an evaluation, 77% of the run. The kernel exists as a prototype at 164 ns (r5-eval-PSP, request 48).
- **Tiny and linear circuits**: `pulse_train` (2 transistors) 1.2 times ngspice 45.2 and 1.0 times its head, `crossing` 1.6, `opamp_open` 1.8, `opamp_loop` 2.0, `mesh_100` 2.1, `latch` 2.8; an RC under
  a million steps (VACASK's `rc`) RCLINE. That RC takes two solves a step, of which ES-C3 spares one with the same bits.

## Failures

Xyce stops on `snap` ("time step too small"). Its `uic` start of `digital_pll` is not ours, so that layout is not compared. We found no circuit that a rival starts and we do not; 33 of the testbed's
untuned decks and operating points finish in our core.

## Not compared, and why

- **CUSPICE** (ngspice's CUDA branch, 2019, BSIM4v7): built for the RTX 3070, not run; the card was not free. Published: 3.7x the whole run of its serial self on a K20 (Lannutti, MOS-AK 2014).
- VACASK and Xyce have no GPU path in their code. `graetz` and `mul` need a diode, which our deck format does not hold. Periodic, harmonic-balance and noise analyses were read, not run.
- ngspice's `newtrunc` (truncation by voltages) needs a build with `--enable-predictor`; without it the option is ignored, as it was here.
