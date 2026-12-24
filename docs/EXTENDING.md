# Extending the core

Where a new thing goes, what it must define, and what must not change. One page; the detail is in [ARCHITECTURE.md](ARCHITECTURE.md) (sections 6, 8 and 10) and [DEVICE_INTERFACE.md](DEVICE_INTERFACE.md). **Before proposing a method, search [research/INDEX.md](research/INDEX.md):** most ideas have a verdict already.

## Words

- **Technique**: how the circuit's equations are written (MNA, nodal, MONA, state space).
- **Solver**: how those equations are solved: linear, nonlinear, time integration, steady state. Swappable only within one purpose.
- **Analysis**: what the user asks for (op, dc, tran, ac, noise, pss).
- **Lane**: one independent point of a batch: a sweep value, a frequency, a sample, and, with the window, a time step.

## Where to add what

| To add | Do | Existing code edited | Checked by |
|---|---|---|---|
| An analysis | one file, `src/analysis/<name>.zig` | none | the build |
| A technique | one file, `src/technique/<name>.zig` | none, **but see the gap below** | the build, in part |
| A bench case | one file, `bench/<name>.zig` | none | the build |
| A device written by hand | one file in `src/device/models/`, a tag and an arm in `device.Kind` and `device.Device` | the switch | `device.validate` |
| A production model | one `.va` file in `models/` | none | the model library's checks |
| A transistor kernel for a card | `.on_card = true` on its shape in `build/shapes.zig`: a straight-line kernel without state or inner nodes | none | `tests/card_oracle.zig` |
| A linear solver | a member of the closed union in `src/solver/linear/direct.zig` | its switches; the compiler lists them | the shared residual tests |
| An integrator | there is one, `src/solver/integrate/coefficients.zig`; a second needs a case it wins at equal error (DECISIONS SC15) | the clock's grid | observed order on RC and RLC |
| A method the planner may choose | a tag of `plan.Item` with its class and admission rule | `class`, `admits`, `combine` | its own oracle, and a session that reaches it **without a pin** |
| A module | one entry in `build/modules.zon` | none | the build refuses an import that points up |

## What a file must define

### An analysis

| Name | What it says |
|---|---|
| `name`, `Params` | what the user asks for; one plain struct a query |
| `schema(circuit)` | the columns it publishes |
| `requires` | the capabilities it needs from the technique, the solver and the devices (R1 to R11) |
| `default_technique` | the technique it runs on unless the user pins another |
| `forms_lane_batches`, `family` | whether its queries run side by side, and how the planner prices them |
| `iterations_estimate`, `evaluations(params, circuit)` | the planner's estimates |
| `depends(params)` | the queries that must run first |
| `run(technique, gpa, context, lanes, table, outcome)` | solves one batch and writes each lane's row |

The exact signatures are in `src/registry/analysis.zig`; a file that misses one does not compile, and the message names it.

### A technique

| Name | What it does | In the contract? |
|---|---|---|
| `name`, `provides`, `System`, `Planes` | identity, capabilities, the system of one topology, the values of one batch | yes |
| `unknowns(gpa, circuit, layout)` | builds the unknowns, the patterns and the maps | yes |
| `stampLinear(...)` | the part that changes only with the step size | yes |
| `assemble(...)` | the Newton system at an iterate | yes |
| `stampSources`, `stampCompanion` | sources at a time; the integration weights | **no** |
| `assembleTransient`, `capacitance`, `charges` | the transient system, `C`, and the charges | **no** |

**Known gap (found 2026-12-22).** The analyses call those six functions, and read fields such as `system.unknown_count`, `conductance`, `capacitance`, `source_rows` and `voltage`, without the contract asking for them. A second technique with only the declared functions would pass the registry and then fail inside `tran` or `ac` with an unhelpful message. Only charge/flux MNA exists, so nothing has shown it. To fix before a second technique is written: put the six functions in `src/registry/technique.zig`, grouped by capability (static, dynamic, sources), replace field reads by the named views an analysis needs, and prove it with a small second technique (plain nodal analysis on a circuit without voltage sources).

### A device

Required: `name`, `Unknown`, `terminal_count`, `Model`, `Instance`, `jac_rows`, `jac_pattern`, `eval`. Charges, noise, state, limiting, `seed` and the DC pattern are optional declarations, listed in DEVICE_INTERFACE.md section 2. A misspelled one is an error.

## What must not change

