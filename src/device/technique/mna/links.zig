//! How strongly the nodes of a circuit are linked, for `wires.zig`: a circuit and a point, or none, in; its links, the strongest first, each node's own slope
//! and capacitance, and which devices' currents add up to nothing, out. Of a resistor it is its conductance. Of a device it is a cut: the least, over all sets
//! of its nodes that have one of the two alone, of what the set passes as a whole and of what feels it as a whole. The cuts of a device are a tree's, so one link
//! a node says them all. What a nonlinear device passes at drawn volts says nothing of what it does at rest: there only what is wire in it links, the two ends
//! of a branch and an inner node with its nearest.
//! Every device is evaluated once, at one point or at two drawn ones.
//! Cites: Gomory and Hu 1961 (the cuts of a graph are a tree's); docs/DECISIONS.md C18 and C27.
//!
//! Contents:
//! - `pub const Link = struct`: two unknowns, the last of all ground, and how strongly they are linked.
//! - `pub const Looked = struct`: what `look` found.
//! - `pub fn look(arena: Allocator, circuit: *const Circuit, layout: assembly.Layout, known: []const bool, pool: *exec.Pool, width: exec.Width, site: assembly.Site, asked: Asked) Allocator.Error!Looked`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const assembly = @import("assembly");
const Asked = @import("wires.zig").Asked;
const laneIndex = core.lanes.laneIndex;
const Circuit = core.circuit.Circuit;

/// How strongly two unknowns are linked, in siemens; by a source or a coil `is_ideal`, whose current cancels in the sum of their rows without rounding.
pub const Link = struct { strength: f64, a: u32, b: u32, is_ideal: bool = false };

/// What the circuit shows at the points it was looked at.
pub const Looked = struct {
    links: []const Link,
    /// Per unknown, then ground, by how many siemens its elements hold it, and the farads of its own.
    own: []f64,
    farads: []f64,
    /// Per instance, counted through the batches, whether its currents add up to nothing by every unknown.
    closed: []bool,
    /// Per instance the inner nodes, one bit each, whose rows are no currents of the circuit: the others' add up to nothing without them. A model keeps the
    /// charge of a channel there that reaches the terminals in time.
    beside: []u64,
    /// Where the devices stand, `probes` points side by side.
    stage: assembly.Stage,
    probes: u32,
};

/// What holds a node from outside is stronger than any wire.
const held_siemens = 1e10;
/// Where an ideal source stands among the siemens: its row has ones.
const branch_siemens = 1;

/// The span of drawn volts: a junction forward by more passes more than any resistance does.
const shut_volts = 0.1;

/// A sum this small beside its terms is their rounding.
const nothing = 1e-13;
/// A device whose currents sum to more than this of the largest has one that leaves it unseen.
const adds_up = 1e-12;

/// Of a device with more nodes only single ones are looked at.
// ponytail: every set of 12 nodes is 4,096 sums of some hundred numbers a device; cut a larger one by its own branches if a model ever has more.
const nodes_searched = 12;

/// The unknowns of a device on circuit's ones of their own, ground first.
const lines_max = device.contract.unknowns_max + 1;
const probes_max = 2;
const width_of_sums = 4;
const F = core.lanes.Lanes(f64, width_of_sums);

