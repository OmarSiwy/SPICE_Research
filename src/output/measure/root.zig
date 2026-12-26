//! `.meas` evaluation, ported from ngspice 45 com_measure2.c: a deck's
//! cards and a finished result in, the same event counting, linear
//! interpolation and quadrature, printed in the same lines, out. Aggregation
//! only: the files below never import this one.
//! Cites: ngspice 45 com_measure2.c, measure.c; HSPICE [CR .MEASURE].
//!
//! Contents:
//! - `pub const passes`, `pub const print`
//! - `pub const evaluateAll`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
/// The one-sample-at-a-time passes.
pub const passes = @import("passes.zig");
const listing = @import("listing.zig");
const card = @import("card.zig");
const Wave = @import("Wave.zig");

pub const print = listing.print;
pub const evaluateAll = card.evaluateAll;

comptime {
    // passes.zig imports only std, so it restates the core sentinels.
    assert(passes.unset == core.measure_unset);
    assert(passes.last == core.measure_last);
}

test {
    _ = @import("sci.zig");
    _ = @import("column.zig");
    _ = Wave;
    _ = card;
    _ = listing;
    _ = passes;
}
