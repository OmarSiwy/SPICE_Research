# Steps: 33 ideas settled, and what holds the time grid

Counts on real BSIM4 (`../../testbed`), 2026-12-22. "Factors" are ngspice's over the idea's. Errors are read against ngspice taken to a step of zero (`../../testbed/fine.py`), at a run's own points and along the lines between them, worst and rms; a class is the worst case at **one** setting (`classes.py`). Kill lines were committed before each first run; where one was set after a first look, the row says so.

## What it says

1. **ngspice's truncation test hardly acts.** It compares charges with `chgtol`, ten times a gate's charge: 0 to 10% of the steps are set by it on 12 of 13 cases. The longest step and the restart behind corners hold the grid. So cleverer step rules under the trapezoid save 1.0 to 1.15x once no case may lose accuracy.
2. **Order pays, not cleverness.** A third-order method with one linearisation and no Newton (`c-ros3p`) takes 2.0 to 2.7x fewer factors with a tenth to a half of ngspice's error on most cases.
3. **It cuts work, not the chain.** Rounds in a row fall 1.08x (chain) to 1.85x (logic) at ngspice's error. The window cuts the chain: 1,180 rounds to 93 at W = 64 on `logic_1k`.
4. **Where the grid is known, all steps at once is overwhelming:** periodic steady states take 4 to 22 rounds instead of 804 to 10,638.

## The list

| Idea | Measured | Line | Verdict |
|---|---|---|---|
| RQ-38 | ngspice runs the stiff mesh in 119 steps; the core refuses an iterate for one rounding | diagnosis reproduced | our bug, with a builder |
| cA08-ms | 4, 14, 22 rounds against 804, 10,638, 4,878 | 4x | taken |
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
| cA07-hb | @HB@ | 1% at K = 8 | @HBV@ |

New: `c-ros3p` (taken), `c-row` (its parent), `c-volts`, `c-through`, `c-corner`, `c-cap` (out: 1.0 to 1.15x, or worse on some case).

## The survivors

@CLASS@

**Together.** `c-ros3p` and the window exclude each other: it has no iterates to overlap. @TOGETHER@

Priced from measured rows, ms on 1 / 16 cores: `logic_1k` 142 / 51 plain, 104 / 36 c-ros3p, 216 / 22 window at 8; `mesh_600` 289 / 141, 152 / 86, 344 / 45. So `c-ros3p` for one to four cores, the window beyond.

## For a card

Dependent rounds at W = 8, 16, 32, 64: `logic_1k` 218, 156, 125, 93 (ngspice 1,180); `sram_1k` 61, 43, 35, 26 (346); `sampler_1k` 104, 69, 44, 30 (662); `ring_1k` 74, 41, 25, 24 (507), for 2.6 to 4.7x the iterations at 64. **At W = 8 `logic_1k` errs 1.42x ngspice's worst along lines**: this testbed's window takes 421 steps for 416; the `card` batch has a version that keeps the grid. Best shaped for a card: all steps of a period at once, and the envelope's cycles.

## What surprised us

- `c-ros3p` fails `crossing` on lines while the exact answer drawn on the same points fails it by more: ngspice passes because two errors cancel.
- Two of my own rules were caught by the compulsory cases, one by reading errors between points.
- ngspice does not know the next corner where a repeated pulse begins, by a rounding (`next_known_corner`).

## Distrust

- No timing of `c-ros3p` on many cores: Modal's limit came first. Its prices are modelled.
- `snap`'s fine table leaves 2% open inside its 0.2 ps edges.
- The envelope, noise, converter and rare-event results are toys.
- D-P2f was not run on an oscillator, nor to the end on `sampler_100`.
