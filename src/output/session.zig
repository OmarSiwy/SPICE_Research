//! Delivery of plots to one output selection, in publish order: plots in,
//! files out. The caller keeps each result alive until `publish` returns.
//! Plots that share one file (binary and ASCII raw, `.print`) are appended to
//! one replacement, each written once, and `finish` renames it over the
//! destination (#179).
//! Cites: none (the formats cite theirs).
//!
//! Contents:
//! - `pub const Session = struct` with `pub const Error`,
//!   `pub fn init(Allocator, Selection) Allocator.Error!Session`,
//!   `pub fn deinit(*Session) void`, `pub fn publish(*Session, Io, Plot) Error!void`,
//!   `pub fn finish(*Session, Io) Error!void`

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const assert = std.debug.assert;
const plots = @import("plot.zig");
const files = @import("write.zig");
const Plot = plots.Plot;
const Format = plots.Format;

/// One output destination and the count of plots delivered to it. Not
/// thread-safe.
pub const Session = struct {
    /// Owns `selection.path` and every record below.
    gpa: Allocator,
    /// Fixed at `init`; the path is the session's own copy.
    selection: plots.Selection,
    /// Plots delivered so far; the next one is plot number `published`.
    /// At most maxInt(u32) plots, numbered 0 through maxInt(u32) - 1.
    published: u32 = 0,
    /// `failed` after a writer error; every later call reports it.
    state: enum(u8) { ready, failed } = .ready,
    /// The replacement of a file that holds several plots, from the first
    /// plot until `finish` renames it over the destination, which keeps its
    /// old bytes until then.
    pending: ?*Replacement = null,

    /// Every way a session call fails. A validation error, `TooManyPlots`
    /// and `DeliveryFailed` write nothing; any other error from a call with
    /// a path fails the session (`DeliveryFailed` from then on), leaving the
    /// destination as it was.
    pub const Error = plots.ValidationError || files.Error || Allocator.Error || error{
        /// The session failed earlier.
        DeliveryFailed,
        /// maxInt(u32) plots were delivered already.
        TooManyPlots,
    };

    /// Copies `selection.path`; performs no I/O. Free with `deinit`.
    pub fn init(gpa: Allocator, selection: plots.Selection) Allocator.Error!Session {
        const path = if (selection.path) |path| try gpa.dupe(u8, path) else null;
        return .{ .gpa = gpa, .selection = .{ .format = selection.format, .path = path } };
    }

    /// Drops any plots not yet `finish`ed, leaving the destination as it was,
    /// and frees the path copy.
    pub fn deinit(self: *Session) void {
        if (self.pending) |r| self.dropReplacement(r);
        if (self.selection.path) |path| self.gpa.free(path);
        self.* = undefined;
    }

    /// Writes the next plot. For binary and ASCII raw and `.print` listings
    /// every plot goes into one file, `path`, which `finish` replaces; for
    /// every other format plot 0 replaces `path` and later ones
    /// `path.<number + 1>`, each at once. Without a path the plot is only
    /// counted.
    pub fn publish(self: *Session, io: Io, plot: Plot) Error!void {
        if (self.state == .failed) return error.DeliveryFailed;
        if (self.published == std.math.maxInt(u32)) return error.TooManyPlots;
        try plots.validatePlot(self.selection.format, plot);
        if (self.selection.path) |path| self.deliver(io, path, plot) catch |err| {
            self.state = .failed;
            return err;
        };
        self.published += 1;
    }

    /// Publishes the plots of one file with one rename over the destination,
    /// so a reader sees the old file or every plot. The last call before
    /// `deinit`.
    pub fn finish(self: *Session, io: Io) Error!void {
        if (self.state == .failed) return error.DeliveryFailed;
        const r = self.pending orelse return;
        self.pending = null;
        defer self.dropReplacement(r);
        errdefer self.state = .failed;
        try r.file.interface.flush();
        try r.atomic.replace(io);
    }

    // ---- private ----

    const buffer_len = 64 * 1024;

    /// The new contents of a destination, renamed over it at `finish`.
    const Replacement = struct {
        atomic: Io.File.Atomic,
        file: Io.File.Writer,
        buffer: [buffer_len]u8,
    };

    fn deliver(self: *Session, io: Io, path: []const u8, plot: Plot) Error!void {
        const format = self.selection.format;
        if (!files.concatenates(format)) {
            const numbered = try self.plotPath(path);
            defer if (numbered) |n| self.gpa.free(n);
            return files.write(io, numbered orelse path, format, plot);
        }
        // A device or FIFO cannot be renamed over: it takes each plot as it comes.
        const r = self.pending orelse try self.openReplacement(io, path) orelse
            return files.write(io, path, format, plot);
        self.pending = r;
        try files.encode(&r.file.interface, format, plot);
    }

    /// The next plot's own file in a format that holds one plot: `path`
    /// for plot 0 (null), else `path.<number + 1>`, which the caller frees.
    fn plotPath(self: *Session, path: []const u8) Allocator.Error!?[]u8 {
        if (self.published == 0) return null;
        return try self.gpa.print("{s}.{d}", .{ path, self.published + 1 });
    }

    /// An empty replacement for the file at `path`; null when `path` is a
    /// device or FIFO.
    fn openReplacement(self: *Session, io: Io, path: []const u8) Error!?*Replacement {
        if (files.isDevice(io, path)) return null;
        assert(self.published == 0); // one `finish` a session: a second file would replace the first
        const r = try self.gpa.create(Replacement);
        errdefer self.gpa.destroy(r);
        r.atomic = try Io.Dir.cwd().createFileAtomic(io, path, .{ .replace = true });
        errdefer r.atomic.deinit(io);
        r.file = r.atomic.file.writer(io, &r.buffer);
        return r;
    }

    /// Closes `r` and deletes its temporary file, leaving the destination
    /// as it was.
    fn dropReplacement(self: *Session, r: *Replacement) void {
        r.atomic.deinit(r.file.io);
        self.gpa.destroy(r);
    }
};

