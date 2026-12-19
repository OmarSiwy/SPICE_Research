//! The result boundary: the result, query-schema and measure types that
//! `src/output/` reads, re-exported for `root.zig`. In: the files beside
//! this one that came from ESpice `src/core/` (docs/PROVENANCE.md). Out: one
//! re-export per name `root.zig` reserves, the sixteen the output layer
//! reads and no other. An analysis fills these types and the output layer
//! writes them (docs/OUTPUT.md).
//! Cites: build brief section 1 ("The output layer is already written").
//!
//! Contents:
//! - `pub const query` (`query.zig`): the namespace of `Kind`, the analysis tag.
//! - `pub const sss` (`sss.zig`): scaled-sigma sampling, `Estimate`, `Error`, `sigmaOf`, `fit`.
//! - `pub const Result`, `Measured`, `Schema`, `QuerySchema` (`result.zig`).
//! - `pub const Measure`, `MeasureClause`, `MeasureFunc`, `MeasureOp`, `MeasureRef`, `Check`,
//!   `measure_unset`, `measure_last`, `measure_no_at` (`measure_card.zig`).
//! - `pub const Variants` (`variants.zig`).

const result = @import("result.zig");
const measure_card = @import("measure_card.zig");
const variants = @import("variants.zig");

/// `query.Kind` says which analysis made a result, a schema or a `.meas` card.
pub const query = @import("query.zig");
/// Scaled-sigma sampling: the failure-rate estimate a `.meas` listing prints.
pub const sss = @import("sss.zig");

/// A finished analysis table: what every writer takes.
pub const Result = result.Result;
/// What one `.meas` card found while its run streamed, in place of columns.
pub const Measured = result.Measured;
/// A result's column layout, known before any sample exists.
pub const Schema = result.Schema;
/// What a query will publish, known before it runs.
pub const QuerySchema = result.QuerySchema;

/// One `.meas` card. This core reads no netlist, so a caller builds it.
pub const Measure = measure_card.Measure;
/// One clause of a card, with ngspice's defaults.
pub const MeasureClause = measure_card.MeasureClause;
/// What a card computes.
pub const MeasureFunc = measure_card.MeasureFunc;
/// One postfix op of a `PARAM=` card or a `par('expr')` waveform.
pub const MeasureOp = measure_card.MeasureOp;
/// A clause value read from earlier cards' results.
pub const MeasureRef = measure_card.MeasureRef;
/// What a violation-counting card tests.
pub const Check = measure_card.Check;
/// A clause's event count when the card gives none.
pub const measure_unset = measure_card.measure_unset;
/// A clause's event count for `RISE=LAST` and its relatives.
pub const measure_last = measure_card.measure_last;
/// A clause's `AT` when the card gives none.
pub const measure_no_at = measure_card.measure_no_at;

/// The sweep, `.alter` and Monte Carlo rows a result's JSON can name.
pub const Variants = variants.Variants;

// ---- tests ----

test {
    _ = query;
    _ = sss;
    _ = @import("normal.zig");
    _ = result;
    _ = measure_card;
    _ = variants;
}
