//! The dense-front kernel: a run of one supernode's L columns and the
//! values they multiply in; the target's entries, less the run's products,
//! out. A supernode's columns are a dense lower triangle (the steps of the
//! supernode below each column's own) over a dense rectangle (the rows
//! below the supernode, which every column shares, in one order), stored
//! column after column in the factor's L plane. The kernel takes the
//! triangle as a triangular solve, which yields the run's values, then the
//! rectangle row by row, each row's subtractions in step order: so each
//! entry receives the same subtractions in the same order as a walk over
//! the columns one at a time, and the result is bitwise the column walk's.
//! Generic over the element (real or complex) and the lane family, so the
//! width-1 instantiation is the scalar oracle of every wider one; one lane
//! at width 1 takes four rows at a time as one vector, which changes no
//! bit since rows are independent. `Kernel` names the implementations the
//! brief registers: native f64, single precision for factors used only as
//! preconditioners (precision role `preconditioner`, never `answer`), and
//! the exact product of B3, a known gap.
//! Cites: ESpice `main` `src/solver/lu_panel.zig` (`panelRun`, `panelRows`:
//! a run subtracts per row in step order, bitwise the column loop) at
//! 9578555; Demmel, Eisenstat, Gilbert, Li and Liu, SIAM J. Matrix Anal.
//! Appl. 20(3), 1999 (supernode-column updates); build brief 2.5 ("Narrow
//! precision", items 3 and 5) and 4.6 ("Dense-front kernel").
//!
//! Contents:
//! - `pub const Kernel = enum(u8)`: the implementations.
//!     - `pub fn precision(kernel: Kernel) ?core.precision.Precision`
//! - `pub const wide_supernode: u32`: the widest supernode from which the host replays by runs.
//! - `pub const Run = struct`: where one run lies in the factor's tables.
//! - `pub fn subtract(comptime E: type, tables: anytype, planes: anytype, values: anytype, run: Run, lane_count: usize, first: usize) void`
//! - `pub fn exactProduct(a: []const f64, b: []const f64, c: []f64, rows: usize, inner: usize, columns: usize) error{NotBuilt}!void`
//! - `pub fn tileWidth(comptime T: type) comptime_int`: the target's widest vector of `T`, a tile's width.
//! - `pub const tile_rows`: the rows of a tile's rectangle held in registers.
//! - `pub fn tileRectangle(comptime T: type, comptime width: comptime_int, comptime masked: bool, work: []T, lower: []const T, rows: []const u32, bases: []const usize, xs: []const @Vector(width, T), masks: []const @Int(.unsigned, width)) void`
//! - `pub inline fn subtractMasked(comptime T: type, comptime width: comptime_int, comptime masked: bool, row: @Vector(width, T), l: T, x: @Vector(width, T), mask: @Int(.unsigned, width)) @Vector(width, T)`

const std = @import("std");
const builtin = @import("builtin");
const assert = std.debug.assert;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const Lanes = core.lanes.Lanes;
const element = @import("element.zig");

/// The implementations of the dense-front kernel. A factor's kernel is a
/// placement choice: it moves a result by rounding at most, and only the
/// native one may produce an answer.
pub const Kernel = enum(u8) {
    /// Native f64: the reference, bitwise the column walk.
    native,
    /// f32 values, for a factor used only as a preconditioner.
    single,
    /// Exact products of f64 values on integer tensor cores (B3, the Ozaki
    /// scheme): for FP64-poor cards only. Known gap `exact_product_front`.
    exact_product,

    /// The float format a kernel's factor holds, or null for one not built.
    pub fn precision(kernel: Kernel) ?core.precision.Precision {
        return switch (kernel) {
            .native => .double,
            .single => .single,
            .exact_product => null,
        };
    }
};

/// One run: steps `first_step .. first_step + length` of the supernode
/// whose last step is `last_step`, applied to one target. Their values
/// (the target's U entries at those steps) go to `values` from entry
/// `value_entry` on, and are read back from there.
pub const Run = struct {
    first_step: u32,
    length: u32,
    last_step: u32,
    value_entry: u32,
};

/// The widest supernode from which the host replays a structure by runs
/// through this kernel rather than by columns: below it the staging costs
/// more than the runs save (measured on the bench host, one thread: a
/// widest supernode of 9 ran 0.90x the column walk, 27 ran 1.02x, 89 and
/// 105 ran 1.5x at one lane).
pub const wide_supernode: u32 = chunk_steps;

/// Rows of a tile's rectangle held in registers across the steps of a run:
/// eight accumulators, the run's values and a product fill sixteen of the
/// 32 vector registers of AVX-512 and half of AVX's sixteen at width 4.
pub const tile_rows = 8;

/// Steps of a run whose values and offsets stay in registers across the rows.
const chunk_steps = 16;

