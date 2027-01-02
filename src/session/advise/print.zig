//! An answer as a person reads it, on a phone's width, and as a program
//! does: the time as a range, the way picked and why, the next way and its
//! time, what the time rests on, what it needs, and how to choose otherwise.
//! Cites: docs/DECISIONS.md FC9.
//!
//! Contents:
//! - `pub fn print(answer: *const Answer, known: Known, writer: *std.Io.Writer) std.Io.Writer.Error!void`
//! - `pub fn printJson(answer: *const Answer, known: Known, writer: *std.Io.Writer) std.Io.Writer.Error!void`
//! - `pub fn printRefusal(why: ?run.Refusal, writer: *std.Io.Writer) std.Io.Writer.Error!void`: why a run was refused, in one clause.
//! - `pub const Duration = struct`: seconds in the unit a person would say them in.
//!     - `pub fn format(duration: Duration, writer: *std.Io.Writer) std.Io.Writer.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const forecast = @import("forecast");
const plan = @import("plan");
const asking = @import("ask.zig");
const Answer = asking.Answer;
const Known = asking.Known;
const Option = asking.Option;

/// Seconds, written in the unit a person would say them in.
pub const Duration = struct {
    seconds: f64,

    /// Two digits, or three from 100 up: 1.8 ms, 24 s, 3.5 min.
    pub fn format(duration: Duration, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        const units = [_]struct { f64, []const u8 }{ .{ 86400, "days" }, .{ 3600, "h" }, .{ 60, "min" }, .{ 1, "s" }, .{ 1e-3, "ms" }, .{ 1e-6, "us" } };
        const size, const name = for (units, 0..) |unit, index| {
            // A unit is used from one and a half of it: 80 s, not 1.3 min.
            if (duration.seconds >= unit[0] * @as(f64, if (index < 3) 1.5 else 1)) break unit;
        } else units[units.len - 1];
        const count = duration.seconds / size;
        if (count < 9.95) try writer.print("{d:.1} {s}", .{ count, name }) else try writer.print("{d:.0} {s}", .{ count, name });
    }
};

/// A count within its range: `213`, or `213 to 640`.
const Counted = struct {
    range: forecast.Range,

    pub fn format(counted: Counted, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        const range = counted.range;
        try writer.print("{d:.0}", .{range.low});
        if (@round(range.high) > @round(range.low)) try writer.print(" to {d:.0}", .{range.high});
    }
};

/// Writes `answer` as lines of at most 44 characters, but for the names of hardware.
pub fn print(answer: *const Answer, known: Known, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    if (answer.refusal) |why| {
        try writer.writeAll("This circuit would not run: ");
        try printRefusal(why, writer);
        return writer.writeByte('\n');
    }
    if (answer.omitted_noise.len > 0) {
        // First, for it changes what the answer is worth and not how long it takes.
        try writer.writeAll("NOISE WILL BE TOO LOW: not counted are\n");
        for (answer.omitted_noise) |one| try writer.print("  {s} of {s}\n    ({d} devices, batch {d})\n", .{ one.source, one.model, one.devices, one.batch });
        try writer.writeByte('\n');
    }
    const best = answer.pick() orelse &answer.options[0];
    const seconds = best.seconds;
    var missing = best.unpriced();
    if (missing.count() == 0 and !answer.uncovered) {
        // Until runs here are logged the middle rests on what other circuits did: it is no answer by itself.
        if (paceOf(best) != null) try writer.print("About {f}\n  between", .{said(seconds.middle)}) else try writer.writeAll("Between");
        try writer.print(" {f} and {f}\n", .{ said(seconds.low), said(seconds.high) });
    } else {
        // A sum with a part missing is no estimate: only its low end means something.
        try writer.print("At least {f}. NOT AN ESTIMATE:\n", .{said(seconds.low)});
        if (answer.uncovered) try writer.writeAll("  an analysis here has no forecast\n");
        var stages = missing.iterator();
        while (stages.next()) |region| try writer.print("  no price for {t}\n", .{region});
    }

    try writer.writeAll("\nRuns on ");
    try printWhere(best, writer);
    try writer.print("\n  {s}\n", .{reasonOf(answer, best)});
    if (answer.runnerUp()) |next| {
        try writer.writeAll("Next: ");
        try printWhere(next, writer);
        if (next.unpriced().count() == 0) try writer.print(", {f}\n", .{said(next.seconds.middle)}) else try writer.writeAll(", no price\n");
        if (next.standing != .runs) try writer.print("  {s}\n", .{next.standing.text()});
    }
    if (best.queries[0].plan.reasonOf(.evaluate) == .card_by_pin) try writer.print("On a graphics card with evaluate={t}\n", .{if (known.calibration.card) |card| card.backend else .cuda});

    try writer.writeAll("\nRests on\n");
    try printBasis(best, known, writer);
    try printCounts(best, writer);

    const placed = &best.queries[0].plan;
    try writer.print("\nMethod {t}, {t},\n  {t}, vectors of {d}\n", .{ placed.what.integrator, placed.what.linear, placed.where.ordering, placed.where.lane_width.lanes() });
    if (best.published) |point| try writer.print("Publishes {s}\n  (published={t}, a setting of yours)\n", .{ if (point == .linearised) "ngspice's point of each step" else "each step's updated point", point });
    if (placed.where.window > 1) try writer.print("{d} time steps solved at once\n", .{placed.where.window});
    try writer.print("Memory at least {d} MB\n", .{@max(1, answer.bytes >> 20)});
    try writer.writeAll("Change it with threads=1, evaluate=cpu,\n  linear=sparse_lu, lane_width=w4 and others\n");
}

