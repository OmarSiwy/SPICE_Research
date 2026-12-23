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
    .q, .evalQ, .residual, .noise, .noise_exponents, .accept, .breakpoint, .crossing, .min_response_delay, .limit, .region, .q_unlatched, .seed, .dcPattern,
};

/// Groups of optional declarations that only make sense together.
const together = [_][]const contract.Declaration{
    &.{ .q, .q_pattern, .q_stamps },
    &.{ .noise, .noise_generators },
    &.{ .limit, .limit_reads, .limit_writes },
    &.{ .State, .accept },
    &.{ .seeds, .seed },
};

/// Optional declarations that refine another one, which must be present:
/// `.{ refinement, base }`.
const refines = [_][2]contract.Declaration{
    .{ .site_classes, .q },
    .{ .q_unlatched, .q },
    .{ .noise_exponents, .noise },
    .{ .region, .batch_lead },
    .{ .seeds, .limit },
};

/// Checks device `D` against the contract. A compile error, naming the
/// device and the declaration, when a required declaration is missing or
/// of the wrong shape, when a public declaration is not one the contract
/// knows, when declarations that belong together are not all present, when
/// a refinement comes without what it refines, or when a table names an
/// unknown or a site that does not exist. An optional function is checked
/// for presence and kind; its signature is the one docs/DEVICE_INTERFACE.md
/// gives, which its first caller checks.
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
        checkCard(device, "Model", D.Model);
        checkCard(device, "Instance", D.Instance);
        checkPattern(D, device, count);
        for (together) |group| {
            for (group) |member| if (contract.declares(D, member) != contract.declares(D, group[0]))
                @compileError(device ++ ": `" ++ @tagName(group[0]) ++ "` and `" ++ @tagName(member) ++ "` are declared together or not at all");
        }
        for (refines) |pair| if (contract.declares(D, pair[0]) and !contract.declares(D, pair[1]))
            @compileError(device ++ ": `" ++ @tagName(pair[0]) ++ "` refines `" ++ @tagName(pair[1]) ++ "`, which the device does not declare");
        if (contract.declares(D, .State)) checkCard(device, "State", D.State);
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
        for ([_]contract.Declaration{ .ddx_reads, .limit_reads, .limit_writes, .seeds }) |set| {
            if (contract.declares(D, set)) checkMask(D, device, @tagName(set), @field(D, @tagName(set)), count);
        }
        if (contract.declares(D, .seeds) and D.seeds & ~D.limit_writes != 0)
            @compileError(device ++ ": `seeds` names an unknown `limit_writes` does not: a cold start sets only what limiting may move");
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

