//! One circuit's iteration beside its models as flat lists over flat arrays: `tape.py`'s file in; that iteration
//! many times, its answer held against the dense one, out. What the models would write (currents, conductances,
//! charges, capacitances) stands in arrays, as their kernels leave it. An iteration: the unknowns gathered for the
//! models, the system pulled, factored in a working column with its pivots looked at, solved, the sources' currents taken back, the unknowns
//! moved and tested. A step besides: prediction, history, sources, the charges' rates and their bound, a point kept.
//! Usage: `tape <file> <iterations> <steps for 1000 iterations>`; time it from outside (perf stat).

const std = @import("std");

const Lanes = @Vector(4, f64);
const reltol = 1e-3;

const Reader = struct {
    bytes: []const u8,
    at: usize = 0,

    fn list(reader: *Reader, comptime T: type, gpa: std.mem.Allocator) ![]T {
        const count = std.mem.readInt(u32, reader.bytes[reader.at..][0..4], .little);
        const out = try gpa.alloc(T, std.mem.alignForward(usize, count, 4) + 4);
        @memset(out, 0);
        const size = count * @sizeOf(T);
        @memcpy(std.mem.sliceAsBytes(out)[0..size], reader.bytes[reader.at + 4 ..][0..size]);
        reader.at += 4 + size;
        return out[0..count];
    }
};

fn load(values: []const f64, at: usize) Lanes {
    return values.ptr[at..][0..4].*;
}

fn store(values: []f64, at: usize, lanes: Lanes) void {
    values.ptr[at..][0..4].* = lanes;
}

/// Everything one iteration reads and writes; slices are padded to whole vectors.
const Tape = struct {
    n: usize,
    lower: usize,
    terms: []const [2]u16,
    adds: []const [2]u16,
    loads: []const [2]u16,
    products: []const [3]u16,
    stores: []const [2]u16,
    /// A column's entries, its products, its entries above the diagonal and below it.
    per_pivot: []const [4]u16,
    forward: []const [3]u16,
    backward: []const [3]u16,
    per_row: []const u16,
    recovered: []const [3]u16,
    gathers: []const u16,
    base: []const f64,
    conductance: []const f64,
    capacitance: []const f64,
    current: []const f64,
    charge: []const f64,
    right: []const f64,
    matrix: []f64,
    values: []f64,
    work: []f64,
    cells: []f64,
    flows: []f64,
    b: []f64,
    x: []f64,
    tolerance: []const f64,
    seen: []f64,
    taken: []f64,

    /// One iteration; whether it converged. Inlined nowhere, so that the optimizer keeps it whole.
    noinline fn iterate(tape: *const Tape, weight: f64) bool {
        const t = tape.*;
        for (t.seen, t.gathers) |*seen, node| seen.* = t.x.ptr[node];
        const w: Lanes = @splat(weight);
        var k: usize = 0;
        while (k < t.cells.len) : (k += 4) store(t.cells, k, @mulAdd(Lanes, w, load(t.capacitance, k), load(t.conductance, k)));
        k = 0;
        while (k < t.flows.len) : (k += 4) store(t.flows, k, @mulAdd(Lanes, w, load(t.charge, k), load(t.current, k)));
        k = 0;
        while (k < t.matrix.len) : (k += 4) store(t.matrix, k, load(t.base, k));
        for (t.terms) |term| t.matrix.ptr[term[0]] += t.cells.ptr[term[1]];
        k = 0;
        while (k < t.n) : (k += 4) store(t.b, k, load(t.right, k));
        for (t.adds) |add| t.b.ptr[add[0]] += t.flows.ptr[add[1]];
        // The factor: a column loaded into the working one, its products taken off there, and what is finished stored.
        const diagonal = t.values.ptr + t.lower;
        var loaded = t.loads.ptr;
        var product = t.products.ptr;
        var stored = t.stores.ptr;
        var largest: f64 = 0;
        for (t.per_pivot, 0..) |counts, pivot| {
            for (loaded[0..counts[0]]) |l| t.work.ptr[l[0]] = t.matrix.ptr[l[1]];
            for (product[0..counts[1]]) |p| t.work.ptr[p[0]] -= t.values.ptr[p[1]] * t.work.ptr[p[2]];
            for (stored[0..counts[2]]) |u| t.values.ptr[u[0]] = t.work.ptr[u[1]];
            const inverse = 1 / t.work.ptr[pivot];
            diagonal[pivot] = inverse;
            for (stored[counts[2]..][0..counts[3]]) |l| {
                const factor = t.work.ptr[l[1]] * inverse;
                t.values.ptr[l[0]] = factor;
                largest = @max(largest, @abs(factor));
            }
            loaded += counts[0];
            product += counts[1];
            stored += counts[2] + counts[3];
        }
        // The solve.
        for (t.forward) |f| t.b.ptr[f[0]] -= t.values.ptr[f[1]] * t.b.ptr[f[2]];
        var entry = t.backward.ptr;
        var row = t.n;
        for (t.per_row) |count| {
            row -= 1;
            var sum = t.b.ptr[row];
            for (entry[0..count]) |u| sum -= t.values.ptr[u[1]] * t.b.ptr[u[2]];
            entry += count;
            t.b.ptr[row] = sum * diagonal[row];
        }
        for (t.taken) |*taken| taken.* = 0;
        for (t.recovered) |r| t.taken.ptr[r[0]] += t.cells.ptr[r[1]] * t.b.ptr[r[2]];
        // The test, and the move.
        var worst: Lanes = @splat(-1);
        k = 0;
        while (k < t.n) : (k += 4) {
            const old = load(t.x, k);
            const step = load(t.b, k);
            const new = old + step;
            worst = @max(worst, @abs(step) - @as(Lanes, @splat(reltol)) * @max(@abs(old), @abs(new)) - load(t.tolerance, k));
            store(t.x, k, new);
        }
        return @reduce(.Max, worst) <= 0 and largest < 1e3;
    }
};

