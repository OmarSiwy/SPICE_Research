//! Fixture: an analysis file that does not conform. Its default technique names
//! no file of the linked registry, so the build must fail naming this file.
//! Cites: docs/ARCHITECTURE.md section 6.2.
//!
//! Contents: `name`, `Params`, `requires`, `default_technique`,
//! `forms_lane_batches`, `family`, `iterations_estimate`, `schema`, `depends`,
//! `evaluations`, `run`.

const std = @import("std");
const core = @import("core");
const registry = @import("registry");

pub const name = "fixture tran";
pub const Params = struct { points: u32 = 1 };
pub const requires: core.requirements.Set = .initMany(&.{ .fq_split, .complex_solves });
pub const default_technique = .tableau;
pub const forms_lane_batches = false;
pub const family = .operating_point;
pub const iterations_estimate = 1;

pub fn schema(circuit: *const core.circuit.Circuit) core.QuerySchema {
    return .{ .kind = .op, .columns = circuit.unknown_count, .portless = false };
}

pub fn depends(params: Params) registry.analysis.Prerequisites {
    _ = params;
    return .{};
}

pub fn evaluations(params: Params, circuit: *const core.circuit.Circuit) u64 {
    _ = circuit;
    return params.points;
}

/// What the spine calls once per lane batch. No body: the fixture is checked, never run.
pub fn run(
    comptime technique: @import("fixture_techniques").Tag,
    gpa: std.mem.Allocator,
    context: anytype,
    lanes: registry.analysis.Lanes,
    table: []const Params,
    outcome: registry.analysis.Outcome,
) std.mem.Allocator.Error!void {
    _ = .{ technique, gpa, context, lanes, table, outcome };
}
