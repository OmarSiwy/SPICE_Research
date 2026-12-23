//! The plan of one query: what is computed, where and how it runs, why each
//! choice was made, and what it should cost per region. Plain data in a
//! fixed-size struct, so two plans compare field by field and one plan
//! prints as text a person can read. Nothing here decides anything; `place`
//! fills it.
//! Cites: build brief 4.9 ("The plan names ...") and 3 ("Terms",
//! "Incumbent combination"); decision 6.4 (periodic steady state is the
//! analysis, shooting and harmonic balance its solvers).
//!
//! Contents:
//! - `pub const Technique`, `Nonlinear`, `Linear`, `Integrator`, `Steady`, `Initialiser`,
//!   `Bypass`, `Estimator`, `Sweep`: the names of one combination, per purpose.
//! - `pub const Unknowns`, `Ordering`, `SolveForm`: the names of three placement choices.
//! - `pub const Combination = struct`: what is computed.
//! - `pub const Placement = struct`: where and how it runs.
//! - `pub const Field = enum(u8)`: one choice of a plan.
//! - `pub const field_count`: how many there are.
//! - `pub const Reason = enum(u8)`: why a choice came out as it did.
//!     - `pub fn text(reason: Reason) []const u8`
//! - `pub const Basis = enum(u8)`: what the price of an evaluation rests on.
//!     - `pub fn text(basis: Basis) []const u8`
//! - `pub const Overrides = struct`: the caller's pins.
//!     - `pub fn onAll(overrides: Overrides, count: u32) Overrides`
//! - `pub const Plan = struct`
//!     - `pub fn classOf(plan: Plan, field: Field) Class`
//!     - `pub fn reasonOf(plan: Plan, field: Field) Reason`
//!     - `pub fn workers(plan: Plan, available: u32) u32`
//!     - `pub fn estimate(plan: Plan, region: probe.Region) ?f64`
//!     - `pub fn print(plan: Plan, writer: *std.Io.Writer) std.Io.Writer.Error!void`
//!     - `pub fn write(plan: Plan, writer: *std.Io.Writer) std.Io.Writer.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const Class = @import("registered.zig").Class;

/// The formulation. Charge/flux MNA is the only technique registered.
pub const Technique = enum(u8) { charge_flux_mna };
/// The nonlinear solver. Newton with junction limiting is the only one registered.
pub const Nonlinear = enum(u8) { newton_limiting };
/// The linear solver: sparse LU with frozen-pattern replay, the default,
/// or the registered torn-Krylov solver; or dense LU with partial
/// pivoting, a stand-in for tiny systems that only a pin chooses (rounding
/// class against replay); or a transient's held factor, chosen where its
/// counts are the cheaper. Pinned where they are not, its answers stay
/// inside the accuracy rule but may use most of it: 0.86 of the limit on
/// `logic_100_t50`, 0.73 on `logic_100_rc` (docs/BENCH.md 33).
pub const Linear = enum(u8) { sparse_lu, torn_krylov, dense_lu, held_factor };
/// The time integrator: trapezoid and Gear-2 with error-based step control,
/// or the registered step machine. `none` outside the time domain.
pub const Integrator = enum(u8) { none, trapezoid_gear2, step_machine };
/// The periodic-steady-state solver. `none` for any other family.
pub const Steady = enum(u8) { none, shooting, harmonic_balance };
/// What starts an operating point before Newton: the continuation ladder,
/// or the registered wave-order pass. `none` for any other family.
pub const Initialiser = enum(u8) { none, continuation, wave_order };
/// Whether device evaluations with bit-equal inputs are evaluated once.
pub const Bypass = enum(u8) { none, bit_equal, budget };
/// How an ensemble's samples are combined. `none` for a single run.
pub const Estimator = enum(u8) { none, independent, multilevel };
/// How the points of a sweep start: each from zero on the ladder (`cold`,
/// the reference path), or each from the point before it (`warm`,
/// tolerance class: a point moves within Newton's tolerance, as ngspice's
/// sweep's do). `none` where a batch sweeps nothing in order.
pub const Sweep = enum(u8) { none, cold, warm };

