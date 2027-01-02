//! Times the linear solver's own bodies on one circuit's Jacobian pattern,
//! one thread: the replay (column walk, supernode runs, tiles; real and
//! complex; 1, 8, 64 lanes and one 64-lane group of a wide batch), the solves, the
//! sparse product, GMRES, the dense factors, the spectral transforms and
//! the symbolic step. One line per kernel: nanoseconds a call, floating-point
//! operations a call, operations a core cycle (the clock measured by a
//! chain of adds). Then prefetch and huge-page A/B copies of the bodies
//! that index through an array. Synthetic values: every frozen pivot holds.
//!
//! Contents:
//! - `pub fn dump(gpa: Allocator, io: std.Io, circuit: *const Circuit, path: []const u8) !void`
//! - `pub fn run(gpa: Allocator, io: std.Io, circuit: *const Circuit, names: []const []const u8) !void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const eigen = @import("eigen");
const matrix_module = @import("matrix");
const assembly = @import("assembly");
const small_signal = @import("small_signal");
const Circuit = core.circuit.Circuit;
const Lanes = core.lanes.Lanes;
const sparse_lu = @import("sparse_lu");
const Symbolic = sparse_lu.Symbolic;
const technique = @import("technique");

const memory_max = 700 << 20;

const Bench = struct {
    io: std.Io,
    hertz: f64,
    names: []const []const u8,

    pub fn wanted(bench: Bench, name: []const u8) bool {
        if (bench.names.len == 0) return true;
        for (bench.names) |prefix| if (std.mem.startsWith(u8, name, prefix)) return true;
        return false;
    }

    /// The median and the least of 11 samples of at least 8 ms each of `body(context)`.
    pub fn time(bench: Bench, name: []const u8, flops: f64, context: anytype, comptime body: anytype) void {
        if (!bench.wanted(name)) return;
        body(context);
        var repeats: u64 = 1;
        while (true) {
            const spent = bench.sample(repeats, context, body);
            if (spent > 8_000_000) break;
            repeats = if (spent < 100_000) repeats * 16 else repeats * (1 + 10_000_000 / spent);
        }
        var samples: [11]u64 = undefined;
        for (&samples) |*sample_| sample_.* = bench.sample(repeats, context, body);
        std.mem.sort(u64, &samples, {}, std.sort.asc(u64));
        const of: f64 = @floatFromInt(repeats);
        const nanoseconds = @as(f64, @floatFromInt(samples[5])) / of;
        std.debug.print("kernel\t{s}\t{d:.1}\tmin\t{d:.1}\tflops\t{d:.0}\tflops/cycle\t{d:.2}\tns/flop\t{d:.4}\n", .{ name, nanoseconds, @as(f64, @floatFromInt(samples[0])) / of, flops, flops / (nanoseconds * 1e-9 * bench.hertz), nanoseconds / @max(flops, 1) });
    }

    fn sample(bench: Bench, repeats: u64, context: anytype, comptime body: anytype) u64 {
        const start: std.Io.Timestamp = .now(bench.io, .awake);
        for (0..repeats) |_| {
            body(context);
            asm volatile ("" ::: .{ .memory = true });
        }
        return @intCast(start.durationTo(.now(bench.io, .awake)).nanoseconds);
    }
};

/// The core's clock: a chain of dependent adds, one a cycle.
fn clock(io: std.Io) f64 {
    var best: f64 = 0;
    for (0..5) |_| {
        const start: std.Io.Timestamp = .now(io, .awake);
        var x: u64 = 1;
        for (0..200_000) |_| {
            x = asm volatile (".rept 100\n add %[x], %[x]\n.endr"
                : [x] "=r" (-> u64),
                : [_] "0" (x),
                : .{ .cc = true });
        }
        std.mem.doNotOptimizeAway(x);
        const spent: f64 = @floatFromInt(start.durationTo(.now(io, .awake)).nanoseconds);
        best = @max(best, 20_000_000 / (spent * 1e-9));
    }
    return best;
}

