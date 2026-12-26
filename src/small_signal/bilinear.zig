//! What a device's admittance does between two phasors: staged partials of
//! some devices of one batch, a response `X` and an adjoint `Y` per frequency
//! in; `Y . (dG + j w dC) X` of each device per frequency out, from its own
//! cells, no matrix assembled. And how that product over the whole circuit
//! moves with the operating point: per frequency its gradient by every
//! unknown. A device's admittance follows its own unknowns alone, so moving
//! one of them on every device of a batch at once gives that column for all:
//! four evaluations a batch and unknown of its model, whatever the circuit's
//! size and however many parameters then ask.
//! Cites: Director and Rohrer 1969 (the adjoint) through circuit-sim-by-hand
//! `analyses/05-noise-and-sensitivity-adjoint.md`; Abramowitz and Stegun
//! 25.3.6 (the differences); docs/DECISIONS.md SN1.
//!
//! Contents:
//! - `pub const Phasors = struct`: a response and an adjoint per frequency.
//! - `pub fn admittance(circuit: *const Circuit, layout: assembly.Layout, index: u32, first: u32, end: u32, cells: []const f64, phasors: Phasors, out: [][2]f64) void`
//! - `pub fn gradient(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, at: At, phasors: Phasors, out: [2][]f64) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const solver = @import("solver");
const assembly = @import("assembly");
const changed = @import("changed.zig");
const At = changed.At;
const Circuit = core.circuit.Circuit;
const laneIndex = core.lanes.laneIndex;

/// The response `X` and the adjoint `Y` per frequency, `omega` in radians a
/// second, each at `laneIndex(unknown, frequency, omega.len)`.
pub const Phasors = struct { omega: []const f64, response: solver.linear.sparse_lu.Split([]const f64), adjoint: solver.linear.sparse_lu.Split([]const f64) };

/// How far an unknown is moved: 0.1 mV, 1/250 of `kT/q`, whose fourth power
/// is under 1e-9.
const reach = 1e-4;

/// Writes `Y . (dG + j w dC) X` of devices `first .. end` of batch `index`
/// into `out`, one device after the other, `omega.len` frequencies each.
/// `cells` holds the batch's staged outputs of those devices, or differences
/// of them, output by output, a device each. Allocates nothing.
/// Asserts the sizes.
pub fn admittance(circuit: *const Circuit, layout: assembly.Layout, index: u32, first: u32, end: u32, cells: []const f64, phasors: Phasors, out: [][2]f64) void {
    const batch = circuit.batches[index];
    const record = device.layoutOf(device.kindOf(batch));
    const outputs = layout.staged[index].outputs;
    const count: usize = end - first;
    const frequencies = phasors.omega.len;
    assert(cells.len == outputs.len * count);
    assert(out.len == count * frequencies);
    @memset(out, .{ 0, 0 });
    for (outputs, 0..) |output, position| {
        if (output.plane != .g and output.plane != .c) continue;
        const values = cells[position * count ..][0..count];
        var buffer: [assembly.places_max]assembly.Place = undefined;
        for (assembly.placesOf(record, output, &buffer)) |place| for (values, 0..) |value, device_index| {
            const instance: u32 = @intCast(first + device_index);
            const row = batch.unknownOf(place.row, instance);
            const column = batch.unknownOf(place.column.?, instance);
            if (row == .none or column == .none) continue; // ground's
            const signed = if (place.minus) -value else value;
            for (out[device_index * frequencies ..][0..frequencies], phasors.omega, 0..) |*sum, omega, lane| {
                const y = laneIndex(row.index(), lane, frequencies);
                const x = laneIndex(column.index(), lane, frequencies);
                const re = phasors.adjoint.re[y] * phasors.response.re[x] - phasors.adjoint.im[y] * phasors.response.im[x];
                const im = phasors.adjoint.re[y] * phasors.response.im[x] + phasors.adjoint.im[y] * phasors.response.re[x];
                if (output.plane == .g) {
                    sum[0] += signed * re;
                    sum[1] += signed * im;
                } else {
                    sum[0] -= signed * omega * im;
                    sum[1] += signed * omega * re;
                }
            }
        };
    }
}

/// Writes the gradient of `Y . (G + j w C) X` by the operating point, the
/// phasors held, into `out`: its real part and its imaginary part, each at
/// `laneIndex(unknown, frequency, omega.len)`. A batch of the step-size plane
/// has a constant admittance and adds nothing. Leaves the cells of `at.stage`
/// at a moved point. Errors: `OutOfMemory`. Asserts the sizes.
pub fn gradient(gpa: Allocator, circuit: *const Circuit, layout: assembly.Layout, at: At, phasors: Phasors, out: [2][]f64) Allocator.Error!void {
    const frequencies = phasors.omega.len;
    for (out) |part| {
        assert(part.len == circuit.unknown_count * frequencies);
        @memset(part, 0);
    }
    var room: usize = 0;
    var devices: usize = 0;
    for (circuit.batches, layout.staged) |batch, staged| {
        room = @max(room, staged.outputs.len * batch.instance_count);
        devices = @max(devices, batch.instance_count);
    }
    const cells = try gpa.alloc(f64, room);
    defer gpa.free(cells);
    const products = try gpa.alloc([2]f64, devices * frequencies);
    defer gpa.free(products);
    for (circuit.batches, 0..) |batch, index| {
        if (batch.plane == .step_size) continue;
        const count = batch.instance_count;
        const differences = cells[0 .. layout.staged[index].outputs.len * count];
        for (0..batch.terminal_count + batch.internal_count) |unknown| {
            if (batch.merges.len > 0 and batch.merges[unknown] != unknown) continue; // moves with the one it merges into
            @memset(differences, 0);
            for (changed.offsets, changed.weights) |offset, weight| {
                assembly.linearizeInstances(circuit, layout, at.stage, at.x, index, 0, count, .{ .unknown = @intCast(unknown), .volts = offset * reach }, at.pool, at.width, at.site);
                const first = layout.cell(.from(index), 0, 0);
                for (differences, at.stage.cells[first..][0..differences.len]) |*sum, cell| sum.* += weight / reach * cell;
            }
            const sums = products[0 .. count * frequencies];
            admittance(circuit, layout, @intCast(index), 0, count, differences, phasors, sums);
            for (0..count) |instance| {
                const moved = batch.unknownOf(@intCast(unknown), @intCast(instance));
                if (moved == .none) continue; // ground does not move
                for (sums[instance * frequencies ..][0..frequencies], 0..) |sum, lane| {
                    for (out, sum) |part, value| part[laneIndex(moved.index(), lane, frequencies)] += value;
                }
            }
        }
    }
}