| Rule | Why | Guard |
|---|---|---|
| The device interface, except by the owner's decision | VerA and every model depend on it; mismatches go through the mapping in `src/device/vera_map.zig` | `device.validate`, compile-fail tests |
| `src/output/` | copied from ESpice, less the device passes of `.meas`, which the owner had removed on 24 December 2026 | comparison of what is left with its origin (docs/PROVENANCE.md) |
| One worker and N workers give the same bytes; every SIMD width gives width 1's bytes; a lane equals its run alone | results must not depend on the machine | the determinism suites |
| The planner's choice of method never depends on the machine | a price may cost time, never change an answer | `tests/placement/purity.zig` |
| Lane values are reached through `laneIndex` | one definition of the layout | the lane suite |
| Only `src/exec/` names Gompute | upgrades stay in one folder | the build's import table |
| No allocation in a hot loop; no per-element dispatch | the five properties | `zig build hotpath` |
| No joint solve for the state and an event's time (O-TI) | the owner's decision | a test in `src/events/locate.zig` |
| Every accepted step passes ngspice's acceptance and truncation tests | comparability | the ngspice fixtures and `compare.py` |

Everything else may change if research shows a better architecture. A change to a rule above is the owner's decision, recorded in [DECISIONS.md](DECISIONS.md).

## A front end

The core reads no netlist and never will: a front end of any dialect reads its own, builds a `Circuit` through the public builder, and asks the library. One comes with it, `src/frontend/`, for ngspice's language ([the guide](frontend/README.md)); it stands on the same calls as yours would, and nothing in the core knows it. This is a whole one, compiled and run by `tests/advise.zig`:

```zig
// Its own circuit, from its own netlist.
var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 5, .voltage_sources = 1, .resistors = 1, .capacitors = 1, .batches = 0 });
const in = builder.node("in");
const out = builder.node("out");
builder.voltageSource(in, core.circuit.ground, 1);
builder.resistor(in, out, 1e3);
builder.capacitor(out, core.circuit.ground, 1e-12);
var circuit = try builder.finish();
defer circuit.deinit();
var session: run.Session = .{ .circuit = &circuit, .queries = &queries, .parameters = .{ .op = &.{.{}}, .tran = &transients }, .machine = &calibration.machine };

// How long, and how: nothing is solved.
const known: advise.Known = .{ .calibration = &calibration, .hardware = hardware, .log = log };
session.overrides.lane_width = .w2; // one choice of its own; every other stays the planner's
const answer = try advise.ask(gpa, arena, io, session, known);
const pick = answer.pick() orelse return error.Refused; // or any other of `answer.options`

// Run it that way, and keep the record: the next answer learns from it.
session.overrides = pick.pins;
var pool: exec.Pool = try .init(gpa, io, pick.threads);
defer pool.deinit(gpa);
var ledger: probe.Ledger = try .init(gpa, pick.threads, @intCast(pick.queries.len));
defer ledger.deinit(gpa);
const started: std.Io.Timestamp = .now(io, .awake);
const report = try run.run(gpa, arena, io, &pool, &ledger, session);
const seconds = @as(f64, @floatFromInt(started.durationTo(.now(io, .awake)).nanoseconds)) * 1e-9;
if (advise.record(&answer, pick, session, known, &report, &ledger, seconds)) |record| try forecast.history.write(record, log_writer);
```

| It keeps | Made by | Read back by |
|---|---|---|
| the machine's calibration, once a machine | `advise.calibration.measure`, `write` (a core built with its probe in) | `advise.calibration.parse`; `advise.borrowed` until there is one |
| the log of runs, a line a run | `advise.record`, `forecast.history.write` | `forecast.history.parse` |

A front end that runs a session more than once makes one `run.Memory` (`run.Memory.init(gpa, io)`), gives `memory.allocator()` to every run and calls `memory.settle()` between them, its results freed or elsewhere: from the second equal run on, no page is touched for the first time and the system's allocator is not called.

Both are text; where it is kept is the front end's. `advise.print` and `printJson` say an answer in words. `tools/circuit_core.zig` (`zig build command`) is such a front end over a plain dump of a circuit, for tests and tools.

## The path of a new idea

1. Search the ledger; read its verdict and its relatives'.
2. Write the experiment and its kill line before running it. Test on quiet and busy circuits, a real layout, shuffled node numbers.
3. File the result in `docs/research/`: TAKEN, DISCARDED or OPEN, with the reasoning.
4. If taken, add it to the plan with its oracle; then build it behind a pin, prove it, and let the planner reach it.
