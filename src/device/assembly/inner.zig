//! The nodes a transistor has inside itself, taken out of the Newton matrix
//! where it is linearised: a batch's staged currents, charges and partials,
//! each lane's weight of `dq/dt` and the past of its inner nodes' charges
//! in; per instance the 4 by 4 block and the four row entries that its
//! terminals give the system once its inner equations are solved for, and
//! what gives the inner nodes' step back, out.
//!
//! With `J = G + w C` and `r = f + w q + history` over the terminals `o`,
//! against the reference, and the inner nodes `i`, which touch nothing else:
//! the block is `J_oo - J_oi J_ii^-1 J_io`, the rows `r_o - J_oi J_ii^-1
//! r_i`, and the inner step `-J_ii^-1 r_i - J_ii^-1 J_io dx_o`. The reference's row
//! is minus the others' sum plus the inner nodes' past, which no terminal returns. The system
//! Newton solves is the same, so the inner nodes stay unknowns of
//! everything but the matrix. Gauss and Jordan's elimination without a
//! choice of pivot: an inner node holds on to its device by resistances, which rule its diagonal.
//!
//! Only a kernel's batch is closed: four terminals, one of them the
//! reference its every potential is taken against, and one to five inner
//! nodes. The cells lie behind the staged ones and the blocks (`Stage.padded`), a column an entry.
//! Cites: docs/DECISIONS.md DN1; the static condensation of finite elements (Wilson, 1974).
//!
//! Contents:
//! - `pub const nodes_max`: the most inner nodes of a device that is closed.
//! - `pub const Inner = struct`: the inner nodes of one batch.
//!     - `pub fn of(arena: Allocator, batch: Batch, index: u32, first_cell: u32, first_entry: u32) Allocator.Error!?Inner`
//!     - `pub fn columnCount(inner: Inner) u32`
//!     - `pub fn cell(inner: Inner, row: usize, column: usize, instance: u32) u32`, `pub fn rowCell(inner: Inner, row: usize, instance: u32) u32`
//!     - `pub fn stepCell(inner: Inner) u32`
//! - `pub fn close(inner: []const Inner, cells: []const f64, out: []f64, lane_count: u32, weights: []const f64, history: []const f64, pool: *exec.Pool, width: exec.Width) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const blocks = @import("blocks.zig");
const Shape = @import("kept_shape.zig").Shape;
const Batch = core.circuit.Batch;
const directions = blocks.directions;
const rows = blocks.rows;

/// The most inner nodes of a device that is closed: BSIM4's drain, source and three of its body.
pub const nodes_max = 5;

