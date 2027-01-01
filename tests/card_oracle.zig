//! The oracle's part for a window of time steps on a card: its kernels
//! (`src/analysis/window/card/kernels.zig`) and the transistor's image. One small view
//! of random planes and tables, the same on a queue of the host and on one
//! of the card; one launch of the kernel under test on either; every plane
//! must then hold the same bits. The host's run of the transistor is the
//! model library's body, which the image is compiled from a copy of.
//! Cites: tests/gpu_oracle.zig (what a test proves without a card).
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const exec = @import("exec");
const device = @import("device");
const production = @import("production");
const abi = @import("model_abi");
const card = @import("window").card;
const kernels = card.kernels;
const view_file = card.view;
const View = view_file.View;
const Round = view_file.Round;

/// The view: two sources whose rows fall into three parts, a window of seven steps of which six are in use.
const unknowns = 40;
const matrix_rows = 43;
const rows = 43;
const entries = 5 * matrix_rows;
const sites = 50;
/// Of these the ones of one charge and three partials; eight listed ones follow, and capacitors.
const own_sites = 30;
const cells = 60;
/// Rows shown to the host.
const shown_rows = 9;
const lanes = 7;
const slots = lanes + 3;
const inverses = 2;
const held_entries = 6 * 3 * unknowns;
const plane = rows * lanes;

/// The planes of numbers and how long each is.
const lengths = .{
    .{ "x", rows * slots },                 .{ "charge", matrix_rows * slots }, .{ "rate", matrix_rows * slots },
    .{ "site_charge", sites * slots },      .{ "site_rate", sites * slots },    .{ "cells", cells * lanes },
    .{ "partials", cells * lanes },         .{ "static", matrix_rows * lanes }, .{ "g", entries * lanes },
    .{ "c", entries * lanes },              .{ "a", entries * lanes },          .{ "entry_g", entries },
    .{ "entry_c", entries },                .{ "site_scale", sites },           .{ "fed", (matrix_rows - unknowns) * lanes },
    .{ "source_x", 2 * lanes },             .{ "out", unknowns * lanes },       .{ "v", (view_file.basis_max + 1) * plane },
    .{ "z", view_file.basis_max * plane },  .{ "w", plane },                    .{ "scale", plane },
    .{ "pivot", plane },                    .{ "right", plane },                .{ "middle", plane },
    .{ "guess", plane },                    .{ "dx", plane },                   .{ "sums", view_file.parts * (view_file.basis_max + 2) },
    .{ "held_pivot", inverses * unknowns }, .{ "shown", shown_rows * slots },
};

const every = kernels.all ++ card.images;

const names = list: {
    var list: [kernels.all.len][]const u8 = undefined;
    for (&list, kernels.all) |*name, K| name.* = K.name;
    break :list list;
};

/// Groups of pieces of one held product: rows of one to three pieces, 32 pieces a group.
const held_groups = 3;

// ---- private ----

