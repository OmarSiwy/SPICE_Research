# ESpice's solvers against ours

ESpice `main` 9578555 and `development` a5364cd7, our core at 2db1854a, KLU from ngspice 45.2's sources. One Newton system
in some twenty to ninety of each deck's transient, dumped from our core (`dump.patch`: the matrix our own factor reads, supplies taken
out), read by three programs that measure alike (`ours.zig`, `theirs.zig`, `klu.c`; `build.sh`).

## Lines, before the runs

1. A piece of ESpice is ported where its refactor and solve together take at most 0.95 of ours on a deck that our core solves by the
   piece it would replace, or where it takes no longer and is shorter; then judged on whole runs with `ab.py`.
2. Recycling in the held solve goes on to the clock if, for some number kept, directions swept plus `p` times directions given are at
   most 0.9 of today's directions on both `digital_pll` and `caravel_clocking`; `p` is the share of a direction that is not its sweeps,
   from the present core's own clock on this machine.
3. (Added after the parallel table, before any code.) ESpice's subtree refactor is ported to our tile replay if, in at most 100 lines
   of `src/` without tests, whole runs of `sram_10k` take at most 0.92 of the time at 4 workers and 0.95 at 2, with the same bytes at
   1, 2, 4, 8 and 16 workers, and no deck takes over 1.01 at any of them.
