//! The log of what runs were told and what they took: one record a run in,
//! one line of text each; out of the records, the habits of a kind of run
//! (steps over the least, iterations a step) and this machine's pace: where
//! runs landed around the middle those habits give. The pace is the range:
//! what the next run may do is what runs did. The caller keeps the text
//! wherever it likes.
//! Cites: docs/DECISIONS.md FC2, FC5 and FC12.
//!
//! Contents:
//! - `pub const Record = struct`: one run, predicted and taken.
//!     - `pub fn missed(record: Record) bool`
//! - `pub const Pace = struct`: where runs landed around their middle forecast.
//! - `pub const Parsed = struct`: the records of a log and the lines it could not read.
//! - `pub const runs_max`: how many of the latest runs count.
//! - `pub const runs_enough`: from how many the assumed habits are dropped.
//! - `pub fn assumed(kind: Kind) Habits`
//! - `pub fn habits(records: []const Record, kind: Kind, circuit: u64) Habits`
//! - `pub fn pace(records: []const Record, kind: Kind, hardware: u64, told: Habits) ?Pace`
//! - `pub fn write(record: Record, writer: *std.Io.Writer) std.Io.Writer.Error!void`
//! - `pub fn parse(gpa: Allocator, arena: Allocator, text: []const u8) Allocator.Error!Parsed`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const plan = @import("plan");
const rounds = @import("rounds.zig");
const Habits = rounds.Habits;
const Kind = rounds.Kind;
const Range = rounds.Range;

/// One run: what it was, the rounds it took, what it was told and what it took.
pub const Record = struct {
    kind: Kind,
    /// The circuit and its query, as a hash: a run of the same one repeats its counts.
    circuit: u64,
    /// The machine, as a hash of its description: another machine's pace says nothing here.
    hardware: u64,
    threads: u32,
    unknowns: u32,
    devices: u32,
    /// `rounds.least` of the query.
    least: u64,
    steps: u64,
    iterations: u64,
    /// Iterations of the operating point the query started from; 0 for none, or not known.
    start_iterations: u64 = 0,
    /// The share of the transistors its iterations evaluated under replay; 0 without replay, or not known.
    awake: f64 = 0,
    /// Seconds of the rounds it took at the prices of the time, without a pace.
    priced_seconds: f64,
    /// Seconds those prices gain from every transistor asleep to all awake.
    waking_seconds: f64 = 0,
    /// Seconds the simulation took, its set-up left out.
    simulated_seconds: f64,
    /// Seconds the caller waited, set-up included, and what it was told before.
    taken_seconds: f64,
    told_seconds: Range,

    /// Whether the caller waited longer or shorter than it was told.
    pub fn missed(record: Record) bool {
        return !record.told_seconds.holds(record.taken_seconds);
    }
};

/// Where this machine's runs of one kind landed: the time each took over
/// the middle a forecast with the same habits would have given it.
pub const Pace = struct { ratio: Range, runs: u32 };

/// A log read: its records in order, and the lines that are no record.
pub const Parsed = struct { records: []const Record, unread: u32 };

/// How many of the latest runs of a kind count: enough for a median, few
/// enough that a faster build of the core is followed.
pub const runs_max = 32;
/// From how many runs their own extremes, widened by `stretch`, replace the assumed ones.
pub const runs_enough = 10;
/// The fewest runs a middle rests on.
const runs_middle = 3;
/// How far past the extremes of a short record the next run may lie, as a factor.
const stretch = 1.2;
/// From how many runs the extremes alone hold the next one nine times in
/// ten: of n + 1 runs in any order the last is an extreme 2 times in n + 1.
const runs_cover = 19;

/// Which runs of a kind count.
const Which = union(enum) { any, circuit: u64, hardware: u64 };

/// The latest ratios of one quantity, ascending.
const Sampled = struct {
    values: [runs_max]f64,
    count: u32,

    fn median(seen: Sampled) f64 {
        assert(seen.count >= 1);
        const half = seen.count / 2;
        return if (seen.count % 2 == 1) seen.values[half] else (seen.values[half - 1] + seen.values[half]) / 2;
    }

    /// The median between the extremes, each `by` further out, none under `floor`.
    fn widened(seen: Sampled, by: f64, floor: f64) Range {
        assert(by >= 1);
        return .{ .low = @max(floor, seen.values[0] / by), .middle = seen.median(), .high = seen.values[seen.count - 1] * by };
    }
};

