# Round 5, `runtime`: getting many cores to a fine-grained solver

**Short answer.** By the task graphs, all 13 cases can reach 3x over stock ngspice at 16 threads, given the planned core fixes plus R1 to R5 and R7 below. The cores are not short of parallel work. They are held back by chunk sizes, wake-ups, remote data and four serial paths, each with a named fix. The multi-core figures are modelled, not measured: they need the Modal batch (`modal/run.sh`).

What I found, in order of value:

1. **The capacitors sit in the operating point's matrix pattern.** They are zero in DC but cause 5x the elimination work on `op_mesh_1k`. Without them the real core takes 213 ms instead of 838 (measured, 1 worker), with the same answers to 8e-14 V.
2. **One failed warm point holds `dc_sweep_64` at 0.6x.** `cc-parity` cuts it into 2 segments, and one point costs 117 evaluations a transistor. Smaller segments alone do not fix it.
3. **Most of the "work per batch is 2 to 161 transistors" picture is an average over two populations.** Transient calls hold 50 to 5,000 instances; the operating point's hold 2. `tran_chain_100` scales 1.0x because each 50-instance batch is one 57-element chunk, so no helper is ever used.
4. **Minimum degree turns every chain and RC-chain matrix into a path.** A tree-parallel factor of it can gain at most 2x, on any number of cores.

## 1. The critical path (question 3)

**Method.** `scripts/graph.py` and `critical_path.py` build each circuit from `compare.py`, order it (minimum degree, "MD", or METIS nested dissection, "ND"), and build the task graph of the Newton loop: evaluate, assemble, factor and forward solve, back solve, test, step passes. Task costs are run-2's 1-worker regions on the EPYC 9654. The graph is list-scheduled on 16 cores. One synchronisation of `s` is a full barrier; an edge that crosses workers costs `s/2`.

"Core" applies FIDELITY.md's planned factors (W0, W2, W5, W7, symbolic x0.33). "W11" also multiplies evaluation by 0.45 and works in groups of 8.

### One Newton iteration of the transients

| Case | Order | 1 core, us | Critical path, us | 16 cores: speedup at s = 0 | 0.5 | 1 | 2 | 5 us |
|---|---|---|---|---|---|---|---|---|
| `tran_chain_100` | MD | 93 | 2.1 | 14.6 | 12.0 | 10.8 | 8.8 | 5.9 |
| `tran_chain_1k` | MD | 943 | 11.4 | 15.2 | 14.8 | 14.5 | 14.1 | 12.7 |
| `tran_chain_10k` | MD | 12,013 | 104 | 15.3 | 15.3 | 15.3 | 15.2 | 15.1 |
| `tran_post_200` | MD | 241 | 23.3 | 9.2 | 9.0 | 8.6 | 8.0 | 6.6 |
| | ND | 252 | 1.4 | 15.8 | 13.5 | 11.8 | 9.3 | 6.0 |
| `tran_post_2k` | MD | 2,414 | 226 | 9.3 | 9.3 | 9.3 | 9.2 | 9.0 |
| | ND | 2,530 | 3.8 | 16.0 | 15.7 | 15.5 | 15.0 | 14.0 |

ND does not help the pure chains: evaluation dominates them and hides the serial factor.

### Whole runs: ratio to stock ngspice at 16 threads, by synchronisation cost

