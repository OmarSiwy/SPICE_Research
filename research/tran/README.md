# One long transient, from 1,000 to 100,000 transistors: what a step is made of, and what makes it cheaper

28 December 2026, engine 0d8e62a7, Ryzen 9 3950X. Lines and what came of each: [KILL.md](KILL.md). The table for the builder: [INDEX](../../docs/research/INDEX.md), "One long transient". Clocks are of runs that ended ALONE; instructions and counts stand at any load.

## 1. What a step is made of

By region (`logs/regions.tsv`: 107 circuits; 61 more are missing by a wrong path of mine, not refused by the core). Of the 32 that replay and have 500 transistors or more: evaluation 10 to 81% of the loop, 59 on the median; the linear solve 2 to 55, 23; assembly 4 to 24, 13; step control 5 to 31, 9.
The solve leads on four layouts, a mesh and a chain with its wires; evaluation everywhere else.
An awake BSIM4 transistor takes some 1,500 to 1,900 instructions with all that replay does around it, 903 of them the kernel; a sleeping one 70 to 80 an iteration to be looked at and carried.
From 1,000 to 10,000 transistors nothing is lost to the caches. From 10,000 to 100,000 the clock tree takes 9.2 times the instructions and 17.1 times the cycles. Which pass waits depends on the circuit (`logs/memory-by-function.txt`): on logic the pull makes 43% of all fetches from memory, on rings the columns to and from the packs make 42.

## 2. The kernel

BSIM4's, 517 cycles a transistor at eight lanes, is at some three times the floor that its multiplications set. It is not the instruction cache (`kernel-phases`), not the spreading of constants (whole vectors ready in memory: 1.10 to 1.14), not the number of lanes (sixteen: the same). What holds it I do not know.
**FinFETs, BSIM-CMG on ASAP7's cards.** 1,543 cycles an evaluation at the four lanes it runs at, three times BSIM4's 519 at its eight; 94% of a run; 3.7 iterations a step on the paper's chains, 2.4 to 3.9 elsewhere; **every transistor in every one of them,** for replay takes BSIM4 alone; 10% would be awake on the chains, 21 to 43% elsewhere.
| Statements of the n kernel | all | exponentials | logarithms | roots | divisions |
|---|---|---|---|---|---|
| today | 3,310 | 44 | 31 | 45 | 153 |
| with the card's zeros and ones folded | 2,645 | 27 | 24 | 33 | 123 |
| BSIM4, bench card | 1,694 | 14 | 8 | 15 | 78 |
- The partials are 59% of the statements and none of the exponentials or logarithms. Every one of them is read again: replay carries a sleeping transistor along them. So the last iteration cannot leave them out, a stronger reason than the one on record.
- Nothing in it hangs on the card or the size alone any more; the set-up has all of that. But 112 of its 358 constants are 0, 1 or -1 on ASAP7's n card, and the shapes are built not to look (`units = false`): four corrections of the surface potential, twelve exponentials, are worked out for a branch that a zero of the card switches off.
- The surface potential is no loop: the model gives it as an explicit formula with corrections.
- Published: Korobkov, Agarwal and Venkateswaran, Efficient FinFET Device Model Implementation for SPICE Simulation, IEEE TCAD 34(10), 2015, 1696 to 1699, doi 10.1109/TCAD.2015.2424956 (abstract alone read): a compiler and computer algebra on BSIM-CMG's equations, up to 72% less simulation time; it is what VerA's kernels do.
  The neural networks fitted to BSIM-CMG (SISPAD 2024, paper 10, doi 10.1109/SISPAD62626.2024.10733248, read; 30 to 40 times its Verilog-A) are another model, with other answers.

**After the three were built** (29 December 2026, main 6b53facc and `build-finfet`; cycles a transistor an iteration over the whole run, one core, by samples; another project had six cores, so read the shares, not the last digit):

| | paper's 4,000, before | after | logic 1k, before | after | ring 1k, after | sampler 1k, after |
|---|---|---|---|---|---|---|
| all | 2,826 | 735 | 2,590 | 1,063 | 927 | 1,203 |
| kernel, in time | 2,044 | 149 | 1,923 | 361 | 416 | 622 |
| kernel, at rest | 488 | 305 | 134 | 87 | 152 | 55 |
| replay around it: test, carry, learn | 0 | 103 | 0 | 184 | 183 | 299 |
| assembly | 111 | 81 | 140 | 86 | 82 | 99 |
| factor and solve | 69 | 46 | 315 | 282 | 48 | 60 |
| step control | 59 | 26 | 29 | 28 | 21 | 38 |
| the rest | 56 | 25 | 51 | 36 | 24 | 30 |

On the paper's chains the largest piece left is the operating point: its iterations evaluate every transistor, for nobody may sleep there. On logic it is the kernel in time and then the factor.

## 3. For nothing

On 19 BSIM4 circuits 22 to 76% of the evaluations, 52% on the median, would have stayed inside replay's own budget on the old line; on seven of FinFETs 32 to 53% (`trace.patch`, `trace.py`, `logs/trace.txt`). Refused steps are at most 1.4% where replay runs.

## 4. Threads

`logs/threads-2.txt`. From four workers to eight, which is from one third-level cache to two, only the evaluation gains; assembly, solve and step control take as long or up to 1.6 times as long. Loop at eight over four, circuits of 10,000: 0.70 where 80% are awake, 0.91 on rings, 1.03 on memory, 1.14 on the chain, 1.24 on random logic, all of which get eight today.
Were evaluation, assembly and step control to gain 1.8 times from four more cores, by workers that own their transistors and rows, eight would take 0.57 to 0.77 of four's time (arithmetic; r5-run-R3).

## 5. Memory

The clock tree of 10,000 alike: 7 MB of the program's own pages, 47 of ours; huge pages add 12, and 25 on the unlike one, whose 63 MB lie under ngspice's 69 without them. Some 4.4 KB a transistor, of which reading and building 1.2.
At 100,000 **143 of 424 MB come in the last 70 ms:** the waveform of every node, and its copy, for a deck that saves three (`logs/memory-growth.txt`). `research/four-output`'s kept columns take that away for `.tran` as for `.four`.

## Tools

`regions.py`, `threads.py` (a driver built with `-Dprobe`); `sample.py` (any event by function); `added.py`, `judge.py`, `wake.py` (error on the same grid, by pairs, settings of the rule); `kernel.py` (what a generated kernel is made of); `finfets.py`, `cards.py`, `copies.py` (circuits as FinFETs, other cards for them, several times over); `doubt.py` (does a circuit multiply whatever it is given), `sides.py` (on which side its cells fall, from many starts); `phases/`, `fold/` (kernels alone).
The rule's trial: research-four's `trial.patch`, and in `budget.zig` `.safety` and `.scale` from the environment. `finfet-replay.patch`, `finfet-units.patch`: the two for FinFETs.
