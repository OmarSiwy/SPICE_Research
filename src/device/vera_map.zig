//! The temporary mapping of VerA-generated devices onto this core's device
//! contract: a VerA 0.23.0 device namespace in, a device under
//! `contract.zig` out (`Mapped`), and the card of one (`card`). TEMPORARY:
//! it exists until VerA's generated devices conform to this core's
//! interface (docs/DEVICE_INTERFACE.md section 7), and each part below
//! names the requests that remove it. It is the one file of the core that
//! names VerA's contract or a VerA type; the contract does not change.
//!
//! The file has two roles. Imported by `device`, it declares the mapped
//! device: VerA's tables translated at compile time and entry points that
//! call the model's library. Built by `build/models.zig` as the root of one
//! library per model (ReleaseFast, `vera`, `generated` and `object`
//! imports), it instantiates the generated device in VerA's reference
//! family and exports those calls over plain `f64` arrays, so the bodies
//! of a 24,000-line model compile once per build and not once per root.
//!
//! What it maps, and what removes each part:
//! - Cards: parameters by name into VerA's `Model`, then `derive`,
//!   `checkShape`, `checkCard`, `checkRange` and `setup` in the library; the
//!   prepared `Model` travels as `f64` words only the library reads (V3, V16).
//! - Instances: `mfactor` is the instance field, and every row, charge and
//!   noise density is scaled by it, which VerA leaves to its host (LRM
//!   6.3.6); VerA keeps instance geometry on the card, so a geometry is a
//!   card of its own (V2).
//! - Unknowns: VerA's `U` unchanged. Its `collapse` of the card (a zero
//!   series resistance, a 0 V branch) becomes the batch's merges, which the
//!   circuit applies, so the bodies run in families with `collapse_applied`
//!   (`merges`; request V17).
//! - `SimState`: VerA's DC operating point, `SimState{}`, on every call (V1).
//! - Families: one point per call in VerA's reference family, so a lane
//!   width runs its lanes one by one and `ddx` costs no width (V6).
//! - The Jacobian: VerA's lanes, plus its `jac_const` partials (V4).
//! - Limiting: VerA's `limit` per point; the core reads only the point (V1).
//! - State: every field of VerA's `Instance` that the host does not write
//!   and every field of its `State` are committed columns; `accept` is
//!   `updateState` then `stateCtl(.commit)` (V10).
//! - Noise: thermal and shot generators, `coeff^2 * white`; flicker and
//!   table generators are not mapped and a correlated one reads NaN (V18).
//! Cites: VerA 0.23.0 `lib/contract.zig`, `docs/host/device.md` and
//! `state.md` (the call order); docs/DECISIONS.md M1 to M9.
//!
//! Contents:
//! - `pub const Parameter = struct`: one named card value.
//! - `pub const CardError = error`: why a card is refused.
//! - `pub fn Mapped(comptime device_name: []const u8, comptime V: type) type`: device `V` under this core's contract.
//!     - `pub const name`, `Unknown`, `terminal_count`, `Model`, `Instance`, `State`, `jac_rows`, `jac_pattern`
//!     - `pub const q_pattern`, `q_stamps`, `noise_generators`, and with VerA's `limit`: `limit_reads`, `limit_writes`
//!     - `pub const eval`, `q`, `evalQ`, `noise`, `accept`, and with VerA's `limit`: `limit`
//! - `pub fn card(comptime D: type, parameters: []const Parameter, geometry: []const Parameter) CardError!D.Model`: a prepared card of mapped device `D`.
//! - `pub fn merges(comptime D: type, model: *const D.Model, buffer: *[contract.unknownCount(D)]u8) []const u8`: the card's collapse.

const std = @import("std");
const assert = std.debug.assert;
const contract = @import("contract.zig");

/// One card value: a parameter's name as the model's source spells it, in
/// any case as SPICE reads it, and its value. An integer parameter takes an
/// integral value.
pub const Parameter = struct { name: []const u8, value: f64 };

/// Why `card` refuses a card.
pub const CardError = error{
    /// A name the model declares no parameter for.
    UnknownParameter,
    /// A value with a fraction, or out of its field's range, for an integer parameter.
    NotAnInteger,
    /// A parameter that sizes the model or picks one of its arms, which the
    /// library was generated for another value of (`checkShape`).
    ShapeParameter,
    /// A parameter outside its declared range (`checkRange`, LRM 3.4.2), or
    /// a system parameter outside LRM Table 9-29 (`checkCard`).
    OutOfRange,
};

