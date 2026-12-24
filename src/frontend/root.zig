//! WIP
const std = @import("std");
test {
    _ = @import("index.zig");
    _ = @import("number.zig");
    _ = @import("names.zig");
    _ = @import("cursor.zig");
    _ = @import("files.zig");
    _ = @import("notes.zig");
    _ = @import("outline.zig");
    _ = @import("expression.zig");
    _ = @import("walk.zig");
    _ = @import("template.zig");
    _ = @import("source.zig");
    _ = &@import("walk.zig").walk;
    _ = &@import("template.zig").read;
}
