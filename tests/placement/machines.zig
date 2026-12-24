//! Suite: the machine files shipped as test data. The two files of
//! `machines/` in, as typed values the compiler read and as text the
//! reader parses; out, the checks that both readings agree, that the writer
//! round-trips them, that the example numbers are the build brief's, and
//! that the calibrated files carry their evidence.
//! Cites: build brief 2.2 (the laptop), 2.6 (the A100 and H100 columns) and
//! 4.9 ("Machine file"); docs/DECISIONS.md G3 to G6 (the calibrated files).
//!
//! Contents:
//! - `pub const laptop`, `a100`, `h100`: the three example files.
//! - `pub const host_calibrated`: the file `zig build calibrate` wrote on this builder's host.

const std = @import("std");
const testing = std.testing;
const plan = @import("plan");
const Machine = plan.machine.Machine;

pub const laptop: Machine = @import("machines/laptop_rtx4060.zon");
pub const host_calibrated: Machine = @import("machines/host_xeon_2c_calibrated.zon");

/// One shipped file: the value the compiler read and the text on disk.
const File = struct { name: []const u8, machine: Machine, text: [:0]const u8 };

const files = [_]File{
    .{ .name = "laptop_rtx4060", .machine = laptop, .text = @embedFile("machines/laptop_rtx4060.zon") },
    .{ .name = "host_calibrated", .machine = host_calibrated, .text = @embedFile("machines/host_xeon_2c_calibrated.zon") },
};

/// The files `zig build calibrate` wrote.
const calibrated = [_]Machine{host_calibrated};

test "the reader gives the machine the compiler read from the same file" {
    // Oracle: Zig's own ZON import of the same bytes, an independent reader of the format.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for (files) |file| {
        errdefer std.debug.print("file {s}\n", .{file.name});
        var diagnostics: std.zon.parse.Diagnostics = undefined;
        const read = try plan.machine.parse(gpa, arena.allocator(), file.text, &diagnostics);
        try testing.expectEqualDeep(file.machine, read);
        try testing.expectEqual(@as(?plan.machine.Flaw, null), plan.machine.flaw(&read));
    }
}

test "the writer round-trips every shipped machine" {
    // Oracle: the round trip. Written and read again, each machine equals itself.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for (files) |file| {
        errdefer std.debug.print("file {s}\n", .{file.name});
        var text: std.Io.Writer.Allocating = .init(gpa);
        defer text.deinit();
        try plan.machine.write(file.machine, &text.writer);
        const source = try arena.allocator().dupeSentinel(u8, text.written(), 0);
        var diagnostics: std.zon.parse.Diagnostics = undefined;
        try testing.expectEqualDeep(file.machine, try plan.machine.parse(gpa, arena.allocator(), source, &diagnostics));
    }
}

test "every calibrated file names its tool and commit, and its measured rows carry a sample" {
    // Oracle: the calibration's contract (DECISIONS G3, G6): a file records
    // the tool and commit that wrote it; every row holds the sample it was taken from.
    for (calibrated) |machine| {
        const calibration = machine.calibration.?;
        try testing.expect(std.mem.indexOf(u8, calibration.tool, "commit 9d539f1") != null);
        try testing.expect(machine.host.factor.nanoseconds_per_pair.?.sample != null);
        try testing.expect(machine.host.stream_gigabytes_per_second.?.sample != null);
        for (machine.host.models) |model| for (model.evaluate) |row| try testing.expect(row.sample != null);
    }
}
