//! The core's exact factor and solve behind a C interface, for a-timed: its thin factor in lanes (`lanes.zig`) and its
//! thick one by columns and tiles (`tile.zig`), one matrix, one thread. The matrix comes by rows, columns ascending.
//!
//! `exact_new(n, starts, columns, kind, counts)`: kind 0 lanes, 1 columns and tiles on the order with fewer products (minimum
//! degree or nested dissection). Null when the pattern has no such plan. counts: products (0) or vector operations (kind
//! 0), entries of L + U, levels, share of the products in tiles, 1 for nested dissection. It wants the core of 4a8c04c9 or
//! before, which had one (DECISIONS OR3).
const std = @import("std");
const core = @import("core");
const solver = @import("solver");
const sparse_lu = solver.linear.sparse_lu;
const Lanes = core.lanes.Lanes;
const lanes = sparse_lu.row_lanes;
const gpa = std.heap.c_allocator;
const width = sparse_lu.front.tileWidth(f64);
const TilePlan = sparse_lu.tile.Plan(width);

const Thick = struct {
    symbolic: sparse_lu.Symbolic,
    plan: TilePlan,
    lower: []f64,
    upper: []f64,
    diagonal: []f64,
    work: []f64,
    tile: []f64,
};
const Thin = struct { plan: lanes.Plan(lanes.host_width), numeric: lanes.Numeric(lanes.host_width) };

const Exact = struct {
    entry_of_slot: []u32,
    values: []f64,
    form: union(enum) { thin: Thin, thick: Thick },
};

export fn exact_new(n: u32, starts: [*]const u32, columns: [*]const u32, kind: c_int, counts: *[5]f64) ?*Exact {
    return make(n, starts[0 .. n + 1], columns[0..starts[n]], kind, counts) catch null;
}

fn make(n: u32, starts: []const u32, columns: []const u32, kind: c_int, counts: *[5]f64) !*Exact {
    const by_column = try gpa.alloc(u32, n + 1);
    @memset(by_column, 0);
    for (columns) |c| by_column[c + 1] += 1;
    for (1..n + 1) |c| by_column[c] += by_column[c - 1];
    const filled = try gpa.dupe(u32, by_column[0..n]);
    defer gpa.free(filled);
    const rows = try gpa.alloc(u32, columns.len);
    const exact = try gpa.create(Exact);
    exact.entry_of_slot = try gpa.alloc(u32, columns.len);
    exact.values = try gpa.alloc(f64, columns.len);
    for (0..n) |r| for (starts[r]..starts[r + 1]) |entry| {
        const slot = filled[columns[entry]];
        filled[columns[entry]] += 1;
        rows[slot] = @intCast(r);
        exact.entry_of_slot[slot] = @intCast(entry);
    };
    const pattern: core.pattern.Pattern = .{ .column_starts = by_column, .row_of = @ptrCast(rows) };
    if (kind == 0) {
        const plan: lanes.Plan(lanes.host_width) = try .init(gpa, pattern);
        exact.form = .{ .thin = .{ .plan = plan, .numeric = undefined } };
        exact.form.thin.numeric = try .init(gpa, &exact.form.thin.plan);
        counts.* = .{ @floatFromInt(plan.counts.operations), @floatFromInt(plan.counts.values), @floatFromInt(plan.counts.levels), @as(f64, @floatFromInt(plan.counts.rows_in_lanes)) / @as(f64, @floatFromInt(n)), 0 };
        return exact;
    }
    var symbolic: sparse_lu.Symbolic = try .init(gpa, pattern, .minimum_degree);
    var other: sparse_lu.Symbolic = try .init(gpa, pattern, .nested_dissection);
    const nested = other.counts.pairs < symbolic.counts.pairs;
    if (nested) std.mem.swap(sparse_lu.Symbolic, &symbolic, &other);
    other.deinit(gpa);
    exact.form = .{ .thick = .{
        .symbolic = symbolic,
        .plan = undefined,
        .lower = try gpa.alloc(f64, symbolic.lower_steps.len),
        .upper = try gpa.alloc(f64, symbolic.upper_steps.len),
        .diagonal = try gpa.alloc(f64, n),
        .work = try gpa.alloc(f64, n),
        .tile = try gpa.alloc(f64, @as(usize, n) * width),
    } };
    const thick = &exact.form.thick;
    thick.plan = try .init(gpa, &thick.symbolic, sparse_lu.tile.lane_use_min);
    const pairs: f64 = @floatFromInt(symbolic.counts.pairs);
    counts.* = .{ pairs, @floatFromInt(symbolic.counts.nonzeros), @floatFromInt(symbolic.counts.depth), @as(f64, @floatFromInt(thick.plan.tiled_pairs)) / @max(pairs, 1), if (nested) 1 else 0 };
    return exact;
}

/// The core's nested dissection of a symmetric pattern: `elimination[k]` is the unknown eliminated at step k. False: no memory.
export fn exact_order(n: u32, starts: [*]const u32, columns: [*]const u32, elimination: [*]u32) bool {
    sparse_lu.nested_dissection.order(gpa, starts[0 .. n + 1], columns[0..starts[n]], elimination[0..n]) catch return false;
    return true;
}

/// `values` in the caller's order. False: a pivot failed the core's test, the factor is not to be used.
export fn exact_factor(exact: *Exact, values: [*]const f64) bool {
    for (exact.values, exact.entry_of_slot) |*value, entry| value.* = values[entry];
    switch (exact.form) {
        .thin => |*thin| return thin.numeric.factor(&thin.plan, exact.values, 1e-13, null),
        .thick => |*thick| {
            var condition: [1]f64 = undefined;
            var growth: [1]f64 = undefined;
            const planes = .{ .lower = thick.lower, .upper = thick.upper, .diagonal = thick.diagonal, .work = thick.work, .tile = thick.tile };
            return !sparse_lu.tile.refactor(f64, width, &thick.symbolic, &thick.plan, exact.values, planes, &condition, &growth, 1e-3, 1e-13);
        },
    }
}

/// `y` holds the right side and receives the solution.
export fn exact_solve(exact: *Exact, y: [*]f64) void {
    switch (exact.form) {
        .thin => |*thin| thin.numeric.solve(&thin.plan, y[0..thin.plan.n], null),
        .thick => |*thick| {
            const n: usize = thick.symbolic.n;
            const planes = .{ .lower = thick.lower, .upper = thick.upper, .diagonal = thick.diagonal, .work = thick.work };
            sparse_lu.solveLanes(Lanes(f64, 1), &thick.symbolic, planes, y[0..n], n, 1, 0);
        },
    }
}
