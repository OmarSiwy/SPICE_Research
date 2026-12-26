//! What a query rests on, as rows of the schedule: a query of a session in;
//! its own row and, before it, those its analysis asks for out, each once.
//!
//! Contents:
//! - `pub fn request(requests: *sched.Requests, session: Session, query: core.Query) core.QueryId`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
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
            const row = requests.request(.{ .query = query, .pattern = .from(0), .work = A.evaluations(params, session.circuit) });
            const needs = A.depends(params);
            for (needs.analyses[0..needs.count], needs.params[0..needs.count]) |needed, needed_params| {
                const prerequisite = request(requests, session, .{ .analysis = tagByName(needed), .params = needed_params });
                requests.depend(prerequisite, row);
            }
            return row;
        },
    }
}

// ---- private ----

/// The tag of the analysis named `name`.
/// Asserts that an analysis has that name.
fn tagByName(name: []const u8) u16 {
    for (std.enums.values(analyses.Tag)) |tag| if (std.mem.eql(u8, @tagName(tag), name)) return @backingInt(tag);
    unreachable;
}
