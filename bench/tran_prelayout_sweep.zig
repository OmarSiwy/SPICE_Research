//! Case: the pre-layout sweep in time. The small ring's transient from the
//! kicked state at 64 supply values from 1.2 V to 2.0 V, one query each;
//! the scheduler gathers them into one lane batch, each lane on its own
//! grid.
//! Cites: build brief 2.5 (win table, pre-layout sweeps), 4.8 (lane
//! gathering), 4.11.
//!
//! Contents:
//! - `pub const name`, `pub const row`, `pub const Size`, `pub const size`, `pub const analysis`
//! - `pub const expected_binding`, `pub const evidence`, `pub const status`
//! - `pub const end`, `pub const print_step`: the window and ngspice's print step.
//! - `pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit`
//! - `pub fn points(arena: Allocator, at: Size) Allocator.Error![]const tran.Params`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const registry = @import("registry");
const circuits = @import("circuits");
const tran = @import("analyses").Module(.tran);

/// The name `bench -- <name>` selects.
pub const name = "tran_prelayout_sweep";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Pre-layout sweeps";

/// The ring's stage count and the sweep's point count.
pub const Size = struct { stages: u32, points: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 25, .points = 64 };

/// Its queries are transients.
pub const analysis = .tran;

/// The region the research says binds.
pub const expected_binding: probe.Region = .evaluate;
/// What that expectation rests on.
pub const evidence = "brief 4.11 lists the sweep beside the single circuit; a lane batch runs the single " ++
    "circuit's stages once per batch with the lanes as the inner axis, so it is expected to " ++
    "bind where the single circuit binds: evaluate (brief 2.2, 77-88% on ngspice). Argued, " ++
    "not measured";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The window, in seconds.
pub const end: f64 = 20e-9;
/// ngspice's print step, in seconds; it is also the longest step.
pub const print_step: f64 = 10e-12;

/// The ring, bare.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.ring(gpa, .{ .stages = at.stages });
}

/// The supply at `at.points` values spaced evenly from 1.2 V to 2.0 V, each
/// lane from the ring kicked at its own supply.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const tran.Params {
    std.debug.assert(at.points >= 2);
    const rows = try arena.alloc(tran.Params, at.points);
    const last: f64 = @floatFromInt(at.points - 1);
    for (rows, 0..) |*point, index| {
        const volts = 1.2 + 0.8 * @as(f64, @floatFromInt(index)) / last;
        const start = try circuits.kicked(arena, .{ .stages = at.stages }, volts);
        point.* = .{ .end = end, .print_step = print_step, .start = .{ .initial = start }, .source = .from(circuits.ring_supply), .volts = volts };
    }
    return rows;
}
