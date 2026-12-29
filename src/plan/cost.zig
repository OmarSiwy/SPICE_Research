//! The cost model: machine rows and problem features in, microseconds out,
//! or null where a row is missing. Every price is a measured row times a
//! count, taken at the term that binds; no peak rate enters. Nothing is
//! extrapolated: a size outside a row list's range has no price. No function here reads a clock, a
//! file or a global.
//! Cites: build brief 4.9 ("Price from measured rows and the binding term",
//! "max(single-call time, W x F x price)"); ESpice `src/analysis/price.zig`
//! and `lu_price.zig` on `development`, and `docs/perf_research/08-placement.md`
//! section 2 (docs/PROVENANCE.md).
//!
//! Contents:
//! - `pub const margin: f64`: how much quicker counts as quicker.
//! - `pub const default_nanoseconds_per_output`: the price of a model nobody measured.
//!     - `pub const in_lanes`, `alone`: by how it is evaluated.
//! - `pub const ModelPrice = struct`, `pub fn modelPrice(host: *const Host, model: *const ModelCount) ModelPrice`
//! - `pub fn interpolate(rows: []const TimeRow, size: u64) ?f64`
//! - `pub fn threadGain(rows: []const ScalingRow, threads: u32) f64`
//! - `pub fn hostEvaluate(host: *const Host, features: *const Features, threads: u32) f64`
//! - `pub fn evaluateBasis(host: *const Host, features: *const Features) Basis`
//! - `pub fn hostFactor(host: *const Host, features: *const Features, threads: u32) ?f64`
//! - `pub fn hostPairs(host: *const Host, features: *const Features, threads: u32) ?f64`
//! - `pub fn hostSolve(host: *const Host, features: *const Features) ?f64`
//! - `pub const Threads = struct`, `pub fn bestThreads(host: *const Host, features: *const Features) Threads`
//! - `pub fn bindingModel(host: *const Host, features: *const Features) ?*const ModelCount`
//! - `pub fn modelWidth(host: *const Host, model: *const ModelCount) ?exec.Width`

const std = @import("std");
const assert = std.debug.assert;
const exec = @import("exec");
const machine = @import("machine.zig");
const describing = @import("features.zig");
const Basis = @import("plan.zig").Basis;
const FactorPrice = @import("factor_price.zig").FactorPrice;
const Host = machine.Host;
const TimeRow = machine.TimeRow;
const ScalingRow = machine.ScalingRow;
const Features = describing.Features;
const ModelCount = describing.ModelCount;

/// 1.3 is the run-to-run wander ESpice measured on its walls: a gain inside
/// it is a tie, and a tie changes nothing.
pub const margin: f64 = 1.3;

/// The price of a model with no row, nanoseconds per output an instance
/// stages: a guess of the right size, never zero, so that an unmeasured
/// model still weighs. In lanes, and one element at a time as VerA's
/// evaluation runs (docs/DECISIONS.md KR2 has the measurements it rounds).
pub const default_nanoseconds_per_output = struct {
    pub const in_lanes: f64 = 2;
    pub const alone: f64 = 8;
};

/// One evaluation pass of one model on one host core, never without a price.
pub const ModelPrice = struct {
    microseconds: f64,
    basis: Basis,
    /// The gains of the rows that price it, or that name it.
    scaling: []const ScalingRow,
};

/// Host threads to run a query on, and whether a measured row chose them.
pub const Threads = struct { count: u32, measured: bool };

/// The outputs a model whose features do not count them is taken to stage: a transistor kernel's.
const uncounted_outputs = 20;

/// What one thread count costs on the host, as far as rows can say.
const ThreadCost = struct {
    /// One pass plus one refactor of one lane; the refactor where it has a price.
    priced: f64,
    /// The gain of a factor without a pair price: its weight is
    /// unknown, so it only breaks a tie between equal priced costs.
    unpriced_gain: f64,
};

