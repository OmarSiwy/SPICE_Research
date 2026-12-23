//! The charges that bound a transient's step, as ngspice picks them: a
//! circuit and its staging layout in; per lane one value a charge, read
//! from what the last evaluation staged and from the iterate, and its past
//! on the lane's grid out, for `integrate.policy.bounds`. ngspice tests
//! each device's own charges, never a node's sum: a node of many devices
//! would hide the one that moves and add up rounding of the rest.
//!
//! Which charges a model tests is its `Rule`: ngspice's own BSIM4 tests the
//! charge at each of its nodes but the source, which holds what the others
//! lack; a model it runs through OSDI tests every node that holds a charge;
//! its diode, its MOS1 and the linear elements test a charge site alone.
//! Nodes a card merges are one node.
//!
//! The values come a column at a time: a batch's charge is a signed sum of
//! whole staging columns, one element an instance and lane, so no loop over
//! instances holds a branch or an index. Only what depends on the iterate
//! itself, a step-size device's `C x` and a linear capacitor, reads it
//! through an index.
//! Cites: ngspice 45.2 `ckttrunc.c`, `cktterr.c`, `b4trunc.c`,
//! `mos1trun.c`, `diotrunc.c`, `captrunc.c`, `indtrunc.c`, `osditrunc.c`;
//! docs/DECISIONS.md SC1 to SC3; REQUESTS (the staging columns).
//!
//! Contents:
//! - `pub const Rule = union(enum)`: which charges of a model bound the step.
//! - `pub const StepCharges = struct`: one lane batch's charges and their past.
//!     - `pub fn init(gpa: Allocator, circuit: *const Circuit, layout: Layout, lane_count: u32) Allocator.Error!StepCharges`
//!     - `pub fn deinit(charges: *StepCharges, gpa: Allocator) void`
//!     - `pub fn start(charges: *StepCharges, circuit: *const Circuit, stage: Stage, x: []const f64, pool: *exec.Pool, width: exec.Width) void`
//!     - `pub fn cut(charges: *StepCharges, circuit: *const Circuit, stage: Stage, x: []const f64, lane: usize, duration: f64, pool: *exec.Pool, width: exec.Width) void`
//!     - `pub fn read(charges: *const StepCharges, circuit: *const Circuit, stage: Stage, x: []const f64, out: []f64, pool: *exec.Pool, width: exec.Width) void`
//!     - `pub fn measure(charges: *StepCharges, circuit: *const Circuit, stage: Stage, x: []const f64, weights: [4][]const f64, current: []const f64, bounds: ?*integrate.policy.Alone, pool: *exec.Pool, width: exec.Width) void`
//! - `pub fn ruleOf(kind: device.Kind) Rule`
//!
//! `AddScaled` is an `exec.map` kernel, whose `pub` members the map reads:
//! `name`, `Scalar`, `Params`, `input_count`, `output_count` and `body`.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const integrate = @import("solver").integrate;
const planes = @import("stage.zig");
const Layout = planes.Layout;
const Stage = planes.Stage;
const Circuit = core.circuit.Circuit;
const laneIndex = core.lanes.laneIndex;

/// Which charges of a model bound the step.
pub const Rule = union(enum) {
    /// The device's charge at every node that holds one.
    nodes,
    /// The same without the node most charge sites return to, the source
    /// of a MOS model, whose charge is minus the others' sum; and of one of
    /// the instance's parallel devices: ngspice's BSIM4 multiplies its
    /// stamps by `m` and keeps the charge of one (`b4ld.c`), where MOS1,
    /// the diode and OSDI's models hold the charge of all.
    nodes_but_return,
    /// Charge sites `first .. first + count` alone.
    sites: struct { first: u8, count: u8 },
};