/// The unknowns of the factored Newton matrix: all of the circuit's, or
/// those left when each node an ideal source ties to ground, and the
/// source's current, are read off their own rows (`linear.reduction`).
pub const Unknowns = enum(u8) { whole, reduced };
/// The ordering of the factor. The first two reduce its fill; independent
/// sets make a thin one shallow, so that its alike rows run in lanes
/// (`sparse_lu.row_lanes`): another elimination order, rounding class.
pub const Ordering = enum(u8) { minimum_degree, nested_dissection, independent_sets };
/// How a factor is applied to right-hand sides. Replay is the reference;
/// the other two reorder sums and are rounding class.
pub const SolveForm = enum(u8) { replay, inverted_blocks, inverse_products };

/// What is computed: the technique and one solver per purpose. A function
/// of the problem features and the accuracy contract alone; no machine file
/// can change it.
pub const Combination = struct {
    technique: Technique,
    nonlinear: Nonlinear,
    linear: Linear,
    integrator: Integrator,
    steady: Steady,
    initialiser: Initialiser,
    bypass: Bypass,
    estimator: Estimator,
    sweep: Sweep,
};

/// Where and how the combination runs. A function of the machine file as
/// well; it moves a result by rounding at most, or by less than the
/// combination's own solve tolerance.
pub const Placement = struct {
    unknowns: Unknowns = .whole,
    ordering: Ordering,
    /// Where device evaluation runs. For a lane batch this is where the whole batch runs.
    evaluate: exec.Backend,
    /// Where the sparse factor and its solves run, once `factor_buy_after` refactors have passed.
    factor: exec.Backend,
    solve_form: SolveForm,
    /// The float type of a preconditioner's factor; `.double` when the linear solver has none.
    preconditioner: core.precision.Precision,
    /// The SIMD width of the host's kernels over the planes: the factor's,
    /// the solves', the assembly's. Device models run at their own.
    lane_width: exec.Width,
    /// The SIMD width of the model the host spends most of an evaluation
    /// pass in. Every other model has its own (`plan.modelWidths`), unless
    /// this one is pinned, which pins them all.
    model_width: exec.Width,
    /// Host threads the query's kernels would run best on, at least 1.
    /// Advice: a run uses every worker of its caller's pool
    /// (docs/REQUESTS.md request 47).
    threads: u32,
    /// Consecutive time steps of one transient iterated together, one a
    /// thread (`src/window/`); 1 solves one step at a time. Tolerance class
    /// past 1: a step's iterates start elsewhere, so its published values
    /// move within the acceptance test, and by this number alone, never by
    /// the threads free when it runs.
    window: u32,
    /// The card of the machine file that `evaluate` and `factor` name, as an
    /// index into `Machine.cards`; null when both are the CPU.
    card: ?u8,
    /// Refactors of one pivot epoch that run on the host before the epoch
    /// moves to `factor`: the rent paid before buying. 0 when `factor` is
    /// the CPU, when it was pinned, or when a lane batch runs whole on a card.
    factor_buy_after: u32,
};

/// One choice of a plan: a field of `Combination` or of `Placement`, by the
/// same name.
pub const Field = enum(u8) {
    technique,
    nonlinear,
    linear,
    integrator,
    steady,
    initialiser,
    bypass,
    estimator,
    sweep,
    unknowns,
    ordering,
    evaluate,
    factor,
    solve_form,
    preconditioner,
    lane_width,
    model_width,
    threads,
    window,
};

/// The number of choices in a plan.
pub const field_count = @typeInfo(Field).@"enum".field_names.len;

