# Task brief: the `transient` builder (plan phase 2: the transient loop and B5)

Read /home/claude/work/build/SHARED.md first and follow it exactly (including the "Worktrees" section); read the owner's skill files it lists, above all `hardware/spice-engine`; then read the build brief's sections 2.5 (registered item 2, B5), 4.6 and 4.7 (/home/claude/work/out/circuit-core-build-prompt.md), and in the repository `docs/ARCHITECTURE.md`, `docs/DECISIONS.md` (decision 6.12, owner rule O-TI, C-, R- and V-series), `docs/TESTING.md`, `docs/BENCH.md`, and the code in `src/solver/integrate/`, `src/events/`, `src/run/`, `src/analysis/op.zig` and `src/solver/nonlinear/`. If `research/bottlenecks/REPORT.md` exists on the branch `bottlenecks`, read what it says about phase 2.

The parts exist and are tested: the trapezoid and Gear-2 coefficient tables, dense output, the defect ledger, the trajectory store, breakpoints landed by clipping, crossings located on a cubic, committed device state with snapshot and restore, and (from the `models` builder) stateful production devices. Nothing runs them. Build the transient analysis that does, then B5 on top.

## Owner rule, binding

**O-TI**: a located event is handled only by the three outcomes in `src/events/locate.zig` (none, cut, reject and clip). Never solve for the state and the crossing time together, in any fallback. The test "owner rule O-TI" must keep passing unchanged.

## What to build

1. **Time-varying independent sources** as circuit data through the builder (no netlist): step and ramp, pulse, sine, piecewise-linear, each with the breakpoints its edges imply, evaluated per lane at a time.
2. **The transient analysis** (`src/analysis/tran.zig`) meeting the analysis contract: start from the operating point (with the ladder) or from given initial conditions; per accepted step, the result rows the output layer writes as a waveform.
3. **The time loop**, incumbent first: charge-based companion forms on `q` and `f` (never `C · dv/dt` with a frozen `C`), trapezoid with Gear-2 where ngspice switches, ngspice's local-truncation-error step control with its order and step rules (the known gap `ngspice_grid_policy`: port the policy from ESpice `development:src/analysis/tran/integrator.zig` and its step control, commit a5364cd, worktree /home/claude/scouren/espice-development, into `src/solver/integrate/policy.zig`), breakpoints from sources, device state committed only on an accepted step and restored on a rejected one, events located on the accepted step's dense output and decided by `locate.decide`. The integrator stays apart from the time-grid policy (brief 4.7). The symbolic factor is built once and replayed every iteration of every step; the linear plane is restamped only when the step size changes.
4. **Lanes**: a lane batch steps with per-lane time, step size, convergence mask and rejection; a lane's waveform is bitwise its run alone; 1 worker against N, same bytes.
5. **Probe**: `step_control`, `events` and commit and snapshot work in their regions, every stage of the loop in exactly one region.
6. **B5, the step machine** (registered item 2, known gap `step_machine`): TR-BDF2 chosen by cost against the trapezoid, events on the dense output, a defect audit, from ESpice `development:src/analysis/tran/trbdf2.zig` and round 2's B5 (`/home/claude/work/out/RESEARCH-challengers-v2.md`, `/home/claude/work/out/experiments2.zip` `x5_step_machine.py`). It is a registered rounding-class choice the planner may make under the accuracy contract; the incumbent stays the reference path. Close the known gap only when its check passes for real.

## Tests (each names its oracle and is seen red first)

- The collection's transient reference for the shared example (`analyses/03-transient.md` and its scripts in /home/claude/src/research/circuit-sim-by-hand/scripts/), as fixtures written by a committed generator; RC and RLC against closed forms at several tolerances; observed order of each integrator inside the loop.
- ngspice 45.2 (/home/claude/work/r4/oracle/ng/bin/ngspice, copy it) on decks a committed generator writes: an RC pulse train, a diode rectifier, an inverter chain with the hand-written MOS model and, once the production models are on `main`, a BSIM4 chain. Use the fixture policy of brief decision 6.12 (a tolerance per fixture, stated with its reason; ngspice is not a 1e-6 oracle; the round-4 decks cap the step at 2 ps).
- Charge conservation: on a floating capacitor network the total charge stays constant to rounding at every accepted step.
- Breakpoints are landed exactly; events land within the policy's resolution with no joint solve; a rejected step leaves device state as it was (snapshot equality).
- B5 against the incumbent at matched accuracy (steps, Newton iterations, factorisations), on the round-2 cases.
- Determinism: counts per region identical for 1 and N workers; lanes bitwise.

## Bench

Turn the transient cases on: `two_time_scales` runs; add transient versions of the pre-layout single and sweep cases and of one post-layout case, with the hand-written and the production models. Paste the new report into `docs/BENCH.md`.

## Ownership and hand-back

You own `src/analysis/tran.zig`, `src/solver/integrate/`, `src/events/` (without changing `locate.Decision`), the source waveforms in the builder, the spine's time loop in `src/run/`, their tests, bench cases and doc rows. Merge `main` before you hand back and rerun every gate. Hand back at most 400 words: what runs, the oracle results with tolerances, B5 against the incumbent, the bench report for the transient cases, the decisions to review, the commands that pass.
