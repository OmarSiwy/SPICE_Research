# VACASK 0.4 and Xyce 7.10 against ngspice 47 and our core

23 December 2026, Ryzen 9 3950X and RTX 3070, our core at `main` 1e71024c, ngspice 47 as `r4/oracle` has it. Whole programs in turns (`../espice/whole.py`), medians of three to five; every program has ngspice's own
bound on a step. Each time comes from a run that `timed.sh` called ALONE (`logs/`). `build.sh` says how each was built and from which commit. Until the evening the comparison was against 45.2: its tables are in this file's history (1cf39e85).

**What it says.** No rival is faster than our core on a circuit we could run. We gain least on PSP103, on circuits of a few transistors and on a linear one. We are less robust: on 8 of 72 analyses of user circuits our core stops where another program finishes,
and on 8 it finishes with a wrong answer.

## One core: times over ours, and rms error over ngspice 47's

| Circuit | Ours, s | ngspice 47 | VACASK 0.4 | Xyce 7.10 | Error: ours | VACASK (its steps) | Xyce (its steps) |
|---|---|---|---|---|---|---|---|
| `pulse_train` | 0.004 | 1.1 | 2.4 | 15.8 | 1.00 | 1.58 (1.44) | 0.06 (3.68) |
| `crossing` | 0.005 | 1.8 | 3.1 | 5.9 | 1.00 | 4.88 (0.84) | 0.42 (1.11) |
| `opamp_open` | 0.004 | 1.6 | 2.7 | 4.0 | 1.00 | 6.37 (1.00) | 0.97 (1.00) |
| `opamp_loop` | 0.004 | 1.8 | 2.5 | 4.3 | 1.00 | 3.83 (0.98) | 1.33 (1.00) |
| `latch` | 0.003 | 3.1 | 4.2 | 6.3 | 1.00 | 4.36 (0.99) | 0.92 (1.01) |
| `chain_analog` | 0.004 | 3.8 | 6.6 | 9.5 | 1.00 | 1.19 (1.16) | 0.57 (1.30) |
| `sram_100` | 0.008 | 4.1 | 7.7 | 8.9 | 1.00 | 0.54 (1.30) | 0.29 (1.57) |
| `ring_100` | 0.010 | 4.8 | 10.1 | 7.3 | 1.00 | 1.76 (1.43) | 1.26 (1.10) |
| `sampler_100` | 0.014 | 4.5 | 7.7 | 9.3 | 1.00 | 1.50 (1.12) | 0.37 (1.50) |
| `logic_100` | 0.024 | 4.4 | 8.1 | 10.4 | 1.00 | 1.69 (1.25) | 0.52 (1.72) |
| `logic_100_rc` | 0.028 | 4.2 | 7.2 | 9.7 | 1.00 | 2.19 (1.21) | 0.48 (1.72) |
| `mesh_100` | 0.018 | 4.2 | 7.7 | 5.7 | 1.00 | 1.01 (1.16) | 1.14 (1.17) |
| `ring_1k` | 0.060 | 9.0 | 19.5 | 11.9 | 1.28 | 1.88 (1.43) | 1.27 (1.07) |
| `sram_1k` | 0.055 | 6.3 | 11.0 | 10.1 | 1.00 | 0.64 (1.29) | 1.16 (1.29) |
| `logic_1k` | 0.165 | 7.7 | 15.7 | 12.9 | 0.99 | 1.67 (1.43) | 1.02 (1.44) |
| `mesh_600` | 0.083 | 13.8 | 14.9 | 9.6 | 1.00 | 0.91 (1.14) | 1.13 (1.04) |
| `tran_chain_1k` | 0.026 | 23.5 | 94.1 | 37.6 | 1.08 | 4.09 (1.34) | 1.39 (1.02) |
| `ring_10k` | 0.325 | 17.3 | 31.1 | 33.6 | 0.97 | 1.22 (1.41) | 0.67 (1.11) |
| `sram_10k` | 0.546 | 11.5 | 17.1 | 21.1 | 1.00 | 0.34 (1.18) | 1.05 (1.17) |
| `logic_10k` | 0.335 | 41.7 | 91.1 | 59.6 | 1.00 | 1.70 (1.76) | 1.15 (1.29) |

Seconds are what each program reports without reading the deck; Xyce's leave its set-up out, in its favour. Xyce is nixpkgs' serial build (generic x86-64), KLU with its pivots kept; VACASK is built for this processor. A nodeset goes to
Xyce as an initial condition: by `.nodeset` it starts `sram_100` in the opposite state. `tran_chain_10k` was timed before the change to 47 only: 60 times 45.2, 192 VACASK, 147 Xyce.
**VACASK is more accurate on the SRAMs**, a third to two thirds of the error for 1.2 to 1.3 times the steps, and less on nearly all else. Its rule that no step exceeds a quarter of the gap between two corners does part of it (idea rv-gap).

## Four cores: times over ours

| Circuit | Ours, s | ngspice 47 | VACASK 0.4 | Xyce head, 4 processes |
|---|---|---|---|---|
| `ring_1k` | 0.035 | 6.2 | 9.7 | 10.6 |
| `sram_1k` | 0.030 | 5.1 | 6.6 | 10.2 |
| `logic_1k` | 0.095 | 5.7 | 9.2 | 13.8 |
| `ring_10k` | 0.145 | 27.8 | 36.9 | 35.6 |
| `sram_10k` | 0.203 | 24.1 | 22.5 | 31.0 |
| `logic_10k` | 0.164 | 90.9 | 131.8 | 92.0 |

