//! One queue of work on one machine: columns, copies and launches of group
//! kernels (`group.zig`) in; their results, in the order they were asked, out.
//! The machine is a card, or the host, where a launch runs its bodies there
//! and then: a caller written once runs on both, and the host's bytes are
//! what the card's are held against. On a card nothing waits but `wait`, and
//! a stretch of launches that comes again is recorded once and replayed as
//! one graph, whose launches cost under half of queued ones (0.95 against 2.2 us on
//! an RTX 3070, `research/campaign/card/core/README.md`).
//!
//! Memory is an arena: columns live as long as the queue. A column is named
//! by the pointer its kernels read; on a card that is no address of the host.
//! Cites: Gompute `src/runtime/cuda.zig` and `hip.zig` at abd75e4 (streams, captures, graphs, pinned memory).
//!
//! Contents:
//! - `pub const Fault`: why a run on a card stops.
//! - `pub const Room = struct`: what a card had no room for, and why and when a run on it stopped.
//!     - `pub fn format(room: Room, writer: *std.Io.Writer) std.Io.Writer.Error!void`
//! - `pub var host_room`: in a test, the host's.
//! - `pub fn Queue(comptime backend: Backend, comptime kernels: []const type) type`
//!     - `pub fn init(queue: *Self, gpa: Allocator, ordinal: u32) (Error || Allocator.Error)!void`
//!     - `pub fn deinit(queue: *Self) void`
//!     - `pub fn column(queue: *Self, comptime T: type, len: usize) (Error || Allocator.Error)![*]T`
//!     - `pub fn room(queue: *Self) Error!Room`
//!     - `pub fn staging(queue: *Self, comptime T: type, len: usize) (Error || Allocator.Error)![]T`
//!     - `pub fn release(queue: *Self, kept: usize) Error!void`
//!     - `pub fn upload(queue: *Self, comptime T: type, to: [*]T, from: []const T) Error!void`
//!     - `pub fn download(queue: *Self, comptime T: type, to: []T, from: [*]const T) Error!void`
//!     - `pub fn launch(queue: *Self, comptime K: type, groups: u32, args: K.Args) Error!void`
//!     - `pub fn replay(queue: *Self, record: *Record, context: anytype, comptime body: anytype) Error!void`
//!     - `pub fn forget(queue: *Self, record: *Record) void`
//!     - `pub fn wait(queue: *Self) Error!void`

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const g = @import("gompute");
const group = @import("group.zig");
const Backend = @import("backend.zig").Backend;
const hasImages = @import("backend.zig").hasImages;
const Error = @import("backend.zig").Error;

/// Why a run on a card stops: what its driver says, no memory on the host, an inverse larger than the room that the first of its run gave it, a matrix that has none in single precision, that it takes more than it was told and the processor less (`Worth`), or, in a test, a limit.
pub const Fault = Error || Allocator.Error || error{ InverseTooLarge, Inseparable, Dearer, Stopped };

/// The bytes a run asked a card for, up to the column there was no room for, and those that were free for it; zeros where that is not why it stopped. Then why it did, and the last second of the
/// simulated time that it had reached. Of a run that ended, what it took of what there was.
pub const Room = struct {
    asked: u64 = 0,
    free: u64 = 0,
    fault: ?Fault = null,
    at: f64 = 0,

    /// Says it as a user reads it, behind "the card": when, why, and what to do.
    pub fn format(room: Room, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        if (room.at > 0) try writer.print("stopped at {e:.3} s of the run: ", .{room.at}) else try writer.writeAll("did not begin: ");
        const megabytes = 1 << 20;
        if (room.asked > 0) try writer.print("{d} MB were asked of its memory and {d} were free, so end what else uses it", .{ room.asked / megabytes, room.free / megabytes }) else if (room.fault) |fault| switch (fault) {
            error.OutOfMemory => try writer.writeAll("the computer has no memory left for what the run keeps, so keep fewer nodes with .save"),
            error.InverseTooLarge => try writer.writeAll("the matrix of a longer step has far more in it than that of the first"),
            error.Inseparable => try writer.writeAll("two nodes are tied too tightly for single precision to tell them apart, by a resistor of micro-ohms or by a junction given far forward"),
            error.Dearer => try writer.writeAll("its steps are more work there than was told, and the processor will be done sooner"),
            error.Stopped => try writer.writeAll("it was told to"),
            else => try writer.print("its driver says {t}", .{fault}),
        } else try writer.writeAll("no driver answers");
        try writer.writeAll("; evaluate=cpu runs it on the processor");
    }
};

