//! The tables of a generated device: a VerA 0.23.0 device namespace in;
//! the counts, patterns, field lists and staging order the library
//! evaluates in, and the layout record the core sizes its tables from, out.
//! A compile error names what VerA declares that cannot be mapped: more than
//! 64 unknowns or charge sites, charges that are the rows themselves, a
//! constant charge partial, a remembered field that is no exact `f64`.
//! Cites: VerA 0.23.0 `lib/contract.zig` (the tables, `jac_const`,
//! `q_stamps`, `noise_gens`, `updateState`); docs/DECISIONS.md M5, M8 to
//! M10 and ML2; docs/DEVICE_INTERFACE.md section 4 (the staging order).
//!
//! Contents:
//! - `pub fn Tables(comptime V: type) type`: the translated tables of device `V`.
//!     - `pub const unknown_count`, `terminal_count`, `all`, `rows`, `pattern`, `site_pattern`
//!     - `pub const site_count`, `row_count`, `instance_fields`, `state_fields`, `value_count`
//!     - `pub const word_count`, `merged`, `wide_basis`, `generator_list`, `seed_writes`, `batched`, `outputs`, `residual_count`
//! - `pub const Basis = enum`, `pub fn basisOf(comptime V: type, card: [*]const f64) Basis`: a card's derivative basis.
//! - `pub fn layout(comptime V: type, comptime name: [:0]const u8) abi.Layout`: its layout record.
//! - `pub fn constants(comptime V: type) []const ...`: VerA's `jac_const`, or none.
//! - `pub fn toWord(value: anytype) f64`, `pub fn fromWord(comptime Field: type, word: f64) Field`
//! - `pub fn bits(comptime mask: u64) []const usize`: the set bits of a mask, ascending.

const std = @import("std");
const abi = @import("vera_abi");

/// The most unknowns or charge sites a core device holds: one bit each in a `u64`.
const unknowns_max = 64;

/// `Instance` fields the host writes (VerA `contract/host_fields.zig`) and
/// the two it reads after a step: none of them is remembered state.
const host_fields = [_][]const u8{ "mfactor", "bound_step", "discontinuity_order", "plusargs", "cwd", "analysis_name" };

/// The translated tables of `V`: what both the evaluation and the layout read.
pub fn Tables(comptime V: type) type {
    @setEvalBranchQuota(100_000);
    const names = @typeInfo(V.U).@"enum".field_names;
    const n = names.len;
    if (n > unknowns_max or chargeSites(V).len > unknowns_max) @compileError(@typeName(V) ++ ": more unknowns or charge sites than a core device holds");
    if (@hasDecl(V, "q") and !@hasDecl(V, "q_stamps")) @compileError(@typeName(V) ++ ": a device whose charge sites are its rows is not mapped");
    const every: u64 = if (n == 64) ~@as(u64, 0) else (@as(u64, 1) << n) - 1;
    var row_columns: [n]u64 = undefined;
    for (&row_columns, 0..) |*columns, row| columns.* = (V.jac_pattern[row] | constColumns(V, row)) & every;
    var sites: [chargeSites(V).len]u64 = undefined;
    for (&sites, chargeSites(V)) |*columns, given| columns.* = given & every;
    for (constants(V)) |entry| if (entry.c != 0) @compileError(@typeName(V) ++ ": a constant charge partial is not mapped");
    const final_pattern = row_columns;
    const final_sites = sites;
    return struct {
        pub const unknown_count = n;
        pub const terminal_count = V.num_ports;
        pub const all = every;
        pub const rows = V.jac_rows & every;
        pub const pattern = final_pattern;
        pub const site_pattern = final_sites;
        pub const site_count = chargeSites(V).len;
        pub const row_count = @popCount(rows);
        pub const instance_fields: []const []const u8 = if (@hasField(V.Instance, "mfactor")) &.{"mfactor"} else &.{};
        pub const state_fields = remembered(V);
        /// Instance fields, then state fields: the values one point reads after its unknowns.
        pub const value_count = instance_fields.len + state_fields.len;
        /// VerA's `Model`, then one word: the card's derivative basis (`basisOf`).
        pub const word_count = @divCeil(@sizeOf(V.Model), 8) + 1;
        /// VerA's `collapse_full`, the merges of a card that collapses every
        /// branch it can; empty for a device without collapse.
        pub const merged: []const ?u8 = if (@hasDecl(V, "collapse_full")) &V.collapse_full else &.{};
        /// The basis the wide entries batch in: the reduced one where merges
        /// exist (the cards that collapse fully, by far the usual ones), else
        /// the only one there is.
        pub const wide_basis: Basis = if (merged.len != 0) .reduced else .full;
        pub const generator_list = mappedGenerators(V);
        /// The unknowns VerA's `seed` sets (SPICE `MODEINITJCT`), none for a device without it.
        pub const seed_writes: u64 = if (@hasDecl(V, "seed_writes")) @as(u64, V.seed_writes) & every else 0;
        /// Whether VerA's batch family evaluates the device exactly per point.
        pub const batched = @hasDecl(V, "batch_ok") and V.batch_ok;
        /// The outputs of `linearize` in staging order; those of `residual`
        /// are its `f` and `q` entries.
        pub const outputs = outputList(row_count, rows, &final_pattern, &final_sites);
        pub const residual_count = row_count + site_count;
    };
}