/// One lane batch's charges. Invariant: `past`'s planes and `history` hold
/// one value a charge and lane, in the order devices, then the grounded,
/// then the coupling capacitors.
pub const StepCharges = struct {
    columns: []const Column,
    partials: []const Partial,
    /// Charges of the devices; the capacitors' follow.
    device_count: u32,
    /// Per device charge and lane, what the staged charge is multiplied by:
    /// one over the instance's multiplier where ngspice tests one device's.
    scales: []f64,
    layout: Layout,
    past: integrate.past.Past,
    /// The charges at a cut, before they are known to be one lane's alone.
    history: []f64,

    /// Lists the charges of `circuit` and allocates their past. `layout`
    /// must outlive it. Caller owns it and frees it with `deinit`.
    /// Errors: `OutOfMemory`, with nothing left allocated.
    pub fn init(gpa: Allocator, circuit: *const Circuit, layout: Layout, lane_count: u32) Allocator.Error!StepCharges {
        var columns: std.ArrayList(Column) = .empty;
        errdefer columns.deinit(gpa);
        var partials: std.ArrayList(Partial) = .empty;
        errdefer partials.deinit(gpa);
        var next: u32 = 0;
        for (circuit.batches, layout.offsets, 0..) |batch, offsets, batch_index| {
            const from: Source = .{ .batch = batch, .index = @intCast(batch_index), .offsets = offsets, .staged = layout.staged[batch_index].outputs };
            if (batch.instance_count == 0) continue;
            const record = device.layoutOf(device.kindOf(batch));
            switch (ruleOf(device.kindOf(batch))) {
                .sites => |range| for (range.first..range.first + range.count) |site| {
                    try list(gpa, &columns, &partials, from, @intCast(site), next, 1);
                    next += batch.instance_count;
                },
                .nodes, .nodes_but_return => |_, rule| {
                    const skipped = if (rule == .nodes_but_return) returnNode(batch, record) else null;
                    for (0..record.unknown_count) |node| {
                        if (rootOf(batch, node) != node or node == skipped) continue;
                        const before = columns.items.len;
                        for (record.q_stamps[0..record.q_stamp_count]) |stamp| {
                            if (rootOf(batch, stamp.row) == node) try list(gpa, &columns, &partials, from, stamp.site, next, if (stamp.minus) -1 else 1);
                        }
                        if (columns.items.len > before) next += batch.instance_count;
                    }
                },
            }
        }
        const count = next + circuit.grounded_capacitors.farads.len + circuit.coupling_capacitors.farads.len;
        var past: integrate.past.Past = try .init(gpa, @intCast(count), lane_count);
        errdefer past.deinit(gpa);
        const history = try gpa.alloc(f64, count * lane_count);
        errdefer gpa.free(history);
        const scales = try gpa.alloc(f64, @as(usize, next) * lane_count);
        errdefer gpa.free(scales);
        const listed = try columns.toOwnedSlice(gpa);
        errdefer gpa.free(listed);
        return .{
            .columns = listed,
            .partials = try partials.toOwnedSlice(gpa),
            .layout = layout,
            .device_count = next,
            .scales = scales,
            .past = past,
            .history = history,
        };
    }

    /// Frees what `init` allocated.
    pub fn deinit(charges: *StepCharges, gpa: Allocator) void {
        gpa.free(charges.columns);
        gpa.free(charges.partials);
        gpa.free(charges.history);
        gpa.free(charges.scales);
        charges.past.deinit(gpa);
        charges.* = undefined;
    }

    /// Starts every lane at rest at the charges of the evaluated point `x`
    /// (every unknown's lanes, then ground's). Asserts that plane's length.
    pub fn start(charges: *StepCharges, circuit: *const Circuit, stage: Stage, x: []const f64, pool: *exec.Pool, width: exec.Width) void {
        charges.scale(circuit, stage);
        charges.read(circuit, stage, x, charges.history, pool, width);
        charges.past.start(charges.history);
    }

    /// The new point's charges and their rates by the companion that made
    /// the step: `weights` on what `Past.reads` gives and `current` on the
    /// new charge, as the rows' own; and into `bounds`, if given, the step's
    /// bound by them, each stretch of charges while it is at hand. Allocates nothing.
    /// Asserts one weight a lane and the plane's length.
    pub fn measure(charges: *StepCharges, circuit: *const Circuit, stage: Stage, x: []const f64, weights: [4][]const f64, current: []const f64, bounds: ?*integrate.policy.Alone, pool: *exec.Pool, width: exec.Width) void {
        assert(current.len == stage.lane_count);
        const taking: Taking = .{
            .weights = weights,
            .current = current,
            .past = charges.past.reads(),
            .rates = charges.past.rates[0],
            .stages = !std.mem.allEqual(f64, weights[3], 0),
            .bounds = bounds,
        };
        charges.readThen(circuit, stage, x, charges.past.at[0], &taking, pool, width);
        if (bounds) |alone| alone.finish();
    }

    /// Moves the end of lane `lane`'s step to the point `stage` was last
    /// evaluated for and `x` holds, `duration` seconds after its start: its
    /// charges there, their rate the secant's, as the order-1 step that
    /// follows an event begins from. Asserts a positive duration.
    pub fn cut(charges: *StepCharges, circuit: *const Circuit, stage: Stage, x: []const f64, lane: usize, duration: f64, pool: *exec.Pool, width: exec.Width) void {
        assert(duration > 0);
        charges.read(circuit, stage, x, charges.history, pool, width);
        for (0..charges.history.len / stage.lane_count) |charge| {
            const at = laneIndex(charge, lane, stage.lane_count);
            charges.past.at[0][at] = charges.history[at];
            charges.past.rates[0][at] = (charges.history[at] - charges.past.at[1][at]) / duration;
        }
    }

    /// Writes every charge at the point `stage` was evaluated for and `x`
    /// holds into `out`. Reads nothing of the past, so lanes with planes of
    /// their own may share one list. Allocates nothing. Asserts the planes' sizes.
    pub fn read(charges: *const StepCharges, circuit: *const Circuit, stage: Stage, x: []const f64, out: []f64, pool: *exec.Pool, width: exec.Width) void {
        charges.readThen(circuit, stage, x, out, null, pool, width);
    }

    // ---- private ----

    /// `read`, and the rates of each stretch, if `taking` asks for them, while it is in the nearest cache.
    fn readThen(charges: *const StepCharges, circuit: *const Circuit, stage: Stage, x: []const f64, out: []f64, taking: ?*const Taking, pool: *exec.Pool, width: exec.Width) void {
        const lanes: usize = stage.lane_count;
        assert(x.len == (@as(usize, circuit.unknown_count) + 1) * lanes);
        assert(out.len == charges.history.len);
        const reading: Reading = .{ .charges = charges, .circuit = circuit, .cells = stage.cells, .x = x, .out = out, .lanes = lanes, .taking = taking };
        const count = out.len / lanes;
        switch (width) {
            inline else => |w| pool.run(@intCast(@divCeil(count, reading.stretch() * reading.together())), &reading, struct {
                fn chunk(of: *const Reading, index: u32, _: u32) void {
                    const W = comptime w.lanes();
                    const charges_in_all = of.out.len / of.lanes;
                    var first = index * of.stretch() * of.together();
                    for (0..of.together()) |_| {
                        const end = @min(charges_in_all, first + of.stretch());
                        if (first >= end) return;
                        of.read(W, first, end);
                        if (of.taking) |also| {
                            also.rate(W, of.out, first, end);
                            if (also.bounds) |alone| alone.over(W, index, first, end);
                        }
                        first = end;
                    }
                }
            }.chunk),
        }
    }

    /// Writes `scales` from the instances' multipliers in `stage`.
    fn scale(charges: *StepCharges, circuit: *const Circuit, stage: Stage) void {
        const lanes: usize = stage.lane_count;
        @memset(charges.scales, 1);
        for (charges.columns) |column| {
            const batch = circuit.batches[column.batch];
            const record = device.layoutOf(device.kindOf(batch));
            if (ruleOf(device.kindOf(batch)) != .nodes_but_return) continue;
            const field = for (record.field_names[0..record.field_count], 0..) |named, index| {
                if (std.mem.eql(u8, std.mem.span(named), "mfactor")) break index;
            } else continue;
            const multipliers = stage.field(charges.layout.offsets[column.batch], @intCast(field));
            for (charges.scales[column.charge * lanes ..][0..multipliers.len], multipliers) |*factor, m| factor.* = 1 / m;
        }
    }
};

