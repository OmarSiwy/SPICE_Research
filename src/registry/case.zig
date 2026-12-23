//! The contract of a bench case file (`bench/<name>.zig`): what a known case
//! must declare, and the row the registry keeps of it. A case names the
//! win-table row it stands for, its size parameters, a generator that
//! builds its circuit through the public builder API, the queries to run
//! (one per parameter row of its analysis), the region the research says
//! should bind with the evidence for it, and whether it runs today.
//! Cites: build brief 4.11 ("Known cases live in `bench/`"); the bench
//! builder's brief, item 1; docs/ARCHITECTURE.md section 6.4; docs/BENCH.md.
//!
//! Contents:
//! - `pub const Status = union(enum)`: whether a case runs today, or the piece it waits for.
//! - `pub const required`: the declarations every bench case has.
//! - `pub fn Entry(comptime Analysis: type) type`: the registry's row of one case.
//! - `pub fn entry(comptime M: type, comptime path: []const u8, comptime Analysis: type) Entry(Analysis)`

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core");
const probe = @import("probe");
const conform = @import("conform.zig");

/// Whether a case runs today.
pub const Status = union(enum) {
    /// The analysis the case stands for is built: its queries are the case.
    runnable,
    /// The analysis the case stands for is not built; the text names the
    /// missing piece. The case's queries are the part of its dependency
    /// graph that exists (the operating point every transient, steady-state
    /// and noise analysis starts from), so its circuit and those regions are
    /// measured, and no weakest region is named for it.
    gap: []const u8,
};

/// The declarations every bench case has. `Size` is the case's own struct
/// of size parameters, and the types of `size`, `build` and `points` are
/// built from it. The element type of `points` must be the parameter row of
/// `analysis`; the registry cannot see the analyses' types (they import
/// it), so the bench runner checks that one, naming the file.
pub const required = [_]conform.Required{
    .{ .name = "name", .signature = "pub const name: []const u8", .shape = .text },
    .{ .name = "row", .signature = "pub const row: []const u8", .shape = .text },
    .{ .name = "Size", .signature = "pub const Size: type", .shape = .type_declaration },
    .{ .name = "size", .signature = "pub const size: Size", .shape = .{ .signature = SizeOf } },
    .{ .name = "build", .signature = "pub fn build(gpa: Allocator, size: Size) Allocator.Error!core.circuit.Circuit", .shape = .{ .signature = Build } },
    .{ .name = "analysis", .signature = "pub const analysis = .<file in src/analysis>", .shape = .link },
    .{ .name = "points", .signature = "pub fn points(arena: Allocator, size: Size) Allocator.Error![]const <analysis>.Params", .shape = .{ .signature = Points } },
    .{ .name = "expected_binding", .signature = "pub const expected_binding: probe.Region", .shape = .{ .exactly = probe.Region } },
    .{ .name = "evidence", .signature = "pub const evidence: []const u8", .shape = .text },
    .{ .name = "status", .signature = "pub const status: registry.case.Status", .shape = .{ .exactly = Status } },
};

/// The registry's row of one case: the plain data a listing and a report
/// read without instantiating the case. `Analysis` is the tag enum of the
/// analysis registry.
pub fn Entry(comptime Analysis: type) type {
    return struct {
        name: []const u8,
        /// The win-table row the case stands for.
        row: []const u8,
        /// Its size parameters as `field=value` pairs, for a report.
        size: []const u8,
        analysis: Analysis,
        /// The region the research says should bind.
        expected_binding: probe.Region,
        /// What that expectation rests on, citing the brief or a report.
        evidence: []const u8,
        status: Status,
    };
}

/// Checks the file at `path` against `required`, and that its `name` is
/// its file's stem (the name `bench -- <name>` selects and the TSV keys on), and
/// returns its row. A file that does not conform fails the build with a
/// message naming `path`.
pub fn entry(comptime M: type, comptime path: []const u8, comptime Analysis: type) Entry(Analysis) {
    comptime conform.conform(M, path, &required, Analysis);
    comptime {
        // The registry evaluates every case's row in one comptime scope, and
        // each stem costs about 800 branches: room for some 60 cases.
        @setEvalBranchQuota(50_000);
        const stem = std.fs.path.stem(path);
        if (!std.mem.eql(u8, M.name, stem)) @compileError(path ++ ": declaration `name` is \"" ++ M.name ++
            "\", expected the file's stem, \"" ++ stem ++ "\"");
    }
    return .{
        .name = M.name,
        .row = M.row,
        .size = comptime sizeText(M.Size, M.size),
        .analysis = conform.linkedTag(Analysis, M.analysis),
        .expected_binding = M.expected_binding,
        .evidence = M.evidence,
        .status = M.status,
    };
}

