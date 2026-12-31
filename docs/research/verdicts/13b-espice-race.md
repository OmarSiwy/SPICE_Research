# Verdicts: what the race against ESpice gave

The whole of ESpice was built with our toolchain and raced on 2026-12-22, case by case and kernel by kernel: [report](../sources/r5/salvage/REPORT.md). Eight pieces are taken. With the model kernels in, ESpice led on 1 of the 18 cases timed. All but the pool gate tighten code and change no architecture, so they wait for round 6. The report's section 3 lists what stays behind and why; its slot tape is barred by O-NV and was slower as well.

**2026-12-23, whole programs again** (`main` f94d8910, five BSIM4 decks, medians of three, [research/espice](../../../research/espice/README.md)). ESpice over ours on one core: 10.3, 8.5, 12.4, 8.8 and 30.7 on `logic_1k`, `sram_10k`, `ring_10k`, `digital_pll` and `logic_10k`; on four: 6.5, 12.2, 18.7, 13.9 and 37.6. Its better gain from four cores on `logic_1k` is the weight of its evaluation, three quarters of its run against half of ours, and no work it shares out that we do not.

### sv-ac-planes AC planes per group of 8 lanes: TAKEN (fourth)

**Idea.** Give each 8-lane group its own aligned planes instead of striding through 64 lanes an entry; reciprocal pivots by Smith's scaling as a second step.

**Measured.** 2.5x on factor plus solve at 1,004 unknowns, 1.2x at 100 transistors; 3.3x and 1.5x with alignment and reciprocal pivots. One thread, a loaded two-CPU machine, answers compared.

**Why.** The driver keeps 64 frequencies a segment (one assembly, fewer calls); only the storage changes. A stride of 64 lanes touches eight times the cache lines a group needs. It is the one whole case ESpice still wins (`ac_amp_100`, 5.1 against 7.8 ms).

**Kill or reopen.** Kill under 1.3x on `ac_amp_1k`. Reciprocal pivots move last bits: at every width together.

**Lesson.** Amends core-ac64; found by racing whole runs, not by reading our own profile.

**2026-12-22, campaign.** **Order: 4 of 6.** 2.5x on factor plus solve at 1,004 unknowns, but AC alone. Nothing in this batch touches AC: its matrix is complex and changes with every frequency. [report](../../../research/campaign/matrix/REPORT.md).

### sv-by-value Replay slices passed by value: TAKEN (first of the six)

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). Built, for the solve and the column walk of a lone circuit: 0.68 of the solve on `sram_10k`, 0.76 to 0.79 of the factor on `sampler_1k`, `ring_1k` and `ring_10k`, past the line of 1.15x. *Why it is better:* a pair is one load of an index, one of L, one of the target, a multiply, a subtract and a store. Ours loaded two slice headers again for every pair, since a store of a double might have changed them, and multiplied every index by a lane count of one: 47 us, 37 with the count known, 32 with the slices in registers. ESpice's columns stay 1.2x ahead on `ring_10k` (64 against 77 us): ours also gather each column's largest and smallest pivot for the condition and growth estimates, theirs do not. In the tiles' own columns it gained nothing and is not there.

**Idea.** Pass the slices of the numeric and symbolic parts by value, so the compiler need not reload them after every store.

**Measured.** 1.4x to 1.55x on short columns, 1.4x to 1.5x on 1k solves, none on thick ones. One thread, a loaded two-CPU machine, answers compared.

**Why.** The compiler cannot prove a store does not change the slice's own pointer, so it reloads it. The incumbent's source says so in a comment; the port dropped it. It still pays for all that the thin lanes refuse.

**Kill or reopen.** Kill under 1.15x on `sampler_1k`.

**Lesson.** A port is raced against its source before it is called done.

**2026-12-22, campaign.** **Order: 1 of 6.** Held factors (Y5c) take the thick circuits, where a factor is dear; what stays on the exact path is thin, one short column after another, and that is where this gains 1.4x to 1.55x. Ten lines, bits equal, no choice to make at run time. It is `lin-pointer-reload` in another report. [report](../../../research/campaign/matrix/REPORT.md).

