//! Suite: `place` is a pure function, and its combination depends on less
//! than its placement. The planner's inputs in; out, three checks: its
//! signature reaches only immutable plain data, so no clock, allocator or
//! file is in reach; it evaluates at compile time to the bytes it gives at
//! run time; and over generated problems, changing only the machine file
//! never changes the combination, its classes or its reasons.
//! Cites: build brief 4.9 ("a pure function: no clock, no probe, no record
//! of an earlier run"; "Two decisions, kept apart") and 4.10; ESpice
//! `docs/perf_research/08-placement.md`, Rule 1.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const plan = @import("plan");
const machines = @import("machines.zig");
const Machine = plan.machine.Machine;
const Features = plan.Features;

/// One input of `place` that is known at compile time.
const Input = struct {
    machine: *const Machine,
    features: Features,
    contract: plan.Contract = .{},
    overrides: plan.Overrides = .{},
};

/// The machines a generated problem is planned on: none of them has a row
/// the planner could not read, and together they move every part a card
/// can take. The first is the oracle: no row and no card.
const machine_set = [_]*const Machine{
    &.{ .host = .{ .name = "bare" } },
    &machines.laptop,
    &machines.laptop_proven,
    &machines.a100,
    &machines.h100,
    &machines.espice_fixture,
    &machines.datacenter,
    &eager,
};

/// ESpice's fixture with a card that wins whatever it has a row for: large,
/// fast on chains and bytes, and with lane rows for every family where the
/// card path costs a millisecond against the host's hundred seconds.
const eager: Machine = blk: {
    var card = machines.espice_fixture.cards[0];
    card.memory_bytes = .{ .value = 1 << 40, .evidence = .argued };
    card.chain_step_microseconds = .{ .value = 0.01, .evidence = .argued };
    card.pair_lanes = &.{.{ .form = .bytes_24, .picoseconds = 1, .evidence = .argued }};
    card.inverted_blocks_right_hand_sides_min = .{ .value = 4, .evidence = .argued };
    var rows: [2 * 4]plan.machine.LaneRow = undefined;
    for (std.enums.values(plan.Family), 0..) |family, index| {
        rows[2 * index] = .{ .family = family, .lanes = 2, .card_seconds = 1e-3, .host_seconds = 100, .evidence = .argued };
        rows[2 * index + 1] = .{ .family = family, .lanes = 16_384, .card_seconds = 1e-3, .host_seconds = 100, .evidence = .argued };
    }
    const frozen = rows;
    card.lanes = &frozen;
    break :blk machines.withCard(machines.espice_fixture, card);
};

/// The kernels generated problems draw their device batches from: the ones
/// the machines above have rows for, and one none of them knows.
const kernels = [_][]const u8{ "mos1", "resistor", "vsource", "hisim2", "bsim4", "unmeasured" };

// ---- private ----

/// True when everything a value of `T` reaches is immutable plain data: no
/// mutable pointer, no function, no opaque handle. `std.Io` (every clock,
/// file and thread of the standard library) and `std.mem.Allocator` both
/// carry an `*anyopaque` and a table of functions, so neither passes.
fn isPlainData(comptime T: type) bool {
    @setEvalBranchQuota(100_000);
    return switch (@typeInfo(T)) {
        .bool, .int, .float, .@"enum", .void, .error_set, .comptime_int, .comptime_float => true,
        .optional => |optional| isPlainData(optional.child),
        .array => |array| isPlainData(array.child),
        .error_union => |error_union| isPlainData(error_union.payload),
        .pointer => |pointer| pointer.attrs.@"const" and isPlainData(pointer.child),
        .@"struct" => |info| for (info.field_types) |field| {
            if (!isPlainData(field)) break false;
        } else true,
        .@"union" => |info| for (info.field_types) |field| {
            if (!isPlainData(field)) break false;
        } else true,
        else => false,
    };
}

/// The plan's plain-data bytes, or the refusal's field and error.
fn bytesOf(gpa: std.mem.Allocator, outcome: plan.Error!plan.Plan, refused: ?plan.Refusal) ![]u8 {
    var text: std.Io.Writer.Allocating = .init(gpa);
    errdefer text.deinit();
    if (outcome) |placed| {
        try testing.expectEqual(@as(?plan.Refusal, null), refused);
        try placed.write(&text.writer);
    } else |cause| {
        try testing.expectEqual(cause, refused.?.cause);
        try text.writer.print("refused {t}: {t}\n", .{ refused.?.field, cause });
    }
    return text.toOwnedSlice();
}

