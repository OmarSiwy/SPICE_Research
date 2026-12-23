//! What a window's kernels read of a circuit and never write: the circuit,
//! its reduced system and the held solver's order in; every index table and
//! linear value of the `View`, uploaded, out. An unknown's row is its step in
//! the held factor's elimination, so the held inverse is triangular as it
//! lies; a source's node has a row of `x` behind them, and ground the last.
//! A source's row of the matrix, thousands of terms on a supply, is cut into
//! parts of `part_terminals` terminals, which run through the kernels like any row.
//! Takes a circuit of transistors with an image for a card, resistors,
//! capacitors and sources against ground, and refuses any other.
//! Cites: README.md of this folder; `src/technique/mna/contributions.zig`
//! (which output enters where); `src/device/assembly/step_charges.zig` (what bounds a step).
//!
//! Contents:
//! - `pub const none`: no row.
//! - `pub const Transistors = struct`: a kernel's launch.
//! - `pub const Tables = struct`: what stands on the host.
//!     - `pub fn init(arena: Allocator, gpa: Allocator, queue: anytype, view: *View, asked: Asked) !?Tables`
//! - `pub const Asked = struct`: what they are made of.
//! - `pub const production_kernels`: the kernels with an image, as `exec.Queue` takes them.
//! - `pub fn put(queue: anytype, comptime T: type, values: []const T) ![*]T`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const device = @import("device");
const assembly = @import("assembly");
const solver = @import("solver");
const production = @import("production");
const abi = @import("vera_abi");
const card = @import("window").card;
const View = card.view.View;
const Circuit = core.circuit.Circuit;
const Reduction = solver.linear.reduction.Reduction;

/// No row.
pub const none = std.math.maxInt(u32);

/// Terminals and linear elements in one part of a source's row.
const part_terminals = 16;

/// The launch of every transistor of a kernel: which of `production_kernels`, its arguments but for the live steps.
pub const Transistors = struct { kernel: usize, args: abi.Window };

