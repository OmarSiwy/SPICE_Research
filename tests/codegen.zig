//! Residue probe: each abstraction of the foundation that sits on a hot path
//! in, a `gen_` and a `hand_` function with the same signature out. Nothing
//! links or runs this object: `build.zig` emits its assembly and
//! `tools/asm_probe.py` compares each pair. FOLDED, IDENTICAL, EQUIVALENT
//! and NEGATIVE pass; RESIDUE or a missing symbol fails `zig build test`.
//! Cites: the `zig` skill's zero-cost.md, "The probe protocol".
//!
//! Contents:
//! - `gen_handle_index` = `hand_handle_index`: a typed handle indexing a table.
//! - `gen_lanes_select` = `hand_lanes_select`: `Lanes(f64, 1)` compare and select.
//! - `gen_lane_index` = `hand_lane_index`: the layout accessor.
//! - `gen_probe_off` = `hand_probe_off`: a spine stage wrapped in a disabled probe scope.

const std = @import("std");
const core = @import("core");
const probe = @import("probe");

comptime {
    std.debug.assert(!probe.enabled);
}

// ---- private ----

export fn gen_handle_index(table: [*]const f64, ids: [*]const core.UnknownId, len: usize) f64 {
    var sum: f64 = 0;
    for (ids[0..len]) |id| sum += table[id.index()];
    return sum;
}

export fn hand_handle_index(table: [*]const f64, ids: [*]const u32, len: usize) f64 {
    var sum: f64 = 0;
    for (ids[0..len]) |id| sum += table[id];
    return sum;
}

export fn gen_lanes_select(a: [*]const f64, b: [*]const f64, out: [*]f64, len: usize) void {
    const F = core.lanes.Lanes(f64, 1);
    for (0..len) |i| out[i] = F.select(F.cmp(.lt, a[i], b[i]), a[i], b[i] * F.splat(2));
}

export fn hand_lanes_select(a: [*]const f64, b: [*]const f64, out: [*]f64, len: usize) void {
    for (0..len) |i| out[i] = if (a[i] < b[i]) a[i] else b[i] * 2;
}

export fn gen_lane_index(plane: [*]const f64, entry_count: usize, lane: usize, lane_count: usize) f64 {
    var sum: f64 = 0;
    for (0..entry_count) |entry| sum += plane[core.lanes.laneIndex(entry, lane, lane_count)];
    return sum;
}

export fn hand_lane_index(plane: [*]const f64, entry_count: usize, lane: usize, lane_count: usize) f64 {
    var sum: f64 = 0;
    for (0..entry_count) |entry| sum += plane[entry * lane_count + lane];
    return sum;
}

export fn gen_probe_off(io: *const anyopaque, ledger: *anyopaque, values: [*]f64, len: usize, worker: u32, query: u32) void {
    const typed_io: *const std.Io = @ptrCast(@alignCast(io));
    const typed_ledger: *probe.Ledger = @ptrCast(@alignCast(ledger));
    const scope = probe.begin(typed_io.*);
    for (values[0..len]) |*value| value.* = value.* * 0.5 + 1;
    probe.end(scope, typed_io.*, typed_ledger, worker, @fromBackingInt(query), .evaluate, len);
}

export fn hand_probe_off(io: *const anyopaque, ledger: *anyopaque, values: [*]f64, len: usize, worker: u32, query: u32) void {
    _ = .{ io, ledger, worker, query };
    for (values[0..len]) |*value| value.* = value.* * 0.5 + 1;
}
