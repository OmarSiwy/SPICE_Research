//! The card and instance entries of a generated device: parameters by name
//! in, VerA's `Model` prepared in the core's `f64` words (its defaults, the
//! values, `derive`, `checkShape`, `checkCard`, `checkRange`, `setup`, and
//! in a last word whether the card collapses fully, `tables.basisOf`) and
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
//!     - `pub fn instance(fields: [*]f64, name: [*]const u8, name_len: usize, value: f64) callconv(.c) abi.Status`
//!     - `pub fn collapse(card: [*]const f64, roots: [*]u8) callconv(.c) void`
//!     - `pub fn dcPattern(card: [*]const f64, rows: [*]u64) callconv(.c) void`

const std = @import("std");
const vera = @import("contract");
const abi = @import("vera_abi");
const tables = @import("tables.zig");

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

        /// Sets the parameter `name` (any case) to `value`: an integer
        /// parameter takes only an integral value that fits it.
        pub fn set(card: [*]f64, name: [*]const u8, name_len: usize, value: f64) callconv(.c) abi.Status {
            const model = modelOf(card);
            inline for (parameters) |pair| if (std.ascii.eqlIgnoreCase(name[0..name_len], pair[0])) {
                const Field = @FieldType(V.Model, pair[1]);
                if (@typeInfo(Field) == .int) {
                    // An `i64` carries a 32-bit value (VerA docs/host/device.md); past 2^53 no f64 is exact.
                    const low: f64 = @floatFromInt(@max(std.math.minInt(Field), -(1 << 53)));
                    const high: f64 = @floatFromInt(@min(std.math.maxInt(Field), 1 << 53));
                    if (!(value == @trunc(value) and value >= low and value <= high)) return .not_an_integer;
                }
                @field(model, pair[1]) = tables.fromWord(Field, value);
                if (@hasDecl(V.Model, "setGiven")) model.setGiven(pair[1]);
                return .ok;
            };
            return .unknown_parameter;
        }

        /// Runs VerA's card-time hooks in order; the first check that
        /// refuses the card answers.
        pub fn finish(card: [*]f64) callconv(.c) abi.Status {
            const model = modelOf(card);
            if (@hasDecl(V, "derive")) V.derive(Bare, model);
            if (@hasDecl(V, "checkShape") and V.checkShape(model) != null) return .shape;
            if (@hasDecl(V, "checkCard") and V.checkCard(model) != null) return .out_of_range;
            if (@hasDecl(V, "checkRange") and V.checkRange(model) != null) return .out_of_range;
            if (@hasDecl(V, "setup")) V.setup(Bare, model);
            card[T.word_count - 1] = @floatFromInt(@intFromBool(fullyCollapsed(model)));
            return .ok;
        }

        /// Sets instance field `name` (any case) of the layout's fields.
        pub fn instance(fields: [*]f64, name: [*]const u8, name_len: usize, value: f64) callconv(.c) abi.Status {
            inline for (T.instance_fields, 0..) |field, k| if (std.ascii.eqlIgnoreCase(name[0..name_len], field)) {
                fields[k] = value;
                return .ok;
            };
            return .unknown_parameter;
        }

        /// Per unknown, the unknown VerA's `collapse` of the card merges it
        /// into, or itself.
        pub fn collapse(card: [*]const f64, roots: [*]u8) callconv(.c) void {
            const merged: [n]?u8 = if (@hasDecl(V, "collapse")) V.collapse(Bare, modelOf(@constCast(card)), &V.Instance{}) else @splat(null);
            for (roots[0..n], merged, 0..) |*root, into, unknown| root.* = into orelse @intCast(unknown);
        }

        /// Per unknown's row, the unknowns its current depends on at DC with
        /// the prepared card: VerA's `dcPattern` over the collapsed device,
        /// each row closed over the card's merges, since the circuit gives
        /// merged unknowns one value (and the reduced basis stages a merged
        /// set's partial at any one of its columns).
        pub fn dcPattern(card: [*]const f64, rows: [*]u64) callconv(.c) void {
            @setEvalBranchQuota(1_000_000);
            const model = modelOf(@constCast(card));
            const pattern = vera.dcPattern(V, .{ .collapse_applied = true }, model, &V.Instance{});
            const merged: [n]?u8 = if (@hasDecl(V, "collapse")) V.collapse(Bare, model, &V.Instance{}) else @splat(null);
            for (rows[0..n], pattern) |*row, mask| {
                row.* = @as(u64, mask) & T.all;
                for (0..n) |u| for (0..n) |v| {
                    const same = (merged[u] orelse u) == (merged[v] orelse v);
                    if (same and row.* >> @intCast(u) & 1 != 0) row.* |= @as(u64, 1) << @intCast(v);
                };
            }
        }

        // ---- private ----

        /// Whether the card's collapse merges exactly what VerA's
        /// `collapse_full` does: the reduced derivative basis applies.
        fn fullyCollapsed(model: *V.Model) bool {
            if (comptime T.merged.len == 0) return false;
            const merged: [n]?u8 = V.collapse(Bare, model, &V.Instance{});
            for (merged, T.merged) |into, full| {
                if ((into == null) != (full == null)) return false;
                if (into != null and into.? != full.?) return false;
            }
            return true;
        }

        fn modelOf(card: [*]f64) *V.Model {
            return @ptrCast(@alignCast(card));
        }
    };
}

// ---- private ----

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
