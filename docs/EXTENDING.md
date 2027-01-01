# Extending the core

Where a new thing goes, what it must define, and what must not change. One page; the detail is in [ARCHITECTURE.md](ARCHITECTURE.md) (sections 6, 8 and 10) and [DEVICE_INTERFACE.md](DEVICE_INTERFACE.md). **Before proposing a method, search [research/INDEX.md](research/INDEX.md):** most ideas have a verdict already.

## Words

- **Technique**: how the circuit's equations are written (MNA, nodal, MONA, state space).
- **Solver**: how those equations are solved: linear, nonlinear, time integration, steady state. Swappable only within one purpose.
- **Analysis**: what the user asks for (op, dc, tran, ac, noise, pss).
- **Lane**: one independent point of a batch: a sweep value, a frequency, a sample, and, with the window, a time step.
- **Window**: the time loop of a card, some 12 steps iterated together (`src/analysis/window/`). A processor has the loop of `src/analysis/tran.zig`; the pin `window` runs a window there too, only to hold a card's answers against it (DECISIONS OW1).

## Where to add what

| To add | Do | Existing code edited | Checked by |
|---|---|---|---|
| An analysis | one file, `src/analysis/<name>.zig` | none | the build |
| A technique | there is one, `src/device/technique/charge_flux_mna.zig`, which everybody names; a second is a change of code | every reader of its `System` | the tests of the analyses |
| A bench case | one file, `bench/<name>.zig` | none | the build |
| A device written by hand | one file in `src/device/model/models/` and one entry of `hand_written` in `src/device/model/models.zig` | that list | `device.validate` |
| A production model | one `.va` file in `models/`; a line of `upstream` in `build/models.zig` where its module is not named as its file; `-Dmodels=` with its name, or `all` | none in the core; for a deck to reach it, a row in the tables of `src/text/netlist/models.zig`; to run at full speed, its line in `build/properties.zig` (below) | the model library's checks |
| A model for one deck alone | nothing here: the deck brings its `.va` with `.hdl` ([the guide](frontend/5-models.md#your-own-verilog-a)) | none | VerA |
| A transistor kernel for a card | `.on_card = true` on its shape in `build/shapes.zig`: a straight-line kernel without state or inner nodes; of another compiler's texts `card/` and `card-amdgcn/<kernel>_window.ll` in the folder (docs/MODEL_COMPILER.md, section 4) | none | `tests/card_oracle.zig` |
| A linear solver | a member of the closed union in `src/solver/linear/root.zig` | its switches; the compiler lists them | the shared residual tests |
| An integrator | there is one, `src/solver/integrate/coefficients.zig`; a second needs a case it wins at equal error (DECISIONS SC15) | the clock's grid | observed order on RC and RLC |
| A method the planner may choose | a tag of `plan.Item` with its row: class, proof and admission rule | `row`, `combine` | its own oracle, and a session that reaches it **without a pin** |
| A module | a folder under the one of `src/` that it stands in (ARCHITECTURE, section 2: a folder imports from those below it alone), and one entry in `build/modules.zon` | none | the build refuses an import that points up |

## What a file must define

### An analysis

| Name | What it says |
|---|---|
| `name`, `Params` | what the user asks for; one plain struct a query |
| `requires` | the capabilities it needs from the technique, the solver and the devices (R1 to R11) |
| `family` | how the planner prices its batches |
| `iterations_estimate` | the planner's estimate |
| `depends(params)` | the queries that must run first |
| `run(gpa, context, lanes, table, outcome)` | solves one batch and writes each lane's row |

The exact signatures are in `src/analysis/registry/analysis.zig`; a file that misses one does not compile, and the message names it.

### A device

Required: `name`, `Unknown`, `terminal_count`, `Model`, `Instance`, `jac_rows`, `jac_pattern`, `eval`. Charges, noise, state, limiting, `seed` and the DC pattern are optional declarations, listed in DEVICE_INTERFACE.md section 2. A misspelled one is an error.

### A production model's promises

The core names no model (`tools/check_style.py` refuses one in a string). It asks for a property, `device.propertiesOf(kind)`, which stands in the model's line of `build/properties.zig`. A model without a line runs, right and slower. What each promises stands at its field; before you give it:

| Property | Without it | Judge first |
|---|---|---|
| `replays` | every transistor is evaluated at every iteration | the error of whole transients against a careful run, on many kinds of circuit (DECISIONS RB5, RB11) |
| `spares_ground` | what a replayed one adds at ground has a budget | the same, with chains in wires (RB12) |
| `gate` | each card is asked for its pattern at DC, 20 us | `tests/model_kernels.zig`, "a MOS transistor has a gate" |
| `copies` | the record's word rules (`abi.Layout.copies`), which is no where the text reads `$mfactor` at all: equal parts of a circuit that hold it then do not fold by its multiplier | that what reads `$mfactor` is only printed or a value of its own; the test in `src/session/run/folded.zig` |
| `bipolar` | two of it that hold each other on are told on before anything triggers them, and a trigger of them between its states (DECISIONS C25, C26) | that its first terminals are collector, base and emitter |
| `aside`, `remembers_by` | the record's word rules (`abi.Layout.remembers`): a model whose charge or current reads its state is refused by the analyses that walk no path, with every card | that no current and no charge hangs on the path, over its switches; a periodic analysis against a settled transient (M20) |
| `bounded_by` | each of its nodes bounds the step, as ngspice does through OSDI | ngspice's own `*trunc.c`, if it holds the model itself (SC1) |
| `stores` | where its limiter moved it, its charges stay at that point in a step solved alone | whether its card has a transit time: a diode's `tt`, a bipolar's `tf`; without it a run stops that ends with a picofarad beside the junction, and may start with the charge of 1e24 A (T20, T21) |
| `emits_by` | a junction sharper than kT/q may be passed on its way at volts where Newton's test allows more than it comes back in an iteration, complete and wrong | the emission coefficients on its card, those of its leaks and its breakdown too (T27) |

## What must not change

| Rule | Why | Guard |
|---|---|---|
| The device interface, except by the owner's decision | the model compiler and every model depend on it; the production models are read through `src/device/model/library.zig` | `device.validate`, compile-fail tests |
| The bytes `src/text/output/` writes and the digits `.meas` prints | ESpice's, C's and ngspice's (docs/OUTPUT.md) | the layer's own tests, `tests/output_round_trip.zig`, the corpus |
| One worker and N workers give the same bytes; every SIMD width gives width 1's bytes; a lane equals its run alone | results must not depend on the machine | the determinism suites |
| The planner's choice of method never depends on the machine | a price may cost time, never change an answer | `tests/placement/purity.zig` |
| Lane values are reached through `laneIndex` | one definition of the layout | the lane suite |
| Only `src/base/exec/` names Gompute | upgrades stay in one folder | the build's import table |
| No allocation in a hot loop; no per-element dispatch | speed, on a card too | `zig build hotpath` |
| No joint solve for the state and an event's time (O-TI) | the owner's decision | a test in `src/base/events/locate.zig` |
| Every accepted step passes ngspice's acceptance and truncation tests | comparability | the ngspice fixtures and `research/vs-ngspice/compare.py` |

Everything else may change if research shows a better architecture. A change to a rule above is the owner's decision, recorded in [DECISIONS.md](DECISIONS.md).

## A front end

The core reads no netlist and never will: a front end of any dialect reads its own, builds a `Circuit` through the public builder, and asks the library. One comes with it, `src/text/`, for ngspice's language ([the guide](frontend/README.md)); it stands on the same calls as yours would, and nothing in the core knows it. This is a whole one, compiled and run by `tests/advise.zig`:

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

Both are text; where it is kept is the front end's. `advise.print` and `printJson` say an answer in words. `tools/circuit_core.zig` (`circuit-core`, one of `zig build programs`) is such a front end over a plain dump of a circuit, for tests and tools.

## The path of a new idea

1. Search [research/INDEX.md](research/INDEX.md); read its verdict and its relatives'.
2. Write the experiment and its kill line before running it. Test on quiet and busy circuits, a real layout, shuffled node numbers.
3. File the result in `docs/research/`: TAKEN, DISCARDED or OPEN, with the reasoning.
4. If taken, add it to the plan with its oracle; then build it behind a pin, prove it, and let the planner reach it.
