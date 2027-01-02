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
   file. Out: one result per query, written through `src/text/output/`, and,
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
   count, so 1 and N threads give the same bytes. One run is cut by the
   workers, the production models' evaluation (docs/DECISIONS.md KR9): each
   of its elements has the same bits at every width and beside any other.

## 2. Module map

Each row is one build module, imported by name. The graph is data:
`build/modules.zon` lists every module leaves first, with the modules it may
import, and `build.zig` panics on an import of an entry listed below the
importer. **Adding a module is one entry in that file; `build.zig` is not
edited.** The same file lists the suites under `tests/` and the compile-fail
cases.

The folders of `src/` say what a file stands on: **a folder imports from those below it alone** (docs/DECISIONS.md LY1).

```
src/
  text/       reader (lines, expressions, numbers), netlist (cards and models to a circuit), control (sweeps, searches, measurements), output
  session/    run, sched, plan, forecast, calibrate, advise
  analysis/   a file an analysis; shared: registry, operating_point, small_signal, periodic, window
  device/     model, kernel, assembly, technique
  solver/     linear (over matrix, sparse_lu, held, torn_krylov, eigen), nonlinear, integrate, steady
  base/       core, exec, probe, events
```

Two imports go the other way, and stand here so that nobody adds a third: `run` writes its results through `output`, and `advise` runs the bench's circuits as the references of a calibration. Beside the folders stand `src/root.zig`, the library's one import, and `src/description.zig`, the dump of tests and tools. The bench has its own code under `bench/`: the cases, `circuits`, `cards`, `bottleneck`.

