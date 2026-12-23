//! Which lanes a device limited: the unknowns a batch was asked at and the
//! ones it was evaluated at in, a flag a lane out. Nearly every element
//! equals its pair once Newton settles, so the pairs are compared a vector
//! at a time, one branch a vector, whatever lanes it holds, and only a pair
//! that differs is looked at alone.
//! Cites: ngspice `niiter.c` (`CKTnoncon`); docs/DECISIONS.md SC4, SC6, GA2.
//!
//! Contents:
//! - `pub fn limitedLanes(circuit: *const Circuit, layout: Layout, stage: Stage, limited: []bool, pool: *exec.Pool, width: exec.Width) void`

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const device = @import("device");
const exec = @import("exec");
const planes = @import("stage.zig");
const Layout = planes.Layout;
const Stage = planes.Stage;
const Circuit = core.circuit.Circuit;
const Lanes = core.lanes.Lanes;

/// One batch's unknown columns, from element `first`, `stride` elements each.
const Columns = struct { stage: Stage, limited: []bool, first: usize, stride: usize, unknown_count: usize };

/// Writes into `limited` whether each lane had some instance's branch
/// voltage moved by its limit hook in the last `linearize`, or has a NaN
/// iterate. A Newton step on such a lane is not accepted. The flags do not
/// depend on `width` nor on the workers. Allocates nothing.
/// Asserts that `limited` holds one flag per lane.
pub fn limitedLanes(circuit: *const Circuit, layout: Layout, stage: Stage, limited: []bool, pool: *exec.Pool, width: exec.Width) void {
    assert(limited.len == stage.lane_count);
    assert(stage.limited.len == stage.unknowns.len);
    @memset(limited, false);
    for (circuit.batches, layout.offsets) |batch, offsets| {
        const record = device.layoutOf(device.kindOf(batch));
        if (!record.limits or offsets.instance_count == 0) continue;
        const columns: Columns = .{
            .stage = stage,
            .limited = limited,
            .first = @as(usize, offsets.first_unknown) * stage.lane_count,
            .stride = @as(usize, offsets.instance_count) * stage.lane_count,
            .unknown_count = record.unknown_count,
        };
        const chunks: u32 = @intCast(@divCeil(columns.stride * columns.unknown_count, exec.chunk_len));
        switch (width) {
            inline else => |w| pool.run(chunks, &columns, struct {
                fn chunk(of: *const Columns, index: u32, _: u32) void {
                    const start = @as(usize, index) * exec.chunk_len;
                    const end = @min(of.stride * of.unknown_count, start + exec.chunk_len);
                    const W = comptime w.lanes();
                    const wide_end = start + (end - start) / W * W;
                    compare(W, of, start, wide_end);
                    compare(1, of, wide_end, end);
                }
            }.chunk),
        }
    }
}

// ---- private ----

/// Flags the lanes of the moved elements among `start .. end` of a batch's
/// columns, `W` compared at a time.
fn compare(comptime W: usize, of: *const Columns, start: usize, end: usize) void {
    const F = Lanes(f64, W);
    const iterates = of.stage.unknowns[of.first + start .. of.first + end];
    const points = of.stage.limited[of.first + start .. of.first + end];
    var element: usize = 0;
    while (element < iterates.len) : (element += W) {
        const differs = F.cmp(.neq, F.load(iterates, element), F.load(points, element));
        if (!F.any(differs)) continue;
        var each = F.each(differs);
        while (each.next()) |within| {
            const at = start + element + within;
            // Several workers may raise a flag; none lowers one.
            const flag = &of.limited[at % of.stage.lane_count];
            if (@atomicLoad(bool, flag, .monotonic)) continue;
            if (!rebuilt(of, at)) @atomicStore(bool, flag, true, .monotonic);
        }
    }
}

/// Whether element `element` of a batch's unknown columns was evaluated
/// away from its iterate by rounding alone. A limit hook may write a
/// terminal as another plus the branch voltage between them; where it moved
/// neither, that gives `base + (iterate - base)`, whose two roundings need
/// not give the iterate back. So the exact value of that expression, over a
/// terminal that kept its bits, is no move.
fn rebuilt(of: *const Columns, element: usize) bool {
    assert(element < of.stride * of.unknown_count);
    const iterate = of.stage.unknowns[of.first + element];
    const point = of.stage.limited[of.first + element];
    assert(iterate != point);
    for (0..of.unknown_count) |unknown| {
        const at = of.first + unknown * of.stride + element % of.stride;
        const base = of.stage.unknowns[at];
        if (of.stage.limited[at] == base and point == base + (iterate - base)) return true;
    }
    return false;
}