/// A queue on `backend` with the random view on it.
fn Side(comptime backend: exec.Backend) type {
    return struct {
        const Queue = exec.Queue(backend, &every);
        queue: Queue,
        view: View,

        const Self = @This();

        fn init(side: *Self, gpa: std.mem.Allocator) !void {
            try side.queue.init(gpa, 0);
            errdefer side.queue.deinit();
            var prng: std.Random.DefaultPrng = .init(0x3070);
            const random = prng.random();
            const view = &side.view;
            const numbers = .{ .unknowns = unknowns, .held_rows = unknowns, .matrix_rows = matrix_rows, .rows = rows, .entries = entries, .transistor_sites = own_sites, .listed_sites = own_sites + 8, .sites = sites, .shown_rows = shown_rows, .lanes = lanes, .slots = slots, .reltol = 1e-3, .vntol = 1e-6, .loose_over = 0.5, .abstol = 1e-12, .chgtol = 1e-14, .trtol = 7 };
            inline for (@typeInfo(@TypeOf(numbers)).@"struct".field_names) |name| @field(view, name) = @field(numbers, name);
            inline for (lengths) |of| @field(view, of[0]) = try side.drawn(Child(of[0]), random, of[1]);

            view.sums = try side.sums(random, view_file.parts * (view_file.basis_max + 2));

            // Five entries a row, the diagonal first; three terms a destination; the held rows in up to three pieces.
            view.entry_starts = try side.table(u32, random, matrix_rows + 1, 5, null);
            view.entry_columns = try side.table(u32, random, entries, 0, rows);
            view.shown_of = try side.table(u32, random, shown_rows, 0, rows);
            view.diagonal = try side.table(u32, random, unknowns, 5, null);
            for (0..4) |which| {
                const count: usize = if (which < 2) matrix_rows else entries;
                view.starts[which] = try side.table(u32, random, count + 1, 3, null);
                const terms = try side.queue.staging(u32, 3 * count);
                for (terms) |*term| term.* = random.uintLessThan(u32, cells) | @as(u32, random.int(u1)) << 31;
                view.terms[which] = try side.up(u32, terms);
            }
            inline for (.{ .{ "site_cells", cells }, .{ "site_rows", rows } }) |of| {
                const quads = try side.queue.staging([4]u32, sites);
                for (quads) |*quad| for (quad) |*value| {
                    value.* = random.uintLessThan(u32, of[1]);
                };
                // Three charges and nine partials of the terms from here on.
                if (comptime std.mem.eql(u8, of[0], "site_cells")) for (quads[own_sites..], 0..) |*quad, k| {
                    const first: u32 = @intCast(k);
                    quad.* = .{ first, first + 3, first + 12, 0 };
                };
                @field(view, of[0]) = try side.up([4]u32, quads);
            }
            const listed = try side.queue.staging(view_file.Term, sites + 12);
            for (listed) |*term| term.* = .{ .at = random.uintLessThan(u32, cells) | @as(u32, random.int(u1)) << 31, .row = random.uintLessThan(u32, rows), .against = random.uintLessThan(u32, rows) };
            view.site_terms = try side.up(view_file.Term, listed);
            for (&view.products) |*product| product.* = try side.heldProduct(random);

            const round = try side.queue.staging(Round, 1);
            round[0] = std.mem.zeroes(Round);
            round[0].live = lanes - 1;
            for (0..lanes) |lane| {
                round[0].slot[lane] = @intCast(slots - 1 - lane);
                for (0..3) |back| round[0].before[back][lane] = @intCast(if (back < lane) slots - lane + back else back - lane);
                // Both inverses have steps in either stage.
                round[0].held[lane] = @intCast(lane / 2 % inverses);
                round[0].moves[lane] = random.int(u1);
                inline for (.{ "current", "previous", "slope" }) |name| @field(round[0], name)[lane] = random.float(f64);
                for (&round[0].per) |*per| per[lane] = random.float(f64);
                for (&round[0].weights[lane]) |*weight| weight.* = random.float(f64) - 0.5;
                for (&round[0].bound) |*bound| bound[lane] = std.math.inf(f64);
                round[0].published[lane] = @intCast(lane);
            }
            for (&round[0].solution) |*value| value.* = random.float(f64) - 0.5;
            for (&round[0].size) |*size| size.* = 1 + random.float(f32);
            round[0].band = .{ -0.1, 0.4 };
            round[0].stride = 0.5;
            view.round = try side.up(Round, round);
        }

        /// `count` numbers in [-1, 1).
        fn drawn(side: *Self, comptime T: type, from: std.Random, count: usize) ![*]T {
            const values = try side.queue.staging(T, count);
            for (values) |*value| value.* = from.float(T) * 2 - 1;
            return side.up(T, values);
        }

        /// The sums of dot products as a solve has them: the vector's own, the fourth, over what the first three take of it.
        fn sums(side: *Self, from: std.Random, count: usize) ![*]f64 {
            const values = try side.queue.staging(f64, count);
            for (values, 0..) |*value, index| value.* = from.float(f64) + @as(f64, if (index / view_file.parts == 3) 1e4 else 0);
            return side.up(f64, values);
        }

        /// Multiples of `step`, or numbers under `below`.
        fn table(side: *Self, comptime T: type, from: std.Random, count: usize, step: T, below: ?T) ![*]T {
            const values = try side.queue.staging(T, count);
            for (values, 0..) |*value, index| value.* = if (below) |most| from.uintLessThan(T, most) else @as(T, @intCast(index)) * step;
            return side.up(T, values);
        }

        /// Both inverses' pieces for one product: row `r` in `1 + r % 3` pieces of six entries.
        fn heldProduct(side: *Self, from: std.Random) !view_file.Product {
            var pieces: [inverses * 3 * unknowns]view_file.Piece = undefined;
            var groups: [inverses * held_groups + 1]u32 = undefined;
            var count: u32 = 0;
            var group: usize = 0;
            for (0..inverses) |_| {
                groups[group] = count;
                for (0..unknowns) |row| {
                    const own: u32 = @intCast(1 + row % 3);
                    if (count + own > groups[group] + view_file.group_pieces) {
                        group += 1;
                        groups[group] = count;
                    }
                    for (0..own) |k| {
                        pieces[count] = .{ .from = @intCast(6 * (3 * row + k)), .to = @intCast(6 * (3 * row + k) + 6), .row = @intCast(row), .count = if (k == 0) @intCast(own) else 0, .upper = 0 };
                        count += 1;
                    }
                }
                group += 1;
            }
            groups[group] = count;
            std.debug.assert(group == inverses * held_groups);
            const near_pieces = try side.queue.staging(view_file.Piece, count);
            @memcpy(near_pieces, pieces[0..count]);
            const near_groups = try side.queue.staging(u32, groups.len);
            @memcpy(near_groups, &groups);
            return .{ .groups = try side.up(u32, near_groups), .pieces = try side.up(view_file.Piece, near_pieces), .others = try side.table(u16, from, held_entries, 0, unknowns), .values = try side.drawn(f32, from, held_entries) };
        }

        fn up(side: *Self, comptime T: type, values: []const T) ![*]T {
            const column = try side.queue.column(T, values.len);
            try side.queue.upload(T, column, values);
            return column;
        }

        fn down(side: *Self, comptime T: type, from: [*]const T, count: usize) ![]const T {
            const values = try side.queue.staging(T, count);
            try side.queue.download(T, values, from);
            try side.queue.wait();
            return values;
        }
    };
}

