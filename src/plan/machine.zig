//! The machine file: what a planner may know about one host and its cards.
//! In: the file's text, written once per machine by a calibration tool. Out:
//! a `Machine`, and the text of a `Machine`. The format is ZON, so a person
//! can read and diff it and the reader and writer are the standard library's.
//!
//! Two rules shape the schema. Every number carries the evidence it rests
//! on, and a number nobody measured is absent, never a default: an optional
//! field left out is `null`, a row list left out is empty, and the planner
//! refuses to price a path whose rows are missing. A card is priced only
//! against the host it is listed under.
//! Cites: build brief 4.9 ("Machine file") and 2.0 (the evidence labels);
//! ESpice `src/analysis/machine.zig` on `development` (the constants, the
//! model, LU and lane rows; docs/PROVENANCE.md); round-4 audit item 36.
//!
//! Contents:
//! - `pub const Evidence = enum(u8)`: what a number rests on.
//! - `pub const Sample = struct`: the runs a measured number is the median of.
//! - `pub const Calibration = struct`: when and by what a file was measured.
//! - `pub const TimeRow`, `ScalingRow`, `PairRow`, `FactorRow`, `LaneRow`, `WidthRow`, `SolveFormRow`: measured rows.
//! - `pub const KernelForm = enum(u8)`: the memory form of a batched factor kernel.
//! - `pub const HostModel`, `HostFactor`, `Host`: the host side.
//! - `pub const Coverage`, `CardModel`, `Card`: one card.
//! - `pub const Machine = struct`: one host and its cards.
//! - `pub const Flaw = enum(u8)`: why a machine cannot be planned on.
//! - `pub const ParseError`: why `parse` refused.
//! - `pub fn Known(comptime T: type) type`: a value with its evidence.
//! - `pub fn parse(gpa: Allocator, arena: Allocator, source: [:0]const u8, diagnostics: *std.zon.parse.Diagnostics) ParseError!Machine`
//! - `pub fn write(machine: Machine, writer: *std.Io.Writer) std.Io.Writer.Error!void`
//! - `pub fn flaw(machine: *const Machine) ?Flaw`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const Family = @import("features.zig").Family;
const SolveForm = @import("plan.zig").SolveForm;

/// What a number rests on, strongest first. The labels are the build
/// brief's own (section 2.0).
pub const Evidence = enum(u8) {
    /// Measured by this core's calibration on this machine.
    measured,
    /// Measured on the card with stand-in kernels, or kernels of this core outside it (research round 4, `research/campaign/card/kernel`).
    measured_on_card,
    /// Measured by ESpice on this machine.
    espice_measured,
    /// Predicted by ESpice's card model; its own error is up to 30% of a deck's wall time.
    espice_model,
    /// Taken from a publication or a vendor's documentation.
    published,
    /// Reasoned, not measured.
    argued,
};

/// How a measured number was taken: the timed runs it is the median of,
/// and how far they spread. A number with no sample was not taken by the
/// calibration tool (a published figure, a stand-in, ESpice's).
pub const Sample = struct {
    /// Timed runs, at least 1.
    repeats: u32,
    /// The slowest run less the fastest, over the median: 0 for one run.
    spread: f64,
};

/// When and by what a machine file was measured: the record every row with
/// a `Sample` shares, beside the host's and each card's name.
pub const Calibration = struct {
    /// The day the calibration ran, `YYYY-MM-DD` in UTC.
    date: []const u8,
    /// The program that measured it and the commit it was built from.
    tool: []const u8,
};

/// One measured time at one problem size. A list of these is sorted by
/// `size`, strictly ascending, and prices only sizes inside its range.
pub const TimeRow = struct {
    /// The size measured: instances of a model per evaluation pass.
    size: u64,
    /// Time of the whole batch at that size.
    microseconds: f64,
    evidence: Evidence,
    sample: ?Sample = null,
};

/// The measured gain of running one kernel on several host threads.
pub const ScalingRow = struct {
    threads: u32,
    /// Time on one thread over time on `threads` threads.
    gain: f64,
    evidence: Evidence,
    sample: ?Sample = null,
};

/// How a batched factor kernel lays out what it reads per multiply-subtract pair.
pub const KernelForm = enum(u8) {
    /// Value, row index and destination index per pair: 24 bytes. The form measured on cards.
    bytes_24,
    /// Values only, the indices folded into the schedule: 8 bytes. Never run on a card.
    bytes_8,
};

