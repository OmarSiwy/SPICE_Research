//! Circuits driven by several tones: a `.hb tones=f1 f2 .. nharms=n1 n2 ..` and a `.qpss f1 f2 k1 k2` in, the core's row out; and its products turned
//! into what the two cards ask for. `.hb` gives a row a frequency, its phasor `X` of `x(t) = Re(X exp(j w t))`, and products at one frequency as one; `.qpss`
//! the amplitude of every product of both signs. `intmodmax` chooses among the products those that are printed, and nothing else: the harmonics solved for are those of
//! `nharms`, as they are typed.
//! `subharms=s` divides the lowest tone by `s`, `ss_tone=i` leaves tone `i` to a small signal; where one tone is left the card is a `.hb` of one.
//! Cites: HSPICE's `.hb` as ESpice reads it; docs/DECISIONS.md P37.
//!
//! Contents:
//! - `pub const Shape = struct`, `pub const Sidebands = struct`: which products a result gives, and how.
//! - `pub const Card = struct`: a card of several tones, or of one written as such.
//!     - `pub fn read(evaluator: *Evaluator, control: Control, cursor: *Cursor) Error!?Card`
//! - `pub fn ask(asker: *Asker, control: Control, card: Card) Error!void`
//! - `pub fn askAbout(asker: *Asker, control: Control, cursor: *Cursor) Error!void`
//! - `pub fn checkCard(deck: *const Deck, notes: *Notes, job: *const Job) Error!void`
//! - `pub fn checkRoom(deck: *const Deck, notes: *Notes, job: *const Job, free: u64) Error!void`
//! - `pub fn shaped(arena: Allocator, shape: Shape, result: Result) Allocator.Error!Result`
//! - `pub fn sidebands(arena: Allocator, shape: Sidebands, result: Result) Allocator.Error!Result`
//! - `pub fn tell(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Allocator.Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const device = @import("device");
const run = @import("run");
const boxes = @import("steady").box;
const names = @import("reader").names;
const periodic = @import("periodic.zig");
const savings = @import("saved.zig");
const session = @import("session.zig");
const Asker = session.Asker;
const Control = @import("reader").outline.Control;
const Cursor = @import("reader").cursor.Cursor;
const Deck = @import("root.zig").Deck;
const Evaluator = @import("reader").expression.Evaluator;
const Job = @import("root.zig").Job;
const Notes = @import("reader").notes.Notes;
const Error = Notes.Error;
const Result = core.Result;
const waveform = core.circuit.waveform;

/// The products of a box that a card gives: of several tones those up to `order`, where `subharmonics` steps of the lowest tone are one; or, `two_sided`, all of them.
pub const Shape = struct {
    tones: []const f64,
    harmonics: []const u16,
    order: u32 = 0,
    lowest: u8 = 0,
    subharmonics: u16 = 1,
    two_sided: bool = false,

    /// Whether the product `mix` is given: one of several tones up to the order, and every harmonic of one alone.
    fn gives(shape: Shape, mix: boxes.Mix) bool {
        var order: u32 = 0;
        var mixed: u32 = 0;
        for (mix, 0..) |k, tone| {
            order += if (tone == shape.lowest) @divCeil(@abs(k), shape.subharmonics) else @abs(k);
            mixed += @intFromBool(k != 0);
        }
        return order <= shape.order or mixed <= 1;
    }
};

/// The products of `count` tones at which a small signal is given, as columns: of each output, or of the transfers from each node and source.
pub const Sidebands = struct { count: u8, products: []const boxes.Mix, name: []const u8, is_transfer: bool };

