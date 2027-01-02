//! Where the inner nodes of devices start when a transient's start does not
//! say: the start's unknowns in; the inner nodes it leaves at zero, those behind a resistance at the volts of
//! its terminal, out. Whoever gives a start by its nodes, as ngspice's `.ic` and `uic` do, cannot name a node
//! inside a device, and at zero volts inside one that stands at the supply it would hold a junction on by all of it.
//! ngspice takes a device's volts from its outer nodes there, without a drop on its resistances. A node that
//! no resistance ties, a floating body or a heat node, starts at zero there and here.
//! An integral, `idt(x, ic)` of a module, starts at its `ic`: an unknown of its own, whose row says so at rest and nowhere in time.
//! Which terminal is a node's own is read from the conductances with every volt at zero, where junctions are off, from the terminals inward.
//! An operating point's start by its order has the same rule, node by node as the terminals come to stand (`behind`).
//! Cites: ngspice 47 `mos1ic.c`, `bjtgetic.c`, `diogetic.c`, `b3soiddgetic.c`; docs/DECISIONS.md DN5, ST17.
//!
//! Contents:
//! - `pub const nowhere`: the terminal of an unknown that lies behind none.
//! - `pub fn ask(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool, width: exec.Width, site: Site) bool`
//! - `pub fn seed(circuit: *const Circuit, layout: Layout, stage: *const Stage, x: []f64, asked: bool, begins: []const Begin) void`
//! - `pub const Begin = struct`: an integral and where it starts.
//! - `pub fn integrals(arena: Allocator, circuit: *const Circuit, layout: Layout, stage: *Stage, start: []const f64, given: []const bool, pool: *exec.Pool, width: exec.Width, site: Site) Allocator.Error![]const Begin`
//! - `pub fn behind(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool, width: exec.Width, site: Site, terminals: []u32) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const root = @import("root.zig");
const staged = @import("staged.zig");
const Circuit = core.circuit.Circuit;
const Layout = root.Layout;
const Stage = root.Stage;
const unknowns_max = device.contract.unknowns_max;

/// Entry `at` of the unknowns of all lanes, an integral, starts at `value`.
pub const Begin = struct { at: usize, value: f64 };

/// The terminal of an unknown that lies behind none.
pub const nowhere = std.math.maxInt(u32);

const absent = std.math.maxInt(u8);
/// Under this many siemens a node is tied to nothing: a junction at zero volts, a floating body's or a leak.
const tie_least = 1e-9;
/// The share of a node's widest way to a terminal that ties it. A channel at zero volts may conduct more than the resistance
/// beside it; a junction there conducts far less, and the tunnelling of a gate to its body a thousandth.
const tie_share = 1e-2;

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
/// behind, where `ask` answered `asked`, then writes `begins`, what `integrals` found, and leaves every other unknown.
/// `x` is laid out as `linearize`'s; `stage` is as `ask` left it. Allocates nothing.
pub fn seed(circuit: *const Circuit, layout: Layout, stage: *const Stage, x: []f64, asked: bool, begins: []const Begin) void {
    const lanes = stage.lane_count;
    assert(x.len == @as(usize, layout.entry_count) * lanes);
    if (asked) for (circuit.parts) |part| {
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
    };
    for (begins) |one| x[one.at] = one.value;
}

/// The integrals of the lanes that are `given` their `start`, and where each begins: at what its own row makes of it at rest, where the model is told
/// that time stands still, and which holds it nowhere else. Its `ic` may follow a node, and one that an ideal source holds stands at the
/// source's volts at time zero whatever the start says. `start` is laid out as `linearize`'s `x`. Evaluates every device three times where a model
/// has an integral, and none where none has. Before anything is read of the stage: its cells are others then. In `arena`.
// ponytail: an `ic` that follows another integral of its module has that one at 0; a second turn where somebody writes one.
pub fn integrals(arena: Allocator, circuit: *const Circuit, layout: Layout, stage: *Stage, start: []const f64, given: []const bool, pool: *exec.Pool, width: exec.Width, site: root.Site) Allocator.Error![]const Begin {
    var list: std.ArrayList(Begin) = .empty;
    const lanes: usize = stage.lane_count;
    assert(start.len == @as(usize, layout.entry_count) * lanes and given.len == lanes);
    if (std.mem.findScalar(bool, given, true) == null or !stage.stand(circuit, layout, 0)) return list.items;
    const x = try arena.dupe(f64, start);
    const sources = circuit.voltage_sources;
    for (sources.plus, sources.minus, sources.volts) |plus, minus, volts| for (0..lanes) |lane| {
        const from = core.lanes.laneIndex(entryOf(layout, minus), lane, lanes);
        if (plus == core.circuit.ground) x[from] = -volts else x[core.lanes.laneIndex(entryOf(layout, plus), lane, lanes)] = x[from] + volts;
    };
    evaluate(circuit, layout, stage, x, pool, width, site);
    const moving = try arena.dupe(f64, stage.cells);
    _ = stage.stand(circuit, layout, 1);
    evaluate(circuit, layout, stage, x, pool, width, site);
    _ = stage.stand(circuit, layout, 0);
    for (circuit.batches, layout.offsets, layout.staged) |batch, offsets, staging| {
        if (batch.first_internal == .none) continue;
        const count = offsets.instance_count;
        // Where the current of each row is staged, and its slope by its own unknown.
        var current: [unknowns_max]?usize = @splat(null);
        var slope: [unknowns_max]?usize = @splat(null);
        for (staging.outputs, 0..) |output, number| {
            const first = (offsets.first_cell + number * count) * lanes;
            if (output.plane == .f) current[output.row] = first;
            if (output.plane == .g and output.column == output.row) slope[output.row] = first;
        }
        for (batch.terminal_count..batch.terminal_count + batch.internal_count) |unknown| {
            if (!batch.ownsInternal(@intCast(unknown - batch.terminal_count))) continue;
            const f, const g = .{ current[unknown] orelse continue, slope[unknown] orelse continue };
            for (0..@as(usize, count) * lanes) |element| {
                if (!given[element % lanes] or stage.cells[g + element] == 0 or moving[g + element] != 0) continue;
                const at = core.lanes.laneIndex(layout.entries[offsets.first_unknown + unknown * count + element / lanes], element % lanes, lanes);
                try list.append(arena, .{ .at = at, .value = x[at] - stage.cells[f + element] / stage.cells[g + element] });
            }
        }
    }
    return list.items;
}

