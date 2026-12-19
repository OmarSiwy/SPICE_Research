//! Suite: the generated registries over `tests/registry/techniques` and
//! `tests/registry/analyses`. Two directories of conforming files in; the tag
//! lists, the entry rows and the link between the two registries out.
//! Cites: build brief 4.5; docs/ARCHITECTURE.md section 8.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const techniques = @import("fixture_techniques");
const analyses = @import("fixture_analyses");

// ---- private ----

fn expectNames(expected: []const []const u8, actual: []const []const u8) !void {
    try testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |e, a| try testing.expectEqualStrings(e, a);
}

test "a registry holds one tag per file, sorted by name" {
    // Oracle: the file names in the two fixture directories, typed here. Names are
    // compared, never counts.
    try expectNames(&.{ "mna", "nodal" }, @typeInfo(techniques.Tag).@"enum".field_names);
    try expectNames(&.{ "ac", "op" }, @typeInfo(analyses.Tag).@"enum".field_names);
}

test "entries carry each file's declarations in tag order" {
    // Oracle: the declarations written in the fixture files, typed here.
    try testing.expectEqualStrings("fixture mna", techniques.entries[@backingInt(techniques.Tag.mna)].name);
    try testing.expectEqualStrings("fixture nodal", techniques.entries[@backingInt(techniques.Tag.nodal)].name);
    const ac = analyses.entries[@backingInt(analyses.Tag.ac)];
    const op = analyses.entries[@backingInt(analyses.Tag.op)];
    try testing.expectEqualStrings("fixture ac", ac.name);
    try testing.expect(ac.forms_lane_batches);
    try testing.expect(!op.forms_lane_batches);
    try testing.expect(ac.requires.eql(.initMany(&.{ .fq_split, .complex_solves })));
    try testing.expect(techniques.entries[0].provides.contains(.analytic_jacobians));
}

test "an analysis's default technique resolves to a tag of the technique registry" {
    // Oracle: the enum literals written in the fixture files.
    try testing.expectEqual(techniques.Tag.nodal, analyses.entries[@backingInt(analyses.Tag.ac)].default_technique);
    try testing.expectEqual(techniques.Tag.mna, analyses.entries[@backingInt(analyses.Tag.op)].default_technique);
}

test "Module(tag) is the file's own namespace" {
    // Oracle: a declaration only that file holds.
    try testing.expectEqualStrings("fixture op", analyses.Module(.op).name);
    try testing.expectEqual(@as(u32, 1), (analyses.Module(.ac).Params{}).points);
}
