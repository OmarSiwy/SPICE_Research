//! Times the solver of `copies/solver` (one variant of `variants.py`) on a
//! pattern `hotpath-linear pattern` wrote: `hotpath-variants <pattern>
//! [huge] [name...]`. One line per kernel with the least and the median
//! time and a hash of L, which every variant must share with the base.
//!
//! Contents:
//! - `pub const Bench = struct`: the clock of every kernel here.
//!     - `pub fn wanted(bench: Bench, name: []const u8) bool`
//!     - `pub fn time(bench: Bench, name: []const u8, items: f64, context: anytype, comptime body: anytype) void`
//!     - `pub fn cold(bench: Bench, name: []const u8, items: f64, flush: []u64, context: anytype, comptime body: anytype) void`
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const solver = @import("solver");
const loops = @import("variants.zig");
const fixes = @import("fixes.zig");
const Lanes = core.lanes.Lanes;
const sparse_lu = solver.linear.sparse_lu;
const Symbolic = sparse_lu.Symbolic;
const tile_width = sparse_lu.front.tileWidth(f64);
const Plan = sparse_lu.tile.Plan(tile_width);

pub const Bench = struct {
    io: std.Io,
    names: []const []const u8,

    pub fn wanted(bench: Bench, name: []const u8) bool {
        if (bench.names.len == 0) return true;
        for (bench.names) |prefix| if (std.mem.startsWith(u8, name, prefix)) return true;
        return false;
    }

    /// The least and the median of 15 samples of at least 4 ms of `body(context)`.
    pub fn time(bench: Bench, name: []const u8, items: f64, context: anytype, comptime body: anytype) void {
        if (!bench.wanted(name)) return;
        body(context);
        const once = @max(bench.sample(1, context, body), 50);
        const repeats = 1 + 4_000_000 / once;
        var samples: [15]u64 = undefined;
        for (&samples) |*one| one.* = bench.sample(repeats, context, body);
        std.mem.sort(u64, &samples, {}, std.sort.asc(u64));
        const of: f64 = @floatFromInt(repeats);
        const least = @as(f64, @floatFromInt(samples[0])) / of;
        std.debug.print("{s}\tmin_us\t{d:.2}\tmedian_us\t{d:.2}\tns/flop\t{d:.4}\n", .{ name, least / 1e3, @as(f64, @floatFromInt(samples[7])) / of / 1e3, least / @max(items, 1) });
    }

    /// The least and the median of 41 calls of `body(context)`, each after
    /// `flush` pushed the caches' contents out of L2, as a device
    /// evaluation does between two factors of a transient.
    pub fn cold(bench: Bench, name: []const u8, items: f64, flush: []u64, context: anytype, comptime body: anytype) void {
        if (!bench.wanted(name)) return;
        var samples: [41]u64 = undefined;
        for (&samples) |*one| {
            var line: usize = 0;
            while (line < flush.len) : (line += 8) flush[line] +%= 1;
            one.* = bench.sample(1, context, body);
        }
        std.mem.sort(u64, &samples, {}, std.sort.asc(u64));
        const least: f64 = @floatFromInt(samples[0]);
        std.debug.print("{s}\tmin_us\t{d:.2}\tmedian_us\t{d:.2}\tns/flop\t{d:.4}\n", .{ name, least / 1e3, @as(f64, @floatFromInt(samples[20])) / 1e3, least / @max(items, 1) });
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

const Context = struct {
    gpa: Allocator,
    pool: *exec.Pool,
    pattern: core.pattern.Pattern,
    symbolic: *const Symbolic,
    plan: *const Plan,
    values: []f64,
    planes: struct { lower: []f64, upper: []f64, diagonal: []f64, work: []f64, tile: []f64 },
    rhs: []f64,
    estimates: *[16]f64,
    lanes: usize,
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, arguments[1], arena, .limited(1 << 30));
    const words = try arena.alloc(u32, bytes.len / 4);
    @memcpy(std.mem.sliceAsBytes(words), bytes);
    const n = words[0];
    const pattern: core.pattern.Pattern = .{ .column_starts = words[2..][0 .. n + 1], .row_of = @ptrCast(words[2 + n + 1 ..]) };
    const huge = arguments.len > 2 and std.mem.eql(u8, arguments[2], "huge");
    const bench: Bench = .{ .io = io, .names = arguments[@as(usize, 2) + @intFromBool(huge) ..] };
    var pool: exec.Pool = try .init(gpa, io, 1);
    defer pool.deinit(gpa);
    var symbolic: Symbolic = try .init(gpa, pattern, .minimum_degree);
    const counts = symbolic.counts;
    std.debug.print("pattern\tn\t{d}\tnnz\t{d}\tpairs\t{d}\twidest\t{d}\tMB\t{d:.1}\n", .{ n, counts.nonzeros, counts.pairs, counts.widest_supernode, @as(f64, @floatFromInt(counts.nonzeros)) * 12e-6 });
    var plan: Plan = try .init(gpa, &symbolic, if (sparse_lu.tile.pays(&symbolic)) sparse_lu.tile.lane_use_min else 1);
    census(&symbolic, &plan);
    std.debug.print("structure\t{x}\t{x}\n", .{ std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(symbolic.lower_steps)), std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(symbolic.upper_steps)) });
    var estimates: [16]f64 = undefined;
    inline for (.{ 1, 8 }) |lanes| {
        const count = lanes * (symbolic.lower_steps.len + symbolic.upper_steps.len + 2 * @as(usize, n)) + @as(usize, n) * tile_width;
        const slab: []f64 = if (huge) try hugePages(count) else try gpa.alloc(f64, count);
        @memset(slab, 0);
        var rest = slab;
        const context: Context = .{
            .gpa = gpa,
            .pool = &pool,
            .pattern = pattern,
            .symbolic = &symbolic,
            .plan = &plan,
            .values = try valuesOf(arena, &symbolic, lanes),
            .planes = .{ .lower = core.take(&rest, lanes * symbolic.lower_steps.len), .upper = core.take(&rest, lanes * symbolic.upper_steps.len), .diagonal = core.take(&rest, lanes * n), .work = core.take(&rest, lanes * n), .tile = core.take(&rest, @as(usize, n) * tile_width) },
            .rhs = try arena.alloc(f64, 2 * lanes * n),
            .estimates = &estimates,
            .lanes = lanes,
        };
        @memset(context.rhs, 1);
        const factor_flops: f64 = @floatFromInt(lanes * (2 * counts.pairs + symbolic.lower_steps.len));
        const solve_flops: f64 = @floatFromInt(lanes * (2 * (symbolic.lower_steps.len + symbolic.upper_steps.len) + n));
        const tag = std.fmt.comptimePrint("L{d}", .{lanes});
        inline for (comptime std.enums.values(Body)) |body| {
            if (lanes == 8 and body == .tiles) continue;
            bench.time(@tagName(body) ++ "/" ++ tag, if (@backingInt(body) < 3) factor_flops else solve_flops, &context, bodyOf(lanes, body));
            if (@backingInt(body) < 3) std.debug.print("  L hash {x}\n", .{std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(context.planes.lower))});
        }
        // The planes on a cache line's boundary, and 16 bytes past one, as malloc leaves a large block.
        inline for (.{ 0, 2 }) |shift| if (bench.wanted("align")) {
            const planes = try arena.alignedAlloc(f64, .@"64", count + 64);
            @memset(planes, 0);
            var moved = context;
            var start: usize = 0;
            inline for (.{ "lower", "upper", "diagonal", "work", "tile" }) |name| {
                const len = @field(context.planes, name).len;
                @field(moved.planes, name) = planes[start + shift ..][0..len];
                start += std.mem.alignForward(usize, len + shift, 8);
            }
            const at = std.fmt.comptimePrint("/{s}/{d}", .{ tag, 8 * shift });
            if (lanes == 1) bench.time("align/tiles" ++ at, factor_flops, &moved, bodyOf(1, .tiles));
            if (lanes == 8) bench.time("align/factor" ++ at, factor_flops, &moved, bodyOf(8, .columns));
            if (lanes == 8) bench.time("align/solve" ++ at, solve_flops, &moved, bodyOf(8, .solve_columns));
        };
        // The same through the solver's own entry, as an analysis calls it.
        var numeric: sparse_lu.Numeric = try .init(gpa, lanes);
        defer numeric.deinit(gpa);
        const Entry = struct { c: *const Context, numeric: *sparse_lu.Numeric };
        const entry: Entry = .{ .c = &context, .numeric = &numeric };
        const width: exec.Width = if (lanes == 1) .w1 else .w8;
        bench.time("entry/factor/" ++ tag, factor_flops, &entry, struct {
            fn body(e: *const Entry) void {
                _ = sparse_lu.factor(e.c.symbolic, e.numeric, e.c.values, .{ .relative = 1e-3, .absolute = 1e-13 }, e.c.gpa, e.c.pool, width) catch unreachable;
            }
        }.body);
        if (numeric.structure() != null) std.debug.print("  L hash {x}\n", .{std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(numeric.lower))});
        if (numeric.structure() != null) bench.time("entry/solve/" ++ tag, solve_flops, &entry, struct {
            fn body(e: *const Entry) void {
                @memset(e.c.rhs[0 .. e.c.symbolic.n * lanes], 1);
                sparse_lu.solve(e.numeric, e.c.rhs[0 .. e.c.symbolic.n * lanes], e.c.pool, width);
            }
        }.body);
        if (lanes == 1) {
            inline for (.{ sparse_lu.Ordering.minimum_degree, sparse_lu.Ordering.nested_dissection }) |ordering| {
                bench.time("symbolic/" ++ @tagName(ordering), 0, &context, struct {
                    fn body(c: *const Context) void {
                        var made = Symbolic.init(c.gpa, c.pattern, ordering) catch unreachable;
                        made.deinit(c.gpa);
                    }
                }.body);
            }
            const first = struct {
                fn body(c: *const Context) void {
                    var fresh = sparse_lu.Numeric.init(c.gpa, 1) catch unreachable;
                    defer fresh.deinit(c.gpa);
                    const pairs = sparse_lu.factor(c.symbolic, &fresh, c.values, .{ .relative = 1e-3, .absolute = 1e-13 }, c.gpa, c.pool, .w1) catch unreachable;
                    c.estimates[4] = @floatFromInt(pairs);
                }
            }.body;
            bench.time("first/trial", 0, &context, first);
            // The last pivot with a column below it fails: a fresh pivoted factor follows.
            var last: u32 = 0;
            while (symbolic.lower_starts[last + 1] == symbolic.lower_starts[last]) last += 1;
            const column = symbolic.column_of_step[last];
            for (symbolic.column_starts[column]..symbolic.column_starts[column + 1]) |slot| {
                if (symbolic.step_of_slot[slot] == last) context.values[slot] = 1e-9;
            }
            bench.time("first/pivoted", 0, &context, first);
            {
                // The fresh factor's bits, to compare variants.
                var made = try sparse_lu.Numeric.init(gpa, 1);
                defer made.deinit(gpa);
                _ = try sparse_lu.factor(&symbolic, &made, context.values, .{ .relative = 1e-3, .absolute = 1e-13 }, gpa, &pool, .w1);
                std.debug.print("  L hash {x}\n", .{std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(made.lower))});
            }
            std.debug.print("  pairs with the trial's {d:.0}\n", .{estimates[4]});
            try relabelled(arena, bench, context, last, first);
        }
        if (huge) std.posix.munmap(@alignCast(std.mem.sliceAsBytes(slab))) else gpa.free(slab);
    }
    try loops.run(gpa, bench, &symbolic, pattern);
    try fixes.run(gpa, bench, pattern);
}

