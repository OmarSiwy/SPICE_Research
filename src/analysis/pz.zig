//! Pole-zero analysis: a circuit, one parameter row per lane (an operating
//! point, an input, a source or a current between two nodes, and an output unknown) and the accuracy options
//! in; per lane the poles of the linearised circuit and the zeros of the
//! transfer function from the input to the output out, or one of the two. Poles are the
//! finite `s` with `det(G + sC) = 0`, in which no input has a say; zeros those of the pencil bordered
//! by the input's rows and the output, `[G + sC, -b; e_out^T, 0]`,
//! where the input is free and the output held at zero. Both are solved
//! block by block of the pencil, a small block dense and a large one by a
//! sparse factor (`eigen.pencil`). Every root is given, of any
//! circuit; a row that asks is given the `Params.nearest` poles and zeros
//! nearest `Params.around`, and its result's name says so, as it does where
//! the determinant counts a root that was not found. The infinite eigenvalues a singular `C` leaves (the algebraic
//! rows) are eliminated, and a root that may be rounding's is named (docs/DECISIONS.md SS15). The batch's spine: its lanes gathered (`schedule`); `G` and `C`
//! at the operating points (`evaluate`, `stamp_linear`, `assemble`); the
//! pencils solved (`factor`); the rows (`output`).
//! Cites: circuit-sim-by-hand `analyses/04-ac-polezero-sparameters.md`
//! section 2 (poles of `(G, C)`, the infinite ones discarded, QZ rather
//! than SPICE3's Muller search) and section 6 (dense: small circuits only);
//! ngspice 44 manual 15.3.6 (`.pz`); build brief 4.5.
//!
//! Contents:
//! - `pub const name`, `pub const requires`, `pub const family`
//! - `pub const sums_wires`: that its matrix may have the sums of wires.
//! - `pub const iterations_estimate`: no Newton iteration.
//! - `pub const SourceId`: a voltage source of the circuit, by table row.
//! - `pub const Context`: what one lane batch runs on (`small_signal`).
//! - `pub const Wants = enum`: which roots are asked for.
//! - `pub const Params = struct`: one pole-zero analysis.
//! - `pub fn depends(params: Params) registry.analysis.Prerequisites`
//! - `pub fn run(gpa: Allocator, context: Context(technique), lanes: registry.analysis.Lanes, table: []const Params, outcome: registry.analysis.Outcome) Allocator.Error!void`
//! - `pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const assembly = @import("assembly");
const technique = @import("technique");
const registry = @import("registry");
const small_signal = @import("small_signal");
const laneIndex = core.lanes.laneIndex;
const dense_eigen = @import("eigen").dense_eigen;
const pencil = @import("eigen").pencil;
const Circuit = core.circuit.Circuit;

/// The name a user asks for.
pub const name = "pz";

/// R1 and R2 (`G` and `C` as the devices' Jacobians), as A04's box states
/// them for poles; the eigensolvers make their own factors.
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .analytic_jacobians });

/// The lane family the planner prices a batch as: small-signal.
pub const family = .frequency;

/// Its rows may stand on a matrix with the sums of weakly held wires in some of its own (`technique.Wires`).
pub const sums_wires = true;

/// No Newton iteration: two eigenproblems.
pub const iterations_estimate = 0;

/// A voltage source of the circuit: a row of its source table.
pub const SourceId = core.Handle("voltage_source");

/// What one lane batch runs on.
pub const Context = small_signal.Context;

/// Which roots are asked for; the others are not searched.
pub const Wants = enum { both, poles, zeros };

/// One pole-zero analysis. Poles alone are the circuit's, and need neither input nor output.
pub const Params = struct {
    /// The row of the session's `op` table it linearises at.
    operating_point: u32 = 0,
    wants: Wants = .both,
    /// The input source of the transfer function whose zeros are asked for; `.none` where the input is a current.
    source: SourceId = .none,
    /// The node that such a current enters and the one it leaves; `.none` for ground.
    current: [2]core.UnknownId = @splat(.none),
    /// Its output: a node voltage or a branch current.
    output: core.UnknownId = .none,
    /// The node its volts are measured against; `.none` for ground.
    against: core.UnknownId = .none,
    /// How many poles and how many zeros are given, a conjugate pair never
    /// cut; null for all of them. Fewer are given where there are no more.
    nearest: ?u32 = null,
    /// The real point they are the nearest to, in radians a second.
    around: f64 = 0,
};

