//! Suite: the straight-line kernels of the build, through the model
//! library as the core calls them. Every kernel's own card in; what holds
//! a kernel to its model out: one element's bits at every width and in
//! every company, VerA's own evaluation within tolerance, the cards it
//! admits and the ones it does not, and a voltage that is no number.
//! Cites: docs/DECISIONS.md VK1 to VK6; docs/DEVICE_INTERFACE.md section 9.
//!
//! Contents: tests, and the helpers only they use.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const device = @import("device");
const assembly = @import("assembly");
const exec = @import("exec");
const kernel = @import("kernel");
const plan = @import("plan");
const probe = @import("probe");
const run = @import("run");
const sched = @import("sched");
const cards = @import("fixtures/models/circuits.zig").cards;
const isBare = @import("fixtures/models/circuits.zig").isBare;
const abi = device.abi;
const model_cards = @import("model_cards");

/// Elements of one batch of these tests: whole vectors of every width, and seven left over.
const count = 263;
/// The most columns one entry takes or writes.
const columns_max = 512;

/// The columns of one call and where they lie.
const Columns = struct {
    values: [][count]f64,
    pointers: [columns_max][*]f64,

    fn init(gpa: std.mem.Allocator, len: usize) !Columns {
        var columns: Columns = .{ .values = try gpa.alloc([count]f64, len), .pointers = undefined };
        for (columns.values, 0..) |*column, index| {
            @memset(column, std.math.nan(f64));
            columns.pointers[index] = column;
        }
        return columns;
    }

    fn deinit(columns: Columns, gpa: std.mem.Allocator) void {
        gpa.free(columns.values);
    }

    fn run(columns: *Columns, entry: *const fn (*const abi.Chunk) callconv(.c) abi.Flags, card: []const f64, in: *const Columns, width: u32, first: usize, end: usize) void {
        columns.runTo(entry, card, in, null, width, first, end);
    }

    /// `run`, the currents carried to the point in the columns of `iterate`.
    fn runTo(columns: *Columns, entry: *const fn (*const abi.Chunk) callconv(.c) abi.Flags, card: []const f64, in: *const Columns, iterate: ?*const Columns, width: u32, first: usize, end: usize) void {
        _ = entry(&.{ .inputs = @ptrCast(&in.pointers), .outputs = &columns.pointers, .card = card.ptr, .first = first, .end = end, .width = width, .iterate = if (iterate) |to| @ptrCast(&to.pointers) else null });
    }
};

// ---- private ----

/// Every kernel of the build.
fn kernels(buffer: []device.Kind) []device.Kind {
    var found: usize = 0;
    for (std.enums.values(device.Kind)) |kind| {
        if (device.handWrittenOf(kind) != null or !device.inLanes(kind)) continue;
        buffer[found] = kind;
        found += 1;
    }
    return buffer[0..found];
}

/// `count` points of kernel `record`: rails, equal terminals and voltages
/// in `-span .. span`, the multiplier two, the latches random.
fn points(record: *const abi.Layout, columns: *Columns, random: std.Random, span: f64) void {
    const n: usize = record.unknown_count;
    for (columns.values, 0..) |*column, index| for (column, 0..) |*value, element| {
        if (index < n) {
            value.* = switch ((element + index) % 5) {
                0 => 0,
                1 => if (index > 0) columns.values[index - 1][element] else span,
                else => span * (2 * random.float(f64) - 1),
            };
        } else value.* = if (index == n) 2 else 1e-15 * random.float(f64);
    };
}

/// The outputs of `linearize_static` a caller may read: the `f` and `g` ones.
fn staticCount(record: *const abi.Layout) usize {
    for (record.outputs[0..record.linearize_count], 0..) |output, index| {
        if (output.plane != .f and output.plane != .g) return index;
    }
    return record.linearize_count;
}

/// The staged outputs of one element as `f`, `g`, `q` and `c` by row and
/// column, each where the core places it (`assembly.placesOf`), and every
/// unknown at `place` when it is given.
fn gathered(record: *const abi.Layout, out: *const Columns, element: usize, place: ?*const [64]u8) [4][64][64]f64 {
    var planes: [4][64][64]f64 = @splat(@splat(@splat(0)));
    var buffer: [assembly.places_max]assembly.Place = undefined;
    for (record.outputs[0..record.linearize_count], 0..) |output, index| {
        const value = out.values[index][element];
        for (assembly.placesOf(record, output, &buffer)) |entry| {
            const row = if (place) |merged| merged[entry.row] else entry.row;
            const column = if (entry.column) |own| (if (place) |merged| merged[own] else own) else 0;
            if (@max(row, column) == abi.no_row) continue; // at ground: no unknown of the kernel
            planes[@backingInt(output.plane)][row][column] += if (entry.minus) -value else value;
        }
    }
    return planes;
}

/// `card`, which a kernel of `model` evaluates, as the model itself reads it. Caller frees it with `gpa`.
fn modelsOwn(gpa: std.mem.Allocator, model: device.Kind, card: []const f64) ![]f64 {
    const own = try gpa.dupe(f64, card);
    device.withoutKernel(model, own);
    return own;
}

