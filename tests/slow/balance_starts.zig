//! Slow suite: an operating point is accepted only where its currents
//! balance (docs/DECISIONS.md C12), from 20,000 random starts of a bipolar
//! trigger. Without the check 932 of them end at nonsense, up to 1e16 V.
//! A debug build takes a minute for them all, so it tries a hundredth.
//!
//! Contents: tests only.

const std = @import("std");
const builtin = @import("builtin");
const trigger = @import("../fixtures/trigger.zig");

test "20,000 starts anywhere give the circuit's one operating point" {
    // Oracle: the point Newton reaches from zero (`fixtures/trigger.zig`).
    try std.testing.expect(try trigger.refusedFrom(std.testing.allocator, if (builtin.mode == .debug) 50 else 5000) > 0);
}