pub fn run(gpa: Allocator, io: std.Io, circuit: *const Circuit, names: []const []const u8) !void {
    const bench: Bench = .{ .io = io, .hertz = clock(io), .names = names };
    std.debug.print("clock\t{d:.3}\tGHz\n", .{bench.hertz * 1e-9});
    var layout: assembly.Layout = try .init(gpa, circuit);
    defer layout.deinit(gpa);
    var system = try technique.unknowns(gpa, circuit, layout);
    defer system.deinit();
    const Setup = struct { gpa: Allocator, circuit: *const Circuit, layout: *const assembly.Layout };
    const setup: Setup = .{ .gpa = gpa, .circuit = circuit, .layout = &layout };
    bench.time("setup/layout", 0, &setup, struct {
        fn body(c: *const Setup) void {
            var made = assembly.Layout.init(c.gpa, c.circuit) catch unreachable;
            made.deinit(c.gpa);
        }
    }.body);
    bench.time("setup/unknowns", 0, &setup, struct {
        fn body(c: *const Setup) void {
            var made = technique.unknowns(c.gpa, c.circuit, c.layout.*) catch unreachable;
            made.deinit();
        }
    }.body);
    const pattern = system.conductance.pattern;
    var symbolic: Symbolic = try .init(gpa, pattern, .minimum_degree);
    defer symbolic.deinit(gpa);
    const counts = symbolic.counts;
    std.debug.print("pattern\tn\t{d}\tslots\t{d}\tnnzL\t{d}\tnnzU\t{d}\tpairs\t{d}\tdepth\t{d}\tsupernodes\t{d}\twidest\t{d}\tlane_bytes\t{d}\n", .{ symbolic.n, pattern.slotCount(), symbolic.lower_steps.len, symbolic.upper_steps.len, counts.pairs, counts.depth, counts.supernodes, counts.widest_supernode, 12 * (symbolic.lower_steps.len + symbolic.upper_steps.len) + 16 * @as(usize, symbolic.n) });

    try realFactors(gpa, bench, &symbolic, 1, 1, "L1");
    try realFactors(gpa, bench, &symbolic, 8, 8, "L8");
    try realFactors(gpa, bench, &symbolic, 64, 64, "L64");
    try realFactors(gpa, bench, &symbolic, 1024, 64, "L1024");
    try complexFactors(gpa, bench, &symbolic, 1, 1, "L1");
    try complexFactors(gpa, bench, &symbolic, 64, 64, "L64");
    try complexFactors(gpa, bench, &symbolic, 1001, 64, "L1001");
    try tiles(gpa, bench, &symbolic);
    try symbolics(gpa, bench, pattern);
    try freshes(gpa, io, bench, &symbolic);
    try products(gpa, io, bench, pattern);
    try fills(gpa, bench, pattern, system.capacitance_slots);
    if (bench.names.len == 0 or bench.wanted("dense")) try dense(gpa, bench);
    if (bench.names.len == 0 or bench.wanted("spectral")) try spectra(gpa, bench);
}

/// Writes the circuit's Jacobian pattern: `n`, the slot count, the column starts, the rows, all u32.
pub fn dump(gpa: Allocator, io: std.Io, circuit: *const Circuit, path: []const u8) !void {
    var layout: assembly.Layout = try .init(gpa, circuit);
    defer layout.deinit(gpa);
    var system = try technique.unknowns(gpa, circuit, layout);
    defer system.deinit();
    const pattern = system.conductance.pattern;
    var file = try std.Io.Dir.cwd().createFile(io, path, .{});
    defer file.close(io);
    var buffer: [1 << 16]u8 = undefined;
    var writer = file.writer(io, &buffer);
    try writer.interface.writeAll(std.mem.sliceAsBytes(&[_]u32{ pattern.unknownCount(), pattern.slotCount() }));
    try writer.interface.writeAll(std.mem.sliceAsBytes(pattern.column_starts));
    try writer.interface.writeAll(std.mem.sliceAsBytes(pattern.row_of));
    try writer.interface.flush();
}

// ---- private ----

