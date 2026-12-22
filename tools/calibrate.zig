//! The calibration program: this machine and its first CUDA card in; the
//! machine file on standard output, or into the file `out=` names. Run by
//! `zig build calibrate -- [out=<path>] [driver=<text>] [commit=<sha>]
//! [oracle=passed] [size=full|quick] [largest=<instances>]`, always
//! ReleaseFast. `largest=` leaves out the host's model rows above that many
//! instances, for a host whose memory a million do not fit. `oracle=passed`
//! is given only by a caller whose run of the bitwise oracle suite
//! (`tests/gpu_oracle.zig`) passed on this card in the same session; it
//! sets the card's `oracle_passed`.
//! Cites: docs/REQUESTS.md requests 11 and 18; docs/ARCHITECTURE.md section 14.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const builtin = @import("builtin");
const plan = @import("plan");
const calibrate = @import("calibrate");

comptime {
    // A Debug build times its safety checks, not the machine.
    std.debug.assert(builtin.mode == .fast);
}

/// Measures this machine and writes its machine file.
/// Errors: `InvalidArgument` for an argument this program does not know;
/// the calibration's and the file's.
pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const arena = init.arena.allocator();
    var options = calibrate.full;
    var out: ?[]const u8 = null;
    var commit: []const u8 = "unknown";
    for ((try init.minimal.args.toSlice(arena))[1..]) |argument| {
        if (valueOf(argument, "out=")) |path| {
            out = path;
        } else if (valueOf(argument, "driver=")) |driver| {
            options.record.driver = driver;
        } else if (valueOf(argument, "commit=")) |sha| {
            commit = sha;
        } else if (std.mem.eql(u8, argument, "oracle=passed")) {
            options.record.oracle_passed = true;
        } else if (std.mem.eql(u8, argument, "size=quick")) {
            const record = options.record;
            options = calibrate.quick;
            options.record = record;
        } else if (valueOf(argument, "largest=")) |text| {
            const largest = try std.fmt.parseInt(u32, text, 10);
            const sizes = options.host.instances;
            var kept: usize = sizes.len;
            while (kept > 0 and sizes[kept - 1] > largest) kept -= 1;
            if (kept == 0) return error.InvalidArgument;
            options.host.instances = sizes[0..kept];
        } else if (!std.mem.eql(u8, argument, "size=full")) {
            return error.InvalidArgument;
        }
    }
    options.tool = try arena.print("zig build calibrate, commit {s}", .{commit});
    const machine = try calibrate.measure(gpa, arena, io, options);
    var buffer: [4096]u8 = undefined;
    if (out) |path| {
        var file = try std.Io.Dir.cwd().createFile(io, path, .{});
        defer file.close(io);
        var writer = file.writer(io, &buffer);
        try plan.machine.write(machine, &writer.interface);
        try writer.interface.flush();
    } else {
        var writer = std.Io.File.stdout().writer(io, &buffer);
        try plan.machine.write(machine, &writer.interface);
        try writer.interface.flush();
    }
}

// ---- private ----

/// The text after `key` when `argument` starts with it.
fn valueOf(argument: []const u8, key: []const u8) ?[]const u8 {
    return if (std.mem.startsWith(u8, argument, key)) argument[key.len..] else null;
}
