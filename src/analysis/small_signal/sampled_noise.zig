//! The variance noise gives an unknown at one instant of a transient: the
//! recorded points of the run, the instant and the output in; the variance
//! and each white source's share of it out. The circuit is linear about the
//! run, `d(C d)/dt + G d = B w`, quiet at the start. One sweep back from the
//! instant carries the output's sensitivity to every unknown, and what a source
//! adds in an interval is its density times that sensitivity squared: no
//! covariance is held and no sample is drawn. Between two recorded points the
//! run is a line; every one of them is landed on, so a corner of a source
//! is, and no interval joins two slopes. *The step is this sweep's own*: the
//! run's is right for its signal and says nothing of a node that is at rest and
//! whose noise forgets in a picosecond. Each interval is taken whole and in two
//! halves, and is as long as the two agree. *The step's rule* is TR-BDF2 with
//! the noise of its first part put right in its second (DECISIONS TN1): of second order in the
//! variance, and a row without charge, which the trapezoid alone would leave
//! ringing on noise for ever, is forgotten at once.
//! Cites: circuit-sim-by-hand `analyses/05-noise-and-sensitivity-adjoint.md`;
//! Demir, Liu and Sangiovanni-Vincentelli 1996 (noise in the time domain);
//! Bank et al. 1985 (TR-BDF2); docs/DECISIONS.md TN1.
//!
//! Contents:
//! - `pub const Run = struct`: the recorded points of a transient.
//! - `pub const Question = struct`: what is asked of it.
//! - `pub fn variance(comptime T: type, gpa: Allocator, context: anytype, run: Run, question: Question, shares: []f64) Allocator.Error!?f64`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const linearized = @import("linearized.zig");
const noise_sources = @import("noise_sources.zig");
const take = core.take;
const laneIndex = core.lanes.laneIndex;
const sparse_lu = @import("sparse_lu");

/// The recorded points of one transient: each its time, then every unknown.
pub const Run = struct {
    rows: []const f64,
    unknowns: usize,

    fn count(run: Run) usize {
        return run.rows.len / (run.unknowns + 1);
    }

    fn time(run: Run, point: usize) f64 {
        return run.rows[point * (run.unknowns + 1)];
    }

    fn values(run: Run, point: usize) []const f64 {
        return run.rows[point * (run.unknowns + 1) + 1 ..][0..run.unknowns];
    }

    /// The last recorded point before `at`.
    fn before(run: Run, at: f64) usize {
        var low: usize = 0;
        var high = run.count();
        while (high - low > 1) {
            const middle = low + (high - low) / 2;
            if (run.time(middle) < at) low = middle else high = middle;
        }
        return low;
    }
};

/// The variance asked for.
pub const Question = struct {
    output: core.UnknownId,
    /// The node its volts are measured against; `.none` for ground.
    against: core.UnknownId = .none,
    /// Seconds, after the run's first point and not after its last.
    instant: f64,
    /// The error each interval may leave, over what it adds.
    tolerance: f64,
};

/// The three steps of one interval: whole, its second half, its first half.
const Step = struct {
    /// Its share of the interval.
    share: f64,
    /// Its points among `fractions`: its start, its stage and its end.
    start: usize,
    stage: usize,
    end: usize,
    /// The factors' lanes of its stage and its end.
    stage_lane: usize,
    end_lane: usize,
};

/// TR-BDF2's stage, at which both parts have one matrix's weight.
const gamma = 2.0 - std.math.sqrt2;
/// The weight of the stage's charge at the end; the start's is `kept - 1`, taken off.
const kept = 1.0 / (gamma * (2.0 - gamma));
/// The weight of the end's current, in steps.
const closing = (1.0 - gamma) / (2.0 - gamma);

/// Where in an interval its steps' points lie.
const fractions = [_]f64{ 0, gamma / 2.0, 0.5, gamma, (1 + gamma) / 2.0, 1 };
const lanes: u32 = fractions.len;
const whole: Step = .{ .share = 1, .start = 0, .stage = 3, .end = 5, .stage_lane = 0, .end_lane = 1 };
const second: Step = .{ .share = 0.5, .start = 2, .stage = 4, .end = 5, .stage_lane = 2, .end_lane = 3 };
const first: Step = .{ .share = 0.5, .start = 0, .stage = 1, .end = 2, .stage_lane = 4, .end_lane = 5 };

/// The shortest interval, as a share of the recorded step it is in, before the sweep gives up.
const interval_min = 1e-9;
/// A sensitivity this far below the largest there was is not worth its own accuracy: its square is.
const floor_share = 1e-6;

