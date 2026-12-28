# Verdicts: the linear solver, factor (continued)

Conventions as in [06a](06a-linear-solver-factor.md).

### r5-S2 The lane factor cut into domains over cores: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, priced: domains and a cut shorten the chain to the cut's; the cut would have to be under 152 levels with its solve to match a round's whole solve on an H100, and then the window's steps still wait for each other. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Cut the graph into 16 domains whatever the worker count, order each inside, put the cut nodes last; one fork, each worker factors its domains and sweeps forward, one worker does the cut, all sweep back.
- **Reasoning.** The line was 5x and 9 of 10 passes were under it. At 1,094 unknowns four threads gave 1.00 to 1.52x.
- **What it assumed.** 5 to 90 us of work a factor. With a 0.9 us barrier the hand-off is no longer the limit; the cut and memory are.
- **What would improve or reopen it.** Above 100,000 thin unknowns. In a window of W steps the W factors are the parallel unit instead.
- **Evidence.** [r5 solver S2](../sources/r5/solver/REPORT.md#s2-s1-over-cores), [r5 modal-batch](../sources/r5/modal-batch/REPORT.md#kill-lines)

### r5-S6 Linear-time peel ordering, minimum degree on the rest: DISCARDED

**2026-12-22, campaign, both paths.** On a card: cannot exist there: the ordering is made once, on the host, before anything goes to a card.

- **What it is.** Rounds of independent eliminations of nodes with at most two neighbours, in place because no list grows, then AMD on what is left.
- **Reasoning.** The timing is right and the gain is not there. Ordering is 20 of 4,613 samples of the region it was credited with, 0.66 of 55 ms at 10,000 transistors; the rest is `charge_flux_mna.unknowns` and pull maps. Its independent rounds live on inside SO5.
- **What it assumed.** That the `symbolic` region is the ordering.
- **Lesson.** Attribute a region before replacing its best-known part.
- **What would improve or reopen it.** Large thin nets where ordering itself binds.
- **Evidence.** [r5 solver S6](../sources/r5/solver/REPORT.md#s6-the-symbolic-step-peelh-symbc), [r5 check §1](../sources/r5/check/REPORT.md#1-corrections-by-what-they-cost-the-plan)

### r5-S14 Parallel minimum degree: DISCARDED

**2026-12-22, campaign, both paths.** On a card: cannot exist there: as r5-S6, the ordering is the host's, once a run.

- **What it is.** Multiple elimination with bulk-synchronous rounds, arXiv 2504.17097.
- **Reasoning.** Slower on one thread and no gain at our sizes; nothing was run here.
- **What it assumed.** Circuits under 11,000 unknowns. For the extracted designs it is the walk, not the ordering, that costs (see `lin-symbolic-large`).
- **What would improve or reopen it.** A design above 500,000 unknowns whose ordering exceeds ten refactors.
- **Evidence.** [r5 solver §1](../sources/r5/solver/REPORT.md#1-candidates)

**2026-12-22, campaign (machine).** Discard. Processor: closed, argued: slower on one thread, published. Card: closed: the ordering stays on the host; a card has no use for it. [report](../../../research/campaign/machine/REPORT.md)

### core-SO3a Symmetric pruning in the pivoted factor: TAKEN

- **What it is.** In the Gilbert-Peierls search, once step k's row j and column j are both present, later rows of L column k are reachable through step j, so those edges are never walked again.
- **Reasoning.** 66 to 73% of a fresh factor's time was the reachability walk, visiting as many edges as there are pairs. Pruning drops edges only, so L is bit-identical. The audit measured 1.84x and 2.44x. It costs 5 to 10% (a fifth in the core's final timing) on thin chains, so short columns are skipped.
- **What it assumed.** KLU has always done this; the port left it out.
- **Lesson.** 10 fallbacks at 45 ms were 80% of the mesh's run while everyone optimised a 1.4 ms replay. Count calls before kernels.
- **Evidence.** [r5 audit-linear §3](../sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost), [DECISIONS SO3](../../DECISIONS.md#the-linear-solver-plan-step-4). Code: `sparse_lu/pivot.zig`, `examples/pivoted_factor_pruning.py`.

### core-SO3b Resume a fresh factor at the step the replay failed: TAKEN

- **What it is.** Everything the failed replay finished is, bit for bit, what a fresh factor would compute, so pivoting restarts at the failing step.
- **Reasoning.** Argued in the audit, then built with SO1 and SO3a; each is the oracle of the other.
- **What it assumed.** One failing step per factor.
- **What would improve or reopen it.** Measure its own share: which steps fail, early or late, on busy circuits.
- **Evidence.** [r5 audit-linear §3](../sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost), [DECISIONS SO3](../../DECISIONS.md#the-linear-solver-plan-step-4). Code: `sparse_lu/resume.zig`.

### ES-subtree Subtree-parallel refactor: TAKEN (as chunks in step order)

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). *Corrected the same day:* the first entry below had timed ESpice's `main` alone. Its `development` runs the subtrees over supernode runs and scales 2.8 to 3.1x on four cores, where ours then scaled 1.8 to 2.2x. The fault was ours: a tile waited for the whole run of steps it reads, and in a dense trunk that run is every step before it. It now waits 16 steps at a time: `logic_10k` 2.97 to 1.78 ms on four cores. ESpice keeps the lead on `caravel_clocking` (0.89 against 0.97 ms on two cores, 0.57 against 0.72 on four). *Why, argued:* a subtree stays on one core, so the L it reads is in that core's L2; our chunks go to whoever is free, and L + U of that layout is 1.4 MB against 512 KB. Larger chunks did not mend it (slower on every deck): a reader waits for the end of a chunk. *Why ours leads elsewhere:* four target columns at once, a quarter of the bytes a pair.

**2026-12-23, measured on a Zen 2, and built after all** ([research/espice](../../../research/espice/README.md), DECISIONS SO11). The premise was thin circuits, whose tree is a path; those go to lanes. The middling ones (`sram_10k`, `logic_1k`, meshes) have 64 to 85% of their work in a trunk of 50 to 120 heavy columns, each of which reads thousands of leaves: subtrees alone save nothing there, ESpice's pipelined tail does. One rule replaces both: chunks of units in step order, each waited for by who reads it.

**2026-12-22, campaign, both paths.** On a card: closed, priced: independent subtrees leave the trunk's chain; a factor alone would have to fit in 152 levels to match a round's whole solve on an H100, and logic_10k has 490. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Independent subtrees of the elimination tree go to different cores; the trunk is pipelined.
- **Reasoning.** On our thin transients minimum degree's tree is a path: 1,089 levels for 1,094 unknowns, nothing is independent. On the mesh whole fronts stop at 2.2x. A checkpoint of the build was reverted.
- **What it assumed.** Thin circuits and one mesh. ESpice's own subtree lanes on 38,000-unknown logic scale 1.6 to 2.8x of 8.
- **Lesson.** FIDELITY listed it as missing and its plan counted 3x from it; counting the tree first would have shown a path.
- **What would improve or reopen it.** Real designs under nested dissection have wide trees: include it in ES-N1's test.
- **Evidence.** [r5 solver](../sources/r5/solver/REPORT.md#short-answer), [PLAN](../sources/lead/PLAN.md#not-built-and-why), [ESpice 09](../sources/espice/09-after-the-levers.md#class-1-thick-factors)

### lin-slot-tape Flat slot tape for thin factors (W5): DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, measured: as D-K6a: 102 to 149 ns a dependent step on a card against 0.84 to 1.03 on a core.

- **What it is.** Record the scalar replay as a flat list of slots so that a thin column has no per-column overhead.
- **Reasoning.** It was the plan's answer to 8 to 20 ns a pair. The same prototype showed lanes giving 2.9 to 5.0x, so the tape survives only as SO5's scalar groups.
- **What would improve or reopen it.** Circuits under 32 unknowns, which SO6 refuses: 0.84 against KLU's 1.61 us at 54.
- **Evidence.** [r5 solver S1](../sources/r5/solver/REPORT.md#s1-thin-factor-by-isomorphic-lanes-lanesh-thinc), [FIDELITY §3](../sources/lead/FIDELITY.md#3-ordered-work-list)

**2026-12-28, research path "small".** Reopened by its own condition, under 32 unknowns, as a part of [small-flat](02b-assembly-and-reductions.md#small-flat-one-circuits-iteration-as-one-flat-list-taken-planned-under-32-unknowns-its-line-missed-at-32-and-37).

### lin-pointer-reload Copy slice headers and fix the lane count in the column walk: TAKEN

**2026-12-23, built** with `sv-by-value`, which holds the numbers.

- **What it is.** The replay passes structs by pointer, so stores of f64 may alias their slice headers and the compiler reloads them for every pair.
- **Reasoning.** Ten lines for 1.2x on the scalar thin path, about 1% of `tran_post_2k`. Not found in the plan's items; SO5 takes the largest users.
- **Lesson.** Look at the disassembly of the innermost loop of every kernel once.
- **What would improve or reopen it.** Apply when `replay.zig` is next touched.
- **Evidence.** [r5 audit-linear §3](../sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost)

### lin-alignment 64-byte planes, huge pages past L2: OPEN

- **What it is.** Allocate L, U and work planes on cache-line boundaries; ask for 2 MB pages only for planes that leave L2.
- **Reasoning.** glibc returns blocks 16 bytes past a line, so every 64-byte vector crosses one. Huge pages gave the thin factor of 110,000 unknowns 1.03 to 1.26x and nothing elsewhere.
- **What it assumed.** A VM without counters.
- **What would improve or reopen it.** Batches make planes W times larger, so both effects grow. Planned with the arenas.
- **Evidence.** [r5 audit-linear §3](../sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost), [r5 audit-linear §4](../sources/r5/audit-linear/REPORT.md#4-prefetching), [PLAN](../sources/lead/PLAN.md#step-2-what-is-left-around-the-model). Code: PLAN step 2, step 4.

### lin-packed-divide Packed divide and packed triangle around the tile: OPEN

- **What it is.** Divide a finished column by its pivot eight entries at a time; run the small triangle in vectors.
- **Reasoning.** The rectangle is at peak, so what is left is outside it. Bits stay equal.
- **What would improve or reopen it.** Together with relaxed supernodes, which move pairs from the triangle into the rectangle.
- **Evidence.** [r5 audit-linear §3](../sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost), [PLAN](../sources/lead/PLAN.md#step-4-the-linear-solver). Code: PLAN step 4.

### lin-relaxed-exact Relaxed supernodes in the exact factor: TAKEN (in dense fronts; the core's tiles not timed)

- **What it is.** Merge small supernodes, storing a few explicit zeros, so that more pairs fall in full tiles.
- **Reasoning.** ESpice and K12 refused it because `x - 0*u` can flip a signed zero and carries NaN. It was then built and measured, and is not used; the commit says so and gives no number. FIDELITY judged the sign of zero harmless if logged once. The multifrontal prototype gained 1.16x by going from 2,910 to 1,337 supernodes.
- **What it assumed.** That a changed sign of zero breaks an oracle. The planner's class `rounding` exists for this.
- **Lesson.** Built, measured, and the number was not written down.
- **What would improve or reopen it.** Next: time the mesh replay with the `relax.zig` of 4a8c04c9 at growth 1.1 and 1.3. Kill under 1.05x.
- **Evidence.** [ESpice 10 §3.4](../sources/espice/10-device-lu-chain.md#34-shortening-the-chain-and-keeping-the-loop-on-the-device), [DECISIONS K12](../../DECISIONS.md#depth-ordering-supernodes-solve-forms-the-factor-cache-plan-phase-4a), [FIDELITY §3](../sources/lead/FIDELITY.md#3-ordered-work-list). Code: gone from the core since 26 December 2026, for nobody called it.

**2026-12-22, campaign.** Timed at last, in the campaign's dense fronts and not in the core: f64, unsymmetric, one Intel core alone, the variants in turn. Merging until a supernode holds a tenth of explicit zeros makes 10 to 18% more products and 3.6, 1.8 and 1.3 times faster factors on `mgmt_protect`, `logic_10k` and `digital_pll`. Merging further loses again (482, 7.2, 2.5 ms). Fronts gain more from it than tiles can, since each front also costs its assembly, so the line on the core's own replay still has to be run. Where Y5c holds, factors are 6 to 9% of the linear part. [report](../../../research/campaign/matrix/REPORT.md).

### ES-dense-small Dense LU for tiny circuits: DISCARDED

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). Even with the better dense kernel, ESpice's: 3.6 us at order 32, against 0.9 for its own sparse factor of `sram_100`'s 34 unknowns and 0.7 for our lanes. 11,000 pairs against 353.

**2026-12-22, campaign, both paths.** On a card: closed, priced: a card's factor costs 8.3 ps a pair and lane on an H100 (measured), and at 25 unknowns the dense form has several times the pairs, since 80% of the matrix is zeros. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Skip the index work and factor the whole small matrix densely.
- **Reasoning.** Circuit matrices of 25 unknowns are still 80% zeros, so the arithmetic grows faster than the overhead shrinks.
- **What it assumed.** One matrix, AVX2. In a batch both forms run one entry a vector, so the ratio is the pair count and sparse still wins.
- **What would improve or reopen it.** None at these fills.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase). Code: `dense_lu.zig` stays as a pin.

### lin-codegen Generated straight-line solver per circuit: OPEN: re-judge

**2026-12-22, campaign, both paths.** On a card: closed, counted: by its own line, index loads under 15% of the time: with 28 steps of a value side by side an index is 0.6% of the bytes of a product.

- **What it is.** Emit machine code for one circuit's factor and solve, with every position a constant.
- **Reasoning.** Published results reach parity with KLU at 77 unknowns and lose at 125, on an unpivoted solver that went unstable. The plan closed it by set-up cost on the thirteen cases.
- **What it assumed.** Runs of milliseconds. A Monte Carlo of a day or a card kernel compiled once repays 0.4 s easily, and the SO5 tape is already half of it.
- **Lesson.** Closed for short runs, not in general.
- **What would improve or reopen it.** Only above about 10,000 refactors per topology, or for a card, where index bytes are what binds. Kill if the tape's index loads are under 15% of the time.
- **Evidence.** [PLAN](../sources/lead/PLAN.md#not-built-and-why), [ESpice 07](../sources/espice/07-prior-work.md#published-numbers)

### ES-C8 Reorder when pivots drift off the diagonal: DISCARDED (the disease is mild and the cure is worse)

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). Nothing to reorder on these: neither program refused one reused pivot. `development` keeps the reorder behind a judge that factors both ways; it never ran here.

**2026-12-22, campaign, both paths.** Run with ngspice's solver and two more factors beside every pivoted one. **The disease:** 1.10 to 1.54x of the order's pairs on rings, logic and a mesh, 2.05x on one factor of a shuffled mesh, just over the line of 2; none in any transient. The 14x of ESpice came from a continuation ladder that starts no longer climb. **The cure** permutes the chosen pivots to the diagonal, and that costs the matrix its symmetry: minimum degree on A + A' then sees more than there is, 12 times the pairs on `op_mesh_1k`, 1.7x on `logic_10k`. So its own line let it live and its remedy closed it. [counts](../../../research/campaign/last/logs/pivots.txt).

**Settled 2026-12-22 (check): `never tested`.** Lanes disagreed (linear: closed: argued; gpu: closed: measured). Measured in ESpice (42.2 to 30.3 s on one deck of four), nothing like it in the core. Matching on the diagonal first does not replace it: matching looks at the pattern, this at pivots the operating point's values pushed off.

- **What it is.** When a pivoted factor fills past 1.3 times the ordering's count, order again with the chosen pivots on the diagonal and factor once more.
- **Reasoning.** During a continuation ladder threshold pivoting left the order and one factor went from 156 M to 2,185 M pairs. ESpice built it, saw 1.4x on one deck and never finished the verdict. Our core has no fill cap and no reorder (K6 lists both as left out).
- **What it assumed.** A cold ladder. The torn start and the wave order avoid most ladders now.
- **Lesson.** Left out on the ground that none is needed for a correct factor.
- **What would improve or reopen it.** Next: log pairs of every fallback against the ordering's count on the busy set's operating points. Build if any exceeds 2x.
- **Evidence.** [ESpice 04 C8](../sources/espice/04-levers-cpu.md#c8-the-operating-point), [ESpice 18](../sources/espice/18-lever-verdicts.md#verdicts), [DECISIONS K6](../../DECISIONS.md#the-sparse-lu)

### es-subtree-chunks Chunks of a parallel replay cut by subtree: OPEN

- **What it is.** ESpice hands a worker whole subtrees of the elimination tree; ours hands out chunks of equal work.
- **Reasoning.** It is worth 0.15 ms of a factor, and a run that holds its factor makes only a few.
- **What would reopen it.** A circuit that factors at every step on many cores.
- **Evidence.** [race](../../../research/espice/README.md).

### ES-N9 Pivoted full factors on every core: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed: fresh pivoted factors belong to the start of a run, on the host; none is left on twelve of thirteen cases, and a card inverts blocks without pivots.

- **What it is.** Run independent subtrees of a fresh pivoted factor in parallel.
- **Reasoning.** ESpice postponed it until C8 had cut the number of such factors and then deleted the switch unbuilt. Pruning, resume and better starts have since cut ours to none on twelve of thirteen cases.
- **What it assumed.** A ladder of tens of full factors.
- **What would improve or reopen it.** A large design whose first factor takes seconds: then the subtree plan of ES-N1 serves both.
- **Evidence.** [ESpice 09 N9](../sources/espice/09-after-the-levers.md#n9-the-operating-points-full-factors-on-every-lane), [ESpice 18](../sources/espice/18-lever-verdicts.md#unbuilt-levers)

### ES-BTF Block triangular form kept through the factor: DISCARDED (one block holds the circuit, the supplies out as well)

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). The condition above is answered: with the supplies out of the matrix the blocks were counted again. One block on eight of twelve decks; `logic_10k` 16 with 5,188 of 5,222 unknowns in one, `logic_1k` 5 with 517 of 523, `ring_10k` 186, one a ring. *Why it gives nothing:* a transistor's gate capacitance couples both ways, so signal flow alone cuts nothing in a transient; where the circuit does fall apart, minimum degree and the lanes find that by themselves.

**2026-12-22, campaign, both paths.** On a card: won there as a preconditioner: the blocks that are not in the matrix are in what stands for it: 3,000 blocks of at most two unknowns on logic_10k, solved side by side (cg-couple). Kept exact there is one block, as on the CPU.

- **What it is.** Tarjan's strongly connected blocks, factored one by one, off-diagonal blocks only multiplied.
- **Reasoning.** Supplies and coupling tie the whole circuit together. ASIC_100k: one block holds 99.5% of the unknowns.
- **What it assumed.** Full Jacobians with supply unknowns.
- **Lesson.** The same census is false of a *preconditioner*: with mesh and gate capacitors removed the blocks have 92 unknowns at most (N3).
- **What would improve or reopen it.** Source elimination removes the supply nodes of an ideal-rail pre-layout circuit. Count the blocks again after it: a one-way logic chain without coupling could then be thousands of small blocks, which is lane work.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase), [r3 netlists §4](../sources/r3/netlists/REPORT.md#4-orderings-fronts-and-depth-h--10-ps-real-2-ps-replica-m)

### lin-levels-host Level-scheduled refactor over threads: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, priced: one launch a level is 490 launches for a factor of logic_10k, 1.6 ms on an H100, against 0.51 ms for the round's whole solve. Arithmetic: [shares](../../../research/campaign/paths/shares.txt).

- **What it is.** Fork and join once per level of the elimination order.
- **Reasoning.** Superseded there by subtree lanes; Basker measures barriers at 11% of time against 2.3% for flags.
- **What it assumed.** Barriers of tens of microseconds. At 0.9 us and 11 levels (SO5) one fork a level is thinkable from about 50,000 unknowns.
- **What would improve or reopen it.** As r5-S2.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase), [r5 solver §2](../sources/r5/solver/REPORT.md#2-what-the-published-solvers-do-that-the-plan-does-not)

### lin-glu Right-looking updates with float atomics (GLU): DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, measured: its sums come in another order each run and Newton did not converge; it was only ever a card's method.

- **What it is.** Push each column's update into later columns from many threads at once.
- **Reasoning.** Sums arrive in a different order every run, so bytes differ between runs and the stamp was not reproducible enough for Newton.
- **What it assumed.** A card. No change of cost repairs it.
- **What would improve or reopen it.** None: the determinism rule stands.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase), [ESpice 10 §4](../sources/espice/10-device-lu-chain.md#4-the-bitwise-rule)

### lin-reciprocal Reciprocal or Markstein pivots: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, measured there: the reciprocal was 12% faster and not bitwise, the bitwise form 5 to 7% slower, both on a card (ESpice). The rounding rule that decided it is gone, and the card's loop multiplies by one reciprocal a block of two already.

- **What it is.** Multiply by one stored reciprocal instead of dividing each entry.
- **Reasoning.** The first breaks the byte rule, the second costs more than it saves.
- **What it assumed.** Bits tied to a host that divides. SO5 has its own bits already and multiplies by the reciprocal.
- **What would improve or reopen it.** Decide together with ES-N2: if all fixtures move once for FMA, take the reciprocal in the same step.
- **Evidence.** [ESpice 07](../sources/espice/07-prior-work.md#closed-in-this-codebase), [ESpice 10 §4](../sources/espice/10-device-lu-chain.md#4-the-bitwise-rule)

### lin-hylu Kernel chosen per supernode from symbolic counts (HYLU): DISCARDED (a mix is built; more of it touches 2% of a run)

**2026-12-22, campaign, both paths.** The count it asked for: on six real patterns 70 to 74% of the columns stand alone, with 1.4 to 9% of the pairs and 17 to 28% of the entries; supernodes of 8 and more hold 60 to 97% of the pairs. A mix of kernels is therefore right, and is what `tile.pays` with its fall-back to runs does. A finer choice works on the factor's 0.5 to 2.4% of a run. [counts](../../../research/campaign/last/logs/blocks.txt).

- **What it is.** Row by row, supernode by row and supernode by supernode kernels, picked per block.
- **Reasoning.** We pick one path per factor: tiles when `tile.pays`, else runs or columns. Tiles already fall back to runs outside themselves, so most of this is taken; extracted designs, with half their work in wide fronts and thousands of thin columns, are where a mix would show.
- **What would improve or reopen it.** Next: time per class of column on a real pattern. Kill if thin columns are under 10% of the time.
- **Evidence.** [r5 solver §2](../sources/r5/solver/REPORT.md#2-what-the-published-solvers-do-that-the-plan-does-not), [ESpice 10 §3.1](../sources/espice/10-device-lu-chain.md#31-circuit-matrix-lu-column-level)

### lin-symbolic-large Cheaper symbolic step on large designs: TAKEN

- **What it is.** The symbolic step lays the factor out entry by entry with a depth-first walk; its cost follows the pairs, about three refactor pairs each.
- **Reasoning.** An unreported log of the ordering builder shows the walk at 26 s on `housekeeping`, where the nested dissection ordering itself takes 1.1 s. That is before symmetric pruning, which halves it (1.84x to 2.47x). An elimination-tree symbolic step needs time in proportion to nnz(L), 26 M entries here: well under a second.
- **What it assumed.** Circuits of 4,000 unknowns, where it is 0.6 to 7 ms.
- **Lesson.** The log was never entered in BENCH. It is copied beside this file.
- **What would improve or reopen it.** Next: column counts and structure from the elimination tree of A + A^T (as round 4's `symb.c` does in 0.1 s), with the walk kept as oracle. Kill if the pruned walk is under two refactors.
- **Evidence.** [log](../ordering-counts-linear.tsv), [r5 audit-linear §3](../sources/r5/audit-linear/REPORT.md#3-the-fails-by-cost), [r4 bigdesigns §1.3](../sources/r4/bigdesigns/REPORT.md#13-counting). Code: `sparse_lu/symbolic.zig`.

**2026-12-22, campaign (machine).** Take. 1.0 to 1.3 ms by the elimination tree against 9.6 to 10.9 by the pruned walk, on two layouts; equal column by column (timed). For extracted layouts: the pruned walk is five refactors there, against its line of two. On 10,000 transistors without wires the structure is 0.5 to 14 ms, 2 to 12% of the symbolic step. The largest layouts were not run. [report](../../../research/campaign/machine/REPORT.md)

### core-K6 ESpice's remaining factor safeguards: OPEN

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). Row-scaled second chances, made-up pivots, the cap and the probe were never called on twelve patterns: both tests of a reused pivot, ours at 1e-3 of its column on every replay and ESpice's at 1e-12 with a probe solve behind it, passed every matrix. *What theirs buys:* a pivot that has faded under 1e-3 is kept if one trial solve is good, where ours pivots afresh, 2 to 4 times dearer than ESpice's (`sv-pivot-panels`). It costs a scan of L a replay. Residuals are alike, 1e-16 to 3e-14.

**2026-12-22, campaign, both paths.** On a card: cannot exist there: the safeguards belong to a pivoted factor, and a card has none; a floating node is found on the host before the loop starts.

- **What it is.** Row-scaled second-chance pivots, fabricated pivots for void unknowns, a cap on fill after re-pivoting, and a probe of the solve after a replay.
- **Reasoning.** Left out because none is needed for a correct factor. Two of them carry accuracy numbers of their own, which the owner's rule keeps out; the fill cap and the scaled pivot do not.
- **What it assumed.** Well-posed circuits.
- **Lesson.** A list of omissions with one shared reason hides the ones that matter.
- **What would improve or reopen it.** Floating nodes and badly scaled decks: run ESpice's singular and near-singular corpus decks through the core.
- **Evidence.** [DECISIONS K6](../../DECISIONS.md#the-sparse-lu)

### ONV Refactor through a work buffer, never inside the zeroed L+U: TAKEN

- **What it is.** Values are gathered into a small per-worker buffer, eliminated there and only finished entries stored.
- **Reasoning.** US 9,170,836 (NVIDIA, shown as active) claims refactoring by writing the permuted matrix into the zeroed pattern of the earlier factor and eliminating in place, with a SIMD claim. The lane prototype did exactly that. The buffer avoids that intermediate matrix at almost no cost. Not legal advice.
- **What it assumed.** Only one claim set was read. US 9,449,129's text was never fetched.
- **Lesson.** The patent was found after the prototype, by the author's own search.
- **What would improve or reopen it.** Read 9,449,129.
- **Evidence.** [r5 solver §7](../sources/r5/solver/REPORT.md#7-patents-to-know-about-not-legal-advice), [r5 check §2](../sources/r5/check/REPORT.md#2-solver-s1-and-s6), [DECISIONS O-NV](../../DECISIONS.md#the-linear-solver-plan-step-4), [PLAN](../sources/lead/PLAN.md#binding-rules). Code: `sparse_lu/tile.zig`, branch `factor` `lanes.zig`.

### lin-learned-order Learned orderings and preconditioners: DISCARDED

**2026-12-22, campaign, both paths.** On a card: closed, counted: up to 13.6% less fill on graphs of 100 vertices; entries are not what waits there, levels are, and the card's loop has no order of the whole matrix.

- **What it is.** A neural network proposes the elimination order (ReFill) or a flexible preconditioner (Chen 2024, trained per matrix).
- **Reasoning.** The published evidence stops at toy sizes, has no comparison with nested dissection visible, and trains per matrix.
- **What would improve or reopen it.** A thick pattern solved a million times. Trying seeds (`lin-many-orderings`) is the cheap version.
- **Evidence.** [r3 crossfield §3](../sources/r3/crossfield/REPORT.md#3-leads-examined-one-line-each)

### ES-ticket Columns by ticket, one wait a column: DISCARDED (its form in chunks is SO11)

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). *The idea.* No tree and no levels: columns are numbered in dependency order, so workers may take them one by one and wait only for what they read. *Ours* deals tiles in chunks of at least 2,000 pairs by the same rule. *Measured* (us on 1, 2, 4, 8, 16 cores): `digital_pll` 3,989, 2,989, 1,730, 1,422, 1,732; `logic_10k` 15,870, 12,480, 7,563, 7,809, 6,810; `sram_10k` 213, 290, 249, 368, 632; `logic_1k` 36, 44, 41, 113, 276. Ours: 1,562, 923, 606, 636, 958; 5,268, 2,785, 1,872, 1,907, 2,158; 206, 126, 73, 134, 87; 37, 28, 23, 23, 23. *Why it loses:* a finished column is a flag that another core must fetch, 50 to 100 ns within an L3 and several times that across two, and a column of `sram_10k` is 72 pairs, 60 ns. It also works in tables of 4 bytes a pair and a second copy of L and U, copied back after every factor. *What it gave us:* the rule itself, which needs no elimination tree and treats leaves and trunk alike.

**Reopen.** Cores that hand a line over in a few cycles; on a card it is the form ESpice's kernel has (`CORE-LEVEL`).

### ES-tridiag Thomas solver where the matrix is tridiagonal as numbered: DISCARDED

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). *Ours* reduces such a chain by independent sets: a third of the rows at once, then a third of the rest, four rows an instruction. *Measured:* 47.8 us against 55.5 and 108 against 122. *Why Thomas loses though it does a third of the operations:* every step needs the quotient of the one before it, so 11,000 divisions stand in one chain, 20 cycles each, twice. *Where it is better:* set-up and first factor, 0.1 and 0.3 ms against 2.7 and 6.3, which is 1% of the one run and 4% of the other. It asks for a deck numbered along its one wire: a branch or a shuffled name ends it.

**Reopen.** Many short solves of new chains, one matrix each.

### ES-pair The scatter loop two entries at a time by hand: DISCARDED (it helps where we use tiles)

**2026-12-23, against ESpice, Zen 2** ([research/espice](../../../research/espice/README.md)). *Measured by taking it out of ESpice:* 4 to 13% slower on columns of tens of entries, the same or 4% faster on the short ones it was written for. *Why:* on Zen 2 the scatter is bound by its loads and stores, two and one a cycle; pairing halves the loop's own branches, which count only where the loop runs long. *Ours* sends long columns to tiles, and the solve, the one place left, moved within the noise.

### core-K26 A pivot under `pivtol` that carries digits is taken: TAKEN

- **What it is.** Where no candidate of a column passes `pivtol`, the lane is factored again with no floor, and the factor stands only if the matrix keeps digits: `A x = w`, with `w` each row's sum of magnitudes and signs drawn once, stays under 1e12 in every unknown. The result names the unknown.
- **Reasoning.** Size cannot tell a floating SOI body (1e-16 S, a sound row) from a floating node (a row of rounding). ngspice takes the largest entry left and warns, so it answers for both. Digits tell them apart whatever the scale: a floating island gives 1e13 and more at every conductance from 1e-15 to 1e6 S.
- **What it assumed.** That such lanes are rare: each iteration of one costs two solves more. Every other lane runs the code it ran before.
- **What was tried first and failed.** A row judged by its own size: 1e-2 S and 1e-10 S in one island leave 1e-8 of the small one's row, which looks sound.
- **What would improve or reopen it.** A circuit refused by it that has an answer. The held factor takes no such circuit at all.
- **Evidence.** 180 islands, 115 refused, none wrongly; BSIM3SOI-DD within 0.1% of ngspice in operating point, AC and transient (`tests/soi_body.zig`); 15 decks with the same bytes. Its apparent 2% of time was [where the code lay](../lessons-machine.md). [DECISIONS K26](../../DECISIONS.md)
