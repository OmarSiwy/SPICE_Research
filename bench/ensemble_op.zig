//! Case: an ensemble of operating points. The small ring at 1,024 supply
//! values drawn from 1.71 V to 1.89 V (5% either side of 1.8 V) by the
//! golden-ratio sequence, one query each. A supply draw stands in for
//! mismatch: an operating point's parameter row sets one source.
//! Cites: build brief 2.5 (win table, ensemble moments; register item 4),
//! 4.11.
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
pub const name = "ensemble_op";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Ensemble moments";

/// The ring's stage count and the sample count.
pub const Size = struct { stages: u32, samples: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 25, .samples = 1024 };

/// Its queries are operating points.
pub const analysis = .op;

/// The region the research says binds.
pub const expected_binding: probe.Region = .solve;
/// What that expectation rests on.
pub const evidence = "brief 4.11: an ensemble, schedule and solve; brief 2.5 (register item 4): B4 is " ++
    "multilevel Monte Carlo on a shared factor, where each sample is a solve on the " ++
    "nominal factor";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The ring, bare.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.ring(gpa, .{ .stages = at.stages });
}

/// Sample `i` sets the supply to `1.8 V * (1 + 0.1 * (frac(i * phi) - 0.5))`, with
/// `phi` the golden ratio's fractional part: deterministic and evenly spread.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const op.Params {
    std.debug.assert(at.samples >= 1);
    const phi = 0.6180339887498949;
    const rows = try arena.alloc(op.Params, at.samples);
    for (rows, 0..) |*point, index| {
        const draw = @mod(@as(f64, @floatFromInt(index)) * phi, 1.0);
        point.* = .{ .source = .from(circuits.ring_supply), .volts = circuits.supply_volts * (1 + 0.1 * (draw - 0.5)) };
    }
    return rows;
}
