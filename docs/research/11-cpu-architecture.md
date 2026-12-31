# CPU architecture

Verdicts in depth: [threads](verdicts/11a-cpu-threads.md), [memory and layout](verdicts/11b-cpu-memory.md). Rows: [ideas.tsv](ideas.tsv).

## The answer

1. **Own, do not share.** Each worker owns a contiguous run of the elimination order: its devices, their staged cells, its rows. It evaluates and assembles them itself.
2. **Enter once, meet rarely.** One parallel region an analysis. Workers spin at a two-level barrier: 0.90 µs at 16 (real cores), against 11 to 29 µs for today's fork and join.
3. **Admit threads by awake devices.** A meeting costs about 11 evaluations. Quiet circuits run on one worker; a busy one of 200 devices already gains 7x at 16 threads (kernel alone, measured).
4. **Lay data out so that nothing needs prefetching.** Columns in vector blocks, 24 values a device, 64-byte aligned. Of a dozen prefetches tried one paid, and root staging removes its cause.
5. **Allocate once a lifetime**, on huge pages, and keep it.
6. **Check the five properties in the build**, because each had drifted when first measured.

**Where cores stop paying today** (23 December 2026, in core, Ryzen 9 3950X, four cores an L3, ms at 1, 2, 4, 8 and 16 workers):

| Region | `logic_10k` | `digital_pll` | Why it stops |
|---|---|---|---|
| whole run | 332, 244, 185, 197, 243 | 502, 343, 247, 276, 346 | |
| solve | 62, 48, 37, 52, 84 | 160, 114, 91, 117, 172 | lines cross L3 groups past four; within four, narrow sweeps and uneven parts (mx-top-shared) |
| evaluate | 124, 77, 43, 44, 50 | 203, 123, 77, 69, 75 | past four little is left a worker |
| factor | 40, 42, 40, 36, 37 | 20, 17, 15, 14, 14 | the operating point's exact factor was serial; both of its iterations need one, and both are replays |
| symbolic | 27, 20, 19, 18, 18 | 18, 12, 13, 12, 12 | two halves, no third (setup-once) |

So four cores of one L3 give about twice one core, and eight give less than four. On `logic_10k` 74 of the 185 ms on four were serial.

