//! An independent source's card: what follows its nodes in; its value at
//! rest, its small signal and its shape over time out. A value left out takes
//! ngspice's default, which for a pulse, a sine and an exponential rests on
//! the step and the end of the deck's transient.
//! Cites: ngspice 47 `spicelib/devices/vsrc/vsrcload.c` (the defaults, and
//! that one given as zero is left out too), `vsrcpar.c` (the keywords); ESpice
//! `src/frontend/net_cards.zig` `sourceDc` (a `dc` without a value is none).
//!
//! Contents:
//! - `pub const Clock = struct`: what the defaults rest on.
//! - `pub const Source = struct`: a source as its card gives it.
//! - `pub fn read(evaluator: *Evaluator, cursor: *Cursor, clock: ?Clock) Error!Source`

const std = @import("std");
const waveform = @import("core").circuit.waveform;
const expression = @import("reader").expression;
const names = @import("reader").names;
const Cursor = @import("reader").cursor.Cursor;
const Place = @import("reader").cursor.Place;
const Notes = @import("reader").notes.Notes;
const Code = @import("reader").notes.Code;
const Evaluator = expression.Evaluator;
const Error = Notes.Error;

/// The step and the end of the deck's transient, in seconds.
pub const Clock = struct { step: f64, end: f64 };

/// A source as its card gives it, in volts or amperes.
pub const Source = struct {
    /// Its value at rest, when the card names one.
    constant: ?f64 = null,
    /// Its small signal: magnitude, and phase in degrees. Zero: it carries none.
    magnitude: f64 = 0,
    phase: f64 = 0,
    shape: ?waveform.Shape = null,
    /// How many of it stand side by side: a current source's alone.
    parallel: f64 = 1,
    /// Its number as a port, 0 for none, and the ohms a port has in series.
    port: u32 = 0,
    ohms: f64 = 50,
};

/// The most ports of a circuit: each is a run of its own, and their parameters are three columns a pair.
const ports_max = 1000;

const Keyword = enum { dc, ac, m, pulse, sin, sine, pwl, td, r, exp, sffm, am, trnoise, trrandom, external, pat, distof1, distof2, portnum, z0 };

/// Reads the words after a source's nodes. The corners of a `pwl` live in the
/// evaluator's arena. `clock` is null in a deck without a transient, whose
/// sources stay at their value at rest.
pub fn read(evaluator: *Evaluator, cursor: *Cursor, clock: ?Clock) Error!Source {
    var source: Source = .{};
    while (cursor.item()) |item| {
        const word = if (item.key != 0) names.spelled(&item.key) else word: {
            if (!std.ascii.isAlphabetic(cursor.peek())) break :word "dc";
            const start = cursor.at;
            const name = cursor.name();
            const known = std.meta.stringToEnum(Keyword, names.spelled(&name));
            if (known == .dc and !valueFollows(evaluator, cursor.*)) continue;
            // A word that is no keyword is a parameter: the value at rest.
            if (known == null) cursor.at = start;
            break :word if (known) |keyword| @tagName(keyword) else "dc";
        };
        switch (std.meta.stringToEnum(Keyword, word) orelse return evaluator.refuse(.unsupported, item.place, "a source has no '{s}'", .{word})) {
            .dc => {
                if (source.constant != null) return evaluator.refuse(.form, item.place, "'{s}' is a second value at rest, or a word that is not read", .{evaluator.outline.files.wordAt(item.place)});
                source.constant = try evaluator.value(cursor);
                evaluator.becomes(.value, 0);
            },
            .ac => {
                source.magnitude = 1;
                if (opensValue(cursor.peek())) source.magnitude = try evaluator.value(cursor);
                if (opensValue(cursor.peek())) source.phase = try evaluator.value(cursor);
            },
            .pulse => source.shape = try pulse(evaluator, item.place, try numbers(evaluator, cursor, 2, 8), clock),
            .sin, .sine => source.shape = sine(try numbers(evaluator, cursor, 2, 6), clock),
            .pwl => source.shape = try corners(evaluator, item.place, try numbers(evaluator, cursor, 2, std.math.maxInt(u32))),
            .td => {
                const delay = try evaluator.value(cursor);
                const shape = source.shape orelse return evaluator.refuse(.form, item.place, "'td' without a pwl before it", .{});
                if (shape != .pwl) return evaluator.refuse(.form, item.place, "'td' belongs to a pwl", .{});
                const moved = try evaluator.arena.dupe(waveform.Point, shape.pwl);
                for (moved) |*corner| corner.time += delay;
                source.shape = .{ .pwl = moved };
            },
            .m => source.parallel = try evaluator.value(cursor),
            .r => if (try evaluator.value(cursor) >= -0.5) return evaluator.refuse(.unsupported, item.place, "a pwl that repeats is not built", .{}),
            .exp => source.shape = try exponential(evaluator, item.place, try numbers(evaluator, cursor, 2, 6), clock),
            .sffm, .am, .trnoise, .trrandom, .external, .pat => return evaluator.refuse(.unsupported, item.place, "the engine has no '{s}' source", .{word}),
            .portnum => {
                const number = try evaluator.value(cursor);
                if (!(number >= 0 and number <= ports_max) or number != @trunc(number)) return evaluator.refuse(.value, item.place, "'portnum' counts the ports from 1, not {d}", .{number});
                source.port = @intFromFloat(number);
            },
            .z0 => {
                source.ohms = try evaluator.value(cursor);
                if (!(source.ohms > 0) or !std.math.isFinite(source.ohms)) return evaluator.refuse(.value, item.place, "'z0' is a resistance above zero, not {d}", .{source.ohms});
            },
            .distof1, .distof2 => {
                try evaluator.notes.warn(&evaluator.outline.files, .ignored, item.place, "'{s}' of a source is not read: no analysis here asks for it", .{word});
                while (opensValue(cursor.peek())) _ = try evaluator.value(cursor);
            },
        }
    }
    return source;
}

