//! The report: one case's measurement in, its summary and two texts out. The
//! summary takes the median and the spread of the repeats per region, sets
//! each region beside its two ceilings (the machine file's rate for its own
//! item, and the plan's estimate for the case), and names the weakest
//! region: among the regions that hold at least a tenth of wall time, the
//! one with the largest share of wall time spent above its ceiling (a
//! region with no ceiling counts all its time); when none is above its
//! ceiling, the largest of them. The TSV has
//! one row per region in a fixed order, for a script to diff between
//! commits; the table puts the regions largest first, for a person.
//! Cites: build brief 4.11 ("The report names the weakest region, and
//! weakest is not the same as largest"); the bench builder's brief, item 4;
//! docs/BENCH.md (how to read it).
//!
//! Contents:
//! - `pub const Case = struct`: what the report says of a case beside its numbers.
//! - `pub const Line = struct`: one region of one case.
//!     - `pub fn perItem(line: Line) ?f64`, `pub fn ceiling(line: Line) ?f64`, `pub fn distance(line: Line) ?f64`
//! - `pub const Reading = enum(u8)`: where a region stands against its ceiling.
//! - `pub fn reading(line: Line) Reading`
//! - `pub const at_ceiling_within: f64`: the distance up to which a region counts as at its ceiling.
//! - `pub const weakest_share_min: f64`: the share of wall below which a region is not named weakest.
//! - `pub const Summary = struct`: one case, reduced.
//!     - `pub fn ran(summary: *const Summary) []const Line`
//!     - `pub fn share(summary: Summary, nanoseconds: f64) f64`
//! - `pub fn summarize(measurement: Measurement) Summary`
//! - `pub fn writeTsvHeader(writer: *std.Io.Writer) std.Io.Writer.Error!void`
//! - `pub fn writeTsv(writer: *std.Io.Writer, case: Case, summary: Summary) std.Io.Writer.Error!void`
//! - `pub fn writeTable(writer: *std.Io.Writer, case: Case, measurement: Measurement, summary: Summary) std.Io.Writer.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const probe = @import("probe");
const registry = @import("registry");
const measuring = @import("measure.zig");
const Measurement = measuring.Measurement;
const Region = probe.Region;

/// What the report says of a case beside its numbers: the registry's row.
pub const Case = struct {
    name: []const u8,
    row: []const u8,
    size: []const u8,
    expected: Region,
    evidence: []const u8,
    status: registry.case.Status,
};

/// One region of one case.
pub const Line = struct {
    region: Region,
    calls: u64,
    items: u64,
    /// The median, fastest and slowest of the repeats, in nanoseconds.
    median: u64,
    minimum: u64,
    maximum: u64,
    /// The machine file's time for one item of this region, in nanoseconds, or null.
    rate: ?f64,
    /// The plan's estimate of this region for the whole case, in nanoseconds, or null.
    estimate: ?f64,

    /// Median nanoseconds per item; null when the region counted no items.
    pub fn perItem(line: Line) ?f64 {
        assert(line.minimum <= line.median);
        if (line.items == 0) return null;
        return @as(f64, @floatFromInt(line.median)) / @as(f64, @floatFromInt(line.items));
    }

    /// The time the region would take at its ceiling, in nanoseconds: its
    /// items at the machine file's rate, else the plan's estimate; null
    /// when neither prices it.
    pub fn ceiling(line: Line) ?f64 {
        if (line.rate) |rate| {
            assert(rate > 0);
            return rate * @as(f64, @floatFromInt(line.items));
        }
        if (line.estimate) |estimate| assert(estimate >= 0);
        return line.estimate;
    }

    /// The median over the ceiling: 1 at the ceiling, larger when slower. Null without a ceiling.
    pub fn distance(line: Line) ?f64 {
        const bound = line.ceiling() orelse return null;
        if (bound <= 0) return null;
        return @as(f64, @floatFromInt(line.median)) / bound;
    }
};

