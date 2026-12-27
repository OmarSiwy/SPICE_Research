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
//!     - `pub fn pivotRatio(replayed: *const Self) f64`
//!     - `pub inline fn at(replayed: *const Self, entry: usize) usize`: an entry's place in a plane.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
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

        /// The largest pivot over the smallest, where the entry of a wanted row that was left counts as a pivot: 1e-16 left for a slope of
        /// 1e-8 in another row makes two pivots of 1e-8, and neither shows how little the row had. One that is nothing changes no row.
        pub fn pivotRatio(replayed: *const Self) f64 {
            var largest: f64 = 0;
            var smallest: f64 = std.math.inf(f64);
            for (0..replayed.structure.n) |step| {
                const pivot = E.magnitude(E.load(replayed.diagonal, replayed.at(step)));
                largest = @max(largest, pivot);
                smallest = @min(smallest, pivot);
            }
            for (replayed.deviations) |deviation| if (deviation.wanted != unwanted) {
                const left = E.magnitude(E.load(replayed.lower, replayed.at(deviation.wanted))) * E.magnitude(E.load(replayed.diagonal, replayed.at(deviation.step)));
                if (left != 0) smallest = @min(smallest, left);
            };
            return largest / smallest;
        }

        /// Where the lane's value of `entry` lies in a plane.
        pub inline fn at(replayed: *const Self, entry: usize) usize {
            return laneIndex(entry, replayed.lane, replayed.lane_count);
        }
    };
}
