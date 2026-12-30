# Every pole and zero of a circuit

29 December 2026, [DECISIONS PZ1](../../docs/DECISIONS.md). Ryzen 9 3950X, a machine at work, so clocks are rough and instructions are the record.

| File | What it is |
|---|---|
| `windows.py` | the trial in Python the core was written from: windows, the count by the determinant, groups; `python windows.py <kind> <size> <vectors>`, or a circuit's name with `PENCILS=<folder>` |
| `pencils.py` | reads a dumped pencil ("PENCIL n", then "row column a b", then "END") and cuts it into its blocks |
| `rebuild.py` | poles and zeros against the circuit's own `.ac`, for outputs drawn from its nodes |
| `driver.zig` | `zig build poles-driver`: the core's answer to such a file, its time, and what is missing |
| `hard.py` | pencils whose roots are known and whose count should be hard |
| `exact.py` | how many roots lie within a small circle, by the determinant in 60 digits: who is right where double precision is not enough |
| `KILL.md` | the lines written before the runs that decided |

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

The whole command, poles and zeros, `out=` a file, 6b53facc (the 40 nearest past 200 unknowns) and now; milliseconds, least of three, on four cores with an L3 of their own, some of the machine's others at work. The unknowns are the largest block's.

| Circuit | unknowns | poles | 40 nearest, 1 thread | all, 1 thread | 40 nearest, 4 | all, 4 | all, M instructions |
|---|---|---|---|---|---|---|---|
| RC line | 200 | 200 | 8 | 32 | 9 | 32 | |
| | 201 | 201 | 8 | 30 | 8 | 12 | |
| | 500 | 500 | 14 | 78 | 12 | 31 | 606 |
| | 1,000 | 1,000 | 21 | 236 | 19 | 92 | 1,791 |
| | 2,000 | 2,000 | 26 | 693 | 25 | 278 | 5,414 |
| | 10,000 | 10,000 | 112 | 14,612 | 115 | 4,543 | 108,357 |
| coils | 200 | 200 | 7 | 36 | 8 | 15 | |
| | 202 | 202 | 8 | 41 | 7 | 16 | |
| | 500 | 500 | 13 | 167 | 12 | 60 | |
| | 1,000 | 1,000 | 19 | 494 | 23 | 166 | 3,754 |
| | 2,000 | 2,000 | 37 | 3,391 | 36 | 1,018 | 25,080 |
| equal cells | 201 | 201 | 4 | 20 | 5 | 8 | |
| | 501 | 501 | 10 | 36 | 10 | 14 | |
| | 1,001 | 1,001 | 16 | 66 | 17 | 26 | |
| | 2,001 | 2,001 | 32 | 131 | 31 | 50 | 1,223 |
| | 10,001 | 10,001 | 150 | 614 | 145 | 254 | |
| `mcnc_opampal` | 518 | 448 | 82 | 341 | 79 | 169 | 3,577 |
| `logic_1k` | 541 | 523 | 122 | 469 | 77 | 192 | 4,835 |
| `tran_post_200_shuffled` | 1,094 | 1,090 | 62 | 486 | 41 | 170 | 3,941 |
| `pchip` | 2,298 | 2,220 | 128 | 3,449 | 86 | 1,193 | 33,338 |
| `add20` | 2,479 | 2,395 | 141, none found | 4,148 | 91 | 1,452 | 38,928 |
| `sqrt` | 2,900 | 2,824 | 61, none found | 4,306 | 41 | 1,372 | 41,586 |

Eight cores: not measured. Under 200 unknowns the bytes are the ones they were.

**The largest,** poles alone: `mem_plus`, 17,788 unknowns, all its 17,707 poles, one of them in doubt, in 223 s on one thread and 151 s on twelve (100 vectors of 17,788 complex numbers a window are more than a cache holds: memory is the limit); coils of 5,000 sections, all 10,000, in 21 s and 16 s on four; `pc_frame`, 35,098 unknowns, 31,454 of 32,349 in 845 s on twelve, beside other work, 14,046 before the crowds were joined as they are now. Where a crowd's counts are not whole, two groups that stand alone become one, as far apart as makes no doubt; without "alone" 14,000 groups of `pc_frame` had become five.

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

- **The circuit's own `.ac`,** for zeros as well: `H(jw)` is `K prod(jw - z) / prod(jw - p)` with one `K`. Six outputs drawn from the nodes of each of six circuits: 29 answers call themselves whole, and `K` is constant to 6e-5 at worst over the band, mostly to 1e-9; the other seven say how many zeros are given and counted (1 to 285 short), all with the output ten thousand to 1e21 times under the source. `main` gave no zero at all for the five of those that were tried, twice without a word.
- **ngspice 47** is no judge past some 60 sections of an RC line: 30 and 60 poles within 3e-6, 92 of 100 at 100 sections and up to 0.9% off, 19 of 250 at 250.
- **Bytes:** the same at 1, 3, 4 and 16 threads on eight circuits; 21 circuits of up to 200 unknowns give the bytes they gave before.

**What the judges caught.** The `.ac` found a list that called itself whole and was six zeros short: the count was right, and in a crowd where rounding had split double roots into pairs the last step handed on values where it should have handed on roots. The list is held against the count once more now, after everything else. The count itself was once a silent zero, where rounding touched every circle and the empty ones agreed.

## Where it does not get all, and says so

