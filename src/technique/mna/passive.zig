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
const exec = @import("exec");
const solver = @import("solver");
const device = @import("device");
const assembly = @import("assembly");
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;
const PullMap = device.staging.PullMap;
const branches = solver.linear.held.branches;

/// The slots one chunk of the pull fills, some tens of microseconds.
const segments_a_chunk = 1024;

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

        fn fill(context: *const anyopaque, gpa: Allocator, pool: *exec.Pool, lane: usize, weight: f64, out: []f64) Allocator.Error!void {
            const self: *const Self = @ptrCast(@alignCast(context));
            const system = self.system;
            const pattern = system.conductance.pattern;
            const lanes = self.planes.lane_count;
            const slots: usize = pattern.slotCount();
            // Closed over their inner nodes, the devices are so here too, of the means.
            const closed = system.closed != null;
            const cells = (if (closed) self.stage.padded() else self.stage.cells).len / lanes;
            const memory = try gpa.alloc(f64, 2 * slots + cells);
            defer gpa.free(memory);
            const conductance = memory[0..slots];
            const capacitance = memory[slots..][0..slots];
            const means = memory[2 * slots ..];
            if (closed) @memset(means, 0);
            const filling: Filling = .{ .of = self, .lane = lane, .means = means, .conductance = conductance, .capacitance = capacitance };
            for (self.circuit.batches, 0..) |batch, index| if (batch.instance_count > 0) {
                pool.run(@intCast(self.layout.staged[index].outputs.len), &Filling.Batch{ .filling = &filling, .index = index }, Filling.mean);
            };
            for (conductance, 0..) |*value, slot| value.* = self.planes.conductance_step[laneIndex(slot, lane, lanes)];
            @memset(capacitance, 0);
            for (system.capacitance_slots, 0..) |slot, inner| capacitance[slot] = self.planes.capacitance_step[laneIndex(inner, lane, lanes)];
            if (closed) assembly.inner.close(&.{ .blocked = self.stage.blocked, .cells = means, .out = means, .unknowns = &.{}, .lane_count = 1, .weights = &.{weight}, .history = &.{} }, pool);
            pool.run(@intCast(@divCeil(filling.jacobian().slots.len, segments_a_chunk)), &filling, Filling.pull);
            const entry_of: ?[]const u32 = if (system.reduced) |*reduced| reduced.split.entry_of else null;
            try branches(gpa, pattern, system.voltage, conductance, capacitance, weight, entry_of, out);
        }

        /// One lane's planes in the making. What a chunk writes is its own.
        const Filling = struct {
            of: *const Self,
            lane: usize,
            /// Per cell of a conductance output: the output's mean over the instances of its card.
            means: []f64,
            conductance: []f64,
            capacitance: []f64,

            const Batch = struct { filling: *const Filling, index: usize };

            /// The devices' terms: of a system closed over inner nodes the entries that stand for them.
            fn jacobian(filling: *const Filling) *const @TypeOf(filling.of.system.jacobian) {
                return if (filling.of.system.closed) |*closed| closed else &filling.of.system.jacobian;
            }

            fn mean(batch: *const Batch, output: u32, _: u32) void {
                const filling = batch.filling;
                const self = filling.of;
                const plane = self.layout.staged[batch.index].outputs[output].plane;
                const lanes = self.planes.lane_count;
                const instances = self.circuit.batches[batch.index].instance_count;
                const first = self.layout.cell(.from(batch.index), output, 0);
                if (plane != .g and plane != .c) return;
                const from = self.stage.outputOf(self.layout, batch.index, output);
                // A capacitance is each device's own, read where it is staged but by what closes it.
                if (plane == .c) {
                    if (self.layout.closedOf(batch.index) != null) for (filling.means[first..][0..instances], 0..) |*own, instance| {
                        own.* = from.plane[from.first + laneIndex(instance, filling.lane, lanes) * from.step];
                    };
                    return;
                }
                for (self.circuit.batches[batch.index].parts) |part| {
                    var sum: f64 = 0;
                    for (part.first..part.first + part.count) |instance| sum += from.plane[from.first + laneIndex(instance, filling.lane, lanes) * from.step];
                    @memset(filling.means[first + part.first ..][0..part.count], sum / @as(f64, @floatFromInt(part.count)));
                }
            }

            /// The devices' part of the slots of one chunk of segments, each slot a segment's own.
            fn pull(filling: *const Filling, chunk: u32, _: u32) void {
                const self = filling.of;
                const terms = filling.jacobian();
                const lanes = self.planes.lane_count;
                const from = @as(usize, chunk) * segments_a_chunk;
                const end = @min(terms.slots.len, from + segments_a_chunk);
                for (terms.slots[from..end], from..) |slot, segment| {
                    for (termsOf(terms.conductance, segment)) |term| filling.conductance[slot] += if (term.negate) -filling.means[term.cell] else filling.means[term.cell];
                    for (termsOf(terms.capacitance, segment)) |term| {
                        const value = self.stage.cells[laneIndex(term.cell, filling.lane, lanes)];
                        filling.capacitance[slot] += if (term.negate) -value else value;
                    }
                }
            }
        };
    };
}

// ---- private ----

fn termsOf(map: PullMap, segment: usize) @TypeOf(map.terms) {
    return map.terms[map.segment_starts[segment]..map.segment_starts[segment + 1]];
}