/// The habits assumed of a kind with no recorded run. The low ends are
/// bounds: Newton never accepts its first iteration, so a point takes two; but a
/// transient's step may end at it where it goes on from the ones before (DECISIONS SC30).
/// The rest is argued from the comparison's runs (docs/DECISIONS.md FC2); the
/// share awake is the least, the median and the most of 36 circuits (FC14).
pub fn assumed(kind: Kind) Habits {
    const one: Range = .exactly(1);
    return switch (kind) {
        .op => .{ .steps = one, .iterations = .{ .low = 2, .middle = 7, .high = 60 }, .runs = 0 },
        .dc => .{ .steps = one, .iterations = .{ .low = 2, .middle = 2.5, .high = 6 }, .runs = 0 },
        .tran => .{ .steps = .{ .low = 1, .middle = 1.05, .high = 2.5 }, .iterations = .{ .low = 1, .middle = 2.3, .high = 3.5 }, .awake = .{ .low = 0.005, .middle = 0.3, .high = 0.6 }, .runs = 0 },
        .ac => .{ .steps = one, .iterations = .exactly(0), .runs = 0 },
    };
}

/// The habits of `kind` for the circuit hashed `circuit`: from its own
/// earlier runs when there are any, whose counts repeat; else from the
/// latest `runs_max` runs of the kind, the middle their median from three
/// runs on, the ends the assumed ones until `runs_enough` runs are recorded.
pub fn habits(records: []const Record, kind: Kind, circuit: u64) Habits {
    const prior = assumed(kind);
    if (kind == .ac) return prior;
    const steps_own = sampled(records, kind, .{ .circuit = circuit }, stepsOf, {});
    if (steps_own.count > 0) {
        const iterations_own = sampled(records, kind, .{ .circuit = circuit }, iterationsOf, {});
        const awake_own = sampled(records, kind, .{ .circuit = circuit }, awakeOf, {});
        return .{ .steps = steps_own.widened(1, 1), .iterations = iterations_own.widened(1, 0), .awake = if (awake_own.count > 0) awake_own.widened(1, 0) else prior.awake, .runs = steps_own.count, .same_circuit = true };
    }
    const steps = sampled(records, kind, .any, stepsOf, {});
    // Every transient starts from an operating point: its record holds that one's rounds too.
    const iterations = if (kind == .op) sampled(records, null, .any, startOf, {}) else sampled(records, kind, .any, iterationsOf, {});
    var awake = blend(prior.awake, sampled(records, kind, .any, awakeOf, {}), 0);
    awake.high = @min(1, awake.high);
    return .{ .steps = blend(prior.steps, steps, 1), .iterations = blend(prior.iterations, iterations, prior.iterations.low), .awake = awake, .runs = iterations.count };
}

/// The pace of runs of `kind` on the machine hashed `hardware`, null until
/// three are recorded there: each run's time over the middle that `told`
/// would have given it, the misses of its rounds, of its share awake and of its
/// prices together, for they do not all go wrong at once. Where `told` is the circuit's own earlier runs
/// its rounds are known, and only the prices' miss counts.
pub fn pace(records: []const Record, kind: Kind, hardware: u64, told: Habits) ?Pace {
    var seen = sampled(records, kind, .{ .hardware = hardware }, struct {
        fn missed(record: Record, habit: Habits) f64 {
            if (habit.same_circuit) return record.simulated_seconds / record.priced_seconds;
            const at_middle = record.priced_seconds + (if (record.awake > 0) habit.awake.middle - record.awake else 0) * record.waking_seconds;
            return record.simulated_seconds / at_middle * roundsOver(record, habit);
        }
    }.missed, told);
    if (seen.count < runs_middle) return null;
    if (seen.count >= runs_cover) return .{ .ratio = seen.widened(1, 0), .runs = seen.count };
    // A short record: a fifth past its extremes, and no narrower than a measured price's own band.
    var range = seen.widened(stretch, 0);
    range.low = @min(range.low, range.middle / plan.cost.margin);
    range.high = @max(range.high, range.middle * plan.cost.margin);
    return .{ .ratio = range, .runs = seen.count };
}