/// A whole staging column added into the charges `charge ..`, one an
/// instance of batch `batch`: the cells from `cell`, negated for `sign` -1.
const Column = struct { batch: u32, cell: u32, charge: u32, count: u32, sign: f64 };

/// One `StepCharges.read`, as its workers share it: each takes stretches of
/// the charges and adds all that belongs to one before the next, so the
/// sums it adds into stay in its nearest cache.
const Reading = struct {
    charges: *const StepCharges,
    circuit: *const Circuit,
    cells: []const f64,
    x: []const f64,
    out: []f64,
    lanes: usize,
    taking: ?*const Taking,

    /// Charges in a stretch, whatever the worker count.
    fn stretch(of: Reading) usize {
        return @max(1, 1024 / of.lanes);
    }

    /// Stretches in a chunk: so many that a bound keeps its chunks apart.
    fn together(of: Reading) usize {
        return @divCeil(of.out.len / of.lanes, of.stretch() * integrate.policy.stretches_max);
    }

    /// Writes the charges `first .. end`: the devices' columns `W` at a time.
    fn read(of: *const Reading, comptime W: usize, first: usize, end: usize) void {
        const lanes = of.lanes;
        const charges = of.charges;
        assert(first < end);
        @memset(of.out[first * lanes .. end * lanes], 0);
        for (charges.columns) |column| {
            const from, const to = shared(first, end, column.charge, column.count);
            if (from == to) continue;
            const into = of.out[(column.charge + from) * lanes .. (column.charge + to) * lanes];
            const inputs: [3][]const f64 = .{ into, of.cells[(column.cell + from) * lanes ..][0..into.len], charges.scales[(column.charge + from) * lanes ..][0..into.len] };
            const wide_end = into.len / W * W;
            exec.mapRange(AddScaled, W, inputs, .{into}, .{ .sign = column.sign }, 0, wide_end);
            exec.mapRange(AddScaled, 1, inputs, .{into}, .{ .sign = column.sign }, wide_end, into.len);
        }
        for (charges.partials) |partial| {
            const from, const to = shared(first, end, partial.charge, partial.count);
            for (from..to) |instance| for (0..lanes) |lane| {
                const entry = charges.layout.entries[partial.first_entry + instance];
                of.out[laneIndex(partial.charge + instance, lane, lanes)] += of.cells[laneIndex(partial.cell + instance, lane, lanes)] * of.x[laneIndex(entry, lane, lanes)];
            };
        }
        const grounded = of.circuit.grounded_capacitors;
        const coupling = of.circuit.coupling_capacitors;
        var from, var to = shared(first, end, charges.device_count, grounded.farads.len);
        for (grounded.node[from..to], grounded.farads[from..to], charges.device_count + from..) |node, farads, at| for (0..lanes) |lane| {
            of.out[laneIndex(at, lane, lanes)] = farads * of.x[laneIndex(node.index(), lane, lanes)];
        };
        const before = charges.device_count + grounded.farads.len;
        from, to = shared(first, end, before, coupling.farads.len);
        for (coupling.a[from..to], coupling.b[from..to], coupling.farads[from..to], before + from..) |a, b, farads, at| for (0..lanes) |lane| {
            of.out[laneIndex(at, lane, lanes)] = farads * (of.x[laneIndex(a.index(), lane, lanes)] - of.x[laneIndex(b.index(), lane, lanes)]);
        };
    }

    /// The part of `first .. end` that lies in the `count` charges from
    /// `start` on, counted from `start`; empty where there is none.
    fn shared(first: usize, end: usize, start: usize, count: usize) [2]usize {
        const from = @min(count, first -| start);
        return .{ from, @max(from, @min(count, end -| start)) };
    }
};

