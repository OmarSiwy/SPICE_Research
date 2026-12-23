//! The straight-line BSIM4 of the bench cards as C functions on raw columns, at widths 1, 2, 4 and 8, and at width 8 with
//! two cards in one vector (`two_8`: a blend a constant; `lane_8`: a table of vectors). Built by loops.sh beside the
//! testbed's model/lib.zig, whose card functions it carries along. The three kernel files are one file: loops.sh derives
//! the other two by rewriting how a constant is read.
const std = @import("std");
const lib = @import("lib.zig");
comptime { _ = lib; }
const One = @import("kernel_folded");
const Lane = @import("kernel_lane");
const Two = @import("kernel_two");
const Shared2 = @import("kernel_shared2");
const Shared3 = @import("kernel_shared3");
const Shared4 = @import("kernel_shared4");
const Shared8 = @import("kernel_shared8");
const Seed = @import("kernel_seed");
const Table = *const [One.constant_count]f64;
const In = [*]const [*]const f64;
const Out = [*]const [*]f64;

extern fn card_words() usize;
/// The constants `card_kernel` wrote behind a card's own words.
export fn card_table(card: [*]const f64) [*]const f64 { return card + card_words() - @max(One.constant_count, @import("kernel_flags").constant_count); }

export const constant_count: usize = One.constant_count;
export const input_count: usize = 5 + One.latches.len;
export const output_count: usize = One.currents.len + One.conductances.len + One.charges.len + One.capacitances.len;

comptime {
    for (.{ 1, 2, 4, 8 }) |w| {
        const Body = struct {
            fn transient(k: Table, in: In, out: Out, i: usize) callconv(.c) void { One.Kernel(w).transient(k, in, out, i); }
            fn limit(k: Table, in: In, out: Out, i: usize) callconv(.c) void { One.Kernel(w).limit(k, in, out, i); }
        };
        @export(&Body.transient, .{ .name = std.fmt.comptimePrint("transient_{d}", .{w}) });
        @export(&Body.limit, .{ .name = std.fmt.comptimePrint("limit_{d}", .{w}) });
    }
}
export fn two_8(a: Table, b: Table, who: u8, in: In, out: Out, i: usize) void {
    const K = Two.Kernel(8);
    const bits: @Vector(8, bool) = @bitCast(who);
    K.transient(.{ .a = a, .b = b, .who = bits }, in, out, i);
}
export fn lane_8(k: *const [One.constant_count][8]f64, in: In, out: Out, i: usize) void { Lane.Kernel(8).transient(k, in, out, i); }

comptime {
    for (.{ Shared2, Shared3, Shared4, Shared8, Seed }, .{ "shared2", "shared3", "shared4", "shared8", "seed" }) |K, name| for (.{ 4, 8 }) |w| {
        const Body = struct {
            fn transient(k: Table, in: In, out: Out, i: usize) callconv(.c) void { K.Kernel(w).transient(k, in, out, i); }
        };
        @export(&Body.transient, .{ .name = std.fmt.comptimePrint("{s}_{d}", .{ name, w }) });
    };
}