/// The price of one multiply-subtract pair of one lane in a saturated
/// batched refactor: bytes per pair over the card's stream rate.
pub const PairRow = struct {
    form: KernelForm,
    picoseconds: f64,
    evidence: Evidence,
    sample: ?Sample = null,
};

/// One sparse factor timed on both sides: the host and a card, on the same
/// matrix. Two rows of one thickness class price the rent-or-buy of a pivot
/// epoch between their sizes.
pub const FactorRow = struct {
    /// Unknowns of the measured matrix.
    unknowns: u32,
    /// Multiply-add pairs of one refactor of it.
    pairs: u64,
    /// Host refactor and both solves, on one thread.
    host_microseconds: f64,
    /// One card call: refactor and both solves, upload to download.
    card_microseconds: f64,
    /// What moving one pivot epoch to the card costs once: its table build.
    build_microseconds: f64,
    evidence: Evidence,
    sample: ?Sample = null,
};

/// One lane family timed whole on both sides at one batch size. A list of
/// these is sorted by family, then by `lanes` strictly ascending.
pub const LaneRow = struct {
    family: Family,
    /// Points in the measured batch.
    lanes: u32,
    /// The whole batch on the card path, its host part and the driver start included.
    card_seconds: f64,
    /// The whole batch on the host path, at the host's cores.
    host_seconds: f64,
    /// The part of `card_seconds` that runs on the host whatever the card, when it was timed apart.
    host_part_seconds: ?f64 = null,
    evidence: Evidence,
    sample: ?Sample = null,
};

/// One device model's evaluation pass on one core at one SIMD width.
pub const WidthRow = struct {
    width: exec.Width,
    /// Instances of the pass.
    size: u64,
    microseconds: f64,
    evidence: Evidence,
    sample: ?Sample = null,
};

/// One device model on the host.
pub const HostModel = struct {
    /// The model's kernel name: the key `Features.models` uses.
    kernel: []const u8,
    /// The SIMD width this kernel ran fastest at.
    width: ?Known(exec.Width) = null,
    /// The passes `width` is the fastest of, for a model evaluated in lanes: one row a width.
    widths: []const WidthRow = &.{},
    /// One evaluation pass on one core at `width`, by instance count.
    evaluate: []const TimeRow = &.{},
    /// Sorted by `threads`, strictly ascending.
    scaling: []const ScalingRow = &.{},
};

/// One solve form timed against replay on the host, one factor shared by
/// many right-hand sides, on one thickness class of factor.
pub const SolveFormRow = struct {
    form: SolveForm,
    /// Whether the timed factor was thick (`Features.thick`).
    thick: bool,
    /// Right-hand sides sharing one factor from which the form, its
    /// inversion included, beat replay.
    right_hand_sides_min: u32,
    /// Replay's time over the form's at that count, the inversion included.
    gain: f64,
    evidence: Evidence,
    sample: ?Sample = null,
};

/// The sparse factor on the host.
pub const HostFactor = struct {
    /// One multiply-add pair of one lane's refactor, on one thread at
    /// `width`: the second term of a factor's price (`factor_price.zig`). Where
    /// the next row is null it is the whole price, and a triangular solve's too.
    nanoseconds_per_pair: ?Known(f64) = null,
    /// One entry of L + U a refactor visits, its price's first term.
    nanoseconds_per_entry: ?Known(f64) = null,
    /// One entry of L + U in the two triangular solves of one right-hand side.
    nanoseconds_per_solve_entry: ?Known(f64) = null,
    /// One operation and one unknown of a factor made on a lane plan; null
    /// prices it by its entries and pairs.
    nanoseconds_per_lane_operation: ?Known(f64) = null,
    nanoseconds_per_lane_unknown: ?Known(f64) = null,
    width: ?Known(exec.Width) = null,
    /// Sorted by `threads`, strictly ascending.
    scaling: []const ScalingRow = &.{},
    /// The solve forms that beat replay on this host; one row per form and
    /// thickness at most, none for replay. A form with no row never did.
    solve_forms: []const SolveFormRow = &.{},
};

/// The host: the machine every card is priced against.
pub const Host = struct {
    /// The CPU model, as a record.
    name: []const u8,
    /// Cores the thread pool may use; a plan never asks for more threads.
    cores: ?Known(u32) = null,
    sockets: ?Known(u32) = null,
    memory_channels: ?Known(u32) = null,
    numa_nodes: ?Known(u32) = null,
    /// Measured stream bandwidth of all sockets together.
    stream_gigabytes_per_second: ?Known(f64) = null,
    factor: HostFactor = .{},
    models: []const HostModel = &.{},
};

