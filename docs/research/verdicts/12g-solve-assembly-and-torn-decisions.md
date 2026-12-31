# Verdicts: the builders' choices in solves, assembly and tearing

### D-K15 Exact factor cache: pointer to core-K15

**Settled 2026-12-22.** One idea, one verdict: [core-K15](06c-linear-solver-reuse-solve-sweeps.md#core-k15-exact-factor-cache-keyed-by-topology-block-and-step-size-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status built; compared bit for bit; epoch and block keys are 0 today; best number mesh factor refresh 0.15% of a full factor (round 4).

- **What it is.** A block with no device keeps its factor until its step weight moves.
- **Reasoning.** A block that depends only on the step weight keeps its factor until the weight changes, compared bit for bit. It serves circuits with no device and the torn mesh. A circuit with one device refactors everything every iteration.
- **What it assumed.** One block a session: the key's block and epoch are constant 0.
- **Lesson.** The cache was designed for blocks and wired for whole circuits.
- **What would improve or reopen it.** Post-layout: factor the pure wire part once a step size and only the device part each iteration (partial refactor). ESpice found the changed columns reach 99% of the work under a fill-reducing order; an order that puts wires first changes that count. Nobody has counted it with the wires forced first. Kill if the device part still holds over 60% of the pairs.
- **Evidence.** Compared bit for bit; epoch and block keys are 0 today. Best number: mesh factor refresh 0.15% of a full factor (round 4). [DECISIONS K15](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a), [DECISIONS TK3](../../DECISIONS.md#torn-circuit-classes-n2-the-solve-forms-in-the-spine-plan-phase-4b). Code: `src/solver/linear/matrix/cache.zig`.

### D-K16 Inverted blocks and partitioned inverse: pointer to core-K16

**Settled 2026-12-22.** One idea, one verdict: [core-K16](06c-linear-solver-reuse-solve-sweeps.md#core-k16-inverted-pivot-blocks-on-the-host-discarded). Below is this lane's reading, kept for its numbers. Its ledger row said: status pinned only; never beats replay on this CPU except 1.12x on a thin ring at 64 shared right-hand sides; best number 1.12x (core); levels 1,691 to 301.

- **What it is.** Solve by dense block inverses, level by level.
- **Reasoning.** Inverting each pivot block turns a triangular solve into dense products with fewer dependent levels (1,691 to 301). On this CPU the inversion never paid back except 1.12x on a thin ring with 64 right-hand sides. A solve is a small share of a CPU iteration, and one core gains nothing from fewer levels.
- **What it assumed.** One right-hand side, one core.
- **What would improve or reopen it.** On a card (2.2 to 8.8x for one right-hand side on stand-ins) and for many right-hand sides. Reopen with the card path.
- **Evidence.** Never beats replay on this CPU except 1.12x on a thin ring at 64 shared right-hand sides. Best number: 1.12x (core); levels 1,691 to 301. [DECISIONS K16](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a). Code: `src/solver/linear/sparse_lu/solve_forms.zig`.

### D-K16s One shared factor for many right-hand sides: TAKEN (for windows, with Y5c)

- **What it is.** 64 lanes read one factor instead of 64 copies.
- **Reasoning.** When 64 right-hand sides read one factor, each loaded value serves 64 lanes, and the solve ran 7 to 15x faster than 64 copies. The result was filed under solve forms and reaches a session only through B4's pin.
- **What it assumed.** That lanes rarely share a factor. Under first-order replay, sweeps near one another and small mismatch do share one, if the iteration tolerates a held factor.
- **Lesson.** The largest measured factor in the solve chapter is behind a pin, because it was a by-product of an experiment that lost.
- **What would improve or reopen it.** Sensitivity with many parameters and transposed solves with many outputs already share one factor: wire those first, they are exact. Then ensembles (D-RM8).
- **Evidence.** 7 to 15x faster than per-lane copies (core). Best number: 7 to 15x (core). [DECISIONS K16](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a), [DECISIONS RM8](../../DECISIONS.md#the-remaining-items-plan-phase-7). Code: `sparse_lu.solveShared`.

**2026-12-22, campaign.** Measured again on a sparse f32 L: 33.5 us for one right side, 75.9 for 8, about 160 for 16, one core. Eight lanes give 3.5x, sixteen no more on that machine. On dense f32 fronts of `mgmt_protect` 8 cost 37.9 ms and 16 cost 28.3 against 8.9 for one: there sixteen is the width (an Intel core with AVX-512, alone). [report](../../../research/campaign/matrix/REPORT.md).

### D-K17 Reordered partitioned inverse: DISCARDED (for mx-inverse)

- **What it is.** Reorder within the topological order so L splits into fewer inverse factors.
- **Reasoning.** L^-1 can be stored as a product of few sparse factors without fill if steps are first reordered inside the elimination order (Alvarado and Schreiber). Only the greedy version in the given order was built, and it needs 12,868 factors where the graph has 1,691 levels, so it was judged on half the method.
- **Lesson.** Half a method ported, then measured, then the method blamed.
- **What would improve or reopen it.** Only for solves on a card. Count factors after the reorder; kill if they exceed the 301 levels of inverted blocks.
- **Evidence.** Alvarado and Schreiber's reorder was not built, so the thick array takes 12,868 factors against 1,691 levels. Best number: 16x fewer steps (research, by counts). [DECISIONS K17](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a). Code: `src/solver/linear/sparse_lu/solve_forms.zig`.

**2026-12-22, campaign.** It asks for an inverse in few sparse factors without fill. A held matrix does not need the inverse exactly, and then one factor is enough: mx-inverse inverts the thinned L once and leaves out its small entries, 13,859 left on `logic_10k` and 51,988 on `digital_pll`, for 1.10 and 1.24 times the applications. The partition with reordering was not built; its best hope, hundreds of dependent products, is far from two. [report](../../../research/campaign/matrix/REPORT.md).

### D-K18 f32 factor as preconditioner: TAKEN

- **What it is.** The replay bodies compile at f32; only a preconditioner may hold one.
- **Reasoning.** Single precision is allowed only where an outer f64 residual judges the answer. The guard is scaled condition times f32's epsilon under one.
- **What it assumed.** On sky130 meshes f32 cost no extra iteration; the gain is half the bytes, which matters past L2.
- **What would improve or reopen it.** Scaled condition below 1/eps(f32).
- **Evidence.** Used by the torn mesh factor when pinned. Best number: within 2^-12 of the double factor (core tests). [DECISIONS K18](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a), [DECISIONS P8](../../DECISIONS.md#steady-periodic-steady-state-pac-and-pnoise-digital-primitives-plan-phase-5). Code: `src/solver/linear/torn_krylov/`.

**2026-12-22, campaign.** Held factors in f32 need 3% more sweeps than in f64, down to a stop of 1e-12 V, on `digital_pll` and `logic_1k`; a sweep of `mgmt_protect` takes 8.9 ms against 19.4. So f32 costs nothing in accuracy while the residual is f64. [report](../../../research/campaign/matrix/REPORT.md).

### D-K19 Exact-product front kernel (B3): DISCARDED

**2026-12-22, campaign, both paths.** Moot on both paths. The factor is made on the host 12 to 24 times a run, and what a card then applies runs in f32 under an f64 residual, with no count changed (D-K18, cp-apply). Nothing is left that needs f64 products built out of f32 ones.

- **What it is.** Split doubles into f32 pieces whose products are exact, summed in f64.
- **Reasoning.** Exact products exist to use a consumer card's fast integer units for f64 work. They lose on data-centre cards (0.04 to 0.39x native) and need large square products, while circuit fronts are tall and narrow. The stub stays as a known gap.
- **What would improve or reopen it.** An RTX-class card, with rank-k updates of k 24 to 741, which nobody has timed. Low priority.
- **Evidence.** A known gap with a check waiting. Best number: no number in core. [DECISIONS K19](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a). Code: `front.exactProduct` (`NotBuilt`).

### D-A1 Assembly by existence: pointer to bott-4

**Settled 2026-12-22.** One idea, one verdict: [bott-4](11b-cpu-memory.md#bott-4-assembly-by-existence-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status built; bit suite with signed zeros and NaN; best number assemble 2.08x, wall 1.25x on `tran_postlayout_thin` (core).

- **What it is.** Pull only the slots a device touches; one slot pass and one row pass an iteration.
- **Reasoning.** Nine passes over matrix-sized arrays became two, because on extracted circuits 88% of the slots never see a device. Sums keep their order; adding `+ 0` preserves the sign of zero.
- **Lesson.** The test that proved it was a plain scalar loop over the whole map, compared by bits, with both zeros and a NaN planted.
- **What would improve or reopen it.** The kernels stage 24 outputs in place of 142, so the maps shrink again (PLAN step 2: 5.0 to 0.14 ms in a prototype).
- **Evidence.** Bit suite with signed zeros and NaN. Best number: assemble 2.08x, wall 1.25x on `tran_postlayout_thin` (core). [DECISIONS A1](../../DECISIONS.md#the-bottleneck-researchs-remaining-fixes-items-3-4-5-and-11). Code: `src/device/kernel/pull.zig`.

### D-A1p Fold the product `J x` into the slot pass: DISCARDED

**2026-12-22, campaign, both paths.** On a card: taken there: no product with the voltages is made for the right side; every transistor carries its own currents along its slopes in the pass that stamps them (carry_to_iterate in loop.cu).

- **What it is.** One pass fewer over the matrix.
- **Reasoning.** The residual needs `J_step x`, a second walk over the matrix. Doing it inside the slot pass was refused because a column product writes to many rows, so at one lane the pass could not be cut into chunks for the pool.
- **What it assumed.** That assembly runs on several workers. Circuits under about 1,000 devices now run on one worker, where the objection is void.
- **What would improve or reopen it.** One loop for the one-worker path, writing both. Assembly is 3 to 6% after PLAN step 2, so kill under 0.5 us an iteration on `tran_chain_1k`.
- **Evidence.** A column product scatters into rows, so at one lane the slot pass loses its chunks across the pool. Best number: no number. [DECISIONS A1](../../DECISIONS.md#the-bottleneck-researchs-remaining-fixes-items-3-4-5-and-11). Code: missing.

**2026-12-22, campaign (machine).** Discard. At most 2% of an iteration (count and timed loop). The verdict's own line (0.5 us an iteration) is passed, the campaign's 3% is not. Processor: closed, counted: a walk over 3,006 slots and rows on `tran_chain_1k` is some 3 us of an iteration of 180. Card: closed, priced: one launch of 27 a round, 3.3 us of some 110. [report](../../../research/campaign/machine/REPORT.md)

### D-A3 One pattern build per topology: pointer to bott-11

**Settled 2026-12-22.** One idea, one verdict: [bott-11](07b-ideas-outside-the-linear-solver.md#bott-11-one-pattern-build-per-topology-taken). Below is this lane's reading, kept for its numbers. Its ledger row said: status built; same tables; best number symbolic 1.15x (core); the research argued 1.25 to 1.4x.

- **What it is.** `C`'s pattern is read off `G`'s.
- **Reasoning.** The pattern was sorted twice and counted by walking every instance. One build gives each contribution its slot and the capacitances' pattern is read off it. 1.15x of the symbolic step; the research had argued 1.25 to 1.4x.
- **What would improve or reopen it.** None.
- **Evidence.** Same tables. Best number: symbolic 1.15x (core); the research argued 1.25 to 1.4x. [DECISIONS A3](../../DECISIONS.md#the-bottleneck-researchs-remaining-fixes-items-3-4-5-and-11). Code: `src/base/core/pattern.zig`.

### D-A3s Sort each column's few contributions in place of the second counting pass: TAKEN (in a form that sorts no duplicate)

**2026-12-22, campaign, both paths.** Its aim was right and its form was not. Seven of eight contributions hit an entry that another has hit, and the builder wants each one's slot, not an order; so nothing that is a duplicate needs sorting. `core.pattern.locate` gives the same pattern and slots in a third of the time or less, 1,000 to 100,000 transistors, numbered along the chain or at random. The symbolic step of `tran_chain_10k` falls from 21 to 10 ms. **Beside it:** the 1,230 ms that ordering 100,000 transistors took were a fault and not a price: the independent-sets order rewrote the supply's list of neighbours once a stage. Now 7 ms, the same order. [line](../../../research/campaign/last/KILL.md), [parts before](../../../research/campaign/last/logs/parts.txt), [after](../../../research/campaign/last/logs/parts-after.txt), [old against new](../../../research/campaign/last/logs/against.txt).

- **What it is.** Insertion sort by row, with a fallback for a supply's column of 10,000 entries.
- **Reasoning.** Most columns hold a handful of contributions, so an insertion sort per column could replace a full counting pass; a supply column with 10,000 entries needs the old way. Noted as the alternative, never tried.
- **What it assumed.** Symbolic at 0.63 ms was a small part of a 2 ms run. After PLAN steps 1 to 3 it is the largest part of `op_chain_100`.
- **What would improve or reopen it.** Try it when the set-up item of PLAN step 2 is built. Kill under 10% of the symbolic region.
- **Evidence.** Named as the alternative, not done. Best number: no number. [DECISIONS A3](../../DECISIONS.md#the-bottleneck-researchs-remaining-fixes-items-3-4-5-and-11). Code: `core.pattern.build`; PLAN 2 set-up.

**2026-12-22, campaign (machine).** Not now. Building the pattern and its pull maps is 60 to 90% of the symbolic step at 10,000 transistors (in core, runners). Aimed at the right place, but r5s-S3 comes first: it takes the terms from 375,000 to 90,000 on `tran_chain_10k` and from 442,000 to 174,000 on `logic_10k`. Split what is left then. [report](../../../research/campaign/machine/REPORT.md)

**2026-12-23: now nothing is sorted at all.** `locate` deals the contributions to their rows first and then to their columns, so every column's rows arrive ascending and a repeat is told by the column's last row. Two counting passes, eleven lines fewer, the same pattern and slots; with the other sorts that went, setup-no-sorts.

### D-TK1 Mesh block by supply component, taps included: TAKEN

- **What it is.** Tear the supply net with its device taps.
- **Reasoning.** A block to tear is the net joined by resistors and sources, device taps included, holding a supply and at least 64 unknowns. Read literally the brief excluded taps, which would cut the mesh at every cell and leave one slow Krylov mode a tap.
- **Lesson.** The brief's wording was tested against a pattern before it was built.
- **What would improve or reopen it.** None.
- **Evidence.** The brief's literal wording tears nothing useful (argued on the pattern). Best number: see D-TK8. [DECISIONS TK1](../../DECISIONS.md#torn-circuit-classes-n2-the-solve-forms-in-the-spine-plan-phase-4b). Code: `src/base/core/classes.zig`.

### D-TK8 Torn Krylov (N2) admitted by a trial solve: OPEN: re-judge

- **What it is.** One factor and one GMRES of the first cold Newton system measure g and the scaled condition before planning.
- **Reasoning.** Whether tearing pays depends on the number of Krylov iterations, which no count predicts. A trial solve of the first cold Newton system now measures it at the symbolic step. Before, N2 was "proven" and could never be chosen.
- **What it assumed.** The trial begins from zero volts. The operating point now begins from the torn rails, and a transient's matrices carry C/h, so the trial measures a system no run solves. The direct factor also became 8x faster with tiles since N2's 2.5 to 2.9x was measured.
- **Lesson.** An input measured at the wrong point is as misleading as none.
- **What would improve or reopen it.** Measure N2 against tiles on `op_mesh_1k` as a transient. Kill as an automatic choice under 1.5x wall; keep it for extracted designs above 70k unknowns, where it was never run.
- **Evidence.** In code since 5d61a87 (decision OR4, cited there but absent from DECISIONS); before it, N2 ran only when pinned. Best number: 2.5 to 2.9x wall over minimum degree on the bench mesh (core, pinned). [DECISIONS TK8](../../DECISIONS.md#torn-circuit-classes-n2-the-solve-forms-in-the-spine-plan-phase-4b), [DECISIONS TK6](../../DECISIONS.md#torn-circuit-classes-n2-the-solve-forms-in-the-spine-plan-phase-4b). Code: `src/session/run/admission.zig`, `src/solver/linear/torn_krylov/`.

### R1-Drung Factor of another step size as preconditioner: TAKEN (one held factor for steps within a factor of four)

- **What it is.** Keep the exact factor when only the step moved, iterate the rest.
- **Reasoning.** When a step grows by up to 2x the old factor is still close: 5 to 11 iterations to 1e-6 on the synthetic mesh. It pays when a factor costs more than about 2g + 4 solves, so only on thick circuits, where real designs cost 93 to 555.
- **What it assumed.** Devices that did not change either. Round 1 also measured stale devices: 9, 22 and 46 iterations after 1, 5 and all cells moved.
- **What would improve or reopen it.** Same experiment as D-K15's: the torn solver with the mesh's old factor on a real transient (RQ-38 first).
- **Evidence.** On the synthetic mesh 5 iterations to 1e-6 at a 9% mismatch, 11 at 2x. Best number: 5 iterations (prototype). [round 1, E. Experiments](../sources/lead/RESEARCH-challengers.md#e-experiments). Code: missing.

**2026-12-22, campaign.** With Y5c the step enters the held matrix through one coefficient. One factor for every step within a factor of four (`same_a=4`) against one for every tenth: 3 against 12 or 13 factors a run; sweeps of the thinned form 1,652 against 1,671 on `logic_10k`, 4,374 against 4,252 on `digital_pll`, 3,528 against 3,315 on `caravel_clocking`, 3,858 against 3,633 on `mgmt_protect`; iterations within one of the others. One factor for all lengths of step fails on layouts: 44 sweeps an iteration on `digital_pll` at the rounding stop against 13. In time it is worth about 7% of the linear part on `logic_10k` and 1 to 2% on layouts (priced). [report](../../../research/campaign/matrix/REPORT.md).

### R1-Dwood Correct a factor for the few devices that changed: DISCARDED

- **What it is.** Woodbury's identity on the changed columns.
- **Reasoning.** If k columns changed, the old factor plus a k by k system gives the exact answer. Rejected in one line because GMRES on the stale factor needs at most rank + 1 steps without bookkeeping.
- **What it assumed.** Many devices changing every iteration, and one right-hand side. With replay, a quiet or half-quiet circuit re-evaluates perhaps 5 to 50 devices an iteration, each touching about 3 columns.
- **What would improve or reopen it.** Arithmetic first: k = 100 columns cost 100 solves to set up, so it needs a factor dearer than about 100 solves. On extracted designs that holds, on the 13 cases it does not. Kill unless such a design is in the set.
- **Evidence.** Said to equal stale-factor GMRES in rank + 1 iterations. Best number: no number. [round 1, D. Considered](../sources/lead/RESEARCH-challengers.md#d-considered-and-rejected). Code: none.

**2026-12-22, campaign.** Bounded by counts. Each changed column costs a solve, so it must beat the 4 to 7 sweeps an iteration of Y5c with fewer than 4 to 7 changed columns. Replay (the `evaluations` batch) leaves 10,444 / 4.41 = 2,370 devices awake on `logic_10k`, 11 on `tran_post_2k`, each with about three columns. [report](../../../research/campaign/matrix/REPORT.md).
