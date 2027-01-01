//! What a card does with a window of time steps: the kernels of a round, each
//! one body for the card and the host (`exec.group`), over the planes of one
//! `View`. A round assembles every step at its iterate, solves them all at
//! once by GMRES behind a held inverse and each row's own diagonal, and moves
//! the iterates; a chain through time is a run of `lanes_max` threads, a step
//! each, that adds up by doubling. What the host decides comes down in one
//! `Round`, and what it asks comes back in it.
//! Cites: `research/campaign/card/core/README.md` (the method, its counts);
//! `research/campaign/card/kernel/loop.cu`; ngspice `cktterr.c`, `niconv.c`.
//!
//! Contents:
//! - `pub const Rows`, `Entries`, `System`, `Weigh`, `Dots`, `Update`, `Right`, `Held`, `Correct`, `Apply`, `Solution`, `Close`, `Leaps`, `Sites`, `Place`, `Show`, `Behind`, `Publish`: the kernels, in the order of a round.
//! - `pub const all`: every one of them.
//!
//! `count` names the rows of a chain that is not over the unknowns (`Chain`).

const std = @import("std");
const exec = @import("exec");
const layout = @import("view.zig");
const group = exec.group;
const Global = exec.device.Global;
const Pointer = group.Pointer;
const At = group.At;
const View = layout.View;
const Call = layout.Call;
const lanes_max = layout.lanes_max;
const parts = layout.parts;
const piece_lanes = layout.piece_lanes;
const group_rows = layout.group_rows;

/// The rows' static currents and charges at the iterate.
pub const Rows = group.Elements("window_rows", Call, group.size, struct {
    fn body(args: *const Call, element: usize) void {
        const view = &args.view;
        const at = Cell.of(view, element, view.matrix_rows) orelse return;
        const slot = view.round[0].slot[at.lane];
        var static = pull(view, 0, at);
        var charge = pull(view, 1, at);
        for (view.entry_starts[at.row]..view.entry_starts[at.row + 1]) |p| {
            const x = view.x[@as(usize, view.entry_columns[p]) * view.slots + slot];
            static = @mulAdd(f64, view.entry_g[p], x, static);
            charge = @mulAdd(f64, view.entry_c[p], x, charge);
        }
        view.static[at.into] = static;
        view.charge[at.row * view.slots + slot] = charge;
    }
}.body);

/// The matrices' entries.
pub const Entries = group.Elements("window_entries", Call, group.size, struct {
    fn body(args: *const Call, element: usize) void {
        const view = &args.view;
        const at = Cell.of(view, element, view.entries) orelse return;
        const conducted = pull(view, 2, at);
        const g = @as(f32, @floatCast(view.entry_g[at.row])) + conducted;
        const c = @as(f32, @floatCast(view.entry_c[at.row])) + pull(view, 3, at);
        view.g[at.into] = g;
        view.c[at.into] = c;
        const sum = @mulAdd(f32, @floatCast(view.round[0].current[at.lane]), c, g);
        view.a[at.into] = sum;
        if (!(@abs(sum) < std.math.inf(f32) and @abs(conducted) < siemens_max)) group.raise(&view.round[0].worst[at.lane], std.math.inf(f64));
    }
}.body);

/// The rows' currents through time, and Newton's right side, each row over
/// its diagonal and its tolerance: a residual of one is one tolerance of Newton's test. How large a step's is goes to it and those behind it (`Weigh`).
pub const System = Chain("window_system", f64, struct {
    fn begin(args: *const Call, at: Cell) [2]f64 {
        return .{ args.view.charge[at.row * args.view.slots + args.view.round[0].slot[at.lane]], 0 };
    }
    fn end(args: *const Call, at: Cell, _: [2]f64, rate: f64, _: anytype) f64 {
        const view = &args.view;
        const own: f64 = view.a[@as(usize, view.diagonal[at.row]) * view.lanes + at.lane];
        const x = view.x[at.row * view.slots + view.round[0].slot[at.lane]];
        const scale: f32 = @floatCast(1 / (@abs(own) * (view.reltol * @abs(x) + view.vntol)));
        view.scale[at.into] = scale;
        view.pivot[at.into] = @floatCast(1 / own);
        const right = -(view.static[at.into] + rate) * scale;
        // A step that has run away, or is no number, here or in its matrix, says so, and makes the norm none.
        if (@abs(right) < number_max and view.round[0].worst[at.lane] == 0) {
            for (at.lane..view.round[0].live) |lane| group.raise(&view.round[0].size[lane], @as(f32, @floatCast(@abs(right))));
            return right;
        }
        group.raise(&view.round[0].worst[at.lane], std.math.inf(f64));
        return std.math.nan(f64);
    }
});

