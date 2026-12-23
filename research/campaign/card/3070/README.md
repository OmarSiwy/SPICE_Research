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

## Found

Times: `timed.sh`, medians, all runs ended ALONE. "Before" is the source as it stood in `main`, compiled without an edit.

**The whole loop runs on a card.** `logic_10k`, width 32: 101 steps, 0 rejected, 25 rounds, 192 applications, 7.83e-7 V from the testbed: every count and the distance of the same source on a processor. So do `logic_100`, `logic_1k`, `ring_1k`, `tran_chain_100` and `tran_chain_1k` (made with `../kernel/check_loop.sh`'s options). The paid run's whole session (`first.sh image`, `first_run.py --dry`, `judge.py`) went through here, the barrier apart, which does not fit (E5).

| # | Found | Expected? |
|---|---|---|
| E1 | As above | yes |
| E2 | Transistor: 0 of 19,000 values differ. The core's oracle: all 31 GPU entries equal the host in every bit, with the default sm_75; none needs `-Dcuda-arch` | yes |
| E3 | 15.3 ns a transistor, 2.51 ms for 163,840 (H100: 0.091) | yes |
| E4 | 212 ms. By the tally, which adds about 5: transistor 108, solve 48, `sites` (charge currents and step bounds) 27, other kernels 29, copies and waits 5. Around transistor and solve: over half of the rest | **no**: 170 and 10 to 25 |
| E5 | A meeting 1.18, 1.25, 1.42 us at 1, 2, 4 groups a processor; a queued empty launch 2.33, launch and wait 5.40. With work on 167,104 values: 5.6 us a phase in one kernel, 6.15 as launches | yes, but it saves only 0.6 to 1.1 us a launch |
| E6 | 250 us an application. Dots and updates 20 of 48 ms, blocks 15, products with time 12 | larger; the largest part is the one named |
| E7 | Single over double 0.72 a product, residual the same | **no**, over 0.7. Probably not indices or launches: one thread walks a block's 32 steps, 3,000 threads on 12 of 46 processors. `sweep.cu` was not changed to prove it |
| E8 | 15 and 10, 19 and 11 applications. Launches 14 to 20% of the time (12 an application, 16 with patches). An application with patches costs 1.05 and 0.98 of one without. A run saves 15% and **9%** | counts yes, the rest **no** |
| E9 | The transistor and `sites`, both bound by double precision: 64% of the loop before, 72% after | yes |

## Changed, one at a time

Loop time less the transistor's, ms, `logic_10k`; same steps and distance in every row that stayed. Line: 3%.

| Change | ms | On an H100? |
|---|---|---|
| Before | 104 | |
| Look at a bound before the atomic: 2 million a round went to 64 cells (measured on top of the spread below, 2 of the 12) | 92 | yes, contention does not depend on arithmetic |
| The linear system in single, its right side in double | 77 | yes, it is half the bytes |
| One pass of Gram-Schmidt on a double basis | 72 | yes: same bytes as two on a single one, half the launches |
| Chains through time by doubling inside a warp (blocks 40 to 18 us, products with time 39 to 25) | 67 to 71 | **most of all**: it was latency, which a faster memory does not shorten |
| Step bounds without divisions | 58 to 68 | little: divisions are dear here |
| The same doubling for every other chain; one body for card and processor | **54** | yes |

In all 212 to 162 ms, 1,987 to 1,411 launches, `loop.cu` 51 lines longer, 22 of them the tally. The five other circuits: 1.9 to 2.2 times faster as a whole, same counts. Two rows are ranges: that run's loop times scattered, so the higher end is by the loop's clock, the lower by the tally. The final row was timed three times.

Layouts (`layout.cu`), the same number of applications and residuals:

| | `digital_pll_use` | `caravel_clocking_use` |
|---|---|---|
| An application, without patches | 176 to 132 us | 199 to 137 |
| with patches | 185 to 144 | 194 to 141 |
| The patches' inverses, a round | 324 to **58** | 472 to **76** |
| A run with patches against one without (`../first/README.md`'s formula) | 15% to **23%** less | 9% to **21%** less |

Nine of ten clusters are one row, but one thread alone with a 13 by 13 kept all waiting. Now a warp takes a cluster, a thread a row. That was latency too, so it should carry over. **Patches still pay, and it is their inverse that decides it.**

**Dropped.** One pass on a *single* basis: right on `logic_10k`, 7.4e-5 V off and 311 applications for 236 on `ring_1k`. Dot products added in single: 0%. The vector's update inside the preconditioner: 1.5%, 229 launches fewer; try again where a launch weighs more. Waiting for the host only near the expected end: 3 to 5%, but built on the former and not tried without it: the first thing to try next. One warp a group for few long chains: 3%, then nothing once the chains were a warp's.

**Costs.** At widths 1 and 2 the doubling loses 14 and 8%, since a warp then holds one or two steps. The best width here is 16 (153 ms), because the transistor is dear; that says nothing about an H100. All five programs still compile for gfx90a and gfx942 (`../first/check.sh hip`); none has run on an AMD card.

## For the paid run

1. **`barrier.cu` would have failed its line for a wrong reason**: the card fuses `.5 x + 1e-3 k` into one rounding, a processor's build does not, so even separate launches had "other bits". Its products are exact now. The branch `run/card-first` still has the old one.
2. A kernel that lives needs every group resident: 4 groups of 256 a processor here, not 8. A stuck run now ends after 0.2 s.
3. What an H100 is asked by E5: a meeting saves under half of a launch here. One kernel for the whole loop is worth its trouble only if launches still show there after these changes.

## Run it

```sh
export LD_LIBRARY_PATH=/run/opengl-driver/lib     # NixOS, for the programs of nvcc: without it CUDA says "driver version is insufficient". The oracle finds the driver itself
nix develop .#gpu -c bash -c 'NV=$(dirname $(dirname $(which nvcc))) bash research/campaign/card/first/first.sh image OUT'
nix develop .#gpu -c python3 research/campaign/card/first/first_run.py --dry OUT report.txt
OUT/barrier 40 4                                  # 4 groups a processor
```

`nvcc -DTALLY` on `loop.cu` prints the time by kernel. The oracle was seen red: one instruction changed in each entry's machine text fails that entry's test.
