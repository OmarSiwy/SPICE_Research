# Review

The review of the whole tree against the owner's bar ("the standards I
want, the cleanest code and most performant"), by the `review` builder.
Every file under `src/`, `bench/`, `tests/`, `tools/` and `build*` was read
or scanned against the checklist of its brief; `src/output/` and the files
`tools/check_style.py` lists as copied are out of bounds and were not
touched. Each row cites the rule it rests on; line numbers are those at the
review's last commit. Status: the commit that fixed it, or `left` with the
reason.

Rules cited: **AM** ESpice `AGENTS.md`, "The method"; **4.x** the build
brief's section; **dod**, **zig**, **assertions**, **simd**, **clean**,
**api**, **style**, **docs**, **test-plan**, **ponytail** the owner's skills
(`dod/data-oriented-design`, `dod/zig`, `dod/assertions`, `dod/simd-loops`,
`engineering/codebase-clean-code`, `engineering/api-design`,
`engineering/code-style`, `engineering/doc-comments`,
`engineering/test-plan`, `productivity/ponytail`).

Counts: 15 must fix (13 fixed, 1 fixed in part, 1 checked and sound), 20 should fix (14 fixed, 6
left), 9 notes.

## Must fix

| # | File and line | Rule | Finding | Fix | Status |
|---|---|---|---|---|---|
| M1 | `build.zig:221`, `tools/bench.zig:23` | 4.11 ("one command"); the review's gate | `zig build bench -Dprobe` exited 1: the bench refused the default Debug build | the bench is built from its own instance of the graph, ReleaseFast with the probe in, whatever the options say; the runtime refusal became unreachable and is gone, `tools/bench.zig` asserts both at compile time (DECISIONS V2) | fixed 6b1011d |
| M2 | `src/run/root.zig:458` | 4.5 ("never a silent fallback"); request 20 | a plan whose initialiser, bypass or estimator named a body not built ran without it; so did a card, a solve form other than replay, an integrator or a steady solver | `unbuilt`: one exhaustive switch per plan field, `Refusal.not_built` naming the field (DECISIONS V3) | fixed 78d8fb6 |
| M3 | `src/run/root.zig:313`, `src/analysis/op.zig:244` | 4.11 ("if a stage cannot be named by one region, the architecture is wrong there"); request 16 | the session's set-up and teardown and each lane batch's planes, parameter gather and copy-out were in no region: 5% to 16% of wall under 30 unknowns | each is the region of the data it makes or frees: `schedule` (lane gathering), `output` (results, names, teardown), `converge` (the limited lanes); `run.Outcome` rows written in place, no copy (DECISIONS V4) | fixed 78d8fb6, 6b1011d |
| M4 | `src/run/root.zig:348` | AM (no wrong number with no crash); test-plan | a refused batch's rows published the arena's uninitialised memory through the output layer | rows start as NaN; tested | fixed 78d8fb6 |
| M5 | `src/core/accuracy.zig` `invalidOption`, `src/run/root.zig:300` | AM ("input validated once at the edge") | the accuracy set's validation existed and nothing called it; a reltol of 2 ran | `run` returns `error.InvalidAccuracy` (DECISIONS V7); tested | fixed 78d8fb6 |
| M6 | `src/registry/analysis.zig:131` | the review's brief, item 4 (contract rows from presence to signature) | `run` was checked for presence and kind though the spine fixes its call | a `conform` shape for generic functions; every parameter type but the context's is fixed; the eight fixtures conform (DECISIONS V5) | fixed 78d8fb6 |
| M7 | `build.zig:400` | request 12a; style (modules imported by the graph) | the codegen probe built the kernel root with hand-written imports, so it did not compile the module the build compiles; the assertion cases did the same for `core` | both take their imports from new `codegen` and `asserts` entries of `build/modules.zon` through the graph's closure | fixed 6b1011d |
| M8 | `build.zig:190` | requests 12b and 24 | the PTX check named neither the five residual entries nor `lu_replay`, `lu_replay_solve` | the check names every exported entry | fixed 6b1011d |
| M9 | `build.zig:179` | request 17a; AM ("determinism is a test") | the counts of real cases under 1 and N workers ran only under a second command, `zig build test -Dprobe=true` | suites marked `probed` (`spine`, `bench_cases`) also run against an instance of the graph with the probe set the other way | fixed 6b1011d |
| M10 | `tests/registry/pickup.py` | request 17b; test-plan (a flaky test is fixed the same day) | a failed run left `found/tran.zig` behind and every later run failed | the work directory is emptied first; seen red with a stale file, green after | fixed ad7b7b8 |
| M11 | `src/solver/linear/{dense_lu,apply}.zig`, `sparse_lu/{replay,root,pivot}.zig`, `src/solver/nonlinear/newton.zig`, `src/kernel/{gather,reduce}.zig`, `src/technique/charge_flux_mna.zig` | 4.2 ("hide the index arithmetic behind one accessor in core/lanes.zig so the layout is one definition"); ARCHITECTURE 5 | 64 places wrote `entry * lane_count + lane` by hand | every one is `laneIndex`; the check in ARCHITECTURE 5 is now true (DECISIONS V6) | fixed 7a70d70 |
| M12 | `src/solver/groups.zig` | clean (no duplicate of something in the tree); ponytail rung 2 | `groups.load`, `groups.store` duplicated `Lanes.load`, `store` for device pointers | `Lanes.load` and `store` take a slice, an array pointer or a GPU column; the duplicates are gone | fixed 7a70d70 |
| M13 | `build.zig.zon`, `vendor/gompute` | AM ("every dependency is pinned by commit and content hash"); the review's brief, item 5 | Gompute was a vendored copy | pinned by URL and hash; the hash matches a network git fetch of abd75e4; builds from the global cache here and from a fresh clone (DECISIONS V1) | fixed 05d8230 |
| M14 | `tests/codegen.zig` | AM ("an abstraction on a hot path carries an assembly probe"); zig step 4; the review's brief (every kernel body, the reduce, the dense LU's inner loops, the pool's chunk loop); request 12c | four pairs, none on a device, kernel or solver body | pairs pinned: the scalar family on RT at width 1 (EQUIVALENT) and 4 (IDENTICAL), the sample and sum bodies through `exec.mapRange` (IDENTICAL), `y = A x` (IDENTICAL), the dense LU's and the replay's lane solves (NEGATIVE); each hand side at width 4 is explicit `@Vector(4, f64)`, so the gen side is vector code (DECISIONS V8) | fixed in part 8bc8e79, 2d3afcb; left: the slot reduce's chunk (vector loop identical to the hand loop, set-up differs, the script says RESIDUE), the dense LU's factor, the limit kernels, the four other models, the pool's chunk loop (its per-run prologue holds atomics a hand loop has not) |
| M15 | every file, by `tools/check_style.py` | style (at most 500 code lines before the tests) | none is over: the largest is `src/plan/place.zig` at 411 code lines. Two places the checker does not count: `docs/documents.zig` is outside the gate's paths (11 lines, checked by hand: it passes), and nothing after `// ---- tests ----` is counted or checked, so production code there would be invisible; no file has a non-test declaration below that separator (checked by script) | none needed | checked |

