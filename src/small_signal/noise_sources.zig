//! The circuit's noise sources: a circuit, its device layout and a lane
//! batch of operating points in; one row per source out, the unknown its
//! current enters and the one it leaves (ground as the plane's last entry),
//! its one-sided density at each operating point, and where it comes from.
//! Device sources are the contract's declarations (`noise_generators`, and
//! `noise` evaluated at the point): the five models declare thermal noise
//! (RT, LRS's series resistance), shot noise (EM1's two junctions) and the
//! channel's thermal noise (SQL); the contract's `noise` takes no
//! frequency, so no model can declare flicker noise. Linear resistors add
//! their thermal noise, `4 k T G`, at `temperature_kelvin`. A density is in
//! the square of its row's unit per hertz: A^2/Hz on a node row, V^2/Hz on a
//! branch row (LRS's series voltage).
//! Cites: circuit-sim-by-hand `00-shared-example.md` section 2 (the noise
//! column) and `analyses/05-noise-and-sensitivity-adjoint.md` section 2
//! (the sources of the shared circuit, a source between two rows);
//! docs/DEVICE_INTERFACE.md section 2 (`noise_generators`, `noise`).
//!
//! Contents:
//! - `pub const temperature_kelvin`: the temperature of the linear resistors' noise.
//! - `pub const Sources = struct`: every source of a circuit.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, point_count: u32) Allocator.Error!Sources`
//!     - `pub fn deinit(sources: *Sources, gpa: Allocator) void`
//!     - `pub fn evaluate(sources: *Sources, circuit: *const Circuit, layout: assembly.Layout, x: []const f64) void`
//! - `pub fn count(circuit: *const Circuit) u32`: how many sources a circuit has.
//! - `pub fn name(arena: Allocator, circuit: *const Circuit, source: u32) Allocator.Error![]const u8`: a source's name.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const assembly = @import("assembly");
const laneIndex = core.lanes.laneIndex;
const contract = device.contract;
const Circuit = core.circuit.Circuit;
const Lanes = core.lanes.Lanes;

/// The temperature of a linear resistor's thermal noise: the circuit
/// carries none of its own, and the five models' cards default to 300 K.
pub const temperature_kelvin = 300.0;

