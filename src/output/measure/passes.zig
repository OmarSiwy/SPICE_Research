//! The `.meas` passes that read a waveform one sample at a time, in order
//! (ngspice com_measure2.c): event counting, value at a point, extremum and
//! average, and the integral. `feed` returns true where the whole-waveform
//! loop would stop. Wave.zig runs them over a recording, Stream.zig
//! over a transient as it goes, so both give the same values, to the bit.
//! std only.
//! Cites: ngspice 45 com_measure2.c (com_measure_when, measure_at,
//! measure_minMaxAvg, measure_rms_integral), maths/misc/equality.c.
//!
//! Contents:
//! - `pub const unset: i32`, `pub const last: i32`
//! - `pub const Bounds`, `pub const Mode`, `pub const Stat`, `pub const Integral`
//! - `pub fn line(x0: f64, y0: f64, x1: f64, y1: f64, at: f64) f64`
//! - `pub fn almostEqualUlps(a: f64, b: f64) bool`
//! - `pub const Cross` (`init`, `feed`, `finish`), `pub const At` (`feed`),
//!   `pub const Extremum` (`Op`, `feed`, `stat`), `pub const Integ` (`feed`, `panel`, `result`)
//! - `pub const Find` (`push`)

const std = @import("std");

/// `core.measure_unset`, `core.measure_last` (measure.zig asserts them).
pub const unset: i32 = -1;
pub const last: i32 = -2;

/// The numbers a pass reads off its `core.MeasureClause`.
pub const Bounds = extern struct {
    from: f64 = 0,
    to: f64 = 0,
    val: f64 = 1e99,
    td: f64 = 0,
    rise: i32 = unset,
    fall: i32 = unset,
    cross: i32 = unset,
    /// A level vector (`WHEN vec=vec2`) instead of `val`.
    has_y2: bool = false,
};

/// The analysis the scale belongs to, as the passes tell them apart.
pub const Mode = enum(u8) { tran, dc, ac, other };

/// An extremum and the scale value where it was taken, or an average and
/// the last scale value read.
pub const Stat = extern struct { value: f64, at: f64 };
/// An integral or RMS and the window it covers; NaN throughout when no
/// sample was read.
pub const Integral = extern struct { value: f64, from: f64, to: f64 };

/// `Wave.crossings`' event count (ngspice com_measure_when).
pub const Cross = extern struct {
    c: Bounds,
    mode: Mode,
    td: f64,
    /// The counts the next event needs.
    want: Bounds,
    rise: i32 = 0,
    fall: i32 = 0,
    cross: i32 = 0,
    above: bool = false,
    pending: bool = false,
    last: f64 = nan,
    first: u32 = 0,
    prev: f64 = 0,
    prev2: f64 = 0,
    prev_x: f64 = 0,
    rows: u64 = 0,
    /// Events found, and whether the scan stopped on one (LAST is not added then).
    n: u64 = 0,
    ended: bool = false,

    pub fn init(c: Bounds, mode: Mode) Cross {
        return .{ .c = c, .mode = mode, .td = c.td, .want = c };
    }

    /// Reads sample (`xv`, `v`), `v2` being the level vector's (NaN
    /// without one), and adds the events it ends to `times`.
    pub fn feed(s: *Cross, times: []f64, xv: f64, v: f64, v2: f64) bool {
        const c = s.c;
        const dc = s.mode == .dc;
        const i = s.rows;
        s.rows += 1;
        // A DC sweep may start anywhere: ngspice keeps its origin in td.
        if (dc and i == 0) s.td = xv;
        if (s.mode == .tran and xv < s.td) return false;
        if (s.mode == .ac and xv < 0) return false;
        if (dc) {
            if (xv < c.from or xv > c.to) return false;
        } else {
            if (xv < c.from) return false;
            if (c.to != 0 and xv > c.to) return true;
        }
        if (s.first > 1 and dc and s.td == xv) s.first = 1;
        const level = if (c.has_y2) v2 else c.val;
        const prev_level = if (c.has_y2) s.prev2 else c.val;
        if (s.first == 1) {
            s.cross = 0;
            s.above = !(v < level);
            if (!s.above and s.prev >= prev_level) {
                s.fall = 1;
                s.cross = 1;
            } else if (s.above and s.prev < prev_level) {
                s.rise = 1;
                s.cross = 1;
            }
        }
        if (s.first > 1) {
            if (!s.above and v >= level) {
                s.above = true;
                s.cross += 1;
                s.rise += 1;
                if (c.fall != last) s.pending = true;
            } else if (s.above and v <= level) {
                s.above = false;
                s.cross += 1;
                s.fall += 1;
                if (c.rise != last) s.pending = true;
            }
            const hit = s.prev_x + (prev_level - s.prev) * (xv - s.prev_x) / (v - s.prev - level + prev_level);
            // Counters move by at most one per sample, so the event the
            // raised count names comes on a later sample.
            if (s.cross == s.want.cross or s.rise == s.want.rise or s.fall == s.want.fall) {
                times[@intCast(s.n)] = hit;
                s.n += 1;
                if (s.n == times.len) {
                    s.ended = true;
                    return true;
                }
                if (s.cross == s.want.cross) s.want.cross += 1;
                if (s.rise == s.want.rise) s.want.rise += 1;
                if (s.fall == s.want.fall) s.want.fall += 1;
            }
            if (s.pending) {
                if (c.cross == unset and c.rise == unset and c.fall == unset) {
                    times[@intCast(s.n)] = hit;
                    s.n += 1;
                    s.ended = true;
                    return true;
                }
                if (c.cross == last or c.rise == last or c.fall == last) s.last = hit;
                s.pending = false;
            }
        }
        s.first += 1;
        s.prev = v;
        if (c.has_y2) s.prev2 = v2;
        s.prev_x = xv;
        return false;
    }

    /// How many events `times` holds, a LAST count's appended; once the
    /// scan has stopped or read every sample.
    pub fn finish(s: Cross, times: []f64) usize {
        if (s.ended or std.math.isNan(s.last)) return @intCast(s.n);
        times[@intCast(s.n)] = s.last;
        return @as(usize, @intCast(s.n)) + 1;
    }
};