/// The partials of one device by the circuit's unknowns that it stands on.
const Device = struct {
    /// Ground first, then its nodes, its terminals' before its inner ones, then the currents of its branches.
    unknowns: [lines_max]u32,
    count: usize,
    node_count: usize,
    terminal_count: usize,
    /// Per unknown of the device its place among them.
    place: [device.contract.unknowns_max]u8,
    /// Its partials by row, column and probe, and each line's own capacitance.
    partials: [lines_max][lines_max][probes_max]f64,
    farads: [lines_max]f64,
    /// Each line's own partial as it is staged, before `dissolve`, and which are `Looked.beside`.
    direct: [lines_max][probes_max]f64,
    is_beside: [lines_max]bool,
    /// Per node its row in every column, at every probe, and behind that its column in every row.
    values: [lines_max][sums_len]f64 align(64),
    /// Per column of the device, the last for its currents, and probe, what all its rows come to, and the largest of them.
    totals: [(device.contract.unknowns_max + 1) * probes_max][2]f64,
    /// Between every two of its nodes the least cut, of all it has and of its branches' currents alone.
    cuts: [2][lines_max][lines_max]f64,

    const sums_len = 2 * lines_max * probes_max + width_of_sums;

    fn start(own: *Device, record: *const device.abi.Layout, entries: []const u32, stride: usize, ground: u32) void {
        own.unknowns[0] = ground;
        own.count = 1;
        for ([_][3]usize{ .{ 0, record.terminal_count, 0 }, .{ record.terminal_count, record.unknown_count, 0 }, .{ 0, record.unknown_count, 1 } }, 0..) |part, turn| {
            for (part[0]..part[1]) |unknown| {
                if (record.flows >> @intCast(unknown) & 1 != part[2]) continue;
                const entry = entries[unknown * stride];
                own.place[unknown] = @intCast(std.mem.findScalar(u32, own.unknowns[0..own.count], entry) orelse new: {
                    own.unknowns[own.count] = entry;
                    own.count += 1;
                    break :new own.count - 1;
                });
            }
            if (turn == 0) own.terminal_count = own.count;
            if (turn == 1) own.node_count = own.count;
        }
        for (own.partials[0..own.count]) |*line| @memset(line[0..own.count], @splat(0));
        @memset(own.farads[0..own.count], 0);
        @memset(&own.totals, .{ 0, 0 });
    }

    /// Takes staged output `output`, `cells` its value at every probe. What a linear device makes of a `known` node is no path.
    fn take(own: *Device, record: *const device.abi.Layout, output: device.abi.Output, cells: []const f64, known: ?[]const bool) void {
        var buffer: [assembly.places_max]assembly.Place = undefined;
        for (assembly.placesOf(record, output, &buffer)) |place| for (cells, 0..) |cell, probe| {
            const value = if (place.minus) -cell else cell;
            const row = own.place[place.row];
            if (output.plane == .c) {
                if (row == own.place[place.column.?]) own.farads[row] = @max(own.farads[row], @abs(value));
                continue;
            }
            if (record.flows >> @intCast(place.row) & 1 == 0) {
                const total = &own.totals[(place.column orelse device.contract.unknowns_max) * probes_max + probe];
                total.* = .{ total[0] + value, @max(total[1], @abs(value)) };
            }
            const column = own.place[place.column orelse continue];
            if (row == 0 or column == 0 or (if (known) |is| is[own.unknowns[column]] else false)) continue;
            own.partials[row][column][probe] += value;
        };
    }

    fn addsUp(own: *const Device, record: *const device.abi.Layout, probes: usize) bool {
        for (0..record.unknown_count + 1) |index| {
            const column = if (index == record.unknown_count) device.contract.unknowns_max else index;
            for (own.totals[column * probes_max ..][0..probes]) |total| if (!(@abs(total[0]) <= adds_up * total[1])) return false;
        }
        return true;
    }

    /// Puts in the place of every current that its own row gives, as of a branch with a resistance or one that is a formula, what it is by the nodes: what is
    /// left of its branches are those without any.
    fn dissolve(own: *Device) void {
        for (own.direct[0..own.count], 0..) |*direct, line| direct.* = own.partials[line][line];
        for (own.node_count..own.count) |current| for (0..probes_max) |probe| {
            const itself = own.partials[current][current][probe];
            if (itself == 0) continue;
            for (1..own.count) |row| {
                const share = own.partials[row][current][probe] / itself;
                if (row == current or share == 0) continue;
                for (1..own.count) |column| own.partials[row][column][probe] -= share * own.partials[current][column][probe];
                own.partials[row][current][probe] = 0;
            }
            for (1..own.count) |column| own.partials[current][column][probe] = 0;
        };
    }

    /// Finds the inner nodes that are `beside` the circuit, and turns their rows where some other node gets by their volts what they get themselves, and not as
    /// much against it: then a set of nodes can have them in its sum, whose charge they hold.
    fn setApart(own: *Device, record: *const device.abi.Layout, probes: usize) u64 {
        own.is_beside = @splat(false);
        var found: u64 = 0;
        for (record.terminal_count..record.unknown_count) |unknown| {
            const line = own.place[unknown];
            if (line < own.terminal_count or line >= own.node_count) continue;
            for (0..probes) |probe| {
                const total = own.totals[unknown * probes_max + probe];
                // What its own row has of it is among them where no current stands between.
                if (own.partials[line][line][probe] == 0 or !(@abs(total[0] - own.direct[line][probe]) <= adds_up * total[1])) break;
            } else {
                own.is_beside[line] = true;
                found |= @as(u64, 1) << @intCast(unknown);
                for (1..own.node_count) |node| {
                    if (node == line) continue;
                    for (own.partials[node][line][0..probes], own.partials[line][line][0..probes]) |theirs, itself| {
                        if (theirs != itself) break;
                    } else break;
                } else continue;
                for (own.partials[line][0..own.count]) |*partial| for (partial) |*value| {
                    value.* = -value.*;
                };
            }
        }
        return found;
    }

    /// Fills the cuts between its nodes. A set's sums are those of the set without its lowest node, and that node's: what rounding leaves does not add up.
    fn cut(own: *Device, probes: usize) void {
        const nodes = own.node_count - 1;
        const tables: usize = if (own.count > own.node_count) 2 else 1;
        for (&own.cuts, 0..) |*all, table| for (all[0..own.node_count]) |*line| @memset(line[0..own.node_count], if (table < tables) std.math.inf(f64) else 0);
        if (nodes == 0) return;
        for (1..own.node_count) |node| for (1..own.count) |line| for (0..probes) |probe| {
            own.values[node][line * probes + probe] = own.partials[node][line][probe];
            own.values[node][(lines_max + line) * probes + probe] = own.partials[line][node][probe];
        };
        // By the columns up to the last it has, and by the rows behind them.
        const ends = [2][2]usize{ .{ probes, own.count * probes }, .{ (lines_max + 1) * probes, (lines_max + own.count) * probes } };
        var sums: [nodes_searched][sums_len]f64 align(64) = undefined;
        var sizes: [nodes_searched][sums_len]f64 align(64) = undefined;
        const last = if (nodes <= nodes_searched) (@as(u64, 1) << @intCast(nodes)) - 1 else @as(u64, 1) << @intCast(nodes - 1);
        var set: u64 = 1;
        while (set <= last and set != 0) : (set = if (nodes <= nodes_searched) set + 1 else set << 1) {
            const lowest = @ctz(set);
            const rest = set & (set - 1);
            const sum, const size = .{ &sums[lowest % nodes_searched], &sizes[lowest % nodes_searched] };
            const line = &own.values[lowest + 1];
            for (ends) |part| {
                var at = part[0];
                while (at < part[1]) : (at += width_of_sums) {
                    const value = F.load(line, at);
                    const before = if (rest == 0) F.splat(0) else F.load(&sums[@ctz(rest)], at);
                    const largest = if (rest == 0) F.splat(0) else F.load(&sizes[@ctz(rest)], at);
                    F.store(sum, at, before + value);
                    F.store(size, at, @max(largest, @abs(value)));
                }
            }
            // What the set passes by the volts of nodes and by the currents of branches, and who feels it.
            const currents = own.node_count * probes;
            const by_branches = largestOf(sum, size, currents, ends[0][1]);
            const passes = @max(by_branches, largestOf(sum, size, ends[0][0], currents));
            const feels = @max(by_branches, largestOf(sum, size, ends[1][0], ends[1][1]));
            for (([_]f64{ @min(passes, feels), by_branches })[0..tables], own.cuts[0..tables]) |least, *all| {
                var on = set;
                while (on != 0) : (on &= on - 1) {
                    const one = @ctz(on) + 1;
                    for (0..own.node_count) |other| {
                        if (other > 0 and set >> @intCast(other - 1) & 1 != 0 or own.is_beside[one] or own.is_beside[other] or !(least < all[one][other])) continue;
                        all[one][other] = least;
                        all[other][one] = least;
                    }
                }
            }
        }
    }

    /// The largest sum from `first` to `end`, without those that are the rounding of their terms.
    fn largestOf(sum: *const [sums_len]f64, size: *const [sums_len]f64, first: usize, end: usize) f64 {
        var at = first;
        var largest: f64 = 0;
        while (at + width_of_sums <= end) : (at += width_of_sums) {
            const value = @abs(F.load(sum, at));
            largest = @max(largest, @reduce(.Max, F.select(F.cmp(.gt, value, F.splat(nothing) * F.load(size, at)), value, F.splat(0))));
        }
        for (sum[at..end], size[at..end]) |value, of| if (@abs(value) > nothing * of) {
            largest = @max(largest, @abs(value));
        };
        return largest;
    }

    /// How strongly it holds line `line`: a node by its widest cut, for a slope of its own may be gone in the sum with an inner one; any other by that slope.
    fn holdOf(own: *const Device, line: usize) f64 {
        var largest: f64 = 0;
        if (line >= own.node_count or own.is_beside[line]) {
            for (own.partials[line][line]) |slope| largest = @max(largest, @abs(slope));
        } else for (own.cuts[0][line][0..own.node_count], own.is_beside[0..own.node_count], 0..) |siemens, is_beside, other| {
            if (other != line and !is_beside) largest = @max(largest, siemens);
        }
        return largest;
    }

    /// Adds its links: each node's strongest to one before it, which are all the cuts there are. At `drawn` volts those of its branches, and of an inner node
    /// and its nearest.
    fn link(own: *const Device, arena: Allocator, links: *std.ArrayList(Link), drawn: bool) Allocator.Error!void {
        for (1..own.node_count) |one| {
            const all = &own.cuts[@intFromBool(drawn)][one];
            var nearest: usize = 0;
            if (own.is_beside[one]) continue;
            for (1..one) |other| if (!own.is_beside[other] and all[other] > all[nearest]) {
                nearest = other;
            };
            try own.add(arena, links, one, nearest, all[nearest]);
            if (!drawn) continue;
            const whole = &own.cuts[0][one];
            nearest = 0;
            for (1..own.node_count) |other| if (other != one and !own.is_beside[other] and whole[other] > whole[nearest]) {
                nearest = other;
            };
            if (one >= own.terminal_count or nearest >= own.terminal_count) try own.add(arena, links, one, nearest, whole[nearest]);
        }
    }

    fn add(own: *const Device, arena: Allocator, links: *std.ArrayList(Link), one: usize, other: usize, strength: f64) Allocator.Error!void {
        if (strength > 0 and strength < std.math.inf(f64)) try links.append(arena, .{ .strength = strength, .a = own.unknowns[one], .b = own.unknowns[other], .is_ideal = own.cuts[1][one][other] > 0 });
    }
};