/// Writes `record` as one line of a log. Append it; `parse` reads the lines back.
pub fn write(record: Record, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try std.zon.stringify.serialize(record, .{ .whitespace = false }, writer);
    try writer.writeByte('\n');
}

/// Reads a log. A line that is no record (cut short, or of another version)
/// is counted and skipped: a log is a help, never a reason to stop.
/// The records live in `arena`; `gpa` holds nothing on return.
pub fn parse(gpa: Allocator, arena: Allocator, text: []const u8) Allocator.Error!Parsed {
    var records: std.ArrayList(Record) = .empty;
    var unread: u32 = 0;
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    var lines = std.mem.tokenizeScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const source = try gpa.dupeSentinel(u8, line, 0);
        defer gpa.free(source);
        const record = std.zon.parse.fromSlice(Record, .{ .gpa = gpa, .arena = arena, .source = source, .diagnostics = &diagnostics }) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.ParseZon => {
                unread += 1;
                continue;
            },
        };
        if (sound(record)) try records.append(arena, record) else unread += 1;
    }
    return .{ .records = records.items, .unread = unread };
}

// ---- private ----

/// `quantity` of the latest runs of `kind` (null for any) that `which`
/// admits, sorted; a run without the quantity (0) is passed over. `quantity`
/// takes a record, and `habit` with it unless that is void.
fn sampled(records: []const Record, kind: ?Kind, which: Which, comptime quantity: anytype, habit: anytype) Sampled {
    var seen: Sampled = .{ .values = undefined, .count = 0 };
    var index = records.len;
    while (index > 0 and seen.count < runs_max) {
        index -= 1;
        const record = records[index];
        const admitted = (kind == null or record.kind == kind.?) and switch (which) {
            .any => true,
            .circuit => |hash| record.circuit == hash,
            .hardware => |hash| record.hardware == hash,
        };
        if (!admitted) continue;
        const value = if (@TypeOf(habit) == void) quantity(record) else quantity(record, habit);
        if (!(value > 0) and record.kind != .ac) continue;
        seen.values[seen.count] = value;
        seen.count += 1;
    }
    std.mem.sort(f64, seen.values[0..seen.count], {}, std.sort.asc(f64));
    return seen;
}

/// The assumed range corrected by what runs did: their median as the middle
/// from `runs_middle` on; the ends the wider of the two until `runs_enough`, then the runs' own.
fn blend(prior: Range, seen: Sampled, floor: f64) Range {
    if (seen.count == 0) return prior;
    const own = seen.widened(stretch, floor);
    if (seen.count >= runs_enough) return own;
    const low = @min(prior.low, own.low);
    const high = @max(prior.high, own.high);
    return .{ .low = low, .middle = if (seen.count >= runs_middle) own.middle else prior.middle, .high = high };
}

fn stepsOf(record: Record) f64 {
    return if (record.kind == .tran) ratio(record.steps, record.least) else 1;
}

fn iterationsOf(record: Record) f64 {
    return ratio(record.iterations, record.steps);
}

fn awakeOf(record: Record) f64 {
    return record.awake;
}

/// The iterations of the operating point a run solved, as its query or as its start.
fn startOf(record: Record) f64 {
    return @floatFromInt(if (record.kind == .op) record.iterations else record.start_iterations);
}

/// The rounds a run took over the middle `habit` gives it, a transient's
/// steps and iterations together: its passes, which carry most of its time.
fn roundsOver(record: Record, habit: Habits) f64 {
    const least: f64 = @floatFromInt(record.least);
    const iterations = habit.iterations.middle;
    return switch (record.kind) {
        .op => ratio(record.iterations, 1) / iterations,
        .dc => ratio(record.iterations, record.least) / iterations,
        .tran => ratio(record.steps + record.iterations, 1) / (least * habit.steps.middle * (1 + iterations)),
        .ac => 1,
    };
}

