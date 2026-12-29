# Small circuits, and the analyses without time

A research path of 28 December 2026: what is worth building for the circuits under 3 times ngspice that take milliseconds, and for `.op`, `.dc`, `.ac`, `.noise`, `.sp`, `.tf` and `.sens` at every size.
Ryzen 9 3950X, one core, the machine shared (load 15 to 24), so instructions and page counts are exact and times are the least or the median of many turns. The program is `main` at 230f9ee8.

| File | What it does |
|---|---|
| `race.py` | whole processes started bare, ours, ours reading alone, ngspice, in turns |
| `harness.py` | how much of a small run in the final measurement was the harness |
| `huge.py` | a small run with huge pages and with none |
| `classes.py` | instructions an iteration by class: models, assembly, factor and solve, loop, the rest |
| `passes.py` | the same by purpose, each sample unrolled to the inlined functions it stands in, two builds side by side |
| `first_block.py` | a small first block of a run's memory against a huge page (out, KM9) |
| `bound.py` | how many circuits could pass 3 times by what is taken away |

## Lines, committed before their runs

**1. The start (`start.patch`).** Four changes in one build beside a build of the same commit without them: no thread-local signal stack, the reader's memory from an allocator that does not map a slab a size, the first block of a run's memory small and without a huge page, no `libm`.
Closed if `jfet_preamp.op`, bare, median of 60 pairs, saves less than 0.25 ms, or if any of `logic_1k.tran`, `op_chain_10k.op`, `tran_chain_10k.tran` takes over 1.005 of its instructions. A second build that needs no libc at all is worth proposing only if it saves 0.15 ms more.

**2. The flat list (`tape.py`, `tape.zig`, `flat.sh`).** One circuit's iteration beside its models as one list over flat arrays: the system pulled, factored, solved, tested, and the step's own passes, on the patterns of eight circuits of 6 to 40 unknowns, its answer held against a dense solve.
Closed if it takes over a fifth of today's cycles beside the models in the mean of the eight, or over a third on any.

**3. The columns of `.noise`.** Closed if the suite's `noise_amplifier_10000` without its 40,888 columns of single sources saves less than 25% of its instructions.

**4. The band of `.ac` by a reduced model (`band.py`).** A rational Krylov space over a few factored frequencies, every point's residual on the full system the test, on six kinds of circuit, 1e-9 of the right side asked.
Closed if at 100 points over nine decades it needs more than a third of the factors on more than one of the six.

## What was found (28 December 2026)

**Where the time of a small run goes.** Least of 15 bare runs, us; `rest` is planning, the operating point, the loop and writing.

| | start and exit | reading and building | rest | ngspice, whole | of it without its start |
|---|---|---|---|---|---|
| one resistor, `.op` | 1,037 | | 700 | 3,788 | 0 |
| `jfet_preamp.op`, 2 transistors | 1,037 | under 100 | 747 | 3,376 | 0 |
| `op_chain_100.op`, 100 | 1,037 | 200 | 1,087 | 7,608 | 3,800 |
| `bandgap.dc`, 5 | 1,037 | 130 | 1,993 | 4,873 | 1,100 |
| `load_switch.tran`, 2 | 1,037 | 150 | 8,393 | 12,824 | 9,000 |
| `sram_100.tran`, 100 | 1,037 | 590 | 9,073 | 38,161 | 34,400 |
| `filter_bank_1k.op`, 1,000 | 1,037 | 760 | 2,257 | 22,656 | 18,900 |

An empty static program takes 282 us in the same turns, so 750 us of every run of ours are start and exit that need not be. Nothing reads the machine file at the start: only a long transient asks for it.
ngspice's own start is 3.8 ms, which is all it takes for the 17 smallest circuits: those ratios are of two starts.

