# Round 3, lane `formulations`: (a) is charge/flux MNA the right formulation, (b) can the post-layout dependency chain be shortened

Workspace: `/home/claude/work/r3/formulations/`. Every number below is a count (unknowns, non-zeros, multiply-adds, dependent steps, iterations) from a script in this directory, unless it carries another label. No wall time, no GPU, no extracted netlist, no production compact model. Sizes are the round-1 synthetic family at 40x40 (11,201 unknowns) and 70x70 (34,301), plus a 2,000-stage chain of the shared example.

## 1. Verdicts

**(a) Formulations.** Nothing replaces charge/flux MNA as the core's technique on H0, H1 or H2.

- Re-writing the same linear equations (nodal, MNA, tableau, loop) changes size, fill and conditioning but not Newton: the iterates are identical (measured, difference 1e-10 or less).
- Sparse tableau costs 4.7 to 6.0x the factor work of nodal under the three orderings available, and is 800x worse conditioned after equilibration.
- Fundamental-loop analysis of the rail mesh costs 3.4x and is 180 to 290x worse conditioned.
- One-level tearing (bordered block diagonal) costs 17 to 1,128x nested dissection. A Schur complement onto device ports costs 1.15x.
- MONA's index claims are confirmed numerically (2 to 1 on the CV-loop variant, 1 to 0 on the base circuit). It gives the same voltages to 1e-15 and no speed, and needs a charge-controlled capacitor law the device contract does not have.
- One block-level choice is worth a hook: **nodal-companion form inside an inductive mesh block (F4)**. It keeps B1's mesh block positive definite when package or wire inductance is present, which round 2 listed as a B1 break.

**(b) Depth.** The chain can be shortened 3 to 5x, and the way to do it is not the one the brief expected.

- Every product-shaped replacement of a triangular solve (Jacobi sweeps, FSAI, ISAI, a multigrid cycle with Jacobi or Chebyshev smoothing, a polynomial) raised the outer iteration count from 4 to between 10 and 98. None beat an exact factor on total depth when only one block was replaced.
- The winner is the exact factor re-expressed for depth: **inverted supernodes (F1)**. The solve depth falls from 582 / 1,034 column levels to 70 / 94 product steps at 20 to 24% more stored entries, with no extra iterations.
- The factor's pivot chain (291 / 517) falls to about 170 / 220 steps if each front's pivot block is inverted by a **warm-started Newton-Schulz iteration (F2)**: 2 to 4 iterations from the previous Newton iterate's inverse, at 4 to 5x the arithmetic. H2 only.
- Replacing both B1 blocks by one-product operators (**F3**) gives a depth that does not grow with size (290 and 275 steps at 1e-10; 185 and 170 at 1e-6) but costs 13x B1's arithmetic and 33 to 57 Krylov vectors. On a bytes-aware model it ties B1 + F1 on H2, so it is a hook, not a winner.

Consequence for the win table: F1 belongs under whatever runs on the card. With it, round 2's "equal depth, no clear winner" on H2 still stands, at a chain 3 to 5 times shorter: B1 + F1 needs 258 / 313 steps at an inner tolerance of 1e-6 (460 / 547 at 1e-10), direct + F1 + F2 needs 238 / 310, direct + F1 alone 361 / 611. B1 keeps H0 and H1 on arithmetic.

## 2. Part (a): formulations, measured

### 2.1 Same circuit, four formulations (`f1_forms.py`)

The synthetic family was rebuilt as an element list; nodal assembly from it reproduces `rails.build` to 1.4e-14 with the same 54,395 non-zeros. "RLC" adds 0.1 nH per pad and 1 pH per wire segment (6,450 inductive branches). Matrix: `G + alpha C`, one linearisation point. Best of COLAMD with partial pivoting, minimum degree, METIS nested dissection. All measured here.