/// A card's tones and their harmonics, `subharms` already in them.
pub const Card = struct {
    tones: []f64,
    harmonics: []u16,
    /// The largest order of a product that is printed.
    order: u32,
    lowest: u8 = 0,
    subharmonics: u16 = 1,

    /// The `tones=` card at `cursor`, or the `.qpss`; null for a `.hb` in its own form, `f [harmonics]`, and nothing is read then.
    pub fn read(evaluator: *Evaluator, control: Control, cursor: *Cursor) Error!?Card {
        if (control.kind == .qpss) return try readBare(evaluator, control, cursor);
        const Key = enum { tones, nharms, intmodmax, subharms, ss_tone };
        var ahead = cursor.*;
        const opening = ahead.item() orelse return null;
        if (std.meta.stringToEnum(Key, names.spelled(&opening.key)) == null) return null;
        const arena = evaluator.arena;
        var tones: std.ArrayList(f64) = .empty;
        var harmonics: std.ArrayList(u16) = .empty;
        var single: [3]?u32 = @splat(null);
        var key: Key = undefined;
        while (true) {
            const before = cursor.*;
            const item = cursor.item() orelse break;
            if (item.key != 0) {
                key = std.meta.stringToEnum(Key, names.spelled(&item.key)) orelse return evaluator.refuse(.unsupported, item.place, "'{s}' on this card is not read", .{names.spelled(&item.key)});
            } else cursor.* = before;
            switch (key) {
                .tones => try tones.append(arena, try frequency(evaluator, cursor)),
                .nharms => try harmonics.append(arena, try whole(u16, evaluator, cursor, "harmonics", 1, harmonics_max)),
                .intmodmax, .subharms, .ss_tone => {
                    const slot = &single[@backingInt(key) - @backingInt(Key.intmodmax)];
                    if (slot.* != null) return evaluator.refuse(.form, item.place, "'{t}' is one number, said once", .{key});
                    slot.* = try whole(u32, evaluator, cursor, "orders, parts or the tone's place", 1, std.math.maxInt(u16));
                },
            }
        }
        const order, const parts, const small = single;
        const count = tones.items.len;
        if (count == 0) return evaluator.refuse(.form, control.card, "a frequency is missing", .{});
        if (count > boxes.axes_max) return evaluator.refuse(.value, control.card, "{d} tones: {d} at the most", .{ count, boxes.axes_max });
        if (harmonics.items.len == 0) {
            const each = order orelse if (count == 1) one_default else return evaluator.refuse(.form, control.card, "how many harmonics each tone has is missing: 'nharms=7 3', a number a tone, or 'intmodmax=5' for all", .{});
            if (each > harmonics_max) return evaluator.refuse(.value, control.card, "{d} harmonics: 1 to {d}", .{ each, harmonics_max });
            try harmonics.appendNTimes(arena, @intCast(each), count);
        }
        if (harmonics.items.len != count) return evaluator.refuse(.form, control.card, "{d} tones and {d} numbers of harmonics: 'nharms' has one for each tone", .{ count, harmonics.items.len });
        var card: Card = .{ .tones = tones.items, .harmonics = harmonics.items, .order = 0 };
        if (small) |place| {
            if (place > count or count == 1) return evaluator.refuse(.value, control.card, "'ss_tone={d}' of {d} tones: it names one by its place, from 1, and leaves another", .{ place, count });
            _ = tones.orderedRemove(place - 1);
            _ = harmonics.orderedRemove(place - 1);
            card.tones, card.harmonics = .{ tones.items, harmonics.items };
        }
        card.order = order orelse std.mem.max(u16, card.harmonics);
        if (parts) |into| {
            const lowest = std.mem.findMin(f64, card.tones);
            const many = @as(u32, card.harmonics[lowest]) * into;
            if (many > harmonics_max) return evaluator.refuse(.value, control.card, "'subharms={d}' makes {d} harmonics of the lowest tone: 1 to {d}", .{ into, many, harmonics_max });
            card.tones[lowest] /= @floatFromInt(into);
            card.harmonics[lowest], card.lowest, card.subharmonics = .{ @intCast(many), @intCast(lowest), @intCast(into) };
        }
        return card;
    }

    /// `.qpss f1 f2 [k1 [k2]]`.
    fn readBare(evaluator: *Evaluator, control: Control, cursor: *Cursor) Error!Card {
        const card: Card = .{ .tones = try evaluator.arena.alloc(f64, 2), .harmonics = try evaluator.arena.alloc(u16, 2), .order = 0 };
        for (card.tones) |*tone| {
            if (cursor.peek() == 0) return evaluator.refuse(.form, control.card, "two frequencies are missing: '.qpss f1 f2 [k1 [k2]]'", .{});
            tone.* = try frequency(evaluator, cursor);
        }
        for (card.harmonics) |*count| count.* = if (cursor.peek() == 0) qpss_default else try whole(u16, evaluator, cursor, "harmonics", 1, harmonics_max);
        return card;
    }
};

