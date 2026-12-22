//! Copies of the solver's index-driven loops with one change each, timed
//! beside an unchanged copy: a software prefetch of the target entries
//! `distance` ahead (`x`), of the next source columns' first lines (`c`),
//! and the planes on huge pages (`huge`). Each variant's planes must equal
//! the unchanged copy's bit for bit. One real lane, one thread.
//!
//! Contents:
//! - `pub fn run(gpa: Allocator, bench: anytype, symbolic: *const Symbolic, pattern: core.pattern.Pattern) !void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const solver = @import("solver");
const Symbolic = solver.linear.sparse_lu.Symbolic;

/// What a variant prefetches: target entries this many ahead, source columns this many ahead.
const Ahead = struct { targets: comptime_int = 0, columns: comptime_int = 0 };

const Context = struct { symbolic: *const Symbolic, values: []f64, lower: []f64, upper: []f64, diagonal: []f64, work: []f64, rhs: []f64, out: []f64 };

pub fn run(gpa: Allocator, bench: anytype, symbolic: *const Symbolic, pattern: core.pattern.Pattern) !void {
    if (!bench.wanted("prefetch")) return;
    const slab = try gpa.alloc(f64, symbolic.step_of_slot.len + symbolic.lower_steps.len + symbolic.upper_steps.len + 2 * @as(usize, symbolic.n));
    defer gpa.free(slab);
    var left = slab;
    const values = core.take(&left, symbolic.step_of_slot.len);
    const planes = .{ .lower = core.take(&left, symbolic.lower_steps.len), .upper = core.take(&left, symbolic.upper_steps.len), .diagonal = core.take(&left, symbolic.n), .work = core.take(&left, symbolic.n) };
    // Each step's pivot entry dominates its column.
    for (values, symbolic.step_of_slot, 0..) |*value, _, slot| value.* = -1 / @as(f64, @floatFromInt(2 + slot % 7));
    for (0..symbolic.n) |step| {
        const column = symbolic.column_of_step[step];
        for (symbolic.column_starts[column]..symbolic.column_starts[column + 1]) |slot| {
            if (symbolic.step_of_slot[slot] == step) values[slot] = 2 + @as(f64, @floatFromInt(symbolic.column_starts[column + 1] - symbolic.column_starts[column]));
        }
    }
    const both = try gpa.alloc(f64, 2 * @as(usize, symbolic.n));
    defer gpa.free(both);
    @memset(both, 1);
    const rhs = both[0..symbolic.n];
    const out = both[symbolic.n..];
    const plain: Context = .{ .symbolic = symbolic, .values = values, .lower = planes.lower, .upper = planes.upper, .diagonal = planes.diagonal, .work = planes.work, .rhs = rhs, .out = out };

    const flops = 2 * @as(f64, @floatFromInt(symbolic.counts.pairs)) + @as(f64, @floatFromInt(symbolic.lower_steps.len));
    const solve_flops = 2 * @as(f64, @floatFromInt(symbolic.lower_steps.len + symbolic.upper_steps.len)) + @as(f64, @floatFromInt(symbolic.n));
    inline for (.{ Ahead{}, Ahead{ .columns = 1 }, Ahead{ .columns = 2 }, Ahead{ .columns = 4 }, Ahead{ .targets = 8 }, Ahead{ .targets = 16 }, Ahead{ .targets = 8, .columns = 2 }, Ahead{} }) |ahead| {
        const tag = comptime std.fmt.comptimePrint("t{d}c{d}", .{ ahead.targets, ahead.columns });
        bench.time("prefetch/factor/" ++ tag, flops, &plain, factorOf(ahead));
        std.debug.print("bits\t{s}\t{x}\n", .{ tag, std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(planes.lower)) });
    }
    inline for (.{ Ahead{}, Ahead{ .columns = 4 }, Ahead{ .columns = 8 }, Ahead{ .columns = 16 }, Ahead{ .targets = 8 }, Ahead{ .targets = 16 }, Ahead{ .targets = 32 }, Ahead{ .targets = 16, .columns = 8 }, Ahead{} }) |ahead| {
        const tag = comptime std.fmt.comptimePrint("t{d}c{d}", .{ ahead.targets, ahead.columns });
        bench.time("prefetch/solve/" ++ tag, solve_flops, &plain, solveOf(ahead));
    }

    // The same after the caches are flushed, twice each, alternated.
    const flush = try gpa.alloc(u64, (12 << 20) / 8);
    defer gpa.free(flush);
    @memset(flush, 0);
    for (0..2) |_| {
        inline for (.{ Ahead{}, Ahead{ .columns = 4 }, Ahead{ .columns = 16 }, Ahead{ .columns = 32 }, Ahead{ .targets = 8 }, Ahead{ .targets = 16 }, Ahead{ .targets = 32 }, Ahead{ .targets = 16, .columns = 16 } }) |ahead| {
            const tag = comptime std.fmt.comptimePrint("t{d}c{d}", .{ ahead.targets, ahead.columns });
            bench.cold("prefetch/cold/factor/" ++ tag, flops, flush, &plain, factorOf(ahead));
            bench.cold("prefetch/cold/solve/" ++ tag, solve_flops, flush, &plain, solveOf(ahead));
        }
        bench.cold("prefetch/cold/factor/blocks", flops, flush, &plain, blocksThen(factorOf(.{})));
        bench.cold("prefetch/cold/solve/blocks", solve_flops, flush, &plain, blocksThen(solveOf(.{})));
    }

    // The planes on huge pages.
    const huge = try Huge.init(symbolic.lower_steps.len + symbolic.upper_steps.len + 2 * @as(usize, symbolic.n));
    defer huge.deinit();
    var rest = huge.values;
    const paged: Context = .{ .symbolic = symbolic, .values = values, .lower = core.take(&rest, symbolic.lower_steps.len), .upper = core.take(&rest, symbolic.upper_steps.len), .diagonal = core.take(&rest, symbolic.n), .work = core.take(&rest, symbolic.n), .rhs = rhs, .out = out };
    bench.time("prefetch/factor/huge", flops, &paged, factorOf(.{}));
    bench.time("prefetch/solve/huge", solve_flops, &paged, solveOf(.{}));
    bench.cold("prefetch/cold/factor/huge", flops, flush, &paged, factorOf(.{}));
    bench.cold("prefetch/cold/solve/huge", solve_flops, flush, &paged, solveOf(.{}));

    const Product = struct { pattern: core.pattern.Pattern, values: []f64, x: []f64, y: []f64 };
    const xy = try gpa.alloc(f64, 2 * @as(usize, symbolic.n));
    defer gpa.free(xy);
    @memset(xy, 0.5);
    const product: Product = .{ .pattern = pattern, .values = values, .x = xy[0..symbolic.n], .y = xy[symbolic.n..] };
    inline for (.{ 0, 8, 16, 32, 0 }) |distance| {
        bench.time(std.fmt.comptimePrint("prefetch/apply/t{d}", .{distance}), 2 * @as(f64, @floatFromInt(pattern.slotCount())), &product, struct {
            fn body(c: *const Product) void {
                const rows: []const u32 = @ptrCast(c.pattern.row_of);
                @memset(c.y, 0);
                for (0..c.x.len) |column| {
                    const xj = c.x[column];
                    for (c.pattern.column_starts[column]..c.pattern.column_starts[column + 1]) |slot| {
                        if (distance > 0) @prefetch(&c.y.ptr[rows.ptr[@min(slot + distance, rows.len - 1)]], .{ .rw = .write });
                        c.y[rows[slot]] += c.values[slot] * xj;
                    }
                }
            }
        }.body);
    }
}

