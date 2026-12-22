pub const name = "bsim4va";
pub const Parameter = struct { name: []const u8, value: f64 };
pub const CardFile = struct { model: []const u8, deck: []const u8 = "", deck_sha256: []const u8 = "", line: []const u8 = "", source: []const u8 = "", parameters: []const Parameter };
pub const card: CardFile = @import("card.zon");
pub const geometry: []const Parameter = &.{ .{ .name = "w", .value = 1e-6 }, .{ .name = "l", .value = 1e-7 } };
pub const sign: f64 = 1;
pub const supply: f64 = 1.2;
