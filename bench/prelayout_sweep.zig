//! Case: the pre-layout sweep. The small ring's DC operating point at 64
//! supply values from 1.2 V to 2.0 V, one query each; the scheduler gathers
//! them into one lane batch.
//! Cites: build brief 2.5 (win table, pre-layout sweeps), 4.8 (lane
//! gathering), 4.11.
//!
//! Contents:
//! - `pub const name`, `pub const row`, `pub const Size`, `pub const size`, `pub const analysis`
//! - `pub const expected_binding`, `pub const evidence`, `pub const status`
//! - `pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit`
//! - `pub fn points(arena: Allocator, at: Size) Allocator.Error![]const op.Params`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const registry = @import("registry");
const circuits = @import("circuits");
const op = @import("analyses").Module(.op);

/// The name `bench -- <name>` selects.
pub const name = "prelayout_sweep";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Pre-layout sweeps";

/// The ring's stage count and the sweep's point count.
pub const Size = struct { stages: u32, points: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 25, .points = 64 };

/// Its queries are operating points.
pub const analysis = .op;

/// The region the research says binds.
pub const expected_binding: probe.Region = .evaluate;
/// What that expectation rests on.
pub const evidence = "brief 4.11 lists the sweep beside the single circuit; a lane batch runs the single " ++
    "circuit's stages once per batch with the lanes as the inner axis, so it is expected to " ++
    "bind where the single circuit binds: evaluate (brief 2.2, 77-88% on ngspice). Argued, " ++
    "not measured";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The ring, bare.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.ring(gpa, .{ .stages = at.stages });
}

/// The supply at `at.points` values spaced evenly from 1.2 V to 2.0 V.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const op.Params {
    std.debug.assert(at.points >= 2);
    const rows = try arena.alloc(op.Params, at.points);
    const last: f64 = @floatFromInt(at.points - 1);
    for (rows, 0..) |*point, index| {
        const along = @as(f64, @floatFromInt(index)) / last;
        point.* = .{ .source = .from(circuits.ring_supply), .volts = 1.2 + 0.8 * along };
    }
    return rows;
}
