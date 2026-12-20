//! The solver rows of a card: generated matrices in; the latency of one
//! dependent step of the replay, the price of one multiply-subtract pair of
//! one lane in a saturated batched replay, and one factor call timed on the
//! card and on the host out. Every number is the core's own `lu_replay` and
//! `lu_replay_solve` entries against its own host replay.
//! Cites: build brief 4.9 (pair-lane price per kernel form, chain-step
//! latency, LU rows per F/n class) and 2.6 (round 4's stand-in figures for
//! the same quantities); docs/REQUESTS.md request 18.
//!
//! Contents:
//! - `pub const Sizes = struct`: the matrices and lane counts timed.
//! - `pub fn chainStep(gpa: Allocator, io: std.Io, ordinal: u32, sizes: Sizes, repeats: u32) !Known(f64)`
//! - `pub fn pairLane(gpa: Allocator, io: std.Io, ordinal: u32, sizes: Sizes, repeats: u32) !PairRow`
//! - `pub fn factorRows(gpa: Allocator, arena: Allocator, io: std.Io, ordinal: u32, sizes: Sizes, repeats: u32) ![]const FactorRow`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const solver = @import("solver");
const plan = @import("plan");
const timing = @import("../timing.zig");
const problems = @import("../problems.zig");
const host_rows = @import("../host.zig");
const machine = plan.machine;
const Known = machine.Known;
const PairRow = machine.PairRow;
const FactorRow = machine.FactorRow;
const sparse_lu = solver.linear.sparse_lu;

/// The matrices and lane counts the solver rows are timed on.
pub const Sizes = struct {
    /// Two path lengths: the chain step is the slope between them.
    chain: [2]u32,
    /// The side of the grid the pair-lane price is timed on, and two lane
    /// counts past the knee: the price is the slope between them.
    pair_side: u32,
    pair_lanes: [2]u32,
    /// The grids (thick under nested dissection) and paths (thin) of the factor rows.
    factor_sides: []const u32,
    factor_paths: []const u32,
};

const Replay = exec.EntryLaunch("lu_replay", sparse_lu.lu_replay, .cuda);
const Solve = exec.EntryLaunch("lu_replay_solve", sparse_lu.lu_replay_solve, .cuda);
const Column = exec.DeviceColumn(.cuda, f64);
const Indices = exec.DeviceColumn(.cuda, u32);

