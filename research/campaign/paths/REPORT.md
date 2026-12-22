# Batch `paths`: the open halves of the ledger, judged on the other path

State: 2026-12-22, branch `c-paths`. No card and no cloud was used. Counts are from GitHub's runners on real BSIM4; card times are **prices**: launches, waits and the evaluation were measured on an H100 and an A100 by the `card` batch, every byte is counted from its written loop and charged at the measured copy rate, and no kernel of the solve has ever been timed. The texts applied to the ledger are the `settled-*.txt` files here; `settle.py` writes them.

## 1. What it says

1. **Rank by price, not by waits.** On `logic_10k` one round of a window costs 432 us on an H100 and one application of its solve 66. Chord and Anderson have the fewest waits of all (58 to 80 against 198) and are 1.3 times slower.
2. **Products in place of solves were wrongly closed for a card.** GMRES keeps its polynomial for eight rounds: 198 waits become 75.
3. **Slopes may be f32 everywhere, currents and charges nowhere.**
4. **A window guesses its steps badly behind corners.** Knowing them would cut the rounds of `sram_10k` from 30 to 16 and of `logic_1k` from 112 to 72, on a CPU as on a card.
5. Most of the 182 were closed rightly: an idea that orders, factors or sweeps a whole matrix has to beat 0.5 ms a round, and one factor of `logic_10k` is 490 launches, 1.6 ms.

## 2. The kept polynomial, all parts together

`ideas/cp-apply.cpp`. Lines were committed before each run. Parts: the polynomial renewed when a round fails its test, the solve stored in f32, one pass of Gram-Schmidt. Width 32, ngspice's own steps.

| Test of a round | Class on 21 cases, gain and attack included | `logic_10k` waits | H100, ms | A100, ms |
|---|---|---|---|---|
| plain GMRES, 1e-3 | no worse, 0.07 of the limit | 198 | 21.5 | 31.8 |
| 1e-3, learned to 1e-4 | no worse, 0.02 | 84 | 17.3 | 25.6 |
| **1e-2, learned to 1e-3** | **no worse, 0.10** | **75** | **15.9** | **23.7** |
| 1e-1, learned to 1e-2 | over, 1.02 on `opamp_open` | | | |

@CAP@

@RANGE@

## 3. Old closings that were wrong

| Idea | Closed because | Now |
|---|---|---|
| F3, r3-product, lin-tri-jacobi | 10 to 98 outer iterations against 4 | taken on a card, section 2 |
| ES-GR, lin-two-gpus (graphs) | launches were under 0.5% of a call | 29% of the priced loop; open, run C |
| ES-G4 | f32 slopes lost circuits | safe once `ce-publish` publishes; worth at most 2% of the loop on an H100 |
| ES-LUF32, lin-f32-host, ES-f32jac, R2-CBG | slower, or two decks lost | taken as storage of the window's solve: no count changes |
| N3, r3-F3 | no convergence; synthetic cells | their good halves are the card's preconditioner |
| r1-A14 | 2.2 times the error | taken as `c-ros3p` on one to four cores; closed on a card |
| cF12-LIM, lin-lim | 4,000 steps, argued | the argument was ten times off without wires; closed again, by a count |

## 4. How the 182 and the 62 were settled

@COUNTS@

## 5. Runs that would settle the rest

Each is a line in `build/modal-wanted.tsv`.

| Run | Settles |
|---|---|
| A, the `card` batch's own, with `kernel/sweep.cu` beside its solve | CORE-45, CORE-PIN, ES-PRE, R3-T1, r3-product |
| B, lanes and corners | ES-JG, R4-LANESET, ES-G9, ES-op-lanes, D-SS5, ES-HBS, R3-H3 |
| C, small kernels, one hour | ES-GR, CORE-CACHE, ES-M0, ES-G1 |
| D, NVIDIA's sparse solver | R4-CUDSS, lin-cudss |
| E, a card poor in f64 | B3, ES-ARMS, ES-G4, R4-RTX |
| F, a card outside a container; G, two sockets; H, an AMD card | CORE-DBG, R4-CTR; R4-K3; R3-HIP: nobody rents us these |

No run is needed for r5-S12 (how many shifts), D-SS5's first count and R4-LANESET's host half.

## 6. What surprised me

- Newton stopped by a loose test is over the accuracy limit, and the same loose test on a polynomial learned ten times tighter is not.
- Eight plain sweeps over blocks are as good as the learned polynomial on three large circuits.
- With one rejected step, `logic_100` loses a third of its rounds to wrong guesses of the grid.

## 7. What I distrust

- Every card time but the evaluation. A price of this kind was six times too low on a CPU.
- The price of blocks over two unknowns: no such kernel is written.
- One seed of each circuit. The polynomial was shaped on `logic_100` and counted on three large circuits and 21 small ones.
- `cannot exist there` is a judgement, not a number. I used it for @CANNOT@ halves, mostly prefetching, vector widths and host schedules.
- f32 was emulated by rounding what is stored; sums inside a row were f64.
- Layouts were not counted here, by agreement: six halves wait for the `card` batch's held matrix.

## 8. New ideas, with bounds

- **Guess the step behind a corner** (`r5w-W`, `corner`). Bound: 1.9, 1.6 and 1.2 times fewer waits on `sram_10k`, `logic_1k` and `logic_10k`; none on chains and rings.
- **Condense only where a dense inverse is needed.** 20% of `mgmt_protect`'s unknowns touch a transistor: 0.88 GB for 21. Nothing beside a thinned inverse.
- **Fuse kernels.** Bound: the 29% above, less what the polynomial already takes.