// ---- private ----

const Body = enum { columns, supernodes, tiles, solve_columns, solve_supernodes, solve_transposed };

fn bodyOf(comptime W: usize, comptime body: Body) fn (*const Context) void {
    return struct {
        fn call(c: *const Context) void {
            const F = Lanes(f64, W);
            const s = c.symbolic;
            const n: usize = s.n;
            if (@backingInt(body) >= 3) @memset(c.rhs[0 .. W * n], 1);
            switch (body) {
                .columns => std.mem.doNotOptimizeAway(sparse_lu.refactorLanes(F, s, c.values, c.planes, c.estimates[0..W], c.estimates[W..], n, W, 0, 1e-3, 1e-13)),
                .supernodes => std.mem.doNotOptimizeAway(sparse_lu.refactorSupernodes(F, s, c.values, c.planes, c.estimates[0..W], c.estimates[W..], n, W, 0, 1e-3, 1e-13)),
                .tiles => std.mem.doNotOptimizeAway(sparse_lu.tile.refactor(f64, tile_width, s, c.plan, c.values, c.planes, c.estimates[0..1], c.estimates[1..2], 1e-3, 1e-13)),
                .solve_columns => sparse_lu.solveLanes(F, s, c.planes, c.rhs, n, W, 0),
                .solve_supernodes => sparse_lu.solveSupernodes(F, s, c.planes, c.rhs, n, W, 0),
                .solve_transposed => sparse_lu.solveTransposedLanes(F, s, c.planes, c.rhs, n, W, 0),
            }
        }
    }.call;
}

