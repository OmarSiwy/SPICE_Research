//! Fixture program of the registry pickup test: the generated registry in,
//! one registered name per line on stdout out, in tag order.
//! Cites: none; it serves `pickup.py`.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const found = @import("found");

pub fn main(init: std.process.Init) !void {
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    for (found.entries) |entry| try stdout.interface.print("{s}\n", .{entry.name});
    try stdout.interface.flush();
}
