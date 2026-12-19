//! Circuit variants over one topology, as a result names the row that made
//! it: the labels, temperatures and sweep-axis values of `.step`, `.data`,
//! `.alter` and Monte Carlo rows, and each row's parameter writes. Plain
//! data, read by the output layer (`output.writeVariantJson`);
//! `Variants.writes` is the one transform (row in, its parameter writes out).
//! Cut from ESpice `src/core/deck.zig` (docs/PROVENANCE.md): `Variants` and
//! its test are verbatim, so its doc comment still names ESpice's
//! `Tolerances.variant`, `Tuning.drop` and `collectParams`. The deck around
//! it is ESpice's netlist reader's and stayed behind.
//! Cites: none.
//!
//! Contents:
//! - `pub const Variants = struct`, `Variants.Kind = enum { step, data, monte, alter }`,
//!   `Variants.count(self: Variants) u32`,
//!   `Variants.writes(self: Variants, v: u32) struct { []const u32, []const f64 }`,
//!   `Variants.labelAt(self: Variants, v: u32) []const u8`,
//!   `Variants.tempAt(self: Variants, v: u32) ?f64`,
//!   `Variants.axisAt(self: Variants, v: u32) f64`,
//!   `Variants.kindAt(self: Variants, v: u32) Kind`

const std = @import("std");
const assert = std.debug.assert;

/// Circuit variants over one topology: `.step` and `.data` points, `.alter`
/// runs and Monte Carlo trials. Variant `v` writes `values[i]` to parameter
/// `refs[i]` (an index into the circuit's `collectParams` list) for every
/// `i` in `starts[v]..starts[v + 1]`, then runs at `temp_c[v]` when that is
/// set. A query runs variant `Tolerances.variant`; the rows are SoA and
/// `starts` has one entry more than `labels`. Rows below `base` were
/// dropped (`Tuning.drop`): the columns start at row `base`, and nothing
/// reads a dropped row, so read rows through `count`, `writes`,
/// `labelAt`, `tempAt` and `axisAt`.
pub const Variants = struct {
    base: u32 = 0,
    /// Plot-name suffix without parentheses: `p=1.5`, `alter=2`, `monte=3`.
    labels: []const []const u8 = &.{},
    /// Circuit temperature in °C, or null for the deck's.
    temp_c: []const ?f64 = &.{},
    /// The variant's value of the first swept name (the trial number for
    /// Monte Carlo), the sweep axis of a lane query.
    axis: []const f64 = &.{},
    starts: []const u32 = &.{},
    refs: []const u32 = &.{},
    values: []const f64 = &.{},
    /// What made each row, parallel to `labels` as far as it reaches; a
    /// row past its end (a live point a caller appended) reads `.step`.
    kinds: []const Kind = &.{},

    /// A `.step` or card `SWEEP` point, a `SWEEP DATA` row, a Monte Carlo
    /// trial, an `.alter` run.
    pub const Kind = enum { step, data, monte, alter };

    /// Number of variants (rows), dropped ones included. Asserts that a
    /// non-empty table has one `starts` entry more than rows.
    pub fn count(self: Variants) u32 {
        if (self.labels.len != 0) assert(self.starts.len == self.labels.len + 1);
        return self.base + @as(u32, @intCast(self.labels.len));
    }

    /// The parameter writes of variant `v`: `.{ refs, values }`, slices of
    /// the table's own columns. Asserts that `v` was not dropped, that
    /// `starts` holds row `v`, that `refs` and `values` have equal lengths,
    /// and that the row's range is not reversed.
    pub fn writes(self: Variants, v: u32) struct { []const u32, []const f64 } {
        const r = self.row(v);
        assert(r + 1 < self.starts.len);
        assert(self.refs.len == self.values.len);
        const lo = self.starts[r];
        const hi = self.starts[r + 1];
        assert(lo <= hi);
        return .{ self.refs[lo..hi], self.values[lo..hi] };
    }

    /// Variant `v`'s label. Asserts that it was not dropped.
    pub fn labelAt(self: Variants, v: u32) []const u8 {
        return self.labels[self.row(v)];
    }

    /// Variant `v`'s temperature. Asserts that it was not dropped.
    pub fn tempAt(self: Variants, v: u32) ?f64 {
        return self.temp_c[self.row(v)];
    }

    /// Variant `v`'s axis value. Asserts that it was not dropped.
    pub fn axisAt(self: Variants, v: u32) f64 {
        return self.axis[self.row(v)];
    }

    /// What made variant `v`; a row past `kinds` reads `.step`. Asserts
    /// that it was not dropped.
    pub fn kindAt(self: Variants, v: u32) Kind {
        const r = self.row(v);
        return if (r < self.kinds.len) self.kinds[r] else .step;
    }

    /// Where variant `v` sits in the columns. Asserts that it was not dropped.
    fn row(self: Variants, v: u32) u32 {
        assert(v >= self.base);
        return v - self.base;
    }
};

// ---- tests ----

test "Variants slice each row's writes out of the shared columns" {
    const t = std.testing;
    const v: Variants = .{
        .labels = &.{ "p=1", "p=2", "p=3" },
        .temp_c = &.{ null, 50, null },
        .axis = &.{ 1, 2, 3 },
        .starts = &.{ 0, 1, 3, 3 },
        .refs = &.{ 4, 4, 7 },
        .values = &.{ 1, 2, 0.5 },
    };
    try t.expectEqual(@as(u32, 3), v.count());
    const row1 = v.writes(1);
    try t.expectEqualSlices(u32, &.{ 4, 7 }, row1[0]);
    try t.expectEqualSlices(f64, &.{ 2, 0.5 }, row1[1]);
    // A row may write nothing and only move the temperature or the axis.
    try t.expectEqual(@as(usize, 0), v.writes(2)[0].len);
    try t.expectEqual(@as(u32, 0), (Variants{}).count());
    // The same rows 1 and 2 after row 0 is dropped: absolute numbers still
    // reach them.
    const kept: Variants = .{ .base = 1, .labels = v.labels[1..], .temp_c = v.temp_c[1..], .axis = v.axis[1..], .starts = &.{ 0, 2, 2 }, .refs = v.refs[1..], .values = v.values[1..] };
    try t.expectEqual(@as(u32, 3), kept.count());
    try t.expectEqualSlices(u32, row1[0], kept.writes(1)[0]);
    try t.expectEqualSlices(f64, row1[1], kept.writes(1)[1]);
    try t.expectEqualStrings("p=3", kept.labelAt(2));
    try t.expectEqual(@as(?f64, 50), kept.tempAt(1));
    try t.expectEqual(@as(f64, 3), kept.axisAt(2));
}