/// The roots in doubt that a plot's name names.
const doubted_max = 8;

/// In the place of the number of poles or zeros whose search does not converge, and of their count where nobody can count them.
const unsettled = -1;

/// What stands before the roots in a waveform, of the poles and of the zeros: how many are given, how many there are, and the sizes between
/// which the two differ, the larger 0 where they do not.
const Head = extern struct { given: f64 = 0, counted: f64 = 0, least: f64 = 0, most: f64 = 0 };
const head = 2 * @divExact(@sizeOf(Head), @sizeOf(f64));

/// A complex number.
const Complex = std.math.Complex(f64);

/// A pole-zero analysis needs its operating point first.
pub fn depends(params: Params) registry.analysis.Prerequisites {
    return .{ .analyses = .{ "op", "", "", "" }, .params = .{ params.operating_point, 0, 0, 0 }, .count = 1 };
}

/// Runs one lane batch of pole-zero analyses on `technique`: lane `l` is
/// session row `lanes.rows[l]` at its row of `table`. Writes into that
/// row's waveform a `Head` of the poles and one of the zeros, then each pole and each zero as a real and an imaginary part and whether it is in doubt. The poles stand whatever
/// the zeros do: a zeros' pencil that is singular is a transfer function
/// that vanishes for every `s`, which has no zeros, and one whose iteration
/// does not converge, or that finds none of those there are, fails the lane with its poles written. A lane whose poles'
/// search does not converge does not converge either. Where one of the two is not found, `unsettled` stands in the place of its count. Allocates its
/// planes from `gpa` and frees them before it returns. Errors:
/// `OutOfMemory`. Asserts sources and outputs of the circuit.
pub fn run(
    gpa: Allocator,
    context: Context(technique),
    lanes: registry.analysis.Lanes,
    table: []const Params,
    outcome: registry.analysis.Outcome,
) Allocator.Error!void {
    const T = technique;
    const site = context.site;
    const count = lanes.count();
    const system = context.system;
    const n: usize = system.unknown_count;
    assert(outcome.waveforms.len == outcome.converged.len);

    var linearized: small_signal.Linearized(T) = try .at(gpa, context, lanes, outcome, .moves);
    defer linearized.deinit(gpa);

    const solved = probe.begin(site.io, site.ledger);
    for (lanes.rows, 0..) |session_row, lane| {
        const row = table[lanes.parameterRow(lane)];
        assert(row.wants == .poles or row.output.index() < n);
        assert(row.source == .none or row.source.index() < system.source_rows.len);
        assert(row.wants == .poles or row.source != .none or row.current[0] != row.current[1]);
        outcome.iterations[session_row.index()] = 0;
        outcome.converged[session_row.index()] = try rootsOf(T, gpa, context, &linearized, lane, count, row, &outcome.waveforms[session_row.index()].points);
    }
    const dense = @min(n + 1, dense_eigen.unknowns_max);
    probe.end(solved, site.io, site.ledger, site.worker, site.query, .factor, @as(u64, count) * 2 * (n + 1) * dense * dense);
}

