//! The model rows of a card: every hand-written model's evaluation pass at
//! several instance counts in; its time on the card, the round trip's
//! launches and wait included, out, and from those the card's fixed cost
//! and its break-even against one host core. A pass is what a card
//! evaluation stage launches per Newton iteration with its columns on the
//! card: the model's kernels (`limit`, the evaluation, the shift, for a
//! limiting model) and one wait. The bus is not in the row: the planner
//! adds the pass's transfer bytes at the card's bus rate itself
//! (`plan.place`), so a row with the copies in would count them twice. A
//! production model has no GPU entry, so no card row.
//! Cites: build brief 4.9 ("per-model host and device microseconds at
//! several instance counts") and 2.6 (break-even of the real BSIM4 on
//! cards); docs/REQUESTS.md request 18.
//!
//! Contents:
//! - `pub fn measure(gpa: Allocator, arena: Allocator, io: std.Io, ordinal: u32, instances: []const u32, repeats: u32) ![]const CardModel`
//! - `pub fn fixed(models: []const CardModel) ?Known(f64)`
//! - `pub fn breakEven(host: *const Host, models: []const CardModel) ?Known(f64)`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const exec = @import("exec");
const device = @import("device");
const kernel = @import("kernel");
const plan = @import("plan");
const timing = @import("../timing.zig");
const machine = plan.machine;
const contract = device.contract;
const Host = machine.Host;
const Known = machine.Known;
const CardModel = machine.CardModel;
const TimeRow = machine.TimeRow;
const Column = exec.DeviceColumn(.cuda, f64);

/// Every hand-written model's rows, one per instance count.
/// Errors: the driver's, allocation.
/// Asserts that the counts ascend.
pub fn measure(gpa: Allocator, arena: Allocator, io: std.Io, ordinal: u32, instances: []const u32, repeats: u32) ![]const CardModel {
    if (std.debug.runtime_safety) for (instances[0 .. instances.len - 1], instances[1..]) |lower, upper| assert(lower < upper);
    const kinds = comptime std.enums.values(device.HandWritten);
    const models = try arena.alloc(CardModel, kinds.len);
    inline for (kinds, models) |kind, *model| {
        const rows = try arena.alloc(TimeRow, instances.len);
        for (instances, rows) |count, *row| {
            var pass: Pass(kind) = try .init(gpa, ordinal, count);
            defer pass.deinit();
            const timed = try timing.time(io, repeats, &pass, Pass(kind).run);
            row.* = .{ .size = count, .microseconds = timed.nanoseconds * 1e-3, .evidence = .measured, .sample = timed.sample };
        }
        model.* = .{ .kernel = @tagName(kind), .evaluate = rows };
    }
    return models;
}

/// The fixed cost of one evaluation round trip: the cheapest model's pass
/// at the smallest count measured, when that count is one instance.
pub fn fixed(models: []const CardModel) ?Known(f64) {
    var cheapest: ?TimeRow = null;
    for (models) |model| {
        const first = model.evaluate[0];
        if (first.size != 1) return null;
        if (cheapest == null or first.microseconds < cheapest.?.microseconds) cheapest = first;
    }
    const row = cheapest orelse return null;
    return .{ .value = row.microseconds, .evidence = .measured, .sample = row.sample };
}

/// The fewest instances at which the card's pass of some model is no
/// slower than one host core's: the smallest crossover over the models
/// with rows on both sides, so the gate it sets never turns away a model
/// that the rows would price as a win. Null when no model crosses.
pub fn breakEven(host: *const Host, models: []const CardModel) ?Known(f64) {
    var least: ?f64 = null;
    for (models) |model| {
        const host_model = for (host.models) |candidate| {
            if (std.mem.eql(u8, candidate.kernel, model.kernel)) break candidate;
        } else continue;
        const size = timing.crossover(host_model.evaluate, model.evaluate) orelse continue;
        assert(size >= 1);
        least = if (least) |so_far| @min(so_far, size) else size;
    }
    return .{ .value = least orelse return null, .evidence = .measured };
}

// ---- private ----

