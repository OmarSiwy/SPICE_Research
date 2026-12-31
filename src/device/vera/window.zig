//! One transistor of a window of time steps, whole: its iterate gathered,
//! limited against the point it was last evaluated at, evaluated there, and
//! its currents and charges carried back to the iterate along their own
//! partials, in; its staged outputs, out. One body for the host's library and
//! for a card's image, where the three are one launch, so that a launch
//! reads and writes each value once; its bits are those of the width-1 kernel.
//! The charges are carried too, not the currents alone: every step of a window hands its charges on.
//! Cites: VerA `docs/host/kernels.md`; `src/device/kernel/limit.zig` and
//! `moved.zig` (the carry, and what counts as moved); docs/DECISIONS.md SC6.
//!
//! Contents:
//! - `pub fn Element(comptime K: type) type`: the body on kernel `K`.
//!     - `pub fn run(args: *const abi.Window, element: usize) callconv(.c) void`

const std = @import("std");
const abi = @import("vera_abi");

const on_card = switch (@import("builtin").target.cpu.arch) {
    .nvptx64, .amdgcn => true,
    else => false,
};

/// Kernel `K`'s element of a window. `K` keeps no state and has no unknown but its terminals.
pub fn Element(comptime K: type) type {
    const n = K.unknowns.len;
    const f = K.currents.len;
    const g = f + K.conductances.len;
    const q = g + K.charges.len;
    const count = q + K.capacitances.len;
    return struct {
        pub fn run(args: *const abi.Window, element: usize) callconv(.c) void {
            // Such a kernel gets no image, and no window is offered it.
            if (comptime K.latches.len > 0) unreachable;
            const instance = element / args.lanes;
            const lane = element % args.lanes;
            if (instance >= args.instances or lane >= args.live) return;
            const plane = args.slot[lane];
            const seed = args.seed[lane];
            var x: [n]f64 = undefined;
            var last: [n]f64 = undefined;
            for (&x, &last, 0..) |*at, *before, terminal| {
                const point = args.first_point + terminal * args.instances + instance;
                const row = @as(usize, args.rows[point]) * args.slots;
                at.* = args.x[row + plane];
                before.* = if (seed == abi.no_seed) args.last[point * args.slots + plane] else args.x[row + seed];
            }
            var multiplier = [1]f64{args.multiplier[instance]};
            var point = x;
            const table: *const [K.constant_count]f64 = @ptrCast(@addrSpaceCast(args.tables + @as(usize, args.card[instance]) * K.constant_count));
            if (comptime K.limits) call("limit", table, pointersTo(n, &x) ++ pointersTo(n, &last) ++ pointersTo(1, &multiplier), pointersTo(n, &point));
            var out: [count]f64 = undefined;
            call("transient", table, pointersTo(n, &point) ++ pointersTo(1, &multiplier), pointersTo(count, &out));

            var away: [n]f64 = undefined;
            for (&away, x, point) |*far, at, evaluated| far.* = at - evaluated;
            inline for (K.conductances, f..) |entry, index| out[comptime indexOf(&K.currents, entry[0])] += out[index] * step(&away, entry[1]);
            inline for (K.capacitances, q..) |entry, index| out[g + comptime indexOf(&K.charges, entry[0])] += out[index] * step(&away, entry[1]);
            if (moved(&x, &point)) args.limited[lane] = 1;
            for (&point, 0..) |value, terminal| args.last[(args.first_point + terminal * args.instances + instance) * args.slots + plane] = value;
            for (out[0..f] ++ out[g..q], 0..) |value, index| args.cells[(args.first_cell + index * args.instances + instance) * args.lanes + lane] = value;
            for (out[f..g] ++ out[q..count], 0..) |value, index| args.partials[(args.first_partial + index * args.instances + instance) * args.lanes + lane] = @floatCast(value);
        }

        // ---- private ----

        inline fn call(comptime body: []const u8, table: *const [K.constant_count]f64, in: anytype, out: anytype) void {
            const function = @field(K.Kernel(1), body);
            // The image's copy of the kernel may be inlined (`build/models.zig`): a call there would go through memory.
            if (on_card) @call(.always_inline, function, .{ table, &in, &out, 0 }) else function(table, &in, &out, 0);
        }

        /// How far the iterate lies from the point along `column`, against the reference's where both float.
        inline fn step(away: *const [n]f64, comptime column: u8) f64 {
            return if (comptime K.floating >> column & 1 != 0) away[column] - away[K.reference] else away[column];
        }

        /// Whether some terminal was evaluated elsewhere than at its iterate; one that rounding alone moved was not.
        fn moved(x: *const [n]f64, point: *const [n]f64) bool {
            var any = false;
            for (x, point) |value, evaluated| {
                var rebuilt = value == evaluated;
                for (x, point) |base, kept| rebuilt = rebuilt or (kept == base and evaluated == base + (value - base));
                any = any or !rebuilt;
            }
            return any;
        }

        fn indexOf(comptime list: []const u8, comptime row: u8) usize {
            return std.mem.findScalar(u8, list, row).?;
        }
    };
}

// ---- private ----

/// A pointer to each of `count` values, as a kernel takes its columns.
inline fn pointersTo(comptime count: usize, values: *[count]f64) [count][*]f64 {
    var pointers: [count][*]f64 = undefined;
    for (&pointers, values) |*pointer, *value| pointer.* = @ptrCast(value);
    return pointers;
}
