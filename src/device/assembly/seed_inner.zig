//! Where the inner nodes of devices start when a transient's start does not
//! say: the start's unknowns in; the inner nodes it leaves at zero, those behind a resistance at the volts of
//! its terminal, out. Whoever gives a start by its nodes, as ngspice's `.ic` and `uic` do, cannot name a node
//! inside a device, and at zero volts inside one that stands at the supply it would hold a junction on by all of it.
//! ngspice takes a device's volts from its outer nodes there, without a drop on its resistances. A node that
//! no resistance ties, a floating body or a heat node, starts at zero there and here.
//! Which terminal is a node's own is read from the conductances with every volt at zero, where junctions are off, from the terminals inward.
//! Cites: ngspice 47 `mos1ic.c`, `bjtgetic.c`, `diogetic.c`, `b3soiddgetic.c`; docs/DECISIONS.md DN5.
//!
//! Contents:
//! - `pub fn ask(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool, width: exec.Width, site: Site) bool`
//! - `pub fn seed(circuit: *const Circuit, layout: Layout, stage: *const Stage, x: []f64) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const root = @import("root.zig");
const staged = @import("staged.zig");
const Circuit = core.circuit.Circuit;
const Layout = root.Layout;
const Stage = root.Stage;

const unknowns_max = device.contract.unknowns_max;
const absent = std.math.maxInt(u8);
/// Under this many siemens a node is tied to nothing: a junction at zero volts, a floating body's or a leak.
const tie_least = 1e-9;
/// The share of a node's largest conductance that ties it. A channel at zero volts may conduct more than the resistance
/// beside it, a junction there conducts far less.
const tie_share = 1e-3;

/// Evaluates every device for `seed`, with `x` zero throughout, where some have inner nodes; whether some have.
pub fn ask(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool, width: exec.Width, site: root.Site) bool {
    for (circuit.batches) |batch| {
        if (batch.plane == .iteration and batch.first_internal != .none) break;
    } else return false;
    root.seedLimits(circuit, layout, stage, x, pool);
    root.linearize(.iteration, circuit, layout, stage, x, pool, width, site);
    return true;
}

/// Moves the inner nodes of every device that has them all at zero in `x` to the volts of the terminals they lie
/// behind, and leaves every other unknown. `x` is laid out as `linearize`'s; `stage` is as `ask` left it. Allocates nothing.
pub fn seed(circuit: *const Circuit, layout: Layout, stage: *const Stage, x: []f64) void {
    const lanes = stage.lane_count;
    assert(x.len == @as(usize, layout.entry_count) * lanes);
    for (circuit.parts) |part| {
        const batch = circuit.batches[part.batch];
        const offsets = layout.offsets[part.batch];
        if (batch.plane != .iteration or batch.first_internal == .none or part.count == 0) continue;
        const own = terminalsOf(circuit, layout, stage, part);
        for (@as(usize, part.first) * lanes..@as(usize, part.first + part.count) * lanes) |element| {
            var at: [unknowns_max]usize = undefined;
            var given = false;
            for (at[0 .. batch.terminal_count + batch.internal_count], 0..) |*place, unknown| {
                place.* = core.lanes.laneIndex(layout.entries[offsets.first_unknown + unknown * offsets.instance_count + element / lanes], element % lanes, lanes);
                if (unknown >= batch.terminal_count and batch.ownsInternal(@intCast(unknown - batch.terminal_count))) given = given or x[place.*] != 0;
            }
            if (given) continue;
            for (own[batch.terminal_count..], batch.terminal_count..) |terminal, unknown| if (terminal != absent) {
                x[at[unknown]] = x[at[terminal]];
            };
        }
    }
}

// ---- private ----

/// Per unknown of the devices of `part` the terminal whose volts it starts at, `absent` for one that nothing ties: from
/// the partials `stage` holds of the first of them at zero volts. A resistance conducts both ways; what goes one way is a
/// controlled source, as a bipolar's excess phase has.
fn terminalsOf(circuit: *const Circuit, layout: Layout, stage: *const Stage, part: core.circuit.Part) [unknowns_max]u8 {
    const index = part.batch;
    const batch = circuit.batches[index];
    const record = device.layoutOf(device.kindOf(batch));
    const offsets = layout.offsets[index];
    var ties: [unknowns_max][unknowns_max]f64 = @splat(@splat(0));
    var buffer: [staged.places_max]staged.Place = undefined;
    for (layout.staged[index].outputs, 0..) |output, number| if (output.plane == .g) {
        const value = stage.cells[(offsets.first_cell + number * offsets.instance_count + part.first) * stage.lane_count];
        for (staged.placesOf(record, output, &buffer)) |place| ties[place.row][place.column.?] += if (place.minus) -value else value;
    };
    var own: [unknowns_max]u8 = @splat(absent);
    for (own[0..batch.terminal_count], 0..) |*terminal, unknown| terminal.* = @intCast(unknown);
    // A step a turn, so that a node with a way of its own to a terminal never takes one through a channel.
    for (0..batch.internal_count) |_| {
        const known = own;
        for (batch.terminal_count..batch.terminal_count + batch.internal_count) |unknown| {
            if (known[unknown] != absent or !batch.ownsInternal(@intCast(unknown - batch.terminal_count)) or record.flows >> @intCast(unknown) & 1 != 0) continue;
            var largest: f64 = 0;
            var best: f64 = 0;
            for (ties[unknown][0 .. batch.terminal_count + batch.internal_count], 0..) |to, other| {
                if (other == unknown or record.flows >> @intCast(other) & 1 != 0) continue;
                const tie = @min(@abs(to), @abs(ties[other][unknown]));
                largest = @max(largest, tie);
                if (known[other] == absent or tie <= best) continue;
                best = tie;
                own[unknown] = known[other];
            }
            if (best < @max(tie_least, tie_share * largest)) own[unknown] = absent;
        }
    }
    return own;
}
