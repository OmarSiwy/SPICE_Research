//! Suite: the generated registry over `tests/registry/analyses`. A directory
//! of conforming files in; the tag list and the entry rows out.
//! Cites: build brief 4.5; docs/ARCHITECTURE.md section 8.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const analyses = @import("fixture_analyses");

// ---- private ----

fn expectNames(expected: []const []const u8, actual: []const []const u8) !void {
    try testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |e, a| try testing.expectEqualStrings(e, a);
}

test "a registry holds one tag per file, sorted by name" {
    // Oracle: the file names in the fixture directory, typed here. Names are
    // compared, never counts.
    try expectNames(&.{ "ac", "op" }, @typeInfo(analyses.Tag).@"enum".field_names);
}

test "entries carry each file's declarations in tag order" {
    // Oracle: the declarations written in the fixture files, typed here.
    const ac = analyses.entries[@backingInt(analyses.Tag.ac)];
    try testing.expectEqualStrings("fixture ac", ac.name);
    try testing.expect(ac.requires.eql(.initMany(&.{ .fq_split, .complex_solves })));
}

test "Module(tag) is the file's own namespace" {
    // Oracle: a declaration only that file holds.
    try testing.expectEqualStrings("fixture op", analyses.Module(.op).name);
    try testing.expectEqual(@as(u32, 1), (analyses.Module(.ac).Params{}).points);
}