/// What the evaluation rows of a card's model time.
pub const Coverage = enum(u8) {
    /// A whole pass of the device stage, as the host's rows time it.
    pass,
    /// The evaluation kernel's launch and its wait alone, without limiting,
    /// gathering and pulling: a floor under a pass. It may say how long at
    /// least; it never places work.
    kernel,
};

/// One device model on a card.
pub const CardModel = struct {
    kernel: []const u8,
    covers: Coverage = .pass,
    /// One evaluation pass, or the part of it `covers` names, the fixed cost of the round trip included, by instance count.
    evaluate: []const TimeRow = &.{},
};

/// One card. `backend` is never `.cpu`.
pub const Card = struct {
    /// The card model, as a record.
    name: []const u8,
    backend: exec.Backend,
    /// Whether this core's emitted kernels matched the host bit for bit on
    /// this card. Until it is set, no plan places a kernel here on its own.
    oracle_passed: bool = false,
    /// The driver the card was measured under, as its tools print it.
    driver: ?[]const u8 = null,
    /// FP32 throughput over FP64 throughput: about 2 on a datacenter card, 49 to 64 on a consumer one.
    fp32_per_fp64: ?Known(f64) = null,
    memory_bytes: ?Known(u64) = null,
    /// One-time driver start a process pays before its first launch.
    driver_start_milliseconds: ?Known(f64) = null,
    /// One launch with a spinning sync.
    launch_microseconds: ?Known(f64) = null,
    /// The fixed cost of one device-evaluation round trip: its launches and the one host wait.
    evaluate_fixed_microseconds: ?Known(f64) = null,
    /// Host-to-card transfer rate of the copies the core makes: the slower
    /// direction, from pageable memory, as `exec.DeviceColumn` copies (G4).
    bus_gigabytes_per_second: ?Known(f64) = null,
    /// Stream copy rate of device memory.
    stream_terabytes_per_second: ?Known(f64) = null,
    /// The L2 cache, and the copy rate of a working set that fits it.
    cache_bytes: ?Known(u64) = null,
    cache_terabytes_per_second: ?Known(f64) = null,
    /// The latency of one step of a chain of dependent steps.
    chain_step_microseconds: ?Known(f64) = null,
    /// Threads the card executes as one wave or warp.
    wave_width: ?Known(u32) = null,
    /// Tensor-core rate, for the exact-product front kernel.
    tensor_teraflops: ?Known(f64) = null,
    /// Instances of one model per launch below which one host core is faster.
    evaluate_instances_min: ?Known(f64) = null,
    /// Right-hand sides from which a level schedule over inverted supernode blocks beats replay on this card.
    inverted_blocks_right_hand_sides_min: ?Known(u32) = null,
    /// One row per kernel form at most.
    pair_lanes: []const PairRow = &.{},
    models: []const CardModel = &.{},
    factors: []const FactorRow = &.{},
    lanes: []const LaneRow = &.{},
};

/// One host and the cards priced against it.
pub const Machine = struct {
    host: Host,
    cards: []const Card = &.{},
    /// Set when the calibration tool wrote the file.
    calibration: ?Calibration = null,
};

/// Why a machine cannot be planned on. `flaw` returns the first one.
pub const Flaw = enum(u8) {
    /// A card names the CPU as its backend.
    card_on_cpu,
    /// A time, a gain, a rate or a size is not finite and positive.
    value_not_positive,
    /// A row list is not sorted the way its type's doc requires.
    rows_unsorted,
    /// Two entries of one list name the same kernel, or two pair rows the same form.
    key_repeated,
    /// A sample has no runs, or a spread that is negative or not finite.
    sample_invalid,
};

/// Why `parse` refused. `diagnostics` says where when the text is not ZON
/// of this schema.
pub const ParseError = error{
    OutOfMemory,
    /// The text is not ZON, or does not match the schema.
    ParseZon,
    /// The text parsed, and `flaw` rejects the machine it describes.
    InvalidMachine,
};

/// A value of type `T` together with what it rests on. A field of type
/// `?Known(T)` that is `null` is a value nobody has measured.
pub fn Known(comptime T: type) type {
    return struct { value: T, evidence: Evidence, sample: ?Sample = null };
}

