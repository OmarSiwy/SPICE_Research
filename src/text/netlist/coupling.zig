//! Coupled coils: the `K` cards of a body and the henries of its coils in, per coil what the others add to its flux out.
//! A coil of the flux `L1 i1 + M i2` is put (`place.zig`) as its own inductance behind a wire whose current is `i1`, and
//! beside it a source that gives it `(M / L1) i2` more. Nothing is inverted, so `k = 1` is exact, and the flux the step
//! control tests is the whole one, which is ngspice's rule (`ind/indtrunc.c` over `indload.c`).
//! Cites: ngspice 47 `spicelib/parser/inp2k.c`, `devices/ind/muttemp.c` (`M = k sqrt(L1 L2)` of the coils as they are at
//! their temperature, and the test of a group's matrix, a warning there).
//!
//! Contents:
//! - `pub const Share = struct`: what the current of one coil adds to that of another.
//! - `pub const Coupled = struct`: the coupled coils of a body.
//!     - `pub fn scale(coupled: *const Coupled) f64`
//! - `pub const sensed`: the siemens under the node that stands for a coil's current.
//! - `pub fn of(elaborator: *Elaborator, template: *const Template, henries: []const f64) Error!Coupled`
//! - `pub fn putWire(placer: *Placer, ends: [2]NodeId, place: Place, coupled: *const Coupled) Error!Wire`

const std = @import("std");
const ground = @import("core").circuit.ground;
const NodeId = @import("core").circuit.NodeId;
const hidden = @import("place.zig").hidden;
const names = @import("../reader/names.zig");
const outlines = @import("../reader/outline.zig");
const Elaborator = @import("elaborate.zig").Elaborator;
const Notes = @import("../reader/notes.zig").Notes;
const unlessRefused = @import("../reader/notes.zig").unlessRefused;
const Place = @import("../reader/cursor.zig").Place;
const Placer = @import("place.zig").Placer;
const Wire = @import("place.zig").Wire;
const Template = @import("../reader/template.zig").Template;
const Error = Notes.Error;

/// One ampere of `other` makes `coil` carry `amount` more, `M` over its own inductance. Both by rank among the coupled.
pub const Share = struct { coil: u32, other: u32, amount: f64 };

pub const Coupled = struct {
    /// Per coil of the body its rank among the coupled, `none` for one by itself. Empty without a `K`.
    ranks: []const u32 = &.{},
    count: u32 = 0,
    shares: []const Share = &.{},
    /// The card that takes a coil's current to a node of its own, one a coil, and the one that turns that node's volts back,
    /// one a share; one more a coil is the conductance under the node, `sensed` siemens. For coils coupled so tightly that
    /// what is left of one beside the others is under `tight`, the wire gives volts for amperes and the node has none.
    wire: u32 = outlines.none,
    source: u32 = outlines.none,
    is_tight: bool = false,

    /// What a share is multiplied with: amperes over the volts of the node it reads.
    pub fn scale(coupled: *const Coupled) f64 {
        return if (coupled.is_tight) 1 else sensed;
    }
};

/// The siemens under the node that stands for a coil's current, a megavolt an ampere. A held factor's solve stops at a
/// thousandth of a node's test, 1 nV: at 1 S that was 1 nA into the coil's node, a whole test over a kiloohm, and thirty
/// coils beside ten thousand transistors took 486 iterations for 300 (HF17's count, 25 December 2026); now 306.
pub const sensed = 1e-6;

/// The least that may be left of a coil, `1 - k^2` for a pair, where its current is sensed by an `F`. The node's row is in
/// microsiemens, and what is left of it at the end of the elimination is that much of a millionth and what the circuit adds:
/// under the least pivot of 1e-13 from `1 - k` = 5e-8 on, where no resistor lies in the coils' loop. An `H` has a row in
/// ohms there, and sends the circuit to the exact factor. At 1e-3 a deck of diodes and tolerances of 1e-7, 1 nV and 1 fA was
/// seen to end early by the `F` and not by the `H`, for a cause not known yet; the bound is a decade above.
// ponytail: asked of a body and not of a group, for one `H` takes the held factor from the whole circuit; a form whose rows stay in ohms if tight coils ever stand beside ten thousand transistors.
const tight = 1e-2;

/// What of a coil's own share may be left by rounding where its couplings take all of it (`k = 1`).
const rounding = 1e-9;

const k_key = names.of("k");
const coefficient_key = names.of("coefficient");