// ---- private ----

/// Doubles on 2 MiB pages, first touched here.
const Huge = struct {
    memory: []align(std.heap.page_size_min) u8,
    values: []f64,

    fn init(count: usize) !Huge {
        const page = 2 << 20;
        const memory = try std.posix.mmap(null, std.mem.alignForward(usize, count * 8, page) + page, .{ .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0);
        const base = std.mem.alignForward(usize, @intFromPtr(memory.ptr), page) - @intFromPtr(memory.ptr);
        _ = std.os.linux.madvise(memory.ptr, memory.len, std.os.linux.MADV.HUGEPAGE);
        const values: []f64 = @alignCast(std.mem.bytesAsSlice(f64, memory[base..][0 .. count * 8]));
        @memset(values, 0);
        return .{ .memory = memory, .values = values };
    }

    fn deinit(huge: Huge) void {
        std.posix.munmap(huge.memory);
    }
};

/// `body` after a touch of every line it will read in index order: the
/// whole factor prefetched as streams, for a factor that fits L2 but was evicted.
fn blocksThen(comptime body: fn (*const Context) void) fn (*const Context) void {
    return struct {
        fn call(c: *const Context) void {
            inline for (.{ std.mem.sliceAsBytes(c.lower), std.mem.sliceAsBytes(c.symbolic.lower_steps), std.mem.sliceAsBytes(c.symbolic.lower_starts), std.mem.sliceAsBytes(c.upper), std.mem.sliceAsBytes(c.symbolic.upper_steps), std.mem.sliceAsBytes(c.symbolic.upper_starts), std.mem.sliceAsBytes(c.work) }) |bytes| {
                var line: usize = 0;
                while (line < bytes.len) : (line += 64) @prefetch(bytes.ptr + line, .{});
            }
            body(c);
        }
    }.call;
}

/// `replay.refactorLanes` at one real lane, plus `ahead`'s prefetches.
fn factorOf(comptime ahead: Ahead) fn (*const Context) void {
    return struct {
        fn factor(c: *const Context) void {
            const s = c.symbolic;
            const work = c.work.ptr;
            const lower = c.lower.ptr;
            const lower_steps = s.lower_steps.ptr;
            const lower_starts = s.lower_starts.ptr;
            const upper_steps = s.upper_steps.ptr;
            const last_entry = s.upper_steps.len -| 1;
            @memset(c.work, 0);
            for (0..s.n) |step| {
                const column = s.column_of_step[step];
                for (s.column_starts[column]..s.column_starts[column + 1]) |slot| work[s.step_of_slot[slot]] = c.values[slot];
                for (s.upper_starts[step]..s.upper_starts[step + 1]) |entry| {
                    const earlier = upper_steps[entry];
                    if (ahead.columns > 0) {
                        const next = lower_starts[upper_steps[@min(entry + ahead.columns, last_entry)]];
                        @prefetch(lower + next, .{});
                        @prefetch(lower_steps + next, .{});
                    }
                    const x = work[earlier];
                    work[earlier] = 0;
                    c.upper[entry] = x;
                    for (lower_starts[earlier]..lower_starts[earlier + 1]) |below| {
                        if (ahead.targets > 0) @prefetch(work + lower_steps[@min(below + ahead.targets, s.lower_steps.len - 1)], .{ .rw = .write });
                        work[lower_steps[below]] -= lower[below] * x;
                    }
                }
                const pivot = work[step];
                work[step] = 0;
                c.diagonal[step] = pivot;
                for (lower_starts[step]..lower_starts[step + 1]) |below| {
                    const at = lower_steps[below];
                    lower[below] = work[at] / pivot;
                    work[at] = 0;
                }
            }
        }
    }.factor;
}

/// `replay.solveLanes` at one real lane, plus `ahead`'s prefetches.
fn solveOf(comptime ahead: Ahead) fn (*const Context) void {
    return struct {
        fn solve(c: *const Context) void {
            const s = c.symbolic;
            const n: usize = s.n;
            const work = c.work.ptr;
            for (0..n) |row| work[s.step_of_row[row]] = c.rhs[row];
            for (0..n) |step| {
                const y = work[step];
                if (ahead.columns > 0) {
                    const next = s.lower_starts.ptr[@min(step + ahead.columns, n)];
                    @prefetch(c.lower.ptr + next, .{});
                    @prefetch(s.lower_steps.ptr + next, .{});
                }
                for (s.lower_starts[step]..s.lower_starts[step + 1]) |below| {
                    if (ahead.targets > 0) @prefetch(work + s.lower_steps.ptr[@min(below + ahead.targets, s.lower_steps.len - 1)], .{ .rw = .write });
                    work[s.lower_steps[below]] -= c.lower[below] * y;
                }
            }
            var step = n;
            while (step > 0) {
                step -= 1;
                const z = work[step] / c.diagonal[step];
                work[step] = z;
                if (ahead.columns > 0) {
                    const next = s.upper_starts.ptr[step -| ahead.columns];
                    @prefetch(c.upper.ptr + next, .{});
                    @prefetch(s.upper_steps.ptr + next, .{});
                }
                for (s.upper_starts[step]..s.upper_starts[step + 1]) |above| {
                    // The columns run backward, so the entries `targets` before this one come next.
                    if (ahead.targets > 0) @prefetch(work + s.upper_steps.ptr[above -| ahead.targets], .{ .rw = .write });
                    work[s.upper_steps[above]] -= c.upper[above] * z;
                }
            }
            for (0..n) |at| c.out[s.column_of_step[at]] = work[at];
        }
    }.solve;
}