/// Why a choice came out as it did. One reason per field of every plan.
pub const Reason = enum(u8) {
    /// The reference path; nothing else is registered for this purpose.
    incumbent,
    /// The caller pinned it.
    pinned,
    /// The purpose does not apply to this analysis family or this solver.
    not_applicable,
    /// A registered item: the features admit it, the contract allows its class, and it is proven.
    registered,
    /// An alternative exists and the features do not admit it.
    features_do_not_admit,
    /// The alternative is admitted, and the incumbent's counts are as low on the objective that binds.
    incumbent_counts_lower,
    /// The features admit an alternative whose class the contract does not allow.
    contract_forbids,
    /// The features admit a registered alternative that has not met its own oracle yet.
    oracle_pending,
    /// Replay on a budget stepped back: a query asks for ngspice's own point, which it does not publish.
    ngspice_point_asked,
    /// Replay on a budget stepped back: it was not judged with something this batch asks for or holds.
    replay_not_judged,
    /// The circuit is hinted linear, where few harmonics carry the response.
    hint_linear,
    /// The machine file lists no card.
    no_card,
    /// The card has not passed the bitwise oracle of this core's kernels.
    oracle_not_passed,
    /// No device model has enough instances per launch to beat one host core.
    no_batch_dimension,
    /// The batch does not fit the card's memory.
    exceeds_device_memory,
    /// A row the price needs is missing from the machine file, or the problem lies outside the rows' range.
    rows_absent,
    /// The work that stays on the host caps the gain below the margin, whatever the card.
    host_ceiling,
    /// The card does not repay its launches, its transfers and the driver start by the margin.
    host_cheaper,
    /// The card repays its launches, its transfers and the driver start by the margin.
    card_cheaper,
    /// The pivot epoch moves to the card once the rent paid on the host reaches the margin times the price of moving.
    rent_or_buy,
    /// A lane batch goes whole to one side.
    whole_batch,
    /// Enough right-hand sides share the factor on a card.
    right_hand_sides,
    /// The scaled condition number keeps a single-precision preconditioner's error below one.
    condition_guard,
    /// Each point of a sweep starts from the one before it, as ngspice's sweep does.
    previous_point,
    /// The factor is thin and enough of its rows are alike that lanes of them repay their order.
    rows_alike,
    /// Ideal sources against ground fix nodes, which then need not be solved for.
    sources_fix_nodes,
    /// No ideal source alone ties a node to ground, or no other unknown is left.
    no_source_fixes_a_node,
    /// An analysis of the session works on the whole matrix, and a session has one.
    matrix_read_whole,
    /// A supply mesh may be torn out, whose solver splits the whole matrix.
    mesh_may_tear,
    /// Taken from the measured row of the kernel that binds.
    measured_row,
    /// No row measures it; the build's default stands.
    unmeasured_default,
    /// No machine-file row covers the choice, and the run had more than one worker: it tried
    /// them by the clock, region by region (`exec.trial`). Said by the run, never by `place`.
    tried_in_run,
    /// The binding model has no row of its own in the machine file: its price is a fallback, its width the build's default.
    model_has_no_row,

    /// The reason as a clause a person can read after the choice it explains.
    pub fn text(reason: Reason) []const u8 {
        return switch (reason) {
            .incumbent => "the reference path",
            .pinned => "pinned by the caller",
            .not_applicable => "does not apply here",
            .registered => "registered item, admitted by the features and proven",
            .features_do_not_admit => "the features do not admit the alternative",
            .incumbent_counts_lower => "the incumbent's counts are as low on the objective that binds",
            .contract_forbids => "the accuracy contract does not allow the alternative's class",
            .oracle_pending => "the alternative has not met its oracle",
            .ngspice_point_asked => "a query asks for ngspice's own point, which replay does not publish",
            .replay_not_judged => "replay was not judged with the integrator, method, grid, crossings, window or model state here",
            .hint_linear => "the circuit is hinted linear",
            .no_card => "the machine file lists no card",
            .oracle_not_passed => "the card has not passed the bitwise oracle",
            .no_batch_dimension => "no model has enough instances per launch",
            .exceeds_device_memory => "the batch does not fit the card's memory",
            .rows_absent => "the machine file has no rows that price this",
            .host_ceiling => "the work that stays on the host caps the gain below the margin",
            .host_cheaper => "the card does not repay its fixed costs by the margin",
            .card_cheaper => "the card repays its fixed costs by the margin",
            .rent_or_buy => "the epoch moves once the rent paid reaches the margin times the price",
            .whole_batch => "a lane batch goes whole to one side",
            .right_hand_sides => "enough right-hand sides share the factor",
            .condition_guard => "the scaled condition number admits single precision",
            .previous_point => "each point starts from the one before, as ngspice's sweep",
            .rows_alike => "the thin factor's rows repeat enough to run in lanes",
            .sources_fix_nodes => "ideal sources fix nodes, which leave the factor",
            .no_source_fixes_a_node => "no source alone ties a node to ground",
            .matrix_read_whole => "an analysis of the session reads the whole matrix",
            .mesh_may_tear => "a supply mesh may be torn out of the whole matrix",
            .measured_row => "from the measured row of the binding kernel",
            .unmeasured_default => "no measured row; the build's default",
            .tried_in_run => "no measured row; tried in the run",
            .model_has_no_row => "the binding model has no row; a fallback price and the build's default",
        };
    }
};

