//! The thin factor of one circuit on its plan (`lanes.zig`) by one worker or
//! several: per iteration the slot values in and the factor out (`factor`),
//! a right-hand side in and the solution out (`solve`, `solveStep`). Each
//! worker eliminates its set of rows; the few rows above two sets wait
//! for both, and the backward sweep goes the other way. A row
//! does the same whoever does it, so the bits, the verdict and the growth
//! are the same for any number of workers, and one alone waits for nobody.
//! Cites: docs/DECISIONS.md SO5, SO9 and HF6.
//!
//! Contents:
//! - `pub fn Numeric(comptime width: comptime_int) type`: one circuit's factor on a plan.
//!     - `pub fn init(gpa: Allocator, plan: *const Plan(width)) Allocator.Error!Self`
//!     - `pub fn deinit(numeric: *Self, gpa: Allocator) void`
//!     - `pub fn factor(numeric: *Self, plan: *const Plan(width), values: []const f64, pivot_floor: f64, pool: ?*exec.Pool) bool`
//!     - `pub fn solve(numeric: *Self, plan: *const Plan(width), rhs: []f64, pool: ?*exec.Pool) void`
//!     - `pub fn solveStep(numeric: *Self, plan: *const Plan(width), residual: []const f64, places: []const u32, x: []f64, pool: ?*exec.Pool) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const Lanes = core.lanes.Lanes;
const lanes = @import("lanes.zig");
const kernel = @import("lane_kernel.zig");
const crews = @import("../held/crew.zig");
const Plan = lanes.Plan;
const Crew = crews.Crew;
const Worker = crews.Worker;

/// Bytes a vector of the planes is aligned to, and a worker's buffer apart from the next one's.
const alignment = exec.line_pair;

