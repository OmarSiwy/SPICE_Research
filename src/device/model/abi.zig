//! The C ABI between the production model library and the core: per model,
//! one layout record (what the model declares, as plain data) and one entry
//! point per family of work (the card, an instance value, the collapse, the
//! evaluation modes, limiting, the cold start, the state update and noise);
//! and per straight-line kernel of a model the same evaluation entries over
//! the unknowns its card shape leaves free. Every entry
//! that evaluates takes one chunk of a batch, a range of elements over the
//! batch's SoA columns, so the core crosses the boundary once per chunk and
//! never per element. `Cards`, `Inside`, `Admission` and `Evaluations` describe it: the model
//! compiler exports each of their fields under `symbol` (docs/MODEL_COMPILER.md), the core
//! declares each as an external of the same name, so what one side lacks does not link. No
//! core type appears here.
//! Cites: docs/DECISIONS.md ML1 to ML4; docs/DEVICE_INTERFACE.md sections 4
//! (the staging order of the outputs) and 9 (the mapping).
//!
//! Contents:
//! - `pub const version: u32`: the ABI's version, part of every symbol.
//! - `pub const Status = enum(u8)`: what a card or instance entry answers.
//! - `pub const Flags = packed struct(u32)`: what an entry that evaluates met.
//! - `pub const Plane = enum(u8)`, `pub const Output = extern struct`: one staged output.
//! - `pub const QStamp = extern struct`: a charge site entering a row.
//! - `pub const Generator = extern struct`: a noise source's rows.
//! - `pub const NoiseKind = enum(u8)`: how its density goes with frequency.
//! - `pub const Omitted = extern struct`: a noise source no entry gives.
//! - `pub const Memory = enum(u8)`: who reads what a model keeps from point to point.
//! - `pub const Analysis = enum(u8)`: what the field `$analysis` says.
//! - `pub const Watch = extern struct`, `pub const Delay = extern struct`: what a model waits for, and a delay line of it.
//! - `pub const no_row: u8`: a generator with no return row.
//! - `pub const no_state: u32`: no number of a state.
//! - `pub const Coupling = extern struct`: which entries the reference unknown has.
//! - `pub const Layout = extern struct`: what one model declares.
//! - `pub const Chunk = extern struct`: one range of one batch's columns.
//! - `pub const Window = extern struct`, `pub const window_group`, `pub const no_seed`: what a kernel reads of a window of steps on a card.
//! - `pub fn Global(comptime T: type) type`: a column as a kernel names it.
//! - `pub const Cards = struct`: the entries that make a model's cards and instances.
//! - `pub const Names = extern struct`, `pub const Inside = struct`: the values a model names of itself, and the entry that gives them.
//! - `pub const Admission = struct`: the entries that say which cards a kernel serves.
//! - `pub const Evaluations = struct`: the entries that evaluate a model, or a kernel of it.
//! - `pub fn symbol(comptime prefix: []const u8, comptime model: []const u8, comptime entry: []const u8) [:0]const u8`
//! - `pub fn externs(comptime Entries: type, comptime prefix: []const u8, comptime model: []const u8) Entries`: one of the four, declared external.

const std = @import("std");

/// The ABI's version. It is part of every symbol, so a core and a library
/// built from different versions of this file do not link, and every
/// layout records it, so a library that links is checked at start.
pub const version: u32 = 15;

/// What a card or instance entry answers.
pub const Status = enum(u8) {
    ok,
    /// A name the model declares no parameter for.
    unknown_parameter,
    /// A fraction, or a value out of its field's range, for an integer parameter.
    not_an_integer,
    /// A parameter outside its declared range, or a card the model itself stops at (`$fatal`, `$error`).
    out_of_range = 4,
    /// A parameter that is no real number, asked for as one.
    not_real,
    /// A parameter that sizes the model or picks one of its arms, which the
    /// library was generated for another value of.
    structure,
};