/// Each step's rows weighed by one over the largest residual up to it. A solve has one end for all steps: unweighed, what it leaves of the steps
/// far ahead, a thousandth of thousands of tolerances, may stand in the front's rows, where one is too much. By a step's own
/// residual alone one that follows a larger would weigh what that hands on over its own.
pub const Weigh = group.Elements("window_weigh", Call, group.size, struct {
    fn body(args: *const Call, element: usize) void {
        const view = &args.view;
        const at = Cell.of(view, element, view.unknowns) orelse return;
        const share = 1 / view.round[0].size[at.lane];
        view.scale[at.into] *= share;
        view.w[at.into] *= share;
    }
}.body);

/// `w` with each of the basis' first `index` vectors and with itself: a group for a vector and a part, added up in a tree.
pub const Dots = group.Kernel("window_dots", Call, void, [group.size]f64, group.size, .{struct {
    fn load(args: *const Call, at: At, _: *void, sums: Pointer([group.size]f64)) void {
        const view = &args.view;
        const size = @as(usize, view.unknowns) * view.lanes;
        const vector = at.group / parts;
        const part = at.group % parts;
        const from = if (vector < args.index) directionOf(view, view.v, vector) else view.w;
        var element = size * part / parts + at.thread;
        var sum: f64 = 0;
        while (element < size * (part + 1) / parts) : (element += group.size) sum = @mulAdd(f64, from[element], view.w[element], sum);
        sums[at.thread] = sum;
    }
}.load} ++ halvings() ++ .{struct {
    fn store(args: *const Call, at: At, _: *void, sums: Pointer([group.size]f64)) void {
        if (at.thread == 0) args.view.sums[at.group] = sums[0];
    }
}.store});

/// Vector `index` of the basis: `w` less its parts along the ones before, at
/// length one. One pass: on an f64 basis what is left of them is the square of the reduction, times its rounding. At `stage` 1 what is left goes back into `w` as it is, for a second.
pub const Update = group.Kernel("window_update", Call, void, [layout.basis_max + 1]f64, group.size, .{ struct {
    fn gather(args: *const Call, at: At, _: *void, along: Pointer([layout.basis_max + 1]f64)) void {
        if (at.thread > args.index) return;
        var sum: f64 = 0;
        for (0..parts) |part| sum += args.view.sums[at.thread * parts + part];
        along[at.thread] = sum;
    }
}.gather, struct {
    fn length(args: *const Call, at: At, _: *void, along: Pointer([layout.basis_max + 1]f64)) void {
        if (at.thread != 0) return;
        var left = along[args.index];
        for (0..args.index) |k| left -= along[k] * along[k];
        along[args.index] = if (left > 0) 1 / @sqrt(left) else 0;
    }
}.length, struct {
    fn store(args: *const Call, at: At, _: *void, along: Pointer([layout.basis_max + 1]f64)) void {
        const view = &args.view;
        const element = at.element();
        if (element >= @as(usize, view.unknowns) * view.lanes) return;
        var value = view.w[element];
        for (0..args.index) |k| value = @mulAdd(f64, -along[k], directionOf(view, view.v, k)[element], value);
        if (args.stage == 1) view.w[element] = value else directionOf(view, view.v, args.index)[element] = value * along[args.index];
    }
}.store });

/// The right side of a stage of the held solve: vector `index` unscaled, less what the step before, in the stage before, hands on.
pub const Right = group.Elements("window_right", Call, group.size, struct {
    fn body(args: *const Call, element: usize) void {
        const view = &args.view;
        const at = Cell.ofStage(args, element) orelse return;
        var right = @as(f32, @floatCast(directionOf(view, view.v, args.index)[at.into])) / view.scale[at.into];
        if (args.stage == 1) {
            const round = &view.round[0];
            const before: Cell = .{ .row = at.row, .lane = at.lane - 1, .into = at.into - 1 };
            right -= @as(f32, @floatCast(round.previous[at.lane] + round.slope[at.lane] * round.current[before.lane])) * productOf(view, view.c, directionOf(view, view.z, args.index), before);
        }
        view.right[at.into] = right;
    }
}.body);

