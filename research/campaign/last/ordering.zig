const std = @import("std");
const core = @import("core");
const symbolic = @import("symbolic");
const U = core.handles.UnknownId;
/// Chain of `stages` inverters: vdd 0, in 1, o_k 2+k, branches of the two sources last.
pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const io = init.io;
    const reduced = args.len > 1;
    for ([_]u32{ 5000, 10000, 20000, 40000, 50000 }) |stages| {
        var r: std.ArrayList(U) = .empty;
        var c: std.ArrayList(U) = .empty;
        const n = if (reduced) stages else stages + 4;
        const vdd: U = if (reduced) .none else .from(0);
        for (0..stages) |k| {
            const base: usize = if (reduced) 0 else 2;
            const out: U = .from(base + k);
            const in: U = if (k == 0) (if (reduced) .none else .from(1)) else .from(base + k - 1);
            for ([_]U{ out, in, vdd }) |a| for ([_]U{ out, in, vdd }) |b| {
                try r.append(gpa, a);
                try c.append(gpa, b);
            };
        }
        if (!reduced) for ([_][2]u32{ .{ 0, stages + 2 }, .{ 1, stages + 3 } }) |e| {
            try r.append(gpa, .from(e[0])); try c.append(gpa, .from(e[1]));
            try r.append(gpa, .from(e[1])); try c.append(gpa, .from(e[0]));
        };
        const t0: std.Io.Timestamp = .now(io, .awake);
        var a = try core.pattern.build(gpa, n, r.items, c.items);
        const t1: std.Io.Timestamp = .now(io, .awake);
        const cs = try gpa.alloc(u32, n);
        const sr = try gpa.alloc(u32, n);
        try symbolic.sequence(gpa, a.pattern, .minimum_degree, cs, sr);
        const t2: std.Io.Timestamp = .now(io, .awake);
        std.debug.print("{d} stages: pattern {d:.2} ms, sequence {d:.2} ms\n", .{ stages, @as(f64, @floatFromInt(t0.durationTo(t1).nanoseconds)) / 1e6, @as(f64, @floatFromInt(t1.durationTo(t2).nanoseconds)) / 1e6 });
        a.deinit(gpa);
    }
}