/// Expects kernel `kind` to give what its model gives on `card`, at `elements` random points.
fn expectModel(gpa: std.mem.Allocator, kind: device.Kind, card: []const f64, elements: usize, random: std.Random) !void {
    const model = device.modelOfKernel(kind);
    const own = try modelsOwn(gpa, model, card);
    defer gpa.free(own);
    const record = device.layoutOf(kind);
    const whole = device.layoutOf(model);
    const n: usize = record.unknown_count;
    var in: Columns = try .init(gpa, n + record.field_count + record.state_count);
    defer in.deinit(gpa);
    const span: f64 = if (record.state_count > 0) 5 else 1.2;
    points(record, &in, random, span);
    for (in.values[n + 1 ..]) |*column| @memset(column, 0);

    var roots: [64]u8 = undefined;
    const merges = device.mergesOf(model, card, roots[0..whole.unknown_count]);
    var place: [64]u8 = undefined;
    var next: u8 = 0;
    for (merges.roots, 0..) |root, unknown| {
        if (merges.grounded >> @intCast(unknown) & 1 == 1) {
            place[unknown] = abi.no_row;
            continue;
        }
        place[unknown] = if (root == unknown) next else place[root];
        next += @intFromBool(root == unknown);
    }
    try testing.expectEqual(record.unknown_count, next);
    var in_whole: Columns = try .init(gpa, whole.unknown_count + whole.field_count + whole.state_count);
    defer in_whole.deinit(gpa);
    for (in_whole.values, 0..) |*column, index| {
        if (index < whole.unknown_count and place[index] == abi.no_row) @memset(column, 0) else if (index < whole.unknown_count) column.* = in.values[place[index]] else @memset(column, if (index == whole.unknown_count) 2 else 0);
    }
    if (record.state_count > 0) {
        // Each side keeps what its own first point leaves, and is asked at a second.
        var kept: Columns = try .init(gpa, record.state_count);
        defer kept.deinit(gpa);
        kept.run(device.entriesOf(kind).accept, card, &in, 8, 0, elements);
        var kept_whole: Columns = try .init(gpa, whole.state_count);
        defer kept_whole.deinit(gpa);
        kept_whole.run(device.entriesOf(model).accept, own, &in_whole, 1, 0, elements);
        points(record, &in, random, span);
        for (in.values[n + 1 ..], kept.values) |*into, column| into.* = column;
        for (in_whole.values[0..whole.unknown_count], place[0..whole.unknown_count]) |*into, unknown| {
            if (unknown != abi.no_row) into.* = in.values[unknown];
        }
        for (in_whole.values[whole.unknown_count + 1 ..], kept_whole.values) |*into, column| into.* = column;
    }
    var out: Columns = try .init(gpa, record.linearize_count);
    defer out.deinit(gpa);
    out.run(device.entriesOf(kind).linearize, card, &in, 8, 0, elements);
    var out_whole: Columns = try .init(gpa, whole.linearize_count);
    defer out_whole.deinit(gpa);
    out_whole.run(device.entriesOf(model).linearize, own, &in_whole, 1, 0, elements);

    // Both densities are the model's one function at one point: the same bits.
    var loud: Columns = try .init(gpa, 2 * record.generator_count);
    defer loud.deinit(gpa);
    loud.run(device.entriesOf(kind).noise, card, &in, 1, 0, elements);
    var loud_whole: Columns = try .init(gpa, 2 * whole.generator_count);
    defer loud_whole.deinit(gpa);
    loud_whole.run(device.entriesOf(model).noise, own, &in_whole, 1, 0, elements);
    for (loud_whole.values, loud.values, 0..) |*want, *have, column| {
        errdefer std.debug.print("{t}: noise column {d}\n", .{ kind, column });
        try testing.expectEqualSlices(u64, @ptrCast(want[0..elements]), @ptrCast(have[0..elements]));
    }

    const bounds: [4]f64 = .{ 1e-9, if (model == .bsim4va) 1e-9 else 1e-6, 1e-9, 1e-6 };
    const floors: [4]f64 = .{ 1e-18, 1e-15, 1e-26, 1e-26 };
    for (0..elements) |element| {
        const expected = gathered(whole, &out_whole, element, &place);
        const value = gathered(record, &out, element, null);
        for (expected, value, bounds, floors, 0..) |want, have, bound, floor, plane| {
            var scale: f64 = 0;
            for (want) |row| for (row) |entry| {
                scale = @max(scale, @abs(entry));
            };
            for (want[0..n], have[0..n], 0..) |a, b, row| for (a[0..n], b[0..n], 0..) |x, y, column| {
                if (@abs(x - y) <= bound * scale + floor) continue;
                std.debug.print("{t}: plane {d}, row {d}, column {d}, element {d}: {e} against {e}, largest {e}\n", .{ kind, plane, row, column, element, y, x, scale });
                return error.TestUnexpectedResult;
            };
        }
    }
}

test "BSIM4's kernels keep no state: its charges stand under factors the card fixes" {
    // Oracle: the model's text, read by hand (DECISIONS VK10): every ddt() of
    // bsim4va.va is multiplied by its type alone, and the one held variable
    // (VxNVt) is read only under a value of igcmod no card of a kernel has.
    // A circuit without state takes no acceptance pass (assembly.acceptStep).
    var buffer: [64]device.Kind = undefined;
    var found: u32 = 0;
    for (kernels(&buffer)) |kind| if (device.modelOfKernel(kind) == .bsim4va) {
        found += 1;
        try testing.expectEqual(@as(u32, 0), device.layoutOf(kind).state_count);
    };
    try testing.expect(found >= 2);
}

