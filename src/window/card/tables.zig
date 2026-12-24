//! What a window's kernels read of a circuit and never write: the circuit,
//! its reduced system and the held solver's order in; every index table and
//! linear value of the `View`, uploaded, out. An unknown's row is its step in
//! the held factor's elimination, so the held inverse is triangular as it
//! lies; a source's node has a row of `x` behind them, and ground the last.
//! A source's row of the matrix, thousands of terms on a supply, is cut into
//! parts, which run through the kernels like any row.
//! Cites: `src/technique/mna/contributions.zig` (which output enters where);
//! `src/device/assembly/step_charges.zig` (what bounds a step).
//!
//! Contents:
//! - `pub fn admits(circuit: *const Circuit, split: *const Reduction) bool`: whether the kernels know all of it.
//! - `pub const Asked = struct`: what the tables are made of.
//! - `pub const none`: no row.
//! - `pub const Transistors = struct`: a kernel's launch.
//! - `pub const Tables = struct`: what stands on the host.
//!     - `pub fn init(arena: Allocator, gpa: Allocator, queue: anytype, view: *View, asked: Asked) (exec.Error || Allocator.Error)!Tables`
//! - `pub const production_kernels`: the kernels with an image, as `exec.Queue` takes them.
//! - `pub fn put(queue: anytype, comptime T: type, values: []const T) (exec.Error || Allocator.Error)![*]T`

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
const layout = @import("view.zig");
const View = layout.View;
const Circuit = core.circuit.Circuit;
const Reduction = solver.linear.reduction.Reduction;

/// No row.
pub const none = std.math.maxInt(u32);

/// Terminals and linear elements in one part of a source's row.
const part_terminals = 16;

/// The launch of every transistor of a kernel: which of `production_kernels`, and its arguments.
pub const Transistors = struct { kernel: usize, args: abi.Window };

/// Whether the kernels know all of `circuit`: its transistors have an image for a card, and its sources stand against ground.
pub fn admits(circuit: *const Circuit, split: *const Reduction) bool {
    if (split.sources.len != circuit.voltage_sources.volts.len) return false;
    for (circuit.batches) |batch| {
        for (production.on_card) |name| {
            if (std.mem.eql(u8, name, @tagName(device.kindOf(batch)))) break;
        } else return false;
    }
    return circuit.batches.len > 0;
}

/// What the tables are made of; `lanes` steps in the window.
pub const Asked = struct {
    circuit: *const Circuit,
    split: *const Reduction,
    structure: *const solver.linear.held.Structure,
    accuracy: core.Accuracy,
    lanes: u32,
    pool: *exec.Pool,
};