/// Where a region stands against its ceiling, and what that says to do.
pub const Reading = enum(u8) {
    /// Within `at_ceiling_within` of it: change the algorithm.
    at_ceiling,
    /// Farther: fix the code.
    far_from_ceiling,
    /// Neither the machine file nor the plan prices it: measure its rate.
    no_ceiling,
};

/// The distance up to which a region counts as at its ceiling. The
/// ceilings are rates measured on another machine (docs/BENCH.md), so a
/// tighter bound would read the difference between two hosts as slack.
pub const at_ceiling_within: f64 = 1.5;

/// The share of wall time below which a region is not named weakest: the
/// weakest region must be "a large share" (brief 4.11), and the bench's
/// ceilings leave most regions unpriced, which would otherwise make the
/// largest unpriced sliver the weakest.
pub const weakest_share_min: f64 = 0.1;

/// One case, reduced: the regions that ran, the wall time and what was not attributed.
pub const Summary = struct {
    /// The regions that ran, the largest median first; `line_count` are valid.
    lines: [probe.region_count]Line,
    line_count: u8,
    wall_median: u64,
    wall_minimum: u64,
    wall_maximum: u64,
    /// The wall median minus the sum of the regions' medians, so the regions
    /// and this add up to the wall median by construction. Negative when
    /// regions of one case overlapped in time.
    unattributed: i64,
    /// The weakest region's index in `lines`; null when no region ran.
    weakest: ?u8,

    /// The regions that ran, the largest median first.
    pub fn ran(summary: *const Summary) []const Line {
        assert(summary.line_count <= probe.region_count);
        return summary.lines[0..summary.line_count];
    }

    /// `nanoseconds` as a share of the wall median.
    pub fn share(summary: Summary, nanoseconds: f64) f64 {
        assert(summary.wall_median > 0);
        return nanoseconds / @as(f64, @floatFromInt(summary.wall_median));
    }
};

/// The median, fastest and slowest of the repeats.
const Spread = struct { median: u64, minimum: u64, maximum: u64 };

/// Unattributed time above this share of wall is a fault in the accounting (brief 4.11).
const unattributed_limit: f64 = 0.05;

/// Where `line` stands against its ceiling.
pub fn reading(line: Line) Reading {
    const away = line.distance() orelse return .no_ceiling;
    assert(away >= 0);
    return if (away <= at_ceiling_within) .at_ceiling else .far_from_ceiling;
}

/// Reduces `measurement` to medians, spreads, the unattributed time and
/// the weakest region. Asserts that the case recorded wall time.
pub fn summarize(measurement: Measurement) Summary {
    var summary: Summary = .{
        .lines = undefined,
        .line_count = 0,
        .wall_median = statistics(measurement.wall_nanoseconds).median,
        .wall_minimum = statistics(measurement.wall_nanoseconds).minimum,
        .wall_maximum = statistics(measurement.wall_nanoseconds).maximum,
        .unattributed = 0,
        .weakest = null,
    };
    assert(summary.wall_median > 0);
    var attributed: i64 = 0;
    for (std.enums.values(Region)) |region| {
        const at = @backingInt(region);
        if (measurement.counts.calls[at] == 0) continue;
        var times: [measuring.repeats]u64 = undefined;
        for (&times, measurement.nanoseconds) |*time, repeat| time.* = repeat[at];
        const spread = statistics(times);
        summary.lines[summary.line_count] = .{
            .region = region,
            .calls = measurement.counts.calls[at],
            .items = measurement.counts.items[at],
            .median = spread.median,
            .minimum = spread.minimum,
            .maximum = spread.maximum,
            .rate = measurement.rates[at],
            .estimate = measurement.plan.estimate(region),
        };
        summary.line_count += 1;
        attributed += @intCast(spread.median);
    }
    summary.unattributed = @as(i64, @intCast(summary.wall_median)) - attributed;
    std.mem.sort(Line, summary.lines[0..summary.line_count], {}, largerMedian);

    // Largest first, so a tie (every candidate at its ceiling) keeps the larger region.
    var best: f64 = -1;
    for (summary.ran(), 0..) |line, index| {
        const time: f64 = @floatFromInt(line.median);
        if (index > 0 and summary.share(time) < weakest_share_min) break;
        const gap = if (line.ceiling()) |bound| @max(0, 1 - bound / @max(time, 1)) else 1;
        const score = summary.share(time) * gap;
        if (score > best) {
            best = score;
            summary.weakest = @intCast(index);
        }
    }
    if (summary.line_count > 0) assert(summary.weakest != null);
    return summary;
}

