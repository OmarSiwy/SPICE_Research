//! The ordering comparison's driver: Jacobian patterns (`patterns.py`) and
//! the reference orders (`reference_orders.py`) in; per pattern and order,
//! the counts of the factor it gives and the time it took, out, one TSV
//! line each. The counts come from the elimination tree of A + A^T and its
//! row subtrees (each column's count is the number of row subtrees that
//! pass through it), which share no code with the core's symbolic step, so
//! for a symmetric pattern the pairs here equal the symbolic step's pairs
//! (`symbolic` mode prints both side by side). Orders: `nested_dissection`
//! (this core's, timed), `metis` and `amd` (read from `<name>.<order>.order`).
//! `symbolic` mode also times the core's whole symbolic step under minimum
//! degree and under nested dissection.
//! Cites: Liu, "The role of elimination trees in sparse factorization",
//! SIAM J. Matrix Anal. Appl. 11(1), 1990 (the tree, its path compression
//! and row subtrees); round 4 `bigdesigns/lib.py` `exact_stats` (F as the
//! sum of squared off-diagonal column counts of L, depth as the tree's height).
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
const Counts = struct { pairs: u64, nonzeros: u64, depth: u32, widest_front: u32 };

/// One pattern: CSC of A (rows ascending in each column) and its graph A + A^T without the diagonal.
const Pattern = struct {
    column_starts: []u32,
    rows: []u32,
    adjacency_starts: []u32,
    adjacency: []u32,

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
    try out.print("design\tn\torder\tpairs\tnnz(L+U)\tdepth\twidest\tseconds\n", .{});
    try out.flush();
    for (arguments[3..]) |name| {
        const path = try std.fmt.allocPrint(arena, "{s}/{s}.pattern", .{ directory, name });
        const pattern = try readPattern(gpa, io, path);
        defer {
            gpa.free(pattern.column_starts);
            gpa.free(pattern.rows);
            gpa.free(pattern.adjacency_starts);
            gpa.free(pattern.adjacency);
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
            readOrder(io, order_path, order) catch |err| switch (err) {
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
                .widest_front = counts.widest_front,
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
    try out.print("{s}\t{d}\t{s}\t{d}\t{d}\t{d}\t{d}\t{d:.3}\n", .{ name, n, order, counts.pairs, counts.nonzeros, counts.depth, counts.widest_front, seconds });
    try out.flush();
}

/// Reads `n, nnz, starts[n + 1], rows[nnz]` (u32, little-endian) and builds A + A^T without the diagonal.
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

    const adjacency_starts = try gpa.alloc(u32, n + 1);
    errdefer gpa.free(adjacency_starts);
    @memset(adjacency_starts, 0);
    for (0..n) |column| for (rows[column_starts[column]..column_starts[column + 1]]) |row| if (row != column) {
        adjacency_starts[column + 1] += 1;
        adjacency_starts[row + 1] += 1;
    };
    for (1..n + 1) |at| adjacency_starts[at] += adjacency_starts[at - 1];
    const doubled = try gpa.alloc(u32, adjacency_starts[n]);
    defer gpa.free(doubled);
    const cursor = try gpa.alloc(u32, n);
    defer gpa.free(cursor);
    @memcpy(cursor, adjacency_starts[0..n]);
    for (0..n) |column| for (rows[column_starts[column]..column_starts[column + 1]]) |row| if (row != column) {
        doubled[cursor[column]] = row;
        cursor[column] += 1;
        doubled[cursor[row]] = @intCast(column);
        cursor[row] += 1;
    };
    // Each edge once: a symmetric A lists it twice.
    @memset(cursor, std.math.maxInt(u32));
    var written: u32 = 0;
    var start: u32 = 0;
    for (0..n) |vertex| {
        const end = adjacency_starts[vertex + 1];
        adjacency_starts[vertex] = written;
        for (doubled[start..end]) |other| {
            if (cursor[other] == vertex) continue;
            cursor[other] = @intCast(vertex);
            doubled[written] = other;
            written += 1;
        }
        start = end;
    }
    adjacency_starts[n] = written;
    const adjacency = try gpa.dupe(u32, doubled[0..written]);
    return .{ .column_starts = column_starts, .rows = rows, .adjacency_starts = adjacency_starts, .adjacency = adjacency };
}

/// Reads an order of `order.len` u32 words and checks it is a permutation.
fn readOrder(io: std.Io, path: []const u8, order: []u32) !void {
    var file = try std.Io.Dir.cwd().openFile(io, path, .{});
    defer file.close(io);
    var buffer: [1 << 16]u8 = undefined;
    var reader = file.reader(io, &buffer);
    for (order) |*vertex| vertex.* = try reader.interface.takeInt(u32, .little);
}

/// The counts of the Cholesky factor of the graph eliminated in `order`
/// (`order[k]` at step k): the elimination tree by path compression, then
/// each row's subtree walked up from its earlier neighbours to the first
/// column already marked for the row, counting one entry per column passed.
fn countsOf(gpa: Allocator, pattern: Pattern, order: []const u32) !Counts {
    const n = pattern.n();
    assert(order.len == n);
    const words = try gpa.alloc(u32, 5 * @as(usize, n));
    defer gpa.free(words);
    const step_of = words[0..n];
    const parent = words[n .. 2 * n];
    const ancestor = words[2 * n .. 3 * n];
    const mark = words[3 * n .. 4 * n];
    const below = words[4 * n .. 5 * n];
    const none = std.math.maxInt(u32);
    @memset(step_of, none);
    for (order, 0..) |vertex, step| {
        if (step_of[vertex] != none) return error.NotAPermutation;
        step_of[vertex] = @intCast(step);
    }
    @memset(parent, none);
    @memset(ancestor, none);
    for (0..n) |step| {
        const vertex = order[step];
        for (pattern.adjacency[pattern.adjacency_starts[vertex]..pattern.adjacency_starts[vertex + 1]]) |other| {
            var at = step_of[other];
            if (at >= step) continue;
            while (ancestor[at] != none and ancestor[at] != step) {
                const next = ancestor[at];
                ancestor[at] = @intCast(step);
                at = next;
            }
            if (ancestor[at] == none) {
                ancestor[at] = @intCast(step);
                parent[at] = @intCast(step);
            }
        }
    }
    @memset(mark, none);
    @memset(below, 0);
    for (0..n) |step| {
        const vertex = order[step];
        mark[step] = @intCast(step);
        for (pattern.adjacency[pattern.adjacency_starts[vertex]..pattern.adjacency_starts[vertex + 1]]) |other| {
            var at = step_of[other];
            if (at >= step) continue;
            while (mark[at] != step) : (at = parent[at]) {
                mark[at] = @intCast(step);
                below[at] += 1;
            }
        }
    }
    var counts: Counts = .{ .pairs = 0, .nonzeros = n, .depth = 0, .widest_front = 1 };
    // Heights: a child's step is below its parent's, so one pass in step order.
    const height = mark;
    @memset(height, 1);
    for (0..n) |step| {
        const count: u64 = below[step];
        counts.pairs += count * count;
        counts.nonzeros += 2 * count;
        counts.widest_front = @max(counts.widest_front, below[step] + 1);
        counts.depth = @max(counts.depth, height[step]);
        if (parent[step] != none) height[parent[step]] = @max(height[parent[step]], height[step] + 1);
    }
    return counts;
}
