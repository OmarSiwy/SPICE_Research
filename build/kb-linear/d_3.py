section('06d-linear-solver-on-a-card.md', 'the factor and solve on a graphics card', """
Conventions as in [06a](06a-linear-solver-factor.md). Source: ESpice's study of its card factor ([[es10|0. Findings]]) and the cross-field lane. Card
constants, launch rules and round 4's card runs belong to [08-gpu.md](../08-gpu.md). The fact behind every entry: one sparse factor is a chain of
dependent steps at about 0.85 to 2 us each, not arithmetic, so a card needs *width*: many matrices of one pattern, or fronts turned into blocks.""")

I('ES-M4','Batched refactor: a lane is a value set (ESpice G9)','never tested','OPEN: re-judge','factor','price 11.3 to 12.3 ps a pair-lane on an A100 with a 24-byte stand-in; 1.78 ps at 8 bytes a pair (model)',
"""One index stream for the batch, W value sets with the lanes of an entry adjacent, one thread a lane.""",
"""One circuit has W = 1 and leaves the card at 0.4 to 2.8% of its arithmetic. With W lanes each chain step carries W times the work at the same time, until memory binds: about 9 to 13 lanes on the logic deck and 43 to 61 on the SRAM deck by cache rate. ESpice's own batched refactor showed no knee to 256 lanes and 130 ms at 4 lanes, but it is a per-lane replay with lanes in the outer axis, the layout measured 8 to 10 times worse. So the right form has only been run as a stand-in.""",
"""That a single transient has no lanes. Newton over a window of W steps, corners, samples and frequencies all supply them.""",
"""A bad layout was measured and the method nearly took the blame.""",
"""Next: our width-1 replay entry with 16 and 64 lanes adjacent on one card, on the mesh and an extracted pattern, against 16 cores running `lin-w64`. Kill under 2x.""",
"[[es10|M4. Batch axis]], [[es10|2. Roofline]], [[a3|(c) ]], [[brief|2.6 GPU claims]]", "`replay.zig` `lu_replay` (entry exists)")

I('ES-M1','Supernode chunk as the unit of the card\'s refactor (ESpice G2)','never tested','OPEN','factor','2.3 to 4.6 ms to 0.4 to 1.2 ms on an A100 (modelled)',
"""A thread block takes several columns of one supernode at once: external source runs without barriers, then an in-chunk sweep.""",
"""Source runs alone shorten the chain by 1.6x to 1.75x at most; levels must collapse too. ESpice wrote it, tested it on host threads bitwise, and it has never run on a card.""",
"""One matrix a call.""", """It has waited for a card run ("needs GPU-1") since November.""", """Order of work there: measure one chain step first (M0). In our core the tile plan is the same table.""", "[[es10|M1. Supernode chunk]], [[es18|GPU]]")

I('ES-M2','Card solve tail: loads before the waits, sweep by level','never tested','OPEN','solve','saves 2.0 to 3.2 ms an iteration on an A100 (modelled)',
"""Load the dense in-panel block before waiting on earlier panels; sweep a panel by its own dependency levels instead of 64 fixed steps.""",
"""The tail panels are predicted to be the largest card term, 48 to 73% of the LU, a pure chain of 3,072 row steps where the depth is 909. Exact, no new storage, never run.""", """One right-hand side.""", "", """X1 replaces it if the rounding class is allowed.""", "[[es10|M2. Solve tail]], [[es10|6. Ranked list]]")

I('ES-M3','Shorter steps in the per-column card kernel','never tested','OPEN','factor','about 1 ms of a 2.5 to 3.1 ms chain (assumed barrier costs)',
"""Publish a column before its growth test; issue the next loads before the barrier.""", """Twenty lines and exact. The barrier times it is priced on were never measured (M0).""", "", "", """M0: three small kernels.""", "[[es10|M3. Shorter steps]]")

I('ES-M6','An ordering that shortens the trunk (B7)','built','TAKEN','factor, solve','depth 0.29 to 0.79 of minimum degree\'s in columns (counted, real structure)',
"""Choose the elimination order for depth where a chain binds and for fill where arithmetic binds.""",
"""ESpice could not take it: a different order is not bitwise with its host, and its own dissection filled 116x. Our core orders per plan, METIS-like dissection exists, and the planner compares pairs on the host and depth when the factor is pinned to a card.""", "", """A rule of the old project, not a fact about the method.""", """Independent sets go further for thin circuits: 11 levels instead of 1,089.""", "[[es10|6. Ranked list]], [[r2|B7. Order for depth]], [[net|4. Orderings]]", "`plan/ordering.zig`, `place.zig`")

