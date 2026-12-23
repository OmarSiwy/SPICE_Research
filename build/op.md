# Task brief: the `op` builder (plan phase 1: operating-point robustness)

Read /home/claude/work/build/SHARED.md first and follow it exactly (including the "Worktrees" section); read the owner's skill files it lists; then read in the repository `docs/ARCHITECTURE.md`, `docs/DECISIONS.md` (V3 and the L-series above all), `docs/TESTING.md` (the known-gap table), `docs/BENCH.md`, `docs/REQUESTS.md` (request 15), `src/analysis/op.zig`, `src/solver/nonlinear/`, `src/run/` and the limit hook in `src/device/` and `src/kernel/limit.zig`.

Today an operating point is plain Newton with junction limiting. The 200-stage chain fails from a cold start (known gap `deep_chain_cold_start`, request 15); gmin and source stepping are the known gap `continuation_ladder`; a pinned `continuation` runs as plain Newton, its first rung (decision V3); nodesets are not supported. Close all of that.

## What to build

1. **The continuation ladder** for the operating point, as ngspice and ESpice run it: plain Newton first; then gmin stepping (a diagonal conductance from every node to ground, stepped down, ngspice's dynamic gmin with its retry and step growth rules); then source stepping (all independent sources scaled from 0 to 1, with ngspice's adaptive step). Sources to port, into this codebase's structure and standards: ESpice `main:src/solver/converger.zig` (commit 9578555, local clone /home/claude/scouren/espice) and the logic of ngspice `cktop.c` (source in /home/claude/work/r4/oracle/ngspice-src/src/spicelib/analysis/, read-only). Every rung uses SPICE's own options from `src/core/` accuracy (gmin, gminsteps, srcsteps, itl1, and so on), nothing of our own. Per lane: lanes climb the ladder independently with masks, and a lane that converges on a rung stops changing, so each lane stays bitwise equal to its run alone. The ladder reports, per lane, which rung converged and how many iterations each rung took; the probe's `converge` region counts them.
2. **MOS limiting** for the hand-written MOS models through the contract's existing limit hook (ngspice's `DEVfetlim` and `DEVlimvds`), the way junction limiting is already done. Do not change the device interface. Touch only the hand-written model files that need it under `src/device/models/` and `src/kernel/limit.zig`; another builder is adding production models through a separate mapping file at the same time.
3. **Nodesets**: an operating point accepts nodesets as data (node and value), applied as ngspice does (a first solve with the nodesets held through a conductance, then released), at a cost linear in the number of nodesets (round 4 measured ngspice spending 37 of 39 s of one SRAM operating point in nodeset handling; that must not happen here). Through the builder or the query's parameters, not a netlist.
4. **Wiring**: the planner's `continuation` choice now runs the real ladder (update decision V3); `deep_chain_cold_start` and `continuation_ladder` leave the known-gap table and `docs/TESTING.md` only when their checks pass for real; answer request 15.

## Tests (each names its oracle and is seen red first)

- The 200-stage chain from a cold start converges, and the bench's `cold_op_deep_chain` case runs and names a weakest region.
- A circuit plain Newton cannot solve but gmin stepping can, and one that needs source stepping, each against an independently computed answer (a reference run of ngspice 45.2 at /home/claude/work/r4/oracle/ng/bin/ngspice on an equivalent deck written by a committed generator script, using a model ngspice has that matches the hand-written one exactly, or a closed form), with the tolerance stated.
- Where plain Newton converges, the ladder never starts and the result is bitwise the same as before.
- Lanes: a sweep in which some lanes need the ladder and some do not; each lane bitwise equal to its run alone; 1 worker against N, same bytes.
- Nodesets: the answer with nodesets equals the answer without them where both converge (within the solve tolerance), a bistable circuit lands in the state its nodesets select, and the cost of nodeset handling grows linearly (a count-based test, not a timer).
- The ladder's counts are deterministic (bench rule).

## Ownership and hand-back

You own `src/analysis/op.zig`, `src/solver/nonlinear/` (except the registered-item stubs `bypass.zig` and `wave_order.zig`, which stay as they are), the MOS limiting in the hand-written models and `src/kernel/limit.zig`, nodeset support in the builder or query, and their tests and doc rows. The `models` builder works at the same time in /home/claude/work/cc-models (`models/`, `src/device/vera_map.zig`, kernel support for stateful devices, `build.zig`): stay out of those, merge `main` before you hand back, and resolve conflicts. Hand back at most 300 words with the bench report for `cold_op_deep_chain` and the exact commands that pass.
