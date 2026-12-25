//! Lines without loss: a `T` card in, its impedance, its delay and where it starts out. The core's model `line` keeps what
//! travels on it (docs/DECISIONS.md T17, NL28; research/lines/README.md).
//! Cites: ngspice 47 `spicelib/parser/inp2t.c`, `devices/tra/{traparam,trasetup,tratemp}.c` (what a card may say, `nl / f`).
//!
//! Contents:
//! - `pub const Line = struct`: one line as the core takes it.
//! - `pub fn of(elaborator: *Elaborator, template: *const Template, parallel: f64) Error![]const Line`

const std = @import("std");
const names = @import("names.zig");
const Code = @import("notes.zig").Code;
const Elaborator = @import("elaborate.zig").Elaborator;
const Evaluator = @import("expression.zig").Evaluator;
const Notes = @import("notes.zig").Notes;
const Place = @import("cursor.zig").Place;
const Template = @import("template.zig").Template;
const Error = Notes.Error;

/// The fields of the core's model, by its names. `relative` and `absolute` are null where the card leaves them out.
pub const Line = struct {
    ohms: f64 = 0,
    seconds: f64 = 0,
    volts_1: f64 = 0,
    amperes_1: f64 = 0,
    volts_2: f64 = 0,
    amperes_2: f64 = 0,
    relative: ?f64 = null,
    absolute: ?f64 = null,
};

const Key = enum { z0, zo, td, f, nl, ic, v1, i1, v2, i2, rel, abs };

/// Per different text of a line what it says, `parallel` of them side by side. A refused one is of zero ohms.
pub fn of(elaborator: *Elaborator, template: *const Template, parallel: f64) Error![]const Line {
    const rows = template.of('t');
    const made = try elaborator.arena.alloc(Line, rows.first.len);
    for (made, rows.first) |*into, row| {
        into.* = read(&elaborator.evaluator, rows.place[row]) catch |err| switch (err) {
            error.Refused => .{},
            error.OutOfMemory => return err,
        };
        // Side by side they share the current, and stand at the same volts.
        into.ohms /= parallel;
        into.amperes_1 *= parallel;
        into.amperes_2 *= parallel;
    }
    return made;
}

// ---- private ----

/// `name a+ a- b+ b- z0=ohms td=seconds|f=hertz [nl=waves] [ic=v1,i1,v2,i2] [rel=] [abs=]`.
fn read(evaluator: *Evaluator, place: Place) Error!Line {
    const files = &evaluator.outline.files;
    var cursor = files.at(place);
    for (0..5) |_| _ = cursor.nodeName();
    var line: Line = .{};
    var hertz: ?f64 = null;
    var waves: f64 = 0.25;
    var delay: ?f64 = null;
    while (cursor.item()) |item| {
        if (item.key == 0) return refuse(evaluator, .form, item.place, "a value without its name: a T is 'z0=' and 'td=', or 'z0=', 'f=' and 'nl='", .{});
        const key = std.meta.stringToEnum(Key, names.spelled(&item.key)) orelse return refuse(evaluator, .unsupported, item.place, "'{s}' of a T is not read", .{files.wordAt(item.place)});
        const value = try evaluator.value(&cursor);
        if (!std.math.isFinite(value)) return refuse(evaluator, .value, item.place, "'{t}' of this line is {d}", .{ key, value });
        switch (key) {
            .z0, .zo => line.ohms = value,
            .td => delay = value,
            .f => hertz = value,
            .nl => waves = value,
            .v1 => line.volts_1 = value,
            .i1 => line.amperes_1 = value,
            .v2 => line.volts_2 = value,
            .i2 => line.amperes_2 = value,
            .rel => line.relative = value,
            .abs => line.absolute = value,
            .ic => {
                line.volts_1 = value;
                for ([_]*f64{ &line.amperes_1, &line.volts_2, &line.amperes_2 }) |next| {
                    if (!cursor.take(',')) break;
                    next.* = try evaluator.value(&cursor);
                }
            },
        }
    }
    if (!(line.ohms > 0)) return refuse(evaluator, .value, place, "a line needs its impedance, 'z0=', above zero", .{});
    // With `z0` alone ngspice takes a quarter of a wave at 1 GHz, 0.25 ns, without a word.
    line.seconds = delay orelse waves / (hertz orelse return refuse(evaluator, .value, place, "a line needs its delay, 'td=', or 'f=' and 'nl='", .{}));
    if (!(line.seconds > 0) or !std.math.isFinite(line.seconds)) return refuse(evaluator, .value, place, "a line's delay is above zero, and this one's {e} s", .{line.seconds});
    if ((line.relative orelse 0) < 0 or (line.absolute orelse 0) < 0) return refuse(evaluator, .value, place, "'rel' and 'abs' of a line are not below zero", .{});
    if (line.relative == null and line.absolute == null) try evaluator.notes.once(files, .ignored, place, "a line sends an edge on where a slope changes by 0.9 of itself; ngspice's 1 can step over an edge that comes out of rest. 'rel=1' has it so");
    return line;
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
    return read(&evaluator, .{ .at = before.len, .file = 0 });
}

