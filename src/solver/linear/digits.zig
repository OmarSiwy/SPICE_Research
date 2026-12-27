//! Whether a matrix with a pivot under SPICE's `pivtol` still has digits:
//! the solution of `A x = w` in, the verdict out. `w` holds each row's sum of
//! magnitudes under a sign and a share of the row's own, so `|x|` is Skeel's
//! condition number to a small factor: it is blind to a row's scale, as a
//! factor is, and a singular matrix gives one over what rounding leaves. The
//! signs keep a null vector of rows, two equal sources in parallel, from
//! cancelling in `w`; they are a function of the row alone, so a matrix has
//! one verdict. Every member that takes such a pivot asks this one question
//! (`sparse_lu`, `dense_lu`), and the others hand such a matrix to `sparse_lu`.
//! Cites: Skeel 1979; Higham, Accuracy and Stability of Numerical
//! Algorithms, 2nd ed., 7.2 and 15.1; docs/DECISIONS.md K26.
//!
//! Contents:
//! - `pub const condition_max`: the most a solution may be.
//! - `pub const none`: no unknown was taken under `pivtol`.
//! - `pub fn share(row: usize) f64`: a row's sign and share, one half to one in size.
//! - `pub fn stand(largest: f64) bool`: whether a solution this large still has digits.

const std = @import("std");

/// The largest entry `x` may have. Rounding leaves a singular matrix of `n`
/// unknowns at 1 / (n eps) at the least, 4e12 at a thousand; four digits of
/// an answer are what 1e12 leaves.
pub const condition_max = 1e12;

/// In a list of unknowns, one per lane: no pivot was taken under `pivtol`.
pub const none = std.math.maxInt(u32);

/// The factor of row `row`'s sum in `w`: a sign, and a size from 1/2 to 1.
pub fn share(row: usize) f64 {
    var generator: std.Random.SplitMix64 = .init(row);
    const bits = generator.next();
    const size = 0.5 + 0.5 * @as(f64, @floatFromInt(bits >> 12)) / (1 << 52);
    return if (bits & 1 == 0) size else -size;
}

/// Whether a solution whose largest entry is `largest` still has digits. False on NaN.
pub fn stand(largest: f64) bool {
    return largest <= condition_max;
}

// ---- tests ----

test share {
    // Oracle: by hand: every size is in the stated range, and both signs come in a hundred rows.
    var negative: u32 = 0;
    for (0..100) |row| {
        const one = share(row);
        try std.testing.expect(@abs(one) >= 0.5 and @abs(one) <= 1);
        negative += @intFromBool(one < 0);
    }
    try std.testing.expect(negative > 20 and negative < 80);
}