/// What the price of an evaluation pass on the host rests on, best first.
pub const Basis = enum(u8) {
    /// Rows of each model's own that cover its instance count.
    measured,
    /// A model's own row at the nearest count, in proportion to the instances.
    nearest_row,
    /// A kernel without a row, at the row of its model's own evaluation: too dear.
    model_row,
    /// A model without any row, at a default a staged output (`cost`).
    class_default,

    /// The basis as a clause a person can read after the price; empty when measured.
    pub fn text(basis: Basis) []const u8 {
        return switch (basis) {
            .measured => "",
            .nearest_row => "  a model outside its rows, in proportion to the nearest",
            .model_row => "  a kernel without a row, at its model's own evaluation",
            .class_default => "  a model without a row, at a default an output",
        };
    }
};

/// The caller's pins: any field set here is taken as given. `place`
/// returns an error for a pin the accuracy contract forbids, one that does
/// not apply to the query, or one the machine cannot serve; it never
/// replaces a pin silently.
pub const Overrides = struct {
    technique: ?Technique = null,
    nonlinear: ?Nonlinear = null,
    linear: ?Linear = null,
    integrator: ?Integrator = null,
    steady: ?Steady = null,
    initialiser: ?Initialiser = null,
    bypass: ?Bypass = null,
    estimator: ?Estimator = null,
    sweep: ?Sweep = null,
    unknowns: ?Unknowns = null,
    ordering: ?Ordering = null,
    evaluate: ?exec.Backend = null,
    factor: ?exec.Backend = null,
    solve_form: ?SolveForm = null,
    preconditioner: ?core.precision.Precision = null,
    /// Pins the models' width too, unless `model_width` pins that.
    lane_width: ?exec.Width = null,
    model_width: ?exec.Width = null,
    threads: ?u32 = null,
    window: ?u32 = null,

    /// The same pins with `threads` at `count` where the caller pinned none:
    /// a run on every one of `count` workers, with nothing tried.
    pub fn onAll(overrides: Overrides, count: u32) Overrides {
        assert(count >= 1);
        var pinned = overrides;
        if (pinned.threads == null) pinned.threads = count;
        return pinned;
    }
};

