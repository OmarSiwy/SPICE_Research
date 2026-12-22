//! The testbed's transistor: VerA's BSIM4 behind one C function.
//!
//! In: a prepared card and `count` points of the four terminals (drain, gate,
//! source, bulk). Out, per point: 4 terminal currents, 16 conductances, 4
//! terminal charges, 16 capacitances (rows are terminals, row major).
//! `kind` picks the arithmetic, never the answer: 0 is VerA's own evaluation,
//! 1 and 2 are the straight-line kernels (folded on the bench cards, and on
//! their flags only), which a card must be admitted to (`card_kernel`).
//! Built by `build.sh`, which also names the commits the inputs came from.
const std = @import("std");
const vera = @import("contract");
const V = @import("generated");
const Folded = @import("kernel_folded");
const Flags = @import("kernel_flags");
const Two = @import("kernel_two");
const T = @import("vera/tables.zig").Tables(V);
const C = @import("vera/card.zig").Card(V);

const n = T.unknown_count;
const sim: vera.SimState = .{};
const instance: V.Instance = .{};
const outputs = 40;
/// A card: VerA's words, then the constants of the kernel it was admitted to.
const table_words = @max(Folded.constant_count, Flags.constant_count);

/// The terminal every device unknown is merged into (the cards of the cases collapse fully).
const root: [n]u8 = Folded.roots;

export fn card_words() usize { return T.word_count + table_words; }
export fn card_init(card: [*]f64) void { C.initialize(card); }
export fn card_set(card: [*]f64, name: [*:0]const u8, value: f64) c_int { return @intFromEnum(C.set(card, name, std.mem.len(name), value)); }
export fn card_finish(card: [*]f64) c_int { return @intFromEnum(C.finish(card)); }

/// The fastest kind that serves this card exactly.
export fn card_kernel(card: [*]f64) c_int {
    const table = card + T.word_count;
    if (Folded.setup(modelOf(card), table[0..Folded.constant_count])) return 1;
    if (Flags.setup(modelOf(card), table[0..Flags.constant_count])) return 2;
    return 0;
}

export fn evaluate(card: [*]const f64, kind: c_int, count: usize, x: [*]const [4]f64, out: [*][outputs]f64) void {
    switch (kind) {
        1 => straight(Folded, card, count, x, out),
        2 => straight(Flags, card, count, x, out),
        else => for (0..count) |k| reference(card, x[k], &out[k]),
    }
}

/// `evaluate` with every point's outputs written where the caller keeps them.
export fn evaluate_to(card: [*]const f64, kind: c_int, count: usize, x: [*]const [4]f64, out: [*]const *[outputs]f64) void {
    switch (kind) {
        1 => straightTo(Folded, card, count, x, out),
        2 => straightTo(Flags, card, count, x, out),
        else => for (0..count) |k| reference(card, x[k], out[k]),
    }
}

/// At most eight points of two cards of kind 1 in one vector: bit `k` of `who` gives point `k` card `b`. The arithmetic of
/// `evaluate`, with a blend a constant (the campaign's machine batch).
export fn evaluate_two(a: [*]const f64, b: [*]const f64, who: u8, count: usize, x: [*]const [4]f64, out: [*]const *[outputs]f64) void {
    const W = 8;
    const inputs = 5 + Two.latches.len;
    const made = Two.currents.len + Two.conductances.len + Two.charges.len + Two.capacitances.len;
    var held: [inputs][W]f64 align(64) = @splat(@splat(0));
    held[4] = @splat(1);
    var result: [made][W]f64 align(64) = undefined;
    var in: [inputs][*]const f64 = undefined;
    var to: [made][*]f64 = undefined;
    for (&in, &held) |*pointer, *column| pointer.* = column;
    for (&to, &result) |*pointer, *column| pointer.* = column;
    for (0..W) |k| for (0..4) |t| {
        held[t][k] = x[@min(k, count - 1)][t];
    };
    const bits: @Vector(W, bool) = @bitCast(who);
    Two.Kernel(W).transient(.{ .a = (a + T.word_count)[0..Two.constant_count], .b = (b + T.word_count)[0..Two.constant_count], .who = bits }, &in, &to, 0);
    for (0..count) |k| unfold(Two, made, &result, k, out[k]);
}

/// b4ld.c's `von`: the threshold at a point, in the n-type frame. ngspice keeps it from the last evaluation.
export fn threshold(card: [*]const f64, x: *const [4]f64) f64 {
    var full: [n]f64 = undefined;
    for (&full, root) |*value, r| value.* = x[r];
    return V.opVars(Values, full, modelOf(card), &instance, sim)[0];
}

/// b4ld.c's MODEINITJCT gate voltage: the card's zero-bias threshold plus 0.1, in the n-type frame.
export fn cold_gate(card: [*]const f64) f64 {
    const point = V.seed(Values, modelOf(card), &instance, sim);
    const type_sign: f64 = if (modelOf(card).su.i[2] < 0) -1 else 1;
    return type_sign * (point[@intFromEnum(V.U.gi)].? - point[@intFromEnum(V.U.si)].?);
}

fn modelOf(card: [*]const f64) *const V.Model { return @ptrCast(@alignCast(card)); }

