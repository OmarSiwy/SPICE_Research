//! The entries of one straight-line kernel: a device `V` and a kernel `K`
//! VerA generated of it for one card shape in; the layout record and the
//! chunk entries of `abi.Evaluations` over the unknowns the shape leaves
//! free, and `admit`, out. The kernel computes every current, charge,
//! partial, latch and limited point, `chunk.width` elements at a time; a
//! chunk's last elements fill a vector with copies of the last one, so
//! every element has the bits of the width-1 kernel; elements of several
//! cards go four at a time over a table by lane (`abi.Chunk.mixed`). The cold start, the
//! noise densities and the DC pattern are VerA's own entry points at the
//! merged unknowns' potentials.
//! Cites: VerA `docs/host/kernels.md` (what a kernel file declares), LRM
//! 6.3.6 (`$mfactor`); docs/DECISIONS.md M5, M10 and VK1.
//!
//! Contents:
//! - `pub fn Kernel(comptime V: type, comptime K: type, comptime shape: type, comptime name: [:0]const u8) type`: the entries of kernel `K`.
//!     - `pub const layout: abi.Layout`
//!     - `pub fn example(card: [*]f64) callconv(.c) abi.Status`
//!     - `pub fn admit(card: [*]const f64, table: [*]f64) callconv(.c) bool`
//!     - `pub fn dcPattern(card: [*]const f64, rows: [*]u64) callconv(.c) void`
//!     - `pub const dc_pattern`, `linearize_static`, `window`: entries under their names in the ABI.
//!     - `pub fn linearize`, `linearizeStatic`, `seed`, `limit`, `accept`, `noise`: the chunk entries.

const std = @import("std");
const assert = std.debug.assert;
const vera = @import("contract");
const abi = @import("vera_abi");
const tables = @import("tables.zig");
const Card = @import("card.zig").Card;
const evaluate = @import("evaluate.zig");
const window_file = @import("window.zig");

/// VerA's DC operating point: every evaluation's `SimState` (docs/DECISIONS.md M6).
const sim: vera.SimState = .{};

