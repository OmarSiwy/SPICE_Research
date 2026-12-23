//! Suite: one production model (`model_link_options.model`) from the model
//! library, ReleaseFast, against a second copy of the same sources compiled
//! inside this test at the test's own mode (`inline_copy`, its symbols
//! under the prefix `inline_`): the layout records, the prepared cards, the
//! collapse and every chunk entry at seeded biases, bit for bit. A release
//! build compiles those sources inside the core in place of linking the
//! library, so this is the oracle that the two link paths give the same
//! numbers (docs/DECISIONS.md ML3). Nothing here imports the core: a core
//! change does not rebuild it. It runs under `zig build test-release`
//! only, since the copy compiles the model a second time.
//! Cites: docs/DECISIONS.md ML1 and ML3; `vera_abi`.
//!
//! Contents: tests, and the helpers only they use.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const abi = @import("vera_abi");
const options = @import("model_link_options");

comptime {
    _ = @import("inline_copy");
}

/// The model's entries under one prefix: its cards' and its evaluations'.
const Entries = struct {
    cards: abi.Cards,
    evaluations: abi.Evaluations,

    fn of(comptime prefix: []const u8) Entries {
        return .{ .cards = abi.externs(abi.Cards, prefix, options.model), .evaluations = abi.externs(abi.Evaluations, prefix, options.model) };
    }
};

/// The model's entries in the model library.
const library: Entries = .of("");
/// The same model's entries compiled in this test.
const copy: Entries = .of("inline_");

/// Elements per chunk in the entry comparisons.
const element_count = 64;

// ---- private ----

/// The card the entries are compared at: VerA's defaults, then a 1 um
/// square channel where the model has `w` and `l`, prepared. Caller frees it.
fn defaultCard(gpa: Allocator, entries: Entries) ![]f64 {
    const card = try gpa.alloc(f64, entries.evaluations.layout.word_count);
    errdefer gpa.free(card);
    entries.cards.initialize(card.ptr);
    for ([_][]const u8{ "w", "l" }) |name| _ = entries.cards.set(card.ptr, name.ptr, name.len, 1e-6);
    try testing.expectEqual(abi.Status.ok, entries.cards.finish(card.ptr));
    return card;
}

/// Runs `entry` of each copy over the same input columns and expects every
/// output element to be the same bits, those it leaves unwritten included.
fn expectSameBits(gpa: Allocator, entry: []const u8, card: []const f64, input_count: usize, output_count: usize, random: std.Random) !void {
    const inputs = try gpa.alloc([element_count]f64, input_count);
    defer gpa.free(inputs);
    const n = library.evaluations.layout.unknown_count;
    for (inputs, 0..) |*column, index| for (column, 0..) |*value, element| {
        // Unknowns and the limit's previous point: biases in -0.4 to 1.6 V
        // with a few exact zeros and equal terminals; fields and state at
        // their defaults.
        const unknown = !std.mem.eql(u8, entry, "seed") and (index < n or (std.mem.eql(u8, entry, "limit") and index < 2 * n));
        value.* = if (!unknown) defaultOf(index, entry) else if (element % 16 == 0) 0 else -0.4 + 2 * random.float(f64);
    };
    std.debug.assert(input_count <= 1024);
    std.debug.assert(output_count <= 1024);
    var input_pointers: [1024][*]const f64 = undefined;
    for (inputs, 0..) |*column, index| input_pointers[index] = column;
    const outputs = try gpa.alloc([2][element_count]f64, output_count);
    defer gpa.free(outputs);
    var pointers: [2][1024][*]f64 = undefined;
    for (outputs, 0..) |*pair, index| for (pair, 0..) |*column, side| {
        @memset(column, 0);
        pointers[side][index] = column;
    };
    const calls = [2]*const fn (*const abi.Chunk) callconv(.c) void{ entryOf(library, entry), entryOf(copy, entry) };
    for (calls, 0..) |call, side| call(&.{ .inputs = &input_pointers, .outputs = &pointers[side], .card = card.ptr, .first = 0, .end = element_count });
    for (outputs, 0..) |pair, output| for (pair[0], pair[1], 0..) |a, b, element| {
        testing.expectEqual(@as(u64, @bitCast(a)), @as(u64, @bitCast(b))) catch |failure| {
            std.debug.print("{s} {s}: output {d}, element {d}: {e} against {e}\n", .{ options.model, entry, output, element, a, b });
            return failure;
        };
    };
}

/// The default of input column `index` past the unknowns of `entry`.
fn defaultOf(index: usize, entry: []const u8) f64 {
    const record = library.evaluations.layout;
    const n: usize = record.unknown_count;
    const first: usize = if (std.mem.eql(u8, entry, "limit")) 2 * n else if (std.mem.eql(u8, entry, "seed")) 0 else n;
    const field = index - first;
    return if (field < record.field_count) record.field_defaults[field] else record.state_defaults[field - record.field_count];
}

/// The chunk entry named `entry` of `entries`.
fn entryOf(entries: Entries, entry: []const u8) *const fn (*const abi.Chunk) callconv(.c) void {
    inline for (.{ "linearize", "linearize_static", "residual", "seed", "limit", "accept", "noise" }) |name| {
        if (std.mem.eql(u8, entry, name)) return @field(entries.evaluations, name);
    }
    unreachable;
}