/// Applies `run` to the target held in `planes.work` (lanes `first ..
/// first + width` of a batch of `lane_count`): for each step `k` of the run,
/// in order, its value `x_k` is the work entry at `k`, which is cleared and
/// written to `values` (when `values` is not void, as a factor's U does;
/// a solve keeps it in the work plane), and the block rows below `k` lose
/// `L(row, k) x_k`; then each row below the supernode loses
/// `L(row, k) x_k` for every step of the run, in step order. `tables`
/// holds the factor's `lower_starts` and `lower_steps`, `planes` its
/// `lower` and `work`. Bitwise the column walk over the same steps.
/// Asserts that the run lies inside its supernode.
pub inline fn subtract(comptime E: type, tables: anytype, planes: anytype, values: anytype, run: Run, lane_count: usize, first: usize) void {
    const F = E.Lane;
    assert(run.length >= 1);
    assert(run.first_step + run.length - 1 <= run.last_step);
    const keeps_values = @TypeOf(values) != void;
    const work = planes.work;
    const lower = planes.lower;
    const last: usize = run.last_step;

    // A run of one step is the column walk itself: no row is reused.
    if (run.length == 1) {
        const step: usize = run.first_step;
        const at = laneIndex(step, first, lane_count);
        const x = E.load(work, at);
        if (keeps_values) {
            E.store(work, at, E.zero());
            E.store(values, laneIndex(run.value_entry, first, lane_count), x);
        }
        for (tables.lower_starts[step]..tables.lower_starts[step + 1]) |below| {
            const target = laneIndex(@as(usize, tables.lower_steps[below]), first, lane_count);
            E.store(work, target, E.sub(E.load(work, target), E.mul(E.load(lower, laneIndex(below, first, lane_count)), x)));
        }
        return;
    }

    // The triangle: each step's value, then the block rows below it.
    for (0..run.length) |offset| {
        const step = run.first_step + offset;
        const at = laneIndex(step, first, lane_count);
        const x = E.load(work, at);
        if (keeps_values) {
            E.store(work, at, E.zero());
            E.store(values, laneIndex(run.value_entry + offset, first, lane_count), x);
        }
        const column = tables.lower_starts[step];
        for (0..last - step) |below| {
            const target = laneIndex(step + 1 + below, first, lane_count);
            E.store(work, target, E.sub(E.load(work, target), E.mul(E.load(lower, laneIndex(column + below, first, lane_count)), x)));
        }
    }

    // The rectangle, row by row, a chunk of the run at a time: each row in a
    // register across the chunk, the chunk's values and column offsets in
    // registers across the rows. Chunk after chunk keeps each row's
    // subtractions in step order.
    const rows = tables.lower_steps[tables.lower_starts[last]..tables.lower_starts[last + 1]];
    var done: u32 = 0;
    while (done < run.length) {
        const count = @min(chunk_steps, run.length - done);
        var bases: [chunk_steps]usize = undefined;
        var xs: [chunk_steps]E.V = undefined;
        for (bases[0..count], xs[0..count], 0..) |*base, *x, offset| {
            const step = run.first_step + done + offset;
            base.* = tables.lower_starts[step] + (last - step);
            x.* = if (keeps_values) E.load(values, laneIndex(run.value_entry + done + offset, first, lane_count)) else E.load(work, laneIndex(step, first, lane_count));
        }
        if (comptime F.width == 1 and E.kind == .real) if (lane_count == 1) {
            rectangleRows(Lanes(F.Scalar, 4), planes, rows, bases[0..count], xs[0..count]);
            done += count;
            continue;
        };
        for (rows, 0..) |row, index| {
            const target = laneIndex(row, first, lane_count);
            var accumulated = E.load(work, target);
            for (bases[0..count], xs[0..count]) |base, x| {
                accumulated = E.sub(accumulated, E.mul(E.load(lower, laneIndex(base + index, first, lane_count)), x));
            }
            E.store(work, target, accumulated);
        }
        done += count;
    }
}

/// The exact-product kernel of B3: `c = a b` for row-major `a` (rows by
/// inner) and `b` (inner by columns), every product formed exactly and the
/// sum rounded once. Not built: fails with `error.NotBuilt` (known gap
/// `exact_product_front`, docs/TESTING.md). Asserts the shapes.
pub fn exactProduct(a: []const f64, b: []const f64, c: []f64, rows: usize, inner: usize, columns: usize) error{NotBuilt}!void {
    assert(a.len == rows * inner);
    assert(b.len == inner * columns);
    assert(c.len == rows * columns);
    return error.NotBuilt;
}