/// The price of one pass of `model`'s instances on one host core: from its
/// own rows, else from its model's where it is a kernel, else at the
/// default an output. Outside a row list's sizes the nearest row's time
/// goes in proportion to the instances.
/// Asserts that the batch has an instance.
pub fn modelPrice(host: *const Host, model: *const ModelCount) ModelPrice {
    assert(model.instances >= 1);
    const own = hostModel(host, model.kernel);
    const scaling = if (own) |rows| rows.scaling else &.{};
    if (own) |rows| if (rows.evaluate.len > 0) {
        if (interpolate(rows.evaluate, model.instances)) |time| return .{ .microseconds = time, .basis = .measured, .scaling = scaling };
        return .{ .microseconds = inProportion(rows.evaluate, model.instances), .basis = .nearest_row, .scaling = scaling };
    };
    if (model.model.len > 0) if (hostModel(host, model.model)) |rows| if (rows.evaluate.len > 0) return .{
        .microseconds = interpolate(rows.evaluate, model.instances) orelse inProportion(rows.evaluate, model.instances),
        .basis = .model_row,
        .scaling = if (scaling.len > 0) scaling else rows.scaling,
    };
    const each = if (model.in_lanes) default_nanoseconds_per_output.in_lanes else default_nanoseconds_per_output.alone;
    const outputs: f64 = @floatFromInt(if (model.outputs == 0) uncounted_outputs else model.outputs);
    return .{ .microseconds = toFloat(model.instances) * outputs * each * 1e-3, .basis = .class_default, .scaling = scaling };
}

/// The time at `size` on the line between the two rows that bracket it, or
/// null when `rows` is empty or `size` lies outside its range.
/// `rows` is sorted by size, strictly ascending (`machine.flaw`).
pub fn interpolate(rows: []const TimeRow, size: u64) ?f64 {
    if (rows.len == 0) return null;
    if (size < rows[0].size) return null;
    if (size == rows[0].size) return rows[0].microseconds;
    for (rows[1..], rows[0 .. rows.len - 1]) |upper, lower| {
        assert(lower.size < upper.size);
        if (size > upper.size) continue;
        const along: f64 = @floatFromInt(size - lower.size);
        const span: f64 = @floatFromInt(upper.size - lower.size);
        const time = lower.microseconds + (upper.microseconds - lower.microseconds) * (along / span);
        // At the upper row the sum may round past it.
        return std.math.clamp(time, @min(lower.microseconds, upper.microseconds), @max(lower.microseconds, upper.microseconds));
    }
    return null;
}

/// The measured gain at exactly `threads` threads, or 1 when no row says:
/// a gain nobody measured is not assumed.
pub fn threadGain(rows: []const ScalingRow, threads: u32) f64 {
    assert(threads >= 1);
    for (rows) |row| if (row.threads == threads) {
        assert(row.gain > 0);
        return row.gain;
    };
    return 1;
}

/// Host microseconds of one evaluation pass of one lane on `threads`
/// threads: every model's price, measured or fallback (`evaluateBasis`).
pub fn hostEvaluate(host: *const Host, features: *const Features, threads: u32) f64 {
    var total: f64 = 0;
    for (features.models) |*model| {
        const price = modelPrice(host, model);
        total += price.microseconds / threadGain(price.scaling, threads);
    }
    assert(total >= 0);
    return total;
}

/// The weakest basis among the prices `hostEvaluate` sums.
pub fn evaluateBasis(host: *const Host, features: *const Features) Basis {
    var weakest: Basis = .measured;
    for (features.models) |*model| {
        const basis = modelPrice(host, model).basis;
        if (@backingInt(basis) > @backingInt(weakest)) weakest = basis;
    }
    return weakest;
}

/// Host microseconds of one refactor of one lane on `threads` threads, by
/// its entries and pairs, or on its lane plan where the plan's order has one
/// and the host the rows. Null when the host's factor was not measured.
pub fn hostFactor(host: *const Host, features: *const Features, threads: u32) ?f64 {
    const pair = pairPrice(host) orelse return null;
    const price: FactorPrice = .{
        .entry = valueOr(host.factor.nanoseconds_per_entry, 0),
        .pair = pair,
        .lane_operation = valueOr(host.factor.nanoseconds_per_lane_operation, 0),
        .lane_unknown = valueOr(host.factor.nanoseconds_per_lane_unknown, 0),
    };
    const on_lanes = features.factor_in_lanes and price.lane_operation > 0 and price.lane_unknown > 0;
    const nanoseconds = if (on_lanes) price.lanes(features.lane_operations, features.unknowns) else price.columns(features.factor_nonzeros, features.factor_pairs);
    const time = nanoseconds * 1e-3 / threadGain(host.factor.scaling, threads);
    assert(time >= 0);
    return time;
}

/// Host microseconds of the arithmetic of one refactor alone, its pairs at
/// the pair price: what a tool adds to a time that has the visits in it.
/// Null when that price is unknown.
pub fn hostPairs(host: *const Host, features: *const Features, threads: u32) ?f64 {
    const pair = pairPrice(host) orelse return null;
    return pair * toFloat(features.factor_pairs) * 1e-3 / threadGain(host.factor.scaling, threads);
}