/// What stands on the host.
pub const Tables = struct {
    /// Per unknown of the circuit, its row of `x`; `none` for a source's branch.
    row_of: []const u32,
    /// Per part of a source's row, the source, as the reduction's.
    source_of_part: []const u32,
    kinds: []Transistors,

    /// Writes every table and size of `view`, and gives every plane its
    /// column. Asserts that the kernels know the circuit.
    pub fn init(arena: Allocator, gpa: Allocator, queue: anytype, view: *View, asked: Asked) (exec.Error || Allocator.Error)!Tables {
        const circuit = asked.circuit;
        const n = asked.structure.n;
        const sources: u32 = @intCast(asked.split.sources.len);
        assert(admits(circuit, asked.split));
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
        const kinds = try arena.alloc(Transistors, production.on_card.len);
        try making.kinds.resize(gpa, kinds.len);
        for (kinds, production.on_card, 0..) |*into, name, kernel| {
            const kind = std.meta.stringToEnum(device.Kind, name).?;
            const record = device.layoutOf(kind);
            var all: Gathered = .{};
            defer all.deinit(gpa);
            for (circuit.batches) |batch| if (device.kindOf(batch) == kind) {
                assert(record.state_count == 0 and batch.internal_count == 0);
                try all.add(gpa, batch, record);
            };
            const instances = all.multipliers.items.len;
            const rows = try gpa.alloc(u32, terminals * instances);
            defer gpa.free(rows);
            const kernels = &making.kinds.items[kernel];
            kernels.* = .{ .record = record, .instances = instances, .rows = try arena.alloc(u32, rows.len), .first_of = undefined, .entries = try arena.alloc(u32, terminals * rows.len) };
            for (0..terminals) |terminal| for (all.terminals.items, rows[terminal * instances ..][0..instances], kernels.rows[terminal * instances ..][0..instances]) |own, *row, *into_row| {
                row.* = making.rowOf(own[terminal]);
                into_row.* = try making.matrixRow(row.*);
            };
            // Until the pattern stands, an entry is its column.
            for (0..terminals) |row| for (0..terminals) |column| {
                const into_entries = kernels.entries[(row * terminals + column) * instances ..][0..instances];
                for (into_entries, kernels.rows[row * instances ..][0..instances], rows[column * instances ..][0..instances]) |*entry, own, at| entry.* = if (own == none or at >= n) none else at;
            };
            // Currents and charges lie in one plane, the partials in another, each in the record's order.
            var next: [2]u32 = .{ cells, partials };
            for (record.outputs[0..record.linearize_count], kernels.first_of[0..record.linearize_count]) |output, *into_first| {
                const plane = &next[@intFromBool(output.plane == .g or output.plane == .c)];
                into_first.* = plane.*;
                plane.* += @intCast(instances);
            }
            try listSites(gpa, record, instances, &kernels.first_of, rows, all.multipliers.items, .{ &site_cells, &site_rows, &site_scale });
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
        const entries = try making.pattern(asked.pool, queue, view, matrix_rows);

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
        view.round = try queue.column(layout.Round, 1);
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
        view.v = try queue.column(f64, (layout.basis_max + 1) * plane);
        view.z = try queue.column(f32, layout.basis_max * plane);
        view.w = try queue.column(f64, plane);
        inline for (.{ "scale", "pivot", "right", "middle", "guess", "dx" }) |name| @field(view, name) = try queue.column(f32, plane);
        view.sums = try queue.column(f64, layout.parts * (layout.basis_max + 2));
        const last = try queue.column(f64, points * slots);
        const point_table = try put(queue, u32, point_rows.items);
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
pub fn put(queue: anytype, comptime T: type, values: []const T) (exec.Error || Allocator.Error)![*]T {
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

    fn add(all: *Gathered, gpa: Allocator, batch: core.circuit.Batch, record: *const abi.Layout) !void {
        assert(record.terminal_count == terminals);
        const field: u8 = for (record.field_names[0..record.field_count], 0..) |named, at| {
            if (std.mem.eql(u8, std.mem.span(named), "mfactor")) break @intCast(at);
        } else unreachable; // a kernel with an image weighs its instances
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

/// Terminals of a transistor.
const terminals = 4;

/// The transistors of one kernel in the matrix: each terminal's row of it, and each pair's entry, `none` for none;
/// where each staged output lies in its plane.
const Kind = struct {
    record: *const abi.Layout,
    instances: usize,
    rows: []u32,
    entries: []u32,
    first_of: [64]u32,

    /// Where the entry of `rows[at]`'s terminal and terminal `column` of the same transistor lies.
    fn pair(kind: Kind, at: usize, column: usize) usize {
        return (at / kind.instances * terminals + column) * kind.instances + at % kind.instances;
    }
};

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
    kinds: std.ArrayList(Kind) = .empty,
    /// Of G and of C.
    linear: [2]std.ArrayList(struct { row: u32, column: u32, value: f64 }) = @splat(.empty),

    fn deinit(making: *Making) void {
        making.kinds.deinit(making.gpa);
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
    fn pattern(making: *Making, pool: *exec.Pool, queue: anytype, view: *View, matrix_rows: u32) !u32 {
        const gpa = making.gpa;
        const starts = try gpa.alloc(u32, @as(usize, matrix_rows) + 1);
        defer gpa.free(starts);
        @memset(starts, 0);
        // Every column a row is stamped in, its diagonal first, then each once.
        for (starts[1 .. making.n + 1]) |*count| count.* = 1;
        for (making.kinds.items) |kind| for (kind.rows, 0..) |row, at| {
            if (row == none) continue;
            for (0..terminals) |column| starts[row + 1] += @intFromBool(kind.entries[kind.pair(at, column)] != none);
        };
        for (making.linear) |list| for (list.items) |stamp| {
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
        const Rows = struct {
            starts: []u32,
            ends: []u32,
            columns: []u32,

            fn meet(rows: @This(), row: u32, column: u32) void {
                if (std.mem.findScalar(u32, rows.columns[rows.starts[row]..rows.ends[row]], column) != null) return;
                rows.columns[rows.ends[row]] = column;
                rows.ends[row] += 1;
            }
        };
        const met: Rows = .{ .starts = starts, .ends = ends, .columns = columns };
        for (making.kinds.items) |kind| for (kind.rows, 0..) |row, at| for (0..terminals) |column| {
            const own = kind.entries[kind.pair(at, column)];
            if (own != none) met.meet(row, own);
        };
        for (making.linear) |list| for (list.items) |stamp| met.meet(stamp.row, stamp.column);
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
        for (making.kinds.items) |kind| for (kind.rows, 0..) |row, at| for (0..terminals) |column| {
            const entry = &kind.entries[kind.pair(at, column)];
            if (entry.* != none) entry.* = found.at(row, entry.*);
        };
        // The view's lists: the rows' currents and charges, the entries of G and of C, each its terms in the outputs' order.
        const Listing = struct {
            kinds: []const Kind,
            lists: [4]struct { starts: []u32, terms: []u32 = &.{}, count: u32 = 0 },

            /// Counts, or gives, every term of list `which`; `starts[d + 1]` is where destination `d`'s next one goes.
            fn walk(listing: *const @This(), which: u32, comptime counts: bool) void {
                const list = listing.lists[which];
                const plane = ([4]abi.Plane{ .f, .q, .g, .c })[which];
                for (listing.kinds) |kind| for (kind.record.outputs[0..kind.record.linearize_count], 0..) |output, at| {
                    if (output.plane != plane) continue;
                    var buffer: [assembly.places_max]assembly.Place = undefined;
                    for (assembly.placesOf(kind.record, output, &buffer)) |place| {
                        const into = if (place.column) |column| kind.entries[(@as(usize, place.row) * terminals + column) * kind.instances ..] else kind.rows[place.row * kind.instances ..];
                        for (into[0..kind.instances], 0..) |to, instance| {
                            if (to == none) continue;
                            if (!counts) list.terms[list.starts[to + 1]] = kind.first_of[at] + @as(u32, @intCast(instance)) | @as(u32, @intFromBool(place.minus)) << 31;
                            list.starts[to + 1] += 1;
                        }
                    }
                };
            }

            fn count(listing: *@This(), which: u32, _: u32) void {
                const counts = listing.lists[which].starts;
                @memset(counts, 0);
                listing.walk(which, true);
                // From counts to where each begins, one place on: the second walk leaves them where the next begins.
                var sum: u32 = 0;
                for (counts[1..]) |*own| {
                    const here = own.*;
                    own.* = sum;
                    sum += here;
                }
                listing.lists[which].count = sum;
            }

            fn fill(listing: *@This(), which: u32, _: u32) void {
                listing.walk(which, false);
            }
        };
        var listing: Listing = .{ .kinds = making.kinds.items, .lists = undefined };
        var scratch: std.heap.ArenaAllocator = .init(gpa);
        defer scratch.deinit();
        for (&listing.lists, 0..) |*list, which| list.* = .{ .starts = try scratch.allocator().alloc(u32, @as(usize, if (which < 2) matrix_rows else entries) + 1) };
        pool.run(listing.lists.len, &listing, Listing.count);
        for (&listing.lists) |*list| list.terms = try scratch.allocator().alloc(u32, list.count);
        pool.run(listing.lists.len, &listing, Listing.fill);
        for (listing.lists, 0..) |list, which| {
            view.starts[which] = try put(queue, u32, list.starts);
            view.terms[which] = try put(queue, u32, list.terms);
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
/// are, three partials each, against the reference.
fn listSites(gpa: Allocator, record: *const abi.Layout, instances: usize, first_of: []const u32, rows: []const u32, multipliers: []const f64, lists: anytype) !void {
    const outputs = record.outputs[0..record.linearize_count];
    assert(record.reference != abi.no_row);
    for (outputs, 0..) |charge, at| {
        if (charge.plane != .q) continue;
        var partials: [3]struct { output: usize, column: u8 } = undefined;
        var count: usize = 0;
        for (outputs, 0..) |output, index| {
            if (output.plane != .c or output.row != charge.row) continue;
            assert(count < 3 and record.floating >> @intCast(output.column) & 1 == 1);
            partials[count] = .{ .output = index, .column = output.column };
            count += 1;
        }
        assert(count == 3);
        for (0..instances) |i| {
            const own: u32 = @intCast(i);
            try lists[0].append(gpa, .{ first_of[at] + own, first_of[partials[0].output] + own, first_of[partials[1].output] + own, first_of[partials[2].output] + own });
            try lists[1].append(gpa, .{ rows[partials[0].column * instances + i], rows[partials[1].column * instances + i], rows[partials[2].column * instances + i], rows[@as(usize, record.reference) * instances + i] });
            try lists[2].append(gpa, 1 / multipliers[i]);
        }
    }
}
