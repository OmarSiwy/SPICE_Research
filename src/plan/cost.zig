//! The cost model: machine rows and problem features in, microseconds out,
//! or null where a row is missing. Every price is a measured row times a
//! count, taken at the term that binds; no peak rate enters. Nothing is
//! extrapolated: a size outside a row list's range has no price, and the
//! caller keeps that work on the host. No function here reads a clock, a
//! file or a global.
//! Cites: build brief 4.9 ("Price from measured rows and the binding term",
//! "max(single-call time, W x F x price)"); ESpice `src/analysis/price.zig`
//! and `lu_price.zig` on `development`, and `docs/perf_research/08-placement.md`
//! section 2 (docs/PROVENANCE.md).
//!
//! Contents:
//! - `pub const margin: f64`: how far a card must beat the host.
//! - `pub const factor_kernel_form`: the memory form this build's batched factor kernel uses.
//! - `pub const default_nanoseconds_per_output`: the price of a model nobody measured.
//!     - `pub const in_lanes`, `alone`: by how it is evaluated.
//! - `pub const ModelPrice = struct`, `pub fn modelPrice(host: *const Host, model: *const ModelCount) ModelPrice`
//! - `pub const CardPrice = struct`, `pub fn cardModelPrice(card: *const Card, model: *const ModelCount, instances: u64) ?CardPrice`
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
//! - `pub const BothSides = struct`, `pub fn evaluateBothSides(...) ?BothSides`
//! - `pub const FactorCosts = struct`, `pub fn factorCosts(card: *const Card, features: *const Features) ?FactorCosts`
//! - `pub fn cardFactor(card: *const Card, features: *const Features, lanes: u32) ?f64`
//! - `pub fn busMicroseconds(bytes: u64, gigabytes_per_second: f64) f64`
//! - `pub const LanePrice = struct`, `pub fn lanePrice(card: *const Card, family: Family, lanes: u32) ?LanePrice`

const std = @import("std");
const assert = std.debug.assert;
const exec = @import("exec");
const machine = @import("machine.zig");
const describing = @import("features.zig");
const Basis = @import("plan.zig").Basis;
const FactorPrice = @import("factor_price.zig").FactorPrice;
const Host = machine.Host;
const Card = machine.Card;
const TimeRow = machine.TimeRow;
const ScalingRow = machine.ScalingRow;
const Features = describing.Features;
const Family = describing.Family;
const ModelCount = describing.ModelCount;

/// M: a card takes work only when the host time it replaces exceeds the
/// card's time by this factor. 1.3 is the run-to-run wander ESpice measured
/// on its walls, so a win inside it is a tie, and a tie stays on the host.
pub const margin: f64 = 1.3;

/// The memory form of this build's batched factor kernel: the key of the
/// pair-lane row that prices it. The 24-byte form is the one measured on
/// cards; whoever builds the kernel in another form changes this with it.
pub const factor_kernel_form: machine.KernelForm = .bytes_24;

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

/// One evaluation pass priced on both sides, over the models both sides
/// have rows for.
pub const BothSides = struct {
    /// Host microseconds per pass of one lane, at the thread count asked for.
    host: f64,
    /// Card microseconds per pass of the whole batch beyond the fixed cost of the round trip.
    card_kernels: f64,
    /// Models priced. The others stay on the host either way and are left out of both sums.
    priced: u32,
};

/// One refactor with both solves on each side, and the price of moving a pivot epoch.
pub const FactorCosts = struct {
    /// Host microseconds on one thread.
    host: f64,
    /// Microseconds of one card call.
    card: f64,
    /// Microseconds paid once per pivot epoch that moves.
    build: f64,
};

/// A lane family's whole batch on each side, from measured lane rows.
pub const LanePrice = struct {
    card_seconds: f64,
    host_seconds: f64,
    /// The part of the card path that runs on the host, where the rows carry it.
    host_part_seconds: ?f64,
};

/// One evaluation pass of one lane's instances of `model` on `card`, the
/// round trip included, and what it rests on; `covers` says whether it is
/// the whole pass or a floor under it. Null where the card has no row of
/// this very kernel: no other row stands in on a card.
pub const CardPrice = struct { microseconds: f64, basis: Basis, covers: machine.Coverage };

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

