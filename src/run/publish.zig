//! The results of a session in; the plots its destination asks for out, through the output layer.
//! Cites: docs/ARCHITECTURE.md section 7.
//!
//! Contents:
//! - `pub fn publish(gpa: Allocator, io: std.Io, session: Session, results: []const core.Result) output.Session.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const output = @import("output");
const Session = @import("root.zig").Session;

/// Writes every result through the output layer, in query order, when the
/// session names a destination. The caller times it inside `output`.
pub fn publish(gpa: Allocator, io: std.Io, session: Session, results: []const core.Result) output.Session.Error!void {
    if (session.destination.path == null) return;
    assert(results.len == session.queries.len);
    var writer: output.Session = try .init(gpa, session.destination);
    defer writer.deinit();
    for (results) |result| {
        assert(result.data.len == result.npoints * result.varnames.len);
        try writer.publish(io, .{ .title = session.title, .result = result });
    }
    try writer.finish(io);
}