// ---- tests ----

test "session: appended plots are each written once and published at finish (#179)" {
    for ([_]Format{ .binary, .ascii, .print }) |format| {
        const io = std.testing.io;
        const a = std.testing.allocator;
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        const path = try a.print(".zig-cache/tmp/{s}/sweep.raw", .{tmp.sub_path});
        defer a.free(path);
        try tmp.dir.writeFile(io, .{ .sub_path = "sweep.raw", .data = "old" });
        // The oracle: each plot encoded alone, back to back.
        var want: Io.Writer.Allocating = .init(a);
        defer want.deinit();
        var session = try Session.init(a, .{ .format = format, .path = path });
        defer session.deinit();
        for ([_][]const u8{ "step 1", "step 2", "step 3" }, 0..) |name, k| {
            const value: [1]f64 = .{@floatFromInt(k)};
            const plot: Plot = .{ .title = "sweep", .result = .{
                .plotname = name,
                .varnames = &.{"v(out)"},
                .is_complex = false,
                .npoints = 1,
                .data = &value,
            } };
            try session.publish(io, plot);
            try files.encode(&want.writer, format, plot);
            const during = try tmp.dir.readFileAlloc(io, "sweep.raw", a, .unlimited);
            defer a.free(during);
            try std.testing.expectEqualStrings("old", during);
        }
        try session.finish(io);
        const got = try tmp.dir.readFileAlloc(io, "sweep.raw", a, .unlimited);
        defer a.free(got);
        try std.testing.expectEqualStrings(want.written(), got);
    }
}

test "session: plots never finished leave the previous file intact (#179)" {
    const io = std.testing.io;
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try a.print(".zig-cache/tmp/{s}/plots.raw", .{tmp.sub_path});
    defer a.free(path);
    try tmp.dir.writeFile(io, .{ .sub_path = "plots.raw", .data = "previous run" });
    const plot: Plot = .{ .title = "t", .result = .{ .plotname = "op", .varnames = &.{"v(out)"}, .is_complex = false, .npoints = 1, .data = &.{1} } };
    {
        var session = try Session.init(a, .{ .path = path });
        defer session.deinit();
        try session.publish(io, plot);
        try session.publish(io, plot);
    }
    const kept = try tmp.dir.readFileAlloc(io, "plots.raw", a, .unlimited);
    defer a.free(kept);
    try std.testing.expectEqualStrings("previous run", kept);
    // A device takes each plot in place; there is nothing to rename.
    var device = try Session.init(a, .{ .path = "/dev/null" });
    defer device.deinit();
    try device.publish(io, plot);
    try device.publish(io, plot);
    try std.testing.expectEqual(null, device.pending);
    try device.finish(io);
}