fn Child(comptime name: []const u8) type {
    return @typeInfo(@FieldType(View, name)).pointer.child;
}

/// One launch of `K` on either machine from the same view; the bits of every plane and of the round after it.
fn expectSame(comptime K: type, groups: u32, given: struct { index: u32 = 0, stage: u32 = 0, held: u32 = 0, first: u32 = 0 }) !void {
    const gpa = testing.allocator;
    var host: Side(.cpu) = undefined;
    try host.init(gpa);
    defer host.queue.deinit();
    const before = digestOf(&host.view);
    try host.queue.launch(K, groups, .{ .view = host.view, .index = given.index, .stage = given.stage, .held = given.held, .first = given.first });
    // A launch that writes nothing would prove nothing.
    try testing.expect(digestOf(&host.view) != before);
    if (!exec.capability(.cuda).available()) return noCard();
    var there: Side(.cuda) = undefined;
    try there.init(gpa);
    defer there.queue.deinit();
    try there.queue.launch(K, groups, .{ .view = there.view, .index = given.index, .stage = given.stage, .held = given.held, .first = given.first });
    inline for (lengths) |of| {
        const T = Child(of[0]);
        try expectBits(T, @field(host.view, of[0])[0..of[1]], try there.down(T, @field(there.view, of[0]), of[1]), of[0]);
    }
    const want = &host.view.round[0];
    const got = &(try there.down(Round, there.view.round, 1))[0];
    try expectBits(f64, &want.worst, &got.worst, "worst");
    for (&want.bound, &got.bound) |*a, *b| try expectBits(f64, a, b, "bound");
    try expectBits(f32, &want.size, &got.size, "size");
}

/// A hash of every plane of the host's view, and of its round.
fn digestOf(view: *const View) u64 {
    var hash: std.hash.Wyhash = .init(0);
    inline for (lengths) |of| hash.update(std.mem.sliceAsBytes(@field(view, of[0])[0..of[1]]));
    hash.update(std.mem.asBytes(&view.round[0]));
    return hash.final();
}

