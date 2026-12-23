# Task brief: `vs-ngspice` (how much faster or slower than ngspice, measured)

Read /home/claude/work/build/SHARED.md first and follow its rules on standards, untrusted data and the machine; then in the repository at /home/claude/work/circuit-core read `docs/REPORT.md`, `docs/BENCH.md`, `AGENTS.md`, `research/bottlenecks/REPORT.md` section 1, and the fixture generators that already drive ngspice (`tests/fixtures/models/generate.py`, `tests/fixtures/ngspice_transient.py`, `tests/fixtures/ngspice_ac.py`, `tests/fixtures/ladder.py`) and the bench cases with production models (`bench/*bsim4*.zig`) and their generators (`src/bench/circuits/`).

The owner asked: "Is it faster than ngspice, how many times faster?" Nobody has measured it: every ngspice comparison so far checked answers, not time. Your product is an honest, reproducible answer, with every ratio backed by runs of the same circuit, the same models, the same tolerances and the same analysis on both simulators on this machine, and both simulators agreeing on the answer. A ratio whose two runs disagree on the result, the step count or the convergence is not a ratio: report it as such.

Work in a worktree of your own: `git -C /home/claude/work/circuit-core worktree add ../cc-vs -b vs-ngspice main`. Put everything under `research/vs-ngspice/` (generators, a small Zig driver if you need one, logs, the report) and commit there; do not change the core itself. If the comparison reveals a bug or an unfair default in the core, report it with evidence; do not fix it here.

## The two simulators

- **ngspice 45.2**, built in round 4 with KLU and OSDI, no OpenMP: /home/claude/work/r4/oracle/ng/bin/ngspice (read-only; copy it into your worktree's ignored area or run it in place). Use its fast path: the built-in C BSIM4 (round 4 measured that it and the VerA `bsim4va` agree to 1.2e-15 V on these circuits; check on yours), KLU (`.options klu` if it is not already the default in this build; say which), and state every option. Also report one run with OSDI loading the same `.va` for the record.
- **This core**, built as a release would be: `-Drelease` (models inline, ReleaseFast). Also report the development path (`-Doptimize=ReleaseFast`, models from the precompiled library) for one case, so the owner sees the difference. One worker first, so the two single-threaded programs are compared like for like; then two workers for the core, and say that the machine's two vCPUs appear to share one physical core.

## What to compare

Pick circuits both can run identically and that span the win-table rows; generate the ngspice deck and the core's circuit from one description in one script, never by hand. At least:
1. **Pre-layout single, BSIM4**: an inverter chain or ring with the BSIM4 card the bench uses, at about 100, 1,000 and 10,000 transistors: the operating point (cold), and a transient with the same stop time, the same step limits and ngspice's default tolerances on both (reltol 1e-3, abstol 1e-12, vntol 1e-6, chgtol 1e-14; trapezoid).
2. **Post-layout thin**: the same chain with extracted-style RC wires on every net (the bench's `tran_postlayout_bsim4` structure), transient.
3. **A sweep**: N = 64 and 1,024 points of a source or a device parameter on a BSIM4 circuit, operating point at each point: ngspice's native way (`.dc` sweep, or `.control` loop with `alter` where `.dc` cannot sweep that parameter) against the core's lanes.
4. **AC**: an AC sweep of a BSIM4 amplifier over 1,000 frequency points.
5. **A mesh-heavy DC case** where the planner may use N2 or nested dissection, if both simulators can run it in a few minutes.

For each, measure wall time (median and spread of at least 5 runs, with the load at the time), and separately: ngspice's parse and setup time (its `acct`/`rusage` split) and the core's circuit build and symbolic time, so the owner can see setup against solve; Newton iterations, accepted and rejected steps, and device evaluations on both sides where each reports them. Check the answers agree (node voltages at the operating point; waveform samples; AC magnitude and phase) at a stated tolerance.

## The report

`research/vs-ngspice/REPORT.md`, at most about 1,500 words, leading with one table: case, size, ngspice time, core time (1 worker, 2 workers), ratio, whether the answers and the iteration and step counts agree, and what each ratio rests on. Then: where the core wins and why (lanes, factor replay, evaluation chunking), where it loses and why (for example, whether VerA's generated BSIM4 is slower per evaluation than ngspice's hand-written C, measured by evaluations per second on both), how the ratio moves with size, what is not comparable and why, and how to reproduce every number (one command per case). Give no single "N times faster" figure unless the cases support one; give the range by case class instead.

Keep runs short (a 10,000-transistor transient that takes ngspice minutes may be cut to a shorter stop time, the same on both). The machine has 2 vCPUs, about 7.5 GB of memory and limited disk: one heavy run at a time, `-j1` for heavy builds, check `free -m` first. Do not use Modal or any GPU. Hand back at most 300 words with the headline table.
