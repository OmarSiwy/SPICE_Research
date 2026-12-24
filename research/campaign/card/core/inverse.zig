//! The held inverse of the card path, a prototype: a circuit description, the
//! node voltages at its operating point and the lengths of step a run asks for
//! in; per length the core's own thinned factor `L D L'` of its device-free
//! matrix, the triangle inverted by columns, and both orders of the inverse's
//! entries as the card's two products read them, out: timed, checked against
//! the factor's own sweeps, and written for the testbed to count with.
//!
//! A column of `L^-1` is a walk up the factor from its own step; an entry under
//! `thin` is left out and feeds nothing further. Columns do not read each
//! other, so workers take them as they come and the bytes depend on none.
//! Cites: README.md of this folder (the line); `research/testbed/ideas/mx-inverse.cpp`.
//!
//! Usage: `card-inverse <description> <ask> <out> workers=<n> runs=<n> thin=<x> cut=<x>`, `cut` what the factor leaves out, `ask` and `out` being the
//! testbed's (`cg-couple`, options `ask` and `inverse`).
//!
//! Contents:
//! - `pub const Inverse = struct`: `L^-1` in both orders.
//! - `pub fn now(io: std.Io) u64`, `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const exec = @import("exec");
const solver = @import("solver");
const assembly = @import("assembly");
const techniques = @import("techniques");
const description = @import("description");
const held = solver.linear.held;
const sparse_lu = solver.linear.sparse_lu;
const technique = techniques.Module(.charge_flux_mna);

/// Columns a worker takes at a time.
const group = 32;
/// The weight the session's own trial cuts the structure at (`run/admission.zig`).
const trial_weight = 2e12;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    if (arguments.len != 8) return error.Usage;
    const workers = try std.fmt.parseInt(u32, arguments[4]["workers=".len..], 10);
    const runs = try std.fmt.parseInt(u32, arguments[5]["runs=".len..], 10);
    const thin = try std.fmt.parseFloat(f32, arguments[6]["thin=".len..]);
    const cut = try std.fmt.parseFloat(f64, arguments[7]["cut=".len..]);

    const parsed = try description.parse(arena, try std.Io.Dir.cwd().readFileAlloc(io, arguments[1], arena, .limited(1 << 30)));
    var circuit = try description.build(gpa, parsed);
    defer circuit.deinit();
    const ask = try readAsk(arena, try std.Io.Dir.cwd().readFileAlloc(io, arguments[2], arena, .limited(1 << 30)), &circuit, parsed.names);
    var pool: exec.Pool = try .init(gpa, io, workers);
    defer pool.deinit(gpa);
    var ledger: probe.Ledger = try .init(gpa, workers, 1);
    defer ledger.deinit(gpa);
    const site: assembly.Site = .{ .io = io, .ledger = &ledger, .worker = 0, .query = .from(0) };

    // As a session does (`run/topology.zig`, `admission.heldEntries`), but at the operating point.
    var layout: assembly.Layout = try .init(gpa, &circuit);
    defer layout.deinit(gpa);
    var system = try technique.unknowns(gpa, &circuit, layout);
    defer system.deinit();
    if (!try technique.reduce(&system, gpa, &circuit)) return error.NoGroundedSource;
    const split = &system.reduced.?.split;
    var sparse: sparse_lu.Symbolic = try .init(gpa, split.pattern, .minimum_degree);
    defer sparse.deinit(gpa);
    var structure = (try held.Structure.init(gpa, split.pattern, sparse.column_of_step)) orelse return error.NoDiagonal;
    defer structure.deinit();
    var stage: assembly.Stage = try .init(gpa, &circuit, layout, 1, .none);
    defer stage.deinit(gpa);
    var planes: technique.Planes = try .init(gpa, &system, 1);
    defer planes.deinit(gpa);
    assembly.seedLimits(&circuit, layout, &stage, ask.x, &pool);
    assembly.linearize(.step_size, &circuit, layout, &stage, ask.x, &pool, .w1, site);
    technique.stampLinear(&system, &circuit, stage, &planes, circuit.voltage_sources.volts, &pool, .w1, site);
    assembly.linearize(.iteration, &circuit, layout, &stage, ask.x, &pool, .w1, site);
    const linearised: technique.Linearised = .{ .circuit = &circuit, .layout = layout, .system = &system, .stage = &stage, .planes = &planes };
    const passive = linearised.passive();
    const plane = try gpa.alloc(f64, structure.slot_count);
    defer gpa.free(plane);
    try passive.fill(passive.context, gpa, &pool, 0, trial_weight, plane);
    _ = try held.fit(gpa, split.pattern, &structure, plane) orelse return error.NoFactor;
    if (structure.n != ask.unknowns) return error.OtherUnknowns;

    const symbolic: held.Symbolic = .{ .structure = &structure, .exact = .{ .symbolic = &sparse }, .options = .{ .cut = cut } };
    const place = try placesOf(arena, &structure, split.unknowns, ask.unknown_of, circuit.unknown_count);
    var out = try std.Io.Dir.cwd().createFile(io, arguments[3], .{});
    defer out.close(io);
    var buffer: [1 << 16]u8 = undefined;
    var writer = out.writer(io, &buffer);
    const took = try arena.alloc([4]u64, runs);
    std.debug.print("n {d}, {d} parts, {d} workers, thin {e}, cut {e}\n", .{ structure.n, structure.tree.parts, workers, thin, cut });
    for (ask.weights) |weight| {
        for (took, 0..) |*ns, turn| {
            const start = now(io);
            try passive.fill(passive.context, gpa, &pool, 0, weight, plane);
            const filled = now(io);
            var numeric: held.Numeric = try .init(gpa, symbolic, 1);
            defer numeric.deinit(gpa);
            // Fills the matrix again and lays the sweeps out, which the card path needs neither of: the first is taken off below.
            _ = try held.factor(symbolic, &numeric, .{ .jacobian = plane, .jacobian_step = &.{}, .weights = &.{weight}, .passive = passive }, .{}, gpa, &pool, .w4);
            const factored = now(io);
            const sweeps = numeric.lanes[0].shelf.sweeps();
            var made = try Inverse.init(gpa, &pool, &structure, sweeps.lists, thin);
            defer made.deinit(gpa);
            const inverted = now(io);
            ns.* = .{ filled - start, (factored - filled) -| (filled - start), made.columns_ns - factored, inverted - made.columns_ns };
            if (turn + 1 < runs) continue;
            const off = try made.against(arena, sweeps.inverse, try sweeps.layoutFor(gpa, &structure, &pool, 1));
            try made.write(&writer.interface, weight, place, sweeps.inverse);
            var middle: [4]f64 = undefined;
            for (&middle, 0..) |*value, part| value.* = median(took, part);
            std.debug.print("weight {e:.3}: factor of {d} entries {d:.2} ms, inverse of {d} {d:.2} ms, its other order {d:.2} ms, IN ALL {d:.2} ms; the matrix {d:.2} ms; {e:.1} from the sweeps\n", .{
                weight, sweeps.entries / 2, middle[1], made.others[0].len, middle[2], middle[3], middle[1] + middle[2] + middle[3], middle[0], off,
            });
        }
    }
    try writer.interface.flush();
}