/// What an entry that evaluates met in any of its elements. Nobody reads it while a run goes on, for an output that is no number ends a
/// solve by itself: `assembly.stopped` asks once more where a point failed. VerA's library raises `fatal` alone, of a model's own `linearize`.
pub const Flags = packed struct(u32) {
    /// Nothing: an output that is no number is found by the solve that reads it, and to look for one here cost a kernel up to a fifth of its time.
    _nothing: u1 = 0,
    /// `$fatal`, or an evaluation that could not be completed: its outputs are NaN.
    fatal: bool = false,
    /// A point was limited, or the model says that this iterate is no solution (`$discontinuity(-1)`, `Layout.rejects`).
    limited: bool = false,
    /// `$finish` or `$stop`.
    finish: bool = false,
    _: u28 = 0,
};

/// The plane one output belongs to: `f` the current leaving a row, `g`
/// its partial by a column, `q` a site's charge, `c` its partial.
pub const Plane = enum(u8) { f, g, q, c };

/// One output of an evaluation, in staging order: `row` is a row of the
/// device for `f` and `g` and a charge site for `q` and `c`; `column` is the
/// unknown differentiated by, zero for `f` and `q`.
pub const Output = extern struct { plane: Plane, row: u8, column: u8 };

/// Charge site `site` enters row `row`, negated when `minus`.
pub const QStamp = extern struct { site: u8, row: u8, minus: bool };

/// A noise source injected into `row` and drawn from `return_row`
/// (`no_row` for none), named `name`. One source may stand in several rows, each
/// with a factor of its own (LRM 4.6.4.6): `first` is the position of the first of
/// them, its own for a row alone. The densities of such rows have their factors' signs,
/// for they add as amplitudes; a row alone has a density as it is, never negative.
pub const Generator = extern struct { name: [*:0]const u8, row: u8, return_row: u8, kind: NoiseKind = .white, first: u8 };

/// How a generator's density goes with frequency: not at all, as one over
/// the frequency to its exponent, or through the knots of a table, in straight lines
/// or in those between the logarithms, whose factor alone `noise` gives.
pub const NoiseKind = enum(u8) { white, flicker, table, table_log };

/// A noise source the model has and no entry gives: a table over frequency whose
/// file cannot be read, or whose numbers are not the card's alone. Named so that a run can say what it
/// leaves out.
pub const Omitted = extern struct { name: [*:0]const u8 };

/// The return row of a generator drawn from no row.
pub const no_row: u8 = std.math.maxInt(u8);

/// No number of a state.
pub const no_state: u32 = std.math.maxInt(u32);

/// Who reads what a model keeps from one accepted point to the next.
pub const Memory = enum(u8) {
    /// It keeps nothing.
    none,
    /// No output of `linearize`.
    aside,
    /// Charges and their partials alone: a charge that only the path gives.
    charge,
    /// A current or a conductance, as the position of a switch is read, or the compiler cannot tell.
    position,
};

/// What the instance field `$analysis` of a model that asks says, for the operating point of an analysis as for the analysis itself;
/// with `$static` the answers of `analysis()` in LRM table 4-22. 3 before anybody writes it.
pub const Analysis = enum(u8) { nodeset = 2, dc, tran, ac, noise };

/// A column of the entry `watch`: what it is (`VAMS_CORE_LEVEL` and the others of VerA's `vams_core.h`) and the event it is of, 255 for none.
pub const Watch = extern struct { kind: u8, site: u8 };

/// A delay line: its unknown, the numbers of the two fields that the simulator writes, and the columns of `watch` that say its input and its delay.
pub const Delay = extern struct { unknown: u8, delayed: u8, ahead: u8, input: u8, delay: u8 };

/// The entries of the reference unknown in one plane, one bit an unknown:
/// the columns of its own row, and the rows of its own column.
pub const Coupling = extern struct { columns: u64 = 0, rows: u64 = 0 };