test "every kernel gives an element the width-1 bits at every width and wherever its chunk ends" {
    // Oracle: the width-1 instantiation on the whole batch, which computes
    // each element alone; the wide ones share vectors between unrelated
    // points and pad the last with copies.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x57a1e);
    var buffer: [64]device.Kind = undefined;
    for (kernels(&buffer)) |kind| {
        const record = device.layoutOf(kind);
        const entries = device.entriesOf(kind);
        const card = try device.example(gpa, kind);
        defer gpa.free(card);
        const n: usize = record.unknown_count;
        const evaluated = n + record.field_count + record.state_count;
        const Case = struct { entry: *const fn (*const abi.Chunk) callconv(.c) abi.Flags, inputs: usize, outputs: usize, carried: bool = false };
        for ([_]f64{ 1.2, 0.3, 1e-3 }) |span| for ([_]Case{
            .{ .entry = entries.linearize, .inputs = evaluated, .outputs = record.linearize_count },
            .{ .entry = entries.linearize, .inputs = evaluated, .outputs = record.linearize_count, .carried = true },
            .{ .entry = entries.linearize_static, .inputs = evaluated, .outputs = staticCount(record), .carried = true },
            .{ .entry = entries.linearize_static, .inputs = evaluated, .outputs = staticCount(record) },
            .{ .entry = entries.accept, .inputs = evaluated, .outputs = record.state_count },
            .{ .entry = entries.limit, .inputs = 2 * n + record.field_count, .outputs = if (record.limits) n else 0 },
        }) |case| {
            if (case.outputs == 0) continue;
            var in: Columns = try .init(gpa, case.inputs);
            defer in.deinit(gpa);
            points(record, &in, prng.random(), span);
            if (case.entry == entries.limit) {
                for (in.values[n .. 2 * n]) |*column| for (column) |*value| {
                    value.* = span * (2 * prng.random().float(f64) - 1);
                };
                for (in.values[2 * n ..], record.field_defaults[0..record.field_count]) |*column, value| @memset(column, value);
            }
            var to: Columns = try .init(gpa, n);
            defer to.deinit(gpa);
            for (to.values) |*column| for (column) |*value| {
                value.* = span * (2 * prng.random().float(f64) - 1);
            };
            const iterate: ?*const Columns = if (case.carried) &to else null;
            var alone: Columns = try .init(gpa, case.outputs);
            defer alone.deinit(gpa);
            alone.runTo(case.entry, card, &in, iterate, 1, 0, count);
            for ([_]u32{ 2, 4, 8 }) |width| for ([_]usize{ 0, 1, 7, count }) |cut| {
                var together: Columns = try .init(gpa, case.outputs);
                defer together.deinit(gpa);
                if (cut > 0) together.runTo(case.entry, card, &in, iterate, width, 0, cut);
                together.runTo(case.entry, card, &in, iterate, width, cut, count);
                for (alone.values, together.values, 0..) |expected, value, column| {
                    errdefer std.debug.print("{t}, span {d}, {d} inputs, carried {}, width {d}, column {d}\n", .{ kind, span, case.inputs, case.carried, width, column });
                    try testing.expectEqualSlices(u64, @ptrCast(&expected), @ptrCast(&value));
                }
            };
        };
    }
}

test "transistors of unlike cards have side by side the bits each has alone, in every entry of every kernel" {
    // Oracle: the width-1 instantiation on each element with its own card. Half of a card's constants, another half in every
    // round, are moved at random, so that a lane that read its neighbour's or the first card's shows in some output. What
    // the constants mean plays no part: a table is numbers. The levels that limit by their card's words have them alike here;
    // `tests/frontend/unlike.zig` has them apart.
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var prng: std.Random.DefaultPrng = .init(0x3a11e);
    const random = prng.random();
    var buffer: [64]device.Kind = undefined;
    for (kernels(&buffer), 0..) |kind, round| {
        _ = arena.reset(.retain_capacity);
        const record = device.layoutOf(kind);
        const entries = device.entriesOf(kind);
        const example = try device.example(gpa, kind);
        defer gpa.free(example);
        const first_word = device.layoutOf(device.modelOfKernel(kind)).word_count + 1;
        const Part = core.circuit.Part;
        var parts: [7]Part = undefined;
        for (&parts) |*part| {
            const card = try arena.allocator().dupe(f64, example);
            for (card[first_word..][0..record.word_count], 0..) |*constant, at| {
                if (at % 2 == round % 2) constant.* *= 1 + 1e-3 * (random.float(f64) - 0.5);
            }
            part.* = .{ .card = card, .batch = 0, .first = 0, .count = 1 };
        }
        var part_of: [count]u32 = undefined;
        for (&part_of) |*part| part.* = random.uintLessThan(u32, parts.len);
        var batch: core.circuit.Batch = undefined;
        batch.card = parts[0].card;
        // The first four as the reader holds sizes of one `.model`: the last card's words, and those they have otherwise.
        var held = parts;
        if (!record.limits_by_card) for (held[0..4]) |*part| {
            const which = try arena.allocator().alloc(u16, record.word_count);
            for (which, first_word..) |*at, word| at.* = @intCast(word);
            part.moved = .{ .which = which, .words = part.card[first_word..][0..which.len] };
            part.card = parts[6].card;
        };
        batch.parts = &held;
        batch.part_of = &part_of;
        batch.instance_count = count;
        const mixture: kernel.mixture.Mixture = try .init(arena.allocator(), batch, first_word, record.word_count, record.limits_by_card);
        const n: usize = record.unknown_count;
        const evaluated = n + record.field_count + record.state_count;
        const Case = struct { entry: kernel.library.Entry, outputs: usize, limits: bool = false };
        for ([_]f64{ 1.2, 1e-3 }) |span| for ([_]Case{
            .{ .entry = entries.linearize, .outputs = record.linearize_count },
            .{ .entry = entries.linearize, .outputs = record.linearize_count, .limits = record.limits },
            .{ .entry = entries.linearize_static, .outputs = staticCount(record) },
            .{ .entry = entries.accept, .outputs = record.state_count },
        }) |case| {
            if (case.outputs == 0) continue;
            // The iterate, then what an evaluation reads: the point, which a limit writes over the previous one, the fields and the state.
            var in: [2]Columns = undefined;
            for (&in) |*columns| columns.* = try .init(gpa, n + evaluated);
            defer for (in) |columns| columns.deinit(gpa);
            var given: Columns = try .init(gpa, evaluated);
            defer given.deinit(gpa);
            points(record, &given, random, span);
            for (in[0].values[0..n], in[1].values[0..n]) |*one, *other| for (one, other) |*value, *same| {
                value.* = span * (2 * random.float(f64) - 1);
                same.* = value.*;
            };
            for (given.values, in[0].values[n..], in[1].values[n..]) |column, *one, *other| {
                one.* = column;
                other.* = column;
            }
            var out: [2]Columns = undefined;
            for (&out) |*columns| columns.* = try .init(gpa, case.outputs);
            defer for (out) |columns| columns.deinit(gpa);
            for (part_of, 0..) |part, element| {
                if (case.limits) _ = entries.limit(&.{ .inputs = @ptrCast(&in[0].pointers), .outputs = in[0].pointers[n..].ptr, .card = parts[part].card.ptr, .first = element, .end = element + 1 });
                _ = case.entry(&.{ .inputs = @ptrCast(in[0].pointers[n..].ptr), .outputs = &out[0].pointers, .card = parts[part].card.ptr, .first = element, .end = element + 1, .iterate = if (case.limits) @ptrCast(&in[0].pointers) else null });
            }
            const share: kernel.library.Run = .{
                .limit = if (case.limits) .{ .call = entries.limit, .inputs = @ptrCast(&in[1].pointers), .outputs = in[1].pointers[n..].ptr } else null,
                .evaluate = .{ .call = case.entry, .inputs = @ptrCast(in[1].pointers[n..].ptr), .outputs = &out[1].pointers },
                .iterate = if (case.limits) @ptrCast(&in[1].pointers) else null,
                .card = parts[0].card.ptr,
                .mixed = .{ .mixture = &mixture, .first = 0, .lanes = 1 },
                .count = count,
                .width = .w8,
                .outputs = record.linearize_count,
            };
            // Cut where vectors end, with one, two and three elements left over.
            for ([_]usize{ 0, 8, 133, 135, 142 }, [_]usize{ 8, 133, 135, 142, count }) |first, end| kernel.library.chunk(&share, first, end);
            for ([_][2][][count]f64{ .{ in[0].values, in[1].values }, .{ out[0].values, out[1].values } }) |both| for (both[0], both[1], 0..) |expected, value, column| {
                errdefer std.debug.print("{t}, span {d}, limits {}, column {d}\n", .{ kind, span, case.limits, column });
                try testing.expectEqualSlices(u64, @ptrCast(&expected), @ptrCast(&value));
            };
        };
    }
}

