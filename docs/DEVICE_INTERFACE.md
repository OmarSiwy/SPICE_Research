# The device interface

What a device is to this core, written from the solver's side, and every
place it differs from VerA 0.23.0's contract (`lib/contract.zig`,
`docs/host/`), each written as a request to VerA with its reason. The code
is `src/device/contract.zig` (the contract), `family.zig` (the scalar
family), `validate.zig` (the compile-time check), `models/` (the five
hand-written devices) and `src/kernel/evaluate/` (the batched kernel). When
this file and the code disagree, the code is right and this file is the bug.

Status words: **built** (in the code, with a test that was seen red),
**checked** (the name and its kind are validated; no caller yet),
**refused** (a device that declares it does not compile into a kernel,
with a message naming the reason), **room** (named here, not in the code).

## 1. What the solver wants from a device

A device is one Zig file. It reports its physics **per unknown of its own**:
its terminals first, then its internal unknowns (internal nodes and branch
flows). For each row it writes, `eval` returns the current leaving that
row's node through the device; for each charge site, `q` returns one charge
or flux. A device never sees a matrix index, a slot or a staging cell, so it
does not depend on the formulation: a technique maps device rows into its
own unknowns through the circuit's terminal columns and its own slot map
(brief 4.4).

Four properties the solver relies on, each enforced in the code:

1. **One expression for value and derivative.** Every entry point is
   generic over a scalar family `S` (section 3). The Jacobian is the
   derivative lanes of the same arithmetic that produces the residual, so
   the two cannot disagree.
2. **Pure.** An evaluation depends on its arguments alone: the unknowns,
   the card, the instance's fields and (for a stateful device) its
   committed state. No time, no step size, no iteration index, no hidden
   cache. This is what lets a stage point evaluate without committing
   anything (brief 4.7) and lets two instances with equal inputs share one
   evaluation (P2).
3. **Straight-line.** A body is `@select`, `@max`, `@min` and arithmetic,
   with no branch on a value of the solution. One element of the kernel is
   one instance at one lane, so the same body runs one point, a SIMD vector
   of points, or one GPU thread, and the width-1 instantiation is the
   bitwise oracle of every other.
4. **Plain data.** `Model`, `Instance` and `State` are `extern struct`s of
   `f64` fields with defaults. A card crosses to a kernel by value; an
   instance is one column per field; state is one column per field, so a
   snapshot and a restore are array copies.

## 2. Declarations

### Required

| Declaration | Type | Meaning |
|---|---|---|
| `name` | `[]const u8` | The device's name; the GPU entries are `<name>_linearize` and `<name>_residual` |
| `Unknown` | `enum(u8)`, exhaustive, tags `0, 1, 2, ...` | The unknowns: terminals in terminal order, then internal unknowns. At most 64 (`contract.unknowns_max`) |
| `terminal_count` | `comptime_int` | How many leading tags are terminals |
| `Model` | `extern struct`, every field `f64` with a default | The card: one row per batch, passed to the kernel by value |
| `Instance` | `extern struct`, every field `f64` with a default | Per-instance values: one column per field, one value per lane |
| `jac_rows` | `contract.Mask` | The rows `eval` writes. A clear bit is a row the device never touches (a gate) |
| `jac_pattern` | `[unknown_count]contract.Mask` | Per row, exactly the unknowns its value depends on |
| `eval` | `fn (comptime S: type, x: [unknown_count]S.V, model: Model, instance: contract.Lanes(Instance, S.V)) contract.Rows(@This(), S)` | The current leaving each row of `jac_rows`, ascending |

`contract.rows(D, S, .{ .p = ..., .n = ... })` builds the result from rows
named by unknown. Its dependency sets are checked against `jac_pattern` by
the compiler: a row whose arithmetic reads an unknown the pattern leaves out
fails to compile, naming the row and both sets
(`tests/compile_fail/device_pattern_mismatch.zig`). A device that wants a
looser pattern widens the value explicitly with `.to(mask)`.

### Optional

`contract.Declaration` lists every name; `validate` refuses any other public
declaration, so a misspelled hook is an error and not an ignored one
(`tests/compile_fail/device_unknown_declaration.zig`). An optional function
is checked for presence and kind; its signature is the one below, which its
first caller checks (docs/DECISIONS.md D7). `src/device/validate.zig`
holds a device that makes every declaration in the shape given here, and a
test fails if a tag of `Declaration` is missing from it.

