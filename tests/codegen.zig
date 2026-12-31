//! Residue probe: each abstraction of the foundation that sits on a hot path
//! in, a `gen_` and a `hand_` function with the same signature out. Nothing
//! links or runs this object: `build.zig` emits its assembly and
//! `tools/asm_probe.py` compares each pair. FOLDED, IDENTICAL, EQUIVALENT
//! and NEGATIVE pass; RESIDUE or a missing symbol fails `zig build test`.
//! Cites: the `zig` skill's zero-cost.md, "The probe protocol".
//!
//! Contents:
//! - `gen_handle_index` = `hand_handle_index`: a typed handle indexing a table.
//! - `gen_lanes_select` = `hand_lanes_select`: `Lanes(f64, 1)` compare and select.
//! - `gen_lane_index` = `hand_lane_index`: the layout accessor.
//! - `gen_probe_off` = `hand_probe_off`: a spine stage wrapped in a disabled probe scope.
//! - `wide_body` and `scalar_body`: the sample kernel body at width 4 and width 1. Not a
//!   pair: `build.zig` checks that the assembly holds a packed 256-bit divide, which only
//!   the wide instantiation can emit.
//! - Kernel bodies through `exec.mapRange` (one chunk of `exec.map`), each against the
//!   same arithmetic written by hand: `gen_rt_linearize` at width 1 (the scalar family's
//!   width-1 oracle, request 12), and at width 4, where the hand side is explicit
//!   `@Vector(4, f64)` code, `gen_rt_linearize_w4`, `gen_exponential_w4`, `gen_sum3_w4`.
//! - Lane-group bodies at width 4 against explicit `@Vector(4, f64)` code: the dense
//!   LU's solve (`gen_dense_solve_w4`), the sparse replay's solve
//!   (`gen_replay_solve_w4`) and the product `y = A x` (`gen_multiply_w4`).
//! Each hand side keeps the gen side's order of loads, stores and asserted ranges, so
//! the verdict compares the abstraction and not a reordering. The slot reduce's chunk
//! (`kernel.reduce.sumSlots`) has no pair: its vector loop matches the hand loop
//! instruction for instruction, but the slot loop's set-up differs, which the script
//! calls RESIDUE (docs/REVIEW.md).

const std = @import("std");
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const device = @import("device");
const kernel = @import("kernel");
const exponential = @import("fixtures/exponential.zig");
const matrix = @import("matrix");
const sparse_lu = @import("sparse_lu");

/// Four `f64` lanes: the hand side of every width-4 pair.
const V4 = @Vector(4, f64);

/// The index tables of a frozen structure, as `refactorLanes` and `solveLanes` read them.
const ReplayTables = struct {
    step_of_row: [*]const u32,
    column_of_step: [*]const u32,
    lower_starts: [*]const u32,
    lower_steps: [*]const u32,
    upper_starts: [*]const u32,
    upper_steps: [*]const u32,
};

/// The value planes of one replay, as `solveLanes` reads and writes them.
const ReplayPlanes = struct { lower: [*]const f64, upper: [*]const f64, diagonal: [*]const f64, work: [*]f64 };

comptime {
    std.debug.assert(!probe.enabled);
}

// ---- private ----

export fn gen_handle_index(table: [*]const f64, ids: [*]const core.UnknownId, len: usize) f64 {
    var sum: f64 = 0;
    for (ids[0..len]) |id| sum += table[id.index()];
    return sum;
}

export fn hand_handle_index(table: [*]const f64, ids: [*]const u32, len: usize) f64 {
    var sum: f64 = 0;
    for (ids[0..len]) |id| sum += table[id];
    return sum;
}

export fn gen_lanes_select(a: [*]const f64, b: [*]const f64, out: [*]f64, len: usize) void {
    const F = core.lanes.Lanes(f64, 1);
    for (0..len) |i| out[i] = F.select(F.cmp(.lt, a[i], b[i]), a[i], b[i] * F.splat(2));
}

export fn hand_lanes_select(a: [*]const f64, b: [*]const f64, out: [*]f64, len: usize) void {
    for (0..len) |i| out[i] = if (a[i] < b[i]) a[i] else b[i] * 2;
}

