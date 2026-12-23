# The programs of the first card run, on the desk's own card

RTX 3070 (Ampere, sm_86, 46 processors, 4 MB of L2, 8 GB at 448 GB/s, double precision at 1/64 of single), driver 620.73, CUDA 13.5, 23 December 2026. It also draws the desktop.
**Bits, counts and residuals below are absolute. Times are relative**: one kernel of ours against another on this card. No line of `../first/README.md` is passed or failed here; those are an H100's.

## Expected, written before the first run

Read before running: sizes from the packed files, the instructions of `bsim4.ptx`, the card's data sheet. Nothing had run but the oracle.

`logic_10k`, W 32: 10,444 transistors, 5,222 unknowns, 28,284 entries; one vector 1.34 MB, both matrices 14.5 MB. `digital_pll_use`, W 12: 4,091 unknowns, one vector 0.39 MB, both matrices 5.75 MB.

What carries over: a double-precision multiply-add needs 8 to 24 bytes in the solve, and even this card does 175 G of them a second against 56 G doubles read. **So the solve is bound by memory here as on an H100, and ratios between its versions carry over; the transistor is bound by double-precision arithmetic here and is not.**

| # | Comparison | Expected here | What would change a decision |
|---|---|---|---|
| E1 | Bits of the whole loop | 101 steps, 0 rejected, 25 rounds, 192 applications as `loop.cu` on a processor; under 1e-6 V from the testbed | Other steps or over 1e-5 V: the loop is wrong on cards and nothing below counts |
| E2 | Bits of the transistor | 0 of 76,000 differ, as on both cards of run 1 | Any: the driver's compiler for this card is not to be trusted with our PTX |
| E3 | The transistor's time | About 2,500 double-precision instructions each: 14 ns, 2.4 ms for 163,840 (H100 0.091). It is over half of the loop here, under a fifth there | Under 7 ns: my count is wrong, and with it the statement that the H100 is at its arithmetic |
| E4 | The loop's parts | About 100 ms in the transistor, 40 to 60 in the solve, 10 to 25 around both. 170 ms in all | Parts around the transistor and the solve over a third of what is not the transistor: they are the first thing to improve, and `price.py` priced them too low |
| E5 | A meeting of blocks against a launch | About 1 us with 368 blocks, against 2 to 4 us for a queued empty launch and 8 to 12 for launch and wait | A meeting dearer than a queued launch: one kernel for the whole loop loses its reason, on any card |
| E6 | The solve of logic, an application | 41 us of bytes in the products, 20 in the blocks, 12 through time, about 70 in the dot products and updates at the middle of the basis: 150 us and 10 launches | Dots and updates the largest part: one pass of orthogonalization, or a basis in single precision, comes before any work on the products |
| E7 | The kept polynomial in single against double | 0.50 to 0.55 of the time a product (bytes), residual within 1.1 of the host's | Over 0.7: scattered indices or launches, not values, are what it reads; single precision is then not worth a second path |
| E8 | Layouts, with and without patches | 15 and 10 applications (19 and 11 on `caravel_clocking_use`) as on a processor; launches over a third of the time; an application with patches costs 1.15 to 1.35 of one without | A run (README's formula, times from here) that saves under 10%: patches would rest on the H100's launches alone |
| E9 | Double precision as a share | The transistor nearly all of it. In the solve the arithmetic is under a quarter of the time, so single precision wins there by bytes alone, the same factor as on an H100 | Matrices, blocks and directions in single precision that need more than one application more a round: only the preconditioner goes to single |

Changes to the kernels (part 4) follow the largest loss that E4 and E6 show. A change stays when the loop's own time without the transistor falls by at least 3% in runs of both versions in turns, at the same steps and at most 1e-5 V from the testbed. It is dropped otherwise, and the drop is recorded.
