//! The parameter tables of a session: the analyses of the registry in; one
//! struct type with a table per analysis, the field named as the analysis
//! is, out. Registering an analysis adds its field.
//! Cites: docs/ARCHITECTURE.md section 3 (a query is an analysis and a row
//! of its parameters).
//!
//! Contents:
//! - `pub const Parameters`: one parameter table per analysis, by name.

const std = @import("std");
const analyses = @import("analyses");

/// One parameter table per analysis, the field named as the analysis is:
/// `.{ .op = &points }`; a table not named is empty. A query's `params` is
/// a row of its analysis's table.
pub const Parameters = @Struct(.auto, null, &analysisNames(), &parameterTables(), &emptyTables());

/// The analyses of the registry, counted.
const analysis_count = std.enums.values(analyses.Tag).len;

// ---- private ----

/// The names of the analyses, in tag order.
fn analysisNames() [analysis_count][]const u8 {
    var list: [analysis_count][]const u8 = undefined;
    for (std.enums.values(analyses.Tag), &list) |tag, *name| name.* = @tagName(tag);
    return list;
}

/// An empty table as every field's default, in tag order.
fn emptyTables() [analysis_count]std.lang.Type.Struct.FieldAttributes {
    var list: [analysis_count]std.lang.Type.Struct.FieldAttributes = undefined;
    for (std.enums.values(analyses.Tag), &list) |tag, *attributes| {
        const empty: []const analyses.Module(tag).Params = &.{};
        attributes.* = .{ .default_value_ptr = @ptrCast(&empty) };
    }
    return list;
}

/// Each analysis's parameter table type, in tag order.
fn parameterTables() [analysis_count]type {
    var list: [analysis_count]type = undefined;
    for (std.enums.values(analyses.Tag), &list) |tag, *table| table.* = []const analyses.Module(tag).Params;
    return list;
}
