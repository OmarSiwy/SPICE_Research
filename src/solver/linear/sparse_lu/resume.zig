//! Where a fresh pivoted factor may pick up a failed replay. A replay is
//! the fresh factor of its values, bit for bit, up to the first step whose
//! pivot the fresh factor would choose otherwise (K10, K23), so everything
//! before that step is kept and only the rest is eliminated again. A lane's
//! planes after a replay of its values in; the count of steps a fresh
//! factor would repeat unchanged out. The replay reports only that some
//! step failed, not which: its hot loop stays as it is, and the step is
//! read off the finished planes here, once per fallback.
//! Cites: research round 5, `audit-linear/REPORT.md` section 3, fix B;
//! docs/DECISIONS.md SO3.
//!
//! Contents:
//! - `pub const Deviation = struct`: a step whose pivot is not the row its column wanted.
//! - `pub const unwanted: u32`: a deviation's wanted row was pivoted earlier or not reached.
//! - `pub fn Replayed(comptime kind: element.Kind) type`: one lane's replay.
//!     - `pub fn sameSteps(replayed: *const Self, relative: f64, absolute: f64) u32`
//!     - `pub fn deviationHolds(replayed: *const Self, deviation: Deviation, relative: f64) bool`
//!     - `pub fn isRounded(replayed: *const Self) bool`
//!     - `pub inline fn at(replayed: *const Self, entry: usize) usize`: an entry's place in a plane.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const digits = @import("matrix").digits;
const element = @import("element.zig");
const Symbolic = @import("symbolic.zig").Symbolic;

/// A step of a factor whose pivot is not the row its column wanted when
/// the step began (the symbolic step's preferred row, or the row it
/// inherited): the step, and the entry of L at that step holding the
/// wanted row, or `unwanted`. Another lane's fresh factor makes the same
/// choice there only if the wanted row fails its keep test and the pivot
/// is the column's largest (`Replayed.deviationHolds`, K23).
pub const Deviation = struct { step: u32, wanted: u32 };

/// The wanted row of a `Deviation` was pivoted at an earlier step, or is
/// not in the step's column: no keep test can hold it there.
pub const unwanted: u32 = std.math.maxInt(u32);

/// The smallest pivot magnitude whose step is read off L (K23): above it,
/// `relative` times the pivot is a normal number.
const normal_pivot: f64 = 0x1p-900;

/// How many times what is left of an entry the terms that it is the rest of are, at the least, where they cancelled and it is no small slope of its own.
const cancelled_least: f64 = 1e3;