## Should fix

| # | File and line | Rule | Finding | Fix | Status |
|---|---|---|---|---|---|
| S1 | `src/device/assembly.zig:298` | branchless (`%` by a runtime value per element); 4.11 | `limitedLanes` took `index % lane_count` per element, and ran outside every region | a loop over entries, then lanes; called inside `converge` | fixed 6b1011d |
| S2 | `src/solver/linear/sparse_lu/root.zig:143` | AM ("a speed claim cites a benchmark"); the bench's verdict "fix the code" on lane batches | each lane's first factor was a fresh pivoted factor and then a replay of the same values | a lane replays on trial once the planes hold the order's own sequence and factors afresh only if that fails; bitwise its own first factor (DECISIONS K10). `ensemble_op` wall 17.7 to 14.5 ms (factor 9.3 to 6.5), `prelayout_sweep` 0.851 to 0.712 ms | fixed a210400 |
| S3 | `src/device/assembly.zig:60` | docs | the doc comment of `Site` repeated its first line | removed | fixed 6b1011d |
| S4 | `src/bench/circuits/{root,chain,sram,flip_flop}.zig` | AM (no dead code); api (pub only when called) | `chain_supply`, `chain_input`, `sram_supply`, `counter_clock` and the constants behind them, `word_line_source`: no caller | removed | fixed a8a01e7 |
| S5 | `src/sched/requests.zig`, `src/solver/linear/dense_lu.zig` | AM (no dead code) | `Requests.edgeCount`, dense `Symbolic.factorNonzeros`: only their own tests called them | removed; the tests read the table | fixed a8a01e7 |
| S6 | `src/core/handles.zig:44` | docs (rank 6, reason) | `kind_name` looked dead; removing it collapses every handle kind into one type (the comptime block caught it) | kept, its doc comment says why it exists | fixed a8a01e7 |
| S7 | `src/kernel/exponential.zig`, `build/registry.zig`, `build.zig`, `tools/bench.zig` | docs (every `pub` item) | `name`, `Params`, `Options`, `build`, `main` had no doc comment | written | fixed a8a01e7, 6b1011d |
| S8 | `src/solver/linear/sparse_lu/symbolic.zig:239` | assertions (a bound on every loop) | the reach walk's `while (true)` stated its bound in a comment only | counted and asserted | fixed a8a01e7 |
| S9 | `src/solver/linear/sparse_lu/replay.zig:53`, `dense_lu.zig`, `apply.zig` | assertions (two per function, entry and exit) | the lane bodies the GPU entries share asserted nothing | the group's bound and the thresholds asserted; documented | fixed 196f445 |
| S10 | `src/run/root.zig` (`batch`) | 4.11 | the `plan` region stayed open when `place` refused a pin | closed before the refusal | fixed 78d8fb6 |
| S11 | `src/analysis/op.zig` | style (names are full words) | `const c = context;` | the context named in full | fixed c542606 |
| S12 | `src/bench/measure.zig` (`Refusal`, `refusal`) | AM (no dead code) | unreachable once the bench is always ReleaseFast with the probe in | removed with its test; the suite's zero-cost test kept | fixed 6b1011d |
| S13 | `docs/ARCHITECTURE.md` sections 6.2, 9, 12, 15, 16 | the review's brief, item 4 (contracts against the code) | stale: the bench "pinned to the dense LU", a refusal stage, `run` presence-only, known gaps closed long ago (requests 12, 16, 17) | rewritten to the code | fixed 54b890d |
| S14 | `docs/PROVENANCE.md`, `docs/DECISIONS.md` | the review's brief, item 4 | a row said the sparse LU was "nothing ported yet"; `tools/check_style.py` was "copied" though patched; brief 6.2, 6.3, 6.5, 6.8, 6.9 had no entry | corrected; "Brief section 6, default by default" added | fixed 54b890d |
| S15 | `src/device/models/*.zig`, `src/kernel/evaluate/entries.zig`, `src/plan/machine.zig`, `src/kernel/limit.zig`, `src/device/{contract,family}.zig` | assertions (two per function on average) | 0 to 0.3 assertions per function: straight-line model bodies, hand-written GPU entries, comptime contracts (whose checks are compile errors), the machine file's parse | none | left: the GPU entries and model bodies compile for three targets and their contracts are comptime; asserting there is the next pass |
| S16 | `src/kernel/reduce.zig:97` | zig step 4 (the probe proves no residue) | the slot reduce's chunk has no pinned pair (M14) | none | left: its vector loop is the hand loop's, instruction for instruction; the static difference is the slot loop's register allocation |
| S17 | `src/device/assembly.zig:410` | dod (dispatch per batch) | `gather` runs one pool run per unknown column of a batch (marked `ponytail:`) | none | left: the bench shows no wake cost at this size |
| S18 | `src/technique/charge_flux_mna.zig:293` | api (pub when another module calls it) | `capacitance` has one caller, `tests/slice.zig` | none | left: it is the C plane AC and the transient will read; the test is its oracle today |
| S19 | `src/solver/nonlinear/newton.zig` (`update`) | ponytail | `old + scale * step` is computed in the test loop and again in the move loop | none | left: two multiply-adds per unknown per iteration, under 1% of `converge` |
| S20 | `tests/codegen.zig` | zig (the pool's chunk loop) | no pair for `exec.Pool.run`'s chunk loop | none | left: see M14 |

## Notes

| # | Where | Rule | Note |
|---|---|---|---|
| N1 | `src/core/query.zig`, `src/core/variants.zig` | test-plan (every test names its oracle) | their two tests have no oracle comment: the lines are ESpice's, and docs/PROVENANCE.md pins them by line range |
| N2 | `src/events/`, `src/solver/integrate/`, `src/estimate/` | AM (no dead code) | contract types and accessors whose only callers are tests: the registered items' contracts, built ahead of their consumers as brief step 7 asks |
| N3 | `src/plan/plan.zig:307`, `src/bench/circuits/cells.zig:130` | assertions | `bufPrint(...) catch unreachable` into fixed buffers sized for their text: an assertion in effect |
| N4 | the probe | 4.11 | about 30 ns per region call is the probe's own clock reads, 2% to 10% of wall under 30 unknowns; no stage owns it (docs/BENCH.md 4.3) |
| N5 | `src/run/root.zig` (`unbuilt`) | 4.9 | a pinned thread count is advice: the pool is the caller's (DECISIONS V3) |
| N6 | `src/exec/pool.zig` | F5 | one futex wake and sleep per run, no spin; the bench's `schedule` region does not show it yet |
| N7 | D22 | 4.3 | a staging cell's writer and reducer are not the same worker; flagged for the owner (docs/REPORT.md) |
| N8 | the bench | 4.11 | `symbolic` is the weakest region of the large ring (30% of 12 ms); minimum degree and the technique's system are the next code to measure |
| N9 | `src/kernel/sum.zig` | style (imports at the top) | the GPU entries import `core` at their call site |