**The harness of the final measurement** adds some 1.25 ms to each side of a run (`taskset`, Python's `subprocess`, and a fresh copy of 310 MB before every turn, which leaves the caches empty): `rc.tran` 1.46 in the record, 1.66 repeated its way, 2.21 bare.

**An iteration beside its models** takes some 4,000 instructions and 300 to 1,000 more an unknown: 5,200 on `rc` with 3 unknowns and no device, 8,900 on `load_switch`, 14,300 on `gilbert_mixer`. About 45 calls, 1,000 to 2,000 branches, 2 to 6 of them missed.
Neither calls nor misses are the cost; it is the loads: 2,000 to 8,000 an iteration, of slices, contexts and counts of lanes, where the circuit has 100 to 300 values.

**How many of the circuits under 3 could pass it** (`bound.py`; of the 90 two are lost for a wrong answer and seven are not run by the driver, so 81 are counted; arithmetic, bare walls):

| Taken away | over 3, bare | over 3 as `final.py` times them |
|---|---|---|
| nothing | 4 | 0 |
| the start: 0.5 ms, as measured below; 0.75, all of it | 5; 16 | 2; 4 |
| the loop's frames to a third, up to 31 unknowns; everywhere | 9; 19 | 2; 13 |
| 0.5 ms of start, and the frames to a third up to 31 unknowns | **25** | 5 |
| 0.75 ms of start, and the same; to a fifth | **36; 42** | 8; 10 |
| 0.75 ms, and the frames of every circuit to a third; to a fifth | 49; 59 | 18; 24 |
| both, no frames at all | 65 | 34 |

So neither pays alone, and both want the runs timed bare. The rows for every circuit are no promise of this path: over 40 unknowns the frames are the assembly's and the factor's of larger circuits.
What stays under 3 in every row is the models': `hussamp`, `gm6`, `pulse_train`, `strongarm_offset`, `g1310`, `toronto`, `ab_opamp`, `ab_integ`, `lc_vco`, `soi_ring`, `opamp_two_stage.tran`, `crystal_oscillator`, `slowlatch`, `schmitfast.dc`, `chain_1k_psp`.

**Line 1, the start: holds.** `start.patch` (over 6a54b8a3), 71 lines of diff in five files, and VerA's `arm_pow.zig` beside the reader with the two files it imports. `jfet_preamp.op`: 60 pairs, median 7,051 to 2,152 us on a very busy machine, least 2,017 to 1,536; again with 41 pairs 2,949 to 1,990, least 1,974 to 1,424.
56 circuits: 0.40 ms less by the least of each, 0.50 by the median, the same bytes on all. Instructions of `logic_1k`, `op_chain_10k`, `tran_chain_10k` and `logic_10k` 1.000. By part:
the signal stack is 63 first touches at every start and in every thread (`Thread.zig` keeps 256 KB a thread, zeroed by the C library: 64 pages more for each worker, counted); the reader's allocator maps 64 KB a size of piece, 38 pairs of `mmap` and `munmap` for 16 lines of deck; the loader opens `libm` for `pow` alone.
**The huge page is a lottery.** On this machine a first touch of one has taken 0.1 to 50 ms, for the kernel moves memory together first (`/proc/vmstat`: 4.9 million such stalls since the start of the machine, 85% in vain). A run that needs 100 KB should not ask.
*Built the same day (KM9)* without the small block, which since KM8 costs more than it saves, and without VerA's `pow`, which is not glibc's to the last bit; `logs/start-built.txt`.
*Not done:* the C library itself. An empty program that loads it takes 230 us more than a static one (365 for 135, lower quartile of 100). The command needs it for the graphics card's driver, which it has no word for. By the line (0.15 ms) it is worth proposing.

**In its place, a step's passes in today's code (SC25, `logs/passes.txt`).** 3,868 to 2,869 instructions an iteration on the median of 32 transients up to 31 unknowns, where half was asked; whole runs 0.96, `rc` 0.80. The class `loop` of `classes.py` was never the passes alone: it goes by the function a
sample lies in, and the solve and shares of the pull had been inlined into the loop's.

**Line 2, the flat list: missed, by the two largest.** Mean 0.222 of today's cycles beside the models where 0.2 was asked, the worst 0.384 where a third was ([flat.txt](logs/flat.txt)): `mcnc_rca` and `gilbert_mixer`, 32 and 37 unknowns.
The first form held the line, 0.173 and 0.322, but eliminated where the matrix lies, in the filled pattern of the factor, and that our rule O-NV bars; the form that counts works in a column of its own and stores what is finished.
The six under 32 unknowns stand at 0.170, the worst 0.255, and their loops would run 1.5 to 3.3 times faster. `load_switch` takes 791 cycles, 188 ns at 4.2 GHz, where step-cost reckoned 130. From 32 unknowns the core has a lane factor and below it nothing, so that is where the line should have been drawn; it was not.
The list leaves out what a real one must have: the clock's decisions, breakpoints, the models' own frames (the carry of a limiter), the probe. So a third of today's is what I would promise, not a sixth.
*The new line, for whoever builds it:* in the core, whole runs of the 50 counted circuits under 32 unknowns, the same bytes, instructions beside the models at most 0.4 of today's in the mean and none over 0.6; every larger circuit within 1.0005.

**Line 3, the columns of `.noise`: holds.** `noise_amplifier_10000` 473 to 212 million instructions; against ngspice 47 (Sparse 1.3, for it refuses `.noise` with KLU), bare, least of 9: 1,000 devices 1.04 to 3.09 times, 10,000 2.6 to 6.0, 100,000 3.3 to 10.0. The totals and spectra are the same bits.
ngspice writes a source's share only where the card gives points a summary; we store, name, copy and write 40,888 columns, 136 MB at 100,000 devices. `filter_bank_1k.noise`, whose deck saves two columns, passes from 2.3 to over 3 as well, with the same bytes.

**Line 4, the band of `.ac`: missed.** Two of six kinds fail: the crystals never reach the residual (2.6e-4, the direct solve 2e-13), and a bank of filters with corners all over the band needs 26 factors at 100 filters and over 34 at 300 ([bands.txt](logs/bands.txt)).
Worse, the residual does not bound the error: 5.5e-10 with an error of 4e-4, 7.7e-8 with one of 0.41. Grids, amplifiers and chains need 2 factors of 100.

**`.sens`** (`sens-rows.patch`, no line, for nothing was open): 1.6 GB is a dense column a parameter, all kept at once. One column used again: 10,000 resistors 4,390 to 135 ms of processor time, 159,576 to 785 pages, the same bytes. The rest is a loop over every row for a parameter that touches two: 800 million instructions for some 25.

**At 1,000 to 100,000 devices** (`logs/sized.tsv`) `.op`, `.dc`, `.ac`, `.sp` and `.tf` take 1.9 to 5.0 times less processor time than the faster of ngspice's two solvers at 1,000 devices, 2.5 to 10.6 at 10,000 and 5.6 to 11.0 at 100,000, one run each. `.dc` is 60% models. A dense band wears the lead of `.ac` down: a frequency takes us 1.03 million instructions at 10,000 devices and ngspice 2.4, so 505 points are 2.7 times fewer instructions where 26 points are 4.4 times fewer.

## What others found

- Gustavson, Liniger, Willoughby, *Symbolic Generation of an Optimal Crout Algorithm for Sparse Systems of Linear Equations*, J. ACM 17(1):87-109, 1970, [doi](https://doi.org/10.1145/321556.321565): a program without loops for one pattern of zeros. Title and citations seen, not read. The flat list is that program as data, so nothing is compiled.
- Telichevesky, Kundert, White, *Efficient AC and Noise Analysis of Two-Tone RF Circuits*, DAC 1996, 292-297, [doi](https://doi.org/10.1145/240518.240572) (read): directions of one frequency used again at the next, their number bounded by the unknowns whatever the points; up to forty times faster than direct factors, on periodic systems of 986 to 6,200 equations whose factor is dense. Ours are thin, which is why the gain is not there.
- Feldmann, Freund, *Circuit Noise Evaluation by Pade Approximation Based Model-Reduction Techniques*, ICCAD 1997, 132-138, reprinted [doi](https://doi.org/10.1007/978-1-4615-0292-0_35) (abstract read), and their US 6,135,649 (title and abstract seen; status not looked up): noise over a band from one reduced model. Not followed, for the band of `.ac` failed first.