| Case | Design | Core: s = 0 | 0.5 | 1 | 2 | 5 us | With W11, s = 1 |
|---|---|---|---|---|---|---|---|
| `op_chain_100` | waves in series | 3.3 | 2.8 | **2.4** | 2.4 | 2.3 | 3.5 |
| | 8 segments (R7) | 5.5 | 5.5 | 5.4 | 5.3 | 5.0 | 6.2 |
| `op_chain_1k` | waves in series | 5.3 | 4.4 | 3.8 | 3.8 | 3.8 | 5.6 |
| `op_chain_10k` | waves in series | 16.1 | 13.4 | 11.6 | 11.6 | 11.6 | 17.2 |
| `tran_chain_100` | phased SPMD | 5.8 | 4.7 | 4.0 | 3.1 | **1.9** | 5.4 |
| `tran_chain_1k` | phased SPMD | 5.3 | 5.1 | 4.9 | 4.7 | 4.2 | 7.7 |
| `tran_chain_10k` | phased SPMD | 7.1 | 7.0 | 6.8 | 6.8 | 6.7 | 11.0 |
| `tran_post_200` | phased SPMD | 5.0 | 4.7 | 4.5 | 4.2 | 3.4 | 5.1 |
| | dataflow, ND | 10.4 | 8.8 | 7.7 | 6.3 | 4.3 | 10.2 |
| `tran_post_2k` | phased SPMD | 8.4 | 8.2 | 8.1 | 8.0 | 7.8 | 9.6 |
| `dc_sweep_64` | as `cc-parity` cuts it | **0.6** | 0.6 | 0.6 | 0.6 | 0.6 | **1.1** |
| | 16 segments, P4 on failure | 3.8 | 3.8 | 3.8 | 3.8 | 3.8 | 6.5 |
| `dc_sweep_1024` | as `cc-parity` cuts it | 4.1 | 4.1 | 4.1 | 4.1 | 4.1 | 7.6 |
| `ac_cs_1001` | frequencies split | 10.3 | 10.3 | 10.2 | 10.1 | 9.9 | same |
| `ac_amp_100` | frequencies split | 8.7 | 8.7 | 8.7 | 8.6 | 8.6 | same |
| `op_mesh_1k` | capacitors in, MD, today's kernel | **1.2** | 1.2 | 1.2 | 1.2 | 1.2 | same |
| | capacitors in, MD, tiles | 3.0 | 3.0 | 3.0 | 3.0 | 3.0 | same |
| | DC pattern, ND, today's kernel | 4.7 | 4.7 | 4.6 | 4.6 | 4.4 | same |
| | DC pattern, ND, tiles | 7.6 | 7.6 | 7.5 | 7.4 | 7.0 | same |

How to read it:

- **At 2 us a barrier or less, every transient passes.** At 5 us only `tran_chain_100` fails. Today's fork and join is 11 to 29 us. `op_chain_100` needs R7 or W11 at any realistic barrier: splitting its 2-device waves pays only below about 1 us.
- **These are upper bounds.** The model has no load imbalance, no cross-core data cost and no clock drop at 16 cores. Section 3 prices the data.
- "Tiles" assumes 0.25 ns a pair; today's kernel is 0.85.

## 2. Candidates

| # | Candidate | Class | Cases | Effect | Verdict |
|---|---|---|---|---|---|
| R1 | Phased SPMD: one parallel region per analysis, 3 barriers an iteration | bitwise | all transients, mesh | table above; not yet run on real cores | **build if** K1 and K2 pass |
| R2 | Chunks of `ceil(n/p)` in whole groups of 8, both cards in one phase | bitwise | `tran_chain_100`, `tran_post_*`, `tran_chain_1k` | today's ceiling is 1x, 2x and about 9x by the 57-element chunk (counted) | **build** (part of R1) |
| R3 | The worker that evaluates also assembles | bitwise | `tran_chain_1k`, `tran_post_*` | removes 75 ms of 577 at 16 workers on `tran_chain_1k` (measured in run-2) | **build** (part of R1) |
| R4 | DC pattern without capacitors for operating points and sweeps | tolerance (order changes) | `op_mesh_1k`; meshes with capacitors | 838 to 213 ms on `main`, 555 to 224 on `cc-parity` (measured) | **build** |
| R5 | Sweep segments of 4 on short sweeps; a failed warm point goes to P4 at once | tolerance | both sweeps | `dc_sweep_64` 19.0 to about 2.6 ms makespan (segments measured, the fallback inferred) | **build** |
| R6 | Partitioned SPMD: 16 fixed parts, one fan-in and one fan-out | tolerance | `tran_post_*` | 1.7x to 2x over R1 there (model) | **build if** K2's second line passes |
| R7 | Chain operating points in segments solved for both input rails | tolerance | `op_chain_*` | 2.4 to 5.4 on `op_chain_100` (model) | **build if** each cut has one input |
| R8 | Huge pages by `madvise` on arenas of 2 MB and up | bitwise | `op_chain_10k`, `ac_amp_100` | 7.4% and 9.4% (measured, 7 pairs) | **build** |
| R9 | Adaptive wait: spin, then yield or park | bitwise | shared hosts | 8 ms to 3.5 us a barrier, 3 threads on 2 CPUs (measured) | **build** (part of R1) |
| R10 | Columns and chunks on whole cache lines | bitwise | 1k and up | 142 shared lines a chunk border (counted) | **build if** K3 |
| R11 | Prefetch, `cldemote`, packed copies between cores | bitwise | none proven | section 3 | **build if** K4 |
| R12 | Tree-parallel factor on the present order | bitwise | thin cases | at most 2x (proved below) | **closed** without ND |
| R13 | Work stealing | bitwise if reduced in order | none | the graph is known at the symbolic step, tasks are 2 to 60 us, and stealing moves data off its owner | **closed** (argued) |
| R14 | `umwait`, `tpause`, `monitorx` | n/a | none | no such CPU flag on either host | **closed** for guests; keep a run-time check |
| R15 | Spin alone, no fallback | bitwise | n/a | 8 to 40 ms a barrier when oversubscribed (measured) | **closed** |
| R16 | Shorter sweep segments alone | tolerance | `dc_sweep_64` | 1.41x against a kill line of 3x (measured) | **closed**, replaced by R5 |