/// Each column's pivot entry 2 + the column's entry count, the others in [-1, 0).
fn valuesOf(gpa: Allocator, symbolic: *const Symbolic, lanes: usize) ![]f64 {
    const values = try gpa.alloc(f64, symbolic.step_of_slot.len * lanes);
    var prng: std.Random.DefaultPrng = .init(0xfac7);
    const random = prng.random();
    for (0..symbolic.n) |step| {
        const column = symbolic.column_of_step[step];
        const start = symbolic.column_starts[column];
        const end = symbolic.column_starts[column + 1];
        for (start..end) |slot| for (0..lanes) |lane| {
            values[slot * lanes + lane] = if (symbolic.step_of_slot[slot] == step) 2 + @as(f64, @floatFromInt(end - start)) else -random.float(f64);
        };
    }
    return values;
}

const Planes = struct {
    lower: []f64,
    upper: []f64,
    diagonal: []f64,
    work: []f64,

    pub fn init(gpa: Allocator, symbolic: *const Symbolic, lanes: usize) !Planes {
        const planes: Planes = .{
            .lower = try gpa.alloc(f64, symbolic.lower_steps.len * lanes),
            .upper = try gpa.alloc(f64, symbolic.upper_steps.len * lanes),
            .diagonal = try gpa.alloc(f64, symbolic.n * lanes),
            .work = try gpa.alloc(f64, symbolic.n * lanes),
        };
        inline for (.{ planes.lower, planes.upper, planes.diagonal, planes.work }) |plane| @memset(plane, 0);
        return planes;
    }

    pub fn deinit(planes: Planes, gpa: Allocator) void {
        inline for (.{ planes.lower, planes.upper, planes.diagonal, planes.work }) |plane| gpa.free(plane);
    }
};

/// What a sweep of a batch's first `used` lanes at width `W` runs on.
fn Batch(comptime Plane: type) type {
    return struct { symbolic: *const Symbolic, values: Plane, planes: PlanesOf(Plane), rhs: Plane, estimates: []f64, lanes: usize, used: usize };
}

fn PlanesOf(comptime Plane: type) type {
    return struct { lower: Plane, upper: Plane, diagonal: Plane, work: Plane };
}

const Body = enum { factor_columns, factor_supernodes, solve_columns, solve_transposed };

fn sweepOf(comptime Plane: type, comptime W: usize, comptime body: Body) fn (*const Batch(Plane)) void {
    return struct {
        fn sweep(batch: *const Batch(Plane)) void {
            const F = Lanes(f64, W);
            const s = batch.symbolic;
            const n: usize = s.n;
            // A solve in place, repeated, would shrink to denormals: each call starts from ones.
            if (@backingInt(body) > @backingInt(Body.factor_supernodes)) ones(batch.rhs);
            var first: usize = 0;
            while (first + W <= batch.used) : (first += W) switch (body) {
                .factor_columns => std.mem.doNotOptimizeAway(sparse_lu.refactorLanes(F, s, batch.values, batch.planes, batch.estimates, batch.estimates[batch.lanes..], n, batch.lanes, first, 1e-3, 1e-13)),
                .factor_supernodes => std.mem.doNotOptimizeAway(sparse_lu.refactorSupernodes(F, s, batch.values, batch.planes, batch.estimates, batch.estimates[batch.lanes..], n, batch.lanes, first, 1e-3, 1e-13)),
                .solve_columns => sparse_lu.solveLanes(F, s, batch.planes, batch.rhs, n, batch.lanes, first),
                .solve_transposed => sparse_lu.solveTransposedReplay(F, .per_lane, s, batch.planes, batch.rhs, batch.lanes, first),
            };
        }
    }.sweep;
}

fn ones(plane: anytype) void {
    if (@TypeOf(plane) == []f64) return @memset(plane, 1);
    @memset(plane.re, 1);
    @memset(plane.im, 1);
}

