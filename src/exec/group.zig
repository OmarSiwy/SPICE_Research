//! A kernel whose threads work in groups: phases over one thread each, with
//! a meeting of the group between two, in; its GPU entry, and its run on the
//! host, thread after thread, out. Both are the same bodies on the same
//! numbers in the same order, so a card's run is held against the host's
//! bit for bit. What a thread keeps is its own and lives in registers; what a
//! group shares lies in shared memory. A thread's phase reads of the shared
//! memory only what an earlier phase wrote, and no phase writes what another
//! thread writes in it: then the order of the threads does not matter.
//! Shared memory and barriers, not warp shuffles: 1% dearer on an RTX 3070,
//! and the same source for AMD, whose waves are not 32 wide
//! (`research/campaign/card/core/README.md`).
//!
//! A kernel is a type `K` (`Kernel` makes one) with
//! - `pub const name: [:0]const u8`: its entry's exported name;
//! - `pub const Args`: an `extern struct`, passed by value; its columns are `device.Global(T)`;
//! - `pub const Own`: what a thread keeps from one phase to the next;
//! - `pub const Shared`: what its group shares, undefined at the first phase;
//! - `pub const size: u32`: threads in its group;
//! - `pub const phases`: a tuple of functions
//!   `fn (args: *const K.Args, at: At, own: *K.Own, shared: Pointer(K.Shared)) void`;
//! - `pub const entry = group.entryOf(@This())`, which `device.exportKernel` exports.
//! Cites: docs/ARCHITECTURE.md section 6.1; Gompute `src/device/export.zig`
//! (its reduction's tree in shared memory).
//!
//! Contents:
//! - `pub const size`: threads in a group.
//! - `pub const At = struct`: a thread's place.
//!     - `pub fn element(at: At) usize`
//! - `pub fn Pointer(comptime T: type) type`: to what a group shares.
//! - `pub fn Kernel(comptime given: [:0]const u8, comptime A: type, comptime O: type, comptime S: type, comptime threads: u32, comptime steps: anytype) type`: a kernel of phases.
//! - `pub fn Elements(comptime given: [:0]const u8, comptime A: type, comptime threads: u32, comptime body: anytype) type`: a kernel whose threads share nothing.
//! - `pub fn entryOf(comptime K: type) fn (K.Args) callconv(device.entry_callconv) void`
//! - `pub fn run(comptime K: type, groups: u32, args: K.Args) void`: the host's.
//! - `pub inline fn raise(cell: anytype, value: f64) void`, `lower`: a maximum and a minimum of all threads.

const std = @import("std");
const assert = std.debug.assert;
const g = @import("gompute");
const device = @import("device.zig");

/// Threads in a group, but where a kernel has its own `size`.
pub const size = device.block_size;

/// One thread's place in a launch.
pub const At = struct {
    group: u32,
    thread: u32,
    size: u32,

    /// Its number among all threads of the launch.
    pub inline fn element(at: At) usize {
        return @as(usize, at.group) * at.size + at.thread;
    }
};

/// A pointer to what a group shares: shared memory on a card.
pub fn Pointer(comptime T: type) type {
    return if (device.is_device) *addrspace(.shared) T else *T;
}

/// The kernel `given` of `phases`, its declarations under the names above.
pub fn Kernel(comptime given: [:0]const u8, comptime A: type, comptime O: type, comptime S: type, comptime threads: u32, comptime steps: anytype) type {
    return struct {
        pub const name = given;
        pub const Args = A;
        pub const Own = O;
        pub const Shared = S;
        pub const phases = steps;
        pub const size = threads;
        pub const entry = entryOf(@This());
    };
}

/// The kernel `given` whose every thread calls `body(args: *const A, element: usize)` and shares nothing.
pub fn Elements(comptime given: [:0]const u8, comptime A: type, comptime threads: u32, comptime body: anytype) type {
    return Kernel(given, A, void, void, threads, .{struct {
        fn thread(args: *const A, at: At, _: *void, _: Pointer(void)) void {
            body(args, at.element());
        }
    }.thread});
}

/// The GPU entry of kernel `K`: every phase for the calling thread, its group
/// meeting between two. On the host it exists to be named, never called.
pub fn entryOf(comptime K: type) fn (K.Args) callconv(device.entry_callconv) void {
    return struct {
        fn entry(args: K.Args) callconv(device.entry_callconv) void {
            if (comptime !device.is_device) unreachable;
            const memory = struct {
                var shared: K.Shared addrspace(.shared) = undefined;
            };
            const at: At = .{ .group = g.builtins.blockIdX(), .thread = g.builtins.localIdX(), .size = K.size };
            var own: K.Own = undefined;
            inline for (K.phases, 0..) |phase, index| {
                if (index > 0) g.builtins.barrier();
                @call(.always_inline, phase, .{ &args, at, &own, &memory.shared });
            }
        }
    }.entry;
}

/// Runs `groups` groups of `K` on the calling thread, one after another.
pub fn run(comptime K: type, groups: u32, args: K.Args) void {
    comptime assert(!device.is_device);
    for (0..groups) |index| {
        var shared: K.Shared = undefined;
        var own: [K.size]K.Own = undefined;
        inline for (K.phases) |phase| {
            for (&own, 0..) |*mine, thread| phase(&args, .{ .group = @intCast(index), .thread = @intCast(thread), .size = K.size }, mine, &shared);
        }
    }
}

/// Raises `cell` to `value` if that is more, whichever thread comes first:
/// the result does not depend on their order. A NaN counts as infinite.
/// The bits of numbers not below zero are ordered as the numbers are.
/// Asserts a value not below zero.
pub inline fn raise(cell: anytype, value: @typeInfo(@TypeOf(cell)).pointer.child) void {
    const held = if (value == value) value else std.math.inf(@TypeOf(value));
    // A look first: nearly no thread has the most, and an atomic is dear.
    if (held > cell.*) _ = @atomicRmw(@typeInfo(Bits(@TypeOf(cell))).pointer.child, @as(Bits(@TypeOf(cell)), @ptrCast(cell)), .Max, @bitCast(held), .monotonic);
}

/// Lowers `cell` to `value` if that is less; a NaN counts as zero. As `raise`.
pub inline fn lower(cell: anytype, value: f64) void {
    const held: f64 = if (value == value) value else 0;
    if (held < cell.*) _ = @atomicRmw(u64, @as(Bits(@TypeOf(cell)), @ptrCast(cell)), .Min, @bitCast(held), .monotonic);
}

// ---- private ----

/// The pointer `P` to an `f64` or an `f32` as one to its bits, in the same memory.
fn Bits(comptime P: type) type {
    const Word = @Int(.unsigned, @bitSizeOf(@typeInfo(P).pointer.child));
    return if (device.is_device) *addrspace(.global) Word else *Word;
}
