//! The contract of a technique file (`src/technique/<name>.zig`): what a
//! circuit formulation must declare, and the row the registry keeps of it.
//! Cites: build brief 4.5 ("Technique contract"); docs/ARCHITECTURE.md
//! section 6.3.
//!
//! Contents:
//! - `pub const required`: the declarations every technique file has.
//! - `pub fn Entry(comptime Linked: type) type`: the registry's row of one technique.
//! - `pub fn entry(comptime M: type, comptime path: []const u8, comptime Linked: type) Entry(Linked)`

const std = @import("std");
const core = @import("core");
const conform = @import("conform.zig");

/// The declarations every technique file has. A function is checked for
/// presence and kind; its signature is fixed by its caller in the spine.
pub const required = [_]conform.Required{
    .{ .name = "name", .signature = "pub const name: []const u8", .shape = .text },
    .{ .name = "provides", .signature = "pub const provides: core.requirements.Set", .shape = .{ .exactly = core.requirements.Set } },
    .{ .name = "unknowns", .signature = "pub fn unknowns", .shape = .function },
    .{ .name = "assemble", .signature = "pub fn assemble", .shape = .function },
};

/// The registry's row of one technique. `Linked` is unused: a technique
/// links to no other registry, and the parameter keeps the three contracts
/// one shape for the generator.
pub fn Entry(comptime Linked: type) type {
    comptime std.debug.assert(Linked == void);
    return struct {
        name: []const u8,
        provides: core.requirements.Set,
    };
}

/// Checks the file at `path` against `required` and returns its row. A file
/// that does not conform fails the build with a message naming `path`.
pub fn entry(comptime M: type, comptime path: []const u8, comptime Linked: type) Entry(Linked) {
    comptime conform.conform(M, path, &required, Linked);
    return .{ .name = M.name, .provides = M.provides };
}