/// The fresh factor of the same matrix with its rows and columns renamed to
/// their steps, so the work plane's entries of one L column lie together:
/// what the row-indexed work plane of `pivot.factor` costs.
fn relabelled(arena: Allocator, bench: Bench, context: Context, last: u32, comptime factorBody: anytype) !void {
    if (!bench.wanted("first/relabelled")) return;
    const s = context.symbolic;
    const starts = try arena.alloc(u32, s.n + 1);
    const rows = try arena.alloc(u32, s.step_of_slot.len);
    const values = try arena.alloc(f64, rows.len);
    var at: u32 = 0;
    for (0..s.n) |step| {
        starts[step] = at;
        const column = s.column_of_step[step];
        const from = s.column_starts[column];
        const end = s.column_starts[column + 1];
        // Ascending rows: the least not yet written, each time.
        var floor: u32 = 0;
        for (from..end) |_| {
            var best: usize = end;
            for (from..end) |slot| {
                const row = s.step_of_slot[slot];
                if (row >= floor and (best == end or row < s.step_of_slot[best])) best = slot;
            }
            rows[at] = s.step_of_slot[best];
            values[at] = context.values[best];
            floor = rows[at] + 1;
            at += 1;
        }
    }
    starts[s.n] = at;
    const pattern: core.pattern.Pattern = .{ .column_starts = starts, .row_of = @ptrCast(rows) };
    const symbolic = try arena.create(Symbolic);
    symbolic.* = try .init(arena, pattern, .natural);
    std.debug.print("  relabelled pairs {d}, step {d} fails\n", .{ symbolic.counts.pairs, last });
    const Walk = struct { gpa: Allocator, pattern: core.pattern.Pattern };
    bench.time("first/relabelled/walk", 0, &Walk{ .gpa = context.gpa, .pattern = pattern }, struct {
        fn body(c: *const Walk) void {
            var made = Symbolic.init(c.gpa, c.pattern, .natural) catch unreachable;
            made.deinit(c.gpa);
        }
    }.body);
    var renamed = context;
    renamed.symbolic = symbolic;
    renamed.pattern = pattern;
    renamed.values = values;
    bench.time("first/relabelled", 0, &renamed, factorBody);
    std.debug.print("  pairs with the trial's {d:.0}\n", .{context.estimates[4]});
}

