//! One march of backward Euler through a period, from rest: `G_n` and `C_n`
//! at a period's samples and a residual at each in; `B^-1 r` out, with
//! `B p = (G_n + (jw + 1/h) C_n) p_n - C_(n-1) p_(n-1) / h`. It is what
//! stands behind the period's mean in a Krylov solve on the samples: the mean
//! is exact for a circuit that does not bend and knows nothing of one that
//! switches, and the march is the other way round. Real (`w = 0`) for harmonic
//! balance's Newton, complex for a small signal about the orbit, whose
//! transposed solves go backwards. The samples are the lanes of one factor;
//! the solves are a chain, each sample's right-hand side holding the last
//! one's charge, so they go one lane at a time.
//! Cites: Nastov, Spectral methods for circuit analysis, MIT thesis 1999
//! (abstract: a preconditioner in time); docs/DECISIONS.md P6 and P18.
//!
//! Contents:
//! - `pub const Direction = enum(u8)`: a forward or a transposed solve.
//! - `pub fn March(comptime kind: sparse_lu.Element) type`: the march, real or complex.
//!     - `pub fn init(gpa: Allocator, samples: u32) Allocator.Error!Self`
//!     - `pub fn deinit(march: *Self, gpa: Allocator) void`
//!     - `pub fn factor(march: *Self, gpa: Allocator, context: anytype, order: *const sparse_lu.Symbolic, at: Period, matrices: Plane) Allocator.Error!u64`
//!     - `pub fn solve(march: *const Self, direction: Direction, pattern: Pattern, at: Period, r: Plane) void`
//! - `pub const Period = struct`: the circuit along a period.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const sparse_lu = @import("solver").linear.sparse_lu;
const Pattern = core.pattern.Pattern;

/// A forward solve or a transposed one.
pub const Direction = enum(u8) { forward, transposed };

/// The circuit linearised along a period: `G_n` and `C_n`, the samples their
/// lanes, one over the time between two samples, and the small signal's
/// angular frequency, zero for none.
pub const Period = struct {
    conductance: []const f64,
    capacitance: []const f64,
    per_step: f64,
    omega: f64 = 0,
};

/// The march on real or complex vectors.
pub fn March(comptime kind: sparse_lu.Element) type {
    return struct {
        numeric: Numeric,

        const Self = @This();
        const Numeric = sparse_lu.NumericOf(kind);
        /// A plane of `[entry * S + sample]`.
        pub const Plane = Numeric.Plane;

        /// Holds no factor yet. Caller owns it and must `deinit` it with `gpa`.
        pub fn init(gpa: Allocator, samples: u32) Allocator.Error!Self {
            return .{ .numeric = try .init(gpa, samples) };
        }

        /// Frees the factors.
        pub fn deinit(march: *Self, gpa: Allocator) void {
            march.numeric.deinit(gpa);
            march.* = undefined;
        }

        /// Factors `G_n + (jw + 1/h) C_n` of every sample on `order`, the
        /// same at every call; `matrices` is scratch of a value a slot and
        /// sample. Returns the pairs. Errors: `OutOfMemory`. Asserts the sizes.
        pub fn factor(march: *Self, gpa: Allocator, context: anytype, order: *const sparse_lu.Symbolic, at: Period, matrices: Plane) Allocator.Error!u64 {
            const samples = march.numeric.lane_count;
            const real = parts(matrices)[0];
            assert(at.capacitance.len == context.system.capacitance_slots.len * samples);
            @memcpy(real, at.conductance);
            if (kind == .complex) @memset(matrices.im, 0);
            for (context.system.capacitance_slots, 0..) |slot, from| {
                const farads = at.capacitance[from * samples ..][0..samples];
                for (real[slot * samples ..][0..samples], farads) |*into, value| into.* += at.per_step * value;
                if (kind == .complex) for (matrices.im[slot * samples ..][0..samples], farads) |*into, value| {
                    into.* = at.omega * value;
                };
            }
            return sparse_lu.factor(order, &march.numeric, if (kind == .complex) .{ .re = matrices.re, .im = matrices.im } else matrices, .of(context.accuracy), gpa, context.pool, context.width);
        }

        /// `r` becomes `B^-1 r`, or `B^-T r`, on the last factors; `pattern`
        /// is `C`'s. A sample without a factor passes its part on as it is.
        pub fn solve(march: *const Self, direction: Direction, pattern: Pattern, at: Period, r: Plane) void {
            const samples = march.numeric.lane_count;
            for (0..samples) |step| {
                const sample: u32 = @intCast(if (direction == .forward) step else samples - 1 - step);
                switch (direction) {
                    .forward => sparse_lu.solveLane(.direct, &march.numeric, sample, r),
                    .transposed => sparse_lu.solveLane(.transposed, &march.numeric, sample, r),
                }
                if (step + 1 == samples) break;
                // What this sample's charge hands to the next one of the march.
                const next = if (direction == .forward) sample + 1 else sample - 1;
                for (0..pattern.unknownCount()) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
                    const row = pattern.row_of[slot].index();
                    const into, const from, const of = if (direction == .forward) .{ row, column, sample } else .{ column, row, next };
                    const value = at.per_step * at.capacitance[laneIndex(slot, of, samples)];
                    inline for (parts(r)) |part| part[laneIndex(into, next, samples)] += value * part[laneIndex(from, sample, samples)];
                };
            }
        }

        // ---- private ----

        const Parts = [if (kind == .complex) 2 else 1][]f64;

        /// The real part of a plane, and the imaginary one of a complex plane.
        fn parts(plane: Plane) Parts {
            return if (kind == .complex) .{ plane.re, plane.im } else .{plane};
        }
    };
}
