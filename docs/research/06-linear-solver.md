# 06. The linear solver: ordering, factor, solve, sweeps

Verdict on every idea, with its reasoning: [06a](verdicts/06a-linear-solver-factor.md), [06b](verdicts/06b-linear-solver-factor-2.md),
[06c reuse, solve, batches](verdicts/06c-linear-solver-reuse-solve-sweeps.md), [06d on a card](verdicts/06d-linear-solver-on-a-card.md). Index: [ideas.tsv](ideas.tsv).
"Pair" is one multiply and subtract. Large extracted designs: [07](07-large-and-post-layout.md).

## The answer

1. Sparse LU on a frozen pattern: order once per topology, replay the numbers thousands of times, and pivot afresh only when a replayed pivot fails.
2. Three factor kernels, chosen from symbolic counts: **lanes over independent sets** for one thin circuit, **register-blocked tiles** for a thick one, **one matrix a lane** for a batch of one pattern.
3. Match on the diagonal first. Otherwise the cost follows the order in which a deck names its nodes, more than 50 times.
4. One core first. At 1,000 to 11,000 unknowns no scheme over 16 cores beat 5x, while the right one-core kernel gave 3 to 5x over KLU.
5. For the thirteen cases the linear solver is nearly finished once step 4 of the plan lands. For **thick extracted circuits** it is now almost the whole run, because evaluation fell from about 1 us to 76 ns.
6. If many matrices of one pattern become the normal case (samples, frequencies, a window of time steps), the question changes from "how fast is one factor" to "how much can the batch share". That is the least explored part ([below](#batches-of-one-pattern)).

## What to do

**Set-up, once per topology**

1. Zero-free diagonal: take every diagonal entry, then the shortest augmenting path for each source branch. A grounded source moves two columns ([DECISIONS SO1](../DECISIONS.md#the-linear-solver-plan-step-4), built).
2. Take the leading triangular block first, so a chain's gain does not gather on the supply row ([DECISIONS K5](../DECISIONS.md#the-sparse-lu), built).
3. Minimum degree; from 64 pairs an entry on, run it on two numberings and keep the cheaper (SO2, built). Count nested dissection's pairs and take it only if the pairs saved over the session's refactors repay it ([07](07-large-and-post-layout.md)). Settle the held factor first: where it wins whatever a dissection could give, none is made (D-HF11, built).
4. Thin and transient: order by rounds of independent sets instead. Admission in the core's branch: at least 32 unknowns, at most 8 pairs a row under minimum degree, at least 300 expected refactors, one lane (SO6).

**Factor, by kernel**

| Circuit | Kernel | Data layout | Admission |
|---|---|---|---|
| Thin, one matrix | Rows of one level and one shape, eight a group, factored up-looking with the forward sweep fused; up to four workers share the rows by stretches of the matrix (lin-thin-crew) | A group's own entries adjacent, 8 values each; indices on a tape | above; a row's level counts L **and** U; shared where the longest way is 4,000 operations shorter |
| Thick, one matrix | Tiles: up to 8 target columns, 16 rows by 8 columns in registers, a source value read once for all | Supernode rows contiguous, planes 64-byte aligned | `tile.pays`; block size from the machine, since AVX2's 16 registers lose with this block |
| Batch, one pattern | Column walk, one matrix a lane, lanes innermost | `entry * lanes + lane` | two lanes and more |
| AC and any G + sC | Fill, factor, solve in one loop, 8 frequencies a vector, split complex, growth folded | per segment of 64 frequencies on one worker | one pivot order valid at all points |

**Rules that bind**

- Values pass through a work buffer; never write the new matrix into the zeroed L+U pattern and eliminate there (US 9,170,836, [PLAN](sources/lead/PLAN.md#binding-rules)).
- Every entry takes its subtractions in step order, each product rounded before the subtraction: any schedule that keeps that order has the same bits ([ESpice 10 §4](sources/espice/10-device-lu-chain.md#4-the-bitwise-rule)).
- A reused pivot must pass `pivrel`; a failure resumes a pruned Gilbert-Peierls factor at the failing step (SO3).
- An iteration that fails the lane factor's pivot test takes the general factor.
- Test every solver change on 100 shuffled numberings with real matrices, by residual.

## What we measured

| What | Number | Basis | Source |
|---|---|---|---|
| Thin factor plus solve, 1,094 unknowns: KLU | 29.3 to 30.1 us | measured, ngspice's library | [r5 check §2](sources/r5/check/REPORT.md#2-solver-s1-and-s6) |
| the same, lanes, prototype with buffer | 6.04 us | prototype | [r5 check §2](sources/r5/check/REPORT.md#2-solver-s1-and-s6) |
| the same, lanes, in the core | 9.57 us from 26.23; line 10 us | measured in core, branch `factor` | DECISIONS SO5, BENCH 25.2 on that branch |
| At 10,994 unknowns, lanes against KLU | 87 to 88 us, 317 us | prototype | [r5 solver S1](sources/r5/solver/REPORT.md#s1-thin-factor-by-isomorphic-lanes-lanesh-thinc) |
| Mesh, 3,940 unknowns, replay in tiles; KLU | 1.3 to 1.4 ms; 4.6 to 4.7 ms | measured in core; ngspice's library | [r5 audit-linear §3](sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost), [r5 check §5](sources/r5/check/REPORT.md#5-solver-s4-and-s5-on-the-mesh) |
| Tile kernel against the no-FMA peak; whole factor | 99%; 15 to 21% | modelled by llvm-mca; measured | [r5 audit-linear §2](sources/r5/audit-linear/REPORT.md#2-verdicts) |
| Fresh pivoted factor of that mesh | 41.2 to 16.8 ms | measured in core, branch | BENCH 25.1 on branch `factor` |
| AC, 104 unknowns | 0.83 us a frequency, 8x KLU | prototype | [r5 solver S3](sources/r5/solver/REPORT.md#s3-ac-acc) |
| 64 lanes innermost against groups of 8 | 2.5x to 5.9x past L2 | measured, variant | [r5 audit-linear §3](sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost) |
| One factor for 64 right-hand sides against 64 copies | 7 to 15x | measured in core | [BENCH §15.2](../BENCH.md#152-the-solve-forms-on-this-cpu) |
| Shuffled node numbers, mesh, before SO1 | KLU 4.9 to 94-280 ms; core 0.7 to 32-39 s | measured | [r5 check §1](sources/r5/check/REPORT.md#1-corrections-by-what-they-cost-the-plan) |
| Thin factor and step in the core, one worker over two and over four | 1.68 to 1.97x, 2.47 to 3.27x; over sixteen, across L3 groups, 0.76 to 1.09x | measured, Ryzen 9 3950X | [DECISIONS SO9](../DECISIONS.md#the-linear-solver-plan-step-4) |
| Thin factor over 16 cores | 4.62 to 4.89x | measured, real cores | [r5 modal-batch](sources/r5/modal-batch/REPORT.md#kill-lines) |
| Pipelined fronts over 16 cores, 320/128 | 2.54 to 4.13x | measured, real cores | [r5 modal-batch](sources/r5/modal-batch/REPORT.md#kill-lines) |
| Share of `tran_post_200`'s run in factor; solve | 5.3%; 3.6% | measured in core before evaluation got faster | [r5 audit-linear §1](sources/r5/audit-linear/REPORT.md#1-heavy-functions-and-their-shares) |

The last row is why the solver looked unimportant. Divide evaluation by ten and the same 9% becomes the largest single term, which is what the lane factor answers.

## Batches of one pattern

What is known, all measured one case at a time:

- The layout is right (lanes of an entry adjacent; the other order is 8 to 10x slower on a card, [brief §2.6](sources/lead/circuit-core-build-prompt.md#26-gpu-claims-what-was-measured-on-cards-and-what-is-still-a-model)) and the loop is not yet: walk once with 64 lanes innermost (`examples/batch_one_pattern.zig`: 3.8x here).
- Per matrix, 64 lanes on minimum degree cost about 79 us a factor and 34 us a solve at 10,994 unknowns ([r5 audit-linear §3](sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost)); the one-matrix lane factor costs 88 us for both. Both are bound by memory, not arithmetic, so blocking by steps and not storing what is never read again are the next levers (argued).
- Every lane needs its own factor only if it needs an *exact* one. Ways to share, none tested on real structure in a batch: the mesh block (B2), the wire block (`r5-S9`), one neighbour's factor as preconditioner (`lin-stale-krylov`, `lin-shared-factor`), or a factor that does not depend on the devices at all (Y5c).
- Across cores a batch is free of hand-offs, so every discard of the form "one factor does not scale" is moot there.

## Closed, and why

- Partial refactor, bitwise: 99 to 100% of the pairs redone. Counted before replay existed; recount ([06c](verdicts/06c-linear-solver-reuse-solve-sweeps.md)).
- Chord Newton and last step's factor: 16 to 160 tolerances off Newton's step.
- Low-rank updates: rank 355 where 10 would pay.
- Multifrontal kernel: no faster than the tiles that already existed.
- Threads inside one small factor or solve: under their lines on real cores. Not so from some 5,000 unknowns on, on cores of one L3 (lin-thin-crew).
- Subtree parallelism on thin circuits: the tree is a path.
- Software prefetch: 0.57 to 1.10x; layout was the cure each time.
- Block triangular form: one component holds everything, while supplies are unknowns.
- Dense LU for tiny circuits: 2 to 4 times slower.
- Single-precision host factor with refinement: lost 2 to 32%.
- Inverted blocks on a host: one core does not care about levels.
- Card scheduling tricks for one factor: the chain is latency, and a datacenter card's step is no shorter.

## Open

1. **Threads and FMA for wide fronts.** Closed on fronts of 125 to 320; extracted designs have 615 to 3,521 ([06a, ES-N1 and ES-N2](verdicts/06a-linear-solver-factor.md)).
2. **More than two orderings.** The published solver tries ten and we never judged it.
3. **Confirming on the held factor.** Its evaluation half is worth nothing now; its factor half is worth up to half the run on thick circuits. Owner's decision.
4. **The reused-pivot test** (SO4): the owner's decision is still open.
5. **Linear circuits still may take a second iteration a step**: nobody counted it in our core (ES-C3).
6. **The symbolic step of large designs**: 17 to 26 s before pruning, in a [log](ordering-counts-linear.tsv) that no document cites.
7. **Relaxed supernodes** were built, measured and dropped without a recorded number.
8. **Contradiction.** Round 5's admission for thin lanes says 80% of rows in lanes; the check showed that refuses three of the cases it was meant for; the branch uses pairs a row instead. The branch wins.
9. **Contradiction.** DECISIONS TK8 says N2's trial solve is not built. The code has it (`run/admission.zig`) and cites decisions OR3 and OR4 that are in no document.
10. **Circuits the held factor refuses.** A voltage by a current (`H`), one of which refuses it for the whole circuit; the report names it. A netlist's coupled coils were made of it until they took an ammeter instead (NL24): two of them beside ten thousand transistors cost 0.8 s where they had cost 3.0. Internal nodes, coils and sources between nodes did so until HF12 and HF13, the other controlled sources until HF17. A chip behind a coil still loses its start ([coil-start](verdicts/06c-linear-solver-reuse-solve-sweeps.md)).
11. **Weak evidence.** Lane factor on irregular thin wires: no such design was available. Everything on Zen 4 and AVX2.

## Where it lives in the code

| Part | Module | State |
|---|---|---|
| Matching, ordering, symbolic step | `src/solver/linear/sparse_lu/transversal.zig`, `minimum_degree.zig`, `numbering.zig`, `symbolic.zig` | built |
| Pivoted factor, pruning, resume | `pivot.zig`, `resume.zig` | built |
| Replay, runs, tiles | `replay.zig`, `front.zig`, `tile.zig` | built |
| Thin factor in lanes, on one worker or several | `lanes.zig`, `independent_sets.zig`, `lane_order.zig`, `lane_crew.zig` | built |
| Packed divide, 64-byte planes, 64 lanes a vector | same files, `exec/run.zig` `Width` | PLAN step 4, missing |
| Fused AC kernel; one segment driver for noise, S-parameters, sensitivity | `analysis/ac.zig` has segments of 64 | fused kernel and siblings: PLAN step 4, missing |
| Solve forms | `solve_forms.zig` | pinned only |
| Factor cache | `cache.zig` | built |
| Harmonic balance tables, shooting lanes, dense kernels | `periodic/`, `steady/`, `dense_*.zig` | PLAN step 4, missing |
| Batched factor on a card | `lu_replay` entry in `replay.zig` | runtime refuses to place it; PLAN step 5 |

Examples: `thin_factor_lanes.py`, `supernode_tile.c`, `pivoted_factor_pruning.py`, `diagonal_first_matching.py`, `ac_lanes.c`, `batch_one_pattern.zig` in [examples](examples/).

## References

"Read" means a source report opened it.

- Chen, CKTSO, arXiv [2411.14082](https://arxiv.org/abs/2411.14082): row-wise factor, bulk then pipeline, ten orderings, 4.86x at 16 threads. Read.
- Chen, HYLU, arXiv [2509.07690](https://arxiv.org/abs/2509.07690): kernels by symbolic counts. Read.
- Booth and others, Basker, arXiv [1601.05725](https://arxiv.org/abs/1601.05725): dissection plus block form, flags against barriers, 5.91x KLU at 16 cores. Read.
- Parallel AMD, arXiv [2504.17097](https://arxiv.org/abs/2504.17097): multiple elimination. Read.
- Ost, Schulz, Strash, arXiv [2004.11315](https://arxiv.org/abs/2004.11315): data reduction before ordering. Cited, reading not stated.
- Demmel and others, SIAM J. Matrix Anal. Appl. 20(3), 1999: the supernode-panel update. Cited through code.
- Eisenstat and Liu: symmetric pruning. Cited.
- Alvarado and Schreiber, [10.1137/0914027](https://doi.org/10.1137/0914027): partitioned inverse. Abstract.
- Li and Shi, DATE 2005: stale factor as preconditioner, 3.05 to 7.61x over SPICE3. Read.
- Benk, Denk, Waldherr, [10.1186/s13362-017-0042-z](https://doi.org/10.1186/s13362-017-0042-z): bordered blocks with bypass. Abstract.
- Yamazaki and others, ICPP 2020, [OSTI 1804644](https://www.osti.gov/servlets/purl/1804644): inverted blocks and partitioned inverse on cards. Read.
- Card solvers GLU3.0, SFLU, cuDSS, STRUMPACK, PanguLU, SSIDS: annotated list in [ESpice 10 §9](sources/espice/10-device-lu-chain.md#9-references).
- US 9,170,836 (claims read by round 5); US 9,449,129 (text not fetched). See [14](14-references-and-patents.md).
