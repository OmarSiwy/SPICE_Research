//! What a window's kernels read of a circuit and never write: the circuit,
//! its reduced system and the held solver's order in; every index table and
//! linear value of the `View`, uploaded, out. An unknown's row is its step in
//! the held factor's elimination, so the held inverse is triangular as it
//! lies; a source's node has a row of `x` behind them, and ground the last.
//! A source's row of the matrix, thousands of terms on a supply, is cut into
//! parts, which run through the kernels like any row.
//! Cites: `src/device/technique/mna/contributions.zig` (which output enters where);
//! `src/device/assembly/step_charges.zig` (what bounds a step: the host's own list is read, so a model's rule stands there alone).
//!
//! Contents:
//! - `pub const Bar = union(enum)`, `pub fn barOf(circuit: *const Circuit, split: *const Reduction) ?Bar`: what keeps a circuit off a card.
//! - `pub fn hasImage(kind: device.Kind) bool`: whether a card evaluates a batch of that kind; the host does any other.
//! - `pub const Asked = struct`: what the tables are made of.
//! - `pub const none`: no row.
//! - `pub const Transistors = struct`: a kernel's launch.
//! - `pub const Beside = struct`: a batch the host evaluates.
//! - `pub const Tables = struct`: what stands on the host.
//!     - `pub fn init(arena: Allocator, gpa: Allocator, queue: anytype, view: *View, asked: Asked) (exec.Error || Allocator.Error)!Tables`
//! - `pub const production_kernels`: the kernels with an image, as `exec.Queue` takes them.
//! - `pub fn put(queue: anytype, comptime T: type, values: []const T) (exec.Error || Allocator.Error)![*]T`

const std = @import("std");
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const assembly = @import("assembly");
const held = @import("held");
const production = @import("production");
const abi = @import("model_abi");
const layout = @import("view.zig");
const matrix = @import("matrix.zig");
const Sites = @import("sites.zig").Sites;
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const View = layout.View;
const Circuit = core.circuit.Circuit;
const Making = matrix.Making;
const Placed = matrix.Placed;
const entriesOf = matrix.entriesOf;
const Reduction = @import("matrix").reduction.Reduction;

/// No row.
pub const none = layout.none;
/// The launch of every transistor of a kernel: which of `production_kernels`, and its arguments.
pub const Transistors = struct { kernel: usize, args: abi.Window };

/// A batch that the host evaluates every round: its number in the circuit, and per output its first row of the cells or of the partials.
pub const Beside = struct { batch: u32, first_of: []const u32 };

/// What keeps a circuit off a card, and the model where it is one.
pub const Bar = union(enum) {
    /// It is not one transient on ngspice's grid by the trapezoid that watches no crossing.
    transient,
    /// Its matrix has no held factor, or is larger than a held inverse counts.
    matrix,
    /// A current is an unknown of it: a coil's, a controlled voltage's, that of a source between two nodes.
    current,
    /// No device of it has a kernel with an image.
    transistor,
    /// This model keeps something from one step to the next.
    state: device.Kind,
    /// This linear model holds a charge.
    charge: device.Kind,
    /// A wire of it is held by so little that its steps want the sum of its nodes' equations, which the tables of a card have no row for.
    wire,
    /// This model came with the deck.
    module: device.Kind,
};

/// What the tables are made of; `lanes` steps in the window.
pub const Asked = struct {
    circuit: *const Circuit,
    split: *const Reduction,
    structure: *const held.Structure,
    layout: assembly.Layout,
    /// Of one lane, started; and what it staged of the devices whose partials are constants.
    charges: *const assembly.StepCharges,
    stage: *const assembly.Stage,
    /// As the steps' error is tested with it (`clock.Grid.tested`).
    accuracy: core.Accuracy,
    lanes: u32,
};