/// One product of held inverse `held`, at the steps of a stage that are held to it: `index` 0 down (`D^-1 Y`), 1 up (`Y'`), 2 down
/// again: rows too long for one group from their parts, which 0 left behind the unknowns in `middle`.
pub const Held = group.Kernel("window_held", Call, Pieced, [group.size]f32, group.size, .{ struct {
    fn add(args: *const Call, at: At, own: *Pieced, sums: Pointer([group.size]f32)) void {
        const view = &args.view;
        // Never indexed by a number of the run: that puts the whole view on every thread's stack, in the card's DRAM.
        const product = if (args.index == 1) view.products[1] else view.products[0];
        const own_group = args.first + at.group;
        const index = product.groups[own_group] + at.thread / piece_lanes;
        own.lane = at.thread % piece_lanes * 2 + args.stage;
        own.count = 0;
        if (index >= product.groups[own_group + 1] or own.lane >= view.round[0].live or view.round[0].held[own.lane] != args.held) return;
        const piece = product.pieces[index];
        own.row = piece.row;
        own.count = piece.count;
        const from = (if (args.index == 0) view.right else view.middle) + (@as(usize, piece.upper) << 16) * view.lanes;
        var sum: f32 = 0;
        for (piece.from..piece.to) |p| sum = @mulAdd(f32, product.values[p], from[@as(usize, product.others[p]) * view.lanes + own.lane], sum);
        sums[at.thread] = sum;
    }
}.add, struct {
    fn join(args: *const Call, at: At, own: *Pieced, sums: Pointer([group.size]f32)) void {
        if (own.count == 0) return;
        const view = &args.view;
        var sum: f32 = 0;
        for (0..own.count) |k| sum += sums[at.thread + k * piece_lanes];
        const into = @as(usize, own.row) * view.lanes + own.lane;
        if (args.index == 1) view.guess[into] = sum else view.middle[into] = sum * view.held_pivot[@as(usize, args.held) * view.held_rows + own.row];
    }
}.join });

/// Direction `index` at the steps of a stage: the held solve's guess, corrected once by each row's own diagonal.
pub const Correct = group.Elements("window_correct", Call, group.size, struct {
    fn body(args: *const Call, element: usize) void {
        const view = &args.view;
        const at = Cell.ofStage(args, element) orelse return;
        const left = view.right[at.into] - productOf(view, view.a, view.guess, at);
        directionOf(view, view.z, args.index)[at.into] = @mulAdd(f32, left, view.pivot[at.into], view.guess[at.into]);
    }
}.body);

/// The whole window's matrix times direction `index`, scaled.
pub const Apply = Chain("window_apply", f32, struct {
    fn begin(args: *const Call, at: Cell) [2]f32 {
        return productsOf(&args.view, directionOf(&args.view, args.view.z, args.index), at);
    }
    fn end(args: *const Call, at: Cell, products: [2]f32, rate: f32, _: anytype) f32 {
        return (products[1] + rate) * args.view.scale[at.into];
    }
});

/// The update, from the `index` directions, how far it is in Newton's tolerances, and as much of it as a node moves at once.
pub const Solution = group.Elements("window_solution", Call, group.size, struct {
    fn body(args: *const Call, element: usize) void {
        const view = &args.view;
        const at = Cell.of(view, element, view.unknowns) orelse return;
        var sum: f64 = 0;
        for (0..args.index) |k| sum = @mulAdd(f64, view.round[0].solution[k], directionOf(view, view.z, k)[at.into], sum);
        const step: f32 = @floatCast(sum);
        const x = view.x[at.row * view.slots + view.round[0].slot[at.lane]];
        // Held after the test, which a step so long has failed.
        const stride: f32 = @floatCast(view.round[0].stride);
        view.dx[at.into] = @min(@max(step, -stride), stride);
        if (@abs(x) > view.loose_over) view.round[0].loose[at.lane] = 1;
        group.raise(&view.round[0].worst[at.lane], @abs(step) / (view.reltol * @max(@abs(x), @abs(x + step)) + view.vntol));
    }
}.body);