/// What one model declares, as plain data: the counts the core sizes its
/// tables from and the lists it stamps and starts state from. The pointers
/// are the library's constants and live as long as the program. A record
/// whose `version`, `layout_bytes` or `chunk_bytes` differs from the core's
/// is a mislinked library, refused before the first card.
pub const Layout = extern struct {
    version: u32 = version,
    layout_bytes: u32 = @sizeOf(Layout),
    chunk_bytes: u32 = @sizeOf(Chunk),
    /// The model's name, as its symbols spell it.
    name: [*:0]const u8,
    /// Terminals first, then internal unknowns. At most 64.
    unknown_count: u8,
    terminal_count: u8,
    /// Rows the evaluation writes: the first `row_count` outputs are their `f`.
    row_count: u8,
    site_count: u8,
    /// Instance fields: one column each, defaults in `field_defaults`.
    field_count: u8,
    generator_count: u8,
    /// The model's noise sources `noise` does not give (`omitted`).
    omitted_count: u8 = 0,
    /// Whether `limit` moves a point; when false the core never calls it.
    limits: bool,
    /// Whether one instance of `mfactor` m is m devices side by side, its inner unknowns too. False where the model reads `$mfactor`, if only for what it prints.
    copies: bool = false,
    /// Whether no partial depends on the unknowns and nothing is remembered: every
    /// output is then its value at zero plus the partials times the unknowns, and is
    /// staged once a step size.
    constant: bool = false,
    /// The unknown whose current, charge and partials no output holds:
    /// they are minus the sum of the others' over `floating`, whose
    /// potentials enter the evaluation only as differences from its own.
    /// `no_row` when every output is staged.
    reference: u8 = no_row,
    /// The unknown that most of the source's `ddt` contributions name as their second node, before any merge: the inner source of a MOS model, whose charge
    /// is minus the others' sum. ngspice tests the others alone (`b4trunc.c`). `no_row` where none is named or two are as often. A kernel's by its own numbers.
    return_row: u8 = no_row,
    /// The unknowns that float with `reference`, itself included: one bit each.
    floating: u64 = 0,
    /// Which of the reference's entries the model has, of `G` and of `C`. Where it has none those sums are zero
    /// by its structure, and nothing is to be stored for them.
    conductive: Coupling = .{},
    capacitive: Coupling = .{},
    /// The internal unknowns that are a branch's current, one bit each; every other unknown is a node's potential.
    flows: u64,
    /// The unknowns a cold start sets (`seed`), a subset of those `limit`
    /// may move; zero for a model that sets none.
    seeds: u64,
    /// `f64` words of a prepared card; for a kernel, those its table adds
    /// after the model's.
    word_count: u32,
    /// Committed state fields: one column each, defaults in `state_defaults`.
    state_count: u32,
    /// Where charges are their nodes' sums, as a kernel's are: the state fields the model keeps the charges in that
    /// ngspice bounds a step by, the gate's three of the old MOS levels. `no_row` where there are none.
    bounding_states: [3]u8 = @splat(no_row),
    /// Who reads the state.
    remembers: Memory = .none,
    /// Outputs of `linearize`, in staging order: `f` per row, `g` per row
    /// and column, `q` per site, `c` per site and column.
    linearize_count: u32,
    q_stamp_count: u32,
    /// The words of a card after `Cards.prepare`: `word_count`, one that is the core's, and those it fills. Zero for a model that prepares nothing.
    prepared_words: u32 = 0,
    outputs: [*]const Output,
    q_stamps: [*]const QStamp,
    generators: [*]const Generator,
    omitted: [*]const Omitted = &.{},
    field_defaults: [*]const f64,
    /// The instance fields' names, for a caller that labels them.
    field_names: [*]const [*:0]const u8,
    state_defaults: [*]const f64,
    /// The unknowns' names: a net's, `flow(a,b)` of a branch's current, `ddt0` of a derivative that is no charge of a node. Null for a hand-written model.
    unknown_names: ?[*]const [*:0]const u8 = null,
    /// Per column of `watch`, what it is; `watch_count` of them.
    watches: [*]const Watch = &.{},
    delays: [*]const Delay = &.{},
    /// The state that is 1 after an `accept` in which something happened, else 0. `no_state` in a model without events.
    jumped: u32 = no_state,
    watch_count: u8 = 0,
    delay_count: u8 = 0,
    /// Whether nothing here says what it does by frequency, for it samples (`zi_*`): a small signal and a period with it are refused.
    no_small_signal: bool = false,
    /// Whether an evaluation can return `Flags.limited`: the iterate is then no solution, though Newton's steps are small. The word is one for the chunk.
    rejects: bool = false,
};

