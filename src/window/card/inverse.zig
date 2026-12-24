//! The triangle of a held factor `L D L'` inverted: the factor's columns in;
//! `L^-1` without its small entries, by columns and by rows, as the card's
//! two products read it, out. A column is a walk up the factor from its own
//! step; an entry under `thin` is left out and feeds nothing further.
//! Columns do not read each other: workers take them as they come and the
//! bytes depend on none.
//! Cites: `research/campaign/card/core/README.md`, sections 1 and 5.
//!
//! Contents:
//! - `pub const unknowns_max`: the widest matrix.
//! - `pub const Inverse = struct`
//!     - `pub fn init(gpa: Allocator, pool: *exec.Pool, structure: *const Structure, lists: anytype) Allocator.Error!Inverse`
//!     - `pub fn deinit(made: *Inverse, gpa: Allocator) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const Structure = @import("solver").linear.held.Structure;

/// The widest matrix: a column's or a row's number is a `u16`.
pub const unknowns_max = 1 << 16;
/// The smallest entry kept: the unit diagonal is 1.
const thin = 1e-2;
/// Columns a worker takes at a time.
const taken = 32;

/// `L^-1`, its unit diagonal kept: by columns, then by rows.
pub const Inverse = struct {
    starts: [2][]u32,
    others: [2][]u16,
    values: [2][]f32,

    /// `lists` holds each tree node's own columns, as the held factor keeps them. The caller owns the result.
    pub fn init(gpa: Allocator, pool: *exec.Pool, structure: *const Structure, lists: anytype) Allocator.Error!Inverse {
        const n = structure.n;
        assert(n < unknowns_max);
        const workers = pool.workerCount();
        const found = try gpa.alloc(Found, workers);
        defer gpa.free(found);
        @memset(found, .{});
        defer for (found) |*own| inline for (.{ &own.others, &own.values, &own.groups }) |list| list.deinit(gpa);
        const counts = try gpa.alloc(u32, @as(usize, n) * workers);
        defer gpa.free(counts);
        var made: Inverse = .{ .starts = @splat(&.{}), .others = @splat(&.{}), .values = @splat(&.{}) };
        errdefer made.deinit(gpa);
        var making: Making(@TypeOf(lists)) = .{ .gpa = gpa, .structure = structure, .lists = lists, .found = found, .counts = counts, .parts = workers, .made = &made };
        const Of = @TypeOf(making);
        pool.run(workers, &making, Of.columns);
        if (making.failed.load(.acquire)) return error.OutOfMemory;

        for (&made.starts) |*starts| starts.* = try gpa.alloc(u32, n + 1);
        made.starts[0][0] = 0;
        for (counts[0..n], 0..) |count, j| made.starts[0][j + 1] = made.starts[0][j] + count;
        const entries = made.starts[0][n];
        for (&made.others, &made.values) |*others, *values| {
            others.* = try gpa.alloc(u16, entries);
            values.* = try gpa.alloc(f32, entries);
        }
        pool.run(workers, &making, Of.gather);
        pool.run(workers, &making, Of.countRows);
        // From counts to where each part's next entry of a row goes.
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
        pool.run(workers, &making, Of.turn);
        return made;
    }

    /// Frees both orders.
    pub fn deinit(made: *Inverse, gpa: Allocator) void {
        inline for (.{ made.starts, made.others, made.values }) |both| for (both) |list| gpa.free(list);
        made.* = undefined;
    }
};

// ---- private ----

/// What one worker found, and where each group of columns lies in it.
const Found = struct { others: std.ArrayList(u16) = .empty, values: std.ArrayList(f32) = .empty, groups: std.ArrayList([2]u32) = .empty };

fn Making(comptime Lists: type) type {
    return struct {
        gpa: Allocator,
        structure: *const Structure,
        lists: Lists,
        next: std.atomic.Value(u32) = .init(0),
        found: []Found,
        /// Entries a column; then, a worker's part of the columns after another, a row.
        counts: []u32,
        parts: u32,
        made: *Inverse,
        failed: std.atomic.Value(bool) = .init(false),

        const Self = @This();

        fn columns(making: *Self, _: u32, worker: u32) void {
            making.walk(&making.found[worker]) catch making.failed.store(true, .release);
        }

        fn walk(making: *Self, found: *Found) Allocator.Error!void {
            const count = making.structure.n;
            const y = try making.gpa.alloc(f32, count);
            defer making.gpa.free(y);
            @memset(y, 0);
            const met = try making.gpa.alloc(u64, @divCeil(count, 64));
            defer making.gpa.free(met);
            @memset(met, 0);
            const tree = &making.structure.tree;
            while (true) {
                const index = making.next.fetchAdd(1, .monotonic);
                const from = index * taken;
                if (from >= count) return;
                try found.groups.append(making.gpa, .{ index, @intCast(found.others.items.len) });
                for (from..@min(count, from + taken)) |j| {
                    const before = found.others.items.len;
                    y[j] = 1;
                    met[j / 64] |= @as(u64, 1) << @intCast(j % 64);
                    for (met[j / 64 ..], j / 64..) |*word, w| while (word.* != 0) {
                        const k = w * 64 + @ctz(word.*);
                        word.* &= word.* - 1;
                        const value = y[k];
                        y[k] = 0;
                        if (@abs(value) < thin) continue;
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
        fn gather(making: *Self, w: u32, _: u32) void {
            const found = &making.found[w];
            for (found.groups.items, 0..) |entry, g| {
                const end = if (g + 1 < found.groups.items.len) found.groups.items[g + 1][1] else found.others.items.len;
                const to = making.made.starts[0][entry[0] * taken];
                @memcpy(making.made.others[0][to..][0 .. end - entry[1]], found.others.items[entry[1]..end]);
                @memcpy(making.made.values[0][to..][0 .. end - entry[1]], found.values.items[entry[1]..end]);
            }
        }

        /// Part `part`'s columns, and its counts by row.
        fn partOf(making: *const Self, part: u32) struct { [2]usize, []u32 } {
            const count: usize = making.structure.n;
            return .{ .{ count * part / making.parts, count * (part + 1) / making.parts }, making.counts[part * count ..][0..count] };
        }

        fn countRows(making: *Self, part: u32, _: u32) void {
            const range, const own = making.partOf(part);
            const starts = making.made.starts[0];
            @memset(own, 0);
            for (making.made.others[0][starts[range[0]]..starts[range[1]]]) |row| own[row] += 1;
        }

        fn turn(making: *Self, part: u32, _: u32) void {
            const range, const own = making.partOf(part);
            const made = making.made;
            for (range[0]..range[1]) |j| for (made.starts[0][j]..made.starts[0][j + 1]) |p| {
                const to = &own[made.others[0][p]];
                made.others[1][to.*] = @intCast(j);
                made.values[1][to.*] = made.values[0][p];
                to.* += 1;
            };
        }
    };
}
