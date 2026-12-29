//! `.meas` evaluation, ported from ngspice 45 com_measure2.c: a deck's
//! cards and a finished result in, the same event counting, linear
//! interpolation and quadrature, printed in the same lines, out. Aggregation
//! only: the files below never import this one.
//! Cites: ngspice 45 com_measure2.c, measure.c; HSPICE [CR .MEASURE].
//!
//! Contents:
//! - `pub const print`
//! - `pub const evaluateAll`
//! - `pub const rowsRead`

const listing = @import("listing.zig");
const card = @import("card.zig");
const rows = @import("rows.zig");
const Wave = @import("Wave.zig");

pub const print = listing.print;
pub const evaluateAll = card.evaluateAll;
pub const rowsRead = rows.rowsRead;

// ---- tests ----

test {
    _ = @import("sci.zig");
    _ = @import("column.zig");
    _ = Wave;
    _ = card;
    _ = listing;
    _ = @import("passes.zig");
    _ = rows;
}
