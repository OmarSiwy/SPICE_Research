//! Fixture: an analysis file that does not conform. Its `depends` takes no
//! parameter row, so the build must fail naming this file, the declaration
//! and the signature the contract fixes.
//! Cites: docs/ARCHITECTURE.md section 6.2.
//!
//! Contents: `name`, `Params`, `requires`, `default_technique`,
//! `forms_lane_batches`, `family`, `iterations_estimate`, `schema`, `depends`,
//! `evaluations`, `run`.

const std = @import("std");
const core = @import("core");
const registry = @import("registry");

pub const name = "fixture dc";
pub const Params = struct { points: u32 = 1 };
pub const requires: core.requirements.Set = .initMany(&.{.analytic_jacobians});
pub const default_technique = .mna;
pub const forms_lane_batches = true;
pub const family = .operating_point;
pub const iterations_estimate = 1;

pub fn schema(circuit: *const core.circuit.Circuit) core.QuerySchema {
    return .{ .kind = .dc, .columns = circuit.unknown_count, .portless = false };
}

pub fn depends() registry.analysis.Prerequisites {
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
