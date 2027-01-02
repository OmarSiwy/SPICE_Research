//! How much a query gives: a session and a query of it in; its points, and the numbers of one, out.
//!
//! Contents:
//! - `pub const Rows = struct`
//!     - `pub fn bytes(rows: Rows) u64`
//! - `pub fn rowsOf(session: Session, query: core.Query, unknowns: u64) Rows`

const std = @import("std");
const core = @import("core");
const analyses = @import("analyses");
const assembly = @import("assembly");
const small_signal = @import("small_signal");
const Session = @import("root.zig").Session;

/// The points of an answer and the numbers of each, two where they are complex.
pub const Rows = struct {
    points: u64 = 0,
    columns: u64 = 0,
    parts: u64 = 1,
    /// The bytes it holds beside them while it is solved, where that is much more: of a box of several tones' phases (`qpss.holds`).
    working: u64 = 0,

    /// What they take, held once.
    pub fn bytes(rows: Rows) u64 {
        return rows.points *| rows.columns *| (rows.parts * @sizeOf(f64));
    }
};

/// What `query` gives of a circuit of which `unknowns` are told. The points are those of its card; of a transient, whose steps are its own, as many as the
/// stretch that is read has of the longest it may take, and never fewer come. Asserts that `query` names a row of its analysis's table.
pub fn rowsOf(session: Session, query: core.Query, unknowns: u64) Rows {
    const circuit = session.circuit;
    switch (@as(analyses.Tag, @fromBackingInt(query.analysis))) {
        inline else => |tag| {
            const A = analyses.Module(tag);
            const row = @field(session.parameters, @tagName(tag))[query.params];
            return switch (tag) {
                .dc => .{ .points = row.count(), .columns = 1 + unknowns },
                .tran => .{ .points = @intFromFloat(@min(1e18, @max(0, @round((row.end - row.from) / assembly.longestStep(circuit, row)[0])))), .columns = 1 + if (row.kept.len > 0) row.kept.len else unknowns },
                .ac => .{ .points = row.sweep.count(), .columns = 1 + unknowns, .parts = 2 },
                .pac => .{ .points = row.sweep.count() * (2 * @as(u64, row.sidebands) + 1), .columns = 1 + unknowns, .parts = 2 },
                .pss => .{ .points = row.steps, .columns = 1 + unknowns },
                .qpss => .{ .points = A.productsOf(row), .columns = 1 + row.tones.len + unknowns, .parts = 2, .working = A.holds(circuit, row) },
                .qpac => .{ .points = row.sweep.count() * @as(u64, row.products.len), .columns = 1 + unknowns, .parts = 2 },
                .qpnoise => .{ .points = row.sweep.count(), .columns = 2 + small_signal.noise_sources.count(circuit, A.carried_noise) },
                .noise => .{ .points = row.sweep.count(), .columns = 5 + if (row.contributions) small_signal.noise_sources.count(circuit, A.carried_noise) else 0 },
                .pnoise => .{ .points = row.sweep.count(), .columns = 2 + small_signal.noise_sources.count(circuit, A.carried_noise) },
                .tnoise => .{ .points = row.instants.len, .columns = 2 + small_signal.noise_sources.count(circuit, A.carried_noise) },
                else => .{ .points = 1, .columns = unknowns },
            };
        },
    }
}