fn ratio(a: u64, b: u64) f64 {
    return @as(f64, @floatFromInt(a)) / @as(f64, @floatFromInt(b));
}

/// Whether every ratio read of `record` is a number.
fn sound(record: Record) bool {
    for ([_]f64{ record.priced_seconds, record.simulated_seconds, record.taken_seconds }) |seconds| {
        if (!std.math.isFinite(seconds) or !(seconds > 0)) return false;
    }
    if (!(record.awake >= 0 and record.awake <= 1 and record.waking_seconds >= 0 and record.waking_seconds < std.math.inf(f64))) return false;
    return record.least >= 1 and record.steps >= 1;
}

// ---- tests ----

const testing = std.testing;

/// A transient of 100 least steps on machine 7: its circuit, its attempts, its iterations and the seconds it took over one priced.
fn transient(circuit: u64, steps: u64, iterations: u64, seconds: f64) Record {
    return .{
        .kind = .tran,
        .circuit = circuit,
        .hardware = 7,
        .threads = 1,
        .unknowns = 50,
        .devices = 100,
        .least = 100,
        .steps = steps,
        .iterations = iterations,
        .priced_seconds = 1,
        .simulated_seconds = seconds,
        .taken_seconds = seconds,
        .told_seconds = .{ .low = 1, .middle = 1.5, .high = 2 },
    };
}

test "a circuit that ran before repeats its own counts, whatever others did" {
    // Oracle: by hand. Circuit 1 took 125 steps of its least 100 and 250 iterations, 2 a step.
    const records = [_]Record{ transient(1, 125, 250, 1), transient(2, 300, 1200, 1) };
    const again = habits(&records, .tran, 1);
    try testing.expect(again.same_circuit);
    try testing.expectEqual(Range.exactly(1.25), again.steps);
    try testing.expectEqual(Range.exactly(2), again.iterations);
}

test "few runs move the middle and keep the assumed ends; ten replace them" {
    // Oracle: by hand. Three runs at 1.0, 1.2 and 1.5 times the least: median 1.2, inside the
    // assumed 1 to 2.5. Ten runs at 1.0 to 1.9: median 1.45, high 1.9 x 1.2 = 2.28, low the bound 1.
    const three = [_]Record{ transient(1, 100, 200, 1), transient(2, 120, 240, 1), transient(3, 150, 300, 1) };
    const some = habits(&three, .tran, 99);
    try testing.expectEqual(@as(u32, 3), some.runs);
    try testing.expectEqual(@as(f64, 2.5), some.steps.high);
    try testing.expectApproxEqRel(@as(f64, 1.2), some.steps.middle, 1e-12);
    var ten: [10]Record = undefined;
    for (&ten, 0..) |*record, index| record.* = transient(index, 100 + 10 * index, 300, 1);
    const many = habits(&ten, .tran, 99);
    try testing.expectApproxEqRel(@as(f64, 1.45), many.steps.middle, 1e-12);
    try testing.expectApproxEqRel(@as(f64, 2.28), many.steps.high, 1e-12);
    try testing.expectEqual(@as(f64, 1), many.steps.low);
    // No run of the kind at all: the assumption, and it says so.
    try testing.expectEqual(@as(u32, 0), habits(&ten, .op, 99).runs);
}

test "a transient's record teaches the operating point it started from" {
    // Oracle: by hand. Three transients whose starts took 5, 6 and 9 passes; one whose start is
    // not known is passed over: median 6.
    var records = [_]Record{ transient(1, 100, 200, 1), transient(2, 100, 200, 1), transient(3, 100, 200, 1), transient(4, 100, 200, 1) };
    for (records[0..3], [_]u64{ 5, 9, 6 }) |*record, start| record.start_iterations = start;
    const start = habits(&records, .op, 99);
    try testing.expectEqual(@as(u32, 3), start.runs);
    try testing.expectEqual(@as(f64, 6), start.iterations.middle);
}

