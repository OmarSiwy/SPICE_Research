//! The nodes a transistor has inside itself, taken out of the Newton matrix
//! where it is linearised: a batch's partials, its currents and charges,
//! each lane's weight of `dq/dt` and the past of its inner nodes' charges
//! in; per instance a record of the 4 by 4 block and the row entries that its
//! terminals give the system once its inner equations are solved for, and
//! what gives the inner nodes back, out.
//!
//! With `J = G + w C` and `r = f + w q + history` over the terminals `o`,
//! against the reference, and the inner nodes `i`, which touch nothing else:
//! the block is `J_oo - J_oi J_ii^-1 J_io`, the rows `r_o - J_oi J_ii^-1
//! r_i`, and the inner volts after the step `-z - J_ii^-1 J_io v_o`, `z` being
//! `J_ii^-1 r_i` where every volt is zero. The reference's row
//! is minus the others' sum plus the inner nodes' past, which no terminal returns. The system
//! Newton solves is the same, so the inner nodes stay unknowns of
//! everything but the matrix. Gauss and Jordan's elimination without a
//! choice of pivot: an inner node holds on to its device by resistances, which rule its diagonal.
//!
//! A record is one device's alone and lies together, in vectors of four: a device that is
//! asked for touches five lines of memory where a column a number touched forty. Four devices are closed
//! side by side whatever the width of the call, so the bytes do not depend on it.
//! Cites: docs/DECISIONS.md DN1; the static condensation of finite elements (Wilson, 1974).
//!
//! Contents:
//! - `pub const rows_at`, `pub const lines_at`, `pub const nodes_at`: where a record's parts begin.
//! - `pub fn recordLen(nodes: usize) usize`, `pub fn nodesLen(nodes: usize) usize`: its length, and that of a vector of its inner nodes.
//! - `pub const Four`: four devices side by side.
//! - `pub const Outputs`: the staged outputs of four devices by their number, and a zero for the absent ones.
//! - `pub fn Device(comptime nodes: usize) type`: four devices' currents, charges and partials, side by side.
//!     - `pub inline fn of(shape: *const Shape, outputs: *const Outputs) @This()`
//! - `pub fn Closed(comptime nodes: usize) type`: what they give, solved for their inner nodes.
//!     - `pub inline fn write(closed: *const @This(), records: *const Records, lines: [rows]Four.V, entries: [rows]Four.V) void`
//! - `pub const Records = struct`: where the records of four elements lie.
//!     - `pub inline fn of(blocked: *const Blocked, plane: []f64, lane_count: usize, elements: *const [4]u32) Records`
//!     - `pub inline fn load(records: *const Records, device: usize, place: usize) Four.V`
//!     - `pub inline fn store(records: *const Records, place: usize, values: [4]Four.V) void`
//! - `pub const Closing = struct`: the planes of one closing of every element.
//! - `pub inline fn turned(from: [4]Four.V) [4]Four.V`
//! - `pub inline fn solved(comptime nodes: usize, device: *const Device(nodes), weight: Four.V, past: [nodes]Four.V) Closed(nodes)`
//! - `pub inline fn slopes(comptime nodes: usize, device: *const Device(nodes)) [2][directions][directions]Four.V`
//! - `pub fn close(closing: *const Closing, pool: *exec.Pool) void`
//! - `pub inline fn gathered(column: []const f64, elements: *const [4]u32) Four.V`, `pub inline fn weightsOf(weights: []const f64, elements: *const [4]u32) Four.V`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const blocks = @import("blocks.zig");
const Shape = @import("kept_shape.zig").Shape;
const nodes_max = @import("kept_shape.zig").nodes_max;
const Blocked = blocks.Blocked;
const directions = blocks.directions;
const rows = blocks.rows;

/// A record: the block, a vector of rows a column; the rows' entries; their lines at zero volts,
/// the reference's of what it has beside; then vectors of `nodesLen`, the inner nodes' volts against the reference
/// where every terminal's are zero and along each terminal, negated.
pub const rows_at = rows * rows;
pub const lines_at = rows_at + rows;
pub const nodes_at = lines_at + rows;

