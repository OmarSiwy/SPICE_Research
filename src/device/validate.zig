//! Compile-time validation of a device: a device namespace in, nothing out,
//! or a compile error that names the device and the declaration at fault.
//! A device calls `validate(@This())` in a `comptime` block, so a
//! non-conforming device does not compile wherever it is imported. The
//! check covers what the kernels cannot say clearly themselves: a missing
//! required declaration, a declaration of the wrong shape, a public
//! declaration the contract does not know, and tables that disagree with
//! each other. That a row's arithmetic matches its declared pattern is
//! checked where the row is returned (`contract.rows`, `contract.sites`).
//! Cites: VerA 0.23.0 `lib/contract/validate.zig` (the idea: required
//! declarations, known public names); docs/DEVICE_INTERFACE.md section 2.
//!
//! Contents:
//! - `pub fn validate(comptime D: type) void`

const std = @import("std");
const contract = @import("contract.zig");
const Mask = contract.Mask;

/// One required declaration and the signature a message shows for it.
const Required = struct { name: []const u8, signature: []const u8 };

const required = [_]Required{
    .{ .name = "name", .signature = "pub const name: []const u8" },
    .{ .name = "Unknown", .signature = "pub const Unknown = enum(u8) { ... }" },
    .{ .name = "terminal_count", .signature = "pub const terminal_count: comptime_int" },
    .{ .name = "Model", .signature = "pub const Model = extern struct { ... }" },
    .{ .name = "Instance", .signature = "pub const Instance = extern struct { ... }" },
    .{ .name = "jac_rows", .signature = "pub const jac_rows: contract.Mask" },
    .{ .name = "jac_pattern", .signature = "pub const jac_pattern: [unknown_count]contract.Mask" },
    .{
        .name = "eval",
        .signature = "pub inline fn eval(comptime S: type, x: [unknown_count]S.V, model: Model, " ++
            "instance: contract.Lanes(Instance, S.V)) contract.Rows(@This(), S)",
    },
};

/// The optional declarations that are functions; every other one is data.
const functions = [_]contract.Declaration{
    .q, .evalQ, .residual, .noise, .accept, .breakpoint, .crossing, .min_response_delay, .limit, .region, .q_unlatched,
};

/// Groups of optional declarations that only make sense together.
const together = [_][]const contract.Declaration{
    &.{ .q, .q_pattern, .q_stamps },
    &.{ .noise, .noise_generators },
    &.{ .limit, .limit_reads, .limit_writes },
    &.{ .State, .accept },
};

/// What a card's fields may be.
const FieldRule = enum { f64_only, any_number };

/// Checks device `D` against the contract. A compile error, naming the
/// device and the declaration, when a required declaration is missing or
/// of the wrong shape, when a public declaration is not one the contract
/// knows, when declarations that belong together are not all present, or
/// when a table names an unknown or a site that does not exist.
pub fn validate(comptime D: type) void {
    comptime {
        // Each public declaration is compared with every name the contract knows.
        @setEvalBranchQuota(20_000);
        const device = if (@hasDecl(D, "name")) "device '" ++ @as([]const u8, D.name) ++ "'" else "device " ++ @typeName(D);
        for (required) |declaration| {
            if (!@hasDecl(D, declaration.name))
                @compileError(device ++ ": missing declaration `" ++ declaration.signature ++ "`");
        }
        for (@typeInfo(D).@"struct".decl_names) |declared| if (!known(declared))
            @compileError(device ++ ": unknown public declaration `" ++ declared ++ "`; the contract's names are in docs/DEVICE_INTERFACE.md");

        const count = checkUnknowns(D, device);
        checkCard(device, "Model", D.Model, .any_number);
        checkCard(device, "Instance", D.Instance, .f64_only);
        checkPattern(D, device, count);
        for (together) |group| {
            for (group) |member| if (contract.declares(D, member) != contract.declares(D, group[0]))
                @compileError(device ++ ": `" ++ @tagName(group[0]) ++ "` and `" ++ @tagName(member) ++ "` are declared together or not at all");
        }
        for (functions) |function| {
            if (contract.declares(D, function) and @typeInfo(@TypeOf(@field(D, @tagName(function)))) != .@"fn")
                @compileError(device ++ ": `" ++ @tagName(function) ++ "` must be a function");
        }
        if (@typeInfo(@TypeOf(D.eval)) != .@"fn") @compileError(device ++ ": `eval` must be a function");
        if (contract.declares(D, .q)) checkCharges(D, device, count);
        if (contract.declares(D, .noise_generators)) for (D.noise_generators) |generator| {
            if (@TypeOf(generator) != contract.NoiseGenerator(D.Unknown))
                @compileError(device ++ ": `noise_generators` must hold contract.NoiseGenerator(Unknown) entries");
        };
        if (contract.declares(D, .constant) and @TypeOf(D.constant) != contract.Constant)
            @compileError(device ++ ": `constant` must be a contract.Constant");
        if (contract.declares(D, .batch_lead) and @TypeOf(D.batch_lead) != bool)
            @compileError(device ++ ": `batch_lead` must be a bool");
        for ([_]contract.Declaration{ .ddx_reads, .limit_reads, .limit_writes }) |set| {
            if (contract.declares(D, set)) checkMask(D, device, @tagName(set), @field(D, @tagName(set)), count);
        }
        if (contract.declares(D, .class_inputs)) for (D.class_inputs) |field| {
            if (@TypeOf(field) != std.meta.FieldEnum(D.Instance))
                @compileError(device ++ ": `class_inputs` must hold std.meta.FieldEnum(Instance) tags");
        };
    }
}

