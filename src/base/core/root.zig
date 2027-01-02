//! The `core` module: the data every layer speaks. Handles, sized tables, the
//! sparsity pattern and slot map, the lane family, the accuracy option set,
//! precision roles, requirement codes, lever classes and query rows, plus
//! the result boundary that `src/text/output/` reads. Imports nothing but std.
//! Re-exports only; the files beside it never import this root.
//! Cites: docs/ARCHITECTURE.md sections 2, 4 and 7.
//!
//! Contents:
//! - namespaces: `lanes`, `pattern`, `precision`, `requirements`, `circuit`, `accuracy`, `classes`, `quotient`
//! - handles (`handles.zig`): `Handle`, `index_max`, `UnknownId`, `SlotId`, `CellId`, `QueryId`
//! - tables (`tables.zig`): `Table`, `take`
//! - options (`accuracy.zig`): `Accuracy`
//! - classes (`levers.zig`): `LeverClass`
//! - queries (`queries.zig`): `Query`, `Dependency`
//! - what the machine has free (`free.zig`): `freeMemory`; numbers that are too many for it, on a disk (`spool.zig`): `Spool`, `Stream`
//! - the result boundary (`result.zig`, `measure_card.zig`): `Result`, `Measure`, `MeasureAnalysis`,
//!   `MeasureCall`, `MeasureClause`, `MeasureFunc`, `MeasureOp`, `MeasureRef`, `MeasureVector`, `measure_stack`, `measure_unset`, `measure_last`,
//!   `measure_no_at`

const std = @import("std");
const handles = @import("handles.zig");
const tables = @import("tables.zig");
const levers = @import("levers.zig");
const queries = @import("queries.zig");
const result = @import("result.zig");
const measure_card = @import("measure_card.zig");
const free = @import("free.zig");
const spool = @import("spool.zig");

/// The lane family kernel bodies are generic over, and the batched layout rule.
pub const lanes = @import("lanes.zig");
/// The sparsity pattern and the slot map of pull-style assembly.
pub const pattern = @import("pattern.zig");
/// The float types a plan may pick for a preconditioner.
pub const precision = @import("precision.zig");
/// Requirement codes R1 to R11 and the check that a combination meets them.
pub const requirements = @import("requirements.zig");
/// The immutable circuit and its in-memory builder.
pub const circuit = @import("circuit.zig");
/// The accuracy option set and its one validation, `invalidOption`.
pub const accuracy = @import("accuracy.zig");
/// Classes of a circuit as index sets: mesh blocks, strongly connected components.
pub const classes = @import("classes.zig");
/// A smaller circuit with one node for each class of nodes.
pub const quotient = @import("quotient.zig");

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

pub const freeMemory = free.freeMemory;
pub const Spool = spool.Spool;
pub const Stream = spool.Stream;

pub const Result = result.Result;
pub const Measure = measure_card.Measure;
pub const MeasureAnalysis = measure_card.MeasureAnalysis;
pub const MeasureClause = measure_card.MeasureClause;
pub const MeasureFunc = measure_card.MeasureFunc;
pub const MeasureOp = measure_card.MeasureOp;
pub const MeasureCall = measure_card.MeasureCall;
pub const MeasureVector = measure_card.MeasureVector;
pub const measure_stack = measure_card.measure_stack;
pub const MeasureRef = measure_card.MeasureRef;
pub const measure_unset = measure_card.measure_unset;
pub const measure_last = measure_card.measure_last;
pub const measure_no_at = measure_card.measure_no_at;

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
    _ = quotient;
    _ = result;
    _ = measure_card;
    _ = free;
    _ = spool;
}
