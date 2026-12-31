"""count.py <worktree>: patches a tree of c08d824b, to be built and thrown away: at a transient's start a simulated cache of 512 KB and of 4 MB a worker over all that an assembly reads, for five orders
of the blocks' cells; at its end how many sleepers one number would settle. What it prints is in logs/count.txt."""
import sys
root=sys.argv[1]
def sub(path,pairs):
    p=root+'/'+path; t=open(p).read()
    for a,b in pairs:
        assert t.count(a)==1,(path,a[:80],t.count(a)); t=t.replace(a,b)
    open(p,'w').write(t)
sub('src/analysis/tran.zig',[("    try batch.lines.start(batch.arena.allocator(), batch.x, batch.given);\n","    try batch.lines.start(batch.arena.allocator(), batch.x, batch.given);\n    try countReads(gpa, context, &batch);\n"),
("// ---- private ----\n\n/// Runs a batch of one","""// ---- private ----

const Sim = struct {
    tags: []u64, stamps: []u64, sets: usize, ways: usize, now: u64 = 0, fills: [6]u64 = @splat(0), asked: [6]u64 = @splat(0),
    fn init(gpa: Allocator, bytes: usize, ways: usize) !Sim {
        const sets = bytes / 64 / ways;
        const s: Sim = .{ .tags = try gpa.alloc(u64, sets * ways), .stamps = try gpa.alloc(u64, sets * ways), .sets = sets, .ways = ways };
        @memset(s.tags, std.math.maxInt(u64)); @memset(s.stamps, 0);
        return s;
    }
    fn touch(s: *Sim, plane: u64, byte: u64) void {
        const line = plane << 40 | byte / 64;
        s.asked[plane] += 1;
        s.now += 1;
        const set = ((line *% 0x9E3779B97F4A7C15) >> 20) % s.sets;
        const tags = s.tags[set * s.ways ..][0..s.ways];
        const stamps = s.stamps[set * s.ways ..][0..s.ways];
        var worst: usize = 0;
        for (tags, stamps, 0..) |tag, stamp, w| { if (tag == line) { stamps[w] = s.now; return; } if (stamp < stamps[worst]) worst = w; }
        tags[worst] = line; stamps[worst] = s.now; s.fills[plane] += 1;
    }
};
fn countReads(gpa: Allocator, context: anytype, batch: anytype) !void {
    const sys = context.system;
    const tables = if (sys.replayed) |*r| r else return;
    const layout = context.layout;
    const order = tables.main();
    const zero = layout.cell_count;
    var real: [2]u64 = .{ 0, 0 }; var padded: [2]u64 = .{ 0, 0 };
    for ([_]usize{ 512 << 10, 4 << 20 }) |size| for (0..5) |mapping| {
        const workers = 8;
        var total: [6]u64 = @splat(0);
        for (0..workers) |w| {
            var sim = try Sim.init(gpa, size, 16);
            defer { gpa.free(sim.tags); gpa.free(sim.stamps); }
            const from = order.refs.len * w / workers; const to = order.refs.len * (w + 1) / workers;
            for (order.refs[from..to]) |ref| {
                const t = if (ref.rows) &tables.rows else &tables.matrix;
                const own: usize = @intFromBool(ref.rows);
                const c = t.chunks[ref.chunk];
                if (!ref.rows) for (t.bare[c.bare[0]..c.bare[1]]) |b| for (0..b.count) |k| { sim.touch(2, 8 * @as(u64, b.from + k)); sim.touch(3, 8 * @as(u64, b.to + k)); };
                for (t.runs[c.runs[0]..c.runs[1]]) |run_| {
                    if (run_.rows == std.math.maxInt(u32)) continue;
                    var word: usize = run_.word;
                    var d: usize = run_.first;
                    while (d < run_.first + run_.count) : (d += 8) {
                        const rows = t.rows[run_.rows..][0..run_.rowCount()];
                        for (rows, 0..) |r, k| {
                            const product = k < 2 * run_.counts[0];
                            const plane: u64 = if (!product) 1 else if (k % 2 == 0) 2 else 4;
                            for (0..r.words()) |j| sim.touch(0, 4 * @as(u64, word + j) + (@as(u64, own) << 36));
                            for (0..8) |m| {
                                const term: @import("device").staging.Term = @bitCast(t.words[if (r == .straight) word else word + m]);
                                const cell: u64 = if (r == .straight) @as(u64, term.cell) + m else t.words[word + m];
                                if (plane != 1) { sim.touch(plane, 8 * cell + if (plane == 4) @as(u64, 0) else 0); continue; }
                                if (mapping == 0 and w < 8 and size == 512 << 10) { if (cell == zero) padded[own] += 1 else real[own] += 1; }
                                if (cell == zero) continue;
                                sim.touch(1, mapped(layout, cell, mapping));
                            }
                            word += r.words();
                        }
                        for (0..8) |m| {
                            sim.touch(5, 4 * @as(u64, d + m) + (@as(u64, own) << 36)); sim.touch(5, 4 * @as(u64, d + m) + (@as(u64, 2 + own) << 36));
                            if (!ref.rows) { sim.touch(2, 8 * @as(u64, t.from[d + m])); sim.touch(3, 8 * @as(u64, t.to[d + m])); } else for (0..5) |p| sim.touch(4, 8 * @as(u64, t.to[d + m]) + ((@as(u64, p) + 1) << 36));
                        }
                    }
                }
            }
            for (&total, sim.fills) |*a, b| a.* += b;
        }
        std.debug.print("READS cache {d} KB mapping {d}: MB words {d:.1} cells {d:.1} base {d:.1} out {d:.1} vectors {d:.1} to/from {d:.1}\\n", .{ size >> 10, mapping, mb(total[0]), mb(total[1]), mb(total[2]), mb(total[3]), mb(total[4]), mb(total[5]) });
    };
    std.debug.print("TERMS matrix {d} padded {d}; rows {d} padded {d}\\n", .{ real[0], padded[0], real[1], padded[1] });
    _ = batch;
}
fn mb(lines: u64) f64 { return @as(f64, @floatFromInt(lines * 64)) / 1e6; }
/// A cell's byte in one of the layouts asked about.
fn mapped(layout: assembly.Layout, cell: u64, mapping: usize) u64 {
    if (cell <= layout.cell_count or mapping == 0) return 8 * cell;
    for (layout.blocked) |*b| {
        const end = @as(u64, b.first_entry) + @as(u64, b.column_count) * b.instance_count;
        if (cell >= end) continue;
        const which = (cell - b.first_entry) / b.instance_count;
        const instance = (cell - b.first_entry) % b.instance_count;
        var place: u64 = which; // columns of the matrix together: k * 4 + r, then rows, then lines
        for (b.column, 0..) |columns, r| for (columns, 0..) |column, k| { if (column == which) place = 4 * k + r; };
        for (b.row_column, 0..) |column, r| { if (column == which) place = 16 + r; }
        const base = 8 * @as(u64, b.first_entry);
        return switch (mapping) {
            1 => (if (place < 16) 8 * (16 * instance + place) else (1 << 34) + 8 * (4 * instance + place - 16)) + base + 64 - base % 64, // a record of 16, the rows apart
            2 => (8 * (24 * instance + place)) + base + 64 - base % 64, // block, rows, lines together
            3 => 8 * (b.column_count * 8 * (instance / 8) + which * 8 + instance % 8) + base + 64 - base % 64, // eight side by side
            else => (if (place < 16) 4 * (16 * instance + place) else (1 << 34) + 8 * (4 * instance + place - 16)) + base + 64 - base % 64, // a record of 16 singles
        };
    }
    unreachable;
}

/// Runs a batch of one"""),
("    const published = probe.begin(site.io, site.ledger);\n    for (lanes.rows, 0..) |row, lane| {\n        for (outcome","    if (batch.stage.kept != null) std.debug.print(\"TESTS sleepers {d} settled by one number {d} still within vntol {d} awake {d}; lines of eight with one awake {d} of {d}\\n\", .{ assembly.counted[0], assembly.counted[1], assembly.counted[2], assembly.counted[3], assembly.counted[4], assembly.counted[5] });\n    const published = probe.begin(site.io, site.ledger);\n    for (lanes.rows, 0..) |row, lane| {\n        for (outcome"),
])
sub('src/device/assembly/root.zig',[("/// Whether replay on a budget takes a batch.\n","pub var counted: [6]u64 = @splat(0);\n/// Whether replay on a budget takes a batch.\n")])
sub('src/device/assembly/replay.zig',[("        const lanes = pass.stage.lane_count;\n        const found = ","        countTests(&task, at.from, at.end, awake);\n        const lanes = pass.stage.lane_count;\n        const found = "),
("/// One batch of a pass.\nconst Task","""fn countTests(task: *const Task, from: usize, end: usize, awake: *const Awake) void {
    const counted = &@import("root.zig").counted;
    var got: [6]u64 = @splat(0);
    const iterate = [4][]const f64{ task.unknown(task.stage.unknowns, task.shape.unknown[0]), task.unknown(task.stage.unknowns, task.shape.unknown[1]), task.unknown(task.stage.unknowns, task.shape.unknown[2]), task.unknown(task.stage.unknowns, task.shape.unknown[3]) };
    var some = false;
    for (from..end) |e| {
        const at = e - from;
        const is_awake = awake[at / 64] >> @intCast(at % 64) & 1 != 0;
        some = some or is_awake;
        if (at % 8 == 7 or e + 1 == end) { got[5] += 1; if (some) got[4] += 1; some = false; }
        if (is_awake) { got[3] += 1; continue; }
        got[0] += 1;
        var most: f64 = 0; var weights: f64 = 0; var travelled: f64 = 0;
        inline for (0..3) |k| {
            most = @max(most, @abs(iterate[k][e] - iterate[3][e] - task.own(.of("at", k))[e]));
            weights += task.own(.of("weight", k))[e];
            travelled = @max(travelled, task.own(.of("travelled", k))[e]);
        }
        const reach = @max(task.rule.volt, @min(task.rule.cap - travelled, 1 / @sqrt(weights))) * (1 - 1e-6);
        if (most <= reach) got[1] += 1;
        if (most <= task.rule.volt) got[2] += 1;
    }
    for (counted, got) |*c, g| _ = @atomicRmw(u64, c, .Add, g, .monotonic);
}

/// One batch of a pass.
const Task"""),
])
