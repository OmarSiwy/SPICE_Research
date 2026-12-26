//! The result boundary: the result and measure types that
//! `src/output/` reads, re-exported for `root.zig`. In: the files beside
//! this one that came from ESpice `src/core/` (docs/PROVENANCE.md). Out: one
//! re-export per name `root.zig` reserves, the ten the output layer
//! reads and no other. An analysis fills these types and the output layer
//! writes them (docs/OUTPUT.md).
//! Cites: build brief section 1 ("The output layer is already written").
//!
//! Contents:
//! - `pub const Result` (`result.zig`).
//! - `pub const Measure`, `MeasureAnalysis`, `MeasureClause`, `MeasureFunc`, `MeasureOp`, `MeasureRef`,
//!   `measure_unset`, `measure_last`, `measure_no_at` (`measure_card.zig`).

const result = @import("result.zig");
const measure_card = @import("measure_card.zig");

/// A finished analysis table: what every writer takes.
pub const Result = result.Result;

/// One `.meas` card. This core reads no netlist, so a caller builds it.
pub const Measure = measure_card.Measure;
/// Which analysis a card measures.
pub const MeasureAnalysis = measure_card.MeasureAnalysis;
/// One clause of a card, with ngspice's defaults.
pub const MeasureClause = measure_card.MeasureClause;
/// What a card computes.
pub const MeasureFunc = measure_card.MeasureFunc;
/// One postfix op of a `PARAM=` card or a `par('expr')` waveform.
pub const MeasureOp = measure_card.MeasureOp;
/// A clause value read from earlier cards' results.
pub const MeasureRef = measure_card.MeasureRef;
/// A clause's event count when the card gives none.
pub const measure_unset = measure_card.measure_unset;
/// A clause's event count for `RISE=LAST` and its relatives.
pub const measure_last = measure_card.measure_last;
/// A clause's `AT` when the card gives none.
pub const measure_no_at = measure_card.measure_no_at;

// ---- tests ----

test {
    _ = result;
    _ = measure_card;
}
