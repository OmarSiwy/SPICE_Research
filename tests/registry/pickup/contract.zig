//! Fixture contract of the registry pickup test: a file's namespace in, its
//! `name` out. The smallest contract the generator accepts.
//! Cites: docs/ARCHITECTURE.md section 8.
//!
//! Contents:
//! - `pub const file`: `Entry(Linked)` and `entry(M, path, Linked)`.

pub const file = struct {
    pub fn Entry(comptime Linked: type) type {
        _ = Linked;
        return struct { name: []const u8 };
    }

    pub fn entry(comptime M: type, comptime path: []const u8, comptime Linked: type) Entry(Linked) {
        if (!@hasDecl(M, "name")) @compileError(path ++ ": missing declaration `pub const name`");
        return .{ .name = M.name };
    }
};