/// A card's derivative basis: one lane per unknown the body differentiates
/// by (`full`), or one per root of VerA's `collapse_full`, each merged
/// unknown's share on its root's lane (`reduced`), for a card whose
/// collapse merges exactly those (docs/DECISIONS.md VW4).
pub const Basis = enum { full, reduced };

/// The basis of the prepared card at `card`, as `Card.finish` recorded it
/// in the card's last word.
pub fn basisOf(comptime V: type, card: [*]const f64) Basis {
    const word = card[Tables(V).word_count - 1];
    std.debug.assert(word == 0 or word == 1);
    return if (word == 1) .reduced else .full;
}

/// The layout record of device `V`, exported as model `name`.
pub fn layout(comptime V: type, comptime name: [:0]const u8) abi.Layout {
    const T = Tables(V);
    const generators = comptime list: {
        var list: [T.generator_list.len]abi.Generator = undefined;
        for (&list, T.generator_list) |*generator, index| {
            const given = V.noise_gens[index];
            generator.* = .{ .name = std.fmt.comptimePrint("{s}", .{given.name}), .row = @intCast(given.row), .return_row = @intCast(given.col) };
        }
        break :list list;
    };
    const stamps = comptime list: {
        var list: []const abi.QStamp = &.{};
        for (if (@hasDecl(V, "q_stamps")) V.q_stamps else .{}) |given| list = list ++ [1]abi.QStamp{.{ .site = given.site, .row = @backingInt(given.row), .minus = !(given.sign > 0) }};
        break :list list;
    };
    const field_defaults = comptime defaults(V, T.instance_fields);
    const field_names = comptime list: {
        var list: [T.instance_fields.len][*:0]const u8 = undefined;
        for (&list, T.instance_fields) |*into, field| into.* = std.fmt.comptimePrint("{s}", .{field});
        break :list list;
    };
    const state_defaults = comptime defaults(V, T.state_fields);
    return .{
        .name = name,
        .unknown_count = T.unknown_count,
        .terminal_count = T.terminal_count,
        .row_count = T.row_count,
        .site_count = T.site_count,
        .field_count = T.instance_fields.len,
        .generator_count = T.generator_list.len,
        .limits = @hasDecl(V, "limit"),
        .batched = T.batched,
        .seeds = T.seed_writes,
        .word_count = T.word_count,
        .state_count = T.state_fields.len,
        .linearize_count = T.outputs.len,
        .residual_count = T.residual_count,
        .q_stamp_count = stamps.len,
        .outputs = &T.outputs,
        .q_stamps = stamps.ptr,
        .generators = &generators,
        .field_defaults = &field_defaults,
        .field_names = &field_names,
        .state_defaults = &state_defaults,
    };
}

/// VerA's `jac_const`: the constant partials of the columns its body does not differentiate by.
pub fn constants(comptime V: type) []const std.meta.Elem(@TypeOf(V.jac_const)) {
    return if (@hasDecl(V, "jac_const")) &V.jac_const else &.{};
}

/// `value` of a VerA field as one exact `f64`: an integer of at most 53
/// bits or a bool. A compile error for any other field type.
pub fn toWord(value: anytype) f64 {
    return switch (@typeInfo(@TypeOf(value))) {
        .float => value,
        .int => |int| if (int.bits > 53) @compileError("an integer field wider than 53 bits is not mapped") else @floatFromInt(value),
        .bool => @floatFromInt(@intFromBool(value)),
        else => @compileError("a field of type " ++ @typeName(@TypeOf(value)) ++ " is not mapped"),
    };
}