/// The column names of `writeTsv`, one line.
pub fn writeTsvHeader(writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try writer.writeAll("case\tregion\tcalls\titems\tmedian_ns\tmin_ns\tmax_ns\tns_per_item\tshare\t" ++
        "rate_ns_per_item\tceiling_distance\testimate_ns\tactual_over_estimate\n");
}

/// One row per region that ran, in the regions' own order so rows line up
/// between commits, then `unattributed` and `wall`. Calls and items are
/// exact; times are nanoseconds; `-` marks a value that does not exist.
pub fn writeTsv(writer: *std.Io.Writer, case: Case, summary: Summary) std.Io.Writer.Error!void {
    assert(case.name.len > 0);
    for (std.enums.values(Region)) |region| for (summary.ran()) |line| {
        if (line.region != region) continue;
        try writer.print("{s}\t{t}\t{d}\t{d}\t{d}\t{d}\t{d}\t", .{ case.name, region, line.calls, line.items, line.median, line.minimum, line.maximum });
        try optional(writer, line.perItem(), "{d:.4}");
        try writer.print("\t{d:.4}\t", .{summary.share(@floatFromInt(line.median))});
        try optional(writer, line.rate, "{d:.4}");
        try writer.writeByte('\t');
        try optional(writer, line.distance(), "{d:.3}");
        try writer.writeByte('\t');
        try optional(writer, line.estimate, "{d:.0}");
        try writer.writeByte('\t');
        const over: ?f64 = if (line.estimate) |estimate| (if (estimate > 0) @as(f64, @floatFromInt(line.median)) / estimate else null) else null;
        try optional(writer, over, "{d:.3}");
        try writer.writeByte('\n');
    };
    try writer.print("{s}\tunattributed\t-\t-\t{d}\t-\t-\t-\t{d:.4}\t-\t-\t-\t-\n", .{ case.name, summary.unattributed, summary.share(@floatFromInt(summary.unattributed)) });
    try writer.print("{s}\twall\t-\t-\t{d}\t{d}\t{d}\t-\t1.0000\t-\t-\t-\t-\n", .{ case.name, summary.wall_median, summary.wall_minimum, summary.wall_maximum });
}