test "every kernel agrees with VerA's evaluation of the same card, sums over merged unknowns included" {
    // Oracle: the model's own `linearize`, VerA's `evalQ` in its reference
    // dual family, which shares neither the kernel's arithmetic nor its
    // derivatives. The model's rows and columns are summed over the
    // unknowns the card merges, and the kernel's reference restored as
    // minus the others' sum where the core stores it: an entry it leaves out
    // (`abi.Coupling`) stands here as zero against VerA's value. Relative to the largest entry of the group,
    // currents, charges and conductances agree within 1e-9 and
    // capacitances within 1e-6 on +-1.2 V, with a floor of 1e-18 A, 1e-26 C,
    // 1e-15 S and 1e-26 F under them: near `vds = 0` a conductance is a
    // difference of rounding errors in both codes (r5 check, section 6).
    // A model with a state is asked at a second point, within 5 V, from what each side kept at a first.
    // PSP103's conductances take 1e-6: VerA itself is 2e-8 off there
    // against 60 digits (r5 evaluation, section 1). A kernel with a memory (the old MOS levels'
    // Meyer charges) first accepts other points, as its model does, and each goes on from its own.
    // The noise densities are the model's bits: MOS2, MOS3 and BSIM3SOI read a slope for theirs.
    // ngspice 47 judges MOS2 up to a gate of 2 V (within 0.2%), not at 4 V: its small signal has 231 ohm at the drain
    // where its own DC curve has 332, so ours, which has the curve's slope (M13), is 2.5 to 44% louder there.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xe9a1);
    var buffer: [64]device.Kind = undefined;
    for (kernels(&buffer)) |kind| {
        const card = try device.example(gpa, kind);
        defer gpa.free(card);
        try expectModel(gpa, kind, card, count, prng.random());
    }
}

test "BSIM-CMG's kernels agree with VerA's evaluation of 200 random cards of each polarity around ASAP7's" {
    // Oracle and bounds: as above. Every number of the card but its flags and its `type` moves by up to a tenth, the
    // length, the fins and the temperature over what the kit is used at; the points have the drain on either side of the
    // source. A value the kernel took for another card's, or for one read before the set-up changed it, shows here. A one
    // stays in every other card, so that the shapes which fold it serve as well as those behind them (`units`).
    if (!@hasField(device.Kind, "bsimcmg") or comptime isBare("bsimcmg")) return error.SkipZigTest;
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xf1f);
    const random = prng.random();
    for ([_]@import("circuits").Card{ model_cards.asap7_nmos_rvt, model_cards.asap7_pmos_rvt }) |given| {
        const moved = try gpa.dupe(device.Parameter, given.parameters);
        defer gpa.free(moved);
        var served: u32 = 0;
        var folded: u32 = 0;
        var tried: u32 = 0;
        while (served < 200) : (tried += 1) {
            try testing.expect(tried < 600);
            for (moved, given.parameters) |*parameter, own| {
                const is_flag = std.mem.endsWith(u8, own.name, "mod") or std.mem.eql(u8, own.name, "type");
                const stays = is_flag or (tried % 2 == 0 and @abs(own.value) == 1);
                parameter.value = if (stays) own.value else own.value * (0.9 + 0.2 * random.float(f64));
            }
            const card = device.prepare(gpa, .bsimcmg, moved, &.{
                .{ .name = "l", .value = 20e-9 + 80e-9 * random.float(f64) },
                .{ .name = "nfin", .value = @floatFromInt(1 + random.uintLessThan(u32, 20)) },
                .{ .name = "$temperature", .value = 233.15 + 165 * random.float(f64) },
            }) catch |err| switch (err) {
                error.OutOfRange => continue, // a tenth more than the model allows
                else => return err,
            };
            defer gpa.free(card);
            var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 1, .name_bytes = 1, .batches = 1 });
            defer builder.deinit();
            const kind = (try device.productionCard(&builder, .bsimcmg, card, 1)).kind;
            if (kind == .bsimcmg) continue;
            served += 1;
            folded += @intFromBool(!std.mem.endsWith(u8, @tagName(kind), "_flags"));
            errdefer std.debug.print("card {d}\n", .{tried});
            try expectModel(gpa, kind, card, 32, random);
        }
        try testing.expect(folded >= 20 and served - folded >= 20);
    }
}

