//! Lines: a `T` card, or an `O` or a `Y` with its `.model`, in; the line's impedance, its delay, what it loses and where it
//! starts out. The core's model `line` keeps what travels on it, and one instance of it does for all three (docs/DECISIONS.md
//! T17, T18, NL28; research/lines/README.md).
//! Cites: ngspice 47 `spicelib/parser/{inp2t,inp2o,inp2y}.c`, `devices/tra/{traparam,trasetup,tratemp}.c` (what a T may say,
//! `nl / f`), `devices/ltra/{ltra,ltraset}.c` and `devices/txl/txl.c` (the two models, and which of R, L, G and C make a line).
//!
//! Contents:
//! - `pub const Line`: one line as the core takes it.
//! - `pub const letters`: the elements that are lines.
//! - `pub fn of(elaborator: *Elaborator, template: *const Template, letter: u8, parallel: f64) Error![]const Line`

const std = @import("std");
const device = @import("device");
const names = @import("names.zig");
const Code = @import("notes.zig").Code;
const Elaborator = @import("elaborate.zig").Elaborator;
const Evaluator = @import("expression.zig").Evaluator;
const Notes = @import("notes.zig").Notes;
const Place = @import("cursor.zig").Place;
const Template = @import("template.zig").Template;
const Error = Notes.Error;

/// The core's own: what an instance of its model `line` has.
pub const Line = device.Device(.line).Instance;

/// One without loss, and ngspice's two that lose, `ltra` and `txl`.
pub const letters = "toy";

const Key = enum { z0, zo, td, f, nl, ic, v1, i1, v2, i2, rel, abs, len, length };

/// The steps over a line above which its user is told: none is longer than half its delay.
const steps_told = 1e7;

/// Per different text of a line of `letter` what it says, `parallel` of them side by side. A refused one is the core's example.
pub fn of(elaborator: *Elaborator, template: *const Template, letter: u8, parallel: f64) Error![]const Line {
    const evaluator = &elaborator.evaluator;
    const rows = template.of(letter);
    const made = try elaborator.arena.alloc(Line, rows.first.len);
    for (made, rows.first) |*into, row| {
        const place = rows.place[row];
        into.* = (if (letter == 't') ideal(evaluator, place) else lossy(elaborator, letter, place)) catch |err| switch (err) {
            error.Refused => .{},
            error.OutOfMemory => return err,
        };
        const steps = if (elaborator.settings.clock) |clock| 2 * clock.end / into.seconds else 0;
        if (steps > steps_told) try evaluator.notes.warn(&elaborator.outline.files, .unsettled, place, "no step is longer than half this line's delay of {e} s, so the transient takes {e} of them or more: where so short a line does not matter, a wire is the better model", .{ into.seconds, steps });
        if (elaborator.settings.moves and !elaborator.settings.starts and (into.volts_1 != 0 or into.volts_2 != 0 or into.amperes_1 != 0 or into.amperes_2 != 0))
            try evaluator.notes.once(&elaborator.outline.files, .ignored, place, @import("starts.zig").idle_note);
        // Side by side they share the current, and stand at the same volts.
        into.ohms /= parallel;
        into.amperes_1 *= parallel;
        into.amperes_2 *= parallel;
    }
    return made;
}

// ---- private ----

/// `name a+ a- b+ b- z0=ohms td=seconds|f=hertz [nl=waves] [ic=v1,i1,v2,i2]`.
fn ideal(evaluator: *Evaluator, place: Place) Error!Line {
    const files = &evaluator.outline.files;
    var cursor = files.at(place);
    for (0..5) |_| _ = cursor.nodeName();
    var line: Line = .{ .ohms = 0 };
    var hertz: ?f64 = null;
    var waves: f64 = 0.25;
    var delay: ?f64 = null;
    while (cursor.item()) |item| {
        if (item.key == 0) return refuse(evaluator, .form, item.place, "a value without its name: a T is 'z0=' and 'td=', or 'z0=', 'f=' and 'nl='", .{});
        const key = std.meta.stringToEnum(Key, names.spelled(&item.key)) orelse .len;
        const value = try evaluator.value(&cursor);
        switch (key) {
            .z0, .zo => line.ohms = value,
            .td => delay = value,
            .f => hertz = value,
            .nl => waves = value,
            .rel, .abs => try saySteps(evaluator, item.place),
            .ic, .v1, .i1, .v2, .i2 => try start(evaluator, &cursor, key, value, &line),
            .len, .length => return refuse(evaluator, .unsupported, item.place, "'{s}' of a T is not read", .{files.wordAt(item.place)}),
        }
    }
    if (!(line.ohms > 0)) return refuse(evaluator, .value, place, "a line needs its impedance, 'z0=', above zero", .{});
    // With `z0` alone ngspice takes a quarter of a wave at 1 GHz, 0.25 ns, without a word.
    line.seconds = delay orelse waves / (hertz orelse return refuse(evaluator, .value, place, "a line needs its delay, 'td=', or 'f=' and 'nl='", .{}));
    if (!(line.seconds > 0) or !std.math.isFinite(line.seconds)) return refuse(evaluator, .value, place, "a line's delay is above zero, and this one's {e} s", .{line.seconds});
    return line;
}

