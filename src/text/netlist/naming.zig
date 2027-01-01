//! What the deck calls the elements that the core numbers: a name of the core's in; the element, with the path of its call, and the
//! part of it that is meant, out. `control/shown.zig` writes a result in these names.
//! Cites: ngspice 47 `frontend/outitf.c` (what the vectors are called).
//!
//! Contents:
//! - `pub const Named = struct`: a source in its place.
//! - `pub const Asked = struct`: names asked after, for many to be held against.
//!     - `pub fn put(asked: *Asked, arena: Allocator, name: []const u8, row: u32) Allocator.Error!u32`
//!     - `pub fn get(asked: *const Asked, name: []const u8) ?u32`
//! - `pub const Names = struct`: what the deck calls the elements the core numbers.
//!     - `pub fn of(all: *const Names, called: []const u8) ?Part`
//!     - `pub fn find(all: *const Names, arena: Allocator, asked: []const []const u8) Allocator.Error![]const ?[2]u32`
//! - `pub fn unlettered(name: []const u8) []const u8`

const std = @import("std");
const Allocator = std.mem.Allocator;
const hidden = @import("place.zig").hidden;
const NodeId = @import("core").circuit.NodeId;
const Place = @import("reader").cursor.Place;

/// A source: its name with the path of its call, in small letters, and its
/// card. `drives`: a current source, whose row of the circuit's table is the
/// voltage that drives it. `ends`: the nodes its card names, where the source itself may stand behind a port's impedance or
/// before what follows its current.
pub const Named = struct { name: []const u8, place: Place, drives: bool, ends: [2]NodeId };

/// Names somebody asks after, for many names to be held against in one walk.
pub const Asked = struct {
    rows: std.StringHashMapUnmanaged(u32) = .empty,
    /// A bit for what an asked name's length and end come to: most others are passed by without a look at the table.
    marks: u64 = 0,

    /// Row `row` asks after `name`, which must outlive this; the first row that did.
    pub fn put(asked: *Asked, arena: Allocator, name: []const u8, row: u32) Allocator.Error!u32 {
        asked.marks |= markOf(name);
        return (try asked.rows.getOrPutValue(arena, name, row)).value_ptr.*;
    }

    /// The first row that asks after `name`; null for none.
    pub fn get(asked: *const Asked, name: []const u8) ?u32 {
        return if (asked.marks & markOf(name) == 0) null else asked.rows.get(name);
    }

    fn markOf(name: []const u8) u64 {
        if (name.len < 2) return 1;
        return @as(u64, 1) << @truncate(name.len *% 7 +% name[name.len - 1] +% name[name.len - 2]);
    }
};

/// What the deck calls the elements the core numbers, each with the path of
/// its call. The passive elements' lists are empty unless an analysis names them.
pub const Names = struct {
    sources: []const Named,
    resistors: []const []const u8 = &.{},
    /// Per resistor its ohms over those its card says.
    shares: []const f64 = &.{},
    grounded: []const []const u8 = &.{},
    coupling: []const []const u8 = &.{},
    /// Per batch of the circuit its instances; empty for a batch nobody asks of.
    devices: []const []const []const u8 = &.{},
    /// Whether an option put elements of no name at the nodes, which no list shows.
    has_shunts: bool = false,

    /// An element, and which of its values or noises; of a device, how many its batch has. No name: an option's, of no card.
    /// `is_aside`: what the deck asks by this name stands elsewhere, a coupled coil's current with the wire before it.
    pub const Part = struct { name: []const u8, part: []const u8, drives: bool = false, is_aside: bool = false, batch: usize = 0 };

    /// The element the core calls `v3`, `r0`, `c1`, `cc2`, `batch2.0.4`,
    /// `diode.2.0.white` or `r1.thermal`; null for what is no element's. One
    /// past the deck's own, a capacitance of `cshunt`, has no name.
    pub fn of(all: *const Names, called: []const u8) ?Part {
        var parts = std.mem.splitScalar(u8, called, '.');
        const head = parts.first();
        const letters = head.len - std.mem.trimEnd(u8, head, "0123456789").len;
        const kind = head[0 .. head.len - letters];
        const row = std.fmt.parseInt(u32, head[kind.len..], 10) catch null;
        const rest = parts.rest();
        if (row) |at| {
            if (std.mem.eql(u8, kind, "v")) return if (at < all.sources.len) .{ .name = all.sources[at].name, .part = rest, .drives = all.sources[at].drives } else null;
            for ([_]struct { []const u8, []const []const u8 }{ .{ "r", all.resistors }, .{ "c", all.grounded }, .{ "cc", all.coupling } }) |table| {
                if (std.mem.eql(u8, kind, table[0])) return .{ .name = if (at < table[1].len) table[1][at] else "", .part = rest };
            }
        }
        // `batch<b>.<instance>.<unknown>`, or `<model>.<b>.<instance>.<field>`.
        const batch = if (row != null and std.mem.eql(u8, kind, "batch")) row.? else std.fmt.parseInt(u32, parts.next() orelse return null, 10) catch return null;
        const instance = std.fmt.parseInt(u32, parts.next() orelse return null, 10) catch return null;
        if (batch >= all.devices.len or instance >= all.devices[batch].len) return null;
        const name = all.devices[batch][instance];
        const is_aside = name[0] == hidden;
        return .{ .name = name[@intFromBool(is_aside)..], .part = parts.rest(), .is_aside = is_aside, .batch = all.devices[batch].len };
    }

    /// The batch and the instance of each device of `asked`, as its deck
    /// calls it, in small letters: `x1.m1`, or `m.x1.m1` as ngspice has it.
    /// Null for no device. It reads each name once at most, however many are asked.
    pub fn find(all: *const Names, arena: Allocator, asked: []const []const u8) Allocator.Error![]const ?[2]u32 {
        const found = try arena.alloc(?[2]u32, asked.len);
        const firsts = try arena.alloc(u32, asked.len);
        @memset(found, null);
        var rows: Asked = .{};
        for (asked, firsts, 0..) |name, *first, row| {
            first.* = try rows.put(arena, unlettered(name), @intCast(row));
        }
        var left = rows.rows.count();
        walk: for (all.devices, 0..) |batch, at| for (batch, 0..) |known, instance| {
            if (left == 0) break :walk;
            // A flattened deck's has its letter before the path in its own name.
            const row = rows.get(known) orelse rows.get(unlettered(known)) orelse continue;
            if (found[row] != null) continue;
            found[row] = .{ @intCast(at), @intCast(instance) };
            left -= 1;
        };
        for (found, firsts) |*own, first| own.* = found[first];
        return found;
    }
};

/// `name`, in letters of any size, as a path and a name alone: `x1.v2` of `v.x1.v2`, which is how ngspice and ESpice write an element inside a call.
pub fn unlettered(name: []const u8) []const u8 {
    // Only a call's name goes before a point, and that starts with an 'x'.
    if (name.len < 3 or name[1] != '.' or std.ascii.toLower(name[0]) == 'x') return name;
    const leaf = std.mem.findScalarLast(u8, name, '.').? + 1;
    const is_lettered = leaf > 2 and leaf < name.len and std.ascii.toLower(name[0]) == std.ascii.toLower(name[leaf]);
    return if (is_lettered) name[2..] else name;
}