/// The variance of `question.output` at its instant, in the output's unit
/// squared, and each source's share in `shares` (white sources, in
/// `noise_sources` order); null where some factor does not exist, or where no
/// interval is short enough, as at an unknown with no charge, whose white
/// noise has no variance at an instant. Allocates from `gpa` and frees.
/// Errors: `OutOfMemory`. Asserts an instant inside the run and the sizes.
pub fn variance(comptime T: type, gpa: Allocator, context: anytype, run: Run, question: Question, shares: []f64) Allocator.Error!?f64 {
    var sweep: Sweep(T) = try .init(gpa, context, run);
    defer sweep.deinit(gpa);
    assert(question.instant > run.time(0) and question.instant <= run.time(run.count() - 1));
    assert(shares.len == sweep.sources.count);
    @memset(shares, 0);
    const n = run.unknowns;
    @memset(sweep.carried, 0);
    sweep.carried[question.output.index()] = 1;
    if (question.against != .none) sweep.carried[question.against.index()] = -1;
    var largest: f64 = 1;
    var total: f64 = 0;
    var now = question.instant;
    var length = std.math.inf(f64);
    while (now > run.time(0)) {
        const point = run.before(now);
        const reach = now - run.time(point);
        const recorded = run.time(point + 1) - run.time(point);
        // Land on the recorded point rather than leave a sliver before it.
        var h = if (length >= reach) reach else if (2 * length > reach) reach / 2 else length;
        while (true) {
            if (!(h > interval_min * recorded)) return null;
            if (!try sweep.interval(gpa, context, run, point, now, h)) return null;
            const wrong = sweep.disagreement(question.tolerance, total, largest);
            const next = h * std.math.clamp(0.9 * std.math.cbrt(1 / @max(wrong, 1e-9)), 0.1, 4);
            if (wrong <= 1) {
                length = next;
                break;
            }
            h = next;
        }
        for (shares, sweep.halves) |*share, part| {
            share.* += part;
            total += part;
        }
        // The start's sensitivity, by the two halves, is the next interval's end's.
        for (sweep.carried, 0..n) |*value, unknown| {
            value.* = sweep.starts[laneIndex(unknown, 1, 2)];
            largest = @max(largest, @abs(value.*));
        }
        now = if (h == reach) run.time(point) else now - h;
    }
    return total;
}

// ---- private ----