/// One circuit's factor on a `Plan(width)`, and the planes its solve uses:
/// one allocation, every group on a vector's boundary.
pub fn Numeric(comptime width: comptime_int) type {
    return struct {
        memory: []align(alignment) f64,
        /// L, the pivots' inverses and U, group by group.
        values: []align(64) f64,
        /// The unknowns by position while a solve runs.
        unknowns: []align(64) f64,
        /// Per unit of the plan one row's entries, `width` wide, `buffer` doubles apart: where a group is eliminated (rule O-NV).
        buffers: []f64,
        buffer: usize,
        /// Per unit what its last pass gathered, on lines of its own.
        gathered: []Gathered,
        /// The largest magnitude eliminated over the largest in A, of the last factor.
        growth: f64 = 0,
        team: Team,

        const Self = @This();
        const Wide = Lanes(f64, width);
        const Pass = kernel.Elimination(Wide);
        const Gathered = struct { pass: Pass align(exec.line_pair) };
        const alike: kernel.AlikeRows(Wide) = .{};
        const alone: kernel.AlikeRows(Lanes(f64, 1)) = .{};

        /// Allocates the planes of `plan`. Caller owns the result and must
        /// `deinit` it with `gpa`.
        pub fn init(gpa: Allocator, plan: *const Plan(width)) Allocator.Error!Self {
            const units = plan.shares.units;
            const line = alignment / @sizeOf(f64);
            const values = std.mem.alignForward(usize, plan.counts.values, line);
            const unknowns = std.mem.alignForward(usize, plan.counts.positions, line);
            const buffer = std.mem.alignForward(usize, @as(usize, plan.counts.widest_row) * width, line);
            const memory = try gpa.alignedAlloc(f64, .fromByteUnits(alignment), values + unknowns + units * buffer);
            errdefer gpa.free(memory);
            const gathered = try gpa.alloc(Gathered, units);
            errdefer gpa.free(gathered);
            return .{
                .memory = memory,
                .values = memory[0..values],
                .unknowns = @alignCast(memory[values..][0..unknowns]),
                .buffers = memory[values + unknowns ..],
                .buffer = buffer,
                .gathered = gathered,
                .team = .{ .crew = try .init(gpa, units) },
            };
        }

        /// Frees the planes with the `gpa` that `init` allocated them from.
        pub fn deinit(numeric: *Self, gpa: Allocator) void {
            numeric.team.crew.deinit(gpa);
            gpa.free(numeric.gathered);
            gpa.free(numeric.memory);
            numeric.* = undefined;
        }

        /// Factors the matrix whose slot values `values` holds, on the
        /// workers of `pool`, one a unit of the plan at most, or on this one alone without
        /// a pool. Returns false when a pivot is at or below `pivot_floor`, when it kept
        /// too little of its row's diagonal entry or the other way round
        /// (`digits_kept`), or when a pivot or an entry of L or U is not
        /// finite: the factor is then not to be used. Allocates nothing.
        /// Asserts that `values` holds every slot of the plan's pattern and
        /// that `numeric` was made for `plan`.
        pub fn factor(numeric: *Self, plan: *const Plan(width), values: []const f64, pivot_floor: f64, pool: ?*exec.Pool) bool {
            assert(values.len == plan.slot_count);
            assert(numeric.values.len >= plan.counts.values);
            assert(pivot_floor >= 0);
            const Run = struct {
                numeric: *Self,
                plan: *const Plan(width),
                values: []const f64,
                pivot_floor: f64,

                const Job = @This();
                const Own = struct { run: *const Job, pass: Pass, buffer: [*]f64 };

                fn work(run: *const Job, index: u32, _: u32) void {
                    const made = run.numeric;
                    var worker: Worker = .of(&made.team.crew, index);
                    var own: Own = .{ .run = run, .pass = .{ .floor = run.pivot_floor }, .buffer = made.buffers.ptr + index * made.buffer };
                    worker.walk(&run.plan.shares, .up, &own, eliminate);
                    made.gathered[index].pass = own.pass;
                    made.team.leave(&worker);
                }

                /// The groups of set `set`. What they read is factored already.
                fn eliminate(own: *Own, set: u32) void {
                    const laid = own.run.plan;
                    const from, const to = laid.marks[set..][0..2].*;
                    // Locals: what a loop that writes doubles reads through a pointer, it reads anew each time.
                    const plane: [*]f64 = own.run.numeric.values.ptr;
                    const slots = own.run.values.ptr;
                    const buffer = own.buffer;
                    var pass = own.pass;
                    var tape = laid.factor_tape.ptr + from.factor;
                    var stored = plane + from.value;
                    for (laid.groups[from.group..to.group]) |group| {
                        // The group's kind, and nothing of the values, decides the branch.
                        tape = if (group.lanes == 1)
                            pass.eliminate(alone, group.shape, tape, slots, plane, stored, buffer)
                        else
                            pass.eliminate(alike, group.shape, tape, slots, plane, stored, buffer);
                        stored += group.valueCount(width);
                    }
                    assert(tape == laid.factor_tape.ptr + to.factor);
                    own.pass = pass;
                }
            };
            const run: Run = .{ .numeric = numeric, .plan = plan, .values = values, .pivot_floor = pivot_floor };
            numeric.share(pool, &run, Run.work);
            var pass = numeric.gathered[0].pass;
            for (numeric.gathered[1..numeric.team.crew.size]) |other| pass.join(other.pass);
            numeric.growth = largestOf(Wide, pass.largest_factor) / largestOf(Wide, pass.largest_input);
            return !Wide.any(pass.bad);
        }

        /// Solves `A x = rhs` in place on the last factor, on workers as `factor`.
        /// Allocates nothing. Asserts that `rhs` holds one entry per unknown.
        pub fn solve(numeric: *Self, plan: *const Plan(width), rhs: []f64, pool: ?*exec.Pool) void {
            assert(rhs.len == plan.n);
            numeric.sweep(plan, @as([*]const f64, rhs.ptr), rhs, {}, pool);
        }

        /// `solve` of Newton's step where the matrix is part of a larger
        /// system: unknown `k`'s right-hand side is less `residual[places[k]]` and it
        /// is written to `x[places[k]]`, the rest of `x` left as it is. The bits are those of `solve`.
        pub fn solveStep(numeric: *Self, plan: *const Plan(width), residual: []const f64, places: []const u32, x: []f64, pool: ?*exec.Pool) void {
            assert(places.len == plan.n);
            assert(residual.len == x.len and x.len >= plan.n);
            numeric.sweep(plan, kernel.Residual{ .values = residual.ptr, .places = places.ptr }, x, places.ptr, pool);
        }

        // ---- private ----

        /// Both sweeps, `right` as `kernel.forward` takes it, unknown `k` into `x[k]` or, where `places` is a list, `x[places[k]]`.
        inline fn sweep(numeric: *Self, plan: *const Plan(width), right: anytype, x: []f64, places: anytype, pool: ?*exec.Pool) void {
            const Run = struct {
                numeric: *Self,
                plan: *const Plan(width),
                right: @TypeOf(right),
                x: [*]f64,
                places: @TypeOf(places),

                const Job = @This();

                fn work(run: *const Job, index: u32, _: u32) void {
                    var worker: Worker = .of(&run.numeric.team.crew, index);
                    worker.walk(&run.plan.shares, .up, run, forward);
                    worker.walk(&run.plan.shares, .down, run, backward);
                    run.numeric.team.leave(&worker);
                }

                fn forward(run: *const Job, set: u32) void {
                    const laid = run.plan;
                    const from, const to = laid.marks[set..][0..2].*;
                    const unknowns = run.numeric.unknowns.ptr;
                    const right_hand = run.right;
                    var reads: [*]const u32 = laid.forward_tape.ptr + from.forward;
                    var stored: [*]const f64 = run.numeric.values.ptr + from.value;
                    var own: [*]f64 = unknowns + from.position;
                    for (laid.groups[from.group..to.group]) |group| {
                        if (group.lanes == 1) kernel.forward(alone, group.shape, reads, stored, right_hand, unknowns, own) else kernel.forward(alike, group.shape, reads, stored, right_hand, unknowns, own);
                        reads += (1 + group.shape.lower) * group.lanes;
                        stored += group.valueCount(width);
                        own += width;
                    }
                }

                /// From the last group to the first, then the set's unknowns to their places. The top starts
                /// once every forward sweep is done, so nobody reads the right-hand side any more.
                fn backward(run: *const Job, set: u32) void {
                    const laid = run.plan;
                    const from, const to = laid.marks[set..][0..2].*;
                    const unknowns = run.numeric.unknowns.ptr;
                    var reads: [*]const u32 = laid.backward_tape.ptr + to.backward;
                    var stored: [*]const f64 = run.numeric.values.ptr + to.value;
                    var own: [*]f64 = unknowns + to.position;
                    var index = to.group;
                    while (index > from.group) {
                        index -= 1;
                        const group = laid.groups[index];
                        stored -= group.valueCount(width);
                        own -= width;
                        if (group.lanes == 1) kernel.backward(alone, group.shape, reads, stored, unknowns, own) else kernel.backward(alike, group.shape, reads, stored, unknowns, own);
                        reads += group.shape.upper * group.lanes;
                    }
                    const x_of = run.x;
                    const places_of = run.places;
                    const first, const past = laid.column_starts[set..][0..2].*;
                    for (laid.columns[first..past], laid.positions[first..past]) |column, position| {
                        x_of[if (@TypeOf(places) == void) column else places_of[column]] = unknowns[position];
                    }
                }
            };
            assert(numeric.unknowns.len >= plan.counts.positions);
            const run: Run = .{ .numeric = numeric, .plan = plan, .right = right, .x = x.ptr, .places = places };
            numeric.share(pool, &run, Run.work);
        }

        /// Runs `work` on the crew: as many workers of `pool` as there are units. Those who would have to sleep to
        /// wait for each other cost more than they save, so then, or without a pool, this one alone.
        fn share(numeric: *Self, pool: ?*exec.Pool, run: anytype, comptime work: anytype) void {
            const team = &numeric.team;
            const workers = if (pool) |some| if (some.awake()) some.workerCount() else 1 else 1;
            const size: u32 = @intCast(@min(numeric.gathered.len, workers));
            if (size == 1) {
                if (team.crew.size != 1) team.crew.size = 1;
                return work(run, 0, 0);
            }
            team.crew.begin(pool.?, size);
            pool.?.run(size, run, work);
            team.crew.end(&team.last);
        }
    };
}

// ---- private ----

/// What a crew writes at every run, on lines of its own: the factor lies in a record that every worker reads.
const Team = struct {
    crew: Crew align(exec.line_pair),
    /// Worker 0 at the end of the last run, which has counted as far as each. It lies here and not in
    /// the run's context, which the pool hands on as constant: an optimised caller reads that as it was.
    last: Worker = undefined,

    /// A worker's end of a run. One alone has counted for nobody and writes nothing.
    fn leave(team: *Team, worker: *const Worker) void {
        if (worker.index == 0 and team.crew.size > 1) team.last = worker.*;
    }

    comptime {
        std.debug.assert(@sizeOf(Team) % exec.line_pair == 0);
    }
};

/// The largest lane of `v`.
fn largestOf(comptime F: type, v: F.V) f64 {
    return if (F.width == 1) v else @reduce(.Max, v);
}