const no_lane: [n]u8 = @splat(255);
const Values = vera.RefFamily(f64, &no_lane, .{ .collapse_applied = true });
/// A derivative lane for every unknown; a terminal's partial is the sum over the unknowns merged into it.
const lanes: [n]u8 = @splat(0);
const Partials = vera.RefFamily(f64, &lanes, .{ .collapse_applied = true });
inline fn partial(value: anytype, comptime terminal: usize) f64 {
    var sum: f64 = 0;
    inline for (0..n) |u| if (comptime root[u] == terminal) {
        sum += value.ddxAt(u);
    };
    return sum;
}

fn reference(card: [*]const f64, x: [4]f64, out: *[outputs]f64) void {
    @setEvalBranchQuota(1_000_000);
    var full: [n]Partials.V = undefined;
    for (&full, root) |*value, r| value.* = x[r];
    const both = V.evalQ(Partials, &full, modelOf(card), &instance, sim);
    out.* = @splat(0);
    inline for (0..n) |u| {
        const r = comptime root[u];
        out[r] += both.res[u].val();
        inline for (0..4) |c| out[4 + 4 * r + c] += partial(both.res[u], c);
    }
    // The five path charges, each into the rows of its two ends (dq = +1, -1).
    inline for (.{ .{ 1, 2 }, .{ 0, 2 }, .{ 3, 2 }, .{ 3, 2 }, .{ 3, 0 } }, 0..) |ends, k| {
        out[20 + ends[0]] += both.q[k].val();
        out[20 + ends[1]] -= both.q[k].val();
        inline for (0..4) |c| {
            out[24 + 4 * ends[0] + c] += partial(both.q[k], c);
            out[24 + 4 * ends[1] + c] -= partial(both.q[k], c);
        }
    }
}

/// Eight points at a time; the last vector is filled with copies of the last point.
fn straight(comptime K: type, card: [*]const f64, count: usize, x: [*]const [4]f64, out: [*][outputs]f64) void {
    const W = 8;
    const inputs = 5 + K.latches.len;
    const made = K.currents.len + K.conductances.len + K.charges.len + K.capacitances.len;
    var held: [inputs][W]f64 align(64) = @splat(@splat(0));
    held[4] = @splat(1); // the multiplier
    var result: [made][W]f64 align(64) = undefined;
    var in: [inputs][*]const f64 = undefined;
    var to: [made][*]f64 = undefined;
    for (&in, &held) |*pointer, *column| pointer.* = column;
    for (&to, &result) |*pointer, *column| pointer.* = column;
    const table: *const [K.constant_count]f64 = (card + T.word_count)[0..K.constant_count];
    var at: usize = 0;
    while (at < count) : (at += W) {
        const here = @min(W, count - at);
        for (0..W) |k| for (0..4) |t| {
            held[t][k] = x[at + @min(k, here - 1)][t];
        };
        K.Kernel(W).transient(table, &in, &to, 0);
        for (0..here) |k| unfold(K, made, &result, k, &out[at + k]);
    }
}

/// The same with an address a point.
fn straightTo(comptime K: type, card: [*]const f64, count: usize, x: [*]const [4]f64, out: [*]const *[outputs]f64) void {
    const W = 8;
    const inputs = 5 + K.latches.len;
    const made = K.currents.len + K.conductances.len + K.charges.len + K.capacitances.len;
    var held: [inputs][W]f64 align(64) = @splat(@splat(0));
    held[4] = @splat(1); // the multiplier
    var result: [made][W]f64 align(64) = undefined;
    var in: [inputs][*]const f64 = undefined;
    var to: [made][*]f64 = undefined;
    for (&in, &held) |*pointer, *column| pointer.* = column;
    for (&to, &result) |*pointer, *column| pointer.* = column;
    const table: *const [K.constant_count]f64 = (card + T.word_count)[0..K.constant_count];
    var at: usize = 0;
    while (at < count) : (at += W) {
        const here = @min(W, count - at);
        for (0..W) |k| for (0..4) |t| {
            held[t][k] = x[at + @min(k, here - 1)][t];
        };
        K.Kernel(W).transient(table, &in, &to, 0);
        for (0..here) |k| unfold(K, made, &result, k, out[at + k]);
    }
}

/// A kernel leaves out the source's row and column: minus the sum of the others.
inline fn unfold(comptime K: type, comptime made: usize, result: *const [made][8]f64, k: usize, out: *[outputs]f64) void {
    const s = K.reference;
    out.* = @splat(0);
    const g = K.currents.len;
    const q = g + K.conductances.len;
    const c = q + K.charges.len;
    inline for (K.currents, 0..) |row, j| rowPair(out, 0, row, s, result[j][k]);
    inline for (K.conductances, g..) |entry, j| blockEntry(out, 4, entry, s, result[j][k]);
    inline for (K.charges, q..) |row, j| rowPair(out, 20, row, s, result[j][k]);
    inline for (K.capacitances, c..) |entry, j| blockEntry(out, 24, entry, s, result[j][k]);
}
inline fn rowPair(out: *[outputs]f64, base: usize, row: usize, s: usize, value: f64) void {
    out[base + row] += value;
    out[base + s] -= value;
}
inline fn blockEntry(out: *[outputs]f64, base: usize, entry: [2]u8, s: usize, value: f64) void {
    out[base + 4 * entry[0] + entry[1]] += value;
    out[base + 4 * entry[0] + s] -= value;
    out[base + 4 * s + entry[1]] -= value;
    out[base + 4 * s + s] += value;
}