// ---- private ----

/// `L^-1` without its small entries, its unit diagonal kept, by columns and by rows.
pub const Inverse = struct {
    starts: [2][]u32,
    others: [2][]u16,
    values: [2][]f32,
    columns_ns: u64,

    pub fn init(gpa: Allocator, pool: *exec.Pool, structure: *const held.Structure, lists: anytype, thin: f32) !Inverse {
        const n = structure.n;
        assert(n < 1 << 16);
        const Lists = @TypeOf(lists);
        const Making = struct {
            gpa: Allocator,
            structure: *const held.Structure,
            lists: Lists,
            thin: f32,
            next: std.atomic.Value(u32) = .init(0),
            found: []Found,
            counts: []u32,
            made: *Inverse = undefined,
            parts: u32,
            failed: std.atomic.Value(bool) = .init(false),

            /// What one worker found, and where each group of columns lies in it.
            const Found = struct { others: std.ArrayList(u16) = .empty, values: std.ArrayList(f32) = .empty, groups: std.ArrayList([2]u32) = .empty };
            const Making = @This();

            fn columns(making: *Making, _: u32, worker: u32) void {
                making.walk(&making.found[worker]) catch making.failed.store(true, .release);
            }

            fn walk(making: *Making, found: *Found) !void {
                const count = making.structure.n;
                const y = try making.gpa.alloc(f32, count);
                defer making.gpa.free(y);
                const met = try making.gpa.alloc(u64, @divCeil(count, 64));
                defer making.gpa.free(met);
                @memset(y, 0);
                @memset(met, 0);
                const tree = &making.structure.tree;
                while (true) {
                    const index = making.next.fetchAdd(1, .monotonic);
                    const from = index * group;
                    if (from >= count) return;
                    try found.groups.append(making.gpa, .{ index, @intCast(found.others.items.len) });
                    for (from..@min(count, from + group)) |j| {
                        const before = found.others.items.len;
                        y[j] = 1;
                        met[j / 64] |= @as(u64, 1) << @intCast(j % 64);
                        var word = j / 64;
                        while (word < met.len) : (word += 1) while (met[word] != 0) {
                            const k = word * 64 + @ctz(met[word]);
                            met[word] &= met[word] - 1;
                            const value = y[k];
                            y[k] = 0;
                            if (@abs(value) < making.thin) continue;
                            try found.others.append(making.gpa, @intCast(k));
                            try found.values.append(making.gpa, value);
                            const node = tree.node_of[k];
                            const own = &making.lists[node].own;
                            const local = k - tree.nodes[node].rows.from;
                            const first = own.starts.items[local];
                            const end = own.starts.items[local + 1];
                            for (own.others.items[first..end], own.values.items[first..end]) |i, l| {
                                y[i] -= l * value;
                                met[i / 64] |= @as(u64, 1) << @intCast(i % 64);
                            }
                        };
                        making.counts[j] = @intCast(found.others.items.len - before);
                    }
                }
            }

            /// Copies worker `w`'s columns to their places.
            fn gather(making: *Making, w: u32, _: u32) void {
                const found = &making.found[w];
                for (found.groups.items, 0..) |entry, g| {
                    const end = if (g + 1 < found.groups.items.len) found.groups.items[g + 1][1] else found.others.items.len;
                    const to = making.made.starts[0][entry[0] * group];
                    @memcpy(making.made.others[0][to..][0 .. end - entry[1]], found.others.items[entry[1]..end]);
                    @memcpy(making.made.values[0][to..][0 .. end - entry[1]], found.values.items[entry[1]..end]);
                }
            }

            fn columnsOf(making: *const Making, part: u32) [2]usize {
                const count: u64 = making.structure.n;
                return .{ @intCast(count * part / making.parts), @intCast(count * (part + 1) / making.parts) };
            }

            fn countRows(making: *Making, part: u32, _: u32) void {
                const count = making.structure.n;
                const own = making.counts[@as(usize, part) * count ..][0..count];
                @memset(own, 0);
                const range = making.columnsOf(part);
                for (making.made.others[0][making.made.starts[0][range[0]]..making.made.starts[0][range[1]]]) |row| own[row] += 1;
            }

            fn turn(making: *Making, part: u32, _: u32) void {
                const count = making.structure.n;
                const own = making.counts[@as(usize, part) * count ..][0..count];
                const range = making.columnsOf(part);
                const made = making.made;
                for (range[0]..range[1]) |j| for (made.starts[0][j]..made.starts[0][j + 1]) |p| {
                    const to = &own[made.others[0][p]];
                    made.others[1][to.*] = @intCast(j);
                    made.values[1][to.*] = made.values[0][p];
                    to.* += 1;
                };
            }
        };
        const workers = pool.workerCount();
        const found = try gpa.alloc(Making.Found, workers);
        defer gpa.free(found);
        @memset(found, .{});
        defer for (found) |*own| inline for (.{ &own.others, &own.values, &own.groups }) |list| list.deinit(gpa);
        const counts = try gpa.alloc(u32, @as(usize, n) * workers);
        defer gpa.free(counts);
        var making: Making = .{ .gpa = gpa, .structure = structure, .lists = lists, .thin = thin, .found = found, .counts = counts, .parts = workers };
        pool.run(workers, &making, Making.columns);
        if (making.failed.load(.acquire)) return error.OutOfMemory;

        var made: Inverse = undefined;
        for (&made.starts) |*starts| starts.* = try gpa.alloc(u32, n + 1);
        made.starts[0][0] = 0;
        for (counts[0..n], 0..) |count, j| made.starts[0][j + 1] = made.starts[0][j] + count;
        const entries = made.starts[0][n];
        for (&made.others, &made.values) |*others, *values| {
            others.* = try gpa.alloc(u16, entries);
            values.* = try gpa.alloc(f32, entries);
        }
        making.made = &made;
        pool.run(workers, &making, Making.gather);
        made.columns_ns = clock();
        pool.run(workers, &making, Making.countRows);
        var at: u32 = 0;
        for (0..n) |row| {
            made.starts[1][row] = at;
            for (0..workers) |part| {
                const count = &counts[part * n + row];
                const here = count.*;
                count.* = at;
                at += here;
            }
        }
        made.starts[1][n] = at;
        assert(at == entries);
        pool.run(workers, &making, Making.turn);
        return made;
    }

    pub fn deinit(made: *Inverse, gpa: Allocator) void {
        for (made.starts, made.others, made.values) |starts, others, values| {
            gpa.free(starts);
            gpa.free(others);
            gpa.free(values);
        }
        made.* = undefined;
    }

    /// The largest difference between `Y' D^-1 Y b` and the factor's sweeps of the same `b`, over the largest value.
    fn against(made: *const Inverse, arena: Allocator, inverse: []const f32, layout: anytype) !f64 {
        const n = inverse.len;
        const memory = try arena.alloc(f32, 5 * (n + 1));
        @memset(memory, 0);
        const b = memory[0..n];
        const w = memory[n .. 2 * n + 1];
        const aside = memory[2 * n + 1 ..][0 .. n + 1];
        const t = memory[3 * n + 2 ..][0..n];
        for (b, 0..) |*value, k| value.* = @sin(@as(f32, @floatFromInt(k)));
        @memcpy(w[0..n], b);
        layout.apply(w, aside);
        for (t, inverse, 0..) |*sum, d, row| {
            for (made.starts[1][row]..made.starts[1][row + 1]) |p| sum.* += made.values[1][p] * b[made.others[1][p]];
            sum.* *= d;
        }
        var off: f64 = 0;
        var most: f64 = 0;
        for (0..n) |column| {
            var sum: f32 = 0;
            for (made.starts[0][column]..made.starts[0][column + 1]) |p| sum += made.values[0][p] * t[made.others[0][p]];
            off = @max(off, @abs(sum - w[column]));
            most = @max(most, @abs(w[column]));
        }
        return off / most;
    }

    /// One record of `inverse=`: the weight, the sizes, each unknown's step, the columns, `1 / D`.
    fn write(made: *const Inverse, writer: *std.Io.Writer, weight: f64, place: []const u32, inverse: []const f32) !void {
        try writer.writeAll(std.mem.asBytes(&weight));
        try writer.writeAll(std.mem.sliceAsBytes(&[2]u32{ @intCast(place.len), @intCast(made.others[0].len) }));
        try writer.writeAll(std.mem.sliceAsBytes(place));
        try writer.writeAll(std.mem.sliceAsBytes(made.starts[0]));
        try writer.writeAll(std.mem.sliceAsBytes(made.others[0]));
        try writer.writeAll(std.mem.sliceAsBytes(made.values[0]));
        try writer.writeAll(std.mem.sliceAsBytes(inverse));
    }
};

