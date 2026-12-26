//! A result of the core as the deck's writer knows it: the core numbers its sources and elements, the deck names them.
//! What is the reader's own, a node or a source it made, is not in it; the parts of a noise are in ngspice's unit.
//! Cites: ngspice 47 `frontend/outitf.c` and `spicelib/analysis/noisean.c` (what the vectors are called).
//!
//! Contents:
//! - `pub const Named = struct`: a source in its place.
//! - `pub const Names = struct`: what the deck calls the elements the core numbers.
//!     - `pub fn of(all: *const Names, called: []const u8) ?Part`
//!     - `pub fn find(all: *const Names, name: []const u8) ?struct { u32, u32 }`
//! - `pub fn width(result: Result) usize`
//! - `pub fn shown(arena: Allocator, names: *const Names, result: Result, without: []const u8) Allocator.Error!Result`
//! - `pub fn picked(arena: Allocator, result: Result, columns: []const usize) Allocator.Error!Result`

const std = @import("std");
const Allocator = std.mem.Allocator;
const Result = @import("core").Result;
const lines = @import("line.zig");
const hidden = @import("place.zig").hidden;
const Place = @import("cursor.zig").Place;

/// A source: its name with the path of its call, in small letters, and its
/// card. `drives`: a current source, whose row of the circuit's table is the
/// voltage that drives it.
pub const Named = struct { name: []const u8, place: Place, drives: bool };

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

    /// An element, and which of its values or noises.
    pub const Part = struct { name: []const u8, part: []const u8, drives: bool = false };

    /// The element the core calls `v3`, `r0`, `c1`, `cc2`, `batch2.0.4`,
    /// `diode.2.0.white` or `r1.thermal`; null for what is no element's.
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
                if (std.mem.eql(u8, kind, table[0])) return if (at < table[1].len) .{ .name = table[1][at], .part = rest } else null;
            }
        }
        // `batch<b>.<instance>.<unknown>`, or `<model>.<b>.<instance>.<field>`.
        const batch = if (row != null and std.mem.eql(u8, kind, "batch")) row.? else std.fmt.parseInt(u32, parts.next() orelse return null, 10) catch return null;
        const instance = std.fmt.parseInt(u32, parts.next() orelse return null, 10) catch return null;
        if (batch >= all.devices.len or instance >= all.devices[batch].len) return null;
        return .{ .name = all.devices[batch][instance], .part = parts.rest() };
    }

    /// The batch and the instance of the device its deck calls `name`, in
    /// small letters: `x1.m1`, or `m.x1.m1` as ngspice has it. Null for no
    /// device. It reads every name: for the few a deck asks after.
    pub fn find(all: *const Names, name: []const u8) ?struct { u32, u32 } {
        const leaf = if (std.mem.findScalarLast(u8, name, '.')) |point| point + 1 else 0;
        // Only a call's name goes before a point, and that starts with an 'x'.
        const lettered = leaf > 2 and name[1] == '.' and name[0] != 'x' and leaf < name.len and name[0] == name[leaf];
        const plain = if (lettered) name[2..] else name;
        for (all.devices, 0..) |batch, row| for (batch, 0..) |known, instance| {
            if (std.mem.eql(u8, known, plain)) return .{ @intCast(row), @intCast(instance) };
        };
        return null;
    }
};

/// The doubles of one value of a result.
pub fn width(result: Result) usize {
    return if (result.is_complex) 2 else 1;
}

/// A copy of `result` with the deck's names in place of the core's numbers
/// and without the columns that are the reader's own or start with `without`.
pub fn shown(arena: Allocator, names: *const Names, result: Result, without: []const u8) Allocator.Error!Result {
    var columns: std.ArrayList(usize) = .empty;
    for (result.varnames, 0..) |column, at| {
        if (std.mem.findScalar(u8, column, hidden) != null) continue;
        if (without.len > 0 and std.mem.startsWith(u8, column, without)) continue;
        // A coil is its inductance: what else the core's has, its deck did not write.
        if (std.mem.startsWith(u8, column, "lrs.") and !std.mem.endsWith(u8, column, ".l")) continue;
        const inside = std.mem.cutSuffix(u8, std.mem.cutPrefix(u8, column, "i(") orelse "", ")") orelse "";
        if (inside.len == 0 or isCurrent(names.of(inside))) try columns.append(arena, at);
    }
    // A pole-zero asked for one kind of roots that has the other alone.
    if (columns.items.len == 0 and without.len > 0) {
        const first = if (std.mem.eql(u8, without, "pole(")) "zero(1)" else "pole(1)";
        return .{ .plotname = try arena.dupe(u8, result.plotname), .varnames = try arena.dupe([]const u8, &.{first}), .is_complex = true, .npoints = 0, .data = &.{} };
    }
    var copy = try picked(arena, result, columns.items);
    if (std.mem.find(u8, result.plotname, "oise") != null or std.mem.find(u8, result.plotname, "NOISE") != null) copy = try parted(arena, names, copy);
    if (std.mem.startsWith(u8, result.plotname, "Sensitivity")) {
        // By the ohms a card says, where the core has it by those the resistor has.
        const data = try arena.dupe(f64, copy.data);
        for (copy.varnames, data) |column, *value| {
            const row = std.fmt.parseInt(u32, std.mem.cutPrefix(u8, column, "r") orelse continue, 10) catch continue;
            if (row < names.shares.len) value.* *= names.shares[row];
        }
        copy.data = data;
    }
    copy.varnames = try rename(arena, names, copy.varnames);
    copy.plotname = try arena.dupe(u8, result.plotname);
    return copy;
}

