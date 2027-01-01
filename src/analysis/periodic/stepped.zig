//! One period of the shooting flow on steps of its own lengths, chosen as a
//! transient chooses them: a start, a period and its longest step in; the
//! period's end, and where its points stand and which steps are of order one,
//! out. The steps are the transient's own clock's (`integrate.clock`): they
//! land on the corners that the sources have in the period, are short and
//! backward Euler's behind each, are cut where Newton does not end and where
//! the charges' error asks for it, by the same test. Frozen (`Flow`'s grid)
//! they make the period a smooth function of its start, which steps chosen
//! anew each time would not.
//! Cites: docs/DECISIONS.md P36, T3; Telichevesky, Kundert and White, DAC 1995 (shooting on a transient's steps).
//!
//! Contents:
//! - `pub const Steps = struct`: the steps of a period, as they are taken.
//!     - `pub fn grid(steps: *const Steps) Grid`, `pub fn deinit(steps: *Steps, gpa: Allocator) void`
//! - `pub fn cornersOf(gpa: Allocator, circuit: *const Circuit, held: u32, length: f64) Allocator.Error![]f64`
//! - `pub fn walk(gpa: Allocator, context: anytype, flow: anytype, start: []f64, length: f64, longest: f64, corners: []const f64, steps: *Steps) Allocator.Error!bool`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const integrate = @import("integrate");
const events = @import("events");
const clock = integrate.clock;
const Circuit = core.circuit.Circuit;
const Grid = @import("flow.zig").Grid;

/// The steps of a period, as they are taken.
pub const Steps = struct {
    places: std.ArrayList(f64) = .empty,
    opening: std.ArrayList(bool) = .empty,

    /// As `Flow` reads them; the steps keep it.
    pub fn grid(steps: *const Steps) Grid {
        return .{ .places = steps.places.items, .opening = steps.opening.items };
    }

    /// Puts a point at each of `count` equal parts of the period among them, and takes out those that stand in none of them for a reason: where the steps
    /// are as long as such a part, or so near to an equal point that the rest would be a sliver.
    pub fn land(steps: *Steps, gpa: Allocator, count: u32) Allocator.Error!void {
        const own = steps.grid();
        const last = own.places.len - 1;
        const part = 1 / @as(f64, @floatFromInt(count));
        var made: Steps = .{};
        errdefer made.deinit(gpa);
        var at: usize = 0;
        for (0..@as(usize, count) + 1) |equal| {
            const place = @as(f64, @floatFromInt(equal)) / @as(f64, @floatFromInt(count));
            while (at <= last and own.places[at] < place) : (at += 1) {
                if (at == 0) continue;
                const around = @min(own.shareOf(at), if (at < last) own.shareOf(at + 1) else part);
                const nearest = @min(place - own.places[at], own.places[at] - (place - part));
                if (around > 0.7 * part or nearest < 0.1 * around) continue;
                try made.places.append(gpa, own.places[at]);
                try made.opening.append(gpa, own.opening[at]);
            }
            try made.places.append(gpa, place);
            try made.opening.append(gpa, own.opening[@min(at, last)]);
        }
        steps.deinit(gpa);
        steps.* = made;
    }

    /// Each step cut in two.
    pub fn halved(steps: *const Steps, gpa: Allocator) Allocator.Error!Steps {
        const own = steps.grid();
        var made: Steps = .{};
        errdefer made.deinit(gpa);
        try made.places.append(gpa, 0);
        try made.opening.append(gpa, false);
        for (own.places[1..], own.places[0 .. own.places.len - 1], own.opening[1..]) |place, before, opens| {
            try made.places.appendSlice(gpa, &.{ (before + place) / 2, place });
            try made.opening.appendSlice(gpa, &.{ opens, opens });
        }
        return made;
    }

    /// Frees them with the `gpa` they were taken with.
    pub fn deinit(steps: *Steps, gpa: Allocator) void {
        steps.places.deinit(gpa);
        steps.opening.deinit(gpa);
        steps.* = undefined;
    }
};