/// In a test, the bytes the host has for a queue's columns.
pub var host_room: u64 = std.math.maxInt(u64);

/// A queue on `backend` for launches of `kernels`. It fails to compile
/// where the build emitted no image for one of them, and `init` fails where it emitted none for `backend`.
pub fn Queue(comptime backend: Backend, comptime kernels: []const type) type {
    const on_host = backend == .cpu;
    const runtime = switch (backend) {
        .cpu => void,
        .cuda => g.runtime.cuda,
        .hip => g.runtime.hip,
    };
    return struct {
        gpa: Allocator,
        /// The host's columns, all zero at first.
        arena: std.heap.ArenaAllocator,
        context: if (on_host) void else runtime.Context,
        stream: if (on_host) void else runtime.Stream,
        /// Each kernel once it was launched: a program has an image for every model, and a circuit uses few.
        entries: if (on_host) void else Entries,
        ordinal: u32,
        buffers: std.ArrayList(if (on_host) void else runtime.Buffer),
        pinned: std.ArrayList([]u8),
        /// The bytes of its columns, and, once one had no room, what there was.
        taken: u64 = 0,
        lacked: Room = .{},

        const Self = @This();
        const Entries = @Tuple(&entryTypes(backend, kernels));

        /// A stretch of launches as a card replays it; nothing on the host.
        pub const Record = struct { graph: if (on_host) void else ?runtime.GraphExec = if (on_host) {} else null };

        /// Opens device `ordinal`; a kernel is loaded where it is first launched. The queue must not
        /// move; its owner calls `deinit`. Errors: the backend's, with nothing left open.
        pub fn init(queue: *Self, gpa: Allocator, ordinal: u32) (Error || Allocator.Error)!void {
            queue.* = .{ .gpa = gpa, .arena = .init(gpa), .context = undefined, .stream = undefined, .entries = undefined, .ordinal = ordinal, .buffers = .empty, .pinned = .empty };
            if (on_host) return;
            if (comptime !hasImages(backend)) return error.BackendUnavailable;
            queue.context = try .init(@intCast(ordinal));
            errdefer queue.context.deinit();
            queue.stream = try queue.context.createStreamNonBlocking();
            errdefer queue.stream.deinit();
            inline for (&queue.entries) |*entry| entry.* = null;
        }

        /// Waits for what is queued and frees every column.
        pub fn deinit(queue: *Self) void {
            if (!on_host) {
                queue.wait() catch {};
                for (queue.buffers.items) |*buffer| buffer.free();
                for (queue.pinned.items) |bytes| queue.context.freePinned(bytes);
                inline for (&queue.entries) |*entry| if (entry.*) |*loaded| loaded.deinit();
                queue.stream.deinit();
                queue.context.deinit();
            }
            queue.buffers.deinit(queue.gpa);
            queue.pinned.deinit(queue.gpa);
            queue.arena.deinit();
            queue.* = undefined;
        }

        /// A column of `len` elements, all zero bytes, as its kernels name it.
        pub fn column(queue: *Self, comptime T: type, len: usize) (Error || Allocator.Error)![*]T {
            const count = @max(len, 1);
            const bytes = count * @sizeOf(T);
            if (on_host) {
                if (queue.taken + bytes > host_room) {
                    queue.lacked = .{ .asked = queue.taken + bytes, .free = host_room };
                    return error.OutOfMemory;
                }
                queue.taken += bytes;
                const values = try queue.arena.allocator().alloc(T, count);
                @memset(std.mem.sliceAsBytes(values), 0);
                return values.ptr;
            }
            try queue.buffers.ensureUnusedCapacity(queue.gpa, 1);
            var buffer = queue.context.alloc(bytes) catch |err| {
                queue.lacked = try queue.room();
                queue.lacked.asked += bytes;
                return err;
            };
            queue.taken += bytes;
            queue.buffers.appendAssumeCapacity(buffer);
            try buffer.fillAsync(0, bytes, &queue.stream);
            return if (backend == .hip) @ptrCast(@alignCast(buffer.handle)) else @ptrFromInt(buffer.handle);
        }

        /// The bytes of its columns, and those a card has for them: its own and what is free now.
        pub fn room(queue: *Self) Error!Room {
            return .{ .asked = queue.taken, .free = if (on_host) host_room else queue.taken + (try queue.context.info()).mem_free };
        }

        /// `len` elements of the host's that copies read and write.
        pub fn staging(queue: *Self, comptime T: type, len: usize) (Error || Allocator.Error)![]T {
            const count = @max(len, 1);
            if (on_host) return (try queue.arena.allocator().alloc(T, count))[0..len];
            try queue.pinned.ensureUnusedCapacity(queue.gpa, 1);
            const bytes = try queue.context.allocPinned(count * @sizeOf(T));
            queue.pinned.appendAssumeCapacity(bytes);
            return @as([*]T, @ptrCast(@alignCast(bytes.ptr)))[0..len];
        }

        /// Waits, and frees the staging handed out after the first `kept` of it.
        pub fn release(queue: *Self, kept: usize) Error!void {
            try queue.wait();
            if (!on_host) while (queue.pinned.items.len > kept) queue.context.freePinned(queue.pinned.pop().?);
        }

        /// Queues a copy of `from`, which is `staging` and stays as it is until the copy ran.
        pub fn upload(queue: *Self, comptime T: type, to: [*]T, from: []const T) Error!void {
            if (from.len == 0) return;
            if (on_host) return @memcpy(to[0..from.len], from);
            var buffer = at(to);
            try buffer.uploadAtAsync(from.ptr, 0, from.len * @sizeOf(T), &queue.stream);
        }

        /// Queues a copy into `to`, which is `staging` and may be read after `wait`.
        pub fn download(queue: *Self, comptime T: type, to: []T, from: [*]const T) Error!void {
            if (to.len == 0) return;
            if (on_host) return @memcpy(to, from[0..to.len]);
            var buffer = at(from);
            try buffer.downloadAtAsync(to.ptr, 0, to.len * @sizeOf(T), &queue.stream);
        }

        /// Queues `groups` groups of `K`, one of the queue's kernels.
        pub fn launch(queue: *Self, comptime K: type, groups: u32, args: K.Args) Error!void {
            if (groups == 0) return;
            if (on_host) return group.run(K, groups, args);
            if (comptime !hasImages(backend)) unreachable; // `init` failed
            const index = comptime std.mem.findScalar(type, kernels, K) orelse @compileError("kernel '" ++ K.name ++ "' is not one of its queue's");
            var given = args;
            const entry = &queue.entries[index];
            if (entry.* == null) entry.* = try .init(@intCast(queue.ordinal));
            try entry.*.?.launchOn(&queue.stream, .{ .x = groups }, .{ .x = K.size }, 0, &.{g.interface.arg(&given)});
        }

        /// Queues what `body(context)` launches and copies on this queue. A
        /// card records it into `record` the first time and replays that from
        /// then on: the same groups, arguments and addresses, the numbers behind them as they then are.
        pub fn replay(queue: *Self, record: *Record, context: anytype, comptime body: anytype) Error!void {
            if (on_host) return body(context);
            if (record.graph == null) {
                try queue.stream.beginCapture(.relaxed);
                const ran = body(context);
                var captured = try queue.stream.endCapture();
                defer captured.deinit();
                try ran;
                record.graph = try captured.instantiate();
            }
            try record.graph.?.launch(&queue.stream);
        }

        /// Drops what `record` holds, once it ran.
        pub fn forget(queue: *Self, record: *Record) void {
            _ = queue;
            if (on_host) return;
            if (record.graph) |*graph| graph.deinit();
            record.graph = null;
        }

        /// Returns once everything queued has run.
        pub fn wait(queue: *Self) Error!void {
            if (!on_host) try queue.stream.synchronize();
        }

        // ---- private ----

        fn at(address: anytype) runtime.Buffer {
            return .{ .handle = if (backend == .hip) @ptrCast(@constCast(address)) else @intFromPtr(address) };
        }
    };
}

// ---- private ----

fn entryTypes(comptime backend: Backend, comptime kernels: []const type) [if (backend == .cpu or !hasImages(backend)) 0 else kernels.len]type {
    var types: [if (backend == .cpu or !hasImages(backend)) 0 else kernels.len]type = undefined;
    for (&types, 0..) |*Entry, index| Entry.* = ?g.RawKernel(kernels[index].name, if (backend == .cuda) .cuda else .hip);
    return types;
}