/// What stands on the host.
pub const Tables = struct {
    /// Per unknown of the circuit, its row of `x`; `none` for a source's branch.
    row_of: []const u32,
    /// Per part of a source's row, the source, as the reduction's.
    source_of_part: []const u32,
    kinds: []Transistors,
    /// What the host evaluates, the cells and partials it fills, `from .. to` each, and the unknowns it reads for that.
    beside: []const Beside,
    filled: [2][2]u32,
    read: []const u32,

    /// Writes every table and size of `view`, and gives every plane its
    /// column. Asserts that the kernels know the circuit.
    pub fn init(arena: Allocator, gpa: Allocator, queue: anytype, view: *View, asked: Asked) (exec.Error || Allocator.Error)!Tables {
        const circuit = asked.circuit;
        const n = asked.structure.n;
        const sources: u32 = @intCast(asked.split.sources.len);
        assert(barOf(circuit, asked.split) == null);
        var making: Making = .{ .gpa = gpa, .n = n, .ground = n + sources, .open = try gpa.alloc(u32, sources), .filled = try gpa.alloc(u32, sources) };
        defer making.deinit();
        @memset(making.filled, matrix.part_terminals);
        const row_of = try arena.alloc(u32, circuit.unknown_count);
        making.row_of = row_of;
        @memset(row_of, none);
        for (asked.structure.unknown_of, 0..) |reduced, step| row_of[asked.split.unknowns[reduced]] = @intCast(step);
        for (asked.split.sources, n..) |source, row| row_of[source.node] = @intCast(row);

        // The devices: each kernel with an image has all its batches together, then come the batches that the host evaluates.
        var sites: Sites = .{};
        defer sites.deinit(gpa);
        const batches = try gpa.alloc(Placed, circuit.batches.len);
        defer gpa.free(batches);
        @memset(batches, .{ .kind = none, .first = 0 });
        const kinds = try arena.alloc(Transistors, production.on_card.len);
        for (kinds, production.on_card, 0..) |*into, name, kernel| {
            const kind = std.meta.stringToEnum(device.Kind, name).?;
            const record = device.layoutOf(kind);
            var all: Gathered = .{};
            defer all.deinit(gpa);
            for (circuit.batches, batches) |batch, *placed| if (device.kindOf(batch) == kind) {
                assert(record.state_count == 0 and batch.internal_count == 0);
                placed.* = .{ .kind = @intCast(kernel), .first = @intCast(all.multipliers.items.len) };
                try all.add(gpa, batch, record);
            };
            const next = .{ making.next, making.points.items.len };
            const instances = all.multipliers.items.len;
            try making.kinds.append(gpa, try making.placed(arena, asked, batches, @intCast(kernel), record, record.outputs[0..record.linearize_count], instances));
            into.* = .{ .kernel = kernel, .args = .{
                .x = undefined,
                .last = undefined,
                .slot = undefined,
                .seed = undefined,
                .limited = undefined,
                .cells = undefined,
                .partials = undefined,
                .rows = undefined,
                .multiplier = try put(queue, f64, all.multipliers.items),
                .card = try put(queue, u32, all.cards.items),
                .tables = try put(queue, f64, all.tables.items),
                .first_point = @intCast(next[1]),
                .first_cell = next[0][0],
                .first_partial = next[0][1],
                .instances = @intCast(instances),
                .lanes = asked.lanes,
                .live = 0,
                .slots = asked.lanes + 3,
            } };
        }
        const from_host = making.next;
        const transistor_points = making.points.items.len;
        var beside: std.ArrayList(Beside) = .empty;
        for (circuit.batches, batches, 0..) |batch, *placed, index| {
            if (hasImage(device.kindOf(batch)) or batch.instance_count == 0) continue;
            placed.* = .{ .kind = @intCast(making.kinds.items.len), .first = 0 };
            const kind = try making.placed(arena, asked, batches, placed.kind, device.layoutOf(device.kindOf(batch)), asked.layout.staged[index].outputs, batch.instance_count);
            try making.kinds.append(gpa, kind);
            if (batch.plane == .iteration) try beside.append(arena, .{ .batch = @intCast(index), .first_of = kind.first_of }) else try making.constant(asked, batch, index, kind);
        }
        const transistor_sites = try sites.ofDevices(gpa, &making, asked, batches);

        // The linear elements, a capacitor a site too.
        for (circuit.resistors.a, circuit.resistors.b, circuit.resistors.siemens) |a, b, siemens| try making.element(0, making.rowOf(a), making.rowOf(b), siemens);
        for (circuit.grounded_capacitors.node, circuit.grounded_capacitors.farads, asked.charges.farads[0]) |a, farads, of_one| {
            try making.element(1, making.rowOf(a), making.ground, farads);
            try sites.rows.append(gpa, .{ making.rowOf(a), making.ground, 0, 0 });
            try sites.scale.append(gpa, of_one);
        }
        for (circuit.coupling_capacitors.a, circuit.coupling_capacitors.b, circuit.coupling_capacitors.farads, asked.charges.farads[1]) |a, b, farads, of_one| {
            try making.element(1, making.rowOf(a), making.rowOf(b), farads);
            try sites.rows.append(gpa, .{ making.rowOf(a), making.rowOf(b), 0, 0 });
            try sites.scale.append(gpa, of_one);
        }
        const matrix_rows = n + @as(u32, @intCast(making.parts.items.len));
        const entries = try making.pattern(queue, view, matrix_rows);

        const lanes: usize = asked.lanes;
        const rows = making.ground + 1;
        view.unknowns = n;
        view.matrix_rows = matrix_rows;
        view.rows = rows;
        view.entries = entries;
        view.transistor_sites = transistor_sites;
        view.listed_sites = @intCast(sites.cells.items.len);
        view.sites = @intCast(sites.rows.items.len);
        view.lanes = asked.lanes;
        view.slots = asked.lanes + 3;
        inline for (.{ "reltol", "vntol", "abstol", "chgtol", "trtol" }) |name| @field(view, name) = @field(asked.accuracy, name);
        view.loose_over = @import("nonlinear").balance.looseOver(asked.accuracy, asked.layout.emission);
        view.site_cells = try put(queue, [4]u32, sites.cells.items);
        view.site_rows = try put(queue, [4]u32, sites.rows.items);
        view.site_scale = try put(queue, f64, sites.scale.items);
        view.site_terms = try put(queue, layout.Term, sites.terms.items);

        // The planes.
        const slots: usize = view.slots;
        view.round = try queue.column(layout.Round, 1);
        view.x = try queue.column(f64, rows * slots);
        inline for (.{ "charge", "rate" }) |name| @field(view, name) = try queue.column(f64, matrix_rows * slots);
        inline for (.{ "site_charge", "site_rate" }) |name| @field(view, name) = try queue.column(f64, view.sites * slots);
        view.cells = try queue.column(f64, making.next[0] * lanes);
        view.partials = try queue.column(f32, making.next[1] * lanes);
        for (making.constants.items) |constant| {
            const near = try queue.staging(f64, lanes);
            @memset(near, constant.value);
            try queue.upload(f64, view.cells + constant.cell * lanes, near);
        }
        view.static = try queue.column(f64, matrix_rows * lanes);
        inline for (.{ "g", "c", "a" }) |name| @field(view, name) = try queue.column(f32, entries * lanes);
        view.fed = try queue.column(f64, (matrix_rows - n) * lanes);
        view.source_x = try queue.column(f64, sources * lanes);
        view.out = try queue.column(f64, n * lanes);
        const plane = rows * lanes;
        view.v = try queue.column(f64, (layout.basis_max + 1) * plane);
        view.z = try queue.column(f32, layout.basis_max * plane);
        view.w = try queue.column(f64, plane);
        inline for (.{ "scale", "pivot", "right", "guess", "dx" }) |name| @field(view, name) = try queue.column(f32, plane);
        view.sums = try queue.column(f64, layout.parts * (layout.basis_max + 2));
        const last = try queue.column(f64, transistor_points * slots);
        const point_table = try put(queue, u32, making.points.items[0..transistor_points]);
        for (kinds) |*batch| {
            batch.args.x = view.x;
            batch.args.last = last;
            batch.args.rows = point_table;
            batch.args.slot = &view.round[0].slot;
            batch.args.seed = &view.round[0].seed;
            batch.args.limited = &view.round[0].limited;
            batch.args.cells = view.cells;
            batch.args.partials = view.partials;
        }
        // The unknowns that devices of the host read, each once.
        var read: std.ArrayList(u32) = .empty;
        var shown: std.ArrayList(u32) = .empty;
        defer shown.deinit(gpa);
        const seen = try gpa.alloc(bool, circuit.unknown_count);
        defer gpa.free(seen);
        @memset(seen, false);
        for (beside.items) |one| for (entriesOf(asked.layout, one.batch)) |unknown| if (unknown < seen.len and !seen[unknown]) {
            seen[unknown] = true;
            try read.append(arena, unknown);
            try shown.append(gpa, row_of[unknown]);
        };
        view.shown_rows = @intCast(shown.items.len);
        view.shown_of = try put(queue, u32, shown.items);
        view.shown = try queue.column(f64, shown.items.len * slots);
        return .{ .row_of = row_of, .source_of_part = try arena.dupe(u32, making.parts.items), .kinds = kinds, .beside = beside.items, .filled = .{ .{ from_host[0], making.next[0] }, .{ from_host[1], making.next[1] } }, .read = read.items };
    }
};

