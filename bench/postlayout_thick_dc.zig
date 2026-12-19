//! Case: post-layout, thick, at DC. An 8 x 16 SRAM-like array on an RC
//! supply mesh, with RC bit lines and word lines and coupled bit-line pairs
//! (1,056 device instances, 584 resistors, 640 capacitors, 771 unknowns).
//! Cites: build brief 2.2 (post-layout with dense fill), 2.5 (post-layout),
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

/// The name `-Dcase` selects.
pub const name = "postlayout_thick_dc";
/// The row of the win table (brief 2.5) the case stands for.
pub const row = "Post-layout, single run";

/// The array's rows and columns.
pub const Size = struct { rows: u32, columns: u32 };
/// The size the bench runs.
pub const size: Size = .{ .rows = 8, .columns = 16 };

/// Its queries are operating points.
pub const analysis = .op;

/// The region the research says binds.
pub const expected_binding: probe.Region = .factor;
/// What that expectation rests on.
pub const evidence = "brief 2.2: post-layout with dense fill, the host LU is at least 50-76% of wall " ++
    "(ESpice per-step-speed.md section 2); round-4 oracle: the factor is 62% of the " ++
    "transient on SRAM 10k; brief 4.11: post-layout thick, factor";

/// The analysis the case stands for runs today.
pub const status: registry.case.Status = .runnable;

/// The array.
pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
    return circuits.sram(gpa, .{ .rows = at.rows, .columns = at.columns });
}

/// One operating point: the circuit as built.
pub fn points(arena: Allocator, at: Size) Allocator.Error![]const op.Params {
    _ = at;
    return arena.dupe(op.Params, &.{.{}});
}