/// Four devices side by side.
pub const Four = core.lanes.Lanes(f64, 4);

/// The staged outputs of four devices by their number, and a zero at `Shape.absent`.
pub const Outputs = [256]Four.V;

/// The planes of one closing: every element of the blocks that have inner
/// nodes, from its staged outputs at the iterate.
pub const Closing = struct {
    /// All of a layout's; those without inner nodes are passed over.
    blocked: []const Blocked,
    cells: []const f64,
    /// The plane the records are numbered in, which may hold `cells`.
    out: []f64,
    /// The gathered unknowns; empty where nobody asks for the inner nodes.
    unknowns: []const f64,
    lane_count: u32,
    /// Each lane's weight of `dq/dt` and its past, a value an unknown and lane; or neither, at rest.
    weights: []const f64,
    history: []const f64,

    /// The fours of `blocked`, the last perhaps in part; none without inner nodes.
    fn foursOf(closing: *const Closing, blocked: *const Blocked) usize {
        return if (blocked.shape.node_count == 0) 0 else @divCeil(@as(usize, blocked.instance_count) * closing.lane_count, 4);
    }

    fn four(closing: *const Closing, comptime nodes: usize, own: *const Blocked, count: usize, elements: *const [4]u32) void {
        const lanes: usize = closing.lane_count;
        var outputs: Outputs = undefined;
        outputs[Shape.absent] = Four.splat(0);
        const staged = closing.cells[@as(usize, own.first_cell) * lanes ..];
        for (outputs[0..own.output_count], 0..) |*values, output| values.* = gathered(staged[output * count ..], elements);
        var device: Device(nodes) = .of(&own.shape, &outputs);
        // At rest the staged charges and capacitances hold nothing.
        if (closing.weights.len == 0) {
            device.charge = @splat(Four.splat(0));
            device.c = @splat(@splat(Four.splat(0)));
        }
        var past: [nodes]Four.V = @splat(Four.splat(0));
        if (closing.history.len > 0) for (&past, 0..) |*before, node| {
            before.* = gathered(closing.history[(own.first_node + node * own.instance_count) * lanes ..], elements);
        };
        var closed = solved(nodes, &device, if (closing.weights.len == 0) Four.splat(0) else weightsOf(closing.weights, elements), past);
        const entries = closed.row ++ [1]Four.V{closed.past - ((closed.row[0] + closed.row[1]) + closed.row[2])};
        if (closing.unknowns.len > 0) {
            // Back from the iterate to where every volt is zero.
            const volts = closing.unknowns[@as(usize, own.first_unknown) * lanes ..];
            const base = gathered(volts[own.shape.unknown[directions] * count ..], elements);
            for (&closed.step, 0..) |*step, node| step.* -= gathered(volts[own.shape.unknown[rows + node] * count ..], elements) - base;
            for (0..directions) |k| {
                const volt = gathered(volts[own.shape.unknown[k] * count ..], elements) - base;
                for (&closed.step, closed.slopes) |*step, along| step.* -= along[k] * volt;
            }
        }
        closed.write(&.of(own, closing.out, lanes, elements), entries, entries);
    }
};

/// Where the records of four elements lie: `lanes` apart from one number to the next.
pub const Records = struct {
    at: [4][*]f64,
    lanes: usize,

    /// Those of `elements` in `plane`.
    pub inline fn of(blocked: *const Blocked, plane: []f64, lane_count: usize, elements: *const [4]u32) Records {
        var records: Records = .{ .at = undefined, .lanes = lane_count };
        for (&records.at, elements) |*at, element| {
            const instance = if (lane_count == 1) element else element / lane_count;
            const lane = if (lane_count == 1) 0 else element % lane_count;
            at.* = plane[(blocked.first_entry + instance * blocked.column_count) * lane_count + lane ..].ptr;
        }
        return records;
    }

    /// The four numbers from `place` on of the record of `device`.
    pub inline fn load(records: *const Records, device: usize, place: usize) Four.V {
        if (records.lanes == 1) return records.at[device][place..][0..4].*;
        var values: [4]f64 = undefined;
        for (&values, place..) |*value, at| value.* = records.at[device][at * records.lanes];
        return values;
    }

    /// Writes numbers `place ..` of the four records, `values` one a device.
    pub inline fn store(records: *const Records, place: usize, values: [4]Four.V) void {
        for (records.at, turned(values)) |at, own| {
            if (records.lanes == 1) at[place..][0..4].* = own else for (0..4, @as([4]f64, own)) |k, value| {
                at[(place + k) * records.lanes] = value;
            }
        }
    }
};