/// The inner nodes of one batch, and where its outputs enter its block:
/// sides 0 to 2 are its terminals but the reference, ascending, then its inner nodes.
pub const Inner = struct {
    batch: u32,
    first_cell: u32,
    /// The first of its entries, numbered on from the staged cells.
    first_entry: u32,
    instance_count: u32,
    /// The circuit's unknown of the first inner node of instance 0: one column of instances a node.
    first_node: u32,
    node_count: u8,
    /// The device's unknown of each terminal side, then the reference.
    terminals: [rows]u8,
    /// Per side its staged current and charge, `Shape.absent` for none.
    current: [sides_max]u8,
    charge: [sides_max]u8,
    /// The conductances, then the capacitances.
    partials: []const Partial,
    conductance_count: u32,

    /// Those of batch `index`, its staged cells from `first_cell` and its
    /// entries from `first_entry` on, or null for a batch that is not closed.
    /// Its list lives in `arena`.
    pub fn of(arena: Allocator, batch: Batch, index: u32, first_cell: u32, first_entry: u32) Allocator.Error!?Inner {
        const kind = device.kindOf(batch);
        if (batch.plane != .iteration or batch.instance_count == 0 or device.handWrittenOf(kind) != null or !device.inLanes(kind)) return null;
        const record = device.layoutOf(kind);
        const n = record.unknown_count;
        if (n <= rows or n > rows + nodes_max or record.terminal_count != rows or record.reference >= rows or record.flows != 0 or record.state_count != 0) return null;
        if (record.floating != (@as(u64, 1) << @intCast(n)) - 1) return null;
        for (batch.merges, 0..) |root, unknown| if (root != unknown) return null;
        var inner: Inner = .{ .batch = index, .first_cell = first_cell, .first_entry = first_entry, .instance_count = batch.instance_count, .first_node = batch.internal(0, 0).index(), .node_count = n - rows, .terminals = undefined, .current = @splat(Shape.absent), .charge = @splat(Shape.absent), .partials = &.{}, .conductance_count = 0 };
        inner.terminals[directions] = record.reference;
        var next: usize = 0;
        for (0..rows) |terminal| if (terminal != record.reference) {
            inner.terminals[next] = @intCast(terminal);
            next += 1;
        };
        var partials: std.ArrayList(Partial) = .empty;
        for ([2]device.abi.Plane{ .g, .c }) |plane| {
            for (record.outputs[0..record.linearize_count], 0..) |output, at| {
                if (output.plane != plane) continue;
                const row = if (plane == .g) output.row else Shape.rowOf(record, output.row) orelse return null;
                try partials.append(arena, .{ .row = inner.sideOf(row), .column = inner.sideOf(output.column), .output = @intCast(at) });
            }
            if (plane == .g) inner.conductance_count = @intCast(partials.items.len);
        }
        for (record.outputs[0..record.linearize_count], 0..) |output, at| switch (output.plane) {
            .f => inner.current[inner.sideOf(output.row)] = @intCast(at),
            .q => inner.charge[inner.sideOf(Shape.rowOf(record, output.row) orelse return null)] = @intCast(at),
            .g, .c => {},
        };
        inner.partials = partials.items;
        return inner;
    }

    /// Cells an instance adds: its block, its rows, and per inner node its step at rest and along each terminal.
    pub fn columnCount(inner: Inner) u32 {
        return rows * rows + rows + rows * @as(u32, inner.node_count);
    }

    /// The cell number of entry (`row`, `column`) of the block of `instance`, by the order of `terminals`.
    pub fn cell(inner: Inner, row: usize, column: usize, instance: u32) u32 {
        assert(row < rows and column < rows and instance < inner.instance_count);
        return inner.first_entry + @as(u32, @intCast(rows * row + column)) * inner.instance_count + instance;
    }

    /// The cell number of row `row`'s entry of `instance`.
    pub fn rowCell(inner: Inner, row: usize, instance: u32) u32 {
        assert(row < rows and instance < inner.instance_count);
        return inner.first_entry + @as(u32, @intCast(rows * rows + row)) * inner.instance_count + instance;
    }

    /// The first cell of the inner steps: a column a node of the step where
    /// the terminals stand, then per node one for each terminal against the reference.
    pub fn stepCell(inner: Inner) u32 {
        return inner.first_entry + (rows * rows + rows) * inner.instance_count;
    }

    // ---- private ----

    fn sideOf(inner: *const Inner, unknown: u8) u8 {
        for (inner.terminals[0..directions], 0..) |terminal, side| if (terminal == unknown) return @intCast(side);
        assert(unknown >= rows);
        return directions + unknown - rows;
    }
};

/// Terminals against the reference, then inner nodes.
const sides_max = directions + nodes_max;
/// Elements a worker takes at a time.
const part_len = 256;

/// A staged partial and the entry of the block it adds to.
const Partial = struct { row: u8, column: u8, output: u8 };

