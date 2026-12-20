//! The accuracy option set: SPICE's own tolerances and limits and nothing
//! else. The core has no accuracy number of its own on the reference path; a
//! path that needs one derives it from these and logs it in the plan
//! (docs/DECISIONS.md, decision 6.1).
//! Cites: ngspice 44 manual 11.1.2 and 11.1.4 through the `spice-engine`
//! skill's table of defaults, and ngspice 45.2 `cktntask.c` (`gminfactor`);
//! field docs after ESpice `src/core/numerics.zig` `Tolerances`
//! (docs/PROVENANCE.md).
//!
//! Contents:
//! - `pub const Accuracy = struct`: one copy per query, defaults as ngspice.
//! - `pub const Option = std.meta.FieldEnum(Accuracy)`: one tag per option.
//! - `pub fn invalidOption(accuracy: Accuracy) ?Option`: the first option outside its range.

const std = @import("std");
const assert = std.debug.assert;

/// SPICE's accuracy options, with ngspice's defaults. Plain data: every
/// combination that `invalidOption` accepts is one a solver can run on.
pub const Accuracy = struct {
    /// Relative part of every acceptance test, dimensionless.
    reltol: f64 = 1e-3,
    /// Absolute current tolerance of the Newton test and the truncation-error floor, in amperes.
    abstol: f64 = 1e-12,
    /// Absolute node-voltage tolerance of the Newton test, in volts.
    vntol: f64 = 1e-6,
    /// Charge floor of the truncation-error test, in coulombs.
    chgtol: f64 = 1e-14,
    /// Factor by which the truncation-error estimate is assumed to overshoot.
    trtol: f64 = 7.0,
    /// Minimum junction conductance, in siemens.
    gmin: f64 = 1e-12,
    /// Relative pivot threshold: a diagonal is kept while it is at least this share of its column.
    pivrel: f64 = 1e-3,
    /// Absolute pivot threshold: a smaller pivot is a singular matrix.
    pivtol: f64 = 1e-13,
    /// Newton iteration limit of a DC operating point.
    itl1: u16 = 100,
    /// Newton iteration limit of one DC sweep point or homotopy rung.
    itl2: u16 = 50,
    /// Newton iteration limit of one transient time point.
    itl4: u16 = 10,
    /// Gmin stepping of an operating point that plain Newton does not
    /// settle: 0 skips it, 1 is ngspice's dynamic stepping, more is the
    /// fixed spice3 ladder of that many rungs.
    gminsteps: u16 = 1,
    /// Source stepping after gmin stepping: 0 skips it, 1 is Gillespie's
    /// adaptive stepping, more is the fixed spice3 ladder of that many rungs.
    srcsteps: u16 = 1,
    /// The largest factor a gmin rung divides the diagonal conductance by, dimensionless.
    gminfactor: f64 = 10.0,
};

/// One tag per accuracy option, for naming the option a caller got wrong.
pub const Option = std.meta.FieldEnum(Accuracy);

/// Returns the first option of `accuracy` that no solver can run on, in
/// declaration order, or null when the set is usable. A tolerance must be
/// finite and positive, `reltol` and `pivrel` below 1, an iteration limit
/// at least 1, and `gminfactor` finite and above 1; any step count is
/// usable. This is the one validation of a user's option set;
/// past it the ranges are preconditions.
pub fn invalidOption(accuracy: Accuracy) ?Option {
    inline for (comptime std.enums.values(Option)) |option| {
        const value = @field(accuracy, @tagName(option));
        const valid = switch (option) {
            .reltol, .pivrel => std.math.isFinite(value) and value > 0 and value < 1,
            .abstol, .vntol, .chgtol, .trtol, .gmin, .pivtol => std.math.isFinite(value) and value > 0,
            .itl1, .itl2, .itl4 => value >= 1,
            .gminsteps, .srcsteps => true,
            .gminfactor => std.math.isFinite(value) and value > 1,
        };
        if (!valid) return option;
    }
    return null;
}

// ---- tests ----

test "the defaults are ngspice's" {
    // Oracle: the defaults table of the spice-engine skill (probed from ngspice 44.2), typed here
    // once; `gminfactor` from ngspice 45.2's `cktntask.c` (`TSKgminFactor = 10`).
    const defaults: Accuracy = .{};
    try std.testing.expectEqual(@as(f64, 1e-3), defaults.reltol);
    try std.testing.expectEqual(@as(f64, 1e-12), defaults.abstol);
    try std.testing.expectEqual(@as(f64, 1e-6), defaults.vntol);
    try std.testing.expectEqual(@as(f64, 1e-14), defaults.chgtol);
    try std.testing.expectEqual(@as(f64, 7), defaults.trtol);
    try std.testing.expectEqual(@as(f64, 1e-12), defaults.gmin);
    try std.testing.expectEqual(@as(f64, 1e-3), defaults.pivrel);
    try std.testing.expectEqual(@as(f64, 1e-13), defaults.pivtol);
    try std.testing.expectEqual(@as(u16, 100), defaults.itl1);
    try std.testing.expectEqual(@as(u16, 50), defaults.itl2);
    try std.testing.expectEqual(@as(u16, 10), defaults.itl4);
    try std.testing.expectEqual(@as(u16, 1), defaults.gminsteps);
    try std.testing.expectEqual(@as(u16, 1), defaults.srcsteps);
    try std.testing.expectEqual(@as(f64, 10), defaults.gminfactor);
    try std.testing.expectEqual(@as(?Option, null), invalidOption(defaults));
}

test invalidOption {
    // Oracle: a table of hand-picked option sets and the option each one breaks.
    const cases = [_]struct { accuracy: Accuracy, expected: ?Option }{
        .{ .accuracy = .{ .reltol = 0 }, .expected = .reltol },
        .{ .accuracy = .{ .reltol = 1 }, .expected = .reltol },
        .{ .accuracy = .{ .abstol = -1e-12 }, .expected = .abstol },
        .{ .accuracy = .{ .vntol = std.math.nan(f64) }, .expected = .vntol },
        .{ .accuracy = .{ .chgtol = std.math.inf(f64) }, .expected = .chgtol },
        .{ .accuracy = .{ .pivrel = 2 }, .expected = .pivrel },
        .{ .accuracy = .{ .itl4 = 0 }, .expected = .itl4 },
        .{ .accuracy = .{ .gmin = 0, .itl1 = 0 }, .expected = .gmin },
        .{ .accuracy = .{ .gminfactor = 1 }, .expected = .gminfactor },
        .{ .accuracy = .{ .gminfactor = std.math.inf(f64) }, .expected = .gminfactor },
        .{ .accuracy = .{ .gminsteps = 0, .srcsteps = 0 }, .expected = null },
        .{ .accuracy = .{ .reltol = 1e-6, .itl1 = 500 }, .expected = null },
    };
    for (cases) |case| try std.testing.expectEqual(case.expected, invalidOption(case.accuracy));
}