export fn gen_lane_index(plane: [*]const f64, entry_count: usize, lane: usize, lane_count: usize) f64 {
    var sum: f64 = 0;
    for (0..entry_count) |entry| sum += plane[core.lanes.laneIndex(entry, lane, lane_count)];
    return sum;
}

export fn hand_lane_index(plane: [*]const f64, entry_count: usize, lane: usize, lane_count: usize) f64 {
    var sum: f64 = 0;
    for (0..entry_count) |entry| sum += plane[entry * lane_count + lane];
    return sum;
}

export fn gen_probe_off(io: *const anyopaque, ledger: *anyopaque, values: [*]f64, len: usize, worker: u32, query: u32) void {
    const typed_io: *const std.Io = @ptrCast(@alignCast(io));
    const typed_ledger: *probe.Ledger = @ptrCast(@alignCast(ledger));
    const scope = probe.begin(typed_io.*, typed_ledger);
    for (values[0..len]) |*value| value.* = value.* * 0.5 + 1;
    probe.end(scope, typed_io.*, typed_ledger, worker, @fromBackingInt(query), .evaluate, len);
}

export fn hand_probe_off(io: *const anyopaque, ledger: *anyopaque, values: [*]f64, len: usize, worker: u32, query: u32) void {
    _ = .{ io, ledger, worker, query };
    for (values[0..len]) |*value| value.* = value.* * 0.5 + 1;
}

export fn wide_body(voltage: [*]const f64, scale: [*]const f64, current: [*]f64, len: usize, thermal_voltage: f64, slope: f64, limit: f64) void {
    applyBody(4, voltage[0..len], scale[0..len], current[0..len], .{ .thermal_voltage = thermal_voltage, .slope = slope, .limit = limit });
}

export fn scalar_body(voltage: [*]const f64, scale: [*]const f64, current: [*]f64, len: usize, thermal_voltage: f64, slope: f64, limit: f64) void {
    applyBody(1, voltage[0..len], scale[0..len], current[0..len], .{ .thermal_voltage = thermal_voltage, .slope = slope, .limit = limit });
}

/// The sample body over whole `W`-wide steps of the columns, as `exec.map` applies it.
inline fn applyBody(comptime W: usize, voltage: []const f64, scale: []const f64, current: []f64, params: exponential.Params) void {
    const F = core.lanes.Lanes(f64, W);
    var element: usize = 0;
    while (element + W <= voltage.len) : (element += W) {
        const out = exponential.body(F, .{ F.load(voltage, element), F.load(scale, element) }, params);
        F.store(current, element, out[0]);
    }
}

export fn gen_rt_linearize(p: [*]const f64, n: [*]const f64, r0: [*]const f64, f_p: [*]f64, f_n: [*]f64, g_pp: [*]f64, g_pn: [*]f64, g_np: [*]f64, g_nn: [*]f64, len: usize, tc1: f64, tnom: f64, temperature: f64) void {
    const K = kernel.evaluate.Evaluate(device.Device(.rt));
    exec.mapRange(K, 1, .{ p[0..len], n[0..len], r0[0..len] }, .{ f_p[0..len], f_n[0..len], g_pp[0..len], g_pn[0..len], g_np[0..len], g_nn[0..len] }, .{ .tc1 = tc1, .tnom = tnom, .temperature = temperature }, 0, len);
}

export fn hand_rt_linearize(p: [*]const f64, n: [*]const f64, r0: [*]const f64, f_p: [*]f64, f_n: [*]f64, g_pp: [*]f64, g_pn: [*]f64, g_np: [*]f64, g_nn: [*]f64, len: usize, tc1: f64, tnom: f64, temperature: f64) void {
    for (0..len) |i| {
        const voltage = p[i] - n[i];
        const conductance = 1 / (r0[i] * (1 + tc1 * (temperature - tnom)));
        const current = voltage * conductance;
        const negated = -conductance;
        const returned = -current;
        f_p[i] = current;
        f_n[i] = returned;
        g_pp[i] = conductance;
        g_pn[i] = negated;
        g_np[i] = negated;
        g_nn[i] = conductance;
    }
}