fn timeBatch(bench: Bench, comptime Plane: type, comptime element: []const u8, comptime tag: []const u8, batch: *const Batch(Plane), comptime widths: anytype) void {
    const complex = Plane != []f64;
    const s = batch.symbolic;
    const used: f64 = @floatFromInt(batch.used);
    const pair: f64 = if (complex) 8 else 2;
    const quotient: f64 = if (complex) 11 else 1;
    const n: f64 = @floatFromInt(s.n);
    const nnz_lower: f64 = @floatFromInt(s.lower_steps.len);
    const nnz_upper: f64 = @floatFromInt(s.upper_steps.len);
    const factor_flops = used * (pair * @as(f64, @floatFromInt(s.counts.pairs)) + quotient * nnz_lower);
    const solve_flops = used * (pair * (nnz_lower + nnz_upper) + quotient * n);
    inline for (widths) |W| {
        inline for (comptime std.enums.values(Body)) |body| {
            const flops = if (@backingInt(body) <= @backingInt(Body.factor_supernodes)) factor_flops else solve_flops;
            bench.time(std.fmt.comptimePrint("{s}/{s}/{s}/W{d}", .{ @tagName(body), element, tag, W }), flops, batch, sweepOf(Plane, W, body));
        }
    }
}

fn fits(symbolic: *const Symbolic, lanes: usize, parts: usize) bool {
    return 8 * parts * lanes * (symbolic.lower_steps.len + symbolic.upper_steps.len + symbolic.step_of_slot.len + 3 * @as(usize, symbolic.n)) < memory_max;
}

fn realFactors(gpa: Allocator, bench: Bench, symbolic: *const Symbolic, comptime lanes: usize, used: usize, comptime tag: []const u8) !void {
    if (!bench.wanted("factor") and !bench.wanted("solve") and !anyNamed(bench, "/real/" ++ tag)) return;
    if (!fits(symbolic, lanes, 1)) return;
    const values = try valuesOf(gpa, symbolic, lanes);
    defer gpa.free(values);
    const planes: Planes = try .init(gpa, symbolic, lanes);
    defer planes.deinit(gpa);
    const rhs = try gpa.alloc(f64, symbolic.n * lanes);
    defer gpa.free(rhs);
    @memset(rhs, 1);
    const estimates = try gpa.alloc(f64, 2 * lanes);
    defer gpa.free(estimates);
    const batch: Batch([]f64) = .{ .symbolic = symbolic, .values = values, .planes = .{ .lower = planes.lower, .upper = planes.upper, .diagonal = planes.diagonal, .work = planes.work }, .rhs = rhs, .estimates = estimates, .lanes = lanes, .used = used };
    sweepOf([]f64, 1, .factor_columns)(&batch);
    timeBatch(bench, []f64, "real", tag, &batch, if (lanes == 1) .{1} else if (lanes == 8) .{8} else if (lanes == 64) .{ 4, 8, 64 } else .{ 4, 8 });
}

fn anyNamed(bench: Bench, part: []const u8) bool {
    for (bench.names) |name| if (std.mem.find(u8, name, part) != null) return true;
    return false;
}

fn complexFactors(gpa: Allocator, bench: Bench, symbolic: *const Symbolic, comptime lanes: usize, used: usize, comptime tag: []const u8) !void {
    if (!bench.wanted("factor") and !bench.wanted("solve") and !anyNamed(bench, "/complex/" ++ tag)) return;
    if (!fits(symbolic, lanes, 2)) return;
    const Split = sparse_lu.Split([]f64);
    const re = try valuesOf(gpa, symbolic, lanes);
    defer gpa.free(re);
    const im = try gpa.dupe(f64, re);
    defer gpa.free(im);
    for (im) |*value| value.* *= 0.3;
    const a: Planes = try .init(gpa, symbolic, lanes);
    defer a.deinit(gpa);
    const b: Planes = try .init(gpa, symbolic, lanes);
    defer b.deinit(gpa);
    const rhs = try gpa.alloc(f64, 2 * symbolic.n * lanes);
    defer gpa.free(rhs);
    @memset(rhs, 1);
    const estimates = try gpa.alloc(f64, 2 * lanes);
    defer gpa.free(estimates);
    const batch: Batch(Split) = .{
        .symbolic = symbolic,
        .values = .{ .re = re, .im = im },
        .planes = .{ .lower = .{ .re = a.lower, .im = b.lower }, .upper = .{ .re = a.upper, .im = b.upper }, .diagonal = .{ .re = a.diagonal, .im = b.diagonal }, .work = .{ .re = a.work, .im = b.work } },
        .rhs = .{ .re = rhs[0 .. symbolic.n * lanes], .im = rhs[symbolic.n * lanes ..] },
        .estimates = estimates,
        .lanes = lanes,
        .used = used,
    };
    sweepOf(Split, 1, .factor_columns)(&batch);
    timeBatch(bench, Split, "complex", tag, &batch, if (lanes == 1) .{1} else if (lanes == 64) .{ 4, 8, 64 } else .{ 4, 8 });
}