/// The case for a person: its heading, the regions largest first with
/// both ceilings, the unattributed time, then the verdict line (the
/// weakest region and why, beside the region the research expected) and
/// the notes that qualify it.
pub fn writeTable(writer: *std.Io.Writer, case: Case, measurement: Measurement, summary: Summary) std.Io.Writer.Error!void {
    assert(case.name.len > 0);
    assert(measurement.outcome.failed <= measurement.outcome.queries);
    const outcome = measurement.outcome;
    const placed = measurement.plan;
    try writer.print("{s}  ({s}; {s})\n", .{ case.name, case.row, case.size });
    switch (case.status) {
        .runnable => try writer.writeAll("  runnable"),
        .gap => try writer.writeAll("  known gap"),
    }
    try writer.print("; queries {d}, failed {d}, Newton iterations at most {d}; unknowns {d}; linear {t} ({s}), width {t}, workers {d}\n", .{
        outcome.queries, outcome.failed, outcome.iterations_max, measurement.unknowns, placed.what.linear, placed.reasonOf(.linear).text(), placed.where.lane_width, measurement.workers,
    });
    try measurement.evaluations.print(writer, "  ");
    const krylov = outcome.krylov;
    if (krylov.solves > 0) try writer.print("  by iteration: {d} solves, {d} Krylov steps ({d:.1} per solve), {d} solved directly ({d} refused), {d} solve multiply-adds; mesh factor {t}\n", .{
        krylov.solves, krylov.iterations, @as(f64, @floatFromInt(krylov.iterations)) / @as(f64, @floatFromInt(krylov.solves)), krylov.fallbacks, krylov.refused, krylov.pairs, placed.where.preconditioner,
    });
    try writer.print("  wall {d:.3} ms, median of {d}, spread {d:.1}% ({d:.3} to {d:.3} ms)\n", .{
        milliseconds(summary.wall_median),  measuring.repeats,                  spreadPercent(summary.wall_median, summary.wall_minimum, summary.wall_maximum),
        milliseconds(summary.wall_minimum), milliseconds(summary.wall_maximum),
    });
    try writer.writeAll("  region            share     calls          items      ns/item    median ms  spread   rate ns/item  distance  estimate ms  actual/est\n");
    for (summary.ran()) |line| {
        try writer.print("  {s:<15} {d:>6.1}% {d:>9} {d:>14} ", .{ @tagName(line.region), 100 * summary.share(@floatFromInt(line.median)), line.calls, line.items });
        try optionalColumn(writer, line.perItem(), "{d:>12.3}");
        try writer.print(" {d:>12.4} {d:>6.1}% ", .{ milliseconds(line.median), spreadPercent(line.median, line.minimum, line.maximum) });
        try optionalColumn(writer, line.rate, "{d:>14.3}");
        try writer.writeByte(' ');
        try optionalColumn(writer, line.distance(), "{d:>8.2}x");
        try writer.writeByte(' ');
        try optionalColumn(writer, if (line.estimate) |estimate| estimate / 1e6 else null, "{d:>12.4}");
        try writer.writeByte(' ');
        const over: ?f64 = if (line.estimate) |estimate| (if (estimate > 0) @as(f64, @floatFromInt(line.median)) / estimate else null) else null;
        try optionalColumn(writer, over, "{d:>11.2}");
        try writer.writeByte('\n');
    }
    try writer.print("  {s:<15} {d:>6.1}% {s:>9} {s:>14} {s:>12} {d:>12.4}\n", .{ "unattributed", 100 * summary.share(@floatFromInt(summary.unattributed)), "", "", "", @as(f64, @floatFromInt(summary.unattributed)) / 1e6 });
    try writeVerdict(writer, case, measurement, summary);
    try writer.writeByte('\n');
}

// ---- private ----

fn statistics(values: [measuring.repeats]u64) Spread {
    comptime assert(measuring.repeats % 2 == 1);
    var sorted = values;
    std.mem.sort(u64, &sorted, {}, std.sort.asc(u64));
    const spread: Spread = .{ .median = sorted[measuring.repeats / 2], .minimum = sorted[0], .maximum = sorted[measuring.repeats - 1] };
    assert(spread.minimum <= spread.median);
    assert(spread.median <= spread.maximum);
    return spread;
}

fn largerMedian(_: void, a: Line, b: Line) bool {
    if (a.median != b.median) return a.median > b.median;
    return @backingInt(a.region) < @backingInt(b.region);
}