/// One closing, cut into parts of elements.
const Pass = struct {
    inner: []const Inner,
    cells: []const f64,
    out: []f64,
    lane_count: u32,
    weights: []const f64,
    history: []const f64,
    width: exec.Width,

    fn part(pass: *const Pass, index: u32, _: u32) void {
        var left = index;
        const own = for (pass.inner) |*own| {
            const parts = partsOf(own.*, pass.lane_count);
            if (left < parts) break own;
            left -= parts;
        } else unreachable;
        const from = @as(usize, left) * part_len;
        const end = @min(from + part_len, @as(usize, own.instance_count) * pass.lane_count);
        switch (pass.width.built()) {
            inline else => |width| switch (own.node_count) {
                inline 1...nodes_max => |nodes| pass.closeRange(comptime width.lanes(), nodes, own, from, end),
                else => unreachable,
            },
        }
    }

    fn closeRange(pass: *const Pass, comptime W: usize, comptime nodes: usize, own: *const Inner, from: usize, end: usize) void {
        var element = from;
        while (element + W <= end) : (element += W) pass.closeLanes(W, nodes, own, element);
        while (element < end) : (element += 1) pass.closeLanes(1, nodes, own, element);
    }

    inline fn closeLanes(pass: *const Pass, comptime W: usize, comptime nodes: usize, own: *const Inner, element: usize) void {
        @setEvalBranchQuota(20_000);
        const F = core.lanes.Lanes(f64, W);
        const sides = directions + nodes;
        const lanes: usize = pass.lane_count;
        const count = @as(usize, own.instance_count) * lanes;
        const staged = pass.cells[@as(usize, own.first_cell) * lanes + element ..];
        const weight = if (pass.weights.len == 0) F.splat(0) else blocks.laneWeights(F, pass.weights, element);
        var block: [sides][sides]F.V = @splat(@splat(F.splat(0)));
        for (own.partials, 0..) |partial, at| {
            const value = F.load(staged, partial.output * count);
            block[partial.row][partial.column] += if (at < own.conductance_count) value else weight * value;
        }
        var right: [sides]F.V = undefined;
        var past = F.splat(0);
        for (&right, own.current[0..sides], own.charge[0..sides], 0..) |*entry, current, charge, side| {
            entry.* = if (current == Shape.absent) F.splat(0) else F.load(staged, current * count);
            if (charge != Shape.absent) entry.* += weight * F.load(staged, charge * count);
            if (side >= directions and pass.history.len != 0) {
                const before = F.load(pass.history, (@as(usize, own.first_node) + (side - directions) * own.instance_count) * lanes + element);
                entry.* += before;
                past += before;
            }
        }
        // Each inner row over its pivot, and out of every other row.
        inline for (directions..sides) |pivot| {
            const over = F.splat(1) / block[pivot][pivot];
            right[pivot] *= over;
            inline for (0..sides) |column| if (column < directions or column > pivot) {
                block[pivot][column] *= over;
            };
            inline for (0..sides) |row| if (row != pivot) {
                const share = block[row][pivot];
                right[row] -= share * right[pivot];
                inline for (0..sides) |column| if (column < directions or column > pivot) {
                    block[row][column] -= share * block[pivot][column];
                };
            };
        }
        const into = pass.out[@as(usize, own.first_entry) * lanes + element ..];
        var closed: [rows][rows]F.V = undefined;
        inline for (0..directions) |row| {
            inline for (0..directions) |column| closed[row][column] = block[row][column];
            closed[row][directions] = -((block[row][0] + block[row][1]) + block[row][2]);
        }
        inline for (0..rows) |column| closed[directions][column] = -((closed[0][column] + closed[1][column]) + closed[2][column]);
        inline for (0..rows) |row| inline for (0..rows) |column| F.store(into, (rows * row + column) * count, closed[row][column]);
        inline for (0..directions) |row| F.store(into, (rows * rows + row) * count, right[row]);
        F.store(into, (rows * rows + directions) * count, past - ((right[0] + right[1]) + right[2]));
        inline for (0..nodes) |node| {
            F.store(into, (rows * rows + rows + node) * count, right[directions + node]);
            inline for (0..directions) |column| F.store(into, (rows * rows + rows + nodes + directions * node + column) * count, block[directions + node][column]);
        }
    }
};

/// Closes every element of `inner`: reads the staged `cells`, writes the
/// entries into `out`, the plane that the entries are numbered in, both of
/// `lane_count` adjacent lanes; `weights` a lane's of `dq/dt` and `history`
/// its past, one value an unknown and lane, or neither at rest. Allocates
/// nothing. The bytes depend neither on `width` nor on the workers.
pub fn close(inner: []const Inner, cells: []const f64, out: []f64, lane_count: u32, weights: []const f64, history: []const f64, pool: *exec.Pool, width: exec.Width) void {
    assert(weights.len == 0 or weights.len == lane_count);
    if (inner.len == 0) return;
    var parts: u32 = 0;
    for (inner) |own| parts += partsOf(own, lane_count);
    const pass: Pass = .{ .inner = inner, .cells = cells, .out = out, .lane_count = lane_count, .weights = weights, .history = history, .width = width };
    pool.run(parts, &pass, Pass.part);
}

// ---- private ----

fn partsOf(inner: Inner, lane_count: u32) u32 {
    return @divCeil(inner.instance_count * lane_count, part_len);
}

// ---- tests ----

const testing = std.testing;