/// The least fours of elements that a worker is woken for.
const piece_least = 64;

/// A closing cut into pieces, each a stretch of the fours of all batches together.
const Cut = struct {
    closing: *const Closing,
    fours: usize,
    pieces: u32,

    /// One walk over the batches a piece: with a batch a transistor, a search for each batch grew with their pairs (DECISIONS UC1).
    fn piece(cut: *const Cut, index: u32, _: u32) void {
        const from = cut.fours * index / cut.pieces;
        const until = cut.fours * (index + 1) / cut.pieces;
        var before: usize = 0;
        for (cut.closing.blocked) |*own| {
            const first = from -| before;
            const fours = cut.closing.foursOf(own);
            const end = @min(fours, until - before);
            before += fours;
            if (fours == 0) continue;
            const last: u32 = @intCast(own.instance_count * cut.closing.lane_count - 1);
            switch (own.shape.node_count) {
                inline 1...nodes_max => |nodes| for (first..@max(first, end)) |four| {
                    const at: u32 = @intCast(4 * four);
                    // The last four are filled with the last.
                    cut.closing.four(nodes, own, last + 1, &.{ at, @min(at + 1, last), @min(at + 2, last), @min(at + 3, last) });
                },
                else => unreachable,
            }
            if (before >= until) return;
        }
    }
};

/// The length of a vector of inner nodes in a record.
pub fn nodesLen(nodes: usize) usize {
    return std.mem.alignForward(usize, nodes, 4);
}

/// The length of the record of a device with `nodes` inner nodes.
pub fn recordLen(nodes: usize) usize {
    return nodes_at + rows * nodesLen(nodes);
}

/// Four devices' currents, charges and partials by side, side by side: the terminals but the reference, then the inner nodes.
pub fn Device(comptime nodes: usize) type {
    const sides = directions + nodes;
    return struct {
        current: [sides]Four.V,
        charge: [sides]Four.V,
        g: [sides][sides]Four.V,
        c: [sides][sides]Four.V,

        /// Those of `shape` whose staged outputs are `outputs`.
        pub inline fn of(shape: *const Shape, outputs: *const Outputs) @This() {
            var device: @This() = undefined;
            inline for (0..sides) |r| {
                device.current[r] = outputs[shape.current[r]];
                device.charge[r] = outputs[shape.charge[r]];
                inline for (0..sides) |k| {
                    device.g[r][k] = outputs[shape.conductance[r][k]];
                    device.c[r][k] = outputs[shape.capacitance[r][k]];
                }
            }
            return device;
        }
    };
}

/// What four devices give, solved for their inner nodes: their blocks, their
/// terminals' rows and the past the reference's row has beside minus their sum, at the
/// volts their currents were given for, and per inner node its row over its pivot there and along each terminal.
pub fn Closed(comptime nodes: usize) type {
    return struct {
        block: [rows][rows]Four.V,
        row: [directions]Four.V,
        past: Four.V,
        step: [nodes]Four.V,
        slopes: [nodes][directions]Four.V,

        /// Writes the records, with `lines` and `entries` for the rows' lines at zero volts and their entries.
        pub inline fn write(closed: *const @This(), records: *const Records, lines: [rows]Four.V, entries: [rows]Four.V) void {
            inline for (0..rows) |k| records.store(rows * k, .{ closed.block[0][k], closed.block[1][k], closed.block[2][k], closed.block[3][k] });
            records.store(rows_at, entries);
            records.store(lines_at, lines);
            const len = comptime nodesLen(nodes);
            inline for (0..rows) |part| inline for (0..len / 4) |four| {
                var own: [4]Four.V = @splat(Four.splat(0));
                inline for (&own, 4 * four..) |*value, node| if (node < nodes) {
                    value.* = if (part == 0) closed.step[node] else closed.slopes[node][part - 1];
                };
                records.store(nodes_at + len * part + 4 * four, own);
            };
        }
    };
}