/// The verdict line and its notes.
fn writeVerdict(writer: *std.Io.Writer, case: Case, measurement: Measurement, summary: Summary) std.Io.Writer.Error!void {
    assert(summary.line_count <= probe.region_count);
    switch (case.status) {
        .gap => |missing| {
            try writer.print("  weakest   not named: known gap, it needs {s}; the regions above are what runs in its place | expected {t}\n", .{ missing, case.expected });
            try writer.print("  evidence  {s}\n", .{case.evidence});
            return;
        },
        .runnable => {},
    }
    if (measurement.outcome.failed > 0) {
        try writer.print("  weakest   not named: {d} of {d} lanes failed (at most {d} Newton iterations), so the regions time a run cut short; the failure is the weakest point | expected {t}\n", .{
            measurement.outcome.failed, measurement.outcome.queries, measurement.outcome.iterations_max, case.expected,
        });
    } else if (summary.weakest) |index| {
        const weakest = summary.ran()[index];
        const matches = if (weakest.region == case.expected) "matches" else "differs";
        try writer.print("  weakest   {t}: {d:.1}% of wall, ", .{ weakest.region, 100 * summary.share(@floatFromInt(weakest.median)) });
        try writeReading(writer, weakest);
        try writer.print(" | expected {t}: {s}\n", .{ case.expected, matches });
        const largest = summary.ran()[0];
        if (largest.region != weakest.region) {
            try writer.print("  largest   {t}: {d:.1}% of wall, ", .{ largest.region, 100 * summary.share(@floatFromInt(largest.median)) });
            try writeReading(writer, largest);
            try writer.writeByte('\n');
        }
        if (measurement.plan.what.linear == .dense_lu and (weakest.region == .factor or weakest.region == .solve)) {
            try writer.writeAll(if (weakest.region == case.expected)
                "  dense LU  the research's region, but dense LU spends n^3/3 pairs per factor whatever the circuit's structure, so it cannot tell thick from thin\n"
            else
                "  dense LU  an artefact of dense LU, pinned, which spends n^3/3 pairs per factor whatever the circuit's structure; the default, sparse LU, does not\n");
        }
    } else {
        try writer.writeAll("  weakest   not named: no region ran\n");
    }
    if (@abs(summary.share(@floatFromInt(summary.unattributed))) > unattributed_limit) {
        try writer.writeAll("  accounting unattributed time is above 5% of wall: the accounting is the bug (docs/BENCH.md)\n");
    }
    try writer.print("  evidence  {s}\n", .{case.evidence});
}

fn writeReading(writer: *std.Io.Writer, line: Line) std.Io.Writer.Error!void {
    assert(line.calls >= 1);
    const source = if (line.rate != null) "the machine file's rate" else "the plan's estimate";
    switch (reading(line)) {
        .at_ceiling => try writer.print("{d:.2}x {s}: at its ceiling, change the algorithm", .{ line.distance().?, source }),
        .far_from_ceiling => try writer.print("{d:.2}x {s}: far from its ceiling, fix the code", .{ line.distance().?, source }),
        .no_ceiling => try writer.writeAll("no ceiling to compare against: measure its rate"),
    }
}

fn optional(writer: *std.Io.Writer, value: ?f64, comptime format: []const u8) std.Io.Writer.Error!void {
    if (value) |present| return writer.print(format, .{present});
    try writer.writeByte('-');
}

fn optionalColumn(writer: *std.Io.Writer, value: ?f64, comptime format: []const u8) std.Io.Writer.Error!void {
    if (value) |present| return writer.print(format, .{present});
    const width = comptime std.fmt.comptimePrint(format, .{@as(f64, 0)}).len;
    try writer.splatByteAll(' ', width - 1);
    try writer.writeByte('-');
}

fn milliseconds(nanoseconds: u64) f64 {
    return @as(f64, @floatFromInt(nanoseconds)) / 1e6;
}

fn spreadPercent(median: u64, minimum: u64, maximum: u64) f64 {
    assert(minimum <= maximum);
    if (median == 0) return 0;
    return 100 * @as(f64, @floatFromInt(maximum - minimum)) / @as(f64, @floatFromInt(median));
}

// ---- tests ----

const testing = std.testing;
const plan = @import("plan");

