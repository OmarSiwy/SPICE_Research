//! Scratch: records what the held solver is given.
const std = @import("std");
const linux = std.os.linux;
var file: i32 = -1;
fn write(bytes: []const u8) void {
    var rest = bytes;
    while (rest.len > 0) {
        const wrote = linux.write(file, rest.ptr, rest.len);
        if (@as(isize, @bitCast(wrote)) <= 0) @panic("dump");
        rest = rest[wrote..];
    }
}
pub fn open() void {
    if (file < 0) file = @intCast(linux.open("/tmp/held/dump.bin", .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true }, 0o644));
}
pub fn words(list: []const u32) void {
    open();
    const n: u64 = list.len;
    write(std.mem.asBytes(&n));
    write(std.mem.sliceAsBytes(list));
}
pub fn record(kind: u64, parts: []const []const f64) void {
    open();
    write(std.mem.asBytes(&kind));
    for (parts) |part| write(std.mem.sliceAsBytes(part));
}
