//! What one round of each stage costs on one machine: the measured rows of
//! a calibration in, the price of a stage at a circuit's size out, with
//! what that price rests on. The planner's machine file prices the device
//! models, the factor's pairs and the cards; these rows price the stages
//! it has no row for, and say how the evaluation inside a run compares with
//! the bare pass the machine file times. Plain data, read as ZON.
//! Cites: docs/DECISIONS.md FC3 and FC4; docs/ARCHITECTURE.md section 3 (the
//! regions) and section 14 (the machine file).
//!
//! Contents:
//! - `pub const Count = enum(u8)`: what a stage repeats with.
//! - `pub const Basis = enum(u8)`: what a price rests on.
//!     - `pub fn band(basis: Basis) f64`
//!     - `pub fn text(basis: Basis) []const u8`
//!     - `pub fn weaker(a: Basis, b: Basis) Basis`
//! - `pub const Price = struct`: a price, its basis and what waking the transistors adds.
//! - `pub const Awake = enum(u8)`: which transistors a round evaluates.
//! - `pub const Row = struct`: one stage of one analysis on one thread count, by size.
//! - `pub const Wire = struct`: what an unknown without a device adds to a stage.
//! - `pub const RatioRow`, `pub const Evaluation = struct`: a run's evaluation over the bare pass.
//! - `pub const Stages = struct`: every row of one machine.
//!     - `pub fn flawed(stages: Stages) bool`
//!     - `pub fn measuredAt(stages: Stages, kind: Kind, threads: u32) bool`
//!     - `pub fn price(stages: Stages, kind: Kind, region: Region, threads: u32, awake: Awake, size: u64) ?Price`
//!     - `pub fn wire(stages: Stages, kind: Kind, region: Region, threads: u32) ?f64`
//!     - `pub fn evaluationRatio(stages: Stages, kind: Kind, threads: u32, awake: Awake, instances: u64) ?f64`
//! - `pub const run_regions`: the stages a forecast prices, in the order they are shown.
//! - `pub fn countOf(kind: Kind, region: Region) Count`
//! - `pub fn sizeOf(region: Region, features: *const plan.Features) u64`
//! - `pub fn wiresOf(region: Region, features: *const plan.Features) u64`

const std = @import("std");
const assert = std.debug.assert;
const plan = @import("plan");
const Region = @import("probe").Region;
const Kind = @import("rounds.zig").Kind;
const TimeRow = plan.machine.TimeRow;
const Sample = plan.machine.Sample;

/// What a stage repeats with.
pub const Count = enum(u8) {
    /// Once a query.
    once,
    /// Every step, point or frequency.
    step,
    /// Every Newton iteration.
    iteration,
    /// Every iteration, and once more a step (a transient assembles each new point's charges).
    pass,
};

/// What a price rests on, best first.
pub const Basis = enum(u8) {
    /// Rows measured on this machine that cover the size.
    measured,
    /// Rows measured on this machine, stretched past their sizes in proportion.
    stretched,
    /// Rows measured on another machine.
    borrowed,
    /// Measured prices and counts put together by a model whose own time was never taken.
    modelled,
    /// A default nobody measured.
    assumed,

    /// How far the true price may lie from it, as a factor both ways. For
    /// a measured row the planner's margin, the run-to-run wander ESpice
    /// measured on its walls; the others are argued (docs/DECISIONS.md FC4).
    pub fn band(basis: Basis) f64 {
        return switch (basis) {
            .measured => plan.cost.margin,
            .stretched => 2,
            .borrowed, .modelled => 3,
            .assumed => 4,
        };
    }

    /// The basis as a clause a person can read.
    pub fn text(basis: Basis) []const u8 {
        return switch (basis) {
            .measured => "measured on this machine",
            .stretched => "measured on this machine at other sizes",
            .borrowed => "measured on another machine",
            .modelled => "a model, never timed on real cores",
            .assumed => "assumed, not measured",
        };
    }

    pub fn weaker(a: Basis, b: Basis) Basis {
        return @fromBackingInt(@max(@backingInt(a), @backingInt(b)));
    }
};

