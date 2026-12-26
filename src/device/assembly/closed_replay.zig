//! Replay on a budget of the transistors of one batch that are closed over
//! their inner nodes (`inner.zig`): each one's iterate and what its last
//! evaluation gave in; the block and rows its terminals show, what gives its inner nodes, and
//! what the rule reads, out. To the rule it is the four-terminal device it was judged on: `replay.zig` tests and
//! deals these transistors like the others, and here is what it does otherwise.
//!
//! An evaluated one keeps a record: its partials, its currents and charges at zero volts in the
//! places of the staged ones, and the volts its inner nodes were evaluated at. While it sleeps its inner nodes follow
//! from its terminals along that line, exactly; its block stands while the weight of `dq/dt` does, and its
//! line moves with the past of its inner charges, once a step (`form`). What its inner nodes do beside
//! following, the terminals where they were evaluated, is its lag, which the test adds to the move of each terminal.
//!
//! The staged outputs of such a batch stay behind but for the charges at a published point (`charges`), and, where
//! no step is at hand, all of them.
//! Cites: docs/DECISIONS.md DN1, RB1 to RB4.
//!
//! Contents:
//! - `pub const Transistors = struct`: those of one batch.
//!     - `pub fn form(own: *const Transistors, from: usize, end: usize) void`
//!     - `pub fn alongRows(own: *const Transistors, from: usize, end: usize) void`
//!     - `pub fn charges(own: *const Transistors, from: usize, end: usize) void`
//!     - `pub fn keep(own: *const Transistors, told: bool, elements: []const u32, iterate: []const [*]f64, point: []const [*]f64, outputs: []const [*]f64) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const solver = @import("solver");
const inner = @import("inner.zig");
const state = @import("replayed.zig");
const Blocked = @import("blocks.zig").Blocked;
const Shape = @import("kept_shape.zig").Shape;
const nodes_max = @import("kept_shape.zig").nodes_max;
const sides_max = @import("kept_shape.zig").sides_max;
const Stage = @import("stage.zig").Stage;
const turned = @import("turned.zig").turned;
const budget = solver.nonlinear.budget;
const directions = budget.directions;
const rows = budget.rows;
const Four = inner.Four;
const Outputs = inner.Outputs;