### sv-run-share Supernode runs admitted by share of the work: TAKEN (second)

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). Built for the solve, as a deletion: `solveSupernodes` is out. 0.76 (`sram_1k`), 0.80 (`logic_1k`), 0.82 (`sram_10k`), 0.93 (`mesh_100`) of the time; `digital_pll`, `mesh_600` and `logic_10k` 1.03 to 1.12, where a solve is a twelfth to a twenty-fifth of the factor before it. *Why it is better:* with one right-hand side every entry of L is used once. A block saves the index, 4 bytes of 12, and pays for it by copying the block's values out and its rows in and back; the factor uses each entry for many columns, so there the same block pays. The factor's half of this row (runs only where they hold 0.7 of the pairs) is moot: such circuits go to the lanes since SO6 went to 32 pairs a row.

**Idea.** Use supernode runs only where they hold about 0.7 of the pairs, and never in the solve.

**Measured.** `sram_1k` factor 18.4 to 12.6 us and solve 3.8 to 2.7; `logic_1k` solve 9.4 to 5.5. One thread, a loaded two-CPU machine, answers compared.

**Why.** One supernode of 16 steps now sends the whole matrix, solve included, down the block path. ESpice built a supernodal solve, measured 1.1x to 4.2x slower and deleted it (ES-C5). D-K12's 1.02x was measured against the slow column walk, so its baseline is gone.

**Kill or reopen.** Kill if any comparison case is 3% slower; the share comes from our own timings, and `logic_10k` keeps its tiles.

**Lesson.** An admission rule is re-measured when the path it is compared with gets faster.

**2026-12-22, campaign.** **Order: 2 of 6.** The same thin circuits: `sram_1k` factor 18.4 to 12.6 us and solve 3.8 to 2.7, `logic_1k` solve 9.4 to 5.5. After sv-by-value, since that changes the path it is compared with; its share is measured again then. [report](../../../research/campaign/matrix/REPORT.md).

### sv-pivot-panels Supernodal panels in the fresh pivoted factor: TAKEN (last)

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). **ESpice is better here, and so is KLU.** First pivoted factor, ms, ours (behind a replay that fails), ESpice, KLU: `logic_1k` 0.63, 0.19, 0.19; `sram_1k` 0.21, 0.07, 0.07; `mesh_100` 0.79, 0.30, 0.26; `sram_10k` 2.24, 0.64, 0.71; `ring_10k` 0.76, 0.37, 0.50; `digital_pll` 15.5, 7.1, 7.2; `caravel_clocking` 16.0, 7.5, 7.2; `logic_10k` 42.0, 16.8, 23.9. *Why:* in a profile sorting and walking weigh as much as the pairs: U is sorted in every column, which keeps all our paths bit for bit alike (D-K11), and a new structure gets all its tables. The pairs are scalar, 12 bytes each, where ESpice has collected the columns pivoted so far into dense panels and subtracts four rows at a time. On short columns it is the bookkeeping alone. *Not built:* no run needs it. Our first factor takes the order's own pivots on trial and has never failed on these twelve patterns: 0.20, 0.06, 0.23, 0.66, 0.08, 3.8, 4.1, 9.0 ms, half of ESpice's on the thick, 4 to 9% behind it on `logic_1k` and `sram_10k`.

**Idea.** Enter a supernode once in the depth-first search and update by 32-row panels that grow as columns are pivoted.

**Measured.** 1.2x to 1.8x on top of our pruning (`logic_10k` 1.8x, mesh 1.6x). One thread, a loaded two-CPU machine, answers compared.

**Why.** core-K6 left it out as not needed for a correct factor, which is true and says nothing about speed. Values pass through a work vector, so O-NV holds. Part of the gap is our sort of U by step (D-K11), which stays; the two were not split.

**Kill or reopen.** Kill under 1.3x on `logic_10k` and the mesh. Re-count fresh factors first: the torn-rail start removes most of them.

**Lesson.** 'not needed for correctness' is not a reason to leave out a speed item without a number.

**2026-12-22, campaign.** **Order: 6 of 6.** 1.2x to 1.8x on fresh pivoted factors, of which a transient makes none with Y5c and an operating point few since the torn-rail and wave starts. Count the fresh factors on `logic_10k` before building it. [report](../../../research/campaign/matrix/REPORT.md).

### sv-pool-gate Pool waits only for helpers that entered: TAKEN

**Idea.** The caller waits for helpers that entered the region; a waiter counts itself asleep before parking, and the waker makes a system call only if someone sleeps.

**Measured.** empty region 0.05 to 0.2 us against 1.31 to 1.66 on two busy CPUs (overhead only). One thread, a loaded two-CPU machine, answers compared.