test "session: owned destination and numbered files" {
    const io = std.testing.io;
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try a.print(".zig-cache/tmp/{s}/plots.csv", .{tmp.sub_path});
    defer a.free(path);
    var session = try Session.init(a, .{ .format = .csv, .path = path });
    defer session.deinit();
    @memset(path, 'x');
    const plot: Plot = .{
        .title = "csv",
        .result = .{
            .plotname = "op",
            .varnames = &.{"v(out)"},
            .is_complex = false,
            .npoints = 1,
            .data = &.{1},
        },
    };
    try session.publish(io, plot);
    try session.publish(io, plot);
    try session.finish(io);
    const first = try tmp.dir.readFileAlloc(io, "plots.csv", a, .unlimited);
    defer a.free(first);
    const second = try tmp.dir.readFileAlloc(io, "plots.csv.2", a, .unlimited);
    defer a.free(second);
    try std.testing.expectEqualStrings(first, second);
}

test "session: validation preserves destination and permits a corrected publication" {
    const io = std.testing.io;
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try a.print(".zig-cache/tmp/{s}/plot.s1p", .{tmp.sub_path});
    defer a.free(path);
    try tmp.dir.writeFile(io, .{ .sub_path = "plot.s1p", .data = "existing" });
    var session = try Session.init(a, .{ .format = .touchstone, .path = path });
    defer session.deinit();
    var plot: Plot = .{
        .title = "s1p",
        .result = .{
            .plotname = "sp",
            .varnames = &.{ "frequency", "S(2,2)" },
            .is_complex = true,
            .npoints = 1,
            .data = &.{ 1e9, 0, 1, 0 },
        },
    };
    try std.testing.expectError(error.NotSParameterData, session.publish(io, plot));
    const old = try tmp.dir.readFileAlloc(io, "plot.s1p", a, .unlimited);
    defer a.free(old);
    try std.testing.expectEqualStrings("existing", old);
    plot.result.varnames = &.{ "frequency", "S(1,1)" };
    try session.publish(io, plot);
    try session.finish(io);
}

test "session: writer failure is terminal and does not acknowledge output" {
    const io = std.testing.io;
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try a.print(".zig-cache/tmp/{s}/missing/plot.raw", .{tmp.sub_path});
    defer a.free(path);
    var session = try Session.init(a, .{ .path = path });
    defer session.deinit();
    const plot: Plot = .{
        .title = "bad path",
        .result = .{
            .plotname = "op",
            .varnames = &.{"v(out)"},
            .is_complex = false,
            .npoints = 1,
            .data = &.{1},
        },
    };
    try std.testing.expectError(error.FileNotFound, session.publish(io, plot));
    try std.testing.expectEqual(@as(u32, 0), session.published);
    try std.testing.expectError(error.DeliveryFailed, session.publish(io, plot));
    try std.testing.expectError(error.DeliveryFailed, session.finish(io));
}

test "session: without a path plots are counted, not written" {
    var session = try Session.init(std.testing.allocator, .{ .format = .csv });
    defer session.deinit();
    const plot: Plot = .{ .title = "t", .result = .{ .plotname = "op", .varnames = &.{"v(out)"}, .is_complex = false, .npoints = 1, .data = &.{1} } };
    try session.publish(std.testing.io, plot);
    try session.publish(std.testing.io, plot);
    try std.testing.expectEqual(@as(u32, 2), session.published);
    session.published = std.math.maxInt(u32);
    try std.testing.expectError(error.TooManyPlots, session.publish(std.testing.io, plot));
}

test "session: every allocation failure is reported and leaks nothing" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    defer a.free(dir);
    const S = struct {
        fn run(gpa: std.mem.Allocator, base: []const u8) !void {
            const io = std.testing.io;
            var path_buf: [256]u8 = undefined;
            const op: Plot = .{ .title = "t", .result = .{ .plotname = "op", .varnames = &.{"v(a)"}, .is_complex = false, .npoints = 1, .data = &.{1} } };
            // Two plots of one file, then the rename.
            var raw = try Session.init(gpa, .{ .path = try std.fmt.bufPrint(&path_buf, "{s}/a.raw", .{base}) });
            defer raw.deinit();
            try raw.publish(io, op);
            try raw.publish(io, op);
            try raw.finish(io);
            // Numbered one-plot files.
            var csv = try Session.init(gpa, .{ .format = .csv, .path = try std.fmt.bufPrint(&path_buf, "{s}/a.csv", .{base}) });
            defer csv.deinit();
            try csv.publish(io, op);
            try csv.publish(io, op);
        }
    };
    try std.testing.checkAllAllocationFailures(a, S.run, .{dir});
}