I('X1','Solve by levels of inverted pivot blocks (F1, G1)','never tested','OPEN','solve','25 to 126 levels at blocks of 64 columns and +20 to 46% entries (counted, six real designs); stand-in solves 2.2 to 8.8x faster (measured on cards)',
"""Invert each supernode's diagonal block once a factor. A sweep is then one dense product per block and level. Amalgamate chains of supernodes up to a width cap B to trade entries for levels.""",
"""Round 1 rejected it untested, on the argument that inverses of chains are dense. Counted, fundamental blocks need no fill and cut 1,103 to 6,852 column levels to 120 to 1,209; B = 64 leaves 25 to 126 and B = 256 leaves 15 to 36. Real fundamental supernodes are narrow (59 to 196) although fronts are wide, so amalgamation matters more than on the synthetic family. It does nothing for the refactor chain.""",
"""One right-hand side on a card, which still loses to one core by 2.2 to 8.9x.""",
"""An argument stood in for a measurement for two rounds.""",
"""Next: one solve of an extracted factor in three forms on one card. Kill under 3x over the column form. Its real customer is a batch of right-hand sides on one factor (`lin-shared-factor`).""",
"[[cf|X1. Inverted pivot blocks]], [[big|4.1 Inverted pivot blocks]], [[big|G1. Chain-amalgamated]], [[a3|(a) Post-layout depth]], [[brief|2.5 The state of the research]]", "`solve_forms.zig` (host bodies)")

I('X2','Refresh front inverses by products (Newton-Schulz, F2)','never tested','OPEN','factor','2 to 6 iterations when warm, 38 cold, at 6 dense LUs of arithmetic each (measured on one 150-wide front)',
"""Keep the inverse X of a pivot block from the last iterate and repeat X := X + X(I - S X) until the residual, which squares each time, passes a test.""",
"""The only idea found that attacks the refactor's *chain*: w dependent columns become 2k products. It costs 12 to 48 times the arithmetic, which a card has to spare in the chain-bound regime (0.4 to 2.8% of its pipe in use).""",
"""One front with an exact interior. Whole trees and conditions above 1e10 are untested.""", "",
"""Next: recorded Newton sequences of a real pattern, every front of a nested-dissection tree. Kill above 4 iterations median. In a batch it is one product over all lanes, started from a neighbour lane's inverse.""", "[[cf|X2. Newton-Schulz]], [[a3|(a) Post-layout depth]]")

I('X3','Preconditioner without any chain (F3)','never tested','OPEN','factor, solve','13 to 24 outer iterations, 637 to 1,032 kernel steps, flat in size (counted, synthetic)',
"""Inside torn Krylov: invert each cell's small block, a few block-Jacobi sweeps, and a multigrid V-cycle for the mesh. Everything is a wide product.""",
"""It needs only products and small batched inverses, so it is the simplest solver to put on a card. On real designs the cell block is one thick component, not 5 by 5 cells, and default multigrid needed 74 to 76 iterations on real grids, so both halves are in doubt.""",
"""Synthetic cells.""", "", """Next: block Jacobi over N3's blocks on `housekeeping`. Kill above 40 iterations.""", "[[cf|X3. Chain-free torn]], [[a3|(b) B1 on real designs]]")

I('lin-tri-sync','Synchronisation-free and per-row triangular solves','closed: measured','DISCARDED','solve','CapelliniSpTRSV 4.97x over SyncFree on 245 matrices (published); on circuit factors the host wins 3.16x over cuSPARSE (published)',
"""One thread a row, busy-waiting on the rows it needs, no level analysis.""", """ESpice's persistent kernel already works this way; pushing updates by atomics breaks the byte rule. The chain length is untouched.""", "", "", """None beyond X1.""", "[[es10|3.3 Triangular solve]]")

I('lin-tri-block','Recursive block triangular solve','never tested','OPEN','solve','4.72x average over cuSPARSE v2 on 159 matrices (published)',
"""Split the triangle recursively into small triangles and sparse square blocks, whose products parallelise.""", """Listed by ESpice as keeping its bits only if each row keeps one chain. Never priced for circuits. It attacks locality more than depth, which nested dissection plus X1 attacks better.""", "", "", """Only if X1 fails on memory.""", "[[es10|3.3 Triangular solve]]")