/// The most harmonics of a tone, which may be the one that is solved alone first (`steady.spectral.samples_max`).
const harmonics_max = (@import("steady").spectral.samples_max - 1) / 2;

/// Under this share of the largest nobody is told of a product, 130 dB: a good amplifier's third order is looked for down to 120.
const silent = 3e-7;

/// Harmonics of a `.qpss` that names none, as in ESpice, and of a `.hb` of one tone.
const qpss_default = 5;
const one_default = 8;

/// Puts the row and the query of `card`, of two tones or more, into `asker`.
pub fn ask(asker: *Asker, control: Control, card: Card) Error!void {
    const evaluator = asker.evaluator;
    assert(card.tones.len >= 2);
    for (card.tones, 0..) |tone, at| for (card.tones[0..at]) |other| {
        if (tone == other) return evaluator.refuse(.value, control.card, "two tones of {d} Hz are one: name it once", .{tone});
    };
    var axes: [boxes.axes_max]boxes.Axis = undefined;
    for (axes[0..card.tones.len], card.tones, card.harmonics) |*axis, tone, harmonics| axis.* = .{ .hertz = tone, .harmonics = harmonics };
    try mustFit(asker, control, axes[0..card.tones.len]);
    const shape: Shape = .{ .tones = card.tones, .harmonics = card.harmonics, .order = card.order, .lowest = card.lowest, .subharmonics = card.subharmonics, .two_sided = control.kind == .qpss };
    asker.above, asker.balance = .{ .several, null };
    // A small signal's card is about the last '.hb'.
    if (control.kind == .hb) asker.several = .{ .row = @intCast(asker.qpss.items.len), .shape = shape };
    try asker.qpss.append(asker.arena, .{ .tones = card.tones, .harmonics = card.harmonics, .outputs = try outputsOf(asker) });
    try asker.query("qpss", asker.qpss.items.len - 1);
    asker.last().shape = .{ .products = shape };
}

/// Puts the rows and queries of `control`, a `.hbac`, a `.hbxf` or a `.hbnoise` without a tone of its own, into `asker`: it is about the last `.hb`, whose tones are several.
pub fn askAbout(asker: *Asker, control: Control, cursor: *Cursor) Error!void {
    const evaluator, const arena = .{ asker.evaluator, asker.arena };
    const state = asker.several.?;
    const tones, const harmonics = .{ state.shape.tones, state.shape.harmonics };
    if (control.kind == .hbnoise) {
        const output, const against = try asker.quantity(cursor);
        _ = try asker.source(cursor);
        const sweep = try asker.sweepOf(control, cursor);
        try sayOnProduct(asker, control, state.shape, sweep);
        try asker.qpnoise.append(arena, .{ .state = state.row, .tones = tones, .harmonics = harmonics, .output = output, .against = against, .sweep = sweep });
        try asker.query("qpnoise", asker.qpnoise.items.len - 1);
        asker.last().shape = .{ .named = "Harmonic Balance Noise Analysis" };
        return;
    }
    const is_transfer = control.kind == .hbxf;
    const heard: [2]core.UnknownId = if (is_transfer) try asker.quantity(cursor) else @splat(.none);
    const sweep = try asker.sweepOf(control, cursor);
    const shape: Sidebands = .{ .count = @intCast(tones.len), .products = try productsOf(arena, state.shape), .name = if (is_transfer) "Harmonic Balance Transfer Function Analysis" else "Harmonic Balance AC Analysis", .is_transfer = is_transfer };
    const before = asker.qpac.items.len;
    // Each source is asked alone, and `Answers` turns and sums them.
    for (asker.built.signals, 0..) |signal, source| {
        if (if (is_transfer) source > 0 else signal.magnitude == 0) continue;
        try asker.qpac.append(arena, .{ .state = state.row, .tones = tones, .harmonics = harmonics, .source = if (is_transfer) .none else .from(source), .magnitude = signal.magnitude, .output = heard[0], .against = heard[1], .sweep = sweep, .products = shape.products });
        try asker.query("qpac", asker.qpac.items.len - 1);
        asker.last().phase, asker.last().shape = .{ if (is_transfer) 0 else signal.phase, .{ .mixed = shape } };
    }
    if (asker.qpac.items.len == before) return evaluator.refuse(.form, control.card, "no source has a small signal ('ac 1')", .{});
}

