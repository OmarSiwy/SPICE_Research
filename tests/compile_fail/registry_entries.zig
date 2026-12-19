//! Compile-fail root: forces the entry table of the registry under test, so
//! a file of that registry that does not meet its contract fails the build.
//! `build.zig` compiles this once per failing fixture directory.
//! Cites: build brief 4.10 ("A non-conforming analysis file").
//!
//! Contents: one comptime reference.

const registry = @import("registry_under_test");

comptime {
    _ = registry.entries;
}