/// Nanoseconds of one round of a stage.
pub const Price = struct {
    nanoseconds: f64,
    basis: Basis,
    /// What a round with every transistor evaluated takes over one where
    /// replay lets all of them sleep; 0 without replay.
    waking: f64 = 0,
};

/// Which transistors a round evaluates.
pub const Awake = enum(u8) {
    /// Every one, in a run without replay.
    whole,
    /// None: all asleep under replay (`plan.Bypass.budget`).
    none,
    /// Every one under replay, which learns from each evaluation and so pays more for it.
    all,
};

/// One stage of one analysis on one thread count: wall time a round by
/// size (`sizeOf`), sorted by size, strictly ascending. The evaluation has
/// one for `none` alone; what is awake goes by its model (`Evaluation`).
pub const Row = struct { kind: Kind, region: Region, threads: u32, awake: Awake = .whole, rows: []const TimeRow };

/// Nanoseconds a round of a stage gains with each unknown no device
/// touches: a wire's node takes no limiting test and holds no device's charge.
pub const Wire = struct { kind: Kind, region: Region, threads: u32, nanoseconds: f64 };

/// The evaluation inside a run of `size` instances over the bare pass of
/// the machine file on one thread.
pub const RatioRow = struct { size: u64, ratio: f64, sample: ?Sample = null };

/// How a run of one analysis on one thread count evaluates its devices.
pub const Evaluation = struct { kind: Kind, threads: u32, awake: Awake = .whole, rows: []const RatioRow };

/// Every row of one machine.
pub const Stages = struct {
    rows: []const Row = &.{},
    wires: []const Wire = &.{},
    evaluations: []const Evaluation = &.{},

    /// Whether some list is empty, unsorted, or holds a time that is negative, or a ratio or a size that is not positive.
    pub fn flawed(stages: Stages) bool {
        for (stages.rows) |row| {
            if (row.rows.len == 0 or row.threads == 0) return true;
            for (row.rows, 0..) |time, index| {
                if (!(std.math.isFinite(time.microseconds) and time.microseconds >= 0) or time.size == 0) return true;
                if (index > 0 and row.rows[index - 1].size >= time.size) return true;
            }
        }
        for (stages.wires) |each| if (!(std.math.isFinite(each.nanoseconds) and each.nanoseconds >= 0)) return true;
        for (stages.evaluations) |evaluation| {
            if (evaluation.rows.len == 0 or evaluation.threads == 0) return true;
            for (evaluation.rows, 0..) |row, index| {
                if (!positive(row.ratio) or row.size == 0) return true;
                if (index > 0 and evaluation.rows[index - 1].size >= row.size) return true;
            }
        }
        return false;
    }

    /// Whether `kind` was measured on `threads` threads.
    pub fn measuredAt(stages: Stages, kind: Kind, threads: u32) bool {
        for (stages.evaluations) |evaluation| if (evaluation.kind == kind and evaluation.threads == threads) return true;
        return false;
    }

    /// The price of one round of `region` at `size`: on the line between
    /// the two rows around it; under the smallest row that row's own time,
    /// where a stage's fixed cost binds; past the largest in proportion.
    /// Null when no row covers the stage. Asserts a size and rows without a flaw.
    pub fn price(stages: Stages, kind: Kind, region: Region, threads: u32, awake: Awake, size: u64) ?Price {
        const rows = for (stages.rows) |row| {
            if (row.kind == kind and row.region == region and row.threads == threads and row.awake == awake) break row.rows;
        } else return null;
        assert(rows.len >= 1);
        const last = rows[rows.len - 1];
        if (size > last.size) {
            const over = @as(f64, @floatFromInt(size)) / @as(f64, @floatFromInt(last.size));
            return .{ .nanoseconds = last.microseconds * 1e3 * over, .basis = .stretched };
        }
        const microseconds = plan.cost.interpolate(rows, @max(size, rows[0].size)).?;
        return .{ .nanoseconds = microseconds * 1e3, .basis = .measured };
    }

    /// What each unknown without a device adds to a round of `region`; null where nobody measured it.
    pub fn wire(stages: Stages, kind: Kind, region: Region, threads: u32) ?f64 {
        for (stages.wires) |each| if (each.kind == kind and each.region == region and each.threads == threads) return each.nanoseconds;
        return null;
    }

    /// A run's evaluation over the bare pass, at `instances` devices: on
    /// the line between two rows, or the nearest row's outside them. Null when `kind`
    /// was not measured on `threads` threads.
    pub fn evaluationRatio(stages: Stages, kind: Kind, threads: u32, awake: Awake, instances: u64) ?f64 {
        const rows = for (stages.evaluations) |evaluation| {
            if (evaluation.kind == kind and evaluation.threads == threads and evaluation.awake == awake) break evaluation.rows;
        } else return null;
        assert(rows.len >= 1);
        if (instances <= rows[0].size) return rows[0].ratio;
        for (rows[1..], rows[0 .. rows.len - 1]) |upper, lower| {
            if (instances > upper.size) continue;
            const along = @as(f64, @floatFromInt(instances - lower.size)) / @as(f64, @floatFromInt(upper.size - lower.size));
            return lower.ratio + along * (upper.ratio - lower.ratio);
        }
        return rows[rows.len - 1].ratio;
    }
};