test "a kernel limits a point where its model does" {
    // Oracle: the model's own `limit` on the same points, whose merged unknowns stand together and of which it
    // moves one: a transistor's node behind the drain, not the drain. Within 1e-12 of 10 V.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x11417);
    var buffer: [64]device.Kind = undefined;
    for (kernels(&buffer)) |kind| {
        const model = device.modelOfKernel(kind);
        const record = device.layoutOf(kind);
        const whole = device.layoutOf(model);
        if (!record.limits) continue;
        const card = try device.example(gpa, kind);
        defer gpa.free(card);
        const n: usize = record.unknown_count;
        const m: usize = whole.unknown_count;
        var roots: [64]u8 = undefined;
        const merges = device.mergesOf(model, card, roots[0..m]).roots;
        var in: Columns = try .init(gpa, 2 * n + record.field_count);
        defer in.deinit(gpa);
        for (in.values) |*column| for (column) |*value| {
            value.* = 10 * (2 * prng.random().float(f64) - 1);
        };
        var in_whole: Columns = try .init(gpa, 2 * m + whole.field_count + whole.state_count);
        defer in_whole.deinit(gpa);
        for (in_whole.values) |*column| @memset(column, 1);
        // The kernel's unknowns are the model's own roots, in order.
        var place: [64]u8 = undefined;
        var next: u8 = 0;
        for (merges, 0..) |root, unknown| {
            place[unknown] = if (root == unknown) next else place[root];
            next += @intFromBool(root == unknown);
        }
        for (0..m) |unknown| {
            in_whole.values[unknown] = in.values[place[unknown]];
            in_whole.values[m + unknown] = in.values[n + place[unknown]];
        }
        var out: Columns = try .init(gpa, n);
        defer out.deinit(gpa);
        out.run(device.entriesOf(kind).limit, card, &in, 4, 0, count);
        var out_whole: Columns = try .init(gpa, m);
        defer out_whole.deinit(gpa);
        const own = try modelsOwn(gpa, model, card);
        defer gpa.free(own);
        out_whole.run(device.entriesOf(model).limit, own, &in_whole, 1, 0, count);
        for (0..count) |element| for (0..n) |unknown| {
            var want = in.values[unknown][element];
            for (0..m) |member| {
                if (place[member] == unknown and out_whole.values[member][element] != in_whole.values[member][element]) want = out_whole.values[member][element];
            }
            errdefer std.debug.print("{t}, unknown {d}, element {d}\n", .{ kind, unknown, element });
            try testing.expectApproxEqAbs(want, out.values[unknown][element], 1e-11);
        };
    }
}

test "no kernel gives anything but numbers at 5,000 points, half of them full of ties" {
    // Oracle: the devices' own: a current, a charge and their partials exist
    // at every finite voltage. An arm no point takes there is computed all
    // the same, and its NaN must not come out (DECISIONS VK7, VK11). Ties
    // (terminals at 0, 0.35, 0.7 and 1.2 V) are where such arms begin.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0x5000);
    const random = prng.random();
    var buffer: [64]device.Kind = undefined;
    var bad_total: u32 = 0;
    for (kernels(&buffer)) |kind| {
        const record = device.layoutOf(kind);
        const card = try device.example(gpa, kind);
        defer gpa.free(card);
        const n: usize = record.unknown_count;
        var in: Columns = try .init(gpa, n + record.field_count + record.state_count);
        defer in.deinit(gpa);
        var out: Columns = try .init(gpa, record.linearize_count);
        defer out.deinit(gpa);
        for (in.values[n..]) |*column| @memset(column, 0);
        @memset(&in.values[n], 1);
        for ([_]u32{ 1, 4 }) |width| {
            var bad: u32 = 0;
            var done: u32 = 0;
            while (done < 5000) : (done += count) {
                for (in.values[0..n]) |*column| for (column, 0..) |*value, element| {
                    value.* = if (done + element < 2500) ([_]f64{ 0, 0.35, 0.7, 1.2 })[random.uintLessThan(usize, 4)] else 1.2 * (2 * random.float(f64) - 1);
                };
                out.run(device.entriesOf(kind).linearize, card, &in, width, 0, count);
                for (0..count) |element| {
                    var finite = true;
                    for (out.values) |*column| finite = finite and std.math.isFinite(column[element]);
                    bad += @intFromBool(!finite);
                }
            }
            if (bad > 0) std.debug.print("{t}, width {d}: {d} of {d} points give something that is no number\n", .{ kind, width, bad, done });
            bad_total += bad;
        }
    }
    try testing.expectEqual(@as(u32, 0), bad_total);
}

