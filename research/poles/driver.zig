//! The poles of a pencil from a file, without a circuit around it: files of
//! "PENCIL n", then "row column a b" an entry, then "END" (`pencils.py`) in;
//! how many roots are found and counted, between which sizes the two differ
//! (0 to 0 where every root is there) and the time, out.
//!
//! Usage: `poles-driver <file>... [which=<n>] [threads=<n>] [nearest=<n>] [repeats=<n>] [roots=true]`
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const core = @import("core");
const exec = @import("exec");
const pencil = @import("solver").linear.pencil;
const Allocator = std.mem.Allocator;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    var numbers: struct { which: u32 = 0, threads: u32 = 1, nearest: u32 = std.math.maxInt(u32), repeats: u32 = 1 } = .{};
    var roots = false;
    for (arguments[1..]) |argument| {
        inline for (comptime std.meta.fieldNames(@TypeOf(numbers))) |name| {
            if (std.mem.startsWith(u8, argument, name ++ "=")) @field(numbers, name) = try std.fmt.parseInt(u32, argument[name.len + 1 ..], 10);
        }
        if (std.mem.eql(u8, argument, "roots=true")) roots = true;
    }
    var pool: exec.Pool = try .init(init.gpa, init.io, numbers.threads);
    defer pool.deinit(init.gpa);
    for (arguments[1..]) |argument| {
        if (std.mem.findScalar(u8, argument, '=') != null) continue;
        const text = try std.Io.Dir.cwd().readFileAlloc(init.io, argument, arena, .unlimited);
        const given = try read(arena, text, numbers.which);
        var least: f64 = std.math.inf(f64);
        for (0..numbers.repeats) |turn| {
            const start = std.Io.Clock.awake.now(init.io);
            var one: [1]pencil.Error!pencil.Found = undefined;
            try pencil.nearest(init.gpa, &.{given}, .{ .wanted = numbers.nearest, .pivoting = .of(.{}) }, &pool, exec.width_suggested, &one);
            const found = try one[0];
            defer init.gpa.free(found.roots);
            least = @min(least, @as(f64, @floatFromInt(start.durationTo(std.Io.Clock.awake.now(init.io)).nanoseconds)) * 1e-6);
            if (turn + 1 < numbers.repeats) continue;
            var doubtful: usize = 0;
            for (found.roots) |root| {
                doubtful += @intFromBool(root.doubtful);
                if (roots) std.debug.print("{e} {e} {d}\n", .{ root.s.re, root.s.im, @intFromBool(root.doubtful) });
            }
            const apart = found.apart orelse .{ 0, 0 };
            std.debug.print("{s} {d} unknowns: {d} roots of {?d}, apart {e:.0} to {e:.0}, {d} in doubt, {d:.2} ms\n", .{ std.fs.path.basename(argument), given.column_starts.len - 1, found.roots.len, found.counted, apart[0], apart[1], doubtful, least });
        }
    }
}

// ---- private ----

/// Pencil `which` of the file, by column.
fn read(arena: Allocator, text: []const u8, which: u32) !pencil.Pencil {
    var parts = std.mem.splitSequence(u8, text, "PENCIL ");
    for (0..which + 1) |_| _ = parts.next();
    var lines = std.mem.splitScalar(u8, parts.next() orelse return error.NoSuchPencil, '\n');
    const n = try std.fmt.parseInt(u32, lines.next().?, 10);
    const Entry = struct { row: u32, column: u32, a: f64, b: f64 };
    var entries: std.ArrayList(Entry) = .empty;
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, "END")) break;
        var words = std.mem.tokenizeScalar(u8, line, ' ');
        const row = try std.fmt.parseInt(u32, words.next().?, 10);
        const column = try std.fmt.parseInt(u32, words.next().?, 10);
        const a = try std.fmt.parseFloat(f64, words.next().?);
        try entries.append(arena, .{ .row = row, .column = column, .a = a, .b = try std.fmt.parseFloat(f64, words.next().?) });
    }
    std.mem.sort(Entry, entries.items, {}, struct {
        fn before(_: void, x: Entry, y: Entry) bool {
            return if (x.column != y.column) x.column < y.column else x.row < y.row;
        }
    }.before);
    const starts = try arena.alloc(u32, n + 1);
    const rows = try arena.alloc(u32, entries.items.len);
    const values = try arena.alloc(f64, 2 * entries.items.len);
    @memset(starts, 0);
    for (entries.items, rows, 0..) |entry, *row, k| {
        starts[entry.column + 1] += 1;
        row.* = entry.row;
        values[k] = entry.a;
        values[entries.items.len + k] = entry.b;
    }
    for (1..n + 1) |column| starts[column] += starts[column - 1];
    return .{ .column_starts = starts, .rows = rows, .a = values[0..entries.items.len], .b = values[entries.items.len..] };
}