// ---- private ----

/// The type `size` must have: the file's own `Size`.
fn SizeOf(comptime M: type) type {
    return M.Size;
}

/// The type `build` must have: the file's `Size` in, a circuit out.
fn Build(comptime M: type) type {
    return fn (gpa: Allocator, size: M.Size) Allocator.Error!core.circuit.Circuit;
}

/// The type `points` must have: the file's `Size` in, a slice of parameter
/// rows out. The row type is read off the declaration, so a declaration
/// that is no such function gets `void`, which never matches.
fn Points(comptime M: type) type {
    const Row = rowOf(@TypeOf(M.points)) orelse return void;
    return fn (arena: Allocator, size: M.Size) Allocator.Error![]const Row;
}

/// The element of `[]const Row` in a function returning `E![]const Row`, or null.
fn rowOf(comptime F: type) ?type {
    const function = switch (@typeInfo(F)) {
        .@"fn" => |function| function,
        else => return null,
    };
    const returned = function.return_type orelse return null;
    const payload = switch (@typeInfo(returned)) {
        .error_union => |union_info| union_info.payload,
        else => return null,
    };
    const slice = switch (@typeInfo(payload)) {
        .pointer => |pointer| pointer,
        else => return null,
    };
    if (slice.size != .slice) return null;
    if (!slice.attrs.@"const") return null;
    return slice.child;
}

/// `size` as space-separated `field=value` pairs, the fields in declaration order.
fn sizeText(comptime Size: type, comptime size: Size) []const u8 {
    comptime {
        // Formatting a float at compile time takes thousands of branches,
        // and every case's text counts against one registry's budget.
        @setEvalBranchQuota(100_000);
        var text: []const u8 = "";
        for (@typeInfo(Size).@"struct".field_names) |field| {
            const separator = if (text.len == 0) "" else " ";
            text = text ++ std.fmt.comptimePrint("{s}{s}={any}", .{ separator, field, @field(size, field) });
        }
        return text;
    }
}

// ---- tests ----

const Conforming = struct {
    pub const name = "conforming";
    pub const row = "Pre-layout, single circuit";
    pub const Size = struct { stages: u32, volts: f64 };
    pub const size: Size = .{ .stages = 3, .volts = 0.5 };
    pub fn build(gpa: Allocator, at: Size) Allocator.Error!core.circuit.Circuit {
        _ = gpa;
        _ = at;
        unreachable;
    }
    pub const analysis = .op;
    pub const Point = struct { volts: f64 };
    pub fn points(arena: Allocator, at: Size) Allocator.Error![]const Point {
        _ = at;
        return arena.alloc(Point, 0);
    }
    pub const expected_binding: probe.Region = .evaluate;
    pub const evidence = "a test";
    pub const status: Status = .{ .gap = "nothing" };
};

test entry {
    // Oracle: a hand-written namespace that meets every row; its row read back field by
    // field, the size text written by hand. The failing side is the compile-fail cases
    // over tests/registry/case_*, which must fail with this file's messages.
    const Analysis = enum { ac, op };
    const row = comptime entry(Conforming, "tests/conforming.zig", Analysis);
    try std.testing.expectEqualStrings("conforming", row.name);
    try std.testing.expectEqualStrings("stages=3 volts=0.5", row.size);
    try std.testing.expectEqual(Analysis.op, row.analysis);
    try std.testing.expectEqual(probe.Region.evaluate, row.expected_binding);
    try std.testing.expectEqualStrings("nothing", row.status.gap);
}

test rowOf {
    // Oracle: the row types written by hand for each declaration shape.
    try std.testing.expectEqual(@as(?type, u8), comptime rowOf(fn (Allocator, u32) Allocator.Error![]const u8));
    try std.testing.expectEqual(@as(?type, null), comptime rowOf(fn (Allocator, u32) Allocator.Error![]u8));
    try std.testing.expectEqual(@as(?type, null), comptime rowOf(fn (Allocator, u32) []const u8));
    try std.testing.expectEqual(@as(?type, null), comptime rowOf(u32));
}
