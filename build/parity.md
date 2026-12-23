# Task brief: `parity` (fix what the ngspice comparison measured)

Read /home/claude/work/build/SHARED.md first and follow it exactly (including the "Worktrees" section); read the owner's skill files it lists, above all `dod/data-oriented-design`, `dod/simd-loops`, `hardware/spice-engine`; then in the repository `research/vs-ngspice/REPORT.md` in full (your specification), `docs/BENCH.md`, `docs/DECISIONS.md` (V3, the C-, T-, SS-, RM- and ML-series), `docs/REQUESTS.md` (31 above all), and the code each item names.

The owner wants the core to beat ngspice by 3x across all cases on a multi-threaded SIMD CPU. A separate audit is planning the larger work; you fix now the four losses the comparison measured and attributed, each with its evidence, and re-measure with the comparison's own harness (`research/vs-ngspice/compare.py`, `driver.zig`, `build.sh`, one command per case in its report).

## The items

1. **One device evaluation too many per accepted transient step** (finding 1, +40% in transients). ngspice accepts a step on the evaluation of its last Newton iterate; find where the core evaluates every device once more (commit, state, charges, the dense output, the LTE estimate, the bypass key) and remove it without changing any result: every transient fixture against ngspice keeps exactly ngspice's points, rejections and iterations, and every bitwise test holds.
2. **DC sweeps start every point cold** (request 31, decision SS5; 0.10-0.21x of ngspice). Each sweep point starts from the previous point's solution, as ngspice does, with a first-order predictor where it pays; points go to workers as contiguous segments, each warm-started along its segment, so the sweep is also parallel. A warm start changes the Newton path, so the answer is equal within the tolerance, not bitwise: register it as a tolerance-class lever under the accuracy contract (decision 6.1; ngspice does the same), keep the cold path for `reference`, and test that each point is within the solve tolerance of its cold solution and that iteration counts drop.
3. **The planner and the operating point** (findings 2 and 3): the planner chose the wave-order start (P4) on the mesh, where the standard ladder is 1.4x faster: fix the rule with the features that decide it (measure on the comparison's circuits and the bench), not by special-casing the mesh. With the ladder pinned, the core gives up on plain Newton after 2-3 iterations where ngspice takes 26: find the cause (the comparison only guessed) and fix it so the first rung runs ngspice's iteration limit.
4. **Symbolic cost** (finding 4): 69 of 250 ms of the 10k-transistor operating point. Find what in the symbolic step (pattern, ordering, supernodes, schedules, the factor cache's keys) costs that, and cut it; nothing done once per topology may run per query.
5. **AC frequencies across workers**: the comparison's AC cases run 0.73x on 100 transistors on one worker; frequencies are independent, so split them across workers as segments (bitwise equal to one worker), and cut the per-frequency fixed cost.

## Measuring

Before and after for every item, with the comparison harness on this machine: 7 fresh runs per case, interleaved, median and spread, load at the time, 1 and 2 workers. This machine's two vCPUs appear to share one physical core, so 2-worker gains here are a floor; say so. Update `research/vs-ngspice/REPORT.md` with a new "After the parity fixes" table and `docs/BENCH.md`.

## Ownership and hand-back

Work in a worktree: `git -C /home/claude/work/circuit-core worktree add ../cc-parity -b parity main`. Owner rules: the device interface does not change; owner rule O-TI; tests print nothing when they pass; every gate green (`python3 -m ziglang build`, `build test` also with `-Dprobe=true`, `build test-slow`, `build bench -Dprobe`, the style check). The `fidelity` auditor reads the repository at the same time; it changes nothing. One heavy build at a time; `-j1` for heavy builds; check `free -m` first. Hand back at most 300 words: each item's cause, fix and measured effect, the new ratio table against ngspice, and the commands that pass.