/// The times in (0, `length`] where a source of `circuit`, but for the row `held`, has a corner once it repeats, and `length` last. Caller frees.
pub fn cornersOf(gpa: Allocator, circuit: *const Circuit, held: u32, length: f64) Allocator.Error![]f64 {
    var starts: [2]u32 = undefined;
    const list = try events.breakpoints.gather(gpa, circuit, &.{.{ .end = length, .merge = 1e-10 * length, .held = held, .steady = true }}, &starts);
    return gpa.realloc(list, starts[1]);
}

/// Runs one period of `length` seconds from `start`, which becomes its end, on `flow`, whose own steps and grid are not asked: the steps are at most `longest`,
/// land on the `corners` (the last of them `length`), and are left in `steps`. False where a step could be no shorter and had no answer.
/// Errors: `OutOfMemory`. Asserts a flow of one lane without a map.
pub fn walk(gpa: Allocator, context: anytype, flow: anytype, start: []f64, length: f64, longest: f64, corners: []const f64, steps: *Steps) Allocator.Error!bool {
    const site = context.site;
    const n = start.len;
    assert(flow.lane_count == 1 and flow.map == null);
    var accuracy = context.accuracy;
    accuracy.trtol = @min(accuracy.trtol, 1);
    const lane: clock.Lane = .{ .end = length, .print_step = longest, .grid = .of(longest), .kind = .ngspice, .method = .trapezoid };
    var timed: clock.Clock = try .init(gpa, (&lane)[0..1], corners, &.{ 0, @intCast(corners.len) });
    defer timed.deinit(gpa);
    var past: integrate.past.Past = try .init(gpa, @intCast(n), 1);
    defer past.deinit(gpa);
    steps.places.clearRetainingCapacity();
    steps.opening.clearRetainingCapacity();
    try steps.places.append(gpa, 0);
    try steps.opening.append(gpa, false);
    flow.begin(context, start);
    // Nothing is known of the time before the start: the charges are taken to have come on the line that they leave on.
    for (past.at[1], past.at[2], past.at[3], past.rates[1], flow.charges[0], flow.rate) |*q, *before, *older, *rate, charge, slope| {
        q.*, before.*, older.*, rate.* = .{ charge, charge - longest * slope, charge - 2 * longest * slope, slope };
    }
    var columns: [5][1]f64 = undefined;
    const weights: clock.Weights = .{ .current = &columns[0], .previous = &columns[1], .before = &columns[2], .slope = &columns[3], .predict = &columns[4] };
    var bounds: [2][1]f64 = undefined;
    while (timed.running()) {
        timed.attempt(weights);
        const order = timed.column(.order)[0];
        flow.weighAs(context, weights.current);
        flow.times[0] = timed.column(.target)[0];
        flow.stampSources(context, site);
        integrate.companion.history(context.pool, context.width, .{ weights.previous, weights.before, weights.slope }, past.reads(), flow.history);
        flow.limit = clock.iterations(timed.column(.patient)[0], context.accuracy);
        flow.failed[0] = false;
        try flow.arrive(gpa, context, 0);
        const judged = probe.begin(site.io, site.ledger);
        @memcpy(past.at[0], flow.charges[1]);
        past.rate(weights.current, flow.history, context.pool, context.width);
        timed.bounds(&past, accuracy, .{ &bounds[0], &bounds[1] }, context.pool, context.width);
        var result: [1]clock.Result = undefined;
        timed.settle(&.{.{ .converged = !flow.failed[0], .bound = bounds[0][0], .promoted = bounds[1][0] }}, &result);
        const stands = result[0] == .accepted;
        past.accept(&.{stands});
        if (stands) @memcpy(start, flow.x[0..n]) else @memcpy(flow.x[0..n], start);
        probe.end(judged, site.io, site.ledger, site.worker, site.query, .step_control, 1);
        if (!stands) continue;
        flow.commit(context);
        try steps.places.append(gpa, timed.column(.time)[0] / length);
        try steps.opening.append(gpa, order == 1);
    }
    steps.places.items[steps.places.items.len - 1] = 1;
    return timed.column(.status)[0] == .done;
}