/// Host microseconds of the forward and backward solve of one right-hand
/// side, by the factor's entries: at their own price, or at the pair price
/// where the host has none. Null when that price is unknown.
pub fn hostSolve(host: *const Host, features: *const Features) ?f64 {
    const price = host.factor.nanoseconds_per_solve_entry orelse host.factor.nanoseconds_per_pair orelse return null;
    assert(price.value > 0);
    const pairs: f64 = @floatFromInt(features.factor_nonzeros);
    return pairs * price.value * 1e-3;
}

/// The thread count that makes one pass plus one refactor cheapest on the
/// host, among 1 and the counts the scaling rows measured, never above the
/// host's cores. A factor with a scaling row and no pair price cannot be
/// weighed, so it only breaks ties, towards the larger gain. With no scaling row for this
/// circuit the answer is one thread, unmeasured.
pub fn bestThreads(host: *const Host, features: *const Features) Threads {
    var best: Threads = .{ .count = 1, .measured = false };
    // Few machine files have a scaling row; without one no price is looked up among the rows.
    const scales = for (host.models) |rows| {
        if (rows.scaling.len > 0) break true;
    } else host.factor.scaling.len > 0;
    if (!scales) return best;
    var best_cost = threadCost(host, features, 1);
    for (features.models) |*model| {
        for (modelPrice(host, model).scaling) |row| considerThreads(host, features, row.threads, &best, &best_cost);
    }
    for (host.factor.scaling) |row| considerThreads(host, features, row.threads, &best, &best_cost);
    assert(best.count >= 1);
    return best;
}

/// The model the host spends most of an evaluation pass in, by its price
/// on one thread; null for a circuit without devices.
pub fn bindingModel(host: *const Host, features: *const Features) ?*const ModelCount {
    var dearest: f64 = 0;
    var binding: ?*const ModelCount = null;
    for (features.models) |*model| {
        const time = modelPrice(host, model).microseconds;
        assert(time > 0);
        if (time <= dearest) continue;
        dearest = time;
        binding = model;
    }
    return binding;
}

/// The SIMD width `model` ran fastest at on this host, from its own rows
/// alone: another path's width says nothing of it. Null when no row says.
pub fn modelWidth(host: *const Host, model: *const ModelCount) ?exec.Width {
    const rows = hostModel(host, model.kernel) orelse return null;
    return if (rows.width) |known| known.value else null;
}

// ---- private ----

/// Nanoseconds of a pair; 0 where the calibration's fit left its entries the
/// whole of a factor's time, as a disturbed one may; null where nobody measured a factor.
fn pairPrice(host: *const Host) ?f64 {
    if (host.factor.nanoseconds_per_pair) |price| return price.value;
    return if (host.factor.nanoseconds_per_entry != null) 0 else null;
}

fn hostModel(host: *const Host, kernel: []const u8) ?*const machine.HostModel {
    for (host.models) |*model| if (std.mem.eql(u8, model.kernel, kernel)) return model;
    return null;
}

/// The time of the nearest of `rows`, in proportion to `size`.
/// Asserts that there is a row and that `size` lies outside them.
fn inProportion(rows: []const TimeRow, size: u64) f64 {
    const nearest = if (size < rows[0].size) rows[0] else rows[rows.len - 1];
    assert(size < rows[0].size or size > nearest.size);
    return nearest.microseconds * toFloat(size) / toFloat(nearest.size);
}

fn threadCost(host: *const Host, features: *const Features, threads: u32) ThreadCost {
    var total: ThreadCost = .{ .priced = 0, .unpriced_gain = 0 };
    if (features.factor_pairs > 0) {
        if (hostFactor(host, features, threads)) |factor| total.priced += factor else total.unpriced_gain += threadGain(host.factor.scaling, threads);
    }
    total.priced += hostEvaluate(host, features, threads);
    assert(total.priced >= 0);
    return total;
}

