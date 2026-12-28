//! What a query of a session asks, in the forecast's terms: a session and
//! one of its queries in; its extent (a transient's corners gathered as its
//! clock will gather them) and its fingerprint out.
//! Cites: docs/DECISIONS.md FC1, FC5.
//!
//! Contents:
//! - `pub fn extentOf(gpa: Allocator, arena: Allocator, session: run.Session, query: core.Query) Allocator.Error!?forecast.Extent`
//! - `pub fn leastRounds(gpa: Allocator, arena: Allocator, session: run.Session) Allocator.Error!u64`
//! - `pub fn fingerprint(circuit: *const Circuit, extent: forecast.Extent) u64`

const std = @import("std");
const Allocator = std.mem.Allocator;
const assembly = @import("assembly");
const core = @import("core");
const events = @import("events");
const forecast = @import("forecast");
const policy = @import("solver").integrate.policy;
const run = @import("run");
const Circuit = core.circuit.Circuit;

/// The extent of `query`, its corners in `arena`; null for an analysis no
/// forecast covers (`forecast.Kind` lists those it does).
/// Asserts that `query` names a row of its analysis's table.
pub fn extentOf(gpa: Allocator, arena: Allocator, session: run.Session, query: core.Query) Allocator.Error!?forecast.Extent {
    const parameters = session.parameters;
    if (query.analysis == run.tagOf("op")) return .op;
    if (query.analysis == run.tagOf("dc")) return .{ .dc = parameters.dc[query.params].count() };
    if (query.analysis == run.tagOf("ac")) return .{ .ac = parameters.ac[query.params].sweep.count() };
    if (query.analysis != run.tagOf("tran")) return null;
    const row = parameters.tran[query.params];
    const step_max = assembly.longestStep(session.circuit, row)[0];
    // The run is refused, so there is nothing to tell.
    if (!policy.isSteppable(step_max, row.end)) return null;
    const held = if (row.source == .none) std.math.maxInt(u32) else @as(u32, @intCast(row.source.index()));
    var starts: [2]u32 = undefined;
    const corners = try events.breakpoints.gather(gpa, session.circuit, &.{.{ .end = row.end, .merge = policy.Grid.of(step_max).merge, .held = held, .corner = row.corner() }}, &starts);
    defer gpa.free(corners);
    return .{ .tran = .{
        .end = row.end,
        .print_step = row.print_step,
        .step_max = step_max,
        .corners = try arena.dupe(f64, corners[0..starts[1]]),
        .adaptive = row.grid != .fixed,
    } };
}

/// The least steps, points and frequencies the queries of `session` take together (`forecast.least`), from their rows and the
/// sources' corners alone: no set-up is made for it. A query that no forecast covers counts as one.
pub fn leastRounds(gpa: Allocator, arena: Allocator, session: run.Session) Allocator.Error!u64 {
    var rounds: u64 = 0;
    for (session.queries) |query| rounds += if (try extentOf(gpa, arena, session, query)) |extent| forecast.least(extent) else 1;
    return rounds;
}

/// One number for a circuit and what is asked of it: every value a run's
/// counts depend on. The same circuit built again has the same number.
pub fn fingerprint(circuit: *const Circuit, extent: forecast.Extent) u64 {
    var state: std.hash.Wyhash = .init(0);
    add(&state, circuit.unknown_count);
    add(&state, circuit.voltage_sources.parameters);
    add(&state, circuit.resistors.siemens);
    add(&state, circuit.grounded_capacitors.farads);
    add(&state, circuit.coupling_capacitors.farads);
    for (circuit.batches) |batch| {
        add(&state, batch.kind);
        add(&state, batch.terminals);
        for (batch.parts) |part| {
            add(&state, part.card);
            add(&state, part.moved.which);
            add(&state, part.moved.words);
        }
        add(&state, batch.values);
    }
    add(&state, @as(u8, @backingInt(@as(forecast.Kind, extent))));
    switch (extent) {
        .op => {},
        .dc, .ac => |points| add(&state, points),
        .tran => |span| {
            add(&state, span.print_step);
            add(&state, span.step_max);
            add(&state, span.corners);
        },
    }
    return state.final();
}

// ---- private ----

/// Hashes a number, or the length and the numbers of a slice.
fn add(state: *std.hash.Wyhash, value: anytype) void {
    switch (@typeInfo(@TypeOf(value))) {
        .pointer => {
            add(state, @as(u64, value.len));
            state.update(std.mem.sliceAsBytes(value));
        },
        else => state.update(std.mem.asBytes(&value)),
    }
}
