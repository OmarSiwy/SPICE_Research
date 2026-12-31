//! Holds a card's image that came as LLVM IR text against the kernel it is of,
//! before a build takes it: the image's own text, compiled for this machine
//! (`build/models.zig`), and the library's `window`, on the same random
//! windows of the kernel's example card, bit for bit. A folder whose image, kernel and model
//! are not of one making so ends the build and never becomes a number.
//! The kernel's name in; the image's table of entries, as Gompute reads it, out.
//! Cites: `tests/card_oracle.zig` (the same windows on a card); Gompute
//! `tools/kernel_ir_tool.zig` at abd75e4 (the table); docs/DECISIONS.md ML17.
//!
//! Contents:
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const abi = @import("model_abi");
const images = @import("images").images;

const instances = 37;
const lanes = 7;
const slots = lanes + 3;
const rows = 43;
const elements = 3 * abi.window_group;
/// Windows of as many transistors and steps: 5,180 points, of which an image of another card's kernel misses nearly all.
const windows = 20;
const outputs_max = 64;
const terminals_max = 8;

/// The place that the image, a card's thread by its text, asks for.
var thread: u32 = 0;
var group: u32 = 0;
comptime {
    @export(&threadOf, .{ .name = "card_thread" });
    @export(&groupOf, .{ .name = "card_group" });
}

/// Judges the images, NVIDIA's and AMD's, of the kernel that the first argument names and writes their table. Errors: `NoSuchImage`, `ExampleRefused`, and
/// `NotOfOneMaking`, said in words before.
pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const asked = (try init.minimal.args.toSlice(arena))[1];
    var judged: u32 = 0;
    inline for (images) |image| if (std.mem.eql(u8, image.kernel, asked)) {
        if (!try agrees(arena, image.kernel, image.model, image.amdgcn)) {
            std.debug.print("the image card{s}/{s}_window.ll has not the bits of kernels/{s}.ll: they are not of one making, so take the folder of -Dcore-models whole from one\n", .{ if (image.amdgcn) "-amdgcn" else "", asked, asked });
            return error.NotOfOneMaking;
        }
        judged += 1;
    };
    if (judged == 0) return error.NoSuchImage;
    var buffer: [256]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &buffer);
    try out.interface.print("pub const entries = [_][:0]const u8{{\"{s}_window\"}};\n", .{asked});
    return out.interface.flush();
}

// ---- private ----

fn threadOf() callconv(.c) u32 {
    return thread;
}

fn groupOf() callconv(.c) u32 {
    return group;
}

/// The window's fields one by one.
fn fieldsOf(args: abi.Window) @Tuple(@typeInfo(abi.Window).@"struct".field_types) {
    var fields: @Tuple(@typeInfo(abi.Window).@"struct".field_types) = undefined;
    inline for (@typeInfo(abi.Window).@"struct".field_names, 0..) |name, index| fields[index] = @field(args, name);
    return fields;
}

/// Whether the image, AMD's or NVIDIA's, and the library's body of `kernel` write the same bits.
fn agrees(arena: std.mem.Allocator, comptime kernel: []const u8, comptime model: []const u8, comptime amdgcn: bool) !bool {
    const admission = abi.externs(abi.Admission, "", kernel);
    // AMD's entry has the window as a value, which LLVM hands to a function here field by field.
    const Fields = @typeInfo(abi.Window).@"struct".field_types;
    const Image = if (amdgcn) @Fn(Fields, &@splat(.{}), void, .{ .@"callconv" = .c }) else fn (args: *const abi.Window) callconv(.c) void;
    const image = @extern(*const Image, .{ .name = kernel ++ "_window" ++ if (amdgcn) "_amdgcn" else "" });
    const card = try arena.alloc(f64, abi.externs(abi.Evaluations, "", model).layout.word_count);
    const shape = abi.externs(abi.Evaluations, "", kernel).layout;
    const table = try arena.alloc(f64, shape.word_count);
    std.debug.assert(shape.unknown_count <= terminals_max and shape.linearize_count <= outputs_max);
    if (admission.example(card.ptr) != .ok or !admission.admit(card.ptr, table.ptr)) return error.ExampleRefused;

    var prng: std.Random.DefaultPrng = .init(0xb514);
    const random = prng.random();
    const Written = struct { last: [terminals_max * instances * slots]f64, limited: [lanes]u32, cells: [outputs_max * instances * lanes]f64, partials: [outputs_max * instances * lanes]f32 };
    const written = try arena.create([2]Written);
    var x: [rows * slots]f64 = undefined;
    var row_of: [terminals_max * instances]u32 = undefined;
    var multiplier: [instances]f64 = undefined;
    var card_of: [instances]u32 = @splat(0);
    var slot: [lanes]u32 = undefined;
    var seed: [lanes]u32 = undefined;
    for (&slot, &seed, 0..) |*own, *from, lane| {
        own.* = @intCast(lane);
        from.* = if (lane % 2 == 0) abi.no_seed else @intCast(lane - 1);
    }
    for (0..windows) |_| {
        for (&x) |*value| value.* = random.float(f64) * 1.4 - 0.2;
        for (&row_of) |*row| row.* = random.uintLessThan(u32, rows);
        for (&multiplier) |*value| value.* = @floatFromInt(1 + random.uintLessThan(u32, 3));
        @memset(std.mem.sliceAsBytes(written), 0);
        for (&written[0].last) |*value| value.* = random.float(f64) * 1.4 - 0.2;
        written[1].last = written[0].last;
        for (written, 0..) |*side, which| {
            const args: abi.Window = .{ .x = &x, .last = &side.last, .slot = &slot, .seed = &seed, .limited = &side.limited, .cells = &side.cells, .partials = &side.partials, .rows = &row_of, .multiplier = &multiplier, .card = &card_of, .tables = table.ptr, .first_point = 0, .first_cell = 0, .first_partial = 0, .instances = instances, .lanes = lanes, .live = lanes - 1, .slots = slots };
            for (0..elements) |element| {
                thread, group = .{ @intCast(element % abi.window_group), @intCast(element / abi.window_group) };
                if (which == 0) admission.window(&args, element) else if (amdgcn) @call(.auto, image, fieldsOf(args)) else image(&args);
            }
        }
        if (!std.mem.eql(u8, std.mem.asBytes(&written[0]), std.mem.asBytes(&written[1]))) return false;
    }
    return true;
}