/// Where the tiles' lane-pairs lie: the register-blocked rectangle, its
/// tail rows, the triangle of a source run, the tile's own steps; and the
/// pairs left to columns.
fn census(s: *const Symbolic, plan: *const Plan) void {
    var rectangle: u64 = 0;
    var tail: u64 = 0;
    var triangle: u64 = 0;
    var inner: u64 = 0;
    var divides: u64 = 0;
    for (0..plan.unit_starts.len - 1) |unit| {
        const start = plan.unit_starts[unit];
        const end = plan.unit_starts[unit + 1];
        if (end - start == 1) continue;
        for (plan.source_steps[plan.source_starts[unit]..plan.source_starts[unit + 1]]) |step| {
            const last = s.supernode_starts[s.supernode_of_step[step] + 1] - 1;
            const rows = s.lower_starts[last + 1] - s.lower_starts[last];
            rectangle += rows / 8 * 8;
            tail += rows % 8;
            triangle += last - step;
        }
        for (start..end) |step| {
            const below = s.lower_starts[step + 1] - s.lower_starts[step];
            divides += below;
            if (plan.inner_masks[step] != 0) inner += below;
        }
    }
    const width: u64 = tile_width;
    std.debug.print("census\ttiles\t{d}\tuseful\t{d}\tof\t{d}\tlane_pairs: rectangle\t{d}\ttail\t{d}\ttriangle\t{d}\tinner\t{d}\tdivides\t{d}\n", .{ plan.tile_count, plan.tiled_pairs, s.counts.pairs, rectangle * width, tail * width, triangle * width, inner * width, divides });
}

fn hugePages(count: usize) ![]f64 {
    const page = 2 << 20;
    const bytes = std.mem.alignForward(usize, count * 8, page);
    const memory = try std.posix.mmap(null, bytes + page, .{ .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
    const at = std.mem.alignForward(usize, @intFromPtr(memory.ptr), page) - @intFromPtr(memory.ptr);
    _ = std.os.linux.madvise(memory.ptr, memory.len, std.os.linux.MADV.HUGEPAGE);
    return @as([]f64, @alignCast(std.mem.bytesAsSlice(f64, memory[at..][0..bytes])));
}

fn valuesOf(arena: Allocator, symbolic: *const Symbolic, lanes: usize) ![]f64 {
    const values = try arena.alloc(f64, symbolic.step_of_slot.len * lanes);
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
