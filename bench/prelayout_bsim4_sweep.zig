//! Case: a pre-layout sweep with BSIM4. The 50-stage CMOS chain of
//! `prelayout_bsim4_small` at 64 supply values from 1.0 V to 1.2 V, one
//! lane each.
//! Cites: build brief 2.5 (win table, pre-layout sweeps), 4.11;
//! docs/DECISIONS.md M7.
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
const cards = @import("bench_cards");

/// The name `bench -- <name>` selects.
pub const name = "prelayout_bsim4_sweep";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Pre-layout sweeps";

/// The chain's stage count and the sweep's point count.
pub const Size = struct { stages: u32, points: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 50, .points = 64 };

/// Its queries are operating points.
pub const analysis = .op;

/// The region the research says binds.
pub const expected_binding: probe.Region = .evaluate;
/// What that expectation rests on.
pub const evidence = "brief 4.11 lists the sweep beside the single circuit; a lane batch runs the single " ++
    "circuit's evaluation once per lane, and BSIM4 evaluation dominates the single circuit (brief 2.2)";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The chain, bare, its input at 0 V.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.cmosChain(gpa, .bsim4va, .{ .stages = at.stages, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters });
}

/// The supply at `at.points` values spaced evenly from 1.0 V to 1.2 V.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const op.Params {
    std.debug.assert(at.points >= 2);
    const rows = try arena.alloc(op.Params, at.points);
    const last: f64 = @floatFromInt(at.points - 1);
    for (rows, 0..) |*point, index| {
        const along = @as(f64, @floatFromInt(index)) / last;
        point.* = .{ .source = .from(0), .volts = 1.0 + 0.2 * along };
    }
    return rows;
}
