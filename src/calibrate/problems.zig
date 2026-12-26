//! The problems a calibration times: generated, never read from a file, so
//! every machine is timed on the same bytes. Sparse matrices of three shapes
//! (a square grid's five-point stencil, thick under nested dissection; a
//! path, where every pivot step waits on the one before; and a clique, one
//! wide front) with their slot
//! values, and circuits holding one batch of one device model.
//! Cites: build brief 4.9 (LU rows per F/n class; per-model rows at
//! several instance counts); round 4 `gpu/REPORT.md` (grid Laplacians as
//! the LU rows of ESpice's calibration).
//!
//! Contents:
//! - `pub fn grid(gpa: Allocator, side: u32) Allocator.Error!core.pattern.Assembly`
//! - `pub fn path(gpa: Allocator, n: u32) Allocator.Error!core.pattern.Assembly`
//! - `pub fn clique(gpa: Allocator, n: u32) Allocator.Error!core.pattern.Assembly`
//! - `pub fn values(gpa: Allocator, pattern: core.pattern.Pattern, lane_count: u32, seed: u64) Allocator.Error![]f64`
//! - `pub fn models(gpa: Allocator, kind: device.Kind, count: u32) (Allocator.Error || device.CardError)!core.circuit.Circuit`
//! - `pub fn unknownPlane(gpa: Allocator, entries: u32, seed: u64) Allocator.Error![]f64`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const UnknownId = core.UnknownId;

/// Nodes of a model circuit at most: enough that a batch's columns are not cache-resident by accident of sharing.
const node_count_max = 4096;
/// Bytes of one node name: `n` and up to four digits.
const name_bytes_max = 8;

/// The five-point stencil of a `side` by `side` grid: one unknown per
/// point, coupled to its four neighbours. Caller owns the result.
/// Asserts that the grid has at least one point.
pub fn grid(gpa: Allocator, side: u32) Allocator.Error!core.pattern.Assembly {
    assert(side >= 1);
    const n = side * side;
    var rows: std.ArrayList(UnknownId) = .empty;
    defer rows.deinit(gpa);
    var columns: std.ArrayList(UnknownId) = .empty;
    defer columns.deinit(gpa);
    try rows.ensureTotalCapacity(gpa, 5 * @as(usize, n));
    try columns.ensureTotalCapacity(gpa, 5 * @as(usize, n));
    for (0..side) |y| for (0..side) |x| {
        const at: u32 = @intCast(y * side + x);
        rows.appendAssumeCapacity(.from(at));
        columns.appendAssumeCapacity(.from(at));
        if (x + 1 < side) couple(&rows, &columns, at, at + 1);
        if (y + 1 < side) couple(&rows, &columns, at, at + side);
    };
    assert(rows.items.len == columns.items.len);
    return core.pattern.build(gpa, n, rows.items, columns.items);
}

/// The path of `n` unknowns, each coupled to the next: a tridiagonal
/// matrix. Caller owns the result.
/// Asserts that the path has at least two unknowns.
pub fn path(gpa: Allocator, n: u32) Allocator.Error!core.pattern.Assembly {
    assert(n >= 2);
    var rows: std.ArrayList(UnknownId) = .empty;
    defer rows.deinit(gpa);
    var columns: std.ArrayList(UnknownId) = .empty;
    defer columns.deinit(gpa);
    try rows.ensureTotalCapacity(gpa, 3 * @as(usize, n));
    try columns.ensureTotalCapacity(gpa, 3 * @as(usize, n));
    for (0..n) |at| {
        rows.appendAssumeCapacity(.from(@intCast(at)));
        columns.appendAssumeCapacity(.from(@intCast(at)));
        if (at + 1 < n) couple(&rows, &columns, @intCast(at), @intCast(at + 1));
    }
    assert(rows.items.len == 3 * @as(usize, n) - 2);
    return core.pattern.build(gpa, n, rows.items, columns.items);
}

/// `n` unknowns, each coupled to every other: one front. Caller owns the result.
/// Asserts that there are at least two unknowns.
pub fn clique(gpa: Allocator, n: u32) Allocator.Error!core.pattern.Assembly {
    assert(n >= 2);
    const count = @as(usize, n) * n;
    const rows = try gpa.alloc(UnknownId, count);
    defer gpa.free(rows);
    const columns = try gpa.alloc(UnknownId, count);
    defer gpa.free(columns);
    for (rows, columns, 0..) |*row, *column, at| {
        row.* = .from(@intCast(at % n));
        column.* = .from(@intCast(at / n));
    }
    return core.pattern.build(gpa, n, rows, columns);
}

/// Slot values of `pattern` for `lane_count` lanes, lanes adjacent: a draw
/// in [-1, 0) off the diagonal, and on it a draw in [0, 1) over the entries
/// beside it, or over 4 where they are fewer, so every lane is diagonally
/// dominant and every frozen pivot passes. Caller owns the result.
/// Asserts that there is a lane.
pub fn values(gpa: Allocator, pattern: core.pattern.Pattern, lane_count: u32, seed: u64) Allocator.Error![]f64 {
    assert(lane_count >= 1);
    const plane = try gpa.alloc(f64, @as(usize, pattern.slotCount()) * lane_count);
    var prng: std.Random.DefaultPrng = .init(seed);
    const random = prng.random();
    for (0..pattern.unknownCount()) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
        const diagonal = pattern.row_of[slot].index() == column;
        const beside: f64 = @floatFromInt(@max(4, pattern.column_starts[column + 1] - pattern.column_starts[column] - 1));
        for (plane[slot * lane_count ..][0..lane_count]) |*value| value.* = if (diagonal) beside + random.float(f64) else -random.float(f64);
    };
    assert(plane.len == @as(usize, pattern.slotCount()) * lane_count);
    return plane;
}