// ---- private ----

/// Whether `byte` opens a value that is no name.
fn opensValue(byte: u8) bool {
    return switch (byte) {
        '0'...'9', '.', '+', '-', '{', '\'' => true,
        else => false,
    };
}

/// Whether what stands at `cursor` is a value, and not the card's end or its next keyword.
fn valueFollows(evaluator: *const Evaluator, cursor: Cursor) bool {
    var ahead = cursor;
    const item = ahead.item() orelse return false;
    if (item.key != 0 or !std.ascii.isAlphabetic(ahead.peek())) return item.key == 0;
    const name = ahead.name();
    return std.meta.stringToEnum(Keyword, names.spelled(&name)) == null or evaluator.knowsParameter(name);
}

/// Refuses what ngspice alone reads inside the brackets of a shape: a `DC=`, and a pair in brackets of its own.
fn tellInside(evaluator: *Evaluator, cursor: Cursor) Error!void {
    var ahead = cursor;
    const place = cursor.place();
    if (ahead.peek() == '(') {
        ahead.skipEnclosed('(', ')');
        var inside = cursor;
        inside.end = ahead.at - 1;
        inside.at += 1;
        _ = inside.peek();
        inside.skipUnbroken();
        // Behind its first value the next one, and no operator.
        if (inside.peek() != 0 and std.mem.findScalar(u8, "+-*/^%\\<>=!&|?", inside.peek()) == null) return evaluator.refuse(.form, place, "the numbers of a shape stand without brackets of their own: 'pwl(0 0 1u 1)'", .{});
    } else if (std.ascii.isAlphabetic(ahead.peek())) {
        const word = ahead.word();
        if (ahead.peek() == '=' and ahead.text[ahead.at + 1] != '=') return evaluator.refuse(.form, place, "'{s}=' inside the brackets of a shape is not read: it stands before the shape's name", .{word});
    }
}