/// A problem drawn at random, with its device batches written into `models`.
fn generate(random: std.Random, models: *[3]plan.ModelCount) Features {
    const families = std.enums.values(plan.Family);
    const family = families[random.uintLessThan(usize, families.len)];
    const model_count = random.uintAtMost(usize, models.len);
    for (models[0..model_count]) |*model| model.* = .{
        .kernel = kernels[random.uintLessThan(usize, kernels.len)],
        .instances = random.intRangeAtMost(u32, 1, 20_000),
    };
    const unknowns = random.intRangeAtMost(u32, 1, 100_000);
    const factor_nonzeros = random.intRangeAtMost(u64, 0, @as(u64, unknowns) * 50);
    const pairs_per_unknown = random.intRangeAtMost(u64, 1, 4_000);
    return .{
        .family = family,
        .unknowns = unknowns,
        .devices = random.uintAtMost(u32, 40_000),
        .jacobian_nonzeros = @as(u64, unknowns) * 6,
        .factor_nonzeros = factor_nonzeros,
        .newton_iterations = random.uintAtMost(u32, 40),
        .time_steps = if (family == .transient) random.intRangeAtMost(u32, 1, 10_000) else 1,
        .frequencies = if (family == .frequency) random.uintAtMost(u32, 200) else 0,
        .parameters = random.uintAtMost(u32, 4),
        .samples = if (random.boolean()) 1 else random.intRangeAtMost(u32, 2, 1_024),
        .lanes = if (random.boolean()) 1 else random.intRangeAtMost(u32, 2, 16_384),
        .linear_parasitic_share = random.float(f64),
        .digital_share = if (random.boolean()) 0 else random.float(f64),
        .duplicate_state_fraction = if (random.boolean()) 0 else random.float(f64),
        .factor_pairs = @as(u64, unknowns) * pairs_per_unknown,
        .critical_path_depth = random.uintAtMost(u32, 7_000),
        .widest_front = random.uintAtMost(u32, 3_600),
        .models = models[0..model_count],
        .transfer_bytes = random.uintAtMost(u64, 1 << 20),
        .device_bytes_per_lane = random.uintAtMost(u64, 1 << 24),
        .krylov_iterations = if (random.boolean()) null else random.intRangeAtMost(u32, 1, 80),
        .scaled_condition = if (random.boolean()) null else std.math.pow(f64, 10, 12 * random.float(f64)),
        .hints = .{ .linear = random.boolean(), .stiff = random.boolean(), .oscillatory = random.boolean() },
    };
}

/// Pins of the combination drawn at random: each field pinned one time in four.
fn generatePins(random: std.Random) plan.Overrides {
    var overrides: plan.Overrides = .{};
    inline for (comptime std.enums.values(plan.Field)) |field| {
        const name = @tagName(field);
        if (comptime !@hasField(plan.Combination, name)) continue;
        if (random.uintLessThan(u8, 4) == 0) {
            const Value = @FieldType(plan.Combination, name);
            const values = comptime std.enums.values(Value);
            @field(overrides, name) = values[random.uintLessThan(usize, values.len)];
        }
    }
    return overrides;
}

/// A transient of `lanes` lanes on a small circuit with `models`.
fn problem(family: plan.Family, lanes: u32, models: []const plan.ModelCount) Features {
    return .{
        .family = family,
        .unknowns = 5_000,
        .devices = 8_002,
        .jacobian_nonzeros = 30_000,
        .factor_nonzeros = 100_000,
        .newton_iterations = 3,
        .time_steps = 2_000,
        .lanes = lanes,
        .factor_pairs = 1_000_000,
        .critical_path_depth = 400,
        .widest_front = 40,
        .models = models,
        .device_bytes_per_lane = 2_000_000,
    };
}

/// A post-layout transient whose factor of `pairs` pairs on `unknowns`
/// unknowns dominates, with an iteration count that lets the torn solver in.
fn thickProblem(unknowns: u32, pairs: u64) Features {
    return .{
        .family = .transient,
        .unknowns = unknowns,
        .devices = 10_000,
        .jacobian_nonzeros = @as(u64, unknowns) * 8,
        .factor_nonzeros = pairs / 100,
        .newton_iterations = 3,
        .time_steps = 370,
        .linear_parasitic_share = 0.8,
        .factor_pairs = pairs,
        .critical_path_depth = 1_103,
        .widest_front = 615,
        .krylov_iterations = 30,
        .scaled_condition = 1.8e6,
    };
}

test "place reaches only immutable plain data, so no clock, allocator or file is in its reach" {
    // Oracle: the standard library itself. On Zig 0.17 every clock is `std.Io.Clock.now(io)`
    // and every file and thread hangs off a `std.Io`; memory comes from an `Allocator`. Each
    // carries a function table and a mutable opaque pointer. `place` takes four values whose
    // every reachable part is a number, an enum or a const pointer to more of the same, so
    // none of them can be among its arguments; the controls show the check rejects each one.
    const signature = @typeInfo(@TypeOf(plan.place)).@"fn";
    try testing.expectEqual(4, signature.param_types.len);
    try testing.expectEqual(*const Machine, signature.param_types[0].?);
    try testing.expectEqual(*const Features, signature.param_types[1].?);
    try testing.expectEqual(plan.Contract, signature.param_types[2].?);
    try testing.expectEqual(plan.Overrides, signature.param_types[3].?);
    inline for (signature.param_types) |param| try testing.expect(comptime isPlainData(param.?));
    try testing.expect(comptime isPlainData(signature.return_type.?));

    try testing.expect(!comptime isPlainData(std.Io));
    try testing.expect(!comptime isPlainData(std.mem.Allocator));
    try testing.expect(!comptime isPlainData(*Features));
    try testing.expect(!comptime isPlainData(struct { clock: *const fn () u64 }));
}

