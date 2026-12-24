//! The nodes a transistor has inside itself, taken out of the Newton matrix
//! where it is linearised: a batch's partials, its currents and charges,
//! each lane's weight of `dq/dt` and the past of its inner nodes' charges
//! in; per instance the 4 by 4 block and the row entries that its
//! terminals give the system once its inner equations are solved for, and
//! what gives the inner nodes back, out: the entries of `blocks.zig`.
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
//! A transistor that replays keeps its partials and its line at zero volts, so its block and
//! what gives its nodes stand while it sleeps and the weight does, and its line moves with the past alone, once a step.
//! Cites: docs/DECISIONS.md DN1; the static condensation of finite elements (Wilson, 1974).
//!
//! Contents:
//! - `pub fn Closed(comptime V: type, comptime nodes: usize) type`: what one device gives, solved for its inner nodes.
//!     - `pub inline fn lag(closed: @This(), comptime F: type, stood: [directions + nodes]V) V`
//! - `pub const Closing = struct`: the planes of one closing of every element.
//! - `pub inline fn solved(comptime F: type, comptime nodes: usize, block: *[directions + nodes][directions + nodes]F.V, right: *[directions + nodes]F.V, past: F.V) Closed(F.V, nodes)`
//! - `pub inline fn slopes(comptime F: type, comptime nodes: usize, g: [directions + nodes][directions + nodes]F.V, c: [directions + nodes][directions + nodes]F.V) [2][directions][directions]F.V`
//! - `pub fn close(closing: *const Closing, pool: *exec.Pool) void`
//! - `pub fn formRange(stage: *const Stage, blocked: *const Blocked, kept: *const Kept, from: usize, end: usize, width: exec.Width) void`
//! - `pub const Kept = struct`: what a replaying batch keeps that its closing reads and says.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const blocks = @import("blocks.zig");
const Shape = @import("kept_shape.zig").Shape;
const nodes_max = @import("kept_shape.zig").nodes_max;
const sides_max = @import("kept_shape.zig").sides_max;
const Stage = @import("stage.zig").Stage;
const Blocked = blocks.Blocked;
const directions = blocks.directions;
const rows = blocks.rows;

/// The planes of one closing: every element of the blocks that have inner
/// nodes, from its staged outputs at the iterate.
pub const Closing = struct {
    /// All of a layout's; those without inner nodes are passed over.
    blocked: []const Blocked,
    cells: []const f64,
    /// The plane the entries are numbered in, which may hold `cells`.
    out: []f64,
    /// The gathered unknowns; empty where nobody asks for the inner nodes.
    unknowns: []const f64,
    lane_count: u32,
    /// Each lane's weight of `dq/dt` and its past, a value an unknown and lane; or neither, at rest.
    weights: []const f64,
    history: []const f64,
    width: exec.Width,

    fn part(closing: *const Closing, index: u32, _: u32) void {
        var left: usize = index;
        const own = for (closing.blocked) |*own| {
            const parts = closing.partsOf(own);
            if (left < parts) break own;
            left -= parts;
        } else unreachable;
        const count = @as(usize, own.instance_count) * closing.lane_count;
        const from = left * part_len;
        const nothing: [part_len]f64 = @splat(0);
        var lines: Lines = .{ .blocked = own, .from = from, .count = @min(part_len, count - from), .stride = count, .lane_count = closing.lane_count, .weights = closing.weights, .out = closing.out[@as(usize, own.first_entry) * closing.lane_count + from ..].ptr, .partials = undefined, .zero = undefined, .past = null, .volts = null };
        lines.read(closing.cells, &nothing);
        const staged = closing.cells[@as(usize, own.first_cell) * closing.lane_count + from ..];
        for (&lines.zero, [2]*const [sides_max]u8{ &own.shape.current, &own.shape.charge }) |*columns, outputs| for (columns, outputs) |*column, output| {
            column.* = if (output == Shape.absent) &nothing else staged[output * count ..].ptr;
        };
        lines.readPast(closing.history);
        if (closing.unknowns.len > 0) lines.volts = closing.unknowns[@as(usize, own.first_unknown) * closing.lane_count + from ..].ptr;
        lines.form(.at_iterate, closing.width);
    }

    fn partsOf(closing: *const Closing, blocked: *const Blocked) usize {
        return if (blocked.shape.node_count == 0) 0 else @divCeil(@as(usize, blocked.instance_count) * closing.lane_count, part_len);
    }
};

