//! What a query rests on, as rows of the schedule: a query of a session in;
//! its own row and, before it, those its analysis asks for out, each once.
//!
//! Contents:
//! - `pub fn requestAll(requests: *sched.Requests, session: Session, rows: []core.QueryId) void`
//! - `pub fn withinOf(comptime A: type, query: core.Query, table: []const A.Params) device.abi.Analysis`: what a model that calls `analysis()` is told.
//! - `pub fn omittedNoise(arena: Allocator, session: Session) Allocator.Error![]const []const device.Omission`: per query, the noise sources it leaves out.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const analyses = @import("analyses");
const sched = @import("sched");
const Session = @import("root.zig").Session;

/// Requests every query of `session`; `rows` gets their rows. Asserts one a query.
pub fn requestAll(requests: *sched.Requests, session: Session, rows: []core.QueryId) void {
    const asks = device.asksAnalysis(session.circuit);
    for (session.queries, rows) |query, *row| row.* = request(requests, session, asks, query);
}

/// What the field `$analysis` of a model says where analysis `A` runs the row `query` of its `table`.
pub fn withinOf(comptime A: type, query: core.Query, table: []const A.Params) device.abi.Analysis {
    return if (query.within != 0) @fromBackingInt(@intCast(query.within)) else toldBy(A, table[query.params]);
}

/// Per query of `session`, the noise sources of its circuit's devices that it
/// leaves out: none for an analysis that reads no noise. `run` reports them,
/// and a front end can ask before it runs. Lives in `arena`.
pub fn omittedNoise(arena: Allocator, session: Session) Allocator.Error![]const []const device.Omission {
    const lists = try arena.alloc([]const device.Omission, session.queries.len);
    for (lists, session.queries) |*list, query| list.* = switch (@as(analyses.Tag, @fromBackingInt(query.analysis))) {
        // What an analysis that reads noise carries, it declares.
        inline else => |tag| if (comptime analyses.Module(tag).requires.contains(.noise_definitions))
            try device.omittedNoise(arena, session.circuit, analyses.Module(tag).carried_noise)
        else
            &.{},
    };
    return lists;
}

// ---- private ----

/// Requests `query` and, before it, everything its analysis says it needs
/// first; returns its row. `asks`: whether a model of the circuit asks which analysis it is in, so that an operating point
/// is solved once for each that has another answer.
fn request(requests: *sched.Requests, session: Session, asks: bool, query: core.Query) core.QueryId {
    assert(query.analysis < std.enums.values(analyses.Tag).len);
    switch (@as(analyses.Tag, @fromBackingInt(query.analysis))) {
        inline else => |tag| {
            const A = analyses.Module(tag);
            const table = @field(session.parameters, @tagName(tag));
            assert(query.params < table.len);
            const params = table[query.params];
            const row = requests.request(query);
            const needs = A.depends(params);
            for (needs.analyses[0..needs.count], needs.params[0..needs.count]) |needed, needed_params| {
                const within = if (asks and std.mem.eql(u8, needed, "op")) toldBy(A, params) else .dc;
                const prerequisite = request(requests, session, asks, .{ .analysis = tagByName(needed), .params = needed_params, .within = if (within == .dc) 0 else @backingInt(within) });
                requests.depend(prerequisite, row);
            }
            return row;
        },
    }
}

/// What the field `$analysis` of a model says under row `row` of analysis `A` and at the operating point that rests under it (LRM table 4-22). A period is a
/// transient's, and so is a small signal about one or about the points of a transient.
fn toldBy(comptime A: type, row: A.Params) device.abi.Analysis {
    if (@hasField(A.Params, "alternating") and row.alternating != null) return .ac;
    if (A.family == .operating_point) return .dc;
    const needs = A.depends(row);
    if (A.family != .frequency or !std.mem.eql(u8, needs.analyses[0], "op")) return .tran;
    return if (A.requires.contains(.noise_definitions)) .noise else .ac;
}

/// The tag of the analysis named `name`.
/// Asserts that an analysis has that name.
fn tagByName(name: []const u8) u16 {
    for (std.enums.values(analyses.Tag)) |tag| if (std.mem.eql(u8, @tagName(tag), name)) return @backingInt(tag);
    unreachable;
}