// ---- private ----

fn known(comptime declared: []const u8) bool {
    for (required) |declaration| if (std.mem.eql(u8, declared, declaration.name)) return true;
    for (@typeInfo(contract.Declaration).@"enum".field_names) |optional| if (std.mem.eql(u8, declared, optional)) return true;
    return false;
}

/// Checks `D.Unknown` and `D.terminal_count`; returns the unknown count.
fn checkUnknowns(comptime D: type, comptime device: []const u8) comptime_int {
    const info = switch (@typeInfo(D.Unknown)) {
        .@"enum" => |info| info,
        else => @compileError(device ++ ": `Unknown` must be an enum(u8)"),
    };
    if (info.tag_type != u8 or info.mode != .exhaustive)
        @compileError(device ++ ": `Unknown` must be an exhaustive enum(u8)");
    const count = info.field_names.len;
    if (count == 0 or count > contract.unknowns_max) @compileError(std.fmt.comptimePrint(
        "{s}: `Unknown` has {d} tags; a device declares 1 to {d} unknowns",
        .{ device, count, contract.unknowns_max },
    ));
    for (info.field_values, 0..) |value, position| if (value != position)
        @compileError(device ++ ": the tags of `Unknown` must count 0, 1, 2, ... in order");
    if (D.terminal_count > count) @compileError(std.fmt.comptimePrint(
        "{s}: `terminal_count` is {d}, but `Unknown` has {d} tags (terminals come first)",
        .{ device, D.terminal_count, count },
    ));
    return count;
}

/// Checks that `Card` is an extern struct of numbers that all have a
/// default, so `.{}` is a valid card and every field crosses to a kernel by value.
fn checkCard(comptime device: []const u8, comptime what: []const u8, comptime Card: type, comptime rule: FieldRule) void {
    const info = switch (@typeInfo(Card)) {
        .@"struct" => |info| info,
        else => @compileError(device ++ ": `" ++ what ++ "` must be an extern struct"),
    };
    if (info.layout != .@"extern") @compileError(device ++ ": `" ++ what ++ "` must be an extern struct");
    for (info.field_names, info.field_types, info.field_attrs) |field, Field, attrs| {
        const numeric = switch (rule) {
            .f64_only => Field == f64,
            .any_number => @typeInfo(Field) == .float or @typeInfo(Field) == .int,
        };
        if (!numeric) @compileError(device ++ ": field `" ++ field ++ "` of `" ++ what ++ "` is " ++ @typeName(Field) ++
            (if (rule == .f64_only) "; every field is an f64, one column each" else "; every field is a float or an integer"));
        if (attrs.default_value_ptr == null)
            @compileError(device ++ ": field `" ++ field ++ "` of `" ++ what ++ "` has no default value");
    }
}

/// Checks `jac_rows` and `jac_pattern` against the unknown count and each other.
fn checkPattern(comptime D: type, comptime device: []const u8, comptime count: comptime_int) void {
    checkMask(D, device, "jac_rows", D.jac_rows, count);
    if (D.jac_pattern.len != count) @compileError(std.fmt.comptimePrint(
        "{s}: `jac_pattern` has {d} rows, `Unknown` has {d} tags",
        .{ device, D.jac_pattern.len, count },
    ));
    for (D.jac_pattern, 0..) |columns, row| {
        checkMask(D, device, "jac_pattern", columns, count);
        if (columns != 0 and D.jac_rows & (@as(Mask, 1) << row) == 0) @compileError(device ++ ": `jac_pattern` gives row '" ++
            @typeInfo(D.Unknown).@"enum".field_names[row] ++ "' columns, but `jac_rows` does not hold that row");
    }
}

/// Checks `q_pattern` and `q_stamps`: every stamp names a site, every site is stamped.
fn checkCharges(comptime D: type, comptime device: []const u8, comptime count: comptime_int) void {
    const site_count = D.q_pattern.len;
    for (D.q_pattern) |columns| checkMask(D, device, "q_pattern", columns, count);
    var stamped: Mask = 0;
    for (D.q_stamps) |stamp| {
        if (@TypeOf(stamp) != contract.QStamp(D.Unknown))
            @compileError(device ++ ": `q_stamps` must hold contract.QStamp(Unknown) entries");
        if (stamp.site >= site_count) @compileError(std.fmt.comptimePrint(
            "{s}: `q_stamps` names site {d}, `q_pattern` declares {d} sites",
            .{ device, stamp.site, site_count },
        ));
        stamped |= @as(Mask, 1) << stamp.site;
    }
    if (@popCount(stamped) != site_count)
        @compileError(device ++ ": every charge site of `q_pattern` needs at least one entry in `q_stamps`");
    if (contract.declares(D, .site_classes) and D.site_classes.len != site_count)
        @compileError(device ++ ": `site_classes` needs one contract.SiteClass per site of `q_pattern`");
}

/// Checks that `set` names only unknowns the device declares.
fn checkMask(comptime D: type, comptime device: []const u8, comptime what: []const u8, comptime set: Mask, comptime count: comptime_int) void {
    if (set & ~contract.allUnknowns(D) != 0) @compileError(std.fmt.comptimePrint(
        "{s}: `{s}` sets a bit past the device's {d} unknowns",
        .{ device, what, count },
    ));
}