/// The kernels with an image, in the order of `production.on_card`. On the host each runs the library's body.
pub const production_kernels = list: {
    var list: [production.on_card.len]type = undefined;
    for (&list, production.on_card) |*K, name| K.* = exec.group.Elements(name ++ "_window", abi.Window, abi.window_group, struct {
        fn body(args: *const abi.Window, element: usize) void {
            abi.externs(abi.Admission, "", name).window(args, element);
        }
    }.body);
    break :list list;
};

/// The batches of one kernel as one: an instance's multiplier, its card's table.
const Gathered = struct {
    multipliers: std.ArrayList(f64) = .empty,
    cards: std.ArrayList(u32) = .empty,
    tables: std.ArrayList(f64) = .empty,

    fn deinit(all: *Gathered, gpa: Allocator) void {
        inline for (.{ &all.multipliers, &all.cards, &all.tables }) |list| list.deinit(gpa);
    }

    fn add(all: *Gathered, gpa: Allocator, batch: core.circuit.Batch, record: *const abi.Layout) !void {
        const field: u8 = for (record.field_names[0..record.field_count], 0..) |named, at| {
            if (std.mem.eql(u8, std.mem.span(named), "mfactor")) break @intCast(at);
        } else unreachable; // a kernel with an image weighs its instances
        const words = device.layoutOf(device.modelOfKernel(device.kindOf(batch))).word_count;
        var room: [core.circuit.held_words_max]f64 = undefined;
        for (batch.parts) |part| {
            const card_index: u32 = @intCast(all.tables.items.len / record.word_count);
            try all.tables.appendSlice(gpa, part.words(&room)[words + 1 ..][0..record.word_count]);
            try all.cards.appendNTimes(gpa, card_index, part.count);
        }
        try all.multipliers.appendSlice(gpa, batch.field(field));
    }
};