/// Both products of one inverse of 70,000 rows on `backend`: a band 35,000 off either side of the diagonal, and a last
/// row and column of 7,000, so that rows lie in both halves of the columns, one up is cut into every piece it may have,
/// and the same one down into parts of several groups.
fn wideProducts(comptime backend: exec.Backend) !void {
    const n = 70_000;
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const starts = try arena.allocator().alloc(u32, n + 1);
    var others: std.ArrayList(u32) = .empty;
    var values: std.ArrayList(f32) = .empty;
    const x = try arena.allocator().alloc(f32, n);
    const want = try arena.allocator().alloc(f32, n);
    @memset(want, 0);
    for (x, 0..) |*value, i| value.* = @floatFromInt(1 + i % 7);
    for (0..n) |i| {
        starts[i] = @intCast(others.items.len);
        var j = if (i == n - 1) 0 else i % (n / 2);
        while (j < n) : (j += if (i == n - 1) 1 else n / 2) {
            if (i != j and @max(i, j) - @min(i, j) != n / 2 and (@max(i, j) != n - 1 or @min(i, j) % 10 != 0)) continue;
            try others.append(arena.allocator(), @intCast(j));
        }
        if (i % 10 == 0 and i != n - 1 and others.getLast() != n - 1) try others.append(arena.allocator(), n - 1);
        for (others.items[starts[i]..]) |column| {
            const value: f32 = @floatFromInt(1 + (i + column) % 5);
            try values.append(arena.allocator(), value);
            want[i] += value * x[column];
        }
    }
    starts[n] = @intCast(others.items.len);

    var side: Side(backend) = undefined;
    try side.queue.init(gpa, 0);
    defer side.queue.deinit();
    const view = &side.view;
    view.unknowns = n;
    view.lanes = 1;
    const round = try side.queue.staging(Round, 1);
    round[0] = std.mem.zeroes(Round);
    round[0].live = 1;
    view.round = try side.up(Round, round);
    const near = try side.queue.staging(f32, n);
    @memcpy(near, x);
    view.right = try side.up(f32, near);
    view.guess = try side.queue.column(f32, n);
    var shelf: card.inverse.Shelf(Side(backend).Queue) = .{ .gpa = gpa, .queue = &side.queue, .view = view };
    const pivots = try arena.allocator().alloc(f32, n);
    @memset(pivots, 1);
    // The matrix is its own transpose: by columns it is what it is by rows.
    try shelf.put(&.{ .starts = @splat(starts), .others = @splat(others.items), .values = @splat(values.items) }, pivots);
    try side.queue.upload(f32, view.middle, near);
    inline for (.{ .{ 1, "guess" }, .{ 0, "middle" } }) |product| {
        for ([_]u32{ product[0], 2 * (1 - product[0]) }) |index| {
            const first, const end = shelf.groups[0][index];
            try testing.expect(end > first);
            try side.queue.launch(kernels.Held, end - first, .{ .view = view.*, .index = index, .stage = 0, .held = 0, .first = first });
            if (index == 1) break;
        }
        try expectBits(f32, want, try side.down(f32, @field(view, product[1]), n), product[1]);
    }
}

/// Expects the same bits, any NaN for any NaN (docs/DECISIONS.md G2).
fn expectBits(comptime T: type, want: []const T, got: []const T, name: []const u8) !void {
    for (want, got, 0..) |a, b, index| {
        const same = if (@typeInfo(T) == .float) (@as(@Int(.unsigned, @bitSizeOf(T)), @bitCast(a)) == @as(@Int(.unsigned, @bitSizeOf(T)), @bitCast(b)) or (a != a and b != b)) else a == b;
        if (same) continue;
        std.debug.print("{s}[{d}]: the card has {any}, the host {any}\n", .{ name, index, b, a });
        return error.OtherBits;
    }
}

/// 37 transistors of one card on random terminals, run once by `Transistor`; what the launch writes.
fn transistors(side: anytype, comptime Transistor: type, table: []const f64) !struct { []const f64, []const f32, []const f64, []const u32 } {
    const count = 37;
    var prng: std.Random.DefaultPrng = .init(0xb514);
    const random = prng.random();
    const x = try side.queue.staging(f64, rows * slots);
    for (x) |*value| value.* = random.float(f64) * 1.4 - 0.2;
    const last = try side.queue.staging(f64, 4 * count * slots);
    for (last) |*value| value.* = random.float(f64) * 1.4 - 0.2;
    const seed = try side.queue.staging(u32, lanes);
    const slot = try side.queue.staging(u32, lanes);
    for (seed, slot, 0..) |*from, *own, lane| {
        own.* = @intCast(lane);
        from.* = if (lane % 2 == 0) abi.no_seed else @intCast(lane - 1);
    }
    const multiplier = try side.queue.staging(f64, count);
    for (multiplier, 0..) |*value, i| value.* = @floatFromInt(1 + i % 3);
    const words = try side.queue.staging(f64, table.len);
    @memcpy(words, table);
    const args: abi.Window = .{
        .x = try side.up(f64, x),
        .last = try side.up(f64, last),
        .slot = try side.up(u32, slot),
        .seed = try side.up(u32, seed),
        .limited = try side.queue.column(u32, lanes),
        .cells = try side.queue.column(f64, 19 * count * lanes),
        .partials = try side.queue.column(f32, 19 * count * lanes),
        .rows = try side.table(u32, random, 4 * count, 0, rows),
        .multiplier = try side.up(f64, multiplier),
        .card = try side.queue.column(u32, count),
        .tables = try side.up(f64, words),
        .first_point = 0,
        .first_cell = 0,
        .first_partial = 0,
        .instances = count,
        .lanes = lanes,
        .live = lanes - 1,
        .slots = slots,
    };
    try side.queue.launch(Transistor, 3, args);
    return .{ try side.down(f64, args.cells, 19 * count * lanes), try side.down(f32, args.partials, 19 * count * lanes), try side.down(f64, args.last, 4 * count * slots), try side.down(u32, args.limited, lanes) };
}