/// What a library call that checks a card answers.
const Status = enum(u8) { ok, unknown_parameter, not_an_integer, shape, out_of_range };

/// `Instance` fields the host writes (VerA `contract/host_fields.zig`) and
/// the two it reads after a step: none of them is remembered state.
const host_fields = [_][]const u8{ "mfactor", "bound_step", "discontinuity_order", "plusargs", "cwd", "analysis_name" };

/// Device `V`, a namespace `vera --emit-zig` generated and `production`
/// names `name`, under this core's contract: it passes `contract.validate`
/// like a hand-written model. Every entry point runs in the model's library,
/// one point per call, so the result at any lane width is its width-1
/// result lane by lane. `Model` is a prepared card from `card`; its default
/// is no card. `State` holds VerA's remembered fields (empty when VerA
/// keeps none). A compile error names what VerA declares that cannot be mapped.
pub fn Mapped(comptime device_name: []const u8, comptime V: type) type {
    comptime assert(contract.unknowns_max == 64);
    const T = Tables(V);
    const Base = struct {
        const Model = Words(T.word_count);
        const Instance = Fields(V, T.instance_fields);
        const State = Fields(V, T.state_fields);
        const entries = Entries(device_name, T.unknown_count, T.field_count);
    };
    if (!@hasDecl(V, "limit")) return struct {
        pub const name = device_name;
        pub const Unknown = V.U;
        pub const terminal_count = T.terminal_count;
        pub const Model = Base.Model;
        pub const Instance = Base.Instance;
        pub const State = Base.State;
        pub const jac_rows = T.rows;
        pub const jac_pattern = T.pattern;
        pub const q_pattern = T.site_pattern;
        pub const q_stamps = stamps(V);
        pub const noise_generators = generators(V, T);
        pub const eval = Body(@This(), T, Base.entries).eval;
        pub const q = Body(@This(), T, Base.entries).q;
        pub const evalQ = Body(@This(), T, Base.entries).evalQ;
        pub const noise = Body(@This(), T, Base.entries).noise;
        pub const accept = Body(@This(), T, Base.entries).accept;
        comptime {
            contract.validate(@This());
        }
    };
    return struct {
        pub const name = device_name;
        pub const Unknown = V.U;
        pub const terminal_count = T.terminal_count;
        pub const Model = Base.Model;
        pub const Instance = Base.Instance;
        pub const State = Base.State;
        pub const jac_rows = T.rows;
        pub const jac_pattern = T.pattern;
        pub const q_pattern = T.site_pattern;
        pub const q_stamps = stamps(V);
        pub const noise_generators = generators(V, T);
        pub const limit_reads = V.limit_reads & T.all;
        pub const limit_writes = V.limit_writes & T.all;
        pub const eval = Body(@This(), T, Base.entries).eval;
        pub const q = Body(@This(), T, Base.entries).q;
        pub const evalQ = Body(@This(), T, Base.entries).evalQ;
        pub const noise = Body(@This(), T, Base.entries).noise;
        pub const accept = Body(@This(), T, Base.entries).accept;
        pub const limit = Body(@This(), T, Base.entries).limit;
        comptime {
            contract.validate(@This());
        }
    };
}

/// The card of mapped device `D` from `parameters`, then `geometry`,
/// applied in order (a later value of a name wins) over VerA's defaults, then prepared by the
/// model's own `derive`, checks and `setup`. Cost: one pass of the model's
/// set-up code, in its library.
pub fn card(comptime D: type, parameters: []const Parameter, geometry: []const Parameter) CardError!D.Model {
    const entries = Entries(D.name, 0, 0);
    var model: D.Model = undefined;
    const words: [*]f64 = @ptrCast(&model);
    assert(entries.modelSize() <= @sizeOf(D.Model));
    entries.initialize(words);
    const lists = [_][]const Parameter{ parameters, geometry };
    for (lists) |list| for (list) |parameter| try refused(entries.set(words, parameter.name.ptr, parameter.name.len, parameter.value));
    try refused(entries.finish(words));
    return model;
}

/// The merges of a batch of `model`, VerA's `collapse` of the card: per
/// unknown of `D`, the unknown it merges into, itself when none; written
/// into `buffer`, which the result borrows. Cost: one evaluation of the model.
pub fn merges(comptime D: type, model: *const D.Model, buffer: *[contract.unknownCount(D)]u8) []const u8 {
    Entries(D.name, contract.unknownCount(D), 0).collapse(@ptrCast(model), buffer);
    for (buffer, 0..) |root, unknown| assert(root <= unknown and buffer[root] == root);
    return buffer;
}