/// What a batch that replays keeps, columns of its elements: its currents and its charges at zero volts and the potentials
/// where each was evaluated, in; how far its inner nodes stand from there with the terminals where they were, out.
pub const Kept = struct { zero: [2][sides_max][]const f64, at: [sides_max][]const f64, lag: []f64 };

/// Elements a worker takes at a time.
const part_len = 256;

/// Where the currents and charges stand: at the iterate, for the rows there, or at zero volts, for the lines.
const Given = enum { at_iterate, at_zero };

/// The columns of `count` elements of one batch from element `from` on, `stride` apart in the plane of entries.
const Lines = struct {
    blocked: *const Blocked,
    from: usize,
    count: usize,
    stride: usize,
    lane_count: usize,
    weights: []const f64,
    out: [*]f64,
    /// The conductances, then the capacitances, row by column, and the currents, then the charges.
    partials: [2][sides_max][sides_max][*]const f64,
    zero: [2][sides_max][*]const f64,
    /// The past of the first inner node; the next ones a stride on.
    past: ?[*]const f64,
    /// The first unknown's volts; the next ones a stride on.
    volts: ?[*]const f64,
    kept: ?*const Kept = null,

    fn read(lines: *Lines, cells: []const f64, nothing: *const [part_len]f64) void {
        const staged = cells[@as(usize, lines.blocked.first_cell) * lines.lane_count + lines.from ..];
        const shape = &lines.blocked.shape;
        for (&lines.partials, [2]*const [sides_max][sides_max]u8{ &shape.conductance, &shape.capacitance }) |*plane, outputs| for (plane, outputs) |*row, along| for (row, along) |*column, output| {
            column.* = if (output == Shape.absent) nothing else staged[output * lines.stride ..].ptr;
        };
    }

    fn readPast(lines: *Lines, history: []const f64) void {
        if (history.len > 0) lines.past = history[@as(usize, lines.blocked.first_node) * lines.lane_count + lines.from ..].ptr;
    }

    fn form(lines: *const Lines, comptime given: Given, width: exec.Width) void {
        assert(lines.count <= part_len);
        switch (width.built()) {
            inline else => |w| switch (lines.blocked.shape.node_count) {
                inline 1...nodes_max => |nodes| {
                    const W = comptime w.lanes();
                    var element: usize = 0;
                    while (element + W <= lines.count) : (element += W) lines.one(W, nodes, given, element);
                    while (element < lines.count) : (element += 1) lines.one(1, nodes, given, element);
                },
                else => unreachable,
            },
        }
    }

    inline fn one(lines: *const Lines, comptime W: usize, comptime nodes: usize, comptime given: Given, element: usize) void {
        @setEvalBranchQuota(200_000);
        const F = core.lanes.Lanes(f64, W);
        const sides = directions + nodes;
        const weight = if (lines.weights.len == 0) F.splat(0) else blocks.laneWeights(F, lines.weights, lines.from + element);
        var block: [sides][sides]F.V = undefined;
        var right: [sides]F.V = undefined;
        inline for (0..sides) |r| {
            inline for (0..sides) |k| block[r][k] = at(F, lines.partials[0][r][k], element) + weight * at(F, lines.partials[1][r][k], element);
            right[r] = at(F, lines.zero[0][r], element) + weight * at(F, lines.zero[1][r], element);
        }
        var past = F.splat(0);
        if (lines.past) |first| inline for (0..nodes) |node| {
            const before = at(F, first + node * lines.stride, element);
            right[directions + node] += before;
            past += before;
        };
        const closed = solved(F, nodes, &block, &right, past);
        const blocked = lines.blocked;
        inline for (0..rows) |r| inline for (0..rows) |k| lines.put(F, rows * r + k, element, closed.block[r][k]);
        const first_row = if (given == .at_iterate) blocked.row_column[0] else blocked.line_column[0];
        inline for (0..directions) |r| lines.put(F, first_row + r, element, closed.row[r]);
        lines.put(F, first_row + directions, element, if (given == .at_iterate) past - ((closed.row[0] + closed.row[1]) + closed.row[2]) else past);
        inline for (0..nodes) |node| {
            var step = closed.step[node];
            if (given == .at_iterate) if (lines.volts) |volts| {
                // Back from the iterate to where every volt is zero.
                const base = at(F, volts + blocked.shape.reference * lines.stride, element);
                step -= at(F, volts + blocked.shape.unknown[directions + node] * lines.stride, element) - base;
                inline for (0..directions) |k| step -= closed.slopes[node][k] * (at(F, volts + blocked.shape.unknown[k] * lines.stride, element) - base);
            };
            lines.put(F, blocked.node_column + node, element, step);
            inline for (0..directions) |k| lines.put(F, blocked.node_column + nodes + directions * node + k, element, closed.slopes[node][k]);
        }
        if (given == .at_zero) {
            const kept = lines.kept.?;
            var stood: [sides]F.V = undefined;
            inline for (&stood, kept.at[0..sides]) |*volt, column| volt.* = F.load(column, lines.from + element);
            F.store(kept.lag, lines.from + element, closed.lag(F, stood));
        }
    }

    inline fn at(comptime F: type, column: [*]const f64, element: usize) F.V {
        return F.load(column[0 .. element + F.width], element);
    }

    inline fn put(lines: *const Lines, comptime F: type, column: usize, element: usize, value: F.V) void {
        F.store(lines.out[column * lines.stride ..][0 .. element + F.width], element, value);
    }
};

