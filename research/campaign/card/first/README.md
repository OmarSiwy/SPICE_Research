# The first card run

One command, no processor to rent beside the card: everything is packed in `pack/` and compiled while the image is made. An H100 runs the parts below in this order, then an A100, then each a second time on another machine. Every part has its own time limit and writes its result as it ends.

`pack/` is a record of the build it was packed with: since 25 December 2026 a run of `logic_10k` differs from `expected-logic_10k.json` in its last digits (docs/DECISIONS.md T1).

| Part | Program | What it decides |
|---|---|---|
| `barrier` | `barrier.cu` | Can the loop live in one kernel? Launches are about half of a layout's priced time |
| `pll`, `clocking` | `layout.cu` | Is the price of a layout real, and are patches worth building? One window of 12 steps of `digital_pll_use` and of `caravel_clocking_use`, its solve with and without patches, their inversion |
| `solve`, `sweep` | `../kernel/solve.cu`, `../../paths/kernel/sweep.cu` | The same for logic: one window of `logic_10k`, 32 steps, by GMRES and by the kept polynomial |
| `anchor` | `anchor.py` | Is this the card we know? BSIM4 against run 1's times, and its bits |
| `loop` | `../kernel/loop.cu` | The whole time loop of `logic_10k`, every step against the testbed: the only number here that is a time and not a part of one |

## Lines, written before the run

On an H100; an A100 is reported beside it, its answers held to the same lines, its times to none but the patches'.

1. **Barrier:** at most 2 us a meeting with eight blocks a processor, and the bits of separate launches. Over it, one kernel for the whole loop is dead.
2. **A layout's price is real** when an application without patches takes at most 100 us on `digital_pll_use` (priced: 70 to 90). Applications may differ from the packed count (this source on a processor) by one, the true residual be at most 1.1 times the stop.
3. **Patches are built** when they still save 10% of a run on both layouts with the measured times in place of the priced ones: `run = applications x time of one + rounds x (150 us + time of the inversion)`, applications and rounds as counted (4,005 and 320 without, 2,605 and 332 with, on `digital_pll_use`; 4,540 and 377, 3,080 and 448 on `caravel_clocking_use`).
4. **Logic:** the lines of `solve.cu` (100 us an application, its count within one, residual 1.1e-3) and `sweep.cu` (a product in f32 at most 45 us and two thirds of an application; residual at most 1.1 times the host's).
5. **Anchor:** 163,840 transistors within 20% of run 1 (91.0 us, 149.5 on the A100) and every bit equal. Outside it, the other times are of another machine and are not compared with prices.
6. **Loop:** at most 80 ms, every step of the testbed, no node over 1e-5 V from it. Priced: 21 to 27 ms.
7. The second machine must agree within 25% on every time that a line uses; else both are reported and no line is passed.

`judge.py` reads the output and prints them. A part that did not run is a part not decided, not a failure.
