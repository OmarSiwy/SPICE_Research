//! Device evaluation per instance on one thread: one production model's
//! card and a set of operating points in; nanoseconds per element of each
//! path the core can take out, as one TSV row per path on standard output.
//! The paths: the library's `linearize` chunk entry (what the core calls,
//! one call per chunk), `limit` then `linearize` then the core's shift (the
//! core's Newton path for a limiting model), `residual`, and VerA's `evalQ`
//! called directly on AoS points and instances in the same family the
//! entry uses (`Full`), in the values-only family, and with no lanes but
//! `ddx`'s (`Plain`). The difference between the entry and the direct call
//! is what the mapping costs per element.
//! Cites: src/vera/evaluate.zig (the entries, copied beside this file by
//! build.sh), src/kernel/library.zig (the shift), round-4 `models` lane
//! (`bench.zig`: the direct host).

const std = @import("std");
const contract = @import("contract");
const abi = @import("vera_abi");
const V = @import("generated");
const options = @import("options");
const evaluation = @import("vera/evaluate.zig");
const cards = @import("vera/card.zig");
const tables = @import("vera/tables.zig");

const T = tables.Tables(V);
const E = evaluation.Evaluation(V);
const C = cards.Card(V);
const n = T.unknown_count;
const sim: contract.SimState = .{};

/// Elements allocated: one core chunk.
const element_count = 4096;
/// The element counts timed: one batch's chunk at three sizes.
const counts = [_]usize{ 16, 64, 512, 4096 };
const repeats = 15;