fn tiles(gpa: Allocator, bench: Bench, symbolic: *const Symbolic) !void {
    if (!bench.wanted("tiles")) return;
    const width = sparse_lu.front.tileWidth(f64);
    const Plan = sparse_lu.tile.Plan(width);
    std.debug.print("tiles\twidth\t{d}\tpays\t{}\n", .{ width, sparse_lu.tile.pays(symbolic) });
    bench.time("tiles/plan", 0, &.{ gpa, symbolic }, struct {
        fn body(context: *const struct { Allocator, *const Symbolic }) void {
            var plan = Plan.init(context[0], context[1], sparse_lu.tile.lane_use_min) catch unreachable;
            plan.deinit(context[0]);
        }
    }.body);
    var plan: Plan = try .init(gpa, symbolic, sparse_lu.tile.lane_use_min);
    defer plan.deinit(gpa);
    std.debug.print("tiles\tcount\t{d}\ttiled_pairs\t{d}\tof\t{d}\n", .{ plan.tile_count, plan.tiled_pairs, symbolic.counts.pairs });
    const values = try valuesOf(gpa, symbolic, 1);
    defer gpa.free(values);
    const planes: Planes = try .init(gpa, symbolic, 1);
    defer planes.deinit(gpa);
    const plane = try gpa.alloc(f64, @as(usize, symbolic.n) * width);
    defer gpa.free(plane);
    var estimates: [2]f64 = undefined;
    const Context = struct { symbolic: *const Symbolic, plan: *const Plan, values: []f64, planes: struct { lower: []f64, upper: []f64, diagonal: []f64, work: []f64, tile: []f64 }, estimates: *[2]f64 };
    const context: Context = .{ .symbolic = symbolic, .plan = &plan, .values = values, .planes = .{ .lower = planes.lower, .upper = planes.upper, .diagonal = planes.diagonal, .work = planes.work, .tile = plane }, .estimates = &estimates };
    const flops = 2 * @as(f64, @floatFromInt(symbolic.counts.pairs)) + @as(f64, @floatFromInt(symbolic.lower_steps.len));
    bench.time("tiles/refactor", flops, &context, struct {
        fn body(c: *const Context) void {
            std.mem.doNotOptimizeAway(sparse_lu.tile.refactor(f64, width, c.symbolic, c.plan, c.values, c.planes, c.estimates[0..1], c.estimates[1..2], 1e-3, 1e-13));
        }
    }.body);
}

fn symbolics(gpa: Allocator, bench: Bench, pattern: core.pattern.Pattern) !void {
    const Context = struct { gpa: Allocator, pattern: core.pattern.Pattern };
    inline for (.{ sparse_lu.Ordering.natural, sparse_lu.Ordering.minimum_degree, sparse_lu.Ordering.nested_dissection }) |ordering| {
        // The natural order of a mesh fills in without bound.
        if (ordering != .natural or pattern.unknownCount() <= 3000) bench.time("symbolic/" ++ @tagName(ordering), 0, &Context{ .gpa = gpa, .pattern = pattern }, struct {
            fn body(c: *const Context) void {
                var made = Symbolic.init(c.gpa, c.pattern, ordering) catch unreachable;
                made.deinit(c.gpa);
            }
        }.body);
    }
    const n = pattern.unknownCount();
    const row_of_column = try gpa.alloc(u32, n);
    defer gpa.free(row_of_column);
    const Match = struct { gpa: Allocator, pattern: core.pattern.Pattern, out: []u32 };
    bench.time("symbolic/transversal", 0, &Match{ .gpa = gpa, .pattern = pattern, .out = row_of_column }, struct {
        fn body(c: *const Match) void {
            sparse_lu.transversal.match(c.gpa, c.pattern.column_starts, @ptrCast(c.pattern.row_of), c.out) catch unreachable;
        }
    }.body);
}

