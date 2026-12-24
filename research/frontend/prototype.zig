//! Budget probe for the front-end plan: index, card, intern, each timed alone, and a plain reader beside them.
const std = @import("std");
const V = @Vector(32, u8);
const K = u128;
fn sp(c: u8) V { return @splat(c); }
fn m64(a: u32, b: u32) u64 { return @as(u64, a) | @as(u64, b) << 32; }
inline fn bits(v: @Vector(32, bool)) u32 { return @bitCast(v); }

const Index = struct { start: []u32, end: []u32, card: []u32, tokens: usize = 0, cards: usize = 0 };

/// Tokens and the first token of every card; `+` and comment lines vanish in the masks, nothing is copied.
fn index(text: []align(64) const u8, from: usize, to: usize, x: *Index) void {
    var at = from;
    var prev_word: u64 = 0; // last byte was in a word
    var prev_nl: u64 = 1; // block opens a line
    var lead: u64 = 0; // still in the leading blanks of a line
    var comment: u64 = 0;
    var pending: u64 = 0; // a card start was seen and its first token not yet
    var n: usize = 0;
    var ne: usize = 0;
    var nc: usize = 0;
    while (at < to) : (at += 64) {
        const a: V = text[at..][0..32].*;
        const b: V = text[at + 32 ..][0..32].*;
        // eq 1: every byte <= ' ' is blank
        const blank = m64(bits(a <= sp(' ')), bits(b <= sp(' ')));
        const nl = m64(bits(a == sp('\n')), bits(b == sp('\n')));
        const punct = m64(bits((a == sp('=')) | (a == sp('(')) | (a == sp(')')) | (a == sp(','))), bits((b == sp('=')) | (b == sp('(')) | (b == sp(')')) | (b == sp(','))));
        const plus = m64(bits(a == sp('+')), bits(b == sp('+')));
        const star = m64(bits(a == sp('*')), bits(b == sp('*')));
        const semi = m64(bits(a == sp(';')), bits(b == sp(';')));
        // first byte of a line that is no blank: carry through the leading blanks
        const open = (nl << 1) | prev_nl | lead;
        const ws = blank & ~nl;
        const ripple, const over = @addWithOverflow(ws, open & ws);
        const first = ((ripple & ~ws) | (open & ~ws)) & ~nl;
        lead = over;
        prev_nl = nl >> 63;
        const cont = first & plus;
        // comment regions: from the mark to the newline
        const c = (first & star) | semi | comment;
        const line = ~nl;
        const swept, const past = @addWithOverflow(line, c);
        const region = (((swept ^ line) & line) | (c & line));
        comment = past;
        const word = ~(blank | punct | region | cont);
        const edge_s = word & ~((word << 1) | prev_word);
        const edge_e = ~word & ((word << 1) | prev_word);
        prev_word = word >> 63;
        // a card opens at a first byte that is neither + nor *
        const cards_here = first & ~(cont | region);
        // flatten, eight at a time, no branch on the count but the loop
        n = flat(x.start, n, edge_s, at);
        ne = flat(x.end, ne, edge_e, at);
        // rank of each card start among tokens
        var left = cards_here;
        const base = n - @popCount(edge_s);
        while (left != 0) : (left &= left - 1) {
            const low = left & (~left +% 1);
            x.card[nc] = @intCast(base + @popCount(edge_s & (low - 1)));
            nc += 1;
        }
        pending = 0;
    }
    if (ne < n) { x.end[ne] = @intCast(to); ne += 1; }
    x.tokens = n;
    x.cards = nc;
    x.card[nc] = @intCast(n);
}
inline fn flat(out: []u32, n: usize, mask: u64, at: usize) usize {
    var left = mask;
    const count = @popCount(mask);
    var k: usize = n;
    const stop = n + count;
    while (k < stop) : (k += 8) inline for (0..8) |j| {
        out.ptr[k + j] = @intCast(at + @ctz(left));
        left &= left -% 1;
    };
    return stop;
}

