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
//!     - `pub const word_count`, `generator_list`, `seed_writes`, `flows`, `outputs`
//!     - `pub fn firstOf(comptime index: usize) u8`, `pub fn shared(comptime index: usize) bool`: which rows of its noise are one source.
//! - `pub fn layout(comptime V: type, comptime name: [:0]const u8) abi.Layout`: its layout record.
//! - `pub fn insideOf(comptime V: type) []const Inside`: the values a model names of itself.
//! - `pub const Inside = struct`: one of them.
//! - `pub fn constants(comptime V: type) []const ...`: VerA's `jac_const`, or none.
//! - `pub fn toWord(value: anytype) f64`, `pub fn fromWord(comptime Field: type, word: f64) Field`
//! - `pub fn bits(comptime mask: u64) []const usize`: the set bits of a mask, ascending.

const std = @import("std");
const abi = @import("vera_abi");

/// A value a model names of itself: its position in VerA's `op_vars`, and
/// whether devices side by side add it up.
pub const Inside = struct { variable: usize, adds_up: bool };

/// The most unknowns or charge sites a core device holds: one bit each in a `u64`.
const unknowns_max = 64;

/// `Instance` fields the host writes (VerA `contract/host_fields.zig`) and
/// the two it reads after a step: none of them is remembered state.
const host_fields = [_][]const u8{ "mfactor", "bound_step", "discontinuity_order", "plusargs", "cwd", "analysis_name", "vera_status__", "vera_status_args__" };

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
        pub const word_count = @divCeil(@sizeOf(V.Model), 8);
        pub const generator_list = mappedGenerators(V);
        /// The unknowns VerA's `seed` sets (SPICE `MODEINITJCT`), none for a device without it.
        pub const seed_writes: u64 = if (@hasDecl(V, "seed_writes")) @as(u64, V.seed_writes) & every else 0;
        /// The unknowns that are a branch's current: VerA writes the kinds only of a model that has one.
        pub const flows: u64 = set: {
            var set: u64 = 0;
            if (@hasDecl(V, "u_kinds")) for (V.u_kinds, 0..) |kind, unknown| if (kind == .current) {
                set |= @as(u64, 1) << unknown;
            };
            break :set set;
        };
        /// The outputs of `linearize` in staging order.
        pub const outputs = outputList(row_count, rows, &final_pattern, &final_sites);

        /// The position in `generator_list` of the first row with the source of VerA's row `index`.
        pub fn firstOf(comptime index: usize) u8 {
            for (generator_list, 0..) |other, position| if (oneSource(other, index)) return position;
            unreachable; // the row itself is in the list
        }

        /// Whether another row has the source of VerA's row `index`.
        pub fn shared(comptime index: usize) bool {
            for (generator_list) |other| if (other != index and oneSource(other, index)) return true;
            return false;
        }

        /// A row without a source's number is a source of its own.
        fn oneSource(comptime a: usize, comptime b: usize) bool {
            return a == b or V.noise_gens[a].source != null and V.noise_gens[a].source == V.noise_gens[b].source;
        }
    };
}

/// The layout record of device `V`, exported as model `name`.
pub fn layout(comptime V: type, comptime name: [:0]const u8) abi.Layout {
    const T = Tables(V);
    const generators = comptime list: {
        var list: [T.generator_list.len]abi.Generator = undefined;
        for (&list, T.generator_list) |*generator, index| {
            const given = V.noise_gens[index];
            // VerA writes a source to ground, or in series with a branch, as one whose two rows are the same.
            generator.* = .{ .name = std.fmt.comptimePrint("{s}", .{given.name}), .row = @intCast(given.row), .return_row = if (given.col == given.row) abi.no_row else @intCast(given.col), .kind = if (given.kind == .flicker) .flicker else .white, .first = T.firstOf(index) };
        }
        break :list list;
    };
    const omitted = comptime list: {
        var list: []const abi.Omitted = &.{};
        for (if (@hasDecl(V, "noise_gens")) V.noise_gens else .{}, 0..) |given, index| {
            if (std.mem.indexOfScalar(usize, T.generator_list, index) == null) list = list ++ [1]abi.Omitted{.{ .name = std.fmt.comptimePrint("{s}", .{given.name}) }};
        }
        break :list list;
    };
    const stamps = comptime list: {
        var list: []const abi.QStamp = &.{};
        for (if (@hasDecl(V, "q_stamps")) V.q_stamps else .{}) |given| list = list ++ [1]abi.QStamp{.{ .site = given.site, .row = @backingInt(given.row), .minus = !(given.sign > 0) }};
        break :list list;
    };
    // The unknown that most charges return to; none where two are named as often.
    const return_row = comptime row: {
        var returns: [T.unknown_count]u32 = @splat(0);
        for (stamps) |stamp| returns[stamp.row] += @intFromBool(stamp.minus);
        const most = std.mem.findMax(u32, &returns);
        break :row if (returns[most] > 0 and std.mem.countScalar(u32, &returns, returns[most]) == 1) most else abi.no_row;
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
        .flows = T.flows,
        .seeds = T.seed_writes,
        .word_count = T.word_count,
        .state_count = T.state_fields.len,
        .constant = isConstant(V),
        .return_row = return_row,
        .linearize_count = T.outputs.len,
        .q_stamp_count = stamps.len,
        .outputs = &T.outputs,
        .q_stamps = stamps.ptr,
        .generators = &generators,
        .omitted_count = omitted.len,
        .omitted = omitted.ptr,
        .field_defaults = &field_defaults,
        .field_names = &field_names,
        .state_defaults = &state_defaults,
    };
}