/// What the sweep of one instant works on.
fn Sweep(comptime T: type) type {
    return struct {
        points: linearized.Linearized(T),
        sources: noise_sources.Sources,
        symbolic: *const sparse_lu.Symbolic,
        numeric: sparse_lu.Numeric,
        voltage: []const bool,
        /// The output's sensitivity to each unknown at the interval's end.
        carried: []f64,
        /// `G + C / w` of each lane, on the conductance's pattern.
        matrix: []f64,
        /// The solves' right-hand sides, then their solutions; ground's row is zero.
        solution: []f64,
        /// The solutions of the ends, while the stages are solved for.
        ends: []f64,
        /// The sensitivity to each unknown at the interval's start: by the whole step, by the halves.
        starts: []f64,
        /// Each source's share of the interval, by the whole step and by the halves.
        wholes: []f64,
        halves: []f64,
        values: []f64,
        unknowns: usize,

        const Self = @This();

        fn init(gpa: Allocator, context: anytype, run: Run) Allocator.Error!Self {
            const system = context.system;
            const n: usize = system.unknown_count;
            assert(run.unknowns == n and run.rows.len % (n + 1) == 0);
            const slots: usize = system.conductance.pattern.slotCount();
            var points: linearized.Linearized(T) = try .init(gpa, context.circuit, context.layout, system, lanes);
            errdefer points.deinit(gpa);
            points.stage.leaveRest(context.circuit, context.layout);
            var sources: noise_sources.Sources = try .init(gpa, context.circuit, context.layout, lanes, .white);
            errdefer sources.deinit(gpa);
            var numeric: sparse_lu.Numeric = try .init(gpa, lanes);
            errdefer numeric.deinit(gpa);
            const values = try gpa.alloc(f64, n + slots * lanes + 2 * (n + 1) * lanes + 2 * n + 2 * @as(usize, sources.count));
            var rest = values;
            return .{
                .points = points,
                .sources = sources,
                .symbolic = context.linear.member.sparse_lu.symbolic,
                .numeric = numeric,
                .voltage = system.voltage,
                .carried = take(&rest, n),
                .matrix = take(&rest, slots * lanes),
                .solution = take(&rest, (n + 1) * lanes),
                .ends = take(&rest, (n + 1) * lanes),
                .starts = take(&rest, 2 * n),
                .wholes = take(&rest, sources.count),
                .halves = take(&rest, sources.count),
                .values = values,
                .unknowns = n,
            };
        }

        fn deinit(sweep: *Self, gpa: Allocator) void {
            gpa.free(sweep.values);
            sweep.numeric.deinit(gpa);
            sweep.sources.deinit(gpa);
            sweep.points.deinit(gpa);
        }

        /// Takes the interval of `h` that ends at `now`, after recorded
        /// `point`, whole and in halves; whether every factor exists.
        fn interval(sweep: *Self, gpa: Allocator, context: anytype, run: Run, point: usize, now: f64, h: f64) Allocator.Error!bool {
            const system = context.system;
            const n = sweep.unknowns;
            const from = run.values(point);
            const to = run.values(point + 1);
            const opening = run.time(point);
            const recorded = run.time(point + 1) - opening;
            for (fractions, 0..) |fraction, lane| {
                const along = std.math.clamp((now - h * (1 - fraction) - opening) / recorded, 0, 1);
                for (from, to, 0..) |a, b, unknown| sweep.points.x[laneIndex(unknown, lane, lanes)] = a + along * (b - a);
            }
            sweep.points.evaluate(context.circuit, context.layout, system, context.pool, context.width, context.site);
            const site = context.site;
            const densities = probe.begin(site.io, site.ledger);
            sweep.sources.evaluate(context.circuit, context.layout, sweep.points.x, sweep.points.stage.state.committed, context.pool);
            probe.end(densities, site.io, site.ledger, site.worker, site.query, .evaluate, @as(u64, sweep.sources.count) * lanes);

            // Each lane's matrix: the stage's `C + w G` with `w = gamma h / 2`, the end's with
            // `closing h`, over `w`, which leaves conductances for the pivots' tests.
            const factored = probe.begin(site.io, site.ledger);
            const conductance = sweep.points.conductance();
            const capacitance = sweep.points.capacitance();
            const slots = sweep.matrix.len / lanes;
            var per_weight: [lanes]f64 = undefined;
            for ([_]Step{ whole, second, first }) |step| {
                per_weight[step.stage_lane] = 1 / (gamma / 2.0 * step.share * h);
                per_weight[step.end_lane] = 1 / (closing * step.share * h);
                for ([_][2]usize{ .{ step.stage_lane, step.stage }, .{ step.end_lane, step.end } }) |part| {
                    const lane, const at = part;
                    for (0..slots) |slot| sweep.matrix[laneIndex(slot, lane, lanes)] = conductance[laneIndex(slot, at, lanes)];
                    for (system.capacitance_slots, 0..) |slot, own| sweep.matrix[laneIndex(slot, lane, lanes)] += per_weight[lane] * capacitance[laneIndex(own, at, lanes)];
                }
            }
            const pairs = try sparse_lu.factor(sweep.symbolic, &sweep.numeric, sweep.matrix, .of(context.accuracy), gpa, context.pool, context.width);
            probe.end(factored, site.io, site.ledger, site.worker, site.query, .factor, pairs);
            for (sweep.numeric.singular) |singular| if (singular) return false;

            const solved = probe.begin(site.io, site.ledger);
            @memset(sweep.wholes, 0);
            @memset(sweep.halves, 0);
            // The whole step and the second half side by side, then the first half from where the second began.
            for ([_][]const Step{ &.{ whole, second }, &.{first} }, 0..) |steps, round| {
                @memset(sweep.solution, 0);
                for (steps) |step| for (0..n) |unknown| {
                    sweep.solution[laneIndex(unknown, step.end_lane, lanes)] = per_weight[step.end_lane] * if (round == 0) sweep.carried[unknown] else sweep.starts[laneIndex(unknown, 1, 2)];
                };
                sparse_lu.solveTransposed(&sweep.numeric, sweep.solution[0 .. n * lanes], context.pool, context.width);
                const ends = sweep.ends;
                @memcpy(ends, sweep.solution);
                for (steps) |step| {
                    for (0..n) |unknown| sweep.solution[laneIndex(unknown, step.stage_lane, lanes)] = 0;
                    sweep.addProduct(system, step.stage, kept * per_weight[step.stage_lane], 0, ends, step.end_lane, sweep.solution, step.stage_lane, lanes);
                }
                sparse_lu.solveTransposed(&sweep.numeric, sweep.solution[0 .. n * lanes], context.pool, context.width);
                for (steps, 0..) |step, which| {
                    const into: usize = if (round == 0) which else 1;
                    const length = step.share * h;
                    for (0..n) |unknown| sweep.starts[laneIndex(unknown, into, 2)] = 0;
                    sweep.addProduct(system, step.start, 1 - kept, 0, ends, step.end_lane, sweep.starts, into, 2);
                    sweep.addProduct(system, step.start, 1, -gamma / 2.0 * length, sweep.solution, step.stage_lane, sweep.starts, into, 2);
                    sweep.addShares(step, length, ends, if (into == 0) sweep.wholes else sweep.halves);
                }
            }
            probe.end(solved, site.io, site.ledger, site.worker, site.query, .solve, 4 * lanes);
            return true;
        }

        /// Adds `(c C + g G)' y` at point `at`, `y` lane `from` of `solution`, to lane `into` of `out`.
        /// One product at a time: each reads another pair of lanes, and with the solves they are 8% of a sweep over 1,000 BSIM4.
        fn addProduct(sweep: *const Self, system: *const T.System, at: usize, c: f64, g: f64, solution: []const f64, from: usize, out: []f64, into: usize, out_lanes: usize) void {
            inline for (.{ .{ system.capacitance.pattern, sweep.points.capacitance(), c }, .{ system.conductance.pattern, sweep.points.conductance(), g } }) |part| {
                const pattern = part[0];
                if (part[2] != 0) for (0..sweep.unknowns) |column| {
                    var sum: f64 = 0;
                    for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                        sum += part[1][laneIndex(slot, at, lanes)] * solution[laneIndex(pattern.row_of[slot].index(), from, lanes)];
                    }
                    out[laneIndex(column, into, out_lanes)] += part[2] * sum;
                };
            }
        }

        /// Adds each source's share of one step: white noise held over a part
        /// of `d` seconds has variance `S / (2 d)` there, its density the mean
        /// of the part's two ends'.
        fn addShares(sweep: *const Self, step: Step, length: f64, ends: []const f64, out: []f64) void {
            const sources = &sweep.sources;
            for (out, sources.row, sources.return_row, 0..) |*share, into, from, source| {
                if (sources.follows[source]) continue; // in its source's first row
                if (sources.next[source] != noise_sources.Sources.last) {
                    // One number drawn for the source, times each row's factor as it is at that instant.
                    const early: Gains = .{ .sweep = sweep, .ends = ends, .step = step, .early = true };
                    const late: Gains = .{ .sweep = sweep, .ends = ends, .step = step, .early = false };
                    share.* += gamma * length / 2 * (sources.power(source, step.start, early) + sources.power(source, step.stage, early)) / 2;
                    share.* += (1 - gamma) * length / 2 * (sources.power(source, step.stage, late) + sources.power(source, step.end, late)) / 2;
                    continue;
                }
                const end = ends[laneIndex(into, step.end_lane, lanes)] - ends[laneIndex(from, step.end_lane, lanes)];
                const stage = sweep.solution[laneIndex(into, step.stage_lane, lanes)] - sweep.solution[laneIndex(from, step.stage_lane, lanes)];
                const at_start = sources.density[laneIndex(source, step.start, lanes)];
                const at_stage = sources.density[laneIndex(source, step.stage, lanes)];
                const at_end = sources.density[laneIndex(source, step.end, lanes)];
                const early = stage - (kept - 1) * end;
                share.* += gamma * length / 2 * early * early * (at_start + at_stage) / 2;
                share.* += (1 - gamma) * length / 2 * end * end * (at_stage + at_end) / 2;
            }
        }

        /// What a unit that enters one unknown and leaves another in the early or the late part of `step` leaves at the output.
        const Gains = struct {
            sweep: *const Self,
            ends: []const f64,
            step: Step,
            early: bool,

            pub fn of(gains: Gains, into: u32, from: u32) [2]f64 {
                const end = gains.ends[laneIndex(into, gains.step.end_lane, lanes)] - gains.ends[laneIndex(from, gains.step.end_lane, lanes)];
                if (!gains.early) return .{ end, 0 };
                const solution = gains.sweep.solution;
                const stage = solution[laneIndex(into, gains.step.stage_lane, lanes)] - solution[laneIndex(from, gains.step.stage_lane, lanes)];
                return .{ stage - (kept - 1) * end, 0 };
            }
        };

        /// How far the whole step and the halves disagree, over what is allowed:
        /// in what the interval adds, and in every sensitivity it leaves, against the
        /// largest of its kind (volts are not amperes). The halves err by a third of it.
        fn disagreement(sweep: *const Self, tolerance: f64, total: f64, largest: f64) f64 {
            var added = [2]f64{ 0, 0 };
            for (sweep.wholes, sweep.halves) |a, b| {
                added[0] += a;
                added[1] += b;
            }
            var worst: f64 = 0;
            const allowed = tolerance * @max(added[1], 0.01 * total);
            if (added[0] != added[1]) worst = @abs(added[0] - added[1]) / 3 / allowed;
            for ([_]bool{ true, false }) |kind| {
                var size: f64 = floor_share * largest;
                var apart: f64 = 0;
                for (sweep.voltage, 0..) |is_voltage, unknown| if (is_voltage == kind) {
                    const halves = sweep.starts[laneIndex(unknown, 1, 2)];
                    size = @max(size, @abs(halves));
                    apart = @max(apart, @abs(sweep.starts[laneIndex(unknown, 0, 2)] - halves));
                };
                worst = @max(worst, apart / 3 / (tolerance * size));
            }
            return worst;
        }
    };
}