test "the pace is this machine's, from three runs on, and holds each run's whole miss" {
    // Oracle: by hand. At habits of 1 and 2 a middle is 100 steps and 200 iterations, 300 passes.
    // Runs of 300 passes that took 0.9 and 1.0 of their price miss by that; one of 600 passes at
    // 0.8 took 1.6 of its middle. Middle 1; low 0.9 / 1.2 = 0.75, high 1.6 x 1.2 = 1.92. For the
    // circuit's own rounds only the prices count: 0.8, 0.9, 1.0. Another machine recorded nothing.
    const records = [_]Record{ transient(1, 100, 200, 0.9), transient(2, 200, 400, 0.8), transient(3, 100, 200, 1) };
    var told: Habits = .{ .steps = .exactly(1), .iterations = .exactly(2), .runs = 3 };
    const seen = pace(&records, .tran, 7, told).?;
    try testing.expectApproxEqRel(@as(f64, 0.75), seen.ratio.low, 1e-12);
    try testing.expectEqual(@as(f64, 1), seen.ratio.middle);
    try testing.expectApproxEqRel(@as(f64, 1.92), seen.ratio.high, 1e-12);
    told.same_circuit = true;
    try testing.expectEqual(@as(f64, 0.9), pace(&records, .tran, 7, told).?.ratio.middle);
    try testing.expectEqual(@as(?Pace, null), pace(&records, .tran, 8, told));
    try testing.expectEqual(@as(?Pace, null), pace(records[0..2], .tran, 7, told));
}

test "a run that slept more than it was told to is held against the price of its own share, and teaches the next" {
    // Oracle: by hand. Three runs of 300 passes, priced 1 s at 0.1 awake where all awake is 5 s
    // more: at the 0.3 that is told, 2 s, so 1 s taken is a pace of 0.5; the runs' own share, 0.1
    // each, is the next one's middle, between the assumed ends, and a pace of 1 with it.
    var records = [_]Record{ transient(1, 100, 200, 1), transient(2, 100, 200, 1), transient(3, 100, 200, 1) };
    for (&records) |*record| {
        record.awake = 0.1;
        record.waking_seconds = 5;
    }
    var told: Habits = .{ .steps = .exactly(1), .iterations = .exactly(2), .awake = assumed(.tran).awake, .runs = 3 };
    try testing.expectApproxEqRel(@as(f64, 0.5), pace(&records, .tran, 7, told).?.ratio.middle, 1e-12);
    told.awake = habits(&records, .tran, 99).awake;
    try testing.expectEqual(Range{ .low = 0.005, .middle = 0.1, .high = 0.6 }, told.awake);
    try testing.expectApproxEqRel(@as(f64, 1), pace(&records, .tran, 7, told).?.ratio.middle, 1e-12);
}

test "nineteen runs are their own range" {
    // Oracle: the rule of `runs_cover`: runs at 1.00 to 1.18 of their price, unwidened.
    var records: [19]Record = undefined;
    for (&records, 0..) |*record, index| record.* = transient(index, 100, 200, 1 + 0.01 * @as(f64, @floatFromInt(index)));
    const told: Habits = .{ .steps = .exactly(1), .iterations = .exactly(2), .runs = 19 };
    try testing.expectEqual(Range{ .low = 1, .middle = 1.09, .high = 1.18 }, pace(&records, .tran, 7, told).?.ratio);
}

test "a log reads back what was written and skips what it cannot read" {
    // Oracle: the round trip, with a line cut short and a record of no time between two sound ones.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    const first = transient(1, 110, 275, 1.25);
    const second = transient(std.math.maxInt(u64), 120, 240, 3);
    try write(first, &text.writer);
    try text.writer.writeAll(".{ .kind = .tran, .circ\n");
    try write(transient(3, 120, 240, 0), &text.writer);
    try write(second, &text.writer);
    const read = try parse(gpa, arena.allocator(), text.written());
    try testing.expectEqual(@as(u32, 2), read.unread);
    try testing.expectEqualDeep(@as([]const Record, &.{ first, second }), read.records);
    try testing.expect(!first.missed());
    try testing.expect(second.missed());
}
