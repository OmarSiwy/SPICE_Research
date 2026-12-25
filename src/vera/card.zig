//! The card and instance entries of a generated device: parameters by name
//! in, VerA's `Model` prepared in the core's `f64` words (its defaults, the
//! values, `derive`, `checkShape`, `checkCard`, `checkRange`, `setup`) and
//! the instance values by name, each with a status, out; and the card's
//! collapse as per-unknown merges and its DC pattern as per-row masks.
//! Cites: VerA 0.23.0 `lib/contract.zig` (`derive`, the checks, `setup`,
//! `collapse`), `ir/names.zig` (`sanitize`: a trailing `Z` on a keyword),
//! `docs/host/device.md` (an `i64` carries a 32-bit value); LRM 3.4.2 (the
//! declared ranges); docs/DECISIONS.md M4, M8 and ML2.
//!
//! Contents:
//! - `pub fn Card(comptime V: type) type`: the card entries of device `V`.
//!     - `pub fn initialize(card: [*]f64) callconv(.c) void`
//!     - `pub fn set(card: [*]f64, name: [*]const u8, name_len: usize, value: f64) callconv(.c) abi.Status`
//!     - `pub fn finish(card: [*]f64) callconv(.c) abi.Status`
//!     - `pub fn value(card: [*]const f64, name: [*]const u8, name_len: usize, into: *f64) callconv(.c) abi.Status`
//!     - `pub fn same(a: [*]const f64, b: [*]const f64) callconv(.c) bool`
//!     - `pub fn setGmin(card: [*]f64, siemens: f64) callconv(.c) void`
//!     - `pub fn fill(card: [*]f64, comptime given: anytype) abi.Status`: a shape's card.
//!     - `pub fn as(comptime Own: type, given: *const V.Model) Own.Model`: a finished card for the device made of the same source for another use.
//!     - `pub fn instance(fields: [*]f64, name: [*]const u8, name_len: usize, value: f64) callconv(.c) abi.Status`
//!     - `pub fn collapse(card: [*]const f64, roots: [*]u8) callconv(.c) u64`
//!     - `pub fn dcPattern(card: [*]const f64, rows: [*]u64) callconv(.c) void`

const std = @import("std");
const vera = @import("contract");
const abi = @import("vera_abi");
const tables = @import("tables.zig");

/// What the simulator tells a device, by Verilog-A's names for it, and VerA's
/// fields for them: the device's temperature in kelvin, the one the models
/// were measured at in degrees Celsius, `gmin` in siemens, and the relative
/// tolerance, to which a diode's file solves for its breakdown voltage. `setGmin`
/// stays beside its name for the ladder, which steps the `gmin` of finished cards.
const simulator = .{ .{ "$temperature", "temperature__" }, .{ "$tnom", "nom_temp__" }, .{ "$gmin", "gmin__" }, .{ "$reltol", "reltol__" } };