/// The rates at a step's end: `current` times the new charge plus what the
/// past gives, `integrate.companion`'s history and rate in one pass. Their bits, but for
/// the sign of a zero: a plane that no lane weighs is not read, and the bound asks for magnitudes.
const Taking = struct {
    weights: [4][]const f64,
    current: []const f64,
    past: [4][]const f64,
    rates: []f64,
    /// Whether any lane weighs its stage point, the last of the past.
    stages: bool,
    bounds: ?*integrate.policy.Alone,

    /// Writes the rates of the charges `first .. end` of `charges`, whose every lane is there.
    fn rate(of: *const Taking, comptime W: usize, charges: []const f64, first: usize, end: usize) void {
        const lanes = of.current.len;
        if (lanes == 1) {
            const wide_end = first + (end - first) / W * W;
            of.over(integrate.elements.Group(W, .entries), charges, 0, first, wide_end);
            return of.over(integrate.elements.Group(1, .entries), charges, 0, wide_end, end);
        }
        const wide_end = lanes / W * W;
        var lane: usize = 0;
        while (lane < wide_end) : (lane += W) of.over(integrate.elements.Group(W, .lanes), charges, lane, first, end);
        while (lane < lanes) : (lane += 1) of.over(integrate.elements.Group(1, .lanes), charges, lane, first, end);
    }

    fn over(of: *const Taking, comptime G: type, charges: []const f64, lane: usize, first: usize, end: usize) void {
        const F = G.F;
        const lanes = of.current.len;
        var weight: [4]F.V = undefined;
        for (&weight, of.weights) |*w, column| w.* = G.perLane(column, lane);
        const current = G.perLane(of.current, lane);
        var charge = first;
        while (charge < end) : (charge += G.step) {
            const at = laneIndex(charge, lane, lanes);
            var sum = weight[0] * F.load(of.past[0], at);
            inline for (1..3) |k| sum += weight[k] * F.load(of.past[k], at);
            if (of.stages) sum += weight[3] * F.load(of.past[3], at);
            F.store(of.rates, at, current * F.load(charges, at) + sum);
        }
    }
};

