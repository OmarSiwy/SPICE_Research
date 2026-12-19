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
| `kernel` | `src/kernel/root.zig` | `core`, `exec`, `device` | element functions and their GPU entries: the sample (`exponential`), the evaluation kernel of each model and mode, `gather`, `reduce` | real |
| `assembly` | `src/device/assembly.zig` | `core`, `probe`, `exec`, `device`, `kernel` | the device stage of the spine: the layout, the stage planes, `evaluate` and `assemble` with their regions | real |
| `registry` | `src/registry/root.zig` | `core`, `probe` | the contracts of globbed files | real |
| `analyses`, `techniques`, `cases` | generated | `registry`, one module per globbed file | the tag enum, the entry table, `Module(tag)` | real, zero files today |
| `circuit_core` | `src/root.zig` | all of the above except `cases` | re-exports | real |
| `assembly_on` | `src/device/assembly.zig` | as `assembly`, with `probe=probe_on` | the device stage with the probe compiled in, for `tests/assembly.zig` | real |
| `probe_on`, `probe_off` | `src/probe/root.zig` | `core` | the probe compiled in and compiled out whatever `-Dprobe` says, for tests; imported as `probe=probe_on` | real |
| `measure` | `src/output/measure/root.zig` | `core` | `.meas` evaluation over a result | real, ESpice's, unchanged |
| `output` | `src/output/root.zig` | `core`, `measure` | the writers (raw, CSV, PSF, Touchstone, CITI, SST2, FSDB, print), plots and the session | real, ESpice's, unchanged; no importer yet |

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
| 2 | schedule | query rows, edges to ready set, lane batches | `schedule` | rows gathered |
| 3 | symbolic | pattern to ordering, slot map, pivot sequence | `symbolic` | slots |
| 4 | stamp linear | linear elements, step size to linear plane | `stamp_linear` | slots written |
| 5 | transfer | host planes to device columns and back | `transfer` | bytes |
| 6 | launch and sync | queued launches to finished launches | `launch_sync` | launches |
| 7 | evaluate | unknown plane, instance columns to staging cells | `evaluate` | instances times lanes |
| 8 | assemble | staging cells, slot map to matrix planes | `assemble` | slots times lanes |
| 9 | factor | matrix plane, pivot sequence to factor | `factor` | multiply-add pairs |
| 10 | solve | factor, right-hand sides to solutions | `solve` | right-hand sides |
| 11 | converge | iterates, accuracy to convergence mask | `converge` | iterations |
| 12 | step control | charges, accuracy to next step | `step_control` | steps |
| 13 | events | dense output, device state to event times | `events` | events |
| 14 | commit and snapshot | accepted state to committed state | `commit_snapshot` | bytes |
| 15 | output | result to files through `src/output/` | `output` | bytes |

Stages 4 to 14 repeat inside one query; the region is charged once per batch
each time. The call site is:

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
writes that arithmetic.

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
| `pub const schema` | the result schema, a `core.QuerySchema` once the result boundary lands |
| `pub const requires: core.requirements.Set` | the R-codes it needs |
| `pub const default_technique` | an enum literal naming a file in `src/technique/` |
| `pub const forms_lane_batches: bool` | whether the scheduler may gather its rows into one lane batch |
| `pub fn depends` | appends the queries a row needs first |
| `pub fn evaluations` | the planner's estimate of device evaluations |
| `pub fn run` | the spine of this analysis |

### 6.3 Technique (`src/technique/<name>.zig`)

| Declaration | Meaning |
|---|---|
| `pub const name: []const u8` | |
| `pub const provides: core.requirements.Set` | the R-codes the formulation provides |
| `pub fn unknowns` | builds the unknown table from the circuit |
| `pub fn assemble` | maps device rows into the system through the slot map |

### 6.4 Bench case (`bench/<name>.zig`)

| Declaration | Meaning |
|---|---|
| `pub const name: []const u8` | |
| `pub const row: []const u8` | the win-table row it stands for |
| `pub const size: u32` | its size in the row's own unit |
| `pub const analysis` | an enum literal naming a file in `src/analysis/` |
| `pub const binding: probe.Region` | the region the research says should bind |
| `pub fn build` | generates the circuit through the public API |