/// The testbed's question: the start, one value an unknown of the core, which
/// of its own unknowns each is (`maxInt` for none), and the weights.
const Ask = struct { x: []f64, unknown_of: []u32, unknowns: u32, weights: []const f64 };

fn readAsk(arena: Allocator, text: []const u8, circuit: *const core.circuit.Circuit, names: []const []const u8) !Ask {
    var index_of: std.StringHashMapUnmanaged(u32) = .empty;
    for (names, 0..) |name, index| try index_of.put(arena, name, @intCast(index));
    const x = try arena.alloc(f64, @as(usize, circuit.unknown_count) + 1);
    @memset(x, 0);
    const unknown_of = try arena.alloc(u32, circuit.unknown_count);
    @memset(unknown_of, std.math.maxInt(u32));
    var weights: std.ArrayList(f64) = .empty;
    var unknowns: u32 = 0;
    var lines = std.mem.tokenizeScalar(u8, text, '\n');
    while (lines.next()) |line| {
        var fields = std.mem.tokenizeScalar(u8, line, ' ');
        const head = fields.next().?;
        if (std.mem.eql(u8, head, "shift")) {
            try weights.append(arena, try std.fmt.parseFloat(f64, fields.next().?));
            continue;
        }
        const unknown = core.circuit.Circuit.unknownOf(.from(index_of.get(fields.next().?) orelse return error.UnknownNode)).index();
        x[unknown] = try std.fmt.parseFloat(f64, fields.next().?);
        const theirs = try std.fmt.parseInt(i32, fields.next().?, 10);
        if (theirs < 0) continue;
        unknown_of[unknown] = @intCast(theirs);
        unknowns += 1;
    }
    return .{ .x = x, .unknown_of = unknown_of, .unknowns = unknowns, .weights = weights.items };
}