/// Lane `lane` of value planes of `kind` after a replay of the lane's
/// values on `structure`, whose sequence left the wanted rows at `deviations`.
pub fn Replayed(comptime kind: element.Kind) type {
    return struct {
        structure: *const Symbolic,
        lower: element.Plane(kind),
        upper: element.Plane(kind),
        diagonal: element.Plane(kind),
        lane: u32,
        lane_count: u32,
        deviations: []const Deviation,

        const Self = @This();
        const E = element.Of(core.lanes.Lanes(f64, 1), element.Plane(kind));

        /// The steps, from the first on, that a fresh factor of the lane's
        /// values takes with the same pivots and so the same bits. A step
        /// that kept its wanted row counts while its pivot is above
        /// `absolute` and its multipliers are at most half of what the
        /// threshold test allows (`1 / relative`), which clears the test
        /// whatever the rounding of the quotients and for a complex
        /// magnitude too; one that left it, while `deviationHolds`; none
        /// past a value that is not finite. Stopping early only redoes steps.
        pub fn sameSteps(replayed: *const Self, relative: f64, absolute: f64) u32 {
            const structure = replayed.structure;
            assert(replayed.lane < replayed.lane_count);
            assert(relative > 0);
            var next: usize = 0;
            for (0..structure.n) |step| {
                const pivot = E.magnitude(E.load(replayed.diagonal, replayed.at(step)));
                if (!(pivot > absolute) or !std.math.isFinite(pivot)) return @intCast(step);
                var residue: f64 = 0;
                for (structure.upper_starts[step]..structure.upper_starts[step + 1]) |entry| {
                    residue += E.residue(E.load(replayed.upper, replayed.at(entry)));
                }
                if (residue != 0) return @intCast(step);
                if (next < replayed.deviations.len and replayed.deviations[next].step == step) {
                    if (!replayed.deviationHolds(replayed.deviations[next], relative)) return @intCast(step);
                    next += 1;
                    continue;
                }
                for (structure.lower_starts[step]..structure.lower_starts[step + 1]) |entry| {
                    const multiplier = E.magnitude(E.load(replayed.lower, replayed.at(entry)));
                    if (!(multiplier * relative <= 0.5)) return @intCast(step);
                }
            }
            return structure.n;
        }

        /// Whether a fresh factor of the lane's values leaves the wanted
        /// row at `deviation` for the same pivot: where that pivot is the
        /// column's strict largest and the wanted row fails its keep test,
        /// both read off L. `|l| < 1` only where a candidate is below the
        /// pivot, and `|l| <= relative / 2` puts the wanted row below
        /// `relative` times the pivot whatever the rounding of either
        /// quotient. Anything nearer the edges is refused, and so is every
        /// complex deviation, whose magnitude is not multiplicative.
        pub fn deviationHolds(replayed: *const Self, deviation: Deviation, relative: f64) bool {
            if (kind == .complex) return false;
            const structure = replayed.structure;
            const step = deviation.step;
            if (!(@abs(replayed.diagonal[replayed.at(step)]) >= normal_pivot)) return false;
            for (structure.lower_starts[step]..structure.lower_starts[step + 1]) |entry| {
                if (!(@abs(replayed.lower[replayed.at(entry)]) < 1)) return false;
            }
            if (deviation.wanted == unwanted) return true;
            assert(deviation.wanted >= structure.lower_starts[step]);
            return @abs(replayed.lower[replayed.at(deviation.wanted)]) <= 0.5 * relative;
        }

        /// Whether some pivot can be rounding alone, or the entry of a wanted row that was left for another: under `1 / condition_max` of the largest
        /// pivot, and the rest of terms that cancelled. The one that was left counts, for 1e-16 left for a slope of 1e-8 in another row makes two
        /// pivots of 1e-8, and neither shows how little the row had.
        pub fn isRounded(replayed: *const Self) bool {
            const structure = replayed.structure;
            var largest: f64 = 0;
            for (0..structure.n) |step| largest = @max(largest, replayed.pivotAt(step));
            for (0..structure.n) |step| if (replayed.isLeftOver(step, @intCast(step), replayed.pivotAt(step), largest)) return true;
            return for (replayed.deviations) |deviation| {
                if (deviation.wanted == unwanted) continue;
                const left = E.magnitude(E.load(replayed.lower, replayed.at(deviation.wanted))) * replayed.pivotAt(deviation.step);
                if (replayed.isLeftOver(deviation.step, structure.lower_steps[deviation.wanted], left, largest)) break true;
            } else false;
        }

        /// Whether `size`, what the entry of row `row` had when step `step` began, is lost beside `largest` and the rest of far larger terms. Not beside those alone:
        /// a wire's strongest resistor leaves its rounding in the row of its weakest. One that is nothing changes no row.
        fn isLeftOver(replayed: *const Self, step: usize, row: u32, size: f64, largest: f64) bool {
            if (size == 0 or size * digits.condition_max >= largest) return false;
            const structure = replayed.structure;
            return for (structure.upper_starts[step]..structure.upper_starts[step + 1]) |entry| {
                const before = structure.upper_steps[entry];
                const first = structure.lower_starts[before];
                const at_row = std.mem.findScalar(u32, structure.lower_steps[first..structure.lower_starts[before + 1]], row) orelse continue;
                const taken = E.magnitude(E.load(replayed.upper, replayed.at(entry))) * E.magnitude(E.load(replayed.lower, replayed.at(first + at_row)));
                if (size * cancelled_least < taken) break true;
            } else false;
        }

        fn pivotAt(replayed: *const Self, step: usize) f64 {
            return E.magnitude(E.load(replayed.diagonal, replayed.at(step)));
        }

        /// Where the lane's value of `entry` lies in a plane.
        pub inline fn at(replayed: *const Self, entry: usize) usize {
            return laneIndex(entry, replayed.lane, replayed.lane_count);
        }
    };
}