test "a card is evaluated by the first kernel whose shape it has, else by its model" {
    // Oracle: `build/shapes.zig`'s order and the shapes' own cards. The
    // bench n card is its shape's with the decks' junctions and the bare
    // shape's without; `k3b`, zero on both bench cards and read by no
    // decision, breaks a pattern of zeros and leaves the flags; `rdsmod = 1` with a
    // square of diffusion at each end keeps two internal nodes, a shape of its own; `mobmod = 1`
    // is a flag no built shape has, so the model itself serves it. A PSP103 card with an overlap
    // `lov` has a shape a polarity; the default card, which has none, no shape; nor has one whose
    // saturation exponent is a whole number (`ax` = 6 at 0.2 um here), a power by products.
    const gpa = testing.allocator;
    const Case = struct { more: []const device.Parameter, kind: device.Kind };
    const junctions = [_]device.Parameter{ .{ .name = "ad", .value = 1e-13 }, .{ .name = "as", .value = 1e-13 }, .{ .name = "pd", .value = 1.3e-6 }, .{ .name = "ps", .value = 1.3e-6 } };
    const resistive = [_]device.Parameter{ .{ .name = "rdsmod", .value = 1 }, .{ .name = "rsh", .value = 5 }, .{ .name = "nrd", .value = 1 }, .{ .name = "nrs", .value = 1 } };
    for ([_]Case{
        .{ .more = &.{}, .kind = .bsim4va_bare },
        .{ .more = &junctions, .kind = .bsim4va_bench },
        .{ .more = &.{.{ .name = "k3b", .value = 0.1 }}, .kind = .bsim4va_bare_flags },
        .{ .more = &(junctions ++ .{device.Parameter{ .name = "k3b", .value = 0.1 }}), .kind = .bsim4va_bench_flags },
        .{ .more = &(junctions ++ resistive), .kind = .bsim4va_ends_flags },
        .{ .more = &.{.{ .name = "mobmod", .value = 1 }}, .kind = .bsim4va },
    }) |case| {
        var geometry: [10]device.Parameter = undefined;
        geometry[0..2].* = .{ .{ .name = "w", .value = 0.4e-6 }, .{ .name = "l", .value = 0.1e-6 } };
        @memcpy(geometry[2..][0..case.more.len], case.more);
        const card = try device.prepare(gpa, .bsim4va, cards.bsim4_nch.parameters, geometry[0 .. 2 + case.more.len]);
        defer gpa.free(card);
        var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 1, .name_bytes = 1, .batches = 2 });
        defer builder.deinit();
        try testing.expectEqual(case.kind, (try device.productionCard(&builder, .bsim4va, card, 1)).kind);
        device.withoutKernel(.bsim4va, card);
        try testing.expectEqual(device.Kind.bsim4va, (try device.productionCard(&builder, .bsim4va, card, 1)).kind);
    }
    if (comptime isBare("psp103")) return;
    for ([_][3]f64{ .{ 1, 2e-8, 1.3e-7 }, .{ -1, 2e-8, 1.3e-7 }, .{ 1, 0, 1.3e-7 }, .{ 1, 2e-8, 2e-7 } }, [_]device.Kind{ .psp103_n, .psp103_p, .psp103, .psp103 }) |given, kind| {
        const card = try device.prepare(gpa, .psp103, &.{ .{ .name = "type", .value = given[0] }, .{ .name = "lov", .value = given[1] } }, &.{ .{ .name = "w", .value = 5e-7 }, .{ .name = "l", .value = given[2] } });
        defer gpa.free(card);
        var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 1, .name_bytes = 1, .batches = 2 });
        defer builder.deinit();
        try testing.expectEqual(kind, (try device.productionCard(&builder, .psp103, card, 1)).kind);
    }
}

test "a build with the diode, the bipolar, an old level or BSIMSOI has its shapes, and each serves its own card" {
    // Oracle: this list, which a shape leaves only by being taken out here (docs/OPTIMIZATIONS.md): without one every answer stays right
    // and the runs of its decks take up to four times as long.
    const gpa = testing.allocator;
    inline for ([_]struct { []const u8, []const []const u8 }{
        .{ "diode", &.{ "diode_plain", "diode_stored", "diode_bare", "diode_zener", "diode_power" } },
        .{ "mos1", &.{ "mos1_oxide" } },
        .{ "mos2", &.{ "mos2_ends", "mos2_sharp", "mos2_square", "mos2_series" } },
        .{ "mos3", &.{ "mos3_ends", "mos3_bare", "mos3_plain" } },
        .{ "b3soidd", &.{ "b3soidd_n", "b3soidd_p" } },
        .{ "gummel_poon", &.{ "gummel_poon_npn_plain", "gummel_poon_npn", "gummel_poon_npn_graded", "gummel_poon_pnp_graded", "gummel_poon_npn_flat", "gummel_poon_npn_base", "gummel_poon_npn_bare", "gummel_poon_pnp_bare" } },
    }) |model| {
        if (@hasField(device.Kind, model[0]) and !comptime isBare(model[0])) inline for (model[1]) |shape| {
            errdefer std.debug.print("{s}\n", .{shape});
            const kind = std.meta.stringToEnum(device.Kind, shape) orelse return error.ShapeIsGone;
            const card = try device.example(gpa, kind);
            defer gpa.free(card);
            var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 1, .name_bytes = 1, .batches = 1 });
            defer builder.deinit();
            try testing.expectEqual(kind, (try device.productionCard(&builder, @field(device.Kind, model[0]), card, 1)).kind);
        };
    }
}

