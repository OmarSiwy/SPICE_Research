//! Case: the post-layout single run in time with BSIM4 on extracted supply
//! meshes, the structure N2 is registered for. 12 rows of 12 BSIM4
//! inverters (288 transistors), every pull-up and pull-down on a point of
//! its own RC mesh (12 by 12 each), a four-segment RC wire into every stage
//! after the first, each wire coupled to the next row's at every segment;
//! every row's input the transient fixture's pulse train, from the logic
//! state of a low input, on ngspice's step control. Run it with `linear=torn_krylov` to
//! time N2 against the direct solve (docs/BENCH.md section 16).
//! Cites: build brief 2.5 (item 5; "Post-layout: what real structure
//! changed"), 4.11; decision 6.12 (N2's kill test as a gain in time).
//!
//! Contents:
//! - `pub const name`, `pub const row`, `pub const Size`, `pub const size`, `pub const analysis`
//! - `pub const expected_binding`, `pub const evidence`, `pub const status`
//! - `pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit`
//! - `pub const end`, `pub const print_step`: the window and ngspice's print step.
//! - `pub fn points(arena: Allocator, at: Size) Allocator.Error![]const tran.Params`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const registry = @import("registry");
const circuits = @import("circuits");
const tran = @import("analyses").Module(.tran);
const cards = @import("bench_cards");

/// The name `-Dcase` selects.
pub const name = "tran_postlayout_meshes_bsim4";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Post-layout, single run";

/// The grid's rows and stages and the RC segments of each wire.
pub const Size = struct { rows: u32, stages: u32, segments: u32 };
/// The size the bench runs.
pub const size: Size = .{ .rows = 12, .stages = 12, .segments = 4 };

/// Its queries are transients.
pub const analysis = .tran;

/// The region the research says binds.
pub const expected_binding: probe.Region = .evaluate;
/// What that expectation rests on.
pub const evidence = "brief 2.2 (round-4 oracle: ngspice 45.2 with KLU): with BSIM4 device evaluation stays the " ++
    "largest share; brief 2.5: on real post-layout structure the factor grows with the meshes";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The window, in seconds: two periods of the input.
pub const end: f64 = 2e-9;
/// ngspice's print step, in seconds; it is also the longest step.
pub const print_step: f64 = 10e-12;

/// The grid, every input the pulse train.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.cmosGrid(gpa, .bsim4va, shape(at));
}

/// One transient from the logic state of a low input.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const tran.Params {
    const start = try circuits.cmosGridLow(arena, shape(at));
    return arena.dupe(tran.Params, &.{.{ .end = end, .print_step = print_step, .start = .{ .initial = start } }});
}

// ---- private ----

fn shape(at: Size) circuits.CmosGrid {
    return .{ .rows = at.rows, .stages = at.stages, .segments = at.segments, .pulse = true, .n = cards.bsim4_nch.parameters, .p = cards.bsim4_pch.parameters };
}
