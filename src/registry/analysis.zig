//! The contract of an analysis file (`src/analysis/<name>.zig`): what it
//! must declare, and the row the registry keeps of it.
//! Cites: build brief 4.5 ("Analysis contract"); docs/ARCHITECTURE.md
//! section 6.2.
//!
//! Contents:
//! - `pub const required`: the declarations every analysis file has.
//! - `pub const Prerequisites = struct`: the queries one row needs run first, at most `max`.
//! - `pub fn Entry(comptime Technique: type) type`: the registry's row of one analysis.
//! - `pub fn entry(comptime M: type, comptime path: []const u8, comptime Technique: type) Entry(Technique)`

const std = @import("std");
const core = @import("core");
const conform = @import("conform.zig");

/// The queries one row of an analysis needs run first, as its `depends`
/// returns them: each names an analysis as its file is named and a row of
/// that analysis's parameter table. An analysis file cannot name another
/// one's registry tag (the registry is generated from the files), so the
/// spine resolves the name and hands the scheduler the (tag, row) pairs.
pub const Prerequisites = struct {
    /// The most queries one row may need first.
    pub const max = 4;
    analyses: [max][]const u8 = @splat(""),
    params: [max]u32 = @splat(0),
    count: u8 = 0,
};

/// The declarations every analysis file has. `run` is checked for presence
/// and kind only: it is generic over the technique the plan names, so it
/// has no one type. Every other function's type is fixed here, from the
/// file's own `Params`.
pub const required = [_]conform.Required{
    .{ .name = "name", .signature = "pub const name: []const u8", .shape = .text },
    .{ .name = "Params", .signature = "pub const Params: type", .shape = .type_declaration },
    .{ .name = "schema", .signature = "pub fn schema(circuit: *const core.circuit.Circuit) core.QuerySchema", .shape = .{ .signature = Schema } },
    .{ .name = "requires", .signature = "pub const requires: core.requirements.Set", .shape = .{ .exactly = core.requirements.Set } },
    .{ .name = "default_technique", .signature = "pub const default_technique = .<file in src/technique>", .shape = .link },
    .{ .name = "forms_lane_batches", .signature = "pub const forms_lane_batches: bool", .shape = .flag },
    .{ .name = "family", .signature = "pub const family = .<tag of plan.Family>", .shape = .literal },
    .{ .name = "iterations_estimate", .signature = "pub const iterations_estimate: u32", .shape = .count },
    .{ .name = "depends", .signature = "pub fn depends(params: Params) registry.analysis.Prerequisites", .shape = .{ .signature = Depends } },
    .{ .name = "evaluations", .signature = "pub fn evaluations(params: Params, circuit: *const core.circuit.Circuit) u64", .shape = .{ .signature = Evaluations } },
    .{ .name = "run", .signature = "pub fn run", .shape = .function },
};

/// The registry's row of one analysis: the plain data a scheduler and a
/// planner read without instantiating the analysis. `Technique` is the tag
/// enum of the technique registry.
pub fn Entry(comptime Technique: type) type {
    return struct {
        name: []const u8,
        requires: core.requirements.Set,
        default_technique: Technique,
        forms_lane_batches: bool,
    };
}

/// Checks the file at `path` against `required` and returns its row. A file
/// that does not conform fails the build with a message naming `path`.
pub fn entry(comptime M: type, comptime path: []const u8, comptime Technique: type) Entry(Technique) {
    comptime conform.conform(M, path, &required, Technique);
    return .{
        .name = M.name,
        .requires = M.requires,
        .default_technique = conform.linkedTag(Technique, M.default_technique),
        .forms_lane_batches = M.forms_lane_batches,
    };
}

// ---- private ----

/// The type of `schema`: what a query of the analysis publishes on a circuit.
fn Schema(comptime M: type) type {
    _ = M;
    return fn (circuit: *const core.circuit.Circuit) core.QuerySchema;
}

/// The type of `depends`: the queries one parameter row needs run first.
fn Depends(comptime M: type) type {
    return fn (params: M.Params) Prerequisites;
}

/// The type of `evaluations`: the planner's estimate of one row's device evaluations on a circuit.
fn Evaluations(comptime M: type) type {
    return fn (params: M.Params, circuit: *const core.circuit.Circuit) u64;
}
