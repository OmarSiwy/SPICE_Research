//! The thin factor of a batch of circuits: the lane plan's rows
//! (`lanes.zig`) one at a time, each at many lanes of the batch side by
//! side. A plan once; per iteration every lane's slot values in and its
//! factor and verdict out (`factor`), right-hand sides in and solutions out
//! (`solve`). The order, the operations and the refusals are those of a
//! circuit factored alone on the plan (`lane_kernel.zig` holds both), so
//! each lane's bits are its run alone's (docs/DECISIONS.md SO7).
//!
//! The planes are private to the factor, so they are not laid out by
//! `laneIndex` over the batch: each block of eight lanes has its own,
//! contiguous, whatever the batch holds. The caller's planes are.
//!
//! Contents:
//! - `pub fn Numeric(comptime plan_width: comptime_int) type`: a batch's factors on a `Plan(plan_width)`.
//!     - `pub fn init(gpa: Allocator, plan: *const Plan(plan_width), lane_count: u32) Allocator.Error!Self`
//!     - `pub fn deinit(numeric: *Self, gpa: Allocator) void`
//!     - `pub fn factor(numeric: *Self, plan: *const Plan(plan_width), values: []const f64, pivot_floor: f64, growth: []f64, pool: *exec.Pool, width: exec.Width) void`
//!     - `pub fn solve(numeric: *Self, plan: *const Plan(plan_width), rhs: []f64, pool: *exec.Pool, width: exec.Width) void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const exec = @import("exec");
const laneIndex = core.lanes.laneIndex;
const groups = @import("../../groups.zig");
const kernel = @import("lane_kernel.zig");
const lanes = @import("lanes.zig");
const Plan = lanes.Plan;
const block_lanes = kernel.block_lanes;