/// The plan of one query, or of one lane batch placed whole.
pub const Plan = struct {
    what: Combination,
    where: Placement,
    /// The class of each choice, indexed by `Field`.
    classes: [field_count]Class,
    /// Why each choice came out as it did, indexed by `Field`.
    reasons: [field_count]Reason,
    /// The estimated time of each region for the whole query, all lanes
    /// together, indexed by `probe.Region`. Null where no row of the
    /// machine file prices the region.
    estimate_nanoseconds: [probe.region_count]?f64,
    /// The weakest basis any model's host price rests on.
    evaluate_basis: Basis,

    /// The class of the choice `field`.
    pub fn classOf(plan: Plan, field: Field) Class {
        return plan.classes[@backingInt(field)];
    }

    /// Why the choice `field` came out as it did.
    pub fn reasonOf(plan: Plan, field: Field) Reason {
        return plan.reasons[@backingInt(field)];
    }

    /// How many of the `available` workers of its caller's pool a run of
    /// this plan wakes. A pinned `threads` is that many; a count a measured
    /// row chose is too, but never fewer than the window has steps, whose
    /// lanes are one a worker. A count nobody measured is no reason to leave
    /// workers asleep: all of them, and a transient then tries which of its
    /// regions are worth them (`Reason.tried_in_run`).
    /// Asserts that there is a worker.
    pub fn workers(plan: Plan, available: u32) u32 {
        assert(available >= 1);
        const wanted = switch (plan.reasonOf(.threads)) {
            .pinned => plan.where.threads,
            .measured_row => @max(plan.where.threads, plan.where.window),
            else => available,
        };
        assert(wanted >= 1);
        return @min(wanted, available);
    }

    /// The estimated nanoseconds of `region`, or null when no row prices it.
    pub fn estimate(plan: Plan, region: probe.Region) ?f64 {
        return plan.estimate_nanoseconds[@backingInt(region)];
    }

    /// Writes the plan as text: one line per choice with its value, class
    /// and reason, then one line per priced region.
    pub fn print(plan: Plan, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        inline for (comptime std.enums.values(Field)) |field| {
            const name = @tagName(field);
            const value = if (@hasField(Combination, name)) @field(plan.what, name) else @field(plan.where, name);
            try writer.print("{s:<15}", .{name});
            var column = try printValue(writer, value);
            if (field == .evaluate or field == .factor) if (plan.where.card) |card| if (value != .cpu) {
                column += try printCounted(writer, " card {d}", .{card});
            };
            if (field == .factor and plan.where.factor_buy_after > 0) {
                column += try printCounted(writer, " after {d}", .{plan.where.factor_buy_after});
            }
            try writer.splatByteAll(' ', value_width -| column);
            try writer.print(" {s:<10} {s}\n", .{ @tagName(plan.classOf(field)), plan.reasonOf(field).text() });
        }
        for (plan.estimate_nanoseconds, 0..) |priced, index| {
            const nanoseconds = priced orelse continue;
            const region: probe.Region = @fromBackingInt(@as(u8, @intCast(index)));
            const basis = if (region == .evaluate and plan.where.evaluate == .cpu) plan.evaluate_basis.text() else "";
            try writer.print("estimate {s:<16} {d:.3} ms{s}\n", .{ @tagName(region), nanoseconds / 1e6, basis });
        }
    }

    /// Writes the plan as plain data: ZON that `std.zon.parse.fromSlice(Plan, ...)`
    /// reads back to an equal plan, with every float in its shortest
    /// round-trip form, so a test can compare two plans by these bytes.
    pub fn write(plan: Plan, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try std.zon.stringify.serialize(plan, .{}, writer);
        try writer.writeByte('\n');
    }
};

/// The column the class starts at, counted from the start of the value.
const value_width = 28;

comptime {
    for (std.enums.values(Field)) |field| {
        assert(@hasField(Combination, @tagName(field)) != @hasField(Placement, @tagName(field)));
        assert(@hasField(Overrides, @tagName(field)));
    }
    assert(@typeInfo(Combination).@"struct".field_names.len + @typeInfo(Placement).@"struct".field_names.len == field_count + 2);
    assert(@typeInfo(Overrides).@"struct".field_names.len == field_count);
}

// ---- private ----

/// Writes one choice's value and returns the bytes written.
fn printValue(writer: *std.Io.Writer, value: anytype) std.Io.Writer.Error!usize {
    if (@typeInfo(@TypeOf(value)) == .@"enum") return printCounted(writer, "{t}", .{value});
    return printCounted(writer, "{d}", .{value});
}

/// `writer.print`, returning the bytes written.
fn printCounted(writer: *std.Io.Writer, comptime format: []const u8, arguments: anytype) std.Io.Writer.Error!usize {
    var buffer: [48]u8 = undefined;
    const written = std.fmt.bufPrint(&buffer, format, arguments) catch unreachable;
    try writer.writeAll(written);
    return written.len;
}

// ---- tests ----

