//! What evaluated the devices of a run: a circuit in; per device kind its
//! instances and by which of the three paths they were evaluated, out. A
//! production card its model's straight-line kernels do not admit, or any
//! card in a build whose VerA writes none, takes VerA's own evaluation,
//! several times slower: a time is read beside its path, never alone.
//! Cites: docs/DECISIONS.md VK2, VK3 and VK9.
//!
//! Contents:
//! - `pub const Path = enum`: the three evaluation paths.
//! - `pub const Evaluations = struct`: the instances of each device kind.
//!     - `pub fn of(circuit: *const Circuit) Evaluations`
//!     - `pub fn onPath(evaluations: Evaluations, path: Path) u64`
//!     - `pub fn print(evaluations: Evaluations, writer: *std.Io.Writer, prefix: []const u8) std.Io.Writer.Error!void`
//! - `pub fn pathOf(kind: device.Kind) Path`: the path device kind `kind` takes.

const std = @import("std");
const core = @import("core");
const device = @import("device");
const Circuit = core.circuit.Circuit;

/// How a device's currents, charges and partials are computed.
pub const Path = enum {
    /// A model written in this core, in lanes.
    hand_written,
    /// A production model's straight-line kernel for its card's shape, in lanes.
    kernel,
    /// VerA's own evaluation, one element at a time: the slow path.
    vera,
};

/// The instances of each device kind of one circuit. Plain data, no allocation.
pub const Evaluations = struct {
    instances: std.EnumArray(device.Kind, u64),

    /// Counts the instances of every device batch of `circuit`.
    pub fn of(circuit: *const Circuit) Evaluations {
        var evaluations: Evaluations = .{ .instances = .initFill(0) };
        for (circuit.batches) |batch| evaluations.instances.getPtr(device.kindOf(batch)).* += batch.instance_count;
        return evaluations;
    }

    /// The instances evaluated by `path`.
    pub fn onPath(evaluations: Evaluations, path: Path) u64 {
        var sum: u64 = 0;
        for (std.enums.values(device.Kind)) |kind| {
            if (pathOf(kind) == path) sum += evaluations.instances.get(kind);
        }
        return sum;
    }

    /// Writes one line per device kind the circuit has: `prefix`, then
    /// `evaluation <model> <path> <instances> <kind>`.
    pub fn print(evaluations: Evaluations, writer: *std.Io.Writer, prefix: []const u8) std.Io.Writer.Error!void {
        for (std.enums.values(device.Kind)) |kind| {
            const instances = evaluations.instances.get(kind);
            if (instances == 0) continue;
            try writer.print("{s}evaluation {t} {t} {d} {t}\n", .{ prefix, device.modelOfKernel(kind), pathOf(kind), instances, kind });
        }
    }
};

/// The path device kind `kind` takes.
pub fn pathOf(kind: device.Kind) Path {
    if (device.handWrittenOf(kind) != null) return .hand_written;
    return if (device.modelOfKernel(kind) != kind) .kernel else .vera;
}

// ---- tests ----

test "a circuit's devices are counted under the path that evaluates them" {
    // Oracle: the counts by hand: two square-law devices, written here, and three BSIM4s
    // whose card was taken off its kernels, so VerA's evaluation is the path in every build.
    const gpa = std.testing.allocator;
    const words = try device.prepare(gpa, .bsim4va, &.{}, &.{});
    defer gpa.free(words);
    device.withoutKernel(.bsim4va, words);
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 2, .batches = 2 });
        errdefer b.deinit();
        const nodes = [2]core.circuit.NodeId{ b.node("a"), b.node("b") };
        const square = try device.card(&b, .sql, .{ .vth = 0.5, .lambda = 0.05 }, 2);
        for (0..2) |_| square.instance(&b, .{ nodes[0], nodes[1], core.circuit.ground }, .{ .k = 1e-4 });
        const bsim4 = try device.productionCard(&b, .bsim4va, words, 3);
        for (0..3) |_| try bsim4.instance(&b, &.{ nodes[0], nodes[1], core.circuit.ground, core.circuit.ground }, &.{});
        break :built try b.finish();
    };
    defer circuit.deinit();
    const evaluations: Evaluations = .of(&circuit);
    try std.testing.expectEqual(@as(u64, 2), evaluations.onPath(.hand_written));
    try std.testing.expectEqual(@as(u64, 0), evaluations.onPath(.kernel));
    try std.testing.expectEqual(@as(u64, 3), evaluations.onPath(.vera));
    var buffer: [256]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try evaluations.print(&writer, "  ");
    try std.testing.expect(std.mem.find(u8, writer.buffered(), "  evaluation bsim4va vera 3 bsim4va\n") != null);
    try std.testing.expect(std.mem.find(u8, writer.buffered(), " kernel ") == null);
}
