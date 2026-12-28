# Small circuits, and the analyses without time

A research path of 28 December 2026: what is worth building for the circuits under 3 times ngspice that take milliseconds, and for `.op`, `.dc`, `.ac`, `.noise`, `.sp`, `.tf` and `.sens` at every size.
Ryzen 9 3950X, one core, the machine shared (load 15 to 24), so instructions and page counts are exact and times are the least or the median of many turns. The program is `main` at 230f9ee8.

| File | What it does |
|---|---|
| `race.py` | whole processes started bare, ours, ours reading alone, ngspice, in turns |
| `harness.py` | how much of a small run in the final measurement was the harness |
| `huge.py` | a small run with huge pages and with none |
| `classes.py` | instructions an iteration by class: models, assembly, factor and solve, loop, the rest |
| `bound.py` | how many circuits could pass 3 times by what is taken away |

## Lines, committed before their runs

**1. The start (`start.patch`).** Four changes in one build beside a build of the same commit without them: no thread-local signal stack, the reader's memory from an allocator that does not map a slab a size, the first block of a run's memory small and without a huge page, no `libm`.
Closed if `jfet_preamp.op`, bare, median of 60 pairs, saves less than 0.25 ms, or if any of `logic_1k.tran`, `op_chain_10k.op`, `tran_chain_10k.tran` takes over 1.005 of its instructions. A second build that needs no libc at all is worth proposing only if it saves 0.15 ms more.

**2. The flat list (`tape.zig`).** One circuit's iteration beside its models as one list over flat arrays: the system pulled, factored, solved, tested, and the step's own passes, on the patterns of eight circuits of 6 to 40 unknowns, its answer held against a dense solve.
Closed if it takes over a fifth of today's cycles beside the models in the mean of the eight, or over a third on any.

**3. The columns of `.noise`.** Closed if the suite's `noise_amplifier_10000` without its 40,888 columns of single sources saves less than 25% of its instructions.

**4. The band of `.ac` by a reduced model (`band.py`).** A rational Krylov space over a few factored frequencies, every point's residual on the full system the test, on six kinds of circuit, 1e-9 of the right side asked.
Closed if at 100 points over nine decades it needs more than a third of the factors on more than one of the six.
