# Every pole and zero of a circuit

29 December 2026, [DECISIONS PZ1](../../docs/DECISIONS.md). Ryzen 9 3950X, a machine at work, so clocks are rough and instructions are the record.

| File | What it is |
|---|---|
| `windows.py` | the trial in Python the core was written from: windows, the count by the determinant, groups; `python windows.py <kind> <size> <vectors>`, or a circuit's name with `PENCILS=<folder>` |
| `pencils.py` | reads a dumped pencil ("PENCIL n", then "row column a b", then "END") and cuts it into its blocks |
| `driver.zig` | `zig build poles-driver`: the core's answer to such a file, its time, and what is missing |

## The bounds, before any code

One core. LAPACK's times are measured, 10,000 is the cube of 2,000; the windows' are arithmetic at five operations a nanosecond.

| Way | 500 | 1,000 | 2,000 | 10,000 | What makes sure that none is lost and none invented |
|---|---|---|---|---|---|
| dense QR as good as LAPACK's | 0.17 s | 1.4 s | 8.5 s | 18 min | it gives as many values as there are; infinity by elimination |
| three diagonals, R and C alone | 0.02 s | 0.07 s | 0.8 s | 100 s | the signs of LDL' |
| **windows** | 0.06 s | 0.25 s | 1 s | 25 to 35 s | the determinant |
| Ehrlich-Aberth | 0.3 s | 1.2 s | 5 s | 2 min | as many guesses as were counted |
| contour integrals | 16 factors a region where a window has one | | | | the rank of a small matrix |

## What came, in instructions

The whole command on one thread, poles and zeros, in millions; `main` 6b53facc gave the 40 nearest past 200 unknowns.

| Circuit | roots | 40 nearest | all | | Circuit | poles | 40 nearest | all |
|---|---|---|---|---|---|---|---|---|
| RC line, 50 | 50 | 8.4 | 8.4 | | `logic_1k` | 523 | 1,231 | 4,032 |
| 100 | 100 | 43.3 | 43.3 | | `mcnc_opampal` | 448 | 995 | 3,269 |
| 190 | 190 | 259.3 | 259.2 | | `logic_1k_psp` | 1,569 | 929 | 3,164 |
| 500 | 500 | 103 | 448 | | `tran_post_200_shuffled` | 1,090 | 711 | 4,843 |
| 1,000 | 1,000 | 167 | 1,374 | | `pchip` | 2,220 | 1,318 | 31,067 |
| 2,000 | 2,000 | 235 | 4,610 | | `add20` | 2,395 | none found | 32,538 |
| 3,000 | 3,000 | 331 | 8,983 | | `sqrt` | 2,824 | none found | 44,456 |
| 10,000 | 10,000 | 1,027 | 99,558 | | 1,000 equal cells | 2,001 | 322 | 725 |

Poles alone, four threads, by the clock of a machine at work: 500 in 0.02 to 0.04 s, 3,000 in 0.4 to 0.7, 10,000 in 6 to 13; `pchip`, `add20` and `sqrt` in 0.6 to 1.5.

## The judges

- **Closed forms:** RC lines of 100 to 10,000 sections, the worst root 7e-10 off; LC lines of 125 to 1,500, 2e-14; a line whose slow modes creep and whose fast ones ring, 1e-12; 700 equal cells, 1,401 poles of which five differ, 6e-14.
- **LAPACK,** a decade of the plane at a time: the numbers it finds are the determinant's, and every root is matched.

| Circuit | poles | lost | too many | middle off | worst off |
|---|---|---|---|---|---|
| `logic_1k` | 523 | 0 | 0 | 2e-15 | 8e-12 |
| `mcnc_opampal` | 448 | 0 | 0 | 2e-15 | 9e-6, equal stages in a row |
| `tran_post_200_shuffled` | 1,090 | 0 | 0 | 1e-15 | 1e-12 |
| `pchip` | 2,220 | 0 | 0 | 2e-15 | 1e-6 |
| `add20` | 2,395 | 0 | 0 | 3e-15 | 7e-4, a root at 26 rad/s beside nodes at 1e13 |
| `sqrt` | 2,824 | 0 | 0 | 3e-15 | 4e-5 |

- **Bytes:** the same at 1, 3, 4 and 16 threads on eight circuits; 21 circuits of up to 200 unknowns give the bytes they gave before.

## Where it does not get all, and says so

- `dac`, 6,361 poles: 62 are missing, some 0.6 G instructions a pole found. It has crowds of 30 to 320 poles within a ten-millionth of each other.
- `ecl_chain_1k`, a thousand equal stages with gain: 2,363 of 3,006. Such a chain's poles are made by rounding: 250 stages that pass a tenth each have conditions of 8e9 in the middle and 1e44 at worst.
- Random networks of 300 to 600 nodes with a transconductance at every third: 7 to 75 of a hundred missing on five of six.