/// Takes `threads` as the best count when the host has that many cores and
/// it is cheaper: less priced time, or as much with more gain on a factor
/// no pair price weighs. A full tie keeps the smaller count.
fn considerThreads(host: *const Host, features: *const Features, threads: u32, best: *Threads, best_cost: *ThreadCost) void {
    assert(threads >= 1);
    assert(best.count >= 1);
    if (host.cores) |cores| if (threads > cores.value) return;
    const candidate = threadCost(host, features, threads);
    best.measured = true;
    if (candidate.priced > best_cost.priced) return;
    if (candidate.priced == best_cost.priced) {
        if (candidate.unpriced_gain < best_cost.unpriced_gain) return;
        if (candidate.unpriced_gain == best_cost.unpriced_gain and threads >= best.count) return;
    }
    best.count = threads;
    best_cost.* = candidate;
}

fn valueOr(known: ?machine.Known(f64), otherwise: f64) f64 {
    return if (known) |row| row.value else otherwise;
}

fn toFloat(count: u64) f64 {
    return @floatFromInt(count);
}

// ---- tests ----

const rows_fixture = [_]TimeRow{
    .{ .size = 64, .microseconds = 6.4, .evidence = .measured },
    .{ .size = 1024, .microseconds = 70.4, .evidence = .measured },
    .{ .size = 16384, .microseconds = 1094.4, .evidence = .measured },
};

test "a factor whose fit left nothing to its pairs is priced by its entries, one nobody measured not at all" {
    // Oracle: hand arithmetic, 300 entries at 4 ns; and the rule that a price nobody measured is absent.
    // A disturbed calibration gives the entries everything (`calibrate.fit.two`), and the pairs' row is then missing.
    var features: Features = .{ .family = .transient, .unknowns = 50, .jacobian_nonzeros = 200, .factor_nonzeros = 300, .factor_pairs = 1000, .models = &.{} };
    features.factor_in_lanes = false;
    const entries_alone: Host = .{ .name = "test", .factor = .{ .nanoseconds_per_entry = .{ .value = 4, .evidence = .measured } } };
    try std.testing.expectApproxEqRel(@as(f64, 1.2), hostFactor(&entries_alone, &features, 1).?, 1e-12);
    try std.testing.expectEqual(@as(?f64, 0), hostPairs(&entries_alone, &features, 1));
    const unmeasured: Host = .{ .name = "test" };
    try std.testing.expectEqual(@as(?f64, null), hostFactor(&unmeasured, &features, 1));
    try std.testing.expectEqual(@as(?f64, null), hostPairs(&unmeasured, &features, 1));
}

test interpolate {
    // Oracle: hand arithmetic. Between 64 and 1,024 the line rises 64 us over 960 instances,
    // so 544 instances are 6.4 + 32 = 38.4 us; outside 64 to 16,384 there is no price.
    try std.testing.expectEqual(@as(?f64, 6.4), interpolate(&rows_fixture, 64));
    try std.testing.expectApproxEqRel(@as(f64, 38.4), interpolate(&rows_fixture, 544).?, 1e-12);
    try std.testing.expectEqual(@as(?f64, 70.4), interpolate(&rows_fixture, 1024));
    try std.testing.expectApproxEqRel(@as(f64, 582.4), interpolate(&rows_fixture, 8704).?, 1e-12);
    try std.testing.expectEqual(@as(?f64, 1094.4), interpolate(&rows_fixture, 16384));
    try std.testing.expectEqual(@as(?f64, null), interpolate(&rows_fixture, 63));
    try std.testing.expectEqual(@as(?f64, null), interpolate(&rows_fixture, 16385));
    try std.testing.expectEqual(@as(?f64, null), interpolate(&.{}, 64));
    try std.testing.expectEqual(@as(?f64, 6.4), interpolate(rows_fixture[0..1], 64));
    try std.testing.expectEqual(@as(?f64, null), interpolate(rows_fixture[0..1], 65));
    // The rows themselves: 1.06 + (7.29 - 1.06) rounds to one place past 7.29.
    const rising = [_]TimeRow{ .{ .size = 1, .microseconds = 1.06, .evidence = .measured }, .{ .size = 3, .microseconds = 7.29, .evidence = .measured } };
    for (rising) |row| try std.testing.expectEqual(row.microseconds, interpolate(&rising, row.size).?);
}

const host_fixture: Host = .{
    .name = "fixture host",
    .cores = .{ .value = 8, .evidence = .measured },
    .factor = .{
        .nanoseconds_per_pair = .{ .value = 0.5, .evidence = .measured },
        .width = .{ .value = .w2, .evidence = .measured },
        .scaling = &.{.{ .threads = 8, .gain = 4, .evidence = .measured }},
    },
    .models = &.{
        .{
            .kernel = "heavy",
            .width = .{ .value = .w4, .evidence = .measured },
            .evaluate = &rows_fixture,
            .scaling = &.{
                .{ .threads = 8, .gain = 3.2, .evidence = .measured },
                .{ .threads = 16, .gain = 3.2, .evidence = .measured },
            },
        },
        .{ .kernel = "cheap", .evaluate = &.{.{ .size = 100, .microseconds = 2, .evidence = .measured }} },
    },
};