/// A step-size device's partial times the iterate, added the same way:
/// element `i` reads entry `entries[first_entry + i]` of the layout.
const Partial = struct { cell: u32, first_entry: u32, charge: u32, count: u32 };

/// A batch whose sites are being listed.
const Source = struct { batch: core.circuit.Batch, index: u32, offsets: planes.Offsets, staged: []const device.abi.Output };

/// `in[0] + sign * in[1] * in[2]`, element by element.
const AddScaled = struct {
    pub const name = "add_scaled";
    pub const Scalar = f64;
    pub const Params = extern struct { sign: f64 };
    pub const input_count = 3;
    pub const output_count = 1;

    pub inline fn body(comptime F: type, in: [3]F.V, params: Params) [1]F.V {
        return .{in[0] + F.splat(params.sign) * in[1] * in[2]};
    }
};

/// The rule of `kind`: ngspice's for the models it holds itself, OSDI's for
/// every other production model, each site for a hand-written one. A
/// kernel's is its model's: its charges are its nodes' sums already, which
/// both node rules read, and no model tested site by site has a kernel.
pub fn ruleOf(kind: device.Kind) Rule {
    const model = device.modelOfKernel(kind);
    const record = device.layoutOf(model);
    const each: Rule = .{ .sites = .{ .first = 0, .count = record.site_count } };
    if (device.handWrittenOf(kind) != null) return each;
    const named = std.StaticStringMap(Rule).initComptime(.{
        .{ "bsim3", Rule.nodes_but_return },
        .{ "bsim4va", Rule.nodes_but_return },
        // `mos1.va` declares its junction charges first and `vera_lte = 0`
        // on them and on its frozen copies; `mos1trun.c` tests qgs, qgd, qgb.
        .{ "mos1", Rule{ .sites = .{ .first = 2, .count = 3 } } },
        .{ "diode", Rule{ .sites = .{ .first = 0, .count = 1 } } },
    });
    const rule = named.get(std.mem.span(record.name)) orelse .nodes;
    assert(model == kind or rule != .sites);
    return rule;
}

// ---- private ----

/// Lists site `site` of `batch` into the charges from `charge`: its staged
/// value, and for a step-size batch, staged once at zero, its partials. The
/// one place that knows where a site's charge is staged.
fn list(gpa: Allocator, columns: *std.ArrayList(Column), partials: *std.ArrayList(Partial), from: Source, site: u8, charge: u32, sign: f64) Allocator.Error!void {
    const count = from.batch.instance_count;
    const record = device.layoutOf(device.kindOf(from.batch));
    assert(site < record.site_count);
    for (from.staged, 0..) |output, index| {
        if (output.row != site) continue;
        const cell = device.staging.cellOf(from.offsets.first_cell, count, @intCast(index), 0);
        switch (output.plane) {
            .q => try columns.append(gpa, .{ .batch = from.index, .cell = cell, .charge = charge, .count = count, .sign = sign }),
            .c => if (from.batch.plane == .step_size) {
                assert(sign == 1);
                try partials.append(gpa, .{ .cell = cell, .first_entry = from.offsets.first_unknown + @as(u32, output.column) * count, .charge = charge, .count = count });
            },
            .f, .g => {},
        }
    }
}

/// The unknown `unknown` of `batch` is merged into: itself when none.
fn rootOf(batch: core.circuit.Batch, unknown: usize) usize {
    return if (batch.merges.len == 0) unknown else batch.merges[unknown];
}