export fn gen_rt_linearize_w4(p: [*]const f64, n: [*]const f64, r0: [*]const f64, f_p: [*]f64, f_n: [*]f64, g_pp: [*]f64, g_pn: [*]f64, g_np: [*]f64, g_nn: [*]f64, len: usize, first: usize, end: usize, tc1: f64, tnom: f64, temperature: f64) void {
    const K = kernel.evaluate.Evaluate(device.Device(.rt));
    exec.mapRange(K, 4, .{ p[0..len], n[0..len], r0[0..len] }, .{ f_p[0..len], f_n[0..len], g_pp[0..len], g_pn[0..len], g_np[0..len], g_nn[0..len] }, .{ .tc1 = tc1, .tnom = tnom, .temperature = temperature }, first, end);
}

export fn hand_rt_linearize_w4(p: [*]const f64, n: [*]const f64, r0: [*]const f64, f_p: [*]f64, f_n: [*]f64, g_pp: [*]f64, g_pn: [*]f64, g_np: [*]f64, g_nn: [*]f64, len: usize, first: usize, end: usize, tc1: f64, tnom: f64, temperature: f64) void {
    _ = len;
    std.debug.assert(first <= end);
    std.debug.assert((end - first) % 4 == 0);
    var i = first;
    while (i < end) : (i += 4) {
        const voltage = @as(V4, p[i..][0..4].*) - @as(V4, n[i..][0..4].*);
        const conductance = @as(V4, @splat(1)) / (@as(V4, r0[i..][0..4].*) * @as(V4, @splat(1 + tc1 * (temperature - tnom))));
        const current = voltage * conductance;
        const negated = -conductance;
        const returned = -current;
        f_p[i..][0..4].* = current;
        f_n[i..][0..4].* = returned;
        g_pp[i..][0..4].* = conductance;
        g_pn[i..][0..4].* = negated;
        g_np[i..][0..4].* = negated;
        g_nn[i..][0..4].* = conductance;
    }
}

export fn gen_exponential_w4(voltage: [*]const f64, scale: [*]const f64, current: [*]f64, len: usize, first: usize, end: usize, thermal_voltage: f64, slope: f64, limit: f64) void {
    const params: exponential.Params = .{ .thermal_voltage = thermal_voltage, .slope = slope, .limit = limit };
    exec.mapRange(exponential, 4, .{ voltage[0..len], scale[0..len] }, .{current[0..len]}, params, first, end);
}

export fn hand_exponential_w4(voltage: [*]const f64, scale: [*]const f64, current: [*]f64, len: usize, first: usize, end: usize, thermal_voltage: f64, slope: f64, limit: f64) void {
    _ = len;
    std.debug.assert(first <= end);
    std.debug.assert((end - first) % 4 == 0);
    var i = first;
    while (i < end) : (i += 4) {
        const v: V4 = voltage[i..][0..4].*;
        const factor: V4 = scale[i..][0..4].*;
        const limited = @min(v, @as(V4, @splat(limit)));
        const growth = exec.math.exp(limited / @as(V4, @splat(thermal_voltage)));
        current[i..][0..4].* = factor * (growth - @as(V4, @splat(1.0))) + @as(V4, @splat(slope)) * v;
    }
}

export fn gen_sum3_w4(a: [*]const f64, b: [*]const f64, c: [*]const f64, total: [*]f64, len: usize, first: usize, end: usize) void {
    exec.mapRange(kernel.sum.Sum(3), 4, .{ a[0..len], b[0..len], c[0..len] }, .{total[0..len]}, .{}, first, end);
}

export fn hand_sum3_w4(a: [*]const f64, b: [*]const f64, c: [*]const f64, total: [*]f64, len: usize, first: usize, end: usize) void {
    _ = len;
    std.debug.assert(first <= end);
    std.debug.assert((end - first) % 4 == 0);
    var i = first;
    while (i < end) : (i += 4) total[i..][0..4].* = @as(V4, a[i..][0..4].*) + @as(V4, b[i..][0..4].*) + @as(V4, c[i..][0..4].*);
}

export fn gen_multiply_w4(column_starts: [*]const u32, row_of: [*]const u32, values: [*]const f64, x: [*]const f64, y: [*]f64, n: usize, lane_count: usize, first: usize) void {
    matrix.multiply(core.lanes.Lanes(f64, 4), column_starts[0 .. n + 1], row_of, values, x, y, lane_count, first);
}

