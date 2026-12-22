//! The ordering comparison's driver: Jacobian patterns (`patterns.py`) and
//! the reference orders (`reference_orders.py`) in; per pattern and order,
//! the counts of the factor it gives and the time it took, out, one TSV
//! line each. The counts are the core's cheap ones
//! (`nested_dissection.countsOf`: the elimination tree of A + A^T and its
//! row subtrees), which share no code with the symbolic step's walk, so
//! `symbolic` mode prints both side by side for the same order: on a
//! symmetric pattern they agree, which checks the cheap count. Orders:
//! `nested_dissection` (this core's, timed), `metis` and `amd` (read from
//! `<name>.<order>.order`). `symbolic` mode also times the core's whole
//! symbolic step under minimum degree and under nested dissection.
//! Cites: round 4 `bigdesigns/lib.py` `exact_stats` (F as the sum of
//! squared off-diagonal column counts of L, depth as the tree's height).
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`: `ordering-driver <counts|symbolic> <pattern dir> <name>...`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const solver = @import("solver");
const sparse_lu = solver.linear.sparse_lu;

/// What one order gives a symmetric factor.
const Counts = sparse_lu.nested_dissection.Counts;

/// One pattern: CSC of A, rows ascending in each column.
const Pattern = struct {
    column_starts: []u32,
    rows: []u32,

    fn n(pattern: Pattern) u32 {
        return @intCast(pattern.column_starts.len - 1);
    }
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len < 4) return error.Usage;
    const symbolic_mode = std.mem.eql(u8, arguments[1], "symbolic");
    if (!symbolic_mode and !std.mem.eql(u8, arguments[1], "counts")) return error.Usage;
    const directory = arguments[2];

    var buffer: [1 << 12]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &buffer);
    const out = &stdout.interface;
    try out.print("design\tn\torder\tpairs\tnnz(L+U)\tdepth\tseconds\n", .{});
    try out.flush();
    for (arguments[3..]) |name| {
        const path = try std.fmt.allocPrint(arena, "{s}/{s}.pattern", .{ directory, name });
        const pattern = try readPattern(gpa, io, path);
        defer {
            gpa.free(pattern.column_starts);
            gpa.free(pattern.rows);
        }
        const n = pattern.n();
        const order = try gpa.alloc(u32, n);
        defer gpa.free(order);

        // This core's nested dissection, the ordering alone.
        const started: std.Io.Timestamp = .now(io, .awake);
        try sparse_lu.nested_dissection.order(gpa, pattern.column_starts, pattern.rows, order);
        const seconds = secondsSince(io, started);
        try line(out, name, n, "nested_dissection", try countsOf(gpa, pattern, order), seconds);

        for ([_][]const u8{ "metis", "amd" }) |reference| {
            const order_path = try std.fmt.allocPrint(arena, "{s}/{s}.{s}.order", .{ directory, name, reference });
            readOrder(gpa, io, order_path, order) catch |err| switch (err) {
                error.FileNotFound => continue,
                else => return err,
            };
            try line(out, name, n, reference, try countsOf(gpa, pattern, order), 0);
        }

        if (symbolic_mode) for ([_]sparse_lu.Ordering{ .minimum_degree, .nested_dissection }) |ordering| {
            const view: core.pattern.Pattern = .{ .column_starts = pattern.column_starts, .row_of = @ptrCast(pattern.rows) };
            const begun: std.Io.Timestamp = .now(io, .awake);
            var symbolic: sparse_lu.Symbolic = try .init(gpa, view, ordering);
            defer symbolic.deinit(gpa);
            const taken = secondsSince(io, begun);
            const counts = symbolic.counts;
            try line(out, name, n, if (ordering == .minimum_degree) "symbolic:minimum_degree" else "symbolic:nested_dissection", .{
                .pairs = counts.pairs,
                .nonzeros = counts.nonzeros,
                .depth = counts.depth,
            }, taken);
            // The same order through the tree counts: equal on a symmetric pattern.
            try line(out, name, n, if (ordering == .minimum_degree) "tree:minimum_degree" else "tree:nested_dissection", try countsOf(gpa, pattern, symbolic.column_of_step), 0);
        };
    }
}

// ---- private ----

fn secondsSince(io: std.Io, from: std.Io.Timestamp) f64 {
    const nanoseconds = from.durationTo(.now(io, .awake)).nanoseconds;
    assert(nanoseconds >= 0);
    return @as(f64, @floatFromInt(nanoseconds)) * 1e-9;
}

fn line(out: *std.Io.Writer, name: []const u8, n: u32, order: []const u8, counts: Counts, seconds: f64) !void {
    try out.print("{s}\t{d}\t{s}\t{d}\t{d}\t{d}\t{d:.3}\n", .{ name, n, order, counts.pairs, counts.nonzeros, counts.depth, seconds });
    try out.flush();
}

/// Reads `n, nnz, starts[n + 1], rows[nnz]` (u32, little-endian).
fn readPattern(gpa: Allocator, io: std.Io, path: []const u8) !Pattern {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(1 << 30));
    defer gpa.free(bytes);
    if (bytes.len < 8 or bytes.len % 4 != 0) return error.BadPattern;
    const n = std.mem.readInt(u32, bytes[0..4], .little);
    const nnz = std.mem.readInt(u32, bytes[4..8], .little);
    if (bytes.len != 4 * (2 + @as(usize, n) + 1 + nnz)) return error.BadPattern;
    const column_starts = try gpa.alloc(u32, n + 1);
    errdefer gpa.free(column_starts);
    const rows = try gpa.alloc(u32, nnz);
    errdefer gpa.free(rows);
    for (column_starts, 0..) |*start, at| start.* = std.mem.readInt(u32, bytes[8 + 4 * at ..][0..4], .little);
    for (rows, 0..) |*row, at| row.* = std.mem.readInt(u32, bytes[8 + 4 * (n + 1 + at) ..][0..4], .little);
    if (column_starts[n] != nnz) return error.BadPattern;
    for (rows) |row| if (row >= n) return error.BadPattern;

    return .{ .column_starts = column_starts, .rows = rows };
}

/// Reads an order of `order.len` u32 words and checks it is a permutation:
/// the files are another program's output, and the counts assert one.
fn readOrder(gpa: Allocator, io: std.Io, path: []const u8, order: []u32) !void {
    var file = try std.Io.Dir.cwd().openFile(io, path, .{});
    defer file.close(io);
    var buffer: [1 << 16]u8 = undefined;
    var reader = file.reader(io, &buffer);
    const seen = try gpa.alloc(bool, order.len);
    defer gpa.free(seen);
    @memset(seen, false);
    for (order) |*vertex| {
        vertex.* = try reader.interface.takeInt(u32, .little);
        if (vertex.* >= order.len or seen[vertex.*]) return error.NotAPermutation;
        seen[vertex.*] = true;
    }
}

/// The core's cheap counts of eliminating `pattern` in `order`.
fn countsOf(gpa: Allocator, pattern: Pattern, order: []const u32) !Counts {
    return sparse_lu.nested_dissection.countsOf(gpa, pattern.column_starts, pattern.rows, order);
}