const Full = contract.RefFamily(f64, &laneTable(n, if (@hasDecl(V, "deriv_reads")) V.deriv_reads else T.all), .{ .collapse_applied = true });
const Values = contract.RefFamily(f64, &@as([n]u8, @splat(std.math.maxInt(u8))), .{ .collapse_applied = true });

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const card_words = try gpa.alignedAlloc(f64, .of(V.Model), T.word_count);
    C.initialize(card_words.ptr);
    for (options.card.parameters) |p| try ok(C.set(card_words.ptr, p.name.ptr, p.name.len, p.value));
    for (options.geometry) |p| try ok(C.set(card_words.ptr, p.name.ptr, p.name.len, p.value));
    try ok(C.finish(card_words.ptr));
    const model: *const V.Model = @ptrCast(card_words.ptr);
    var roots: [n]u8 = undefined;
    C.collapse(card_words.ptr, &roots);

    // Points: terminals drawn on the supply's range, each internal unknown at its root's value.
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    const random = prng.random();
    const points = try gpa.alloc([n]f64, element_count);
    for (points) |*point| {
        for (point, 0..) |*value, unknown| value.* = if (unknown < T.terminal_count) options.sign * random.float(f64) * options.supply else 0;
        if (T.terminal_count >= 4) point[3] = 0; // the bulk on its rail
        for (point, 0..) |*value, unknown| {
            if (unknown >= T.terminal_count) value.* = point[roots[unknown]];
        }
    }
    const value_defaults = T.instance_fields.len + T.state_fields.len;
    _ = value_defaults;
    const layout = tables.layout(V, "model");
    const values = try gpa.alloc([T.value_count]f64, element_count);
    for (values) |*row| row.* = layout.field_defaults[0..T.instance_fields.len].* ++ layout.state_defaults[0..T.state_fields.len].*;

    // SoA columns, as the core's stage holds them.
    const inputs = try gpa.alloc([]f64, 2 * n + T.value_count);
    for (inputs) |*column| column.* = try gpa.alloc(f64, element_count);
    for (0..n) |u| for (points, 0..) |point, e| {
        inputs[u][e] = point[u];
        inputs[n + u][e] = point[u];
    };
    for (0..T.value_count) |k| for (values, 0..) |row, e| {
        inputs[2 * n + k][e] = row[k];
    };
    const outputs = try gpa.alloc([]f64, T.outputs.len);
    for (outputs) |*column| column.* = try gpa.alloc(f64, element_count);
    const input_ptrs = try gpa.alloc([*]const f64, inputs.len);
    for (input_ptrs, inputs) |*p, column| p.* = column.ptr;
    const output_ptrs = try gpa.alloc([*]f64, outputs.len);
    for (output_ptrs, outputs) |*p, column| p.* = column.ptr;
    const point_ptrs = try gpa.alloc([*]f64, n);
    for (point_ptrs, inputs[n..][0..n]) |*p, column| p.* = column.ptr;

    const stdout = std.Io.File.stdout();
    var buffer: [4096]u8 = undefined;
    var writer = stdout.writer(init.io, &buffer);
    const out = &writer.interface;
    try out.print("# model {s} unknowns {d} rows {d} sites {d} outputs {d} values {d} batch_ok {} limit {}\n", .{
        options.name, n, T.row_count, T.site_count, T.outputs.len, T.value_count, @hasDecl(V, "batch_ok"), @hasDecl(V, "limit"),
    });

    const sink = try gpa.alloc(f64, element_count);
    const instances = try gpa.alloc(V.Instance, element_count);
    for (instances, values) |*instance, *v| instance.* = evaluation.instanceOf(V, v);
    const rows = try gpa.alloc([T.outputs.len]f64, element_count);
    for (counts) |count| {
        const chunk: abi.Chunk = .{ .inputs = input_ptrs[n..].ptr, .outputs = output_ptrs.ptr, .card = card_words.ptr, .first = 0, .end = count };
        const limit_chunk: abi.Chunk = .{ .inputs = input_ptrs.ptr, .outputs = point_ptrs.ptr, .card = card_words.ptr, .first = 0, .end = count };

        try time(out, init.io, count, "entry_linearize", struct {
            fn run(c: *const abi.Chunk) void {
                E.linearize(c);
            }
        }.run, &chunk);
        try time(out, init.io, count, "entry_residual", struct {
            fn run(c: *const abi.Chunk) void {
                E.residual(c);
            }
        }.run, &chunk);
        if (@hasDecl(V, "limit")) {
            const Both = struct { limit: *const abi.Chunk, evaluate: *const abi.Chunk, iterate: [][]f64, point: [][]f64, cells: [][]f64, count: usize };
            const both: Both = .{ .limit = &limit_chunk, .evaluate = &chunk, .iterate = inputs[0..n], .point = inputs[n..][0..n], .cells = outputs, .count = count };
            try time(out, init.io, count, "entry_limit_linearize_shift", struct {
                fn run(b: *const Both) void {
                    E.limit(b.limit);
                    E.linearize(b.evaluate);
                    shift(b.iterate, b.point, b.cells, b.count);
                }
            }.run, &both);
            try time(out, init.io, count, "entry_limit", struct {
                fn run(b: *const Both) void {
                    E.limit(b.limit);
                }
            }.run, &both);
            try time(out, init.io, count, "shift", struct {
                fn run(b: *const Both) void {
                    shift(b.iterate, b.point, b.cells, b.count);
                }
            }.run, &both);
        }

        // The generated code called directly: AoS points and instances, the result kept whole.
        const Direct = struct { model: *const V.Model, points: [][n]f64, values: [][T.value_count]f64, sink: []f64 };
        const direct: Direct = .{ .model = model, .points = points[0..count], .values = values[0..count], .sink = sink[0..count] };
        try time(out, init.io, count, "direct_evalQ_full", struct {
            fn run(d: *const Direct) void {
                for (d.points, d.values, d.sink) |*x, *v, *s| {
                    var instance = evaluation.instanceOf(V, v);
                    const both = V.evalQ(Full, x, d.model, &instance, sim);
                    s.* = fold(both);
                }
            }
        }.run, &direct);
        try time(out, init.io, count, "direct_evalQ_values", struct {
            fn run(d: *const Direct) void {
                for (d.points, d.values, d.sink) |*x, *v, *s| {
                    var instance = evaluation.instanceOf(V, v);
                    const both = V.evalQ(Values, x, d.model, &instance, sim);
                    s.* = fold(both);
                }
            }
        }.run, &direct);
        // Instances built once, outside the timed loop: what a host with VerA's own Instance rows pays.
        const Held = struct { model: *const V.Model, points: [][n]f64, instances: []V.Instance, sink: []f64, rows: [][T.outputs.len]f64 };
        const held: Held = .{ .model = model, .points = points[0..count], .instances = instances[0..count], .sink = sink[0..count], .rows = rows[0..count] };
        try time(out, init.io, count, "direct_evalQ_full_held_instance", struct {
            fn run(d: *const Held) void {
                for (d.points, d.instances, d.sink) |*x, *instance, *s| {
                    const both = V.evalQ(Full, x, d.model, instance, sim);
                    s.* = fold(both);
                }
            }
        }.run, &held);
        // The entry's own per-element work (points and values gathered from
        // SoA columns, the instance built, the outputs times $mfactor with the
        // constant partials) with the outputs stored as one row per element.
        const Like = struct { model: *const V.Model, columns: [*]const [*]const f64, rows: [][T.outputs.len]f64 };
        const like: Like = .{ .model = model, .columns = input_ptrs[n..].ptr, .rows = rows[0..count] };
        try time(out, init.io, count, "entry_work_rows_aos", struct {
            fn run(d: *const Like) void {
                for (d.rows, 0..) |*row, element| {
                    var x: [n]f64 = undefined;
                    for (&x, d.columns[0..n]) |*value, column| value.* = column[element];
                    var v: [T.value_count]f64 = undefined;
                    for (&v, d.columns[n..][0..T.value_count]) |*value, column| value.* = column[element];
                    var instance = evaluation.instanceOf(V, &v);
                    const both = V.evalQ(Full, &x, d.model, &instance, sim);
                    const m = evaluation.multiplier(V, instance);
                    inline for (T.outputs, 0..) |output, index| {
                        row[index] = m * switch (output.plane) {
                            .f => both.res[output.row].val(),
                            .g => partialOf(d.model, both.res[output.row], output.row, output.column),
                            .q => both.q[output.row].val(),
                            .c => if (comptime deriv & (@as(u64, 1) << output.column) != 0) both.q[output.row].ddxAt(output.column) else 0,
                        };
                    }
                }
            }
        }.run, &like);
        try time(out, init.io, count, "direct_evalQ_full_rows_aos", struct {
            fn run(d: *const Held) void {
                for (d.points, d.instances, d.rows) |*x, *instance, *row| {
                    const both = V.evalQ(Full, x, d.model, instance, sim);
                    row.* = outputsOf(d.model, both);
                }
            }
        }.run, &held);
    }
    try out.flush();
}