/// What one device gives, solved for its inner nodes: its block, its
/// terminals' rows and the past its reference's row has beside minus their sum, at the
/// volts its currents were given for, and per inner node its row over its pivot there and along each terminal.
pub fn Closed(comptime V: type, comptime nodes: usize) type {
    return struct {
        block: [rows][rows]V,
        row: [directions]V,
        past: V,
        step: [nodes]V,
        slopes: [nodes][directions]V,

        /// Of one closed at zero volts: the most volts an inner node is from `stood`, the potentials of
        /// all sides at an evaluation, when the terminals are there; what replay adds to every move.
        pub inline fn lag(closed: @This(), comptime F: type, stood: [directions + nodes]V) V {
            var most = F.splat(0);
            inline for (closed.step, closed.slopes, stood[directions..]) |step, along, was| {
                var off = was + step;
                inline for (along, stood[0..directions]) |slope, volt| off += slope * volt;
                // A NaN stays one, and wakes.
                most = F.select(F.cmp(.lte, @abs(off), most), most, @abs(off));
            }
            return most;
        }
    };
}

/// Solves the inner rows of a device's `block` and `right`, sides by sides, for the inner
/// nodes, and takes them out of the terminals'; `past` is the sum of the inner rows'. Leaves both spent.
pub inline fn solved(comptime F: type, comptime nodes: usize, block: *[directions + nodes][directions + nodes]F.V, right: *[directions + nodes]F.V, past: F.V) Closed(F.V, nodes) {
    const sides = directions + nodes;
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
    var closed: Closed(F.V, nodes) = undefined;
    closed.block = blocks.bordered(F, .{ block[0][0..directions].*, block[1][0..directions].*, block[2][0..directions].* });
    closed.row = right[0..directions].*;
    closed.past = past;
    inline for (0..nodes) |node| {
        closed.step[node] = right[directions + node];
        closed.slopes[node] = block[directions + node][0..directions].*;
    }
    return closed;
}