test "place gives the same bytes at compile time, at run time, and from a copy of its inputs" {
    // Oracle: Zig's compile-time evaluator, which makes no system call, reads no run-time
    // variable and allocates nothing. A plan it computes cannot have read a clock, a probe
    // or a record of an earlier run, and the run-time plan must match it byte for byte,
    // whatever the address of the inputs. The inputs walk every gate: a card that wins
    // evaluation, a factor bought by rent or buy, measured lane rows, a composed lane
    // price, the registered items, and a refused pin.
    const gpa = testing.allocator;
    const inputs = comptime [_]Input{
        .{ .machine = &machines.espice_fixture, .features = problem(.transient, 1, &.{ .{ .kernel = "mos1", .instances = 4_000 }, .{ .kernel = "mos1", .instances = 4_000 } }) },
        .{ .machine = &machines.espice_fixture, .features = thickProblem(10_000, 40_000_000) },
        .{ .machine = &machines.laptop_proven, .features = problem(.transient, 8_192, &.{}) },
        .{ .machine = &machines.datacenter, .features = problem(.transient, 8, &.{.{ .kernel = "bsim4", .instances = 1_000 }}) },
        .{ .machine = &machines.laptop, .features = thickProblem(73_000, 146_000_000), .contract = .{ .proven = .full } },
        .{ .machine = &machines.laptop, .features = thickProblem(73_000, 146_000_000), .contract = .reference, .overrides = .{ .linear = .torn_krylov } },
    };
    inline for (inputs) |input| {
        const at_compile_time = comptime blk: {
            @setEvalBranchQuota(1_000_000);
            break :blk .{
                plan.place(input.machine, &input.features, input.contract, input.overrides),
                plan.refusal(input.machine, &input.features, input.contract, input.overrides),
            };
        };
        const expected = try bytesOf(gpa, at_compile_time[0], at_compile_time[1]);
        defer gpa.free(expected);

        const at_run_time = try bytesOf(
            gpa,
            plan.place(input.machine, &input.features, input.contract, input.overrides),
            plan.refusal(input.machine, &input.features, input.contract, input.overrides),
        );
        defer gpa.free(at_run_time);
        try testing.expectEqualStrings(expected, at_run_time);

        const copy = try gpa.create(Features);
        defer gpa.destroy(copy);
        copy.* = input.features;
        const from_copy = try bytesOf(gpa, plan.place(input.machine, copy, input.contract, input.overrides), plan.refusal(input.machine, copy, input.contract, input.overrides));
        defer gpa.free(from_copy);
        try testing.expectEqualStrings(expected, from_copy);
    }
}

test "changing only the machine file never changes the combination" {
    // Oracle: the same problem, contract and pins planned on a machine with no row and no
    // card. On every other machine the combination, the class and the reason of each of
    // its choices, and any refused pin must be the same; only the placement may move, and
    // it must move somewhere, or the test proved nothing.
    var prng: std.Random.DefaultPrng = .init(0x5EED_0F_91A4);
    const random = prng.random();
    const contracts = [_]plan.Contract{
        .{},
        .reference,
        .{ .proven = .full },
        .{ .ceiling = .exact, .proven = .full },
        .{ .ceiling = .rounding, .proven = .full },
        .{ .ceiling = .tolerance, .proven = .initMany(&.{ .torn_krylov, .nested_dissection }) },
    };
    var placements_moved: u32 = 0;
    var refusals: u32 = 0;
    for (0..400) |_| {
        var models: [3]plan.ModelCount = undefined;
        const features = generate(random, &models);
        const overrides: plan.Overrides = if (random.boolean()) .{} else generatePins(random);
        for (contracts) |contract| {
            const oracle = plan.place(machine_set[0], &features, contract, overrides);
            const oracle_refusal = plan.refusal(machine_set[0], &features, contract, overrides);
            for (machine_set[1..]) |machine| {
                const placed = plan.place(machine, &features, contract, overrides);
                try testing.expectEqual(oracle_refusal, plan.refusal(machine, &features, contract, overrides));
                const expected = oracle catch |cause| {
                    try testing.expectError(cause, placed);
                    refusals += 1;
                    continue;
                };
                const actual = try placed;
                try testing.expectEqual(expected.what, actual.what);
                inline for (comptime std.enums.values(plan.Field)) |field| {
                    if (comptime !@hasField(plan.Combination, @tagName(field))) continue;
                    try testing.expectEqual(expected.classOf(field), actual.classOf(field));
                    try testing.expectEqual(expected.reasonOf(field), actual.reasonOf(field));
                }
                placements_moved += @intFromBool(!std.meta.eql(expected.where, actual.where));
            }
        }
    }
    try testing.expect(placements_moved > 1_000);
    try testing.expect(refusals > 100);
}