- `dac`: 6,363 poles where 6,362 are counted, 71 in doubt. It has crowds of 30 to 320 poles within a ten-millionth of each other.
- `ecl_chain_1k`, a thousand equal stages with gain: 126 of 3,006. Such poles are made by rounding: a loop of 150 stages that pass a tenth each has conditions of 8e9 in the middle and 1e44 at worst.
- Zeros from a source to an output that hardly hears it, as above.
- Random networks with a transconductance at every third node: whole or up to 7 short at 300 nodes, 26 and 183 short at 600.

## Where the count must fail (KILL.md, C)

| Pencil | Given | Counted | Said |
|---|---|---|---|
| 60 roots within a millionth of a circle's radius: on it, below, above, across | all 270 | 270 | nothing: whole |
| 250 unknowns whose determinant is 1e130000 | as any: logarithms are added | | nothing |
| chains at infinity of 2, 5 and 20 inside one block | 161, 146 and 210 of 210 | **nobody can** | "may not be all", from 1e6, 9 and 0.09 rad/s on |
| no finite root at all, but such chains | none | **nobody can** | the same |
| 1 F afloat behind 1 nS on each side, beside nodes of 1 fF and 1 S | 95 of 249, 61 in doubt | 248, **one too few** | 95 given, 248 counted, between 2e-11 and 2e17 rad/s |
| a double root and three pairs in the right half plane, behind chains | 167 of 188 | **nobody can** | "may not be all" |

**Between the sizes named no root is to be relied on,** in doubt or not: of those not in doubt 9 are wrong with chains of 5, 2 with chains of 20 and 20 beside the farad, by up to half; every one lies between them. With chains of 2 the 157 not in doubt are right to 1e-14.

The line holds as it stands now, and did not on the first run: the chains came out as "0 of 0", whole, without a word, for the farthest three steps that agreed on a whole number were those before the first root. A count is believed now only if nothing moves behind it; else what lies within the last quiet circle is given and nothing is called all. What cannot be counted has either exact cancellation inside a block, whose rounding gives a chain at infinity a root of its own far out, or a range `s C / g` past 1e16 at one node. In a circuit the zeros are the place for the first, and there the pattern takes the chains out before the search (`pencil.zig`); none of the six circuits' 36 outputs met one.

**Two more lists that called themselves whole and were not,** both found on the way. `add20` had six copies of the wrong neighbours, a half per cent off, in a group of 35 that was seen 29 times: such a group is looked at again, and what is still a guess is in doubt. A network of 150 nodes with gain had one root 19 times in the place of 18 others, so that the sum was right: a root seen more than once is believed when the determinant beside it has counted it.

## The dense path under 200 unknowns (KILL.md, B)

It stays: the line is missed. By instructions the windows cost 26 times the dense path at 20 unknowns, 13 at 50, 2.7 at 100, 1.5 at 150 and 0.9 at 200, over 91 circuits and lines; they cross at about 190, so the limit of 200 stays too. Three networks with gain over sixteen decades, of 150 and 200 nodes, came out short that are whole today. The other way round one of 200 nodes, on which the dense QR gives up, has 174 of its 180 by the windows, and they step in there now.

**What it gives is held against the determinant now.** Points near the origin, far out and one beside each root, a thousandth or two of its size away; where `log |det|` less the list's own is not one number to 0.3, the circles are asked. Added to the whole command at one thread: 9.5% at an RC line of 50, 5% at 100, 3% at 190, 1 to 10% on eleven transistor decks of 50 to 200 unknowns, 14 and 20% on two meshes of resistors, whose factor is full; the values are the bytes they were. Of 150 small pencils six are told, and all six are wrong: 150 equal stages in a ring (up to 8% off), four equal ones (1e-3), and four networks with gain (a thousandth and more by `exact.py`, one of them the windows' own list of 174 for 180). Blocks of fewer than six unknowns are not looked at.

## The forecast (KILL.md, D)

The line is missed, by the equal cells alone. Seconds between `2e-8` and `2e-7` times unknowns times entries, over the threads to the power 0.7, hold the clock of every line of resistors or coils and of every real circuit over a second, from 2,000 to 17,788 unknowns, on one thread and on four. 8,000 equal cells take 1.4 s where that says 20 to 205: what is alike nobody sees in the size of a matrix. The command says the most it may take, from ten seconds on: `2e-6 n^2` seconds for poles and zeros, over the root of up to four threads. Nothing above took more: `mem_plus` 272 s on four threads beside other work where it says 316, `dac` 37 where it says 41, a line of 10,000 4.5 where it says 100, equal cells 0.3. Past 17,788 unknowns nothing whole is measured, and it says "some 21 min or more" of `pc_frame`.

## Units

Along a chain the voltages shrink a billion times from the source on, and what a node does to the output grows as much. In volts all round such a matrix is far from normal and rounding makes its eigenvalues. Each circle of the count therefore guesses the size of every row and column of `M` by products with random signs (Chen and Demmel, LAA 309 (2000) 261) and measures each unknown in a unit that makes the two equal, where that makes the whole at least ten times smaller. `pchip` had 385 zeros missing to one output and has them all; networks of 300 nodes with gain went from 37 to 87 missing poles to none or a few. Taken always, it made circuits without gain worse: `logic_1k` ten times slower, for the guesses are right to a factor of two only.