test "Plan.print writes one line per choice and one per priced region" {
    // Oracle: the text written by hand from the plan below.
    const plan = samplePlan();

    var text: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer text.deinit();
    try plan.print(&text.writer);
    try std.testing.expectEqualStrings(
        \\technique      charge_flux_mna              exact      the reference path
        \\nonlinear      newton_limiting              exact      the reference path
        \\linear         sparse_lu                    exact      the reference path
        \\integrator     trapezoid_gear2              exact      the reference path
        \\steady         none                         exact      does not apply here
        \\initialiser    none                         exact      the reference path
        \\bypass         none                         exact      the reference path
        \\estimator      none                         exact      the reference path
        \\sweep          none                         exact      the reference path
        \\unknowns       whole                        exact      the reference path
        \\ordering       minimum_degree               exact      the reference path
        \\evaluate       cuda card 0                  exact      the card repays its fixed costs by the margin
        \\factor         cuda card 0 after 45         exact      the epoch moves once the rent paid reaches the margin times the price
        \\solve_form     replay                       exact      the reference path
        \\preconditioner double                       exact      the reference path
        \\lane_width     w4                           exact      the reference path
        \\model_width    w8                           exact      the reference path
        \\threads        8                            exact      the reference path
        \\window         1                            exact      the reference path
        \\estimate evaluate         2500.000 ms
        \\estimate factor           1.250 ms
        \\
    , text.written());
    try std.testing.expectEqual(Reason.rent_or_buy, plan.reasonOf(.factor));
    try std.testing.expectEqual(@as(?f64, null), plan.estimate(.solve));
}

test "Plan.write reads back to the same plan, and a changed field changes the bytes" {
    // Oracle: the round trip through the standard library's ZON reader, an independent
    // parser of the format; then the same plan with one estimate moved by one ulp.
    const gpa = std.testing.allocator;
    var plan = samplePlan();
    plan.estimate_nanoseconds[@backingInt(probe.Region.transfer)] = 1.0 / 3.0;
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    try plan.write(&text.writer);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const read = try std.zon.parse.fromSliceNoAlloc(Plan, .{
        .gpa = gpa,
        .arena = arena.allocator(),
        .source = try arena.allocator().dupeSentinel(u8, text.written(), 0),
        .diagnostics = &diagnostics,
    });
    try std.testing.expectEqualDeep(plan, read);

    var moved = plan;
    moved.estimate_nanoseconds[@backingInt(probe.Region.transfer)] = std.math.nextAfter(f64, 1.0 / 3.0, 1);
    var moved_text: std.Io.Writer.Allocating = .init(gpa);
    defer moved_text.deinit();
    try moved.write(&moved_text.writer);
    try std.testing.expect(!std.mem.eql(u8, text.written(), moved_text.written()));
}

/// A plan with a card, a rent-or-buy factor and two priced regions.
fn samplePlan() Plan {
    var plan: Plan = .{
        .what = .{
            .technique = .charge_flux_mna,
            .nonlinear = .newton_limiting,
            .linear = .sparse_lu,
            .integrator = .trapezoid_gear2,
            .steady = .none,
            .initialiser = .none,
            .bypass = .none,
            .estimator = .none,
            .sweep = .none,
        },
        .where = .{
            .ordering = .minimum_degree,
            .evaluate = .cuda,
            .factor = .cuda,
            .solve_form = .replay,
            .preconditioner = .double,
            .lane_width = .w4,
            .model_width = .w8,
            .threads = 8,
            .window = 1,
            .card = 0,
            .factor_buy_after = 45,
        },
        .evaluate_basis = .measured,
        .classes = @splat(.exact),
        .reasons = @splat(.incumbent),
        .estimate_nanoseconds = @splat(null),
    };
    plan.reasons[@backingInt(Field.evaluate)] = .card_cheaper;
    plan.reasons[@backingInt(Field.factor)] = .rent_or_buy;
    plan.reasons[@backingInt(Field.steady)] = .not_applicable;
    plan.estimate_nanoseconds[@backingInt(probe.Region.evaluate)] = 2.5e9;
    plan.estimate_nanoseconds[@backingInt(probe.Region.factor)] = 1_250_000;
    return plan;
}