/// Writes into `terminals`, one per entry of `x`, the unknown of the terminal that each inner node lies behind, `nowhere` for every other unknown.
/// Evaluates the first device of a batch that has inner nodes, with `x` zero throughout and one lane, and takes for its like the rest of the batch and the
/// batches after it whose cards are of the same model and merge the same nodes: a start is a guess, and a circuit may have a card a device.
/// The cells and the previous point of a device evaluated stay as this leaves them.
pub fn behind(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool, width: exec.Width, site: root.Site, terminals: []u32) void {
    assert(stage.lane_count == 1);
    assert(terminals.len == x.len);
    @memset(terminals, nowhere);
    var own: [unknowns_max]u8 = undefined;
    var asked: ?core.circuit.Batch = null;
    for (circuit.batches, layout.offsets, 0..) |batch, offsets, index| {
        if (batch.plane != .iteration or batch.first_internal == .none or batch.instance_count == 0) continue;
        const is_alike = if (asked) |last| last.kind == batch.kind and last.grounded == batch.grounded and std.mem.eql(u8, last.merges, batch.merges) else false;
        if (!is_alike) {
            root.seedInstances(circuit, layout, stage, x, index, 0, 1, pool);
            root.linearizeInstances(circuit, layout, stage, x, index, 0, 1, pool, width, site);
            own = terminalsOf(circuit, layout, stage, batch.partOf(0).*);
            asked = batch;
        }
        for (own[batch.terminal_count..], batch.terminal_count..) |terminal, unknown| if (terminal != absent) {
            const nodes = layout.entries[offsets.first_unknown + unknown * offsets.instance_count ..][0..offsets.instance_count];
            const outer = layout.entries[offsets.first_unknown + @as(usize, terminal) * offsets.instance_count ..][0..offsets.instance_count];
            for (nodes, outer) |node, at| terminals[node] = at;
        };
    }
}

// ---- private ----

/// The entry of `node` in a plane of the unknowns, ground's the last.
fn entryOf(layout: Layout, node: core.circuit.NodeId) u32 {
    return if (node == core.circuit.ground) layout.entry_count - 1 else node.index();
}

/// Every device at `x`, of both planes.
fn evaluate(circuit: *const Circuit, layout: Layout, stage: *Stage, x: []const f64, pool: *exec.Pool, width: exec.Width, site: root.Site) void {
    root.seedLimits(circuit, layout, stage, x, pool);
    for ([_]core.circuit.ValuePlane{ .step_size, .iteration }) |plane| root.linearize(plane, circuit, layout, stage, x, pool, width, site);
}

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
    const count = batch.terminal_count + batch.internal_count;
    var own: [unknowns_max]u8 = @splat(absent);
    for (own[0..batch.terminal_count], 0..) |*terminal, unknown| terminal.* = @intCast(unknown);
    // How wide the widest way from a terminal is: a way is as wide as its weakest tie. A node may have its largest tie to one that is reached through it alone.
    var widest: [unknowns_max]f64 = @splat(0);
    @memset(widest[0..batch.terminal_count], std.math.inf(f64));
    // A step a turn, so that a node with a way of its own to a terminal never takes one through a channel.
    for (0..2 * @as(usize, batch.internal_count)) |turn| {
        const known = own;
        for (batch.terminal_count..count) |unknown| {
            if (known[unknown] != absent or !batch.ownsInternal(@intCast(unknown - batch.terminal_count)) or record.flows >> @intCast(unknown) & 1 != 0) continue;
            var best: f64 = 0;
            for (ties[unknown][0..count], 0..) |to, other| {
                if (other == unknown or record.flows >> @intCast(other) & 1 != 0) continue;
                const tie = @min(@abs(to), @abs(ties[other][unknown]));
                widest[unknown] = @max(widest[unknown], @min(tie, widest[other]));
                if (known[other] == absent or tie <= best) continue;
                best = tie;
                own[unknown] = known[other];
            }
            // Every way has been walked after the first half.
            if (turn < batch.internal_count or best < @max(tie_least, tie_share * widest[unknown])) own[unknown] = absent;
        }
    }
    return own;
}