/// Writes `answer` as one JSON object: every option with its terms.
pub fn printJson(answer: *const Answer, known: Known, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    var json: std.json.Stringify = .{ .writer = writer, .options = .{ .whitespace = .indent_2 } };
    try json.beginObject();
    try json.objectField("refused");
    try json.write(if (answer.refusal) |why| @as(?[]const u8, @tagName(why)) else null);
    try json.objectField("calibrated_here");
    try json.write(known.measuredHere());
    try json.objectField("setup_seconds");
    try json.write(answer.setup_seconds);
    try json.objectField("bytes");
    try json.write(answer.bytes);
    try json.objectField("not_covered");
    try json.write(answer.uncovered);
    // Where this list is not empty the noise of the run is too low.
    try json.objectField("omitted_noise");
    try json.write(answer.omitted_noise);
    // The first option is the pick where it runs.
    try json.objectField("options");
    try json.beginArray();
    for (answer.options) |*option| try optionJson(option, &json);
    try json.endArray();
    try json.endObject();
    try writer.writeByte('\n');
}

/// Says in one clause why a run was refused. Asserts that it was.
pub fn printRefusal(why: @FieldType(Answer, "refusal"), writer: *std.Io.Writer) std.Io.Writer.Error!void {
    switch (why.?) {
        .pin => |pin| try writer.print("{t} cannot be pinned that way ({t})", .{ pin.field, pin.cause }),
        .not_built => |field| try writer.print("this build has no body for that {t}", .{field}),
        .published => |point| try writer.print("no such run publishes the {t} point", .{point}),
        .parameter => |fault| try writer.print("no derivative by {s} of batch {d}: {t}", .{ fault.name, fault.batch, fault.why }),
        .charge => |kind| try writer.print("a charge of {s} is a sum along a transient's path, which this analysis does not walk", .{device.nameOf(kind)}),
        .held => |clash| if (std.math.isNan(clash.stands)) try writer.print("unknown {d} cannot be held at {d} V: a controlled source gives its volts", .{ clash.node.index(), clash.asked }) else try writer.print("unknown {d} cannot be held at {d} V: it stands at {d} V, by a source or by another held node", .{ clash.node.index(), clash.asked, clash.stands }),
        .excess => |one| switch (one.what) {
            .harmonics => try writer.print("a period is solved with at most {d} harmonics, twice what a '.hb' may give out, not with {d}", .{ one.most, one.asked }),
            .samples => try writer.print("a small signal or a noise is about a period of at most {d} samples, not of {d}", .{ one.most, one.asked }),
            .sidebands => try writer.print("a period of these samples has {d} sidebands on each side, not {d}", .{ one.most, one.asked }),
        },
        .delay => |batch| try writer.print("batch {d} is of transmission lines, and this analysis has no way to say a delay", .{batch.index()}),
        .hysteresis => |kind| try writer.print("{s} has hysteresis: it stands where the points before left it, and the points of this sweep do not know one another", .{device.nameOf(kind)}),
        .position => |kind| try writer.print("{s} keeps a position from one point of time to the next, which this analysis does not carry; a transient does", .{device.nameOf(kind)}),
        .samples => |kind| try writer.print("{s} takes its input at moments of its own, a filter in z, and what it does by frequency nobody here can say", .{device.nameOf(kind)}),
        .events => |kind| try writer.print("{s} waits for something in time, an event or a delay, which this program does not watch for yet", .{device.nameOf(kind)}),
        .module => |kind| try writer.print("{s} asks for the time, and this analysis does not go from one point of time to the next: a transient does", .{device.nameOf(kind)}),
        .steps => |steps| try writer.print("steps of {e} s at the longest{s} cannot be taken to {e} s: they are no numbers beside it", .{ steps.longest, if (steps.line != null) ", half the shortest delay of a line," else "", steps.end }),
        .structurally_singular => try writer.writeAll("its matrix is singular whatever its values"),
        .off_card => |bar| switch (bar) {
            .transient => try writer.writeAll("a card runs one transient, on ngspice's grid by the trapezoid, that watches no crossing"),
            .matrix => try writer.writeAll("a card solves behind a held factor, which this matrix has none of, or is too large for"),
            .current => try writer.writeAll("a card solves for node voltages alone, and a current is an unknown here: a coil's, a controlled voltage's, or that of a source between two nodes"),
            .transistor => try writer.writeAll("no transistor of it has a kernel made for a card"),
            .state => |kind| try writer.print("{s} keeps something from one step to the next, and a card takes many steps at once", .{device.nameOf(kind)}),
            .module => |kind| try writer.print("{s} came with the deck, and a card runs the models of the build alone", .{device.nameOf(kind)}),
            .charge => |kind| try writer.print("{s} holds a charge by constants, which the host beside a card does not evaluate", .{device.nameOf(kind)}),
            .wire => try writer.writeAll("a wire of resistors is held by so small a capacitance that it needs an equation of its own, which a card has no place for"),
        },
        .card => |room| try writer.print("the card {f}", .{room}),
        .out_of_memory => try writer.writeAll("memory ran out while planning it"),
    }
}

