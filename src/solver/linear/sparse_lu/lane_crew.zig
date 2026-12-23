//! The thin factor of one circuit by several workers: a plan laid out for
//! them (`lanes.Plan.of`) once; per iteration the slot values in and
//! the factor out (`factor`), a right-hand side in and the solution out
//! (`solve`). Each worker eliminates its part of the rows; the few rows
//! above two parts wait for both, and the backward sweep goes the other
//! way. Every row does what it does alone on one worker (`lanes.zig`), so
//! the bits, the verdict and the growth are the same for any number of them.
//! Cites: docs/DECISIONS.md SO9 and HF6.
//!
//! Contents:
//! - `pub const Right`: where a right-hand side lies (`lane_kernel.zig`).
//! - `pub fn Numeric(comptime width: comptime_int) type`: one circuit's factor on a shared plan.
//!     - `pub fn init(gpa: Allocator, plan: *const Plan(width)) Allocator.Error!Self`
//!     - `pub fn deinit(numeric: *Self, gpa: Allocator) void`
//!     - `pub fn factor(numeric: *Self, plan: *const Plan(width), values: []const f64, pivot_floor: f64, pool: *exec.Pool) bool`
//!     - `pub fn solve(numeric: *Self, plan: *const Plan(width), right: kernel.Right, x: []f64, pool: *exec.Pool) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const lanes = @import("lanes.zig");
const kernel = @import("lane_kernel.zig");
const lane_cut = @import("lane_cut.zig");
const Plan = lanes.Plan;
const Crew = lane_cut.Crew;
const Worker = lane_cut.Worker;

/// Where a right-hand side lies.
pub const Right = kernel.Right;