/// Elements `first` up to `end` of one batch's columns: element `e` of a
/// column is one instance at one lane. `inputs` and `outputs` hold one
/// column each, in the order the entry documents; `card` is the batch's
/// prepared card. An output column may be the very same column as an input
/// (limiting writes the previous point over itself): each element reads
/// all its inputs before it writes. A kernel computes `width` elements at
/// once (1, 2, 4 or 8), with the same bits for each at every width; a
/// model's own entries compute four at a time, with the bits of one alone. With `iterate`, one column
/// per unknown, an evaluation at a limited point carries its currents
/// back there along its conductances: `f + g (iterate - x)`.
pub const Chunk = extern struct {
    inputs: [*]const [*]const f64,
    outputs: [*]const [*]f64,
    card: [*]const f64,
    first: usize,
    end: usize,
    width: u32 = 1,
    iterate: ?[*]const [*]const f64 = null,
    /// Per output of the entry, the column of `outputs` it is added into,
    /// which holds the outputs of unknowns the card merges in one; the
    /// first output of a column stores it, so columns number their outputs'
    /// first ones in order. Null when each output is a column of its own.
    places: ?[*]const u16 = null,
    /// For a kernel, at a `width` of 4 and for at most so many elements: its constants once a lane, those of element
    /// `first + k`'s card at lane `k`, which `linearize`, `linearize_static`, `accept` and a kernel's own `limit` read in
    /// place of the table behind `card`. Null when all elements have `card`.
    mixed: ?[*]const @Vector(4, f64) = null,
};

/// Every transistor of one kernel at the steps of a window, `lanes` of them
/// side by side: what the one entry limits, evaluates and carries to the
/// iterate in a launch, whatever their cards. Instance `i`'s value `v` lies at row `v * instances + i` of the kernel's rows of a plane.
pub const Window = extern struct {
    /// Unknowns by row, `slots` planes of a row side by side; step `lane` stands in plane `slot[lane]`.
    x: Global(f64),
    /// The points last evaluated, by `first_point`'s rows and planes as `x`: where the limiter starts from,
    /// but for a step whose `seed` names a plane of `x`.
    last: Global(f64),
    slot: Global(u32),
    seed: Global(u32),
    /// Raised to 1 for a step with a transistor evaluated elsewhere than at its iterate.
    limited: Global(u32),
    /// At the iterate, `lanes` side by side: by `first_cell`'s rows the currents, then the charges; by `first_partial`'s the
    /// conductances, then the capacitances, in the kernel's order each.
    cells: Global(f64),
    partials: Global(f32),
    /// The row of `x` of each terminal, by `first_point`'s rows; the multiplier of each instance; the kernel's table of its card.
    rows: Global(u32),
    multiplier: Global(f64),
    card: Global(u32),
    tables: Global(f64),
    first_point: u32,
    first_cell: u32,
    first_partial: u32,
    instances: u32,
    lanes: u32,
    /// The steps in the window now.
    live: u32,
    slots: u32,
};

/// Threads in a group of a transistor's launch: its registers leave a card's processor room for two such groups.
pub const window_group: u32 = 128;

/// No plane: the point before is the one last evaluated.
pub const no_seed: u32 = std.math.maxInt(u32);