const features_fixture: Features = .{
    .family = .transient,
    .unknowns = 2_000,
    .jacobian_nonzeros = 12_000,
    .factor_nonzeros = 40_000,
    .factor_pairs = 200_000,
    .models = &.{ .{ .kernel = "heavy", .instances = 1024 }, .{ .kernel = "cheap", .instances = 100 } },
};

test "host prices are rows times counts, and a missing pair price is no price" {
    // Oracle: hand arithmetic. Evaluation: 70.4 + 2 = 72.4 us on one thread; on eight the
    // heavy model gains 3.2 and the cheap one nothing: 22 + 2 = 24 us. Factor: 200,000 pairs
    // at 0.5 ns are 100 us, 25 us at a gain of 4. Solve: 40,000 pairs are 20 us.
    try std.testing.expectApproxEqRel(@as(f64, 72.4), hostEvaluate(&host_fixture, &features_fixture, 1), 1e-12);
    try std.testing.expectApproxEqRel(@as(f64, 24), hostEvaluate(&host_fixture, &features_fixture, 8), 1e-12);
    try std.testing.expectApproxEqRel(@as(f64, 100), hostFactor(&host_fixture, &features_fixture, 1).?, 1e-12);
    try std.testing.expectApproxEqRel(@as(f64, 25), hostFactor(&host_fixture, &features_fixture, 8).?, 1e-12);
    try std.testing.expectApproxEqRel(@as(f64, 20), hostSolve(&host_fixture, &features_fixture).?, 1e-12);

    // With a price an entry: 40,000 at 4 ns are 160 us beside the pairs' 100, and the solve
    // at 2 ns 80. On a lane plan of 30,000 operations at 1 ns and 2,000 unknowns at 5: 40 us,
    // where the plan's order is one and the host has both rows.
    var host_both = host_fixture;
    host_both.factor.nanoseconds_per_entry = .{ .value = 4, .evidence = .measured };
    host_both.factor.nanoseconds_per_solve_entry = .{ .value = 2, .evidence = .measured };
    try std.testing.expectApproxEqRel(@as(f64, 260), hostFactor(&host_both, &features_fixture, 1).?, 1e-12);
    try std.testing.expectApproxEqRel(@as(f64, 100), hostPairs(&host_both, &features_fixture, 1).?, 1e-12);
    try std.testing.expectApproxEqRel(@as(f64, 80), hostSolve(&host_both, &features_fixture).?, 1e-12);
    var features_lanes = features_fixture;
    features_lanes.lane_operations = 30_000;
    features_lanes.factor_in_lanes = true;
    try std.testing.expectApproxEqRel(@as(f64, 260), hostFactor(&host_both, &features_lanes, 1).?, 1e-12);
    host_both.factor.nanoseconds_per_lane_operation = .{ .value = 1, .evidence = .measured };
    host_both.factor.nanoseconds_per_lane_unknown = .{ .value = 5, .evidence = .measured };
    try std.testing.expectApproxEqRel(@as(f64, 40), hostFactor(&host_both, &features_lanes, 1).?, 1e-12);

    const bare: Host = .{ .name = "bare" };
    try std.testing.expectEqual(@as(?f64, null), hostFactor(&bare, &features_fixture, 1));
    try std.testing.expectEqual(@as(?f64, null), hostSolve(&bare, &features_fixture));
}

