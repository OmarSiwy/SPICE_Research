//! The held inverses of a card's run: a length of step in; the triangle of
//! its held factor `L D L'` inverted, without its small entries, by rows and
//! by columns as the card's two products read it, cut into pieces and
//! uploaded, out. A column of `L^-1` is a walk up the factor from its own
//! step; an entry under `thin` is left out and feeds nothing further.
//! Columns do not read each other: workers take them as they come and the
//! bytes depend on none.
//! Cites: `research/campaign/card/core/README.md`, sections 1 and 5.
//!
//! Contents:
//! - `pub const unknowns_max`: the widest matrix.
//! - `pub fn Shelf(comptime Queue: type) type`: a run's inverses on its queue.
//!     - `pub fn of(shelf: *Self, window: anytype, team: *exec.Pool, weight: f64) !u32`
//!     - `pub fn put(shelf: *Self, made: *const Inverse, pivots: []const f32) !void`
//! - `pub const Inverse = struct`
//!     - `pub fn init(gpa: Allocator, pool: *exec.Pool, structure: *const Structure, lists: anytype) Allocator.Error!Inverse`
//!     - `pub fn deinit(made: *Inverse, gpa: Allocator) void`

const std = @import("std");
const exec = @import("exec");
const probe = @import("probe");
const held = @import("held");
const layout = @import("view.zig");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const Structure = held.Structure;

/// The widest matrix: a row is cut where the upper half of its columns' numbers changes, for at most half a group's pieces.
pub const unknowns_max = layout.group_pieces / 2 << 16;