/// Parses the text of a machine file. Every slice of the result, and the
/// messages of `diagnostics`, live in `arena`; `gpa` is scratch and holds
/// nothing on return. A field the schema does not know is an error, so a
/// misspelt row cannot silently price nothing.
pub fn parse(gpa: Allocator, arena: Allocator, source: [:0]const u8, diagnostics: *std.zon.parse.Diagnostics) ParseError!Machine {
    const machine = try std.zon.parse.fromSlice(Machine, .{
        .gpa = gpa,
        .arena = arena,
        .source = source,
        .diagnostics = diagnostics,
    });
    if (flaw(&machine) != null) return error.InvalidMachine;
    return machine;
}

/// Writes `machine` as the text `parse` reads. Unknown fields are left out.
/// Asserts that `flaw(&machine)` is null.
pub fn write(machine: Machine, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    assert(flaw(&machine) == null);
    // The serializer walks the schema's types at compile time, past the default quota.
    @setEvalBranchQuota(10_000);
    try std.zon.stringify.serialize(machine, .{ .emit_default_optional_fields = false }, writer);
    try writer.writeByte('\n');
}

/// Returns the first reason `machine` cannot be planned on, or null. This
/// is the one validation of a machine file; past it the sorted rows and
/// positive values are preconditions of the planner.
pub fn flaw(machine: *const Machine) ?Flaw {
    const host = &machine.host;
    for ([_]?Known(u32){ host.cores, host.sockets, host.memory_channels, host.numa_nodes }) |count| {
        if (count) |known| if (known.value == 0) return .value_not_positive;
    }
    const factor = &host.factor;
    for ([_]?Known(f64){ factor.nanoseconds_per_pair, factor.nanoseconds_per_entry, factor.nanoseconds_per_solve_entry, factor.nanoseconds_per_lane_operation, factor.nanoseconds_per_lane_unknown }) |price| {
        if (price) |known| if (!positive(known.value)) return .value_not_positive;
    }
    if (host.stream_gigabytes_per_second) |rate| if (!positive(rate.value)) return .value_not_positive;
    if (scalingFlaw(host.factor.scaling)) |found| return found;
    for (host.factor.solve_forms, 0..) |row, index| {
        if (row.form == .replay or row.right_hand_sides_min == 0 or !positive(row.gain)) return .value_not_positive;
        for (host.factor.solve_forms[0..index]) |earlier| if (earlier.form == row.form and earlier.thick == row.thick) return .key_repeated;
    }
    for (host.models, 0..) |model, index| {
        for (host.models[0..index]) |earlier| if (std.mem.eql(u8, earlier.kernel, model.kernel)) return .key_repeated;
        if (timeFlaw(model.evaluate)) |found| return found;
        if (scalingFlaw(model.scaling)) |found| return found;
        for (model.widths, 0..) |row, at| {
            if (row.size == 0 or !positive(row.microseconds)) return .value_not_positive;
            for (model.widths[0..at]) |earlier| if (earlier.width == row.width) return .key_repeated;
        }
    }
    for (machine.cards) |*card| if (cardFlaw(card)) |found| return found;
    if (!samplesValid(machine.*)) return .sample_invalid;
    return null;
}

// ---- private ----

fn positive(value: f64) bool {
    return std.math.isFinite(value) and value > 0;
}

/// Whether every `Sample` inside `value`, at any depth, has at least one
/// run and a spread that is finite and not negative.
fn samplesValid(value: anytype) bool {
    const T = @TypeOf(value);
    if (T == Sample) return value.repeats >= 1 and std.math.isFinite(value.spread) and value.spread >= 0;
    switch (@typeInfo(T)) {
        .@"struct" => |info| {
            inline for (info.field_names) |name| if (!samplesValid(@field(value, name))) return false;
            return true;
        },
        .optional => return if (value) |inner| samplesValid(inner) else true,
        .pointer => |pointer| {
            if (pointer.size != .slice or pointer.child == u8) return true;
            for (value) |item| if (!samplesValid(item)) return false;
            return true;
        },
        else => return true,
    }
}

fn timeFlaw(rows: []const TimeRow) ?Flaw {
    for (rows, 0..) |row, index| {
        if (!positive(row.microseconds)) return .value_not_positive;
        if (row.size == 0) return .value_not_positive;
        if (index > 0 and rows[index - 1].size >= row.size) return .rows_unsorted;
    }
    return null;
}