/// A batch's first factor (planes allocated, the replay on trial), and one
/// whose last pivot fails, so a fresh pivoted factor follows.
fn freshes(gpa: Allocator, io: std.Io, bench: Bench, symbolic: *const Symbolic) !void {
    if (!bench.wanted("first")) return;
    var pool: exec.Pool = try .init(gpa, io, 1);
    defer pool.deinit(gpa);
    const values = try valuesOf(gpa, symbolic, 1);
    defer gpa.free(values);
    const Context = struct { gpa: Allocator, pool: *exec.Pool, symbolic: *const Symbolic, values: []f64 };
    const context: Context = .{ .gpa = gpa, .pool = &pool, .symbolic = symbolic, .values = values };
    const body = struct {
        fn body(c: *const Context) void {
            var numeric = sparse_lu.Numeric.init(c.gpa, 1) catch unreachable;
            defer numeric.deinit(c.gpa);
            _ = sparse_lu.factor(c.symbolic, &numeric, c.values, .{ .relative = 1e-3, .absolute = 1e-13 }, c.gpa, c.pool, .w1) catch unreachable;
        }
    }.body;
    const flops = 2 * @as(f64, @floatFromInt(symbolic.counts.pairs));
    bench.time("first/trial", flops, &context, body);
    var last: u32 = 0;
    while (symbolic.lower_starts[last + 1] == symbolic.lower_starts[last]) last += 1;
    const column = symbolic.column_of_step[last];
    for (symbolic.column_starts[column]..symbolic.column_starts[column + 1]) |slot| {
        if (symbolic.step_of_slot[slot] == last) values[slot] = 1e-9;
    }
    bench.time("first/trial+pivoted", 2 * flops, &context, body);
}

fn products(gpa: Allocator, io: std.Io, bench: Bench, pattern: core.pattern.Pattern) !void {
    const n: usize = pattern.unknownCount();
    const rows: []const u32 = @ptrCast(pattern.row_of);
    const Context = struct { starts: []const u32, rows: []const u32, values: []f64, x: []f64, y: []f64 };
    inline for (.{ .{ 1, 1 }, .{ 8, 8 }, .{ 17, 8 } }) |shape| if (bench.wanted("apply")) {
        const lanes = shape[0];
        const W = shape[1];
        const values = try gpa.alloc(f64, pattern.slotCount() * lanes);
        defer gpa.free(values);
        const x = try gpa.alloc(f64, 2 * n * lanes);
        defer gpa.free(x);
        @memset(values, 0.5);
        @memset(x, 0.25);
        const context: Context = .{ .starts = pattern.column_starts, .rows = rows, .values = values, .x = x[0 .. n * lanes], .y = x[n * lanes ..] };
        bench.time(std.fmt.comptimePrint("apply/L{d}/W{d}", .{ lanes, W }), 2 * @as(f64, @floatFromInt(pattern.slotCount())) * lanes, &context, struct {
            fn body(c: *const Context) void {
                var first: usize = 0;
                while (first + W <= lanes) : (first += W) matrix_module.multiply(Lanes(f64, W), c.starts, c.rows, c.values.ptr, c.x.ptr, c.y.ptr, lanes, first);
                while (first < lanes) : (first += 1) matrix_module.multiply(Lanes(f64, 1), c.starts, c.rows, c.values.ptr, c.x.ptr, c.y.ptr, lanes, first);
            }
        }.body);
    };
    var pool: exec.Pool = try .init(gpa, io, 1);
    defer pool.deinit(gpa);
    // One Arnoldi step at basis size 20: 20 dots, 20 updates, a norm, a scaling.
    inline for (.{ 1, 8 }) |lanes| if (bench.wanted("gmres")) {
        var space: matrix_module.gmres.Space = try .init(gpa, @intCast(n), 21, lanes);
        defer space.deinit(gpa);
        const image = try gpa.alloc(f64, n * lanes);
        defer gpa.free(image);
        @memset(image, 0.5);
        for (0..21) |k| for (space.vector(k), 0..) |*entry, at| {
            entry.* = 1e-3 * @as(f64, @floatFromInt((at + k) % 7));
        };
        const Step = struct { space: *matrix_module.gmres.Space, image: []f64, pool: *exec.Pool, width: exec.Width };
        bench.time(std.fmt.comptimePrint("gmres/arnoldi19/L{d}", .{lanes}), @as(f64, @floatFromInt(n)) * lanes * (20 * 4 + 3), &Step{ .space = &space, .image = image, .pool = &pool, .width = if (lanes == 1) .w1 else .w8 }, struct {
            fn body(c: *const Step) void {
                @memset(c.image, 0.5);
                c.space.arnoldi(19, c.image, c.pool, c.width);
            }
        }.body);
    };
}