I('lin-tri-jacobi','Jacobi or Neumann sweeps as triangular solves','closed: measured','DISCARDED','solve','4.65 to 26.57 ms, slower, on a circuit matrix (published); 10 to 98 outer iterations against 4 (counted)',
"""Replace the exact solve by a few matrix products.""", """Circuit factors are far from normal, so the sweeps diverge or need many steps.""", "", "", """None on circuit factors.""", "[[cf|3. Leads examined]], [[a3|5.4 Dead]]")

I('lin-cudss','Vendor sparse solvers (cuDSS, cuSolverRF)','closed: argued','OPEN','factor','slower than cuSPARSE on circuit matrices in a user report (published, forum)',
"""Call NVIDIA's direct solver, with its nested dissection and uniform batches.""",
"""ESpice refused it because its bits can never equal the host loop and its deterministic mode is slower and excludes batching across modes. Neither is a rule of our rounding class. It has never been timed on one of our patterns, and it is the natural yardstick for a card kernel.""",
"""Bitwise with the host.""", """A yardstick was refused because it could not be a product.""", """Next: an extracted pattern, uniform batch of 16 and 64, one hour of one card. It prices ES-M4 before we write it.""", "[[es10|3.2 Supernodal and multifrontal]], [[es10|Not worth taking]]")

I('lin-strumpack','Batched fronts by size class (STRUMPACK, Rennich)','closed: argued','DISCARDED','factor','53% of single-precision peak at one tree level; 340x from batching 16 by 16 products (published)',
"""Walk the tree level by level; all small fronts of one size in one launch; big fronts to vendor BLAS.""", """Extend-add changes the order of sums and every level is a launch; ESpice's kernel does the whole refactor in one. For extracted designs, whose fronts reach 3,521, the balance is different and nobody looked.""", """Fronts of 16 to 60 columns.""", "", """If ES-N1 shows wide fronts binding on 16 cores, price the top of the tree on a card this way.""", "[[es10|3.2 Supernodal and multifrontal]]")

I('lin-glu3','Level modes, stream modes, task counters (GLU3.0, SFLU, SSIDS, PanguLU, CKTSO-GPU)','closed: measured','DISCARDED','factor','GLU3.0 2.81x over 32-thread NICSLU in single precision; CKTSO-GPU 6.11x geometric mean over one CKTSO thread (published)',
"""Ways to schedule columns or blocks of a sparse factor on a card.""", """They remove launches and barriers; ESpice's one-launch kernel with done stamps already pays 0.85 us a step against GLU3.0's 132 us a level. PanguLU's sparse 2D blocks and kernel choice were never tried on circuits by us.""", "", "", """None for scheduling.""", "[[es10|3.1 Circuit-matrix LU]], [[es10|3.2 Supernodal and multifrontal]], [[es07|Published numbers]]")

I('lin-two-gpus','One factor over two cards, graph capture, persistent kernels','closed: measured','DISCARDED','factor','launch enqueue is under 0.5% of a call (measured in ESpice)',
"""Split the factor across cards; record launches once; keep one kernel alive.""", """The chain would cross a bus; launches are not the cost; persistence is already the design.""", "", "", """Batches over two cards are independent and need none of it.""", "[[es07|Closed in this codebase]], [[r1|D. Considered]], [[es10|3.4 Shortening]]")

I('ES-M5','Newton loop resident on the card (ESpice G5)','never tested','OPEN','none','host and waits 305 us an evaluation (measured in ESpice), 13 to 23% once the LU is 1 to 2 ms (modelled)',
"""Evaluation, assembly, factor, solve and tests without returning to the host.""", """Pays only after the factor is short; no publication does a whole circuit iteration that way. With a batch, the test per lane becomes a mask and the host only refills lanes.""", """One circuit whose LU takes 6 to 15 ms.""", "", """Belongs to the GPU path of the plan: a batch end to end.""", "[[es10|M5. Resident Newton]], [[es09|Class 6]], [[plan|Step 5.]]", "PLAN step 5")

I('ES-warps','Full FP64 warps on a consumer card','closed: argued','DISCARDED','factor','at most 2.9 of 10.3 ms on an RTX 4060 (modelled)',
"""Pad each lane's trip count so no FP64 warp runs half empty.""", """Irrelevant on a full-rate card and the host still wins on the consumer one.""", "", "", """None.""", "[[es10|M6. 4060 only]]")