/// Without a card a test proves that its launch compiles: enough for `zig build test`, a failure of the installed oracle.
fn noCard() error{NoCudaDevice}!void {
    if (!@hasDecl(@import("root"), "runs_on_any_host")) return error.NoCudaDevice;
}

// ---- tests ----

test "window_rows" {
    try expectSame(kernels.Rows, 3, .{});
}
test "window_entries" {
    try expectSame(kernels.Entries, 14, .{});
}
test "window_system" {
    try expectSame(kernels.System, 3, .{});
}
test "window_weigh" {
    try expectSame(kernels.Weigh, 3, .{});
}
test "window_dots" {
    try expectSame(kernels.Dots, 4 * view_file.parts, .{ .index = 3 });
}
test "window_update" {
    try expectSame(kernels.Update, 2, .{ .index = 3 });
}
test "window_right" {
    for (0..2) |stage| try expectSame(kernels.Right, 2, .{ .index = 2, .stage = @intCast(stage) });
}
test "window_held" {
    for (0..2) |stage| for (0..2) |up| for (0..inverses) |held| {
        try expectSame(kernels.Held, held_groups, .{ .index = @intCast(up), .stage = @intCast(stage), .held = @intCast(held), .first = @intCast(held * held_groups) });
    };
}
test "a held inverse of more rows than 16 bits count" {
    // Oracle: the definition of a matrix's product. Every number is a small whole one, so no sum rounds.
    try wideProducts(.cpu);
    if (!exec.capability(.cuda).available()) return noCard();
    try wideProducts(.cuda);
}
test "window_correct" {
    for (0..2) |stage| try expectSame(kernels.Correct, 2, .{ .index = 2, .stage = @intCast(stage) });
}
test "window_apply" {
    try expectSame(kernels.Apply, 3, .{ .index = 2 });
}
test "window_solution" {
    try expectSame(kernels.Solution, 3, .{ .index = 4 });
}
test "window_close" {
    try expectSame(kernels.Close, 3, .{});
}
test "window_leaps" {
    try expectSame(kernels.Leaps, 3, .{});
}
test "window_sites" {
    try expectSame(kernels.Sites, 4, .{});
}
test "window_place" {
    try expectSame(kernels.Place, 3, .{});
}
test "window_show" {
    try expectSame(kernels.Show, 1, .{});
}
test "window_behind" {
    try expectSame(kernels.Behind, 1, .{ .index = 4 });
}
test "window_publish" {
    try expectSame(kernels.Publish, 1, .{ .index = 4 });
}

test "every kernel of the window has a test here" {
    // Oracle: the list of the kernels' own file against the names of this file's tests.
    const source = @embedFile("card_oracle.zig");
    for (0..kernels.all.len) |index| {
        const name = names[index];
        var buffer: [64]u8 = undefined;
        try testing.expect(std.mem.find(u8, source, try std.fmt.bufPrint(&buffer, "test \"{s}\"", .{name})) != null);
    }
}

test "every transistor with an image" {
    // Oracle: the library's width-1 kernel, its limiter where it has one and the carry to the iterate, on 37 transistors at six steps:
    // iterates in -0.2 V to 1.2 V, some from the point last evaluated and some from another step's iterate.
    const gpa = testing.allocator;
    inline for (production.on_card, card.images) |name, Transistor| {
        errdefer std.debug.print("{s}\n", .{name});
        const kind = @field(device.Kind, name);
        const record = device.layoutOf(kind);
        const words = try device.example(gpa, kind);
        defer gpa.free(words);
        const table = words[device.layoutOf(device.modelOfKernel(kind)).word_count + 1 ..][0..record.word_count];
        var host: Side(.cpu) = undefined;
        try host.init(gpa);
        defer host.queue.deinit();
        const on_host = try transistors(&host, Transistor, table);
        if (exec.capability(.cuda).available()) {
            var there: Side(.cuda) = undefined;
            try there.init(gpa);
            defer there.queue.deinit();
            const on_card = try transistors(&there, Transistor, table);
            inline for (on_host, on_card, 0..) |want, got, which| try expectBits(@typeInfo(@TypeOf(want)).pointer.child, want, got, ([_][]const u8{ "cells", "partials", "last", "limited" })[which]);
        } else try noCard();
    }
}