fn fills(gpa: Allocator, bench: Bench, pattern: core.pattern.Pattern, capacitance_slots: []const u32) !void {
    if (!bench.wanted("fill")) return;
    const slots: usize = pattern.slotCount();
    const g = try gpa.alloc(f64, slots);
    defer gpa.free(g);
    const c = try gpa.alloc(f64, capacitance_slots.len);
    defer gpa.free(c);
    @memset(g, 1);
    @memset(c, 1);
    const lanes = 64;
    const out = try gpa.alloc(f64, 2 * slots * lanes);
    defer gpa.free(out);
    const omega: [lanes]f64 = @splat(3);
    const points: [lanes]u32 = @splat(0);
    const Context = struct { points: small_signal.admittance.Points, lanes: *const [lanes]u32, omega: *const [lanes]f64, out: sparse_lu.Split([]f64) };
    const context: Context = .{ .points = .{ .point_count = 1, .conductance_slots = @intCast(slots), .conductance = g, .capacitance = c, .capacitance_slots = capacitance_slots }, .lanes = &points, .omega = &omega, .out = .{ .re = out[0 .. slots * lanes], .im = out[slots * lanes ..] } };
    bench.time("fill/admittance/L64", @floatFromInt(capacitance_slots.len * lanes), &context, struct {
        fn body(k: *const Context) void {
            small_signal.admittance.fill(k.points, k.lanes, k.omega, k.out);
        }
    }.body);
}