// ---- private ----

// The library's half: every export of the model this file roots.
comptime {
    if (@import("root") == @This()) {
        const Library = Exports(@import("generated"), @import("object").name);
        for (.{ "initialize", "set", "finish", "linearize", "residual", "accept", "noise", "collapse", "modelSize" }) |entry| {
            @export(&@field(Library, entry), .{ .name = Library.prefix ++ entry });
        }
        if (@hasDecl(@import("generated"), "limit")) @export(&Library.limit, .{ .name = Library.prefix ++ "limit" });
    }
}

/// The translated tables of `V`, shared by both roles.
fn Tables(comptime V: type) type {
    @setEvalBranchQuota(100_000);
    const names = @typeInfo(V.U).@"enum".field_names;
    const n = names.len;
    if (n > 64 or chargeSites(V).len > 64) @compileError(@typeName(V) ++ ": more unknowns or charge sites than a core device holds");
    if (@hasDecl(V, "q") and !@hasDecl(V, "q_stamps")) @compileError(@typeName(V) ++ ": a device whose charge sites are its rows is not mapped");
    const every: u64 = if (n == 64) ~@as(u64, 0) else (@as(u64, 1) << n) - 1;
    var row_columns: [n]u64 = undefined;
    for (&row_columns, 0..) |*columns, row| columns.* = (V.jac_pattern[row] | constColumns(V, row)) & every;
    var sites: [chargeSites(V).len]u64 = undefined;
    for (&sites, chargeSites(V)) |*columns, given| columns.* = given & every;
    for (constants(V)) |entry| if (entry.c != 0) @compileError(@typeName(V) ++ ": a constant charge partial is not mapped");
    const final_pattern = row_columns;
    var lanes = 0;
    for (final_pattern, 0..) |columns, row| lanes += if (V.jac_rows & (@as(u64, 1) << row) != 0) @popCount(columns) else 0;
    for (sites) |columns| lanes += @popCount(columns);
    const lane_count = lanes;
    const final_sites = sites;
    return struct {
        const unknown_count = n;
        const terminal_count = V.num_ports;
        const all = every;
        const rows = V.jac_rows & every;
        const pattern = final_pattern;
        const site_pattern = final_sites;
        const site_count = chargeSites(V).len;
        const instance_fields: []const []const u8 = if (@hasField(V.Instance, "mfactor")) &.{"mfactor"} else &.{};
        const state_fields = remembered(V);
        const word_count = @divCeil(@sizeOf(V.Model), 8);
        const field_count = instance_fields.len + state_fields.len;
        const row_count = @popCount(rows);
        const residual_count = row_count + site_count;
        const linearize_count = residual_count + lane_count;
        const generator_list = mappedGenerators(V);
    };
}

/// VerA's `jac_const`: the constant partials of the columns its body does not differentiate by.
fn constants(comptime V: type) []const std.meta.Elem(@TypeOf(V.jac_const)) {
    return if (@hasDecl(V, "jac_const")) &V.jac_const else &.{};
}