/// The transistors of one batch that replays, its elements numbered from `first` on in the kept columns.
pub const Transistors = struct {
    kept: *const state.Kept,
    stage: *Stage,
    blocked: *const Blocked,
    first: usize,
    elements: usize,

    /// Forms the records of `elements from .. end`, a stretch, at the weight and with the past `stage` expects, and their lag.
    pub fn form(own: *const Transistors, from: usize, end: usize) void {
        switch (own.blocked.shape.node_count) {
            inline 1...nodes_max => |nodes| {
                var element = from;
                while (element < end) : (element += 4) own.formFour(nodes, &own.fourFrom(element));
            },
            else => unreachable,
        }
    }

    /// The row entries of elements `from .. end` at their terminals' iterate, off each one's block and line.
    pub fn alongRows(own: *const Transistors, from: usize, end: usize) void {
        const lanes = own.stage.lane_count;
        var volts: [rows][]const f64 = undefined;
        for (&volts, own.blocked.shape.unknown[0..rows]) |*potentials, unknown| potentials.* = own.iterateOf(unknown);
        for (from..end) |element| {
            const same: [4]u32 = @splat(@intCast(element));
            const record: inner.Records = .of(own.blocked, own.stage.pulled, lanes, &same);
            var entries = record.load(0, inner.lines_at);
            inline for (0..directions) |k| entries += record.load(0, rows * k) * Four.splat(volts[k][element] - volts[directions][element]);
            if (lanes == 1) record.at[0][inner.rows_at..][0..rows].* = entries else for (0..rows, @as([rows]f64, entries)) |r, entry| {
                record.at[0][(inner.rows_at + r) * lanes] = entry;
            }
        }
    }

    /// The staged charges of elements `from .. end` at the iterate, off each one's own line.
    pub fn charges(own: *const Transistors, from: usize, end: usize) void {
        const shape = &own.blocked.shape;
        const sides = shape.sides();
        var potentials: [sides_max][]const f64 = undefined;
        for (potentials[0..sides], 0..) |*of, side| of.* = own.iterateOf(shape.unknown[side + @intFromBool(side >= directions)]);
        const reference = own.iterateOf(shape.unknown[directions]);
        // A row's charge after the other, each with its partials: one pass over a record.
        var sites: [sides_max]struct { charge: u8, out: []f64, first: u8, end: u8 } = undefined;
        var partials: [sides_max * sides_max]struct { output: u8, side: u8 } = undefined;
        var site_count: usize = 0;
        var count: u8 = 0;
        for (shape.charge[0..sides], shape.capacitance[0..sides]) |charge, along| {
            const out = own.staged(charge) orelse continue;
            const first = count;
            for (along[0..sides], 0..) |partial, side| if (partial != Shape.absent) {
                partials[count] = .{ .output = partial, .side = @intCast(side) };
                count += 1;
            };
            sites[site_count] = .{ .charge = charge, .out = out, .first = first, .end = count };
            site_count += 1;
        }
        var element = from;
        while (element < end) : (element += 4) {
            const four = own.fourFrom(element);
            var records: [4][*]const f64 = undefined;
            for (&records, four) |*record, at| record.* = own.recordOf(at).ptr;
            const against = inner.gathered(reference, &four);
            var volts: [sides_max]Four.V = undefined;
            for (volts[0..sides], potentials[0..sides]) |*volt, of| volt.* = inner.gathered(of, &four) - against;
            for (sites[0..site_count]) |site| {
                var charge = placeOf(&records, site.charge);
                for (partials[site.first..site.end]) |partial| charge += placeOf(&records, partial.output) * volts[partial.side];
                scattered(site.out, &four, charge);
            }
        }
    }

    /// Learns from `elements`, whole fours of them, that were evaluated at `point`, columns of theirs, and gave `outputs`; keeps their
    /// lines, and writes what the next assembly reads of them at the `iterate`: their records where it was `told`, else their staged outputs.
    pub fn keep(own: *const Transistors, told: bool, elements: []const u32, iterate: []const [*]f64, point: []const [*]f64, outputs: []const [*]f64) void {
        assert(elements.len % 4 == 0);
        switch (own.blocked.shape.node_count) {
            inline 1...nodes_max => |nodes| {
                var at: usize = 0;
                while (at < elements.len) : (at += 4) own.keepFour(nodes, told, at, elements[at..][0..4], iterate, point, outputs);
            },
            else => unreachable,
        }
    }

    // ---- private ----

    /// Four elements from `element` on, the last of the batch in place of those past it.
    fn fourFrom(own: *const Transistors, element: usize) [4]u32 {
        var four: [4]u32 = undefined;
        for (&four, element..) |*at, next| at.* = @intCast(@min(next, own.elements - 1));
        return four;
    }

    /// What four records keep at `place`.
    inline fn placeOf(records: *const [4][*]const f64, place: u8) Four.V {
        return .{ records[0][place], records[1][place], records[2][place], records[3][place] };
    }

    fn column(own: *const Transistors, of: state.Column) []f64 {
        return own.kept.column(of)[own.first..][0..own.elements];
    }

    fn iterateOf(own: *const Transistors, unknown: usize) []const f64 {
        return own.stage.unknowns[(own.blocked.first_unknown + unknown * own.blocked.instance_count) * own.stage.lane_count ..][0..own.elements];
    }

    /// The staged column of output `output`; null for an absent one.
    fn staged(own: *const Transistors, output: u8) ?[]f64 {
        if (output == Shape.absent) return null;
        return own.stage.cells[(own.blocked.first_cell + @as(usize, output) * own.blocked.instance_count) * own.stage.lane_count ..][0..own.elements];
    }

    fn recordOf(own: *const Transistors, element: usize) []f64 {
        return own.kept.recordOf(own.blocked.batch, element);
    }

    /// What four elements keep: their outputs at zero volts, and the volts of their inner nodes.
    inline fn read(own: *const Transistors, comptime nodes: usize, elements: *const [4]u32, outputs: *Outputs) [nodes]Four.V {
        var records: [4][*]const f64 = undefined;
        for (&records, elements) |*record, element| record.* = own.recordOf(element).ptr;
        const count = own.blocked.output_count + nodes;
        var at: usize = 0;
        while (at < count) : (at += 4) {
            var four: [4]Four.V = undefined;
            inline for (&four, records) |*numbers, record| numbers.* = record[at..][0..4].*;
            outputs[at..][0..4].* = inner.turned(four);
        }
        const stood = outputs[own.blocked.output_count..][0..nodes].*;
        outputs[Shape.absent] = Four.splat(0);
        return stood;
    }

    /// The past of the inner nodes' charges.
    inline fn pastOf(own: *const Transistors, comptime nodes: usize, elements: *const [4]u32) [nodes]Four.V {
        var past: [nodes]Four.V = undefined;
        for (&past, 0..) |*before, node| {
            before.* = inner.gathered(own.stage.expected_history[(own.blocked.first_node + node * own.blocked.instance_count) * own.stage.lane_count ..], elements);
        }
        return past;
    }

    /// The most volts an inner node of a transistor closed at zero volts is from where it `stood` in an
    /// evaluation, its terminals at `at`. A NaN stays one, and wakes.
    inline fn lagOf(comptime nodes: usize, closed: *const inner.Closed(nodes), at: [directions]Four.V, stood: [nodes]Four.V) Four.V {
        var most = Four.splat(0);
        inline for (closed.step, closed.slopes, stood) |step, along, was| {
            var off = was + step;
            inline for (along, at) |slope, volt| off += slope * volt;
            most = Four.select(Four.cmp(.lte, @abs(off), most), most, @abs(off));
        }
        return most;
    }

    /// The lines of four closed at zero volts, the reference's of what it has beside.
    inline fn linesOf(comptime nodes: usize, closed: *const inner.Closed(nodes)) [rows]Four.V {
        return closed.row ++ [1]Four.V{closed.past - ((closed.row[0] + closed.row[1]) + closed.row[2])};
    }

    fn formFour(own: *const Transistors, comptime nodes: usize, elements: *const [4]u32) void {
        const stage = own.stage;
        var outputs: Outputs = undefined;
        const stood = own.read(nodes, elements, &outputs);
        const device: inner.Device(nodes) = .of(&own.blocked.shape, &outputs);
        const closed = inner.solved(nodes, &device, inner.weightsOf(stage.expected_weights, elements), own.pastOf(nodes, elements));
        var at: [directions]Four.V = undefined;
        for (&at, 0..) |*volts, k| volts.* = inner.gathered(own.column(.of("at", k)), elements);
        scattered(own.column(.lag), elements, lagOf(nodes, &closed, at, stood));
        const lines = linesOf(nodes, &closed);
        // The entries are the iterate's, which `alongRows` writes.
        closed.write(&.of(own.blocked, stage.pulled, stage.lane_count, elements), lines, lines);
    }

    fn keepFour(own: *const Transistors, comptime nodes: usize, told: bool, first: usize, elements: *const [4]u32, iterate: []const [*]f64, point: []const [*]f64, outputs: []const [*]f64) void {
        const stage = own.stage;
        const shape = &own.blocked.shape;
        const sides = directions + nodes;
        const count = own.blocked.output_count;
        var before: Outputs = undefined;
        _ = own.read(nodes, elements, &before);
        var now: Outputs = undefined;
        now[Shape.absent] = Four.splat(0);
        for (now[0..count], outputs[0..count]) |*values, output| values.* = output[first..][0..4].*;

        // The potentials of the terminals, the reference's last, and every side's against it, at the point and at the iterate.
        var volts: [rows]Four.V = undefined;
        for (&volts, shape.unknown[0..rows]) |*value, unknown| value.* = point[unknown][first..][0..4].*;
        var stood: [sides]Four.V = undefined;
        var asked: [sides]Four.V = undefined;
        inline for (&stood, &asked, 0..) |*was, *is, side| {
            const unknown = shape.unknown[side + @intFromBool(side >= directions)];
            was.* = @as(Four.V, point[unknown][first..][0..4].*) - volts[directions];
            is.* = @as(Four.V, iterate[unknown][first..][0..4].*) - @as(Four.V, iterate[shape.unknown[directions]][first..][0..4].*);
        }
        var device: inner.Device(nodes) = .of(shape, &now);
        own.learn(nodes, elements, stood[0..directions].*, volts, &device, &.of(shape, &before));

        // Its line: the currents and the charges where every volt is zero, in the places of the staged ones.
        inline for (0..sides) |r| {
            inline for (0..sides) |k| {
                device.current[r] -= device.g[r][k] * stood[k];
                device.charge[r] -= device.c[r][k] * stood[k];
            }
            now[shape.current[r]] = device.current[r];
            now[shape.charge[r]] = device.charge[r];
        }
        now[count..][0..nodes].* = stood[directions..].*;
        var at: usize = 0;
        while (at < count + nodes) : (at += 4) {
            const four = inner.turned(now[at..][0..4].*);
            inline for (elements, four) |element, numbers| own.recordOf(element)[at..][0..4].* = numbers;
        }

        if (told) {
            const closed = inner.solved(nodes, &device, inner.weightsOf(stage.expected_weights, elements), own.pastOf(nodes, elements));
            scattered(own.column(.lag), elements, lagOf(nodes, &closed, stood[0..directions].*, stood[directions..].*));
            const lines = linesOf(nodes, &closed);
            var entries = lines;
            inline for (0..rows) |r| inline for (0..directions) |k| {
                entries[r] += closed.block[r][k] * asked[k];
            };
            return closed.write(&.of(own.blocked, stage.pulled, stage.lane_count, elements), lines, entries);
        }
        inline for (0..sides) |r| {
            inline for (0..sides) |k| {
                device.current[r] += device.g[r][k] * asked[k];
                device.charge[r] += device.c[r][k] * asked[k];
            }
            now[shape.current[r]] = device.current[r];
            now[shape.charge[r]] = device.charge[r];
        }
        for (now[0..count], 0..) |values, output| scattered(own.staged(@intCast(output)).?, elements, values);
    }

    /// What four elements evaluated with their terminals at `stood`, whose potentials are `volts`, show of their curvature, into the kept planes.
    inline fn learn(own: *const Transistors, comptime nodes: usize, elements: *const [4]u32, stood: [directions]Four.V, volts: [rows]Four.V, now: *const inner.Device(nodes), before: *const inner.Device(nodes)) void {
        const shown = own.kept.shown[own.first..][0..own.elements];
        var known: budget.Known(Four.V) = undefined;
        var move: [directions]Four.V = undefined;
        inline for (0..directions) |k| {
            move[k] = stood[k] - inner.gathered(own.column(.of("at", k)), elements);
            scattered(own.column(.of("at", k)), elements, stood[k]);
            known.travelled[k] = inner.gathered(own.column(.of("travelled", k)), elements);
            var held: [4]@Vector(2 * rows, f32) = undefined;
            inline for (&held, elements) |*of, element| of.* = shown[element][k];
            const lanes = turned(4, 2 * rows, held);
            inline for (0..rows) |r| {
                known.current[k][r] = @floatCast(lanes[r]);
                known.charge[k][r] = @floatCast(lanes[rows + r]);
            }
        }
        const weight = budget.learn(Four, own.kept.rule.?, &known, move, volts, shows(nodes, now), shows(nodes, before));
        inline for (0..directions) |k| {
            scattered(own.column(.of("weight", k)), elements, weight[k]);
            scattered(own.column(.of("travelled", k)), elements, known.travelled[k]);
            var lanes: [2 * rows]@Vector(4, f32) = undefined;
            inline for (0..rows) |r| {
                lanes[r] = @floatCast(known.current[k][r]);
                lanes[rows + r] = @floatCast(known.charge[k][r]);
            }
            inline for (elements, turned(2 * rows, 4, lanes)) |element, of| shown[element][k] = of;
        }
    }

    /// The partials the terminals show, the inner nodes solved for: what the rule reads.
    inline fn shows(comptime nodes: usize, device: *const inner.Device(nodes)) budget.Partials(Four.V) {
        const closed = inner.slopes(nodes, device);
        return .{ .g = closed[0], .c = closed[1] };
    }

    inline fn scattered(into: []f64, elements: *const [4]u32, values: Four.V) void {
        inline for (elements, 0..) |element, lane| into[element] = Four.lane(values, lane);
    }
};