/// A circuit holding one batch of `count` instances of model `kind` and
/// nothing else, on the model's default card (VerA's defaults for a
/// production model, evaluated by VerA's code whatever kernel would admit
/// them; a kernel's own card for a kernel). Instance `i`'s terminal `t` is node `(i + t) mod m`
/// of `m` nodes, so neighbouring instances share nodes as a netlist's do.
/// Caller owns the result.
/// Errors: a production card VerA's set-up code refuses, and allocation.
/// Asserts that there is an instance.
pub fn models(gpa: Allocator, kind: device.Kind, count: u32) (Allocator.Error || device.CardError)!core.circuit.Circuit {
    assert(count >= 1);
    // The model's: an instance names them all, whatever a kernel leaves out.
    const terminal_count = device.layoutOf(device.modelOfKernel(kind)).terminal_count;
    const node_count: u32 = @min(count + terminal_count, node_count_max);
    var builder: core.circuit.Builder = try .init(gpa, .{
        .nodes = node_count,
        .name_bytes = node_count * name_bytes_max,
        .batches = 1,
    });
    errdefer builder.deinit();
    var names: [name_bytes_max]u8 = undefined;
    var nodes: [node_count_max]core.circuit.NodeId = undefined;
    for (nodes[0..node_count], 0..) |*node, index| node.* = builder.node(std.fmt.bufPrint(&names, "n{d}", .{index}) catch unreachable);
    var terminals: [device.contract.unknowns_max]core.circuit.NodeId = undefined;
    if (device.handWrittenOf(kind)) |hand| switch (hand) {
        inline else => |model| {
            const batch = try device.card(&builder, model, .{}, count);
            const T = device.Device(model).terminal_count;
            for (0..count) |instance| {
                for (terminals[0..T], 0..) |*terminal, t| terminal.* = nodes[(instance + t) % node_count];
                batch.instance(&builder, terminals[0..T].*, .{});
            }
        },
    } else {
        const card = try device.example(gpa, kind);
        defer gpa.free(card);
        // A model's row is its own evaluation's; a kernel that admits the card has its own row.
        if (device.modelOfKernel(kind) == kind) device.withoutKernel(kind, card);
        const batch = try device.productionCard(&builder, kind, card, count);
        for (0..count) |instance| {
            for (terminals[0..terminal_count], 0..) |*terminal, t| terminal.* = nodes[(instance + t) % node_count];
            batch.tie(terminals[0..terminal_count]);
            batch.instance(&builder, terminals[0..terminal_count], &.{}) catch |err| switch (err) {
                error.GroundedTerminal => unreachable, // tied above
                else => |refused| return refused,
            };
        }
    }
    return builder.finish();
}

/// An unknown plane of one lane: `entries` values drawn in [0, 1.2) V,
/// the last (ground) zero. Caller owns the result.
/// Asserts that the plane has a ground entry.
pub fn unknownPlane(gpa: Allocator, entries: u32, seed: u64) Allocator.Error![]f64 {
    assert(entries >= 1);
    const plane = try gpa.alloc(f64, entries);
    var prng: std.Random.DefaultPrng = .init(seed);
    for (plane) |*value| value.* = 1.2 * prng.random().float(f64);
    plane[plane.len - 1] = 0;
    assert(plane[entries - 1] == 0);
    return plane;
}

// ---- private ----

/// Appends the two off-diagonal positions between unknowns `a` and `b`.
fn couple(rows: *std.ArrayList(UnknownId), columns: *std.ArrayList(UnknownId), a: u32, b: u32) void {
    assert(a != b);
    rows.appendSliceAssumeCapacity(&.{ .from(a), .from(b) });
    columns.appendSliceAssumeCapacity(&.{ .from(b), .from(a) });
}

// ---- tests ----

const testing = std.testing;

test "grid and path have the stencils' slot counts" {
    // Oracle: counted by hand. A 3 x 3 grid has 9 diagonal slots and 12 edges of two
    // slots each; a path of 5 has 5 diagonal slots and 4 edges; 7 unknowns coupled to all have 49.
    const gpa = testing.allocator;
    var square = try grid(gpa, 3);
    defer square.deinit(gpa);
    try testing.expectEqual(@as(u32, 9 + 2 * 12), square.pattern.slotCount());
    var line = try path(gpa, 5);
    defer line.deinit(gpa);
    try testing.expectEqual(@as(u32, 5 + 2 * 4), line.pattern.slotCount());
    var front = try clique(gpa, 7);
    defer front.deinit(gpa);
    try testing.expectEqual(@as(u32, 49), front.pattern.slotCount());
    const plane = try values(gpa, line.pattern, 3, 1);
    defer gpa.free(plane);
    for (plane) |value| try testing.expect(value >= -1 and value < 5);
}

test "a model circuit holds one batch of the asked instances" {
    // Oracle: the request itself. One batch, `count` instances, of the asked kind.
    const gpa = testing.allocator;
    var circuit = try models(gpa, .sql, 7);
    defer circuit.deinit();
    try testing.expectEqual(@as(usize, 1), circuit.batches.len);
    try testing.expectEqual(@as(u32, 7), circuit.batches[0].instance_count);
    try testing.expectEqual(device.Kind.sql, device.kindOf(circuit.batches[0]));
}