**Why R12 dies.** After the sources leave, the matrices of the chain and RC-chain cases are paths. MD gives them no fill (counted: 1 pair a column). An elimination without fill must always remove an end of the path, so the tree is at least n/2 deep and two workers are all it can use. ND's tree is 7 to 17 deep at 3 to 4x the pairs. This hits W3(c) and W5 of FIDELITY.md on thin circuits.

## 3. The questions

**1. Execution model.** Published practice agrees with the direction, not with a number for us:

- CKTSO (arXiv 2411.14082) puts a barrier after each wide level and switches to barrier-free waiting on per-row flags for narrow ones. It reports 4.86x for the factor and 2.3x for the solve at 16 threads, a Xeon Gold 6130, relative to its own 1-thread run.
- LLVM's OpenMP keeps threads awake 200 ms after a region by default. libgomp spins 300,000 iterations, but 100 when threads outnumber CPUs.
- Mellor-Crummey and Scott (1991) found the central counter fastest at small counts and an arrival tree with one wake-up flag best at larger ones. That is the two-level barrier I use.
- A Linux kernel report on an EPYC 8534P (Zen 4c) gives 62 to 100 ns for a compare-and-swap inside a CCX and 250 to 300 ns across dies. Two hops across and two inside suggest about 1 us at 16 workers (argued; K1 measures it).

**2. Placement.** Worker `w` owns a contiguous run of the elimination order: its devices, their staged cells, its rows. Groups of 8 follow the L3. All shared words get their own 128 bytes. The parts are fixed (16), not equal to the worker count, so the bytes cannot depend on it.

**4. Spinning on shared hosts.** Median time of one barrier here:

| Threads on CPUs | Spin | Spin 50 us, park | Spin 2 us, yield | Park |
|---|---|---|---|---|
| 2 on 2 | 0.30 us | 0.44 | 0.41 | 17.8 |
| 3 on 2 | 8,000 | 104 | 3.5 | 2.1 |
| 8 on 2 | 40,500 | 364 | 22 | 7.6 |

Rule: count allowed CPUs from the affinity mask and the cgroup quota. If workers exceed them, use yield from the start. Otherwise spin up to 50 us, then park. A spinner that sees its own clock jump by more than 20 us was descheduled; after a few of those in a window, change the pool to yield. The jump test is argued, not tested.

**5. Memory and prefetching.**

