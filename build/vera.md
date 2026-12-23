# Task brief: `vera` (production-model evaluation at the research's cost: work package W11)

Read /home/claude/work/build/SHARED.md first and follow it exactly (including "Worktrees"); read the owner's skill files it lists, above all `dod/data-oriented-design`, `dod/simd-loops`, `hardware/spice-engine`. Then /home/claude/work/build/FIDELITY.md (rows 2, 22, 34, 35; packages W11, W7, W13), round 4's evaluation measurements (/home/claude/work/r4/*/REPORT.md: the dual `evalQ`, values-only 0.56-0.62, sorted batches 1.9-2.7x at width 4 once `ddx` is per point, 16-19% of time in divides), and in the repository `docs/DEVICE_INTERFACE.md` (all of it, §7 above all), `src/device/contract.zig`, `src/device/vera_map.zig`, `src/vera/`, `src/kernel/library.zig`, `docs/DECISIONS.md` (M-, ML-, RM5, RM6 and 22b), `docs/REQUESTS.md` (29, 44 and every VerA request), `research/vs-ngspice/REPORT.md`.

## The owner's decisions (binding)

- **VerA may be changed.** VerA is the owner's repository (github.com/OpenFAT/VerA, pinned by the core at commit 0bc0092b345e7b87977e7240660ce6767ea78367). Work in a local fork: `git clone /home/claude/scouren/vera /home/claude/work/vera-fork` (check that commit is present; if the local clone lacks it, fetch it from GitHub), branch `core-requests` from 0bc0092. Never push anywhere. VerA's own standards and tests apply to every change there (read its AGENTS.md or equivalent and keep its test suite green).
- **The device interface gains exactly two things: a cold-start `seed` (ngspice's MODEINITJCT junction start) and the device's DC pattern** (which outputs depend on which terminals at DC, so the wave-order start P4 builds its DC graph without its two probe evaluations, decision 22b). Add them to `src/device/contract.zig` and `docs/DEVICE_INTERFACE.md` as the owner's interface, in its own terms, not shaped to VerA's internals; nothing else in the interface changes. Every other mismatch goes through the temporary mapping (`src/device/vera_map.zig`). Hand-written devices (diode, mos1 and the rest) fill both.
- The comparator is stock ngspice 45.2 with OpenMP on, at the same core count; owner rule O-TI stays binding.

## The work

1. **VerA: `ddx` per point** (V6), so a batch of lanes evaluates with one call and `batch_ok` holds for production models; then **sorted batches** in the core (`kernel/library.zig`): lanes grouped by model card and region at width 4 and 8 (AVX-512), width 1 staying the bitwise oracle of every width.
2. **VerA: one divide per `div`** (V20) and **derivatives without full dual lanes** where the generated code can carry symbolic or forward-mode derivatives at lower cost; values-only evaluation where the caller needs no Jacobian (the residual-only entry, brief 4.4). Each change bitwise-equal to today's VerA output, or, where reassociation makes that impossible, within the finite-difference oracle and registered as a tolerance-class lever with a DECISIONS entry.
3. **VerA: emit `seed` and the DC pattern** for every model the core maps (the default set bsim4va, psp103, diode, mos1, and the `-Dmodels=all` set), and the core uses them: Newton's junction start (C6, finding 3 of the comparison: plain Newton with the ladder pinned gives up after 2-3 iterations where ngspice takes 26-30), and P4 from the DC pattern (W7's evaluation count; RM5, RM6).
4. The core depends on the fork through a path dependency on your branch only; record the fork's commit in `build.zig.zon` comments and `docs/DECISIONS.md`. At the end, write the fork's changes as a patch series (`git format-patch 0bc0092..core-requests -o /home/claude/work/out/vera-patches/`) and a bundle, for the owner to push to VerA himself.

## Measuring

Per-evaluation ns for BSIM4 and PSP at DC and in a transient, width 1, 4 and 8, against ngspice's C BSIM4 (as the comparison measured it); then the comparison's cases with its harness (`research/vs-ngspice/compare.py`, 7 interleaved runs), above all `op_chain_100`, the transient chains and `op_mesh_1k`. Add a `docs/BENCH.md` section and DECISIONS entries.

## Ownership and hand-back

Worktree: `git -C /home/claude/work/circuit-core worktree add ../cc-vera -b vera main`. You own `src/device/`, `src/vera/`, `src/kernel/library.zig`, the VerA fork and `build/models.zig`. Other builders at the same time: `parity` (transient evaluation count, warm sweeps, the P4 rule, symbolic cost, AC across workers), `factor` (src/linear/sparse_lu/), `ordering` (nested dissection, N2, B5 admission), and `multicore` (measuring on Modal; changes no code). Merge `main` whenever the lead says a builder has landed, and before you hand back.

**The machine.** 2 vCPUs, about 7.5 GB, several builders. Every compiling build or test (the core's and VerA's) goes through the shared lock: `flock /home/claude/work/build/heavy.lock <command> -j1`. Check `free -m` first. Do not use Modal or any GPU.

Owner rules: tests print nothing when they pass; every gate green in the core (`build`, `build test` also with `-Dprobe=true` and `-Doptimize=ReleaseFast`, `build test-slow`, `build bench -Dprobe`, `build test-release -Drelease`, `-Dmodels=all` builds, the style check) and VerA's own suite. Hand back at most 300 words: each VerA change and its measured effect, the two interface additions, per-evaluation ns against ngspice's C BSIM4 at each width, the comparison's ratios that moved, the patch series' path, and the commands that pass.