**Why.** Today every helper acknowledges every run, so a helper that is not scheduled holds the caller. An epoch checked on entry keeps out stale runs. Their 4,096-pause spin is left behind (23.8 CPU-seconds for 3.2 s of wall).

**2026-12-22, built** (`src/base/exec/pool.zig`, `flag.zig`; DECISIONS TM1 to TM3, branch `window`); the 0.9 us is not measured yet.

**Kill or reopen.** Kill over 0.9 us at 16 workers on real cores.

**Lesson.** Overhead on two busy CPUs says nothing about speed-up.

**2026-12-22, campaign (machine).** Take. Part of the awake team (1B). [report](../../../research/campaign/machine/REPORT.md)

### sv-dense-panels Dense LU by panels of eight: TAKEN (fifth)

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). **ESpice is better:** a factor and a solve of order 128 in 95 us against 309, of 256 in 0.61 ms against 2.40, of 32 in 3.6 us against 6.1; ours leads at 8, 0.26 against 0.29. *Why:* our row update is a plain loop, which Zig 0.17.1 leaves scalar and the 0.18 that ESpice is on turns into vectors; and eight pivots at once read a row once where ours reads it eight times. A vector written by hand was tried: 150 us at 128, the same bits. *Not built:* in production `solveDense` serves shooting and the start's wave blocks. A Newton update of shooting carries n columns through every step of the period, so the dense solve is about n / (30 steps) of it.

**Idea.** Factor a dense system by eight-column panels, dividing by the pivot as today.

**Measured.** 1.65x at 65 unknowns, 2.3x at 130, 2.9x at 400; none to 33. One thread, a loaded two-CPU machine, answers compared.

**Why.** Moves harmonic balance, shooting and dense pole-zero only. Below 33 unknowns the panel is the whole matrix.

**Kill or reopen.** Kill under 1.8x at 130.

**2026-12-22, campaign.** **Order: 5 of 6.** 1.65x to 2.9x from 65 unknowns up, for harmonic balance, shooting and dense pole-zero only. [report](../../../research/campaign/matrix/REPORT.md).

### sv-qz QZ for pole-zero: DISCARDED

**Idea.** The generalised eigenproblem by QZ, with no shift and no magnitude cut-off; sparse shift-invert Arnoldi above 200 unknowns.

**Measured.** 192-unknown RC ladder: worst relative error 7.5e-13 against 3.8e-11, at about equal speed. One thread, a loaded two-CPU machine, answers compared.

**Why.** Our route needs a shift and a cut-off for infinite poles; both are choices a user can lose a pole to.

**Kill or reopen.** Kill if a pole of the shared circuit moves past its tolerance.

**2026-12-25: closed.** The user did lose poles to the cut-off. [DECISIONS SS15](../../DECISIONS.md) takes infinity out by elimination, with no cut by size, and shifts outwards in windows: 2e-9 at worst over 25,787 random roots. QZ is left with the last digits, which nobody has asked for.

**2026-12-22, campaign (machine).** Take. For accuracy: 7.5e-13 against 3.8e-11 at equal time, and no cut-off that can lose a pole. [report](../../../research/campaign/machine/REPORT.md)

### sv-refactor-guards Fill cap and reorder on pivot drift: TAKEN (the cap third; the reorder half untested)

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). Neither the cap nor the reorder fired on any deck, since nothing pivoted afresh.

**Idea.** A re-pivot that fills past 3x the base factor returns to the previous pivots; drifted pivots trigger a new ordering (ES-C8).

**Measured.** one diverging iterate gave ESpice 34x the fill; its `logic_bsim4_10k` went from 42.2 to 30.3 s (their record, not raced). One thread, a loaded two-CPU machine, answers compared.

**Why.** D-K6c closed the cap by argument. A bound on the worst case is worth its one comparison whatever the median says.

**Kill or reopen.** Test: a diverging iterate's values must keep fill bounded. Drop the reorder half if matching on the diagonal already covers it.

**Lesson.** A safeguard is judged by the worst case it prevents.

**2026-12-22, campaign.** **Order: 3, the cap alone of 6.** It bounds a worst case (34 times the fill) for one comparison. Y5c does not remove the need: an operating point has no capacitances to hold a device-free factor by, so pivoted factors stay there. The reorder half waits for a deck where the cap fires. [report](../../../research/campaign/matrix/REPORT.md).