/// The iterates after the update, with the rows' charges and currents there, and what flows into the sources' nodes.
pub const Close = Chain("window_close", f64, struct {
    pub const count = "matrix_rows";
    fn begin(args: *const Call, at: Cell) [2]f64 {
        const view = &args.view;
        const products = productsOf(view, view.dx, at);
        return .{ view.charge[at.row * view.slots + view.round[0].slot[at.lane]] + products[0], products[1] };
    }
    fn end(args: *const Call, at: Cell, own: [2]f64, rate: f64, _: anytype) void {
        const view = &args.view;
        const pool = at.row * view.slots + view.round[0].slot[at.lane];
        view.charge[pool] = own[0];
        view.rate[pool] = rate;
        if (at.row < view.unknowns) {
            view.x[pool] += view.dx[at.into];
        } else {
            view.fed[at.into - @as(usize, view.unknowns) * view.lanes] = view.static[at.into] + own[1] + rate;
        }
    }
});

/// Whether a step leaps (`sweep.leaps`): some unknown goes further from the step before it than anything foretold.
pub const Leaps = group.Elements("window_leaps", Call, group.size, struct {
    fn body(args: *const Call, element: usize) void {
        const view = &args.view;
        const at = Cell.of(view, element, view.unknowns) orelse return;
        const round = &view.round[0];
        const pool = at.row * view.slots;
        const from = view.x[pool + round.before[0][at.lane]];
        const way = @abs(view.x[pool + round.slot[at.lane]] - from);
        if (way > @max(layout.leap, layout.sharper * @abs(from - view.x[pool + round.before[1][at.lane]]))) round.leaps[at.lane] = 1;
    }
}.body);

/// The charges that bound the steps, after the update, their currents, and ngspice's bound at either order (`cktterr.c`).
pub const Sites = Chain("window_sites", f64, struct {
    pub const count = "sites";
    fn begin(args: *const Call, at: Cell) [2]f64 {
        const view = &args.view;
        const rows = view.site_rows[at.row];
        const slot = view.round[0].slot[at.lane];
        if (at.row >= view.listed_sites) return .{ view.site_scale[at.row] * (view.x[@as(usize, rows[0]) * view.slots + slot] - view.x[@as(usize, rows[1]) * view.slots + slot]), 0 };
        const cells = view.site_cells[at.row];
        var charge: f64 = 0;
        if (at.row < view.transistor_sites) {
            const against = view.dx[@as(usize, rows[3]) * view.lanes + at.lane];
            charge = view.cells[@as(usize, cells[0]) * view.lanes + at.lane];
            inline for (0..3) |k| charge += view.partials[@as(usize, cells[k + 1]) * view.lanes + at.lane] * (view.dx[@as(usize, rows[k]) * view.lanes + at.lane] - against);
        } else for (cells[0]..cells[2]) |p| {
            const term = view.site_terms[p];
            const from = @as(usize, term.at & std.math.maxInt(u31)) * view.lanes + at.lane;
            const value = if (p < cells[1]) view.cells[from] else view.partials[from] * (view.dx[@as(usize, term.row) * view.lanes + at.lane] - view.dx[@as(usize, term.against) * view.lanes + at.lane]);
            charge += if (term.at >> 31 == 1) -value else value;
        }
        return .{ charge * view.site_scale[at.row], 0 };
    }
    fn end(args: *const Call, at: Cell, own: [2]f64, rate: f64, beside: anytype) void {
        const charge = own[0];
        const view = &args.view;
        const round = &view.round[0];
        const pool = at.row * view.slots;
        // A step before this one in the window is written by the thread beside: its value is read where they share it.
        var q: [4]f64 = .{ charge, undefined, undefined, undefined };
        inline for (1..4) |back| q[back] = if (at.lane >= back) beside.shared.charge[beside.thread - back] else view.site_charge[pool + round.before[back - 1][at.lane]];
        const rate_before = if (at.lane >= 1) beside.shared.sums[0][beside.thread - 1] else view.site_rate[pool + round.before[0][0]];
        view.site_charge[pool + round.slot[at.lane]] = charge;
        view.site_rate[pool + round.slot[at.lane]] = rate;
        const by_rate = view.abstol + view.reltol * @max(@abs(rate), @abs(rate_before));
        const by_charge = view.reltol * @max(@abs(q[0]), @abs(q[1]), view.chgtol) * round.per[0][at.lane];
        const tolerance = view.trtol * @max(by_rate, by_charge);
        var first: [3]f64 = undefined;
        inline for (0..3) |k| first[k] = (q[k] - q[k + 1]) * round.per[k][at.lane];
        const second = [2]f64{ (first[0] - first[1]) * round.per[3][at.lane], (first[1] - first[2]) * round.per[4][at.lane] };
        const third = (second[0] - second[1]) * round.per[5][at.lane];
        lowerRatio(&round.bound[0][at.lane], tolerance, @max(view.abstol, 0.5 * @abs(second[0])));
        lowerRatio(&round.bound[1][at.lane], tolerance, @max(view.abstol, 0.08333333333 * @abs(third)));
    }
});