/// A copy of `result` that holds its columns `columns`, in that order.
pub fn picked(arena: Allocator, result: Result, columns: []const usize) Allocator.Error!Result {
    const each = width(result);
    const stride = result.varnames.len * each;
    const names = try arena.alloc([]const u8, columns.len);
    const data = try arena.alloc(f64, result.npoints * names.len * each);
    for (names, columns) |*name, at| name.* = result.varnames[at];
    for (0..result.npoints) |point| for (columns, 0..) |at, into| {
        @memcpy(data[(point * names.len + into) * each ..][0..each], result.data[point * stride + at * each ..][0..each]);
    };
    var copy = result;
    copy.varnames = names;
    copy.data = data;
    return copy;
}

// ---- private ----

/// A noise with its parts as ngspice has them: the core's are squares, ngspice's in the unit of the whole; and behind
/// them per element the whole of its parts, `onoise_d1`.
fn parted(arena: Allocator, names: *const Names, result: Result) Allocator.Error!Result {
    const stride = result.varnames.len;
    // Per column the element it is a part of, counted from one.
    const owners = try arena.alloc(usize, stride);
    @memset(owners, 0);
    var elements: std.StringArrayHashMapUnmanaged(void) = .empty;
    const varnames = try arena.dupe([]const u8, result.varnames);
    for (result.varnames, owners, varnames) |column, *owner, *varname| {
        const found = names.of(std.mem.cutPrefix(u8, column, "onoise.") orelse column) orelse continue;
        if (found.part.len == 0) continue;
        owner.* = (try elements.getOrPut(arena, try arena.dupe(u8, found.name))).index + 1;
        varname.* = try arena.print("onoise_{s}_{s}", .{ found.name, found.part });
    }
    const wide = stride + elements.count();
    const data = try arena.alloc(f64, result.npoints * wide);
    for (0..result.npoints) |point| {
        const row = data[point * wide ..][0..wide];
        @memcpy(row[0..stride], result.data[point * stride ..][0..stride]);
        @memset(row[stride..], 0);
        for (owners, 0..) |owner, column| if (owner > 0) {
            row[stride + owner - 1] += row[column];
            row[column] = @sqrt(row[column]);
        };
        for (row[stride..]) |*whole| whole.* = @sqrt(whole.*);
    }
    const wholes = try arena.alloc([]const u8, elements.count());
    for (wholes, elements.keys()) |*whole, element| whole.* = try arena.print("onoise_{s}", .{element});
    var copy = result;
    copy.varnames = try std.mem.concat(arena, []const u8, &.{ varnames, wholes });
    copy.data = data;
    return copy;
}

/// Whether an unknown of `element` is a current its deck can ask for: that
/// of a voltage source, of a coil, of an E, of a B that gives volts or of an H's output. What else a
/// device solves for inside is its own.
fn isCurrent(element: ?Names.Part) bool {
    const found = element orelse return false;
    if (found.drives) return false;
    return switch (leafOf(found.name)) {
        'v', 'e', 'b', 't', 'o', 'y' => true,
        // Its own, or that of the wire before a coupled one, whose second is the wire's volts'.
        'l' => std.mem.eql(u8, found.part, "0"),
        // Its first unknown is the current it follows.
        'h' => std.mem.eql(u8, found.part, "1"),
        else => false,
    };
}

/// The letter of the element `name`, its path before it left out.
fn leafOf(name: []const u8) u8 {
    return name[if (std.mem.findScalarLast(u8, name, '.')) |point| point + 1 else 0];
}

/// The columns of a result with the deck's names in place of the core's numbers.
fn rename(arena: Allocator, names: *const Names, columns: []const []const u8) Allocator.Error![]const []const u8 {
    const renamed = try arena.alloc([]const u8, columns.len);
    for (renamed, columns) |*into, column| {
        into.* = if (std.mem.cutPrefix(u8, column, "output_impedance_at_")) |output|
            try arena.print("output_impedance_at_{s}", .{(try rename(arena, names, &.{output}))[0]})
        else if (std.mem.cutPrefix(u8, column, "i(")) |rest|
            if (names.of(std.mem.cutSuffix(u8, rest, ")") orelse rest)) |found|
                // A line has a current at either end: ngspice's names for them, whose files say `v(t1#i1)`.
                if (std.mem.findScalar(u8, lines.letters, leafOf(found.name)) == null)
                    try arena.print("i({s})", .{found.name})
                else if (leafOf(found.name) == 'y')
                    try arena.print("{s}#branch{s}", .{ found.name, if (found.part[0] == '0') "1" else "2" })
                else
                    try arena.print("v({s}#i{s})", .{ found.name, if (found.part[0] == '0') "1" else "2" })
            else
                try arena.dupe(u8, column)
        else if (std.mem.cutSuffix(u8, column, "#input_impedance")) |source|
            try arena.print("{s}#input_impedance", .{if (names.of(source)) |found| found.name else source})
        else if (names.of(column)) |found|
            // A sensitivity: the element, or one of its values.
            if (found.part.len == 0 or std.mem.startsWith(u8, column, "lrs.")) try arena.dupe(u8, found.name) else try arena.print("{s}_{s}", .{ found.name, found.part })
        else
            try arena.dupe(u8, column);
    }
    return renamed;
}
