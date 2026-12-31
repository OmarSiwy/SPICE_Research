//! A result of the core as the deck's writer knows it: the core numbers its sources and elements, the deck names them.
//! What is the reader's own, a node or a source it made, is not in it; the parts of a noise are in ngspice's unit.
//! Cites: ngspice 47 `frontend/outitf.c` and `spicelib/analysis/noisean.c` (what the vectors are called).
//!
//! Contents:
//! - `pub const Named = struct`: a source in its place.
//! - `pub const Asked = struct`: names asked after, for many to be held against.
//!     - `pub fn put(asked: *Asked, arena: Allocator, name: []const u8, row: u32) Allocator.Error!u32`
//!     - `pub fn get(asked: *const Asked, name: []const u8) ?u32`
//! - `pub const Names = struct`: what the deck calls the elements the core numbers.
//!     - `pub fn of(all: *const Names, called: []const u8) ?Part`
//!     - `pub fn find(all: *const Names, arena: Allocator, asked: []const []const u8) Allocator.Error![]const ?[2]u32`
//! - `pub fn shown(arena: Allocator, names: *const Names, result: Result, without: []const u8, parts: ?Asked) Allocator.Error!Result`

const std = @import("std");
const Allocator = std.mem.Allocator;
const device = @import("device");
const Result = @import("core").Result;
const lines = @import("line.zig");
const plots = @import("../control/plots.zig");
const hidden = @import("place.zig").hidden;
const Place = @import("../reader/cursor.zig").Place;

/// A source: its name with the path of its call, in small letters, and its
/// card. `drives`: a current source, whose row of the circuit's table is the
/// voltage that drives it.
pub const Named = struct { name: []const u8, place: Place, drives: bool };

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
            const leaf = if (std.mem.findScalarLast(u8, name, '.')) |point| point + 1 else 0;
            // Only a call's name goes before a point, and that starts with an 'x'.
            const lettered = leaf > 2 and name[1] == '.' and name[0] != 'x' and leaf < name.len and name[0] == name[leaf];
            first.* = try rows.put(arena, if (lettered) name[2..] else name, @intCast(row));
        }
        var left = rows.rows.count();
        walk: for (all.devices, 0..) |batch, at| for (batch, 0..) |known, instance| {
            if (left == 0) break :walk;
            const row = rows.get(known) orelse continue;
            if (found[row] != null) continue;
            found[row] = .{ @intCast(at), @intCast(instance) };
            left -= 1;
        };
        for (found, firsts) |*own, first| own.* = found[first];
        return found;
    }
};

/// ngspice's names for the noises our models call otherwise: the model, whose kernels begin with its name, or any; our label;
/// and ngspice's (`b4noi.c`, `vbicnoise.c`, `hicum2noise.c`, `jfetnoi.c`). Where a label has several sources each is told by the two
/// unknowns of its model it lies between, in the order the source declares them, for no library promises an order of its generators.
const noises = [_]struct { []const u8, []const u8, []const struct { ?[2]u8, []const u8 } }{
    .{ "bsim4va", "Rbulk", &.{ .{ .{ 8, 9 }, "rbps" }, .{ .{ 8, 10 }, "rbpd" }, .{ .{ 3, 8 }, "rbpb" }, .{ .{ 3, 9 }, "rbsb" }, .{ .{ 3, 10 }, "rbdb" } } },
    .{ "bsim4va", "shot", &.{ .{ .{ 5, 6 }, "igs" }, .{ .{ 4, 6 }, "igd" }, .{ .{ 6, 8 }, "igb" } } },
    .{ "bsim4va", "thermal", &.{.{ null, "id" }} },
    .{ "vbic", "Ibei shot noise", &.{.{ null, "ib" }} },
    .{ "vbic", "Ibei flicker noise", &.{.{ null, "1overfbe" }} },
    .{ "vbic", "Ibex flicker noise", &.{.{ null, "1overfbex" }} },
    .{ "vbic", "Ibep flicker noise", &.{.{ null, "1overfbep" }} },
    .{ "vbic", "transport current shot noise", &.{.{ null, "ic" }} },
    .{ "vbic", "parasitic transport current shot noise", &.{.{ null, "iccp" }} },
    .{ "vbic", "rcx thermal noise", &.{.{ null, "rc" }} },
    .{ "vbic", "rbx thermal noise", &.{.{ null, "rb" }} },
    .{ "hicumL2", "flicker", &.{.{ null, "1overfbe" }} },
    .{ "hicumL2", "flicker_re", &.{.{ null, "1overfre" }} },
    .{ "", "flicker", &.{.{ null, "1overf" }} },
    .{ "", "channel", &.{.{ null, "id" }} },
};