/// The entries that make a model's cards and instances.
pub const Cards = struct {
    /// Writes VerA's defaults into a card of `word_count` words.
    initialize: *const fn (card: [*]f64) callconv(.c) void,
    /// Sets what the simulator says of itself, read by `finish`: `$temperature` in kelvin (300.15 when not given), and by the
    /// name `$simparam` asks for it, `gmin` in siemens (1e-12), `tnom` in degrees Celsius (27), `reltol` (1e-3).
    /// `unknown_parameter` says only that the model asks for no such value.
    set_simparam: *const fn (card: [*]f64, name: [*]const u8, name_len: usize, value: f64) callconv(.c) Status,
    /// Sets the parameter named `name` (any case) of a card.
    set: *const fn (card: [*]f64, name: [*]const u8, name_len: usize, value: f64) callconv(.c) Status,
    /// Derives, checks and sets up a card whose parameters are all set.
    /// Finishing a finished card again leaves every word as it is.
    finish: *const fn (card: [*]f64) callconv(.c) Status,
    /// What a finished card decides of the model's own evaluations, into the words from `word_count + 1` on: before
    /// `linearize`, `linearize_static`, `limit` and `accept` of the model, and again after every `finish`. A card that only a kernel
    /// evaluates needs neither the call nor the words, and has its table there.
    prepare: *const fn (card: [*]f64) callconv(.c) void,
    /// Reads the parameter named `name` (any case) of a finished card, as set
    /// or as derived: `not_real` for an integer one.
    value: *const fn (card: [*]const f64, name: [*]const u8, name_len: usize, into: *f64) callconv(.c) Status,
    /// Whether two finished cards of the model hold the same values, whichever
    /// of them were set and whichever derived.
    same: *const fn (a: [*]const f64, b: [*]const f64) callconv(.c) bool,
    /// Sets the instance field named `name` (any case) of `field_count` values.
    instance: *const fn (fields: [*]f64, name: [*]const u8, name_len: usize, value: f64) callconv(.c) Status,
    /// Per unknown of a prepared card, the unknown it merges into: itself for none. A bit per unknown the card holds at
    /// ground.
    collapse: *const fn (card: [*]const f64, roots: [*]u8) callconv(.c) u64,
};

/// The names of the values a model works out of itself at a point: a
/// current, a slope of it, a threshold.
pub const Names = extern struct { count: u32, list: [*]const [*:0]const u8 };

/// The entries of a model, never a kernel's, for a caller that asks what is
/// inside a device after a run. They are an object of their own in the
/// library, made of the model's source with `INSIDE` defined, so that no
/// entry a run calls carries the slopes they need.
pub const Inside = struct {
    names: *const Names,
    /// A `Chunk` with the inputs of `linearize`, over every unknown of the
    /// model, merged ones at their root's value; one output column per name.
    /// A current, a conductance, a charge or a capacitance is that of all
    /// `$mfactor` devices side by side, every other value one device's.
    /// Cost: the card's set-up once, then an evaluation an element.
    values: *const fn (chunk: *const Chunk) callconv(.c) void,
};

/// The entries a kernel has beside its evaluations.
pub const Admission = struct {
    /// Writes a prepared card the kernel was generated on, the model's words.
    example: *const fn (card: [*]f64) callconv(.c) Status,
    /// Fills the kernel's table of a prepared card, `word_count` words, and
    /// answers whether the kernel is this card's.
    admit: *const fn (card: [*]const f64, table: [*]f64) callconv(.c) bool,
    /// Transistor and step `element` of a window (`element / lanes`, `element % lanes`): the body of the
    /// card's entry, on the host.
    window: *const fn (args: *const Window, element: usize) callconv(.c) void,
};