/// Refuses `job` where a user has put it on a graphics card, which has no such analysis: one that a program chose runs its transients, and this here.
pub fn checkCard(deck: *const Deck, notes: *Notes, job: *const Job) Error!void {
    const where = job.session.overrides.evaluate orelse .cpu;
    if (where == .cpu or job.session.otherwise != null) return;
    for (job.asks) |asked| if (asked.shape == .products) return notes.refuse(&deck.outline.files, .unsupported, deck.outline.controls.items[asked.control].card, "several tones are solved on the processor alone: 'evaluate={t}' is for the transients of a deck", .{where});
}

/// Refuses `job` where a box of its tones surely has no room in the `free` bytes of memory, and warns where it may not.
pub fn checkRoom(deck: *const Deck, notes: *Notes, job: *const Job, free: u64) Error!void {
    for (job.session.queries, job.asks) |query, asked| if (asked.shape == .products) {
        const unknowns = job.built.circuit.unknown_count;
        const rows = run.sizes.rowsOf(job.session, query, unknowns);
        if (rows.working <= free / 2) continue;
        const files, const card = .{ &deck.outline.files, deck.outline.controls.items[asked.control].card };
        const said = "{d} products of {d} tones at each of {d} unknowns take some {d:.1} GB, and {d:.1} GB are free in memory. Fewer harmonics or fewer tones need less";
        const numbers = .{ rows.points, asked.shape.products.tones.len, unknowns, @as(f64, @floatFromInt(rows.working)) * 1e-9, @as(f64, @floatFromInt(free)) * 1e-9 };
        if (rows.working > free) return notes.refuse(files, .value, card, "no room: " ++ said, numbers);
        try notes.warn(files, .unsettled, card, "this may run out of memory: " ++ said, numbers);
    };
}

/// The products of `result`, a row each, as `shape` has them. In `arena`.
pub fn shaped(arena: Allocator, shape: Shape, result: Result) Allocator.Error!Result {
    const count = shape.tones.len;
    const stride = result.varnames.len;
    const leading = 2 + count; // the frequency, the harmonics, and where it is not settled
    const unknowns = stride - leading;
    const varnames = try arena.alloc([]const u8, 1 + unknowns);
    varnames[0] = "frequency";
    @memcpy(varnames[1..], result.varnames[leading..]);
    const plotname = if (shape.two_sided) "Quasi-Periodic Steady State" else "Harmonic Balance";
    if (result.npoints == 0) return .{ .plotname = plotname, .varnames = varnames, .is_complex = !shape.two_sided, .npoints = 0, .data = &.{} };
    if (shape.two_sided) {
        var rows: usize = 1;
        for (shape.harmonics) |harmonics| rows *= 2 * @as(usize, harmonics) + 1;
        const data = try arena.alloc(f64, rows * varnames.len);
        for (0..result.npoints) |point| {
            const from = result.data[2 * point * stride ..][0 .. 2 * stride];
            for ([_]f64{ 1, -1 }) |sign| {
                // The first tone turns the fastest.
                var row: usize = 0;
                var hertz: f64 = 0;
                var tone = count;
                while (tone > 0) {
                    tone -= 1;
                    const k = sign * from[2 * (1 + tone)];
                    const most = shape.harmonics[tone];
                    row = row * (2 * @as(usize, most) + 1) + @as(usize, @intFromFloat(k + @as(f64, @floatFromInt(most))));
                    hertz += k * shape.tones[tone];
                }
                const into = data[row * varnames.len ..][0..varnames.len];
                into[0] = hertz;
                for (into[1..], leading..) |*value, column| value.* = std.math.hypot(from[2 * column], from[2 * column + 1]);
            }
        }
        return .{ .plotname = plotname, .varnames = varnames, .is_complex = false, .npoints = rows, .data = data };
    }
    var data: std.ArrayList(f64) = .empty;
    for (0..result.npoints) |point| {
        const from = result.data[2 * point * stride ..][0 .. 2 * stride];
        const mix = mixOf(from, count);
        if (!shape.gives(mix)) continue;
        const width = 2 * varnames.len;
        // Products by rising frequency: one at that of the last is its row's, up to the rounding of a sum of tones.
        const last = if (data.items.len == 0) std.math.nan(f64) else data.items[data.items.len - width];
        if (!(from[0] - last <= 1e-12 * from[0])) {
            try data.appendNTimes(arena, 0, width);
            data.items[data.items.len - width] = from[0];
        }
        const into = data.items[data.items.len - width ..][2..];
        // At no frequency the conjugate is there as well, and is the same.
        const share: f64 = if (std.mem.allEqual(i16, &mix, 0)) 1 else 2;
        for (into, from[2 * leading ..], 0..) |*value, more, part| value.* += if (data.items.len == width and part % 2 == 1) 0 else share * more;
    }
    return .{ .plotname = plotname, .varnames = varnames, .is_complex = true, .npoints = data.items.len / (2 * varnames.len), .data = data.items };
}