test bestThreads {
    // Oracle: hand arithmetic on the fixture. One thread costs 72.4 + 100 = 172.4 us and
    // eight cost 24 + 25 = 49; sixteen are past the eight cores. With no scaling row the
    // answer is one thread, unmeasured.
    try std.testing.expectEqual(Threads{ .count = 8, .measured = true }, bestThreads(&host_fixture, &features_fixture));
    var cheap_only = features_fixture;
    cheap_only.models = features_fixture.models[1..];
    cheap_only.factor_pairs = 0;
    try std.testing.expectEqual(Threads{ .count = 1, .measured = true }, bestThreads(&host_fixture, &cheap_only));
    const bare: Host = .{ .name = "bare" };
    try std.testing.expectEqual(Threads{ .count = 1, .measured = false }, bestThreads(&bare, &features_fixture));

    // A model with a gain and no time row has its fallback price, which the gain divides.
    const gain_only: Host = .{ .name = "gain only", .models = &.{
        .{ .kernel = "heavy", .scaling = &.{.{ .threads = 8, .gain = 3.3, .evidence = .espice_measured }} },
    } };
    try std.testing.expectEqual(Threads{ .count = 8, .measured = true }, bestThreads(&gain_only, &features_fixture));

    // So does a factor with a gain and no pair price, but only when there is a factor.
    const factor_gain_only: Host = .{ .name = "factor gain only", .factor = .{
        .scaling = &.{.{ .threads = 4, .gain = 3, .evidence = .measured }},
    } };
    try std.testing.expectEqual(Threads{ .count = 4, .measured = true }, bestThreads(&factor_gain_only, &features_fixture));
    var no_factor = features_fixture;
    no_factor.factor_pairs = 0;
    try std.testing.expectEqual(Threads{ .count = 1, .measured = true }, bestThreads(&factor_gain_only, &no_factor));
}

test modelPrice {
    // Oracle: hand arithmetic. The fixture's heavy model ends at 16,384 instances in 1,094.4 us
    // and starts at 64 in 6.4: twice the last is 2,188.8, a quarter of the first 1.6. A kernel of
    // it without a row costs what the model does, 70.4 us at 1,024. One nobody measured, 10
    // instances of 30 outputs: 0.6 us in lanes at 2 ns, 2.4 us alone at 8; uncounted, 20 outputs.
    const Case = struct { model: ModelCount, microseconds: f64, basis: Basis };
    for ([_]Case{
        .{ .model = .{ .kernel = "heavy", .instances = 1024 }, .microseconds = 70.4, .basis = .measured },
        .{ .model = .{ .kernel = "heavy", .instances = 32768 }, .microseconds = 2188.8, .basis = .nearest_row },
        .{ .model = .{ .kernel = "heavy", .instances = 16 }, .microseconds = 1.6, .basis = .nearest_row },
        .{ .model = .{ .kernel = "heavy_shape", .instances = 1024, .model = "heavy" }, .microseconds = 70.4, .basis = .model_row },
        .{ .model = .{ .kernel = "unmeasured", .instances = 10, .outputs = 30 }, .microseconds = 0.6, .basis = .class_default },
        .{ .model = .{ .kernel = "unmeasured", .instances = 10, .outputs = 30, .in_lanes = false }, .microseconds = 2.4, .basis = .class_default },
        .{ .model = .{ .kernel = "uncounted", .instances = 10 }, .microseconds = 0.4, .basis = .class_default },
    }) |case| {
        const price = modelPrice(&host_fixture, &case.model);
        try std.testing.expectApproxEqRel(case.microseconds, price.microseconds, 1e-12);
        try std.testing.expectEqual(case.basis, price.basis);
    }
    var mixed = features_fixture;
    try std.testing.expectEqual(Basis.measured, evaluateBasis(&host_fixture, &mixed));
    mixed.models = &.{ features_fixture.models[0], .{ .kernel = "heavy_shape", .instances = 1024, .model = "heavy" } };
    try std.testing.expectEqual(Basis.model_row, evaluateBasis(&host_fixture, &mixed));
}

test bindingModel {
    // Oracle: by hand. The heavy model's 70.4 us are more than the cheap one's 2; a kernel
    // without a row binds at its model's price, and takes no width from that model's row.
    try std.testing.expectEqualStrings("heavy", bindingModel(&host_fixture, &features_fixture).?.kernel);
    try std.testing.expectEqual(@as(?exec.Width, .w4), modelWidth(&host_fixture, &features_fixture.models[0]));
    try std.testing.expectEqual(@as(?exec.Width, null), modelWidth(&host_fixture, &features_fixture.models[1]));
    var shaped = features_fixture;
    shaped.models = &.{ .{ .kernel = "cheap", .instances = 100 }, .{ .kernel = "heavy_shape", .instances = 1024, .model = "heavy" } };
    try std.testing.expectEqualStrings("heavy_shape", bindingModel(&host_fixture, &shaped).?.kernel);
    try std.testing.expectEqual(@as(?exec.Width, null), modelWidth(&host_fixture, bindingModel(&host_fixture, &shaped).?));
    shaped.models = &.{};
    try std.testing.expectEqual(@as(?*const ModelCount, null), bindingModel(&host_fixture, &shaped));
}

