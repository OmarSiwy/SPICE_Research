# Batch `last`: the 84 ideas that still read "never tested"

Every idea of the ledger now has a class: `python3 docs/research/find.py` prints the count. Lines: [KILL.md](KILL.md), written before each run. Numbers: `logs/`. Times come from GitHub runners, old and new in turn in one job; a table of parts compares only within its job.

| Class | Of the 84 | Of all 760 |
|---|---|---|
| closed | 22 | 314 |
| taken (built, building or planned) | 9 | 325 |
| waits for hardware, each with its run | 30 | 30 |
| feature, each with what the core must offer | 19 | 19 |
| a place in the code, off by default | | 61 |
| the owner's: ruled out by the owner, or left to the owner (REF-P6) | 1 | 8 |
| upkeep | 3 | 3 |

## 1. Set-up: three changes in the core

| Change | Symbolic step | Whole run, one thread, answers identical |
|---|---|---|
| `pattern-marks` (D-A3s in a better form): no duplicate is sorted | chain of 10,000 transistors 21 to 10 ms, 100,000: 255 to 135 | operating points of a chain 1.30, 1.23, 1.37x at 1,000, 10,000, 100,000; transients 1.01 to 1.06x |
| `rail-order`: a supply's neighbours amended, not rewritten | that order 1,206 to 7 ms at 100,000, 12 times the time of 10,000 | with the one above 1.34x on a chain of 100,000 behind a supply resistor |
| `dissect-once`: the trial's order is the factor's | `logic_10k` 76 to 56 ms | 1.03x on `logic_10k` (1.01x, inside the spread, once replay was merged), 0.997 to 1.003x on six others |

What is left, ms: chain 1.0 / 10.6 / 143 at 1,000 / 10,000 / 100,000; SRAM 1.1 / 13.5; logic 1.4 / 56, and 2,615 at 100,000 before the three changes. On logic nested dissection is still 26 of the 56. With replay merged (RB1 to RB4) set-up is 11% of a run of `logic_10k` and `mesh_600`, 1.8 to 4.1% on the chain, SRAM and rings (`logs/against-once.txt`).

## 2. What the tests said

| Idea | Result | Line | |
|---|---|---|---|
| ES-bbd | the border alone costs 1.0 to 14 times nested dissection's whole factor, six patterns | 0.3 | closed |
| ES-C8 | one pivoted factor of 176 is over twice its order's pairs; ordering again makes that one 4 times worse | 2 | closed by its cure, not by its line |
| r5-jump | shared processors: 11 to 13 us a barrier, sleeping after 2 us 3.2 to 4.0, spinning 190 to 960 | yield as good | closed; the sleep is for the awake team |
| D-P10 | operations foretell the other card's time 1.95x off; bytes with the spilled registers within 1.05x | 1.5x | closed as a count of operations |
| B4-f32, r2-B4f32 | the f32 error is 5e-4 of level 1's variance at worst | 0.01 | passed; closed with r2-B4 |
| cm-tied | 0.93x with bulk tied to source, 0.79x with Vds in its usual sense, every bit equal | 10% | taken, small: 8 to 14% of evaluation |
| R4-LANESET | 0.63 us a lane, 8.7% of 8,192 operating points | 2% | taken, small |
| r5s-D10 | keeping two orders saves about 30 of 56 ms on `logic_10k` run again, nothing on chains | 5% of a run | taken for thick circuits, last in line |
| ES-BUILD | unchanged 2 s; from another folder 175 of 457 s | nothing repeated | closed |
| lin-hylu, lin-compressed, lin-sketch, cA12-mor2 | bounds: 0.5 to 2.4% of a held run; 0.4 to 0.7% of a card's loop; 1.15x more work; nothing beside exact ladders (r5s-S7, built) | | closed |

## 3. The ten largest open ideas on each path

Bounds are at most, and most are not of the whole run; "priced" and "modelled" say how much to trust them.

| | Processor | Bound | Waits for |
|---|---|---|---|
| 1 | adm-awake, r5-run-R13: share out the awake devices | 7.3x of evaluation at 16 threads over one (kernel, measured) | run 5 |
| 2 | r5w-W: a window of steps | 1.45 to 3.75x at 16 threads (prototype); none on one core | run 3 |
| 3 | r5-run-R6: 16 parts, one meeting in, one out | 1.5 to 3.3x over the plain region at 16 cores (priced) | run 5 |
| 4 | r3-S1 with r4-D1, r4-D3: multirate | 1.06 to 2.1x device-steps, 2.4 to 6.5x if the longest step gives way (counted) | a prototype |
| 5 | r3-P3: values only after the first iterate | 2.4x less modelled time on 16 cores on logic, beside a factor an iterate; less beside a held one | the owner |
| 6 | r3-dedup: one evaluation a state | 146x of evaluation on an SRAM of equal bits, 1.02x on logic (counted) | an array with real contents |
| 7 | cA11-MLN with ce-early | 1.25 to 1.76x fewer systems (counted) | a joint count with skipping |
| 8 | r1-A10: only what an event reaches | 1.05 to 1.84x of what replay leaves (counted) | a prototype |
| 9 | r5-hybrid, lin-tri-block: the top of the sweep | 1.3 to 1.4x of the linear part | run 2 |
| 10 | cm-tied: bulk and source as one voltage | 8 to 14% of evaluation, equal bits (timed) | the kernel builder |

| | Card (loop of `logic_10k` 21.5 ms on an H100, priced) | Bound | Waits for |
|---|---|---|---|
| 1 | ES-PRE, r5s-D11: hide or keep the driver's start | 260 ms beside a loop of 16 to 21 | run 1 with row A+ |
| 2 | cg-couple: the window's loop itself | about 30x of the 640 ms `logic_10k` took on one core before replay was merged (priced) | run 1 |
| 3 | ES15-Ksec: search for pass or fail by lanes | 10 rounds become 2 (counted) | run B |
| 4 | ES-JG, ES15-Split: batches of small circuits | 1.7x over 16 cores, 1.6x with both (argued) | run B |
| 5 | r3-product, lin-tri-jacobi: the kept polynomial | 1.3 to 1.4x of the loop (counted, priced) | run 1 |
| 6 | ES-GR: launches recorded | 1.3 to 1.4x (launches measured) | run C |
| 7 | R3-H3: lanes on two cards | 1.2 to 1.3x, ensembles (model) | run B |
| 8 | R4-K4: a BSIM4 kernel that fits its registers | 1.1x of the loop: four fifths of its bytes are spills | a kernel, then run 1 |
| 9 | ES-ARMS, ES-G4: cards poor in f64 | about 1.3x of evaluation | run E |
| 10 | CORE-COMPACT: launch what still works | 1.06 to 1.5x of evaluation, 16% of the loop | after run 1 |

Not in the ledger, and a place to begin round 7: if a window knew its steps beforehand, rounds would fall from 30 to 16 on `sram_10k` and from 112 to 72 on `logic_1k` (counted, `../paths/logs/known-1.txt`, `known-2.txt`). Nobody has a way to know them.

## 4. Doubts

- One runner a comparison. A run's spread is 1 to 3%, so nothing under 1.03x is a result.
- D-P10's count of bytes rests on one kernel.
- r5-run-R6's price takes the shares of one core and divides them by 16; memory and meetings beyond two are left out.
- Nobody has run r5s-D10: reading a file was not timed.