// ---- private ----

fn said(seconds: f64) Duration {
    return .{ .seconds = seconds };
}

/// Where runs like `option`'s landed here; null until enough are logged.
fn paceOf(option: *const Option) ?forecast.history.Pace {
    return if (option.queries[0].forecast) |one| one.pace else null;
}

/// `the CPU, 2 threads` or `the card (cuda)`, and how many steps at once.
fn printWhere(option: *const Option, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    const window = option.queries[0].plan.where.window;
    if (window > 1) try writer.print("{d} steps at once on ", .{window});
    const backend = option.queries[0].plan.where.evaluate;
    if (backend != .cpu) return writer.print("the card ({t})", .{backend});
    try writer.print("the CPU, {d} thread{s}", .{ option.threads, if (option.threads == 1) "" else "s" });
}

/// Why `best` is the pick, in one clause.
fn reasonOf(answer: *const Answer, best: *const Option) []const u8 {
    if (best.standing != .runs) return best.standing.text();
    var running: usize = 0;
    for (answer.options) |option| running += @intFromBool(option.standing == .runs);
    if (running == 1) return "the one way it can run here";
    // The second is quicker by less than another thread must earn (`ask.better`).
    for (answer.options[1..]) |*next| if (next.standing == .runs) {
        if (next.seconds.middle < best.seconds.middle) return "as quick as on more threads, near enough";
        break;
    };
    return "the quicker of the ways it can run here";
}

/// What the prices rest on, and what a missing calibration costs.
fn printBasis(best: *const Option, known: Known, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    const basis = best.basis();
    try writer.print("  prices {s}\n", .{basis.text()});
    if (paceOf(best)) |pace| try writer.print("  and by where {d} runs landed here\n", .{pace.runs});
    if (!known.measuredHere()) {
        try writer.print("  NOT CALIBRATED: each price may be off {d:.0}x,\n  not {d:.1}x. Calibrate this machine first.\n", .{ forecast.Basis.borrowed.band(), forecast.Basis.measured.band() });
    }
}