/// The lanes of `T` in the target's widest vector register: a tile's
/// width (the target columns a supernode-panel update carries at once),
/// chosen at compile time per target and never per call: 8 doubles under
/// AVX-512, 4 under AVX, 2 under SSE2 or NEON, otherwise 1. The 512-bit
/// width is taken from `avx512f` itself, not from the vector length LLVM
/// prefers (`prefer-256-bit`), which a supernode-panel update does not
/// suffer from: its loop body is multiplies and masked subtractions.
pub fn tileWidth(comptime T: type) comptime_int {
    const cpu = builtin.cpu;
    const bits: comptime_int = if (cpu.arch.isX86())
        (if (cpu.has(.x86, .avx512f)) 512 else if (cpu.has(.x86, .avx)) 256 else if (cpu.has(.x86, .sse2)) 128 else 0)
    else if (cpu.arch.isAARCH64()) 128 else 0;
    return @max(1, bits / @bitSizeOf(T));
}

/// The rectangle of a tile: `width` target columns of each row of `rows`
/// lie adjacent in `work` (row `r` at `r * width`); for each staged step
/// `s` in order, every row loses `L(row, s) x_s` in the columns
/// `masks[s]` names, `L` of row `i` at `lower[bases[s] + i]`. The rows go
/// `tile_rows` at a time, held in registers across the steps (a register
/// block of `tile_rows` by `width`), so each entry receives its
/// subtractions in step order, each a rounded product then a rounded
/// difference, never fused: bitwise the column walk. `masked` false
/// promises every mask full. Asserts that the staged lists agree.
pub fn tileRectangle(comptime T: type, comptime width: comptime_int, comptime masked: bool, work: []T, lower: []const T, rows: []const u32, bases: []const usize, xs: []const @Vector(width, T), masks: []const @Int(.unsigned, width)) void {
    assert(bases.len == xs.len);
    assert(masks.len == xs.len);
    var index: usize = 0;
    while (index + tile_rows <= rows.len) : (index += tile_rows) {
        var accumulated: [tile_rows]@Vector(width, T) = undefined;
        inline for (0..tile_rows) |row| accumulated[row] = work[@as(usize, rows[index + row]) * width ..][0..width].*;
        for (bases, xs, masks) |base, x, mask| {
            const column = lower[base + index ..][0..tile_rows];
            inline for (0..tile_rows) |row| accumulated[row] = subtractMasked(T, width, masked, accumulated[row], column[row], x, mask);
        }
        inline for (0..tile_rows) |row| work[@as(usize, rows[index + row]) * width ..][0..width].* = accumulated[row];
    }
    while (index < rows.len) : (index += 1) {
        const at = @as(usize, rows[index]) * width;
        var accumulated: @Vector(width, T) = work[at..][0..width].*;
        for (bases, xs, masks) |base, x, mask| accumulated = subtractMasked(T, width, masked, accumulated, lower[base + index], x, mask);
        work[at..][0..width].* = accumulated;
    }
}

/// `row - l x` in the columns `mask` names and `row` in the others (in
/// every column when `masked` is false): a rounded product, then a
/// rounded difference, never one fused operation.
pub inline fn subtractMasked(comptime T: type, comptime width: comptime_int, comptime masked: bool, row: @Vector(width, T), l: T, x: @Vector(width, T), mask: @Int(.unsigned, width)) @Vector(width, T) {
    const product = @as(@Vector(width, T), @splat(l)) * x;
    // A zero taken away keeps every bit. A select of the difference instead ends as a masked store, microcode on AVX2.
    return row - if (masked) @select(T, @as(@Vector(width, bool), @bitCast(mask)), product, @as(@Vector(width, T), @splat(0))) else product;
}

comptime {
    assert(core.precision.allowed(.answer, Kernel.native.precision().?));
    assert(!core.precision.allowed(.answer, Kernel.single.precision().?));
    assert(core.precision.allowed(.preconditioner, Kernel.single.precision().?));
}

// ---- private ----

/// The rectangle of one real lane, `R.width` rows at a time as one vector
/// (the rows of one column are adjacent in the L plane), then row by row:
/// `bases[t]` is where step `t`'s rows start, `xs[t]` its value.
fn rectangleRows(comptime R: type, planes: anytype, rows: []const u32, bases: []const usize, xs: []const R.Scalar) void {
    assert(bases.len == xs.len);
    const width = R.width;
    const work = planes.work;
    var index: usize = 0;
    while (index + width <= rows.len) : (index += width) {
        var accumulated: R.V = undefined;
        inline for (0..width) |row| accumulated[row] = work[rows[index + row]];
        for (bases, xs) |base, x| accumulated -= R.load(planes.lower, base + index) * R.splat(x);
        inline for (0..width) |row| work[rows[index + row]] = accumulated[row];
    }
    while (index < rows.len) : (index += 1) {
        var accumulated = work[rows[index]];
        for (bases, xs) |base, x| accumulated -= planes.lower[base + index] * x;
        work[rows[index]] = accumulated;
    }
}