/// A shape's numbers, in parentheses or not; between `least` and `most` of them.
fn numbers(evaluator: *Evaluator, cursor: *Cursor, least: u32, most: u32) Error![]const f64 {
    const place = cursor.place();
    const enclosed = cursor.take('(');
    var list: std.ArrayList(f64) = .empty;
    while (true) {
        const byte = cursor.peek();
        if (byte == 0 or (enclosed and byte == ')')) break;
        if (byte == ',') {
            cursor.at += 1;
            continue;
        }
        // Outside parentheses a name may be the next keyword.
        if (!enclosed and !opensValue(byte)) break;
        if (enclosed) try tellInside(evaluator, cursor.*);
        try list.append(evaluator.arena, try evaluator.value(cursor));
    }
    if (enclosed and !cursor.take(')')) return evaluator.refuse(.form, place, "a '(' without its ')'", .{});
    if (list.items.len < least or list.items.len > most) return evaluator.refuse(.form, place, "this source takes {d} numbers or more, up to {d}, not {d}", .{ least, most, list.items.len });
    for (list.items) |value| if (!std.math.isFinite(value)) return evaluator.refuse(.value, place, "a source's numbers are finite", .{});
    return list.items;
}

/// Number `index` of `given`, or `otherwise` where it is left out or zero.
fn orElse(given: []const f64, index: usize, otherwise: f64) f64 {
    return if (index < given.len and given[index] != 0) given[index] else otherwise;
}

/// The same where a negative number is left out too, as ngspice reads a pulse's times.
fn aboveZero(given: []const f64, index: usize, otherwise: f64) f64 {
    return if (index < given.len and given[index] > 0) given[index] else otherwise;
}

fn pulse(evaluator: *Evaluator, place: Place, given: []const f64, clock: ?Clock) Error!waveform.Shape {
    const told = clock orelse return .{ .constant = given[0] };
    var shape: waveform.Pulse = .{
        .low = given[0],
        .high = given[1],
        .delay = orElse(given, 2, 0),
        .rise = aboveZero(given, 3, told.step),
        .fall = aboveZero(given, 4, told.step),
        // A width of zero is one, and so is none after both edges.
        .width = if (given.len == 5) 0 else if (given.len > 5 and given[5] >= 0) given[5] else told.end,
        .period = aboveZero(given, 6, told.end),
    };
    if (orElse(given, 7, 0) > 0) return evaluator.refuse(.unsupported, place, "a pulse of a number of periods is not built", .{});
    const whole = shape.rise + shape.width + shape.fall;
    if (whole <= shape.period) return .{ .pulse = shape };
    // Times that add up to the period but for a rounding do, as 1n, 8n and 1n to 10n.
    if (whole <= (1 + 1e-9) * shape.period) {
        shape.width = @max(0, (1 - 1e-12) * shape.period - shape.rise - shape.fall);
        return .{ .pulse = shape };
    }
    const period = shape.period;
    shape.period = 0;
    // One period or more of the run: the pulse never comes again.
    if (shape.delay + period >= told.end) return .{ .pulse = shape };
    return cutOff(evaluator, place, shape, period, told);
}

/// A pulse longer than its period, by its corners in the run: each period begins at `low` anew, wherever the one before it
/// had come to. ngspice falls there within the step it happens to take; this one falls in a thousandth of the deck's.
fn cutOff(evaluator: *Evaluator, place: Place, once: waveform.Pulse, period: f64, told: Clock) Error!waveform.Shape {
    const periods = @ceil((told.end - once.delay) / period);
    if (periods > 1 << 20) return evaluator.refuse(.value, place, "a pulse longer than its period, {d} times in the run", .{periods});
    const last = period - @min(period, told.step) / 1000;
    var parameters: [7]f64 = undefined;
    var alone = once;
    alone.delay = 0;
    (waveform.Shape{ .pulse = alone }).store(&parameters);
    var list: std.ArrayList(waveform.Point) = .empty;
    for (0..@intFromFloat(periods)) |count| {
        const start = once.delay + @as(f64, @floatFromInt(count)) * period;
        var before: f64 = -1;
        for ([_]f64{ 0, once.rise, once.rise + once.width, last }) |phase| {
            if (phase <= before or phase > last) continue;
            try list.append(evaluator.arena, .{ .time = start + phase, .volts = waveform.value(.pulse, &parameters, phase) });
            before = phase;
        }
    }
    return .{ .pwl = list.items };
}