test "a closed device's block, rows and inner step are those of its whole system solved as it stands" {
    // Oracle: Cramer's rule on the whole system by a dense elimination with pivots written here.
    // Two made-up batches of 11 instances in three lanes, two inner nodes each, every output there; the
    // outer rows get a random matrix and right-hand side beside the device's, and both systems must
    // give the terminals and the inner nodes the same step. The bytes are the same at every width and worker count.
    const gpa = testing.allocator;
    var random_state: std.Random.DefaultPrng = .init(0xd2);
    const random = random_state.random();
    const nodes = 2;
    const sides = directions + nodes;
    const instances = 11;
    const lanes = 3;
    var partials: [2 * sides * sides]Partial = undefined;
    for (&partials, 0..) |*partial, at| partial.* = .{ .row = @intCast(at / sides % sides), .column = @intCast(at % sides), .output = @intCast(2 * sides + at) };
    const outputs = 2 * sides + partials.len;
    const cells = try gpa.alloc(f64, outputs * instances * lanes);
    defer gpa.free(cells);
    for (cells, 0..) |*cell, at| {
        const output = at / (instances * lanes);
        const diagonal = output >= 2 * sides and (output - 2 * sides) % (sides * sides) % (sides + 1) == 0;
        cell.* = random.float(f64) - 0.5 + @as(f64, if (diagonal) 4 else 0);
    }
    var inner: Inner = .{ .batch = 0, .first_cell = 0, .first_entry = 0, .instance_count = instances, .first_node = 5, .node_count = nodes, .terminals = .{ 0, 1, 3, 2 }, .current = undefined, .charge = undefined, .partials = &partials, .conductance_count = sides * sides };
    for (0..sides) |side| {
        inner.current[side] = @intCast(side);
        inner.charge[side] = @intCast(sides + side);
    }
    const weights = [lanes]f64{ 0.5, 2, 1 };
    var history: [(5 + nodes * instances) * lanes]f64 = undefined;
    for (&history) |*past| past.* = random.float(f64);
    const out = try gpa.alloc(f64, 2 * @as(usize, inner.columnCount()) * instances * lanes);
    defer gpa.free(out);
    const again = out[out.len / 2 ..];
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var crew: exec.Pool = try .init(gpa, testing.io, 3);
    defer crew.deinit(gpa);
    close(&.{inner}, cells, out[0..again.len], lanes, &weights, &history, &pool, .w1);
    close(&.{inner}, cells, again, lanes, &weights, &history, &crew, .w4);
    try testing.expectEqualSlices(u64, @ptrCast(out[0..again.len]), @ptrCast(again));

    for (0..instances * lanes) |element| {
        const count = instances * lanes;
        const weight = weights[element % lanes];
        var whole: [sides][sides + 1]f64 = undefined;
        var small: [directions][directions + 1]f64 = undefined;
        for (0..sides) |row| {
            for (0..sides) |column| {
                const at = 2 * sides + sides * row + column;
                whole[row][column] = cells[at * count + element] + weight * cells[(at + sides * sides) * count + element];
            }
            const past = if (row < directions) 0 else history[(5 + (row - directions) * instances) * lanes + element];
            whole[row][sides] = -(cells[row * count + element] + weight * cells[(sides + row) * count + element] + past);
        }
        for (0..directions) |row| {
            for (0..directions) |column| {
                const beside = random.float(f64) + @as(f64, if (row == column) 3 else 0);
                whole[row][column] += beside;
                small[row][column] = beside + out[(rows * row + column) * count + element];
            }
            const beside = random.float(f64);
            whole[row][sides] += beside;
            small[row][directions] = beside - out[(rows * rows + row) * count + element];
        }
        const want = solved(sides, &whole);
        const got = solved(directions, &small);
        for (got, want[0..directions]) |value, expected| try testing.expectApproxEqAbs(expected, value, 1e-12);
        for (0..nodes) |node| {
            var step = -out[(rows * rows + rows + node) * count + element];
            for (got, 0..) |moved, column| step -= out[(rows * rows + rows + nodes + directions * node + column) * count + element] * moved;
            try testing.expectApproxEqAbs(want[directions + node], step, 1e-12);
        }
        // The reference's row: its share of the whole system's right-hand side at the whole one's solution.
        var into_reference: f64 = 0;
        for (0..sides) |row| {
            into_reference -= cells[row * count + element] + weight * cells[(sides + row) * count + element];
            for (0..sides) |column| {
                const at = 2 * sides + sides * row + column;
                into_reference -= (cells[at * count + element] + weight * cells[(at + sides * sides) * count + element]) * want[column];
            }
        }
        var closed_reference = out[(rows * rows + directions) * count + element];
        for (want[0..directions], 0..) |moved, column| closed_reference += out[(rows * directions + column) * count + element] * moved;
        try testing.expectApproxEqAbs(into_reference, closed_reference, 1e-11);
        // The block's reference row and column are minus the others' sums.
        for (0..rows) |line| {
            var sums: [2]f64 = @splat(0);
            for (0..rows) |other| {
                sums[0] += out[(rows * line + other) * count + element];
                sums[1] += out[(rows * other + line) * count + element];
            }
            for (sums) |sum| try testing.expectApproxEqAbs(@as(f64, 0), sum, 1e-13);
        }
    }
}

/// The solution of `n` equations, the right-hand side their last column, by elimination with row pivots.
fn solved(comptime n: usize, system: *[n][n + 1]f64) [n]f64 {
    for (0..n) |step| {
        var best = step;
        for (step + 1..n) |row| if (@abs(system[row][step]) > @abs(system[best][step])) {
            best = row;
        };
        std.mem.swap([n + 1]f64, &system[step], &system[best]);
        for (0..n) |row| if (row != step) {
            const share = system[row][step] / system[step][step];
            for (step..n + 1) |column| system[row][column] -= share * system[step][column];
        };
    }
    var x: [n]f64 = undefined;
    for (&x, 0..) |*value, row| value.* = system[row][n] / system[row][row];
    return x;
}
