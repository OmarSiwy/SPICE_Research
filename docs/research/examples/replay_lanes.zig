//! Replay in lanes: the quiet test and the first-order replay as one body generic over the vector width, and a pending
//! list for the transistors that moved. The decision is per element, so width 8 and width 1 give the same bytes, as one
//! worker and many do. Layout: one array a quantity, elements adjacent. No branch in the loop but the append.
//! Topic: 04-transient-and-time.md. Sources: r5 timeloop section 2.1; exp/replay_bench.c (2.3 to 3.2 ns a device).
//! Command: python3 -m ziglang run -O ReleaseFast replay_lanes.zig   (Zig 0.17.1)
const std = @import("std");
const n = 4096;
const terminals = 3; // gate, drain, bulk against the source
const outputs = 3;

/// What each element keeps of its last evaluation, and the unknowns it reads now.
const Planes = struct {
    now: [terminals][n]f64,
    reference: [terminals][n]f64,
    value: [outputs][n]f64,
    partial: [outputs * terminals][n]f64,
};

/// Writes the replayed outputs of every element, moved or not, and appends the moved ones to `pending`, which holds
/// them in element order whatever the width. A moved element's outputs are overwritten by its evaluation.
fn replay(comptime W: usize, planes: *const Planes, threshold: f64, out: *[outputs][n]f64, pending: *[n]u32) usize {
    const V = @Vector(W, f64);
    var count: usize = 0;
    var i: usize = 0;
    while (i < n) : (i += W) {
        var step: [terminals]V = undefined;
        var largest: V = @splat(0);
        for (0..terminals) |t| {
            const now: V = planes.now[t][i..][0..W].*;
            const reference: V = planes.reference[t][i..][0..W].*;
            step[t] = now - reference;
            largest = @max(largest, @abs(step[t]));
        }
        for (0..outputs) |o| {
            var sum: V = planes.value[o][i..][0..W].*;
            for (0..terminals) |t| {
                const g: V = planes.partial[o * terminals + t][i..][0..W].*;
                sum += g * step[t]; // multiply, then add: the same rounding at every width
            }
            out[o][i..][0..W].* = sum;
        }
        const moved: [W]bool = largest > @as(V, @splat(threshold));
        for (moved, 0..) |m, lane| {
            pending[count] = @intCast(i + lane);
            count += @intFromBool(m);
            if (count == n) break;
        }
    }
    return count;
}

var store: Planes = undefined;
var narrow: [outputs][n]f64 = undefined;
var wide: [outputs][n]f64 = undefined;
var first: [n]u32 = undefined;
var second: [n]u32 = undefined;

pub fn main() !void {
    var random = std.Random.DefaultPrng.init(1);
    const r = random.random();
    for (&store.reference) |*plane| for (plane) |*v| {
        v.* = r.float(f64);
    };
    for (&store.value) |*plane| for (plane) |*v| {
        v.* = r.float(f64) * 1e-5;
    };
    for (&store.partial) |*plane| for (plane) |*v| {
        v.* = r.float(f64) * 1e-4;
    };
    // One element in 32 moves by millivolts; the others by less than a microvolt.
    for (0..n) |i| {
        const scale: f64 = if (i % 32 == 5) 1e-2 else 5e-7;
        for (0..terminals) |t| store.now[t][i] = store.reference[t][i] + (0.5 + 0.5 * r.float(f64)) * scale;
    }
    const one = replay(1, &store, 1e-6, &narrow, &first);
    const eight = replay(8, &store, 1e-6, &wide, &second);
    if (one != eight or one != n / 32) return error.Decision;
    if (!std.mem.eql(u32, first[0..one], second[0..eight])) return error.Order;
    if (!std.mem.eql(u8, std.mem.asBytes(&narrow), std.mem.asBytes(&wide))) return error.Bits;
    std.debug.print("{d} of {d} elements to evaluate; widths 1 and 8 give the same bytes\n", .{ one, n });
}
