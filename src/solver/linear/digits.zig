//! Whether a matrix with a pivot under SPICE's `pivtol` still has digits:
//! the solution of `A x = w` in, the verdict out. `w` holds a share of each
//! row's sum of magnitudes, so `|x|` is Skeel's condition number to a small
//! factor: it is blind to a row's scale, as a factor is, and a singular matrix
//! gives one over what rounding leaves. Every share is positive: the rows of an
//! island sum to nothing as they stand, so none of `w` cancels there. The shares
//! differ, so two equal sources in parallel, whose rows sum to nothing with
//! opposite signs, do not cancel either; they are a function of the row alone,
//! so a matrix has one verdict. Every member that takes such a pivot asks this one question
//! (`sparse_lu`, `dense_lu`), and the others hand such a matrix to `sparse_lu`.
//! Cites: Skeel 1979; Higham, Accuracy and Stability of Numerical
//! Algorithms, 2nd ed., 7.2 and 15.1; docs/DECISIONS.md K26.
//!
//! Contents:
//! - `pub const condition_max`: the most a solution may be.
//! - `pub const none`: no unknown was taken under `pivtol`.
//! - `pub fn share(row: usize) f64`: a row's share, one half to one.
//! - `pub fn stand(largest: f64) bool`: whether a solution this large still has digits.

const std = @import("std");

/// The largest entry `x` may have: four digits of an answer are left there. The least read of an island, whose level is rounding alone, is 4e14; a leak that
/// holds a wire reads more than this too, and is found by what it passes instead (DECISIONS C19).
pub const condition_max = 1e12;

/// In a list of unknowns, one per lane: no pivot was taken under `pivtol`.
pub const none = std.math.maxInt(u32);

/// The factor of row `row`'s sum in `w`, from 1/2 to 1.
pub fn share(row: usize) f64 {
    var generator: std.Random.SplitMix64 = .init(row);
    return 0.5 + 0.5 * @as(f64, @floatFromInt(generator.next() >> 12)) / (1 << 52);
}

/// Whether a solution whose largest entry is `largest` still has digits. False on NaN.
pub fn stand(largest: f64) bool {
    return largest <= condition_max;
}

// ---- tests ----

test share {
    // Oracle: by hand: in the stated range, so that no sum of shares cancels, and no two of a hundred rows alike, as a loop of sources asks.
    for (0..100) |row| {
        const one = share(row);
        try std.testing.expect(one >= 0.5 and one <= 1);
        for (0..row) |other| try std.testing.expect(share(other) != one);
    }
}