test "a ring of FinFETs swings the same by BSIM-CMG's kernels and by VerA's evaluation, step for step" {
    // Oracle: VerA's own evaluation of the same circuit: the steps, the iterations, and every voltage at every point within
    // a microvolt. Five inverters in a ring, pushed once, so each channel conducts both ways at every edge.
    if (!@hasField(device.Kind, "bsimcmg") or comptime isBare("bsimcmg")) return error.SkipZigTest;
    const gpa = testing.allocator;
    const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };
    const stages = 5;
    const ground = core.circuit.ground;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var reports: [2]run.Report = undefined;
    for (&reports, [2]bool{ false, true }) |*report, bare| {
        var circuit = built: {
            var b: core.circuit.Builder = try .init(gpa, .{ .nodes = stages + 2, .name_bytes = 16, .voltage_sources = 2, .waveform_values = 7, .capacitors = stages + 1, .batches = 2 });
            errdefer b.deinit();
            const vdd = b.node("vdd");
            const push = b.node("push");
            var ring: [stages]core.circuit.NodeId = undefined;
            for (&ring, "abcde") |*node, name| node.* = b.node(&.{name});
            b.voltageSource(vdd, ground, 0.7);
            b.voltageWaveform(push, ground, .{ .pulse = .{ .low = 0, .high = 0.7, .delay = 2e-12, .rise = 1e-12, .fall = 1e-12, .width = 1 } });
            b.capacitor(push, ring[0], 2e-16);
            for (ring) |node| b.capacitor(node, ground, 2e-16);
            for ([2]@import("circuits").Card{ model_cards.asap7_nmos_rvt, model_cards.asap7_pmos_rvt }, [2]core.circuit.NodeId{ ground, vdd }) |given, rail| {
                const card = try device.prepare(gpa, .bsimcmg, given.parameters, &.{ .{ .name = "l", .value = 20e-9 }, .{ .name = "nfin", .value = 3 } });
                defer gpa.free(card);
                if (bare) device.withoutKernel(.bsimcmg, card);
                const batch = try device.productionCard(&b, .bsimcmg, card, stages);
                try testing.expectEqual(bare, batch.kind == .bsimcmg);
                for (ring, 0..) |node, k| try batch.instance(&b, &.{ ring[(k + 1) % stages], node, rail, rail, ground }, &.{});
            }
            break :built try b.finish();
        };
        defer circuit.deinit();
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var ledger: probe.Ledger = try .init(gpa, 1, 4);
        defer ledger.deinit(gpa);
        report.* = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{ .circuit = &circuit, .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }}, .parameters = .{ .op = &.{.{}}, .tran = &.{.{ .end = 1e-10, .print_step = 1e-12 }} }, .machine = &machine });
        try testing.expectEqual(sched.Status.complete, report.statuses[0]);
    }
    try testing.expectEqualDeep(reports[1].steps[0], reports[0].steps[0]);
    const by_kernel, const by_model = .{ reports[0].results[0], reports[1].results[0] };
    try testing.expectEqual(by_model.npoints, by_kernel.npoints);
    var swing: [2]f64 = .{ 1, -1 };
    for (by_model.data, by_kernel.data, 0..) |wanted, found, at| {
        const column = at % by_model.varnames.len;
        if (column == 0) try testing.expectApproxEqRel(wanted, found, 1e-6) else if (by_model.varnames[column][0] == 'v') try testing.expectApproxEqAbs(wanted, found, 1e-6);
        // It swings: the last node, in the second half of the run.
        if (at > by_model.data.len / 2 and std.mem.eql(u8, by_model.varnames[column], "v(e)")) swing = .{ @min(swing[0], found), @max(swing[1], found) };
    }
    try testing.expect(swing[0] < 0.1 and swing[1] > 0.6);
}

test "a kernel's transistor is asked what is inside it through its model" {
    // Oracle: the model itself on the same card, its unknowns laid out as the circuit has them: the same bits. The second
    // of two instances, on a card whose ends are nodes of their own.
    const gpa = testing.allocator;
    const geometry = [_]device.Parameter{
        .{ .name = "w", .value = 0.4e-6 },  .{ .name = "l", .value = 0.1e-6 },  .{ .name = "ad", .value = 1e-13 }, .{ .name = "as", .value = 1e-13 },
        .{ .name = "pd", .value = 1.3e-6 }, .{ .name = "ps", .value = 1.3e-6 }, .{ .name = "rdsmod", .value = 1 }, .{ .name = "rsh", .value = 5 },
        .{ .name = "nrd", .value = 1 },     .{ .name = "nrs", .value = 1 },
    };
    const card = try device.prepare(gpa, .bsim4va, cards.bsim4_nch.parameters, &geometry);
    defer gpa.free(card);
    var given: [2][2 * 16]f64 = undefined;
    var names: usize = 0;
    for (&given, [_]device.Kind{ .bsim4va_ends_flags, .bsim4va }) |*values, kind| {
        if (kind == .bsim4va) device.withoutKernel(.bsim4va, card);
        var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 4, .name_bytes = 4, .batches = 1 });
        errdefer builder.deinit();
        const nodes = [4]core.circuit.NodeId{ builder.node("d"), builder.node("g"), builder.node("s"), builder.node("b") };
        const batch = try device.productionCard(&builder, .bsim4va, card, 2);
        try testing.expectEqual(kind, batch.kind);
        try batch.instance(&builder, &.{ nodes[1], nodes[0], nodes[2], nodes[3] }, &.{});
        try batch.instance(&builder, &nodes, &.{.{ .name = "mfactor", .value = 3 }});
        var circuit = try builder.finish();
        defer circuit.deinit();
        // A time, four nodes, then the drains' and the sources' inner ones; two points.
        const x = [_]f64{ 0, 1, 0.9, 0.05, -0.1, 0.5, 0.95, 0.6, 0.07, 1, 0.1, 0.8, 0.6, -0.1, 0.5, 0.12, 0.6, 0.58 };
        try testing.expectEqual(@as(u32, x.len / 2 - 1), circuit.unknown_count);
        names = device.insideOf(circuit.batches[0]).len;
        try device.inside(gpa, circuit.batches[0], 1, .{ .data = &x, .stride = x.len / 2, .first = 1 }, values[0 .. 2 * names]);
    }
    try testing.expect(names >= 9);
    for (given[0][0 .. 2 * names], 0..) |value, at| {
        errdefer std.debug.print("{d} of {d}: {d}\n", .{ at, names, value });
        try testing.expect(std.math.isFinite(value) and value != 0);
        // The second point has its drain below its source: another value.
        if (at % 2 == 1) try testing.expect(value != given[0][at - 1] or at / 2 >= names - 3);
    }
    try testing.expectEqualSlices(u8, std.mem.sliceAsBytes(given[1][0 .. 2 * names]), std.mem.sliceAsBytes(given[0][0 .. 2 * names]));
}