/// The conductances and the capacitances that a device's terminals show with its inner nodes
/// solved for at rest: `G_oo - G_oi G_ii^-1 G_io`, and the charge its terminals and, by the same shares, its inner nodes
/// take. `J` closed is `G + w C` of these up to the square of `w`: what the rule of replay reads, not what is solved.
pub inline fn slopes(comptime F: type, comptime nodes: usize, g: [directions + nodes][directions + nodes]F.V, c: [directions + nodes][directions + nodes]F.V) [2][directions][directions]F.V {
    const sides = directions + nodes;
    var block = g;
    var inverse: [nodes][nodes]F.V = @splat(@splat(F.splat(0)));
    inline for (0..nodes) |node| inverse[node][node] = F.splat(1);
    inline for (0..nodes) |pivot| {
        const over = F.splat(1) / block[directions + pivot][directions + pivot];
        inline for (pivot + 1..nodes) |k| block[directions + pivot][directions + k] *= over;
        inline for (0..pivot + 1) |k| inverse[pivot][k] *= over;
        inline for (0..nodes) |row| if (row != pivot) {
            const share = block[directions + row][directions + pivot];
            inline for (pivot + 1..nodes) |k| block[directions + row][directions + k] -= share * block[directions + pivot][directions + k];
            inline for (0..pivot + 1) |k| inverse[row][k] -= share * inverse[pivot][k];
        };
    }
    // The inner nodes' volts along the terminals', and the terminals' currents along the inner rows', both negated.
    var along: [nodes][directions]F.V = undefined;
    var shares: [directions][nodes]F.V = undefined;
    inline for (0..nodes) |node| inline for (0..directions) |k| {
        var volts = F.splat(0);
        var current = F.splat(0);
        inline for (0..nodes) |other| {
            volts += inverse[node][other] * g[directions + other][k];
            current += g[k][directions + other] * inverse[other][node];
        }
        along[node][k] = volts;
        shares[k][node] = current;
    };
    var closed: [2][directions][directions]F.V = undefined;
    inline for (0..directions) |k| {
        var charges: [sides]F.V = undefined;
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
/// The bytes depend neither on the width nor on the workers.
pub fn close(closing: *const Closing, pool: *exec.Pool) void {
    assert(closing.weights.len == 0 or closing.weights.len == closing.lane_count);
    var parts: usize = 0;
    for (closing.blocked) |*own| parts += closing.partsOf(own);
    if (parts > 0) pool.run(@intCast(parts), closing, Closing.part);
}

/// Forms the block, the line and what gives the inner nodes of elements `from .. end`, at most 256, of `blocked`
/// from their staged partials and what is `kept` of them, at the weight and with the past that `stage` was told of (`Stage.expect`).
pub fn formRange(stage: *const Stage, blocked: *const Blocked, kept: *const Kept, from: usize, end: usize, width: exec.Width) void {
    const nothing: [part_len]f64 = @splat(0);
    const stride = @as(usize, blocked.instance_count) * stage.lane_count;
    var lines: Lines = .{ .blocked = blocked, .from = from, .count = end - from, .stride = stride, .lane_count = stage.lane_count, .weights = stage.expected_weights, .out = blocked.entries(stage, 0, from).?, .partials = undefined, .zero = undefined, .past = null, .volts = null, .kept = kept };
    lines.read(stage.cells, &nothing);
    for (&lines.zero, kept.zero, 0..) |*columns, plane, which| for (columns, plane, 0..) |*column, values, side| {
        const output = if (which == 0) blocked.shape.current[side] else blocked.shape.charge[side];
        column.* = if (output == Shape.absent) &nothing else values[from..].ptr;
    };
    lines.readPast(stage.expected_history);
    lines.form(.at_zero, width);
}

// ---- tests ----

const testing = std.testing;

test "a closed device's block, rows and inner volts are those of its whole system solved as it stands" {
    // Oracle: a dense elimination with row pivots, written here, of the whole system.
    // A made-up batch of 11 instances in three lanes, two inner nodes each, every output there; the
    // outer rows get a random matrix and right-hand side beside the device's, and both systems must
    // give the terminals and the inner nodes the same step. The bytes are the same at every width and worker count.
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
    var shape: Shape = .{ .unknown = @splat(Shape.absent), .reference = 2, .node_count = nodes, .current = @splat(Shape.absent), .charge = @splat(Shape.absent), .conductance = @splat(@splat(Shape.absent)), .capacitance = @splat(@splat(Shape.absent)) };
    shape.unknown[0..sides].* = .{ 0, 1, 3, 4, 5 };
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
    const blocked: Blocked = .init(shape, .{ .first_unknown = 0, .first_field = 0, .first_state = 0, .first_cell = 0, .instance_count = instances, .batch = 0 }, 0, first_node);
    const weights = [lanes]f64{ 0.5, 2, 1 };
    var history: [(first_node + nodes * instances) * lanes]f64 = undefined;
    for (&history) |*past| past.* = random.float(f64);
    var volts: [(sides + 1) * count]f64 = undefined;
    for (&volts) |*volt| volt.* = random.float(f64);
    const out = try gpa.alloc(f64, 2 * @as(usize, blocked.column_count) * count);
    defer gpa.free(out);
    @memset(out, 0);
    const again = out[out.len / 2 ..];
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var crew: exec.Pool = try .init(gpa, testing.io, 3);
    defer crew.deinit(gpa);
    var closing: Closing = .{ .blocked = &.{blocked}, .cells = cells, .out = out[0..again.len], .unknowns = &volts, .lane_count = lanes, .weights = &weights, .history = &history, .width = .w1 };
    close(&closing, &pool);
    closing.out = again;
    closing.width = .w4;
    close(&closing, &crew);
    try testing.expectEqualSlices(u64, @ptrCast(out[0..again.len]), @ptrCast(again));

    const Entry = struct {
        fn of(plane: []const f64, column: usize, element: usize) f64 {
            return plane[column * count + element];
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
                small[row][column] = beside + Entry.of(out, blocked.column[row][column], element);
            }
            const beside = random.float(f64);
            whole[row][sides] += beside;
            small[row][directions] = beside - Entry.of(out, blocked.row_column[row], element);
        }
        const want = dense(sides, &whole);
        const got = dense(directions, &small);
        for (got, want[0..directions]) |value, expected| try testing.expectApproxEqAbs(expected, value, 1e-12);
        var into = reference[sides];
        for (reference[0..sides], want) |slope, step| into += slope * step;
        var closed_into = Entry.of(out, blocked.row_column[directions], element);
        for (want[0..directions], 0..) |step, column| closed_into += Entry.of(out, blocked.column[directions][column], element) * step;
        try testing.expectApproxEqAbs(into, closed_into, 1e-11);
        const base = Entry.of(&volts, shape.reference, element);
        for (0..nodes) |node| {
            var after = -Entry.of(out, blocked.node_column + node, element);
            for (got, 0..) |step, column| after -= Entry.of(out, blocked.node_column + nodes + directions * node + column, element) * (Entry.of(&volts, shape.unknown[column], element) - base + step);
            try testing.expectApproxEqAbs(Entry.of(&volts, shape.unknown[directions + node], element) - base + want[directions + node], after, 1e-12);
        }
        // The block's reference row and column are minus the others' sums.
        for (0..rows) |line| {
            var sums: [2]f64 = @splat(0);
            for (0..rows) |other| {
                sums[0] += Entry.of(out, blocked.column[line][other], element);
                sums[1] += Entry.of(out, blocked.column[other][line], element);
            }
            for (sums) |sum| try testing.expectApproxEqAbs(@as(f64, 0), sum, 1e-13);
        }
    }
}

test "what a closed device's terminals show of its conductances and capacitances is its closed matrix's value and slope at rest" {
    // Oracle: the closed matrix itself at no weight and at a small one of either sign, whose
    // difference over twice the weight is its slope up to the weight's square. Random devices with three inner nodes.
    var random_state: std.Random.DefaultPrng = .init(0xd3);
    const random = random_state.random();
    const F = core.lanes.Lanes(f64, 1);
    const nodes = 3;
    const sides = directions + nodes;
    for (0..200) |_| {
        var planes: [2][sides][sides]f64 = undefined;
        for (&planes) |*plane| for (plane, 0..) |*row, r| for (row, 0..) |*value, k| {
            value.* = random.float(f64) - 0.5 + @as(f64, if (r == k) 4 else 0);
        };
        const shown = slopes(F, nodes, planes[0], planes[1]);
        const small = 1e-5;
        var at: [3][rows][rows]f64 = undefined;
        for (&at, [3]f64{ 0, -small, small }) |*block, weight| {
            var whole: [sides][sides]f64 = undefined;
            for (&whole, planes[0], planes[1]) |*row, g, c| for (row, g, c) |*value, conductance, capacitance| {
                value.* = conductance + weight * capacitance;
            };
            var right: [sides]f64 = @splat(0);
            block.* = solved(F, nodes, &whole, &right, 0).block;
        }
        for (0..directions) |r| for (0..directions) |k| {
            try testing.expectApproxEqAbs(at[0][r][k], shown[0][r][k], 1e-13);
            try testing.expectApproxEqAbs((at[2][r][k] - at[1][r][k]) / (2 * small), shown[1][r][k], 1e-8);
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