/// `name a+ a- b+ b- model`, and behind it an O's `[ic=v1,i1,v2,i2]` or a Y's `[len=length]`; the model has R, L, G and C a
/// length, and the length: an O's nowhere else.
fn lossy(elaborator: *Elaborator, letter: u8, place: Place) Error!Line {
    const evaluator = &elaborator.evaluator;
    const files = &evaluator.outline.files;
    var cursor = files.at(place);
    for (0..5) |_| _ = cursor.nodeName();
    _ = cursor.peek();
    const named = cursor.place();
    const model = try elaborator.cards.evaluate(evaluator, try elaborator.cards.find(evaluator, cursor.name(), named, null));
    if (model.letter != letter) return refuse(evaluator, .value, named, "this model is another element's", .{});
    var length = model.worth(if (letter == 'o') "len" else "length") orelse 0;
    var line: Line = .{};
    while (cursor.item()) |item| {
        if (item.key == 0) return refuse(evaluator, .form, item.place, "a value without its name", .{});
        const key = std.meta.stringToEnum(Key, names.spelled(&item.key)) orelse .td;
        const value = try evaluator.value(&cursor);
        switch (key) {
            .ic, .v1, .i1, .v2, .i2 => if (letter == 'o') {
                try start(evaluator, &cursor, key, value, &line);
                continue;
            },
            .len => if (letter == 'y') {
                length = value;
                continue;
            } else return refuse(evaluator, .unsupported, item.place, "the length of an O stands in its .model, 'len='", .{}),
            .length => if (letter == 'y') {
                try evaluator.notes.once(files, .ignored, item.place, "'length=' of a Y's own card is not read, as in ngspice: it is 'len=' there, and 'length=' in the .model");
                continue;
            },
            else => {}, // else: a T's
        }
        return refuse(evaluator, .unsupported, item.place, "'{s}' of an {c} is not read", .{ files.wordAt(item.place), std.ascii.toUpper(letter) });
    }
    for ([_][]const u8{ "rel", "abs", "compactrel", "compactabs" }) |name| if (model.worth(name) != null) try saySteps(evaluator, named);
    const r, const l, const g, const c = .{ model.worth("r") orelse 0, model.worth("l") orelse 0, model.worth("g") orelse 0, model.worth("c") orelse 0 };
    if (g != 0) return refuse(evaluator, .unsupported, named, "a line that leaks along its way ('g') is not built", .{});
    if (r > 0 and c > 0 and l == 0) return refuse(evaluator, .unsupported, named, "a line of 'r' and 'c' alone has no delay: a U with a .model of type urc is one", .{});
    if (!(l > 0 and c > 0 and r >= 0 and length > 0)) return refuse(evaluator, .value, named, "a line needs its 'l' and its 'c' a length above zero, an 'r' that is not below it, and its length: here l={e}, c={e}, r={e}, length {e}", .{ l, c, r, length });
    line.ohms = @sqrt(l / c);
    line.seconds = length * @sqrt(l * c);
    line.loss = r * length / line.ohms;
    if (!(line.seconds > 0) or !std.math.isFinite(line.seconds) or !std.math.isFinite(line.ohms) or !std.math.isFinite(line.loss)) return refuse(evaluator, .value, named, "a line of {e} ohms, {e} s and {e} ohms along it", .{ line.ohms, line.seconds, r * length });
    // At rest one current goes through it and `r len` times that is lost on the way; from anything else ngspice's sums and the core's part.
    const largest = @max(@abs(line.volts_1), @abs(line.volts_2), line.ohms * @abs(line.amperes_1), line.ohms * @abs(line.amperes_2));
    const amiss = @max(line.ohms * @abs(line.amperes_1 + line.amperes_2), @abs(line.volts_1 - line.volts_2 - r * length * line.amperes_1));
    if (elaborator.settings.starts and r > 0 and amiss > 1e-3 * largest) try evaluator.notes.warn(files, .unsettled, place, "no line rests like this: 'ic=v1,i1,v2,i2' needs i2=-i1, and v1-v2 of {e} ohms times i1. What it does first is not told by that, and not as in ngspice", .{r * length});
    return line;
}

