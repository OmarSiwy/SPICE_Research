# Every pole and zero of a circuit

29 December 2026, [DECISIONS PZ1](../../docs/DECISIONS.md). Ryzen 9 3950X, a machine at work, so clocks are rough and instructions are the record.

| File | What it is |
|---|---|
| `windows.py` | the trial in Python the core was written from: windows, the count by the determinant, groups; `python windows.py <kind> <size> <vectors>`, or a circuit's name with `PENCILS=<folder>` |
| `pencils.py` | reads a dumped pencil ("PENCIL n", then "row column a b", then "END") and cuts it into its blocks |
| `rebuild.py` | poles and zeros against the circuit's own `.ac`, for outputs drawn from its nodes |
| `driver.zig` | `zig build poles-driver`: the core's answer to such a file, its time, and what is missing |

## The bounds, before any code

One core. LAPACK's times are measured on one thread of a quiet machine (`dgeev` without vectors, `dsyev`), 10,000 is the cube of 2,000; the windows' are arithmetic at five operations a nanosecond. The first table held times called one core's that were four's, 2.5 to 3 times too long: numpy here is built with OpenMP and heeds `OMP_NUM_THREADS` alone (KILL.md, A).

| Way | 500 | 1,000 | 2,000 | 10,000 | What makes sure that none is lost and none invented |
|---|---|---|---|---|---|
| dense QR as good as LAPACK's | 0.085 s | 0.46 s | 3.4 s | 7 min | it gives as many values as there are; infinity by elimination |
| three diagonals, R and C alone | 0.013 s | 0.08 s | 0.73 s | 90 s | the signs of LDL' |
| **windows** | 0.06 s | 0.25 s | 1 s | 25 to 35 s | the determinant |
| Ehrlich-Aberth | 0.3 s | 1.2 s | 5 s | 2 min | as many guesses as were counted |
| contour integrals | 16 factors a region where a window has one | | | | the rank of a small matrix |

## What came

The whole command on one thread, poles and zeros, in millions of instructions; `main` 6b53facc gave the 40 nearest past 200 unknowns.

| Circuit | roots | 40 nearest | all | | Circuit | poles | 40 nearest | all |
|---|---|---|---|---|---|---|---|---|
| RC line, 50 | 50 | 8.4 | 8.4 | | `logic_1k` | 523 | 1,231 | 5,039 |
| 100 | 100 | 43.3 | 43.3 | | `mcnc_opampal` | 448 | 995 | 3,658 |
| 190 | 190 | 259.3 | 259.2 | | `logic_1k_psp` | 1,569 | 929 | 3,668 |
| 500 | 500 | 103 | 569 | | `tran_post_200_shuffled` | 1,090 | 711 | 5,641 |
| 1,000 | 1,000 | 167 | 1,670 | | `pchip` | 2,220 | 1,318 | 34,217 |
| 2,000 | 2,000 | 235 | 5,405 | | `add20` | 2,395 | none found | 38,076 |
| 3,000 | 3,000 | 331 | 10,410 | | `sqrt` | 2,824 | none found | 49,283 |
| 10,000 | 10,000 | 1,027 | 110,196 | | 1,000 equal cells | 2,001 | 322 | 1,223 |

Poles alone, `poles-driver`, least of three, in milliseconds; 2 to 3 of the machine's other cores were at work on the same group, so these are upper bounds:

| | 500 | 1,000 | 2,000 | 3,000 | 10,000 | coils, 3,000 | `logic_1k` | `pchip` | `add20` | `sqrt` |
|---|---|---|---|---|---|---|---|---|---|---|
| one thread | 74 | 230 | 780 | 1,482 | 16,183 | 7,444 | 282 | 2,018 | 2,298 | 2,788 |
| four | 29 | 86 | 280 | 547 | 7,786 | 2,357 | 100 | 683 | 860 | 1,122 |

**The largest,** eight threads of a machine at work: `mem_plus`, 17,788 unknowns, all its 17,707 poles in 116 s, none missing; `pc_frame`, 35,098, gives up after 216 s with 14,046 of 32,349. The 40 nearest take 11 and 5 s there, and 29 s on `smult20`, 28,759 unknowns, where the count does not agree with them.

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

- **The circuit's own `.ac`,** for zeros as well: `H(jw)` is `K prod(jw - z) / prod(jw - p)` with one `K`. Six outputs drawn from the nodes of each of six circuits: 28 answers call themselves whole, and `K` is constant to 5e-5 at worst over the band, mostly to 1e-9; the other eight say how many zeros are missing (1 to 421), all with the output a thousand to 1e21 times under the source. `main` gave no zero at all for the five of those that were tried, twice without a word.
- **ngspice 47** is no judge past some 60 sections of an RC line: 30 and 60 poles within 3e-6, 92 of 100 at 100 sections and up to 0.9% off, 19 of 250 at 250.
- **Bytes:** the same at 1, 3, 4 and 16 threads on eight circuits; 21 circuits of up to 200 unknowns give the bytes they gave before.

**What the judges caught.** The `.ac` found a list that called itself whole and was six zeros short: the count was right, and in a crowd where rounding had split double roots into pairs the last step handed on values where it should have handed on roots. The list is held against the count once more now, after everything else. The count itself was once a silent zero, where rounding touched every circle and the empty ones agreed.

## Where it does not get all, and says so

- `dac`, 6,361 poles: 62 are missing. It has crowds of 30 to 320 poles within a ten-millionth of each other.
- `ecl_chain_1k`, a thousand equal stages with gain: 2,363 of 3,006. Such poles are made by rounding: a loop of 150 stages that pass a tenth each has conditions of 8e9 in the middle and 1e44 at worst.
- Zeros from a source to an output that hardly hears it, as above.
- Random networks with a transconductance at every third node: whole or up to 4 short at 300 nodes, 30 and 208 short at 600.

## Units

Along a chain the voltages shrink a billion times from the source on, and what a node does to the output grows as much. In volts all round such a matrix is far from normal and rounding makes its eigenvalues. Each circle of the count therefore guesses the size of every row and column of `M` by products with random signs (Chen and Demmel, LAA 309 (2000) 261) and measures each unknown in a unit that makes the two equal, where that makes the whole at least ten times smaller. `pchip` had 385 zeros missing to one output and has them all; networks of 300 nodes with gain went from 37 to 87 missing poles to none or a few. Taken always, it made circuits without gain worse: `logic_1k` ten times slower, for the guesses are right to a factor of two only.