/// The rows of `result`, a product each, as columns of one row a frequency: `v(out)_h[1,-1]`, one column for each of the tones' harmonics. In `arena`.
pub fn sidebands(arena: Allocator, shape: Sidebands, result: Result) Allocator.Error!Result {
    const width, const stride = .{ shape.products.len, result.varnames.len };
    assert(result.is_complex and result.npoints % width == 0);
    const varnames = try arena.alloc([]const u8, 1 + (stride - 1) * width);
    varnames[0] = result.varnames[0];
    const marks = try arena.alloc([]const u8, width);
    for (marks, shape.products) |*mark, mix| {
        var text: std.ArrayList(u8) = .empty;
        for (mix[0..shape.count], 0..) |k, tone| try text.print(arena, "{s}{d}", .{ if (tone > 0) "," else "", k });
        mark.* = text.items;
    }
    for (result.varnames[1..], 0..) |name, column| {
        // `v(out)` is a node that an ampere enters, `i(v1)` a source that is a volt more.
        const inside = if (std.mem.findScalar(u8, name, '(')) |open| std.mem.trimEnd(u8, name[open + 1 ..], ")") else name;
        for (marks, varnames[1 + column * width ..][0..width]) |mark, *into| into.* = try if (shape.is_transfer) arena.print("pxf_h[{s}]({s}{s})", .{ mark, inside, if (name[0] == 'i') "#branch" else "" }) else arena.print("{s}_h[{s}]", .{ name, mark });
    }
    const still = for (shape.products, 0..) |mix, at| {
        if (std.mem.allEqual(i16, &mix, 0)) break at;
    } else unreachable; // no order is under that of none
    const rows = result.npoints / width;
    const data = try arena.alloc(f64, 2 * rows * varnames.len);
    for (0..rows) |row| {
        const into = data[2 * row * varnames.len ..][0 .. 2 * varnames.len];
        const from = result.data[2 * row * width * stride ..][0 .. 2 * width * stride];
        into[0..2].* = from[2 * still * stride ..][0..2].*;
        for (0..stride - 1) |column| for (0..width) |band| {
            into[2 * (1 + column * width + band) ..][0..2].* = from[2 * (band * stride + 1 + column) ..][0..2].*;
        };
    }
    return .{ .plotname = shape.name, .varnames = varnames, .is_complex = true, .npoints = rows, .data = data };
}

