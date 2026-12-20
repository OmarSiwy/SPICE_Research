# Architecture

This file says what the data is, who owns it, in what order it flows, and
what a new file must declare. Later builders read this instead of the
foundation's code. It is kept current: a change that moves a table, a module
edge or a contract edits this file in the same commit.

Status words used below: **real** (built and tested), **reserved** (the name
and the contract exist, the body is another builder's).

## 1. The six data questions, for the core

1. **What goes in, what comes out?** In: an immutable circuit (unknowns,
   per-model device batches, linear elements, the sparsity pattern), a table
   of queries with dependency edges, an accuracy option set and a machine
   file. Out: one result per query, written through `src/output/`, and,
   with `-Dprobe`, one ledger of calls, items and nanoseconds per region.
2. **How many?** Unknowns: 10 to 795,000 measured, so `u32` handles.
   Matrix slots: up to about 1e7. Staged contributions: a small multiple of
   the slots. Device instances per model: 1 to 1e5. Lanes per batch: 1 to
   16,384. Queries: tens to thousands. Regions: 15, closed. Workers: 1 to
   the core count.
3. **How wide?** Handles `u32` with the top value as sentinel. Offsets into
   slot and cell arrays `u32`. Region `u8`. Analysis tag `u16`. Answer
   values `f64`; preconditioner and estimator-level values `f32` or `f64`,
   chosen per kernel. Ledger counters `u64` (a sum, not an element).
4. **Access pattern?** Per Newton iteration: device columns read in instance
   order, staging cells written in contribution order, each slot's segment
   summed in order, value planes walked entry by entry with the lanes of one
   entry adjacent. The pattern, the slot map and every symbolic result are
   read every iteration and written once per topology.
5. **Lifetime?** Circuit and symbolic data: the topology epoch. Value planes
   and staging: the batch. Query rows: the session. Ledger: the session.
   Each is one allocation sized from a named capacity; nothing grows after
   it is built.
6. **Parallel?** Three independent axes. Lanes (independent points of one
   batch) are SIMD lanes or GPU threads. Elements (instances, slots) are
   chunks across the thread pool. Queries with no path between them in the
   dependency DAG are workers. Chunk boundaries never depend on the worker
   count, so 1 and N threads give the same bytes.

## 2. Module map

Each row is one build module, imported by name. The graph is data:
`build/modules.zon` lists every module leaves first, with the modules it may
import, and `build.zig` panics on an import of an entry listed below the
importer. **Adding a module is one entry in that file; `build.zig` is not
edited.** The same file lists the suites under `tests/` and the compile-fail
cases.

| Module | Root | May import | Owns | Status |
|---|---|---|---|---|
| `core` | `src/core/root.zig` | std | handles, tables, the pattern and slot map, the lane family, accuracy, precision roles, requirement codes, lever classes, query rows; the result boundary | real |
| `probe` | `src/probe/root.zig` | `core` | the region enum, the ledger, the scope | real |
| `exec` | `src/exec/root.zig` | `core`, `gompute` | backends, the thread pool, the kernel run, typed launches, device columns, the device vocabulary, `math` | real (GPU run path compiled, never run on a card) |
| `device` | `src/device/root.zig` | `core`, `exec` | the device contract and its validation, the scalar family, the five models, typed batches, the staging layout and pull maps (docs/DEVICE_INTERFACE.md) | real |
| `events` | `src/events/root.zig` | `core` | committed device state (read-only view, commit, discard, snapshot, restore), breakpoints clipped, crossings located on a cubic and decision 6.12, partitions and event records (section 17) | real |
| `solver` | `src/solver/root.zig` | `core`, `exec`, `events` | the linear operator (`apply`), sparse LU with frozen-pattern replay (the default; real and complex, solve and transposed solve), the lane-batched dense LU (a pin), the dense generalised eigensolver (pole-zero), Newton's per-lane acceptance; lane kernels with GPU entries; the time-integration purpose (coefficient tables, the companion, the past, ngspice's step control, the lane clock, watched crossings, B5's step machine, dense output, defect ledger, trajectory store); the registered items' contracts (section 17) | real (sparse and dense LU, the time loop's pieces, B5, A6 under backward Euler); other registered items known gaps |
| `estimate` | `src/estimate/root.zig` | `core` | point sets with replicates, levels and their allocation, the telescoping combiner, importance weights, the linear surrogate, B4's driver (section 17) | real |
| `kernel` | `src/kernel/root.zig` | `core`, `exec`, `device`, `solver` | element functions and their GPU entries: the sample (`exponential`), the evaluation kernel of each model and mode, `gather`, `reduce`, `limit` (`Limit`, `Shift`), `sum`; exports the solvers' entries | real |
| `assembly` | `src/device/assembly.zig` | `core`, `probe`, `exec`, `device`, `kernel` | the device stage of the spine: the layout, the stage planes, `evaluate` and `assemble` with their regions | real |
| `registry` | `src/registry/root.zig` | `core`, `probe`, `exec`, `assembly` | the contracts of globbed files | real |
| `operating_point` | `src/operating_point.zig` | `core`, `probe`, `exec`, `solver`, `device`, `assembly` | the operating-point Newton batch `op` and `dc` share: `Batch`, `Context`, `Point` (a source value, a field value and nodesets per lane), `prepare`, `solve` (DECISIONS SS6) | real |
| `small_signal` | `src/small_signal/root.zig` | as `operating_point` | what the small-signal analyses share: `G` and `C` at a lane batch of operating points, `G + jwC` of frequency lanes, sweeps, noise sources, parameters, the pivot order at the operating point (section 18) | real |
| `analyses`, `techniques`, `cases` | generated | `registry`, one module per globbed file | the tag enum, the entry table, `Module(tag)` | real: `op`, `tran`, `dc`, `ac`, `tf`, `pz`, `sp`, `noise`, `sens`, `charge_flux_mna`, sixteen cases |
| `circuit_core` | `src/root.zig` | all of the above except `circuits`, `cases` | re-exports | real |
| `circuits` | `src/bench/circuits/root.zig` | `core`, `device` | the bench's circuit generators: chain, ring (bare, RC-wired, slow supply), SRAM-like array, toggling flip-flops, RC ladder and mesh | real |
| `assembly_on` | `src/device/assembly.zig` | as `assembly`, with `probe=probe_on` | the device stage with the probe compiled in, for `tests/assembly.zig` | real |
| `probe_on`, `probe_off` | `src/probe/root.zig` | `core` | the probe compiled in and compiled out whatever `-Dprobe` says, for tests; imported as `probe=probe_on` | real |
| `measure` | `src/output/measure/root.zig` | `core` | `.meas` evaluation over a result | real, ESpice's, unchanged |
| `output` | `src/output/root.zig` | `core`, `measure` | the writers (raw, CSV, PSF, Touchstone, CITI, SST2, FSDB, print), plots and the session | real, ESpice's, unchanged; no importer yet |
| `sched` | `src/sched/root.zig` | `core`, `exec` | the request tables (queries, edges), the schedule (waves, lane batches, symbolic steps), the run; section 13 | real |
| `plan` | `src/plan/root.zig` | `core`, `probe`, `exec` | the machine file, problem features, the registered items and the accuracy contract, the cost model, `place` and the plan; section 14 | real |
| `run` | `src/run/root.zig` | everything above but `circuits`, `cases` | the spine of a session (section 15) and the features of a lane batch | real |
| `bottleneck` | `src/bench/root.zig` | `core`, `probe`, `exec`, `device`, `registry`, `plan`, `run`, `analyses` | the bench's runner and report, and the machine file it prices against (section 16) | real |
| `documents` | `docs/documents.zig` | std | docs/TESTING.md embedded, so the known-gap suite's check of it is keyed on its contents | real |

Rules:

- **Only `src/exec/` names Gompute.** Kernel files reach the device-safe math
  as `exec.math` and the GPU vocabulary as `exec.device`. A Gompute upgrade
  is one directory.
- **Only the spine opens a probe region**, once per batch. `exec` and
  `kernel` do not import `probe`.
- A globbed file (`src/analysis/*.zig`, `src/technique/*.zig`, `bench/*.zig`)
  is its own module and imports other modules by name, never by path.
- Later modules (`device`, `solver`, `sched`, `plan`, `estimate`, `events`)
  are one entry each in `build/modules.zon`, placed below
  everything they import. A module that analyses or techniques import goes
  above the `techniques` entry and is added to the `imports` of the two
  registries; a module that imports a registry (`sched`, `plan`) goes below
  it. An import written `alias=module` imports `module` under the name
  `alias`.

## 3. The spine of one query

One function per pipeline; each stage is one transform over whole tables and
reports exactly one region. If a stage cannot be named by one region, the
architecture is wrong there.

| Order | Stage | Reads to writes | Region | Items counted |
|---|---|---|---|---|
| 1 | place | machine file, features, accuracy to plan row | `plan` | queries |
| 2 | schedule | query rows, edges to ready set, lane batches; per batch its lanes gathered and its working planes made | `schedule` | rows gathered (lanes, per batch) |
| 3 | symbolic | pattern to ordering, slot map, pivot sequence | `symbolic` | slots |
| 4 | stamp linear | linear elements, step size to linear plane | `stamp_linear` | slots written |
| 5 | transfer | host planes to device columns and back | `transfer` | bytes |
| 6 | launch and sync | queued launches to finished launches | `launch_sync` | launches |
| 7 | evaluate | unknown plane, instance columns to staging cells | `evaluate` | instances times lanes |
| 8 | assemble | staging cells, slot map to matrix planes | `assemble` | slots times lanes |
| 9 | factor | matrix plane, pivot sequence to factor | `factor` | multiply-add pairs |
| 10 | solve | factor, right-hand sides to solutions | `solve` | right-hand sides |
| 11 | converge | iterates, accuracy to convergence mask; each lane whose solve ended to its next rung of the continuation ladder | `converge` | lane iterations |
| 12 | step control | charges, accuracy to next step | `step_control` | steps |
| 13 | events | dense output, device state to event times | `events` | events |
| 14 | commit and snapshot | accepted state to committed state | `commit_snapshot` | bytes |
| 15 | output | a batch's results into the session's rows; the result table, its names and the files through `src/output/`; teardown | `output` | bytes |

Stages 4 to 14 repeat inside one query; the region is charged once per batch
each time. Set-up and teardown are the stage of the data they make or
free (DECISIONS V4): nothing a run does between its first and last region
is outside one but the probe's own clock reads. The call site is:

```zig
const scope = probe.begin(io);
evaluateBatch(...);
probe.end(scope, io, &ledger, worker, query, .evaluate, instance_count);
```

With the probe off, `Scope` and `Ledger` are zero-sized and both calls
compile to nothing (`tests/codegen.zig`, pair `gen_probe_off`, verdict
FOLDED: the compiler merges the wrapped loop and the bare loop into one
symbol).

## 4. Hot tables

Every table is SoA, sized once from a named capacity, and asserts against it.

| Table | Owner | Field | Width | Notes |
|---|---|---|---|---|
| `Pattern` | `core/pattern.zig` | `column_starts[n + 1]` | `u32` | CSC; rows ascending within a column |
| | | `row_of[slot]` | `UnknownId` (`u32`) | |
| `SlotMap` | `core/pattern.zig` | `segment_starts[slot_count + 1]` | `u32` | slot `s` sums cells `segment_starts[s] .. segment_starts[s + 1]` |
| | | `cell_of[contribution]` | `CellId` (`u32`) | where a device writes its `k`-th contribution; ground contributions land past the last segment |
| value plane | its stage | `values[entry * lane_count + lane]` | `f64` (answer) or the kernel's role type | section 5 |
| staging plane | assemble | `stage[cell * lane_count + lane]` | as the plane it feeds | written and reduced by one worker |
| queries | `core/queries.zig` | `analysis` | `u16` | backing integer of `analyses.Tag` |
| | | `params` | `u32` | row in that analysis's parameter table |
| dependencies | `core/queries.zig` | `prerequisite`, `dependent` | `QueryId` (`u32`) each | one row per edge |
| ledger | `probe/ledger.zig` | `calls`, `items`, `nanoseconds` at `[worker][query][region]` | `u64` each | one block per worker, cache-line aligned |
| `Circuit` | `core/circuit.zig` | node names, `unknown_count`, linear tables (`voltage_sources`, `resistors`, `grounded_capacitors`, `coupling_capacitors`), `linear_only`, `device_touched` | `NodeId`, `UnknownId` (`u32`), `f64` | immutable after `Builder.finish`; one arena. Unknowns: nodes, then source branches, then internal unknowns batch by batch |
| `Batch` | `core/circuit.zig` | `terminals[t * count + i]`, `values[f * count + i]`, `card`, `class_of`, `representative` | `NodeId`, `f64`, `u32` | one per card; the cold description (DECISIONS D18) |
| `Layout` | `device/assembly.zig` | `offsets` per batch, `entries` (the gather tape) | `u32` | per topology; a ground terminal names the plane's last entry, kept at zero |
| stage planes | `device/assembly.zig` | `unknowns`, `fields`, `cells`, each `[entry * lane_count + lane]` | `f64` | per lane batch; what the kernels walk |
| `PullMap` | `device/staging.zig` | `segment_starts` (a view of the `SlotMap`), `terms` | `u32`, `Term` (`packed struct(u32)`: a 31-bit cell and a sign) | per topology and destination plane |

Handles are `core.Handle("kind")`: an `enum(u32)` with `none` as the top
value, built with `.from(index)` and read with `.index()`. A handle of one
kind does not coerce to another. Later tables define their own kinds the
same way (`core.Handle("node")`).

`core.Table(Row, Id)` stores one array per field of `Row`, is sized once by
`init(gpa, capacity)`, and `append` asserts `len < capacity`.

## 5. The lane axis

A **lane** is one independent point of a batch: a sweep point, a Monte Carlo
sample, a frequency, a time sample. Timesteps, Newton iterations and
harmonics are chains and are never lanes.

**The one layout rule.** Every value array a batched kernel walks stores the
lanes of one entry adjacently:

```zig
index = core.lanes.laneIndex(entry, lane, lane_count)   // entry * lane_count + lane
```

This is the form a SIMD lane load wants on the CPU, and the other order cost
8 to 10 times in a saturated batched refactor on an A100. No other file
writes that arithmetic: kernel and solver bodies index every plane through
`laneIndex` and read and write it through `F.load` and `F.store`, which take
a slice, an array pointer or a GPU column (DECISIONS V6).

**The lane family.** `core.lanes.Lanes(T, W)` is the type a kernel body is
generic over. `T` is `f32` or `f64` (the kernel's precision); `W` is the SIMD
width. `F.Scalar` is `T`; `F.V` is `T` at `W == 1` and `@Vector(W, T)`
otherwise; `F.Mask` is `bool` or a `W`-bit integer. The surface: `splat`,
`select`, `cmp`, `any`, `all`, `both`, `either`, `not`, `lane`, `each`,
`load`, `store`, `none`, `every`. Nothing in it reduces across lanes, so no
decision couples them. The width-1 instantiation is the scalar oracle of
every wider one, bitwise. That the wider one is SIMD is checked in the build:
the width-4 instantiation of the sample body must hold a packed 256-bit
divide (`tests/codegen.zig`, `wide_body`).

**Precision roles.** `core.precision.Role` is `answer`, `preconditioner` or
`estimator_level`. An answer is always `f64`; the other two are `f32` or
`f64`, chosen by the plan per kernel. A kernel that fixes its `Scalar`
writes `comptime assert(core.precision.allowed(role, precision))`, so a
narrow answer does not compile; the planner calls the same function at plan
time.

## 6. Contracts

### 6.1 Kernel body

A kernel is one file in `src/kernel/` (or a model file in `src/device/`)
whose namespace declares:

```zig
pub const name = "sample_exponential";                // the GPU entry's exported name, unique
pub const Scalar = f64;                               // the kernel's precision
pub const Params = extern struct { ... };             // by value; every field a float or an integer
pub const input_count = 2;                            // columns read
pub const output_count = 1;                           // columns written
pub inline fn body(comptime F: type, in: [input_count]F.V, params: Params) [output_count]F.V
pub fn entry(<input_count> exec.device.Global(Scalar), <output_count> exec.device.Global(Scalar),
             count: u64, <each field of Params in order>) callconv(exec.device.entry_callconv) void
```

- `body` is straight-line: `F.select`, `@max`, `@min` in place of branches
  on data. Transcendental functions come from `exec.math`, which gives the
  same bits at every width, on the GPU and at comptime.
- `entry` is the width-1 GPU wrapper: one thread per element, guarded by
  `exec.device.globalIndex() < count`. Its parameter list is the flattening
  of the declaration above; `exec.Launch` checks that at compile time and
  names the kernel and the parameter on a mismatch.
- `src/kernel/root.zig` lists the kernel and exports its entry. That root is
  compiled once for the host and once per GPU target. In a GPU compilation
  it gets the imports of the `kernel` entry of `build/modules.zon`, and what
  those import in turn, each built for the GPU target. So every GPU entry is
  exported from the kernel root, and a module it reaches must compile for a
  GPU: no threads, no allocation and no file access in anything an entry
  calls. A second kernel root (Gompute compiles each root on its own, which
  matters for a generated model the size of BSIM4) is one more `KernelRoot`
  in `addKernelImages`; none exists today.

Call sites, the same on both backends:

```zig
exec.map(kernel.exponential, &pool, width, .{ .inputs = .{ v, is }, .outputs = .{out}, .params = p });
try launch.run(.{ .inputs = .{ &dv, &dis }, .outputs = .{&dout}, .params = p });
```

`exec.map` splits the range into chunks of `exec.chunk_len` elements, gives
each worker a contiguous block of chunks, runs `body` at `width` inside a
chunk and at width 1 on the tail of the last chunk.

Anything that is not a map runs on the pool directly:
`pool.run(chunk_count, &context, function)` calls
`function(context, chunk, worker)` once per chunk. Two rules keep it
deterministic. A chunk writes only memory that belongs to that chunk or to
that worker. A reduction writes one partial per chunk and the caller folds
the partials in ascending chunk order after `run` returns (the fixed-order
join); it never folds per worker, because the chunks a worker owns depend on
the worker count.

### 6.2 Analysis (`src/analysis/<name>.zig`)

| Declaration | Meaning |
|---|---|
| `pub const name: []const u8` | the name a user asks for |
| `pub const Params: type` | one plain struct per query row |
| `pub fn schema(circuit: *const core.circuit.Circuit) core.QuerySchema` | what a query publishes on a circuit |
| `pub const requires: core.requirements.Set` | the R-codes it needs |
| `pub const default_technique` | an enum literal naming a file in `src/technique/` |
| `pub const forms_lane_batches: bool` | whether the scheduler may gather its rows into one lane batch |
| `pub const family` | an enum literal of `plan.Family`: how the planner prices its lane batches |
| `pub const iterations_estimate: u32` | Newton iterations a row is expected to take, for `Features.newton_iterations` |
| `pub fn depends(params: Params) registry.analysis.Prerequisites` | the queries a row needs first, each an analysis name and a row of its table |
| `pub fn evaluations(params: Params, circuit: *const core.circuit.Circuit) u64` | the planner's estimate of device evaluations (`sched.Row.work`) |
| `pub fn run(comptime technique, gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void` | the spine of one lane batch: lane `l` is session row `lanes.rows[l]` at `table[lanes.parameterRow(l)]`; it writes each lane's values, whether it converged and its iterations into that row of `outcome`, and opens its own `schedule` and `output` regions around the stages |

### 6.3 Technique (`src/technique/<name>.zig`)

| Declaration | Meaning |
|---|---|
| `pub const name: []const u8` | |
| `pub const provides: core.requirements.Set` | the R-codes the formulation provides |
| `pub const System: type`, `pub const Planes: type` | the system of one topology; the values of one lane batch on it |
| `pub fn unknowns(gpa, circuit, layout) Allocator.Error!System` | builds the unknown table, the patterns and the pull maps from the circuit and its device layout |
| `pub fn stampLinear(system, circuit, stage, planes, volts, pool, width, site) void` | the step-size planes of a lane batch, once per step size |
| `pub fn assemble(system, stage, planes, x, pool, width, site) void` | the Newton system at an iterate, through the pull maps |

### 6.4 Bench case (`bench/<name>.zig`)

| Declaration | Meaning |
|---|---|
| `pub const name: []const u8` | the file's stem (checked): what `-Dcase` selects and the TSV keys on |
| `pub const row: []const u8` | the win-table row it stands for |
| `pub const Size: type`, `pub const size: Size` | the case's own size parameters, and the size the bench runs |
| `pub fn build(gpa: Allocator, size: Size) Allocator.Error!core.circuit.Circuit` | generates the circuit through the public API |
| `pub const analysis` | an enum literal naming a file in `src/analysis/` |
| `pub fn points(arena: Allocator, size: Size) Allocator.Error![]const <analysis>.Params` | the queries to run, one per parameter row; the runner checks the row type, naming the file, since the registry cannot see the analyses |
| `pub const expected_binding: probe.Region` | the region the research says should bind |
| `pub const evidence: []const u8` | what that rests on, citing the brief or a report |
| `pub const status: registry.case.Status` | `.runnable`, or `.{ .gap = "<the missing piece>" }` |

For 6.2 to 6.4 the check is `src/registry/`: a missing declaration or one of
the wrong kind fails the build with
`<path>: missing declaration \`<signature>\`` or
`<path>: declaration \`<name>\` has type ..., expected \`<signature>\``.
Every function's type is fixed in its contract row (shape `.signature`,
built from the file's own `Params`, `System`, `Planes` and `Size`); an
analysis's `run`, generic over the technique, is checked by shape
`.generic`: every parameter type but the context's, and the return type
(DECISIONS V5).

### 6.5 Requirements

R1 to R11 are `core.requirements.Code`. An analysis declares `requires`; a
technique, a solver and a device model each declare `provides`.

- Between analysis, technique and solver the check is
  `core.requirements.assertMet(who, required, provided)` at comptime, called
  where the combination is instantiated. An unmet code is a compile error
  naming the codes.
- The part that depends on which devices a circuit holds is
  `core.requirements.missing(required, provided)` at circuit build; a
  non-empty result is a refusal returned to the caller, never a fallback.

### 6.6 Linear operator (the one solver contract)

A linear solver is a type that declares:

```zig
pub const provides: core.requirements.Set;   // R5 adjoint, R6 complex, R9 matrix-free, as it has them
pub const lever: core.LeverClass;            // against frozen-pattern replay
pub fn apply(op, comptime F: type, x: []const F.Scalar, y: []F.Scalar) void          // y = A x
pub fn applyInverse(op, comptime F: type, b: []const F.Scalar, x: []F.Scalar) F.Mask // x = M^-1 b; set lanes failed
pub fn estimate(op) struct { condition: f64, growth: f64 }
```

Vectors are lane planes (section 5). Symbolic work is a separate value that
is built once per topology and shared by every lane. An iterative member
falls back to a direct one on stagnation, growth or a bad estimate; the
fallback is the caller's branch, in the spine.

As built (`src/solver/linear/`): `apply(pattern, values, x, y, ...)` is
`y = A x` for any values plane of a pattern, the same for every member.
`direct` puts the two direct members behind one closed enum (`Kind`,
`Symbolic`, `Numeric`, `factor`, `solve`), one switch per call; a lane's
failure is a per-lane flag, not an `F.Mask`, because a batch holds up to
16,384 lanes.

**Sparse LU** (`sparse_lu/`, exact, the reference). The symbolic step,
`Symbolic.init(gpa, pattern, ordering)`, once per pattern: a zero-free
diagonal (`transversal.zig`, MC21), then the columns whose only row left is
their own pivot row (the leading block of a block triangular form: a
grounded source's branch), then minimum degree on the matched pattern
(`minimum_degree.zig`, ported AMD); the structure of L and U under that
sequence by the Gilbert-Peierls reach, the level sets, and the counts the
planner prices (`Counts`: nnz(L+U), F, depth, widest front, the pairs in
fronts of 256 and more). `Ordering` is the seam of registered item 1:
nested dissection is one more tag and one more arm of `Symbolic.init`.
Numeric (`Numeric`, per lane batch): each lane's first `factor` is a fresh
Gilbert-Peierls factor with threshold partial pivoting (`pivot.zig`;
`pivrel`, `pivtol`, the preferred row kept while it passes, ESpice's
hand-off of a wanted row), and that pivot sequence is frozen for the lane.
The planes hold the sequence of the first lane to factor; every lane that
chose the same one replays on them, lanes adjacent, generic over the lane
family (`replay.zig`, `refactorLanes`, `solveLanes`, GPU entries
`lu_replay`, `lu_replay_solve`); a lane that chose another keeps its own
factor and replays at width 1. A replay whose pivot falls under `pivrel`
times its column, under `pivtol`, or is not finite takes a fresh pivoted
factor (counted in `fallback_count`). So a lane's bytes depend on its own
values and the pattern alone (DECISIONS K2).

Complex and transposed (DECISIONS SS1, SS2): `sparse_lu.NumericOf(kind)`
holds real planes or `Split` pairs (`re`, `im`, each a real plane's
layout); the replay, the pivoted factor and both solves are generic over
the element (`element.zig`), the pivot magnitude `|re| + |im|`.
`solveTransposed` solves `A^T x = b` (the plain transpose) on the same
planes, the dot-product form, no new tables. Sparse LU provides R5 and R6;
the GPU entries are real only.

**Dense LU** (`dense_lu.zig`, rounding): partial pivoting per lane, a pin
for systems of at most 65,535 unknowns (`unknowns_max`; `place` refuses it
past that). Neither R5 nor R6: the spine refuses it under an analysis that
needs them.

**Dense generalised eigenvalues** (`dense_eigen.zig`, rounding): the finite
eigenvalues of `A x = lambda B x` by shift-and-invert, balancing,
Hessenberg reduction and the double-shift QR, at most 200 unknowns (an
error past that). Pole-zero's only solver (DECISIONS SS8).

### 6.7 Lever classes

`core.LeverClass` is `exact`, `rounding`, `tolerance` or `mode`, in order of
distance from the reference path. Every alternative path declares one, and
`within(class, ceiling)` is the test a plan uses to admit it.

## 7. The result boundary

`src/output/` is ESpice's output layer, copied unchanged. It reads a result
only through plain data in `core`: `core.Result`, the two schemas, the
analysis tag `core.query.Kind` and the measure types. An analysis fills
those and the layer writes them. docs/OUTPUT.md is the note for analysis
authors: the rules of the table, the writers, the usage.

`src/core/root.zig` aliases the sixteen names the layer reads (`Result`,
`Measured`, `Schema`, `QuerySchema`, `Measure`, `MeasureClause`,
`MeasureFunc`, `MeasureOp`, `MeasureRef`, `Check`, `Variants`,
`measure_unset`, `measure_last`, `measure_no_at`, `query`, `sss`) into
`src/core/boundary.zig`, which re-exports them from six files that came
from ESpice `src/core/`: `result.zig`, `measure_card.zig`, `query.zig` (cut
to `Kind`), `variants.zig` (cut out of `deck.zig`), `sss.zig` and
`normal.zig`. docs/PROVENANCE.md says which are byte-identical and lists
every changed line. `boundary.zig` and those six files are the `output`
builder's. The root's test block names `boundary`, so their tests run in
the `core` test root.

File names the foundation avoids in `src/core/` so the port cannot collide:
`ids`, `numerics`, `query`, `result`, `deck`, `intern`, `measure_card`,
`sss`, `normal`, `freq_sweep`, `validate`, `testing`.

## 8. Registries

`build.zig` calls `build/registry.zig` once per entry of
`build/modules.zon` that has a `glob`. It lists the directory, calls
`b.dependOnDirectoryContents` (without it Zig 0.17 caches the configure
phase and silently ignores a new file), sorts the names, and generates one
module:

```zig
pub const Tag = enum(u16) { ... };                 // one tag per file, sorted by name
pub const Entry = contract.Entry(Linked);          // the contract's row type
pub const entries = [_]Entry{ ... };               // contract.entry(file, path, Linked), in tag order
pub fn Module(comptime tag: Tag) type              // the file's namespace
```

`Linked` is the `Tag` of the registry an entry names in `linked`: analyses
resolve `default_technique` against `techniques.Tag`, cases resolve
`analysis` against `analyses.Tag`, and a literal that names no file fails
the build. With no file in the directory `Tag` is `enum(noreturn) {}`, which
is what Zig requires of an empty enum, and `entries` is empty.

Dispatch is one exhaustive switch per batch in the caller:
`switch (tag) { inline else => |t| analyses.Module(t).run(...) }`.

Adding an analysis, a technique or a bench case is one new file. Proof:
`tests/registry/pickup.py` (a nested build that adds a file and compares the
name lists; it fails when `dependOnDirectoryContents` is removed), the name
lists in `tests/registry/lists.zig`, and three fixture directories under
`tests/registry/` that must each fail to compile with the message naming
the file at fault.

No placeholder file exists in any globbed directory: the build accepts zero
files, and each directory is kept in git by a `.gitkeep`.

## 9. Build

| Command | Does |
|---|---|
| `zig build` | compiles every module and emits the kernel images (PTX for `sm_75`, HSACO for `gfx1100`) |
| `zig build test` | unit tests per module, suites in `tests/`, compile-fail cases, death cases of the assertions (`tests/asserts.zig`), the PTX check, the codegen probe with each pair's verdict pinned, the registry pickup test |
| `zig build check` | type-checks every test root without emitting or running |
| `zig build bench` | runs every case of `bench/` through the spine (`tools/bench.zig`, the `bench` entry of `build/modules.zon`), built from the graph's bench instance, always ReleaseFast with the probe in whatever `-Doptimize` and `-Dprobe` say: the TSV on standard output, the table that names each case's weakest region on standard error; `-Dcase=<name>` runs one (docs/BENCH.md) |
| `zig build test -Dprobe=true` | the same tests with the probe compiled into every module. Plain `zig build test` already runs the suites marked `probed` (`spine`, `bench_cases`) a second time against the instance of the graph with the probe set the other way, so both settings are checked by one command (DECISIONS V2) |

Options: `-Dprobe` (compile the ledger in), `-Dcase=<name>`,
`-Dcuda-arch=<sm_NN>`, `-Dhip-arch=<gfxNNNN>`.

## 10. Seams and their rungs

| Seam | Axis | Second case today | Rung | Proof |
|---|---|---|---|---|
| lane family `F` | SIMD width and precision | widths 1, 2, 4, 8; `f32` and `f64` | 5 comptime | `gen_lanes_select` FOLDED, `gen_lane_index` IDENTICAL; bitwise test against width 1 |
| handle kind | which table a `u32` indexes | unknown, slot, cell, query | 5 comptime | `gen_handle_index` IDENTICAL |
| `exec.Width` | width chosen per kernel by the machine file | four widths | 4 closed enum, one switch per batch | `exec/run.zig` |
| backend | where a kernel runs | CPU, CUDA, HIP | 4 closed enum; `exec.map` and `exec.Launch` are the two concrete paths | `tests/kernels.zig`, PTX check |
| probe on or off | whether regions are recorded | on, off | 5 comptime existence (zero-sized types) | `gen_probe_off` FOLDED, `tests/probe_off.zig` |
| registry | which files exist | three directories | generated enum plus `inline else` | compile-fail cases |
| graph instance | optimize mode and probe setting a module is built for | the build's, the probe flipped, the bench's | a function over `build/modules.zon` | `build.zig`, `addInstance` |
| pool task | the function a run executes | every kernel | 7 function pointer, one call per worker per run | `exec/pool.zig` |
| device model | which physics a batch evaluates | five models | 4 closed enum `device.Kind`, one `inline else` per batch | `src/device/models.zig`; compile-fail cases |
| scalar family | derivative lanes carried, SIMD width | `linearize` and `residual`, widths 1 to 8 | 5 comptime | `tests/devices.zig` (finite difference, bitwise); probe by hand, DECISIONS D9 |
| batch function of `sched.run` | what a batch runs | each analysis's `run`; the suite's evaluator | 5 comptime parameter, one call per batch | `tests/schedule.zig` |
| integration method | which companion weights a step uses | backward Euler, the trapezoid, Gear-2 | 4 closed enum `coefficients.Method`, one switch per step | `src/solver/integrate/coefficients.zig` |
| a step's stage | what a stage point may read | every stage of every integrator | 1 concrete: `integrate.Stage` holds a read-only `events.state.View` | `tests/compile_fail/stage_commits.zig` |
| known-gap check | which test a gap's row runs | thirteen rows | 7 function pointer, one call per row per run, test code only | `tests/known_gaps.zig` |

Change drills (from the brief's own list of likely changes):

| Change | Edits | Existing bodies edited |
|---|---|---|
| Add an analysis | one file in `src/analysis/` | 0 |
| Add a module | one entry in `build/modules.zon` | 0 |
| Add a region | one tag in `probe/region.zig`; the compiler lists every exhaustive switch | the switch sites |
| Upgrade Gompute | the URL and hash in `build.zig.zon`, files in `src/exec/`, `addKernelImages` and `hostGompute` in `build.zig` | 0 outside `src/exec/` and those functions |
| Add a lane width | one tag in `exec.Width` | 0 |
| Add a device model | one file in `src/device/models/`, one tag of `device.Kind` and one arm of `device.Device`, two GPU entries in `src/kernel/evaluate/entries.zig` | the `Device` switch |
| Add a machine-file field | one optional field in `plan/machine.zig`; older files still parse, the field absent | 0, plus the price that reads it |
| Register an item | one tag in `plan.Item`; the compiler lists `class` and `admits`; one value in the plan field it fills and one `registeredOr` line in `combine` | the two switches and `combine` |
| Close a known gap | the body in its file; its row deleted from `tests/known_gaps.zig` and its line from docs/TESTING.md (the suite prints the block); its check moved beside the body as a plain test | 0 |
| Open a known gap | a stub returning its error; one row and its check in `tests/known_gaps.zig`; the block in docs/TESTING.md | 0 |

## 11. What the foundation's tests prove

Every test names its oracle in a comment. Each row below was seen red
against a deliberate break of the code it guards.

| Claim | Test | Oracle |
|---|---|---|
| A wide kernel equals scalar | `tests/kernels.zig`, "every width equals the width-1 instantiation" (all lengths 0 to 29, four offsets, NaN, infinities, zeros, a subnormal, huge values) and "across chunk boundaries" | the width-1 instantiation, bitwise |
| 1 thread and N threads give the same bytes | `tests/kernels.zig`, "one thread and N threads" | the run on a pool of one |
| A lane does not leak | `tests/kernels.zig`, "a lane does not leak" (a NaN lane and an infinite lane) | each lane run alone at width 1 |
| The wide body is SIMD | `tests/codegen.zig`, `wide_body` | a packed 256-bit divide in the emitted assembly |
| The lane family and the bodies leave no residue and are vector code | `tests/codegen.zig`, pairs `rt_residual` (width 1 and 4), `exponential_w4`, `sum3_w4`, `multiply_w4`, `dense_solve_w4`, `replay_solve_w4`; verdicts pinned in `build.zig` | the same arithmetic by hand, explicit `@Vector(4, f64)` for width 4 |
| A plan that names a body the spine does not run is refused, and its rows publish NaN | `tests/spine.zig` | the rule that nothing is a silent fallback, pin by pin |
| An accuracy option out of range stops the run | `tests/spine.zig` | `core.accuracy.invalidOption` |
| A lane on trial is its own first factor | `sparse_lu/root.zig` | the lane factored alone, bitwise; a hand-worked matrix whose trial fails |
| The pool runs each chunk once, on contiguous blocks | `src/exec/pool.zig` | a visit count and the worker recorded per chunk |
| A reduction folded in chunk order does not depend on threads | `src/exec/pool.zig`, "a float sum folded in chunk order" | the fold on a pool of one, bitwise |
| Ledger counts do not depend on threads | `tests/probe_counts.zig` | a serial tally into plain arrays |
| The probe off costs nothing | `tests/probe_off.zig`; `gen_probe_off` | zero-sized types, a failing allocator, FOLDED assembly |
| Handles and tables assert | `tests/asserts.zig`, three death cases and a control | the process aborts with "reached unreachable code" |
| Pull assembly through the slot map is right | `src/core/pattern.zig` | a hand-worked pattern; push assembly into a dense matrix, bitwise |
| A non-conforming file fails with the intended message | `build/modules.zon`, `compile_fail` (the registry cases) | the exact message |
| A new file is picked up | `tests/registry/pickup.py` | the list of files on disk |
| A wrong launch argument, a wrong entry, an unmet requirement do not compile | `tests/compile_fail/` | the exact message |
| The kernel is emitted for the GPU without a card | the PTX check in `build.zig` | the entry name, the target and an `f64` divide in the PTX |
| A device derivative is right | `tests/devices.zig`, finite difference | a central difference of the residual-only mode at random voltages |
| The residual-only mode equals the full one | `tests/devices.zig` | the full evaluation, bitwise, specials included |
| A device body at width N equals width 1, lanes do not leak | `tests/devices.zig`, `tests/assembly.zig` | each lane run alone at width 1, bitwise |
| The five models give the collection's numbers | `tests/devices.zig`, `tests/assembly.zig` (f, q, G, C at the operating point) | `tests/fixtures/devices.zon`, generated from `scripts/models.py` |
| The pull equals a naive scatter; 1 and N workers give the same bytes | `tests/assembly.zig` | a dense scatter in contribution order; the run on one worker |
| A non-conforming device does not compile | `tests/compile_fail/device_*.zig` | the exact message |
| The shared example and its variants build | `tests/assembly.zig` | `00-shared-example.md` sections 1, 5 and 7, counted by hand |
| A shared prerequisite runs once, before its dependents | `tests/schedule.zig`, "a shared operating point is one row ..." | the session worked by hand |
| Ready rows of one family and pattern form one lane batch | `tests/schedule.zig`, "ready rows of one lane family ..." | the session worked by hand |
| The six lane rules | `tests/schedule.zig`, the tests named "rule 1" to "rules 5 and 6"; assertions in `build` and `run` | hand-worked sessions |
| 1 job and N jobs give the same bytes | `tests/schedule.zig`, "one job and N jobs ..." (1, 2, 3, 4, 8 workers; both run modes) | a serial evaluation that uses neither the schedule nor the pool |
| Reordering the queries changes nothing but order | `tests/schedule.zig`, "metamorphic: ..." | the session in its planned order |
| The schedule prints without running | `tests/schedule.zig`, "the schedule prints without running" | the text written by hand |
| `place` reaches no clock, allocator or file, and is pure | `tests/placement/purity.zig`, the first two tests | the types of `std.Io` and `Allocator`; the compile-time evaluator |
| The machine file never changes the combination | `tests/placement/purity.zig`, "changing only the machine file ..." | the plan on a machine with no row and no card |
| Placement matches measured verdicts | `tests/placement/replay.zig` (ESpice's 13 decks, ties inside 1.3x) and `cases.zig` (tiny, thick, LU-bound, lane sweeps on both sides of the crossover, host-bound lanes, a card without `oracle_passed`, pins, the reference setting) | the walls ESpice measured; the brief's verdicts; arithmetic by hand in each test |
| The example machine files hold the brief's numbers | `tests/placement/machines.zig` | Zig's own ZON import; the brief's numbers typed in the test |
| The operating point of the shared example and its variants is right | `tests/slice.zig` | `fixtures/operating_points.zon`, generated from the collection's scripts; the acceptance test's own bound |
| G and C at the operating point are right | `tests/slice.zig` | `fixtures/devices.zon` (`G`, `Cm` of models.py) |
| The Newton point is a solution | `tests/slice.zig`, the KCL test | section 3's equations written with `@exp`, no kernel or plane |
| Every linear solve is right | `tests/slice.zig`; `src/solver/linear/dense_lu.zig`; `sparse_lu/root.zig` | `J dx + r` from the slots, Higham's backward-error bound with threshold pivoting's multipliers; dense LU's solution within the condition number times both backward errors; hand-worked systems |
| The sparse factor's structure and counts are right | `sparse_lu/symbolic.zig` | closed forms on a grid and an arrow; a dense boolean elimination |
| A replay is the fresh factor where the pivots agree; the pivot check falls back | `sparse_lu/root.zig`, `pivot.zig` | `pivot.factor`'s own elimination, bitwise; a matrix built to need a pivot change, worked by hand |
| The default solver gives dense LU's operating point | `tests/slice.zig` | the dense-LU pinned run, within twice the solve tolerance |
| Renaming, reordering and scaling change nothing | `tests/slice.zig`, metamorphic | the reference circuit's own point, within twice the solve tolerance |
| A lane of a sweep does not leak; 1 and N workers agree | `tests/spine.zig` (sparse and dense LU); `dense_lu.zig`; `sparse_lu/root.zig` (NaN, singular and fallen-back lanes); `kernel/limit.zig` | each lane run alone at width 1, bitwise |
| Junction limiting is ngspice's | `src/kernel/limit.zig` | `DEVpnjlim` transcribed with its branches |
| The result survives the output layer | `tests/spine.zig` | CSV and raw readers written from RFC 4180 and the ngspice manual |
| The plan says what runs and why | `tests/spine.zig` | the lines written by hand |
| The technique's declarations reproduce the matrix | `tests/spine.zig` | the README matrix and the analyses' requirement boxes as data |
| A wrong analysis signature does not compile | `build/modules.zon`, `analysis_signature` | the exact message |
| The slice's kernels are emitted for the GPU | the PTX check in `build.zig` | every entry the slice launches |
| A case's calls and items do not depend on the worker count or the run | `tests/bench.zig`, the first test (under `-Dprobe=true`); every bench run (`error.CountsMoved`) | the case's first run on a pool of one worker |
| The regions and the unattributed time add up to the wall time | `src/bench/report.zig`, "... read back from the TSV" | the TSV parsed back, column by column |
| The weakest region is a large share far from its ceiling | `src/bench/report.zig`, the weakest and verdict tests | scores and lines worked by hand |
| A non-conforming case does not compile | `build/modules.zon`, `case_missing`, `case_signature` | the exact message |
| Every file in `bench/` is a case and nothing else is | `tests/bench.zig` | the directory listed at run time |
| With the probe off the bench refuses and the spine holds no ledger | `tests/bench.zig`, the last test; `measure.zig`, `refusal` | the bytes of the test's own executable; the table by hand; the probe-on build as the control |
| A generator builds the circuit its size says, the same bits every time | `src/bench/circuits/root.zig` | element counts drawn by hand; a second build, column by column |
| The bench's runnable operating points complete | `tests/bench.zig`, `tests/continuation.zig` (the deep chain) | each lane's status; the chain's closed form |

The oracle map of the whole tree, by bug class, with the files and tiers,
is docs/TESTING.md; the rows above are the foundation's and the slice's.

## 12. Known gaps

- No GPU has run the emitted kernels. `exec.Launch` compiles, its argument
  checks are tested, and the PTX is checked for the entry, but the bitwise
  oracle against the host needs a card (`tests/kernels.zig`, the test named
  `gpu oracle`, runs it wherever a CUDA device opens). The HSACO is built and
  never inspected. No backend has passed its oracle, so a planner must not
  auto-place on one.
- The bench runs the transient on four cases (docs/BENCH.md section 11);
  the cases that need a digital model, steady state or noise run the
  operating point they would start from and are reported as known gaps
  (docs/BENCH.md section 2). Every case runs the planner's default, sparse
  LU; the large cases are at 10k transistors and about 73k unknowns
  (docs/BENCH.md sections 2, 7 and 8).
- The transient moves the unknowns' and charges' past but no device state:
  no model on `main` declares `State`, so `events/state.zig`'s commit and
  discard are not yet driven by the loop (DECISIONS T16).
- The bench's ceilings are the brief's laptop host-LU rate; no machine file
  has the five models' rows, so `evaluate` has no ceiling (docs/BENCH.md
  section 3).
- What a run does outside every region is the probe's own clock reads,
  about 30 ns per region call: 2% to 8% of wall on circuits under 30
  unknowns, under 0.1% from 453 up (DECISIONS V4, docs/BENCH.md 4.3).
- The pool parks on a futex with no spin (DECISIONS F5); no timing of it
  exists yet. The bench's `schedule` and `launch_sync` regions are where its
  cost will show.
- Gompute's pin resolves from the global cache; Zig's own git client
  cannot fetch it through this workspace's proxy (DECISIONS V1).
- No card has run the device kernels either: `tests/devices.zig` compares
  each with the host only where a CUDA device opens. The PTX check names
  every exported entry; the codegen probe pins the scalar family on RT only,
  not the other four models, the limit kernels, the slot reduce or the
  dense LU's factor (DECISIONS V8).
- A device that declares `State` or `batch_lead` is refused by the
  evaluation kernel (DECISIONS D8); instance classes are computed and not
  yet used to evaluate once per class (D17).
- A staging cell is written and reduced by one worker each, not yet by the
  same worker (DECISIONS D22, ESpice's N8).
- No machine file has been written by a calibration run: the three in
  `tests/placement/machines/` are built from the brief's numbers.
- Every body that is not built is a row of the known-gap table,
  `tests/known_gaps.zig`, listed in docs/TESTING.md: six registered items.
  Each row's check runs and must fail as its row says.
- Device-scope requirement codes (R3, R7) are not checked, and an internal
  unknown is tested as a current (request 13).
- No example card has `oracle_passed` set, so no plan places work on a card
  unless the caller pins it.

## 13. Scheduler (`src/sched/`)

In: the request tables of one session and the limits the analyses'
contracts fix. Out: a schedule (waves of lane batches), its text, and one
outcome per lane after a run. The scheduler imports no registry: the spine
asks each analysis what its contract declares and hands the answers over
as plain data (request 9).

| The scheduler needs | The spine asks | and writes it into |
|---|---|---|
| the queries a row needs first | the analysis's `depends(params)` | `Requests.request` for each, then `Requests.depend(prerequisite, row)` |
| whether rows of the analysis may be lanes of one batch | `forms_lane_batches` of its registry entry | `Limits.forms_lane_batches[tag]` |
| the work of one row | the analysis's `evaluations(params)` | `Row.work` |
| which circuit the row runs on | the circuit's sparsity pattern | `Row.pattern` |

| Table | Owner | Columns | Notes |
|---|---|---|---|
| requests | `sched/requests.zig` | `query`, `pattern` (`PatternId`), `work` (`u64`) per row; `prerequisite`, `dependent` per edge | sized once by `Capacity`; an equal (analysis, params, pattern) request returns the row it already has, so a shared operating point is one row |
| schedule | `sched/schedule.zig` | `wave_starts`, `batch_starts`, `lanes`, `lane_of`, `batch_analysis`, `batch_pattern`, `batch_work`, `batch_population`, `symbolic_starts`, `symbolic`, `prerequisite_starts`, `prerequisites` | one arena, compressed rows throughout; `BatchId` is `Handle("lane_batch")` |

**Build**, O(rows + edges): the edges become adjacency lists both ways; the
wave of a row is the length of the longest chain of prerequisites before it
(the ready set drained breadth first; rows that never become ready are
`error.DependencyCycle`); a lane family is (analysis, pattern), and its rows
in one wave become one batch, ascending, cut at `lanes_max` in row order;
every batch records its family's population over the whole session; each
pattern's symbolic work is listed once, in the wave of its first batch. The
schedule depends on the tables and the limits alone, and `print` writes it
without running anything.

**Run**: `run(schedule, pool, outcomes, context, runSymbolic, runBatch)`.
Waves in order. Before a wave, a lane whose prerequisite did not complete
is cancelled; then the symbolic work of each pattern the wave is the first
to use runs, once per pattern; then the wave's batches. Steps of one kind
in one wave run one per worker, with no pool, when there are at least as
many as workers; otherwise one after another on the calling thread, each
given the whole pool for its own kernels, so one batch of 8,192 lanes still
uses every core. A step writes only its pattern's or its rows' memory and
its worker's, so 1 and N workers give the same bytes.

The six rules that keep lanes independent (ESpice `15-design-sweeps.md`
section 7), as this module carries them:

| Rule | Here | Assertion | Test (`tests/schedule.zig`) |
|---|---|---|---|
| 1. symbolic work comes once from the template, every batch replays it | keyed by pattern alone; `run` calls `runSymbolic` once per pattern, before its first batch | `build`: each pattern once in `symbolic` | "rule 1: ..." (two); "one job and N jobs" (every lane reads its pattern's symbolic result, and each step runs once) |
| 2. a lane that fails peels alone; nothing regroups the others | batches are fixed at build | `run` takes `*const Schedule` | "rules 2 to 4" |
| 3. nothing depends on how many lanes failed | a lane is cancelled on its own prerequisites only | `run`: a prerequisite's outcome is final before its dependent's wave | "rules 2 to 4" |
| 4. fallbacks are per lane | one `Status` per lane | `run`: no lane left pending | "rules 2 to 4" |
| 5. a batch goes whole to one side, placed from the declared population | `Batch.population` is the family's size, the `Features.lanes` a planner places on | `build`: the population equals the lanes the family's batches sum to | "rules 5 and 6" |
| 6. nothing is drawn in completion order | lanes in row order, waves fixed before running | `build`: lanes ascending, every wave after its prerequisites' | "rules 5 and 6", the metamorphic test, 1 job against N |

## 14. Planner (`src/plan/`)

In: a machine file, a problem's features, the accuracy contract and the
caller's pins. Out: one `Plan`, or the pin it refused.

```zig
const placed = try plan.place(&machine, &features, .{ .proven = proven_items }, .{ .threads = 4 });
try placed.print(writer);   // for a person
try placed.write(writer);   // ZON, for a test or the bench
```

| File | Holds |
|---|---|
| `machine.zig` | the machine file's schema, `parse`, `write`, `flaw` |
| `features.zig` | `Features`, the planner's whole view of a problem |
| `registered.zig` | the nine registered items, their classes and the features that admit them; the accuracy contract |
| `cost.zig` | prices: measured rows times counts, null where a row is absent |
| `plan.zig` | the plan's types, `print` and `write` |
| `place.zig` | `place` and `refusal` |

**Purity.** Every type `place` reaches is a number, an enum or a const
pointer to more of the same. On Zig 0.17 every clock, file and thread hangs
off a `std.Io` and memory comes from an `Allocator`; both carry a function
table and a mutable opaque pointer, so neither can be among its arguments.
`place` also evaluates at compile time, where no system call and no read of
a run-time global is possible. `tests/placement/purity.zig` checks both and
compares the compile-time plan with the run-time one byte for byte.

**Two decisions.** `combine(features, contract, pins)` returns the
combination with the class and reason of each choice; `locate(combination,
machine, features, contract, pins)` takes the combination by value and
returns the placement only, and its `set` does not compile for a field of
the other half. A machine file can change where and how, never what. The
suite checks it over 400 generated problems and six contracts on seven
machines against one with no row and no card.

| Half | Choices |
|---|---|
| `Combination` (what) | technique, nonlinear, linear, integrator, steady, initialiser, bypass, estimator |
| `Placement` (where and how) | ordering, evaluate, factor, solve_form, preconditioner, lane_width, threads; plus the card index and `factor_buy_after` |

Every choice carries a `Class` (`exact`, `rounding`, `tolerance`, `mode`,
`analysis`, `estimator`) and a `Reason`. `estimate_nanoseconds` holds one
estimate per `probe.Region` for the whole query, null where no row prices
the region, so the bench can set estimate beside actual per region. A lane
batch placed by measured lane rows has no estimate per region: those rows
time the batch whole.

**The accuracy contract** is `Contract { ceiling, proven }`. The planner
picks a registered item on its own when the features admit it, its class is
within `ceiling` and it is in `proven` (empty until an item's builder proves
it against its own oracle). `.reference` sets the ceiling to `exact`: the
incumbent with exact levers only. A pin of a class the ceiling forbids is
`error.PinForbidden`, a pin of a field that does not apply is
`error.PinNotApplicable`, a pin the machine cannot serve is
`error.PinUnavailable`; `refusal` names the field. No pin is replaced.

| Item | Class | Admitted by | Plan field |
|---|---|---|---|
| nested dissection | exact | a thick block, F/n at least 500 | `ordering` |
| B5 step machine | mode | a transient with a digital share and no oscillator hint | `integrator` |
| A6 adjoint sampled noise | analysis | a transient | (an analysis; the user asks for it) |
| B4 multilevel Monte Carlo | estimator | more than one sample | `estimator` |
| N2 torn Krylov | tolerance | linear parasitics, a known g, and F / nnz(L+U) above 2g + 4 | `linear` |
| P1 and P2 bit-equal bypass | exact | duplicate device states | `bypass` |
| P4 wave-order start | mode | an operating point | `initialiser` |
| S4 warped envelope | analysis | a transient with an oscillator hint | (an analysis) |
| H1 host-ceiling gate | exact | always | a rule of `locate` |

**Where a part runs.** A card is considered in this order, and the first
gate that fails is the reason in the plan: the card passed the bitwise
oracle (`oracle_passed`); a batch dimension exists (`evaluate_instances_min`);
the batch fits the card's memory; the rows that price the path exist; the
work left on the host does not cap the gain below the margin (the
host-ceiling gate); the card repays its launches, transfers and driver start
by the margin, 1.3. A lane batch goes whole to one side, priced by the
family's measured lane rows when the card has any, else by its evaluation
rows and a batched refactor of max(single call, lanes x F x pair-lane
price), against the host with every core on one lane. The factor of one
circuit moves by rent or buy: after the rent paid on the host reaches the
margin times the price of moving (the table build, and the driver start
while the driver is down). Replay is the solve form on the host; on a card a
level schedule over inverted blocks takes over from a measured
right-hand-side count when the contract allows rounding. The preconditioner
is single precision only under the torn solver and only when the scaled
condition number times `f32` epsilon is below 1. Threads come from the
scaling rows, the lane width from the measured width of the kernel that
binds.

**The machine file** is ZON read into `plan.machine.Machine`. Every number
is a `Known(T)`: the value and its `Evidence` (the brief's labels). A number
nobody measured is absent, and the planner refuses to price a path whose
rows are absent (`rows_absent`) instead of guessing. A field the schema does
not know is a parse error. Host: cores, sockets, memory channels, NUMA nodes,
stream rate, the factor's pair price, width and thread scaling, and per
model its width, evaluation rows and thread scaling. Card: backend,
`oracle_passed`, FP32 over FP64, memory, driver start, launch, evaluation
fixed cost, bus, stream rate, L2 size and in-cache rate, chain-step latency,
wave width, tensor-core rate, the instances below which one host core wins,
the right-hand sides from which inverted blocks win, one pair-lane price per
kernel form, model rows, factor rows and lane rows. There is no free-lane
field. Three example files and ESpice's fixture are in
`tests/placement/machines/`.

`Features` is filled by three owners (requests 7 to 9): the circuit
(counts, shares, device batches), the symbolic factorisation (nnz(L+U), F,
depth, widest front) and the analysis (family, iterations, steps, lanes).

## 15. The slice (`src/run/`, `src/analysis/op.zig`, `src/technique/`, `src/solver/`)

The DC operating point of a circuit, through every layer:

| Order | Stage | Where | Region |
|---|---|---|---|
| 1 | requests and the schedule | `run.run`: each query's row and its `depends`, `sched.Schedule.build` | `schedule` |
| 2 | symbolic, once per pattern | `Spine.symbolic`: `assembly.Layout`, `charge_flux_mna.unknowns`, `sparse_lu.Symbolic` (and `dense_lu.Symbolic` when the session pins it) | `symbolic` |
| 3 | features and `place`, once per lane batch | `Spine.batch`: `run/features.zig`, `plan.place`; the plan names the technique, the linear solver and the width | `plan` |
| 4 | the batch's lanes, once per batch | `op.run`: `op.Batch.init`, `prepare` (each lane's source values and nodesets, one binary search per nodeset, the iterate at zero, the limit seeds) | `schedule` |
| 5 | stamp linear, once per batch | `op.Batch.stampStepSize`: `assembly.linearize(.step_size)` at zero, `stampLinear` | `evaluate`, `stamp_linear` |
| 6 | Newton, each lane on its own rung of the ladder | `op.Batch.iterate`: `assembly.linearize(.iteration)` (limit, evaluate, shift), `assemble`, `homotopy.load` while some lane loads a rung's terms or holds nodesets, `direct.factor`, `direct.solve`, `limitedLanes`, `newton.accept` and `continuation.Ladder.advance` (with the limit seeds of the lanes it restarted) | `evaluate`, `assemble`, `factor`, `solve`, `converge` |
| 7 | the batch's results, once per batch | `op.run`: each lane's values, verdict, count and ladder record into its session row; the planes freed | `output` |
| 8 | output | `run.run`: the names, the report, `output.Session`, one plot per query; teardown | `output` |

Before step 4 the spine refuses a batch whose plan names a body it does
not run (`run.Refusal.not_built`, DECISIONS V3), and before anything it
validates the accuracy options (`error.InvalidAccuracy`, V7).

```zig
const report = try run.run(gpa, arena, io, &pool, &ledger, .{
    .circuit = &circuit,
    .queries = &.{.{ .analysis = run.tagOf("op"), .params = 0 }},
    .parameters = .{ .op = &.{.{}} },
    .machine = &machine,
    .destination = .{ .format = .csv, .path = "op.csv" },
});
```

| Table | Owner | Lifetime |
|---|---|---|
| `charge_flux_mna.System`: union patterns of `G` and `C`, pull maps per value plane, linear stamps by slot, source rows, per-unknown voltage flags | `src/technique/` | the topology |
| `charge_flux_mna.Planes`: step-size planes, `offset`, `J`, `C`, `r`, scratch | `src/technique/` | the lane batch |
| `sparse_lu.Symbolic` (order, frozen structure, levels, counts); `direct.Numeric` (each lane's factor, estimates, epoch) | `src/solver/linear/` | the pattern; the lane batch |
| `newton.State`: verdict, iteration count, limit and limited flag per lane | `src/solver/nonlinear/` | the lane batch |
| `continuation.Ladder`: each lane's rung, its diagonal, source share and hold (hot), its factor or raise, last good value, saved unknowns and record (cold) | `src/solver/nonlinear/` | the lane batch |
| `homotopy.Targets` (node rows with their diagonal slots, source rows) and `homotopy.Holds` (row, slot, lane, value per held nodeset) | `src/solver/nonlinear/` | the lane batch |
| `assembly.Stage.limited`: each limiting batch's last evaluation point | `src/device/assembly.zig` | the lane batch |

| Seam | Axis | Second case today | Rung |
|---|---|---|---|
| analysis of a batch | which analysis a row asks for | the fixture registries (one real analysis) | generated enum, `inline else` once per batch |
| linear solver | which member of the linear purpose runs | sparse LU (default), dense LU (pin); torn Krylov refused as not built | closed enum `plan.Linear` mapped to `direct.Kind`, one switch per call in `direct` |
| technique | which formulation | one registered (`plan.Technique`) | comptime parameter of `op.run`, `Batch(T)` |
| limiting | whether a model declares `limit` | EM1 (`DEVpnjlim`) and SQL (`DEVfetlim`, `DEVlimvds`) do, the other three do not | comptime `contract.declares`, per batch |
| ladder rung | which solve a lane runs next | plain Newton, gmin stepping (dynamic, fixed), source stepping (Gillespie, fixed) | closed enum `Phase` with an exhaustive switch, per lane at a solve's end |

## 16. The bench (`bench/`, `src/bench/`, `tools/bench.zig`)

A case of `bench/` in; per region its calls, items and nanoseconds, its
distance from two ceilings and the weakest region out (docs/BENCH.md).

| Order | Stage | Where |
|---|---|---|
| 1 | built ReleaseFast with the probe in, asserted at compile time | `build.zig` (the bench instance), `tools/bench.zig` |
| 2 | build the case's circuit and its session (one query per row of `points`, on the planner's default solver) | `measure.zig`, `measure` and `session` |
| 3 | one run on a pool of one worker: the counts every later run must equal | `measure.zig`, `runOnce` |
| 4 | one warm-up and five timed runs on every worker; a count that moves is `error.CountsMoved` | `measure.zig` |
| 5 | medians, spreads, the unattributed time, both ceilings, the weakest region | `report.zig`, `summarize` |
| 6 | the TSV (standard output) and the table (standard error) | `report.zig`, `writeTsv`, `writeTable` |

| Table | Owner | Lifetime |
|---|---|---|
| `Measurement`: counts per region, nanoseconds per repeat and region, wall per repeat, machine rates, the plan, the outcome | `src/bench/measure.zig` | one case |
| `Summary`: one `Line` per region that ran (largest first), wall median and spread, unattributed, the weakest | `src/bench/report.zig` | one case |
| the machine file | `src/bench/machine.zon` | the build |

| Seam | Axis | Second case today | Rung |
|---|---|---|---|
| the case | which known problem runs | fourteen files | generated enum, `inline for` once per case in `tools/bench.zig` |
| a region's machine rate | which region the machine file prices | `factor`, `evaluate` | closed enum `probe.Region`, exhaustive switch in `ratesOf` |
| a case's status | runs today or waits for a piece | runnable, gap | closed `union(enum)`, one switch in the verdict |

## 17. The time loop, events and the registered items

The contracts the transient (`src/analysis/tran.zig`) runs on, and the
nine registered items of brief 2.5. The transient starts each lane at its
operating point or at given unknowns and steps it on its own clock:
charge-form companions (trapezoid and Gear-2 opening at backward Euler),
ngspice's step control, breakpoints landed by clipping, watched crossings
located on each accepted step's dense output, and under B5 TR-BDF2's two
stages with the defect audit (DECISIONS T1 to T16).

| Piece | Where | Contract | Status |
|---|---|---|---|
| Committed device state | `src/events/state.zig` | `Planes` (committed, pending; lanes adjacent); a stage reads `View` (read-only by type); `commit(accepted)` on an accepted step, `discard(rejected)` on a rejected one; `snapshot`, `restore` | real |
| Breakpoints | `src/events/breakpoints.zig` | `clip(now, proposed, step_max, breakpoints, resolution)`: the partition's bound, then land on the next breakpoint | real |
| Located events | `src/events/locate.zig` | `earliest(cubic)`: the first crossing in (0, 1]; `decide(crossing, check_passed)`: none, cut, or reject and clip (decision 6.12) | real |
| Scope | `src/events/scope.zig` | `Partition` with a step bound per row; `Event` records the time, the step it ends, the instance, the crossing's unknown and threshold, the partition | real (types) |
| The integrator | `src/solver/integrate/coefficients.zig` | `Method` (backward Euler, trapezoid, Gear-2), `weights(method, step, step_before)`, `rate` (the companion body, generic over the lane family), `order`, `errorConstant` | real |
| A stage | `src/solver/integrate/root.zig` | `Stage { theta, weights, state: View }` | real (type) |
| The companion | `src/solver/integrate/companion.zig` | `history(weights, planes)`, `residual` (currents plus `w` times charges plus history), `rate`; per lane | real |
| The past | `src/solver/integrate/past.zig` | `Past`: the new point, the accepted one and two before, their rates, B5's stage point; `accept`, `stage`, `discard`, `replace` (a cut), `predict` (the first iterate) | real |
| The time-grid policy | `src/solver/integrate/policy.zig` | `bounds` (`cktterr.c` per charge row), `judge`, `afterFailure`, `firstStep`, `afterLanding`, `floor`: ngspice's rules, reading only the integrator's order and error constant | real (DECISIONS T3) |
| The lane clock | `src/solver/integrate/clock.zig` | `Clock`: per lane time, step, order, breakpoints, counts; `propose` (clip, weights, the first iterate's factor), `bounds`, `settle` (verdicts, landing, events) | real |
| Watched crossings | `src/solver/integrate/watch.zig` | `Watch`: each lane's crossings and sides; `earliest` on a step's dense output; `passes` (the one device evaluation's test) | real (DECISIONS T8) |
| Dense output | `src/solver/integrate/dense_output.zig` | `DenseOutput.fill` from each step's end values and slopes; `value`, `rate`, `crossing` (a cubic for `events.locate`) | real |
| Defect audit | `src/solver/integrate/defect.zig` | `samples` (the Gauss pair); `Ledger.carry` (per-row charge across slabs); `worst` (per lane, NaN kept) | real |
| Trajectory store | `src/solver/integrate/trajectory.zig` | `Store.record` per accepted step and lane (time, step, `G`, `C`, noise densities), `at(step)`; provides R8 | real |
| Estimator layer | `src/estimate/` | `PointSet` with replicates, `Level` rows, `Moments`, `allocate`, `telescope`, `importanceWeight`, `Surrogate`, B4's `Estimator` (requests in, telescope out) | real |

A step as the transient runs it: the attempt and its first iterate, the
companion's plane and the sources, Newton, the bound, the crossings, the
verdict, then on accept the past moved (and the audit under B5), on reject
the iterate restored (DECISIONS T7). A located event that passes its one
device evaluation cuts the step there; one that fails rejects and clips
(decision 6.12, owner rule O-TI). Device state (`commit`, `discard`) joins
the same `commit_snapshot` stage when a model declares it (T16).

| # | Registered item | File | Class | Body |
|---|---|---|---|---|
| 1 | Nested dissection | `src/solver/linear/nested_dissection.zig` | exact | known gap |
| 2 | B5 step machine | `src/solver/integrate/step_machine.zig` | mode | real (DECISIONS T10, T11) |
| 3 | A6 adjoint sampled noise | `src/solver/integrate/adjoint_noise.zig` | analysis | real under backward Euler, no events, on a recorded store; the transient records none yet (DECISIONS SS11, request 32) |
| 4 | B4 multilevel Monte Carlo | `src/estimate/multilevel.zig` | estimator | real; shared factor requested (request 19) |
| 5 | N2 torn Krylov | `src/solver/linear/torn_krylov.zig` | tolerance | known gap |
| 6 | P1 and P2 bypass | `src/solver/nonlinear/bypass.zig` | exact | known gap |
| 7 | P4 wave-order start | `src/solver/nonlinear/wave_order.zig` | mode | known gap |
| 8 | S4 warped envelope | `src/solver/integrate/warped_envelope.zig` | analysis | known gap |
| 9 | H1 host-ceiling gate | `src/plan/place.zig` | exact | real |

Each file's header carries its contract, codes, class, admitting features
(the planner's `Item.admits`), fallback, oracle and kill experiment;
`tests/registered.zig` checks `item` and `class` against `plan.Item`. A6
and S4 are analyses by class but live with their solvers until the spine
runs a transient (DECISIONS R2). docs/RESEARCH.md holds the evidence behind
each.

## 18. The small-signal analyses

Each is a globbed analysis that depends on a row of the `op` table and runs
on what `src/small_signal/` shares (DECISIONS SS1 to SS12). Frequencies,
sweep points and parameters are lanes; a lane's bytes equal its run alone.

| Analysis | Params | Runs | Publishes | Oracle |
|---|---|---|---|---|
| `dc` | swept source or instance field, start, stop, step | every point a lane of one operating-point batch (SS5) | "DC transfer characteristic", scale `sweep` | `models.dcop` stepped from u = 1, each point's op alone bitwise; a load sweep against the collection's sensitivity |
| `tf` | operating point, output node, source | one factor of `G`, one transposed solve (gain, output resistance), one solve (input resistance) | gain, input and output resistance | `s01_dc.py`'s gain and output resistance; an open gate's infinite input resistance |
| `ac` | operating point, source, magnitude, sweep (linear, decade, octave) | complex factor of `G + jwC`, frequencies as lanes, on the order of SS3 | "AC Analysis", complex | `s04_ac.py` at 7 frequencies, the closed form over a decade sweep, the gain peak |
| `pz` | operating point, input source, output node | dense pencils `(G, -C)` and the bordered one (SS8) | poles and zeros, complex | the closed form's pole pair, no finite zero; the size limit an error |
| `sp` | two port sources, reference impedance, sweep | two solves per frequency, `Y` then `Z`, `S` (SS7) | 12 columns: Y, Z, S | `s04_ac.py`'s `ypar` at 1 and 10 kHz, `S` from it |
| `noise` | operating point, output node, input source, sweep | one transposed solve per frequency, each source's density times the adjoint's squared magnitude (SS9) | output and input-referred spectra, their integrals, a column per source | `s04_ac.py`'s adjoint noise table source by source, `4kTR`, `kT/C` |
| `sens` | operating point, output node, optional source and sweep | one transposed solve (DC) or per frequency (AC), a solve per parameter for the operating point's move (SS10) | one row per parameter, NaN where none is declared | `s04_ac.py`'s adjoint, central differences of op and op plus AC |

A6 (registered item 3) is `adjoint_noise.variance` on a trajectory store,
not an analysis file yet (section 17).
