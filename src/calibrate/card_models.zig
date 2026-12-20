//! The model rows of a card: every hand-written model's evaluation pass at
//! several instance counts in; its time on the card, the round trip
//! included, out, and from those the card's fixed cost and its break-even
//! against one host core. A pass is what a card evaluation stage does per
//! Newton iteration: the unknown columns up, the model's kernels (`limit`,
//! the evaluation, the shift, for a limiting model), the staged outputs
//! down, one wait. A production model has no GPU entry, so no card row.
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
const timing = @import("timing.zig");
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
    for (instances[0 .. instances.len - 1], instances[1..]) |lower, upper| assert(lower < upper);
    const kinds = comptime std.enums.values(device.HandWritten);
    const models = try arena.alloc(CardModel, kinds.len);
    inline for (kinds, models) |kind, *model| {
        const rows = try arena.alloc(TimeRow, instances.len);
        for (instances, rows) |count, *row| {
            var pass: Pass(kind) = try .init(gpa, ordinal, count);
            defer pass.deinit(gpa);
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
/// card: its columns there, its launches, and the host's copies of what
/// travels per pass.
fn Pass(comptime kind: device.HandWritten) type {
    const D = device.Device(kind);
    const Evaluate = kernel.evaluate.Evaluate(D, .linearize);
    const Limit = if (contract.declares(D, .limit)) kernel.limit.Limit(D) else void;
    const Shift = if (contract.declares(D, .limit)) kernel.limit.Shift(D) else void;
    const n = contract.unknownCount(D);
    const field_count = @typeInfo(D.Instance).@"struct".field_names.len;
    return struct {
        evaluate: exec.Launch(Evaluate, .cuda),
        limit: if (Limit == void) void else exec.Launch(Limit, .cuda),
        shift: if (Shift == void) void else exec.Launch(Shift, .cuda),
        /// The evaluation's inputs: the unknowns (the limited point of a
        /// limiting model), the instance fields, the committed state.
        inputs: [Evaluate.input_count]Column,
        /// The iterate a limiting model is limited from; empty otherwise.
        iterate: [if (Limit == void) 0 else n]Column,
        outputs: [Evaluate.output_count]Column,
        /// What goes up and comes down each pass.
        up: []f64,
        down: []f64,

        const Self = @This();

        fn init(gpa: Allocator, ordinal: u32, count: u32) !Self {
            var pass: Self = undefined;
            const travelling = if (Limit == void) n else pass.iterate.len;
            pass.up = try gpa.alloc(f64, travelling * @as(usize, count));
            errdefer gpa.free(pass.up);
            pass.down = try gpa.alloc(f64, Evaluate.output_count * @as(usize, count));
            errdefer gpa.free(pass.down);
            var prng: std.Random.DefaultPrng = .init(0xca2d + count);
            const random = prng.random();
            for (pass.up) |*value| value.* = 1.2 * random.float(f64);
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
            for (&pass.iterate) |*input| input.* = try .alloc(ordinal, count);
            for (&pass.outputs) |*output| output.* = try .alloc(ordinal, count);
            return pass;
        }

        fn deinit(pass: *Self, gpa: Allocator) void {
            for (&pass.inputs) |*column| column.free();
            for (&pass.iterate) |*column| column.free();
            for (&pass.outputs) |*column| column.free();
            pass.evaluate.deinit();
            if (Limit != void) pass.limit.deinit();
            if (Shift != void) pass.shift.deinit();
            gpa.free(pass.up);
            gpa.free(pass.down);
            pass.* = undefined;
        }

        /// The unknowns up, the launches, the outputs down: the last copy waits for them.
        fn run(pass: *Self) exec.Error!void {
            const count = pass.outputs[0].len;
            const travelling: []Column = if (Limit == void) pass.inputs[0..n] else &pass.iterate;
            for (travelling, 0..) |*column, index| try column.upload(pass.up[index * count ..][0..count]);
            if (Limit != void) {
                var limit: exec.Launch(Limit, .cuda).Args = .{ .inputs = undefined, .outputs = undefined, .params = .{} };
                for (limit.inputs[0..n], &pass.iterate) |*slot, *column| slot.* = column;
                for (limit.inputs[n..], pass.inputs[0 .. n + field_count]) |*slot, *column| slot.* = column;
                for (&limit.outputs, pass.inputs[0..n]) |*slot, *column| slot.* = column;
                try pass.limit.run(limit);
            }
            var evaluate: exec.Launch(Evaluate, .cuda).Args = .{ .inputs = undefined, .outputs = undefined, .params = .{} };
            for (&evaluate.inputs, &pass.inputs) |*slot, *column| slot.* = column;
            for (&evaluate.outputs, &pass.outputs) |*slot, *column| slot.* = column;
            try pass.evaluate.run(evaluate);
            if (Shift != void) {
                var shift: exec.Launch(Shift, .cuda).Args = .{ .inputs = undefined, .outputs = undefined, .params = .{} };
                for (shift.inputs[0..n], &pass.iterate) |*slot, *column| slot.* = column;
                for (shift.inputs[n .. 2 * n], pass.inputs[0..n]) |*slot, *column| slot.* = column;
                for (shift.inputs[2 * n ..], pass.outputs[0 .. Shift.input_count - 2 * n]) |*slot, *column| slot.* = column;
                for (&shift.outputs, pass.outputs[0..Shift.output_count]) |*slot, *column| slot.* = column;
                try pass.shift.run(shift);
            }
            for (&pass.outputs, 0..) |*column, index| try column.download(pass.down[index * count ..][0..count]);
        }
    };
}