/// Every noise source of a circuit at a lane batch of operating points.
/// One row per source, device generators batch by batch, generator by
/// generator, instance by instance, then the linear resistors.
pub const Sources = struct {
    count: u32,
    point_count: u32,
    /// The unknown each source's current enters, `ground` for ground.
    row: []u32,
    /// The unknown it leaves through, `ground` for ground.
    return_row: []u32,
    /// `density[source * point_count + point]`, one-sided.
    density: []f64,
    /// The row index that stands for ground: the unknown count.
    ground: u32,

    /// Lays out the sources of `circuit` for `point_count` operating
    /// points; densities come with `evaluate`. Caller owns the result and
    /// must `deinit` it with `gpa`.
    /// Asserts that `point_count >= 1`.
    pub fn init(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, point_count: u32) Allocator.Error!Sources {
        assert(point_count >= 1);
        const total = count(circuit);
        const rows = try gpa.alloc(u32, 2 * @as(usize, total));
        errdefer gpa.free(rows);
        const density = try gpa.alloc(f64, @as(usize, total) * point_count);
        var sources: Sources = .{
            .count = total,
            .point_count = point_count,
            .row = rows[0..total],
            .return_row = rows[total..],
            .density = density,
            .ground = circuit.unknown_count,
        };
        var next: u32 = 0;
        for (circuit.batches, layout.offsets) |batch, offsets| switch (device.kindOf(batch)) {
            inline else => |kind| {
                const D = device.Device(kind);
                if (comptime contract.generatorCount(D) > 0) for (D.noise_generators) |generator| {
                    for (0..batch.instance_count) |instance| {
                        const entry = offsets.first_unknown + @as(usize, @intFromEnum(generator.row)) * offsets.instance_count + instance;
                        sources.row[next] = layout.entries[entry];
                        sources.return_row[next] = if (generator.return_row) |back|
                            layout.entries[offsets.first_unknown + @as(usize, @intFromEnum(back)) * offsets.instance_count + instance]
                        else
                            sources.ground;
                        next += 1;
                    }
                };
            },
        };
        const resistors = circuit.resistors;
        for (resistors.a, resistors.b) |a, b| {
            sources.row[next] = rowOf(a, sources.ground);
            sources.return_row[next] = rowOf(b, sources.ground);
            next += 1;
        }
        assert(next == total);
        return sources;
    }

    /// Frees what `init` allocated, with the same `gpa`.
    pub fn deinit(sources: *Sources, gpa: Allocator) void {
        gpa.free(sources.row.ptr[0 .. 2 * @as(usize, sources.count)]);
        gpa.free(sources.density);
        sources.* = undefined;
    }

    /// Writes every source's density at each operating point: `x` holds
    /// the points, `x[unknown * point_count + point]`, then ground at zero
    /// (`Linearized.x`). Each device generator is the model's `noise` at
    /// its instance's unknowns, evaluated one point at a time; a linear
    /// resistor's is `4 k T G`. Allocates nothing.
    /// Asserts the size of `x`.
    pub fn evaluate(sources: *Sources, circuit: *const Circuit, layout: assembly.Layout, x: []const f64) void {
        const points = sources.point_count;
        assert(x.len == @as(usize, layout.entry_count) * points);
        var next: usize = 0;
        for (circuit.batches, layout.offsets) |batch, offsets| switch (device.kindOf(batch)) {
            inline else => |kind| {
                const D = device.Device(kind);
                const generators = comptime contract.generatorCount(D);
                const unknowns = comptime contract.unknownCount(D);
                if (generators > 0) {
                    const model = device.modelOf(kind, batch);
                    for (0..batch.instance_count) |instance| for (0..points) |point| {
                        var at: [unknowns]f64 = undefined;
                        for (&at, 0..) |*value, unknown| {
                            value.* = x[laneIndex(layout.entries[offsets.first_unknown + unknown * offsets.instance_count + instance], point, points)];
                        }
                        var fields: contract.Lanes(D.Instance, f64) = undefined;
                        inline for (@typeInfo(D.Instance).@"struct".field_names, 0..) |field_name, field| {
                            @field(fields, field_name) = batch.field(field)[instance];
                        }
                        const densities = contract.noise(D, Lanes(f64, 1), at, model, fields);
                        for (densities, 0..) |density, generator| {
                            sources.density[laneIndex(next + generator * batch.instance_count + instance, point, points)] = density;
                        }
                    };
                    next += generators * batch.instance_count;
                }
            },
        };
        const boltzmann = device.physics.boltzmann;
        for (circuit.resistors.siemens) |siemens| {
            for (0..points) |point| sources.density[laneIndex(next, point, points)] = 4 * boltzmann * temperature_kelvin * siemens;
            next += 1;
        }
        assert(next == sources.count);
    }
};

/// How many noise sources `circuit` has: every generator of every device
/// instance, then one per linear resistor.
pub fn count(circuit: *const Circuit) u32 {
    var total: u32 = @intCast(circuit.resistors.siemens.len);
    for (circuit.batches) |batch| switch (device.kindOf(batch)) {
        inline else => |kind| total += contract.generatorCount(device.Device(kind)) * batch.instance_count,
    };
    return total;
}

/// The name of source `source`, in the order `Sources` lays them out:
/// `<model>.<batch>.<instance>.<generator>` for a device's,
/// `r<index>.thermal` for a linear resistor's. Allocates it from `arena`.
/// Asserts that the source exists.
pub fn name(arena: Allocator, circuit: *const Circuit, source: u32) Allocator.Error![]const u8 {
    assert(source < count(circuit));
    var first: u32 = 0;
    for (circuit.batches, 0..) |batch, batch_index| switch (device.kindOf(batch)) {
        inline else => |kind| {
            const D = device.Device(kind);
            const here = contract.generatorCount(D) * batch.instance_count;
            if (comptime contract.generatorCount(D) > 0) if (source < first + here) {
                const offset = source - first;
                const generator = D.noise_generators[offset / batch.instance_count];
                return std.fmt.allocPrint(arena, "{s}.{d}.{d}.{s}", .{ @tagName(kind), batch_index, offset % batch.instance_count, generator.name });
            };
            first += here;
        },
    };
    return std.fmt.allocPrint(arena, "r{d}.thermal", .{source - first});
}

// ---- private ----

/// The unknown of node `node`, or `ground`.
fn rowOf(node: core.circuit.NodeId, ground: u32) u32 {
    return if (node == core.circuit.ground) ground else node.index();
}