/// The iterates of the next round. A step that moved stands at a weighted sum
/// of the planes as they were, whatever rule gave the weights, held to the
/// band of the sources widened to where the node last stood; a source's node at its value.
pub const Place = group.Kernel("window_place", Call, void, Pools, group.size, .{ struct {
    fn load(args: *const Call, at: At, _: *void, pools: Pointer(Pools)) void {
        const view = &args.view;
        const row = at.element() / lanes_max;
        var slot = at.thread % lanes_max;
        if (row < view.unknowns) while (slot < view.slots) : (slot += lanes_max) {
            pools[at.thread / lanes_max][slot] = view.x[row * view.slots + slot];
        };
    }
}.load, struct {
    fn store(args: *const Call, at: At, _: *void, pools: Pointer(Pools)) void {
        const view = &args.view;
        const round = &view.round[0];
        const cell = Cell.of(view, at.element(), view.rows - 1) orelse return;
        const into = &view.x[cell.row * view.slots + round.slot[cell.lane]];
        if (cell.row >= view.unknowns) {
            into.* = view.source_x[(cell.row - view.unknowns) * view.lanes + cell.lane];
        } else if (round.moves[cell.lane] > 0) {
            const x = &pools[at.thread / lanes_max];
            var sum: f64 = 0;
            // A plane of no weight counts for nothing whatever it holds: a step that was lost leaves no numbers there.
            for (0..view.slots) |slot| sum += if (round.weights[cell.lane][slot] == 0) 0 else round.weights[cell.lane][slot] * x[slot];
            const settled = x[round.settled];
            // A step that goes on from its own iterate may pass the band, as a node between two transistors does, by no more than twice what a node moves at once.
            const past = if (round.moves[cell.lane] == 2) 2 * round.stride else 0;
            into.* = if (cell.lane == 0) sum else @min(@max(sum, @min(round.band[0] - past, settled)), @max(round.band[1] + past, settled));
        }
    }
}.store });

/// The planes of the unknowns that devices of the host read.
pub const Show = group.Elements("window_show", Call, group.size, struct {
    fn body(args: *const Call, element: usize) void {
        const view = &args.view;
        const row = element / view.slots;
        if (row < view.shown_rows) view.shown[element] = view.x[@as(usize, view.shown_of[row]) * view.slots + element % view.slots];
    }
}.body);

/// What the past gives of the rows' rates at step `index`, where the step before it is published, as `Chain` begins from it. In the static
/// currents' place, which a round is done with here.
pub const Behind = group.Elements("window_behind", Call, group.size, struct {
    fn body(args: *const Call, element: usize) void {
        const view = &args.view;
        if (element >= view.matrix_rows) return;
        const round = &view.round[0];
        const pool = element * view.slots + round.before[0][args.index];
        view.static[element] = @mulAdd(f64, round.previous[args.index], view.charge[pool], round.slope[args.index] * view.rate[pool]);
    }
}.body);

/// The unknowns of the `index` steps just published, step after step.
pub const Publish = group.Elements("window_publish", Call, group.size, struct {
    fn body(args: *const Call, element: usize) void {
        const view = &args.view;
        const step = element / view.unknowns;
        if (step < args.index) view.out[element] = view.x[element % view.unknowns * view.slots + view.round[0].published[step]];
    }
}.body);

/// Every kernel of this file.
pub const all = [_]type{ Rows, Entries, System, Weigh, Dots, Update, Right, Held, Correct, Apply, Solution, Close, Leaps, Sites, Place, Show, Behind, Publish };

