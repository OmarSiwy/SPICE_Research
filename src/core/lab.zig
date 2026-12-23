//! Lab only, never for main: a clock a part, printed as it ends.
const std = @import("std");
pub var depth: u32 = 0;
pub fn now() u64 {
    var at: std.os.linux.timespec = undefined;
    _ = std.os.linux.clock_gettime(.MONOTONIC, &at);
    return @as(u64, @intCast(at.sec)) * 1_000_000_000 + @as(u64, @intCast(at.nsec));
}
pub const Mark = struct { at: u64, name: []const u8 };
pub fn begin(name: []const u8) Mark {
    depth += 1;
    return .{ .at = now(), .name = name };
}
pub fn end(mark: Mark) void {
    const took = now() - mark.at;
    depth -= 1;
    std.debug.print("part {d} {s} {d}\n", .{ depth, mark.name, took });
}
