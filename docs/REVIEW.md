# Review

The review of the whole tree against the owner's bar ("the standards I
want, the cleanest code and most performant"), by the `review` builder.
Every file under `src/`, `bench/`, `tests/`, `tools/` and `build*` was read
or scanned against the checklist of its brief; `src/text/output/` and the files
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
| M2 | `src/session/run/root.zig:458` | 4.5 ("never a silent fallback"); request 20 | a plan whose initialiser, bypass or estimator named a body not built ran without it; so did a card, a solve form other than replay, an integrator or a steady solver | `unbuilt`: one exhaustive switch per plan field, `Refusal.not_built` naming the field (DECISIONS V3) | fixed 78d8fb6 |
| M3 | `src/session/run/root.zig:313`, `src/analysis/op.zig:244` | 4.11 ("if a stage cannot be named by one region, the architecture is wrong there"); request 16 | the session's set-up and teardown and each lane batch's planes, parameter gather and copy-out were in no region: 5% to 16% of wall under 30 unknowns | each is the region of the data it makes or frees: `schedule` (lane gathering), `output` (results, names, teardown), `converge` (the limited lanes); `run.Outcome` rows written in place, no copy (DECISIONS V4) | fixed 78d8fb6, 6b1011d |
| M4 | `src/session/run/root.zig:348` | AM (no wrong number with no crash); test-plan | a refused batch's rows published the arena's uninitialised memory through the output layer | rows start as NaN; tested | fixed 78d8fb6 |
| M5 | `src/base/core/accuracy.zig` `invalidOption`, `src/session/run/root.zig:300` | AM ("input validated once at the edge") | the accuracy set's validation existed and nothing called it; a reltol of 2 ran | `run` returns `error.InvalidAccuracy` (DECISIONS V7); tested | fixed 78d8fb6 |
| M6 | `src/analysis/registry/analysis.zig:131` | the review's brief, item 4 (contract rows from presence to signature) | `run` was checked for presence and kind though the spine fixes its call | a `conform` shape for generic functions; every parameter type but the context's is fixed; the eight fixtures conform (DECISIONS V5) | fixed 78d8fb6 |
| M7 | `build.zig:400` | request 12a; style (modules imported by the graph) | the codegen probe built the kernel root with hand-written imports, so it did not compile the module the build compiles; the assertion cases did the same for `core` | both take their imports from new `codegen` and `asserts` entries of `build/modules.zon` through the graph's closure | fixed 6b1011d |
| M8 | `build.zig:190` | requests 12b and 24 | the PTX check named neither the five residual entries nor `lu_replay`, `lu_replay_solve` | the check names every exported entry | fixed 6b1011d |
| M9 | `build.zig:179` | request 17a; AM ("determinism is a test") | the counts of real cases under 1 and N workers ran only under a second command, `zig build test -Dprobe=true` | suites marked `probed` (`spine`, `bench_cases`) also run against an instance of the graph with the probe set the other way | fixed 6b1011d |
| M10 | `tests/registry/pickup.py` | request 17b; test-plan (a flaky test is fixed the same day) | a failed run left `found/tran.zig` behind and every later run failed | the work directory is emptied first; seen red with a stale file, green after | fixed ad7b7b8 |
| M11 | `src/solver/linear/matrix/{dense_lu,apply}.zig`, `sparse_lu/{replay,root,pivot}.zig`, `src/solver/nonlinear/newton.zig`, `src/device/kernel/{gather,reduce}.zig`, `src/device/technique/charge_flux_mna.zig` | 4.2 ("hide the index arithmetic behind one accessor in core/lanes.zig so the layout is one definition"); ARCHITECTURE 5 | 64 places wrote `entry * lane_count + lane` by hand | every one is `laneIndex`; the check in ARCHITECTURE 5 is now true (DECISIONS V6) | fixed 7a70d70 |
| M12 | `src/solver/linear/matrix/groups.zig` | clean (no duplicate of something in the tree); ponytail rung 2 | `groups.load`, `groups.store` duplicated `Lanes.load`, `store` for device pointers | `Lanes.load` and `store` take a slice, an array pointer or a GPU column; the duplicates are gone | fixed 7a70d70 |
| M13 | `build.zig.zon`, `vendor/gompute` | AM ("every dependency is pinned by commit and content hash"); the review's brief, item 5 | Gompute was a vendored copy | pinned by URL and hash; the hash matches a network git fetch of abd75e4; builds from the global cache here and from a fresh clone (DECISIONS V1) | fixed 05d8230 |
| M14 | `tests/codegen.zig` | AM ("an abstraction on a hot path carries an assembly probe"); zig step 4; the review's brief (every kernel body, the reduce, the dense LU's inner loops, the pool's chunk loop); request 12c | four pairs, none on a device, kernel or solver body | pairs pinned: the scalar family on RT at width 1 (EQUIVALENT) and 4 (IDENTICAL), the sample and sum bodies through `exec.mapRange` (IDENTICAL), `y = A x` (IDENTICAL), the dense LU's and the replay's lane solves (NEGATIVE); each hand side at width 4 is explicit `@Vector(4, f64)`, so the gen side is vector code (DECISIONS V8) | fixed in part 8bc8e79, 2d3afcb; left: the slot reduce's chunk (vector loop identical to the hand loop, set-up differs, the script says RESIDUE), the dense LU's factor, the limit kernels, the four other models, the pool's chunk loop (its per-run prologue holds atomics a hand loop has not) |
| M15 | every file, by `tools/check_style.py` | style (at most 500 code lines before the tests) | none is over: the largest is `src/session/plan/place.zig` at 411 code lines. Two places the checker does not count: `docs/documents.zig` is outside the gate's paths (11 lines, checked by hand: it passes), and nothing after `// ---- tests ----` is counted or checked, so production code there would be invisible; no file has a non-test declaration below that separator (checked by script) | none needed | checked |