/// The operating-point variables of device `V` whose declaration says in
/// what unit they are; one without is the model's own business. By its unit
/// a current, a conductance, a charge, a capacitance or a power adds up over
/// devices side by side.
pub fn insideOf(comptime V: type) []const Inside {
    @setEvalBranchQuota(1_000_000);
    var list: []const Inside = &.{};
    for (if (@hasDecl(V, "op_vars")) V.op_vars else [0][]const u8{}, 0..) |name, variable| {
        const units = for (V.decl_meta) |row| {
            if (row.kind == .variable and std.mem.eql(u8, row.name, name)) break row.units orelse continue;
        } else continue;
        const adds_up = for ([_][]const u8{ "A", "S", "A/V", "C", "coul", "F", "W" }) |unit| {
            if (std.mem.eql(u8, units, unit)) break true;
        } else false;
        list = list ++ [1]Inside{.{ .variable = variable, .adds_up = adds_up }};
    }
    return list;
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
/// write, then each field of `State` as `staged__<name>`. Not a timer's next
/// firing, start and period: they answer `pendingBreakpoint` alone, which the
/// core never asks (its corners are `waveform.breakpoints`), and a source of
/// 68 timers would carry 408 values.
fn remembered(comptime V: type) []const []const u8 {
    @setEvalBranchQuota(1_000_000);
    var list: []const []const u8 = &.{};
    if (!@hasDecl(V, "updateState")) return list;
    // VerA gives a model with a `$error` an accept pass that keeps nothing but the host's own fields.
    for (@typeInfo(V.Instance).@"struct".field_names) |field| if (ofModel(field)) {
        list = list ++ .{field};
    };
    for (@typeInfo(V.State).@"struct".field_names) |field| if (ofModel(field)) {
        list = list ++ .{"staged__" ++ field};
    };
    return list;
}

/// Whether `field` of VerA's `Instance` or `State` is a value the model carries: none of the host's, none of a timer's.
fn ofModel(comptime field: []const u8) bool {
    for (host_fields) |host| if (std.mem.eql(u8, host, field)) return false;
    return !ofTimer(field);
}

/// VerA's `constant`, over the Jacobians `V` has: a device without a charge
/// site says nothing of `c`, and one whose currents depend on no unknown,
/// a source, may say nothing at all. A model that may stop the run is evaluated where it stands.
fn isConstant(comptime V: type) bool {
    const said = if (@hasDecl(V, "constant")) V.constant else .{ .g = std.mem.allEqual(u64, &V.jac_pattern, 0), .c = false };
    return said.g and (said.c or chargeSites(V).len == 0) and !@hasDecl(V, "limit") and remembered(V).len == 0 and !@hasField(V.Instance, "vera_status__");
}

/// Whether VerA made `field` for an `@(timer())`, by the name it gives them.
fn ofTimer(comptime field: []const u8) bool {
    return std.mem.find(u8, field, "__analog_op__timer__") != null;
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
/// white ones, thermal or shot, and flicker ones; not a table.
fn mappedGenerators(comptime V: type) []const usize {
    var list: []const usize = &.{};
    for (if (@hasDecl(V, "noise_gens")) V.noise_gens else .{}, 0..) |generator, index| {
        if (generator.kind != .table) list = list ++ .{index};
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