/// The models whose noises ngspice parts by points, `onoise.m1.id`, and not by `_`.
const dotted = [_][]const u8{ "bsim3", "bsim4va", "b3soi" };

/// A copy of `result` with the deck's names in place of the core's numbers
/// and without the columns that are the reader's own or start with `without`;
/// of a noise's parts those in `parts`, all of them for null.
pub fn shown(arena: Allocator, names: *const Names, result: Result, without: []const u8, parts: ?Asked) Allocator.Error!Result {
    var columns: std.ArrayList(usize) = .empty;
    for (result.varnames, 0..) |column, at| {
        if (std.mem.findScalar(u8, column, hidden) != null) continue;
        if (names.has_shunts) if (names.of(column)) |found| if (found.name.len == 0) continue;
        if (without.len > 0 and std.mem.startsWith(u8, column, without)) continue;
        // A coil is its inductance: what else the core's has, its deck did not write.
        if (std.mem.startsWith(u8, column, "lrs.") and !std.mem.endsWith(u8, column, ".l")) continue;
        const inside = std.mem.cutSuffix(u8, std.mem.cutPrefix(u8, column, "i(") orelse "", ")") orelse "";
        if (inside.len == 0 or isCurrent(names.of(inside), result.varnames, at)) try columns.append(arena, at);
    }
    // A pole-zero asked for one kind of roots that has the other alone.
    if (columns.items.len == 0 and without.len > 0) {
        const first = if (std.mem.eql(u8, without, "pole(")) "zero(1)" else "pole(1)";
        return .{ .plotname = try arena.dupe(u8, result.plotname), .varnames = try arena.dupe([]const u8, &.{first}), .is_complex = true, .npoints = 0, .data = &.{} };
    }
    var copy = try plots.picked(arena, result, columns.items);
    if (std.mem.find(u8, result.plotname, "oise") != null or std.mem.find(u8, result.plotname, "NOISE") != null) copy = try parted(arena, names, copy, parts);
    if (std.mem.startsWith(u8, result.plotname, "Sensitivity")) {
        // By the ohms a card says, where the core has it by those the resistor has.
        const data = try arena.dupe(f64, copy.data);
        // No value where the query did not get to its end.
        for (data, 0..) |*value, at| {
            const column = copy.varnames[at % copy.varnames.len];
            const row = std.fmt.parseInt(u32, std.mem.cutPrefix(u8, column, "r") orelse continue, 10) catch continue;
            if (row < names.shares.len) value.* *= names.shares[row];
        }
        copy.data = data;
    }
    copy.varnames = try rename(arena, names, copy.varnames);
    copy.plotname = try arena.dupe(u8, result.plotname);
    return copy;
}

// ---- private ----

/// What ngspice calls noise `label` of `model`, the `nth` of that label: from the table, else the label in small letters, without
/// the words "shot noise" and "thermal noise" and with `_` for what ends a name in a file.
fn noiseOf(arena: Allocator, model: []const u8, label: []const u8, nth: usize) Allocator.Error![]const u8 {
    for (noises) |row| if (std.mem.startsWith(u8, model, row[0]) and std.mem.eql(u8, label, row[1])) {
        const ends = endsOf(model, label, nth);
        for (row[2]) |own| if (own[0] == null or std.mem.eql(u8, &own[0].?, &ends)) return own[1];
    };
    const named = std.mem.cutSuffix(u8, label, " shot noise") orelse std.mem.cutSuffix(u8, label, " thermal noise") orelse label;
    const own = try std.ascii.allocLowerString(arena, named);
    for (own) |*byte| if (std.mem.findScalar(u8, " \t,=()", byte.*) != null) {
        byte.* = '_';
    };
    return own;
}

/// The unknowns between which the `nth` generator called `label` of `model` lies, the lower first; of a kernel's its model's, which lists them as it does.
fn endsOf(model: []const u8, label: []const u8, nth: usize) [2]u8 {
    const kind = device.modelOfKernel(std.meta.stringToEnum(device.Kind, model).?);
    const record = device.layoutOf(kind);
    var left = nth;
    for (record.generators[0..record.generator_count]) |generator| if (std.mem.eql(u8, std.mem.span(generator.name), label)) {
        if (left == 0) return .{ @min(generator.row, generator.return_row), @max(generator.row, generator.return_row) };
        left -= 1;
    };
    unreachable; // the column is one of these generators'
}