/// Checks that `Card` is an extern struct of `f64` fields that all have a
/// default, so `.{}` is a valid card, every field is one column or one
/// kernel parameter, and a circuit stores a card as plain numbers.
fn checkCard(comptime device: []const u8, comptime what: []const u8, comptime Card: type) void {
    const info = switch (@typeInfo(Card)) {
        .@"struct" => |info| info,
        else => @compileError(device ++ ": `" ++ what ++ "` must be an extern struct"),
    };
    if (info.layout != .@"extern") @compileError(device ++ ": `" ++ what ++ "` must be an extern struct");
    for (info.field_names, info.field_types, info.field_attrs) |field, Field, attrs| {
        if (Field != f64) @compileError(device ++ ": field `" ++ field ++ "` of `" ++ what ++ "` is " ++
            @typeName(Field) ++ "; every field is an f64");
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

// ---- tests ----

test "a device that makes every optional declaration validates, and the list cannot drift" {
    // Oracle: the declaration list itself. Every tag of `contract.Declaration` must be
    // declared by `Everything`, so a tag added without its documented shape fails here.
    comptime validate(Everything);
    inline for (@typeInfo(contract.Declaration).@"enum".field_names) |declared| {
        try std.testing.expect(@hasDecl(Everything, declared));
    }
}

/// A two-terminal device with one internal unknown that makes every
/// declaration the contract knows, each in the shape docs/DEVICE_INTERFACE.md
/// gives it. Never evaluated: only `validate` reads it.
const Everything = struct {
    pub const name = "everything";
    pub const Unknown = enum(u8) { p, n, i };
    pub const terminal_count = 2;
    pub const Model = extern struct { gain: f64 = 1 };
    pub const Instance = extern struct { size: f64 = 1, bias: f64 = 0 };
    pub const jac_rows = all;
    pub const jac_pattern = [_]Mask{ all, all, all };
    pub const q_pattern = [_]Mask{all};
    pub const q_stamps = [_]contract.QStamp(Unknown){
        .{ .site = 0, .row = .p, .sign = .plus },
        .{ .site = 0, .row = .n, .sign = .minus },
    };
    pub const site_classes = [_]contract.SiteClass{.gate};
    pub const constant: contract.Constant = .{};
    pub const class_inputs = [_]std.meta.FieldEnum(Instance){.size};
    pub const noise_generators = [_]contract.NoiseGenerator(Unknown){.{ .name = "shot", .row = .p, .return_row = .n }};
    pub const ddx_reads = contract.mask(Unknown, .{.p});
    pub const limit_reads = contract.mask(Unknown, .{ .p, .n });
    pub const limit_writes = contract.mask(Unknown, .{.i});
    pub const batch_lead = true;
    pub const State = extern struct { latched: f64 = 0 };

    const all = contract.mask(Unknown, .{ .p, .n, .i });
    const Lanes = contract.Lanes;

    pub fn eval(comptime S: type, x: [3]S.V, model: Model, instance: Lanes(Instance, S.V), state: Lanes(State, S.V)) contract.Rows(@This(), S) {
        _ = .{ x, model, instance, state };
        unreachable;
    }
    pub fn q(comptime S: type, x: [3]S.V, model: Model, instance: Lanes(Instance, S.V), state: Lanes(State, S.V)) contract.Sites(@This(), S) {
        _ = .{ x, model, instance, state };
        unreachable;
    }
    pub fn q_unlatched(comptime S: type, x: [3]S.V, model: Model, instance: Lanes(Instance, S.V), state: Lanes(State, S.V)) contract.Sites(@This(), S) {
        _ = .{ x, model, instance, state };
        unreachable;
    }
    pub fn evalQ(comptime S: type, x: [3]S.V, model: Model, instance: Lanes(Instance, S.V), state: Lanes(State, S.V)) contract.EvalQ(@This(), S) {
        _ = .{ x, model, instance, state };
        unreachable;
    }
    pub fn residual(comptime F: type, x: [3]F.V, model: Model, instance: Lanes(Instance, F.V), state: Lanes(State, F.V)) contract.Residual(@This(), F) {
        _ = .{ x, model, instance, state };
        unreachable;
    }
    pub fn noise_exponents(comptime F: type, model: Model, instance: Lanes(Instance, F.V)) [1]F.V {
        _ = model;
        _ = instance;
        return .{F.splat(1)};
    }
    pub fn noise(comptime S: type, x: [3]S.V, model: Model, instance: Lanes(Instance, S.V), state: Lanes(State, S.V)) [1]S.V {
        _ = .{ x, model, instance, state };
        unreachable;
    }
    pub fn accept(comptime S: type, x: [3]S.V, model: Model, instance: Lanes(Instance, S.V), state: Lanes(State, S.V)) Lanes(State, S.V) {
        _ = .{ x, model, instance, state };
        unreachable;
    }
    pub fn breakpoint(comptime F: type, t: F.V, model: Model, instance: Lanes(Instance, F.V), state: Lanes(State, F.V)) F.V {
        _ = .{ t, model, instance, state };
        unreachable;
    }
    pub fn crossing(comptime S: type, x: [3]S.V, model: Model, instance: Lanes(Instance, S.V), state: Lanes(State, S.V)) [1]S.V {
        _ = .{ x, model, instance, state };
        unreachable;
    }
    pub fn min_response_delay(model: Model) f64 {
        _ = model;
        unreachable;
    }
    pub fn limit(comptime F: type, x: [3]F.V, previous: [3]F.V, model: Model, instance: Lanes(Instance, F.V)) struct { x: [3]F.V, limited: F.Mask } {
        _ = .{ x, previous, model, instance };
        unreachable;
    }
    pub fn region(comptime S: type, x: [3]S.V, model: Model, instance: Lanes(Instance, S.V), state: Lanes(State, S.V)) S.V {
        _ = .{ x, model, instance, state };
        unreachable;
    }
    pub const seeds = contract.mask(Unknown, .{.i});
    pub fn seed(comptime F: type, model: Model, instance: Lanes(Instance, F.V)) [3]F.V {
        _ = .{ model, instance };
        unreachable;
    }
    pub fn dcPattern(model: Model) [3]Mask {
        _ = model;
        unreachable;
    }
};