/// `Wave.valueAt` and `slopeAt`: the first segment holding `at`.
pub const At = extern struct {
    at: f64,
    dc: bool = false,
    slope: bool = false,
    rows: u64 = 0,
    px: f64 = 0,
    pv: f64 = 0,
    value: f64 = nan,

    /// Reads sample (`xv`, `v`); true once a segment holds `at`, with
    /// `value` set.
    pub fn feed(s: *At, xv: f64, v: f64) bool {
        if (s.rows > 0 and ((s.px <= s.at and xv >= s.at) or (s.dc and s.px >= s.at and xv <= s.at))) {
            s.value = if (s.slope) (v - s.pv) / (xv - s.px) else s.pv + (s.at - s.px) * (v - s.pv) / (xv - s.px);
            return true;
        }
        s.rows += 1;
        s.px = xv;
        s.pv = v;
        return false;
    }
};

/// `Wave.extremum`.
pub const Extremum = extern struct {
    c: Bounds,
    dc: bool,
    op: Op,
    first: bool = false,
    m: f64 = 0,
    m_at: f64 = 0,
    xv: f64 = 0,
    pv: f64 = 0,
    px: f64 = 0,
    span: f64 = 0,

    pub const Op = enum(u8) { min, max, avg };

    /// Reads sample (`xv`, `v`); true at the first sample past a nonzero
    /// `to`, where the whole-waveform loop stops.
    pub fn feed(s: *Extremum, xv: f64, v: f64) bool {
        s.xv = xv;
        if (s.dc) {
            if (xv < s.c.from or xv > s.c.to) return false;
        } else {
            if (xv < s.c.from) return false;
            if (s.c.to != 0 and xv > s.c.to) return true;
        }
        if (!s.first) {
            s.first = true;
            s.m = if (s.op == .avg) 0 else v;
            s.m_at = xv;
            s.pv = v;
            s.px = xv;
            return false;
        }
        switch (s.op) {
            .min => if (v <= s.m) {
                s.m = v;
                s.m_at = xv;
            },
            .max => if (v >= s.m) {
                s.m = v;
                s.m_at = xv;
            },
            .avg => {
                s.m += 0.5 * (v + s.pv) * (xv - s.px);
                s.span += xv - s.px;
                s.pv = v;
                s.px = xv;
            },
        }
        return false;
    }

    /// The value so far. An average of no samples is 0; of one, 0/0.
    pub fn stat(s: Extremum) Stat {
        return if (s.op == .avg) .{ .value = s.m / (if (s.first) s.span else 1), .at = s.xv } else .{ .value = s.m, .at = s.m_at };
    }
};