/// Per unknown of the testbed, the step the factor eliminates it at.
fn placesOf(arena: Allocator, structure: *const held.Structure, own: []const u32, unknown_of: []const u32, whole: u32) ![]u32 {
    assert(unknown_of.len == whole);
    const place = try arena.alloc(u32, structure.n);
    @memset(place, std.math.maxInt(u32));
    for (structure.unknown_of, 0..) |reduced, step| {
        const theirs = unknown_of[own[reduced]];
        if (theirs >= place.len or place[theirs] != std.math.maxInt(u32)) return error.OtherUnknowns;
        place[theirs] = @intCast(step);
    }
    return place;
}

var shared_io: std.Io = undefined;

fn clock() u64 {
    return now(shared_io);
}

/// Nanoseconds on `io`'s clock, which `Inverse.init` then times itself by.
pub fn now(io: std.Io) u64 {
    shared_io = io;
    return @intCast(std.Io.Timestamp.now(io, .awake).nanoseconds);
}

fn median(took: []const [4]u64, part: usize) f64 {
    var values: [64]u64 = undefined;
    for (took, values[0..took.len]) |ns, *value| value.* = ns[part];
    std.mem.sort(u64, values[0..took.len], {}, std.sort.asc(u64));
    return @as(f64, @floatFromInt(values[took.len / 2])) / 1e6;
}
