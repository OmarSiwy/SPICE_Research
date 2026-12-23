# Task brief: the `smallsignal` builder (plan phase 3: DC sweep and transfer function, AC, pole-zero, two-ports, noise, sensitivity, A6)

Read /home/claude/work/build/SHARED.md first and follow it exactly (including the "Worktrees" section); read the owner's skill files it lists, above all `hardware/spice-engine`; then the build brief's sections 2.5 (registered item 3, A6), 4.5, 4.6 and 4.10 (/home/claude/work/out/circuit-core-build-prompt.md), and in the repository `docs/ARCHITECTURE.md`, `docs/DECISIONS.md`, `docs/TESTING.md`, `docs/BENCH.md`, `docs/REQUESTS.md` (requests 19 and 21), `docs/DEVICE_INTERFACE.md`, and the code in `src/analysis/`, `src/solver/linear/` (the sparse LU with replay), `src/solver/integrate/` (`adjoint_noise.zig`, `trajectory.zig`), `src/technique/charge_flux_mna.zig` and `src/run/`. If the branch `bottlenecks` exists, read what `research/bottlenecks/REPORT.md` says about phase 3.

The collection's references are the oracles: `analyses/02-dc-sweep-and-transfer-function.md`, `04-ac-polezero-sparameters.md`, `05-noise-and-sensitivity-adjoint.md` and the scripts in /home/claude/src/research/circuit-sim-by-hand/scripts/ (`s04_ac.py` and the others). Their numbers include DC gain −4.1045, poles at −29137 ± j85541 rad/s (f0 = 14.38 kHz, Q = 1.55), a gain peak of 6.72 at 12.8 kHz, the AC solution at 10 kHz, Y- and S-parameters, output noise and the sensitivities. Fixtures come from those scripts through a committed generator; never retype a number. Rule of the house: the device interface does not change (`src/device/contract.zig` and `docs/DEVICE_INTERFACE.md`); production models come through `src/device/vera_map.zig` and its precompiled library.

## What to build, in this order

1. **DC sweep and DC transfer function** (`.TF`): a sweep of a source or parameter as lanes of operating points on one pattern, warm-started point to point where the planner says so; the transfer function, input and output resistance from one factor and one extra solve.
2. **Complex linear algebra on the frozen pattern**: the sparse LU, its replay and its solves generic over the element type (real and complex), so `G + jωC` factors on the pattern the operating point already ordered, with frequency points as lanes (the lanes of one entry adjacent, brief 4.2). Bitwise width N against width 1 still holds. Add the **transposed solve** (R5, request 21) for real and complex factors.
3. **AC analysis**: linearise at the operating point (`G` and `C` the technique already provides), sweep frequency (linear, decade, octave), one factor per frequency lane, results through the output layer as complex rows.
4. **Pole-zero**: poles and zeros of a chosen transfer function from the pencil `(G, C)`; for small systems a dense generalised eigensolver is acceptable as the first implementation, with the reason logged, and the size limit enforced as an error, not a silent fallback.
5. **Two-port parameters**: Y, Z and S from AC solves at two ports, with the reference impedance a parameter.
6. **Noise analysis**: device noise sources through the contract's noise declarations (thermal, shot and flicker where a model declares them; the VerA mapping provides thermal and shot only, so say which production models have which), output noise by one adjoint (transposed) solve per frequency, input-referred noise, integrated noise, and the per-source contributions table.
7. **Sensitivity**: DC and AC sensitivities of an output to element and model parameters by the adjoint method, with a finite-difference cross-check in the tests; parameter derivatives only where the contract already declares them (hand-written models and linear elements); report which parameters have none, and do not change the interface to add them.
8. **A6, adjoint sampled noise** (registered item 3, known gap `adjoint_sampled_noise`): noise at chosen instants of a transient from the trajectory store and transposed solves, with event records carrying jump information (round 3). Oracle: round 1's `e1_noise_mc.py` (2.8666 µV; in /home/claude/work/out/experiments.zip) and a transient-noise Monte Carlo the test runs; close the gap only when its check passes for real. If A6 is too large to finish well, leave it as the known gap with what remains written down, and finish items 1 to 7 properly.

## Tests (each names its oracle and is seen red first)

- Every number above against the collection's scripts, at a stated tolerance; the AC sweep's magnitude and phase across the band; poles against the closed form.
- Complex LU and transposed solves against dense references on random sparse matrices; scaled residuals recomputed from the matrix.
- Noise: total output noise against the sum of the per-source contributions; one resistor's thermal noise against 4kTR; the adjoint against direct solves per source.
- Sensitivity: adjoint against central finite differences of the operating point and of the AC response.
- AC of a BSIM4 and a PSP103 amplifier against ngspice 45.2 (/home/claude/work/cc-transient-ng, or the copy the model fixtures use) on a deck a committed generator writes, with the fixture tolerance policy of decision T13.
- Lanes bitwise equal to their runs alone; 1 worker against N, same bytes.

## Bench

`noise_one_instant` runs (with A6, or with plain noise at the operating point if A6 stays a gap, said so in the case); add an AC sweep case with BSIM4 (frequency lanes) and a DC sweep case. Paste the report into `docs/BENCH.md`.

## Ownership and hand-back

You own `src/analysis/` files for these analyses, the complex and transposed paths in `src/solver/linear/`, `src/solver/integrate/adjoint_noise.zig`, their tests, bench cases and doc rows. Merge `main` before you hand back and rerun every gate. Hand back at most 400 words: what runs, each oracle result with its tolerance, A6's state, the bench report for the new cases, decisions to review, and the commands that pass.