/// `Wave.rmsInteg`: the window's points, from the first sample at or past
/// `from` (read as the value at a nonzero `from`) to the first past a
/// nonzero `to` (read as the value at `to`), each panel taking the next
/// four points' spacing; points past the window read zero, as in
/// ngspice's zeroed buffers.
pub const Integ = extern struct {
    c: Bounds,
    rms: bool,
    inside: bool = false,
    /// Samples read, and the last one raw: an interpolated end's left side.
    rows: u64 = 0,
    px: f64 = 0,
    py: f64 = 0,
    /// Window points not in a panel yet, oldest first, as (scale, value or
    /// value squared).
    p: [4][2]f64 = undefined,
    np: u64 = 0,
    count: u64 = 0,
    first_x: f64 = nan,
    cut: bool = false,
    cut_x: f64 = nan,
    sum: [3]f64 = .{ 0, 0, 0 },

    /// Reads sample (`xv`, `v`); true at the first sample past a nonzero
    /// `to`, which it reads as the value at `to`.
    pub fn feed(s: *Integ, xv: f64, v: f64) bool {
        defer {
            s.rows += 1;
            s.px = xv;
            s.py = v;
        }
        const c = s.c;
        if (!s.inside) {
            if (xv < c.from) return false;
            s.inside = true;
        }
        s.cut = c.to != 0 and xv > c.to;
        var pt: [2]f64 = .{ xv, v };
        if (s.cut) {
            if (s.rows > 0 and !almostEqualUlps(xv, c.to)) pt = .{ c.to, line(s.px, s.py, xv, v, c.to) };
        } else if (s.count == 0 and c.from != 0 and s.rows > 0 and !almostEqualUlps(xv, c.from)) {
            pt = .{ c.from, line(s.px, s.py, xv, v, c.from) };
        }
        if (s.rms) pt[1] = pt[1] * pt[1];
        if (s.count == 0) s.first_x = pt[0];
        if (s.cut) s.cut_x = pt[0];
        s.count += 1;
        s.p[@intCast(s.np)] = pt;
        s.np += 1;
        if (s.np == s.p.len) s.panel(@intCast(s.np));
        return s.cut;
    }

    /// Folds the oldest points into one panel; `avail` of `p` are points,
    /// the rest read zero, and a spacing past them zero.
    pub fn panel(s: *Integ, avail: usize) void {
        std.debug.assert(avail >= 2 and avail <= s.p.len);
        var p = s.p;
        for (p[avail..]) |*q| q.* = .{ 0, 0 };
        var width: [3]f64 = undefined;
        for (&width, 0..) |*d, j| d.* = if (j + 1 < avail) p[j + 1][0] - p[j][0] else 0;
        const used: usize = if (almostEqualUlps(width[0], width[1]) and almostEqualUlps(width[0], width[2])) blk: {
            s.sum[0] += 3 * width[0] * (p[0][1] + 3 * (p[1][1] + p[2][1]) + p[3][1]) / 8.0;
            break :blk 3;
        } else if (almostEqualUlps(width[0], width[1])) blk: {
            s.sum[1] += width[0] * (p[0][1] + 4 * p[1][1] + p[2][1]) / 3.0;
            break :blk 2;
        } else blk: {
            s.sum[2] += width[0] * (p[0][1] + p[1][1]) / 2;
            break :blk 1;
        };
        s.np = avail -| used;
        const keep: usize = @intCast(s.np);
        std.mem.copyForwards([2]f64, s.p[0..keep], s.p[avail - keep .. avail]);
    }

    /// Folds the points still pending into panels, then returns the
    /// integral, or with `rms` the RMS over the window.
    pub fn result(s: *Integ) Integral {
        if (s.rows == 0) return .{ .value = nan, .from = nan, .to = nan };
        while (s.np > 1) s.panel(@intCast(s.np));
        const from = if (s.count > @intFromBool(s.cut)) s.first_x else nan;
        const to = if (s.cut) s.cut_x else s.px;
        const total = s.sum[0] + s.sum[1] + s.sum[2];
        return .{ .value = if (s.rms) @sqrt(total / (to - from)) else total, .from = from, .to = to };
    }
};

/// The rows a FIND or DERIV ... WHEN keeps until its WHEN's event.
pub const Find = extern struct {
    /// Appends `row` to the `len` rows of `ring`, dropping the oldest once
    /// it holds three.
    pub fn push(ring: *[3][2]f64, len: *u8, row: [2]f64) void {
        if (len.* == ring.len) std.mem.copyForwards([2]f64, ring[0..2], ring[1..3]);
        len.* = @min(len.* + 1, ring.len);
        ring[len.* - 1] = row;
    }
};

const nan = std.math.nan(f64);

/// The line through (x0, y0) and (x1, y1) at `at`, in slope-intercept form
/// (ngspice measure_interpolate, 'y' mode).
pub fn line(x0: f64, y0: f64, x1: f64, y1: f64, at: f64) f64 {
    const slope = (y1 - y0) / (x1 - x0);
    const intercept = y0 - slope * x0;
    return slope * at + intercept;
}

/// ngspice AlmostEqualUlps(a, b, 100) (maths/misc/equality.c).
pub fn almostEqualUlps(a: f64, b: f64) bool {
    if (a == b) return true;
    const ordered = struct {
        fn f(d: f64) i64 {
            const i: i64 = @bitCast(d);
            return if (i < 0) std.math.minInt(i64) -% i else i;
        }
    }.f;
    return @abs(ordered(a) -% ordered(b)) <= 100;
}
