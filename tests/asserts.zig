//! Death cases: a case name in, an assertion failure out. `build.zig` runs
//! this once per case and passes only when the process aborts with
//! "reached unreachable code"; the case `none` must exit cleanly, which
//! proves the harness tells the two apart.
//! Cites: the `assertions` skill ("a correctness bug becomes a crash").
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const core = @import("core");

const Row = struct { value: f64 };

pub fn main(init: std.process.Init) !void {
    var arguments = try init.minimal.args.iterateAllocator(init.gpa);
    defer arguments.deinit();
    _ = arguments.next();
    const case = arguments.next() orelse return error.MissingCase;

    if (std.mem.eql(u8, case, "none")) return;
    if (std.mem.eql(u8, case, "handle_none_index")) {
        var handle: core.UnknownId = .none;
        std.mem.doNotOptimizeAway(&handle);
        std.mem.doNotOptimizeAway(handle.index());
    }
    if (std.mem.eql(u8, case, "handle_from_sentinel")) {
        var row: usize = std.math.maxInt(u32);
        std.mem.doNotOptimizeAway(&row);
        std.mem.doNotOptimizeAway(core.UnknownId.from(row));
    }
    if (std.mem.eql(u8, case, "table_over_capacity")) {
        var table: core.Table(Row, core.Handle("row")) = try .init(init.gpa, 1);
        defer table.deinit(init.gpa);
        _ = table.append(.{ .value = 1 });
        _ = table.append(.{ .value = 2 });
    }
    return error.NoAssertionFired;
}