/// A symbolic factor's frozen tables and one batch's planes on the card,
/// with the host copies a timed call uploads again.
const Tables = struct {
    gpa: Allocator,
    symbolic: *const sparse_lu.Symbolic,
    lane_count: u32,
    values_host: []f64,
    rhs_host: []f64,
    /// The tables `lu_replay` and `lu_replay_solve` read, in `table_names` order.
    indices: [table_names.len]Indices,
    values: Column,
    lower: Column,
    upper: Column,
    diagonal: Column,
    work: Column,
    estimates: Column,
    rhs: Column,
    failed: Indices,
    replay: Replay,
    solve: Solve,

    const table_names = [_][]const u8{
        "column_starts", "column_of_step", "step_of_slot", "steps_by_level",
        "lower_starts",  "lower_steps",    "upper_starts", "upper_steps",
        "step_of_row",
    };

    fn init(gpa: Allocator, ordinal: u32, symbolic: *const sparse_lu.Symbolic, pattern: core.pattern.Pattern, lane_count: u32) !Tables {
        const n: usize = symbolic.n;
        const values_host = try problems.values(gpa, pattern, lane_count, 0x7ab1);
        errdefer gpa.free(values_host);
        const rhs_host = try gpa.alloc(f64, n * lane_count);
        errdefer gpa.free(rhs_host);
        @memset(rhs_host, 1);
        var tables: Tables = undefined;
        tables.gpa = gpa;
        tables.symbolic = symbolic;
        tables.lane_count = lane_count;
        tables.values_host = values_host;
        tables.rhs_host = rhs_host;
        tables.replay = try .init(ordinal);
        errdefer tables.replay.deinit();
        tables.solve = try .init(ordinal);
        errdefer tables.solve.deinit();
        inline for (&tables.indices, table_names) |*column, name| column.* = try .alloc(ordinal, @max(1, @field(symbolic, name).len));
        const lanes: usize = lane_count;
        tables.values = try .alloc(ordinal, values_host.len);
        tables.lower = try .alloc(ordinal, @max(1, symbolic.lower_steps.len * lanes));
        tables.upper = try .alloc(ordinal, @max(1, symbolic.upper_steps.len * lanes));
        tables.diagonal = try .alloc(ordinal, n * lanes);
        tables.work = try .alloc(ordinal, n * lanes);
        tables.estimates = try .alloc(ordinal, 2 * lanes);
        tables.rhs = try .alloc(ordinal, n * lanes);
        tables.failed = try .alloc(ordinal, lanes);
        const zeros = try gpa.alloc(f64, n * lanes);
        defer gpa.free(zeros);
        @memset(zeros, 0);
        try tables.work.upload(zeros);
        try tables.upload();
        try tables.values.upload(values_host);
        return tables;
    }

    fn deinit(tables: *Tables) void {
        for (&tables.indices) |*column| column.free();
        inline for (.{ "values", "lower", "upper", "diagonal", "work", "estimates", "rhs", "failed" }) |name| @field(tables, name).free();
        tables.replay.deinit();
        tables.solve.deinit();
        tables.gpa.free(tables.values_host);
        tables.gpa.free(tables.rhs_host);
        tables.* = undefined;
    }

    /// Copies the frozen tables to the card. A table of no entries keeps its placeholder.
    fn upload(tables: *Tables) exec.Error!void {
        inline for (&tables.indices, table_names) |*column, name| {
            const table: []const u32 = @field(tables.symbolic, name);
            if (table.len > 0) try column.upload(table);
        }
    }

    fn refactor(tables: *Tables) exec.Error!void {
        const t = &tables.indices;
        try tables.replay.run(.{
            &t[0],             &t[1],          &t[2],           &t[3],          &t[4],              &t[5],
            &t[6],             &t[7],          &tables.values,  &tables.lower,  &tables.upper,      &tables.diagonal,
            &tables.work,      &tables.estimates, &tables.failed, tables.lane_count, tables.symbolic.n, host_rows.pivoting.relative,
            host_rows.pivoting.absolute,
        });
    }

    fn solveLanes(tables: *Tables) exec.Error!void {
        const t = &tables.indices;
        try tables.solve.run(.{
            &t[1],          &t[8],         &t[4],             &t[5],           &t[6],
            &t[7],          &tables.lower, &tables.upper,     &tables.diagonal, &tables.work,
            &tables.rhs,    tables.lane_count, tables.symbolic.n,
        });
    }

    /// One refactor of every lane on the card, launched and waited for.
    fn timeRefactor(tables: *Tables, io: std.Io, repeats: u32) !timing.Timed {
        return timing.time(io, repeats, tables, struct {
            fn run(on_card: *Tables) exec.Error!void {
                try on_card.refactor();
                try on_card.replay.synchronize();
            }
        }.run);
    }

    /// The upload of the frozen tables.
    fn timeBuild(tables: *Tables, io: std.Io, repeats: u32) !timing.Timed {
        return timing.time(io, repeats, tables, struct {
            fn run(on_card: *Tables) exec.Error!void {
                try on_card.upload();
            }
        }.run);
    }

    /// One factor call: the values up, the refactor, the right-hand side
    /// up, both solves, the solution down.
    fn timeCall(tables: *Tables, io: std.Io, repeats: u32) !timing.Timed {
        return timing.time(io, repeats, tables, struct {
            fn run(on_card: *Tables) exec.Error!void {
                try on_card.values.upload(on_card.values_host);
                try on_card.refactor();
                try on_card.rhs.upload(on_card.rhs_host);
                try on_card.solveLanes();
                try on_card.rhs.download(on_card.rhs_host);
            }
        }.run);
    }
};

/// The latency of one dependent step of the replay on the card: one lane
/// of a path in its own order, where every step waits on the one before,
/// at two lengths; the slope between them, so the launch drops out.
pub fn chainStep(gpa: Allocator, io: std.Io, ordinal: u32, sizes: Sizes, repeats: u32) !Known(f64) {
    assert(sizes.chain[0] < sizes.chain[1]);
    var times: [2]timing.Timed = undefined;
    for (sizes.chain, &times) |n, *timed| {
        var line = try problems.path(gpa, n);
        defer line.deinit(gpa);
        var symbolic = try sparse_lu.Symbolic.init(gpa, line.pattern, .natural);
        defer symbolic.deinit(gpa);
        assert(symbolic.counts.depth + 1 >= n);
        var tables: Tables = try .init(gpa, ordinal, &symbolic, line.pattern, 1);
        defer tables.deinit();
        timed.* = try tables.timeRefactor(io, repeats);
    }
    const steps: f64 = @floatFromInt(sizes.chain[1] - sizes.chain[0]);
    const step = (times[1].nanoseconds - times[0].nanoseconds) / steps * 1e-3;
    assert(std.math.isFinite(step));
    return .{ .value = @max(step, std.math.floatMin(f64)), .evidence = .measured, .sample = times[1].sample };
}

