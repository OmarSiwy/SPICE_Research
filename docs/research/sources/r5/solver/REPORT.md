# Round 5, `solver`: factor and solve on many cores, beyond the plan

Basis tags: **[M]** measured here (script and log beside this file), **[C]** counted or simulated here, **[S]** measured by a source, **[A]** argued. Host: 2 vCPUs of one Sapphire Rapids-class core, shared with six agents; timed runs held the lock but the load was never zero. Nothing here was measured on 16 cores. Matrices are the real ones: ngspice 45.2 relinked with a hook around KLU (`dump/hook.c`, `ld --wrap`, no source changed) wrote every Jacobian, right-hand side and solution of the cases.

## Short answer

1. **The transients' matrices are chains, and minimum degree orders them end to end.** `tran_post_200` has 1,094 unknowns, 1,089 multiply-adds a factor, and 1,089 dependency levels under AMD [C]. The planned subtree-parallel factor has nothing to run in parallel. An ordering that eliminates independent sets has 4x the multiply-adds but 11 levels, and 98% of its rows fit eight to a vector: **6.0 us for factor plus solve against KLU's 29.3 us on one core** [M]. It takes `tran_post_200` from 2.8 to 3.5 in the region model.
2. **The last iteration of a transient step does not need a new factor or derivatives.** On ngspice's own BSIM4 iterates the held factor gives Newton's step to within 0.041 of a tolerance in all 231 calls [M]. It takes `dc_sweep_1024` from 2.9 to 3.2. The owner rejected this shape once (ESpice C2), so it needs a decision.
3. **AC is solved without anything clever**: 0.83 us a frequency on one core, 8x KLU [M].
4. **The plan's mesh estimate rests on two wrong inputs.** METIS costs 1.27x AMD's multiply-adds there, not 0.7x, and whole-front tree parallelism stops at 2.2x [C]. A better kernel and 8-column panels make up for both.
5. **Software prefetch gains nothing** on column-walk factors or sweeps past L2, once runs are paired [M].

## 1. Candidates

