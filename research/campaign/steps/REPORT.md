# Steps: 33 ideas settled, and what holds the time grid

Counts on real BSIM4 (`../../testbed`), 2026-12-22. Errors are read against ngspice taken to a step of zero (`../../testbed/fine.py`), at a run's own points and along the lines between them, worst and rms; a class is the worst case at **one** setting (`classes.py`). Kill lines were committed before each first run; where one was set after a first look, the row says so.

## What it says

1. **ngspice's truncation test hardly acts.** It compares charges with `chgtol`, ten times a gate's charge: 0 to 10% of the steps are set by it on 12 of 13 cases. The longest step and the restart behind corners hold the grid. So cleverer step rules under the trapezoid save 1.0 to 1.15x once no case may lose accuracy.
2. **Order pays, not cleverness.** A third-order method with one linearisation a step and no Newton (`c-ros3p`) is far more accurate than ngspice for the same time. It is not faster on large logic.
3. **It cuts work, not the chain.** Rounds in a row fall 1.08x (chain) to 1.85x (logic) at ngspice's error. The window cuts the chain: 1,180 rounds to 93 at W = 64 on `logic_1k`.
4. **Where the grid is known, all steps at once works:** a periodic steady state then takes 4 to 22 rounds. The warm-up before it stays in a row, so the whole answer gains 1.9, 2.5 and 37x.

## The list

| Idea | Measured | Line | Verdict |
|---|---|---|---|
| RQ-38 | ngspice runs the stiff mesh in 119 steps; the core refuses an iterate for one rounding | diagnosis reproduced | our bug, with a builder |
| cA08-ms | behind a warm-up 4, 14, 22 rounds against 804, 10,638, 4,878; with it 1.9, 37, 2.5x fewer | 4x behind it | taken |
| r1-A11 | 1.6 to 2.2x the cycles, 7 to 10x fewer in a row | 3x the cycles | taken |
| r3-S4, D-P13 | 6 to 16 harmonics for 1% on BSIM4 rings | 30 | taken |
| cA10 | 163 cycles for 2,000 at 3 mV | none new | taken |
| D-P2f | 2.1 to 2.5x fewer steps on an amplifier, 1.0x on clocked logic | 2x | taken where edges are few |
| r3-X6, r5t-C4 | no transistor: 24 independent solves for 462 in a row; 3.5x and 2.1x on 16 cores, 0.57x on one (timed parts, modelled cores) | 2x; set after the first accuracy check, before any time | taken for wires |
| D-SS11 | 2e-15 from the recursion, 400 solves for 25,600 | 1e-9 | taken |
| r3-S2 | 1.0 digital run an event; 1 to 3% fewer iterations | 1.5 | taken for correctness |
| ES15-Cancel | a measure known after 30% of the steps; stragglers 4% | 3% | taken: the early stop |
| ES15-Ksec | 1.00x on 16 cores beside the window; ten rounds to two on a card | 1.2x | card and idle cores only |
| lin-flows | mixture 10% at 16,000 runs; the planned mean shift stays 28% low | half the runs | mixture taken, no flow trained |
| RS-Volt | error halved for 0 to 4% more iterations | 1.05x | option for accuracy |
| r5w-W | rounds by width, below | in the core | building |
| cA12-exp | 1.88x fewer steps on the busy group, 20 solves a step | 2x | out: `c-ros3p` has the gain |
| r3-MGRIT | 1.4 to 3.3x fewer rounds, coarse levels free | 4x | out |
| r3-S3 | 0.98x at 17 pins, 2.8x at 50 | 1x | out |
| RS-Grow, src-growth | 0.77x at equal error on wires | 1.1x | out |
| r3-wavepipe | Gear's longest step reaches the trapezoid's, no more | half the steps | out |
| r1-A12, cF11 | 1.0x and 0.02 to 0.1x of the event path on a buck; 80x if its node rings | 5x, 1x | out, converters are no target |
| r2-B6 | passes multiply it by 319 when a transistor switches | 4 lanes | out |
| own-indep | answered by r5w-W | | closed |
| r1-A10 | at most 1.05 to 1.84x of evaluations, no round | 1.25x, not run at 10k | open, to `evaluations` |
| D-D7, D-P9, V11 | two hooks have a measured use | | owner: requests 40, 41 |
| r3-RNM, r4-D5 | | | not testable here |
| cA07-hb | amplifier under a pulse: 4.1% at K = 8, 1.2% at 64, 0.2% at 128; open loop 11.6% at 8 | 1% at K = 8 | fails for pulses; stays pinned, for smooth waveforms |

New: `c-ros3p` (taken); `c-row` (its parent), `c-volts`, `c-through`, `c-corner` (out: worse on some case); `c-cap` (out: 0.76x on `logic_1k`, worse on six of six).