fn sine(given: []const f64, clock: ?Clock) waveform.Shape {
    const told = clock orelse Clock{ .step = 0, .end = 1 };
    return .{ .sine = .{
        .offset = given[0],
        .amplitude = given[1],
        .frequency = orElse(given, 2, 1 / told.end),
        .delay = orElse(given, 3, 0),
        .damping = orElse(given, 4, 0),
        .phase = orElse(given, 5, 0),
    } };
}

/// What is left out or zero is the step, and the fall's delay a step after the rise's.
fn exponential(evaluator: *Evaluator, place: Place, given: []const f64, clock: ?Clock) Error!waveform.Shape {
    const told = clock orelse return .{ .constant = given[0] };
    const rise_delay = orElse(given, 2, told.step);
    const shape: waveform.Exponential = .{
        .from = given[0],
        .to = given[1],
        .rise_delay = rise_delay,
        .rise = orElse(given, 3, told.step),
        .fall_delay = orElse(given, 4, rise_delay + told.step),
        .fall = orElse(given, 5, told.step),
    };
    if (shape.rise < 0 or shape.fall < 0) return evaluator.refuse(.value, place, "a time constant below zero", .{});
    return .{ .exponential = shape };
}

fn corners(evaluator: *Evaluator, place: Place, given: []const f64) Error!waveform.Shape {
    if (given.len % 2 != 0) return evaluator.refuse(.form, place, "a pwl is pairs of a time and a value", .{});
    const list = try evaluator.arena.alloc(waveform.Point, given.len / 2);
    for (list, 0..) |*corner, index| {
        corner.* = .{ .time = given[2 * index], .volts = given[2 * index + 1] };
        if (index > 0 and corner.time <= list[index - 1].time) return evaluator.refuse(.value, place, "a pwl's times ascend: {e} follows {e}", .{ corner.time, list[index - 1].time });
    }
    return .{ .pwl = list };
}

// ---- tests ----

const testing = std.testing;
const exec = @import("exec");
const outlines = @import("reader").outline;
const walk = @import("reader").walk.walk;

/// Reads `card`, what follows a source's nodes.
fn readCard(arena: std.mem.Allocator, card: []const u8, clock: ?Clock, notes: *Notes) !Source {
    var pool: exec.Pool = try .init(testing.allocator, testing.io, 1);
    defer pool.deinit(testing.allocator);
    const body = try std.mem.concat(arena, u8, &.{ "t\n.param level=2\nv1 a 0 ", card, "\n" });
    var outline: outlines.Outline = .{};
    try walk(&outline, arena, testing.io, &pool, notes, try outline.files.add(arena, &pool, "deck", body));
    var frame: expression.Frame = try .init(arena, &outline, 0, null, .unread);
    var evaluator: Evaluator = .{ .outline = &outline, .notes = notes, .arena = arena, .frame = &frame };
    var cursor = outline.files.at(.{ .at = @intCast(body.len - card.len - 1), .file = 0 });
    return read(&evaluator, &cursor, clock);
}

