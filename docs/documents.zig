//! The documents a test reads, as compile inputs: an edit to one rebuilds
//! and reruns the test that reads it, so the check is keyed on the file's
//! contents like any other input of the build. This file sits in `docs/`
//! because Zig embeds only files under a module's own directory.
//! Cites: ESpice `AGENTS.md`, "Builds" (every file read at run time is a declared input).
//!
//! Contents:
//! - `pub const testing: []const u8`: docs/TESTING.md.
//! - `pub const guide`: the pages of docs/frontend/, name and text.

/// docs/TESTING.md, whose known-gap table `tests/known_gaps.zig` checks.
pub const testing = @embedFile("TESTING.md");

/// The guide to the netlist language, whose decks `tests/frontend_guide.zig` runs.
pub const guide = [_][2][]const u8{
    .{ "README.md", @embedFile("frontend/README.md") },
    .{ "1-first-netlists.md", @embedFile("frontend/1-first-netlists.md") },
    .{ "2-language.md", @embedFile("frontend/2-language.md") },
    .{ "3-elements.md", @embedFile("frontend/3-elements.md") },
    .{ "4-sources.md", @embedFile("frontend/4-sources.md") },
    .{ "5-models.md", @embedFile("frontend/5-models.md") },
    .{ "6-blocks.md", @embedFile("frontend/6-blocks.md") },
    .{ "7-analyses.md", @embedFile("frontend/7-analyses.md") },
    .{ "8-test-benches.md", @embedFile("frontend/8-test-benches.md") },
    .{ "9-refusals.md", @embedFile("frontend/9-refusals.md") },
    .{ "reference.md", @embedFile("frontend/reference.md") },
};