/// What a step adds: `past` holds the unknowns' last two points, and of the charges' last four and their last rate.
const Step = struct {
    past: [2][]f64,
    history: [6][]f64,
    kept: []f64,
    kept_count: usize = 0,
    time: f64 = 0,

    noinline fn take(step: *Step, tape: *const Tape, weight: f64, waves: usize) f64 {
        const s = step.*;
        var k: usize = 0;
        const ratio: Lanes = @splat(0.5);
        while (k < tape.n) : (k += 4) { // the prediction
            const last = load(s.past[0], k);
            const before = load(s.past[1], k);
            store(s.past[1], k, load(tape.x, k));
            store(tape.x, k, @mulAdd(Lanes, ratio, last - before, last));
        }
        const w: Lanes = @splat(weight);
        var bound: Lanes = @splat(std.math.inf(f64));
        k = 0;
        while (k < tape.flows.len) : (k += 4) { // the rate and the third difference of every charge
            const now = load(tape.charge, k);
            const h = [_]Lanes{ load(s.history[0], k), load(s.history[1], k), load(s.history[2], k) };
            const rate = @mulAdd(Lanes, w, now - h[0], -load(s.history[3], k));
            const d1 = (now - h[0]) * ratio;
            const d2 = (h[0] - h[1]) * ratio;
            const d3 = (h[1] - h[2]) * ratio;
            const third = ((d1 - d2) * ratio - (d2 - d3) * ratio) * ratio;
            const allowed = @max(@as(Lanes, @splat(1e-12)) + @as(Lanes, @splat(reltol)) * @max(@abs(rate), @abs(load(s.history[3], k))), @as(Lanes, @splat(reltol)) * @max(@abs(now), @as(Lanes, @splat(1e-14))) * w);
            bound = @min(bound, allowed / @max(@abs(third), @as(Lanes, @splat(1e-30))));
            store(s.history[2], k, h[1]);
            store(s.history[1], k, h[0]);
            store(s.history[0], k, now);
            store(s.history[3], k, rate);
        }
        step.time += 1e-9;
        for (0..waves) |wave| { // a source with four corners
            const phase = @mod(step.time, 1e-6 * @as(f64, @floatFromInt(wave + 1)));
            s.history[5].ptr[wave] = if (phase < 1e-7) phase * 1e7 else if (phase < 5e-7) 1 else if (phase < 6e-7) 6 - phase * 1e7 else 0;
        }
        s.kept[step.kept_count % s.kept.len] = tape.x[0];
        step.kept_count += 1;
        return @sqrt(@reduce(.Min, bound));
    }
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const words = try init.minimal.args.toSlice(arena);
    const bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, words[1], arena, .limited(1 << 24));
    const iterations = try std.fmt.parseInt(usize, words[2], 10);
    const steps = try std.fmt.parseInt(usize, words[3], 10);
    var head: [8]u32 = undefined;
    for (&head, 0..) |*value, k| value.* = std.mem.readInt(u32, bytes[4 * k ..][0..4], .little);
    var reader: Reader = .{ .bytes = bytes, .at = 32 };
    const n = head[1];
    var lists: [11][]u16 = undefined;
    for (&lists) |*one| one.* = try reader.list(u16, arena);
    var values: [7][]f64 = undefined;
    for (&values) |*one| one.* = try reader.list(f64, arena);
    var own: [18][]f64 = undefined;
    for (&own) |*one| {
        one.* = try arena.alloc(f64, 256);
        @memset(one.*, 0);
    }
    @memset(own[5], 1e-6);
    const tape: Tape = .{
        .n = n,
        .lower = head[2],
        .terms = @ptrCast(lists[0]),
        .adds = @ptrCast(lists[1]),
        .loads = @ptrCast(lists[2]),
        .products = @ptrCast(lists[3]),
        .stores = @ptrCast(lists[4]),
        .per_pivot = @ptrCast(lists[5]),
        .forward = @ptrCast(lists[6]),
        .backward = @ptrCast(lists[7]),
        .per_row = lists[8],
        .recovered = @ptrCast(lists[9]),
        .gathers = lists[10],
        .base = values[0],
        .conductance = values[1],
        .capacitance = values[2],
        .current = values[3],
        .charge = values[4],
        .right = values[5],
        .matrix = own[16][0..values[0].len],
        .values = own[0],
        .work = own[17],
        .cells = own[1][0..values[1].len],
        .flows = own[2][0..values[3].len],
        .b = own[3],
        .x = own[4],
        .tolerance = own[5],
        .seen = own[6][0..lists[10].len],
        .taken = own[7][0..head[6]],
    };
    _ = tape.iterate(1e9);
    var off: f64 = 0;
    var most: f64 = 0;
    for (values[6], tape.b[0..n]) |wanted, found| {
        off = @max(off, @abs(wanted - found));
        most = @max(most, @abs(wanted));
    }
    var stepping: Step = .{ .past = .{ own[8], own[9] }, .history = own[10..16].*, .kept = try arena.alloc(f64, 4096) };
    var due: usize = 0;
    var sum: f64 = 0;
    for (0..iterations) |_| {
        sum += @floatFromInt(@intFromBool(tape.iterate(1e9)));
        due += steps;
        if (due >= 1000) {
            due -= 1000;
            sum += stepping.take(&tape, 1e9, head[7]);
        }
    }
    std.debug.print("{s} off by {e:.1} of the largest, kept {d}, sum {e}\n", .{ words[1], off / most, stepping.kept_count, sum });
}