## Where we gain least

- **PSP103.** c6288, VACASK's 16x16 multiplier with 10,112 of them (`c6288.py`; the product and the last crossing agree): 58.6 s ours, 116.8 VACASK (2.0x), 149.4 ngspice 47 (2.6x), medians of 4 turns. The rivals' times move with what else reads memory on the machine:
these four turns had others' builds beside them (load 20 to 40). On a quieter machine, three turns with ngspice's
  head: 50.9, 79.8 (1.6x) and 102.3 s (2.0x). Our plan runs PSP103 one transistor at a time and skips none; its kernel, 180 ns against 1,440, waits for request 48 (r5-eval-PSP).
- **A few transistors**: `pulse_train` 1.1 times ngspice, `opamp_open` 1.6, `opamp_loop` and `crossing` 1.8, `latch` 3.1. BSIM4's evaluation is 52 to 65% of the first four.
- **A linear circuit**: an RC over a million steps (VACASK's `rc`), 1.04 s ours, 1.29 VACASK, 1.88 ngspice. It took two solves a step; since SC16 one, the same bytes: 0.73 s (`once.py`).

## Who starts, finishes and is right (`robust.py`, `logs/robust.txt`)

72 analyses of the coverage set (branch `coverage`), its holdout left out, one run each, 60 s a program, errors by that branch's own measure against its careful run. Ours is the driver of that branch of 17:47.

- **Our core stops, another finishes:** `mux8`, `nand`, `add20`, `sqrt` and `dac` (MOS level 2 where looked), `slowlatch` and `jge` (level 3), `mem_plus`. ngspice finishes 7 of the 8, Xyce 4, VACASK 1.
- **Our core finishes and is wrong:** `schmitt_sweep` up and down (up, a node at -330 kV in a sweep called complete), `ab_integ`, `ab_opamp`, `gm6` (level 2), `bandgap` in time and swept, and perhaps `pll_1k`, where VACASK is wrong too. ngspice is right on all.
- **`bandgap`, explained.** In time it is a fault of ours: `areab` and `areac` of our bipolar default to 1 and not to its area, so eight transistors in one have an eighth of their base-collector capacitance; given, the error falls from 0.11 to 0.0014 of the
  swing, ngspice's 0.0012. Swept, the wave-order start leaves a node at the supply at three points and Newton accepts it.
- **ngspice 47 has a fault there of its own** (45.2 too): without `ibc` the base-collector saturation current is multiplied by the area twice; repaired in its head by c071439. A reference with bipolars of area over 1 needs the head.
- **Others stop where we finish:** VACASK on `gm17`, `hussamp`, `todd3`, `schmitfast`; Xyce on `gm6`, and on `snap` of our own decks. `logic_10k_mos1` is over a minute for all three.
- Not evidence: `refused` is a feature or our conversion; Xyce and VACASK on operating points and `sense_amp_column`, whose sources without a DC value and nodesets they read otherwise.

## The card: ngspice's CUDA branch

CUSPICE+5 of 2019 evaluates BSIM4 4.7 and sums the matrix on the card; KLU factors on the host. RTX 3070 with one core, seconds of the whole analysis, medians of three turns:

| Circuit | With the card | ngspice 47, the same core | Gain |
|---|---|---|---|
| `logic_1k` | 1.11 | 1.32 | 1.2 |
| `ring_1k` | 0.55 | 0.54 | 1.0 |
| `ring_10k` | 2.58 | 5.91 | 2.3 |
| `logic_10k` | 9.42 | 15.04 | 1.6 |

It is ngspice 27's transient (no equal steps before a corner), and stops on `sram_1k` and `sram_10k` ("out of memory"; cause not looked for). Our core on that one processor, without a card, is faster than all four. VACASK and Xyce have no GPU code.

## Licences, by their own texts

| What | Licence | For us |
|---|---|---|
| VACASK 0.4; Xyce 7.10 and head; OpenVAF-reloaded | AGPL-3; GPL-3; GPL-3 | Running and reading are free; ideas only, no code or text here |
| ngspice 47, head, CUSPICE | modified BSD; KLU LGPL-2, OSDI MPL-2; the manual CC-BY-SA 4.0 | free |
| Trilinos 16.1, SuperLU_MT 4.1 | BSD-3 | free |
| BSIM4 4.8.3; PSP 103.4 | ECL-2.0; NXP's, Delft's and CEA's own | free; a product with PSP names the three |
| CUDA 13.5 | NVIDIA's agreement | no clause on benchmarks found; no reverse engineering |
| The c6288 deck | VACASK's AGPL, having no notice of its own | read from a clone, never stored here |
| **Cogenda's BSIM3 and BSIM4** in VACASK (`devices/bsim3v3.va`, `bsim4v8.va`) | **CC-BY-NC 4.0** | **deleted, and left out of the recipe** (`build.sh`); the decks' BSIM4 is VACASK's other one, `devices/spice/bsim4v8.va`, converted by its Verilog-A Distiller from ngspice's C (AGPL-3 as VACASK) |

## Not compared

Layouts in Xyce (its `uic` start of `digital_pll` is another), periodic, harmonic-balance, small-signal and noise analyses (read, not run). ngspice's `newtrunc` (truncation by voltages) needs a build with `--enable-predictor`;
built so from the head, untimed, seven circuits: 1.00 to 1.19 times the steps, 1.19 to 1.36 times the iterations, 0.51 to 1.30 of the error. No faster mode.