test "a finished card finished again is the same card, and reads back what it was given" {
    // Oracle: the ABI's own word (`abi.Cards.finish`, `same`), which a moved parameter
    // rests on: whatever changes is the parameter's doing.
    const gpa = testing.allocator;
    const card = try defaultCard(gpa, library);
    defer gpa.free(card);
    const again = try gpa.dupe(f64, card);
    defer gpa.free(again);
    try testing.expectEqual(abi.Status.ok, library.cards.finish(again.ptr));
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(card), std.mem.sliceAsBytes(again));
    try testing.expect(library.cards.same(card.ptr, again.ptr));
    var width: f64 = undefined;
    const status = library.cards.value(card.ptr, "W", 1, &width);
    if (status == .ok) try testing.expectEqual(1e-6, width) else try testing.expect(status == .unknown_parameter or status == .not_real);
}

test "the library and the copy compiled here declare the same layout" {
    // Oracle: the copy compiled in this test from the same sources; any
    // count, order or default that differs would size the core's tables
    // differently on the two link paths.
    const a = library.evaluations.layout;
    const b = copy.evaluations.layout;
    try testing.expectEqualStrings(std.mem.span(a.name), std.mem.span(b.name));
    inline for (.{ "version", "layout_bytes", "chunk_bytes", "unknown_count", "terminal_count", "row_count", "site_count", "field_count", "generator_count", "limits", "reference", "floating", "seeds", "word_count", "state_count", "linearize_count", "residual_count", "q_stamp_count" }) |field| {
        try testing.expectEqual(@field(a, field), @field(b, field));
    }
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(a.outputs[0..a.linearize_count]), std.mem.sliceAsBytes(b.outputs[0..b.linearize_count]));
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(a.q_stamps[0..a.q_stamp_count]), std.mem.sliceAsBytes(b.q_stamps[0..b.q_stamp_count]));
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(a.field_defaults[0..a.field_count]), std.mem.sliceAsBytes(b.field_defaults[0..b.field_count]));
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(a.state_defaults[0..a.state_count]), std.mem.sliceAsBytes(b.state_defaults[0..b.state_count]));
    for (a.generators[0..a.generator_count], b.generators[0..b.generator_count]) |x, y| {
        try testing.expectEqualStrings(std.mem.span(x.name), std.mem.span(y.name));
        try testing.expectEqual(x.row, y.row);
        try testing.expectEqual(x.return_row, y.return_row);
    }
    for (a.field_names[0..a.field_count], b.field_names[0..b.field_count]) |x, y| {
        try testing.expectEqualStrings(std.mem.span(x), std.mem.span(y));
    }
}

test "the library and the copy compiled here prepare the same card, with the same collapse and DC pattern" {
    // Oracle: the copy compiled in this test; a card is the input of every
    // evaluation, so its words must agree before any output can.
    const gpa = testing.allocator;
    const a = try defaultCard(gpa, library);
    defer gpa.free(a);
    const b = try defaultCard(gpa, copy);
    defer gpa.free(b);
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(a), std.mem.sliceAsBytes(b));
    var roots: [2][64]u8 = undefined;
    library.cards.collapse(a.ptr, &roots[0]);
    copy.cards.collapse(b.ptr, &roots[1]);
    const n = library.evaluations.layout.unknown_count;
    try testing.expectEqualSlices(u8, roots[0][0..n], roots[1][0..n]);
    var rows: [2][64]u64 = undefined;
    library.evaluations.dc_pattern(a.ptr, &rows[0]);
    copy.evaluations.dc_pattern(b.ptr, &rows[1]);
    try testing.expectEqualSlices(u64, rows[0][0..n], rows[1][0..n]);
}

test "every chunk entry of the library gives the bits of the copy compiled here" {
    // Oracle: the copy compiled in this test at the build's mode
    // (ReleaseFast under -Drelease, the release build's own mode; Debug
    // without), on 64 seeded biases per entry. Neither
    // side changes the float mode, so the same source gives the same bits.
    const gpa = testing.allocator;
    const record = library.evaluations.layout;
    const card = try defaultCard(gpa, library);
    defer gpa.free(card);
    var prng: std.Random.DefaultPrng = .init(0x11b);
    const n: usize = record.unknown_count;
    const values = n + record.field_count + record.state_count;
    try expectSameBits(gpa, "linearize", card, values, record.linearize_count, prng.random());
    try expectSameBits(gpa, "linearize_static", card, values, record.linearize_count, prng.random());
    try expectSameBits(gpa, "seed", card, record.field_count, n, prng.random());
    try expectSameBits(gpa, "residual", card, values, record.residual_count, prng.random());
    try expectSameBits(gpa, "noise", card, values, 2 * @as(usize, record.generator_count), prng.random());
    try expectSameBits(gpa, "accept", card, values, record.state_count, prng.random());
    if (record.limits) try expectSameBits(gpa, "limit", card, 2 * n + record.field_count, n, prng.random());
}