/// `word` as a VerA field of type `Field`, the inverse of `toWord`.
pub fn fromWord(comptime Field: type, word: f64) Field {
    return switch (@typeInfo(Field)) {
        .float => @floatCast(word),
        .int => @intFromFloat(word),
        .bool => word != 0,
        else => comptime unreachable,
    };
}

/// The set bits of `mask`, ascending.
pub fn bits(comptime mask: u64) []const usize {
    var list: []const usize = &.{};
    var rest = mask;
    while (rest != 0) : (rest &= rest - 1) list = list ++ .{@as(usize, @ctz(rest))};
    return list;
}

// ---- private ----

/// The columns `jac_const` gives row `row` a constant partial in.
fn constColumns(comptime V: type, comptime row: usize) u64 {
    var columns: u64 = 0;
    for (constants(V)) |entry| {
        if (@backingInt(entry.row) == row and entry.g != 0) columns |= @as(u64, 1) << @backingInt(entry.col);
    }
    return columns;
}

/// VerA's charge sites, one pattern each; none for a device without `q`.
fn chargeSites(comptime V: type) []const u64 {
    return if (@hasDecl(V, "q_stamps")) &V.q_site_pattern else &.{};
}

/// The names of the fields VerA remembers across accepted points, when it
/// declares `updateState`: each field of `Instance` the host does not
/// write, then each field of `State` as `staged__<name>`.
fn remembered(comptime V: type) []const []const u8 {
    @setEvalBranchQuota(100_000);
    var list: []const []const u8 = &.{};
    if (!@hasDecl(V, "updateState")) return list;
    for (@typeInfo(V.Instance).@"struct".field_names) |field| {
        for (host_fields) |host| {
            if (std.mem.eql(u8, host, field)) break;
        } else list = list ++ .{field};
    }
    for (@typeInfo(V.State).@"struct".field_names) |field| list = list ++ .{"staged__" ++ field};
    return list;
}

/// VerA's default of each field of `field_names`, as `f64`s: an `Instance`
/// field's, or for `staged__<name>` the `State` field's.
fn defaults(comptime V: type, comptime field_names: []const []const u8) [field_names.len]f64 {
    @setEvalBranchQuota(100_000);
    var values: [field_names.len]f64 = undefined;
    for (&values, field_names) |*value, field| value.* = if (std.mem.startsWith(u8, field, "staged__"))
        toWord(@field(V.State{}, field["staged__".len..]))
    else
        toWord(@field(V.Instance{}, field));
    return values;
}

/// The positions in `V.noise_gens` of the generators the core can hold:
/// white ones, thermal or shot.
fn mappedGenerators(comptime V: type) []const usize {
    var list: []const usize = &.{};
    for (if (@hasDecl(V, "noise_gens")) V.noise_gens else .{}, 0..) |generator, index| {
        if (generator.kind == .thermal or generator.kind == .shot) list = list ++ .{index};
    }
    return list;
}

/// The staging order of one `linearize`: `f` per row, `g` per row and
/// column, `q` per site, `c` per site and column; rows, sites and columns
/// ascending (docs/DEVICE_INTERFACE.md section 4).
fn outputList(comptime row_count: usize, comptime rows: u64, comptime pattern: []const u64, comptime sites: []const u64) [outputCount(row_count, rows, pattern, sites)]abi.Output {
    @setEvalBranchQuota(1_000_000);
    var list: [outputCount(row_count, rows, pattern, sites)]abi.Output = undefined;
    var next: usize = 0;
    for (bits(rows)) |row| {
        list[next] = .{ .plane = .f, .row = row, .column = 0 };
        next += 1;
    }
    for (bits(rows)) |row| for (bits(pattern[row])) |column| {
        list[next] = .{ .plane = .g, .row = row, .column = column };
        next += 1;
    };
    for (0..sites.len) |site| {
        list[next] = .{ .plane = .q, .row = site, .column = 0 };
        next += 1;
    }
    for (sites, 0..) |columns, site| for (bits(columns)) |column| {
        list[next] = .{ .plane = .c, .row = site, .column = column };
        next += 1;
    };
    std.debug.assert(next == list.len);
    return list;
}

fn outputCount(comptime row_count: usize, comptime rows: u64, comptime pattern: []const u64, comptime sites: []const u64) usize {
    var count = row_count + sites.len;
    for (bits(rows)) |row| count += @popCount(pattern[row]);
    for (sites) |columns| count += @popCount(columns);
    return count;
}
