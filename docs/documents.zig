//! The documents a test reads, as compile inputs: an edit to one rebuilds
//! and reruns the test that reads it, so the check is keyed on the file's
//! contents like any other input of the build. This file sits in `docs/`
//! because Zig embeds only files under a module's own directory.
//! Cites: ESpice `AGENTS.md`, "Builds" (every file read at run time is a declared input).
//!
//! Contents:
//! - `pub const testing: []const u8`: docs/TESTING.md.

/// docs/TESTING.md, whose known-gap table `tests/known_gaps.zig` checks.
pub const testing = @embedFile("TESTING.md");