/// Four vectors of four numbers turned: number `i` of vector `j` is number `j` of vector `i`.
pub inline fn turned(from: [4]Four.V) [4]Four.V {
    const low = [2]Four.V{ @shuffle(f64, from[0], from[1], [4]i32{ 0, ~@as(i32, 0), 2, ~@as(i32, 2) }), @shuffle(f64, from[2], from[3], [4]i32{ 0, ~@as(i32, 0), 2, ~@as(i32, 2) }) };
    const high = [2]Four.V{ @shuffle(f64, from[0], from[1], [4]i32{ 1, ~@as(i32, 1), 3, ~@as(i32, 3) }), @shuffle(f64, from[2], from[3], [4]i32{ 1, ~@as(i32, 1), 3, ~@as(i32, 3) }) };
    const first = [4]i32{ 0, 1, ~@as(i32, 0), ~@as(i32, 1) };
    const last = [4]i32{ 2, 3, ~@as(i32, 2), ~@as(i32, 3) };
    return .{ @shuffle(f64, low[0], low[1], first), @shuffle(f64, high[0], high[1], first), @shuffle(f64, low[0], low[1], last), @shuffle(f64, high[0], high[1], last) };
}

/// Solves the inner rows of four devices for their inner nodes, at each one's `weight` of `dq/dt` and
/// with the `past` of each inner node's charge, and takes them out of the terminals'.
pub inline fn solved(comptime nodes: usize, device: *const Device(nodes), weight: Four.V, past: [nodes]Four.V) Closed(nodes) {
    @setEvalBranchQuota(100_000);
    const sides = directions + nodes;
    var closed: Closed(nodes) = undefined;
    var block: [sides][sides]Four.V = undefined;
    var right: [sides]Four.V = undefined;
    inline for (0..sides) |r| {
        inline for (0..sides) |k| block[r][k] = device.g[r][k] + weight * device.c[r][k];
        right[r] = device.current[r] + weight * device.charge[r];
    }
    closed.past = Four.splat(0);
    inline for (0..nodes) |node| {
        right[directions + node] += past[node];
        closed.past += past[node];
    }
    // Each inner row over its pivot, and out of every other row.
    inline for (directions..sides) |pivot| {
        const over = Four.splat(1) / block[pivot][pivot];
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
    closed.block = blocks.bordered(Four, .{ block[0][0..directions].*, block[1][0..directions].*, block[2][0..directions].* });
    closed.row = right[0..directions].*;
    inline for (0..nodes) |node| {
        closed.step[node] = right[directions + node];
        closed.slopes[node] = block[directions + node][0..directions].*;
    }
    return closed;
}

/// The conductances and the capacitances that a device's terminals show with its inner nodes
/// solved for at rest: `G_oo - G_oi G_ii^-1 G_io`, and the charge its terminals and, by the same shares, its inner nodes
/// take. `J` closed is `G + w C` of these up to the square of `w`: what the rule of replay reads, not what is solved.
pub inline fn slopes(comptime nodes: usize, device: *const Device(nodes)) [2][directions][directions]Four.V {
    @setEvalBranchQuota(100_000);
    const g = &device.g;
    const c = &device.c;
    const sides = directions + nodes;
    var block = g.*;
    var inverse: [nodes][nodes]Four.V = @splat(@splat(Four.splat(0)));
    inline for (0..nodes) |node| inverse[node][node] = Four.splat(1);
    inline for (0..nodes) |pivot| {
        const over = Four.splat(1) / block[directions + pivot][directions + pivot];
        inline for (pivot + 1..nodes) |k| block[directions + pivot][directions + k] *= over;
        inline for (0..pivot + 1) |k| inverse[pivot][k] *= over;
        inline for (0..nodes) |row| if (row != pivot) {
            const share = block[directions + row][directions + pivot];
            inline for (pivot + 1..nodes) |k| block[directions + row][directions + k] -= share * block[directions + pivot][directions + k];
            inline for (0..pivot + 1) |k| inverse[row][k] -= share * inverse[pivot][k];
        };
    }
    // The inner nodes' volts along the terminals', and the terminals' currents along the inner rows', both negated.
    var along: [nodes][directions]Four.V = undefined;
    var shares: [directions][nodes]Four.V = undefined;
    inline for (0..nodes) |node| inline for (0..directions) |k| {
        var volts = Four.splat(0);
        var current = Four.splat(0);
        inline for (0..nodes) |other| {
            volts += inverse[node][other] * g[directions + other][k];
            current += g[k][directions + other] * inverse[other][node];
        }
        along[node][k] = volts;
        shares[k][node] = current;
    };
    var closed: [2][directions][directions]Four.V = undefined;
    inline for (0..directions) |k| {
        var charges: [sides]Four.V = undefined;
        inline for (&charges, 0..) |*charge, r| {
            charge.* = c[r][k];
            inline for (0..nodes) |node| charge.* -= c[r][directions + node] * along[node][k];
        }
        inline for (0..directions) |r| {
            closed[0][r][k] = g[r][k];
            closed[1][r][k] = charges[r];
            inline for (0..nodes) |node| {
                closed[0][r][k] -= g[r][directions + node] * along[node][k];
                closed[1][r][k] -= shares[r][node] * charges[directions + node];
            }
        }
    }
    return closed;
}

/// Closes every element over its inner nodes. Allocates nothing.
/// The bytes do not depend on the workers.
pub fn close(closing: *const Closing, pool: *exec.Pool) void {
    assert(closing.weights.len == 0 or closing.weights.len == closing.lane_count);
    var fours: usize = 0;
    for (closing.blocked) |*own| fours += closing.foursOf(own);
    if (fours == 0) return;
    const pieces: u32 = @intCast(std.math.clamp(fours / piece_least, 1, pool.workerCount()));
    pool.run(pieces, &Cut{ .closing = closing, .fours = fours, .pieces = pieces }, Cut.piece);
}

/// The values of `column` at `elements`.
pub inline fn gathered(column: []const f64, elements: *const [4]u32) Four.V {
    return .{ column[elements[0]], column[elements[1]], column[elements[2]], column[elements[3]] };
}

/// Each element's lane's weight.
pub inline fn weightsOf(weights: []const f64, elements: *const [4]u32) Four.V {
    if (weights.len == 1) return Four.splat(weights[0]);
    var own: [4]f64 = undefined;
    inline for (&own, elements) |*weight, element| weight.* = weights[element % weights.len];
    return own;
}

// ---- tests ----

const testing = std.testing;

test "a closed device's block, rows and inner volts are those of its whole system solved as it stands" {
    // Oracle: a dense elimination with row pivots, written here, of the whole system.
    // A made-up batch of 11 instances in three lanes, two inner nodes each, every output there; the
    // outer rows get a random matrix and right-hand side beside the device's, and both systems must
    // give the terminals and the inner nodes the same step. The bytes are the same at every worker count.
    const gpa = testing.allocator;
    var random_state: std.Random.DefaultPrng = .init(0xd2);
    const random = random_state.random();
    const nodes = 2;
    const sides = directions + nodes;
    const instances = 11;
    const lanes = 3;
    const first_node = 5;
    const count = instances * lanes;
    // The unknowns: drain, gate, reference, bulk, two inner nodes.
    var shape: Shape = .{ .unknown = @splat(Shape.absent), .node_count = nodes, .current = @splat(Shape.absent), .charge = @splat(Shape.absent), .conductance = @splat(@splat(Shape.absent)), .capacitance = @splat(@splat(Shape.absent)) };
    shape.unknown[0 .. rows + nodes].* = .{ 0, 1, 3, 2, 4, 5 };
    for (0..sides) |r| {
        shape.current[r] = @intCast(r);
        shape.charge[r] = @intCast(sides + r);
        for (0..sides) |k| {
            shape.conductance[r][k] = @intCast(2 * sides + sides * r + k);
            shape.capacitance[r][k] = @intCast(2 * sides + sides * sides + sides * r + k);
        }
    }
    const outputs = 2 * sides + 2 * sides * sides;
    const cells = try gpa.alloc(f64, outputs * count);
    defer gpa.free(cells);
    for (cells, 0..) |*cell, at| {
        const output = at / count;
        const diagonal = output >= 2 * sides and (output - 2 * sides) % (sides * sides) % (sides + 1) == 0;
        cell.* = random.float(f64) - 0.5 + @as(f64, if (diagonal) 4 else 0);
    }
    const blocked: Blocked = .init(shape, .{ .first_unknown = 0, .first_field = 0, .first_state = 0, .first_cell = 0, .instance_count = instances, .batch = 0, .first_instance = 0 }, outputs, 0, first_node);
    const weights = [lanes]f64{ 0.5, 2, 1 };
    var history: [(first_node + nodes * instances) * lanes]f64 = undefined;
    for (&history) |*past| past.* = random.float(f64);
    var volts: [(rows + nodes) * count]f64 = undefined;
    for (&volts) |*volt| volt.* = random.float(f64);
    const out = try gpa.alloc(f64, 2 * @as(usize, blocked.column_count) * count);
    defer gpa.free(out);
    @memset(out, 0);
    const again = out[out.len / 2 ..];
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var crew: exec.Pool = try .init(gpa, testing.io, 3);
    defer crew.deinit(gpa);
    var closing: Closing = .{ .blocked = &.{blocked}, .cells = cells, .out = out[0..again.len], .unknowns = &volts, .lane_count = lanes, .weights = &weights, .history = &history };
    close(&closing, &pool);
    closing.out = again;
    close(&closing, &crew);
    try testing.expectEqualSlices(u64, @ptrCast(out[0..again.len]), @ptrCast(again));

    const Entry = struct {
        fn of(plane: []const f64, column: usize, element: usize) f64 {
            return plane[column * count + element];
        }

        /// Number `place` of the record of `element`.
        fn kept(plane: []const f64, place: usize, element: usize) f64 {
            return plane[(element / lanes * recordLen(nodes) + place) * lanes + element % lanes];
        }
    };
    for (0..count) |element| {
        const weight = weights[element % lanes];
        var whole: [sides][sides + 1]f64 = undefined;
        var small: [directions][directions + 1]f64 = undefined;
        // The reference's row of the whole system: minus the others' sums, the past not returned.
        var reference: [sides + 1]f64 = @splat(0);
        for (0..sides) |row| {
            for (0..sides) |column| {
                whole[row][column] = Entry.of(cells, shape.conductance[row][column], element) + weight * Entry.of(cells, shape.capacitance[row][column], element);
                reference[column] -= whole[row][column];
            }
            const past = if (row < directions) 0 else history[(first_node + (row - directions) * instances) * lanes + element];
            const now = Entry.of(cells, shape.current[row], element) + weight * Entry.of(cells, shape.charge[row], element);
            whole[row][sides] = -(now + past);
            reference[sides] -= now;
        }
        for (0..directions) |row| {
            for (0..directions) |column| {
                const beside = random.float(f64) + @as(f64, if (row == column) 3 else 0);
                whole[row][column] += beside;
                small[row][column] = beside + Entry.kept(out, blocked.column[row][column], element);
            }
            const beside = random.float(f64);
            whole[row][sides] += beside;
            small[row][directions] = beside - Entry.kept(out, blocked.row_column[row], element);
        }
        const want = dense(sides, &whole);
        const got = dense(directions, &small);
        for (got, want[0..directions]) |value, expected| try testing.expectApproxEqAbs(expected, value, 1e-12);
        var into = reference[sides];
        for (reference[0..sides], want) |slope, step| into += slope * step;
        var closed_into = Entry.kept(out, blocked.row_column[directions], element);
        for (want[0..directions], 0..) |step, column| closed_into += Entry.kept(out, blocked.column[directions][column], element) * step;
        try testing.expectApproxEqAbs(into, closed_into, 1e-11);
        const base = Entry.of(&volts, shape.unknown[directions], element);
        for (0..nodes) |node| {
            var after = -Entry.kept(out, nodes_at + node, element);
            for (got, 0..) |step, column| after -= Entry.kept(out, nodes_at + nodesLen(nodes) * (1 + column) + node, element) * (Entry.of(&volts, shape.unknown[column], element) - base + step);
            try testing.expectApproxEqAbs(Entry.of(&volts, shape.unknown[rows + node], element) - base + want[directions + node], after, 1e-12);
        }
        // The block's reference row and column are minus the others' sums.
        for (0..rows) |line| {
            var sums: [2]f64 = @splat(0);
            for (0..rows) |other| {
                sums[0] += Entry.kept(out, blocked.column[line][other], element);
                sums[1] += Entry.kept(out, blocked.column[other][line], element);
            }
            for (sums) |sum| try testing.expectApproxEqAbs(@as(f64, 0), sum, 1e-13);
        }
    }
}

test "what a closed device's terminals show of its conductances and capacitances is its closed matrix's value and slope at rest" {
    // Oracle: the closed matrix itself at no weight and at a small one of either sign, whose
    // difference over twice the weight is its slope up to the weight's square. Random devices with three inner nodes, four at a time.
    var random_state: std.Random.DefaultPrng = .init(0xd3);
    const random = random_state.random();
    const nodes = 3;
    const sides = directions + nodes;
    for (0..50) |_| {
        var device: Device(nodes) = .{ .current = @splat(Four.splat(0)), .charge = @splat(Four.splat(0)), .g = undefined, .c = undefined };
        for ([2]*[sides][sides]Four.V{ &device.g, &device.c }) |plane| for (plane, 0..) |*row, r| for (row, 0..) |*values, k| {
            var drawn: [4]f64 = undefined;
            for (&drawn) |*value| value.* = random.float(f64) - 0.5 + @as(f64, if (r == k) 4 else 0);
            values.* = drawn;
        };
        const shown = slopes(nodes, &device);
        const small = 1e-5;
        var at: [3][rows][rows]Four.V = undefined;
        for (&at, [3]f64{ 0, -small, small }) |*block, weight| block.* = solved(nodes, &device, Four.splat(weight), @splat(Four.splat(0))).block;
        for (0..directions) |r| for (0..directions) |k| for (0..4) |lane| {
            try testing.expectApproxEqAbs(Four.lane(at[0][r][k], lane), Four.lane(shown[0][r][k], lane), 1e-13);
            const slope = (at[2][r][k] - at[1][r][k]) / Four.splat(2 * small);
            try testing.expectApproxEqAbs(Four.lane(slope, lane), Four.lane(shown[1][r][k], lane), 1e-8);
        };
    }
}

/// The solution of `n` equations, the right-hand side their last column, by elimination with row pivots.
fn dense(comptime n: usize, system: *[n][n + 1]f64) [n]f64 {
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

test "a batch a device is closed as one batch of them is, in eight times the time for eight times the batches" {
    // Oracle: one batch of all of them, whose records lie where theirs do; and arithmetic, as for the nodes' way back (`solver/linear/matrix/reduction.zig`).
    const gpa = testing.allocator;
    const least = 1000;
    const n = 8 * least;
    const nodes = 1;
    const sides = directions + nodes;
    const outputs = 2 * sides + 2 * sides * sides;
    var shape: Shape = .{ .unknown = @splat(Shape.absent), .node_count = nodes, .current = @splat(Shape.absent), .charge = @splat(Shape.absent), .conductance = @splat(@splat(Shape.absent)), .capacitance = @splat(@splat(Shape.absent)) };
    shape.unknown[0 .. rows + nodes].* = .{ 0, 1, 3, 2, 4 };
    for (0..sides) |r| {
        shape.current[r] = @intCast(r);
        shape.charge[r] = @intCast(sides + r);
        for (0..sides) |k| {
            shape.conductance[r][k] = @intCast(2 * sides + sides * r + k);
            shape.capacitance[r][k] = @intCast(2 * sides + sides * sides + sides * r + k);
        }
    }
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var crew: exec.Pool = try .init(gpa, testing.io, 3);
    defer crew.deinit(gpa);
    var spent: [2]i96 = undefined;
    for (&spent, [2]usize{ least, n }) |*time, count| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const memory = arena.allocator();
        const one: Blocked = .init(shape, .{ .first_unknown = 0, .first_field = 0, .first_state = 0, .first_cell = 0, .instance_count = @intCast(count), .batch = 0, .first_instance = 0 }, outputs, 0, 0);
        // A column a number in one batch, a device behind the other apart.
        const cells = try memory.alloc([2]f64, outputs * count);
        const volts = try memory.alloc([2]f64, (rows + nodes) * count);
        const history = try memory.alloc(f64, count);
        for ([2][][2]f64{ cells, volts }, [2]usize{ outputs, rows + nodes }) |plane, width| for (0..count) |device| for (0..width) |column| {
            const own: f64 = @as(f64, @floatFromInt((7 * column + 13 * device) % 31)) / 31 + @as(f64, if (width == outputs and column >= 2 * sides and (column - 2 * sides) % (sides * sides) % (sides + 1) == 0) 4 else 0);
            plane[column * count + device][0] = own;
            plane[device * width + column][1] = own;
        };
        for (history, 0..) |*past, device| past.* = @floatFromInt(device % 5);
        const apart = try memory.alloc(Blocked, count);
        for (apart, 0..) |*own, device| own.* = .init(shape, .{ .first_unknown = @intCast((rows + nodes) * device), .first_field = 0, .first_state = 0, .first_cell = @intCast(outputs * device), .instance_count = 1, .batch = @intCast(device), .first_instance = @intCast(device) }, outputs, @intCast(@as(usize, one.column_count) * device), @intCast(device));
        const plane = struct {
            fn of(gpa_: std.mem.Allocator, pairs: []const [2]f64, which: usize) ![]f64 {
                const out = try gpa_.alloc(f64, pairs.len);
                for (out, pairs) |*value, pair| value.* = pair[which];
                return out;
            }
        }.of;
        const expected = try memory.alloc(f64, @as(usize, one.column_count) * count);
        const out = try memory.alloc(f64, expected.len);
        @memset(expected, 0);
        close(&.{ .blocked = &.{one}, .cells = try plane(memory, cells, 0), .out = expected, .unknowns = try plane(memory, volts, 0), .lane_count = 1, .weights = &.{2}, .history = history }, &pool);
        const closing: Closing = .{ .blocked = apart, .cells = try plane(memory, cells, 1), .out = out, .unknowns = try plane(memory, volts, 1), .lane_count = 1, .weights = &.{2}, .history = history };
        for ([_]*exec.Pool{ &crew, &pool }) |workers| {
            @memset(out, 0);
            const start = std.Io.Clock.cpu_thread.now(testing.io);
            close(&closing, workers);
            time.* = start.durationTo(std.Io.Clock.cpu_thread.now(testing.io)).nanoseconds;
            try testing.expectEqualSlices(u64, @ptrCast(expected), @ptrCast(out));
        }
    }
    errdefer std.debug.print("{d} and {d} us\n", .{ @divTrunc(spent[0], 1000), @divTrunc(spent[1], 1000) });
    try testing.expect(spent[1] < 16 * spent[0]);
}