/// The stages of a run a forecast prices, in the order they are shown.
/// Planning and the symbolic step are part of the set-up, which the
/// caller's own preview has timed; a card's launches and transfers are
/// priced with its evaluation.
pub const run_regions = [_]Region{ .evaluate, .assemble, .factor, .solve, .converge, .stamp_linear, .step_control, .commit_snapshot, .schedule, .output };

/// What `region` repeats with in a run of `kind`.
pub fn countOf(kind: Kind, region: Region) Count {
    return switch (kind) {
        .op => switch (region) {
            .evaluate, .assemble, .factor, .solve, .converge => .iteration,
            else => .once,
        },
        .dc => switch (region) {
            .evaluate, .assemble, .factor, .solve, .converge => .iteration,
            else => .step,
        },
        .tran => switch (region) {
            // A new point's charges are carried there by the last linear model, not evaluated.
            .assemble => .pass,
            .evaluate, .factor, .solve, .converge => .iteration,
            .schedule => .once,
            else => .step,
        },
        .ac => if (region == .evaluate) .once else .step,
    };
}

/// The count of `features` that `region`'s time grows with: devices for the
/// evaluation, staged outputs for the assembly, the factor's entries for
/// the factor and the solve, matrix entries for the linear stamps, and for
/// the rest the unknowns, at most one a device: the others are `wiresOf`'s.
pub fn sizeOf(region: Region, features: *const plan.Features) u64 {
    return switch (region) {
        .evaluate => instancesOf(features),
        .assemble => staged: {
            var sum: u64 = features.jacobian_nonzeros;
            for (features.models) |model| sum += @as(u64, model.instances) * model.outputs;
            break :staged sum;
        },
        .factor, .solve => features.factor_nonzeros,
        .stamp_linear => features.jacobian_nonzeros,
        else => @min(features.unknowns, instancesOf(features)),
    };
}

/// The unknowns past `sizeOf` that `region` still walks: wires' nodes, for a
/// stage that goes by unknowns; 0 for one that goes by another count.
pub fn wiresOf(region: Region, features: *const plan.Features) u64 {
    return switch (region) {
        .evaluate, .assemble, .factor, .solve, .stamp_linear => 0,
        else => features.unknowns - sizeOf(region, features),
    };
}