fn scalingFlaw(rows: []const ScalingRow) ?Flaw {
    for (rows, 0..) |row, index| {
        if (!positive(row.gain)) return .value_not_positive;
        if (row.threads == 0) return .value_not_positive;
        if (index > 0 and rows[index - 1].threads >= row.threads) return .rows_unsorted;
    }
    return null;
}

fn cardFlaw(card: *const Card) ?Flaw {
    if (card.backend == .cpu) return .card_on_cpu;
    const rates = [_]?Known(f64){
        card.fp32_per_fp64,               card.driver_start_milliseconds, card.launch_microseconds,
        card.evaluate_fixed_microseconds, card.bus_gigabytes_per_second,  card.stream_terabytes_per_second,
        card.cache_terabytes_per_second,  card.chain_step_microseconds,   card.tensor_teraflops,
        card.evaluate_instances_min,
    };
    for (rates) |rate| if (rate) |known| if (!positive(known.value)) return .value_not_positive;
    for ([_]?Known(u64){ card.memory_bytes, card.cache_bytes }) |size| if (size) |known| if (known.value == 0) return .value_not_positive;
    for ([_]?Known(u32){ card.wave_width, card.inverted_blocks_right_hand_sides_min }) |count| {
        if (count) |known| if (known.value == 0) return .value_not_positive;
    }
    for (card.pair_lanes, 0..) |row, index| {
        if (!positive(row.picoseconds)) return .value_not_positive;
        for (card.pair_lanes[0..index]) |earlier| if (earlier.form == row.form) return .key_repeated;
    }
    for (card.models, 0..) |model, index| {
        for (card.models[0..index]) |earlier| if (std.mem.eql(u8, earlier.kernel, model.kernel)) return .key_repeated;
        if (timeFlaw(model.evaluate)) |found| return found;
    }
    for (card.factors) |row| {
        if (row.unknowns == 0 or row.pairs == 0) return .value_not_positive;
        if (!positive(row.host_microseconds) or !positive(row.card_microseconds)) return .value_not_positive;
        if (!std.math.isFinite(row.build_microseconds) or row.build_microseconds < 0) return .value_not_positive;
    }
    for (card.lanes, 0..) |row, index| {
        if (row.lanes == 0 or !positive(row.card_seconds) or !positive(row.host_seconds)) return .value_not_positive;
        if (row.host_part_seconds) |part| if (!positive(part)) return .value_not_positive;
        if (index == 0) continue;
        const earlier = card.lanes[index - 1];
        if (@backingInt(earlier.family) > @backingInt(row.family)) return .rows_unsorted;
        if (earlier.family == row.family and earlier.lanes >= row.lanes) return .rows_unsorted;
    }
    return null;
}

// ---- tests ----

const test_machine: Machine = .{
    .host = .{
        .name = "test host",
        .cores = .{ .value = 8, .evidence = .measured },
        .factor = .{ .nanoseconds_per_pair = .{ .value = 0.5, .evidence = .measured } },
        .models = &.{.{
            .kernel = "diode",
            .width = .{ .value = .w4, .evidence = .measured },
            .evaluate = &.{
                .{ .size = 1, .microseconds = 0.5, .evidence = .measured },
                .{ .size = 1024, .microseconds = 90, .evidence = .measured },
            },
            .scaling = &.{.{ .threads = 8, .gain = 3.3, .evidence = .espice_measured }},
        }},
    },
    .cards = &.{.{
        .name = "test card",
        .backend = .cuda,
        .driver = "580.00",
        .memory_bytes = .{ .value = 8 << 30, .evidence = .published },
        .launch_microseconds = .{ .value = 7.5, .evidence = .measured, .sample = .{ .repeats = 200, .spread = 0.4 } },
        .pair_lanes = &.{.{ .form = .bytes_24, .picoseconds = 12, .evidence = .measured_on_card }},
        .lanes = &.{
            .{ .family = .transient, .lanes = 1024, .card_seconds = 3.4, .host_seconds = 1.8, .evidence = .espice_measured },
            .{ .family = .transient, .lanes = 8192, .card_seconds = 9.5, .host_seconds = 14.6, .host_part_seconds = 2.4, .evidence = .espice_measured },
        },
    }},
    .calibration = .{ .date = "2026-12-20", .tool = "calibrate 0123abc" },
};