export fn hand_multiply_w4(column_starts: [*]const u32, row_of: [*]const u32, values: [*]const f64, x: [*]const f64, y: [*]f64, n: usize, lane_count: usize, first: usize) void {
    for (0..n) |row| y[row * lane_count + first ..][0..4].* = @as(V4, @splat(0));
    for (0..n) |column| {
        const xj: V4 = x[column * lane_count + first ..][0..4].*;
        for (column_starts[column]..column_starts[column + 1]) |slot| {
            const at = @as(usize, row_of[slot]) * lane_count + first;
            y[at..][0..4].* = @as(V4, y[at..][0..4].*) + @as(V4, values[slot * lane_count + first ..][0..4].*) * xj;
        }
    }
}

export fn gen_dense_solve_w4(factors: [*]const f64, pivots: [*]const u32, rhs: [*]f64, n: usize, lane_count: usize, first: usize) void {
    matrix.dense_lu.solveLanes(core.lanes.Lanes(f64, 4), factors, pivots, rhs, n, lane_count, first);
}

export fn hand_dense_solve_w4(factors: [*]const f64, pivots: [*]const u32, rhs: [*]f64, n: usize, lane_count: usize, first: usize) void {
    for (0..n) |k| for (0..4) |lane| {
        const pivot: usize = pivots[k * lane_count + first + lane];
        const here = k * lane_count + first + lane;
        const there = pivot * lane_count + first + lane;
        const kept = rhs[here];
        rhs[here] = rhs[there];
        rhs[there] = kept;
    };
    for (0..n) |row| {
        var sum: V4 = rhs[row * lane_count + first ..][0..4].*;
        for (0..row) |column| sum -= @as(V4, factors[(row * n + column) * lane_count + first ..][0..4].*) * @as(V4, rhs[column * lane_count + first ..][0..4].*);
        rhs[row * lane_count + first ..][0..4].* = sum;
    }
    var row = n;
    while (row > 0) {
        row -= 1;
        var sum: V4 = rhs[row * lane_count + first ..][0..4].*;
        for (row + 1..n) |column| sum -= @as(V4, factors[(row * n + column) * lane_count + first ..][0..4].*) * @as(V4, rhs[column * lane_count + first ..][0..4].*);
        rhs[row * lane_count + first ..][0..4].* = sum / @as(V4, factors[(row * n + row) * lane_count + first ..][0..4].*);
    }
}

export fn gen_replay_solve_w4(tables: *const ReplayTables, planes: *const ReplayPlanes, rhs: [*]f64, n: usize, lane_count: usize, first: usize) void {
    sparse_lu.solveLanes(core.lanes.Lanes(f64, 4), tables.*, planes.*, rhs, n, lane_count, first);
}

export fn hand_replay_solve_w4(tables: *const ReplayTables, planes: *const ReplayPlanes, rhs: [*]f64, n: usize, lane_count: usize, first: usize) void {
    const t = tables.*;
    const work = planes.work;
    for (0..n) |row| work[@as(usize, t.step_of_row[row]) * lane_count + first ..][0..4].* = rhs[row * lane_count + first ..][0..4].*;
    for (0..n) |step| {
        const y: V4 = work[step * lane_count + first ..][0..4].*;
        for (t.lower_starts[step]..t.lower_starts[step + 1]) |below| {
            const at = @as(usize, t.lower_steps[below]) * lane_count + first;
            work[at..][0..4].* = @as(V4, work[at..][0..4].*) - @as(V4, planes.lower[below * lane_count + first ..][0..4].*) * y;
        }
    }
    var step = n;
    while (step > 0) {
        step -= 1;
        const z = @as(V4, work[step * lane_count + first ..][0..4].*) / @as(V4, planes.diagonal[step * lane_count + first ..][0..4].*);
        work[step * lane_count + first ..][0..4].* = z;
        for (t.upper_starts[step]..t.upper_starts[step + 1]) |above| {
            const at = @as(usize, t.upper_steps[above]) * lane_count + first;
            work[at..][0..4].* = @as(V4, work[at..][0..4].*) - @as(V4, planes.upper[above * lane_count + first ..][0..4].*) * z;
        }
    }
    for (0..n) |at| rhs[@as(usize, t.column_of_step[at]) * lane_count + first ..][0..4].* = work[at * lane_count + first ..][0..4].*;
}
