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
//!     - `pub fn land(steps: *Steps, gpa: Allocator, count: u32) Allocator.Error!void`, `pub fn halved(steps: *const Steps, gpa: Allocator) Allocator.Error!Steps`
//! - `pub const Care = struct`: how finely a period is walked.
//! - `pub fn walk(gpa: Allocator, context: anytype, flow: anytype, start: []f64, length: f64, care: Care, steps: *Steps) Allocator.Error!bool`
//! - `pub fn serve(gpa: Allocator, context: anytype, flow: anytype, serves: []bool) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const probe = @import("probe");
const integrate = @import("integrate");
const events = @import("events");
const clock = integrate.clock;
const laneIndex = @import("core").lanes.laneIndex;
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

/// How finely a period is walked: its longest step, as a share of it, and the `trtol` its steps are tested with (`policy.bounds`).
pub const Care = struct { longest: f64, trtol: f64 };

/// The points behind a step's end that its test reads.
const reach = 3;

/// Runs one period of `length` seconds from `start`, which becomes its end, on `flow`, whose own steps and grid are not asked, with `care`. What steps it
/// took is left in `steps`. False where a step could be no shorter and had no answer.
/// Errors: `OutOfMemory`. Asserts a flow of one lane without a map.
pub fn walk(gpa: Allocator, context: anytype, flow: anytype, start: []f64, length: f64, care: Care, steps: *Steps) Allocator.Error!bool {
    const site = context.site;
    const n = start.len;
    assert(flow.lane_count == 1 and flow.map == null);
    var accuracy = context.accuracy;
    accuracy.trtol = care.trtol;
    const longest = care.longest * length;
    // Not a deck's own grid (SC28): these steps are tested more tightly already, and with its test and its guess converters leave their 1% (P36).
    const lane: clock.Lane = .{ .end = length, .print_step = longest, .grid = .of(longest), .kind = .ngspice, .method = .trapezoid };
    var starts: [2]u32 = undefined;
    const gathered = try events.breakpoints.gather(gpa, context.circuit, &.{.{ .end = length, .merge = lane.grid.merge, .held = flow.held[0], .steady = true }}, &starts);
    defer gpa.free(gathered);
    const corners = gathered[0..starts[1]];
    var past: integrate.past.Past = try .init(gpa, @intCast(n), 1);
    defer past.deinit(gpa);
    steps.places.clearRetainingCapacity();
    steps.opening.clearRetainingCapacity();
    try steps.places.append(gpa, 0);
    try steps.opening.append(gpa, false);
    flow.begin(context, start);
    // Nothing is known of the time before the start: the charges are taken to have come on the line that they leave on.
    for (past.at[1], past.at[2], past.at[3], past.rates[1], flow.charges[0], flow.rate) |*last, *before, *older, *rate, charge, slope| {
        last.*, before.*, older.*, rate.* = .{ charge, charge - longest * slope, charge - 2 * longest * slope, slope };
    }
    const before = try gpa.dupe(f64, start);
    defer gpa.free(before);
    var state: clock.State = .init(lane, corners[0]);
    while (state.status == .running) {
        const attempt, const weights = clock.propose(lane, corners, state);
        flow.weighAs(context, &.{weights.current});
        flow.times[0] = attempt.target;
        flow.stampSources(context, site);
        integrate.companion.history(context.pool, context.width, .{ &[1]f64{weights.previous}, &[1]f64{weights.before}, &[1]f64{weights.slope} }, past.reads(), flow.history);
        flow.limit = clock.iterations(state.patient, context.accuracy);
        flow.failed[0] = false;
        // Foretold on the line through the last two points, as a transient's are; at first there is one.
        for (flow.rhs, start, before) |*value, last, older| value.* = last + weights.predict * (last - older);
        const judged = try flow.arrive(gpa, context, weights.predict != 0);
        @memcpy(past.at[0], flow.charges[1]);
        past.rate(&.{weights.current}, flow.history, context.pool, context.width);
        const history: integrate.policy.History = .{ .charges = &past.at, .rates = &past.rates, .steps = .{ &.{attempt.step}, &.{attempt.taken}, &.{attempt.taken_before} }, .lane_count = 1 };
        const order = state.order;
        var bounds: [2][1]f64 = @splat(.{0});
        integrate.policy.bounds(.trapezoid, &.{order}, history, accuracy, &bounds[0], context.pool, context.width);
        if (order == 1) integrate.policy.bounds(.trapezoid, null, history, accuracy, &bounds[1], context.pool, context.width);
        state, const result = clock.verdict(lane, corners, attempt, .{ .converged = !flow.failed[0], .bound = bounds[0][0], .promoted = bounds[1][0] });
        const stands = result == .accepted;
        past.accept(&.{stands});
        if (stands) {
            @memcpy(before, start);
            @memcpy(start, flow.x[0..n]);
        } else @memcpy(flow.x[0..n], start);
        probe.end(judged, site.io, site.ledger, site.worker, site.query, .step_control, 1);
        if (!stands) continue;
        flow.commit(context);
        try steps.places.append(gpa, state.time / length);
        try steps.opening.append(gpa, order == 1);
    }
    steps.places.items[steps.places.items.len - 1] = 1;
    return state.status == .done;
}