const Pair = struct { coils: [2]u32, k: f64 };

const Reader = struct {
    elaborator: *Elaborator,
    /// The row of a coil of the body by its name.
    rows: std.AutoHashMapUnmanaged(names.Key, u32) = .empty,
    ranks: []u32,
    /// Per rank the coil's row and the last card that names it.
    members: std.ArrayList(u32) = .empty,
    named: std.ArrayList(Place) = .empty,
    pairs: std.ArrayList(Pair) = .empty,

    /// `K1 L1 L2 [L3 ...] value|k=value`, every pair of its coils.
    fn card(reader: *Reader, place: Place) Error!void {
        const elaborator = reader.elaborator;
        const evaluator = &elaborator.evaluator;
        const files = &elaborator.outline.files;
        const arena = elaborator.arena;
        const before = evaluator.drawFor(.element, names.of(files.wordAt(place)));
        defer evaluator.giveBack(before);
        var cursor = files.at(place);
        _ = cursor.word();
        var coils: std.ArrayList(u32) = .empty;
        while (std.ascii.toLower(cursor.peek()) == 'l') {
            const at = cursor.place();
            const row = reader.rows.get(cursor.name()) orelse return elaborator.refuse(.unknown, at, "no coil of this body is called '{s}': a K stands beside the coils it couples", .{files.wordAt(at)});
            if (reader.ranks[row] == outlines.none) {
                reader.ranks[row] = @intCast(reader.members.items.len);
                try reader.members.append(arena, row);
                try reader.named.append(arena, place);
            }
            const rank = reader.ranks[row];
            reader.named.items[rank] = place;
            if (std.mem.findScalar(u32, coils.items, rank) != null) return elaborator.refuse(.form, at, "a coil coupled with itself", .{});
            try coils.append(arena, rank);
        }
        if (coils.items.len < 2) return elaborator.refuse(.form, place, "a K names two coils or more, each by its 'l...'", .{});
        const item = cursor.item() orelse return elaborator.refuse(.form, place, "a K without its number, which ngspice reads as 0", .{});
        if (item.key != 0 and item.key != k_key and item.key != coefficient_key) return elaborator.refuse(.unsupported, item.place, "'{s}' of a K is not read", .{files.wordAt(item.place)});
        const k = try evaluator.value(&cursor);
        if (cursor.item()) |left| return elaborator.refuse(.form, left.place, "a K is its coils and one number", .{});
        if (!std.math.isFinite(k)) return elaborator.refuse(.value, place, "a coupling of {d}", .{k});
        for (coils.items, 0..) |a, first| for (coils.items[first + 1 ..]) |b| {
            if (k != 0) try reader.pairs.append(arena, .{ .coils = .{ a, b }, .k = k });
        };
    }

    /// How many coils side by side the one at `place` stands for: `K` is about one of them.
    fn several(reader: *Reader, place: Place) Error!f64 {
        var cursor = reader.elaborator.outline.files.behind(place, 3);
        while (cursor.item()) |item| {
            if (item.key == comptime names.of("m")) return reader.elaborator.evaluator.value(&cursor);
            cursor.skipValue();
        }
        return 1;
    }
};