| Circuit, form | Unknowns | nnz | nnz(L+U) | Factor multiply-adds | Pivot-chain depth | cond_1 after equilibration | Solve error |
|---|---|---|---|---|---|---|---|
| rails 40x40, nodal = MNA (no L, no sources) | 11,201 | 54,395 | 411,196 | 1.22e7 | 291 | 3.6e3 | 9e-15 |
| rails 40x40, tableau | 83,299 | 233,039 | 1,466,267 | 5.76e7 (4.7x) | 742 | 2.9e6 | 8e-9 |
| rails-RLC, nodal with companions | 11,201 | 54,395 | 411,196 | 1.22e7 | 291 | 9.6e3 | 2e-14 |
| rails-RLC, MNA | 17,655 | 73,849 | 464,186 | 1.46e7 (1.20x) | 430 | 2.8e4 | 2e-13 |
| rails-RLC, tableau | 83,305 | 233,147 | 1,587,984 | 7.27e7 (6.0x) | 1,249 | 8.6e6 | 7e-11 |
| 2,000 shared-example stages, nodal | 8,000 | 27,997 | 40,997 | 1.80e4 | 3,001 | 7.7e3 | 3e-14 |
| same, MNA | 10,004 | 34,005 | 53,008 | 2.60e4 | 3,003 | 8.2e3 | 3e-14 |
| same, tableau | 48,006 | 122,008 | 234,006 | 1.04e5 | 12,003 | 2.3e5 | 6e-13 |
| one rail mesh, nodal | 1,600 | 7,840 | 39,942 | 4.21e5 | 154 | 6.5e2 | 1e-15 |
| one rail mesh, fundamental loops (star tree) | 3,145 | 21,573 | 112,164 | 1.42e6 (3.4x) | 151 | 1.9e5 | 4e-13 |

Readings.

- The collection's statement that a good solver collapses the tableau to MNA holds only for a pivot order that takes the trivial rows first (argued: that order is nodal analysis by construction). Under three general orderings it did not happen: 3.6x the fill, 4.7x the work, 2.5x the depth.
- MNA against nodal-with-companions on an RLC extraction: 58% more unknowns, 20% more work, 48% longer chain. Nested dissection did worse on the MNA form (1.53e7, depth 485) than minimum degree.
- The chain circuit shows that depth is an ordering property, not a formulation property: minimum degree gives depth 3,001, nested dissection gives **41** at 2.8x the work (5.0e4). This extends B7 to chain-like pre-layout decks.
- At 20x20 the ratios are the same (tableau 5.5x, RLC MNA 1.18x).

### 2.2 What changes Newton (`f1b_mona.py`, part 3)

Plain Newton on the shared example, DC, no limiter, stop at 1e-9.

| Start | MNA | Extra unknown, same causality (tableau-like) | Junction written current-controlled, `v = VT ln(1 + iF/IS)` |
|---|---|---|---|
| from zero, u = 1.0 | 18 | 18 (iterates equal to 3.5e-10) | **10** |
| operating point to u = 1.1 | 4 | 4 | 3 |
| operating point to u = 2.0 (junction collapses) | 7 | 7 | **11** |
| operating point to u = 0.4 | 5 | 5 | 4 |

Adding unknowns changes nothing. Changing a junction's causality, which hybrid and tableau forms allow, saves 8 iterations from a cold start and loses 4 when the junction turns off. The collection reports 11 iterations with junction limiting, so the causality switch is the limiter in another form. No formulation win; A7 stays the hook.

### 2.3 MONA, tested numerically (`f1b_mona.py`, parts 1 and 2)

Index measured as the growth exponent of the fastest-growing entry of the linearised resolvent `(jwE + A)^-1` between 1e11 and 1e13 rad/s (exponent = index - 1).

| | MNA | MONA |
|---|---|---|
| Base circuit | index 1 (rank E 2 of 8) | **index 0** (E non-singular, cond 5.5e3, 9 unknowns) |
| CV-loop variant | **index 2**; `iVin` grows as w | **index 1**; `qVin` is flat in w (10 unknowns) |

Standard step, CV-loop variant, h = 2 us: with the trapezoid MNA's `iVin` is -1, +1, -1, +1 uA; MONA's `qVin` is -1 pC and flat. The current recovered from MONA by the same rule rings identically. `v_out` agrees between the two forms to 1.8e-15 V (trapezoid) and 8.9e-16 V (backward Euler). So MONA moves the index-2 variable out of the unknowns; it does not change the answer or the work.