test "a line is its impedance and its delay, however the card says them" {
    // Oracle: ngspice 47 on each card, by when a step reaches the far end: 1 ns, 1 ns, 0.5 ns, 0.25 ns, 1 ns.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_]struct { []const u8, Line, bool }{
        .{ "z0=50 td=1n", .{ .ohms = 50, .seconds = 1e-9 }, true },
        .{ "ZO={z} f=250meg", .{ .ohms = 75, .seconds = 1e-9 }, true },
        .{ "z0=50 f=1g nl=0.5", .{ .ohms = 50, .seconds = 0.5e-9 }, true },
        .{ "z0=50 f=1g", .{ .ohms = 50, .seconds = 0.25e-9 }, true },
        .{ "z0=50 td=1n f=1g nl=3", .{ .ohms = 50, .seconds = 1e-9 }, true },
        .{ "z0=50 td=1n ic=1,0.02,0.5,-0.01 rel=0.5", .{ .ohms = 50, .seconds = 1e-9, .volts_1 = 1, .amperes_1 = 0.02, .volts_2 = 0.5, .amperes_2 = -0.01, .relative = 0.5 }, false },
        .{ "z0=50 td=1n v2=2 i1=1m abs=3", .{ .ohms = 50, .seconds = 1e-9, .volts_2 = 2, .amperes_1 = 1e-3, .absolute = 3 }, false },
        .{ "z0=50 td=1n ic=1", .{ .ohms = 50, .seconds = 1e-9, .volts_1 = 1 }, true },
    }) |case| {
        errdefer std.debug.print("{s}\n", .{case[0]});
        var notes: Notes = .init(testing.allocator);
        defer notes.deinit();
        const line = try readCard(arena.allocator(), case[0], &notes);
        inline for (@typeInfo(Line).@"struct".field_names) |field| {
            const due = @field(case[1], field);
            const got = @field(line, field);
            if (@TypeOf(due) == f64) try testing.expectApproxEqAbs(due, got, 1e-12 * @abs(due)) else try testing.expectEqual(due, got);
        }
        try testing.expectEqual(@as(usize, @intFromBool(case[2])), notes.rows.items.len);
    }
}

test "a line without a length, or with a word it does not know, is refused" {
    // Oracle: ngspice 47 stops on a line without 'z0', on 'm', 'len' and a value without its name; 'z0' alone it takes for 0.25 ns.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{ "z0=50", "td=1n", "z0=0 td=1n", "z0=-50 td=1n", "z0=50 td=0", "z0=50 f=0", "z0=50 td=1n m=2", "z0=50 td=1n len=2", "50 td=1n", "z0=50 td=1n rel=-1" }) |card| {
        errdefer std.debug.print("{s}\n", .{card});
        var notes: Notes = .init(testing.allocator);
        defer notes.deinit();
        try testing.expectError(error.Refused, readCard(arena.allocator(), card, &notes));
        try testing.expectEqual(1, notes.rows.items.len);
    }
}
