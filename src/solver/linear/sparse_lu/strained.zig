//! A lane whose matrix has no pivot above `pivtol` in some column, but
//! digits all the same: a floating transistor body, a row of 1e-16 S beside
//! rows of 1e-3. One lane's slot values in; its factor without that floor
//! out, or none where the digits are gone (`digits.zig`), and the unknown
//! the smallest pivot was taken for. Such a lane is replayed alone with no
//! floor and asked for its digits after every replay, at one solve.
//! Cites: ngspice 45.2 `spfactor.c` (`SearchEntireMatrix`: the largest entry
//! left, with a warning, where none passes the threshold); docs/DECISIONS.md K26.
//!
//! Contents:
//! - `pub fn factor(gpa: Allocator, ordered: *const Symbolic, values: anytype, lane: u32, lane_count: u32, pivoting: pivot.Pivoting) Allocator.Error!?pivot.Factor(element.kindOf(@TypeOf(values)))`
//! - `pub fn stands(own: anytype) bool`
//! - `pub fn unknownUnder(own: anytype, absolute: f64) u32`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const digits = @import("../digits.zig");
const element = @import("element.zig");
const pivot = @import("pivot.zig");
const replay = @import("replay.zig");
const Symbolic = @import("symbolic.zig").Symbolic;
const Alone = core.lanes.Lanes(f64, 1);

/// A fresh factor of lane `lane` of `values` with no floor under its pivots,
/// or null where some column has nothing left or the matrix no digits. The
/// caller owns it. Errors: `OutOfMemory`. Asserts what `pivot.factor` does.
pub fn factor(gpa: Allocator, ordered: *const Symbolic, values: anytype, lane: u32, lane_count: u32, pivoting: pivot.Pivoting) Allocator.Error!?pivot.Factor(element.kindOf(@TypeOf(values))) {
    if (pivoting.absolute == 0) return null; // the caller's own floor was none
    var fresh = pivot.factor(gpa, ordered, values, lane, lane_count, .{ .relative = pivoting.relative, .absolute = 0 }, null) catch |err| switch (err) {
        error.Singular => return null,
        error.OutOfMemory => return error.OutOfMemory,
    };
    const One = element.Of(Alone, @TypeOf(fresh.values));
    const From = element.Of(Alone, @TypeOf(values));
    for (0..fresh.symbolic.step_of_slot.len) |slot| One.store(fresh.values, slot, From.load(values, laneIndex(slot, lane, lane_count)));
    if (stands(&fresh)) return fresh;
    fresh.deinit(gpa);
    return null;
}

/// Whether the matrix `own.values` holds, whose factor `own` is, still has
/// digits. Uses the factor's scratch.
pub fn stands(own: anytype) bool {
    const One = element.Of(Alone, @TypeOf(own.work));
    const n: usize = own.symbolic.n;
    const work = element.range(own.work, 0, n);
    const x = element.range(own.work, n, 2 * n);
    // Each step's row's sum of magnitudes, then the rows' right-hand side.
    for (0..n) |step| One.store(work, step, One.zero());
    for (own.symbolic.step_of_slot, 0..) |step, slot| {
        One.store(work, step, One.add(One.load(work, step), real(One, One.magnitude(One.load(own.values, slot)))));
    }
    for (0..n) |row| {
        const sum = One.magnitude(One.load(work, own.symbolic.step_of_row[row]));
        One.store(x, row, real(One, sum * digits.share(row)));
    }
    const planes = .{ .lower = own.lower, .upper = own.upper, .diagonal = own.diagonal, .work = work };
    replay.solveLanes(Alone, &own.symbolic, planes, x, n, 1, 0);
    var largest: f64 = 0;
    for (0..n) |row| {
        const size = One.magnitude(One.load(x, row));
        if (!digits.stand(size)) return false;
        largest = @max(largest, size);
    }
    assert(digits.stand(largest));
    return true;
}

/// The unknown whose pivot in `own` is the smallest, if it is at or under
/// `absolute`; `digits.none` where every pivot is above.
pub fn unknownUnder(own: anytype, absolute: f64) u32 {
    const One = element.Of(Alone, @TypeOf(own.diagonal));
    var smallest: f64 = std.math.inf(f64);
    var at: usize = 0;
    for (0..own.symbolic.n) |step| {
        const size = One.magnitude(One.load(own.diagonal, step));
        if (size < smallest) {
            smallest = size;
            at = step;
        }
    }
    return if (smallest <= absolute) own.symbolic.column_of_step[at] else digits.none;
}

// ---- private ----

/// `value` as an element.
fn real(comptime One: type, value: f64) One.V {
    return if (One.kind == .real) value else .{ .re = value, .im = 0 };
}
