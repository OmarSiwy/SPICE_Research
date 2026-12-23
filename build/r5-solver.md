# Builder `solver`: plan step 4
Common brief: `R5-COMMON.md`. Specification: `/home/claude/work/r5/solver/REPORT.md`, corrected by the check's sections 2 and 5, and `/home/claude/work/r5/audit-linear/REPORT.md` section 3. Worktree that exists: `/home/claude/work/cc-factor` (branch `factor`, a checkpoint with an unfinished `parallel.zig`: the plan closes the parallel factor, so drop it; keep the tiles and relaxed supernodes). Merge `audit` first.
In this order, landing each when green:
1. Matching on the diagonal first, so cost does not depend on node order (oracle: 100 shuffled numberings of the mesh and the RC transient give the same answer within tolerance, and pairs within 1.3x of each other).
2. Fresh pivoted factor: symmetric pruning, resume at the failing step; and count why pivots fail against ngspice's rule (`klu_refactor` tests nothing) before deciding whether to loosen `pivrel` on a reused pivot.
3. The thin factor in lanes (`lanes.zig`): independent-set ordering, levels from L **and** U, values through a per-worker buffer (rule O-NV), admission by counts that does not refuse the 54-unknown cases.
4. Lane groups: 64 lanes an entry for wide batches; planes 64-byte aligned; pointer reloads out of the thin inner loop; the tiles' packed divide.
5. One segment driver for AC, noise, S-parameters and AC sensitivity; planes kept per worker.
6. Harmonic-balance transforms, shooting's many right-hand sides, the dense kernels.
You own `src/solver/linear/`, `src/small_signal/`, `src/analysis/ac.zig`, `src/periodic/`; coordinate through the lead for `noise.zig`, `sp.zig`, `sens.zig` and `pss.zig`, which `base` is fixing first.
