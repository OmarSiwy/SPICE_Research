//! What an analysis publishes. Plain data; an analysis writes it, the output
//! layer and the embedders read it.
//! Cites: none (ESPice's own analysis/output contract).
//!
//! Contents:
//! - `pub const Result = struct`
//!     - `pub fn stride(result: *const Result) usize`, `pub fn stretch(result: *const Result) usize`, `pub fn stretches(result: Result) Stretches`, `pub fn passed(result: *const Result, point: usize) void`
//! - `pub const Stretches = struct`: the points of a result in their order.
//!     - `pub fn next(stretches: *Stretches) ?[2]usize`

const Spool = @import("spool.zig").Spool;

/// A completed analysis payload. Every slice borrows from the owning
/// Problem and is valid until it is destroyed.
pub const Result = struct {
    plotname: []const u8,
    varnames: []const []const u8,
    is_complex: bool,
    npoints: usize,
    /// Point-major samples, `npoints * varnames.len` of them; a complex
    /// variable takes two adjacent f64s (real, imaginary).
    data: []const f64,
    /// Where `data` lies, if not in memory: a file that is mapped. A copy that has other data may keep it.
    spool: ?*Spool = null,

    /// The numbers of a point.
    pub fn stride(result: *const Result) usize {
        return result.varnames.len * @as(usize, if (result.is_complex) 2 else 1);
    }

    /// How many points one reads before those behind are let go: all where they lie in memory, else a megabyte.
    pub fn stretch(result: *const Result) usize {
        return if (result.spool == null) result.npoints else @max(1, (1 << 20) / (@sizeOf(f64) * result.stride()));
    }

    /// The points for whoever reads them once, from the first to the last.
    pub fn stretches(result: Result) Stretches {
        return .{ .result = result };
    }

    /// Says that the points before `point` are read, for whoever goes on from one to the next and may stop at any: the same is let go.
    pub fn passed(result: *const Result, point: usize) void {
        const spool, const many = .{ result.spool orelse return, result.stretch() };
        if (point > 0 and point % many == 0) spool.letGo(result.data[(point - many) * result.stride() ..][0 .. many * result.stride()]);
    }
};

/// The points of a result, a stretch of them at a time.
pub const Stretches = struct {
    result: Result,
    first: usize = 0,
    end: usize = 0,

    /// The first point of the next stretch and the one behind its last, or null: the stretch before it is read, and its memory let go where it lies on a disk.
    pub fn next(stretches: *Stretches) ?[2]usize {
        const result = &stretches.result;
        if (result.spool) |spool| spool.letGo(result.data[stretches.first * result.stride() .. stretches.end * result.stride()]);
        if (stretches.end == result.npoints) return null;
        stretches.first = stretches.end;
        stretches.end = @min(stretches.first + result.stretch(), result.npoints);
        return .{ stretches.first, stretches.end };
    }
};
