# Verdicts: assembly, reductions inside MNA, and the solver ideas the formulation lane raised

Topic file: [02-formulations.md](../02-formulations.md). The solver ideas (F1 to F3, L1, L2) are judged in depth in the `linear` writer's files; the entries here record what this lane measured.

### r5s-S2 Root staging: TAKEN

**Settled 2026-12-22 (check): `building`.** Lanes disagreed (solve: planned, device: building; branch `vera` stages a kernel's outputs by root, `src/device/vera/kernel.zig`). Same idea, same evidence; the status above is the one the code and the sources support.

- **What it is.** A transistor whose internal nodes collapse onto its terminals stamps its 4 terminals, not its 18 unknowns: 45 values instead of 142.
- **Reasoning.** Assembly and factor-side bookkeeping are proportional to stamped values. With source elimination the prototype's assembly fell from 5.0 to 0.14 ms a run on `tran_chain_100` and 13.5 to 0.3 on `tran_post_200`. It must be done in the library entry, which adds the rows of one root before it stores.
- **Assumed; does it still hold?** Holds. With the straight-line kernel the entry itself is replaced (24 output columns and 5 site charges), so only the pattern half is built.
- **Improve or reopen.** Kill line: assembly over 1 us an iteration on `tran_chain_100`, or any step or iteration count that differs from ngspice's.
- **Evidence.** prototype. [r5 small S2 and S3](../sources/r5/small/REPORT.md#s2-and-s3-root-staging-and-source-elimination); [r5 check 7. Interactions](../sources/r5/check/REPORT.md#7-interactions); [PLAN Step 2](../sources/lead/PLAN.md#step-2-what-is-left-around-the-model). Code: PLAN step 2; `src/device/vera/tables.zig`, `src/base/core/pattern.zig`.

**2026-12-22, campaign (machine).** Take. Built for the kernels: 19 outputs instead of 142. [report](../../../research/campaign/machine/REPORT.md)

### r5s-S3 Source elimination: TAKEN

**Settled 2026-12-22: `built`** (DECISIONS AS1, BENCH 32): the assembly takes 0.59 to 0.91 of its time and a whole run 0.88 to 1.00 on 12 cases, with ngspice's counts kept on 40. Floating sources, doubly held nodes and sources in a loop were tried; the core has no current-controlled source. `r5-S3` is the solver report's AC kernel; source elimination comes from the small-circuit report.

- **What it is.** Nodes tied to ground through ideal sources leave the matrix; a transistor on a rail then stamps 2 currents and 4 conductances.
- **Reasoning.** It removes unknowns, zero pivots and the need for matching (the cause of the mesh's sensitivity to node names). Three details decide whether it matches ngspice. (1) The source's current must still pass the convergence test, or the run takes 571 iterations instead of 589. (2) On the first iterate of a step the device sees the predicted source voltage and the linear step carries the rest, as an MNA source row does. (3) The published point is the one last linearised at; publishing the final solve moved waveforms by 87 uV.
- **Assumed; does it still hold?** Holds. Floating sources, current-controlled elements and output columns that read source rows were not tried.
- **Lesson.** A reduction that is exact in algebra can still change the iteration count, because the acceptance test reads the rows that were removed.
- **Improve or reopen.** Kill line as S2. Then a deck with floating sources and one with current-controlled sources.
- **Evidence.** prototype on ngspice's grid. [r5 small S2 and S3](../sources/r5/small/REPORT.md#s2-and-s3-root-staging-and-source-elimination); [r5 check 2. Solver](../sources/r5/check/REPORT.md#2-solver-s1-and-s6); [PLAN Step 2](../sources/lead/PLAN.md#step-2-what-is-left-around-the-model). Code: PLAN step 2; example `source_elimination.py`.

### r1-A13 Pull assembly from a contribution map: TAKEN

- **What it is.** Devices write staged values; each matrix slot then sums its own list in a fixed order.
- **Reasoning.** No atomics, no conflicts, the same bytes at any worker count and on a card. Its price, one indirection a contribution, shows only on one thread.
- **Assumed; does it still hold?** Holds. It is what makes "one worker equals many" testable.
- **Improve or reopen.** None. Index compression matters only on a card, where its index streams are the bytes that bind.
- **Evidence.** built. [round 1 A13](../sources/lead/RESEARCH-challengers.md#a13-pull-style-assembly-from-a-contribution-map); [build brief 4.3](../sources/lead/circuit-core-build-prompt.md#43-kernels-and-the-execution-layer); [FIDELITY 1. The fidelity table](../sources/lead/FIDELITY.md#1-the-fidelity-table). Code: `src/device/kernel/pull.zig`.

### br-planes Two value planes: TAKEN

- **What it is.** Keep the entries that change only with the step size apart from those that change every iteration.
- **Reasoning.** ngspice restamps extracted R and C every iteration and spends 21 to 29% of thin post-layout decks there. The device-free matrix is also what preconditioners and the shared mesh factor need.
- **Assumed; does it still hold?** Holds. Boundary: the sum of **skipped devices'** conductances may never be kept as such a plane (owner rule O-BA, US 10,002,217).
- **Improve or reopen.** None.
- **Evidence.** built. [build brief 4.2 Data](../sources/lead/circuit-core-build-prompt.md#42-data); [build brief 2.2](../sources/lead/circuit-core-build-prompt.md#22-espice-httpsgithubcomscourenespice); [DECISIONS T4](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2); [PLAN Binding rules](../sources/lead/PLAN.md#binding-rules). Code: `charge_flux_mna.stampCompanion`.

### dec-T2 One pattern for operating point and transient: TAKEN

- **What it is.** The pattern of `G` includes `C`'s, so ordering and pivots are found once a topology.
- **Reasoning.** It saves a second symbolic step. Its cost appeared later: on a mesh the operating point carries every capacitor's fill, 695 against 216 ms.
- **Assumed; does it still hold?** The exception was taken as [dec-ST7](02b-assembly-and-reductions.md#dec-st7-a-pattern-without-capacitors-where-nothing-needs-them-taken).
- **Improve or reopen.** None.
- **Evidence.** built. [DECISIONS T2](../../DECISIONS.md#the-transient-loop-and-b5-plan-phase-2). Code: `src/device/technique/charge_flux_mna.zig`.

### dec-ST7 A pattern without capacitors where nothing needs them: TAKEN

- **What it is.** A session of operating points and sweeps alone builds its topology with no `C`, no `q` and no slot a charge alone would add.
- **Reasoning.** The mesh from the ladder falls from 679 to 257 ms with every node within 2e-10 of ngspice's bound. A session that also runs a transient keeps the full pattern: a second symbolic step costs 10 to 12 ms there.
- **Assumed; does it still hold?** Holds. With the torn start in place it is cover for circuits the start refuses.
- **Improve or reopen.** Kill line: any node outside ngspice's tolerance.
- **Evidence.** measured in core on a branch. [r5 check 3. Runtime](../sources/r5/check/REPORT.md#3-runtime-r4-confirmed-and-the-rise-explained); [PLAN Step 3](../sources/lead/PLAN.md#step-3-operating-points-and-sweeps). Code: branch `start`, `technique.staticUnknowns` (decision ST7 there).

### br-classes Circuit classes as index sets: TAKEN

- **What it is.** Tag every unknown linear-only or device-touched, every large linear mesh as a block, every coupling capacitor, every component of the DC graph.
- **Reasoning.** The torn solver, the wave order, multirate and RC reduction all cut along these sets. Kept as sets, not baked into the ordering, so each can order as it likes.
- **Assumed; does it still hold?** Holds. A sixth set is missing: the unknowns that carry state from step to step (see [cF05-hybrid](02a-formulations.md#cf05-hybrid-hybrid-analysis-that-lowers-the-dae-index-discarded)).
- **Improve or reopen.** Add the state set when the window study needs it.
- **Evidence.** built. [build brief 4.2 Data](../sources/lead/circuit-core-build-prompt.md#42-data); [round 1 C. Architecture hooks](../sources/lead/RESEARCH-challengers.md#c-architecture-hooks). Code: `src/base/core/classes.zig`.

### r2-B8 Charge change since the last accepted point: OPEN

**Settled 2026-12-22 (check): `hook`.** Lanes disagreed (solve: never tested; gpu: never tested; device: never tested). `docs/DEVICE_INTERFACE.md` section 8 keeps room for `dq_since_commit`; nothing was run in f64.

- **What it is.** A device returns `dq`, the change of its charge since the committed point, computed by difference rules in f64, so the integrator never subtracts two large charges.
- **Reasoning.** Subtracting leaves an error current `u |q| / h`: 1.1e-13 A for 0.3 uC at 1 ns, 0.11 of `abstol` for 1 nC at 1 ps. The difference form leaves `u |dq| / h`; even in f32 it reached 2.8e-14 A at a 1 nV change. It is about accuracy, not speed.
- **Assumed; does it still hold?** Not affected by cost. One requirement was added in round 3: the per-step differences must telescope exactly to `q(end) - q(0)`, since Kundert shows the similar incremental form losing 0.1 nC in one cycle.
- **Improve or reopen.** A deck with nanocoulomb charges at picosecond steps. Dead if the waveform does not move. It also decides whether charges can ever be narrower than f64.
- **Evidence.** argued for f64; toy for f32. [round 2 B8](../sources/lead/RESEARCH-challengers-v2.md#b8-cancellation-free-charge-contract-new-all-classes-accuracy-not-speed); [r3 literature 2. Novelty](../sources/r3/literature/REPORT.md#2-novelty-verdicts); [r3 literature DELTA New or changed hooks](../sources/r3/literature/DELTA.md#new-or-changed-hooks).

**2026-12-22, campaign (machine).** Not now. Accuracy for nanocoulomb charges at picosecond steps, which are power circuits. For femtocoulombs the error is 1e-19 A. [report](../../../research/campaign/machine/REPORT.md)

### r3-F4 Nodal companion form inside an inductive mesh: pointer to F4

**Settled 2026-12-22.** One idea, one verdict: [F4](07-large-and-post-layout.md#f4-nodal-companion-form-inside-an-inductive-mesh-open). Below is this lane's reading, kept for its numbers. Its ledger row said: status hook; measured counts; prior art read (INDUCTWISE); best number 37% fewer unknowns on the inductive variant (counts).

- **What it is.** In a torn mesh write each R-L branch as the conductance `1/(R + aL)` and keep its current as device state, so the block stays positive definite.
- **Reasoning.** With 0.1 and 1 nH a pad the block stays definite (smallest eigenvalue 4.8e-3); the MNA form has 52 negative eigenvalues. The torn solver takes 5 iterations either way. It keeps Cholesky, multigrid and f32 valid.
- **Assumed; does it still hold?** Holds for torn meshes. It needs a factor a step-size band of about 4.
- **Improve or reopen.** A package model with mutual inductance. Dead if the inverse inductance matrix more than doubles the entries.
- **Evidence.** measured counts; prior art read (INDUCTWISE). [r3 formulations F4. Nodal-companion](../sources/r3/formulations/REPORT.md#f4-nodal-companion-reluctance-form-inside-the-mesh-block); [r3 formulations 2.1 Same circuit](../sources/r3/formulations/REPORT.md#21-same-circuit-four-formulations-f1_formspy).

### r3-F1 Inverted supernode blocks in the solve: pointer to F1

**Settled 2026-12-22.** One idea, one verdict: [F1](08b-gpu-factor-and-solve.md#f1-inverted-supernode-blocks-as-a-solve-form-discarded-for-whole-inverses). Below is this lane's reading, kept for its numbers. Its ledger row said: status hook; counts; stand-in kernels on cards; best number 582 to 70 dependent steps (synthetic counts); 2.2 to 8.8x on one right-hand side (stand-in kernel on cards).

- **What it is.** Invert each supernode's pivot block after the factor, so a triangular solve takes one dense product a level instead of one step a column.
- **Reasoning.** On the synthetic meshes the solve depth fell from 582 to 70 steps and 1,034 to 94, at 20 to 24% more entries. On real designs supernodal heights are 120 to 408, 4 to 12 times deeper than the synthetic family suggested, so the gain is 3.6 to 4.6x in dependent products.
- **Assumed; does it still hold?** Judged only for cards. **A window's sweep is a chain of triangular solves on the CPU**, for which this has not been looked at; on thin circuits the pivot blocks are 1 by 1 and it gives nothing.
- **Improve or reopen.** Belongs to the `linear` and `gpu` writers' files.
- **Evidence.** counts; stand-in kernels on cards. [r3 formulations F1. Inverted](../sources/r3/formulations/REPORT.md#f1-inverted-supernode-solves-selective-inversion-with-dense-bottom-blocks); [round-3 audit (a) Post-layout depth](../sources/lead/round3-AUDIT.md#a-post-layout-depth-f1-x1-l1-and-the-real-matrices); [round-4 audit Changes to the brief](../sources/lead/round4-AUDIT.md#changes-to-the-brief-verified). Code: `sparse_lu/solve_forms.zig`.

### r3-F2 Warm-started Newton-Schulz fronts: pointer to F2

**Settled 2026-12-22.** One idea, one verdict: [F2](08b-gpu-factor-and-solve.md#f2-front-refresh-across-newton-passes-discarded). Below is this lane's reading, kept for its numbers. Its ledger row said: status hook; measured on one front; the rest argued; best number 2 to 6 iterations warm (one front).

- **What it is.** Keep each front's inverse from the last Newton iteration and refresh it with two matrix products an iteration instead of eliminating.
- **Reasoning.** The root front converged in 2 to 6 iterations from a warm start and 6 to 9 cold, for 4.2 to 4.8 times the factor's arithmetic at three iterations. Tested on one front with exact children; the audit marks the end-to-end claim as a model.
- **Assumed; does it still hold?** Judged for a datacenter card only. On thin circuits there is no front.
- **Improve or reopen.** End to end on a real Newton sequence. Dead if any front on the root path needs more than k/2 steps.
- **Evidence.** measured on one front; the rest argued. [r3 formulations F2. Warm-started](../sources/r3/formulations/REPORT.md#f2-warm-started-newton-schulz-fronts-inverse-multifrontal); [round-3 audit 4. Overclaims](../sources/lead/round3-AUDIT.md#4-overclaims).

### r3-F3 All-product torn preconditioner: DISCARDED

**2026-12-22, campaign, both paths.** Its page left it closed "before a torn solver wins on a card". The loop written for a card is this idea with real blocks: no triangular solve at all, small blocks inverted each round, supply meshes inverted whole, GMRES around it. Iterations are 7.6 a round on `logic_10k` and 13.1 and 21.7 on two layouts, not the 33 to 57 counted here on synthetic cells, because the Krylov method also carries the window's coupling in time from one block's exact walk. Priced, not timed on a card.

- **What it is.** Replace every triangular solve by one sparse product: explicit inverses of small cells and a local approximate inverse of the mesh.
- **Reasoning.** Depth is flat in size (290 and 275 steps) but it needs 33 to 57 Krylov vectors and 13 times the arithmetic, and it ties the exact factor with inverted blocks. Its cells were exact 5 by 5 blocks, which real designs do not have.
- **Assumed; does it still hold?** Holds; the base it improves (B1) fails on all six extracted designs.
- **Improve or reopen.** None before a torn solver wins on a card.
- **Evidence.** measured counts. [r3 formulations F3. All-product](../sources/r3/formulations/REPORT.md#f3-all-product-b1-per-block-explicit-inverses-for-the-cells-a-local-approximate-inverse-for-the-mesh); [round-3 audit (b) B1 on real designs](../sources/lead/round3-AUDIT.md#b-b1-on-real-designs-and-the-work-built-on-b1).

### r3-product One-product replacements of a triangular solve: TAKEN (on a card, as a kept polynomial; counted, not timed)

**2026-12-22, campaign, both paths.** The old closing counted outer iterations, which is what a CPU pays for. A card pays for waits, and there a polynomial of the operator is products without a dot product or a word to the host between them. GMRES runs once every 8 rounds of the window, a little past its stop; its polynomial is kept and applied to the right sides of the other rounds, with one test of the true residual at the end, and GMRES finishes a round that fails. Waits at a window of 32: 198 to 74 on `logic_10k`, 252 to 106 on `tran_chain_10k`, 202 to 93 on `sram_10k`; products and applications together rise 1.28, 1.31 and 1.36 times. The test failed in 2 of 23, 6 of 27 and 5 of 30 rounds, at worst with 2.1e-2 of the residual left where 1e-3 is asked: gates that switch do age it. Added error at most 0.01 of the limit on the 21 fast cases. Priced, the loop of `logic_10k` gains 1.16x on an H100 and 1.13x on an A100, not more, since each product keeps its bytes and its chain through time. Of the other forms named here, Jacobi sweeps are lin-tri-jacobi; local inverses are what cg-couple's blocks are; FSAI and multigrid were not tried. **All parts together** (renewed after a failed round, solve stored in f32, one pass of Gram-Schmidt): the test of a round may then be loose where its aim is not. Tested at 1e-2 and aimed at 1e-3 it is no worse on the 21 cases, 0.10 of the limit at worst (`opamp_open`); at 1e-1 it is over, 1.02. At 1e-2 and a window of 32: 75, 99 and 88 waits on `logic_10k`, `tran_chain_10k` and `sram_10k` against 198, 252 and 202; `logic_10k` 21.5 to 15.9 ms on an H100, 1.35x, and 31.8 to 23.7 on an A100. **The final form** keeps the basis in f64 and caps a run of GMRES at 24 vectors, after which the round goes on from its true residual with two passes. The cap is needed: with an f32 basis and one pass at once, a learning round of `tran_chain_10k` at a window of 24 ran on for some 200 vectors, 523 waits against 295; with either alone, 128. In the final form no round of `logic_10k`, `tran_chain_10k`, `sram_10k`, `ring_10k` and `tran_post_2k` at widths 16, 24 and 32 costs over 11 products, none is given up, and the class is `no worse`, 0.08 of the limit at worst. The card's time as a range, H100, window of 32, plain GMRES against this: `logic_10k` 21 to 26 ms against 16 to 20, `tran_chain_10k` 27 to 32 against 19 to 24, `ring_10k` 14 to 17 against 10 to 12, `tran_post_2k` 16 to 28 against 10 to 21, `sram_10k` 44 to 63 against 35 to 55 ([ranges](../../../research/campaign/paths/ranges.txt); the low end counts every byte once, the high end charges scattered reads fourfold and walks large blocks at the measured pace of a card's factor). Twelve decks no setting was chosen on are `no worse` too, at most 0.01 of the limit; nine of them ran in the form before the cap. A program for the card's first run is `research/campaign/paths/kernel/sweep.cu`. On a CPU the closing stands. [counts](../../../research/campaign/paths/logs/apply-1.txt).

- **What it is.** Jacobi sweeps, FSAI, ISAI, a multigrid cycle or a polynomial in place of one block's exact solve.
- **Reasoning.** Outer iterations rose from 4 to between 10 and 98, or diverged, so none was shorter in total depth.
- **Assumed; does it still hold?** Holds for these blocks. Circuit factors are non-normal and have dense columns, which both published methods exclude.
- **Improve or reopen.** None.
- **Evidence.** measured counts. [r3 formulations 3.2 Replacing](../sources/r3/formulations/REPORT.md#32-replacing-the-triangular-solves-inside-b1-f2_depthpy); [r3 formulations Killed here](../sources/r3/formulations/REPORT.md#killed-here).

### r3-port Port reduction as a formulation: DISCARDED

**2026-12-22, campaign, both paths.** The card's half stays open with cF08.

- **What it is.** A Schur complement onto device ports, once a topology.
- **Reasoning.** 11,201 to 6,401 unknowns but 1.15 times the work, because the rails are touched by devices.
- **Assumed; does it still hold?** On that family. See [cF08](02a-formulations.md#cf08-state-space-the-k-method-and-nodal-dk-open-re-judge) for the opposite result on RC ladders.
- **Improve or reopen.** As [cF08](02a-formulations.md#cf08-state-space-the-k-method-and-nodal-dk-open-re-judge).
- **Evidence.** measured counts. [r3 formulations 2.4 Tearing](../sources/r3/formulations/REPORT.md#24-tearing-as-a-formulation-f3_direct_depthpy-tear-40x40).

### r3-L1 Partitioned inverse: pointer to L1

**Settled 2026-12-22.** One idea, one verdict: [L1](06c-linear-solver-reuse-solve-sweeps.md#l1-partitioned-inverse-products-only-discarded-for-mx-inverse). Below is this lane's reading, kept for its numbers. Its ledger row said: status hook; published; best number 16x fewer steps (published, other matrices).

- **What it is.** Store the inverse of a triangular factor as a few sparse factors with no extra fill and solve by that many products.
- **Reasoning.** Published: about 16 times fewer dependent steps on 11 structural matrices under minimum degree. Never measured on a circuit matrix by the literature lane; the core's own version without reordering gave 12,868 factors against 1,691 levels.
- **Assumed; does it still hold?** Holds as a hook. The core's result says a circuit factor needs the paper's reordering first.
- **Improve or reopen.** The reordering of Pothen and Alvarado on one post-layout factor. Dead above a quarter of the levels.
- **Evidence.** published. [r3 literature L1. Partitioned](../sources/r3/literature/REPORT.md#l1-partitioned-inverse-solve-form-for-factor-once-blocks); [round-3 audit (a) Post-layout depth](../sources/lead/round3-AUDIT.md#a-post-layout-depth-f1-x1-l1-and-the-real-matrices); [FIDELITY 1. The fidelity table](../sources/lead/FIDELITY.md#1-the-fidelity-table). Code: `sparse_lu/solve_forms.zig`.

### r3-L2 Shifted f32 mesh factor with a constant-vector correction: pointer to L2

**Settled 2026-12-22.** One idea, one verdict: [L2](07-large-and-post-layout.md#l2-shift-and-deflation-for-ill-conditioned-mesh-blocks-open). Below is this lane's reading, kept for its numbers. Its ledger row said: status hook; measured, toy; best number 15 to 3 iterations (toy).

- **What it is.** Add a small diagonal shift before rounding a mesh factor to f32 and correct its constant mode in f64.
- **Reasoning.** At condition numbers of 9e8 to 9e10 on a weakly grounded toy the plain f32 factor needs 11 to 15 iterations, shifted 5, with the correction 3.
- **Assumed; does it still hold?** Real grids need 3 to 4 refinement steps after Jacobi scaling, so the repair has not been needed.
- **Improve or reopen.** A real mesh whose f32 factor takes over twice the f64 count.
- **Evidence.** measured, toy. [r3 literature L2. Shifted](../sources/r3/literature/REPORT.md#l2-shifted-f32-mesh-factor-with-an-f64-constant-vector-correction); [round-4 audit Changes to the brief](../sources/lead/round4-AUDIT.md#changes-to-the-brief-verified).

### cm-groups Eight slots of one length summed at once: TAKEN

- **What it is.** The pull of the matrix and the residual walks each slot's own list of 1 to 18 terms, and the end of each short loop is mispredicted. Sort the slots by their number of terms and sum eight of one group side by side. Every sum keeps its order, so the bits are the same.
- **Reasoning.** Assembly is 18 to 24% of a one-thread run on the chains and `logic_1k`, 20% on `sram_10k`, 10 to 12% on `logic_10k` (in core, runners). Against a copy of the core's loop on real decks: leaving out the ideal sources ([r5s-S3](#r5s-s3-source-elimination-taken)) gives x0.29 to 0.60, because one slot of a supply sums up to 80,000 terms in a row; grouping on top gives x0.17 to 0.36 together, and x0.19 to 0.32 alone on our own Xeon. Grouping alone failed its line (1.5x). The copy costs 1.1 to 1.6 times the core's own ns a slot, so expect less in the core.
- **What it assumed.** One lane. The rows of the source currents, which ngspice's convergence test needs, were left out.
- **On a card.** One thread sums one slot there; a launch over slots of mixed lengths waits for the longest. Sorting costs nothing at run time, but the pull is one of 27 launches a round.
- **In the core** (ff762ae, 23 Dec): assemble 0.36 to 0.60 of the time and whole runs 0.79 to 0.91 on 13 transients, the same bytes; several lanes and the rails' rows included ([BENCH 36](../../BENCH.md)).
- **A transistor's own block first** (b3e418a0, 23 Dec). Its 4 x 4 of G + wC and four row entries, 20 terms for 66 on `digital_pll`: `assemble` 0.54 to 0.64 of that on both layouts and random logic on three machines, whole runs 0.88 to 1.015, the added error apart by at most 0.0006 uV. Only under replay, where most blocks stand, and only where slots are scattered: formed every iteration, or where eight neighbours are one load, it loses ([BENCH 37](../../BENCH.md)).
- **The block on a card, priced.** 20 scattered reads for 66 a transistor and step. `digital_pll` in windows of 8 steps: 286,638 reads fall to 86,860, 12.8 MB less a round, 4.3 us on an H100 as laid out and 17 if every read costs a sector: 0.4 to 1.5 ms over 86 rounds, of 56 to 66. Writing the blocks takes 5.6 MB in order, 0.2 ms. They are formed in the launch that carries the charges, which reads the partials anyway, so there is no launch more. At most 2% of that loop: launches and waits decide there, not this. Not run.
- **What would improve or reopen it.** Less than 13 to 19 ms for forming on `digital_pll`. A Xeon's second core gains 1.41 to 1.50x, an EPYC's 1.54 to 1.79x: the machine, not the split.
- **Evidence.** [report](../../../research/campaign/machine/REPORT.md).

### step-frames A step's frames once or not at all: TAKEN

- **What it is.** Beside its models an iteration of a circuit of 1 to 14 transistors is frames, not arithmetic. Keep what does not change between iterations (the shares of the evaluation), hand the stage over by pointer, read a context through a copy of its own, compile the one lane nearly every run has by itself, and let one lane's factor solve a step where it lies.
- **Reasoning.** `load_switch`: 1,195 ns an iteration beside the models, against some 130 for 87 terms, a factor of 10 pairs, a solve and 0.44 of a step's histories.
- **Result.** 0.872 of the time over twelve circuits on one core, 0.788 to 0.938; circuits of 100 to 10,000 transistors 0.94 to 0.99 on one core and on four. The same bytes. Six lines fewer.
- **What did not pay.** Filling groups of the pull by repeating a member: 1.001.
- **What would improve or reopen it.** A small circuit's iteration as one straight list of operations: some 850 ns are left, spread over 30 functions.
- **On a card.** Does not apply: these are frames of the host's loop.
- **Evidence.** [step-cost](../../../research/step-cost/README.md), DECISIONS KR10.

**2026-12-28, research path "small".** "Another shape" has its number: the flat list takes 791 cycles beside the models where `load_switch` takes 5,226 today ([small-flat](#small-flat-one-circuits-iteration-as-one-flat-list-taken-planned-under-32-unknowns-its-line-missed-at-32-and-37)).

### step-passes The passes of a step without frames and copies: TAKEN

- **What it is.** The other half of what [small-flat](#small-flat-one-circuits-iteration-as-one-flat-list-taken-planned-under-32-unknowns-its-line-missed-at-32-and-37) would take away, in today's code and with no second path: what a step's 25 passes pay for being called, and for handing over what they read.
- **Reasoning.** A step's passes took 3,900 instructions an iteration on the median of 32 transients, and as many at 3 unknowns as at 30. Unrolled to the inlined functions (`passes.py`), most were contexts built, copied and read back through a pointer: in the prediction of a step 10 of 16 instructions a vector loaded slices again.
- **Result, 28 December 2026.** 3,868 to 2,869 an iteration: history and rates 343 to 106, the clock 447 to 227, the pool 264 to 5, the bound 568 to 496, Newton's test 348 to 281. Whole small runs 0.96 on the median and 0.80 at best, larger ones 0.97 to 0.9994, none more. Its line, halved, is missed.
- **What did not pay.** The body of every run forced into the general call as well: 0.3 to 0.9% more on circuits of thousands, for what was inlined once then stands outside. The two rules of the clock as `inline` with their answers returned by value: 280 instructions became 560. One bound at both orders in one pass: by reading 130 a step where a quarter of the steps are at order 1, not built.
- **What is left.** 2,900 an iteration in some 25 passes, none over a fifth. What the devices' charges need (read, rate, bound) could go in one run over stretches: by reading 350 instructions a step for 30 to 40 lines, and on several workers one meeting for three.
- **For whoever comes next.** Medians an iteration, each by itself, so they do not add up: models 6,555, a step's passes 2,869, the pull 2,754, factor and solve 2,522, gather and shares 411. The class `set-up, writing` of `passes.py`, 2,338, is whatever no pattern names, some of the solver's lane groups among it: name those first.
  By reading alone, no number yet, and without a second path: the pull's context is still copied where a share begins; `direct.factor` copies what it is given once more before it reads it; the iterate is copied into the past at each step and back after a refusal, where it could lie in the past's newest plane.
  Judge by cycles beside the counts, and in two builds: where the linker puts a large model moved two circuits by 5%.
- **The pull beside it** takes 2,750 an iteration: 570 a call on the median (356 to 1,102: its context, the shares, the runs of its order), at one call an iteration and one a step for the rows' charges, so a third is the call's; the rest is the circuit's, some 70 an unknown.
- **On a card.** Does not apply: these are the host's calls.
- **Evidence.** [small](../../../research/small/README.md), `logs/passes.txt`; DECISIONS SC25.

### small-flat One circuit's iteration as one flat list: TAKEN (planned, under 32 unknowns; its line missed at 32 and 37)

- **What it is.** What [step-frames](#step-frames-a-steps-frames-once-or-not-at-all-taken) left: beside its models an iteration of `load_switch` takes 8,900 instructions for some 300 operations. The planes, lanes, pools and shares serve circuits of thousands. For one small circuit the whole iteration is a few lists of places, made once at set-up from the maps that exist.
- **Result, 28 December 2026, a prototype on eight circuits' own patterns.** Cycles beside the models, flat over today's: 0.124, 0.132, 0.151, 0.188, 0.168, 0.255 at 6 to 23 unknowns, 0.377 and 0.384 at 32 and 37; the mean 0.222 where 0.2 was asked. So its line is missed. `load_switch` 791 cycles for 5,226.
- **Why it is taken all the same, under 32.** From 32 unknowns the core has its lane factor, below it nothing ([D-K6a](12d-ordering-and-factor-decisions.md#d-k6a-flat-slot-tape-for-small-factors-discarded) was closed on circuits of 34 and 48 with exactly this door left open), and 50 of the 88 counted small circuits lie there.
- **What it leaves out.** The clock, breakpoints, the models' own frames, the probe. I promise a third, not a sixth.
- **Taken apart, 28 December 2026, evening** (`START=460 MOST=31 bound.py`, arithmetic; the start as built). Of the 81 circuits under 3 the start alone leaves 4 over it; with the list at 0.3 of today's pull, factor and solve 17, with a step's passes halved and no list 7, with both 22, with both at 0.3 25. Beside the models the list alone leaves 0.58 of the instructions in the mean of the 36 circuits under 32 unknowns with 100 iterations and more, the worst 0.78, for a third of what is there are the passes. So the line of 0.4 wants both.
- **What the prototype adds up otherwise.** It adds each cell into its slot; today a slot is `(constant + conductances) + weight * capacitances`, each sum from zero, and the right side has the product of the step's matrix with the iterate, which the prototype has not. A list with today's bytes goes by destination, and costs more than 0.170.
- **Rules it must keep.** O-NV: the factor goes through a column of its own, finished values alone are stored; the first form of the prototype eliminated in place, held the line (0.173) and is barred. The bytes: each sum in today's order, each pivot today's, so they can stay the same; [SI1](../../DECISIONS.md) calls a second path the last resort and wants a number: this is it.
- **Cost.** 400 to 500 lines, guessed: the lists from the pull maps and the symbolic factor, one iteration for the time loop and the operating point, and the refusals (lines with delay, watched crossings, devices with committed state), which keep today's path.
- **Evidence.** [small](../../../research/small/README.md), `logs/flat.txt`.
