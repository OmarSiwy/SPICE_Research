//! Known-gap checks of the linear purpose: the exact-product front kernel
//! (B3, a hook for FP64-poor cards, no registered item). Each check is the
//! test that will hold once its body lands; while it is a stub the check
//! fails with the stub's error. Nested dissection's and the torn-Krylov
//! solver's checks passed and moved beside their bodies
//! (`src/solver/linear/sparse_lu/nested_dissection/root.zig`,
//! `src/solver/linear/torn_krylov/tests.zig`).
//! Cites: build brief 4.6 and 4.10.
//!
//! Contents:
//! - `pub fn exactProductFront(gpa: Allocator) anyerror!void`

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;
const solver = @import("solver");
const linear = solver.linear;

/// Oracle: every product formed exactly and each sum rounded once, here in
/// f128, whose 113-bit significand holds each product of two f64 values and
/// these few sums exactly, then rounded to f64. The operands cancel, so a
/// plain f64 dot product loses the small terms.
pub fn exactProductFront(gpa: Allocator) anyerror!void {
    _ = gpa;
    const rows = 2;
    const inner = 3;
    const columns = 2;
    const a = [rows * inner]f64{ 1e16, 1.0, -1e16, 3.0, 1e-3, 7.0 };
    const b = [inner * columns]f64{ 1.0, 2.0, 1.0, 0.5, 1.0, -2.0 };
    var c: [rows * columns]f64 = undefined;
    try linear.sparse_lu.front.exactProduct(&a, &b, &c, rows, inner, columns);
    for (0..rows) |row| for (0..columns) |column| {
        var sum: f128 = 0;
        for (0..inner) |k| sum += @as(f128, a[row * inner + k]) * @as(f128, b[k * columns + column]);
        try testing.expectEqual(@as(f64, @floatCast(sum)), c[row * columns + column]);
    };
}