/// Where a line starts out under `uic`: one value of it, or the four from `value` on.
fn start(evaluator: *Evaluator, cursor: *@import("cursor.zig").Cursor, key: Key, value: f64, line: *Line) Error!void {
    switch (key) {
        .v1 => line.volts_1 = value,
        .i1 => line.amperes_1 = value,
        .v2 => line.volts_2 = value,
        .i2 => line.amperes_2 = value,
        else => { // else: `ic`, all of them
            line.volts_1 = value;
            for ([_]*f64{ &line.amperes_1, &line.volts_2, &line.amperes_2 }) |next| {
                if (!cursor.another()) break;
                next.* = try evaluator.value(cursor);
            }
        },
    }
}

fn saySteps(evaluator: *Evaluator, place: Place) Error!void {
    try evaluator.notes.once(&evaluator.outline.files, .ignored, place, "'rel' and 'abs' of a line steer nothing here: a step goes as far as the wave, known a delay ahead, stays straight; reltol steers that");
}

fn refuse(evaluator: *Evaluator, code: Code, place: Place, comptime format: []const u8, arguments: anytype) Error {
    return evaluator.notes.refuse(&evaluator.outline.files, code, place, format, arguments);
}

// ---- tests ----

const testing = std.testing;
const exec = @import("exec");
const Frame = @import("expression.zig").Frame;
const outlines = @import("outline.zig");
const walk = @import("walk.zig").walk;

/// Reads the line whose card ends in `card`.
fn readCard(arena: std.mem.Allocator, card: []const u8, notes: *Notes) !Line {
    var pool: exec.Pool = try .init(testing.allocator, testing.io, 1);
    defer pool.deinit(testing.allocator);
    const before = "t\n.param z=75\n";
    var outline: outlines.Outline = .{};
    try walk(&outline, arena, testing.io, &pool, notes, try outline.files.add(arena, &pool, "deck", try std.mem.concat(arena, u8, &.{ before, "t1 a 0 b 0 ", card, "\n" })));
    var frame: Frame = try .init(arena, &outline, 0, null, .unread);
    var evaluator: Evaluator = .{ .outline = &outline, .notes = notes, .arena = arena, .frame = &frame };
    return ideal(&evaluator, .{ .at = before.len, .file = 0 });
}

test "a line is its impedance and its delay, however the card says them" {
    // Oracle: ngspice 47 on each card, by when a step reaches the far end: 1 ns, 1 ns, 0.5 ns, 0.25 ns, 1 ns.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, Line, bool }{
        .{ "z0=50 td=1n", .{ .ohms = 50, .seconds = 1e-9 }, false },
        .{ "ZO={z} f=250meg", .{ .ohms = 75, .seconds = 1e-9 }, false },
        .{ "z0=50 f=1g nl=0.5", .{ .ohms = 50, .seconds = 0.5e-9 }, false },
        .{ "z0=50 f=1g", .{ .ohms = 50, .seconds = 0.25e-9 }, false },
        .{ "z0=50 td=1n f=1g nl=3", .{ .ohms = 50, .seconds = 1e-9 }, false },
        .{ "z0=50 td=1n ic=1,0.02,0.5,-0.01 rel=0.5", .{ .ohms = 50, .seconds = 1e-9, .volts_1 = 1, .amperes_1 = 0.02, .volts_2 = 0.5, .amperes_2 = -0.01 }, true },
        .{ "z0=50 td=1n v2=2 i1=1m abs=3", .{ .ohms = 50, .seconds = 1e-9, .volts_2 = 2, .amperes_1 = 1e-3 }, true },
        .{ "z0=50 td=1n ic=1", .{ .ohms = 50, .seconds = 1e-9, .volts_1 = 1 }, false },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var notes: Notes = .init(testing.allocator);
        defer notes.deinit();
        const line = try readCard(arena.allocator(), case[0], &notes);
        inline for (@typeInfo(Line).@"struct".field_names) |field| {
            const due = @field(case[1], field);
            const got = @field(line, field);
            try testing.expectApproxEqAbs(due, got, 1e-12 * @abs(due));
        }
        try testing.expectEqual(@as(usize, @intFromBool(case[2])), notes.rows.items.len);
    }
}

test "a line without a length, or with a word it does not know, is refused" {
    // Oracle: ngspice 47 stops on a line without 'z0', on 'm', 'len' and a value without its name; 'z0' alone it takes for 0.25 ns.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{ "z0=50", "td=1n", "z0=0 td=1n", "z0=-50 td=1n", "z0=50 td=0", "z0=50 f=0", "z0=50 td=1n m=2", "z0=50 td=1n len=2", "50 td=1n" }) |card| {
        errdefer std.debug.print("{s}\n", .{card});
        var notes: Notes = .init(testing.allocator);
        defer notes.deinit();
        try testing.expectError(error.Refused, readCard(arena.allocator(), card, &notes));
        try testing.expectEqual(1, notes.rows.items.len);
    }
}