## Should fix

| # | File and line | Rule | Finding | Fix | Status |
|---|---|---|---|---|---|
| S1 | `src/device/assembly.zig:298` | branchless (`%` by a runtime value per element); 4.11 | `limitedLanes` took `index % lane_count` per element, and ran outside every region | a loop over entries, then lanes; called inside `converge` | fixed 6b1011d |
| S2 | `src/solver/linear/sparse_lu/root.zig:143` | AM ("a speed claim cites a benchmark"); the bench's verdict "fix the code" on lane batches | each lane's first factor was a fresh pivoted factor and then a replay of the same values | a lane replays on trial once the planes hold the order's own sequence and factors afresh only if that fails; bitwise its own first factor (DECISIONS K10). `ensemble_op` wall 17.7 to 14.5 ms (factor 9.3 to 6.5), `prelayout_sweep` 0.851 to 0.712 ms | fixed a210400 |
| S3 | `src/device/assembly.zig:60` | docs | the doc comment of `Site` repeated its first line | removed | fixed 6b1011d |
| S4 | `bench/circuits/{root,chain,sram,flip_flop}.zig` | AM (no dead code); api (pub only when called) | `chain_supply`, `chain_input`, `sram_supply`, `counter_clock` and the constants behind them, `word_line_source`: no caller | removed | fixed a8a01e7 |
| S5 | `src/session/sched/requests.zig`, `src/solver/linear/matrix/dense_lu.zig` | AM (no dead code) | `Requests.edgeCount`, dense `Symbolic.factorNonzeros`: only their own tests called them | removed; the tests read the table | fixed a8a01e7 |
| S6 | `src/base/core/handles.zig:44` | docs (rank 6, reason) | `kind_name` looked dead; removing it collapses every handle kind into one type (the comptime block caught it) | kept, its doc comment says why it exists | fixed a8a01e7 |
| S7 | `src/kernel/exponential.zig`, `build/registry.zig`, `build.zig`, `tools/bench.zig` | docs (every `pub` item) | `name`, `Params`, `Options`, `build`, `main` had no doc comment | written | fixed a8a01e7, 6b1011d |
| S8 | `src/solver/linear/sparse_lu/symbolic.zig:239` | assertions (a bound on every loop) | the reach walk's `while (true)` stated its bound in a comment only | counted and asserted | fixed a8a01e7 |
| S9 | `src/solver/linear/sparse_lu/replay.zig:53`, `dense_lu.zig`, `apply.zig` | assertions (two per function, entry and exit) | the lane bodies the GPU entries share asserted nothing | the group's bound and the thresholds asserted; documented | fixed 196f445 |
| S10 | `src/session/run/root.zig` (`batch`) | 4.11 | the `plan` region stayed open when `place` refused a pin | closed before the refusal | fixed 78d8fb6 |
| S11 | `src/analysis/op.zig` | style (names are full words) | `const c = context;` | the context named in full | fixed c542606 |
| S12 | `bench/bottleneck/measure.zig` (`Refusal`, `refusal`) | AM (no dead code) | unreachable once the bench is always ReleaseFast with the probe in | removed with its test; the suite's zero-cost test kept | fixed 6b1011d |
| S13 | `docs/ARCHITECTURE.md` sections 6.2, 9, 12, 15, 16 | the review's brief, item 4 (contracts against the code) | stale: the bench "pinned to the dense LU", a refusal stage, `run` presence-only, known gaps closed long ago (requests 12, 16, 17) | rewritten to the code | fixed 54b890d |
| S14 | `docs/PROVENANCE.md`, `docs/DECISIONS.md` | the review's brief, item 4 | a row said the sparse LU was "nothing ported yet"; `tools/check_style.py` was "copied" though patched; brief 6.2, 6.3, 6.5, 6.8, 6.9 had no entry | corrected; "Brief section 6, default by default" added | fixed 54b890d |
| S15 | `src/device/model/models/*.zig`, `src/kernel/evaluate/entries.zig`, `src/session/plan/machine.zig`, `src/device/kernel/limit.zig`, `src/device/model/{contract,family}.zig` | assertions (two per function on average) | 0 to 0.3 assertions per function: straight-line model bodies, hand-written GPU entries, comptime contracts (whose checks are compile errors), the machine file's parse | none | left: the GPU entries and model bodies compile for three targets and their contracts are comptime; asserting there is the next pass |
| S16 | `src/device/kernel/reduce.zig:97` | zig step 4 (the probe proves no residue) | the slot reduce's chunk has no pinned pair (M14) | none | left: its vector loop is the hand loop's, instruction for instruction; the static difference is the slot loop's register allocation |
| S17 | `src/device/assembly.zig:410` | dod (dispatch per batch) | `gather` runs one pool run per unknown column of a batch (marked `ponytail:`) | none | left: the bench shows no wake cost at this size |
| S18 | `src/device/technique/charge_flux_mna.zig:293` | api (pub when another module calls it) | `capacitance` has one caller, `tests/slice.zig` | none | left: it is the C plane AC and the transient will read; the test is its oracle today |
| S19 | `src/solver/nonlinear/newton.zig` (`update`) | ponytail | `old + scale * step` is computed in the test loop and again in the move loop | none | left: two multiply-adds per unknown per iteration, under 1% of `converge` |
| S20 | `tests/codegen.zig` | zig (the pool's chunk loop) | no pair for `exec.Pool.run`'s chunk loop | none | left: see M14 |

## Notes

| # | Where | Rule | Note |
|---|---|---|---|
| N1 | `src/core/query.zig`, `src/core/variants.zig` | test-plan (every test names its oracle) | their two tests have no oracle comment: the lines are ESpice's, and docs/PROVENANCE.md pins them by line range |
| N2 | `src/base/events/`, `src/solver/integrate/`, `src/estimate/` | AM (no dead code) | contract types and accessors whose only callers are tests: the registered items' contracts, built ahead of their consumers as brief step 7 asks |
| N3 | `src/session/plan/plan.zig:307`, `bench/circuits/cells.zig:130` | assertions | `bufPrint(...) catch unreachable` into fixed buffers sized for their text: an assertion in effect |
| N4 | the probe | 4.11 | about 30 ns per region call is the probe's own clock reads, 2% to 10% of wall under 30 unknowns; no stage owns it (docs/BENCH.md 4.3) |
| N5 | `src/session/run/root.zig` (`unbuilt`) | 4.9 | a pinned thread count is advice: the pool is the caller's (DECISIONS V3) |
| N6 | `src/base/exec/pool.zig` | F5 | one futex wake and sleep per run, no spin; the bench's `schedule` region does not show it yet |
| N7 | D22 | 4.3 | a staging cell's writer and reducer are not the same worker; flagged for the owner (docs/REPORT.md) |
| N8 | the bench | 4.11 | `symbolic` is the weakest region of the large ring (30% of 12 ms); minimum degree and the technique's system are the next code to measure |
| N9 | `src/device/kernel/sum.zig` | style (imports at the top) | the GPU entries import `core` at their call site |

## Second review

The second review, after phases 1 to 7 (`git diff --stat e1cbad7 e132861`:
505 files, 223k lines with the generated fixtures and research logs; about
44k lines of code in 262 files). Every changed file under `src/`,
`bench/`, `tests/`, `tools/` and `build*` was read or scanned against the
checklist of the first review's brief, with the three questions of the
second: duplication across builders, seams and options with no second
case or no reader, and the layout against docs/ARCHITECTURE.md. The scans
are scripts over the tree (functions defined in more than one file, the
layout's arithmetic outside `laneIndex`, `pub` items without an outside
caller, assertion density, unbounded loops, `else` arms, prints, paths the
docs name), then each hit read by hand. Out of bounds as before, plus
`models/` and the generated VerA code; `src/device/vera/` and
`src/device/model/vera_map.zig` were reviewed for cost and clarity, and the
device interface was not changed. Rules cited as in the first review,
plus **se** the `spice-engine` skill.

Counts: 9 must fix (9 fixed), 13 should fix (5 fixed, 8 left, one of them on purpose), 8 notes.

### Must fix

| # | File and line | Rule | Finding | Fix | Status |
|---|---|---|---|---|---|
| R1 | `src/solver/linear/matrix/gmres.zig:300-346`, `torn_krylov/root.zig`, `torn_krylov/mesh.zig`, `src/analysis/periodic/conversion.zig:286`, `src/base/core/waveform.zig:175` | 4.2 ("one accessor"); ARCHITECTURE 5 ("no other file writes that arithmetic"); DECISIONS V6 | 33 places in code written after V6 wrote `entry * lanes + lane` by hand | each is `laneIndex` | fixed 21c77cb |
| R2 | ten files: `pss.zig`, `tran.zig`, `balance.zig`, `conversion.zig`, `flow.zig`, `gmres.zig`, `minimum_degree.zig`, `nested_dissection/root.zig`, `symbolic.zig`, `charge_flux_mna.zig` | clean (no duplicate in the tree); ponytail rung 2 | ten private copies of `take`, the carve of a buffer sized once | one `core.take`, asserted and tested in `core/tables.zig:85` | fixed 21c77cb |
| R3 | `src/analysis/operating_point/waves.zig` (`solveDense`), `src/solver/steady/shooting.zig` (`solveDense`) | clean; the brief ("keep the better one, port its callers, delete the other") | two dense row-major Gaussian eliminations with partial pivoting, one per builder | one, `dense_lu.solveDense` (`dense_lu.zig:341`), with its singular test; the wave pass solves in place on its residual | fixed bcddf94 |
| R4 | `newton.zig` (`update`), `pss.zig` (`within`), `balance.zig` (`within`), `waves.zig` (`newtonStep`) | se step 3 ("one acceptance function serves every solver path") | four copies of SPICE's row test, two forms (`|new - old|` and `|change|`) | one, `newton.rowWithin` (`newton.zig:225`), ngspice's form, lane-generic; the three scalar callers use width 1 | fixed 5ad9503 |
| R5 | `tools/bench.zig:80` | 4.11 ("one command"); request 37 | with both streams in one file the tables were lost or glued to TSV lines: two positional writers each wrote at their own offset of the same file | streaming writers; a three-case log checked by eye, every table whole | fixed 81a2623 |
| R6 | `src/analysis/tran.zig:610` (`residualAt`) | ARCHITECTURE 3 and DECISIONS V4 (nothing between the first and last region outside one but the probe's clock reads) | the dense output, the sources at its times, `C`'s pull, `C x'` and the charges of a crossing check or an audit sample ran in no region | charged to the stage that reads them (`events` or `step_control`) and to `assemble` | fixed 8b4bc22 |
| R7 | `docs/ARCHITECTURE.md` sections 2, 10, 11, 12 | the brief, item 1 (the architecture describes the code) | `registry`'s imports and `bench_cards` missing; seams "five models", "thirteen rows"; no row for the linear solver, the element, the integrator, the steady solver or the registered items' choices; a test row naming the removed `refusal`; section 12 said no card had run a kernel and six registered items were gaps | rewritten to the code | fixed 0966568 |
| R8 | `docs/REPORT.md` | the brief, item 5 | the report was the first review's: one transient case, no card, thirteen gaps | rewritten for the owner as the tree stands | fixed with this table |
| R30 | `tests/devices.zig:187` (`randomInputs`) | AM (a gate passes by exit code; a wrong number with no crash); test-plan | `zig build test -Doptimize=ReleaseFast` failed at the base: the finite-difference test left a stateful model's committed-bit inputs undefined, 0xAA bytes in Debug and a NaN in ReleaseFast, since the toggle and the NAND landed | each bit drawn as 0 or 1; red under ReleaseFast at the base and before the fix, green after | fixed 6a74b79 |

### Should fix

| # | File and line | Rule | Finding | Fix | Status |
|---|---|---|---|---|---|
| R9 | `sparse_lu/{pivot,root,solve_forms}.zig` (`lengthOf`) | clean | three copies of a plane's length | one, `element.lengthOf` | fixed 21c77cb |
| R10 | the test sections of 25 files, `tests/assembly.zig`, `tests/gpu_oracle.zig` | DECISIONS V6 | about 80 tests indexed planes by hand | `laneIndex`; the hand sides of `tests/codegen.zig` stay hand-written, being the probe's reference | fixed da1feed |
| R11 | `src/solver/linear/sparse_lu/front.zig:209` | AM ("a known failure is a named marker"); request 23 | a test asserting the stub's `NotBuilt`: the known gap `exact_product_front` under a second mechanism | deleted; the row's check is the one test | fixed cd58be8 |
| R12 | `src/device/model/models.zig`, `src/device/model/root.zig` | docs (headers accurate) | "the five hand-written models": there are eight | corrected | fixed 4567a5c |
| R13 | `docs/PROVENANCE.md` | the brief, item 4 | a row for `src/solver/linear/nested_dissection.zig`, "nothing ported": the file is `sparse_lu/nested_dissection/`, ported, with its own row | removed | fixed 0966568 |
| R14 | `bench/noise_one_instant.zig:48` | AM (one marker per known failure); request 23 | the one bench case with a gap names a request, not a row of `tests/known_gaps.zig`: a second gap mechanism | none | left: the row needs a check that runs A6 on a transient's recorded trajectory, which waits for request 32 (the transient filling a `trajectory.Store`) ; closed with TN1: the case runs, and the second mechanism, a case's status, is out |
| R15 | `src/analysis/tran.zig` (`audited`, `locate`) | DECISIONS V4 | the B5 audit's defect sums and the crossing decision are O(unknowns x lanes) loops outside regions | none | left: `tran.zig` is at 499 of 500 code lines; the fix is the transient's batch as a module of its own (an analysis directory is globbed, so it cannot hold a sibling file) |
| R16 | `tests/codegen.zig` | AM ("an abstraction on a hot path carries an assembly probe"); zig step 4 | the lane bodies added since the first review (supernodal refactor and solve, the three solve forms, GMRES's lane steps, the step machine's bounds, the pull by existence, the bypass) have no pinned pair | none | left: each is generic over the lane family, held bitwise to its width-1 instantiation by its tests, and the element seam is proven by `replay_solve_w4` (NEGATIVE through `element.Real`); a hand side per body is the remaining work |
| R17 | `src/session/calibrate/*.zig`, `src/device/vera/card.zig`, `src/analysis/registry/case.zig`, `sparse_lu/schedule.zig`, `device/models/{sql,toggle,nand}.zig`, `kernel/evaluate/entries.zig` | assertions (two per function on average) | 0 to 0.6 per function | none | left: the GPU entries and model bodies hold none by design (first review S15); the calibration is a measuring tool whose inputs are its own; the rest is the next assertion pass |
| R18 | `src/session/plan/plan.zig` and others: `bisect.weightsOf`, `watch.sideOf`, `stage.columnsNeeded`, `host.passTime`, `levels.costPerSample`, `noise_sources.temperature_kelvin` | api ("pub when another module calls it today") | `pub` with callers in their own file only | none | left: no behaviour; dropping `pub` is a sweep for the next pass |
| R19 | `src/device/vera/card.zig:42` (`set`), `:72` (`instance`) | dod (fixed tables: `StaticStringMap`); cost | each call compares the name with every parameter of the model, unrolled (about 900 for BSIM4) | none | left: once per card value, cold; a comptime map changes the library's generated code and its compile time, not measured here |
| R20 | `src/solver/linear/eigen/dense_eigen.zig:137` (`factor`, `solve`) | clean | a third dense elimination, LINPACK's `dgefa`/`dgesl` | none | left on purpose: it factors once and solves many (inverse iteration) with a relative pivot floor; `solveDense` is the one-shot form |
| R29 | `src/registry/technique.zig:22` | the first review's brief, item 4 (contract rows from presence to signature where the spine fixes the signature) | the technique contract names `unknowns`, `stampLinear` and `assemble`; the analyses also call `stampCompanion`, `assembleTransient`, `stampSources`, `capacitance`, `deviceCharges` and `charges` on it, so a second technique missing one fails inside an analysis instead of at the registry naming its file | none | left: one technique exists; the rows are one entry each in `required` with their signatures, the work for whoever adds the second |

### Notes

| # | Where | Rule | Note |
|---|---|---|---|
| R21 | request 42, `mixed_signal_counter`, `periodic_steady_state` | 4.11 (unattributed above a few percent) | the 15% to 19% unattributed is the probe's own clock reads: 33.0 to 33.5 ns per region call on four cases (60,000 to 81,000 calls), before and after R6; R6 moved 660 calls of work into regions and left the share where it was |
| R22 | `src/session/plan/machine.zig` (`cache_bytes`, `memory_channels`, `wave_width`, `tensor_teraflops`, the stream rates, `sockets`, `numa_nodes`) | the brief's question (rows nothing uses) | written by the calibration, read by no price; kept because brief 4.9 names each as a machine-file row |
| R23 | `bench/bottleneck/report.zig:281`, `src/session/calibrate/timing.zig:53` | clean | two medians: a fixed odd count of `u64` and any count of `f64` with a spread; different shapes, kept |
| R24 | `gmres.Space` with three drivers (`balance.zig`, `conversion.zig`, `torn_krylov/root.zig`) | api (the caller owns flow) | one GMRES; each caller writes its own Arnoldi loop because it applies its own operator and preconditioner: a request loop, not a duplicate |
| R25 | `plan.Linear.dense_lu` | the brief's question (a knob for measurement only) | pin-only, but also the sparse LU's test oracle and two GPU entries; stays |
| R26 | `src/solver/linear/torn_krylov/tests.zig` | style (tests below the separator) | a test-only file beside `root.zig`, imported from its tests; all test code, so nothing ships |
| R27 | `src/device/model/vera_map.zig:115` (`prepare`) | cost | the layout check runs per card, not once per model: cold, a few comparisons |
| R28 | the build loop | the brief, item 3 | after a unique edit to `src/base/core/root.zig`, `zig build test` took 29 to 41 s on the base (median 32.8 s of 7) and 35 to 44 s at the review's head (median 40.9 s of 7), alternated; the per-step compile and run times summed to 43.1 s and 44.5 s on one alternated pair. Nothing regressed that a step shows; the wall spread is the two vCPUs' scheduling. `check --watch -fincremental`: first build 307 s, then 0.60 to 0.66 s per re-check |

### Measured

Bench (`zig build bench -Dprobe`, the base binary and the head binary
alternated, three pairs base first and three head first; medians of the
six runs' medians, each run five timed repeats; load 0.8 to 1.2 on 2
vCPUs that share one core). The cases on the changed paths:
`harmonic_balance` (90% GMRES) 3.347 to 3.341 ms, `periodic_steady_state`
13.825 to 13.742 ms, `mixed_signal_counter` 14.336 to 14.331 ms. Every
other case moved by less than its own spread; eight more alternated pairs
on the four that moved most (`postlayout_thin_dc`, `postlayout_thick_dc`,
`prelayout_sweep`, `tran_prelayout_bsim4_sweep`) gave ratios 1.009 to
1.020 against spreads of 8% to 15%, and the largest of them is 80% BSIM4
evaluation in the model library, which no change touched. The full table
is docs/BENCH.md section 22; the head's every case with its weakest region is
docs/REPORT.md section 6.

Gates at hand-back, by exit code, from the working tree and from a fresh
clone of `6c58e66` with its own cold cache (seconds in the clone, `-j1`):
`zig build` 469, `zig build test` 37, `test -Dprobe=true` 24,
`test -Doptimize=ReleaseFast` 539, `test-slow` 21, `bench -Dprobe` 34,
`test-release -Drelease` 93, `tools/check_style.py` 0; every one exits 0,
and no test prints on a passing run (every log but the bench's is empty).