fn dense(gpa: Allocator, bench: Bench) !void {
    var prng: std.Random.DefaultPrng = .init(7);
    const random = prng.random();
    inline for (.{ 200, 600 }) |n| {
        const matrix = try gpa.alloc(f64, 2 * n * n + 2 * n);
        defer gpa.free(matrix);
        for (matrix) |*value| value.* = random.float(f64) - 0.5;
        const Context = struct { matrix: []f64 };
        bench.time(std.fmt.comptimePrint("dense/solveDense/n{d}", .{n}), 2.0 / 3.0 * @as(f64, n) * n * n, &Context{ .matrix = matrix }, struct {
            fn body(c: *const Context) void {
                const work = c.matrix[n * n ..][0 .. n * n];
                @memcpy(work, c.matrix[0 .. n * n]);
                const rhs = c.matrix[2 * n * n ..][0..n];
                @memcpy(rhs, c.matrix[2 * n * n + n ..][0..n]);
                matrix_module.dense_lu.solveDense(n, work, rhs) catch unreachable;
            }
        }.body);
    }
    inline for (.{ 50, 199 }) |n| {
        const pencil = try gpa.alloc(f64, 2 * n * n);
        defer gpa.free(pencil);
        for (pencil, 0..) |*value, at| value.* = random.float(f64) - 0.5 + @as(f64, if (at < n * n and at % (n + 1) == 0) 10 else 0);
        var roots: [n]std.math.Complex(f64) = undefined;
        const Context = struct { gpa: Allocator, pencil: []f64, roots: *[n]std.math.Complex(f64) };
        // LU 2/3, n solves 2, Hessenberg 10/3, QR about 10 n^3.
        bench.time(std.fmt.comptimePrint("dense/eigen/n{d}", .{n}), 16.0 * @as(f64, n) * n * n, &Context{ .gpa = gpa, .pencil = pencil, .roots = &roots }, struct {
            fn body(c: *const Context) void {
                std.mem.doNotOptimizeAway(eigen.dense_eigen.finite(c.gpa, c.pencil[0 .. n * n], c.pencil[n * n ..], n, c.roots) catch 0);
            }
        }.body);
    }
    inline for (.{ .{ 12, 1, 1 }, .{ 12, 8, 8 }, .{ 100, 1, 1 }, .{ 100, 8, 8 } }) |shape| {
        const n = shape[0];
        const lanes = shape[1];
        const values = try gpa.alloc(f64, n * n * lanes);
        defer gpa.free(values);
        const factors = try gpa.alloc(f64, n * n * lanes);
        defer gpa.free(factors);
        const entries = try gpa.alloc(u32, n * n);
        defer gpa.free(entries);
        for (entries, 0..) |*entry, at| entry.* = @intCast(at);
        for (values) |*value| value.* = random.float(f64) - 0.5;
        var pivots: [n * lanes]u32 = undefined;
        var estimates: [2 * lanes]f64 = undefined;
        const Context = struct { values: []f64, factors: []f64, entries: []u32, pivots: *[n * lanes]u32, estimates: *[2 * lanes]f64 };
        bench.time(std.fmt.comptimePrint("dense/factorLanes/n{d}/L{d}", .{ n, lanes }), 2.0 / 3.0 * @as(f64, n) * n * n * lanes, &Context{ .values = values, .factors = factors, .entries = entries, .pivots = &pivots, .estimates = &estimates }, struct {
            fn body(c: *const Context) void {
                std.mem.doNotOptimizeAway(matrix_module.dense_lu.factorLanes(Lanes(f64, shape[2]), c.values.ptr, c.entries, c.factors.ptr, c.pivots, c.estimates[0..lanes].ptr, c.estimates[lanes..].ptr, n, lanes, 0, 0));
            }
        }.body);
    }
}

fn spectra(gpa: Allocator, bench: Bench) !void {
    const spectral = @import("steady").spectral;
    const entries = 1000;
    var pool: exec.Pool = try .init(gpa, std.testing.io, 1);
    defer pool.deinit(gpa);
    inline for (.{ 17, 65 }) |samples| {
        const plane = entries * samples;
        const memory = try gpa.alloc(f64, 4 * plane);
        defer gpa.free(memory);
        @memset(memory, 0.5);
        var table: [spectral.Roots.size(samples)]f64 = undefined;
        const roots: spectral.Roots = .{ .samples = samples, .table = &table };
        roots.fill();
        const Context = struct { pool: *exec.Pool, roots: spectral.Roots, memory: []f64 };
        const context: Context = .{ .pool = &pool, .roots = roots, .memory = memory };
        const harmonics = (samples + 1) / 2;
        bench.time(std.fmt.comptimePrint("spectral/forwardReal/S{d}", .{samples}), 4.0 * entries * harmonics * samples, &context, struct {
            fn body(c: *const Context) void {
                spectral.forwardReal(c.pool, c.roots, c.memory[0..plane], .{ .re = c.memory[plane..][0 .. entries * harmonics], .im = c.memory[2 * plane ..][0 .. entries * harmonics] });
            }
        }.body);
        bench.time(std.fmt.comptimePrint("spectral/inverseReal/S{d}", .{samples}), 5.0 * entries * harmonics * samples, &context, struct {
            fn body(c: *const Context) void {
                spectral.inverseReal(c.pool, c.roots, .{ .re = c.memory[plane..][0 .. entries * harmonics], .im = c.memory[2 * plane ..][0 .. entries * harmonics] }, c.memory[0..plane]);
            }
        }.body);
        bench.time(std.fmt.comptimePrint("spectral/forward/S{d}", .{samples}), 8.0 * entries * samples * samples, &context, struct {
            fn body(c: *const Context) void {
                spectral.forward(c.pool, c.roots, .{ .re = c.memory[0..plane], .im = c.memory[plane..][0..plane] }, .{ .re = c.memory[2 * plane ..][0..plane], .im = c.memory[3 * plane ..] });
            }
        }.body);
    }
}