/// A batch's factors on a `Plan(plan_width)`: per block of `block_lanes`
/// lanes the factor, the unknowns of its sweeps and the buffer a row is
/// eliminated in (rule O-NV), one allocation.
pub fn Numeric(comptime plan_width: comptime_int) type {
    return struct {
        lane_count: u32,
        /// Per lane: whether the last `factor` refused it. Its solution is then not this factor's to give.
        refused: []bool,
        memory: []align(64) f64,
        /// Doubles of one block, and within it of its factor and its unknowns.
        block: usize,
        value_doubles: usize,
        unknown_doubles: usize,

        const Self = @This();

        /// Allocates the planes of `lane_count` lanes on `plan`. Caller owns
        /// the result and must `deinit` it with `gpa`.
        pub fn init(gpa: Allocator, plan: *const Plan(plan_width), lane_count: u32) Allocator.Error!Self {
            assert(lane_count >= 1);
            const refused = try gpa.alloc(bool, lane_count);
            errdefer gpa.free(refused);
            @memset(refused, true);
            const value_doubles = @as(usize, plan.counts.values) * block_lanes;
            const unknown_doubles = @as(usize, plan.counts.positions) * block_lanes;
            const block = value_doubles + unknown_doubles + @as(usize, plan.counts.widest_row) * block_lanes;
            return .{
                .lane_count = lane_count,
                .refused = refused,
                .memory = try gpa.alignedAlloc(f64, .@"64", block * @divCeil(lane_count, block_lanes)),
                .block = block,
                .value_doubles = value_doubles,
                .unknown_doubles = unknown_doubles,
            };
        }

        /// Frees the planes with the `gpa` that `init` allocated them from.
        pub fn deinit(numeric: *Self, gpa: Allocator) void {
            gpa.free(numeric.memory);
            gpa.free(numeric.refused);
            numeric.* = undefined;
        }

        /// Factors every lane's matrix, slot values in
        /// `values[laneIndex(slot, lane, lane_count)]`, and writes each
        /// lane's verdict into `refused` (the tests of `lanes.Numeric.factor`)
        /// and the largest magnitude eliminated over the largest in A into
        /// `growth`. Allocates nothing. Asserts the sizes.
        pub fn factor(numeric: *Self, plan: *const Plan(plan_width), values: []const f64, pivot_floor: f64, growth: []f64, pool: *exec.Pool, width: exec.Width) void {
            assert(values.len == @as(usize, plan.slot_count) * numeric.lane_count);
            assert(growth.len == numeric.lane_count);
            assert(pivot_floor >= 0);
            const Job = struct {
                numeric: *Self,
                plan: *const Plan(plan_width),
                values: []const f64,
                pivot_floor: f64,
                growth: []f64,

                fn group(comptime F: type, job: *const @This(), first: usize) void {
                    const own = job.numeric;
                    const within = first % block_lanes;
                    const plane = own.blockOf(first);
                    const buffer = plane + own.value_doubles + own.unknown_doubles + within * job.plan.counts.widest_row;
                    var pass: kernel.Elimination(F) = .{ .floor = job.pivot_floor };
                    var stored = plane + within;
                    var tape = job.plan.factor_tape.ptr;
                    for (job.plan.groups) |rows| {
                        // The group's kind, and nothing of the values, decides the branch.
                        const from = tape;
                        if (rows.lanes == 1) {
                            const at: kernel.Points(F, 1) = .{ .row = 0, .lane = first, .lane_count = own.lane_count };
                            tape = pass.eliminate(at, rows.shape, from, job.values.ptr, plane, stored, buffer);
                        } else for (0..rows.rows) |row| {
                            // A group's rows share its words, each with an index of its own beside them.
                            const at: kernel.Points(F, plan_width) = .{ .row = row, .lane = first, .lane_count = own.lane_count };
                            tape = pass.eliminate(at, rows.shape, from, job.values.ptr, plane, stored + row * block_lanes, buffer);
                        }
                        stored += rows.valueCount(plan_width) * block_lanes;
                    }
                    assert(tape == job.plan.factor_tape.ptr + job.plan.factor_tape.len);
                    const largest = pass.largest_factor / pass.largest_input;
                    for (own.refused[first..][0..F.width], job.growth[first..][0..F.width], 0..) |*refused, *growth_out, lane| {
                        refused.* = if (F.width == 1) pass.bad else (pass.bad >> @intCast(lane)) & 1 == 1;
                        growth_out.* = F.lane(largest, lane);
                    }
                }
            };
            const job: Job = .{ .numeric = numeric, .plan = plan, .values = values, .pivot_floor = pivot_floor, .growth = growth };
            groups.run(pool, width, numeric.lane_count, &job, Job.group);
        }

        /// Solves every lane's `A x = rhs` in place on its last factor,
        /// `rhs[laneIndex(row, lane, lane_count)]`; a refused lane's
        /// right-hand side is left as it is. Allocates nothing. Asserts the size.
        pub fn solve(numeric: *Self, plan: *const Plan(plan_width), rhs: []f64, pool: *exec.Pool, width: exec.Width) void {
            assert(rhs.len == @as(usize, plan.n) * numeric.lane_count);
            const Job = struct {
                numeric: *Self,
                plan: *const Plan(plan_width),
                rhs: []f64,

                fn group(comptime F: type, job: *const @This(), first: usize) void {
                    const own = job.numeric;
                    const within = first % block_lanes;
                    const plane = own.blockOf(first);
                    const unknowns = plane + own.value_doubles;
                    var stored = plane + within;
                    var mine = unknowns + within;
                    var reads: [*]const u32 = job.plan.forward_tape.ptr;
                    const right: kernel.Reader(false, false) = .{ .values = job.rhs.ptr, .places = {} };
                    for (job.plan.groups) |rows| {
                        if (rows.lanes == 1) {
                            const at: kernel.Points(F, 1) = .{ .row = 0, .lane = first, .lane_count = own.lane_count };
                            kernel.forward(at, rows.shape, reads, stored, right, unknowns, mine);
                        } else for (0..rows.rows) |row| {
                            const at: kernel.Points(F, plan_width) = .{ .row = row, .lane = first, .lane_count = own.lane_count };
                            kernel.forward(at, rows.shape, reads, stored + row * block_lanes, right, unknowns, mine + row * block_lanes);
                        }
                        reads += (1 + rows.shape.lower) * rows.lanes;
                        stored += rows.valueCount(plan_width) * block_lanes;
                        mine += plan_width * block_lanes;
                    }
                    reads = job.plan.backward_tape.ptr;
                    var index = job.plan.groups.len;
                    while (index > 0) {
                        index -= 1;
                        const rows = job.plan.groups[index];
                        stored -= rows.valueCount(plan_width) * block_lanes;
                        mine -= plan_width * block_lanes;
                        if (rows.lanes == 1) {
                            const at: kernel.Points(F, 1) = .{ .row = 0, .lane = first, .lane_count = own.lane_count };
                            kernel.backward(at, rows.shape, reads, stored, unknowns, mine);
                        } else for (0..rows.rows) |row| {
                            const at: kernel.Points(F, plan_width) = .{ .row = row, .lane = first, .lane_count = own.lane_count };
                            kernel.backward(at, rows.shape, reads, stored + row * block_lanes, unknowns, mine + row * block_lanes);
                        }
                        reads += rows.shape.upper * rows.lanes;
                    }
                    var kept = F.none;
                    for (own.refused[first..][0..F.width], 0..) |refused, lane| {
                        kept = F.either(kept, if (F.width == 1) refused else @as(F.Mask, @intFromBool(refused)) << @intCast(lane));
                    }
                    for (job.plan.position_of_column, 0..) |position, column| {
                        const x = laneIndex(column, first, own.lane_count);
                        F.store(job.rhs, x, F.select(kept, F.load(job.rhs, x), F.load(unknowns, laneIndex(position, within, block_lanes))));
                    }
                }
            };
            const job: Job = .{ .numeric = numeric, .plan = plan, .rhs = rhs };
            groups.run(pool, width, numeric.lane_count, &job, Job.group);
        }

        // ---- private ----

        /// The planes of the block `lane` is in.
        fn blockOf(numeric: *Self, lane: usize) [*]f64 {
            return numeric.memory.ptr + lane / block_lanes * numeric.block;
        }
    };
}