Price: unknowns are nodes plus capacitors plus sources, about 28,100 against 11,201 on rails 40x40 (argued from the generator's element counts), and each capacitor must supply `v(q)`. VerA devices supply `q(v)`. **Verdict: no on all three classes.** TR-BDF2 (B5) already removes the ringing.

### 2.4 Tearing as a formulation (`f3_direct_depth.py tear`, 40x40)

| Choice | Result (measured here) |
|---|---|
| Bordered block diagonal, 16 / 64 / 256 blocks | border 678 / 1,450 / 2,743 nodes; work 17x / 167x / 1,128x nested dissection; pivot-chain depth 787 / 1,489 / 2,765 against 291 |
| Schur complement onto device ports (eliminate 4,800 linear-only wire nodes once) | 11,201 to 6,401 unknowns; per-iteration work **1.15x** the full factor; depth 309 |
| Border as an explicit dense inverse (depth 3 per solve) | 4 / 17 / 60 MB per apply; flat tearing trades depth for bytes as n^1.5 (argued) |

Nested dissection is recursive tearing and is already the incumbent's ordering. The rails are device-touched, so port reduction cannot remove the thick part. Branch tearing (diakoptics) has a border at least as large (argued). Tearing survives in two forms only: nested dissection, and B1's physical tear.

### 2.5 Verdict per formulation and hardware class

| Formulation | What it changes | H0 | H1 | H2 | Analyses lost (README matrix) |
|---|---|---|---|---|---|
| Nodal, companions for L | -37% unknowns, -17% work, SPD mesh on RLC decks; nothing on RC decks | Block-level yes (F4), global no | same | same | PAC, PNOISE, MPDE (X); noise, HB (E) |
| MNA, charge/flux MNA | The reference | Stays | Stays | Stays | none |
| Sparse tableau | 4.7 to 6x work, 800x conditioning, same Newton | No | No | No | HB, PAC, shooting become E |
| Loop / cutset / hybrid | 3.4x work on a mesh; causality switch equals a limiter | No | No | No | PAC, MPDE (X) |
| MONA | Index lower by one, confirmed; same answer; 2.5x unknowns | No | No | No | not in the matrix; needs `v(q)` |
| Acausal with index reduction | Compile-time tearing; not measured | No for speed (argued) | No | No | noise, HB, PAC (X) |
| State-space, K-method, DK | Port-space solve; the port Schur complement measured 1.15x | No | No | No | most small-signal analyses |
| Wave digital | No global matrix on tree topologies only | No (argued) | No | No | most |
| Port-Hamiltonian | Structure, not cost | No for speed (argued) | No | No | most |
| Complementarity | Event-free ideal switches; pivoting is sequential | No (argued; B5 covers events) | No | No | most |
| LIM / TLM (explicit) | Depth 2 per step, but the rail mesh's stiffness ratio at h = 10 ps is about 3.5e4 (argued from generator constants: 70 S, 20 fF) | No | No | No: about 17,000 steps per implicit step against a few hundred dependent steps | most |

## 3. Part (b): depth

### 3.1 Units and the bound

One dependent step is one level of a level schedule, or one sparse or dense matrix-vector product. Per outer FGMRES iteration: preconditioner depth, plus 1 for the `A_GL` product (0 if the two blocks run in parallel), plus 1 for the `A` product, plus 3 for batched dots, update and norm.

Lower bounds (stated, argued):

1. Any elimination that respects a separator tree of height `h` needs `h` steps to factor and `h` per triangle to solve: **3h**. With the trees measured here (bottom subtrees of 32 columns or fewer as one block) `h` = 18 and 24, so 54 and 72 steps. An ideally balanced tree has `h` of about `log2(n/32)`, giving 26 to 30.
2. An iterative method needs at least 2 steps per iteration (one preconditioner product, one `A` product).
3. Depth is not the only term. A step that touches `B` bytes costs at least `B` over the memory rate, so the dense inverse (depth 1; 1 GB at 11k unknowns, 9.4 GB at 34k) is depth-optimal and useless.

### 3.2 Replacing the triangular solves inside B1 (`f2_depth.py`)

Outer iterations to 1e-6 / 1e-10; total dependent steps per Newton iteration at 1e-10; work in units of nnz(A). Measured here. "Exact" rows cost 2 / 4 iterations.

| Variant | Iterations 40x40 | Iterations 70x70 | Depth per Newton, 40x40 / 70x70 | Work, 40x40 / 70x70 |
|---|---|---|---|---|
| **B1 as specified** (exact factors, level-scheduled) | 2 / 4 | 2 / 4 | **1,420 / 2,307** | 16.9 / 19.2 |
| B1, inverted supernodes | 2 / 4 | 2 / 4 | 700 / 787 | 16.9 / 19.2 |
| **B1, inverted supernodes, dense bottom blocks of 32 (F1)** | 2 / 4 | 2 / 4 | **460 / 547** | 25.2 / 27.3 |
| Cells: 2, 4, 8 Jacobi sweeps per triangular solve | diverges | diverges | — | — |
| Cells: ISAI of L and U | diverges | diverges | — | — |
| Cells: ISAI of L and U, one correction | 31 / 42 | 37 / 58 | 2,378 / 3,991 | 627 / 998 |
| Cells: direct ISAI on the pattern of A, A^2, A^3 | 54/82, 41/62, 45/64 | 56/83, 44/66, 45/66 | 2,992 to 3,942 / 3,976 to 4,986 | 261 to 472 |
| Cells: per-cell 5x5 explicit inverses, 1 / 2 / 5 sweeps | 15/23, 8/12, 5/8 | 15/23, 8/12, 5/8 | 1,109, 605, 453 / 1,385, 749, 549 | 59 to 92 |
| Cells: point Jacobi, 2 / 4 / 8 sweeps | 41/65, 35/55, 28/44 | 41/67, 34/56, 28/45 | 2,728 to 3,250 / 3,330 to 4,154 | 233 to 310 |
| Rails: 4 / 16 Jacobi sweeps per triangular solve | 26/40, 2/4 | not recorded | 2,736, 420 | 348, 115 |
| Rails: FSAI on the pattern of P, P^2, P^4 | 59/98, 42/69, 26/43 | —, 38/64, 23/40 | 6,034, 4,265, 2,679 / —, 4,239, 2,679 | 182 to 243 |
| Rails: ISAI, radius 2 / 4 / 6 / 8 (13 / 39 / 78 / 130 entries per row) | 47/77, 28/46, 20/33, 16/26 | 42/72, 26/43, 19/31, 14/24 | 4,676 to 1,616 / 4,687 to 1,615 | 202 to 248 |
| Rails: radius-4 ISAI stored and applied in f32 | 28 / 46 | 26 / 43 | same as f64 | same |
| Rails: 1 / 2 V(1,1) cycles, weighted Jacobi, dense coarse inverse (3 levels) | 9/15, 6/10 | 9/15, 6/11 | 1,106, 866 / 1,189, 1,014 | 38 to 46 |
| Rails: 1 / 2 V(1,1) cycles, Chebyshev degree 2 | 10/16, 7/11 | 10/16, 7/11 | 1,240, 1,035 / 1,327, 1,102 | 42 to 49 |
| **Both blocks one product: 5x5 inverses and radius-4 ISAI, blocks in parallel (F3)** | 36 / 57 | 33 / 54 | **290 / 275** | 230 / 222 |
| Both: 5x5 inverses and radius-6 ISAI | 26 / 42 | 24 / 39 | 299 / 278 | 264 / 254 |
| Both: 5x5 inverses, 2 sweeps, and one V-cycle | 12 / 20 | 12 / 20 | 385 / 385 | 78 / 78 |
| Both: ISAI(A^2) on the cells and radius-4 ISAI | 58 / 89 | 62 / 94 | 639 / 674 | 415 / 440 |

Readings.

- The cell block's triangular factors are non-normal; Jacobi sweeps on them overflow. Anzt, Chow and Dongarra state this risk for triangular Jacobi; ISAI's authors put dense columns "common in circuit simulation" out of scope. Both published limits bite here.
- The rail mesh is not local enough for a sparse approximate inverse: at 130 entries per row the count is still 24 to 26. A multigrid cycle with a parallel smoother is the best product-shaped mesh solve (15 iterations) and still loses to the exact factor on depth.
- Replacing one block never pays, because the other block's exact solve sets the depth per iteration. Replacing both does: 5 steps per iteration.
- f32 storage of the mesh operator costs no iterations, as round 2 found for the f32 factor.

### 3.3 The direct path (`f3_direct_depth.py`)

Full matrix under nested dissection, measured here.

| | 40x40 | 70x70 |
|---|---|---|
| Pivot-chain critical path | 291 | 517 |
| Level-schedule depth of the two solves | 582 | 1,034 |
| Supernodal height; solve depth with inverted diagonal blocks | 27; 106 | 33; 130 |
| Same, bottom subtrees of 32 columns as dense blocks | 18; **70** (+24% entries) | 24; **94** (+20% entries) |
| Same, bottom subtrees of 64 | 17; 66 (+53%) | 20; 78 (+44%) |
| Widest front; sum of k^3 over supernodes | 150; 0.34 F | 253; 0.28 F |

Scaling on grids (measured here): in 2D the pivot chain grows as n^0.50 and the supernodal height by 1.2 per doubling of n (20, 21, 25 at 1k, 4k, 16k nodes). In 3D the pivot chain grows as n^0.73 and the height by 6.7 per doubling (18, 23, 38 at 1k, 2.7k, 8k), so fundamental supernodes do not give a logarithmic height in 3D here; relaxed supernodes were not tried. Sum of k^3 is 0.35 F in 2D and 0.74 to 0.83 F in 3D.

Newton-Schulz on the root front (k = 150 and 253, cond_2 = 7.4e4 and 7.6e4), iterations to a residual of 1e-3 / 1e-12:

| Start | 40x40 | 70x70 |
|---|---|---|
| Cold, scaled transpose | 35 / 38 | 36 / 38 |
| Cold, inverse diagonal | 6 / 8 | 6 / 9 |
| Warm: all device conductances x 1.001, x 1.01, x 1.1, x 2 | 0/2, 1/3, 2/4, 4/6 | 0/2, 1/3, 2/4, 4/6 |
| Warm: 5% and 15% of cells change region | 3/5, 3/5 | 3/6, 3/6 |
| Warm: every cell redrawn | 5 / 8 | 5 / 8 |
| Warm: step size x 2, x 10 | 3/6, 5/8 | 3/5, 5/7 |

Each iteration is two dense products. A front then costs at most `2 its + 2` steps instead of `k`. With 3 iterations: factor depth at most 32 + 17 x 8 = 168 and 32 + 23 x 8 = 216, against 291 and 517. Extra arithmetic `(4 its - 2/3) sum k^3` = 3.8 F and 3.2 F, so 4.8x and 4.2x the plain factor; about 10x on 3D-like meshes. The test inverted only the root front, with exact children; an end-to-end inverse multifrontal was not built.

### 3.4 The depth-first stack for H2

Dependent steps per Newton iteration (measured counts; the last column is argued). Iterative rows are given at an inner tolerance of 1e-6 / 1e-10; a direct solve has no such choice.

| Stack | 40x40 | 70x70 | Arithmetic against nested-dissection direct | Against the 3h bound (54 / 72) |
|---|---|---|---|---|
| Nested-dissection direct, level-scheduled (round 2's H2 pick) | 873 | 1,551 | 1 | 16x / 22x |
| B1 as specified | 738 / 1,420 | 1,193 / 2,307 | 1/14, 1/24 at 1e-10 | 14x to 32x |
| B1 + F1 | 258 / 460 | 313 / 547 | 1/9, 1/17 at 1e-10 | 4.8x to 8.5x |
| F3, all-product B1 | 185 / 290 | 170 / 275 | 1.0, 0.5 at 1e-10 | (iterative: 33 to 57 iterations at 5 steps) |
| Direct + F1 | 361 | 611 | 1 | 6.7x / 8.5x |
| **Direct + F1 + F2** | **238** | **310** | 4.8, 4.2 | **4.4x / 4.3x** |

Round 2's open problem therefore has an answer. F1 alone shortens B1's chain 3.1x and 4.2x at equal tolerance, and the direct path's 2.4x and 2.5x. The shortest exact stack, direct + F1 + F2, is 3.7x and 5.0x below the level-scheduled direct solve and 4.3x above the tree bound, most of that gap being the eight steps per level of F2. B1 + F1 at 1e-6 is level with it. So the two H2 entries still tie; both are now several times shorter.

Time model for H2 at 70x70 (argued; constants: 0.85 us per chain step, ESpice-measured on an RTX 4060 inside one persistent kernel and assumed equal on H2; 2.8 us per column level in today's kernel, ESpice-measured; 2.0 TB/s memory and 4.86e12 multiply-adds per second for an A100, ESpice-model).

| Stack | Steps | Step time at 0.85 to 2.8 us | Other |
|---|---|---|---|
| Direct, level-scheduled | 1,551 | 1.3 to 4.3 ms | |
| Direct + F1 + F2 | 310 | 0.26 to 0.87 ms | 0.05 ms of extra arithmetic |
| B1 + F1 at 1e-6 / 1e-10 | 313 / 547 | 0.27 to 0.88 / 0.46 to 1.5 ms | |
| F3 at 1e-6 / 1e-10 | 170 / 275 | 0.14 to 0.48 / 0.23 to 0.77 ms | 0.15 to 0.6 ms of bytes: A, both operators and 33 to 54 basis vectors are 9 to 22 MB per iteration |

The three shortened stacks are within the model's error of each other and 3 to 5 times below the level-scheduled direct solve. **Confidence: medium for F1, low to medium for F2.**

## 4. Candidates

### F1. Inverted-supernode solves (selective inversion) with dense bottom blocks

- **Idea.** After the factor, invert each supernode's dense diagonal block (`L_ss^-1`, `U_ss^-1`; same storage). A triangular solve becomes, per level of the supernodal graph, one product with the inverted blocks and one update product. Bottom subtrees of at most 32 columns become one dense inverted block each.
- **Wins.** H2 and H1: solve depth 582 to 70 and 1,034 to 94 (8.3x, 11x); inside B1, 1,420 to 460 and 2,307 to 547. The solve arithmetic is unchanged, so FP64-poor cards pay nothing. ESpice's A100 model names the solve tail as the largest LU term (48 to 73% of LU time). H0: no single-thread gain; wider levels may help threads (not measured).
- **Breaks.** 3D-like meshes, where the supernodal height grew 6.7 per doubling of n. Thin blocks, where dense bottom blocks cost +130% entries (use them on the mesh and the full matrix, not the cell block).
- **Class.** Rounding.
- **ESpice verdict.** `10-device-lu-chain.md` sections 3.3 and 4 list partitioned inverses under "cannot keep bitwise"; excluded by the bitwise rule, never measured. Reopen condition: an oracle that admits the rounding class. Met by decision 6.2.
- **Needs.** The supernode table and level sets from the symbolic phase; a solve kernel that is a level loop of dense block products; inversion of diagonal blocks as part of the numeric factor.
- **Prior art.** Selective inversion (Raghavan, not read); Wicky, Solomonik and Hoefler (abstract read); SuperLU_DIST's 3D triangular solve precomputes the inverted diagonal blocks and reports up to 4.6 to 6.5x over the CPU on A100s with one right-hand side (published, read). Not new; new to this project.
- **Kill experiment.** On an A100, the solve of `logic_bsim4_10k` and `sram_bsim4_10k` with today's panel sweep against a level loop of inverted-block products. Dead if under 2x.
- **Evidence.** Measured here (counts); published (GPU speed).

### F2. Warm-started Newton-Schulz fronts (inverse multifrontal)

- **Idea.** In a multifrontal factor, do not eliminate a front's `k x k` pivot block; compute its inverse by `X <- X (2I - S X)`, started from the inverse stored at the previous Newton iteration. Schur updates then use products with `X`. The stored inverses are exactly what F1 needs.
- **Wins.** H2 only: factor depth 291 to at most 168, 517 to at most 216, on GEMM-shaped work (the shape B3's dense-front kernel serves). Loses on H1 (2.4e8 extra FP64 multiply-adds at ESpice's 50 ps each is 12 ms against 0.26 ms of chain saved) and on H0.
- **Breaks.** A front whose inverse moved too far: convergence needs the spectral radius of `I - S X0` under 1. It converged in all 18 cases tried, including norms of 2.9 and 4.6, but that is not guaranteed. 3D meshes (10x arithmetic). First factor of a topology (cold start: 6 to 9 iterations from the inverse diagonal here, 35 or more from the safe start).
- **Class.** Tolerance (inverse to 1e-12, one refinement pass), or preconditioner role.
- **ESpice verdict.** None found in `07-prior-work.md` or `10-device-lu-chain.md`.
- **Needs.** A multifrontal factor with a front store that persists across Newton iterations; a residual check per front with fallback to pivoting; the dense-front kernel.
- **Prior art.** Pan and Reif: nested dissection with iterative inversion of the dense separator blocks (Ben-Israel's method) for polylogarithmic parallel time, for symmetric positive definite, well-conditioned matrices (read). The warm start across Newton iterations is not in it; novelty unverified.
- **Kill experiment.** End-to-end inverse multifrontal on the synthetic family over a real Newton sequence: dead if any front on the root path needs more than k/2 steps, or more than one refinement pass is needed. Then one GPU number: refactor wall time of the ten widest fronts, Newton-Schulz against pivoting, on an A100 or H100.
- **Evidence.** Measured here (root front only); the time claim is argued.

### F3. All-product B1: per-block explicit inverses for the cells, a local approximate inverse for the mesh

- **Idea.** Cell block: batched dense inverse of each cell's 5x5 block (refactor depth 5, not 56 to 79). Mesh: a radius-4 local inverse built once per topology, f32. Blocks applied in parallel. Flexible GMRES on the exact matrix as in B1.
- **Wins.** Depth 290 and 275, flat in n; no sparse factor in the Newton loop; the most lane-friendly form (one mesh operator shared by all lanes, as B2). Loses on H0 and H1: 222 to 230 nnz(A) of arithmetic against B1's 17 to 19.
- **Breaks.** 54 to 57 Krylov vectors; bytes; cells that are not small diagonal blocks.
- **Class.** Tolerance. **ESpice verdict.** Jacobi and Neumann solves are listed as "a different class"; stale-LU GMRES lost on 12 of 13 decks on the host.
- **Prior art.** Block-Jacobi and ISAI preconditioning (Anzt et al., read). **Kill experiment.** The time model above already has it tied with B1 + F1; it earns a registration only if a batched run of 8 or more lanes on an A100 beats B1 + F1 per lane. **Evidence.** Measured here.
- **Verdict.** Hook only.

### F4. Nodal-companion (reluctance) form inside the mesh block

- **Idea.** Inside a torn linear mesh, write each R+L branch as the conductance `1/(R + alpha L)` (with mutuals, the inverse inductance matrix) and keep the branch current as device state, not as an unknown.
- **Measured (`f4_kform.py`, 40x40).** With 0.1 nH and 1 nH per pad the mesh block stays positive definite (smallest eigenvalue 4.8e-3 and 4.1e-3, cond 8.4e3 and 9.8e3); the MNA form of the same block has 52 negative eigenvalues. B1 takes 5 outer iterations in both forms. A mesh factor built at another step size costs 7 to 8 iterations at 2x, 8 to 10 at 4x, 10 to 15 at 10x, 22 to 36 at 100x (without inductance: 5, 5 to 6, 5 to 9, 5 to 21).
- **Wins.** All classes: Cholesky, multigrid and f32 without pivoting stay valid; 37% fewer unknowns on the RLC variant.
- **Breaks.** Ideal inductors at DC; "once per topology" becomes once per factor of about 4 in step size.
- **Class.** Rounding. **ESpice verdict.** None found.
- **Needs.** A technique-level option per block; branch current as committed device state; B1's factor ladder (ratio 4).
- **Prior art.** INDUCTWISE: nodal analysis on the reluctance matrix, `G + (2/h)C + (h/2)K` symmetric positive definite, Cholesky, 61 to 250x over SPICE3 by its authors' measurement (read).
- **Kill experiment.** A real package model with mutual inductance: dead if the inverse inductance matrix is not sparse enough to keep nnz within 2x of the MNA form.
- **Evidence.** Measured here.

### Killed here

Jacobi sweeps on the cell factors (diverge); ISAI of the cell factors (diverges without correction); FSAI and local inverses for the mesh alone (24 to 98 iterations); flat tearing with an explicit border inverse (17 to 1,128x arithmetic, or n^1.5 bytes); port reduction (1.15x); block cyclic reduction and partitioned inverses as separate candidates (on these graphs they are nested dissection plus F1; argued); asynchronous iteration (removes barriers, not sweeps; argued, not run).

## 5. Limits

Counts, not time. One synthetic family with linearised cells and a pad-pinned, conductance-dominated mesh; cells are exact 5x5 diagonal blocks, which flatters F3. SuperLU stands in for KLU and METIS for a production ordering. Supernodes are fundamental ones only. F2 was tested on the root front with exact children. The 70x70 run did not record the Jacobi-sweep and FSAI(P) rows for the rails. No GPU: every time figure is a model with constants measured on an RTX 4060 or modelled for an A100.

## Experiments

All in `/home/claude/work/r3/formulations/`, run with `python3 -I <file> <args>`. `common.py` holds the shared helpers.

| Script | What it measures | Key numbers | Run time |
|---|---|---|---|
| `f1_forms.py 40 all` | Nodal, MNA, tableau and loop forms of the same circuits: size, fill, work, depth, condition | Tableau 4.7 to 6.0x work, 800x condition; RLC MNA 1.20x; loop 3.4x; chain depth 3,001 against 41 | 12.5 s (3 s at 20) |
| `f1b_mona.py` | Index of MNA and MONA by resolvent growth; the standard step; Newton counts by causality | Index 1 to 0 and 2 to 1; voltages equal to 1.8e-15; 18 against 10, 7 against 11 | 0.2 s |
| `f2_depth.py {40,70} {cells,rails,combo}` | Outer iterations, depth and work when B1's solves are replaced | Table in 3.2 | 6.2, 1.8, 1.5 s at 40; 7.9, 5.5, 4.4 s at 70 |
| `f3_direct_depth.py {40,70} nd` | Pivot chain, level depth and supernodal height under nested dissection | 291 / 582 / 70 and 517 / 1,034 / 94 | 1.1, 3.6 s |
| `f3_direct_depth.py {40,70} ns` | Newton-Schulz on the root front, cold and warm | 6 to 9 cold; 2 to 6 warm to 1e-12 | 1.3, 6.8 s |
| `f3_direct_depth.py 40 grids` | Depth against n on 2D and 3D grids | n^0.50 and +1.2 per doubling; n^0.73 and +6.7 | 1.3 s |
| `f3_direct_depth.py 40 tear` | Flat tearing and port reduction | 17 to 1,128x; 1.15x | 2.6 s |
| `f4_kform.py` | B1 on an inductive mesh, nodal-companion against MNA; sensitivity of the mesh factor to step size | SPD kept; 5 iterations; 7 to 10 within 4x of step size | 15.9 s |

## Sources

**Opened this session**

- Anzt, Chow, Dongarra, "Iterative sparse triangular solves for preconditioning", Euro-Par 2015: https://faculty.cc.gatech.edu/~echow/pubs/europar-2015.pdf (K40; one sweep 0.10 ms against 7.84 ms exact on one matrix; divergence risk for non-normal factors stated).
- Anzt, Huckle, Bräckle, Dongarra, "Incomplete sparse approximate inverses for parallel preconditioning", 2018: https://icl.utk.edu/files/publications/2018/icl-utk-1343-2018.pdf (K80; 218 of 316 matrices succeed; dense columns out of scope).
- Pan, Reif, "Fast and efficient parallel solution of sparse linear systems": https://scispace.com/pdf/fast-and-efficient-parallel-solution-of-sparse-linear-1n19cjy5ix.pdf (venue and year not on the copy read).
- Liu, Ding, Li et al., SuperLU_DIST 3D sparse triangular solve, SC23: https://CRD.lbl.gov/assets/Uploads/SC23_3DSpTRSV_final.pdf (author list not checked).
- "Mapping Sparse Triangular Solves to GPUs", arXiv 2508.04917: https://arxiv.org/html/2508.04917v1 (MI210; up to 11.9x over rocSPARSE).
- Wicky, Solomonik, Hoefler, arXiv 1612.01855 (abstract only): https://arxiv.org/abs/1612.01855v2
- Chen, Luk, Kim, Chen, INDUCTWISE, 2002: https://cecs.uci.edu/~papers/compendium94-03/papers/2002/iccad02/pdffiles/03d_2.pdf
- MONA, arXiv 2108.05143 (introduction read; index statements match the collection): https://arxiv.org/abs/2108.05143
- ESpice `development`: `docs/perf_research/10-device-lu-chain.md`, `07-prior-work.md`, `18-lever-verdicts.md` (keyword search).

**Seen, not read**

- Raghavan, "Efficient parallel sparse triangular solution using selective inversion" (page blocked).
- Devgan et al., the K element, UCSC-CRL-00-09; Alvarado and Schreiber, partitioned inverses (via ESpice's table).

**Not verified**

- That the warm start of F2, or F4 as a per-block choice inside B1, is new.
- Every H2 time figure.