/// The largest residual, in tolerances, that is a number: far over any iterate's, and under what an f32 holds.
const number_max = 1e30;
/// The most the devices at an entry conduct, in siemens, in a step that is a number: a millionth of an ohm, far under any transistor's. A far step whose diode was guessed volts too high had 1e23, which times a
/// direction leaves an f32 and takes the steps before it along. From 1e5 to 1e10 the steps are the same; at 1e3 a step that truly passes it on its way is lost.
const siemens_max = 1e6;

/// What a thread of `Held` keeps: its step, and the row it sums the pieces of, if it does.
const Pieced = struct { lane: usize, row: u32, count: u32 };

/// The pools of a group's rows as they were.
const Pools = [group_rows][layout.slots_max]f64;

/// A row (an entry, a site) and a step of it, and where the two lie in a plane: what one thread computes.
const Cell = struct {
    row: usize,
    lane: usize,
    into: usize,

    /// Null past `count` rows or the steps there are.
    inline fn of(view: *const View, element: usize, count: u32) ?Cell {
        const row = element / lanes_max;
        const lane = element % lanes_max;
        return if (row < count and lane < view.round[0].live) .{ .row = row, .lane = lane, .into = row * view.lanes + lane } else null;
    }

    /// The same for an unknown where the threads take the steps of one stage.
    inline fn ofStage(args: *const Call, element: usize) ?Cell {
        const row = element / piece_lanes;
        return of(&args.view, row * lanes_max + element % piece_lanes * 2 + args.stage, args.view.unknowns);
    }
};

comptime {
    if (exec.device.is_device) for (all) |K| exec.device.exportKernel(K);
}

// ---- private ----

/// The kernel `given` over chains through time, a row's or a site's
/// (`body.count`): `body.begin` gives a step its charge and what `body.end` wants beside it; its current,
/// `current q + previous q' + slope i'` with `q'` and `i'` the step's before,
/// is added up by doubling, each thread holding the sum over 1, 2, 4, ...
/// steps back; `body.end` takes all three. Without `count` the rows are the unknowns' and `end` gives `w`, zero past the
/// window's end. In f64 the first step starts from the published one; the f32 chain, a direction's, from nothing.
fn Chain(comptime given: [:0]const u8, comptime T: type, comptime body: type) type {
    const Own = struct { cell: ?Cell, begun: [2]T, sum: T, turn: T };
    const Shared = struct { charge: [group.size]T, sums: [2][group.size]T, turns: [2][group.size]T };
    const steps = struct {
        fn load(args: *const Call, at: At, own: *Own, shared: Pointer(Shared)) void {
            own.cell = Cell.of(&args.view, at.element(), if (@hasDecl(body, "count")) @field(args.view, body.count) else args.view.unknowns);
            own.begun = if (own.cell) |cell| body.begin(args, cell) else .{ 0, 0 };
            shared.charge[at.thread] = own.begun[0];
        }

        fn join(args: *const Call, at: At, own: *Own, shared: Pointer(Shared)) void {
            const view = &args.view;
            const round = &view.round[0];
            const lane = at.thread % lanes_max;
            var before: T = 0;
            var rate: T = 0;
            if (lane > 0) before = shared.charge[at.thread - 1] else if (T == f64) if (own.cell) |cell| {
                const of_sites = @hasDecl(body, "count") and std.mem.eql(u8, body.count, "sites");
                const pool = cell.row * view.slots + round.before[0][0];
                before = (if (of_sites) view.site_charge else view.charge)[pool];
                rate = (if (of_sites) view.site_rate else view.rate)[pool];
            };
            own.turn = @floatCast(round.slope[lane]);
            own.sum = @mulAdd(T, @floatCast(round.current[lane]), own.begun[0], @mulAdd(T, @floatCast(round.previous[lane]), before, own.turn * rate));
            if (lane == 0) own.turn = 0;
            shared.sums[0][at.thread] = own.sum;
            shared.turns[0][at.thread] = own.turn;
        }

        fn double(comptime back: u32, comptime side: u1) fn (*const Call, At, *Own, Pointer(Shared)) void {
            return struct {
                fn phase(_: *const Call, at: At, own: *Own, shared: Pointer(Shared)) void {
                    if (at.thread % lanes_max >= back) {
                        own.sum = @mulAdd(T, own.turn, shared.sums[side][at.thread - back], own.sum);
                        own.turn *= shared.turns[side][at.thread - back];
                    }
                    shared.sums[side ^ 1][at.thread] = own.sum;
                    shared.turns[side ^ 1][at.thread] = own.turn;
                }
            }.phase;
        }

        fn store(args: *const Call, at: At, own: *Own, shared: Pointer(Shared)) void {
            const view = &args.view;
            const beside = .{ .shared = shared, .thread = at.thread };
            if (@hasDecl(body, "count")) {
                if (own.cell) |cell| body.end(args, cell, own.begun, own.sum, beside);
                return;
            }
            const row = at.element() / lanes_max;
            const lane = at.thread % lanes_max;
            if (row < view.unknowns and lane < view.lanes) view.w[row * view.lanes + lane] = if (own.cell) |cell| body.end(args, cell, own.begun, own.sum, beside) else 0;
        }
    };
    comptime std.debug.assert(lanes_max == 16); // four doublings, which leave the sums on side 0
    return group.Kernel(given, Call, Own, Shared, group.size, .{ steps.load, steps.join, steps.double(1, 0), steps.double(2, 1), steps.double(4, 0), steps.double(8, 1), steps.store });
}

