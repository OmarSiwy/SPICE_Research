//! The Newton matrix as if no device had a state: a linearised lane batch
//! in; per lane and step weight a symmetric matrix of branches out, for a
//! factor that is to outlive the iterates (`linear.system.Passive`). The
//! linear elements and the devices' capacitances are what they are at the
//! iterate it is asked at. A conductance is the mean of its output over the
//! instances of its batch, and between two unknowns only the smaller of the
//! two directions counts, so a transconductance leaves nothing and a channel
//! its output conductance. What is left of a row is its branch to ground, or
//! to a node that an ideal source holds.
//!
//! It never enters the system that is solved: the devices' part of every
//! system is read from each device's own cells, this once in a hundred
//! iterations, and only to be factored (owner's rule O-BA; DECISIONS HF2).
//! Cites: `research/testbed/ideas/a-timed.cpp` (`device_free`), by devices
//! there and by outputs of any model here.
//!
//! Contents:
//! - `pub fn Linearised(comptime System: type, comptime Planes: type) type`: a batch to be asked.
//!     - `pub fn passive(self: *const Self) solver.linear.system.Passive`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const solver = @import("solver");
const device = @import("device");
const assembly = @import("assembly");
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;
const PullMap = device.staging.PullMap;
const branches = solver.linear.held.branches;

/// A lane batch linearised at its iterates, on a technique's system and planes.
pub fn Linearised(comptime System: type, comptime Planes: type) type {
    return struct {
        const Self = @This();

        circuit: *const Circuit,
        layout: assembly.Layout,
        system: *const System,
        stage: *const assembly.Stage,
        planes: *const Planes,

        /// The batch as the linear purpose asks it. Borrows `self`.
        pub fn passive(self: *const Self) solver.linear.system.Passive {
            return .{ .context = self, .fill = fill };
        }

        // ---- private ----

        fn fill(context: *const anyopaque, gpa: Allocator, lane: usize, weight: f64, out: []f64) Allocator.Error!void {
            const self: *const Self = @ptrCast(@alignCast(context));
            const system = self.system;
            const pattern = system.conductance.pattern;
            const lanes = self.planes.lane_count;
            const slots: usize = pattern.slotCount();
            const cells = self.stage.cells.len / lanes;
            const memory = try gpa.alloc(f64, 2 * slots + cells);
            defer gpa.free(memory);
            const conductance = memory[0..slots];
            const capacitance = memory[slots..][0..slots];
            const means = memory[2 * slots ..];
            meansInto(self, lane, means);
            for (conductance, 0..) |*value, slot| value.* = self.planes.conductance_step[laneIndex(slot, lane, lanes)];
            @memset(capacitance, 0);
            for (system.capacitance_slots, 0..) |slot, inner| capacitance[slot] = self.planes.capacitance_step[laneIndex(inner, lane, lanes)];
            for (system.jacobian.slots, 0..) |slot, segment| {
                for (termsOf(system.jacobian.conductance, segment)) |term| conductance[slot] += if (term.negate) -means[term.cell] else means[term.cell];
                for (termsOf(system.jacobian.capacitance, segment)) |term| {
                    const value = self.stage.cells[laneIndex(term.cell, lane, lanes)];
                    capacitance[slot] += if (term.negate) -value else value;
                }
            }
            const entry_of: ?[]const u32 = if (system.reduced) |*reduced| reduced.split.entry_of else null;
            try branches(gpa, pattern, system.voltage, conductance, capacitance, weight, entry_of, out);
        }

        /// Each conductance output's mean over its batch's instances, in every instance's cell.
        fn meansInto(self: *const Self, lane: usize, means: []f64) void {
            const lanes = self.planes.lane_count;
            for (self.circuit.batches, 0..) |batch, index| {
                if (batch.instance_count == 0) continue;
                for (self.layout.staged[index].outputs, 0..) |output, at| {
                    if (output.plane != .g) continue;
                    const first = self.layout.cell(.from(index), @intCast(at), 0);
                    var sum: f64 = 0;
                    for (first..first + batch.instance_count) |cell| sum += self.stage.cells[laneIndex(cell, lane, lanes)];
                    @memset(means[first..][0..batch.instance_count], sum / @as(f64, @floatFromInt(batch.instance_count)));
                }
            }
        }
    };
}

// ---- private ----

fn termsOf(map: PullMap, segment: usize) @TypeOf(map.terms) {
    return map.terms[map.segment_starts[segment]..map.segment_starts[segment + 1]];
}
