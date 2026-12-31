//! What a query rests on, as rows of the schedule: a query of a session in;
//! its own row and, before it, those its analysis asks for out, each once.
//!
//! Contents:
//! - `pub fn request(requests: *sched.Requests, session: Session, query: core.Query) core.QueryId`
//! - `pub fn omittedNoise(arena: Allocator, session: Session) Allocator.Error![]const []const device.Omission`: per query, the noise sources it leaves out.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const analyses = @import("analyses");
const sched = @import("sched");
const Session = @import("root.zig").Session;

/// Requests `query` and, before it, everything its analysis says it needs
/// first; returns its row.
pub fn request(requests: *sched.Requests, session: Session, query: core.Query) core.QueryId {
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
                const prerequisite = request(requests, session, .{ .analysis = tagByName(needed), .params = needed_params });
                requests.depend(prerequisite, row);
            }
            return row;
        },
    }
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

/// The tag of the analysis named `name`.
/// Asserts that an analysis has that name.
fn tagByName(name: []const u8) u16 {
    for (std.enums.values(analyses.Tag)) |tag| if (std.mem.eql(u8, @tagName(tag), name)) return @backingInt(tag);
    unreachable;
}
