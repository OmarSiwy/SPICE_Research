# Verdicts: what the race against ESpice gave

The whole of ESpice was built with our toolchain and raced on 2026-12-22, case by case and kernel by kernel: [report](../sources/r5/salvage/REPORT.md). Eight pieces are taken. With the model kernels in, ESpice led on 1 of the 18 cases timed. All but the pool gate tighten code and change no architecture, so they wait for round 6. The report's section 3 lists what stays behind and why; its slot tape is barred by O-NV and was slower as well.

### sv-ac-planes AC planes per group of 8 lanes: TAKEN, after the architecture is settled

**Idea.** Give each 8-lane group its own aligned planes instead of striding through 64 lanes an entry; reciprocal pivots by Smith's scaling as a second step.

**Measured.** 2.5x on factor plus solve at 1,004 unknowns, 1.2x at 100 transistors; 3.3x and 1.5x with alignment and reciprocal pivots. One thread, a loaded two-CPU machine, answers compared.

**Why.** The driver keeps 64 frequencies a segment (one assembly, fewer calls); only the storage changes. A stride of 64 lanes touches eight times the cache lines a group needs. It is the one whole case ESpice still wins (`ac_amp_100`, 5.1 against 7.8 ms).

**Kill or reopen.** Kill under 1.3x on `ac_amp_1k`. Reciprocal pivots move last bits: at every width together.

**Lesson.** Amends core-ac64; found by racing whole runs, not by reading our own profile.

### sv-by-value Replay slices passed by value: TAKEN, about ten lines

**Idea.** Pass the slices of the numeric and symbolic parts by value, so the compiler need not reload them after every store.

**Measured.** 1.4x to 1.55x on short columns, 1.4x to 1.5x on 1k solves, none on thick ones. One thread, a loaded two-CPU machine, answers compared.

**Why.** The compiler cannot prove a store does not change the slice's own pointer, so it reloads it. The incumbent's source says so in a comment; the port dropped it. It still pays for all that the thin lanes refuse.

**Kill or reopen.** Kill under 1.15x on `sampler_1k`.

**Lesson.** A port is raced against its source before it is called done.

### sv-run-share Supernode runs admitted by share of the work: TAKEN

**Idea.** Use supernode runs only where they hold about 0.7 of the pairs, and never in the solve.

**Measured.** `sram_1k` factor 18.4 to 12.6 us and solve 3.8 to 2.7; `logic_1k` solve 9.4 to 5.5. One thread, a loaded two-CPU machine, answers compared.

**Why.** One supernode of 16 steps now sends the whole matrix, solve included, down the block path. ESpice built a supernodal solve, measured 1.1x to 4.2x slower and deleted it (ES-C5). D-K12's 1.02x was measured against the slow column walk, so its baseline is gone.

**Kill or reopen.** Kill if any comparison case is 3% slower; the share comes from our own timings, and `logic_10k` keeps its tiles.

**Lesson.** An admission rule is re-measured when the path it is compared with gets faster.

### sv-pivot-panels Supernodal panels in the fresh pivoted factor: TAKEN, last of the factor items

**Idea.** Enter a supernode once in the depth-first search and update by 32-row panels that grow as columns are pivoted.

**Measured.** 1.2x to 1.8x on top of our pruning (`logic_10k` 1.8x, mesh 1.6x). One thread, a loaded two-CPU machine, answers compared.

**Why.** core-K6 left it out as not needed for a correct factor, which is true and says nothing about speed. Values pass through a work vector, so O-NV holds. Part of the gap is our sort of U by step (D-K11), which stays; the two were not split.

**Kill or reopen.** Kill under 1.3x on `logic_10k` and the mesh. Re-count fresh factors first: the torn-rail start removes most of them.

**Lesson.** 'not needed for correctness' is not a reason to leave out a speed item without a number.

### sv-pool-gate Pool waits only for helpers that entered: TAKEN

**Idea.** The caller waits for helpers that entered the region; a waiter counts itself asleep before parking, and the waker makes a system call only if someone sleeps.

**Measured.** empty region 0.05 to 0.2 us against 1.31 to 1.66 on two busy CPUs (overhead only). One thread, a loaded two-CPU machine, answers compared.

**Why.** Today every helper acknowledges every run, so a helper that is not scheduled holds the caller. An epoch checked on entry keeps out stale runs. Their 4,096-pause spin is left behind (23.8 CPU-seconds for 3.2 s of wall).

**2026-12-22, built** (`src/exec/pool.zig`, `flag.zig`; DECISIONS TM1 to TM3, branch `window`); the 0.9 us is not measured yet.

**Kill or reopen.** Kill over 0.9 us at 16 workers on real cores.

**Lesson.** Overhead on two busy CPUs says nothing about speed-up.

**2026-12-22, campaign (machine).** Take. Part of the awake team (1B). [report](../../../research/campaign/machine/REPORT.md)

### sv-dense-panels Dense LU by panels of eight: TAKEN

**Idea.** Factor a dense system by eight-column panels, dividing by the pivot as today.

**Measured.** 1.65x at 65 unknowns, 2.3x at 130, 2.9x at 400; none to 33. One thread, a loaded two-CPU machine, answers compared.

**Why.** Moves harmonic balance, shooting and dense pole-zero only. Below 33 unknowns the panel is the whole matrix.

**Kill or reopen.** Kill under 1.8x at 130.

### sv-qz QZ for pole-zero: TAKEN

**Idea.** The generalised eigenproblem by QZ, with no shift and no magnitude cut-off; sparse shift-invert Arnoldi above 200 unknowns.

**Measured.** 192-unknown RC ladder: worst relative error 7.5e-13 against 3.8e-11, at about equal speed. One thread, a loaded two-CPU machine, answers compared.

**Why.** Our route needs a shift and a cut-off for infinite poles; both are choices a user can lose a pole to.

**Kill or reopen.** Kill if a pole of the shared circuit moves past its tolerance.

**2026-12-22, campaign (machine).** Take. For accuracy: 7.5e-13 against 3.8e-11 at equal time, and no cut-off that can lose a pole. [report](../../../research/campaign/machine/REPORT.md)

### sv-refactor-guards Fill cap and reorder on pivot drift: OPEN: guard taken, reorder half untested

**Idea.** A re-pivot that fills past 3x the base factor returns to the previous pivots; drifted pivots trigger a new ordering (ES-C8).

**Measured.** one diverging iterate gave ESpice 34x the fill; its `logic_bsim4_10k` went from 42.2 to 30.3 s (their record, not raced). One thread, a loaded two-CPU machine, answers compared.

**Why.** D-K6c closed the cap by argument. A bound on the worst case is worth its one comparison whatever the median says.

**Kill or reopen.** Test: a diverging iterate's values must keep fill bounded. Drop the reorder half if matching on the diagonal already covers it.

**Lesson.** A safeguard is judged by the worst case it prevents.