/// The node the most charge sites return to.
fn returnNode(batch: core.circuit.Batch, record: *const device.abi.Layout) usize {
    var returns: [64]u8 = @splat(0);
    for (record.q_stamps[0..record.q_stamp_count]) |stamp| {
        if (stamp.minus) returns[rootOf(batch, stamp.row)] += 1;
    }
    return std.mem.findMax(u8, returns[0..record.unknown_count]);
}

// ---- tests ----

const testing = std.testing;

test "each model lists ngspice's charges, and a capacitor and a coil theirs" {
    // Oracle: ngspice's sources, read by hand. `b4trunc.c` without gate or body networks
    // tests qb, qg and qd: three charges an instance, `qg = qgate`, `qd = qdrn - qbd` and
    // `qb = qbulk + qbd + qbs` (`b4ld.c`), so 1, 2 and 3 staged columns. `captrunc.c` tests
    // C v of each capacitor, `indtrunc.c` L i of each coil. A coil of 2 uH at 3 A holds
    // 6e-6 Wb; 5 pF from 2 V to 0.5 V hold 7.5e-12 C.
    const gpa = testing.allocator;
    const record = device.layoutOf(.bsim4va);
    try testing.expectEqual(@as(u8, 5), record.site_count);
    try testing.expectEqual(Rule.nodes_but_return, ruleOf(.bsim4va));

    // `mos1trun.c` tests qgs, qgd and qgb: `mos1.va`'s third to fifth charges, each from the
    // gate (unknown 1); `diotrunc.c` one charge; PSP103 has no built-in, so every node.
    const mos1 = device.layoutOf(.mos1);
    const range = ruleOf(.mos1).sites;
    for (range.first..range.first + range.count) |site| {
        for (mos1.q_stamps[0..mos1.q_stamp_count]) |stamp| {
            if (stamp.site == site and !stamp.minus) try testing.expectEqual(@as(u8, 1), stamp.row);
        }
    }
    try testing.expectEqual(@as(u8, 3), range.count);
    try testing.expectEqual(@as(u8, 1), ruleOf(.diode).sites.count);
    try testing.expectEqual(Rule.nodes, ruleOf(.psp103));

    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 2, .capacitors = 2, .batches = 1 });
        errdefer b.deinit();
        const a = b.node("a");
        const c = b.node("c");
        const coil = try device.card(&b, .lrs, .{}, 1);
        coil.instance(&b, .{ a, c }, .{ .l = 2e-6, .rs = 1 });
        b.capacitor(a, c, 5e-12);
        b.capacitor(a, core.circuit.ground, 1e-12);
        break :built try b.finish();
    };
    defer circuit.deinit();
    var layout: Layout = try .init(gpa, &circuit);
    defer layout.deinit(gpa);
    var stage: Stage = try .init(gpa, &circuit, layout, 1, .none);
    defer stage.deinit(gpa);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var charges: StepCharges = try .init(gpa, &circuit, layout, 1);
    defer charges.deinit(gpa);
    try testing.expectEqual(@as(usize, 3), charges.past.at[0].len);
    // The coil's flux is staged at zero with its one partial, L: by hand, no evaluation.
    @memset(stage.cells, 0);
    stage.cells[charges.partials[0].cell] = 2e-6;
    const x = [_]f64{ 2, 0.5, 3, 0 }; // a, c, the coil's current, ground
    charges.start(&circuit, stage, &x, &pool, .w4);
    for ([_]f64{ 6e-6, 2e-12, 7.5e-12 }, charges.past.at[1]) |want, got| try testing.expectApproxEqRel(want, got, 1e-14);
}