/// A noise with its parts as ngspice has them: under its names, those of one name in one element summed; the core's are squares,
/// ngspice's in the unit of the whole; and behind them per element the whole of its parts, `onoise_d1`. Of all these only
/// what is in `wanted`, where that is given.
fn parted(arena: Allocator, names: *const Names, result: Result, wanted: ?Asked) Allocator.Error!Result {
    const stride = result.varnames.len;
    // Per column where it goes, and the whole it is a part of, counted from one.
    const into = try arena.alloc(usize, stride);
    const owners = try arena.alloc(usize, stride);
    var parts: std.StringArrayHashMapUnmanaged(usize) = .empty;
    var wholes: std.StringArrayHashMapUnmanaged(void) = .empty;
    var seen: std.StringHashMapUnmanaged(usize) = .empty;
    var varnames: std.ArrayList([]const u8) = .empty;
    for (result.varnames, into, owners) |column, *at, *owner| {
        at.*, owner.* = .{ varnames.items.len, 0 };
        const own = std.mem.cutPrefix(u8, column, "onoise.") orelse column;
        const found = names.of(own) orelse Names.Part{ .name = "", .part = "" };
        if (found.part.len == 0) {
            try varnames.append(arena, column);
            continue;
        }
        const model = own[0..std.mem.findScalar(u8, own, '.').?];
        const between: u8 = for (dotted) |known| {
            if (std.mem.startsWith(u8, model, known)) break '.';
        } else '_';
        const count = try seen.getOrPutValue(arena, column, 0);
        const name = try noiseOf(arena, model, found.part, count.value_ptr.*);
        count.value_ptr.* += 1;
        const entry = try parts.getOrPutValue(arena, try arena.print("onoise{c}{s}{c}{s}", .{ between, found.name, between, name }), varnames.items.len);
        at.* = entry.value_ptr.*;
        if (at.* == varnames.items.len) try varnames.append(arena, entry.key_ptr.*);
        owner.* = (try wholes.getOrPut(arena, try arena.print("onoise{c}{s}", .{ between, found.name }))).index + 1;
    }
    const wide = varnames.items.len + wholes.count();
    const data = try arena.alloc(f64, result.npoints * wide);
    @memset(data, 0);
    for (0..result.npoints) |point| {
        const row = data[point * wide ..][0..wide];
        for (result.data[point * stride ..][0..stride], into, owners) |square, at, owner| {
            row[at] += square;
            if (owner > 0) row[varnames.items.len + owner - 1] += square;
        }
        for (parts.values()) |at| row[at] = @sqrt(row[at]);
        for (row[varnames.items.len..]) |*whole| whole.* = @sqrt(whole.*);
    }
    try varnames.appendSlice(arena, wholes.keys());
    var copy = result;
    copy.varnames = varnames.items;
    copy.data = data;
    const few = wanted orelse return copy;
    var columns: std.ArrayList(usize) = .empty;
    for (varnames.items, 0..) |name, at| {
        if (few.get(name) != null or !(parts.contains(name) or wholes.contains(name))) try columns.append(arena, at);
    }
    return plots.picked(arena, copy, columns.items);
}

/// Whether an unknown of `element` is a current its deck can ask for: that
/// of a voltage source, of a coil, of an E, of a B that gives volts or of an H's output. What else a
/// device solves for inside is its own.
fn isCurrent(element: ?Names.Part, columns: []const []const u8, at: usize) bool {
    const found = element orelse return false;
    if (found.drives or found.is_aside) return false;
    return switch (leafOf(found.name)) {
        'v', 'e', 'b', 't', 'o', 'y' => true,
        // Its own, or that of the wire before a coupled one, whose second is the wire's volts'.
        'l' => std.mem.eql(u8, found.part, "0"),
        // A linear one's first unknown is the current it follows; a source by formula has its own alone.
        'h' => std.mem.eql(u8, found.part, "1") or isAlone(columns, at, found.batch),
        else => false,
    };
}

/// Whether the device of column `at`, its first unknown, has no second. The core writes the first unknown of every device
/// of a batch and then their second ones (`Batch.internal`), so that one stands a `batch` further on.
fn isAlone(columns: []const []const u8, at: usize, batch: usize) bool {
    const own = columns[at];
    std.debug.assert(batch > 0 and std.mem.endsWith(u8, own, ".0)"));
    if (at + batch >= columns.len) return true;
    const other = columns[at + batch];
    return other.len != own.len or !std.mem.eql(u8, own[0 .. own.len - "0)".len], other[0 .. own.len - "0)".len]);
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