| Declaration | Type or signature | Meaning | Status |
|---|---|---|---|
| `q_pattern` | `[site_count]Mask` | Per charge site, exactly the unknowns its charge depends on | built |
| `q_stamps` | `[]const contract.QStamp(Unknown)` | Site `s` enters row `r` with sign `+` or `-`; every site is stamped at least once | built |
| `q` | `fn (comptime S, x, model, instance) contract.Sites(@This(), S)` | One charge or flux per site, built with `contract.sites` | built |
| `evalQ` | `fn (comptime S, x, model, instance) contract.EvalQ(@This(), S)` | Rows and charges from one pass, where the two share work | built (a mock in `tests/devices.zig`) |
| `residual` | `fn (comptime F, x: [n]F.V, model, instance: contract.Lanes(Instance, F.V)) contract.Residual(@This(), F)` | Rows and charges on plain lane values, bit-identical to the values of the full evaluation. Optional: without it the contract derives one exactly (section 3) | built (a mock) |
| `site_classes` | `[site_count]contract.SiteClass` | Per site: `capacitive`, `inductive`, or `gate` (a charge on a terminal with no static current, whose stamps can be cut to make the device one-way). Refines `q` | checked |
| `q_unlatched` | as `q` | The charges before any path latch, plus its constant: what P2 re-reads on a shared evaluation. Refines `q` | checked |
| `constant` | `contract.Constant` (`.g`, `.c`) | Which Jacobians do not depend on the unknowns, so the batch stamps the step-size plane and not the iteration plane. A wrong promise freezes a Jacobian | built |
| `class_inputs` | `[]const std.meta.FieldEnum(Instance)` | The instance fields that determine an evaluation. Two instances bit-equal on these (and on the card and the unknowns read) share an evaluation. Absent means every field | built |
| `ddx_reads` | `Mask` | The unknowns whose derivative a body reads as a value through `ddxAt` (Verilog-A `ddx`). Every family the contract instantiates carries these lanes | built |
| `noise_generators` | `[]const contract.NoiseGenerator(Unknown)` | Each source's name, the row it enters, the row it is drawn from and its `kind`: `.white` (the default) or `.flicker`, whose density falls as the frequency to an exponent (added 23 December, the owner's word; DECISIONS NO2) | built |
| `noise` | `fn (comptime S, x, model, instance) [generator_count]S.V` | One-sided density per generator, in the square of the row's unit per hertz, a flicker one's at 1 Hz; `S` carries `ddx_reads` | built |
| `noise_exponents` | `fn (comptime F, model, instance) [generator_count]F.V` | The exponent of each flicker generator (a white one's is not read). Absent means one for each. Refines `noise` | built (a mock in `tests/devices.zig`) |
| `State` | `extern struct`, every field `f64` with a default | Committed state, one column per field (section 6) | built (the kernel reads it; the production models declare it) |
| `accept` | `fn (comptime S, x, model, instance, state: contract.Lanes(State, S.V)) contract.Lanes(State, S.V)` | The state after an accepted point, computed without writing anything | built (`kernel.accept`, `assembly.accept`) |
| `breakpoint` | `fn (comptime F, t: F.V, model, instance[, state]) F.V` | Per lane, the next time after `t` the device must be landed on; `+inf` for none | checked |
| `crossing` | `fn (comptime S, x, model, instance[, state]) [k]S.V` | Event functions: a sign change between two points is an event. Evaluable at an interpolated, uncommitted state | checked |
| `min_response_delay` | `fn (model: Model) f64` | The least time between an input event and an output change of a digital block, in seconds: the lookahead S2 needs | checked |
| `limit_reads`, `limit_writes` | `Mask` | The unknowns limiting reads and may change (supersets) | checked |
| `limit` | `fn (comptime F, x: [n]F.V, previous: [n]F.V, model, instance) struct { x: [n]F.V, limited: F.Mask }` | Limiting of `x` against the point the device was last evaluated at, per lane, with the lanes it changed. EM1 declares it (`DEVpnjlim` on both junctions), SQL too (`DEVfetlim` on its gate, `DEVlimvds` on its drain, in `mos1load.c`'s order); `assembly.linearize` runs it through `kernel.limit` and carries the currents back to the iterate (docs/DECISIONS.md L3) | built |
| `seeds` | `Mask` | The unknowns a cold start sets: SPICE's junction start (`MODEINITJCT`), so that Newton's first iteration meets every junction where it conducts rather than at 0 V. Inside `limit_writes`; comes with `seed` and refines `limit` | built |
| `seed` | `fn (comptime F, model, instance: contract.Lanes(Instance, F.V)) [unknown_count]F.V` | The cold-start point: the value of each unknown of `seeds` at the first iteration of a solve from no earlier point (`assembly.seedJunctions`); the other entries are not read | built |
| `dcPattern` | `fn (model: Model) [unknown_count]Mask` | Per row of `jac_rows`, the unknowns its current depends on at DC under card `model`: inside `jac_pattern[row]`, and empty for a row that carries no DC current under that card (a MOS gate whose card has no gate current). What the wave-order start (P4) builds its DC graph from. Absent, `jac_pattern` | built |
| `batch_lead` | `bool` | The body decides per point (the lead protocol of VerA) | refused when true |
| `region` | `fn (comptime S, x, model, instance[, state]) S.V` | The region signature per point, an exact small integer. Refines `batch_lead` | checked |

A device that declares `State` takes `state: contract.Lanes(State, S.V)` as
the last parameter of `eval` and of every function above except `limit` and
`min_response_delay`; `[, state]` marks it where a row spells it out. Groups that only make sense together are declared together or not
at all: `q`, `q_pattern`, `q_stamps`; `noise`, `noise_generators`; `limit`,
`limit_reads`, `limit_writes`; `State`, `accept`; `seeds`, `seed`. A
refinement needs what it refines. Every hand-written model declares
`dcPattern`, and each that limits declares `seeds` (`tests/devices.zig`).

## 3. Scalar families

`contract.Family(F, carried)` is the scalar family over the lane family `F`
(`core.lanes.Lanes(f64, W)`) that carries a derivative lane for each
unknown in `carried`. A value is `S.Of(depends)`: one value per point and
one derivative lane per unknown in `depends & carried`. The dependency set
is part of the type, so a structural zero costs no arithmetic and a declared
pattern is checked by the compiler, not trusted.

| Member | Meaning |
|---|---|
| `S.con(c)`, `S.lift(v)` | A constant; a per-point value that depends on no unknown (an instance field) |
| `S.probe(u, v)` | Unknown `u` at `v`, its own derivative one; `contract.probes(D, S, x)` probes every unknown by name |
| `S.sel(flags, a, b)` | Per point `a` or `b`, derivatives included; typed as the union of both masks |
| `val`, `ddxAt(u)`, `to(mask)` | The value; the derivative by `u` (zero outside the mask); the same value typed wider |
| `neg`, `add`, `sub`, `mul`, `scale(c)`, `exp` | Arithmetic; a lane both operands hold is `a.d * b.v + b.d * a.v`, two products and a sum, never fused |
| `lt`, `le` | Per point comparisons on the values, NaN comparing false |

Every operation is exact per point lane and reads no neighbouring lane.
`exp` is `exec.math.exp`, which gives the same bits at every width, on the
GPU and at comptime. The family holds what the five models use and nothing
more; `div`, `log`, `sqrt`, `pow` and the rest of VerA's
`family_primitives` are added when a model needs them, each with the
finite-difference and width tests below.

**The residual-only evaluation** is the device's `evalQ` in
`Family(F, ddx_reads)`: the family that carries only the lanes a body reads
as values. The value half of an operation never reads a lane, and a lane
for unknown `u` is computed the same way whatever other lanes exist, so
every value is bit-identical to the full evaluation's. A device may declare
its own `residual` (a generated device's sliced values-only body); the test
holds it to the same bits.

**Tested**, every oracle independent of the code (`tests/devices.zig`):
every derivative against a central finite difference at random voltages;
the residual-only mode against the full one, bitwise, NaN, infinities,
signed zeros and subnormals included; widths 2, 4 and 8 against width 1,
bitwise, with a NaN and an infinity in neighbouring lanes; the values,
Jacobians and noise of the five models against `tests/fixtures/devices.zon`,
generated from the research collection's `scripts/models.py` by
`tests/fixtures/generate.py`.

**Cost**, measured by hand with the foundation's probe (`tools/asm_probe.py`,
x86-64-v3, ReleaseFast; docs/DECISIONS.md D9): RT's residual-only body at
width 1 is IDENTICAL to the same arithmetic written by hand. SQL's
linearize body at width 4 has the same 80 instructions and the same
mnemonic multiset as a hand-written `@Vector(4, f64)` version of its chain
rule, scheduled in another order; at width 1 it carries 3 more static
instructions (one branch) than the hand version, because LLVM lowers one
per-lane select as a blend instead of a mask.

## 4. The evaluation kernel

`kernel.evaluate.Evaluate(D, mode)` is the device under the execution
layer's kernel contract (docs/ARCHITECTURE.md 6.1). Its body is the
device's own `evalQ` (or `residual`) flattened to columns, so the kernel
adds no arithmetic of its own. Modes:

- `linearize`: residual, charge and both Jacobians, for a Newton iteration.
- `residual`: residual and charge only, bit-identical to the same values of
  `linearize`, for a residual check, a defect audit or an event check.

**Columns.** Inputs: one column per unknown in `Unknown` order, then one per
`Instance` field in declaration order. Parameters: the `Model` fields in
declaration order, by value. Outputs (`contract.outputs(D, mode)`):

1. `f` for each row of `jac_rows`, ascending;
2. in `linearize`, `g` for each row, ascending, and within a row each column
   of `jac_pattern[row]`, ascending;
3. `q` for each site;
4. in `linearize`, `c` for each site and each column of `q_pattern[site]`,
   ascending.

So SQL in `linearize` writes `f_d, f_s, g_dd, g_dg, g_ds, g_sd, g_sg, g_ss`
and LRS writes `f_p, f_n, f_i, g_pi, g_ni, g_ip, g_in, g_ii, q_0, c_0i`.
Each output is one staging column of the batch (`device.staging.column`),
the lanes of one instance adjacent.

**GPU entries.** Each kernel has a hand-written entry in
`src/kernel/evaluate/entries.zig` whose parameter list is the flattening of
the declaration (input columns, output columns, the count, the card's
fields). Zig cannot generate a parameter list, so each is written out and
does nothing but call `runElement`; `exec.Launch` checks it against the
declaration at compile time, and `tests/devices.zig` instantiates the launch
of every kernel (and compares it with the host bit for bit wherever a CUDA
device opens: none here). The kernel root exports all ten entries plus
`gather` and `reduce` in a GPU compilation; they are in the emitted PTX.

**Around the kernel** (`src/device/assembly/root.zig`, the `assembly` module):
`evaluate` gathers each unknown column from the unknown plane through the
layout's entry tape (a ground terminal reads a zero entry, so no element
tests for ground), runs the kernel through `exec.map` at the chosen width
across the pool, and opens one `evaluate` region per batch (items:
instances times lanes). `assemble` pulls one destination plane out of the
staging cells through a `staging.PullMap`: each slot sums its own terms in
a fixed order, a charge site's minus stamp entering as a negated term, and
opens one `assemble` region (items: slots times lanes). No scatter and no atomics, so
the bytes do not depend on the worker count, the width or the backend
(`tests/assembly.zig`).

## 5. Batches, instance classes and the circuit

A circuit (`core.circuit`) stores one batch per card: a tag, counts, the
card as `f64`s, one column per terminal and one per instance field, and,
from `finish`, each instance's class and representative. It knows no device
model; `device.card` and `Card(kind).instance` are the typed doors, so a
caller writes

```zig
const m1 = try device.card(&builder, .sql, .{ .vth = 0.5, .lambda = 0.05, .gamma = 2.0 / 3.0 }, 1);
m1.instance(&builder, .{ d, g, ground }, .{ .k = 2e-3 });
```

and each of the shared example's nine elements is one or two such lines
(`tests/shared_example.zig`).
A batch stamps the step-size plane when the model declares both Jacobians
constant (RT, LRS) and the iteration plane otherwise; only iteration-plane
batches make an unknown device-touched.

**Instance classes.** Instances of a batch whose `class_inputs` fields are
bit-equal share a class, numbered in order of first appearance, and a
representative (the lowest instance of the class). The data exists for P2:
assembly will read a shared evaluation through the representative. Nothing
evaluates once per class yet; the key the registered P2 needs also holds
the unknowns read and, for a stateful device, its state (brief 2.5 item 6).

**Per-lane instances.** The kernel reads instance fields as columns with
lanes, so a sweep or a Monte Carlo sample writes its own parameter values
into the stage's field plane before it evaluates. Every point of a batch
shares only the card.

## 6. State, time, events and digital blocks

The protocol, as the solver wants it (brief 4.4 and 4.7):

- **Evaluation is pure** with respect to the committed state and the
  iteration index. A stateful device's entry points take the committed
  state as `state: contract.Lanes(State, S.V)`, one column per field, as
  their last parameter. Its read set is the whole `State` (a superset).
- **`accept` computes, it does not commit.** At an accepted point the host
  calls `accept` and writes its result to a working plane. **Commit** is
  the host copying the working plane over the committed one, and it runs
  only on an accepted step; a stage point or a rejected step never commits,
  which is what stops TR-BDF2 from running mixed-signal circuits in ESpice.
  **Snapshot** and **restore** are array copies of the committed plane.
- **Events.** A time the device knows in advance is a `breakpoint`: the step
  is clipped to land on it, with no rejection. An event it does not know in
  advance is a `crossing` function: the transient locates its root on
  the step's dense output and checks it with one evaluation at the
  interpolated, uncommitted state. The default when that check fails
  is to reject and land on the event by clipping the step (brief 6.12).

**Digital blocks use the same contract.** Their discrete state is `State`
(integers and bit fields as exact `f64` values, up to 53 bits a field);
their event engine runs inside `accept`, kept alive between steps by the
host's state planes; their scheduled events are `breakpoint`s; a threshold
crossing on an input is a `crossing`; their digital-to-analog bridge is
ordinary `eval` rows (a level through a conductance), stamped inside Newton
like any other; `min_response_delay` bounds how far ahead the host may
schedule without them (S2). There is no second simulator.

**Status: built.** `Evaluate(D, mode)` of a device that declares `State`
reads one input column per field from the committed plane of
`events.state.Planes`, which the assembly stage owns (`Stage.state`,
started at each model's defaults); `kernel.accept.Accept(D)` runs a
device's `accept`, a production model's library runs VerA's state update
through its `accept` entry (section 9), and `assembly.accept` writes the
result to the pending plane; commit, discard, snapshot and restore are the
planes' array copies (`tests/models.zig`). Of the hand-written models,
`toggle` and `nand` (`src/device/models/`) hold state; the production
models carry VerA's remembered fields (section 9).

**The digital primitives, built (DECISIONS P9).** `toggle` (a toggle
flip-flop: clock in, output) and `nand` (two inputs, output) hold their
bits as `State` and compute them in `accept` from their input pins against
the card's `threshold`; their output is `models/bridge.zig`'s level through
the card's `conductance` into its `capacitance`, ordinary `eval` and `q`
rows, so the output's edge is that RC. Chained, toggles make a ripple
counter and a divider (`circuits.digital.ripple`, `tests/digital.zig`). The
contract did not change; three parts of the paragraph above are not used
yet. `accept` receives no time, so neither model has a delay of its own or
a `breakpoint`, and no clock primitive exists (request 40). The transient
does not call `crossing`: a block's input thresholds reach the locate path
as watched node crossings the caller names (request 41). Nothing calls
`min_response_delay`. A periodic analysis holds committed state at its
value, so `pss` refuses a circuit holding either (known gap
`periodic_digital_state`).

## 7. Requests to VerA

Each row is one difference between this contract and VerA 0.23.0's, written
as the change VerA would make, with the reason and Casey Muratori's five
criteria: **granularity** (can the caller do A without B), **redundancy**
(is there a direct route as well as the primitive ones), **coupling** (does
A secretly require B), **retention** (does the API hold state the caller
must keep in sync), **flow control** (who calls whom). A criterion not named
is unchanged.

| # | Request | Reason | Criteria |
|---|---|---|---|
| V1 | **No `SimState` argument.** `eval`, `q`, `evalQ` read no `t`, `dt`, `kind` or `iteration`; time-dependent behaviour reaches the host through `breakpoint`, `crossing` and `State`, and iteration-dependent limiting through `limit` | Purity with respect to the iteration index is what lets a stage point evaluate without side effects and two equal instances share an evaluation. VerA's own `sim_reads` shows BSIM4, PSP103 and the diode read none of it; MOS1 and MOS2 read `iteration` | Coupling: removes a hidden input every call reads. Flow control: the host passes data, never phase |
| V2 | **Instance fields as per-point values** (`contract.Lanes(Instance, S.V)` by value, one column per field), so `batch_inst` is the default and not a declaration | A sweep or Monte Carlo lane varies instance parameters; a SIMD or GPU batch reads columns, not a pointer to one struct | Granularity: the caller supplies only the fields. Coupling: no `*const Instance` layout to share |
| V3 | **`Model`, `Instance`, `State` of `f64` fields only**, no host fields ending in `__`, no `given__` bitset | A card is a kernel parameter list and an instance a set of columns; an integer or a bitset needs a second column type. The temperature is a `Model` field the device declares, as in VerA ABI 6 | Coupling: no host-written fields inside the device's struct |
| V4 | **`jac_pattern` exact, checked against the arithmetic**: a row's value type must carry exactly its declared set (`.to(mask)` widens on purpose) | An over-approximated pattern stamps structural zeros every iteration and hides a model change that adds a dependency. The compiler already knows the set | Redundancy: one source of truth (the arithmetic), the pattern its checked copy |
| V5 | **A residual-only entry**, `residual(F, ...)`, optional and bit-identical to the full evaluation's values; absent, the host derives it from `evalQ` in the family that carries only `ddx_reads` | P3, the defect audit (B5), the event check and a residual test need values only; round 4 measured values-only at 0.56 to 0.72 of a dual `evalQ`. The derived form is exact by construction; the declaration lets a generated device ship a sliced values-only body (ESpice 12, M7 "sliced out-of-line cores") | Granularity: A (values) without B (Jacobian). Redundancy: a diagonal route, held to the same bits by test |
| V6 | **`ddx` as a per-point family primitive** (`ddxAt` on a family that carries the `ddx_reads` lanes in every instantiation, the values-only one included), so a device with `ddx` keeps `batch_ok` | `bsim4va` and `psp103` lose `batch_ok` to `ddx` alone (round 4); 31 of ESpice's 88 models use it | Coupling: a model feature no longer disables batching |
| V7 | **`site_classes`**: per charge site `capacitive`, `inductive` or `gate` | The mask that separates gate-charge stamps from channel stamps (Y4, the torn-Krylov one-way blocks, G2) | Granularity: the host can stamp or cut one class |
| V8 | **`class_inputs`**: the instance fields that determine an evaluation (ESpice's `field_use` read bits `res`, `jac`) | P2's key; a whole-`Instance` key fails in transient on BSIM4 (65 to 86% of equal-voltage pairs differ in bytes) | Retention: the host keys on data it already holds |
| V9 | **`q_unlatched`**: the charges before the path latches, plus their constant | P2 on BSIM4 must re-read per-instance charges at 0.54 to 0.57 of a dual `evalQ` until this exists (brief 2.5 item 6) | Granularity: charge without the latch |
| V10 | **State as plain columns and a pure `accept`**, in place of `updateState` writing `&state`, `stateCtl(.commit/.revert/.query)` and `acceptQ` | Commit, snapshot and restore become array copies the host schedules; a stage point cannot commit by accident; no revert depth limit ("exact when at most one `updateState` ran") | Retention: the device holds nothing between calls. Granularity: compute and commit are separate. Flow control: the host decides when |
| V11 | **One `breakpoint(F, t, ...)` per lane, `+inf` for none**, in place of `nextBreakpoint(&model, t) ?f64` and `pendingBreakpoint(&inst, t) ?f64` | One call per batch at SIMD width; an optional does not vectorize | Redundancy: one route instead of two. Granularity: per instance, per lane |
| V12 | **`crossing` functions** evaluable at an interpolated, uncommitted state, in place of `request_reject_at` and `stateCtl(.query)` | B5 locates an event as a root on the step's dense output and checks it with one evaluation; a reject request after the fact costs a step (rejections per waking crossing fell from 7.00 to 1.00 with two VerA patches, ESpice `TODO.md` Part B) | Flow control: the device returns values; the host decides to reject or land |
| V13 | **`min_response_delay`** and an output-waveform descriptor for a digital block | S2 digital lookahead (engine runs per event from 3.0 to 5.3 to 1). The descriptor is room (section 8) | Granularity: the host schedules without running the engine |
| V14 | **The region signature returned by the batched call**, not a separate `region` call | A separate call costs 0.82 to 0.94 of a values-only `evalQ` (round 4); sorting a batch by region cuts the lead protocol from 2.7 to 3.7 runs per batch to 1.00 to 1.10 | Redundancy: the direct route. Here `region` is a hook and `batch_lead` is refused |
| V15 | **Full-word names**: `Unknown` for `U`, `terminal_count` for `num_ports`, `noise_generators` and `noise` for `noise_gens` and `noisePsd` | The house rule (names are full words) | none |
| V17 | **A device complete without the host's collapse**: a branch flow whose 0 V arm a card drops gets a row of its own (`x = 0`, or a `jac_const` diagonal), and the collapse map is data the host reads (a merge table per card) rather than a function that runs `setup` | Without collapse, VerA leaves such a flow's row and column empty, a singular matrix; the mapping applies `collapse` through the batch's merges (DECISIONS M8), which needs one library call per card | Coupling: the device is complete on its own. Granularity: the host may collapse or not |
| V18 | **Noise as a function of frequency**: flicker generators are carried, a `kind` and an exponent each (DECISIONS NO2). Still open: tables, and correlation as data | A tabled generator is left out and named (NO1), a correlated one reads NaN (M10) | Granularity: the host can price one generator at one frequency |
| V19 | **`$mfactor` applied by the device**, or declared as the host's in the contract | VerA leaves the scaling of every row, charge and noise density to its host (LRM 6.3.6); the mapping does it (M9) | Coupling: no host-written factor the device ignores |
| V16 | **No `vera_version`, `setup`, `derive`, `Setup` in a hand-written device** | The five models compute everything from the card by value; a generated device reaches this contract through an adapter that runs VerA's card-time hooks once per card on the host and passes the result as the kernel's parameters (not built) | Coupling: the kernel never sees a setup cache |
| V21 | **A cold-start `seed` with its mask, on every device** (`seed_writes`, the unknowns `seed` sets; an empty one where nothing is seeded) | Newton's junction start (ngspice's `MODEINITJCT`): plain Newton from all zeros meets a MOS with no conductance and a junction with no current, and gave up after 2 to 3 iterations on the comparison's chains where ngspice converges in 26 to 30 (research/vs-ngspice finding 3). The mask makes the seeded set a declaration, not a run-time null per unknown | Granularity: the host can seed without limiting. Coupling: no optional per unknown the host must test |
| V22 | **A DC pattern per card** (`contract.dcPattern`: per row, the unknowns its current depends on at DC under a given card) | P4 builds its DC graph from the system's pattern, where a MOS gate row is structurally present, and so evaluated every device twice at two probe points to find the zeros (decision RM5; 2 evaluations an instance) | Redundancy: the direct route to what the probes inferred. Retention: none, a function of the card |
| V23 | **A model names its values of its own**: `id`, `gm`, `gds`, `gmbs`, `vth`, `vdsat` of a transistor, under ngspice's names, each a module variable with a `units` attribute (LRM 3.2.1), which VerA hands out as `op_vars` and `opVars`. A slope is `ddx` of the very current handed out as `id`, and what only these values need stands behind `` `ifdef INSIDE ``, for every evaluation of a file carries each slope the file reads. Asked of the models: BSIM4 has the six, `cgg`, `cgso` and `cgdo`; BSIM3 and MOS 1, 2, 3, 6 and 9 have none yet, the diode lacks `id` | A designer sizes a transistor by its `gm / id`, and process kits' test benches print them. Only the model can say them: the stamps mix the channel with junctions and gate currents | Granularity: asked per instance at a solved point, after a run; no evaluation carries them |
| V20 | **One divide per `div` in the derivative lanes**: the reference family forms a quotient's derivative lanes with the one reciprocal of the denominator it already has, not a divide per lane | Research item 10 (research/bottlenecks/REPORT.md section 2; round 4 M3): a BSIM4 dual `evalQ` runs 247 `divsd`, 8 `divpd` and 32 `sqrtsd` (callgrind), about 1,000 cycles on the divider, at most the divide share (16 to 19%) of evaluation. Rounding class on the Jacobian only; the values keep their bits. V6 (`ddx` per point, research item 8) is the other evaluation request the research ranks | Redundancy: one reciprocal serves every lane of a quotient |

What stays as VerA has it: forward-mode lanes typed by dependency set
(`Of(mask)`), `q` per charge site with `q_stamps`, `constant`, `ddx_reads`,
`limit_reads` and `limit_writes`, noise generators with a row and a return
row, and refusing unknown public declarations.

ESpice's own requests (`development:docs/perf_research/12-math-and-contract.md`,
M7) map as follows: `field_use` read bits are V8 and `q_unlatched` V9;
`sim_reads` all false is V1; a values-only evaluation is V5, one
instantiation per model; tight `limit_reads` matters only once a host takes
a tolerance scale from it, which this one does not; `divC` (a reciprocal of
a setup constant) is a family primitive to add with the first model that
divides by a card value (`scale` covers multiplying by one today); `ddx`
per point is V6.

## 8. Room left, not built

Named so a later builder adds them as optional declarations without
reshaping the contract (brief 4.4):

- a Jacobian-vector kernel (`J v` without forming `J`), for matrix-free solvers (R9);
- parameter derivatives `df/dp` and `dq/dp`, for sensitivities and B4's linear surrogate: a family that carries lanes for card or instance fields;
- noise as an incidence plus `S(x)`, for A6 and PNOISE;
- a load-line `limit` hook for junctions;
- `dq_since_commit` in `f64` (B8);
- `eval_delta` against an `f64` anchor (A3, H1 only);
- the output-waveform descriptor of a digital block (V13);


## 9. VerA-generated devices: the temporary mapping

A device `vera --emit-zig` generated reaches this contract through a
mapping in two halves (docs/DECISIONS.md ML1 and ML2). The VerA-facing
half is the model library's sources, `src/vera/`: it translates VerA's
tables into a layout record (the rows, sites, patterns and staging order
of section 4, the charge stamps, the generators, the instance and state
fields with their defaults) and runs VerA's entry points per element over
one chunk of a batch, writing the outputs of `linearize` and `residual` in
the staging order of section 4, `accept` as section 6 defines it and
`limit` as section 2 does; it is compiled once per model, ReleaseFast, into
the model library, or inline in a release build. The core's half,
`src/device/vera_map.zig`, is the one file of the core that touches the
mapping and holds no VerA type: it declares the library's entries from the
ABI's one description (`src/vera/abi.zig`), checks the layout record at
start, and prepares cards; the device stage reads the record and calls the
entries once per chunk. So a production model meets this contract's
meanings (the two modes and their bits, the staging order, the state
protocol, limiting, noise) without being a comptime namespace in the
core. The mapping exists until VerA's devices conform to this interface;
each part names the request of section 7 that removes it:

| Part | How it maps | Removed by |
|---|---|---|
| The card | parameters by name (any case; VerA's trailing `Z` of a keyword undone) into VerA's `Model`, then `derive`, `checkShape`, `checkCard`, `checkRange`, `setup` in the model's library; `Model` is the prepared card as `f64` words (DECISIONS M4) | V3, V16 |
| Instances | `mfactor` is the instance field; geometry is on VerA's card, so one batch per geometry | V2 |
| Internal unknowns | VerA's `U`; the card's `collapse` is the batch's merges and its `collapse_ground` the batch's `grounded`, applied by the circuit (M8, M16) | V17 |
| `SimState` | VerA's DC operating point, `SimState{}` (M6) | V1 |
| Families and `ddx` | a card one of the build's shapes admits: that shape's straight-line kernel, `width` elements at a time, a chunk's last vector filled with copies of its last element, every element's bits its width-1 bits (DECISIONS VK1, VK2); any other card: one point per element in VerA's reference family with `collapse_applied`, whatever the width | V6 (answered in the VerA pinned: DECISIONS VK9) |
| The cold start and the DC pattern | the library's `seed` entry over VerA's `seed` and `seed_writes`; its `dc_pattern` entry over VerA's `contract.dcPattern` of the collapsed device | V21, V22 (answered in the VerA pinned: DECISIONS VK9) |
| The Jacobian | VerA's lanes plus its `jac_const` partials | V4 |
| Limiting | VerA's `limit` per point; `converged` false is a limited lane | V1 |
| State | VerA's remembered `Instance` fields and its `State` as columns; `accept` is `updateState` then `stateCtl(.commit)` (M5) | V10 |
| Noise | thermal, shot and flicker generators, `coeff^2 * power * mfactor` and an exponent (M10, NO2) | V18 |
| `$mfactor` | every row, charge and density times `mfactor` (M9); of the values inside, those in A, S, C, F and W | V19 |
| Values inside | `abi.Inside`, the names and one entry over VerA's `opVars` with every lane: an object of its own a model, generated from its source with `INSIDE` defined, which copies the card's parameters and sets itself up. The core asks for one instance at the points of a result (`device.insideOf`, `device.inside`), a kernel's through its model, from the state a circuit starts with. No analysis calls it, and the entries a run calls are compiled without it (docs/DECISIONS.md NL14) | V23 |

Not mappable through this contract, and so left out (requests to VerA in
docs/REQUESTS.md): a model's transient charges that read `iteration` or
`$abstime` (MOS1's Meyer charges; V1), table noise (V18),
`stateCtl(.query)` and `request_reject_at` (V12), breakpoints (V11),
`setupInstance` and `mutable_eval` (a compile error names them), a
remembered field that is an array or an integer wider than 53 bits (a
compile error names its type; V3), and more than 64 unknowns or charge
sites (a core device's mask). Of the 86
models ESpice builds, all generate on Zig 0.17.1 and 50 map; 17 declare
`setupInstance` (BSIM-CMG, BSIM-SOI, HiSIM, the lossy lines), 18 remember
an array or a 64-bit integer (the delays, Laplace and pole sources,
switches, S-parameter and W-element lines) and `asmhemt` has more than 64
charge sites: docs/BENCH.md section 11.