/// The rounds of each query, and the runs they rest on.
fn printCounts(best: *const Option, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    for (best.queries) |told| {
        const one = &(told.forecast orelse continue);
        const kind: forecast.Kind = told.extent.?;
        switch (kind) {
            .tran => try writer.print("  {f} time steps,\n  {f} iterations", .{ Counted{ .range = one.rounds.steps }, Counted{ .range = one.rounds.iterations } }),
            .dc => try writer.print("  {d:.0} points, {f} iterations", .{ one.rounds.steps.middle, Counted{ .range = one.rounds.iterations } }),
            .op => try writer.print("  start: {f} iterations", .{Counted{ .range = one.rounds.iterations }}),
            .ac => {
                try writer.print("  {d:.0} frequencies\n", .{one.rounds.steps.middle});
                continue;
            },
        }
        const habits = one.habits;
        if (habits.same_circuit) {
            try writer.writeAll(",\n  as this circuit took before\n");
        } else if (habits.runs == 0) {
            try writer.writeAll(",\n  assumed: no such run is logged yet\n");
        } else try writer.print(",\n  from {d} logged run{s}\n", .{ habits.runs, if (habits.runs == 1) "" else "s" });
    }
}

fn optionJson(option: *const Option, json: *std.json.Stringify) std.json.Stringify.Error!void {
    try json.beginObject();
    try json.objectField("runs");
    try json.write(option.standing == .runs);
    try json.objectField("standing");
    try json.write(option.standing);
    try json.objectField("backend");
    try json.write(option.queries[0].plan.where.evaluate);
    try json.objectField("threads");
    try json.write(option.threads);
    try json.objectField("advised_threads");
    try json.write(option.queries[0].plan.where.threads);
    try json.objectField("seconds");
    try json.write(option.seconds);
    try json.objectField("basis");
    try json.write(option.basis());
    // Where this list is not empty the seconds are a least time, not an estimate.
    try json.objectField("unpriced");
    try json.beginArray();
    var missing = option.unpriced();
    var stages = missing.iterator();
    while (stages.next()) |region| try json.write(region);
    try json.endArray();
    try json.objectField("published");
    try json.write(option.published);
    try json.objectField("plan");
    try json.write(.{ .what = option.queries[0].plan.what, .where = option.queries[0].plan.where });
    try json.objectField("queries");
    try json.beginArray();
    for (option.queries) |told| {
        const one = &(told.forecast orelse continue);
        try json.beginObject();
        try json.objectField("analysis");
        try json.write(@as(forecast.Kind, told.extent.?));
        try json.objectField("seconds");
        try json.write(one.seconds);
        try json.objectField("steps");
        try json.write(one.rounds.steps);
        try json.objectField("iterations");
        try json.write(one.rounds.iterations);
        try json.objectField("awake");
        try json.write(if (told.plan.what.bypass == .budget) @as(?forecast.Range, one.habits.awake) else null);
        try json.objectField("logged_runs");
        try json.write(one.habits.runs);
        try json.objectField("pace");
        try json.write(if (one.pace) |pace| @as(?forecast.Range, pace.ratio) else null);
        try json.objectField("stages");
        try json.beginArray();
        for (one.terms) |term| try json.write(.{
            .stage = term.region,
            .rounds = term.rounds.middle,
            .nanoseconds = if (term.price) |known| @as(?f64, known.nanoseconds) else null,
            .basis = if (term.price) |known| @as(?forecast.Basis, known.basis) else null,
        });
        try json.endArray();
        try json.endObject();
    }
    try json.endArray();
    try json.endObject();
}

// ---- tests ----

const testing = std.testing;

test Duration {
    // Oracle: how a person says them.
    const cases = [_]struct { f64, []const u8 }{
        .{ 0.0018, "1.8 ms" }, .{ 0.024, "24 ms" }, .{ 1, "1.0 s" }, .{ 80, "80 s" }, .{ 210, "3.5 min" }, .{ 7200, "2.0 h" }, .{ 3e-7, "0.3 us" }, .{ 864000, "10 days" },
    };
    var buffer: [32]u8 = undefined;
    for (cases) |case| try testing.expectEqualStrings(case[1], try std.fmt.bufPrint(&buffer, "{f}", .{said(case[0])}));
}
