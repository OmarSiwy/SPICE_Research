# The assembly in the core

What pulls the Newton system together, timed on the testbed's cases: `runs.py` (descriptions, counts), `regions.py` (two
builds region by region), `cores.sh` (real cores, on a runner), `driver.zig` (the assembly by itself). Results: `docs/BENCH.md`
sections 32 and 36.

## A transistor's own block first (branch `blocks`)

Each transistor's 4 by 4 of G + w C is formed once from its own partials; a slot then sums one number a transistor for each
entry it has there, not each partial it stamps. Nothing is summed over transistors ahead of time (the rule O-BA).

**The line, committed before the first run** (the lead's words, 2026-12-23). One worker, at home, alone, against `main` f51e6ce4:

1. assembly on `digital_pll` with replay at most 90 ms (125 on `main`, 79 in the testbed's `a-timed`);
2. on `logic_10k` no worse than `main`'s;
3. no case's whole run over 1.02;
4. steps and rejections equal, iterations within 1%, on the testbed's cases;
5. the added error within the campaign's rule on all cases, `gain` and `attack` included, and on the decks in use;
6. equal bits for any worker count and any lane width.

Mine, so that a region's name cannot meet part 1: what the blocks cost inside `evaluate` counts as assembly. The number judged is
`assemble` plus what `evaluate` grew by over `main` in the same pairs.

**What I expect.** `digital_pll` has 487 iterations, so 257 us each for 286,638 terms. The matrix's 243,208 fall to at most
69,488; the rows' 43,430 stay, since the residual, its charges and a window's own form of it want currents and charges apart. So 26
terms a transistor and not 20. By terms alone 125 ms becomes 50; forming all the blocks reads 18 columns and writes 16, some 1.2 MB
an iteration, about 60 us at 20 GB/s: 29 ms more. That is 79, and it leaves little room.

**Where to form them, to be measured, not argued:** (a) in the assembly, from the staged partials, every iteration; (b) for a
transistor that replay wakes, in the evaluation, while its partials are in registers, and for all of them only when the weight w
has changed; (c) behind the kernel, chunk by chunk, while its columns are in the first cache, for a batch evaluated whole.
