//! Case: the pre-layout sweep in time with the device the research timed.
//! A chain of 25 CMOS inverters of BSIM4 driven by the transient fixture's
//! pulse train, at 16 supply values from 1.0 V to 1.2 V in one lane batch,
//! each lane from the nominal operating point and on its own grid.
//! Cites: build brief 2.5 (win table, pre-layout sweeps), 4.11;
//! docs/DECISIONS.md ML1.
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
const cards = @import("bench_cards");

/// The name `bench -- <name>` selects.
pub const name = "tran_prelayout_bsim4_sweep";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Pre-layout sweeps";

/// The chain's stage count and the sweep's point count.
pub const Size = struct { stages: u32, points: u32 };
/// The size the bench runs.
pub const size: Size = .{ .stages = 25, .points = 16 };

/// Its queries are transients.
pub const analysis = .tran;

/// The region the research says binds.
pub const expected_binding: probe.Region = .evaluate;
/// What that expectation rests on.
pub const evidence = "brief 4.11 lists the sweep beside the single circuit; a lane batch runs the single " ++
    "circuit's stages once per batch with the lanes as the inner axis, and BSIM4 evaluation " ++
    "dominates the single circuit (brief 2.2)";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The window, in seconds: two periods of the input.
pub const end: f64 = 2e-9;
/// ngspice's print step, in seconds; it is also the longest step.
pub const print_step: f64 = 10e-12;

/// The chain, driven by the pulse train.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.cmosChain(gpa, .bsim4va, shape(at));
}

/// The supply (the circuit's first source) at `at.points` values spaced
/// evenly from 1.0 V to 1.2 V, each lane from the logic state of a low
/// input at its own supply.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const tran.Params {
    std.debug.assert(at.points >= 2);
    const rows = try arena.alloc(tran.Params, at.points);
    const last: f64 = @floatFromInt(at.points - 1);
    for (rows, 0..) |*point, index| {
        const volts = 1.0 + 0.2 * @as(f64, @floatFromInt(index)) / last;
        const start = try circuits.cmosLow(arena, shape(at));
        for (start) |*value| value.* *= volts / circuits.cmos_supply_volts;
        point.* = .{ .end = end, .print_step = print_step, .start = .{ .initial = start }, .source = .from(0), .volts = volts };
    }
    return rows;
}

// ---- private ----

fn shape(at: Size) circuits.CmosChain {
    return .{ .stages = at.stages, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters };
}