const lane16 = blk: { var t: [33]u8 = undefined; for (&t, 0..) |*v, i| v.* = if (i < 16) 0xff else 0; break :blk t; };
/// A name as 16 bytes: itself, folded, when it fits 15; else a mix of all of it, its last byte 0xff.
inline fn key(text: [*]const u8, s: u32, e: u32) K {
    const len = e - s;
    const H = @Vector(16, u8);
    const f: H = @splat(0x20);
    const raw: H = text[s..][0..16].*;
    if (len <= 15) {
        const mask: H = lane16[16 - len ..][0..16].*;
        const up = (raw >= @as(H, @splat('A'))) & (raw <= @as(H, @splat('Z')));
        return @bitCast(@select(u8, up, raw | f, raw) & mask);
    }
    var h: u128 = len;
    var i: u32 = s;
    while (i < e) : (i += 16) {
        const at = @min(i, e - 16);
        const r: H = text[at..][0..16].*;
        const up = (r >= @as(H, @splat('A'))) & (r <= @as(H, @splat('Z')));
        const w: [2]u64 = @bitCast(@select(u8, up, r | f, r));
        const lo: u64 = @truncate(h);
        const hi: u64 = @truncate(h >> 64);
        const p = @as(u128, w[0] ^ lo ^ 0x9E3779B97F4A7C15) * (w[1] ^ 0xD6E8FEB86659FD93);
        const q = @as(u128, w[1] ^ hi ^ 0xA0761D6478BD642F) * (w[0] ^ 0xE7037ED1A0B428DB);
        h = (p ^ (q << 64 | q >> 64)) +% (i - s);
    }
    return h | @as(u128, 0xff) << 120;
}
inline fn hash(k: K) u64 {
    const w: [2]u64 = @bitCast(k);
    const p = @as(u128, w[0] ^ 0x9E3779B97F4A7C15) * (w[1] ^ 0xD6E8FEB86659FD93);
    return @as(u64, @truncate(p)) ^ @as(u64, @truncate(p >> 64));
}

const pow10 = blk: { @setEvalBranchQuota(1_000_000); var t: [661]f64 = undefined; for (&t, 0..) |*p, k| p.* = std.fmt.parseFloat(f64, std.fmt.comptimePrint("1e{d}", .{@as(i32, k) - 330})) catch unreachable; break :blk t; };
/// ngspice's INPevaluate: digits into one mantissa, times a power of ten.
inline fn number(text: [*]const u8, s: u32, e: u32) f64 {
    var i = s;
    const neg = text[i] == '-';
    i += @intFromBool(neg or text[i] == '+');
    var m: u64 = 0;
    var exp: i32 = 0;
    while (i < e and text[i] -% '0' < 10) : (i += 1) m = m * 10 + (text[i] - '0');
    if (i < e and text[i] == '.') { i += 1; const d = i; while (i < e and text[i] -% '0' < 10) : (i += 1) m = m * 10 + (text[i] - '0'); exp -= @intCast(i - d); }
    if (i < e and text[i] | 0x20 == 'e') {
        i += 1;
        const en = text[i] == '-';
        i += @intFromBool(en or text[i] == '+');
        var x: i32 = 0;
        while (i < e and text[i] -% '0' < 10) : (i += 1) x = x * 10 + (text[i] - '0');
        exp += if (en) -x else x;
    } else if (i < e) exp += switch (text[i] | 0x20) { 't' => 12, 'g' => 9, 'k' => 3, 'm' => if (i + 2 < e and text[i + 1] | 0x20 == 'e') 6 else -3, 'u' => -6, 'n' => -9, 'p' => -12, 'f' => -15, 'a' => -18, else => 0 };
    const v = @as(f64, @floatFromInt(m)) * pow10[@intCast(std.math.clamp(exp, -330, 330) + 330)];
    return if (neg) -v else v;
}

const Columns = struct { refs: []K, values: []f64, nref: usize = 0, nval: usize = 0, kinds: [256]u32 = @splat(0) };
/// Cards to columns: node names as keys, values as f64. Fixed shapes by letter; `k=v` after them.
fn cards(text: [*]const u8, x: *const Index, lo: usize, hi: usize, out: *Columns) void {
    var r = out.nref;
    var v = out.nval;
    for (lo..hi) |c| {
        const t = x.card[c];
        const stop = x.card[c + 1];
        const letter = text[x.start[t]] | 0x20;
        out.kinds[letter] += 1;
        const nodes: u32 = switch (letter) { 'r', 'c', 'l', 'v', 'i' => 2, 'm' => 4, else => 0 };
        if (nodes == 0 or t + nodes >= stop) continue;
        for (1..nodes + 1) |j| { out.refs[r] = key(text, x.start[t + j], x.end[t + j]); r += 1; }
        if (letter == 'm') {
            var k = t + 7;
            while (k < stop) : (k += 2) { out.values[v] = number(text, x.start[k], x.end[k]); v += 1; }
        } else { out.values[v] = number(text, x.start[t + 3], x.end[t + 3]); v += 1; }
    }
    out.nref = r;
    out.nval = v;
}