/// The card entries of device `V`. A card is `Tables(V).word_count` words
/// holding VerA's `Model`.
pub fn Card(comptime V: type) type {
    const T = tables.Tables(V);
    const n = T.unknown_count;
    return struct {
        /// No lane: the card's set-up reads values only.
        const Bare = vera.RefFamily(f64, &@as([n]u8, @splat(std.math.maxInt(u8))), .{ .collapse_applied = true });
        const parameters = parameterFields(V);

        /// Zeroes the words, then writes VerA's default `Model` into them.
        pub fn initialize(card: [*]f64) callconv(.c) void {
            @memset(card[0..T.word_count], 0);
            modelOf(card).* = .{};
        }

        /// Sets the parameter `name` (any case) to `to`: an integer
        /// parameter takes only an integral value that fits it. One of the
        /// simulator's own values is set by its name in `simulator`, and is
        /// no error on a device that reads none.
        pub fn set(card: [*]f64, name: [*]const u8, name_len: usize, to: f64) callconv(.c) abi.Status {
            @setEvalBranchQuota(100_000);
            const model = modelOf(card);
            inline for (simulator) |pair| if (std.mem.eql(u8, name[0..name_len], pair[0])) {
                if (@hasField(V.Model, pair[1])) @field(model, pair[1]) = to;
                return .ok;
            };
            inline for (parameters) |pair| if (std.ascii.eqlIgnoreCase(name[0..name_len], pair[0])) {
                const Field = @FieldType(V.Model, pair[1]);
                if (@typeInfo(Field) == .int) {
                    // An `i64` carries a 32-bit value (VerA docs/host/device.md); past 2^53 no f64 is exact.
                    const low: f64 = @floatFromInt(@max(std.math.minInt(Field), -(1 << 53)));
                    const high: f64 = @floatFromInt(@min(std.math.maxInt(Field), 1 << 53));
                    if (!(to == @trunc(to) and to >= low and to <= high)) return .not_an_integer;
                }
                @field(model, pair[1]) = tables.fromWord(Field, to);
                if (@hasDecl(V.Model, "setGiven")) model.setGiven(pair[1]);
                return .ok;
            };
            return .unknown_parameter;
        }

        /// Runs VerA's card-time hooks in order, then asks the model; the
        /// first check that refuses the card answers.
        pub fn finish(card: [*]f64) callconv(.c) abi.Status {
            const model = modelOf(card);
            if (@hasDecl(V, "derive")) V.derive(Bare, model);
            if (@hasDecl(V, "checkShape") and V.checkShape(model) != null) return .shape;
            if (@hasDecl(V, "checkCard") and V.checkCard(model) != null) return .out_of_range;
            if (@hasDecl(V, "checkRange") and V.checkRange(model) != null) return .out_of_range;
            if (@hasDecl(V, "setup")) V.setup(Bare, model);
            // A model that tests its card itself says so in a variable of this name, zero bias or any.
            inline for (if (@hasDecl(V, "op_vars")) V.op_vars else .{}, 0..) |name, index| if (comptime std.mem.eql(u8, name, "Fatal_Flag")) {
                if (V.opVars(Bare, @splat(0), model, &V.Instance{}, .{})[index] != 0) return .out_of_range;
            };
            // Another stops by `$fatal` or `$error` at its first evaluation, whatever the bias, for such calls read the card.
            if (@hasField(V.Instance, "vera_status__")) {
                var asked: V.Instance = .{};
                _ = V.eval(Bare, &@as([n]f64, @splat(0)), model, &asked, .{});
                if (asked.vera_status__ != 0) return .out_of_range;
            }
            return .ok;
        }

        /// Reads the parameter `name` (any case) of a finished card.
        pub fn value(card: [*]const f64, name: [*]const u8, name_len: usize, into: *f64) callconv(.c) abi.Status {
            @setEvalBranchQuota(100_000);
            const model = modelOf(@constCast(card));
            inline for (parameters) |pair| if (std.ascii.eqlIgnoreCase(name[0..name_len], pair[0])) {
                if (@FieldType(V.Model, pair[1]) != f64) return .not_real;
                into.* = @field(model, pair[1]);
                return .ok;
            };
            return .unknown_parameter;
        }

        /// Whether two finished cards hold the same bits in every field but
        /// VerA's record of the parameters given.
        pub fn same(a: [*]const f64, b: [*]const f64) callconv(.c) bool {
            @setEvalBranchQuota(100_000);
            inline for (@typeInfo(V.Model).@"struct".field_names) |field| {
                if (comptime std.mem.eql(u8, field, "given__")) continue;
                const pair = .{ &@field(modelOf(@constCast(a)), field), &@field(modelOf(@constCast(b)), field) };
                if (!std.mem.eql(u8, std.mem.asBytes(pair[0]), std.mem.asBytes(pair[1]))) return false;
            }
            return true;
        }

        /// Writes the simulator's `gmin`, which `finish` derives from.
        pub fn setGmin(card: [*]f64, siemens: f64) callconv(.c) void {
            if (@hasField(V.Model, "gmin__")) modelOf(card).gmin__ = siemens;
        }

        /// The prepared card of `given`, one of a shape's cards
        /// (`build/shapes.zig`: `parameters`, then `geometry`), and what the
        /// first refusal says.
        pub fn fill(card: [*]f64, comptime given: anytype) abi.Status {
            initialize(card);
            inline for (.{ given.parameters, given.geometry }) |list| inline for (list) |parameter| {
                const status = set(card, parameter.name.ptr, parameter.name.len, parameter.value);
                if (status != .ok) return status;
            };
            return finish(card);
        }

        /// The finished card `given` for `Own`, a device VerA made of the
        /// same source for another use: every field by its name, but what the
        /// set-up keeps, which each device computes for itself. A compile
        /// error where the two do not declare the same fields.
        pub fn as(comptime Own: type, given: *const V.Model) Own.Model {
            @setEvalBranchQuota(1_000_000);
            const fields = comptime @typeInfo(V.Model).@"struct".field_names;
            comptime std.debug.assert(fields.len == @typeInfo(Own.Model).@"struct".field_names.len);
            var own: Own.Model = .{};
            inline for (fields) |field| {
                if (comptime isSetUp(field)) continue;
                @field(own, field) = @field(given, field);
            }
            if (@hasDecl(Own, "setup")) Own.setup(Bare, &own);
            return own;
        }

        /// Sets instance field `name` (any case) of the layout's fields.
        pub fn instance(fields: [*]f64, name: [*]const u8, name_len: usize, to: f64) callconv(.c) abi.Status {
            inline for (T.instance_fields, 0..) |field, k| if (std.ascii.eqlIgnoreCase(name[0..name_len], field)) {
                fields[k] = to;
                return .ok;
            };
            return .unknown_parameter;
        }

        /// Per unknown, the unknown VerA's `collapse` of the card merges it
        /// into, or itself. The unknowns its `collapse_ground` names, a bit each.
        // ponytail: asked once a card, at `m = 1`; once an instance if a model's switch ever hangs on `$mfactor`.
        pub fn collapse(card: [*]const f64, roots: [*]u8) callconv(.c) u64 {
            const merged: [n]?u8 = if (@hasDecl(V, "collapse")) V.collapse(Bare, modelOf(@constCast(card)), &V.Instance{}) else @splat(null);
            for (roots[0..n], merged, 0..) |*root, into, unknown| root.* = into orelse @intCast(unknown);
            var grounded: u64 = 0;
            if (@hasDecl(V, "collapse_ground")) {
                for (V.collapse_ground(Bare, modelOf(@constCast(card)), &V.Instance{}), 0..) |held, unknown| grounded |= @as(u64, @intFromBool(held)) << @intCast(unknown);
            }
            return grounded;
        }

        /// Per unknown's row, the unknowns its current depends on at DC with
        /// the prepared card: VerA's `dcPattern` over the collapsed device,
        /// each row closed over the card's merges, since the circuit gives
        /// merged unknowns one value.
        pub fn dcPattern(card: [*]const f64, rows: [*]u64) callconv(.c) void {
            @setEvalBranchQuota(1_000_000);
            var blank: V.Instance = .{};
            const pattern = vera.dcPattern(V, .{ .collapse_applied = true }, modelOf(@constCast(card)), &blank);
            var roots: [n]u8 = undefined;
            _ = collapse(card, &roots);
            @memset(rows[0..n], 0);
            // VerA leaves out the partials that are constants, which it reads without a lane.
            inline for (comptime vera.jacConst(V)) |entry| {
                if (entry.g != 0 and vera.jacConstApplies(V, entry, modelOf(@constCast(card)), true)) rows[@backingInt(entry.row)] |= @as(u64, 1) << @backingInt(entry.col);
            }
            for (rows[0..n], pattern) |*row, mask| {
                row.* |= @as(u64, mask) & T.all;
                for (0..n) |unknown| for (0..n) |other| {
                    if (roots[unknown] == roots[other] and row.* >> @intCast(unknown) & 1 != 0) row.* |= @as(u64, 1) << @intCast(other);
                };
            }
        }

        // ---- private ----

        fn modelOf(card: [*]f64) *V.Model {
            return @ptrCast(@alignCast(card));
        }
    };
}

// ---- private ----

/// Whether a field of VerA's `Model` is what its `setup` keeps, or its mark that it ran.
fn isSetUp(field: []const u8) bool {
    return std.mem.eql(u8, field, "su") or std.mem.eql(u8, field, "su_ok");
}

/// Each parameter of VerA's `Model`, paired with its field: every field
/// but the host's (`...__`), what the set-up derives (`...__retained`) and its cache, by its own name or, for a
/// Zig keyword or primitive VerA marks with a trailing `Z` (its
/// `ir/names.zig`, `sanitize`), by the name without it.
fn parameterFields(comptime V: type) []const [2][]const u8 {
    @setEvalBranchQuota(1_000_000);
    var list: []const [2][]const u8 = &.{};
    for (@typeInfo(V.Model).@"struct".field_names) |field| {
        if (std.mem.endsWith(u8, field, "__") or std.mem.endsWith(u8, field, "__retained") or isSetUp(field)) continue;
        const stem = field[0 .. field.len - 1];
        const keyword = field[field.len - 1] == 'Z' and (std.zig.Token.keywords.has(stem) or std.zig.primitives.isPrimitive(stem));
        list = list ++ .{.{ if (keyword) field[0 .. field.len - 1] else field, field }};
    }
    return list;
}
