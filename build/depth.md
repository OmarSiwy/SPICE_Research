# Task brief: the `depth` builder (plan phase 4a: ordering, supernodes, solve forms, factor cache)

Read /home/claude/work/build/SHARED.md first and follow it exactly (including the "Worktrees" section); read the owner's skill files it lists, above all `dod/data-oriented-design`, `dod/simd-loops`, `dod/branchless` and `hardware/spice-engine`; then the build brief's sections 2.2, 2.5 ("Post-layout", "Depth", "Narrow precision", registered item 1), 2.6 and 4.6 (/home/claude/work/out/circuit-core-build-prompt.md), and in the repository `docs/ARCHITECTURE.md`, `docs/DECISIONS.md` (K-series, SS-series), `docs/BENCH.md`, `docs/TESTING.md`, and all of `src/solver/linear/` (the sparse LU, its symbolic step, replay, real and complex elements, the transposed solve), `src/plan/` and `src/run/`. If `research/bottlenecks/REPORT.md` exists on the branch `bottlenecks` (check `git log bottlenecks` from time to time), read what it says about factor and solve and adopt what fits.

The incumbent linear solver works: minimum degree, Gilbert–Peierls with frozen-pattern replay, lanes, real and complex. This phase makes it fit thick post-layout structure and wide lane batches, which the research says is where the LU binds (50–76% of wall on thick decks, real fronts 615–3,521 wide, depth 1,103–6,852 columns).

## What to build

1. **Nested dissection** (registered item 1, known gap `nested_dissection`): port ESpice `development:src/solver/nd.zig` (commit a5364cd, worktree /home/claude/scouren/espice-development) into the symbolic step. The ordering becomes a planner choice per block with three reported objectives (fill, critical-path depth, widest front); nested dissection on thick blocks, minimum degree elsewhere, chosen by the features the planner already reads. Close the known gap only when its check passes for real.
2. **Supernodes and a dense-front kernel**: detect supernodes (fundamental and relaxed, with a width cap, round 4's G1) in the symbolic step; give the numeric factor and replay a supernodal path in which the update of a supernode is a dense panel kernel (blocked, SIMD over the lane family where lanes exist, generic over the element type). The dense-front kernel sits behind one interface with the implementations the brief names: native f64 now; f32 for factors used only as preconditioners (precision role "preconditioner", never "answer"); the exact-product kernel (B3) only as a named known gap for FP64-poor cards. Results of the supernodal path equal the column path's within rounding, and its width-1 instantiation is the oracle of every wider one, bitwise.
3. **Solve forms** as a property of a factor (brief 4.6): frozen-pattern replay (today), a level schedule over inverted supernode blocks, and inverse products (the last two rounding-class), with the planner choosing by right-hand-side count and backend. On this CPU, measure where each pays.
4. **Factor cache and ownership per block**: an exact factor keyed by topology epoch, step size and block; a preconditioner factor carries its precision and a condition test; a block's factor is shared by all lanes or owned per lane, as the planner decides; the transient refreshes a factor only when its key changes.
5. **Planner and features**: the symbolic features (F, nnz(L+U), depth, widest front, share in wide fronts) per ordering and per block feed `place()`; the machine file gains the rows these choices need, with evidence labels.

## Tests (each names its oracle and is seen red first)

- Nested dissection: fill on a k×k grid against the known asymptotic and against minimum degree; on the bench's post-layout generators and on public circuit matrices if any are in the repository (round 4's `bigdesigns` lane used sky130 structure under /home/claude/work/r3/netlists/; small extracts may be committed as fixtures if their licence allows, otherwise generate equivalent structure), F and depth against an independent count.
- Supernodal factor and solve against the column path on random sparse matrices and on the bench circuits, real and complex; width N against width 1 bitwise; 1 worker against N, same bytes.
- Each solve form against replay within the stated rounding bound; the planner's choice by right-hand-side count is table-tested.
- Factor cache: a transient that changes step size refactors exactly when the key changes (a count-based test).
- Determinism and the bench's count rule.

## Bench

Measure before and after on every case where `factor` or `solve` binds (the post-layout thin and thick cases, the sweeps, the AC sweep), and add a larger thick post-layout case if nested dissection makes it affordable. Paste the reports into `docs/BENCH.md`; any speed-up you claim needs the bench to show it.

## Ownership and hand-back

You own `src/solver/linear/` (the torn-Krylov stub `torn_krylov.zig` stays a stub; the next builder fills it on top of your work), the symbolic features in `src/plan/` that you add, and their tests, bench cases and doc rows. The `modellib` builder may still be landing production models through `build.zig`, `src/vera/` and `src/device/`: stay out of those. Merge `main` before you hand back and rerun every gate. Hand back at most 400 words: what was built, the bench before and after, decisions to review, the commands that pass.