## The survivors

**`c-ros3p`**, one setting, chosen on 12 cases, committed, then run on the others: no worse on those 31 (worst reading 0.91) and on 21 of 24 larger, wire, skewed, edge and layout decks. The three with 1 ps edges read 1.00 to 1.07 at its own points, inside what their references leave open: undecided.

| Case | Factors fewer | Evaluation work less | Error over ngspice's (worst reading) |
|---|---|---|---|
| `logic_1k`, `logic_10k` | 1.65, 1.11 | 0.95, **0.64** | 0.08, 0.06 |
| `sram_1k`, `sram_10k` | 2.20, 2.26 | 1.26, 1.29 | 0.14, 0.11 |
| `sampler_1k`, `ring_1k`, `tran_chain_1k` | 2.27, 2.03, 2.02 | 1.30, 1.16, 1.16 | 0.22, 0.56, 0.55 |
| `mesh_600`, `tran_post_2k` | 2.15, 2.02 | 1.23, 1.16 | 0.21, 0.50 |
| `skew_150`, `grid_2k` | 2.93, 2.25 | 1.67, wires only | 0.68, 0.71 |

**Cost at equal error** (`beside.py`, `logs/beside_table.txt`; one core, priced from counts). The rival is ngspice's step rule with ce-publish and a shorter longest step; the figures are its cost over `c-ros3p`'s.

| Case | On ngspice's grid | Same worst error, each side's cheaper solver | Same, Y5c on both | Waits on a card, Y5c |
|---|---|---|---|---|
| `logic_1k`, `logic_10k` | 1.00, 0.46 | >1.94, >0.91 | >1.19, >0.91 | >0.94, >0.74 |
| `sram_1k`, `sram_10k` | 1.29, 1.32 | >3.42, >3.48 | >2.42, >2.86 | >1.49, >1.52 |
| `ring_10k`, `tran_chain_10k` | 1.16, 1.17 | 2.44, 1.92 | 2.05, 1.63 | 1.32, 1.06 |
| `mesh_600`, `tran_post_2k` | 0.78, 1.16 | 1.68, 2.54 | 1.45, 1.33 | 1.51, 1.21 |
| `caravel_clocking`, `digital_pll` | 0.90, 0.68 | 1.32, 1.24 | 0.89, 1.03 | 0.77, 0.88 |

">": the rival had not reached that error at a quarter of ngspice's longest step. Beside Y5c `c-ros3p` fails both lines set for the pair. So it is a processor's accuracy choice, not a speed idea, and nothing for a card.

**To build next: none of these for speed.** Beyond the window, already being built, nothing here saves 1.5x on a large transient. `c-ros3p` is worth building only if the owner wants more accuracy than ngspice's.

**Together.** `c-ros3p` and the window exclude each other: it has no iterates to overlap. RS-Volt in a window of 8 halves `logic_1k`'s error (45 mV for 92) for 250 rounds instead of 218. The one-shot method serves only circuits without a transistor. So: the window for speed, `c-ros3p` for accuracy.

Priced from measured rows, ms on 1 / 16 cores: `logic_1k` 142 / 51 plain, 216 / 22 window at 8; `mesh_600` 289 / 141, 344 / 45.

## For a card

Dependent rounds at W = 8, 16, 32, 64: `logic_1k` 218, 156, 125, 93 (ngspice 1,180); `sram_1k` 61, 43, 35, 26 (346); `sampler_1k` 104, 69, 44, 30 (662); `ring_1k` 74, 41, 25, 24 (507), for 2.6 to 4.7x the iterations at 64. **At W = 8 `logic_1k` errs 1.42x ngspice's worst along lines**: this testbed's window takes 421 steps for 416; the `card` batch has a version that keeps the grid. Next best shaped for a card: a period's steps at once.

## What surprised us

- On `crossing`, the exact answer drawn by lines on `c-ros3p`'s points errs more than ngspice does: a long-step method must draw between its points.
- Two earlier settings of `c-ros3p` passed eight small cases and failed on `crossing`, `snap` and `pulse_train`.
- ngspice does not know the next corner where a repeated pulse begins, by a rounding (`next_known_corner`).

## Distrust

- `c-ros3p` was never timed, on one core or many: every time here is modelled from counts and measured unit prices.
- `sram_10k` and `tran_post_2k` are judged on runners only; their fine tables are too large to bring back.
- `snap`'s fine table leaves 1.4% of ngspice's error open, the 1 ps edge decks' 3 to 10%.
- The envelope, noise, converter and rare-event results are toys.
- D-P2f was not run on an oscillator, nor to the end on `sampler_100`.