// ---- private ----

fn instancesOf(features: *const plan.Features) u64 {
    var sum: u64 = 0;
    for (features.models) |model| sum += model.instances;
    return sum;
}

fn positive(value: f64) bool {
    return std.math.isFinite(value) and value > 0;
}

// ---- tests ----

const testing = std.testing;

const fixture: Stages = .{
    .rows = &.{.{ .kind = .tran, .region = .converge, .threads = 1, .rows = &.{
        .{ .size = 100, .microseconds = 2, .evidence = .measured },
        .{ .size = 1100, .microseconds = 12, .evidence = .measured },
    } }},
    .evaluations = &.{.{ .kind = .tran, .threads = 1, .rows = &.{ .{ .size = 10, .ratio = 2 }, .{ .size = 110, .ratio = 1 } } }},
};

test "a price lies on its rows, keeps the smallest row's floor and says when it is stretched" {
    // Oracle: hand arithmetic. Between 100 and 1,100 unknowns the line rises 10 us over 1,000, so
    // 600 cost 7 us; 5 unknowns cost what 100 do, 2 us; 2,200 cost twice the last row, 24 us.
    const at = struct {
        fn size(count: u64) Price {
            return fixture.price(.tran, .converge, 1, .whole, count).?;
        }
    }.size;
    try testing.expectApproxEqRel(@as(f64, 7_000), at(600).nanoseconds, 1e-12);
    try testing.expectEqual(Price{ .nanoseconds = 2_000, .basis = .measured }, at(5));
    try testing.expectEqual(Price{ .nanoseconds = 24_000, .basis = .stretched }, at(2200));
    // What was not measured has no price: another thread count, another analysis, another stage.
    try testing.expectEqual(@as(?Price, null), fixture.price(.tran, .converge, 2, .whole, 600));
    try testing.expectEqual(@as(?Price, null), fixture.price(.dc, .converge, 1, .whole, 600));
    try testing.expectEqual(@as(?Price, null), fixture.price(.tran, .solve, 1, .whole, 600));
    try testing.expectEqual(@as(?Price, null), fixture.price(.tran, .converge, 1, .none, 600));
}

test "the evaluation's ratio lies between its rows and is the nearest one's outside" {
    // Oracle: hand arithmetic: halfway between 2 at 10 devices and 1 at 110 is 1.5 at 60.
    try testing.expectApproxEqRel(@as(f64, 1.5), fixture.evaluationRatio(.tran, 1, .whole, 60).?, 1e-12);
    try testing.expectEqual(@as(?f64, 2), fixture.evaluationRatio(.tran, 1, .whole, 1));
    try testing.expectEqual(@as(?f64, 1), fixture.evaluationRatio(.tran, 1, .whole, 1_000_000));
    try testing.expectEqual(@as(?f64, null), fixture.evaluationRatio(.tran, 2, .whole, 60));
    try testing.expect(fixture.measuredAt(.tran, 1));
    try testing.expect(!fixture.measuredAt(.tran, 2));
}

test "rows that are unsorted, empty or not positive are a flaw" {
    // Oracle: a table of hand-broken rows.
    try testing.expect(!fixture.flawed());
    try testing.expect(!(Stages{}).flawed());
    const backwards = [_]TimeRow{ .{ .size = 9, .microseconds = 1, .evidence = .measured }, .{ .size = 3, .microseconds = 1, .evidence = .measured } };
    try testing.expect((Stages{ .rows = &.{.{ .kind = .op, .region = .solve, .threads = 1, .rows = &backwards }} }).flawed());
    try testing.expect((Stages{ .rows = &.{.{ .kind = .op, .region = .solve, .threads = 1, .rows = &.{} }} }).flawed());
    try testing.expect((Stages{ .evaluations = &.{.{ .kind = .op, .threads = 1, .rows = &.{.{ .size = 1, .ratio = 0 }} }} }).flawed());
}