/// `L^-1`, its unit diagonal kept: by columns, then by rows.
pub const Inverse = struct {
    starts: [2][]u32,
    others: [2][]u32,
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
            others.* = try gpa.alloc(u32, entries);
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

/// The smallest entry kept: the unit diagonal is 1.
const thin = 1e-2;
/// What the factor leaves out.
const cut = 1e-5;
/// Columns a worker takes at a time.
const taken = 32;
/// Entries in a piece of a row, but where the row would need over a group's.
const piece_entries = 64;
/// How far the inverses' weights lie apart, as a ratio: no step is over its root from one.
const apart = 4.0;
/// Entries there is room for at the least, or for every one of a triangle: 6 MB in all of either product.
const triangle_room = 1 << 16;
/// The most of a run: twice what one was ever seen to need.
const inverses_max = 16;
/// What one worker found, and where each group of columns lies in it.
const Found = struct { others: std.ArrayList(u32) = .empty, values: std.ArrayList(f32) = .empty, groups: std.ArrayList([2]u32) = .empty };

/// The inverses of a run, one a length of step, made when the first step of that length asks.
pub fn Shelf(comptime Queue: type) type {
    return struct {
        gpa: Allocator,
        queue: *Queue,
        view: *layout.View,
        /// Their weights, `count` of them, and the groups `from .. to` of each of a held product's launches (`kernels.Held`).
        weights: [inverses_max]f64 = undefined,
        count: u32 = 0,
        groups: [inverses_max][3][2]u32 = undefined,
        /// Entries, pieces and groups taken by either product, and the room there is.
        used: [2][3]usize = @splat(@splat(0)),
        room: [2]usize = .{ 0, 0 },

        const Self = @This();

        /// The inverse a step of weight `weight` is solved behind. They stand a factor `apart` from one another, the
        /// longest step's among them: most steps of a layout are that long. `window` has evaluated its start. Errors: the queue's, `OutOfMemory`, `Full`, and `Inseparable` where there is no such factor.
        pub fn of(shelf: *Self, window: anytype, team: *exec.Pool, weight: f64) !u32 {
            const longest = 2 / window.track.lane.grid.step_max;
            const nearest = longest * std.math.pow(f64, apart, @round(std.math.log(f64, apart, weight / longest)));
            if (std.mem.findScalar(f64, shelf.weights[0..shelf.count], nearest)) |index| return @intCast(index);
            if (shelf.count == inverses_max) return error.Full;
            const context = &window.context;
            const lane = &window.lanes[0];
            var symbolic = context.linear.member.held_factor;
            symbolic.options.cut = cut;
            symbolic.price = null;
            const site = context.site;
            const making = probe.begin(site.io, site.ledger);
            defer probe.end(making, site.io, site.ledger, site.worker, site.query, .factor, symbolic.structure.n);
            var numeric: held.Numeric = try .init(shelf.gpa, symbolic, 1);
            defer numeric.deinit(shelf.gpa);
            const linearised: @TypeOf(window.*).Technique.Linearised = .{ .circuit = context.circuit, .layout = context.layout, .system = context.system, .stage = &lane.stage, .planes = &lane.planes };
            _ = try held.factor(symbolic, &numeric, .{ .jacobian = lane.planes.jacobian[0..symbolic.structure.slot_count], .jacobian_step = &.{}, .weights = &.{nearest}, .passive = linearised.passive() }, .{}, shelf.gpa, team, .w4);
            // Nodes so tied that single precision loses a pivot have no such factor: the processor then solves exactly, which a card cannot.
            if (numeric.lanes[0].shelf.using == .exact) return error.Inseparable;
            const sweeps = numeric.lanes[0].shelf.sweeps();
            var made: Inverse = try .init(shelf.gpa, team, symbolic.structure, sweeps.lists);
            defer made.deinit(shelf.gpa);
            try shelf.put(&made, sweeps.inverse);
            shelf.weights[shelf.count] = nearest;
            shelf.count += 1;
            return shelf.count - 1;
        }

        /// Cuts `made` into pieces and uploads it, with one over the factor's pivots, behind those there are.
        pub fn put(shelf: *Self, made: *const Inverse, pivots: []const f32) !void {
            const gpa = shelf.gpa;
            const view = shelf.view;
            const queue = shelf.queue;
            const n = pivots.len;
            const index = shelf.count;
            const entries = made.others[0].len;
            const uppers = (n - 1) >> 16;
            const kept = queue.pinned.items.len;
            if (shelf.room[0] == 0) {
                // The first is of a run's shortest step, the thinnest there is: a small matrix gets room for whole triangles.
                const each = @max(entries * 5 / 4, @min(n * (n + 1) / 2, triangle_room));
                shelf.room = .{ inverses_max * each, inverses_max * (each / piece_entries + (2 + uppers) * n) };
                for (&view.products) |*product| product.* = .{
                    .groups = try queue.column(u32, shelf.room[1] + 1),
                    .pieces = try queue.column(layout.Piece, shelf.room[1]),
                    .others = try queue.column(u16, shelf.room[0]),
                    .values = try queue.column(f32, shelf.room[0]),
                };
                // Over twice the parts that so many entries can have.
                view.held_rows = @intCast(n + shelf.room[0] / inverses_max * 4 / (layout.group_pieces * piece_entries));
                view.held_pivot = try queue.column(f32, inverses_max * view.held_rows);
                view.middle = try queue.column(f32, view.held_rows * view.lanes);
            }
            // The pivots of parts, and their entries in the long rows.
            const ones = try queue.staging(f32, view.held_rows - n);
            @memset(ones, 1);
            try queue.upload(f32, view.held_pivot + index * view.held_rows + n, ones);
            for (&view.products, 0..) |*product, up| {
                // Down reads the inverse by rows, up by columns.
                const order = 1 - up;
                const at_entry, const at_piece, const at_group = shelf.used[up];
                // What is cut, `from .. to` into a row: each row, one over two groups long by parts that are rows of their own
                // behind the unknowns; then those long rows, whose entries are their parts.
                var rows: std.ArrayList([3]u32) = .empty;
                defer rows.deinit(gpa);
                var long: std.ArrayList([3]u32) = .empty;
                defer long.deinit(gpa);
                const share: u32 = @intCast(layout.group_pieces - uppers);
                const part = share * piece_entries;
                var all: u32 = @intCast(entries);
                for (made.starts[order][0..n], made.starts[order][1..], 0..) |from, to, row| {
                    const parts = if (up == 1 or to - from <= 2 * part) 1 else @divCeil(to - from, part);
                    for (0..parts) |k| try rows.append(gpa, .{ from + @as(u32, @intCast(k)) * part, if (k + 1 == parts) to else from + @as(u32, @intCast(k + 1)) * part, @intCast(if (parts == 1) row else n + all - entries + k) });
                    if (parts == 1) continue;
                    try long.append(gpa, .{ all, all + parts, @intCast(row) });
                    all += parts;
                }
                const short = rows.items.len;
                try rows.appendSlice(gpa, long.items);
                var pieces: std.ArrayList(layout.Piece) = .empty;
                defer pieces.deinit(gpa);
                var cuts: std.ArrayList(u32) = .empty;
                defer cuts.deinit(gpa);
                try cuts.append(gpa, @intCast(at_piece));
                var in_group: usize = 0;
                var joined: usize = 0;
                for (rows.items, 0..) |of_row, at| {
                    const from, const to, const row = of_row;
                    const size = @max(piece_entries, @divCeil(to - from, share));
                    const first = pieces.items.len;
                    var start = from;
                    while (start < to) {
                        const upper = columnOf(made.others[order], n, start) >> 16;
                        var end = @min(to, start + size);
                        while (columnOf(made.others[order], n, end - 1) >> 16 != upper) end -= 1;
                        try pieces.append(gpa, .{ .from = @intCast(at_entry + start), .to = @intCast(at_entry + end), .row = row, .count = 0, .upper = @intCast(upper) });
                        start = end;
                    }
                    const count = pieces.items.len - first;
                    pieces.items[first].count = @intCast(count);
                    if (at == short) joined = cuts.items.len;
                    if (in_group + count > layout.group_pieces or at == short) {
                        try cuts.append(gpa, @intCast(at_piece + first));
                        in_group = 0;
                    }
                    in_group += count;
                }
                try cuts.append(gpa, @intCast(at_piece + pieces.items.len));
                if (at_entry + all > shelf.room[0] or at_piece + pieces.items.len > shelf.room[1] or all - entries > ones.len) return error.Full;
                try shelf.place(u32, product.groups + at_group, cuts.items);
                try shelf.place(layout.Piece, product.pieces + at_piece, pieces.items);
                const lower = try queue.staging(u16, all);
                for (lower, 0..) |*own, entry| own.* = @truncate(columnOf(made.others[order], n, entry));
                try queue.upload(u16, product.others + at_entry, lower);
                try shelf.place(f32, product.values + at_entry, made.values[order]);
                try queue.upload(f32, product.values + at_entry + entries, ones[0 .. all - entries]);
                const ends = [2]u32{ @intCast(at_group + if (joined > 0) joined else cuts.items.len - 1), @intCast(at_group + cuts.items.len - 1) };
                shelf.groups[index][up] = .{ @intCast(at_group), ends[0] };
                if (up == 0) shelf.groups[index][2] = ends;
                shelf.used[up] = .{ at_entry + all, at_piece + pieces.items.len, ends[1] };
            }
            try shelf.place(f32, view.held_pivot + index * view.held_rows, pivots);
            try queue.release(kept);
        }

        /// Queues `values` to `to`.
        fn place(shelf: *Self, comptime V: type, to: [*]V, values: []const V) !void {
            const own = try shelf.queue.staging(V, values.len);
            @memcpy(own, values);
            try shelf.queue.upload(V, to, own);
        }
    };
}

// ---- private ----

/// The column of an entry: the inverse's own, or behind those the row of a part, for the parts are numbered on.
fn columnOf(others: []const u32, n: usize, entry: usize) u32 {
    return if (entry < others.len) others[entry] else @intCast(n + entry - others.len);
}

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