/// The price of one multiply-subtract pair of one lane in a saturated
/// replay: a grid's refactor at two lane counts, the slope between them
/// over its pairs, in the kernel form this build's replay has.
pub fn pairLane(gpa: Allocator, io: std.Io, ordinal: u32, sizes: Sizes, repeats: u32) !PairRow {
    assert(sizes.pair_lanes[0] < sizes.pair_lanes[1]);
    var square = try problems.grid(gpa, sizes.pair_side);
    defer square.deinit(gpa);
    var symbolic = try sparse_lu.Symbolic.init(gpa, square.pattern, .nested_dissection);
    defer symbolic.deinit(gpa);
    var times: [2]timing.Timed = undefined;
    for (sizes.pair_lanes, &times) |lanes, *timed| {
        var tables: Tables = try .init(gpa, ordinal, &symbolic, square.pattern, lanes);
        defer tables.deinit();
        timed.* = try tables.timeRefactor(io, repeats);
    }
    const pair_lanes: f64 = @floatFromInt(@as(u64, sizes.pair_lanes[1] - sizes.pair_lanes[0]) * symbolic.counts.pairs);
    const picoseconds = (times[1].nanoseconds - times[0].nanoseconds) / pair_lanes * 1e3;
    return .{ .form = plan.cost.factor_kernel_form, .picoseconds = @max(picoseconds, std.math.floatMin(f64)), .evidence = .measured, .sample = times[1].sample };
}

/// One factor of each grid and each path, one lane: on the host a replay
/// and both solves on one thread at width 1; on the card one call from the
/// values' upload to the solution's download; and the upload of the frozen
/// tables, what moving a pivot epoch to the card costs once.
pub fn factorRows(gpa: Allocator, arena: Allocator, io: std.Io, ordinal: u32, sizes: Sizes, repeats: u32) ![]const FactorRow {
    const rows = try arena.alloc(FactorRow, sizes.factor_sides.len + sizes.factor_paths.len);
    var pool: exec.Pool = try .init(gpa, io, 1);
    defer pool.deinit(gpa);
    for (rows, 0..) |*row, index| {
        const thick = index < sizes.factor_sides.len;
        var matrix = if (thick) try problems.grid(gpa, sizes.factor_sides[index]) else try problems.path(gpa, sizes.factor_paths[index - sizes.factor_sides.len]);
        defer matrix.deinit(gpa);
        var symbolic = try sparse_lu.Symbolic.init(gpa, matrix.pattern, if (thick) .nested_dissection else .natural);
        defer symbolic.deinit(gpa);
        const on_host = try hostCall(gpa, io, &symbolic, matrix.pattern, &pool, repeats);
        var tables: Tables = try .init(gpa, ordinal, &symbolic, matrix.pattern, 1);
        defer tables.deinit();
        const build = try tables.timeBuild(io, repeats);
        const call = try tables.timeCall(io, repeats);
        row.* = .{
            .unknowns = symbolic.n,
            .pairs = symbolic.counts.pairs,
            .host_microseconds = on_host.nanoseconds * 1e-3,
            .card_microseconds = call.nanoseconds * 1e-3,
            .build_microseconds = build.nanoseconds * 1e-3,
            .evidence = .measured,
            .sample = call.sample,
        };
    }
    return rows;
}

// ---- private ----

/// One lane's replay and both solves on the host, timed.
fn hostCall(gpa: Allocator, io: std.Io, symbolic: *const sparse_lu.Symbolic, pattern: core.pattern.Pattern, pool: *exec.Pool, repeats: u32) !timing.Timed {
    const values = try problems.values(gpa, pattern, 1, 0xca11);
    defer gpa.free(values);
    const rhs = try gpa.alloc(f64, symbolic.n);
    defer gpa.free(rhs);
    var numeric: sparse_lu.Numeric = try .init(gpa, 1);
    defer numeric.deinit(gpa);
    const Call = struct {
        gpa: Allocator,
        symbolic: *const sparse_lu.Symbolic,
        numeric: *sparse_lu.Numeric,
        values: []const f64,
        rhs: []f64,
        pool: *exec.Pool,
        fn run(call: *const @This()) Allocator.Error!void {
            _ = try sparse_lu.factor(call.symbolic, call.numeric, call.values, host_rows.pivoting, call.gpa, call.pool, .w1);
            @memset(call.rhs, 1);
            sparse_lu.solve(call.numeric, call.rhs, call.pool, .w1);
        }
    };
    const call: Call = .{ .gpa = gpa, .symbolic = symbolic, .numeric = &numeric, .values = values, .rhs = rhs, .pool = pool };
    return timing.time(io, repeats, &call, Call.run);
}
