//! What the ABI asks for and a model that comes as LLVM IR text does not
//! have (`build/models.zig`): values it names of itself, of which there are then
//! none, and a kernel's window for a card, which nobody calls, for it
//! has no image. The core so asks every model the same question.
//! Cites: docs/DECISIONS.md ML14.
//!
//! Contents:
//! - `pub fn exportNames(comptime name: []const u8) void`: `abi.Inside` of model `name`.
//! - `pub fn exportWindow(comptime name: []const u8) void`: `abi.Admission.window` of kernel `name`.

const abi = @import("vera_abi");

const none: abi.Names = .{ .count = 0, .list = &.{} };

/// Exports `names`, of which there are none, and `values`, for model `name`. Call it once a model, from a `comptime` block.
pub fn exportNames(comptime name: []const u8) void {
    @export(&none, .{ .name = abi.symbol("", name, "names") });
    @export(&values, .{ .name = abi.symbol("", name, "values") });
}

/// Exports `window` for kernel `name`, which must not be called. Call it once a kernel, from a `comptime` block.
pub fn exportWindow(comptime name: []const u8) void {
    @export(&window, .{ .name = abi.symbol("", name, "window") });
}

// ---- private ----

fn values(_: *const abi.Chunk) callconv(.c) void {}

fn window(_: *const abi.Window, _: usize) callconv(.c) void {
    @trap();
}