/// Says of a steady state under several tones that was not found that it was not, and of one whose products the phases still move which, by how much and how many harmonics to take; and down to which level they are settled.
pub fn tell(deck: *const Deck, notes: *Notes, job: *const Job, report: *const run.Report) Allocator.Error!void {
    for (report.statuses, report.refusals, report.strayed, report.results, job.asks) |status, refusal, strayed, result, asked| {
        if (asked.shape != .products or refusal != null) continue;
        const shape, const files, const card = .{ asked.shape.products, &deck.outline.files, deck.outline.controls.items[asked.control].card };
        if (status == .failed) {
            try notes.warn(files, .unsettled, card, "no steady state was found under these tones: one of them may be too strong for its harmonics, so ask for more, or look at each tone alone by a '.hb' of its own", .{});
            continue;
        }
        if (status != .complete) continue;
        const arena = notes.arena.allocator();
        if (strayed) |found| if (found.product) |product| {
            var hertz: f64 = 0;
            for (shape.tones, product[0..shape.tones.len]) |tone, k| hertz += tone * @as(f64, @floatFromInt(k));
            const node = job.built.circuit.nodeName(.from(found.unknown.index()));
            // Twice as many of every tone: which of them is short is not seen, for the phases of all move at once.
            try notes.warn(files, .unsettled, card, "the product at {s} of v({s}) is held to {d:.1}% by {s} harmonics of the tones: take {s} where it matters", .{ try written(arena, @abs(hertz)), node, 100 * @min(1, found.share), try counted(arena, shape, 1), try counted(arena, shape, 2) });
        };
        // The loudest row that is given and not settled. Of a far harmonic of one tone alone, which its own count of harmonics makes, nothing is said, as in a `.hb` of one.
        const count, const stride = .{ shape.tones.len, 2 * result.varnames.len };
        var level: f64 = silent;
        var loudest: ?f64 = null;
        for (0..result.npoints) |point| {
            const row = result.data[point * stride ..][0..stride];
            const mix = mixOf(row, count);
            if (!shape.two_sided and !shape.gives(mix)) continue;
            if (row[2 * (1 + count)] > level and (std.mem.countScalar(i16, mix[0..count], 0) + 1 < count or std.mem.max(i16, mix[0..count]) <= 3)) level, loudest = .{ row[2 * (1 + count)], row[0] };
        }
        if (loudest) |hertz| try notes.warn(files, .unsettled, card, "products under {d:.0} dB of the largest of their output are not all settled to 1%, the one at {s} the loudest: a smaller '.option reltol' settles them, or more harmonics where that does not", .{ 20 * @log10(level), try written(arena, hertz) });
    }
}

// ---- private ----

/// Says of a noise swept over a product of the tones that the side band at zero has no number there, where a model may have noise that falls with frequency.
fn sayOnProduct(asker: *Asker, control: Control, shape: Shape, sweep: anytype) Error!void {
    const falls = for (asker.built.circuit.batches) |batch| {
        const record = device.layoutOf(device.kindOf(batch));
        for (record.generators[0..record.generator_count]) |generator| {
            if (generator.kind != .white) break;
        } else continue;
        break true;
    } else false;
    if (!falls) return;
    var axes: [boxes.axes_max]boxes.Axis = undefined;
    for (axes[0..shape.tones.len], shape.tones, shape.harmonics) |*axis, tone, harmonics| axis.* = .{ .hertz = tone, .harmonics = harmonics };
    for (0..sweep.count()) |point| {
        const hertz = sweep.frequency(@intCast(point));
        const mix = boxes.productOf(axes[0..shape.tones.len], hertz) orelse continue;
        var at: f64 = 0;
        for (shape.tones, mix[0..shape.tones.len]) |tone, k| at += tone * @as(f64, @floatFromInt(k));
        if (@abs(at - hertz) > boxes.at_zero * hertz) continue;
        return asker.evaluator.notes.warn(&asker.evaluator.outline.files, .ignored, control.card, "at {s}, a product of the tones, noise that falls as 1/f has no number: what it brings up from zero is left out there", .{try written(asker.arena, hertz)});
    }
}

/// The products that `shape` gives, of either sign, the first tone the fastest.
fn productsOf(arena: Allocator, shape: Shape) Allocator.Error![]const boxes.Mix {
    var products: std.ArrayList(boxes.Mix) = .empty;
    var mix: boxes.Mix = @splat(0);
    for (mix[0..shape.harmonics.len], shape.harmonics) |*k, most| k.* = -@as(i16, @intCast(most));
    while (true) {
        if (shape.gives(mix)) try products.append(arena, mix);
        for (mix[0..shape.harmonics.len], shape.harmonics) |*k, most| {
            k.* += 1;
            if (k.* <= most) break;
            k.* = -@as(i16, @intCast(most));
        } else return products.items;
    }
}

/// The product of a row of the core's, by its harmonic of each of `count` tones.
fn mixOf(row: []const f64, count: usize) boxes.Mix {
    var mix: boxes.Mix = @splat(0);
    for (mix[0..count], 1..) |*k, column| k.* = @intFromFloat(row[2 * column]);
    return mix;
}

