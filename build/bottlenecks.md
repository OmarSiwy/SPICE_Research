# Task brief: the `bottlenecks` researcher

Read /home/claude/work/build/SHARED.md first (the shared rules and the owner's standards); then, in the repository at /home/claude/work/circuit-core, read `docs/BENCH.md`, `docs/ARCHITECTURE.md`, `docs/REVIEW.md` and `docs/REPORT.md`, and the build brief sections 2.2, 2.5, 2.6, 4.9 and 4.11 (/home/claude/work/out/circuit-core-build-prompt.md).

The owner's request: "launch an agent to research the bottlenecks from the bench." You are a researcher, not a builder: your product is a report that tells the next builders, case by case, why each region costs what it does and what to change, ranked by expected gain, with evidence. You may write experiments and prototypes; you do not merge them.

Work in a worktree of your own: `git -C /home/claude/work/circuit-core worktree add ../cc-bottlenecks -b bottlenecks` from the current `main`. Put the report and every script, patch and raw log under `research/bottlenecks/` in that worktree, and commit them there (only there). Prototype changes to the code go on that branch too, each as its own commit with the measurement in its message, so a builder can cherry-pick one; keep every gate green on the branch.

## Questions to answer

1. **For every runnable bench case** (`python3 -m ziglang build bench -Dprobe`), with the production models now built in: which region binds, how far it sits from its ceiling, and why, down to the loop. Use more than the bench's own ledger: per-function profiles (`perf` if it can be installed or is present; otherwise `valgrind --tool=callgrind` or a sampling approach you can justify), hardware counters where available, instruction counts, the assembly of the hot loops (the repository has an assembly probe: `tests/codegen.zig` and `tools/`), allocation counts, and the thread pool's idle time. Say for each finding what it rests on.
2. **Device evaluation with BSIM4 and PSP103**: per-instance cost at width 1 and, where batchable, at width 4 and 8; share of `exp`, `log`, divides; the cost of the mapping file `src/device/vera_map.zig` against calling the generated code directly (the mapping file is temporary, and the owner wants to know what it costs); how the share compares with the research (ngspice: 77–88% of pre-layout transient; round 4 `models` lane: BSIM4 `evalQ` about 0.8 µs dual).
3. **Factor and solve**: replay at width 1 and W against the brief's ceilings (ESpice laptop 0.4–0.8 ns per multiply-add; this machine's measured rate); whether the post-layout thin case's distance from its ceiling (about 49× in the last report) is the per-column walk, memory, or the ordering; what the symbolic step costs and whether it is ever repeated when it need not be.
4. **Assembly, staging and the reduce**: bytes moved per slot, whether the gather of request S17 (one pool run per column) matters at larger sizes, and the review's open items on the slot reduce.
5. **Set-up and the spine**: the `symbolic` region binds the small pre-layout cases; is that a real cost or one that should be amortised across queries or steps; what the transient loop (next phase) will repeat per step that the operating point does once.
6. **Threads and lanes**: scaling from 1 to 2 workers on each case, and lane width 1, 4 and 8 on the sweep and ensemble cases; where the pool waits.
7. **The bench itself**: are the ceilings right (the machine file holds only the laptop's LU rate; `evaluate` and `symbolic` have none)? Measure this machine's own rates for each region's kernel and write them as a machine file for this host, with each row's evidence, so the bench's distances mean something here. Are any cases misleading (too small, dominated by set-up, or not representative of the win-table row they stand for)? Propose changes to cases.

8. **Iteration speed of the build itself**, which the owner cares about: on this host a one-line edit to a core file costs about 109 s of `zig build test` (44 Debug test roots, each compiling the core; the test runs add about 20 s, `adjoint_noise` and `continuation` the largest), a cold ReleaseFast test run about 17 minutes, and the production models come from a precompiled ReleaseFast library (decisions ML1 to ML5). Measure where the time goes per step (`zig build test --summary all` after a unique edit) and propose changes with their measured effect: fewer, larger test roots; modules shared between roots; which suites belong in `test` and which in a slower tier; whether Zig 0.17.1's incremental compilation works for this repository; anything else. Prototype the best one on your branch.
9. **What the bench shows today** (`python3 -m ziglang build bench -Dprobe`, after commit 8708735): `evaluate` binds 74–94% of wall on the production-model cases with no ceiling to compare against; `factor` binds several cases at 23–54x the machine file's rate; `symbolic` binds the small pre-layout cases; `assemble` binds the hand-written transient rings at 21–24%. Explain each.

## The report

`research/bottlenecks/REPORT.md`, at most about 3,000 words:
- One table per runnable case: region, share, ceiling, distance, root cause, evidence.
- A ranked list of fixes across all cases: what to change, where (file and function), expected gain with its basis (measured on a prototype, or argued from counts), risk to the bitwise and determinism properties, which plan phase it belongs to (1 operating point, 2 transient, 3 AC and noise, 4 solver depth, 5 steady state and mixed-signal, 6 GPU, 7 remaining items), and whether a prototype commit exists on your branch.
- What the research rounds predicted for each case and whether the bench agrees, and why if not.
- The machine file for this host, and any change to the bench's cases or its "weakest region" rule.
- What you could not measure and why.

The machine has 2 cores shared with other builders: keep profiles short, one heavy run at a time, and check the load before timing anything (repeat timings and report the median and spread). Do not use Modal or any GPU. Hand back at most 400 words: the top five fixes with their expected gains and evidence, and where the report is.
