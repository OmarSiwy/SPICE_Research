//! Every program of the core behind one compilation: the name it was
//! started under in; that program run. The optimizer's time goes into the
//! core, not into these, so five programs compiled apart cost five cores.
//! `build.zig` installs one binary under each name, always ReleaseFast with
//! the probe in.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`: `circuit-core`, `circuit-spice`, `circuit-core-bench`, `circuit-core-calibrate`, `circuit-core-hotpath`.

const std = @import("std");

/// Runs the program the process is named after. Error: `UnknownProgram`; the program's own.
pub fn main(init: std.process.Init) !void {
    var arguments = init.minimal.args.iterate();
    const name = std.fs.path.basename(arguments.next() orelse "");
    const programs = .{
        .{ "circuit-core", @import("circuit_core.zig") },
        .{ "circuit-spice", @import("spice.zig") },
        .{ "circuit-core-bench", @import("bench.zig") },
        .{ "circuit-core-calibrate", @import("calibrate.zig") },
        .{ "circuit-core-hotpath", @import("hotpath/main.zig") },
    };
    inline for (programs) |program| {
        if (std.mem.eql(u8, name, program[0])) return program[1].main(init);
    }
    return error.UnknownProgram;
}
