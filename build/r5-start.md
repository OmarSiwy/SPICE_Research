# Builder `start`: plan step 3
Common brief: `R5-COMMON.md`. Specification: `/home/claude/work/r5/timeloop/REPORT.md` section 2.2, `/home/claude/work/r5/small/REPORT.md` S4 and Sweeps, `/home/claude/work/r5/runtime/REPORT.md` R4 and R5, corrected by the check's sections 3 and 4. Worktree that exists: `/home/claude/work/cc-parity` (branch `parity`, already merged into `audit`): reuse it, `git merge audit`, so its cache is warm; name the branch `start` (`git switch -c start`).
In this order, landing each when green:
1. The torn-rail start for supply meshes, with each node of a resistive net taking the source nearest by resistance, through the core's own wave-order pass, with the fall-back to the ladder; oracle: the check's drop table (7 to 341 mV), `op_mesh_1k` in at most 5 iterations.
2. The memo of solved stages (used only as a start; Newton still accepts or refuses).
3. The DC pattern without capacitors for operating points and sweeps, as cover.
4. Sweeps: the segment length, the early fall to the wave-order start when a warm point fails, and why the parity branch meets a failing point that `small`'s prototype never met.
Replay along sweeps comes later with item 1C; leave room, do not build it.
You own `src/operating_point/`, `src/analysis/{op,dc}.zig`, `src/solver/nonlinear/{wave_order,continuation}.zig`, and the P4 rule in `src/plan/`. `kernel` is changing the device stage below you and the DC pattern of devices: use today's until it lands.
