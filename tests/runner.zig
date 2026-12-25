//! The test runner of every test root: a binary's tests in; the ones its
//! arguments choose run, one after another, and a failure's name and trace
//! out. Zig's own runner takes its filter at compile time, so each new
//! filter text compiled every root again, and it runs a binary's tests in
//! one process. This one chooses at run time: one compiled binary serves
//! every filter, and several processes of it (`shard`) share its tests.
//! Prints nothing for a test that passes, unless `verbose`. With `every-model`,
//! what the build passes for `-Dmodels=all`, a test that skips fails: there it
//! has no model to miss, and one that compares nothing is not green.
//! Cites: Zig 0.17.1 `lib/compiler/test_runner.zig` (`mainTerminal`), whose
//! allocator, `std.testing.io` and log checks each test gets here too.
//!
//! Contents:
//! - `pub const std_options`, `pub const panic`: what a compilation's root sets.
//! - `pub const runs_on_any_host`: a test may pass without the hardware it is for.
//! - `pub fn main(init: std.process.Init.Minimal) void`: `[filter=<text>]... [shard=<k>/<n>] [verbose] [every-model]`.

const std = @import("std");
const builtin = @import("builtin");
const testing = std.testing;

pub const std_options: std.Options = .{ .logFn = log };

/// Names the test that was running, which a trace alone may not.
pub const panic = std.debug.FullPanic(struct {
    fn named(message: []const u8, address: ?usize) noreturn {
        std.debug.print("in {s}\n", .{running});
        std.debug.defaultPanic(message, address);
    }
}.named);

/// Read by `tests/gpu_oracle.zig`: `zig build test` runs where no card is;
/// the installed oracle, on Zig's own runner, must not pass there.
pub const runs_on_any_host = true;

const filters_max = 32;

var running: []const u8 = "no test";
var errors_logged: usize = 0;
var every_model = false;

/// Runs, of the tests whose names contain a filter (all without one), every
/// `n`-th from the `k`-th on. Exits 1 when one fails, leaks or logs an
/// error, 2 on an argument it does not know.
pub fn main(init: std.process.Init.Minimal) void {
    var memory: [1 << 16]u8 = undefined;
    var fixed: std.heap.FixedBufferAllocator = .init(&memory);
    var filters: [filters_max][]const u8 = undefined;
    var filter_count: usize = 0;
    var shard: usize = 0;
    var shard_count: usize = 1;
    var verbose = false;
    const arguments = init.args.toSlice(fixed.allocator()) catch return refuse("too many arguments");
    for (arguments[1..]) |argument| {
        if (std.mem.startsWith(u8, argument, "filter=")) {
            if (filter_count == filters_max) return refuse(argument);
            filters[filter_count] = argument["filter=".len..];
            filter_count += 1;
        } else if (std.mem.startsWith(u8, argument, "shard=")) {
            const k, const n = std.mem.cutScalar(u8, argument["shard=".len..], '/') orelse return refuse(argument);
            shard = std.fmt.parseInt(usize, k, 10) catch return refuse(argument);
            shard_count = std.fmt.parseInt(usize, n, 10) catch return refuse(argument);
            if (shard >= shard_count) return refuse(argument);
        } else if (std.mem.eql(u8, argument, "verbose")) {
            verbose = true;
        } else if (std.mem.eql(u8, argument, "every-model")) {
            every_model = true;
        } else return refuse(argument);
    }

    var matched: usize = 0;
    var failed: usize = 0;
    for (builtin.test_functions) |function| {
        if (!chosen(function.name, filters[0..filter_count])) continue;
        defer matched += 1;
        if (matched % shard_count != shard) continue;
        if (!passes(init, function, verbose)) failed += 1;
    }
    if (failed > 0) std.process.exit(1);
}

// ---- private ----

fn refuse(argument: []const u8) void {
    std.debug.print("test runner: '{s}'\n", .{argument});
    std.process.exit(2);
}

fn chosen(name: []const u8, filters: []const []const u8) bool {
    for (filters) |filter| {
        if (std.mem.find(u8, name, filter) != null) return true;
    }
    return filters.len == 0;
}

/// Whether `function` passes with an allocator and an `Io` of its own.
fn passes(init: std.process.Init.Minimal, function: std.lang.TestFn, verbose: bool) bool {
    testing.environ = init.environ;
    testing.log_level = .warn;
    testing.allocator_instance = .init(std.heap.page_allocator, .{ .canary = 0xc3a701ba, .check_write_after_free = true });
    testing.io_instance = .init(testing.allocator, .{ .argv0 = .init(init.args), .environ = init.environ });
    errors_logged = 0;
    running = function.name;
    const clock = std.Io.Threaded.global_single_threaded.io();
    const started: std.Io.Timestamp = .now(clock, .awake);
    const verdict: []const u8 = if (function.func()) |_| "ok" else |failure| switch (failure) {
        error.SkipZigTest => if (every_model) skipped: {
            std.debug.print("{s}: skipped, though every model is in the build\n", .{function.name});
            break :skipped "FAILED";
        } else "skipped",
        else => failure: {
            if (@errorReturnTrace()) |trace| std.debug.dumpErrorReturnTrace(trace);
            std.debug.print("{s}: {t}\n", .{ function.name, failure });
            break :failure "FAILED";
        },
    };
    const milliseconds = @divTrunc(started.durationTo(.now(clock, .awake)).nanoseconds, 1_000_000);
    testing.io_instance.deinit();
    const leaks = testing.allocator_instance.deinit();
    if (leaks != 0) std.debug.print("{s}: {d} leaks\n", .{ function.name, leaks });
    if (errors_logged != 0) std.debug.print("{s}: {d} errors logged\n", .{ function.name, errors_logged });
    if (verbose) std.debug.print("{s} {d} ms {s}\n", .{ verdict, milliseconds, function.name });
    return verdict[0] != 'F' and leaks == 0 and errors_logged == 0;
}

fn log(comptime level: std.log.Level, comptime scope: @EnumLiteral(), comptime format: []const u8, arguments: anytype) void {
    if (@backingInt(level) <= @backingInt(std.log.Level.err)) errors_logged += 1;
    if (@backingInt(level) <= @backingInt(testing.log_level)) std.debug.print("[" ++ @tagName(scope) ++ "] " ++ @tagName(level) ++ ": " ++ format ++ "\n", arguments);
}