/// The entries that evaluate a model, or a kernel of it. Those that
/// evaluate a point take a `Chunk` whose inputs are, in order: the
/// unknowns, the instance fields, the committed state (`limit`: the
/// unknowns at the iterate, at the previous point, then the fields;
/// `seed`: the fields). Their outputs: `linearize` the
/// layout's outputs; `linearize_static` at least the `f` and
/// `g` ones, which is all a caller may read of it; `limit` the point, one
/// column per unknown; `seed` the cold-start point, one column per
/// unknown, of which those in `seeds` are set; `accept` the state after
/// the point; `noise` one density per generator (a flicker one's at 1 Hz),
/// then one exponent per generator, zero for a white one.
pub const Evaluations = struct {
    layout: *const Layout,
    /// Per row, the unknowns its current depends on at DC with a prepared card.
    dc_pattern: *const fn (card: [*]const f64, rows: [*]u64) callconv(.c) void,
    linearize: *const fn (chunk: *const Chunk) callconv(.c) Flags,
    linearize_static: *const fn (chunk: *const Chunk) callconv(.c) Flags,
    seed: *const fn (chunk: *const Chunk) callconv(.c) Flags,
    limit: *const fn (chunk: *const Chunk) callconv(.c) Flags,
    accept: *const fn (chunk: *const Chunk) callconv(.c) Flags,
    noise: *const fn (chunk: *const Chunk) callconv(.c) Flags,
};

/// A column as a kernel names it: device memory in a GPU image.
pub fn Global(comptime T: type) type {
    return switch (@import("builtin").target.cpu.arch) {
        .nvptx64, .amdgcn => [*]addrspace(.global) T,
        else => [*]T,
    };
}

/// The symbol of entry `entry` of model `model`: `prefix`, `vera`, the
/// version, the model, two underscores and the entry, so that no two
/// models' symbols clash and a model name never runs into an entry name.
pub fn symbol(comptime prefix: []const u8, comptime model: []const u8, comptime entry: []const u8) [:0]const u8 {
    return std.fmt.comptimePrint("{s}vera_v{d}_{s}__{s}", .{ prefix, version, model, entry });
}

/// `Entries` (`Cards`, `Inside`, `Admission` or `Evaluations`) of `model`, each the
/// external `symbol(prefix, model, name)` of its field: resolved by the
/// linker against the library, or against the same compilation when the
/// model is compiled inline.
pub fn externs(comptime Entries: type, comptime prefix: []const u8, comptime model: []const u8) Entries {
    var entries: Entries = undefined;
    inline for (@typeInfo(Entries).@"struct".field_names) |name| {
        @field(entries, name) = @extern(@FieldType(Entries, name), .{ .name = symbol(prefix, model, name) });
    }
    return entries;
}

// What C makes of `runtime/vams_core.h` of VerA's version 15 and of `docs/model_abi.h`, on a 64-bit machine.
comptime {
    for ([_]struct { []const u8, usize }{
        .{ "name", 16 },            .{ "unknown_count", 24 },   .{ "limits", 31 },           .{ "copies", 32 },      .{ "constant", 33 },         .{ "reference", 34 },
        .{ "return_row", 35 },      .{ "floating", 40 },        .{ "conductive", 48 },       .{ "capacitive", 64 },  .{ "flows", 80 },            .{ "seeds", 88 },
        .{ "word_count", 96 },      .{ "state_count", 100 },    .{ "bounding_states", 104 }, .{ "remembers", 107 },  .{ "linearize_count", 108 }, .{ "q_stamp_count", 112 },
        .{ "prepared_words", 116 }, .{ "outputs", 120 },        .{ "q_stamps", 128 },        .{ "generators", 136 }, .{ "omitted", 144 },         .{ "field_defaults", 152 },
        .{ "field_names", 160 },    .{ "state_defaults", 168 }, .{ "unknown_names", 176 },   .{ "watches", 184 },    .{ "delays", 192 },          .{ "jumped", 200 },
        .{ "watch_count", 204 },    .{ "delay_count", 205 },    .{ "no_small_signal", 206 }, .{ "rejects", 207 },
    }) |field| std.debug.assert(@offsetOf(Layout, field[0]) == field[1]);
    std.debug.assert(@sizeOf(Layout) == 208 and @sizeOf(Chunk) == 72 and @sizeOf(Window) == 120);
    std.debug.assert(@sizeOf(Output) == 3 and @sizeOf(QStamp) == 3 and @sizeOf(Generator) == 16 and @sizeOf(Watch) == 2 and @sizeOf(Delay) == 5);
}