test "a source's card gives its rest, its small signal and its shape" {
    // Oracle: ngspice's `vsrcload.c` and `vsrcpar.c`, by hand.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: Notes = .init(testing.allocator);
    defer notes.deinit();
    const clock: Clock = .{ .step = 1e-12, .end = 1e-8 };
    const cases = [_]struct { []const u8, Source }{
        .{ "1.5", .{ .constant = 1.5 } },
        .{ "DC=1.5 AC", .{ .constant = 1.5, .magnitude = 1 } },
        .{ "level ac 2 90", .{ .constant = 2, .magnitude = 2, .phase = 90 } },
        .{ "dc {level*2} ac {level}", .{ .constant = 4, .magnitude = 2 } },
        .{ "pulse(0 1)", .{ .shape = .{ .pulse = .{ .low = 0, .high = 1, .rise = 1e-12, .fall = 1e-12, .width = 1e-8, .period = 0 } } } },
        .{ "PULSE 0 1 1n 2n 3n", .{ .shape = .{ .pulse = .{ .low = 0, .high = 1, .delay = 1.0000000000000001e-9, .rise = 2.0000000000000001e-9, .fall = 3.0000000000000004e-9, .width = 0, .period = 1e-8 } } } },
        .{ "3 sin(0, level, 1e6) ac 1", .{ .constant = 3, .magnitude = 1, .shape = .{ .sine = .{ .offset = 0, .amplitude = 2, .frequency = 1e6 } } } },
        .{ "exp(0 1)", .{ .shape = .{ .exponential = .{ .from = 0, .to = 1, .rise_delay = 1e-12, .rise = 1e-12, .fall_delay = 2e-12, .fall = 1e-12 } } } },
        .{ "EXP(0.5 2 0 4 2 8)", .{ .shape = .{ .exponential = .{ .from = 0.5, .to = 2, .rise_delay = 1e-12, .rise = 4, .fall_delay = 2, .fall = 8 } } } },
        .{ "pwl(0 0 1 2) td=1", .{ .shape = .{ .pwl = &.{ .{ .time = 1, .volts = 0 }, .{ .time = 2, .volts = 2 } } } } },
    };
    for (cases) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        try testing.expectEqualDeep(case[1], try readCard(arena.allocator(), case[0], clock, &notes));
    }
    // Without a transient nothing moves, and no default has anything to rest on.
    try testing.expectEqualDeep(Source{ .shape = .{ .constant = 3 } }, try readCard(arena.allocator(), "pulse(3 1)", null, &notes));
}

test "a pulse longer than its period begins anew at the period's end" {
    // Oracle: by hand, after ngspice 47's `vsrcload.c`, which takes the time in the period and then the pulse.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var notes: Notes = .init(testing.allocator);
    defer notes.deinit();
    for ([_]struct { []const u8, []const [2]f64 }{
        // Cut off at the top.
        .{ "pulse(0 1 1n 1n 1n 30n 20n)", &.{ .{ 0.5, 0 }, .{ 1.5, 0.5 }, .{ 10, 1 }, .{ 20.99, 1 }, .{ 21, 0 }, .{ 21.5, 0.5 }, .{ 40.99, 1 }, .{ 41, 0 }, .{ 59, 1 } } },
        // Cut off on its way down, a quarter of it done.
        .{ "pulse(0 1 0 1n 4n 8n 10n)", &.{ .{ 9, 1 }, .{ 9.5, 0.875 }, .{ 9.99, 0.7525 }, .{ 10, 0 }, .{ 10.5, 0.5 }, .{ 55, 1 } } },
        // Cut off on its way up.
        .{ "pulse(0 1 0 20n 1n 1n 10n)", &.{ .{ 5, 0.25 }, .{ 9.99, 0.4995 }, .{ 10, 0 }, .{ 55, 0.25 } } },
        // Its times add up to the period but for a rounding: no pulse is cut.
        .{ "pulse(0 1 0 1n 1n 8n 10n)", &.{ .{ 9, 1 }, .{ 9.5, 0.5 }, .{ 10, 0 }, .{ 10.5, 0.5 }, .{ 59.5, 0.5 } } },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        const shape = (try readCard(arena.allocator(), case[0], .{ .step = 1e-10, .end = 6e-8 }, &notes)).shape.?;
        const parameters = try arena.allocator().alloc(f64, shape.parameterCount());
        shape.store(parameters);
        for (case[1]) |due| try testing.expectApproxEqAbs(due[1], waveform.value(shape, parameters, due[0] * 1e-9), 1e-6);
    }
}

test "a source the engine has no shape for is refused" {
    // Oracle: by hand.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{ "sffm(0 1 1n)", "exp(0)", "exp(0 1 1n -1n)", "pwl(0 0 0 1)", "pwl(0 0 1)", "pulse(1)", "pulse(0 1 0 1f 1f 5f 2f)", "pulse(0 1", "nobody", "colour=1", "0 3", "dc 1 3" }) |card| {
        var notes: Notes = .init(testing.allocator);
        defer notes.deinit();
        errdefer std.debug.print("{s}\n", .{card});
        try testing.expectError(error.Refused, readCard(arena.allocator(), card, .{ .step = 1e-12, .end = 1e-8 }, &notes));
    }
}
