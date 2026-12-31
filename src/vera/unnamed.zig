//! What `abi.Inside` is for a model whose library names no values of itself:
//! an empty list, and an entry with nothing to write. The build exports it
//! for each model that comes as LLVM IR text (`build/models.zig`), so that
//! the core asks every model the same question.
//! Cites: docs/DECISIONS.md ML12.
//!
//! Contents:
//! - `pub fn exportUnnamed(comptime name: []const u8) void`: exports both under the symbols of model `name`.

const abi = @import("vera_abi");

const none: abi.Names = .{ .count = 0, .list = &.{} };

/// Exports `names`, of which there are none, and `values`, for model `name`. Call it once per model, from a `comptime` block.
pub fn exportUnnamed(comptime name: []const u8) void {
    @export(&none, .{ .name = abi.symbol("", name, "names") });
    @export(&values, .{ .name = abi.symbol("", name, "values") });
}

// ---- private ----

fn values(_: *const abi.Chunk) callconv(.c) void {}