/// One circuit's factor on a `Plan(width)` for several workers.
pub fn Numeric(comptime width: comptime_int) type {
    return struct {
        /// The planes, laid out as the plan says.
        rows: lanes.Numeric(width),
        crew: Crew,
        /// Worker 0 at the end of the last run, which has counted as far as each. It lies here and not in
        /// the run's context, which the pool hands on as constant: an optimised caller reads that as it was.
        last: Worker = undefined,
        /// Per unit what its passes gathered.
        gathered: []Pass,
        /// Per unit one row's entries, `width` wide, on lines of its own (rule O-NV).
        buffers: []align(exec.line_pair) f64,
        buffer: usize,

        const Self = @This();
        const Pass = kernel.Elimination(core.lanes.Lanes(f64, width));

        /// Allocates the planes of `plan`. Caller owns the result and must
        /// `deinit` it with `gpa`. Asserts that the plan is one for several workers.
        pub fn init(gpa: Allocator, plan: *const Plan(width)) Allocator.Error!Self {
            const units = plan.shared.?.cut.shares.units;
            assert(units >= 2);
            const buffer = std.mem.alignForward(usize, @as(usize, plan.counts.widest_row) * width, exec.line_pair / @sizeOf(f64));
            var rows: lanes.Numeric(width) = try .init(gpa, plan);
            errdefer rows.deinit(gpa);
            var crew: Crew = try .init(gpa, std.math.ceilPowerOfTwoAssert(u32, units));
            errdefer crew.deinit(gpa);
            const gathered = try gpa.alloc(Pass, units);
            errdefer gpa.free(gathered);
            return .{ .rows = rows, .crew = crew, .gathered = gathered, .buffers = try gpa.alignedAlloc(f64, .fromByteUnits(exec.line_pair), units * buffer), .buffer = buffer };
        }

        /// Frees the planes with the `gpa` that `init` allocated them from.
        pub fn deinit(numeric: *Self, gpa: Allocator) void {
            gpa.free(numeric.buffers);
            gpa.free(numeric.gathered);
            numeric.crew.deinit(gpa);
            numeric.rows.deinit(gpa);
            numeric.* = undefined;
        }

        /// Factors as `lanes.Numeric.factor` does, on the workers of `pool`,
        /// one a unit of the plan at most. Allocates nothing. Asserts the sizes.
        pub fn factor(numeric: *Self, plan: *const Plan(width), values: []const f64, pivot_floor: f64, pool: *exec.Pool) bool {
            assert(values.len == plan.slot_count);
            assert(pivot_floor >= 0);
            const Run = struct {
                numeric: *Self,
                plan: *const Plan(width),
                values: []const f64,
                pivot_floor: f64,

                const Job = @This();
                const Own = struct { run: *const Job, pass: Pass, buffer: [*]f64 };

                fn work(run: *const Job, index: u32, _: u32) void {
                    const crewed = run.numeric;
                    var worker: Worker = .of(&crewed.crew, index);
                    var own: Own = .{ .run = run, .pass = .{ .floor = run.pivot_floor }, .buffer = crewed.buffers.ptr + index * crewed.buffer };
                    worker.walk(&run.plan.shared.?.cut.shares, .up, &own, visit);
                    crewed.gathered[index] = own.pass;
                    if (index == 0) run.numeric.last = worker;
                }

                fn visit(own: *Own, set: u32) void {
                    const plan_of = own.run.plan;
                    own.run.numeric.rows.eliminate(plan_of, plan_of.shared.?.marks[set..][0..2].*, own.run.values, &own.pass, own.buffer);
                }
            };
            const run: Run = .{ .numeric = numeric, .plan = plan, .values = values, .pivot_floor = pivot_floor };
            const size = numeric.begin(plan, pool);
            pool.run(size, &run, Run.work);
            numeric.crew.end(&numeric.last);
            var whole = numeric.gathered[0];
            for (numeric.gathered[1..size]) |pass| whole.join(pass);
            return numeric.rows.verdict(&whole);
        }

        /// Solves `A x = right` on the last factor, on the workers of
        /// `pool`: unknown `k` into `x[k]` or, in a longer vector, into
        /// `x[right.places[k]]`. `x` and the right-hand side may be one. Allocates nothing. Asserts the sizes.
        pub fn solve(numeric: *Self, plan: *const Plan(width), right: kernel.Right, x: []f64, pool: *exec.Pool) void {
            assert(x.len >= plan.n and right.values.len == x.len);
            assert(if (right.places) |known| known.len == plan.n else x.len == plan.n);
            const Run = struct {
                numeric: *Self,
                plan: *const Plan(width),
                right: kernel.Right,
                x: []f64,

                const Job = @This();

                fn work(run: *const Job, index: u32, _: u32) void {
                    var worker: Worker = .of(&run.numeric.crew, index);
                    const shares = &run.plan.shared.?.cut.shares;
                    worker.walk(shares, .up, run, forward);
                    worker.walk(shares, .down, run, backward);
                    if (index == 0) run.numeric.last = worker;
                }

                fn forward(run: *const Job, set: u32) void {
                    run.numeric.rows.forward(run.plan, run.plan.shared.?.marks[set..][0..2].*, run.right);
                }

                /// The top starts once every forward sweep is done, so nobody reads the right-hand side any more.
                fn backward(run: *const Job, set: u32) void {
                    const shared = &run.plan.shared.?;
                    run.numeric.rows.backward(run.plan, shared.marks[set..][0..2].*);
                    const unknowns = run.numeric.rows.unknowns.ptr;
                    const position_of = run.plan.position_of_column.ptr;
                    const x_of = run.x.ptr;
                    const columns = shared.columns[shared.column_starts[set]..shared.column_starts[set + 1]];
                    if (run.right.places) |known| {
                        for (columns) |column| x_of[known.ptr[column]] = unknowns[position_of[column]];
                    } else for (columns) |column| x_of[column] = unknowns[position_of[column]];
                }
            };
            const run: Run = .{ .numeric = numeric, .plan = plan, .right = right, .x = x };
            pool.run(numeric.begin(plan, pool), &run, Run.work);
            numeric.crew.end(&numeric.last);
        }

        // ---- private ----

        /// Readies the crew for one run on `pool`; how many workers it has.
        fn begin(numeric: *Self, plan: *const Plan(width), pool: *exec.Pool) u32 {
            const size = @min(plan.shared.?.cut.shares.units, pool.workerCount());
            assert(size <= numeric.gathered.len);
            numeric.crew.begin(pool, size);
            return size;
        }
    };
}
