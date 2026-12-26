//! The pivot sequence of a chain of inverters, by size and ordering: ms, and a hash of the order (setup.sh ordering).
//! Whole: vdd 0, in 1, o_k 2 + k, the two sources' branches last, the matrix as it was before AS1. `rail`: vdd behind a
//! resistor, so that no ideal source holds it and AS1 leaves it in: one unknown that every stage touches. `reduced`: neither.
const std = @import("std");
const core = @import("core");
const symbolic = @import("symbolic");
const U = core.UnknownId;
pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const io = init.io;
    const reduced = args.len > 1 and std.mem.eql(u8, args[1], "reduced");
    const behind = args.len > 1 and std.mem.eql(u8, args[1], "rail");
    for ([_]u32{ 500, 5000, 50000 }) |stages| {
        var r: std.ArrayList(U) = .empty;
        var c: std.ArrayList(U) = .empty;
        const n = if (reduced) stages else if (behind) stages + 1 else stages + 4;
        const vdd: U = if (reduced) .none else .from(0);
        for (0..stages) |k| {
            const base: usize = if (reduced) 0 else if (behind) 1 else 2;
            const out: U = .from(base + k);
            const in: U = if (k == 0) (if (reduced or behind) .none else .from(1)) else .from(base + k - 1);
            for ([_]U{ out, in, vdd }) |a| for ([_]U{ out, in, vdd }) |b| {
                try r.append(gpa, a);
                try c.append(gpa, b);
            };
        }
        if (!reduced and !behind) for ([_][2]u32{ .{ 0, stages + 2 }, .{ 1, stages + 3 } }) |e| {
            try r.append(gpa, .from(e[0]));
            try c.append(gpa, .from(e[1]));
            try r.append(gpa, .from(e[1]));
            try c.append(gpa, .from(e[0]));
        };
        const t0: std.Io.Timestamp = .now(io, .awake);
        var a = try core.pattern.build(gpa, n, r.items, c.items);
        const t1: std.Io.Timestamp = .now(io, .awake);
        const cs = try gpa.alloc(u32, n);
        defer gpa.free(cs);
        const sr = try gpa.alloc(u32, n);
        defer gpa.free(sr);
        std.debug.print("{d} stages: pattern {d:.2} ms", .{ stages, ms(t0, t1) });
        for ([_]symbolic.Ordering{ .minimum_degree, .independent_sets, .nested_dissection }) |ordering| {
            const from: std.Io.Timestamp = .now(io, .awake);
            try symbolic.sequence(gpa, a.pattern, ordering, cs, sr);
            const to: std.Io.Timestamp = .now(io, .awake);
            std.debug.print(", {s} {d:.2} ({x})", .{ @tagName(ordering), ms(from, to), std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(cs)) });
        }
        std.debug.print("\n", .{});
        a.deinit(gpa);
    }
}

fn ms(from: std.Io.Timestamp, to: std.Io.Timestamp) f64 {
    return @as(f64, @floatFromInt(from.durationTo(to).nanoseconds)) / 1e6;
}