/// Names to ids in order of first appearance, one table.
fn internDirect(gpa: std.mem.Allocator, refs: []const K, ids: []u32, comptime ahead: usize) !u32 {
    const cap = try std.math.ceilPowerOfTwo(usize, refs.len + 16);
    const keys = try gpa.alloc(K, cap);
    const slot = try gpa.alloc(u32, cap);
    @memset(keys, 0);
    var next: u32 = 0;
    for (refs, ids, 0..) |k, *id, i| {
        if (ahead > 0 and i + ahead < refs.len) @prefetch(&keys[hash(refs[i + ahead]) & (cap - 1)], .{ .rw = .write });
        var at = hash(k) & (cap - 1);
        while (keys[at] != k and keys[at] != 0) at = (at + 1) & (cap - 1);
        const new = keys[at] == 0;
        keys[at] = k;
        slot[at] = if (new) next else slot[at];
        next += @intFromBool(new);
        id.* = slot[at];
    }
    return next;
}

const shards_max = 256;
const Shared = struct {
    refs: []const K, ids: []u32, chunks: usize, shards: usize,
    count: [][shards_max]u32, // per chunk, per shard: where its entries start
    keys: []K, where: []u32, // entries grouped by shard, chunk order kept
    first: []u8, // 1 where a reference is the first of its name
    begin: [shards_max + 1]u32 = undefined,
    rank: []u32,
    scratch: [][]u32,
    keytab: [][]K,
    fn range(s: *const Shared, c: usize) [2]usize { return .{ s.refs.len * c / s.chunks, s.refs.len * (c + 1) / s.chunks }; }
    fn countOne(s: *Shared, c: usize) void {
        @memset(&s.count[c], 0);
        const lo, const hi = s.range(c);
        for (s.refs[lo..hi]) |k| s.count[c][(hash(k) >> 48) & (s.shards - 1)] += 1;
    }
    fn scatter(s: *Shared, c: usize) void {
        const lo, const hi = s.range(c);
        var at = s.count[c];
        for (s.refs[lo..hi], lo..) |k, i| { const h = (hash(k) >> 48) & (s.shards - 1); s.keys[at[h]] = k; s.where[at[h]] = @intCast(i); at[h] += 1; }
    }
    /// One shard: every reference learns the first reference of its name.
    fn probe(s: *Shared, h: usize, w: usize) void {
        const lo, const hi = .{ s.begin[h], s.begin[h + 1] };
        const cap = std.math.ceilPowerOfTwo(usize, (hi - lo) + 16) catch unreachable;
        const keys = s.keytab[w][0..cap];
        const slot = s.scratch[w][0..cap];
        @memset(keys, 0);
        for (s.keys[lo..hi], s.where[lo..hi]) |k, i| {
            var at = hash(k) & (cap - 1);
            while (keys[at] != k and keys[at] != 0) at = (at + 1) & (cap - 1);
            const new = keys[at] == 0;
            keys[at] = k;
            slot[at] = if (new) i else slot[at];
            s.ids[i] = slot[at];
            s.first[i] = @intFromBool(new);
        }
    }
    fn tally(s: *Shared, c: usize) void {
        const lo, const hi = s.range(c);
        var n: u32 = 0;
        for (s.first[lo..hi]) |f| n += f;
        s.rank[c] = n;
    }
    fn number_(s: *Shared, c: usize) void {
        const lo, const hi = s.range(c);
        var n = s.rank[c];
        // where a name appears first, `where` is free again: it keeps the id
        for (s.first[lo..hi], lo..) |f, i| { s.where[i] = n; n += f; }
    }
    fn settle(s: *Shared, c: usize) void {
        const lo, const hi = s.range(c);
        for (s.ids[lo..hi]) |*id| id.* = s.where[id.*];
    }
};
fn each(workers: usize, count: usize, ctx: anytype, comptime f: anytype) void {
    const Ctx = @TypeOf(ctx);
    const T = struct { fn go(x: Ctx, w: usize, ws: usize, n: usize) void {
        for (n * w / ws..n * (w + 1) / ws) |i| if (@typeInfo(@TypeOf(f)).@"fn".param_types.len == 3) f(x, i, w) else f(x, i);
    } };
    var th: [64]std.Thread = undefined;
    for (1..workers) |w| th[w] = std.Thread.spawn(.{}, T.go, .{ ctx, w, workers, count }) catch unreachable;
    T.go(ctx, 0, workers, count);
    for (1..workers) |w| th[w].join();
}
fn internSharded(gpa: std.mem.Allocator, refs: []const K, ids: []u32, workers: usize) !u32 {
    const shards = std.math.clamp(std.math.ceilPowerOfTwo(usize, refs.len / 16384 + 1) catch unreachable, 1, shards_max);
    const chunks = @min(64, shards);
    var s: Shared = .{ .refs = refs, .ids = ids, .chunks = chunks, .shards = shards, .count = try gpa.alloc([shards_max]u32, chunks), .keys = try gpa.alloc(K, refs.len), .where = try gpa.alloc(u32, refs.len), .first = try gpa.alloc(u8, refs.len), .rank = try gpa.alloc(u32, chunks), .scratch = try gpa.alloc([]u32, workers), .keytab = try gpa.alloc([]K, workers) };
    each(workers, chunks, &s, Shared.countOne);
    var sum: u32 = 0;
    var most: u32 = 0;
    for (0..shards) |h| { s.begin[h] = sum; for (s.count) |*c| { const n = c[h]; c[h] = sum; sum += n; } most = @max(most, sum - s.begin[h]); }
    s.begin[shards] = sum;
    const cap = try std.math.ceilPowerOfTwo(usize, most + 16);
    for (s.scratch, s.keytab) |*a, *b| { a.* = try gpa.alloc(u32, cap); b.* = try gpa.alloc(K, cap); }
    each(workers, chunks, &s, Shared.scatter);
    each(workers, shards, &s, Shared.probe);
    each(workers, chunks, &s, Shared.tally);
    var n: u32 = 0;
    for (s.rank) |*r| { const k = r.*; r.* = n; n += k; }
    each(workers, chunks, &s, Shared.number_);
    each(workers, chunks, &s, Shared.settle);
    return n;
}