| # | Candidate | Source | Class | Cases | Effect | Verdict |
|---|---|---|---|---|---|---|
| S1 | Thin factor by isomorphic lanes, independent-set ordering, forward sweep fused | Built here; multiple elimination is known (parallel AMD, arXiv 2504.17097) | rounding (order changes) | all `tran_*` | 2.9x to 5.0x KLU's factor + solve, one core [M] | **build** |
| S2 | S1 over cores: one domain a worker, one fork | [A] from S1's depth | rounding; 1 against N bitwise if the domain count is fixed | `tran_chain_10k`, `tran_post_2k` | unmeasured on real cores; `modal/thin_par.c` | **build if** 5x at 16 threads |
| S3 | AC: fill, factor and solve fused, 8 frequencies a vector | the plan's W6, as one kernel | bitwise its one-point sweep | `ac_*` | 0.83 ms for 1,000 points, 8x KLU inside ngspice [M] | **build** (small) |
| S4 | Mesh: multifrontal, 8-column panels, FMA | HYLU, CKTSO pipelines; kernel built here | rounding | `op_mesh_1k` | 1.72 ms a factor against KLU's 4.7, one core [M] | **build** |
| S5 | S4's fronts pipelined by point-to-point flags | Basker, CKTSO | bitwise 1 against N | `op_mesh_1k` | simulated 10.7x at 16 cores, 3.4x at 32-column panels [C]; `modal/front_par.c` | **build if** 5x at 16 threads |
| S6 | Linear-time ordering for thin graphs, AMD on the rest | Ost, Schulz, Strash, arXiv 2004.11315 | rounding | `op_chain_*`, all set-up | whole symbolic step 7.4 us at 54 unknowns; the core takes 632 us [M] | **build** |
| S7 | Values-only last iteration on the held factor | r3's P3; ESpice C2 | tolerance | `tran_*`, `dc_*` | evaluation x0.81 to 0.90, factors x0.52 to 0.72 [M counts] | **build if** the owner admits it |
| S8 | Partial refactor by the elimination-tree path | KLU census in ESpice | bitwise | none | 99.8 to 100% of multiply-adds redone at tolerance 0 [C] | **closed** |
| S9 | Constant columns first, then refactor only the device part | [A], new for RC wires | rounding | `tran_post_*` | 58% of 3,762 multiply-adds redone: 2.0x the full tree factor. Mesh: 7.6x more multiply-adds [C] | **closed** |
| S10 | Low-rank update, row modification | textbook | rounding | none | mesh: 9% of columns move by over 1e-3, so rank 355 at one 0.28 ms solve each, against a 1.7 ms factor [C] | **closed** |
| S11 | Last step's factor for the whole next step | chord, Broyden | tolerance | none | later iterations miss Newton's step by 16 (post) to 160 (chain) tolerances at the 90th percentile [M] | **closed** |
| S12 | Rational Krylov, model reduction, recycling for AC | | approximate | `ac_*` | nothing left to save: the solver is 0.1 of about 2 ms after S3 | **closed** |
| S13 | Parallel triangular solve of one mesh factor | CKTSO | bitwise | `op_mesh_1k` | 3.2x at 16 cores, only with subtrees collapsed to about 80 tasks; one task a supernode loses below 16 cores [C] | with S5 |
| S14 | Parallel AMD | arXiv 2504.17097 | | none | 3.2x to 7.3x at 64 threads on matrices of 72,000 rows and up; slower on one thread [S] | **closed** at our sizes |
| S15 | Software prefetch | owner's question | bitwise | none | section 4 | **closed**, one exception |
| S16 | METIS-quality ordering for the mesh | the plan, W4 | rounding | `op_mesh_1k` | 9.07 M against 7.16 M (AMD) and 6.82 M (KLU's run) multiply-adds [C] | **not for this case**; right on large designs |

## 2. What the published solvers do that the plan does not

| Solver | What it adds | Measured, circuit matrices | Read |
|---|---|---|---|
| CKTSO (TCAD, arXiv 2411.14082) | row-major up-looking factor; levels in bulk, then a pipeline; ten orderings tried, least fill kept; sequential solve in DC | 16 threads over its own 1 thread: factor 4.86x, solve 2.3x, mean of 56 matrices | paper, manual; source closed |
| HYLU (arXiv 2509.07690v4) | three kernels chosen from the symbolic counts; bulk then pipeline | 2.40x MKL PARDISO at 16 threads on repeated factors; 34 SuiteSparse matrices, not split by class; no KLU number | paper; source closed |
| Basker (arXiv 1601.05725) | block triangular form plus nested dissection; point-to-point flags | geometric mean 5.91x KLU at 16 cores; barriers cost 11% of time at 8 cores, flags 2.3% | paper, thread code |
| SFLU, PanguLU, irregular blocking (arXiv 2512.04389) | GPU | not comparable | papers |
| KLU, KLU2 | none | the baseline | source |

- **No published solver vectorizes across columns.** Their SIMD sits inside supernodes. S1 has no published relative that I found.
- **The ceiling is low.** The best published factor gains 4.86x from 16 cores. The gains here come from the single-core kernel first.
- **Not read:** SubtreeLU (IEEE 11240789; the page came back empty) and the NUMA paper (IJHPCA 2025; fetch failed). I did not run CKTSO's, NICSLU's or HYLU's prebuilt binaries: they are closed code from the network.

## 3. How much changes between factors [C, `census.c`]

Share of A's columns that move, and of multiply-adds that must be redone, within one Newton call, KLU's order:

| Case | any change | over 1e-6 | over 1e-3 |
|---|---|---|---|
| `tran_chain_100` | 94%; 99.8% | 24%; 27% | 8%; 16% |
| `tran_chain_1k` | 94%; 100% | 8%; 15% | 5%; 13% |
| `tran_post_200` | 17%; 100% | 0.6%; 3% | 0.0%; 0.1% |
| `dc_sweep_1024` | 96%; 100% | 1.8%; 4% | 0.9%; 3% |
| `op_mesh_1k` | 57%; 100% | 19%; 75% | 9%; 65% |

The linear part repeats from one call to the next in 183 of 230 transitions of `tran_post_200` (h unchanged). So very little changes that matters, but every bitwise scheme redoes everything. Skipping columns under a threshold needs an error bound. S7 gets the same saving with one, on the whole factor.

## 4. Prefetch [M, `prefetch.c`, `logs_prefetch.txt`]

**What others do:** nothing. A search of KLU, KLU2, UMFPACK, ParU, SuperLU_MT, Basker and PanguLU finds no prefetch on the CPU side. SuperLU_DIST's only hits are GPU page migration.

**A/B, variants interleaved in rotated order, median of paired ratios (above 1: prefetch wins):**

| Pattern | Factor: source-column heads 1 / 2 ahead | Factor: targets 32 entries ahead | Two sweeps: heads 1 ahead | Sweeps: heads and targets |
|---|---|---|---|---|
| `bench_thin`, 4 MB of L+U | 0.95 / 0.96 | 0.92 | 0.97 | 0.73 to 0.81 |
| `bench_thick`, 38 MB | 0.99 / 0.98 | 0.80 | 0.94 | 0.88 to 0.90 |
| lane tape (S1), 4 MB; 40 MB | 1.01; **1.10** (2 groups ahead) | | | |

- My first, unpaired run showed 1.35x on `bench_thick`. It vanished when the runs were paired: it was machine load.
- `RAM128` (117 MB) timed out in the paired run. Unpaired, it showed no gain.
- **Why:** L and its indices are read in sequence, which hardware prefetches, and the random target, the work vector, is 0.6 MB and sits in L2.
- **Access order is what pays.** S1 stores each group's own entries next to each other, in the order they are used.
- **Rule:** prefetch only in the lane tape, and only when its planes exceed L2 (about 200,000 unknowns). None of the 13 cases does.
- **Limit:** this VM has a 504 MB shared L3, so 38 MB never went to DRAM. A desktop part could differ.

## 5. The builds

### S1. Thin factor by isomorphic lanes (`lanes.h`, `thin.c`)

- **Ordering.** Rounds: take the nodes within 1 of the least degree, keep an independent set, eliminate all of it. On a path this is cyclic reduction.
- **Rows, not columns.** Factor A^T by columns (rows of A, as CKTSO does). Each row's forward-sweep terms are then its own entries, so y is finished in the same pass, and the back sweep reads only the row's own entries too.
- **Tape.** Sort rows by level, then by shape (counts plus target positions), then by where the first source sits. Up to eight equal rows form a group. A group's planes are `[U terms][pivot][L terms]`, 8 values each, contiguous. The tape holds, per U term, 8 positions in y and, per update, one target offset and 8 source offsets. Groups of one row run a scalar body.
- **Loop per group.** Gather A's values, gather b; per U term, subtract from b and from the group's own entries; one divide; scale; store. Branches only on the group's kind.

| Case | KLU factor + solve, us | AMD, scalar tape | S1 | Levels: AMD; S1 | In lanes |
|---|---|---|---|---|---|
| `tran_chain_100` | 1.61 | 0.84 | 0.56 | 49; 6 | 74% |
| `tran_chain_1k` | 16.2 | 7.80 | 3.33 | 499; 9 | 96% |
| `tran_post_200` | 29.3 | 16.1 | 5.96 | 1,089; 11 | 98% |
| `tran_chain_10k` | 159 | 80.3 | 35.9 | 4,999; 13 | 99% |
| `tran_post_2k` | 317 | 174 | 87-88 | 10,989; 14 | 99.7% |

- **Oracle.** Its x differs from ngspice's by at most 8.3e-7 of a tolerance on the matrices timed (four per case) [M]. In the tree: width 1 against width 8 bitwise, and the column walk within rounding.
- **Admission.** By counts at the symbolic step: at least 80% of rows in lanes and under about 20 multiply-adds a row. **It must refuse real extracted logic**: on four sky130 blocks only 46 to 54% of rows find a lane, and it ran at 0.18 to 1.4x KLU [M, `realpat.c`]. Those are S4's.
- **Plugs in at** `sparse_lu/symbolic.zig` (ordering, grouping), a new `lanes.zig` beside `tile.zig`, `replay.zig` (dispatch). It replaces W5's flat tape, whose equivalent is the third column.
- **Kill line.** Over 10 us for `tran_post_200` in the tree, or under 2x the scalar tape at 1,000 unknowns.
- **Could still be wrong.** (a) These chains are as regular as circuits get; irregular wires will fill fewer lanes. (b) Without hardware gathers it takes 6.8 us instead of 6.0 [M], so Zen 4's slower gather should cost little, but I did not run on Zen 4. (c) The pivot test must stay, with the fallback to a fresh pivoted factor.

### S2. S1 over cores

Cut the graph into 16 domains whatever the worker count, order each inside, put the cut nodes last. One fork: each worker factors its domains and sweeps forward; worker 0 does the 15 cut nodes; everyone sweeps back. Here, two threads of one core gave 1.18x at 11,000 unknowns and 0.73x at 1,094 [M], so it must stay off below about 5,000.

### S3. AC (`ac.c`)

One loop over frequencies in eights: fill G + jwC, factor, solve, store. Split real and imaginary parts, one pivot order, growth folded into a running maximum. Worst error against ngspice 5.1e-16 of the largest entry, growth 1.1 on `ac_amp_100`. KLU inside ngspice spends 6.8 ms on the same work. The `parity` branch already spreads frequencies over workers and takes 3.1 ms in assemble, factor and solve on one worker, so AC passes 3x without this; S3 adds margin. Kill line: over 1.5 us a frequency in the tree.

### S4 and S5. The mesh (`mf.c`, `dag.c`, `modal/front_par.c`)

- **Kernel.** Fronts in column-major order, 8-column panels, a 16 x 8 update block held in registers, FMA. A 320-wide front runs at 0.065 ns a multiply-add, a 125-wide one at 0.11 [M]. The plan assumed 0.2. FMA breaks bitwise equality with the column walk; one against N workers stays bitwise.
- **Whole factor.** 1,337 supernodes after merging small ones, largest front 125, 0.24 ns a multiply-add with assembly. **1.72 ms** against KLU's 4.7 [M]. x differs from ngspice's by 3.8e-10 tolerances. The core took 11.5 ms.
- **Parallel ceiling** (list scheduling of the real task graph, 0.2 ns a pair, 100 to 200 ns a hand-off [C]):

| At 16 cores | KLU's order | AMD | METIS |
|---|---|---|---|
| whole fronts | 2.2x | 1.7x | 2.3x |
| 32-column panels | 3.3x | 2.6x | 4.5x |
| 16 | 6.3x | | 8.9x |
| 8 | **10.7x** | | |

- **Schedule.** Subtrees below 1/32 of the work are one task each. Above them, columns are dealt to workers, each panel publishes a flag, and its owner works one panel ahead. No barriers.
- **Ordering.** Count both orders and take the cheaper by critical path plus work over cores, not by multiply-adds alone.
- **Plugs in at** `front.zig`, `tile.zig` and `parallel.zig` of the `factor` branch. I did not measure that branch's tiles. If they already reach 0.24 ns whole-factor, only the panel width and flags are new.
- **Kill line.** Over 2.5 ms a factor on one core in the tree.
- **Could still be wrong.** Memory traffic between cores is not in the simulation.

### S6. The symbolic step (`peel.h`, `symb.c`)

Rounds of independent eliminations of nodes with at most two neighbours, in place because no list grows, then AMD on what is left.

| | n | KLU analyze + first factor, us | Here: matching, graph, ordering, structure, us | Core `symbolic`, us |
|---|---|---|---|---|
| `op_chain_100` | 54 | 7.0 | 7.4 | 632 |
| `op_chain_1k` / `tran_chain_1k` | 504 | 59 | 57 | 6,828 |
| `tran_chain_10k` | 5,004 | 597 | 564 | 65,400 (OP) |
| `tran_post_2k` | 10,994 | 1,320 | 1,211 | 16,800 (`parity`) |
| path graph | 100,000 | 11,900 (analyze only) | 12,295 | |

- **The core's cost is not the ordering.** The region also holds layout, pull maps and wave structures: 90 to 116x KLU on the chain operating points, 13x on `tran_post_2k` (the chain figures come from the Zen 4 host, the rest from this one). Attribute it first. The target is 60 us at 54 unknowns.
- **On designs that are not thin** the peel removes 0 to 22% of nodes in at most 14 us. Multiply-adds move 0.84 to 1.09x.
- S6's order gives S1's depth, so the two are one piece of work.

### S7. Values-only last iteration (`chord.c`, `policy.c`)

After an update of D tolerances, evaluate values only at the new point, step with the held factor, and accept if the step C is within tolerance and θ/(1-θ)·C is too, with θ = C/D. Otherwise evaluate in full at that point.

| Case | Evaluation cost, values-only at 0.6 | Factors | Worst accepted distance from Newton's step |
|---|---|---|---|
| `tran_chain_100` | 0.886 | 0.711 | 0.054 tolerances |
| `tran_post_200`; `_2k` | 0.848; 0.861 | 0.62; 0.63 | 1.4e-4 |
| `dc_sweep_64`; `_1024` | 0.903; 0.811 | 0.72; 0.52 | 0.031; 0.047 |

- **The certificate alone is not enough.** These figures try the cheap step only when D is at most 300. At 1,000, one accepted DC step was 3 tolerances from Newton's: θ is optimistic after a huge update. That gate is an accuracy number of the simulator's own, which is why the owner rejected C2. **Owner decision.**
- **Limits.** Counted along ngspice's path, not run forward: a changed iterate could change later steps. If the planned reduced derivative basis raises the values-only ratio to 0.75, the gains shrink to 0.93, 0.91 and 0.88.
- **Kill line.** Ratio over 0.8, or any grid change on the five transients.

## 6. Effect on the 13 cases

The plan's own region model (`fidelity/amdahl.py`, core fixes plus W11) with these regions replaced (`effect.py`), against stock ngspice at 16 threads. The range is S2, S5 and 26 Newton iterations holding, against S2 absent, 3x on the mesh and 44 iterations.

| Case | Plan + W11 | + S1 to S5 | + S6 | + S7 |
|---|---|---|---|---|
| `op_chain_100` | 2.2 | 2.2 | **2.7** | 2.7 |
| `op_chain_1k` | 6.1 | 6.1 | 7.9 | 7.9 |
| `op_chain_10k` | 14.5 | 14.5 | 19.8 | 19.8 |
| `tran_chain_100` | 3.1 | 3.3 | 3.4 | 3.5 |
| `tran_chain_1k` | 5.2 | 5.8 | 5.9 | 6.3 |
| `tran_chain_10k` | 3.5 | 3.5-3.6 | 3.6-3.7 | 3.8-3.9 |
| `tran_post_200` | 2.8 | **3.5** | 3.6 | 3.8 |
| `tran_post_2k` | 7.6 | 7.8-10.2 | 8.0-10.5 | 9.0-11.1 |
| `dc_sweep_64` | 4.2 | 4.2 | 4.5 | 4.7 |
| `dc_sweep_1024` | 2.9 | 2.9 | 2.9 | **3.2** |
| `ac_cs_1001` | 10.4 | 10.7 | 11.1 | 11.1 |
| `ac_amp_100` | 4.9 | 8.6 | 9.1 | 9.1 |
| `op_mesh_1k` | 7.4 | 4.3-9.2 | 4.7-11.4 | 4.7-11.4 |

- S6 is entered as 0.1 of today's symbolic region. That is a target, not a measurement.
- `op_chain_100` stays under 3: what remains is set-up and evaluation.
- The mesh's low end is under the plan's 7.4 because the plan assumed 26 iterations. The `parity` build takes 44.

## 7. Patents to know about (not legal advice)

- **US 9,170,836 B2** (NVIDIA, priority 2013, listed as active): refactoring by writing the permuted matrix into the zeroed pattern of the earlier L and U, then an incomplete LU without fill on it with parallel threads; one claim names a SIMD processor. **S1 gathers A into the L and U planes and eliminates on that pattern, which looks close.** A work vector, as in KLU, does not form that intermediate matrix. Get this read before S1, S2 or S4 is built.
- **US 9,449,129 B2** (sparse matrix operations in circuit simulation): found by title. Its text could not be fetched, so its claims are unknown to me.

## 8. Not settled

- Every 16-core number. `modal/thin_par.c` and `modal/front_par.c` (kill lines and commands in their heads) decide S2 and S5.
- S1 on a real extracted net whose wires are thin but irregular: none of the available designs is both real and thin.
- Why the core's `symbolic` region costs 13 to 116x KLU's.
- S7 run forward in the core, with its own time grid.
- S1 at AVX2 width.

**Files:** `lab.h` (loader, orders, structure), `lanes.h`, `peel.h`, the programs named above, `cc.sh <name>` to build one (`cc2.sh` for `mf`), `dump/run_dump.py <case>` to recreate a matrix file, `logs_*.txt`. The two largest dumps were deleted.