| Module | Root | May import | Owns | Status |
|---|---|---|---|---|
| `core` | `src/base/core/root.zig` | std | handles, tables, the pattern and slot map, the lane family, accuracy, precision roles, requirement codes, lever classes, query rows, the classes of a circuit as index sets (mesh blocks, strongly connected components; `classes.zig`), the smaller circuit with one node a class (`quotient`); the result boundary | real |
| `probe` | `src/base/probe/root.zig` | `core` | the region enum, the ledger, the scope | real |
| `exec` | `src/base/exec/root.zig` | `core`, `gompute` | backends, the thread pool, the kernel run, the device vocabulary, kernels whose threads work in groups (`group`), a queue of them on a card or the host (`Queue`), `math` | real |
| `model_abi` | `src/device/model/abi.zig` | std | the C ABI between the model library and the core: the layout record, the chunk, `Entries` (the one description every symbol is generated from), `symbol`, `externs` (DECISIONS ML2) | real |
| `device` | `src/device/model/root.zig` | `core`, `exec`, `model_abi`, `production` | the device contract and its validation, the scalar family, the nine hand-written models (the shared example's five, the cubic conductance, the toggle flip-flop and the NAND gate with their analog bridge, DECISIONS P9, P11, and the line without loss), every model's layout record, the production models as the model library has them (`library.zig`: its entries as externals, the start check, cards and merges), batches with their merges, the staging layout and pull maps (docs/DEVICE_INTERFACE.md) | real |
| `production` | generated by `build/models.zig` | std | the names of the models `-Dmodels` chose, and of their kernels | real: `bsim4va`, `diode`, `mos1`, `psp103`, `resistor`, `ideal_switch`, the four controlled sources and the three forms of a formula by default |
| the model library | written by the model compiler from `models/*.va` and `build/shapes.zig` | `libm` alone | per model and per kernel the ABI's symbols, LLVM IR as text that Zig's own LLVM compiles once, at `-O3`, into `libvera_models.a`, which `device` links (DECISIONS ML18, ML19). No core module is an input | real |
| `events` | `src/base/events/root.zig` | `core` | committed device state, breakpoints clipped, crossings located on a cubic and decision 6.12 (section 17) | real |
| `matrix` | `src/solver/linear/matrix/root.zig` | `core`, `exec` | what needs no sparse factor of a matrix: `y = A x`, the split that takes out what ideal sources fix, the lane-batched dense LU (a pin), flexible GMRES; and what the members that factor share: what a member reads and counts (`system`), the verdict on a small pivot (`digits`), the key a factor stands under (`cache`), lane groups on the pool (`groups`) | real |
| `sparse_lu` | `src/solver/linear/sparse_lu/root.zig` | `core`, `exec`, `matrix` | sparse LU with frozen-pattern replay (the default; real and complex, solve and transposed solve), its orderings, tiles and lane plans, the factor of the matrix itself in the way the plan has it (`exact`); the unknowns cut into a tree of parts and the workers that walk it (`tree`, `team`), which the held factor walks too | real |
| `held` | `src/solver/linear/held/root.zig` | `core`, `exec`, `matrix`, `sparse_lu` | one factor kept for many matrices, and GCR on the assembled one | real |
| `torn_krylov` | `src/solver/linear/torn_krylov/root.zig` | `core`, `exec`, `matrix`, `sparse_lu` | N2, the torn-Krylov solver | real |
| `eigen` | `src/solver/linear/eigen/root.zig` | `core`, `exec`, `sparse_lu` | the finite eigenvalues of pencils, dense and sparse, for poles and zeros | real |
| `linear` | `src/solver/linear/root.zig` | `core`, `exec`, `matrix`, `sparse_lu`, `held`, `torn_krylov` | the members behind one closed enum, as a lane batch calls them | real |
| `integrate` | `src/solver/integrate/root.zig` | `core`, `exec`, `events`, `matrix` | the time loop's pieces: coefficient tables, the companion, the past, ngspice's step control, the lane clock, watched crossings, dense output | real |
| `nonlinear` | `src/solver/nonlinear/root.zig` | `core`, `exec`, `matrix`, `sparse_lu`, `integrate` | Newton's per-lane acceptance, the continuation ladder, the balance of currents, replay's budget, the order of a wave | real |
| `steady` | `src/solver/steady/root.zig` | `core`, `exec`, `matrix`, `sparse_lu` | the periodic steady state's dense pieces: the spectral transforms and differentiation, shooting's dense update, the box of several tones' phases | real |
| `kernel` | `src/device/kernel/root.zig` | `core`, `exec`, `device` | element functions: the evaluation kernel of each hand-written model (a stateful one reading its committed state), `gather`, `reduce`, `grouping` and `pull` (the Newton system by groups of eight, host only), `limit` (`Limit`, `Shift`), `accept`, `sum`; `library`, the library calls of production batches with the shift, one run cut by cost over all of them (KR9) | real |
| `assembly` | `src/device/assembly/root.zig` | `core`, `probe`, `exec`, `events`, `integrate`, `nonlinear`, `device`, `kernel` | the device stage of the spine: the layout and the stage planes (the committed and pending state among them, `stage.zig`), `linearize`, `limitedLanes` and `accept` with their regions; a hand-written batch through its kernel, a production batch through its library's entries, one switch per batch, over any element range (`run.zig`); staged charges moved along their partials (`moved_charges.zig`) | real |
| `window` | `src/analysis/window/root.zig` | `core`, `probe`, `exec`, `events`, `matrix`, `held`, `linear`, `integrate`, `nonlinear`, `device`, `assembly`, `registry`, `model_abi`, `production` | consecutive time steps iterated together, one lane a step, joined by an exact sweep that walks from worker to worker: a lane's planes and turns (`lane.zig`), the three phases of a round (`enter.zig`, `pass.zig` with `crossing.zig`, `grade.zig`), the guessed grid (`grid.zig`), the sweep's vector loops (`sweep.zig`); `tran` calls it when the plan's `window` is over 1 (DECISIONS TW1 to TW10); on a card (`card/`, DECISIONS TW12): the kernels and what they read (`kernels.zig`, `view.zig`), the tables made of a circuit (`tables.zig`, with its `matrix.zig` and `sites.zig`), the devices the host evaluates beside it (`host.zig`, DECISIONS TW13), the held inverses (`inverse.zig`), the rounds (`loop.zig`) and what the host decides between two (`judge.zig`) | real; a pin until its kill line is run |
| `registry` | `src/analysis/registry/root.zig` | `core`, `probe`, `exec`, `torn_krylov`, `integrate`, `nonlinear`, `assembly` | the contracts of globbed files | real |
| `operating_point` | `src/analysis/operating_point/root.zig` (and `heeded.zig`, the nodesets that a climb forgot, `nominal.zig`, samples on one nominal factor, `waves.zig`, P4's pass with its memo, `wave_graph.zig`, what it knows of a circuit, `supplies.zig`, the supply nets it tears, and `unwired.zig`, the start of a layout without its wires) | `core`, `probe`, `exec`, `matrix`, `sparse_lu`, `linear`, `nonlinear`, `device`, `assembly` | the operating-point Newton batch `op` and `dc` share: `Batch`, `Context`, `Point` (a source value, a field value and nodesets per lane), `prepare`, `solve` (DECISIONS SS6) | real |
| `small_signal` | `src/analysis/small_signal/root.zig` | as `operating_point` | what the small-signal analyses share: `G` and `C` at a lane batch of operating points, `G + jwC` of frequency lanes, sweeps, noise sources, parameters, the pivot order at the operating point (section 18) | real |
| `periodic` | `src/analysis/periodic/root.zig` | as `operating_point`, and `small_signal` | what the periodic analyses share: shooting's flow over one period with its sensitivities (`Flow`), harmonic balance on collocation samples (`Balance`), the conversion matrix of PAC and PNOISE (`Conversion`), and for several tones the box of their phases (`tones`, `phases`, `bunches`) and small signals about it (`About`) (section 19) | real |
| `technique` | `src/device/technique/charge_flux_mna.zig` | `core`, `probe`, `exec`, `matrix`, `held`, `integrate`, `device`, `kernel`, `assembly` | the one formulation, charge and flux in modified nodal analysis: the system of a topology, the planes of a lane batch, the stages that fill them (section 6.3) | real |
| `analyses`, `cases` | generated | `registry`, one module per globbed file | the tag enum, the entry table, `Module(tag)` | real: `op`, `tran`, `dc`, `ac`, `tf`, `pz`, `sp`, `noise`, `port_noise`, `sens`, `pss`, `pac`, `pnoise`, `qpss`, `qpac`, `qpnoise`, `tnoise`, every case under `bench/` |
| `circuit_core` | `src/root.zig` | all of the above except `circuits`, `cases` | re-exports | real |
| `circuits` | `bench/circuits/root.zig` | `core`, `device` | the bench's circuit generators: chain, ring (bare, RC-wired, slow supply), SRAM-like array, toggling flip-flops, RC ladder and mesh, a ripple counter of toggle flip-flops (`digital`), a driven diode ladder (`driven`), a production model's CMOS chain and its inverter chains on two RC supply meshes (`cmos`, `grid`) | real |
| `bench_cards` | `bench/cards/root.zig` | `circuits` | the `.model` cards of the round-4 BSIM4 deck, one constant per card, for every case and test that names one | real |
| `measure` | `src/text/output/measure/root.zig` | `core` | `.meas` evaluation over a result | real, ESpice's, cut to what the reader has words for (DECISIONS O10) |
| `output` | `src/text/output/root.zig` | `core`, `measure` | the writers (raw, CSV, PSF, Touchstone, CITI, SST2, FSDB, print), plots and the session | real, ESpice's, cut to what a deck can reach (DECISIONS O10) |
| `sched` | `src/session/sched/root.zig` | `core`, `exec` | the request tables (queries, edges), the schedule (waves, lane batches, symbolic steps), the run; section 13 | real |
| `plan` | `src/session/plan/root.zig` | `core`, `exec` | the machine file, problem features, the registered items, the cost model, `place` and the plan; section 14 | real |
| `forecast` | `src/session/forecast/root.zig` | `probe`, `exec`, `events`, `integrate`, `plan` | how long a query will take, as a pure function: its rounds from the step rule, the machine's stage rows, the log's records; section 20 | real |
| `advise` | `src/session/advise/root.zig` | `core`, `probe`, `exec`, `events`, `integrate`, `device`, `assembly`, `registry`, `circuits`, `bench_cards`, `plan`, `forecast`, `calibrate`, `run` | what a front end calls: the ways to run a session here and their times, a calibration of whole runs, a run's record; section 20 | real |
| `reader` | `src/text/reader/root.zig` | `exec`, `device` | the text of a deck: words, cards, numbers and names, its structure and the elements of a body as columns, what an expression is worth, and a module that the deck brings, compiled and opened (`brought.zig`, DECISIONS NL47) ([FRONTEND.md](FRONTEND.md)) | real |
| `netlist` | `src/text/netlist/root.zig` | `core`, `exec`, `device`, `output`, `run`, `reader` | bodies with their values, the devices' cards, the circuit; what the deck calls what the core numbers; the circuit of another run | real |
| `frontend` | `src/text/control/root.zig` | `core`, `exec`, `steady`, `device`, `small_signal`, `output`, `plan`, `run`, `reader`, `netlist` | the netlist reader as its caller has it: a deck to sessions and named answers, its sweeps, searches and measurements; nothing imports it but tests and tools | real |
| `description` | `src/description.zig` | `core`, `device`, `plan`, `run` | a plain dump of one circuit and one analysis, for tests and tools; never a netlist | real |
| `calibrate` | `src/session/calibrate/root.zig` | `core`, `probe`, `exec`, `sparse_lu`, `device`, `kernel`, `assembly`, `plan` | the calibration: this host's rows (stream, the pair price, width, scaling, each model's pass by instance count), each with its sample; `tools/calibrate.zig` writes them as a machine file (DECISIONS G3, G4) | real |
| `run` | `src/session/run/root.zig` | everything above but `circuits`, `cases` | the spine of a session (section 15), the features of a lane batch, the unknowns' names (`names.zig`), and equal parts run once (`symmetry.zig`, `folded.zig`) | real |
| `bottleneck` | `bench/bottleneck/root.zig` | `core`, `probe`, `exec`, `device`, `registry`, `plan`, `run`, `analyses` | the bench's runner and report, and the machine file it prices against (section 16) | real |
| `documents` | `docs/documents.zig` | std | docs/TESTING.md embedded, so the known-gap suite's check of it is keyed on its contents | real |

Rules:

- **Only `src/base/exec/` names Gompute.** Kernel files reach the device-safe math
  as `exec.math` and the GPU vocabulary as `exec.device`. A Gompute upgrade
  is one directory.
- **Only the spine opens a probe region**, once per batch. `exec` and
  `kernel` do not import `probe`.
- A globbed file (`src/analysis/*.zig`, `bench/*.zig`)
  is its own module and imports other modules by name, never by path.
- A new module is one entry in `build/modules.zon`, placed below
  everything it imports. A module that analyses import goes
  above the `analyses` entry and is added to its `imports`; a module that
  imports a registry goes below it. An import written `alias=module` imports `module` under the name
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
| 5 | transfer | host planes to a card's columns and back; charged to the wait for them | `transfer` | bytes |
| 6 | launch and sync | a worker's wait for another, or for a card | `launch_sync` | waits |
| 7 | evaluate | unknown plane, instance columns to staging cells | `evaluate` | instances times lanes |
| 8 | assemble | staging cells, slot map to matrix planes | `assemble` | slots times lanes |
| 9 | factor | matrix plane, pivot sequence to factor | `factor` | multiply-add pairs |
| 10 | solve | factor, right-hand sides to solutions | `solve` | right-hand sides |
| 11 | converge | iterates, accuracy to convergence mask; each lane whose solve ended to its next rung of the continuation ladder | `converge` | lane iterations |
| 12 | step control | charges, accuracy to next step | `step_control` | steps |
| 13 | events | dense output, device state to event times | `events` | events |
| 14 | commit and snapshot | accepted state to committed state | `commit_snapshot` | bytes |
| 15 | output | a batch's results into the session's rows; the result table, its names and the files through `src/text/output/`; teardown | `output` | bytes |

Where a session asks for it (`Session.folds`, as the netlist reader does), the circuit is looked at for equal parts before stage 1, under `symbolic`, one item an element; the stages then see the smaller circuit, and stage 15 spreads its rows over the whole one (DECISIONS FO1).

Stages 4 to 14 repeat inside one query; the region is charged once per batch
each time. Set-up and teardown are the stage of the data they make or
free (DECISIONS V4): nothing a run does between its first and last region
is outside one but the probe's own clock reads. The call site is:

```zig
const scope = probe.begin(io, ledger);
evaluateBatch(...);
probe.end(scope, io, ledger, worker, query, .evaluate, instance_count);
```

`ledger` is what the caller of `run.run` handed in. The calibration, the bench and
`circuit-core run` hand one in and read it; the netlist reader hands in `null`, and
then neither the clock nor a counter is touched (DECISIONS SI2).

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
| `Circuit` | `core/circuit.zig` | node names, `unknown_count`, linear tables (`voltage_sources`, `resistors`, `grounded_capacitors`, `coupling_capacitors`) | `NodeId`, `UnknownId` (`u32`), `f64` | immutable after `Builder.finish`; one arena. Unknowns: nodes, then source branches, then internal unknowns batch by batch |
| `Batch` | `core/circuit.zig` | `terminals[t * count + i]`, `values[f * count + i]`, `card`, `class_of`, `parts`, `part_of` | `NodeId`, `f64`, `u32` | one per card, or one for several small cards of one kernel, each a `Part` (DECISIONS UC2); the cold description (DECISIONS D18) |
| `Layout` | `device/assembly/stage.zig` | `offsets` per batch, `entries` (the gather tape) | `u32` | per topology; a ground terminal names the plane's last entry, kept at zero |
| stage planes | `device/assembly/stage.zig` | `unknowns`, `fields`, `cells`, each `[entry * lane_count + lane]` | `f64` | per lane batch; what the kernels walk |
| `grouping.Table` | `kernel/grouping.zig` | `to`, `from`, `words`, `rows`, `runs`, `bare`, `chunks` | `u32`; `Row` (`u8`); `Run` (32 B), `Chunk` (20 B) | per topology: what an assembly pulls by (DECISIONS GA1) |
| `PullMap` | `device/model/staging.zig` | `segment_starts` (a view of the `SlotMap`), `terms` | `u32`, `Term` (`packed struct(u32)`: a 31-bit cell and a sign) | per topology and destination plane |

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

**Precision.** An answer is always `f64`. A preconditioner's factor is `f32`
or `f64`, chosen by the plan (`core.precision.Precision`).

## 6. Contracts

### 6.1 Kernel body

A kernel is one file in `src/device/kernel/` (or a model file in `src/device/`)
whose namespace declares:

```zig
pub const Scalar = f64;                               // the kernel's precision
pub const Params = extern struct { ... };             // by value; every field a float or an integer
pub const input_count = 2;                            // columns read
pub const output_count = 1;                           // columns written
pub inline fn body(comptime F: type, in: [input_count]F.V, params: Params) [output_count]F.V
```

- `body` is straight-line: `F.select`, `@max`, `@min` in place of branches
  on data. Transcendental functions come from `exec.math`, which gives the
  same bits at every width, on the GPU and at comptime.
- A kernel for a card is of another shape, phases whose threads meet in
  groups (`exec.group`): it adds `name`, its exported name, and `entry`.
- `src/analysis/window/card/kernels.zig` exports them. That root is
  compiled once for the host and once per GPU target. In a GPU compilation
  it gets the imports of the `kernel` entry of `build/modules.zon`, and what
  those import in turn, each built for the GPU target (`deviceImports` in
  `build.zig`). So a module it reaches must compile for a
  GPU: no threads, no allocation and no file access in anything an entry
  calls. A transistor's kernel for a card is a root of its own beside it, one
  for each shape of `build/shapes.zig` with `.on_card` (`imageImports`), so
  that an edit of the core compiles no transistor again.

The call site:

```zig
exec.map(K, &pool, width, .{ .inputs = .{ v, is }, .outputs = .{out}, .params = p });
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
| `pub const requires: core.requirements.Set` | the R-codes it needs |
| `pub const family` | an enum literal of `plan.Family`: how the planner prices its lane batches |
| `pub const iterations_estimate: u32` | Newton iterations a row is expected to take |
| `pub fn depends(params: Params) registry.analysis.Prerequisites` | the queries a row needs first, each an analysis name and a row of its table |
| `pub fn run(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void` | the spine of one lane batch: lane `l` is session row `lanes.rows[l]` at `table[lanes.parameterRow(l)]`; it writes each lane's values, whether it converged and its iterations into that row of `outcome`, and opens its own `schedule` and `output` regions around the stages |

### 6.3 The technique (`src/device/technique/charge_flux_mna.zig`)

The formulation is one module, `technique`, which everybody names; there is no registry of them since 26 December 2026. A second one would be a change of code.

| Declaration | Meaning |
|---|---|
| `pub const name: []const u8` | |
| `pub const provides: core.requirements.Set` | the R-codes the formulation provides |
| `pub const System: type`, `pub const Planes: type` | the system of one topology; the values of one lane batch on it |
| `pub fn unknowns(gpa, circuit, layout) Allocator.Error!System` | builds the unknown table, the patterns and the pull maps from the circuit and its device layout |
| `pub fn stampLinear(system, circuit, stage, planes, volts, pool, width, site) void` | the step-size planes of a lane batch, once per step size |
| `pub fn assemble(system, stage, planes, x, pool, width, site) void` | the Newton system at an iterate, through the pull maps |
| `pub fn systemOf(gpa, circuit, layout, wanted) Allocator.Error!System` | `unknowns` with only the tables the session pulls by, reduced or not (DECISIONS GA3); for a stage that replays also those that read the transistors' own blocks (`assembly.Blocked`, GA4) |
| `pub fn reduce(system, gpa, circuit, layout) Allocator.Error!bool` | builds the matrix without the nodes that ideal sources fix (DECISIONS AS1); false where no source qualifies |

### 6.4 Bench case (`bench/<name>.zig`)

| Declaration | Meaning |
|---|---|
| `pub const name: []const u8` | the file's stem (checked): what `bench -- <name>` selects and the TSV keys on |
| `pub const row: []const u8` | the win-table row it stands for |
| `pub const Size: type`, `pub const size: Size` | the case's own size parameters, and the size the bench runs |
| `pub fn build(gpa: Allocator, size: Size) Allocator.Error!core.circuit.Circuit` | generates the circuit through the public API |
| `pub const analysis` | an enum literal naming a file in `src/analysis/` |
| `pub fn points(arena: Allocator, size: Size) Allocator.Error![]const <analysis>.Params` | the queries to run, one per parameter row; the runner checks the row type, naming the file, since the registry cannot see the analyses |
| `pub const expected_binding: probe.Region` | the region the research says should bind |
| `pub const evidence: []const u8` | what that rests on, citing the brief or a report |
| `pub fn transient(arena: Allocator, size: Size) Allocator.Error!tran.Params` | optional: the run a query of `points` reads (`tnoise`), row 0 of the session's `tran` table |

For 6.2 and 6.4 the check is `src/analysis/registry/`: a missing declaration or one of
the wrong kind fails the build with
`<path>: missing declaration \`<signature>\`` or
`<path>: declaration \`<name>\` has type ..., expected \`<signature>\``.
Every function's type is fixed in its contract row (shape `.signature`,
built from the file's own `Params` and `Size`); an
analysis's `run` is checked by shape
`.partial`: every parameter type but the context's, and the return type.

### 6.5 Requirements

R1 to R11 are `core.requirements.Code`. An analysis declares `requires`; the
technique and each linear solver declare `provides`.

- Between analysis, technique and solver the check is
  `core.requirements.assertMet(who, required, provided)` at comptime, called
  where the combination is instantiated. An unmet code is a compile error
  naming the codes.
- A solver that a session pins without a code its analysis needs is refused
  by the spine before the batch runs (`run.Refusal.not_built`), never replaced.
- The part that depends on which devices a circuit holds (R3, R7) is not
  checked (section 12).

### 6.6 Linear solvers (`src/solver/linear/`)

A member declares `provides` (R5 the adjoint, R6 complex values, as it has
them) and `lever`, its class against frozen-pattern replay, and is an arm of
one closed enum in `linear/root.zig` (`Kind`, `Member`, `Numeric`, `factor`,
`solve`): one switch per call, below the split that takes the held nodes out
(AS1). `y = A x` is `apply(pattern, values, x, y, ...)` for any values plane of
a pattern, the same for every member.

Vectors are lane planes (section 5). Symbolic work is a separate value that
is built once per topology and shared by every lane. An iterative member
falls back to the exact factor (`sparse_lu.exact`) on stagnation, growth or a bad
estimate, and reads the matrix as `system.Values`. A lane's failure is a
flag a lane, for a batch holds up to 16,384 of them.

**Sparse LU** (`sparse_lu/`, exact, the reference). The symbolic step,
`Symbolic.init(gpa, pattern, ordering)`, once per pattern: a zero-free
diagonal (`transversal.zig`, MC21 with shortest paths, SO1), then the columns whose only row left is
their own pivot row (the leading block of a block triangular form: a
grounded source's branch), then minimum degree on the matched pattern
(`minimum_degree.zig`, ported AMD, on two numberings where the factor is
thick, SO2); the structure of L and U under that
sequence by the Gilbert-Peierls reach, the level sets, and the counts the
planner prices (`Counts`: nnz(L+U), F, depth, widest front, the pairs in
fronts of 256 and more, the fundamental supernodes and the widest).
`Ordering` is registered item 1's choice: `nested_dissection`
(`nested_dissection/`: multilevel bisection by heavy-edge matching, greedy
growing and Fiduccia-Mattheyses refinement into vertex separators, leaves of
at most 128 by minimum degree, DECISIONS K14) or `minimum_degree`. Every
stored L and U column ascends by pivot step, so a fundamental supernode's
columns are a dense triangle over shared rows and the supernodal path
(`refactorSupernodes`, the dense-front kernel
`front.zig`) subtracts into each entry in the column walk's order: the same
bits (K11). The host runs it where a supernode is at least
`front.wide_supernode` (16) steps wide, the column walk in step order
elsewhere (K12).
A thin factor has no supernodes, but its rows repeat. Where its counts and
the expected refactors repay a second plan (`run.admission.lanesOf`, SO6),
the topology also holds `row_lanes.Plan` (`lanes.zig`): rows ordered by
rounds of independent sets (`independent_sets.zig`), sorted by level and
shape (`lane_order.zig`), eliminated in a work buffer (O-NV, SO5): eight alike rows at a time
for one circuit, a row at a time at eight lanes for a batch
(`lane_batch.zig`), one body (`lane_kernel.zig`) and so the same bits (SO7).
It is `plan.Ordering.independent_sets`, rounding class. The rows lie in the sets
of a binary tree over stretches of the matrix (`Order.setsOf`, SO9), one set for one worker, and one
lane's factor and solves are the held factor's crew walking them (`lane_crew.zig` over
`sparse_lu/team.zig`): the same bits for any number of workers, one of them without a pool. A lane whose pivots
fail its test takes a general factor of its own (`thin.zig`).
Numeric (`Numeric`, per lane batch): each lane's first `factor` is a fresh
Gilbert-Peierls factor with threshold partial pivoting (`pivot.zig`;
`pivrel`, `pivtol`, the preferred row kept while it passes, ESpice's
hand-off of a wanted row), and that pivot sequence is frozen for the lane.
The planes hold the sequence of the first lane to factor; every lane that
chose the same one replays on them, lanes adjacent, generic over the lane
family (`replay.zig`, `refactorLanes`, `solveLanes`); a lane that chose another keeps its own
factor and replays at width 1. A replay whose pivot falls under `pivrel`
times its column, under `pivtol`, or is not finite takes a fresh pivoted
factor (counted in `fallback_count`). So a lane's bytes depend on its own
values and the pattern alone (DECISIONS K2). Where no candidate of a column
passes `pivtol` the lane is factored without it, stands if its matrix still has
digits (`digits.zig`), and its result names the unknown (`Report.small_pivots`,
DECISIONS K26); else it is singular.

Complex and transposed (DECISIONS SS1, SS2): `sparse_lu.NumericOf(kind)`
holds real planes or `Split` pairs (`re`, `im`, each a real plane's
layout); the replay, the pivoted factor and both solves are generic over
the element (`element.zig`), the pivot magnitude `|re| + |im|`.
`solveTransposed` solves `A^T x = b` (the plain transpose) on the same
planes, the dot-product form, no new tables. Sparse LU provides R5 and R6.
The bodies are generic over the float too:
an f32 factor through the same path is the front kernel's `single`
implementation, for factors used only as preconditioners (K18).

One factor for many right-hand sides (`solve_forms.zig`, DECISIONS K16): replay's
solve with the factor's ownership a parameter, per lane (the batch layout) or one
factor shared by every lane, each lane a right-hand side.

Factor cache (`cache.zig`, K15): an exact factor is keyed by topology epoch,
block and each lane's step weight; the transient refactors a block with no
device only when the key moves. A preconditioner factor carries its
precision and its condition test (`cache.Preconditioner`).

**Dense LU** (`dense_lu.zig`, rounding): partial pivoting per lane, a pin
for systems of at most 65,535 unknowns (`unknowns_max`; `place` refuses it
past that). Neither R5 nor R6: the spine refuses it under an analysis that
needs them.

**Dense generalised eigenvalues** (`dense_eigen.zig`, rounding): the finite
eigenvalues of `A x = lambda B x` by shift-and-invert, balancing,
Hessenberg reduction and the double-shift QR, at most 200 unknowns (an
error past that) (DECISIONS SS8).

**Sparse generalised eigenvalues** (`sparse_eigen.zig`, rounding): every
finite eigenvalue of a larger block, by windows of shift and invert
(`sparse_eigen/window.zig`), counted by the sparse factor's determinant
(`determinant.zig`), overlapping windows brought together (`known.zig`)
(DECISIONS PZ1). `pencil.zig` cuts a pencil into its blocks and sends each to one of the two.

### 6.7 Lever classes

`core.LeverClass` is `exact`, `rounding`, `tolerance` or `mode`, in order of
distance from the reference path. Every alternative path declares one, and
a plan says the class of each of its choices.

## 7. The result boundary

`src/text/output/` began as ESpice's output layer and holds what a deck can reach of
it (DECISIONS O10). It reads a result only through plain data in `core`:
`core.Result` and the measure types. An analysis fills the first, the netlist
reader the others, and the layer writes them. docs/OUTPUT.md is the note for
analysis authors: the rules of the table, the writers, the usage.

`src/base/core/root.zig` aliases the ten names the layer reads (`Result`, `Measure`,
`MeasureAnalysis`, `MeasureClause`, `MeasureFunc`, `MeasureOp`, `MeasureRef`,
`measure_unset`, `measure_last`, `measure_no_at`) from `result.zig` and
`measure_card.zig`.

### 7.1 Which Newton point each analysis publishes

Newton stops at an iterate `x` whose update `dx` passes SPICE's test. `x` is
off by about `dx`, `x + dx` by its square, and `dx` is there already
(DECISIONS SC8, SC10). "Before" is `x`, the point the last iteration was
linearised at; "after" is `x + dx`.

| Publisher | Point | Where |
|---|---|---|
| `op`, on every rung of the ladder, and on the shared nominal factor | after | `newton.accept` with `keeps_last_step` (`operating_point/root.zig`) |
| `dc`, every point | after | the same batch |
| `ac`, `tf`, `pz`, `sp`, `noise`, `sens` | none of their own: linearised again at `op`'s | `small_signal/linearized.zig` |
| `tran`, its first point | `op`'s, or the given unknowns, whichever point its steps publish | `tran.zig`, `start`; `window/root.zig`, `start` |
| `tran`, a step at a time | before, as ngspice does; after with `published = .updated` | `tran.zig`, `update`, by `technique.moveTo` (SC7, TW10) |
| `tran`, a window of steps | after, the only one it has | `window/pass.zig` |
| `tran`, a step cut at a crossing | the step's dense output there, once one evaluation has passed it (decision 6.12) | `tran.zig` |
| `pss` by shooting: every step, and the start and period | after; the last move of the start moves the whole orbit | `periodic/flow.zig`, `advance` and `moveBy` |
| `pss` by harmonic balance: samples and period | after | `periodic/balance.zig`, `solve` |
| `pac`, `pnoise` | none of their own: linearised again at the `pss` row's points | `periodic/conversion.zig` |
| `tnoise` | none of its own: linearised again on the line between two of the `tran` row's points | `small_signal/sampled_noise.zig` |

A step moves its charges with its point, along the same linear model, so
that what the next step reads belongs to what was published.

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

`Linked` is the `Tag` of the registry an entry names in `linked`, or `void`:
cases resolve `analysis` against `analyses.Tag`, and a literal that names no file fails
the build. With no file in the directory `Tag` is `enum(noreturn) {}`, which
is what Zig requires of an empty enum, and `entries` is empty.

Dispatch is one exhaustive switch per batch in the caller:
`switch (tag) { inline else => |t| analyses.Module(t).run(...) }`.

Adding an analysis or a bench case is one new file. Proof:
`tests/registry/pickup.py` (a nested build that adds a file and compares the
name lists; it fails when `dependOnDirectoryContents` is removed), the name
lists in `tests/registry/lists.zig`, and five fixture directories under
`tests/registry/` that must each fail to compile with the message naming
the file at fault.

## 9. Build

| Command | Does |
|---|---|
| `zig build`, `zig build check` | type-checks every test root, suite and research program; optimizes and runs nothing |
| `zig build test`, `test-<root>` | unit tests per module, the suites in `tests/`, and with `test` the compile-fail cases, the death cases of the assertions (`tests/asserts.zig`), the PTX check and the codegen probe with each pair's verdict pinned. `-Dtest-filter=<text>` is an argument of the runner (`tests/runner.zig`), so it compiles nothing; the suites' binary runs as 16 processes that share its tests. The suites marked `both` run against two instances of the graph, probe in and out (DECISIONS V2) |
| `zig build programs` | installs `circuit-core`, `circuit-spice`, `circuit-core-bench`, `circuit-core-calibrate` and `circuit-core-hotpath`: one ReleaseFast compilation of the core, probe in, that runs the program it is named (`tools/programs.zig`) |
| `zig build bench [-- <case>... machine=<file>]` | runs every case of `bench/`, or those named, through the spine: the TSV on standard output, the table that names each case's weakest region on standard error (docs/BENCH.md, DECISIONS G7) |
| `zig build calibrate [-- out=<file> size=quick\|full commit=<c> largest=<n>]` | the machine file of this host (DECISIONS G3, G4) |
| `zig build hotpath` | the hot-path gate |
| `zig build safe` | installs `circuit-spice` with its assertions on |
| `zig build vs-driver` and the other `.drivers` of `build/modules.zon` | installs one program of `research/`, at `-Doptimize` and `-Dprobe` |

Options: `-Dprobe` (compile the ledger in), `-Dmodels=default|all|<list>`, `-Dcore-models=<program>`, `-Dtest-filter=<text>`,
`-Dcuda-arch=<sm_NN>`, `-Dhip-arch=<gfxNNNN>`.

**The production models' boundary** (DECISIONS ML1 to ML4, ML11). Each step
has a fixed place:

```
models/*.va --core-models--> <model>.ll               the model compiler (docs/MODEL_COMPILER.md): a run a model, a kernel, an image for a card
<model>.ll --Zig's LLVM--> libvera_models.a           the model library, once, -O3, the build's target
src/device/model/abi.zig: Layout, Chunk, symbol        the one description of the ABI
src/device/model/library.zig: externs, check, cards, merges  the library as the core reads it
device.layoutOf(kind), kernel.library.run               what the core reads and calls, per batch and chunk
```

Every build links the library, at every mode: a core edit, another mode,
another worktree on the same cache rebuild no model (DECISIONS ML11).

## 10. Seams and their rungs

| Seam | Axis | Second case today | Rung | Proof |
|---|---|---|---|---|
| lane family `F` | SIMD width and precision | widths 1, 2, 4, 8; `f32` and `f64` | 5 comptime | `gen_lanes_select` FOLDED, `gen_lane_index` IDENTICAL; bitwise test against width 1 |
| handle kind | which table a `u32` indexes | unknown, slot, cell, query | 5 comptime | `gen_handle_index` IDENTICAL |
| `exec.Width` | width chosen per kernel by the machine file | four widths | 4 closed enum, one switch per batch | `exec/run.zig` |
| backend | where a query runs | CPU, CUDA, HIP | 4 closed enum; `exec.map` and `exec.Queue` | `tests/kernels.zig`, `tests/card_oracle.zig`, `tests/card_window.zig`, PTX check |
| probe on or off | whether regions are recorded | on, off | 5 comptime existence (zero-sized types) | `gen_probe_off` FOLDED, `tests/probe_off.zig` |
| registry | which files exist | two directories | generated enum plus `inline else` | compile-fail cases |
| graph instance | optimize mode and probe setting a module is built for | the build's, the probe flipped, the bench's | a function over `build/modules.zon` | `build.zig`, `Shared.instance` |
| pool task | the function a run executes | every kernel, a window's owner for a whole transient | 7 function pointer, one call per worker per run | `exec/pool.zig` |
| device model | which physics a batch evaluates | nine hand-written models | 4 closed enum `device.HandWritten`, one `inline else` per batch | `src/device/model/models.zig`; compile-fail cases |
| linear solver | which factor a Newton iteration uses | sparse LU, a held factor (HF1), torn Krylov (N2), dense LU (a pin) | 4 closed union `direct.Numeric`, one switch per factor and solve | `src/solver/linear/root.zig` |
| plane element | real or complex values in the sparse LU | real (operating point, transient), complex (AC, PAC, noise) | 5 comptime `element.Of(F, P)` | `replay_solve_w4` NEGATIVE through `element.Real` |
| integrator | which step a transient takes | the trapezoid and Gear-2 on ngspice's grid | 1 concrete (DECISIONS SC15) | `tests/transient.zig` |
| steady solver | how a periodic steady state is found | shooting, harmonic balance | 4 closed enum `plan.Steady`, one choice per query | `tests/steady.zig` |
| initialiser, bypass, estimator | the registered items' choices | continuation and wave order; none and replay on a budget; independent and multilevel | 3 closed enums of `plan`, each read once per batch by the spine | `tests/wave_order.zig`, `tests/replay.zig`, `tests/shared_factor.zig`, `sparse_lu/solve_forms.zig` |
| production model | which library entries a batch calls | every model of `-Dmodels` (13 by default, 52 with `all`) and every kernel of theirs (45) | 7 function-pointer table (`abi.Entries`) indexed by kind, one call per chunk; a layout record read by every stage that only lays out | `src/device/model/library.zig`, `kernel/library.zig`; DECISIONS ML1 |
| scalar family | derivative lanes carried, SIMD width | `linearize`, widths 1 to 8 | 5 comptime | `tests/devices.zig` (finite difference, bitwise); probe by hand, DECISIONS D9 |
| batch function of `sched.run` | what a batch runs | each analysis's `run`; the suite's evaluator | 5 comptime parameter, one call per batch | `tests/schedule.zig` |
| integration method | which companion weights a step uses | backward Euler, the trapezoid, Gear-2 | 4 closed enum `coefficients.Method`, one switch per step | `src/solver/integrate/coefficients.zig` |
| known-gap check | which test a gap's row runs | three rows | 7 function pointer, one call per row per run, test code only | `tests/known_gaps.zig` |

Change drills (from the brief's own list of likely changes):

| Change | Edits | Existing bodies edited |
|---|---|---|
| Add an analysis | one file in `src/analysis/` | 0 |
| Add a module | one entry in `build/modules.zon` | 0 |
| Add a region | one tag in `probe/region.zig`; the compiler lists every exhaustive switch | the switch sites |
| Upgrade Gompute | the URL and hash in `build.zig.zon`, files in `src/base/exec/`, `build` and `deviceImports` in `build.zig` | 0 outside `src/base/exec/` and those functions |
| Add a lane width | one tag in `exec.Width` | 0 |
| Add a device model | one file in `src/device/model/models/`, one entry of `hand_written` in `src/device/model/models.zig` | 0 |
| Add a production model | one `.va` file in `models/` (and a name in `-Dmodels`; a line of `upstream` in `build/models.zig` where its module has another name than its file) | 0; a deck reaches it by a row in `src/text/netlist/models.zig` |
| Add a library entry | one field of `abi.Entries`; the compiler lists the library's `Model` and the core's caller | 0 outside those |
| Add a machine-file field | one optional field in `plan/machine.zig`; older files still parse, the field absent | 0, plus the price that reads it |
| Register an item | one tag in `plan.Item`; the compiler asks for its row (class, proof, admission); one value in the plan field it fills and one `registeredOr` line in `combine` | `Item.row` and `combine` |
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
| The lane family and the bodies leave no residue and are vector code | `tests/codegen.zig`, pairs `rt_linearize` (width 1 and 4), `exponential_w4`, `sum3_w4`, `multiply_w4`, `dense_solve_w4`, `replay_solve_w4`; verdicts pinned in `build/modules.zon` | the same arithmetic by hand, explicit `@Vector(4, f64)` for width 4 |
| A plan that names a body the spine does not run is refused, and its rows publish NaN | `tests/spine.zig` | the rule that nothing is a silent fallback, pin by pin |
| An accuracy option out of range stops the run | `tests/spine.zig` | `core.accuracy.invalidOption` |
| A lane on trial is its own first factor | `sparse_lu/root.zig` | the lane factored alone, bitwise; a hand-worked matrix whose trial fails |
| The pool runs each chunk once, on contiguous blocks | `src/base/exec/pool.zig` | a visit count and the worker recorded per chunk |
| A reduction folded in chunk order does not depend on threads | `src/base/exec/pool.zig`, "a float sum folded in chunk order" | the fold on a pool of one, bitwise |
| Ledger counts do not depend on threads | `tests/probe_counts.zig` | a serial tally into plain arrays |
| The probe off costs nothing | `tests/probe_off.zig`; `gen_probe_off` | zero-sized types, a failing allocator, FOLDED assembly |
| Handles and tables assert | `tests/asserts.zig`, three death cases and a control | the process aborts with "reached unreachable code" |
| Pull assembly through the slot map is right | `src/base/core/pattern.zig` | a hand-worked pattern; push assembly into a dense matrix, bitwise |
| A non-conforming file fails with the intended message | `build/modules.zon`, `compile_fail` (the registry cases) | the exact message |
| A new file is picked up | `tests/registry/pickup.py` | the list of files on disk |
| An unmet requirement does not compile | `tests/compile_fail/` | the exact message |
| The kernel is emitted for the GPU without a card | the PTX check in `build.zig` | the entry name, the target and an `f64` divide in the PTX |
| A device derivative is right | `tests/devices.zig`, finite difference | a central difference of the values at random voltages |
| A value that reads a slope, and a fused evaluation, are right | `tests/devices.zig`, two mocks | the same by hand |
| A device body at width N equals width 1, lanes do not leak | `tests/devices.zig`, `tests/assembly.zig` | each lane run alone at width 1, bitwise |
| The shared example's five models give the collection's numbers | `tests/devices.zig`, `tests/assembly.zig` (f, q, G, C at the operating point) | `tests/fixtures/devices.zon`, generated from `scripts/models.py` |
| The pull equals a naive scatter; 1 and N workers give the same bytes | `tests/assembly.zig` | a dense scatter in contribution order; the run on one worker |
| A non-conforming device does not compile | `tests/compile_fail/device_*.zig` | the exact message |
| The shared example and its variants build | `tests/assembly.zig` | `00-shared-example.md` sections 1, 5 and 7, counted by hand |
| A shared prerequisite runs once, before its dependents | `tests/schedule.zig`, "a shared operating point is one row ..." | the session worked by hand |
| Ready rows of one analysis form one lane batch | `tests/schedule.zig`, "ready rows of one analysis ..." | the session worked by hand |
| The six lane rules | `tests/schedule.zig`, "rules 2 to 4" and "rules 5 and 6", and for the first `tests/spine.zig`; assertions in `build` and `run` | hand-worked sessions |
| 1 job and N jobs give the same bytes | `tests/schedule.zig`, "one job and N jobs ..." (1, 2, 3, 4, 8 workers; both run modes) | a serial evaluation that uses neither the schedule nor the pool |
| Reordering the queries changes nothing but order | `tests/schedule.zig`, "metamorphic: ..." | the session in its planned order |
| `place` reaches no clock, allocator or file, and is pure | `tests/placement/purity.zig`, the first two tests | the types of `std.Io` and `Allocator`; the compile-time evaluator |
| The machine file never changes the combination | `tests/placement/purity.zig`, "changing only the machine file ..." | the plan on a machine with no row and no card |
| Placement keeps its rules | `tests/placement/cases.zig` (thick and thin decks, orderings, widths, replay, pins, a pin to a card) | the brief's verdicts; arithmetic by hand in each test |
| The example machine files hold the brief's numbers | `tests/placement/machines.zig` | Zig's own ZON import; the brief's numbers typed in the test |
| The operating point of the shared example and its variants is right | `tests/slice.zig` | `fixtures/operating_points.zon`, generated from the collection's scripts; the acceptance test's own bound |
| G and C at the operating point are right | `tests/slice.zig` | `fixtures/devices.zon` (`G`, `Cm` of models.py) |
| The Newton point is a solution | `tests/slice.zig`, the KCL test | section 3's equations written with `@exp`, no kernel or plane |
| Every linear solve is right | `tests/slice.zig`; `src/solver/linear/matrix/dense_lu.zig`; `sparse_lu/root.zig` | `J dx + r` from the slots, Higham's backward-error bound with threshold pivoting's multipliers; dense LU's solution within the condition number times both backward errors; hand-worked systems |
| The sparse factor's structure and counts are right | `sparse_lu/symbolic.zig` | closed forms on a grid and an arrow; a dense boolean elimination |
| A replay is the fresh factor where the pivots agree; the pivot check falls back | `sparse_lu/root.zig`, `pivot.zig` | `pivot.factor`'s own elimination, bitwise; a matrix built to need a pivot change, worked by hand |
| The default solver gives dense LU's operating point | `tests/slice.zig` | the dense-LU pinned run, within twice the solve tolerance |
| Renaming, reordering and scaling change nothing | `tests/slice.zig`, metamorphic | the reference circuit's own point, within twice the solve tolerance |
| A lane of a sweep does not leak; 1 and N workers agree | `tests/spine.zig` (sparse and dense LU); `dense_lu.zig`; `sparse_lu/root.zig` (NaN, singular and fallen-back lanes); `kernel/limit.zig` | each lane run alone at width 1, bitwise |
| Junction limiting is ngspice's | `src/device/kernel/limit.zig` | `DEVpnjlim` transcribed with its branches |
| The result survives the output layer | `tests/spine.zig` | CSV and raw readers written from RFC 4180 and the ngspice manual |
| The plan says what runs and why | `tests/spine.zig` | the lines written by hand |
| The technique's declarations reproduce the matrix | `tests/spine.zig` | the README matrix and the analyses' requirement boxes as data |
| A wrong analysis signature does not compile | `build/modules.zon`, `analysis_signature` | the exact message |
| A case's calls and items do not depend on the worker count or the run | `tests/bench.zig`, the first test (under `-Dprobe=true`); every bench run (`error.CountsMoved`) | the case's first run on a pool of one worker |
| The regions and the unattributed time add up to the wall time | `bench/bottleneck/report.zig`, "... read back from the TSV" | the TSV parsed back, column by column |
| The weakest region is a large share far from its ceiling | `bench/bottleneck/report.zig`, the weakest and verdict tests | scores and lines worked by hand |
| A non-conforming case does not compile | `build/modules.zon`, `case_missing`, `case_signature` | the exact message |
| Every file in `bench/` is a case and nothing else is | `tests/bench.zig` | the directory listed at run time |
| With the probe out the spine holds no ledger; with it in, it holds one | `tests/bench.zig`, the last test | the bytes of the test's own executable; the probe-on build as the control |
| A generator builds the circuit its size says, the same bits every time | `bench/circuits/root.zig` | element counts drawn by hand; a second build, column by column |
| The bench's runnable operating points complete | `tests/bench.zig`, `tests/continuation.zig` (the deep chain) | each lane's status; the chain's closed form |

The oracle map of the whole tree, by bug class, with the files and tiers,
is docs/TESTING.md; the rows above are the foundation's and the slice's.

## 12. Known gaps

- Every body that is not built is a row of the known-gap table,
  `tests/known_gaps.zig`, listed in docs/TESTING.md: three rows today
  (`exact_product_front`, `periodic_digital_state`, `settled_device_currents`). Each row's check runs and
  must fail as its row says.
- Cards: a transient's window of steps, by a pin, on CUDA (DECISIONS TW12); run
  on an RTX 3070 and an H100. One transistor kernel has an image, the bench's
  BSIM4. The HSACO image is built and never run. No price: the planner picks no
  card by itself.
- A production model whose card no shape of `build/shapes.zig` admits runs one
  element at a time (DECISIONS VK1); the others have straight-line kernels at the host's width.
- What a run does outside every region is the probe's own clock reads,
  about 33 ns per region call (DECISIONS V4): 15% to 19% of wall on the
  small transient and periodic cases with 60,000 to 80,000 region calls
  (request 42, docs/REVIEW.md, second review).
- A staging cell is written and reduced by one worker each, not yet by the
  same worker (DECISIONS D22, ESpice's N8).
- Device-scope requirement codes (R3, R7) are not checked, and an internal
  unknown is tested as a current (request 13).
- The codegen probe pins the lane family, RT's body, the sample, the sum,
  `y = A x` and the two lane solves; the lane bodies added since (the
  supernodal refactor and solve, the shared solve, GMRES's lane steps,
  the pull by existence) are held to their width-1
  instantiation bitwise by their tests, with no pinned pair (docs/REVIEW.md).

## 13. Scheduler (`src/session/sched/`)

In: the request tables of one session and the limits the analyses'
contracts fix. Out: a schedule (waves of lane batches), its text, and one
outcome per lane after a run. The scheduler imports no registry: the spine
asks each analysis what its contract declares and hands the answers over
as plain data (request 9).

| The scheduler needs | The spine asks | and writes it into |
|---|---|---|
| the queries a row needs first | the analysis's `depends(params)` | `Requests.request` for each, then `Requests.depend(prerequisite, row)` |

| Table | Owner | Columns | Notes |
|---|---|---|---|
| requests | `sched/requests.zig` | a `core.Query` per row; `prerequisite`, `dependent` per edge | sized once by `Capacity`; an equal (analysis, params) request returns the row it already has, so a shared operating point is one row |
| schedule | `sched/schedule.zig` | `wave_starts`, `batch_starts`, `lanes`, `lane_of`, `batch_analysis`, `batch_population`, `prerequisite_starts`, `prerequisites` | one arena, compressed rows throughout; `BatchId` is `Handle("lane_batch")` |

**Build**, O(rows + edges): the edges become adjacency lists both ways; the
wave of a row is the length of the longest chain of prerequisites before it
(the ready set drained breadth first; rows that never become ready are
`error.DependencyCycle`); the rows of an analysis that forms batches, in one
wave, become one batch, ascending, cut at `lanes_max` in row order; every
batch records its analysis's population over the whole session. The
schedule depends on the tables and the limits alone.

**Run**: `run(schedule, pool, outcomes, context, runBatch)`. The spine has
taken the circuit's symbolic step before. Waves in order. Before a wave, a
lane whose prerequisite did not complete is cancelled; then the wave's
batches run, one per worker, with no pool, when there are at least as
many as workers; otherwise one after another on the calling thread, each
given the whole pool for its own kernels, so one batch of 8,192 lanes still
uses every core. A batch writes only its rows' memory and
its worker's, so 1 and N workers give the same bytes.

The six rules that keep lanes independent (ESpice `15-design-sweeps.md`
section 7), as this module carries them:

| Rule | Here | Assertion | Test (`tests/schedule.zig`) |
|---|---|---|---|
| 1. symbolic work comes once from the template, every batch replays it | the spine takes it once, before `sched.run` | `Spine.symbolic`: no topology yet | `tests/spine.zig`, "the symbolic step is taken once for the circuit, ..." |
| 2. a lane that fails peels alone; nothing regroups the others | batches are fixed at build | `run` takes `*const Schedule` | "rules 2 to 4" |
| 3. nothing depends on how many lanes failed | a lane is cancelled on its own prerequisites only | `run`: a prerequisite's outcome is final before its dependent's wave | "rules 2 to 4" |
| 4. fallbacks are per lane | one `Status` per lane | `run`: no lane left pending | "rules 2 to 4" |
| 5. a batch goes whole to one side, placed from the declared population | `Batch.population` is the family's size, the `Features.lanes` a planner places on | `build`: the population equals the lanes the family's batches sum to | "rules 5 and 6" |
| 6. nothing is drawn in completion order | lanes in row order, waves fixed before running | `build`: lanes ascending, every wave after its prerequisites' | "rules 5 and 6", the metamorphic test, 1 job against N |

## 14. Planner (`src/session/plan/`)

In: a machine file, a problem's features and the
caller's pins. Out: one `Plan`, or the pin it refused.

```zig
const placed = try plan.place(&machine, &features, .{ .threads = 4 });
try placed.print(writer);   // for a person
```

| File | Holds |
|---|---|
| `machine.zig` | the machine file's schema, `parse`, `write`, `flaw` |
| `features.zig` | `Features`, the planner's whole view of a problem |
| `registered.zig` | the registered items, their classes, the features that admit them and whether each is proven |
| `cost.zig` | prices: measured rows times counts, null where a row is absent |
| `plan.zig` | the plan's types and `print` |
| `place.zig` | `place` and `refusal` |

**Purity.** Every type `place` reaches is a number, an enum or a const
pointer to more of the same. On Zig 0.17 every clock, file and thread hangs
off a `std.Io` and memory comes from an `Allocator`; both carry a function
table and a mutable opaque pointer, so neither can be among its arguments.
`place` also evaluates at compile time, where no system call and no read of
a run-time global is possible. `tests/placement/purity.zig` checks both and
compares the compile-time plan with the run-time one byte for byte.

**Two decisions.** `combine(features, pins)` writes the
combination with the class and reason of each choice; `locate(machine,
features, pins)` reads it and writes the placement. A machine file
can change where and how, never what. The
suite checks it over 2,400 generated problems on two
machines against one with no row.

| Half | Choices |
|---|---|
| `Combination` (what) | technique, nonlinear, linear, integrator, steady, initialiser, bypass, estimator, sweep |
| `Placement` (where and how) | unknowns, ordering, evaluate, preconditioner, lane_width, model_width, threads, window |

Every choice carries a `Class` (`exact`, `rounding`, `tolerance`, `mode`)
and a `Reason`. What a run will take is the forecast's to say (section 20), not the plan's.

**What is chosen.** The planner picks a registered item on its own when the
features admit it and it has met its own oracle, both in the item's row
(`Item.row`). A pin of a field that does not apply is
`error.PinNotApplicable`, a pin the machine cannot serve is
`error.PinUnavailable`; `refusal` names the field. No pin is replaced.

| Item | Class | Admitted by | Plan field |
|---|---|---|---|
| B4's shared nominal factor | mode, not proven: a pin alone | more than one sample | `estimator` |
| N2 torn Krylov | tolerance | linear parasitics, a g measured by one trial solve (`run/admission.zig`, `trial`), and F / nnz(L+U) above 2g + 4 | `linear` |
| P4 wave-order start | mode | an operating point whose devices stage 64 outputs or more each, half of them or more behind gates | `initialiser` |
| Y5c held factor | tolerance | a transient on the host whose matrix has a held factor cheaper than its exact one (`plan/holding.zig`, HF5, HF9) | `linear` |
| replay on a budget | tolerance | a transient of 500 transistors or more that can replay, asking for nothing that replay was not judged with (`Features.replay_bar`, RB5) | `bypass` |

**Where a part runs.** On the host, unless `evaluate` is pinned to a card: then a
transient's window of steps runs there (DECISIONS TW12), 12 of them, behind a
held factor and without replay, tolerance class. `Features.on_card` says whether a card's
kernels know the query; a pin of one they do not is refused, as is one where no card opens. The preconditioner
is single precision only under the torn solver and only when the scaled
condition number times `f32` epsilon is below 1. Threads come from the
scaling rows, the lane width from the measured width of the kernel that
binds.

**The machine file** is ZON read into `plan.machine.Machine`. Every number
is a `Known(T)`: the value and its `Evidence` (the brief's labels). A number
nobody measured is absent, and the planner refuses to price a path whose
rows are absent instead of guessing. A field the schema does
not know is a parse error, and a saved calibration that holds one is left aside
with a sentence. Host: cores, the factor's prices, width and thread scaling, and per
model its width, evaluation rows and thread scaling. It holds nothing of a
card. An example file and a calibrated one are in `tests/placement/machines/`.

`Features` is filled by three owners (requests 7 to 9): the circuit
(counts, shares, device batches), the symbolic factorisation (nnz(L+U), F) and the analysis (family, iterations, steps, lanes).

## 15. The slice (`src/session/run/`, `src/analysis/op.zig`, `src/device/technique/`, `src/solver/`)

The DC operating point of a circuit, through every layer:

| Order | Stage | Where | Region |
|---|---|---|---|
| 1 | requests and the schedule | `run.run`: each query's row and its `depends`, `sched.Schedule.build` | `schedule` |
| 2 | symbolic, once per pattern | `Spine.symbolic`: `assembly.Layout`, `charge_flux_mna.unknowns`, `sparse_lu.Symbolic` (and `dense_lu.Symbolic` when the session pins it); built in `run/topology.zig`, on the matrix without the fixed nodes where `admission.fixedNodes` allows it | `symbolic` |
| 3 | features and `place`, once per lane batch, over the lanes no failed prerequisite cancelled | `Spine.runLanes`: `run/features.zig`, `plan.place`; the plan names the technique, the linear solver and the width | `plan` |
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
| `charge_flux_mna.System`: union patterns of `G` and `C`, pull maps per value plane (the Newton matrix's iteration plane over the slots devices touch only, `mna/pulled.zig`), linear stamps by slot, source rows, per-unknown voltage flags; once reduced, the pattern without the nodes ideal sources fix, the held rows and columns beside it and their table (`linear.reduction`, `kernel.grouping`, DECISIONS AS1, GA1) | `src/device/technique/` | the topology |
| `charge_flux_mna.Planes`: step-size planes, `offset`, `J` (whole, or on the reduction's entries: `form`), `C`, `r` (the product's scratch first) | `src/device/technique/` | the lane batch |
| `charge_flux_mna.Wires`: the wires of a circuit that are too weakly held, each a stretch of one list, the row that speaks for it and what enters it (`mna/wires.zig`, C27); only where a climb or a run asks for them | `src/device/technique/` | the summed topology of a row, or one climb |
| `sparse_lu.Symbolic` (order, frozen structure, levels, counts); `direct.Numeric` (each lane's factor, estimates, epoch) | `src/solver/linear/` | the pattern; the lane batch |
| `newton.State`: verdict, iteration count, limit and limited flag per lane | `src/solver/nonlinear/` | the lane batch |
| `continuation.Ladder`: each lane's rung, its diagonal, source share and hold (hot), its factor or raise, last good value, saved unknowns and record (cold) | `src/solver/nonlinear/` | the lane batch |
| `homotopy.Targets` (node rows with their diagonal slots, source rows) and `homotopy.Holds` (row, slot, lane, value per held nodeset) | `src/solver/nonlinear/` | the lane batch |
| `assembly.Stage.limited`: each limiting batch's last evaluation point | `src/device/assembly/root.zig` | the lane batch |

| Seam | Axis | Second case today | Rung |
|---|---|---|---|
| analysis of a batch | which analysis a row asks for | the fixture registries (one real analysis) | generated enum, `inline else` once per batch |
| linear solver | which member of the linear purpose runs | sparse LU (default), the held factor (a transient with a thick matrix), dense LU (pin), the torn-Krylov solver (pin, or the planner where its trial on a supply mesh pays) | closed enum `plan.Linear` mapped to `direct.Kind`, one switch per call in `direct` |
| limiting | whether a model declares `limit` | EM1 (`DEVpnjlim`) and SQL (`DEVfetlim`, `DEVlimvds`) do, the other hand-written ones do not | comptime `contract.declares`, per batch |
| ladder rung | which solve a lane runs next | plain Newton, gmin stepping (dynamic, fixed), the devices' own gmin, source stepping (Gillespie, fixed), Newton from rest in time; the third and the last by the lane alone (`operating_point/late.zig`, C11) | closed enum `Phase` with an exhaustive switch, per lane at a solve's end |

## 16. The bench (`bench/`, `bench/bottleneck/`, `tools/bench.zig`)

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
| `Measurement`: counts per region, nanoseconds per repeat and region, wall per repeat, machine rates, the plan, the outcome | `bench/bottleneck/measure.zig` | one case |
| `Summary`: one `Line` per region that ran (largest first), wall median and spread, unattributed, the weakest | `bench/bottleneck/report.zig` | one case |
| the machine file | `bench/bottleneck/machine.zon` | the build |

| Seam | Axis | Second case today | Rung |
|---|---|---|---|
| the case | which known problem runs | 25 files | generated enum, `inline for` once per case in `tools/bench.zig` |
| a region's machine rate | which region the machine file prices | `factor`, `evaluate` | closed enum `probe.Region`, exhaustive switch in `ratesOf` |

## 17. The time loop, events and the registered items

The contracts the transient (`src/analysis/tran.zig`) runs on, and the
registered items. The transient starts each lane at its
operating point or at given unknowns and steps it on its own clock:
charge-form companions (trapezoid and Gear-2 opening at backward Euler),
ngspice's step control, breakpoints landed by clipping, watched crossings
located on each accepted step's dense output (DECISIONS T1 to T16).

| Piece | Where | Contract | Status |
|---|---|---|---|
| Committed device state | `src/base/events/state.zig` | `Planes` (committed, pending; lanes adjacent); `settle(accepted)` ends a step for every lane | real |
| Breakpoints | `src/base/events/breakpoints.zig` | `clip(now, proposed, step_max, breakpoints, resolution)`: the partition's bound, then land on the next breakpoint | real |
| Located events | `src/base/events/locate.zig` | `earliest(cubic)`: the first crossing in (0, 1]; `decide(crossing, check_passed)`: none, cut, or reject and clip (decision 6.12) | real |
| The integrator | `src/solver/integrate/coefficients.zig` | `Method` (backward Euler, trapezoid, Gear-2), `weights(method, step, step_before)`, `order`, `errorConstant` | real |
| The companion | `src/solver/integrate/companion.zig` | `history(weights, planes)`, `rate` (`w` times charges plus history), `scatterScaled`; per lane | real |
| The past | `src/solver/integrate/past.zig` | `Past`: the new point, the accepted one and two before, their rates; `accept`, `discard`, `replace` (a cut), `predict` (the first iterate) | real |
| The time-grid policy | `src/solver/integrate/policy.zig` | `bounds` (`cktterr.c` per charge row), `judge`, `afterFailure`, `firstStep`, `afterLanding`, `floor`: ngspice's rules, reading only the integrator's order and error constant | real (DECISIONS T3) |
| The lane clock | `src/solver/integrate/clock.zig` | `State`, one lane's clock as a value, with the pure `propose` (clip, weights, the first iterate's factor) and `verdict` (accept, reject, landing, events, half of the way from one missed); `Clock`, a column of them for a lane batch | real |
| A window of steps | `src/analysis/window/root.zig` | `run(T, gpa, context, problem, waveform, last)`: appends the accepted points and says what it did, or refuses a device that reads its committed state, having written nothing; bitwise in workers, tolerance-class in lanes | real (DECISIONS TW1 to TW10) |
| Watched crossings | `src/solver/integrate/watch.zig` | `Watch`: each lane's crossings and sides; `earliest` on a step's dense output; `passes` (the one device evaluation's test) | real (DECISIONS T8, T26) |
| Dense output | `src/solver/integrate/dense_output.zig` | `Ends`, each step's end values and slopes; `interpolate` (values and rates), `cubicOf` (a cubic for `events.locate`) | real |

A step as the transient runs it: the attempt and its first iterate, the
companion's plane and the sources, Newton, the bound, the crossings, the
verdict, then on accept the past moved, on reject
the iterate restored (DECISIONS T7). A located event that passes its one
device evaluation cuts the step there; one that fails rejects and clips
(decision 6.12, owner rule O-TI). Device state joins the same
`commit_snapshot` stage where a model declares it (ML7).

| # | Registered item | File | Class | Body |
|---|---|---|---|---|
| 1 | Nested dissection | `src/solver/linear/sparse_lu/nested_dissection/` | exact | real; proven by default; the spine builds it for thick blocks of sessions that refactor many times, or when pinned (DECISIONS K14) |
| 4 | B4's shared nominal factor | `src/analysis/operating_point/root.zig` (`chord`), `sparse_lu.solveShared` | mode | real, under a pin (DECISIONS RM8); its sampling over levels is gone (R16) |
| 5 | N2 torn Krylov | `src/solver/linear/torn_krylov/` (and `gmres.zig`) | tolerance | real; proven by default; runs where a session pins it, or where the trial solve of a circuit with a supply mesh says that it pays (DECISIONS TK1 to TK9, BENCH section 16) |
| 6 | P1 and P2 bypass | taken out on 26 December 2026 (DECISIONS RM1) | exact | gone |
| 7 | P4 wave-order start | `src/solver/nonlinear/wave_order.zig`, `src/analysis/operating_point/waves.zig` | mode | real, chosen for dear devices |
| 8 | Replay on a budget | `src/solver/nonlinear/budget.zig`, `src/device/assembly/replay.zig` | tolerance | real; proven by default; chosen from 500 transistors on (DECISIONS RB1 to RB10) |
| 9 | Y5c held factor | `src/solver/linear/held/`, `src/device/technique/mna/passive.zig` | tolerance | real; proven by default; chosen by counts (DECISIONS HF1 to HF9, BENCH sections 33, 38); a pin on a small circuit may use 0.86 of the accuracy limit |
| 10 | H1 host-ceiling gate | `src/session/plan/place.zig` | exact | real |

Each file's header carries its contract, codes, class, admitting features
(the planner's `Item.row`), fallback, oracle and kill experiment;
`tests/registered.zig` checks `item` and `class` against `plan.Item`.
docs/RESEARCH.md holds the evidence behind each.

## 18. The small-signal analyses

Each is a globbed analysis that depends on a row of the `op` table and runs
on what `src/analysis/small_signal/` shares (DECISIONS SS1 to SS13). Frequencies,
sweep points and parameters are lanes; a lane's bytes equal its run alone.

| Analysis | Params | Runs | Publishes | Oracle |
|---|---|---|---|---|
| `dc` | swept source or instance field, start, stop, step | every point a lane of one operating-point batch (SS5) | "DC transfer characteristic", scale `sweep` | `models.dcop` stepped from u = 1, each point's op alone bitwise; a load sweep against the collection's sensitivity |
| `tf` | operating point, output node, source | one factor of `G`, one transposed solve (gain, output resistance), one solve (input resistance) | gain, input and output resistance | `s01_dc.py`'s gain and output resistance; an open gate's infinite input resistance |
| `ac` | operating point, the sources that drive it with their phasors, sweep (linear, decade, octave) | complex factor of `G + jwC`, frequencies as lanes, on the order of SS3 | "AC Analysis", complex | `s04_ac.py` at 7 frequencies, the closed form over a decade sweep, the gain peak |
| `pz` | operating point, which roots, an input (a source or a current between two nodes) and an output node (PZ2) | dense pencils `(G, -C)` and the bordered one (SS8); a block past 200 unknowns by windows of the sparse factor, every root counted (PZ1); the nearest to a point where a row asks | poles and zeros, complex | the closed form's pole pair, no finite zero; ladders of thousands of unknowns in closed form, small circuits against the dense path |
| `sp` | two port sources, reference impedance, sweep | two solves per frequency, `Y` then `Z`, `S` (SS7) | 12 columns: Y, Z, S | `s04_ac.py`'s `ypar` at 1 and 10 kHz, `S` from it |
| `noise` | operating point, output node, input source, sweep, the resistors that make no noise | one transposed solve per frequency, each source's density times the adjoint's squared magnitude (SS9), the rows of one source added first (NO5) | output and input-referred spectra, their integrals, a column per source | `s04_ac.py`'s adjoint noise table source by source, `4kTR`, `kT/C` |
| `port_noise` | operating point, ports (two nodes each), sweep, the resistors that make no noise, the ports' own among them | one factor per frequency, one transposed solve a port, the products summed over the sources (NO4) | a row a frequency and pair of ports: `sum H_i conj(H_j) S` in V^2/Hz | Nyquist's theorem on a passive three-port; ngspice 47's `Cy` of an amplifier |
| `sens` | operating point, output node, optional source and sweep, the production models' parameters by name | one transposed solve (DC) or per frequency (AC), a solve per parameter for the operating point's move (SS10); a device's parameter by the difference of its evaluation (SN1) | one row per parameter; one with no derivative refuses the row | `s04_ac.py`'s adjoint, differences of op and op plus AC |

`tnoise` depends on a `tran` row instead: the standard deviation of one
output at chosen instants, white noise only, by one sweep back over the
published points for each (TN1).

### 18.1 Which model carries which noise

Counted in `models/*.va` (its `white_noise` and `flicker_noise` statements) and
compared by hand with the `*noi.c` and `*noise.c` files of ngspice 45.2, source by
source name. All of them reach `noise`; `pnoise` folds the white ones (NO2).

| Sources | Models |
|---|---|
| white and flicker | `L_UTSOI_102`, `asmesd`, `asmesd_dio`, `b3soidd`, `b3soifd`, `bjt505`, `bjt505t`, `bsim1`, `bsim2`, `bsim3`, `bsim4va`, `bsimbulk`, `bsimcmg`, `bsimimg`, `bsimsoi`, `diode`, `diode_cmc`, `gummel_poon`, `hicumL0_v2p1p0`, `hicumL2_v320`, `hisim2_va`, `hisimhv`, `hisimsoi`, `hisimsotb`, `jfet`, `jfet2`, `mes`, `mos1`, `mos2`, `mos3`, `mos6`, `mos9`, `psp103`, `psp103_nqs`, `psp103t`, `psp104`, `psp104_nqs`, `psp104t`, `r2_cmc`, `r3_cmc`, `resistor`, `vbic13_4t`, `vdmos` |
| white alone | `ideal_switch`, `juncap200`, `mosvar` |
| none | `bsource`, `capacitor`, `cccs`, `ccvs`, `hfet1`, `hfet2`, `inductor`, `isource`, `kinduc`, `mesa`, `vccs`, `vcvs`, `vsource` |

No file has less than ngspice's own model of the device (NO3).
The others without noise are sources, lines and storage, which have none in
ngspice either, or the three MESFET and HFET models ngspice has none for.
BSIM4's `tnoiMod=2` (ngspice's correlated `corl`) is not in the file, which
falls back to 0 and warns. A hand-written model has white sources alone.

## 19. The periodic analyses

`pss` finds the periodic steady state of a driven circuit or an oscillator
(its period an unknown, one unknown pinned at a level as the phase
condition) by the solver the plan names (`plan.Steady`, decision 6.4);
`pac` and `pnoise` linearise around the orbit a `pss` row published
(DECISIONS P1 to P8). Shooting's lanes are lanes of one flow; harmonic
balance's samples are the lanes of one device stage, so each `pss` lane is
solved on its own and its bytes are its run alone.

| Piece | File | What it does |
|---|---|---|
| `Flow` | `src/analysis/periodic/flow.zig` | one period of `steps` equal trapezoid steps, the first opened with TR-BDF2 (DECISIONS BA1), or on one lane of steps of their own lengths and orders (`Grid`, P36), on the transient's pieces (companion, device stage, Newton's acceptance, the direct factor), every lane at once; carries the sensitivity of the end to the start, and to the period, column by column on each step's own factor (P2, P3) |
| `stepped` | `src/analysis/periodic/stepped.zig` | one period on the steps that the transient's clock (`integrate.clock`) chooses, landing on the sources' corners; the points of equal parts put among them; and whether equal steps would stand in a transient (P36) |
| `kept` | `src/analysis/periodic/kept.zig` | whether a found period is the circuit's: a balance against its own run in time (P15), a shot one against steps half as long, whose mismatch its map carries into the slow nodes (P36) |
| `steady.shooting` | `src/solver/steady/shooting.zig` | the dense update `(M - I) dx = -(x(T) - x(0))`, bordered for an oscillator with the period's column and the phase row |
| `Balance` | `src/analysis/periodic/balance.zig` | Newton on `f(x_n) - b(t_n) + sum_m D_nm q(x_m)` at `S = 2K + 1` samples, flexible GMRES (`matrix.gmres`) preconditioned by the mean `G + jkwC` per harmonic, one complex factor with `K + 1` lanes; the oscillator's `w` bordered (P4) |
| `steady.spectral` | `src/solver/steady/spectral.zig` | the real and complex transforms on the samples and the spectral differentiation matrix (odd and even `S`) |
| `Conversion` | `src/analysis/periodic/conversion.zig` | `(G_n + jwC_n) p_n + sum_m D_nm C_m p_m` at the published samples, forward (PAC) and transposed (PNOISE), by GMRES on the real equivalent, preconditioned by the mean per sideband and a march through the samples behind it, to 1e-12 of the answer (P6, P8, r3-S7) |
| `steady.box` | `src/solver/steady/box.zig` | the products of several tones' harmonics, the phases they are evaluated at, and the sums between the two; its head has the rules of the design (P37) |
| `Phases` | `src/analysis/periodic/phases.zig` | the devices, currents, charges and slopes at a box's phases, a row of the strongest tone's phases the lanes of one stage; the operator on the products, forward, in two parts and transposed |
| `Bunches` | `src/analysis/periodic/bunches.zig` | the strongest tone's mean `G + jwC`, one factor for all products within a tenth in frequency |
| `Tones` | `src/analysis/periodic/tones.zig` | Newton on all products at once from the strongest tone's `Balance`, what it is weighed by, where it ends and what of it is settled (P37) |
| `About` | `src/analysis/periodic/beside.zig` | `J0 + j w C` on the products of a box, forward and transposed, to 1e-12 (P38) |

| Analysis | Params | Publishes | Oracle |
|---|---|---|---|
| `pss` | period (or a guess), steps and whether they may be chosen, harmonics, start, oscillator (entry, level), settle | "Periodic Steady State": the period's points with their times, the state at t = 0 | `s06_pss.py`'s orbit and multipliers, the core's own transient settled over 20 periods, `s06_pss.py`'s Van der Pol oscillator, `s05_hb.py` and `s05b.py` |
| `pac` | the `pss` row, source, magnitude, sweep, sidebands | one row per frequency and sideband, every unknown complex | `s05b.py`'s PAC sidebands and its two-tone transient |
| `pnoise` | the `pss` row, output node, sweep | the output density per root hertz and each source's share | `s08_sup.py`'s cyclostationary diode noise, 20.9988 nV per root hertz; its stationary limit against `noise` |
| `qpss` | tones, harmonics of each, the unknowns that decide when it ends | a row a product: its frequency, its harmonic of each tone, the level at which it is not settled, every unknown complex | cubes and squares by hand, ngspice's settled transient of two tones in a diode, `pss` by harmonic balance of the tone that two share |
| `qpac` | the `qpss` row, source or output, sweep, products | one row per frequency and product | a multiplier by hand, `pac` about the shared tone |
| `qpnoise` | the `qpss` row, output, sweep | as `pnoise`, 1/f noise in it | a resistor's and a diode's noise folded by hand, `pnoise` about the shared tone |

A digital primitive's bits are committed device state; a periodic analysis
holds committed state, so `pss` refuses a circuit holding one (known gap
`periodic_digital_state`, P9).

## 20. How long a run will take (`src/session/forecast/`, `src/session/advise/`)

In: a session on any circuit of the public builder, this machine's
calibration, the log of earlier runs. Out: every way the machine could run
it, each with a range of seconds and what that rests on. Nothing is solved.

```zig
const answer = try advise.ask(gpa, arena, io, session, .{ .calibration = &calibration, .hardware = hardware, .log = log });
try advise.print(&answer, known, writer);
```

| Order | Stage | Where |
|---|---|---|
| 1 | the session planned as a run plans it, stopped before the analysis, and timed: its set-up | `run.preview` (`src/session/run/planning.zig`) |
| 2 | each query's extent: a transient's corners, a sweep's points | `advise/extent.zig` |
| 3 | the ways: the host on one thread and on every core, of which a transient wakes what `plan.transientWorkers` says (DECISIONS KR12), a window of steps; the features placed again under each | `advise/ask.zig`, `plan.place` |
| 4 | each query's rounds: the least from the step rule, the rest from the log | `forecast/rounds.zig`, `history.zig` |
| 5 | each stage's price a round, times its rounds, summed | `forecast/forecast.zig`, `stages.zig` |
| 6 | the runnable ways by their middle time; the first is the pick | `advise/ask.zig` |

| Table | Holds | Made by |
|---|---|---|
| `forecast.Stages.rows` | wall time a round of one stage, by analysis, threads and size | whole runs of a chain of inverters, `advise/reference.zig` |
| `forecast.Stages.evaluations` | a run's evaluation over the machine file's bare pass, by analysis, threads and devices | the same runs |
| `forecast.history.Record` | one run: its hashes, its rounds, its priced, simulated and taken seconds, the range it was told | `advise.record` |

A price carries its `Basis` (measured here, stretched past its rows,
borrowed from another machine, assumed) and its band; a stage without a row
is named as not counted. A way whose time was not measured is shown and
never picked. Nothing runs on a card, and the answer says so. Rounds of a transient:
attempts, and Newton iterations; an operating point's and a sweep's
iterations are evaluations of every device.