- **Page faults.** `op_chain_10k` takes 22,059 faults a run, and 1,118 with huge pages: 248 to 232 ms (paired ratio 0.926, range 0.909 to 0.934). `ac_amp_100` gives 0.906 (0.739 to 0.979). The other small cases move under 3%. `tran_post_2k` and `op_mesh_1k` are inside their noise, and `tran_chain_10k` could not be judged (2 pairs: 0.67 and 1.45). TLB misses were not counted: no `perf` here.
- **Strategy by phase.** Topology data: one arena, freed with the session. Analysis planes: one 2 MB-aligned arena, `madvise`d, each owner writing its part first. Per-worker scratch: a bump arena reset each step. Recorded waveforms: chunked pages, not a doubling list. Columns start on 64 bytes.
- **Data written by one core and read by another.** On `tran_chain_1k`, serial assembly pulls 142 outputs from each of 1,000 instances: 17,750 lines. Run-2 shows assembly rising from 65 to 140 ms between 1 and 16 workers, or 127 us an iteration and about 7 ns a line. `tran_chain_100`, where no helper runs, stays at 6.1 ms: the control. Moving the assembly to the owner (R3) removes the transfer, so there is nothing left to prefetch.
- **What stays shared after R3** is small: 25 lines of matrix and right-hand side on `tran_chain_100`, about 550 on `tran_post_200`. At 7 ns that is about 4 us, or 8 with the solution's way back. It lowers `tran_post_200` under R1 from 4.5 to about 3.8.
- **This host cannot show a cross-core miss.** Its vCPUs share caches: 25 lines read back at 0.6 ns each. Here prefetching changed nothing beyond noise. `cldemote` saved the reader 1 to 3 ns a line and cost the writer 4 to 6, so it lost. The Zen 4 host has no `cldemote`. A packed copy of only the needed values read 2 to 4x faster a line, and is the one worth hoping for in K4.

## 4. How to build the survivors

**R1 with R2, R3 and R9** (`exec/pool.zig`, `analysis/tran.zig`, `operating_point/root.zig`, `device/assembly/`)

- Add `Pool.region(body)`: every worker enters `body(worker)` once per analysis. Today's `Pool.run` stays for everything outside it.
- Layout: at the symbolic step, sort instances by the first-eliminated row they touch and cut them into 16 parts of equal evaluation cost, rounded to 8. Rows are cut to match. Cells of a part are contiguous.
- One iteration:
  1. Evaluate own devices, both cards. Barrier.
  2. Assemble own rows. A row on a border also reads its neighbour's cells, in the present term order. Barrier.
  3. Worker 0 factors and solves. Barrier.
  4. Update and test own rows, and write one flag. Worker 0 folds the flags at the next barrier.
- Barrier: arrival flags per worker, gathered by a leader per 8, then by worker 0; one release word per 8.
- **Oracle:** the existing 1-against-N bitwise tests, and the present path's bytes, since the order of sums is unchanged.
- **Admission:** serial work per iteration above about 10 barriers (measured by `calibrate`).
- **Kill line:** at 16 real cores, under 5.9x on `tran_chain_100`'s iteration.
- **Could be wrong:** uneven evaluation times between operating regions; the serial per-step code that must move inside the region.

`runtime_bench.c` already runs this shape and R6 on the five transient graphs: 125 of 125 runs at 1 to 16 workers gave the 1-worker bytes, and R6 agreed with the serial solve to 4e-16 V. A race in my first version of R6 was caught by that test.

**R4** (`technique/charge_flux_mna.zig`, `run/root.zig`)

- Build a second pattern from conductances and devices' DC terms only, and its own symbolic step, for operating points and sweeps. Map both pull maps to it.
- **Oracle:** node voltages within tolerance (worst here 0.7% of it, on a source current).
- **Admission:** capacitors add slots and the DC factor's counted pairs are at most half.
- **Kill line, passed:** pairs fall from 9.9 M to 1.8 M a factor; every node agrees.
- **Could be wrong:** iterations rose from 50 (`main`) and 44 (`cc-parity`) to 60, for a reason I did not find. A session that also runs a transient pays for two symbolic steps (10 to 12 ms here). A transient's own factor gains nothing.

**R5** (`analysis/dc.zig`)

