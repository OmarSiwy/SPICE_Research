//! A parsed `.meas` card: what it computes over which result, its clauses
//! with ngspice's defaults. Plain data, filled by the frontend and evaluated
//! by the output layer.
//! Cites: ngspice com_measure2.c (`MeasureClause` defaults, :1389 for VAL);
//! HSPICE [CR .MEASURE].
//!
//! Contents:
//! - `pub const MeasureAnalysis = enum(u8) { ac, dc, tran, noise, dcmatch, acmatch }`
//! - `pub const MeasureFunc = enum(u8)`
//! - `pub const MeasureOp = union(enum)`
//! - `pub const MeasureCall = struct`
//! - `pub const MeasureVector = struct`
//! - `pub const measure_stack`
//! - `pub const MeasureRef = struct`, `MeasureRef.Field = enum(u8)`
//! - `pub const measure_unset: i32`, `pub const measure_last: i32`, `pub const measure_no_at: f64`
//! - `pub const MeasureClause = struct`
//! - `pub const Measure = struct`

const std = @import("std");

/// The analyses a card can measure; each has its own scale and window rules.
pub const MeasureAnalysis = enum(u8) { ac, dc, tran, noise, dcmatch, acmatch };

/// What a `.meas` card computes, after ngspice com_measure2.c, plus the
/// HSPICE forms `deriv` and `param` (an expression over other results).
pub const MeasureFunc = enum(u8) { trig_targ, find, when, avg, min, max, min_at, max_at, pp, rms, integ, deriv, param };

/// One postfix op of a `PARAM=` measure or a `par('expr')` waveform: a
/// constant, the result of the `measure`-th card, a result vector by label
/// (`v(out)`, `i(v1)`; waveforms only), one of four operations on the two values before it, or a call on what stands there.
pub const MeasureOp = union(enum) { num: f64, measure: u32, vector: MeasureVector, add, sub, mul, div, call: MeasureCall };

/// What a formula computes with the last `takes` values, one or more: whoever read it knows the function, and the output layer no name.
pub const MeasureCall = struct { of: *const fn (given: []const f64) f64, takes: u8 };

/// The most values that wait for a call in a formula.
pub const measure_stack = 32;

/// A vector of a formula by its label, less `minus` where that names one: the difference is taken before the part of a
/// small signal is. `part` is a `MeasureClause.vectype`, 0 for the clause's own. An empty `name` is ground.
pub const MeasureVector = struct { name: []const u8, minus: []const u8 = "", part: u8 = 0 };

/// A clause value HSPICE lets name earlier `.meas` results (`FROM=t10`,
/// `TD='tr+1n'`): `expr` is evaluated over them before the clause runs and
/// overrides `field`.
pub const MeasureRef = struct {
    field: Field,
    expr: []const MeasureOp,

    /// The `MeasureClause` field the evaluated expression replaces.
    pub const Field = enum(u8) { val, td, from, to, at };
};

/// Event count not given (ngspice MEASURE_DEFAULT).
pub const measure_unset: i32 = -1;
/// `RISE=LAST` and friends (ngspice MEASURE_LAST_TRANSITION).
pub const measure_last: i32 = -2;
/// `AT` not given.
pub const measure_no_at: f64 = 1e99;

/// One clause of a `.meas` card: ngspice's `struct measure`, with its
/// defaults. For `.meas dc`, `from`/`to` default to -1e99/1e99.
pub const MeasureClause = struct {
    /// Result variable name as the result labels it (`v(out)`).
    vec: []const u8 = "",
    /// Right side of `WHEN vec=vec2`; empty when the level is `val`.
    vec2: []const u8 = "",
    /// `par('expr')` waveforms standing in for `vec` and `vec2`, sample by
    /// sample; empty for a plain vector.
    ops: []const MeasureOp = &.{},
    ops2: []const MeasureOp = &.{},
    /// Values read from earlier results, applied before the clause runs.
    refs: []const MeasureRef = &.{},
    /// How an AC value is read: `m`, `p` (radians), `r`, `i`, `d` from
    /// `vm(..)` and the like, `g` (degrees) from `vg(..)`, 0 for the real part.
    vectype: u8 = 0,
    /// The level to cross; ngspice's unset m_val is 1e99 (com_measure2.c:1389),
    /// so a TRIG or TARG without VAL never fires.
    val: f64 = 1e99,
    rise: i32 = measure_unset,
    fall: i32 = measure_unset,
    cross: i32 = measure_unset,
    td: f64 = 0,
    from: f64 = 0,
    to: f64 = 0,
    at: f64 = measure_no_at,
};

/// A parsed `.meas` card. Its slices borrow from the arena the deck was
/// parsed into.
pub const Measure = struct {
    /// The results it is evaluated over.
    analysis: MeasureAnalysis,
    name: []const u8,
    func: MeasureFunc,
    /// TRIG, FIND's vector, WHEN's condition, or the vector a window
    /// function (AVG, MIN, RMS, ...) reads.
    first: MeasureClause,
    /// TARG, or FIND's WHEN clause.
    second: MeasureClause = .{},
    /// The expression of a `param` card.
    expr: []const MeasureOp = &.{},
};

// ---- tests ----

test "an unset measure level is ngspice's 1e99" {
    // com_measure2.c:1389 m_val = 1e99: a TRIG without VAL never fires (#28).
    const c: MeasureClause = .{};
    try std.testing.expectEqual(@as(f64, 1e99), c.val);
}