/// The entries of kernel `K` of device `V`, generated on the cards of
/// `shape` (`build/shapes.zig`) and exported as `name`.
pub fn Kernel(comptime V: type, comptime K: type, comptime shape: type, comptime name: [:0]const u8) type {
    @setEvalBranchQuota(1_000_000);
    const T = tables.Tables(V);
    const n = K.unknowns.len;
    // A terminal the shape's cards hold at ground, a temperature without self-heating, is none of the kernel's.
    const terminal_count = comptime for (K.roots[0..T.terminal_count], 0..) |root, terminal| {
        if (root == abi.no_row) break terminal;
    } else T.terminal_count;
    comptime {
        if (!std.mem.eql(u8, K.vera_version, V.vera_version)) @compileError("kernel " ++ name ++ " and its model come from two versions of VerA");
        assert(K.unknowns.len <= 64);
        for (K.unknowns[0..terminal_count], 0..) |unknown, terminal| if (unknown != terminal) @compileError("kernel " ++ name ++ " merges a terminal");
        for (K.roots[terminal_count..T.terminal_count]) |root| if (root != abi.no_row) @compileError("kernel " ++ name ++ " leaves out a terminal before one it has");
        assert(T.instance_fields.len == 1); // `mfactor`, which the kernel applies
        assert(!K.limits or @hasDecl(V, "limit"));
    }
    // The kernel's unknown each unknown of the device is, `no_row` for one at ground.
    const place = comptime places: {
        var places: [T.unknown_count]u8 = undefined;
        for (&places, K.roots) |*into, root| into.* = if (root == abi.no_row) abi.no_row else std.mem.findScalar(u8, &K.unknowns, root).?;
        break :places places;
    };
    return struct {
        const Bare = vera.RefFamily(f64, &@as([T.unknown_count]u8, @splat(std.math.maxInt(u8))), .{ .collapse_applied = true });
        const staged = outputs(K);
        /// Per unknown the columns its current can depend on: those staged, and the reference's.
        const conducts: [n]u64 = masks: {
            const reference = if (K.reference < n) @as(u64, 1) << @intCast(K.reference) else 0;
            var masks: [n]u64 = @splat(reference);
            for (staged) |output| if (output.plane == .g) {
                masks[output.row] |= @as(u64, 1) << @intCast(output.column);
            };
            if (K.reference < n) masks[K.reference] = std.math.maxInt(u64);
            break :masks masks;
        };

        pub const layout: abi.Layout = record: {
            var record = tables.layout(V, name);
            record.unknown_count = n;
            record.terminal_count = terminal_count;
            record.row_count = K.currents.len;
            record.site_count = K.charges.len;
            record.reference = K.reference;
            if (record.return_row != abi.no_row) record.return_row = place[record.return_row];
            record.floating = K.floating;
            record.conductive = coupled(.g);
            record.capacitive = coupled(.c);
            record.limits_by_card = record.limits and !K.limits;
            record.bounding_states = boundingStates();
            record.flows = flows();
            record.seeds = seeds();
            record.word_count = K.constant_count;
            record.state_count = K.latches.len;
            record.linearize_count = staged.len;
            record.outputs = &staged;
            record.q_stamps = &stamps;
            record.q_stamp_count = stamps.len;
            record.generators = &generators;
            record.state_defaults = &latch_defaults;
            break :record record;
        };

        pub const window = window_file.Element(K).run;
        pub const dc_pattern = dcPattern;
        pub const linearize_static = linearizeStatic;

        /// Writes the shape's first card, prepared.
        pub fn example(card: [*]f64) callconv(.c) abi.Status {
            return Card(V).fill(card, shape.cards[0]);
        }

        /// Fills the kernel's table from the prepared card and answers
        /// whether every value and decision the kernel was generated on
        /// holds for it.
        pub fn admit(card: [*]const f64, table: [*]f64) callconv(.c) bool {
            return K.setup(modelOf(card), table[0..K.constant_count]);
        }

        /// The model's DC pattern over the kernel's unknowns: a merged
        /// unknown's row is the union of its members', without what the
        /// kernel's card makes zero.
        pub fn dcPattern(card: [*]const f64, rows: [*]u64) callconv(.c) void {
            var full: [T.unknown_count]u64 = undefined;
            Card(V).dcPattern(card, &full);
            @memset(rows[0..n], 0);
            for (full, place) |mask, row| for (place, 0..) |column, unknown| {
                if (row == abi.no_row or column == abi.no_row) continue;
                if (mask >> @intCast(unknown) & 1 != 0) rows[row] |= @as(u64, 1) << @intCast(column);
            };
            for (rows[0..n], conducts) |*row, own| row.* &= own;
        }

        /// Inputs: unknowns, multiplier, latches. Outputs: the layout's.
        pub fn linearize(chunk: *const abi.Chunk) callconv(.c) void {
            run(.transient, evaluation_inputs, staged.len, chunk);
            carry(chunk);
        }

        /// As `linearize`, the currents and conductances only; the other
        /// columns keep what they hold.
        pub fn linearizeStatic(chunk: *const abi.Chunk) callconv(.c) void {
            run(.static, evaluation_inputs, K.currents.len + K.conductances.len, chunk);
            carry(chunk);
        }

        /// Inputs: the iterate, the previous point, the multiplier.
        /// Outputs: the point to evaluate at. A model whose limiter reads what its last solve
        /// left (MOS1's threshold) has none in its kernel and limits itself, one element at a time.
        pub fn limit(chunk: *const abi.Chunk) callconv(.c) void {
            if (comptime !@hasDecl(V, "limit")) unreachable;
            if (comptime K.limits) return run(.limit, 2 * n, n, chunk);
            for (chunk.first..chunk.end) |element| {
                var points: [2][T.unknown_count]f64 = undefined;
                for (&points, 0..) |*point, which| for (point, place) |*value, unknown| {
                    value.* = chunk.inputs[which * n + unknown][element];
                };
                const result = V.limit(Bare, modelOf(chunk.card), &V.Instance{}, points[0], points[1], sim);
                for (chunk.outputs[0..n], chunk.inputs[0..n]) |column, given| column[element] = given[element];
                // Of merged unknowns it moves one: the node behind the drain, not the drain.
                for (result.x, points[0], place) |moved, value, unknown| {
                    if (moved != value) chunk.outputs[unknown][element] = moved;
                }
            }
        }

        /// Inputs: unknowns, multiplier, latches. Outputs: the latches an
        /// accepted point leaves.
        pub fn accept(chunk: *const abi.Chunk) callconv(.c) void {
            if (comptime K.latches.len == 0) return;
            run(.accept, evaluation_inputs, K.latches.len, chunk);
        }

        /// Inputs: the multiplier. Outputs: VerA's cold-start point, for the unknowns of `seeds`.
        pub fn seed(chunk: *const abi.Chunk) callconv(.c) void {
            if (comptime T.seed_writes == 0) return;
            const point = V.seed(Bare, modelOf(chunk.card), &V.Instance{}, sim);
            inline for (comptime tables.bits(T.seed_writes)) |unknown| if (place[unknown] != abi.no_row) {
                @memset(chunk.outputs[place[unknown]][chunk.first..chunk.end], point[unknown].?);
            };
        }

        /// Inputs: unknowns, multiplier, latches. Outputs: one density per
        /// generator, then one exponent, VerA's `noisePsd` with every merged
        /// unknown at its kernel unknown's potential (`evaluate.densities`).
        pub fn noise(chunk: *const abi.Chunk) callconv(.c) void {
            if (comptime T.generator_list.len == 0) return;
            for (chunk.first..chunk.end) |element| {
                var x: [T.unknown_count]f64 = undefined;
                for (&x, place) |*value, unknown| value.* = if (unknown == abi.no_row) 0 else chunk.inputs[unknown][element];
                var instance: V.Instance = .{ .mfactor = chunk.inputs[n][element] };
                inline for (K.latches, n + 1..) |latch, column| @field(instance, latch) = tables.fromWord(@FieldType(V.Instance, latch), chunk.inputs[column][element]);
                evaluate.densities(V, x, modelOf(chunk.card), instance, chunk.outputs, element);
            }
        }

        // ---- private ----

        const evaluation_inputs = n + 1 + K.latches.len;
        /// The lanes of `abi.Chunk.mixed`.
        const mixed_width = 4;
        /// The bodies a kernel file declares, by name.
        const Body = enum { transient, static, values, accept, limit };

        /// Runs `body` over the chunk, `chunk.width` elements at a time, one alone at width 1.
        fn run(comptime body: Body, comptime input_count: usize, comptime output_count: usize, chunk: *const abi.Chunk) void {
            assert(chunk.first <= chunk.end);
            assert(chunk.places == null); // a kernel's unknowns are merged already
            if (chunk.mixed) |constants| {
                assert(chunk.width == mixed_width and chunk.end - chunk.first <= mixed_width);
                const table = constants[0..K.constant_count];
                if (chunk.end - chunk.first == mixed_width) return line(mixed_width, body, table, chunk.inputs, chunk.outputs, chunk.first);
                return rest(mixed_width, body, input_count, output_count, table, chunk, chunk.first);
            }
            const table: *const [K.constant_count]f64 = chunk.card[T.word_count + 1 ..][0..K.constant_count];
            // One element alone: beside a copy of itself it waits for stores that a wider load cannot take from the store buffer.
            switch (if (chunk.end - chunk.first == 1) 1 else chunk.width) {
                inline 1, 2, 4, 8 => |width| {
                    const vectors_end = chunk.first + (chunk.end - chunk.first) / width * width;
                    var at = chunk.first;
                    while (at < vectors_end) : (at += width) line(width, body, table, chunk.inputs, chunk.outputs, at);
                    if (at < chunk.end) rest(width, body, input_count, output_count, table, chunk, at);
                },
                else => unreachable, // else: `exec.Width` has these four
            }
        }

        /// One vector: of the card whose constants `table` holds, or, where it holds them once a lane, of one a lane.
        inline fn line(comptime width: usize, comptime body: Body, table: anytype, in: [*]const [*]const f64, out: [*]const [*]f64, at: usize) void {
            const Bodies = if (@typeInfo(@TypeOf(table)).pointer.child == [K.constant_count]f64) K.Kernel(width) else K.Mixed(width);
            @field(Bodies, @tagName(body))(table, in, out, at);
        }

        /// The chunk's elements from `at` on, fewer than `width`: at the
        /// least width that holds them, beside copies of the last one.
        fn rest(comptime width: usize, comptime body: Body, comptime input_count: usize, comptime output_count: usize, table: anytype, chunk: *const abi.Chunk, at: usize) void {
            if (comptime width == 1) unreachable; // a vector of one leaves nothing over
            const count = chunk.end - at;
            assert(count < width);
            const is_mixed = comptime @typeInfo(@TypeOf(table)).pointer.child != [K.constant_count]f64;
            // Half a vector or less has gone to a narrower one, but where the table is of this width.
            const least = if (is_mixed or width == 2) 1 else width / 2 + 1;
            if (!is_mixed and width > 2 and count <= width / 2) return rest_or_line(width / 2, body, input_count, output_count, table, chunk, at);
            var held: [input_count][width]f64 = undefined;
            var made: [output_count][width]f64 = undefined;
            var in: [input_count][*]const f64 = undefined;
            var out: [output_count][*]f64 = undefined;
            for (&held, &in, chunk.inputs[0..input_count]) |*copy, *pointer, column| {
                for (copy, 0..) |*value, k| value.* = column[at + @min(k, count - 1)];
                pointer.* = copy;
            }
            for (&made, &out) |*column, *pointer| pointer.* = column;
            line(width, body, table, &in, &out, 0);
            // The count is a constant of each arm: a copy of two numbers is two moves, where a call for each output is twenty instructions.
            switch (count) {
                inline least...width - 1 => |own| for (&made, chunk.outputs[0..output_count]) |*values, column| {
                    column[at..][0..own].* = values[0..own].*;
                },
                else => unreachable, // else: fewer than a vector
            }
        }

        /// `rest` at a narrower width, which may now be exact.
        fn rest_or_line(comptime width: usize, comptime body: Body, comptime input_count: usize, comptime output_count: usize, table: *const [K.constant_count]f64, chunk: *const abi.Chunk, at: usize) void {
            if (chunk.end - at == width) return line(width, body, table, chunk.inputs, chunk.outputs, at);
            return rest(width, body, input_count, output_count, table, chunk, at);
        }

        /// The chunk's currents carried from the point evaluated at to
        /// `chunk.iterate`, a floating column's step taken against the
        /// reference's: `evaluate.zig`'s arithmetic, `chunk.width` at a time.
        fn carry(chunk: *const abi.Chunk) void {
            @setEvalBranchQuota(100_000);
            const iterate = chunk.iterate orelse return;
            switch (chunk.width) {
                inline 1, 2, 4, 8 => |width| {
                    const vectors_end = chunk.first + (chunk.end - chunk.first) / width * width;
                    inline for (K.conductances, K.currents.len..) |entry, index| {
                        const row = comptime std.mem.findScalar(u8, &K.currents, entry[0]).?;
                        var at = chunk.first;
                        while (at < vectors_end) : (at += width) carried(width, entry[1], chunk, iterate, chunk.outputs[row], chunk.outputs[index], at);
                        while (at < chunk.end) : (at += 1) carried(1, entry[1], chunk, iterate, chunk.outputs[row], chunk.outputs[index], at);
                    }
                },
                else => unreachable, // else: `exec.Width` has these four
            }
        }

        inline fn carried(comptime width: usize, comptime column: u8, chunk: *const abi.Chunk, iterate: [*]const [*]const f64, f: [*]f64, g: [*]const f64, at: usize) void {
            const L = vera.Straight(width);
            var step = L.load(iterate[column], at) - L.load(chunk.inputs[column], at);
            if (comptime K.floating >> column & 1 != 0) step -= L.load(iterate[K.reference], at) - L.load(chunk.inputs[K.reference], at);
            L.store(f, at, L.load(f, at) + L.load(g, at) * step);
        }

        fn modelOf(card: [*]const f64) *const V.Model {
            return @ptrCast(@alignCast(card));
        }

        /// The kernel's unknowns that are currents themselves: one the card merges into a node is that node.
        fn flows() u64 {
            var set: u64 = 0;
            for (K.unknowns, 0..) |unknown, at| set |= (T.flows >> unknown & 1) << at;
            return set;
        }

        /// The kernel's unknowns VerA's `seed` sets, through their members.
        fn seeds() u64 {
            var set: u64 = 0;
            for (tables.bits(T.seed_writes)) |unknown| if (place[unknown] != abi.no_row) {
                set |= @as(u64, 1) << place[unknown];
            };
            return set;
        }

        /// Where the old MOS levels keep Meyer's three gate charges (`mos1.va` and its like): all of them or none.
        fn boundingStates() [3]u8 {
            var fields: [3]u8 = @splat(abi.no_row);
            for (&fields, [_][]const u8{ "__held__qmgs", "__held__qmgd", "__held__qmgb" }) |*field, kept| {
                for (K.latches, 0..) |latch, at| if (std.mem.endsWith(u8, latch, kept)) {
                    field.* = at;
                };
                if (field.* == abi.no_row) return @splat(abi.no_row);
            }
            return fields;
        }

        /// The reference's entries the model itself has in `plane`, over the kernel's unknowns.
        fn coupled(comptime plane: abi.Plane) abi.Coupling {
            @setEvalBranchQuota(1_000_000);
            const model = tables.layout(V, name);
            var found: abi.Coupling = .{};
            for (T.outputs) |output| {
                if (output.plane != plane) continue;
                const column = place[output.column];
                if (plane == .g) enter(&found, place[output.row], column) else for (model.q_stamps[0..model.q_stamp_count]) |stamp| {
                    if (stamp.site == output.row) enter(&found, place[stamp.row], column);
                }
            }
            return found;
        }

        fn enter(found: *abi.Coupling, row: u8, column: u8) void {
            if (row == abi.no_row or column == abi.no_row) return;
            if (row == K.reference) found.columns |= @as(u64, 1) << @intCast(column);
            if (column == K.reference) found.rows |= @as(u64, 1) << @intCast(row);
        }

        /// Each charge is its own site: into its row, and out of the
        /// reference's when it floats with it and the model has a charge there.
        const stamps = list: {
            var list: []const abi.QStamp = &.{};
            for (K.charges, 0..) |row, site| {
                list = list ++ [1]abi.QStamp{.{ .site = site, .row = row, .minus = false }};
                if (K.floating >> row & 1 != 0 and coupled(.c).columns != 0) list = list ++ [1]abi.QStamp{.{ .site = site, .row = K.reference, .minus = true }};
            }
            break :list list[0..list.len].*;
        };

        const generators = list: {
            const given = tables.layout(V, name).generators[0..T.generator_list.len];
            var list: [given.len]abi.Generator = given.*;
            for (&list) |*generator| {
                const ends = [2]u8{ place[generator.row], if (generator.return_row == abi.no_row) abi.no_row else place[generator.return_row] };
                // Between ground and an unknown, or ground and itself: into the unknown, or into one and out of it again.
                generator.row = if (ends[0] != abi.no_row) ends[0] else if (ends[1] != abi.no_row) ends[1] else 0;
                generator.return_row = if (ends[0] != abi.no_row) ends[1] else if (ends[1] != abi.no_row) abi.no_row else 0;
            }
            break :list list;
        };

        const latch_defaults = list: {
            var list: [K.latches.len]f64 = undefined;
            for (&list, K.latches) |*value, latch| value.* = tables.toWord(@field(V.Instance{}, latch));
            break :list list;
        };
    };
}

// ---- private ----

/// The staging order of `K`'s transient body: currents, conductances,
/// charges (each a site of its own), capacitances.
fn outputs(comptime K: type) [K.currents.len + K.conductances.len + K.charges.len + K.capacitances.len]abi.Output {
    var list: []const abi.Output = &.{};
    for (K.currents) |row| list = list ++ [1]abi.Output{.{ .plane = .f, .row = row, .column = 0 }};
    for (K.conductances) |entry| list = list ++ [1]abi.Output{.{ .plane = .g, .row = entry[0], .column = entry[1] }};
    for (0..K.charges.len) |site| list = list ++ [1]abi.Output{.{ .plane = .q, .row = site, .column = 0 }};
    for (K.capacitances) |entry| {
        const site = std.mem.findScalar(u8, &K.charges, entry[0]).?;
        list = list ++ [1]abi.Output{.{ .plane = .c, .row = site, .column = entry[1] }};
    }
    return list[0..list.len].*;
}