/// What of `circuit`, with its sources taken out by `split`, keeps it off a card: null where the kernels know most of it and the host can do the rest.
pub fn barOf(circuit: *const Circuit, split: *const Reduction) ?Bar {
    if (split.sources.len != circuit.voltage_sources.volts.len) return .current;
    var with_image = false;
    for (circuit.batches) |batch| {
        if (batch.instance_count == 0) continue;
        if (hasImage(device.kindOf(batch))) {
            with_image = true;
            continue;
        }
        const kind = device.kindOf(batch);
        if (device.sumsCharge(kind) or device.holdsPosition(batch)) return .{ .state = kind };
        if (batch.plane == .step_size and device.layoutOf(kind).site_count > 0) return .{ .charge = kind };
    }
    return if (with_image) null else .transistor;
}

/// Whether a card has the kernel `kind`.
pub fn hasImage(kind: device.Kind) bool {
    return for (production.on_card) |name| {
        if (std.mem.eql(u8, name, device.nameOf(kind))) break true;
    } else false;
}

/// `values` as a column of the queue.
pub fn put(queue: anytype, comptime T: type, values: []const T) (exec.Error || Allocator.Error)![*]T {
    const near = try queue.staging(T, values.len);
    @memcpy(near, values);
    const far = try queue.column(T, values.len);
    try queue.upload(T, far, near);
    return far;
}