/// Times `run(context)` over one pass of `element_count` elements, `repeats`
/// times after one warm-up, and prints the median, the fastest and the
/// slowest in nanoseconds per element.
fn time(out: *std.Io.Writer, io: std.Io, count: usize, comptime label: []const u8, comptime run: anytype, context: anytype) !void {
    var samples: [repeats]u64 = undefined;
    run(context);
    for (&samples) |*sample| {
        const start = std.Io.Timestamp.now(io, .awake);
        run(context);
        std.mem.doNotOptimizeAway(context);
        const end = std.Io.Timestamp.now(io, .awake);
        sample.* = @intCast(end.nanoseconds - start.nanoseconds);
    }
    std.mem.sort(u64, &samples, {}, std.sort.asc(u64));
    const per = @as(f64, @floatFromInt(count));
    try out.print("{s}\t{d}\t{s}\t{d:.1}\t{d:.1}\t{d:.1}\n", .{
        options.name,                                       count, label,
        @as(f64, @floatFromInt(samples[repeats / 2])) / per, @as(f64, @floatFromInt(samples[0])) / per,
        @as(f64, @floatFromInt(samples[repeats - 1])) / per,
    });
}

/// Folds every value and lane of an `evalQ` result into one number, so the
/// optimizer keeps all of it.
fn fold(both: anytype) f64 {
    var sum: f64 = 0;
    inline for (both.res) |row| sum += row.v + lanes(row.d);
    inline for (both.q) |site| sum += site.v + lanes(site.d);
    return sum;
}

/// The sum of a value's derivative lanes; zero for a value with none.
fn lanes(d: anytype) f64 {
    const count = @typeInfo(@TypeOf(d)).vector.len;
    if (count == 0) return 0;
    return @reduce(.Add, @as(@Vector(count, f64), d));
}

/// The layout's outputs of one `evalQ` result, values and partials in
/// staging order: what the `linearize` entry writes, here into one row.
fn outputsOf(model: *const V.Model, both: anytype) [T.outputs.len]f64 {
    _ = model;
    var row: [T.outputs.len]f64 = undefined;
    inline for (T.outputs, 0..) |output, index| {
        row[index] = switch (output.plane) {
            .f => both.res[output.row].val(),
            .g => if (comptime deriv & (@as(u64, 1) << output.column) != 0) both.res[output.row].ddxAt(output.column) else 0,
            .q => both.q[output.row].val(),
            .c => if (comptime deriv & (@as(u64, 1) << output.column) != 0) both.q[output.row].ddxAt(output.column) else 0,
        };
    }
    return row;
}

const deriv: u64 = if (@hasDecl(V, "deriv_reads")) V.deriv_reads else T.all;

/// `src/vera/evaluate.zig`'s `partial`: the lane where the body differentiates
/// by the column, else the card's constant partial.
fn partialOf(model: *const V.Model, value: anytype, comptime row: usize, comptime column: usize) f64 {
    if (comptime deriv & (@as(u64, 1) << column) != 0) return value.ddxAt(column);
    var sum: f64 = 0;
    inline for (comptime tables.constants(V)) |entry| {
        if (comptime @backingInt(entry.row) == row and @backingInt(entry.col) == column) {
            if (contract.jacConstApplies(V, entry, model, true)) sum += entry.g;
        }
    }
    return sum;
}

/// `src/kernel/library.zig`'s shift over whole columns.
fn shift(iterate: [][]f64, point: [][]f64, cells: [][]f64, count: usize) void {
    const rows = T.row_count;
    inline for (T.outputs[rows..], rows..) |output, index| {
        if (output.plane != .g) break;
        const at = comptime for (T.outputs[0..rows], 0..) |row, position| {
            if (row.row == output.row) break position;
        } else unreachable;
        const f = cells[at];
        const g = cells[index];
        const x = iterate[output.column];
        const p = point[output.column];
        for (f[0..count], g[0..count], x[0..count], p[0..count]) |*fv, gv, xv, pv| fv.* = fv.* + gv * (xv - pv);
    }
}

fn ok(status: abi.Status) !void {
    if (status != .ok) return error.CardRefused;
}

fn laneTable(comptime count: usize, comptime carried: u64) [count]u8 {
    var table: [count]u8 = undefined;
    for (&table, 0..) |*lane, unknown| lane.* = if (carried & (@as(u64, 1) << unknown) != 0) unknown else std.math.maxInt(u8);
    return table;
}