The low estimate for 16 cores is no longer bound by the model or the solver but by time no region claims, step passes and tests ([r5 check, 8. Combined](sources/r5/check/REPORT.md#8-combined-estimate-16-cores-against-stock-ngspice-at-16-threads), argued).

## What to do

**The region** (r5-run-R1 to R3, R9; [r5 runtime, 4. How](sources/r5/runtime/REPORT.md#4-how-to-build-the-survivors)). Example: [`phased_spmd.c`](examples/phased_spmd.c).

1. At the symbolic step sort devices by the first-eliminated row they touch; cut into 16 parts of equal cost, in whole vectors. 16 is fixed, so bytes do not depend on the worker count.
2. An iteration: evaluate own devices; barrier; assemble own rows, reading borders in the fixed term order; barrier; worker 0 factors and solves; barrier; update and test own rows.
3. Barrier: an arrival line a worker, a leader per 8, one release word a group, each on its own 128 bytes.
4. Wait: spin up to 50 µs, then park. If workers exceed allowed CPUs (affinity mask and cgroup quota), yield from the start.
5. Hand over packed copies of only the values needed; do not prefetch.

**Admission.** PLAN says one worker under about 1,000 devices. That was measured on quiet circuits after replay, 29 devices awake. Use the pending count instead: work an iterate = pending x 80 ns; take p workers while each gets several barriers' worth (adm-awake, argued here, never tested).

**How many, and where** (measured in core on 16 real cores with four L3s, skipping on; r5-place, es-cap8). The place comes first. Up to 8,000 transistors a transient keeps to the cores of the caller's L3 and its helpers follow the caller: 0.87 of the time
of eight free workers over 15 decks, and two simulators side by side no longer slow each other down. Above that, or where nobody follows, eight free workers: 0.92 of sixteen's time. A pin or a measured row overrides both.

**Chunks.** Price in microseconds. Today 8,192 / outputs: 57 devices with VerA. With 24 outputs the same constant gives 336, about 28 µs, so 1,000 devices make 3 chunks (read in branch `vera`, arithmetic here). Take 3 to 5 µs, 40 to 64 devices.

**Memory** ([r5 loop audit, 6. The allocator](sources/r5/audit-loops/REPORT.md#6-the-allocator-view)). Example: [`arena_kept.c`](examples/arena_kept.c).

| Lifetime | Rule |
|---|---|
| Topology | one arena a session, 2 MiB aligned, `madvise` huge pages |
| Analysis batch | one block sized at `init`, planes on 64 bytes, kept between batches |
| Segment (AC, DC) | a bump arena a worker, reset a segment |
| Step, iteration | no allocation |
| Waveform | reserved from the step estimate, handed over |
| History, state | planes rotate, never copy |

**Layout.** One column a field, `v[entry * lanes + lane]`, one definition (`laneIndex`). Tiles of 8 instances deserve a new test now that a device stages 24 values and pending lists scatter (lay-tiles).

**Passes over unknowns** vectorise over entries when there is one lane (r5-F5): x0.94 to 0.96 of a run.

## The five properties, and how each is proved

| Property | Rule | Proof |
|---|---|---|
| Branchless | a data-dependent choice is a select; loops over devices and entries hold no branch | mispredictions a thousand instructions (`cgtab.py`); not yet in the gate |
| Data oriented, cache included | columns, whole vectors, at least 75% of fetched bytes used past L2 | **no measurement exists** (mem-lines) |
| SIMD | named loops on whole vectors; width N equals width 1 | `tools/hotpath/gate.py` from disassembly; the kernel suite; packed share by execution (`packed.py`, floor 60%) not in the gate |
| Multithreaded | 1 and N workers give the same bytes | gate, `workers/*`; 16 and 32 cores only by rented runs |
| Allocator | twice the steps add at most 2 calls; a second run faults at most 64 pages | gate, `allocations/*`, `faults/*` |

At the first audit 16 of 23 checks failed ([r5 loop audit, 7. Checks](sources/r5/audit-loops/REPORT.md#7-checks-for-every-build)).

## Cache and prefetching

The whole question in one entry: [pl-prefetch](verdicts/11b-cpu-memory.md#pl-prefetch-prefetching-the-whole-question-taken-one-stream).

All of it was timed with 142 outputs a device and 900 ns an evaluation, in a copy of the core unless noted.

| Stream | Result | Verdict now |
|---|---|---|
| Staged outputs, write prefetch one block ahead, past L2 | run x0.93 at 10,000 devices; 3 to 4% lost inside L2 | open: 24 columns may remove the need (pf-stage) |
| Outputs in tiles of 16 | evaluate x0.95, assembly x1.28 | open: re-test with 24 (lay-tiles) |
| Gather's solution reads; pull's cells | x1.00 to 1.04 | closed up to 10,000 devices (pf-read) |
| Sparse factor and solves, nine streams | 0.57 to 1.02x; 1.10x on a 40 MB lane tape | closed under a 504 MB L3 (pf-solver) |
| Lines another core wrote | reader 10 to 22% slower (real cores) | closed; send a packed copy (pf-cross, mem-pack) |
| Huge pages | fifteen transients 0.95 to 0.96 with kept memory, page walks 1/24 on `tran_chain_10k`; `op_chain_10k` 0.926 | built (mem-pages) |

**The owner's question, "sometimes the cache grabs stuff we don't want", has no measurement yet** (mem-lines). Counts on layouts alone ([`cache_lines_used.py`](examples/cache_lines_used.py)): picking 24 of 142 outputs from records uses 17% of the bytes, from columns 100%, and a call of 2 instances in columns 25%. Suspects in the core: the operating point's two-instance calls, scattered pending lists, border rows. Streaming stores are named in PLAN step 6 and tested nowhere (mem-stream).

## What we measured

| Claim | Number | Basis | Source |
|---|---|---|---|
| Barrier, 16 workers | 0.90 µs median, p90 1.03 | real cores, two CPUs | [r5 real-core batch, Kill lines](sources/r5/modal-batch/REPORT.md#kill-lines) |
| Today's fork and join | 11 to 29 µs at 2 to 16 workers; 58 to 85 after 1 ms idle | in core, real cores | [multicore, 6. The pool](../../research/multicore/REPORT.md#6-the-pool) |
| 16 threads on 8 CPUs | yield 4 to 28 µs, spin 5.6 to 20 ms | real cores | [r5 real-core batch, Kill lines](sources/r5/modal-batch/REPORT.md#kill-lines) |
| Evaluation at 16 workers today | 1.0x at 100, 2.4x at 1,000, 8.1x at 10,000 transistors | in core | [multicore, 3. The core](../../research/multicore/REPORT.md#3-the-core-as-built-from-the-archive-r2) |
| Kernels on a million instances | 24 to 30x at 32 threads | in core | [multicore, 7. The calibrated](../../research/multicore/REPORT.md#7-the-calibrated-machine-file) |
| Phased region at 16 | 4.7 and 5.7x (100), 6.2 and 5.9x (200) | prototype; its check failed | [r5 real-core batch, Kill lines](sources/r5/modal-batch/REPORT.md#kill-lines) |
| Partitioned over phased | 1.5x and 1.9 to 2.0x | same caveat | [r5 real-core batch, Kill lines](sources/r5/modal-batch/REPORT.md#kill-lines) |
| Assembly, 1 to 16 workers | 65 to 140 ms on `tran_chain_1k`, about 7 ns a line | in core | [r5 runtime, 3. The questions](sources/r5/runtime/REPORT.md#3-the-questions) |
| Kept, huge pages | `ac_amp_100` x0.565, `op_chain_10k` x0.87 | copy of the core | [r5 loop audit, 5. Fails](sources/r5/audit-loops/REPORT.md#5-fails-by-cost) |
| One slice assertion in release builds | 29 to 35 cycles an entry on `znver4` | code generation, not run there | [r5 loop audit, 1. The lead's questions](sources/r5/audit-loops/REPORT.md#1-the-leads-questions) |
| Best core count against ngspice with OpenMP | 3x on 2 of 13 cases (`main`, 8e39dfe) | in core, 32 cores | [multicore, Summary](../../research/multicore/REPORT.md#summary) |

Guests mislead: `lscpu` reported L3 groups that latency contradicts, and vCPUs moved between cores within seconds ([r5 real-core batch, Host](sources/r5/modal-batch/REPORT.md#host)). Pinning and L3 groups can only be judged on bare metal; they were, on 16 cores with four L3s, and won (r5-place).

## Closed, and why

- **Tree-parallel factor of a chain** (r5-run-R12): the graph is a path, 2x at most, proved.
- **Spinning without a fallback** (r5-run-R15): 8 to 40 ms when oversubscribed.
- **Hardware waits** (r5-run-R14): not in guests; untested on bare metal.
- **Prefetch in gather, pull, solver, between cores**: table above.
- **A trial by the clock of how many workers a region wakes** (kr6-trial): one or all, and the best count is seldom either.
- **Helpers held where the pool was made** (place-held): the caller wanders off.
- **Evaluation on two L3s, the rest on one** (place-region): the sum of the regions' best times promised 4 to 5%; built, it lost.
- **Topology cache on disk** (small-D10): 0.1 ms at 100 transistors; large designs not considered.

## Open

1. **Re-dealt pending lists** instead of work stealing (r5-run-R13). Stealing was closed because the graph is known; replay made it unknown.
2. **Awake devices as the threading rule** (adm-awake).
3. **Partitioned region** (r5-run-R6): closed with its neighbour S2; judged with devices ten times too dear.
4. **Lockstep team** (r5-S6): 740 ns stand-in; re-time at 80 for busy small circuits.
5. **Bytes used a line, streaming stores** (mem-lines, mem-stream).
6. **Bandwidth now touches BSIM4** (r4-bwcap): about 6 GB/s a core past L2 (argued here). 7 of the 12.1 µs at 1,000 devices and 16 threads are unexplained.
7. **Whole cache lines at 100 to 300 devices** (r5-run-R10): 0% at 1,000, 2.2x to 4.5x at 100 on Intel.
8. **Deterministic asynchrony** (r5-D9): closed by a rule, never priced.
9. **Weak evidence:** every phased and partitioned ratio awaits a rerun (K2) in one container with the real kernel.

## Where it lives in the code

| Part | Module | State |
|---|---|---|
| Pool, map | `src/base/exec/pool.zig`, `run.zig` | built, parks at once; region planned (1B) |
| Chunk size | `src/device/kernel/library.zig` `elementsPerChunk` | constant; planned (1B) |
| Lanes and layout | `src/base/core/lanes.zig` | built |
| Pull assembly | `src/device/kernel/pull.zig`, `reduce.zig` | built; by owner planned (1B) |
| History planes rotate | `src/solver/integrate/past.zig` | built |
| Entry-wise vectors | `src/solver/integrate/` built; `newton.accept`, `limitedLanes` scalar | partly (step 2) |
| Kept memory on huge pages | `src/session/run/memory.zig` | built; one arena a lifetime planned |
| Gate | `tools/hotpath/`, `zig build hotpath` | built, being rewritten on branch `base` |
| Prefetch | none | step 2, after 1A |

## References

- Mellor-Crummey and Scott 1991, [barriers](https://www.cs.rochester.edu/~scott/papers/1991_TOCS_synch.pdf): a central counter at small counts, an arrival tree with one wake-up flag at larger ones (read by r5 `runtime`).
- CKTSO, [arXiv 2411.14082](https://arxiv.org/html/2411.14082v2): barriers on wide levels, flags on narrow; factor 4.86x, solve 2.3x at 16 threads (read).
- [LLVM OpenMP](https://openmp.llvm.org/design/Runtimes.html), [libgomp](https://gcc.gnu.org/onlinedocs/libgomp/GOMP_005fSPINCOUNT.html): threads stay awake 200 ms, or 300,000 spins, 100 when oversubscribed (read).
- [EPYC 8534P latency report](https://lkml.iu.edu/hypermail/linux/kernel/2604.3/10342.html): 62 to 100 ns inside a CCX, 250 to 300 across (read).
- US 8,543,360 (node tearing, master and slaves), [summary only](https://patents.justia.com/patent/8543360): check before r5-run-R6.