/// A measurement of `regions`, each with its median time in nanoseconds,
/// its items and its machine rate per item, every repeat spread around
/// the median by -2, -1, 0, +1, +2 ns, and wall times spread the same way.
fn measured(regions: []const struct { region: Region, median: u64, items: u64 = 1, rate: ?f64 = null }, wall: u64) Measurement {
    var measurement: Measurement = .{
        .counts = .{},
        .nanoseconds = @splat(@splat(0)),
        .wall_nanoseconds = undefined,
        .rates = @splat(null),
        .plan = .{
            .what = .{ .technique = .charge_flux_mna, .nonlinear = .newton_limiting, .linear = .dense_lu, .integrator = .none, .steady = .none, .initialiser = .continuation, .bypass = .none, .estimator = .none, .sweep = .none },
            .where = .{ .ordering = .minimum_degree, .evaluate = .cpu, .factor = .cpu, .solve_form = .replay, .preconditioner = .double, .lane_width = .w1, .model_width = .w1, .threads = 1, .window = 1, .card = null, .factor_buy_after = 0 },
            .classes = @splat(.exact),
            .reasons = @splat(.incumbent),
            .estimate_nanoseconds = @splat(null),
            .evaluate_basis = .measured,
        },
        .outcome = .{ .queries = 1, .failed = 0, .iterations_max = 6 },
        .evaluations = .{ .instances = .initFill(0) },
        .unknowns = 27,
        .workers = 2,
    };
    const offsets = [_]i64{ 2, -1, 0, 1, -2 };
    for (&measurement.wall_nanoseconds, offsets) |*time, offset| time.* = @intCast(@as(i64, @intCast(wall)) + offset);
    for (regions) |row| {
        const at = @backingInt(row.region);
        measurement.counts.calls[at] = 3;
        measurement.counts.items[at] = row.items;
        measurement.rates[at] = row.rate;
        for (&measurement.nanoseconds, offsets) |*repeat, offset| repeat[at] = @intCast(@as(i64, @intCast(row.median)) + offset);
    }
    return measurement;
}

const case_under_test: Case = .{
    .name = "ring",
    .row = "Pre-layout, single circuit",
    .size = "stages=25",
    .expected = .evaluate,
    .evidence = "a test",
    .status = .runnable,
};

test "the regions and the unattributed time add up to the wall median, read back from the TSV" {
    // Oracle: the TSV parsed back here, column by column: the region rows' median
    // column plus the unattributed row equals the wall row's median, for a case whose
    // regions leave time out (positive) and one whose medians overlap (negative).
    for ([_]u64{ 1000, 900 }) |wall| {
        const measurement = measured(&.{ .{ .region = .factor, .median = 600 }, .{ .region = .evaluate, .median = 300 }, .{ .region = .solve, .median = 50 } }, wall);
        var text: std.Io.Writer.Allocating = .init(testing.allocator);
        defer text.deinit();
        try writeTsv(&text.writer, case_under_test, summarize(measurement));
        var lines = std.mem.splitScalar(u8, std.mem.trimEnd(u8, text.written(), "\n"), '\n');
        var sum: i64 = 0;
        var wall_column: i64 = -1;
        var rows: u32 = 0;
        while (lines.next()) |line| {
            var columns = std.mem.splitScalar(u8, line, '\t');
            _ = columns.next();
            const region = columns.next().?;
            _ = columns.next();
            _ = columns.next();
            const median = try std.fmt.parseInt(i64, columns.next().?, 10);
            if (std.mem.eql(u8, region, "wall")) wall_column = median else sum += median;
            rows += 1;
        }
        try testing.expectEqual(@as(u32, 5), rows);
        try testing.expectEqual(@as(i64, @intCast(wall)), wall_column);
        try testing.expectEqual(wall_column, sum);
    }
}

test "the median and the spread of the repeats" {
    // Oracle: the five repeats written by hand, sorted by hand: 598 599 600 601 602.
    const summary = summarize(measured(&.{.{ .region = .factor, .median = 600 }}, 1000));
    try testing.expectEqual(@as(u64, 600), summary.ran()[0].median);
    try testing.expectEqual(@as(u64, 598), summary.ran()[0].minimum);
    try testing.expectEqual(@as(u64, 602), summary.ran()[0].maximum);
    try testing.expectEqual(@as(u64, 1000), summary.wall_median);
    try testing.expectEqual(@as(i64, 400), summary.unattributed);
}

