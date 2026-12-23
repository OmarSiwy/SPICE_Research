//! The `core` module: the data every layer speaks. Handles, sized tables, the
//! sparsity pattern and slot map, the lane family, the accuracy option set,
//! precision roles, requirement codes, lever classes and query rows, plus
//! the result boundary that `src/output/` reads. Imports nothing but std.
//! Re-exports only; the files beside it never import this root.
//! Cites: docs/ARCHITECTURE.md sections 2, 4 and 7.
//!
//! Contents:
//! - namespaces: `lanes`, `pattern`, `precision`, `requirements`, `circuit`, `accuracy`, `classes`
//! - handles (`handles.zig`): `Handle`, `index_max`, `UnknownId`, `SlotId`, `CellId`, `QueryId`
//! - tables (`tables.zig`): `Table`, `take`
//! - options (`accuracy.zig`): `Accuracy`
//! - classes (`levers.zig`): `LeverClass`
//! - queries (`queries.zig`): `Query`, `Dependency`
//! - the result boundary (`boundary.zig`, filled by the output builder): `Result`,
//!   `Measured`, `Schema`, `QuerySchema`, `Measure`, `MeasureClause`, `MeasureFunc`,
//!   `MeasureOp`, `MeasureRef`, `Check`, `Variants`, `measure_unset`, `measure_last`,
//!   `measure_no_at`, `query`, `sss`

const std = @import("std");
const handles = @import("handles.zig");
const tables = @import("tables.zig");
const levers = @import("levers.zig");
const queries = @import("queries.zig");
const boundary = @import("boundary.zig");

/// The lane family kernel bodies are generic over, and the batched layout rule.
pub const lanes = @import("lanes.zig");
/// The sparsity pattern and the slot map of pull-style assembly.
pub const pattern = @import("pattern.zig");
/// Precision roles and the float types each may be carried in.
pub const precision = @import("precision.zig");
/// Requirement codes R1 to R11 and the check that a combination meets them.
pub const requirements = @import("requirements.zig");
/// The immutable circuit and its in-memory builder.
pub const circuit = @import("circuit.zig");
/// The accuracy option set and its one validation, `invalidOption`.
pub const accuracy = @import("accuracy.zig");
/// Classes of a circuit as index sets: mesh blocks, strongly connected components.
pub const classes = @import("classes.zig");

pub const Handle = handles.Handle;
pub const index_max = handles.index_max;
pub const UnknownId = handles.UnknownId;
pub const SlotId = handles.SlotId;
pub const CellId = handles.CellId;
pub const QueryId = handles.QueryId;

pub const Table = tables.Table;
pub const take = tables.take;
pub const Accuracy = accuracy.Accuracy;
pub const LeverClass = levers.LeverClass;
pub const Query = queries.Query;
pub const Dependency = queries.Dependency;

pub const Result = boundary.Result;
pub const Measured = boundary.Measured;
pub const Schema = boundary.Schema;
pub const QuerySchema = boundary.QuerySchema;
pub const Measure = boundary.Measure;
pub const MeasureClause = boundary.MeasureClause;
pub const MeasureFunc = boundary.MeasureFunc;
pub const MeasureOp = boundary.MeasureOp;
pub const MeasureRef = boundary.MeasureRef;
pub const Check = boundary.Check;
pub const Variants = boundary.Variants;
pub const measure_unset = boundary.measure_unset;
pub const measure_last = boundary.measure_last;
pub const measure_no_at = boundary.measure_no_at;
pub const query = boundary.query;
pub const sss = boundary.sss;

// ---- tests ----

test {
    _ = handles;
    _ = tables;
    _ = lanes;
    _ = pattern;
    _ = accuracy;
    _ = precision;
    _ = requirements;
    _ = levers;
    _ = queries;
    _ = circuit;
    _ = classes;
    _ = boundary;
}

/// Lab, never to be merged: settings of the held solver from the driver.
pub const lab = struct {
    pub var renew: u32 = 25;
    pub var share: f64 = 1e-5;
};