For 6.2 to 6.4 the check is `src/registry/`: a missing declaration or one of
the wrong kind fails the build with
`<path>: missing declaration \`<signature>\`` or
`<path>: declaration \`<name>\` has type ..., expected \`<signature>\``.
Function declarations are checked for presence and kind today; the builder
who owns the caller tightens the signature by changing one row of the
contract table (file a request).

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
| `zig build bench` | runs `tools/bench.zig` (the `bench` entry of `build/modules.zon`), which lists the registered cases (zero today); `-Dcase=<name>` selects one |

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
| pool task | the function a run executes | every kernel | 7 function pointer, one call per worker per run | `exec/pool.zig` |
| device model | which physics a batch evaluates | five models | 4 closed enum `device.Kind`, one `inline else` per batch | `src/device/models.zig`; compile-fail cases |
| scalar family | derivative lanes carried, SIMD width | `linearize` and `residual`, widths 1 to 8 | 5 comptime | `tests/devices.zig` (finite difference, bitwise); probe by hand, DECISIONS D9 |

Change drills (from the brief's own list of likely changes):

| Change | Edits | Existing bodies edited |
|---|---|---|
| Add an analysis | one file in `src/analysis/` | 0 |
| Add a module | one entry in `build/modules.zon` | 0 |
| Add a region | one tag in `probe/region.zig`; the compiler lists every exhaustive switch | the switch sites |
| Upgrade Gompute | files in `src/exec/`, `vendor/gompute`, `addKernelImages` in `build.zig` | 0 outside `src/exec/` and that function |
| Add a lane width | one tag in `exec.Width` | 0 |
| Add a device model | one file in `src/device/models/`, one tag of `device.Kind` and one arm of `device.Device`, two GPU entries in `src/kernel/evaluate/entries.zig` | the `Device` switch |

## 11. What the foundation's tests prove

Every test names its oracle in a comment. Each row below was seen red
against a deliberate break of the code it guards.

| Claim | Test | Oracle |
|---|---|---|
| A wide kernel equals scalar | `tests/kernels.zig`, "every width equals the width-1 instantiation" (all lengths 0 to 29, four offsets, NaN, infinities, zeros, a subnormal, huge values) and "across chunk boundaries" | the width-1 instantiation, bitwise |
| 1 thread and N threads give the same bytes | `tests/kernels.zig`, "one thread and N threads" | the run on a pool of one |
| A lane does not leak | `tests/kernels.zig`, "a lane does not leak" (a NaN lane and an infinite lane) | each lane run alone at width 1 |
| The wide body is SIMD | `tests/codegen.zig`, `wide_body` | a packed 256-bit divide in the emitted assembly |
| The pool runs each chunk once, on contiguous blocks | `src/exec/pool.zig` | a visit count and the worker recorded per chunk |
| A reduction folded in chunk order does not depend on threads | `src/exec/pool.zig`, "a float sum folded in chunk order" | the fold on a pool of one, bitwise |
| Ledger counts do not depend on threads | `tests/probe_counts.zig` | a serial tally into plain arrays |
| The probe off costs nothing | `tests/probe_off.zig`; `gen_probe_off` | zero-sized types, a failing allocator, FOLDED assembly |
| Handles and tables assert | `tests/asserts.zig`, three death cases and a control | the process aborts with "reached unreachable code" |
| Pull assembly through the slot map is right | `src/core/pattern.zig` | a hand-worked pattern; push assembly into a dense matrix, bitwise |
| A non-conforming file fails with the intended message | `build/modules.zon`, `compile_fail` (three registry cases) | the exact message |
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

## 12. Known gaps

- No GPU has run the emitted kernels. `exec.Launch` compiles, its argument
  checks are tested, and the PTX is checked for the entry, but the bitwise
  oracle against the host needs a card (`tests/kernels.zig`, the test named
  `gpu oracle`, runs it wherever a CUDA device opens). The HSACO is built and
  never inspected. No backend has passed its oracle, so a planner must not
  auto-place on one.
- `zig build bench` lists cases and runs none; the bench builder owns the
  runner body (`tools/bench.zig`) and the report.
- Function signatures of analysis, technique and bench files are checked for
  presence and kind only (sections 6.2 to 6.4).
- The pool parks on a futex with no spin (DECISIONS F5); no timing of it
  exists yet. The bench's `schedule` and `launch_sync` regions are where its
  cost will show.
- Gompute is vendored, not fetched by URL (DECISIONS F1).
- No card has run the device kernels either: `tests/devices.zig` compares
  each with the host only where a CUDA device opens. The PTX check and the
  codegen probe still name only the sample kernel (request 7).
- A device that declares `State` or `batch_lead` is refused by the
  evaluation kernel (DECISIONS D8); instance classes are computed and not
  yet used to evaluate once per class (D17).
- A staging cell is written and reduced by one worker each, not yet by the
  same worker (DECISIONS D22, ESpice's N8).