test "write then parse gives the machine back, and unknown fields stay absent" {
    // Oracle: the round trip. The machine written and read again must equal the one
    // written, and the text must not mention a field that was never set.
    const gpa = std.testing.allocator;
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    try write(test_machine, &text.writer);
    try std.testing.expect(std.mem.find(u8, text.written(), "sockets") == null);
    try std.testing.expect(std.mem.find(u8, text.written(), "chain_step_microseconds") == null);

    const source = try arena_state.allocator().dupeSentinel(u8, text.written(), 0);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const read = try parse(gpa, arena_state.allocator(), source, &diagnostics);
    try std.testing.expectEqualDeep(test_machine, read);
    try std.testing.expectEqual(@as(?Known(u32), null), read.host.sockets);
    try std.testing.expectEqual(false, read.cards[0].oracle_passed);
}

test "parse refuses a field the schema does not know" {
    // Oracle: the rule of the header. A misspelt field must be an error, not a silent null.
    const gpa = std.testing.allocator;
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const misspelt = ".{ .host = .{ .name = \"h\", .socket = .{ .value = 1, .evidence = .measured } } }";
    try std.testing.expectError(error.ParseZon, parse(gpa, arena_state.allocator(), misspelt, &diagnostics));
}

test flaw {
    // Oracle: a table of hand-broken machines and the flaw each one has.
    try std.testing.expectEqual(@as(?Flaw, null), flaw(&test_machine));
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const cases = [_]struct { source: [:0]const u8, expected: Flaw }{
        .{ .source = ".{ .host = .{ .name = \"h\" }, .cards = .{ .{ .name = \"c\", .backend = .cpu } } }", .expected = .card_on_cpu },
        .{
            .source = ".{ .host = .{ .name = \"h\", .factor = .{ .nanoseconds_per_pair = .{ .value = 0, .evidence = .argued } } } }",
            .expected = .value_not_positive,
        },
        .{
            .source = ".{ .host = .{ .name = \"h\", .models = .{ .{ .kernel = \"m\", .evaluate = .{" ++
                " .{ .size = 64, .microseconds = 1, .evidence = .measured }, .{ .size = 64, .microseconds = 2, .evidence = .measured } } } } } }",
            .expected = .rows_unsorted,
        },
        .{
            .source = ".{ .host = .{ .name = \"h\", .models = .{ .{ .kernel = \"m\" }, .{ .kernel = \"m\" } } } }",
            .expected = .key_repeated,
        },
        .{ .source = ".{ .host = .{ .name = \"h\", .cores = .{ .value = 0, .evidence = .measured } } }", .expected = .value_not_positive },
        .{
            .source = ".{ .host = .{ .name = \"h\" }, .cards = .{ .{ .name = \"c\", .backend = .cuda, .memory_bytes = .{ .value = 0, .evidence = .published } } } }",
            .expected = .value_not_positive,
        },
        .{
            .source = ".{ .host = .{ .name = \"h\" }, .cards = .{ .{ .name = \"c\", .backend = .hip, .lanes = .{" ++
                " .{ .family = .transient, .lanes = 8, .card_seconds = 1, .host_seconds = 1, .evidence = .measured }," ++
                " .{ .family = .operating_point, .lanes = 8, .card_seconds = 1, .host_seconds = 1, .evidence = .measured } } } } }",
            .expected = .rows_unsorted,
        },
        .{
            .source = ".{ .host = .{ .name = \"h\", .cores = .{ .value = 2, .evidence = .measured, .sample = .{ .repeats = 0, .spread = 0 } } } }",
            .expected = .sample_invalid,
        },
        .{
            .source = ".{ .host = .{ .name = \"h\" }, .cards = .{ .{ .name = \"c\", .backend = .cuda, .models = .{ .{ .kernel = \"m\", .evaluate = .{" ++
                " .{ .size = 1, .microseconds = 9, .evidence = .measured, .sample = .{ .repeats = 5, .spread = -0.1 } } } } } } } }",
            .expected = .sample_invalid,
        },
    };
    for (cases) |case| {
        var diagnostics: std.zon.parse.Diagnostics = undefined;
        const machine = try std.zon.parse.fromSlice(Machine, .{
            .gpa = std.testing.allocator,
            .arena = arena_state.allocator(),
            .source = case.source,
            .diagnostics = &diagnostics,
        });
        try std.testing.expectEqual(@as(?Flaw, case.expected), flaw(&machine));
        try std.testing.expectError(error.InvalidMachine, parse(std.testing.allocator, arena_state.allocator(), case.source, &diagnostics));
    }
}