/// The result of one pole-zero analysis: one complex point holding
/// `pole(1)`, `pole(2)`, ... then `zero(1)`, ..., as ngspice names them;
/// no point when it found neither, under one column named `pole(1)`, or `zero(1)` where zeros alone were asked for, since
/// a table without a column is none. The plot's name tells the ones that rounding may have made, and why poles or zeros were not found. Copies the roots into `arena`.
/// Asserts the counts `run` wrote.
pub fn publish(arena: Allocator, circuit: *const Circuit, params: Params, points: []const f64, names: []const []const u8) Allocator.Error!core.Result {
    _ = names;
    const heads: [2]Head = if (points.len == 0) @splat(.{}) else @as(*const [2]Head, @ptrCast(points[0..head])).*;
    const poles: usize = @intFromFloat(@max(0, heads[0].given));
    const zeros: usize = @intFromFloat(@max(0, heads[1].given));
    var missed: std.ArrayList(u8) = .empty;
    for (heads, [_][]const u8{ "poles", "zeros" }) |own, what| {
        if (own.given < 0) try missed.print(arena, " (the {s} are not found: their search does not converge)", .{what});
        if (own.most == 0) continue;
        if (params.nearest == null and own.counted == own.given) try missed.print(arena, " ({d} {s} are given and counted, but the determinant has some elsewhere", .{ own.given, what }) else if (params.nearest == null and own.counted >= 0) try missed.print(arena, " ({d} {s} are given and {d} are counted: they differ", .{ own.given, what, own.counted }) else try missed.print(arena, " (the {s} may not be all", .{what});
        try missed.print(arena, " between {e:.0} and {e:.0} rad/s)", .{ own.least, own.most });
    }
    if (poles + zeros == 0) return .{ .plotname = try std.mem.concat(arena, u8, &.{ "Pole-Zero Analysis", missed.items }), .varnames = if (params.wants == .zeros) &.{"zero(1)"} else &.{"pole(1)"}, .is_complex = true, .npoints = 0, .data = &.{} };
    _ = circuit;
    assert(points.len == head + 3 * (poles + zeros));
    const varnames = try arena.alloc([]const u8, poles + zeros);
    for (varnames[0..poles], 1..) |*varname, k| varname.* = try std.fmt.allocPrint(arena, "pole({d})", .{k});
    for (varnames[poles..], 1..) |*varname, k| varname.* = try std.fmt.allocPrint(arena, "zero({d})", .{k});
    const data = try arena.alloc(f64, 2 * (poles + zeros));
    var doubts: std.ArrayList(u8) = .empty;
    var doubted: usize = 0;
    for (varnames, 0..) |varname, k| {
        const root = points[head + 3 * k ..][0..3];
        data[2 * k ..][0..2].* = root[0..2].*;
        if (root[2] == 0) continue;
        if (doubted < doubted_max) try doubts.print(arena, "{s}{s}", .{ if (doubted == 0) " (in doubt, for rounding may have made them: " else ", ", varname });
        doubted += 1;
    }
    if (doubted > doubted_max) try doubts.print(arena, " and {d} more", .{doubted - doubted_max});
    if (doubts.items.len > 0) try doubts.append(arena, ')');
    try doubts.appendSlice(arena, missed.items);
    const plotname = if (params.nearest == null) try std.fmt.allocPrint(arena, "Pole-Zero Analysis{s}", .{doubts.items}) else switch (params.wants) {
        .both => try std.fmt.allocPrint(arena, "Pole-Zero Analysis (the {d} poles and {d} zeros nearest {d} rad/s){s}", .{ poles, zeros, params.around, doubts.items }),
        else => |kind| try std.fmt.allocPrint(arena, "Pole-Zero Analysis (the {d} {t} nearest {d} rad/s){s}", .{ poles + zeros, kind, params.around, doubts.items }),
    };
    return .{ .plotname = plotname, .varnames = varnames, .is_complex = true, .npoints = 1, .data = data };
}

// ---- private ----

/// The roots that `row` wants of lane `lane`, all or those nearest
/// `row.around`, appended to `points` as `run` writes them; whether they were found.
/// Small or large, one way: `eigen.pencil` cuts the pencils into blocks and hands each to the solver its size asks for.
fn rootsOf(comptime T: type, gpa: Allocator, context: Context(T), linearized: *const small_signal.Linearized(T), lane: usize, count: usize, row: Params, points: *std.ArrayList(f64)) Allocator.Error!bool {
    var memory: std.heap.ArenaAllocator = .init(gpa);
    defer memory.deinit();
    const kinds: []const bool = switch (row.wants) {
        .both => &.{ false, true },
        .poles => &.{false},
        .zeros => &.{true},
    };
    var both: [2]pencil.Pencil = undefined;
    const pencils = both[0..kinds.len];
    for (pencils, kinds) |*into, bordered| into.* = try pencilOf(T, memory.allocator(), context, linearized, lane, count, row, bordered);
    var results: [2]pencil.Error!pencil.Found = undefined;
    const found = results[0..kinds.len];
    try pencil.nearest(gpa, pencils, .{ .wanted = @max(row.nearest orelse std.math.maxInt(u32), 1), .around = row.around, .pivoting = .of(context.accuracy) }, context.pool, context.width, found);
    defer for (found) |one| if (one) |seen| gpa.free(seen.roots) else |_| {};
    const first = points.items.len;
    try points.appendNTimes(gpa, 0, head);
    var heads: [2]Head = @splat(.{});
    defer points.items[first..][0..head].* = @as(*const [head]f64, @ptrCast(&heads)).*;
    var some = true;
    for (found, kinds) |one, bordered| {
        const which = @intFromBool(bordered);
        const seen = one catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.SingularPencil, error.NoConvergence => {
                // A transfer function that vanishes for every `s` has no zeros.
                if (which == 1 and err == error.SingularPencil) return true;
                // The poles' is regular where a point was found: its conductances were solved, or with an island's charges in
                // the place of what they lack (DECISIONS C18).
                heads[which].given = unsettled;
                return false;
            },
        };
        heads[which] = .{ .given = @floatFromInt(seen.roots.len), .counted = if (seen.counted) |counted| @floatFromInt(counted) else unsettled };
        if (seen.apart) |apart| heads[which].least, heads[which].most = apart;
        // None of those there are is no answer.
        some = some and (seen.roots.len > 0 or seen.apart == null);
        std.mem.sort(dense_eigen.Root, seen.roots, {}, dense_eigen.ascending);
        for (seen.roots) |root| try points.appendSlice(gpa, &.{ root.s.re, root.s.im, @floatFromInt(@intFromBool(root.doubtful)) });
    }
    return some;
}