test "the weakest region is a large share far from its ceiling, not the largest" {
    // Oracle: the scores worked by hand, share times the part of the time above the
    // ceiling (all of it without one), among the regions holding a tenth of wall.
    // (a) factor 85% exactly at its rate (score 0), evaluate 15% unpriced (0.15): evaluate.
    const at_rate = summarize(measured(&.{ .{ .region = .factor, .median = 850, .items = 850, .rate = 1 }, .{ .region = .evaluate, .median = 150 } }, 1000));
    try testing.expectEqual(Region.evaluate, at_rate.ran()[at_rate.weakest.?].region);
    try testing.expectEqual(Region.factor, at_rate.ran()[0].region);
    // (b) factor 85% at four times its rate (0.85 * 0.75), evaluate 15% unpriced: factor.
    const slow = summarize(measured(&.{ .{ .region = .factor, .median = 850, .items = 850, .rate = 0.25 }, .{ .region = .evaluate, .median = 150 } }, 1000));
    try testing.expectEqual(Region.factor, slow.ran()[slow.weakest.?].region);
    // (c) factor 95% at its rate, evaluate 5% unpriced, below a tenth: the largest, factor.
    const sliver = summarize(measured(&.{ .{ .region = .factor, .median = 950, .items = 950, .rate = 1 }, .{ .region = .evaluate, .median = 50 } }, 1000));
    try testing.expectEqual(Region.factor, sliver.ran()[sliver.weakest.?].region);
    try testing.expectEqual(Reading.at_ceiling, reading(sliver.ran()[0]));
    try testing.expectEqual(Reading.no_ceiling, reading(sliver.ran()[1]));
    try testing.expectEqual(Reading.far_from_ceiling, reading(slow.ran()[0]));
}

test "the verdict names the weakest region, its reading, the research's region and dense LU" {
    // Oracle: the verdict lines written by hand for case (c) of the test above.
    const measurement = measured(&.{ .{ .region = .factor, .median = 950, .items = 950, .rate = 1 }, .{ .region = .evaluate, .median = 50 } }, 1000);
    var text: std.Io.Writer.Allocating = .init(testing.allocator);
    defer text.deinit();
    try writeTable(&text.writer, case_under_test, measurement, summarize(measurement));
    try testing.expect(std.mem.find(u8, text.written(), "  weakest   factor: 95.0% of wall, 1.00x the machine file's rate: at its ceiling, change the algorithm | expected evaluate: differs\n") != null);
    try testing.expect(std.mem.find(u8, text.written(), "  dense LU  an artefact of dense LU") != null);
    try testing.expect(std.mem.find(u8, text.written(), "  largest") == null);
}

test "a known gap and a failed run name no weakest region" {
    // Oracle: the verdict lines written by hand.
    var gap = case_under_test;
    gap.status = .{ .gap = "the transient loop" };
    gap.expected = .events;
    var failed = measured(&.{.{ .region = .factor, .median = 950 }}, 1000);
    var text: std.Io.Writer.Allocating = .init(testing.allocator);
    defer text.deinit();
    try writeTable(&text.writer, gap, failed, summarize(failed));
    try testing.expect(std.mem.find(u8, text.written(), "  weakest   not named: known gap, it needs the transient loop; the regions above are what runs in its place | expected events\n") != null);
    failed.outcome = .{ .queries = 1, .failed = 1, .iterations_max = 2 };
    text.clearRetainingCapacity();
    try writeTable(&text.writer, case_under_test, failed, summarize(failed));
    try testing.expect(std.mem.find(u8, text.written(), "  weakest   not named: 1 of 1 lanes failed (at most 2 Newton iterations)") != null);
}
