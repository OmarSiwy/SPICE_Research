# Task brief: the `steady` builder (plan phase 5: periodic steady state, envelope, S4, digital devices and the analog-digital bridge)

Read /home/claude/work/build/SHARED.md first and follow it exactly (including the "Worktrees" section); read the owner's skill files it lists, above all `hardware/spice-engine`; then the build brief's sections 2.5 ("Widely separated time scales", "Mixed-signal", registered item 8 S4 and the D5 note), 4.4 (digital devices in the one contract), 4.5 and 4.7 (/home/claude/work/out/circuit-core-build-prompt.md), and in the repository `docs/ARCHITECTURE.md`, `docs/DECISIONS.md` (T-, SS- and ML-series, owner rule O-TI), `docs/DEVICE_INTERFACE.md`, `docs/BENCH.md`, `docs/TESTING.md`, and `src/analysis/tran.zig`, `src/solver/integrate/` (including the `warped_envelope.zig` stub), `src/events/`, `src/analysis/small_signal/`. Read `research/bottlenecks/REPORT.md` on branch `bottlenecks` if it exists.

Rules of the house that bind here: the device interface does not change (a digital block reaches the solver through the contract's existing declarations: discrete state, breakpoints, reject requests, bridge stamps; if one is missing, file a request and leave that part out); owner rule O-TI (no joint solve for the state and a crossing time, in any analysis); tests do not print to stderr when they pass.

The oracles are the collection's references in /home/claude/src/research/circuit-sim-by-hand/: `analyses/07-harmonic-balance.md` (a diode with three harmonics; the shared circuit; Volterra second harmonic 0.713398 mV at A = 0.02 V), `08-shooting-pss-and-oscillators.md` (the driven circuit; the LC oscillator with unknown period and phase condition; phase noise), `09-periodic-small-signal-pac-pnoise.md` (round 1 confirmed the PNOISE figure 20.9988 nV/√Hz by two routes), `10-mpde-envelope.md` and `11-relaxation-and-event-driven.md`, with their scripts (`s05_hb.py`, `s05b.py`, `s06_pss.py` and the others), through committed fixture generators; never retype a number. Round 3's `timescales` lane (/home/claude/work/r3/timescales/) and round 4's `dynamics` lane (/home/claude/work/r4/dynamics/: the behavioural PLL, S4 with phase events D5) hold the experiments for S4.

## What to build, in this order

1. **Shooting PSS** (`src/solver/steady/` and an analysis file): Newton on the periodic boundary condition with the transient loop as the flow, the monodromy matrix from the step sensitivities (or matrix-free GMRES where the planner says so), driven circuits first, then autonomous oscillators with the period as an unknown and a phase condition.
2. **Harmonic balance**: frequency-domain Newton on the device evaluations at sampled time points, with the block preconditioner the research names, lanes over harmonics or sample points where they fit the layout rule; the diode and the shared circuit against the collection.
3. **Periodic small-signal** (PAC and PNOISE) on the PSS or HB solution, reusing the small-signal machinery; PNOISE against 20.9988 nV/√Hz.
4. **Envelope following and S4** (registered item 8, known gap `warped_envelope`): the multi-time envelope, then the warped envelope for autonomous circuits (round 3's 127 against 6,281 Newton iterations on a VCO toy), leaving the D5 seam (the envelope exposes its phase and crossing times). Close the gap only when its check passes for real.
5. **Digital devices and the bridge** (the `mixed_signal_counter` bench case's gap): a small set of digital primitives through the one device contract (a flip-flop, a counter or divider, basic gates), with discrete state committed only on accepted steps, events located by the existing `locate` path, breakpoints from the digital side, and the analog-digital bridge (thresholds in, drive strength and edge shapes out) as stamps. ESpice `development:dev/digital-bridge/` and its `TODO.md` Part B section 5.2 (worktree /home/claude/scouren/espice-development) hold prior work and the known failure at period boundaries.

If the phase is too large to finish well, finish items 1 to 3 and 5 properly and leave item 4 as its known gap with what remains written down.

## Tests (each names its oracle and is seen red first)

Each analysis against the collection's numbers at a stated tolerance; shooting against a long transient's settled period; HB against shooting on the same circuit; the oscillator's period against the collection; PNOISE against 20.9988 nV/√Hz; the digital counter's count and edge times against an independent event-driven reference written in the test; lanes bitwise equal to their runs alone; 1 worker against N, same bytes.

## Bench

`periodic_steady_state` and `mixed_signal_counter` run; add an HB case and an oscillator case with BSIM4 if it is affordable. Paste the reports into `docs/BENCH.md`.

## Ownership and hand-back

You own `src/solver/steady/`, the new analysis files, `src/solver/integrate/warped_envelope.zig`, the digital primitives and bridge (in the device tree, written against the unchanged contract), their tests, bench cases and doc rows. Merge `main` before you hand back and rerun every gate. Hand back at most 400 words: what runs, each oracle result with its tolerance, S4's state, the bench report for the new cases, decisions to review, the commands that pass.