/// The coupled coils of the body of `template`, whose coils have `henries`. Faults: a name, a number or a group of
/// couplings that no coils can have, each at its card; what is left is then of no use, and the elaborator stops.
pub fn of(elaborator: *Elaborator, template: *const Template, henries: []const f64) Error!Coupled {
    const cards = template.of('k').place;
    if (cards.len == 0) return .{};
    const arena = elaborator.arena;
    const coils = template.of('l').place;
    var reader: Reader = .{ .elaborator = elaborator, .ranks = try arena.alloc(u32, coils.len) };
    @memset(reader.ranks, outlines.none);
    for (coils, 0..) |place, row| try reader.rows.put(arena, names.of(elaborator.outline.files.wordAt(place)), @intCast(row));
    for (cards) |place| try unlessRefused(reader.card(place), {});

    const members = reader.members.items;
    const roots = try arena.alloc(f64, members.len);
    for (roots, members) |*root, row| root.* = @sqrt(try reader.several(coils[row]));
    // ponytail: one matrix over all of them; a body with thousands of coils would want its groups apart.
    const matrix = try arena.alloc(f64, members.len * members.len);
    @memset(matrix, 0);
    for (0..members.len) |rank| matrix[rank * members.len + rank] = 1;
    const shares = try arena.alloc(Share, 2 * reader.pairs.items.len);
    for (reader.pairs.items, 0..) |pair, at| {
        const a, const b = pair.coils;
        const k = pair.k * roots[a] * roots[b];
        matrix[@as(usize, @max(a, b)) * members.len + @min(a, b)] += k;
        const ratio = @sqrt(henries[members[b]] / henries[members[a]]);
        shares[2 * at] = .{ .coil = a, .other = b, .amount = k * ratio };
        shares[2 * at + 1] = .{ .coil = b, .other = a, .amount = k / ratio };
    }
    if (firstImpossible(matrix, members.len)) |rank| {
        const name = elaborator.outline.files.wordAt(coils[members[rank]]);
        const several = for (roots) |root| {
            if (root != 1) break ", for 'm=' divides a coil and leaves what couples it as it was, as in ngspice";
        } else "";
        return elaborator.refuse(.value, reader.named.items[rank], "no coils are coupled so: '{s}' and those named before it would give more energy than they were given, without end{s}", .{ name, several });
    }
    if (shares.len == 0) return .{};
    // On the diagonal stands now what is left of each coil beside those before it.
    const is_tight = for (0..members.len) |rank| {
        if (matrix[rank * members.len + rank] < tight) break true;
    } else false;
    return .{
        .is_tight = is_tight,
        .ranks = reader.ranks,
        .count = @intCast(members.len),
        .shares = shares,
        .wire = try elaborator.linear(if (is_tight) 'h' else 'f', 1, 1, cards[0], cards[0]),
        .source = try elaborator.linear('g', 1, 1, cards[0], cards[0]),
    };
}

/// Puts the wire before a coupled coil between `ends`: its current is the coil's, and the node `volts` stands for it.
pub fn putWire(placer: *Placer, ends: [2]NodeId, place: Place, coupled: *const Coupled) Error!Wire {
    const behind = try placer.own(place);
    const volts = placer.builder.node(try placer.arena.print("{c}{c}{s}", .{ hidden, hidden, try placer.inPath(placer.elaborator.outline.files.wordAt(place)) }));
    try placer.device(.{ .card = coupled.wire, .parallel = 1 }, &((if (coupled.is_tight) [2]NodeId{ volts, ground } else [2]NodeId{ ground, volts }) ++ .{ ends[0], behind }), place, true);
    if (!coupled.is_tight) try placer.device(.{ .card = coupled.source, .parallel = sensed }, &.{ volts, ground, volts, ground }, place, false);
    return .{ .behind = behind, .volts = volts, .minus = ends[1], .place = place, .instance = @intCast(placer.lists[coupled.wire].items.len - 1) };
}

// ---- private ----

/// The first row of the symmetric `matrix`, of `count` rows with its lower half given, by which it has a negative
/// direction; null for one that has none. Below the diagonal it is lost; on it stands what is left of each row. A row that the ones before take up whole is allowed.
fn firstImpossible(matrix: []f64, count: usize) ?usize {
    for (0..count) |column| {
        const own = matrix[column * count + column];
        if (own < -rounding) return column;
        for (column + 1..count) |row| {
            const beside = matrix[row * count + column];
            if (own <= rounding) {
                if (@abs(beside) > @sqrt(rounding)) return row;
                continue;
            }
            for (column + 1..row + 1) |other| matrix[row * count + other] -= beside / own * matrix[other * count + column];
        }
    }
    return null;
}

// ---- tests ----

const testing = std.testing;

test "couplings that no coils can have are found at the coil that breaks them" {
    // Oracle: by hand. The matrix of three coils has the determinant 1 + 2 abc - a a - b b - c c.
    const Case = struct { [3]f64, ?usize };
    for ([_]Case{
        .{ .{ 0.5, 0.3, 0.8 }, null },
        .{ .{ 0.5, -0.3, 0.8 }, 2 },
        .{ .{ 0.9, 0.9, -0.9 }, 2 },
        .{ .{ 1, 0.5, 0.5 }, null },
        .{ .{ 1, 0.5, 0.4 }, 2 },
        .{ .{ -1, 1, -1 }, null },
        .{ .{ 1.2, 0, 0 }, 1 },
    }) |case| {
        errdefer std.debug.print("{any}\n", .{case[0]});
        var matrix = [9]f64{ 1, 0, 0, case[0][0], 1, 0, case[0][1], case[0][2], 1 };
        try testing.expectEqual(case[1], firstImpossible(&matrix, 3));
    }
}