- Segment length `max(4, points/64)`, a function of the sweep only.
- When a warm point has not converged in about 8 iterations, start it from P4 instead of running to `itl2` and then the ladder.
- **Evidence:** 16 segments of 4 take 2.1 to 2.6 ms each, except one at 12.8 (11,704 evaluations). The same points started cold in pairs take at most 2.1 ms.
- **Kill line:** the longest segment stays under 3.5 ms with the fallback in place.
- **Could be wrong:** the limit of 8 is a guess. More, shorter segments raise the 1-core cost by about 30%.

**R7** (`operating_point/waves.zig`)

- Cut the wave order where one component has one input from before the cut. Solve each segment for both supply values at once, pick by the solved input, then run the unchanged Newton.
- **Evidence:** on the real BSIM4 chain, all 7 later segments landed within 5e-11 of the tolerance.
- **Fallback:** if the solved input is more than 1% of the supply from both guesses, run that segment in order. Mid-biased analog chains will always fall back.

**R6** is an ordering (ND with 16 leaves) plus R1's loop with the interior eliminations moved into step 2. Its kill line is 1.15x over R1 on a `tran_post` case at 16 cores. **Patent flag:** US 8,543,360 (Omniz, filed June 2010) claims a master that splits a circuit by node tearing and sends the parts to slave processors. I read only a summary; whether it is in force, and whether R6 reads on it, needs checking before R6 is built. R1 does not split the circuit.

**R8** needs one allocator wrapper: 2 MB alignment and `madvise(MADV_HUGEPAGE)` for arenas of 2 MB and up.

## 5. The Modal batch

`modal/run.sh`, one CPU container with 16 or more cores, about 3 minutes (argued). Its kill lines, set beforehand:

| | Question | Lives if |
|---|---|---|
| K1 | barrier at 16 workers | median at most 1.0 us, 90th percentile at most 2 us |
| K2 | R1, then R6 | R1 at least 5.9x on `tran_chain_100` and 5x on `tran_post_200`; R6 1.15x over R1 |
| K3 | whole cache lines | 5% on `tran_chain_1k` |
| K4 | prefetch, `cldemote`, packed copy | reader's time down 20% across the L3 boundary, writer's cost counted |
| K5 | 16 threads on 8 CPUs | yield under 50 us |

The emulator's "today" model must first reproduce run-2's scaling; otherwise its other numbers do not count.

## 6. Not settled

- Every 16-core ratio. This host's two vCPUs share one core, and six agents were using it: my 2-worker loops ran slower than 1 worker and say nothing.
- Load imbalance of real BSIM4 batches.
- Why run-2's evaluation on `tran_chain_1k` takes about 164 us a call at 16 workers, where the chunk ceiling and one fork and join predict about 70. Sleep depth and shared lines are candidates.
- `dc_sweep_64` and `ac_amp_100` use times from this host; the sweeps ran at the same speed on run-2's host, AC was not compared.
- W11's 0.45 at groups of 8, on 100 transistors.
- I could not read Google's page for US 8,543,360 (its fetch limit) or any text source for Genoa's own core-to-core latency.

## Files

`scripts/`: `graph.py`, `critical_path.py`, `critical_rest.py`, `nocap.py`, `sweepcut.py`, `sweepsegs.py`, `segments.py`, `thp.py`, `faults.py`, `describe.py`. `out/`: `critical_tran.txt`, `critical_all.txt`, `thp.txt`, `barriers_2vcpu.txt`, `bits.txt`. `modal/`: `runtime_bench.c`, `run.sh`. The THP and barrier tables were transcribed from the runs' output.

Sources: [CKTSO](https://arxiv.org/html/2411.14082v2), [LLVM runtimes](https://openmp.llvm.org/design/Runtimes.html), [GOMP_SPINCOUNT](https://gcc.gnu.org/onlinedocs/libgomp/GOMP_005fSPINCOUNT.html), [Mellor-Crummey and Scott 1991](https://www.cs.rochester.edu/~scott/papers/1991_TOCS_synch.pdf), [EPYC 8534P latency report](https://lkml.iu.edu/hypermail/linux/kernel/2604.3/10342.html), [US 8,543,360](https://patents.justia.com/patent/8543360).