test "a diode-connected transistor and one whose bulk is its source keep each terminal's charge apart" {
    // Oracle: `b4trunc.c`, which tests qg, qd and qb of an instance wherever its terminals
    // are wired. The staged charges are typed, not evaluated: qgate 1, qdrn 10, qbulk 100,
    // qbs 1000 and qbd 10000 for the first instance, ten times as much for the second, of
    // four parallel devices. By `b4ld.c`: qg = qgate, qd = qdrn - qbd = -9990 and qb =
    // qbulk + qbs + qbd = 11100 for one, and of the four one device's quarter.
    const gpa = testing.allocator;
    const words = try device.prepare(gpa, .bsim4va, &.{}, &.{});
    defer gpa.free(words);
    device.withoutKernel(.bsim4va, words);
    var circuit = built: {
        var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 3, .batches = 1 });
        errdefer b.deinit();
        const nodes = [3]core.circuit.NodeId{ b.node("a"), b.node("b"), b.node("c") };
        const batch = try device.productionCard(&b, .bsim4va, words, 2);
        // Gate tied to drain; then bulk tied to a source that is not ground.
        try batch.instance(&b, &.{ nodes[0], nodes[0], core.circuit.ground, core.circuit.ground }, &.{});
        try batch.instance(&b, &.{ nodes[0], nodes[1], nodes[2], nodes[2] }, &.{.{ .name = "mfactor", .value = 4 }});
        break :built try b.finish();
    };
    defer circuit.deinit();
    var layout: Layout = try .init(gpa, &circuit);
    defer layout.deinit(gpa);
    var stage: Stage = try .init(gpa, &circuit, layout, 1, .none);
    defer stage.deinit(gpa);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    var charges: StepCharges = try .init(gpa, &circuit, layout, 1);
    defer charges.deinit(gpa);
    try testing.expectEqual(@as(usize, 6), charges.past.at[0].len);

    @memset(stage.cells, std.math.nan(f64));
    for (layout.staged[0].outputs, 0..) |output, index| {
        if (output.plane != .q) continue;
        for (0..2) |instance| {
            stage.cells[layout.cell(.from(0), @intCast(index), @intCast(instance))] = std.math.pow(f64, 10, @floatFromInt(output.row + instance));
        }
    }
    const x = try gpa.alloc(f64, circuit.unknown_count + 1);
    defer gpa.free(x);
    @memset(x, 0);
    charges.start(&circuit, stage, x, &pool, .w4);
    // Terminal by terminal (drain, gate, bulk), the two instances side by side.
    for ([_]f64{ -9990, -24975, 1, 2.5, 11100, 27750 }, charges.past.at[1]) |want, got| try testing.expectApproxEqRel(want, got, 1e-14);
}

test "a kernel gives the step bound its model's charges, tied terminals and parallel devices included" {
    // Oracle: the same three transistors through VerA's own evaluation, whose charges the
    // test above holds to `b4trunc.c`: one with its gate tied to its drain, one whose bulk
    // is its source, one of four parallel devices.
    const gpa = testing.allocator;
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    const words = try device.example(gpa, .bsim4va_bench);
    defer gpa.free(words);
    var found: [2][9]f64 = undefined;
    for (&found, [2]device.Kind{ .bsim4va_bench, .bsim4va }) |*values, kind| {
        if (kind == .bsim4va) device.withoutKernel(.bsim4va, words);
        var circuit = built: {
            var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 3, .name_bytes = 3, .batches = 1 });
            errdefer b.deinit();
            const nodes = [3]core.circuit.NodeId{ b.node("a"), b.node("b"), b.node("c") };
            const batch = try device.productionCard(&b, .bsim4va, words, 3);
            try testing.expectEqual(kind, batch.kind);
            try batch.instance(&b, &.{ nodes[0], nodes[0], core.circuit.ground, core.circuit.ground }, &.{});
            try batch.instance(&b, &.{ nodes[0], nodes[1], nodes[2], nodes[2] }, &.{});
            try batch.instance(&b, &.{ nodes[0], nodes[1], nodes[2], core.circuit.ground }, &.{.{ .name = "mfactor", .value = 4 }});
            break :built try b.finish();
        };
        defer circuit.deinit();
        var layout: Layout = try .init(gpa, &circuit);
        defer layout.deinit(gpa);
        var stage: Stage = try .init(gpa, &circuit, layout, 1, .none);
        defer stage.deinit(gpa);
        var charges: StepCharges = try .init(gpa, &circuit, layout, 1);
        defer charges.deinit(gpa);
        const x = [_]f64{ 0.9, 0.7, 0.2, 0 };
        for (layout.entries, stage.unknowns) |entry, *value| value.* = x[entry];
        @import("run.zig").evaluate(.linearize, circuit.batches[0], layout.offsets[0], &stage, &pool, .w4);
        charges.start(&circuit, stage, &x, &pool, .w4);
        @memcpy(values, charges.past.at[1]);
    }
    for (found[0], found[1]) |kernel, model| try testing.expectApproxEqRel(model, kernel, 1e-11);
}