/// The links of `circuit` as it is `asked`; `known` is `core.classes.knownOf`'s: a linear device that reads such a node gives a known current, and no path. Lives
/// in `arena`. Errors: `OutOfMemory`.
pub fn look(arena: Allocator, circuit: *const Circuit, layout: assembly.Layout, known: []const bool, pool: *exec.Pool, width: exec.Width, site: assembly.Site, asked: Asked) Allocator.Error!Looked {
    const n = circuit.unknown_count;
    const probes: u32 = if (asked.at == null) probes_max else 1;
    var stage: assembly.Stage = try .init(arena, circuit, layout, probes, .none);
    stage.static = asked.per_second == 0;
    if (asked.like) |like| for ([_][]f64{ stage.fields, stage.state.committed }, [_][]const f64{ like.fields, like.state.committed }) |into, from| {
        for (into, 0..) |*value, at| value.* = from[at / probes];
    };
    const points = try arena.alloc(f64, probes * @as(usize, layout.entry_count));
    if (asked.at) |at| @memcpy(points, at) else assembly.drawn.volts(shut_volts, probes, points);
    assembly.seedLimits(circuit, layout, &stage, points, pool);
    for ([_]core.circuit.ValuePlane{ .step_size, .iteration }) |plane| assembly.linearize(plane, circuit, layout, &stage, points, pool, width, site);

    const instances = if (layout.offsets.len == 0) 0 else layout.offsets[layout.offsets.len - 1].first_instance + layout.offsets[layout.offsets.len - 1].instance_count;
    const sums = try arena.alloc(f64, 2 * @as(usize, n + 1));
    @memset(sums, 0);
    var looked: Looked = .{ .stage = undefined, .probes = probes, .links = &.{}, .own = sums[0 .. n + 1], .farads = sums[n + 1 ..], .closed = try arena.alloc(bool, instances), .beside = try arena.alloc(u64, instances) };
    var links: std.ArrayList(Link) = .empty;
    const r, const s = .{ circuit.resistors, circuit.voltage_sources };
    for (r.a, r.b, r.siemens) |a, b, siemens| {
        try links.append(arena, .{ .strength = @abs(siemens), .a = indexOf(a, n), .b = indexOf(b, n) });
        for ([_]core.circuit.NodeId{ a, b }) |node| looked.own[indexOf(node, n)] += @abs(siemens);
    }
    for (s.plus, s.minus) |a, b| try links.append(arena, .{ .strength = branch_siemens, .a = indexOf(a, n), .b = indexOf(b, n), .is_ideal = true });
    for (asked.held) |node| try links.append(arena, .{ .strength = held_siemens, .a = node, .b = n });
    for (circuit.grounded_capacitors.node, circuit.grounded_capacitors.farads) |node, farads| looked.farads[indexOf(node, n)] += @abs(farads);
    const c = circuit.coupling_capacitors;
    for (c.a, c.b, c.farads) |a, b, farads| for ([_]core.circuit.NodeId{ a, b }) |node| {
        looked.farads[indexOf(node, n)] += @abs(farads);
    };

    const own = try arena.create(Device);
    for (circuit.batches, layout.staged, layout.offsets, 0..) |batch, staged, offsets, index| {
        const record = device.layoutOf(device.kindOf(batch));
        for (0..batch.instance_count) |instance| {
            own.start(record, layout.entries[offsets.first_unknown + instance ..], offsets.instance_count, n);
            for (staged.outputs, 0..) |output, number| {
                if (output.plane == .q or output.plane == .c and stage.static) continue;
                const cells = stage.cells[laneIndex(layout.cell(.from(index), @intCast(number), @intCast(instance)), 0, probes)..][0..probes];
                own.take(record, output, cells, if (batch.plane == .step_size) known else null);
            }
            looked.closed[offsets.first_instance + instance] = own.addsUp(record, probes);
            own.dissolve();
            looked.beside[offsets.first_instance + instance] = own.setApart(record, probes);
            own.cut(probes);
            for (1..own.count) |line| {
                looked.own[own.unknowns[line]] += own.holdOf(line);
                looked.farads[own.unknowns[line]] += own.farads[line];
            }
            try own.link(arena, &links, batch.plane == .iteration and asked.at == null);
        }
    }
    std.sort.pdq(Link, links.items, {}, struct {
        fn isStronger(_: void, one: Link, other: Link) bool {
            if (one.strength != other.strength) return one.strength > other.strength;
            return if (one.a != other.a) one.a < other.a else one.b < other.b;
        }
    }.isStronger);
    while (links.items.len > 0 and !(links.items[links.items.len - 1].strength > 0)) links.items.len -= 1;
    looked.links, looked.stage = .{ links.items, stage };
    return looked;
}

// ---- private ----

fn indexOf(node: core.circuit.NodeId, ground: u32) u32 {
    return if (node == core.circuit.ground) ground else node.index();
}