/// One pass of hand-written model `kind` over `count` instances on one
/// card: its columns there and its launches.
fn Pass(comptime kind: device.HandWritten) type {
    const D = device.Device(kind);
    const Evaluate = kernel.evaluate.Evaluate(D, .linearize);
    const Limit = if (contract.declares(D, .limit)) kernel.limit.Limit(D) else void;
    const Shift = if (contract.declares(D, .limit)) kernel.limit.Shift(D) else void;
    const n = contract.unknownCount(D);
    const field_count = @typeInfo(D.Instance).@"struct".field_names.len;
    return struct {
        evaluate: exec.EntryLaunch(Evaluate.name, Evaluate.entry, .cuda),
        limit: if (Limit == void) void else exec.EntryLaunch(Limit.name, Limit.entry, .cuda),
        shift: if (Shift == void) void else exec.EntryLaunch(Shift.name, Shift.entry, .cuda),
        /// The evaluation's inputs: the unknowns (the limited point of a
        /// limiting model), the instance fields, the committed state.
        inputs: [Evaluate.input_count]Column,
        /// The iterate a limiting model is limited from; empty otherwise.
        iterate: [if (Limit == void) 0 else n]Column,
        outputs: [Evaluate.output_count]Column,

        const Self = @This();

        fn init(gpa: Allocator, ordinal: u32, count: u32) !Self {
            var pass: Self = undefined;
            var prng: std.Random.DefaultPrng = .init(0xca2d + count);
            const random = prng.random();
            pass.evaluate = try .init(ordinal);
            if (Limit != void) pass.limit = try .init(ordinal);
            if (Shift != void) pass.shift = try .init(ordinal);
            const column = try gpa.alloc(f64, count);
            defer gpa.free(column);
            const defaults: D.Instance = .{};
            inline for (&pass.inputs, 0..) |*input, index| {
                input.* = try .alloc(ordinal, count);
                for (column) |*value| value.* = if (index < n)
                    1.2 * random.float(f64)
                else if (index < n + field_count)
                    @field(defaults, @typeInfo(D.Instance).@"struct".field_names[index - n]) * (0.5 + 1.5 * random.float(f64))
                else
                    random.float(f64);
                try input.upload(column);
            }
            for (&pass.iterate) |*input| {
                input.* = try .alloc(ordinal, count);
                for (column) |*value| value.* = 1.2 * random.float(f64);
                try input.upload(column);
            }
            for (&pass.outputs) |*output| output.* = try .alloc(ordinal, count);
            return pass;
        }

        fn deinit(pass: *Self) void {
            for (&pass.inputs) |*column| column.free();
            for (&pass.iterate) |*column| column.free();
            for (&pass.outputs) |*column| column.free();
            pass.evaluate.deinit();
            if (Limit != void) pass.limit.deinit();
            if (Shift != void) pass.shift.deinit();
            pass.* = undefined;
        }

        /// The launches, then one wait for them.
        fn run(pass: *Self) exec.Error!void {
            var limited: [n + field_count]*Column = undefined;
            for (&limited, pass.inputs[0 .. n + field_count]) |*slot, *column| slot.* = column;
            var iterate: [pass.iterate.len]*Column = undefined;
            for (&iterate, &pass.iterate) |*slot, *column| slot.* = column;
            var inputs: [Evaluate.input_count]*Column = undefined;
            for (&inputs, &pass.inputs) |*slot, *column| slot.* = column;
            var outputs: [Evaluate.output_count]*Column = undefined;
            for (&outputs, &pass.outputs) |*slot, *column| slot.* = column;
            if (Limit != void) try over(Limit, &pass.limit, iterate ++ limited ++ limited[0..n].*);
            try over(Evaluate, &pass.evaluate, inputs ++ outputs);
            if (Shift != void) try over(Shift, &pass.shift, iterate ++ limited[0..n].* ++ outputs[0 .. Shift.input_count - 2 * n].* ++ outputs[0..Shift.output_count].*);
            try pass.evaluate.synchronize();
        }
    };
}

/// Queues kernel `K` over whole columns, its inputs then its outputs, with its card's defaults.
fn over(comptime K: type, launch: *exec.EntryLaunch(K.name, K.entry, .cuda), columns: [K.input_count + K.output_count]*Column) exec.Error!void {
    const params: K.Params = .{};
    var args: @TypeOf(launch.*).Args = undefined;
    inline for (columns, 0..) |column, position| args[position] = column;
    args[columns.len] = columns[0].len;
    inline for (@typeInfo(K.Params).@"struct".field_names, columns.len + 1..) |field, position| args[position] = @field(params, field);
    return launch.run(args);
}
