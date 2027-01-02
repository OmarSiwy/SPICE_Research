//! The devices of a window on a card that have no image there: their iterates, as the card shows them, in; what each stages
//! at every step, at its iterate, as the card's transistors leave it, out. The host evaluates them by its own assembly, on a
//! circuit of those batches alone, a lane a slot, so that a step keeps the points its limiters start from as it moves.
//! Of a few devices beside thousands this costs one more wait a round.
//! Cites: `src/device/assembly/root.zig` (`linearize`), `src/device/vera/window.zig` (what a transistor leaves).
//!
//! Contents:
//! - `pub const Host = struct`
//!     - `pub fn init(host: *Host, memory: Allocator, queue: anytype, view: *const View, circuit: *const Circuit, made: *const Tables) !void`
//!     - `pub fn evaluate(host: *Host, round: *const Round, lanes: usize, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void`

const std = @import("std");
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const assembly = @import("assembly");
const abi = @import("model_abi");
const layout = @import("view.zig");
const tables = @import("tables.zig");
const Allocator = std.mem.Allocator;
const Circuit = core.circuit.Circuit;
const Round = layout.Round;
const View = layout.View;

/// Invariant: `x` has the layout of the card's, unknown by unknown as the circuit numbers them, then ground's zeros;
/// of what no device reads nothing is ever written.
pub const Host = struct {
    circuit: Circuit,
    layout: assembly.Layout,
    stage: assembly.Stage,
    x: []f64,
    made: *const tables.Tables,
    /// What comes up from the card, and what goes down: `made.filled` of its cells and partials.
    shown: []f64,
    cells: []f64,
    partials: []f32,
    /// By slot, whether a device was evaluated elsewhere than at its iterate.
    limited: []bool,

    /// Everything lives in `memory` and in the queue. `made` must outlive it.
    pub fn init(host: *Host, memory: Allocator, queue: anytype, view: *const View, circuit: *const Circuit, made: *const tables.Tables) (exec.Error || Allocator.Error)!void {
        const batches = try memory.alloc(core.circuit.Batch, made.beside.len);
        var parts: std.ArrayList(core.circuit.Part) = .empty;
        for (batches, made.beside, 0..) |*batch, beside, index| {
            batch.* = circuit.batches[beside.batch];
            const first = parts.items.len;
            try parts.appendSlice(memory, batch.parts);
            for (parts.items[first..]) |*part| part.batch = @intCast(index);
        }
        host.circuit = circuit.*;
        host.circuit.batches = batches;
        host.circuit.parts = parts.items;
        host.layout = try .init(memory, &host.circuit);
        host.stage = try .init(memory, &host.circuit, host.layout, view.slots, .none);
        @memset(host.stage.limited, 0);
        host.x = try memory.alloc(f64, (@as(usize, circuit.unknown_count) + 1) * view.slots);
        @memset(host.x, 0);
        host.limited = try memory.alloc(bool, view.slots);
        host.made = made;
        host.shown = try queue.staging(f64, made.read.len * view.slots);
        host.cells = try queue.staging(f64, (made.filled[0][1] - made.filled[0][0]) * view.lanes);
        host.partials = try queue.staging(f32, (made.filled[1][1] - made.filled[1][0]) * view.lanes);
        @memset(host.cells, 0);
        @memset(host.partials, 0);
    }

    /// Evaluates every device at the iterates in `shown` of the steps of `round`, `lanes` of them side by side in the card's planes.
    pub fn evaluate(host: *Host, round: *const Round, lanes: usize, pool: *exec.Pool, width: exec.Width, site: assembly.Site) void {
        const stage = &host.stage;
        const slots: usize = stage.lane_count;
        for (host.made.read, 0..) |unknown, at| @memcpy(host.x[unknown * slots ..][0..slots], host.shown[at * slots ..][0..slots]);
        const live = round.slot[0..round.live];
        // A new step is limited against the one it starts from.
        for (live, round.seed[0..round.live]) |slot, seed| if (seed != abi.no_seed) {
            for (host.layout.entries, 0..) |entry, at| stage.limited[at * slots + slot] = host.x[entry * slots + seed];
        };
        // ponytail: the slots at rest are evaluated too, a fifth more; lanes picked out if these devices ever lead.
        assembly.linearize(.iteration, &host.circuit, host.layout, stage, host.x, pool, width, site);
        @memset(host.limited, true);
        assembly.carryCharges(&host.circuit, host.layout, stage, .all, host.limited);
        assembly.limitedLanes(&host.circuit, host.layout, stage, host.limited);
        for (host.made.beside, host.layout.offsets, host.layout.staged) |beside, offsets, staged| for (staged.outputs, beside.first_of, 0..) |output, first, index| {
            const from = stage.cells[device.staging.cellOf(offsets.first_cell, offsets.instance_count, @intCast(index), 0) * slots ..];
            const is_partial = output.plane == .g or output.plane == .c;
            const into = (first - host.made.filled[@intFromBool(is_partial)][0]) * lanes;
            for (0..offsets.instance_count) |instance| for (live, 0..) |slot, lane| {
                const value = from[instance * slots + slot];
                if (is_partial) host.partials[into + instance * lanes + lane] = @floatCast(value) else host.cells[into + instance * lanes + lane] = value;
            };
        };
        for (host.made.beside, host.circuit.batches, host.layout.staged) |beside, batch, staged| for (staged.outputs, beside.first_of) |own, slopes| {
            // The node of a noise stands at 0 V behind nothing but a conductance of its own, PSP's with 1e40 siemens while the channel is off, which no entry of a card
            // holds. Its row cut to what one holds, Newton takes it where it did, and no other row knows its current.
            if (own.plane != .g or own.column != own.row or own.row < batch.terminal_count) continue;
            if (for (staged.outputs) |other| {
                if (other.plane == .g and other.column == own.row and other.row != own.row) break true;
            } else false) continue;
            for (0..batch.instance_count * lanes) |element| {
                const slope: f64 = host.partials[(slopes - host.made.filled[1][0]) * lanes + element];
                if (slope > most_siemens) for (staged.outputs, beside.first_of) |other, first| if (other.row == own.row) switch (other.plane) {
                    .f => host.cells[(first - host.made.filled[0][0]) * lanes + element] *= most_siemens / slope,
                    .g => host.partials[(first - host.made.filled[1][0]) * lanes + element] = if (other.column == own.row) most_siemens else 0,
                    .q, .c => {},
                };
            }
        };
    }
};

/// Under what a card takes for a step that is no number (`kernels.siemens_max`).
const most_siemens = 5e5;