/// The price of `instances` of `model`, instances times lanes, on `card`.
/// Asserts that there is an instance.
pub fn cardModelPrice(card: *const Card, model: *const ModelCount, instances: u64) ?CardPrice {
    assert(instances >= 1);
    const rows = cardModel(card, model.kernel) orelse return null;
    if (rows.evaluate.len == 0) return null;
    if (interpolate(rows.evaluate, instances)) |time| return .{ .microseconds = time, .basis = .measured, .covers = rows.covers };
    // A launch costs the same however few the instances, so below the rows the smallest stands.
    const time = if (instances < rows.evaluate[0].size) rows.evaluate[0].microseconds else inProportion(rows.evaluate, instances);
    return .{ .microseconds = time, .basis = .nearest_row, .covers = rows.covers };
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

/// One evaluation pass on the host (one lane, `threads` threads) and on
/// `card` (the whole batch of `lanes` lanes), summed over the models both
/// sides have rows for. Null when `card` has no fixed-cost row or no model
/// is priced on both sides.
pub fn evaluateBothSides(host: *const Host, card: *const Card, features: *const Features, threads: u32, lanes: u32) ?BothSides {
    assert(lanes >= 1);
    const fixed = (card.evaluate_fixed_microseconds orelse return null).value;
    var sides: BothSides = .{ .host = 0, .card_kernels = 0, .priced = 0 };
    for (features.models) |model| {
        const host_rows = hostModel(host, model.kernel) orelse continue;
        const on_host = interpolate(host_rows.evaluate, model.instances) orelse continue;
        const priced = cardModelPrice(card, &model, @as(u64, model.instances) * lanes) orelse continue;
        // Only a whole pass, measured at this size, may move work.
        if (priced.basis != .measured or priced.covers != .pass) continue;
        const on_card = priced.microseconds;
        sides.host += on_host / threadGain(host_rows.scaling, threads);
        sides.card_kernels += @max(0, on_card - fixed);
        sides.priced += 1;
    }
    if (sides.priced == 0) return null;
    assert(sides.priced <= features.models.len);
    return sides;
}

/// The costs of this problem's factor on `card` and on its host, on the
/// line through the two factor rows nearest its thickness (pairs per
/// unknown, by ratio; the earlier row wins a tie). Null with fewer than two
/// rows, two rows of one size, or a factor outside the two rows' sizes.
pub fn factorCosts(card: *const Card, features: *const Features) ?FactorCosts {
    if (features.factor_pairs == 0) return null;
    const wanted = features.pairsPerUnknown();
    var nearest: [2]?*const machine.FactorRow = .{ null, null };
    var distance: [2]f64 = .{ std.math.inf(f64), std.math.inf(f64) };
    for (card.factors) |*row| {
        const thickness = @as(f64, @floatFromInt(row.pairs)) / @as(f64, @floatFromInt(row.unknowns));
        const far = if (thickness > wanted) thickness / wanted else wanted / thickness;
        assert(far >= 1);
        if (far < distance[0]) {
            nearest[1] = nearest[0];
            distance[1] = distance[0];
            nearest[0] = row;
            distance[0] = far;
        } else if (far < distance[1]) {
            nearest[1] = row;
            distance[1] = far;
        }
    }
    const first = nearest[0] orelse return null;
    const second = nearest[1] orelse return null;
    if (first.pairs == second.pairs) return null;
    if (features.factor_pairs < @min(first.pairs, second.pairs)) return null;
    if (features.factor_pairs > @max(first.pairs, second.pairs)) return null;
    const along = (toFloat(features.factor_pairs) - toFloat(first.pairs)) / (toFloat(second.pairs) - toFloat(first.pairs));
    assert(along >= 0);
    assert(along <= 1);
    return .{
        .host = first.host_microseconds + along * (second.host_microseconds - first.host_microseconds),
        .card = first.card_microseconds + along * (second.card_microseconds - first.card_microseconds),
        .build = first.build_microseconds + along * (second.build_microseconds - first.build_microseconds),
    };
}

/// Microseconds of one batched refactor of `lanes` lanes on `card`: the
/// larger of the single-call time and the bytes the lanes move,
/// `lanes x pairs x price of one pair-lane`. Below the knee where the two
/// meet, more lanes are free; past it they cost in proportion. The
/// single-call time is the factor rows' card time, or, without them, the
/// chain: critical-path depth times the latency of one dependent step.
/// Null when the card has neither, or no pair-lane row for this build's
/// kernel form.
pub fn cardFactor(card: *const Card, features: *const Features, lanes: u32) ?f64 {
    assert(lanes >= 1);
    const single_call = if (factorCosts(card, features)) |costs|
        costs.card
    else if (card.chain_step_microseconds) |step|
        toFloat(features.critical_path_depth) * step.value
    else
        return null;
    const pair = for (card.pair_lanes) |row| {
        if (row.form == factor_kernel_form) break row;
    } else return null;
    const by_bytes = toFloat(lanes) * toFloat(features.factor_pairs) * pair.picoseconds * 1e-6;
    assert(by_bytes >= 0);
    return @max(single_call, by_bytes);
}

/// The whole batch of `lanes` lanes of `family` on each side, on the line
/// between the two measured lane rows that bracket `lanes`. Null when the
/// family has no row on `card` or `lanes` lies outside its rows.
pub fn lanePrice(card: *const Card, family: Family, lanes: u32) ?LanePrice {
    var lower: ?*const machine.LaneRow = null;
    for (card.lanes) |*upper| {
        if (upper.family != family) continue;
        defer lower = upper;
        if (lanes > upper.lanes) continue;
        if (lanes == upper.lanes) return .{
            .card_seconds = upper.card_seconds,
            .host_seconds = upper.host_seconds,
            .host_part_seconds = upper.host_part_seconds,
        };
        const below = lower orelse return null;
        assert(below.lanes < lanes);
        assert(lanes < upper.lanes);
        const along = toFloat(lanes - below.lanes) / toFloat(upper.lanes - below.lanes);
        const host_part: ?f64 = if (below.host_part_seconds) |low| (if (upper.host_part_seconds) |high| low + along * (high - low) else null) else null;
        return .{
            .card_seconds = below.card_seconds + along * (upper.card_seconds - below.card_seconds),
            .host_seconds = below.host_seconds + along * (upper.host_seconds - below.host_seconds),
            .host_part_seconds = host_part,
        };
    }
    return null;
}

/// Microseconds to move `bytes` over a pinned bus of `gigabytes_per_second`.
pub fn busMicroseconds(bytes: u64, gigabytes_per_second: f64) f64 {
    assert(gigabytes_per_second > 0);
    return @as(f64, @floatFromInt(bytes)) / (gigabytes_per_second * 1e3);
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

fn cardModel(card: *const Card, kernel: []const u8) ?*const machine.CardModel {
    for (card.models) |*model| if (std.mem.eql(u8, model.kernel, kernel)) return model;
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
    var features: Features = .{ .family = .transient, .unknowns = 50, .devices = 0, .jacobian_nonzeros = 200, .factor_nonzeros = 300, .newton_iterations = 1, .factor_pairs = 1000, .critical_path_depth = 10, .widest_front = 4, .models = &.{} };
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
    .devices = 1_124,
    .jacobian_nonzeros = 12_000,
    .factor_nonzeros = 40_000,
    .newton_iterations = 3,
    .time_steps = 100,
    .factor_pairs = 200_000,
    .critical_path_depth = 300,
    .widest_front = 40,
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

test cardModelPrice {
    // Oracle: the fixture's card rows, and by hand past them. A floor under a pass and a
    // price outside the rows are prices, and move nothing.
    const heavy = &features_fixture.models[0];
    const rows = card_fixture.models[0].evaluate;
    const first = cardModelPrice(&card_fixture, heavy, rows[0].size).?;
    try std.testing.expectEqual(CardPrice{ .microseconds = rows[0].microseconds, .basis = .measured, .covers = .pass }, first);
    const last = rows[rows.len - 1];
    const past = cardModelPrice(&card_fixture, heavy, 2 * last.size).?;
    try std.testing.expectEqual(CardPrice{ .microseconds = 2 * last.microseconds, .basis = .nearest_row, .covers = .pass }, past);
    try std.testing.expectEqual(@as(?CardPrice, null), cardModelPrice(&card_fixture, &.{ .kernel = "heavy_shape", .instances = 1, .model = "heavy" }, 1));
    try std.testing.expect(evaluateBothSides(&host_fixture, &card_fixture, &features_fixture, 1, 1).?.priced > 0);
    var floor = card_fixture;
    floor.models = &.{.{ .kernel = "heavy", .covers = .kernel, .evaluate = card_fixture.models[0].evaluate }};
    try std.testing.expectEqual(@as(?BothSides, null), evaluateBothSides(&host_fixture, &floor, &features_fixture, 1, 1));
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

const card_fixture: Card = .{
    .name = "fixture card",
    .backend = .cuda,
    .evaluate_fixed_microseconds = .{ .value = 40, .evidence = .measured },
    .chain_step_microseconds = .{ .value = 0.5, .evidence = .measured },
    .pair_lanes = &.{.{ .form = .bytes_24, .picoseconds = 10, .evidence = .measured_on_card }},
    .models = &.{.{ .kernel = "heavy", .evaluate = &.{
        .{ .size = 1024, .microseconds = 56, .evidence = .measured },
        .{ .size = 16384, .microseconds = 176, .evidence = .measured },
    } }},
    .factors = &.{
        .{ .unknowns = 10_000, .pairs = 40_000_000, .host_microseconds = 200_000, .card_microseconds = 15_100, .build_microseconds = 480_000, .evidence = .espice_measured },
        .{ .unknowns = 20_000, .pairs = 80_000_000, .host_microseconds = 400_000, .card_microseconds = 30_200, .build_microseconds = 960_000, .evidence = .espice_measured },
        .{ .unknowns = 10_000, .pairs = 1_000_000, .host_microseconds = 5_000, .card_microseconds = 1_500, .build_microseconds = 12_000, .evidence = .espice_measured },
        .{ .unknowns = 20_000, .pairs = 2_000_000, .host_microseconds = 10_000, .card_microseconds = 3_000, .build_microseconds = 24_000, .evidence = .espice_measured },
    },
    .lanes = &.{
        .{ .family = .transient, .lanes = 1024, .card_seconds = 3.4, .host_seconds = 1.8, .evidence = .espice_measured },
        .{ .family = .transient, .lanes = 8192, .card_seconds = 9.5, .host_seconds = 14.6, .host_part_seconds = 2.4, .evidence = .espice_measured },
    },
};

test evaluateBothSides {
    // Oracle: hand arithmetic. Only the heavy model has rows on both sides: 70.4 us on the
    // host, 56 - 40 = 16 us of kernel on the card. At four lanes the card evaluates 4,096
    // instances: 56 + 120 * 3072 / 15360 = 80 us, 40 beyond the fixed cost.
    const single = evaluateBothSides(&host_fixture, &card_fixture, &features_fixture, 1, 1).?;
    try std.testing.expectApproxEqRel(@as(f64, 70.4), single.host, 1e-12);
    try std.testing.expectApproxEqRel(@as(f64, 16), single.card_kernels, 1e-12);
    try std.testing.expectEqual(@as(u32, 1), single.priced);
    const laned = evaluateBothSides(&host_fixture, &card_fixture, &features_fixture, 1, 4).?;
    try std.testing.expectApproxEqRel(@as(f64, 40), laned.card_kernels, 1e-12);

    var cheap_only = features_fixture;
    cheap_only.models = features_fixture.models[1..];
    try std.testing.expectEqual(@as(?BothSides, null), evaluateBothSides(&host_fixture, &card_fixture, &cheap_only, 1, 1));
    var no_fixed = card_fixture;
    no_fixed.evaluate_fixed_microseconds = null;
    try std.testing.expectEqual(@as(?BothSides, null), evaluateBothSides(&host_fixture, &no_fixed, &features_fixture, 1, 1));
}

test factorCosts {
    // Oracle: ESpice's hand-built rows (`lu_price.zig`, `rows_fixture`) and its hand
    // arithmetic: halfway between the two rows of thickness 4,000 (15,000 unknowns, 60M
    // pairs) the host costs 300,000 us on one thread, the card 22,650 and the build 720,000.
    var thick = features_fixture;
    thick.unknowns = 15_000;
    thick.factor_pairs = 60_000_000;
    const costs = factorCosts(&card_fixture, &thick).?;
    try std.testing.expectApproxEqRel(@as(f64, 300_000), costs.host, 1e-12);
    try std.testing.expectApproxEqRel(@as(f64, 22_650), costs.card, 1e-12);
    try std.testing.expectApproxEqRel(@as(f64, 720_000), costs.build, 1e-12);

    // The thin class is priced by its own two rows, not by the thick ones.
    var thin = features_fixture;
    thin.unknowns = 10_000;
    thin.factor_pairs = 1_000_000;
    try std.testing.expectApproxEqRel(@as(f64, 1_500), factorCosts(&card_fixture, &thin).?.card, 1e-12);

    // Past the larger row of its class there is no price, nor with one row, nor with none.
    thick.factor_pairs = 80_000_001;
    try std.testing.expectEqual(@as(?FactorCosts, null), factorCosts(&card_fixture, &thick));
    var one_row = card_fixture;
    one_row.factors = card_fixture.factors[0..1];
    thick.factor_pairs = 40_000_000;
    try std.testing.expectEqual(@as(?FactorCosts, null), factorCosts(&one_row, &thick));
    one_row.factors = &.{};
    try std.testing.expectEqual(@as(?FactorCosts, null), factorCosts(&one_row, &thick));
}

test "cardFactor is flat up to the free lanes and proportional past them" {
    // Oracle: the brief's rule, free lanes = single-call time / (F x price), by hand. With
    // no factor row in range the single call is the chain: 300 steps of 0.5 us = 150 us.
    // One lane moves 200,000 pairs at 10 ps = 2 us, so 75 lanes are free.
    try std.testing.expectApproxEqRel(@as(f64, 150), cardFactor(&card_fixture, &features_fixture, 1).?, 1e-12);
    try std.testing.expectApproxEqRel(@as(f64, 150), cardFactor(&card_fixture, &features_fixture, 75).?, 1e-12);
    try std.testing.expectApproxEqRel(@as(f64, 152), cardFactor(&card_fixture, &features_fixture, 76).?, 1e-12);
    try std.testing.expectApproxEqRel(@as(f64, 2_000), cardFactor(&card_fixture, &features_fixture, 1_000).?, 1e-12);

    var no_pair_row = card_fixture;
    no_pair_row.pair_lanes = &.{.{ .form = .bytes_8, .picoseconds = 3, .evidence = .espice_model }};
    try std.testing.expectEqual(@as(?f64, null), cardFactor(&no_pair_row, &features_fixture, 8));
    var no_single_call = card_fixture;
    no_single_call.chain_step_microseconds = null;
    try std.testing.expectEqual(@as(?f64, null), cardFactor(&no_single_call, &features_fixture, 8));
}

test lanePrice {
    // Oracle: hand arithmetic on the two transient rows. Halfway (4,608 lanes) the card
    // path is 6.45 s and the host path 8.2 s; the host part is known at one row only.
    const at_row = lanePrice(&card_fixture, .transient, 8192).?;
    try std.testing.expectEqual(@as(f64, 9.5), at_row.card_seconds);
    try std.testing.expectEqual(@as(?f64, 2.4), at_row.host_part_seconds);
    const halfway = lanePrice(&card_fixture, .transient, 4608).?;
    try std.testing.expectApproxEqRel(@as(f64, 6.45), halfway.card_seconds, 1e-12);
    try std.testing.expectApproxEqRel(@as(f64, 8.2), halfway.host_seconds, 1e-12);
    try std.testing.expectEqual(@as(?f64, null), halfway.host_part_seconds);
    try std.testing.expectEqual(@as(?LanePrice, null), lanePrice(&card_fixture, .transient, 1023));
    try std.testing.expectEqual(@as(?LanePrice, null), lanePrice(&card_fixture, .transient, 8193));
    try std.testing.expectEqual(@as(?LanePrice, null), lanePrice(&card_fixture, .frequency, 4096));
}