/// Whether the equal steps of each lane's last period on `flow` would stand in a transient: its own test of the charges (`policy.bounds`),
/// from the third step on, into `serves`. Every step of a period is a lane of one test. Errors: `OutOfMemory`. Asserts a flow of equal steps with its map.
pub fn serve(gpa: Allocator, context: anytype, flow: anytype, serves: []bool) Allocator.Error!void {
    const map = &flow.map.?;
    const plane = flow.rate.len;
    const lanes = flow.lane_count;
    const points = @as(usize, flow.steps) + 1;
    assert(flow.grid.isEven() and serves.len == lanes);
    const site = context.site;
    const judged = probe.begin(site.io, site.ledger);
    defer probe.end(judged, site.io, site.ledger, site.worker, site.query, .step_control, flow.steps);
    const rows = std.mem.countScalar(bool, flow.charge_rows, true);
    const size = rows * points;
    const memory = try gpa.alloc(f64, size + reach + 2 * points);
    defer gpa.free(memory);
    // A row's charge at every point of the period, one behind the other, and behind the last row's the numbers that no step is judged by.
    const charges, const step, const bound = .{ memory[0 .. size + reach], memory[size + reach ..][0..points], memory[size + reach + points ..] };
    @memset(charges[size..], 0);
    for (serves, flow.lengths, 0..) |*stands, length, lane| {
        var next: usize = 0;
        for (flow.charge_rows, 0..) |has, row| if (has) {
            const at = laneIndex(row, lane, lanes);
            const own = charges[next..][0..points];
            own[0] = map.started[at];
            // The first step has two solves.
            var sum = own[0] + map.changes[at];
            for (own[1..], 1..) |*charge, solve| {
                sum += map.changes[solve * plane + at];
                charge.* = sum;
            }
            next += points;
        };
        @memset(step, length / @as(f64, @floatFromInt(flow.steps)));
        // Lane `l` is the step to point `l + reach`: `k` points back is the same plane, `k` entries on.
        var back: [reach + 1][]const f64 = undefined;
        for (&back, 0..) |*one, k| one.* = charges[reach - k ..][0..size];
        integrate.policy.bounds(.trapezoid, null, .{ .charges = &back, .rates = null, .steps = .{ step, step, step }, .lane_count = @intCast(points) }, context.accuracy, bound, context.pool, context.width);
        stands.* = for (bound[0..points -| reach]) |allowed| {
            if (!(allowed > 0.9 * step[0])) break false;
        } else true;
    }
}