/// What the tables are made of.
pub const Asked = struct {
    circuit: *const Circuit,
    split: *const Reduction,
    structure: *const solver.linear.held.Structure,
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

    /// Writes every table and size of `view`, and gives every plane its
    /// column. Null where the circuit holds what the kernels do not know.
    pub fn init(arena: Allocator, gpa: Allocator, queue: anytype, view: *View, asked: Asked) !?Tables {
        const circuit = asked.circuit;
        const n = asked.structure.n;
        const sources: u32 = @intCast(asked.split.sources.len);
        if (sources != circuit.voltage_sources.volts.len) return null;
        var making: Making = .{ .gpa = gpa, .n = n, .ground = n + sources, .open = try gpa.alloc(u32, sources), .filled = try gpa.alloc(u32, sources) };
        defer making.deinit();
        @memset(making.filled, part_terminals);
        const row_of = try arena.alloc(u32, circuit.unknown_count);
        making.row_of = row_of;
        @memset(row_of, none);
        for (asked.structure.unknown_of, 0..) |reduced, step| row_of[asked.split.unknowns[reduced]] = @intCast(step);
        for (asked.split.sources, n..) |source, row| row_of[source.node] = @intCast(row);

        // The transistors, every batch of a kernel together: which cell enters where, and the sites that bound a step.
        var cells: u32 = 0;
        var partials: u32 = 0;
        var points: u32 = 0;
        var point_rows: std.ArrayList(u32) = .empty;
        var site_cells: std.ArrayList([4]u32) = .empty;
        var site_rows: std.ArrayList([4]u32) = .empty;
        var site_scale: std.ArrayList(f64) = .empty;
        defer inline for (.{ &point_rows, &site_cells, &site_rows, &site_scale }) |list| list.deinit(gpa);
        for (circuit.batches) |batch| {
            for (production.on_card) |name| {
                if (std.mem.eql(u8, name, @tagName(device.kindOf(batch)))) break;
            } else return null;
        }
        const kinds = try arena.alloc(Transistors, production.on_card.len);
        for (kinds, production.on_card, 0..) |*into, name, kernel| {
            const kind = std.meta.stringToEnum(device.Kind, name).?;
            const record = device.layoutOf(kind);
            var all: Gathered = .{};
            defer all.deinit(gpa);
            for (circuit.batches) |batch| if (device.kindOf(batch) == kind) {
                if (record.state_count > 0 or batch.internal_count > 0) return null;
                try all.add(gpa, batch, record) orelse return null;
            };
            const instances = all.multipliers.items.len;
            const rows = try gpa.alloc(u32, record.terminal_count * instances);
            defer gpa.free(rows);
            const into_rows = try gpa.alloc(u32, rows.len);
            defer gpa.free(into_rows);
            for (0..record.terminal_count) |terminal| for (all.terminals.items, 0..) |own, i| {
                rows[terminal * instances + i] = making.rowOf(own[terminal]);
                into_rows[terminal * instances + i] = try making.matrixRow(rows[terminal * instances + i]);
            };
            // Currents and charges lie in one plane, the partials in another, each in the record's order.
            var next: [2]u32 = .{ cells, partials };
            var first_of: [64]u32 = undefined;
            for (record.outputs[0..record.linearize_count], first_of[0..record.linearize_count]) |output, *into_first| {
                const plane = &next[@intFromBool(output.plane == .g or output.plane == .c)];
                into_first.* = plane.*;
                plane.* += @intCast(instances);
            }
            for (record.outputs[0..record.linearize_count], first_of[0..record.linearize_count]) |output, first| {
                var buffer: [assembly.places_max]assembly.Place = undefined;
                for (assembly.placesOf(record, output, &buffer)) |place| for (0..instances) |instance| {
                    const row = into_rows[place.row * instances + instance];
                    const column = if (place.column) |own| rows[own * instances + instance] else 0;
                    if (row == none or column >= n) continue;
                    try making.stamps[@backingInt(output.plane)].append(gpa, .{ .row = row, .column = column, .term = first + @as(u32, @intCast(instance)) | @as(u32, @intFromBool(place.minus)) << 31 });
                };
            }
            try listSites(gpa, record, instances, &first_of, rows, all.multipliers.items, .{ &site_cells, &site_rows, &site_scale }) orelse return null;
            try point_rows.appendSlice(gpa, rows);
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
                .first_point = points,
                .first_cell = cells,
                .first_partial = partials,
                .instances = @intCast(instances),
                .lanes = asked.lanes,
                .live = 0,
                .slots = asked.lanes + 3,
            } };
            points += @intCast(rows.len);
            cells, partials = next;
        }
        const transistor_sites: u32 = @intCast(site_cells.items.len);

        // The linear elements, a capacitor a site too.
        for (circuit.resistors.a, circuit.resistors.b, circuit.resistors.siemens) |a, b, siemens| try making.element(0, making.rowOf(a), making.rowOf(b), siemens);
        for (circuit.grounded_capacitors.node, circuit.grounded_capacitors.farads) |a, farads| {
            try making.element(1, making.rowOf(a), making.ground, farads);
            try site_rows.append(gpa, .{ making.rowOf(a), making.ground, 0, 0 });
            try site_scale.append(gpa, farads);
        }
        for (circuit.coupling_capacitors.a, circuit.coupling_capacitors.b, circuit.coupling_capacitors.farads) |a, b, farads| {
            try making.element(1, making.rowOf(a), making.rowOf(b), farads);
            try site_rows.append(gpa, .{ making.rowOf(a), making.rowOf(b), 0, 0 });
            try site_scale.append(gpa, farads);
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
        view.sites = @intCast(site_rows.items.len);
        view.lanes = asked.lanes;
        view.slots = asked.lanes + 3;
        inline for (.{ "reltol", "vntol", "abstol", "chgtol", "trtol" }) |name| @field(view, name) = @field(asked.accuracy, name);
        view.site_cells = try put(queue, [4]u32, site_cells.items);
        view.site_rows = try put(queue, [4]u32, site_rows.items);
        view.site_scale = try put(queue, f64, site_scale.items);

        // The planes.
        const slots: usize = view.slots;
        view.round = try queue.column(card.view.Round, 1);
        view.x = try queue.column(f64, rows * slots);
        inline for (.{ "charge", "rate" }) |name| @field(view, name) = try queue.column(f64, matrix_rows * slots);
        inline for (.{ "site_charge", "site_rate" }) |name| @field(view, name) = try queue.column(f64, view.sites * slots);
        view.cells = try queue.column(f64, cells * lanes);
        view.partials = try queue.column(f32, partials * lanes);
        view.static = try queue.column(f64, matrix_rows * lanes);
        inline for (.{ "g", "c", "a" }) |name| @field(view, name) = try queue.column(f32, entries * lanes);
        view.fed = try queue.column(f64, (matrix_rows - n) * lanes);
        view.source_x = try queue.column(f64, sources * lanes);
        view.out = try queue.column(f64, n * lanes);
        const plane = rows * lanes;
        view.v = try queue.column(f64, (card.view.basis_max + 1) * plane);
        view.z = try queue.column(f32, card.view.basis_max * plane);
        view.w = try queue.column(f64, plane);
        inline for (.{ "scale", "pivot", "right", "middle", "guess", "dx" }) |name| @field(view, name) = try queue.column(f32, plane);
        view.sums = try queue.column(f64, card.view.parts * (card.view.basis_max + 2));
        const last = try queue.column(f64, points * slots);
        const terminals = try put(queue, u32, point_rows.items);
        for (kinds) |*batch| {
            batch.args.x = view.x;
            batch.args.last = last;
            batch.args.rows = terminals;
            batch.args.slot = &view.round[0].slot;
            batch.args.seed = &view.round[0].seed;
            batch.args.limited = &view.round[0].limited;
            batch.args.cells = view.cells;
            batch.args.partials = view.partials;
        }
        return .{ .row_of = row_of, .source_of_part = try arena.dupe(u32, making.parts.items), .kinds = kinds };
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

/// `values` as a column of the queue.
pub fn put(queue: anytype, comptime T: type, values: []const T) ![*]T {
    const near = try queue.staging(T, values.len);
    @memcpy(near, values);
    const far = try queue.column(T, values.len);
    try queue.upload(T, far, near);
    return far;
}

// ---- private ----

/// The batches of one kernel as one: an instance's terminals, its multiplier, its card's table.
const Gathered = struct {
    terminals: std.ArrayList([4]core.circuit.NodeId) = .empty,
    multipliers: std.ArrayList(f64) = .empty,
    cards: std.ArrayList(u32) = .empty,
    tables: std.ArrayList(f64) = .empty,

    fn deinit(all: *Gathered, gpa: Allocator) void {
        inline for (.{ &all.terminals, &all.multipliers, &all.cards, &all.tables }) |list| list.deinit(gpa);
    }

    /// Null for a batch of other terminals or without a multiplier.
    fn add(all: *Gathered, gpa: Allocator, batch: core.circuit.Batch, record: *const abi.Layout) !?void {
        if (record.terminal_count != 4) return null;
        const field: u8 = for (record.field_names[0..record.field_count], 0..) |named, at| {
            if (std.mem.eql(u8, std.mem.span(named), "mfactor")) break @intCast(at);
        } else return null;
        const words = device.layoutOf(device.modelOfKernel(device.kindOf(batch))).word_count;
        const card_index: u32 = @intCast(all.tables.items.len / record.word_count);
        try all.tables.appendSlice(gpa, batch.card[words + 1 ..][0..record.word_count]);
        try all.multipliers.appendSlice(gpa, batch.field(field));
        try all.cards.appendNTimes(gpa, card_index, batch.instance_count);
        for (0..batch.instance_count) |i| {
            var own: [4]core.circuit.NodeId = undefined;
            for (&own, 0..) |*node, terminal| node.* = batch.terminal(@intCast(terminal))[i];
            try all.terminals.append(gpa, own);
        }
    }
};

/// A cell that enters a row, or an entry of one.
const Stamp = struct { row: u32, column: u32, term: u32 };

/// The matrix in the making.
const Making = struct {
    gpa: Allocator,
    n: u32,
    ground: u32,
    row_of: []const u32 = &.{},
    /// Per source its last part, and the terminals that has.
    open: []u32,
    filled: []u32,
    /// Per part its source.
    parts: std.ArrayList(u32) = .empty,
    /// By plane: f, g, q, c.
    stamps: [4]std.ArrayList(Stamp) = @splat(.empty),
    /// Of G and of C.
    linear: [2]std.ArrayList(struct { row: u32, column: u32, value: f64 }) = @splat(.empty),

    fn deinit(making: *Making) void {
        for (&making.stamps) |*list| list.deinit(making.gpa);
        for (&making.linear) |*list| list.deinit(making.gpa);
        making.parts.deinit(making.gpa);
        making.gpa.free(making.open);
        making.gpa.free(making.filled);
    }

    fn rowOf(making: *const Making, node: core.circuit.NodeId) u32 {
        return if (node == core.circuit.ground) making.ground else making.row_of[Circuit.unknownOf(node).index()];
    }

    /// The matrix's row for one more terminal on row `row` of `x`: its own, a part of a source's, or none for ground.
    fn matrixRow(making: *Making, row: u32) !u32 {
        if (row < making.n) return row;
        if (row == making.ground) return none;
        const source = row - making.n;
        if (making.filled[source] == part_terminals) {
            making.open[source] = @intCast(making.parts.items.len);
            making.filled[source] = 0;
            try making.parts.append(making.gpa, source);
        }
        making.filled[source] += 1;
        return making.n + making.open[source];
    }

    /// A linear element of `value` between two rows of `x`.
    fn element(making: *Making, plane: u1, a: u32, b: u32, value: f64) !void {
        for ([2][2]u32{ .{ a, b }, .{ b, a } }) |ends| {
            const row = try making.matrixRow(ends[0]);
            if (row == none) continue;
            try making.linear[plane].append(making.gpa, .{ .row = row, .column = ends[0], .value = value });
            if (ends[1] != making.ground) try making.linear[plane].append(making.gpa, .{ .row = row, .column = ends[1], .value = -value });
        }
    }

    /// Uploads the pattern, the linear values and the lists of cells; returns the entries.
    fn pattern(making: *Making, queue: anytype, view: *View, matrix_rows: u32) !u32 {
        const gpa = making.gpa;
        const starts = try gpa.alloc(u32, @as(usize, matrix_rows) + 1);
        defer gpa.free(starts);
        @memset(starts, 0);
        // Every column a row is stamped in, its diagonal first, then each once.
        for (starts[1 .. making.n + 1]) |*count| count.* = 1;
        inline for (.{ making.stamps[1].items, making.stamps[3].items, making.linear[0].items, making.linear[1].items }) |list| for (list) |stamp| {
            starts[stamp.row + 1] += 1;
        };
        for (starts[1..], starts[0..matrix_rows]) |*end, start| end.* += start;
        const columns = try gpa.alloc(u32, starts[matrix_rows]);
        defer gpa.free(columns);
        const ends = try gpa.dupe(u32, starts[0..matrix_rows]);
        defer gpa.free(ends);
        for (0..making.n) |row| {
            columns[ends[row]] = @intCast(row);
            ends[row] += 1;
        }
        inline for (.{ making.stamps[1].items, making.stamps[3].items, making.linear[0].items, making.linear[1].items }) |list| for (list) |stamp| {
            const own = columns[starts[stamp.row]..ends[stamp.row]];
            if (std.mem.findScalar(u32, own, stamp.column) != null) continue;
            columns[ends[stamp.row]] = stamp.column;
            ends[stamp.row] += 1;
        };
        var entries: u32 = 0;
        for (0..matrix_rows) |row| {
            const own = columns[starts[row]..ends[row]];
            std.mem.sort(u32, own, {}, std.sort.asc(u32));
            starts[row] = entries;
            std.mem.copyForwards(u32, columns[entries..][0..own.len], own);
            entries += @intCast(own.len);
        }
        starts[matrix_rows] = entries;
        const found: Entry = .{ .starts = starts, .columns = columns[0..entries] };
        view.entry_starts = try put(queue, u32, starts);
        view.entry_columns = try put(queue, u32, columns[0..entries]);
        const diagonal = try gpa.alloc(u32, making.n);
        defer gpa.free(diagonal);
        for (diagonal, 0..) |*entry, row| entry.* = found.at(@intCast(row), @intCast(row));
        view.diagonal = try put(queue, u32, diagonal);
        for (making.linear, 0..) |list, plane| {
            const values = try gpa.alloc(f64, entries);
            defer gpa.free(values);
            @memset(values, 0);
            for (list.items) |stamp| values[found.at(stamp.row, stamp.column)] += stamp.value;
            (if (plane == 0) &view.entry_g else &view.entry_c).* = try put(queue, f64, values);
        }
        // The view's lists: currents, charges, G, C; the planes': f, g, q, c.
        for ([4]usize{ 0, 2, 1, 3 }, 0..) |plane, which| {
            const list = making.stamps[plane].items;
            const by_entry = which >= 2;
            const cuts = try gpa.alloc(u32, @as(usize, if (by_entry) entries else matrix_rows) + 1);
            defer gpa.free(cuts);
            const terms = try gpa.alloc(u32, list.len);
            defer gpa.free(terms);
            @memset(cuts, 0);
            for (list) |*stamp| {
                if (by_entry) stamp.row = found.at(stamp.row, stamp.column);
                cuts[stamp.row + 1] += 1;
            }
            for (cuts[1..], cuts[0 .. cuts.len - 1]) |*end, start| end.* += start;
            const next = try gpa.dupe(u32, cuts);
            defer gpa.free(next);
            for (list) |stamp| {
                terms[next[stamp.row]] = stamp.term;
                next[stamp.row] += 1;
            }
            view.starts[which] = try put(queue, u32, cuts);
            view.terms[which] = try put(queue, u32, terms);
        }
        return entries;
    }
};

/// The entries by rows.
const Entry = struct {
    starts: []const u32,
    columns: []const u32,

    fn at(entry: Entry, row: u32, column: u32) u32 {
        return entry.starts[row] + @as(u32, @intCast(std.mem.findScalar(u32, entry.columns[entry.starts[row]..entry.starts[row + 1]], column).?));
    }
};

/// The sites of a batch that bound a step: the charge at each node its sites
/// are, three partials each, against the reference. Null for any other kind of kernel.
fn listSites(gpa: Allocator, record: *const abi.Layout, instances: usize, first_of: []const u32, rows: []const u32, multipliers: []const f64, lists: anytype) !?void {
    const outputs = record.outputs[0..record.linearize_count];
    if (record.reference == abi.no_row) return null;
    for (outputs, 0..) |charge, at| {
        if (charge.plane != .q) continue;
        var partials: [3]struct { output: usize, column: u8 } = undefined;
        var count: usize = 0;
        for (outputs, 0..) |output, index| {
            if (output.plane != .c or output.row != charge.row) continue;
            if (count == 3 or record.floating >> @intCast(output.column) & 1 == 0) return null;
            partials[count] = .{ .output = index, .column = output.column };
            count += 1;
        }
        if (count != 3) return null;
        for (0..instances) |i| {
            const own: u32 = @intCast(i);
            try lists[0].append(gpa, .{ first_of[at] + own, first_of[partials[0].output] + own, first_of[partials[1].output] + own, first_of[partials[2].output] + own });
            try lists[1].append(gpa, .{ rows[partials[0].column * instances + i], rows[partials[1].column * instances + i], rows[partials[2].column * instances + i], rows[@as(usize, record.reference) * instances + i] });
            try lists[2].append(gpa, 1 / multipliers[i]);
        }
    }
}