/// A frequency as one reads it, without the last digits of a sum.
fn written(arena: Allocator, hertz: f64) Allocator.Error![]const u8 {
    const is_high = hertz >= 1e6;
    return arena.print("{d} {s}", .{ @round(if (is_high) hertz else 1e6 * hertz) / 1e6, if (is_high) "MHz" else "Hz" });
}

/// `times` the harmonics of each tone as the card has them, one after the other: "32 and 10".
fn counted(arena: Allocator, shape: Shape, times: u16) Allocator.Error![]const u8 {
    var text: []const u8 = "";
    for (shape.harmonics, 0..) |harmonics, tone| {
        const typed = @min(harmonics_max, times * harmonics) / if (tone == shape.lowest) shape.subharmonics else 1;
        text = try arena.print("{s}{s}{d}", .{ text, if (tone == 0) "" else if (tone + 1 == shape.harmonics.len) " and " else ", ", typed });
    }
    return text;
}

/// A frequency above zero.
fn frequency(evaluator: *Evaluator, cursor: *Cursor) Error!f64 {
    const at = cursor.nextPlace();
    const tone = try evaluator.value(cursor);
    if (!(tone > 0) or !std.math.isFinite(tone)) return evaluator.refuse(.value, at, "a tone has a frequency above zero, not {d}", .{tone});
    return tone;
}

/// A whole number of `what` from `least` to `most`.
fn whole(comptime Int: type, evaluator: *Evaluator, cursor: *Cursor, comptime what: []const u8, least: u32, most: u32) Error!Int {
    const at = cursor.nextPlace();
    const value = try evaluator.value(cursor);
    if (!(value >= @as(f64, @floatFromInt(least)) and value <= @as(f64, @floatFromInt(most))) or value != @trunc(value)) return evaluator.refuse(.value, at, "{d} " ++ what ++ ": {d} to {d}", .{ value, least, most });
    return @intFromFloat(value);
}

/// Refuses the card, by the name of the source, where one moves with no tone and no product of them.
fn mustFit(asker: *Asker, control: Control, axes: []const boxes.Axis) Error!void {
    const sources = asker.built.circuit.voltage_sources;
    for (sources.shapes, sources.parameter_starts, asker.built.names.sources) |kind, first, named| {
        const parameters = sources.parameters[first..];
        const low, const high = waveform.span(kind, parameters);
        if (low == high) continue;
        const fits = if (kind == .sine) parameters[4] == 0 and boxes.productOf(axes, parameters[2]) != null else for (axes) |axis| {
            if (waveform.repeats(kind, parameters, 1 / axis.hertz)) break true;
        } else false;
        // As many harmonics see what as many points do.
        if (fits and kind != .sine) for (axes) |axis| if (waveform.repeats(kind, parameters, 1 / axis.hertz)) {
            try periodic.sayUnseen(asker, control, axis.hertz, 2 * @as(u32, axis.harmonics) + 1, 2, named.name, kind, parameters);
            break;
        };
        if (!fits) return asker.evaluator.refuse(.value, control.card, "'{s}' moves with none of these tones: a sine stands at one of them or at a product of the harmonics that are asked for, undamped, and any other source repeats with one of them", .{named.name});
    }
}

/// The nodes that the deck's cards save by name: what is asked for. None where they name none.
fn outputsOf(asker: *Asker) Error![]const core.UnknownId {
    var unheard: Notes = .init(asker.arena);
    var again = asker.evaluator.*;
    again.notes, again.dice = .{ &unheard, null };
    const saved, _ = savings.read(&again, asker.arena) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else &.{};
    const circuit = &asker.built.circuit;
    var outputs: std.ArrayList(core.UnknownId) = .empty;
    for (0..circuit.nodeCount()) |row| for (saved) |one| {
        const name = std.mem.cutSuffix(u8, std.mem.cutPrefix(u8, one.column, "v(") orelse continue, ")") orelse continue;
        if (!std.mem.eql(u8, name, circuit.nodeName(.from(row)))) continue;
        try outputs.append(asker.arena, .from(row));
        break;
    };
    return outputs.items;
}
