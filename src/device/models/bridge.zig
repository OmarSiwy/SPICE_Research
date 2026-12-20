//! The analog-digital bridge of the digital primitives, as plain device
//! arithmetic: an input voltage and a threshold in, a logic bit (0 or 1)
//! out; a committed bit and the card's levels in, the output row's current
//! and charge out. A bit lives in a device's committed `State` and changes
//! only in its `accept`, so a stage point or a rejected step never moves an
//! output. Out, the bridge is a level behind a drive conductance with a
//! capacitance at the pin: every edge is the exponential of that RC, its
//! time constant `capacitance / conductance` the edge's shape.
//! Cites: build brief 4.4 ("Digital blocks use the same arrays") and 4.7
//! ("thresholds in, drive strength and edge shapes out" through the bridge
//! stamps); docs/DEVICE_INTERFACE.md section 6 (a level through a
//! conductance, stamped inside Newton like any other).
//!
//! Contents:
//! - `pub inline fn bit(comptime F: type, volts: F.V, threshold: f64) F.V`: 1 above the threshold, else 0.
//! - `pub inline fn level(comptime F: type, value: F.V, low: f64, high: f64) F.V`: a bit's output level.

/// 1 where `volts` is above `threshold`, else 0 (NaN reads 0), per lane.
pub inline fn bit(comptime F: type, volts: F.V, threshold: f64) F.V {
    return F.select(F.cmp(.gt, volts, F.splat(threshold)), F.splat(1), F.splat(0));
}

/// The output level of bit `value`: `high` for 1, `low` for 0, per lane.
pub inline fn level(comptime F: type, value: F.V, low: f64, high: f64) F.V {
    return F.splat(low) + value * F.splat(high - low);
}