/// The pencil of lane `lane`'s poles, or `bordered` of its zeros, in `arena`.
fn pencilOf(comptime T: type, arena: Allocator, context: Context(T), linearized: *const small_signal.Linearized(T), lane: usize, count: usize, row: Params, bordered: bool) Allocator.Error!pencil.Pencil {
    const system = context.system;
    const conductance = system.conductance.pattern;
    const n = conductance.unknownCount();
    const slots = conductance.slotCount();
    // The pencil bordered by the free input and the output held at zero; the poles' is what stands before the border.
    const starts = try arena.alloc(u32, n + 2);
    const room = slots + 4 + if (system.summed) |rested| rested.wires.list.len else 0;
    const rows = try arena.alloc(u32, room);
    const values = try arena.alloc(f64, 2 * room);
    assert(!bordered or row.against != row.output);
    const a = values[0..room];
    const b = values[room..];
    @memset(b, 0);
    var entry: u32 = 0;
    for (0..n) |column| {
        starts[column] = entry;
        for (conductance.column_starts[column]..conductance.column_starts[column + 1]) |slot| {
            rows[entry] = @intCast(conductance.row_of[slot].index());
            a[entry] = linearized.conductance()[laneIndex(slot, lane, count)];
            entry += 1;
        }
        if (bordered) for ([_]core.UnknownId{ row.output, row.against }, [_]f64{ 1, -1 }) |end, sign| {
            if (end == .none or end.index() != column) continue;
            rows[entry] = n;
            a[entry] = sign;
            entry += 1;
        };
    }
    starts[n] = entry;
    for (system.capacitance_slots, 0..) |slot, own| {
        // The border's entries stand at the ends of the output's columns.
        var shift: u32 = 0;
        if (bordered) for ([_]core.UnknownId{ row.output, row.against }) |end| {
            if (end != .none) shift += @intFromBool(slot >= conductance.column_starts[end.index() + 1]);
        };
        b[slot + shift] = linearized.capacitance()[laneIndex(own, lane, count)];
    }
    if (bordered) {
        if (row.source != .none) {
            rows[entry] = @intCast(system.source_rows[row.source.index()]);
            a[entry] = -1;
            entry += 1;
        } else {
            // By rows, ascending, as every column. Which way round the current goes moves no root.
            const currents = try arena.alloc(f64, n);
            @memset(currents, 0);
            for (row.current, [_]f64{ -1, 1 }) |end, sign| if (end != .none) {
                currents[end.index()] = sign;
            };
            if (system.summed) |rested| rested.wires.gather(currents);
            for (currents, 0..) |current, index| if (current != 0) {
                rows[entry] = @intCast(index);
                a[entry] = current;
                entry += 1;
            };
        }
        starts[n + 1] = entry;
    }
    const size: usize = @as(usize, n) + @intFromBool(bordered);
    return .{ .column_starts = starts[0 .. size + 1], .rows = rows[0..entry], .a = a[0..entry], .b = b[0..entry] };
}
