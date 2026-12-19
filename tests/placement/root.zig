//! Suite: placement. The files beside this one hold the tests; this root
//! names them so they compile as one test binary.
//! Cites: build brief 4.9 and 4.10 ("Wrong placement", "A backend trusted
//! before it is proven").
//!
//! Contents: tests only.

test {
    _ = @import("machines.zig");
    _ = @import("replay.zig");
    _ = @import("cases.zig");
    _ = @import("purity.zig");
}