test "a kernel at a voltage that is no number gives currents that are none, and its neighbours their own" {
    // Oracle: IEEE 754: an evaluation of a NaN or an infinity has no value,
    // as VerA's own returns for a NaN; `exp`'s clamp alone would turn it
    // into a finite current the core could accept.
    const gpa = testing.allocator;
    var prng: std.Random.DefaultPrng = .init(0xbad);
    var buffer: [64]device.Kind = undefined;
    for (kernels(&buffer)) |kind| {
        const record = device.layoutOf(kind);
        const card = try device.example(gpa, kind);
        defer gpa.free(card);
        const n: usize = record.unknown_count;
        var in: Columns = try .init(gpa, n + record.field_count + record.state_count);
        defer in.deinit(gpa);
        points(record, &in, prng.random(), 1.2);
        var clean: Columns = try .init(gpa, record.linearize_count);
        defer clean.deinit(gpa);
        clean.run(device.entriesOf(kind).linearize, card, &in, 8, 0, count);
        const bad = [_]f64{ std.math.nan(f64), std.math.inf(f64), -std.math.inf(f64) };
        for (bad, 0..) |value, k| in.values[k % n][8 * k + 3] = value;
        var out: Columns = try .init(gpa, record.linearize_count);
        defer out.deinit(gpa);
        out.run(device.entriesOf(kind).linearize, card, &in, 8, 0, count);
        for (out.values[0..record.row_count], clean.values[0..record.row_count]) |column, expected| for (column, expected, 0..) |value, known, element| {
            if (element % 8 == 3 and element / 8 < bad.len) try testing.expect(std.math.isNan(value)) else try testing.expectEqual(known, value);
        };
    }
}

test "a MOS transistor has a gate, a bipolar and a diode have none, kernel or not" {
    // Oracle: the devices. A gate draws no DC current, which is why the wave order pays for a MOS
    // circuit (DECISIONS RM6); a base and an anode draw one.
    const gpa = testing.allocator;
    var buffer: [64]device.Kind = undefined;
    for (kernels(&buffer)) |kind| {
        const card = try device.example(gpa, kind);
        defer gpa.free(card);
        var builder: core.circuit.Builder = try .init(gpa, .{ .nodes = 1, .name_bytes = 1, .batches = 1 });
        var circuit = built: {
            errdefer builder.deinit();
            const batch = try device.productionCard(&builder, device.modelOfKernel(kind), card, 1);
            var nodes: [8]core.circuit.NodeId = @splat(builder.node(""));
            for (&nodes, 0..) |*node, terminal| if (batch.grounded >> @intCast(terminal) & 1 == 1) {
                node.* = core.circuit.ground;
            };
            try batch.instance(&builder, nodes[0..device.layoutOf(device.modelOfKernel(kind)).terminal_count], &.{});
            break :built try builder.finish();
        };
        defer circuit.deinit();
        const name = std.mem.span(device.layoutOf(kind).name);
        const steered = for ([_][]const u8{ "bsim4va", "psp103", "bsimcmg", "mos1", "mos2", "mos3", "b3soidd" }) |mos| {
            if (std.mem.startsWith(u8, name, mos)) break true;
        } else false;
        errdefer std.debug.print("{t}\n", .{kind});
        try testing.expectEqual(steered, device.gated(circuit.batches[0]));
    }
}

test "a transient takes the same steps with a kernel and without: the charges that bound them are the model's" {
    // Oracle: the same circuit with VerA's own evaluation, whose charges ngspice's rule was read off
    // (DECISIONS SC1). A kernel has a charge a node where its model has one a site, so a
    // rule that counts sites has to be told (`assembly.ruleOf`). A pulse on the second terminal,
    // and through a resistor on the first.
    const gpa = testing.allocator;
    const machine: plan.machine.Machine = .{ .host = .{ .name = "test host" } };
    var buffer: [64]device.Kind = undefined;
    for (kernels(&buffer)) |kind| {
        errdefer std.debug.print("{t}\n", .{kind});
        var accepted: [2]u64 = undefined;
        for (&accepted, [2]bool{ false, true }) |*steps, bare| {
            const card = try device.example(gpa, kind);
            defer gpa.free(card);
            if (bare) device.withoutKernel(device.modelOfKernel(kind), card);
            var circuit = built: {
                var b: core.circuit.Builder = try .init(gpa, .{ .nodes = 2, .name_bytes = 8, .voltage_sources = 1, .waveform_values = 7, .resistors = 1, .capacitors = 1, .batches = 1 });
                errdefer b.deinit();
                const in = b.node("in");
                const out = b.node("out");
                b.voltageWaveform(in, core.circuit.ground, .{ .pulse = .{ .low = 0, .high = 1.2, .delay = 1e-10, .rise = 1e-10, .fall = 1e-10, .width = 1e-9 } });
                b.resistor(in, out, 1e3);
                b.capacitor(out, core.circuit.ground, 1e-14);
                const batch = try device.productionCard(&b, device.modelOfKernel(kind), card, 1);
                const nodes = [_]core.circuit.NodeId{ out, in, core.circuit.ground, core.circuit.ground, core.circuit.ground };
                const terminals = device.layoutOf(device.modelOfKernel(kind)).terminal_count;
                try batch.instance(&b, if (terminals == 2) &.{ out, core.circuit.ground } else nodes[0..terminals], &.{});
                break :built try b.finish();
            };
            defer circuit.deinit();
            var arena: std.heap.ArenaAllocator = .init(gpa);
            defer arena.deinit();
            var pool: exec.Pool = try .init(gpa, testing.io, 1);
            defer pool.deinit(gpa);
            var ledger: probe.Ledger = try .init(gpa, 1, 4);
            defer ledger.deinit(gpa);
            const report = try run.run(gpa, arena.allocator(), testing.io, &pool, &ledger, .{ .circuit = &circuit, .queries = &.{.{ .analysis = run.tagOf("tran"), .params = 0 }}, .parameters = .{ .op = &.{.{}}, .tran = &.{.{ .end = 3e-9, .print_step = 1e-10 }} }, .machine = &machine });
            try testing.expectEqual(sched.Status.complete, report.statuses[0]);
            steps.* = report.steps[0].accepted * 10_000 + report.steps[0].rejected;
        }
        try testing.expectEqual(accepted[1], accepted[0]);
    }
}