/// What a first version would be: std's tokenizer, hash map and float parser.
fn plain(gpa: std.mem.Allocator, text: []const u8) !struct { u32, f64 } {
    var map: std.StringHashMapUnmanaged(u32) = .empty;
    var sum: f64 = 0;
    var lines = std.mem.tokenizeScalar(u8, text, '\n');
    var buf: [256]u8 = undefined;
    while (lines.next()) |line| {
        if (line[0] == '*') continue;
        var f = std.mem.tokenizeAny(u8, line, " \t=(),");
        const h = f.next() orelse continue;
        const nodes: u32 = switch (h[0] | 0x20) { 'r', 'c', 'l', 'v', 'i' => 2, 'm' => 4, else => 0 };
        if (nodes == 0) continue;
        for (0..nodes) |_| {
            const name = std.ascii.lowerString(&buf, f.next() orelse break);
            const g = try map.getOrPut(gpa, name);
            if (!g.found_existing) { g.key_ptr.* = try gpa.dupe(u8, name); g.value_ptr.* = map.count() - 1; }
        }
        while (f.next()) |t| sum += std.fmt.parseFloat(f64, t) catch continue;
    }
    return .{ map.count(), sum };
}
const Part = struct { text: []align(64) const u8, x: []Index, cut: []usize, col: []Columns,
    fn indexOne(p: *Part, c: usize) void { index(p.text, p.cut[c], p.cut[c + 1], &p.x[c]); }
    fn cardOne(p: *Part, c: usize) void { cards(p.text.ptr, &p.x[c], 0, p.x[c].cards, &p.col[c]); } };

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const gpa = std.heap.page_allocator;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const workers: usize = try std.fmt.parseInt(usize, args[1], 10);
    for (args[2..]) |path| {
        const file = try std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(1 << 30));
        const size = file.len;
        const text = try gpa.alignedAlloc(u8, .fromByteUnits(64), size + 128);
        @memcpy(text[0..size], file);
        @memset(text[size..], '\n');
        const toks = size / 2 + 64;
        var x: Index = .{ .start = try gpa.alloc(u32, toks), .end = try gpa.alloc(u32, toks), .card = try gpa.alloc(u32, size / 4 + 64) };
        var best: [7]f64 = @splat(1e18);
        var col: Columns = undefined;
        const xs = try gpa.alloc(u32, toks);
        const xe = try gpa.alloc(u32, toks);
        const xc = try gpa.alloc(u32, size / 4 + 256);
        var nodes: [4]u32 = undefined;
        const refs = try gpa.alloc(K, size / 4 + 64);
        const values = try gpa.alloc(f64, size / 4 + 64);
        const ids = try gpa.alloc(u32, size / 4 + 64);
        const ids2 = try gpa.alloc(u32, size / 4 + 64);
        const repeats: usize = if (size > 50_000_000) 3 else 15;
        for (0..repeats) |_| {
            const clock = struct { fn now(i: std.Io) i96 { return std.Io.Timestamp.now(i, .awake).nanoseconds; } };
            var t = clock.now(io);
            index(text, 0, size, &x);
            best[0] = @min(best[0], @as(f64, @floatFromInt(clock.now(io) - t)));
            col = .{ .refs = refs, .values = values };
            t = clock.now(io);
            cards(text.ptr, &x, 0, x.cards, &col);
            best[1] = @min(best[1], @as(f64, @floatFromInt(clock.now(io) - t)));
            var arena: std.heap.ArenaAllocator = .init(gpa);
            defer arena.deinit();
            t = clock.now(io);
            nodes[0] = try internDirect(arena.allocator(), refs[0..col.nref], ids, 0);
            best[2] = @min(best[2], @as(f64, @floatFromInt(clock.now(io) - t)));
            t = clock.now(io);
            nodes[1] = try internDirect(arena.allocator(), refs[0..col.nref], ids, 12);
            best[3] = @min(best[3], @as(f64, @floatFromInt(clock.now(io) - t)));
            t = clock.now(io);
            nodes[2] = try internSharded(arena.allocator(), refs[0..col.nref], ids2, workers);
            best[4] = @min(best[4], @as(f64, @floatFromInt(clock.now(io) - t)));
            if (!std.mem.eql(u32, ids[0..col.nref], ids2[0..col.nref])) return error.Differ;
            {
                const cs: usize = @max(1, @min(64, size / 131072));
                var part: Part = .{ .text = text, .x = try arena.allocator().alloc(Index, cs), .cut = try arena.allocator().alloc(usize, cs + 1), .col = try arena.allocator().alloc(Columns, cs) };
                for (0..cs) |c| {
                    const lo = size * c / cs & ~@as(usize, 63);
                    const hi = size * (c + 1) / cs & ~@as(usize, 63);
                    part.cut[c] = lo; part.cut[c + 1] = if (c + 1 == cs) size else hi;
                    const tl = lo / 2; const cl = lo / 4;
                    part.x[c] = .{ .start = xs[tl..], .end = xe[tl..], .card = xc[cl + c ..] };
                    part.col[c] = .{ .refs = refs[cl..], .values = values[cl..] };
                }
                t = clock.now(io);
                each(workers, cs, &part, Part.indexOne);
                each(workers, cs, &part, Part.cardOne);
                best[6] = @min(best[6], @as(f64, @floatFromInt(clock.now(io) - t)));
            }
            t = clock.now(io);
            const p = try plain(arena.allocator(), file);
            nodes[3] = p[0];
            std.mem.doNotOptimizeAway(p[1]);
            best[5] = @min(best[5], @as(f64, @floatFromInt(clock.now(io) - t)));
        }
        const n: f64 = @floatFromInt(size);
        std.debug.print("{s}: {d:.2} MB, {d} tokens, {d} cards, {d} refs, {d} values, {d}/{d} nodes\n", .{ std.fs.path.basename(path), n / 1e6, x.tokens, x.cards, col.nref, col.nval, nodes[2], nodes[3] });
        const names = [_][]const u8{ "index", "cards", "intern, one table", "intern, one table, prefetch", "intern, shards", "PLAIN (std) whole", "index + cards, chunks" };
        for (names, best) |name, ns| std.debug.print("  {s:<30} {d:9.3} ms  {d:6.2} GB/s\n", .{ name, ns / 1e6, n / ns });
    }
}
