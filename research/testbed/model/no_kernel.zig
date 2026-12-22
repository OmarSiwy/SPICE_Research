//! Stands in for a straight-line kernel where there is none (`public.sh`): it serves no card, so every evaluation is
//! VerA's own. The counts do not depend on it; the runs take about three times as long.
pub const constant_count = 1;
pub const roots = [_]u8{ 0, 1, 2, 3, 0, 2, 1, 1, 3, 3, 3, 2, 0, 1, 1, 3, 3, 3 };
pub const reference: u8 = 2;
pub const currents = [_]u8{0};
pub const charges = [_]u8{0};
pub const conductances = [_][2]u8{.{ 0, 0 }};
pub const capacitances = [_][2]u8{.{ 0, 0 }};
pub const latches = [_][]const u8{};
pub fn setup(_: anytype, _: *[constant_count]f64) bool {
    return false;
}
pub fn Kernel(comptime W: usize) type {
    _ = W;
    return struct {
        pub fn transient(_: *const [constant_count]f64, _: [*]const [*]const f64, _: [*]const [*]f64, _: usize) void {
            unreachable; // `setup` admits no card
        }
    };
}