/// The phases that add a group's sums up into its first thread's, two halves at a time.
fn halvings() [8]fn (*const Call, At, *void, Pointer([group.size]f64)) void {
    comptime std.debug.assert(group.size == 256);
    var phases: [8]fn (*const Call, At, *void, Pointer([group.size]f64)) void = undefined;
    for (&phases, 0..) |*phase, k| phase.* = struct {
        fn half(_: *const Call, at: At, _: *void, sums: Pointer([group.size]f64)) void {
            const width = group.size >> k + 1;
            if (at.thread < width) sums[at.thread] += sums[at.thread + width];
        }
    }.half;
    return phases;
}

/// Vector `index` of a basis: a row for each of `x`.
inline fn directionOf(view: *const View, vectors: anytype, index: usize) @TypeOf(vectors) {
    return vectors + index * view.rows * view.lanes;
}

/// The cells (of lists 0 and 1) or partials that destination `at` of list `which` sums, in their order, each with its sign.
inline fn pull(view: *const View, comptime which: usize, at: Cell) if (which < 2) f64 else f32 {
    const cells = if (which < 2) view.cells else view.partials;
    var sum: if (which < 2) f64 else f32 = 0;
    for (view.starts[which][at.row]..view.starts[which][at.row + 1]) |p| {
        const term = view.terms[which][p];
        const value = cells[@as(usize, term & std.math.maxInt(u31)) * view.lanes + at.lane];
        sum += if (term >> 31 == 1) -value else value;
    }
    return sum;
}

/// Row `at` of `matrix` times `vector`.
inline fn productOf(view: *const View, matrix: Global(f32), vector: Global(f32), at: Cell) f32 {
    var sum: f32 = 0;
    for (view.entry_starts[at.row]..view.entry_starts[at.row + 1]) |p| {
        sum = @mulAdd(f32, matrix[p * view.lanes + at.lane], vector[@as(usize, view.entry_columns[p]) * view.lanes + at.lane], sum);
    }
    return sum;
}

/// Row `at` of `C` and of `G` times `vector`, in one pass.
inline fn productsOf(view: *const View, vector: Global(f32), at: Cell) [2]f32 {
    var sums: [2]f32 = .{ 0, 0 };
    for (view.entry_starts[at.row]..view.entry_starts[at.row + 1]) |p| {
        const value = vector[@as(usize, view.entry_columns[p]) * view.lanes + at.lane];
        sums[0] = @mulAdd(f32, view.c[p * view.lanes + at.lane], value, sums[0]);
        sums[1] = @mulAdd(f32, view.g[p * view.lanes + at.lane], value, sums[1]);
    }
    return sums;
}

/// Lowers `cell` to `over / under`. Most are far above it, which single
/// precision tells: a card divides doubles in some twenty operations.
inline fn lowerRatio(cell: anytype, over: f64, under: f64) void {
    const about = @as(f32, @floatCast(over)) / @as(f32, @floatCast(under));
    if (about > @as(f32, @floatCast(cell.*)) * 1.0001) return;
    group.lower(cell, over / under);
}