/// The columns `jac_const` gives row `row` a constant partial in.
fn constColumns(comptime V: type, comptime row: usize) u64 {
    var columns: u64 = 0;
    for (constants(V)) |entry| {
        if (@backingInt(entry.row) == row and entry.g != 0) columns |= @as(u64, 1) << @backingInt(entry.col);
    }
    return columns;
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

/// VerA's default of field `field` of the mapped instance or state, as an `f64`.
fn defaultOf(comptime V: type, comptime field: []const u8) f64 {
    if (comptime std.mem.startsWith(u8, field, "staged__")) return toWord(@field(V.State{}, field["staged__".len..]));
    return toWord(@field(V.Instance{}, field));
}

/// An extern struct of one `f64` per name of `field_names`, each defaulting
/// to VerA's default for that field.
fn Fields(comptime V: type, comptime field_names: []const []const u8) type {
    @setEvalBranchQuota(100_000);
    const types: [field_names.len]type = @splat(f64);
    var attrs: [field_names.len]std.lang.Type.Struct.FieldAttributes = undefined;
    for (field_names, &attrs) |field, *attr| {
        const default = defaultOf(V, field);
        attr.* = .{ .default_value_ptr = &default };
    }
    return @Struct(.@"extern", null, field_names, &types, &attrs);
}

/// The card's words: `count` `f64`s the core stores and passes by value
/// and only the library reads. Each defaults to zero, which is no card.
fn Words(comptime count: usize) type {
    @setEvalBranchQuota(count * 1000);
    var field_names: [count][]const u8 = undefined;
    for (&field_names, 0..) |*field, k| field.* = std.fmt.comptimePrint("word_{d}", .{k});
    const types: [count]type = @splat(f64);
    const zero: f64 = 0;
    const attrs: [count]std.lang.Type.Struct.FieldAttributes = @splat(.{ .default_value_ptr = &zero });
    return @Struct(.@"extern", null, &field_names, &types, &attrs);
}

/// `value` of a VerA field as one exact `f64`: an integer of at most 53
/// bits or a bool. A compile error for any other field type.
fn toWord(value: anytype) f64 {
    return switch (@typeInfo(@TypeOf(value))) {
        .float => value,
        .int => |int| if (int.bits > 53) @compileError("an integer field wider than 53 bits is not mapped") else @floatFromInt(value),
        .bool => @floatFromInt(@intFromBool(value)),
        else => @compileError("a field of type " ++ @typeName(@TypeOf(value)) ++ " is not mapped"),
    };
}

/// `word` as a VerA field of type `Field`, the inverse of `toWord`.
fn fromWord(comptime Field: type, word: f64) Field {
    return switch (@typeInfo(Field)) {
        .float => @floatCast(word),
        .int => @intFromFloat(word),
        .bool => word != 0,
        else => comptime unreachable,
    };
}

/// VerA's charge sites, one pattern each; none for a device without `q`.
fn chargeSites(comptime V: type) []const u64 {
    return if (@hasDecl(V, "q_stamps")) &V.q_site_pattern else &.{};
}

/// VerA's `q_stamps` in this core's shape.
fn stamps(comptime V: type) []const contract.QStamp(V.U) {
    var list: []const contract.QStamp(V.U) = &.{};
    for (if (@hasDecl(V, "q_stamps")) V.q_stamps else .{}) |given| list = list ++ [1]contract.QStamp(V.U){.{ .site = given.site, .row = given.row, .sign = if (given.sign > 0) .plus else .minus }};
    return list;
}

/// The positions in `V.noise_gens` of the generators this core can hold:
/// white ones, thermal or shot.
fn mappedGenerators(comptime V: type) []const usize {
    var list: []const usize = &.{};
    for (if (@hasDecl(V, "noise_gens")) V.noise_gens else .{}, 0..) |generator, index| {
        if (generator.kind == .thermal or generator.kind == .shot) list = list ++ .{index};
    }
    return list;
}

/// The mapped generators of `V` in this core's shape.
fn generators(comptime V: type, comptime T: type) [T.generator_list.len]contract.NoiseGenerator(V.U) {
    var list: [T.generator_list.len]contract.NoiseGenerator(V.U) = undefined;
    for (&list, T.generator_list) |*generator, index| {
        const given = V.noise_gens[index];
        generator.* = .{ .name = given.name, .row = @fromBackingInt(@intCast(given.row)), .return_row = @fromBackingInt(@intCast(given.col)) };
    }
    return list;
}

/// The library calls of the model `production` names `name`, as declared
/// externals: a point of `unknown_count` values, and `field_count` instance
/// and state values.
fn Entries(comptime name: []const u8, comptime unknown_count: usize, comptime field_count: usize) type {
    const prefix = "vera_" ++ name ++ "_";
    return struct {
        const Point = [unknown_count]f64;
        const Values = [field_count]f64;
        /// A point, the card and the instance's values in; one output per element of `out`.
        const Call = *const fn (x: *const Point, words: [*]const f64, fields: *const Values, out: [*]f64) callconv(.c) void;
        const initialize = @extern(*const fn (words: [*]f64) callconv(.c) void, .{ .name = prefix ++ "initialize" });
        const set = @extern(*const fn (words: [*]f64, parameter: [*]const u8, length: usize, value: f64) callconv(.c) Status, .{ .name = prefix ++ "set" });
        const finish = @extern(*const fn (words: [*]f64) callconv(.c) Status, .{ .name = prefix ++ "finish" });
        const modelSize = @extern(*const fn () callconv(.c) usize, .{ .name = prefix ++ "modelSize" });
        const collapse = @extern(*const fn (words: [*]const f64, out: *[unknown_count]u8) callconv(.c) void, .{ .name = prefix ++ "collapse" });
        const linearize = @extern(Call, .{ .name = prefix ++ "linearize" });
        const residual = @extern(Call, .{ .name = prefix ++ "residual" });
        const accept = @extern(Call, .{ .name = prefix ++ "accept" });
        const noise = @extern(Call, .{ .name = prefix ++ "noise" });
        const limit = @extern(*const fn (x: *const Point, previous: *const Point, words: [*]const f64, fields: *const Values, out: *Point) callconv(.c) bool, .{ .name = prefix ++ "limit" });
    };
}

/// `status` as an error.
fn refused(status: Status) CardError!void {
    const errors = [_]CardError{ error.UnknownParameter, error.NotAnInteger, error.ShapeParameter, error.OutOfRange };
    if (status != .ok) return errors[@backingInt(status) - 1];
}

/// The entry points of mapped device `D`: each lane's point gathered, one
/// library call per lane, and the outputs scattered into the family's values.
fn Body(comptime D: type, comptime T: type, comptime entries: type) type {
    const n = T.unknown_count;
    const Lanes = contract.Lanes;
    return struct {
        fn eval(comptime S: type, x: [n]S.V, model: D.Model, instance: Lanes(D.Instance, S.V), state: Lanes(D.State, S.V)) contract.Rows(D, S) {
            return evalQ(S, x, model, instance, state).f;
        }

        fn q(comptime S: type, x: [n]S.V, model: D.Model, instance: Lanes(D.Instance, S.V), state: Lanes(D.State, S.V)) contract.Sites(D, S) {
            return evalQ(S, x, model, instance, state).q;
        }

        fn evalQ(comptime S: type, x: [n]S.V, model: D.Model, instance: Lanes(D.Instance, S.V), state: Lanes(D.State, S.V)) contract.EvalQ(D, S) {
            @setEvalBranchQuota(1_000_000);
            const full = comptime S.derivatives & T.all != 0;
            var result: contract.EvalQ(D, S) = undefined;
            inline for (0..S.Lane.width) |lane| {
                const point = pointAt(S.Lane, x, lane);
                const values = valuesAt(S.Lane, instance, state, lane);
                var out: [if (full) T.linearize_count else T.residual_count]f64 = undefined;
                if (full) entries.linearize(&point, @ptrCast(&model), &values, &out) else entries.residual(&point, @ptrCast(&model), &values, &out);
                scatter(S, full, &out, &result, lane);
            }
            return result;
        }

        fn noise(comptime S: type, x: [n]S.V, model: D.Model, instance: Lanes(D.Instance, S.V), state: Lanes(D.State, S.V)) [T.generator_list.len]S.V {
            var result: [T.generator_list.len]S.V = undefined;
            inline for (0..S.Lane.width) |lane| {
                var out: [T.generator_list.len]f64 = undefined;
                entries.noise(&pointAt(S.Lane, x, lane), @ptrCast(&model), &valuesAt(S.Lane, instance, state, lane), &out);
                for (&result, out) |*density, value| setLane(S.Lane, density, lane, value);
            }
            return result;
        }

        fn accept(comptime S: type, x: [n]S.V, model: D.Model, instance: Lanes(D.Instance, S.V), state: Lanes(D.State, S.V)) Lanes(D.State, S.V) {
            var result: Lanes(D.State, S.V) = undefined;
            inline for (0..S.Lane.width) |lane| {
                var out: [T.state_fields.len]f64 = undefined;
                entries.accept(&pointAt(S.Lane, x, lane), @ptrCast(&model), &valuesAt(S.Lane, instance, state, lane), &out);
                inline for (T.state_fields, out) |field, value| setLane(S.Lane, &@field(result, field), lane, value);
            }
            return result;
        }

        fn limit(comptime F: type, x: [n]F.V, previous: [n]F.V, model: D.Model, instance: Lanes(D.Instance, F.V)) struct { x: [n]F.V, limited: F.Mask } {
            var result: [n]F.V = undefined;
            var limited: F.Mask = F.none;
            // The contract passes `limit` no state: VerA's starting state stands in.
            var state: Lanes(D.State, F.V) = undefined;
            inline for (T.state_fields) |field| @field(state, field) = F.splat(@field(D.State{}, field));
            inline for (0..F.width) |lane| {
                var out: [n]f64 = undefined;
                const converged = entries.limit(&pointAt(F, x, lane), &pointAt(F, previous, lane), @ptrCast(&model), &valuesAt(F, instance, state, lane), &out);
                for (&result, out) |*value, limited_value| setLane(F, value, lane, limited_value);
                if (!converged) limited = if (F.width == 1) true else limited | (@as(F.Mask, 1) << @intCast(lane));
            }
            return .{ .x = result, .limited = limited };
        }

        // ---- private ----

        fn scatter(comptime S: type, comptime full: bool, out: []const f64, result: *contract.EvalQ(D, S), comptime lane: usize) void {
            @setEvalBranchQuota(1_000_000);
            var g = T.residual_count;
            inline for (0..T.row_count) |position| {
                const row = comptime contract.rowAt(D, position);
                setLane(S.Lane, &result.f[position].v, lane, out[position]);
                if (full) g = scatterLanes(S, &result.f[position], T.pattern[row], out, g, lane);
            }
            inline for (0..T.site_count) |site| {
                setLane(S.Lane, &result.q[site].v, lane, out[T.row_count + site]);
                if (full) g = scatterLanes(S, &result.q[site], T.site_pattern[site], out, g, lane);
            }
            assert(!full or g == T.linearize_count);
        }

        /// Writes `value`'s carried lanes from the outputs at `first`, one
        /// per column of `columns` ascending, and returns the next output.
        fn scatterLanes(comptime S: type, value: anytype, comptime columns: u64, out: []const f64, first: usize, comptime lane: usize) usize {
            const Value = @TypeOf(value.*);
            comptime assert(Value.mask == columns);
            inline for (0..Value.lane_count) |k| {
                const column = comptime bits(Value.lanes)[k];
                const offset = comptime @popCount(columns & ((@as(u64, 1) << column) - 1));
                setLane(S.Lane, &value.d[k], lane, out[first + offset]);
            }
            return first + @popCount(columns);
        }

        fn pointAt(comptime F: type, x: [n]F.V, comptime lane: usize) [n]f64 {
            var point: [n]f64 = undefined;
            for (&point, x) |*value, column| value.* = laneOf(F, column, lane);
            return point;
        }

        fn valuesAt(comptime F: type, instance: Lanes(D.Instance, F.V), state: Lanes(D.State, F.V), comptime lane: usize) entries.Values {
            var values: entries.Values = undefined;
            inline for (T.instance_fields, 0..) |field, k| values[k] = laneOf(F, @field(instance, field), lane);
            inline for (T.state_fields, T.instance_fields.len..) |field, k| values[k] = laneOf(F, @field(state, field), lane);
            return values;
        }
    };
}

fn laneOf(comptime F: type, value: F.V, comptime lane: usize) f64 {
    return if (F.width == 1) value else value[lane];
}

fn setLane(comptime F: type, value: *F.V, comptime lane: usize, scalar: f64) void {
    if (F.width == 1) value.* = scalar else value[lane] = scalar;
}

/// The set bits of `mask`, ascending.
fn bits(comptime mask: u64) []const usize {
    var list: []const usize = &.{};
    var rest = mask;
    while (rest != 0) : (rest &= rest - 1) list = list ++ .{@as(usize, @ctz(rest))};
    return list;
}

/// The library of generated device `V` that `production` names `name`:
/// the calls `Entries` declares, defined over VerA's own contract.
fn Exports(comptime V: type, comptime name: []const u8) type {
    const vera = @import("vera");
    const T = Tables(V);
    const n = T.unknown_count;
    const deriv_reads: u64 = if (@hasDecl(V, "deriv_reads")) V.deriv_reads else T.all;
    const ddx_reads: u64 = if (@hasDecl(V, "ddx_reads")) V.ddx_reads else T.all;
    comptime {
        assert(@alignOf(V.Model) <= @alignOf(f64));
        if (@hasDecl(V, "setupInstance")) @compileError(name ++ ": `setupInstance` is not mapped");
        if (@hasDecl(V, "mutable_eval") and V.mutable_eval) @compileError(name ++ ": `mutable_eval` is not mapped");
    }
    const sim: vera.SimState = .{};
    return struct {
        const prefix = "vera_" ++ name ++ "_";
        /// VerA's reference family with a lane per unknown the body
        /// differentiates by, the card's collapse applied by the circuit.
        const Full = vera.RefFamily(f64, &laneTable(n, deriv_reads), .{ .collapse_applied = true });
        /// The same with only the lanes `ddx` reads: values bit-equal to `Full`'s.
        const Plain = vera.RefFamily(f64, &laneTable(n, ddx_reads), .{ .collapse_applied = true });
        /// No lane: the card's set-up and the hooks that read values only.
        const Bare = vera.RefFamily(f64, &laneTable(n, 0), .{ .collapse_applied = true });
        const parameters = parameterFields(V);

        fn initialize(words: [*]f64) callconv(.c) void {
            @memset(words[0..T.word_count], 0);
            modelOf(words).* = .{};
        }

        fn set(words: [*]f64, parameter: [*]const u8, length: usize, value: f64) callconv(.c) Status {
            const model = modelOf(words);
            inline for (parameters) |pair| if (std.ascii.eqlIgnoreCase(parameter[0..length], pair[0])) {
                const Field = @FieldType(V.Model, pair[1]);
                if (@typeInfo(Field) == .int) {
                    // An `i64` carries a 32-bit value (VerA docs/host/device.md); past 2^53 no f64 is exact.
                    const low: f64 = @floatFromInt(@max(std.math.minInt(Field), -(1 << 53)));
                    const high: f64 = @floatFromInt(@min(std.math.maxInt(Field), 1 << 53));
                    if (!(value == @trunc(value) and value >= low and value <= high)) return .not_an_integer;
                }
                @field(model, pair[1]) = fromWord(Field, value);
                if (@hasDecl(V.Model, "setGiven")) model.setGiven(pair[1]);
                return .ok;
            };
            return .unknown_parameter;
        }

        fn finish(words: [*]f64) callconv(.c) Status {
            const model = modelOf(words);
            if (@hasDecl(V, "derive")) V.derive(Bare, model);
            if (@hasDecl(V, "checkShape") and V.checkShape(model) != null) return .shape;
            if (@hasDecl(V, "checkCard") and V.checkCard(model) != null) return .out_of_range;
            if (@hasDecl(V, "checkRange") and V.checkRange(model) != null) return .out_of_range;
            if (@hasDecl(V, "setup")) V.setup(Bare, model);
            return .ok;
        }

        fn modelSize() callconv(.c) usize {
            return @sizeOf(V.Model);
        }

        fn collapse(words: [*]const f64, out: *[n]u8) callconv(.c) void {
            const roots: [n]?u8 = if (@hasDecl(V, "collapse")) V.collapse(Bare, modelOf(@constCast(words)), &V.Instance{}) else @splat(null);
            for (out, roots, 0..) |*root, merged, unknown| root.* = merged orelse @intCast(unknown);
        }

        const linearize = Evaluation(true).call;
        const residual = Evaluation(false).call;

        /// The rows' and sites' values, and with `full` each one's partials
        /// by every column of its pattern, in the core's staging order.
        fn Evaluation(comptime full: bool) type {
            return struct {
                fn call(x: *const [n]f64, words: [*]const f64, fields: *const [T.field_count]f64, out: [*]f64) callconv(.c) void {
                    @setEvalBranchQuota(1_000_000);
                    const model = modelOf(@constCast(words));
                    var instance = instanceOf(fields);
                    const S = if (full) Full else Plain;
                    const both = if (@hasDecl(V, "evalQ")) V.evalQ(S, x, model, &instance, sim) else .{ .res = V.eval(S, x, model, &instance, sim), .q = .{} };
                    // LRM 6.3.6: VerA leaves `$mfactor` to the host, every row and charge times it.
                    const m = multiplier(instance);
                    var g: usize = T.residual_count;
                    inline for (0..T.row_count) |position| {
                        const row = comptime bits(T.rows)[position];
                        out[position] = m * both.res[row].val();
                        if (full) inline for (comptime bits(T.pattern[row])) |column| {
                            out[g] = m * partial(model, both.res[row], row, column);
                            g += 1;
                        };
                    }
                    inline for (0..T.site_count) |site| {
                        out[T.row_count + site] = m * both.q[site].val();
                        if (full) inline for (comptime bits(T.site_pattern[site])) |column| {
                            out[g] = m * if (comptime deriv_reads & (@as(u64, 1) << column) != 0) both.q[site].ddxAt(column) else 0;
                            g += 1;
                        };
                    }
                    assert(!full or g == T.linearize_count);
                }
            };
        }

        fn limit(x: *const [n]f64, previous: *const [n]f64, words: [*]const f64, fields: *const [T.field_count]f64, out: *[n]f64) callconv(.c) bool {
            const result = V.limit(Bare, modelOf(@constCast(words)), &instanceOf(fields), x.*, previous.*, sim);
            out.* = result.x;
            return result.converged;
        }

        fn accept(x: *const [n]f64, words: [*]const f64, fields: *const [T.field_count]f64, out: [*]f64) callconv(.c) void {
            if (comptime !@hasDecl(V, "updateState")) return;
            @setEvalBranchQuota(100_000);
            const model = modelOf(@constCast(words));
            var instance = instanceOf(fields);
            var staged: V.State = .{};
            inline for (@typeInfo(V.State).@"struct".field_names) |field| {
                @field(staged, field) = fromWord(@FieldType(V.State, field), fields[stateIndex("staged__" ++ field)]);
            }
            const moved = V.updateState(Bare, model, &instance, x.*, &staged, sim);
            _ = V.stateCtl(model, &instance, &staged, .commit);
            inline for (T.state_fields, 0..) |field, k| {
                const value = if (comptime std.mem.startsWith(u8, field, "staged__")) @field(staged, field["staged__".len..]) else @field(instance, field);
                out[k] = if (moved == .ok) toWord(value) else std.math.nan(f64);
            }
        }

        fn noise(x: *const [n]f64, words: [*]const f64, fields: *const [T.field_count]f64, out: [*]f64) callconv(.c) void {
            var instance = instanceOf(fields);
            if (comptime T.generator_list.len == 0) return;
            const terms = V.noisePsd(Bare, x.*, modelOf(@constCast(words)), &instance, sim);
            inline for (T.generator_list, 0..) |index, k| {
                const term = terms[index];
                const white = term.corr_with == null and term.flicker == 0;
                out[k] = if (white) multiplier(instance) * term.coeff * term.coeff * term.white else std.math.nan(f64);
            }
        }

        // ---- private ----

        fn modelOf(words: [*]f64) *V.Model {
            return @ptrCast(@alignCast(words));
        }

        /// The instance's `$mfactor`, or one for a device without it.
        fn multiplier(instance: V.Instance) f64 {
            return if (@hasField(V.Instance, "mfactor")) instance.mfactor else 1;
        }

        /// VerA's instance at the core's instance and state values.
        fn instanceOf(fields: *const [T.field_count]f64) V.Instance {
            @setEvalBranchQuota(100_000);
            var instance: V.Instance = .{};
            inline for (T.instance_fields, 0..) |field, k| @field(instance, field) = fields[k];
            inline for (T.state_fields, T.instance_fields.len..) |field, k| {
                if (comptime !std.mem.startsWith(u8, field, "staged__")) @field(instance, field) = fromWord(@FieldType(V.Instance, field), fields[k]);
            }
            return instance;
        }

        fn stateIndex(comptime field: []const u8) usize {
            @setEvalBranchQuota(100_000);
            inline for (T.state_fields, T.instance_fields.len..) |candidate, k| if (comptime std.mem.eql(u8, candidate, field)) return k;
            comptime unreachable;
        }

        /// `d row / d column`: VerA's lane where the body differentiates by
        /// the column, else its constant partial where the card applies it.
        fn partial(model: *const V.Model, value: anytype, comptime row: usize, comptime column: usize) f64 {
            if (comptime deriv_reads & (@as(u64, 1) << column) != 0) return value.ddxAt(column);
            var sum: f64 = 0;
            inline for (comptime constants(V)) |entry| {
                if (comptime @backingInt(entry.row) == row and @backingInt(entry.col) == column) {
                    if (vera.jacConstApplies(V, entry, model, true)) sum += entry.g;
                }
            }
            return sum;
        }
    };
}

/// A `RefFamily` lane table over `n` unknowns: unknown `u` carried as lane
/// `u` when `carried` holds it.
fn laneTable(comptime n: usize, comptime carried: u64) [n]u8 {
    var table: [n]u8 = undefined;
    for (&table, 0..) |*lane, unknown| lane.* = if (carried & (@as(u64, 1) << unknown) != 0) unknown else std.math.maxInt(u8);
    return table;
}

/// Each parameter of VerA's `Model`, paired with its field: every field
/// but the host's (`...__`) and the set-up cache, by its own name or, for a
/// Zig keyword or primitive VerA marks with a trailing `Z` (its
/// `ir/names.zig`, `sanitize`), by the name without it.
fn parameterFields(comptime V: type) []const [2][]const u8 {
    @setEvalBranchQuota(1_000_000);
    var list: []const [2][]const u8 = &.{};
    for (@typeInfo(V.Model).@"struct".field_names) |field| {
        if (std.mem.endsWith(u8, field, "__") or std.mem.eql(u8, field, "su") or std.mem.eql(u8, field, "su_ok")) continue;
        const stem = field[0 .. field.len - 1];
        const keyword = field[field.len - 1] == 'Z' and (std.zig.Token.keywords.has(stem) or std.zig.primitives.isPrimitive(stem));
        list = list ++ .{.{ if (keyword) field[0 .. field.len - 1] else field, field }};
    }
    return list;
}
