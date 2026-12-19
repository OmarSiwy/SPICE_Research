//! The typed GPU launch of a kernel: device columns and parameters in, one
//! queued launch out. The driver takes an untyped pointer array, so the
//! argument list is generated here from the kernel's declaration and its
//! entry's signature is checked against that declaration at compile time. A
//! column of the wrong element type, a missing column or a wrong parameter
//! is a compile error at the call site.
//! Cites: build brief 4.3 ("The exec layer generates each launch's argument
//! list"); Gompute `src/host/raw.zig` at abd75e4; the round-3 spike
//! `toolchain/spike/src/exec.zig` (docs/PROVENANCE.md);
//! docs/ARCHITECTURE.md section 6.1.
//!
//! Contents:
//! - `pub fn DeviceColumn(comptime backend: Backend, comptime T: type) type`: a typed column in device memory.
//!     - `pub const Element = T`
//!     - `pub fn upload(column: *Self, values: []const T) Error!void`
//!     - `pub fn download(column: *Self, values: []T) Error!void`
//!     - `pub fn free(column: *Self) void`
//! - `pub fn DeviceArgs(comptime K: type, comptime backend: Backend) type`: the columns and parameters of one launch.
//! - `pub fn Launch(comptime K: type, comptime backend: Backend) type`: kernel `K` loaded on one device.
//!     - `pub const Args`, `pub const Column`
//!     - `pub fn init(ordinal: u32) Error!Self`
//!     - `pub fn deinit(launch: *Self) void`
//!     - `pub fn alloc(launch: *Self, len: usize) Error!Column`
//!     - `pub fn run(launch: *Self, args: Args) Error!void`
//!     - `pub fn synchronize(launch: *Self) Error!void`

const std = @import("std");
const assert = std.debug.assert;
const g = @import("gompute");
const Backend = @import("backend.zig").Backend;
const Error = @import("backend.zig").Error;
const device = @import("device.zig");

/// A column of `len` elements of `T` in the memory of one `backend` device.
/// It remembers its element type, so a launch cannot take an `f32` column
/// where its kernel declares `f64`.
pub fn DeviceColumn(comptime backend: Backend, comptime T: type) type {
    return struct {
        buffer: Runtime(backend).Buffer,
        /// Elements, not bytes.
        len: usize,

        const Self = @This();

        /// The element type of this column.
        pub const Element = T;

        /// Copies `values` to the device and returns when the copy is done.
        /// Asserts that `values.len` equals the column's length.
        pub fn upload(column: *Self, values: []const T) Error!void {
            assert(values.len == column.len);
            if (values.len == 0) return;
            try column.buffer.upload(values.ptr, values.len * @sizeOf(T));
        }

        /// Copies the column into `values` and returns when the copy is done.
        /// Asserts that `values.len` equals the column's length.
        pub fn download(column: *Self, values: []T) Error!void {
            assert(values.len == column.len);
            if (values.len == 0) return;
            try column.buffer.download(values.ptr, values.len * @sizeOf(T));
        }

        /// Releases the device memory. The column must not be used afterwards.
        pub fn free(column: *Self) void {
            column.buffer.free();
            column.* = undefined;
        }
    };
}

/// The columns and parameters of one launch of kernel `K`: the same shape as
/// `HostArgs(K)`, with device columns in place of slices.
pub fn DeviceArgs(comptime K: type, comptime backend: Backend) type {
    return struct {
        inputs: [K.input_count]*DeviceColumn(backend, K.Scalar),
        outputs: [K.output_count]*DeviceColumn(backend, K.Scalar),
        params: K.Params,
    };
}

/// Kernel `K` loaded on one device of `backend`. Fails to compile when
/// `backend` is `.cpu` (use `map`), when the build emitted no image for
/// `backend`, or when `K.entry`'s parameter list is not the flattening of
/// `K`'s declaration: `input_count` then `output_count` column pointers, a
/// `u64` count, then every field of `K.Params` in order.
pub fn Launch(comptime K: type, comptime backend: Backend) type {
    comptime checkEntry(K);
    const Raw = g.RawKernel(K.name, gomputeBackend(backend));
    const parameter_count = K.input_count + K.output_count + 1 + @typeInfo(K.Params).@"struct".field_names.len;
    return struct {
        raw: Raw,

        const Self = @This();

        /// The argument of `run`.
        pub const Args = DeviceArgs(K, backend);
        /// The column type this launch reads and writes.
        pub const Column = DeviceColumn(backend, K.Scalar);

        /// Loads the kernel on device `ordinal`. Handles on one device share
        /// one context and one compiled image, so this is cheap after the
        /// first. Caller must `deinit` the result.
        /// Errors: `InitFailed` when no driver loads, `NoDevice` when
        /// `ordinal` names no device, `ModuleLoadFailed` or `KernelNotFound`
        /// when the image does not load on this card.
        pub fn init(ordinal: u32) Error!Self {
            assert(ordinal <= std.math.maxInt(c_int));
            return .{ .raw = try Raw.init(@intCast(ordinal)) };
        }

        /// Drops this handle. Columns allocated through it stay valid until freed.
        pub fn deinit(launch: *Self) void {
            launch.raw.deinit();
            launch.* = undefined;
        }

        /// Allocates a column of `len` elements on this launch's device.
        /// Caller owns the column and must `free` it.
        pub fn alloc(launch: *Self, len: usize) Error!Column {
            return .{ .buffer = try launch.raw.alloc(len * @sizeOf(K.Scalar)), .len = len };
        }

        /// Queues one launch of the kernel over every element of `args` and
        /// returns once it is queued, not once it has run: `synchronize`
        /// waits. An empty range queues nothing.
        /// Asserts that all columns have the same length.
        pub fn run(launch: *Self, args: Args) Error!void {
            var count: u64 = if (K.output_count > 0) args.outputs[0].len else args.inputs[0].len;
            for (args.inputs) |column| assert(column.len == count);
            for (args.outputs) |column| assert(column.len == count);
            if (count == 0) return;

            // The driver reads each argument through its pointer while it
            // queues the launch, so the storage must live until `launch` returns.
            var params = args.params;
            var pointers: [parameter_count]g.interface.Arg = undefined;
            var next: usize = 0;
            for (args.inputs) |column| {
                pointers[next] = column.buffer.argPtr();
                next += 1;
            }
            for (args.outputs) |column| {
                pointers[next] = column.buffer.argPtr();
                next += 1;
            }
            pointers[next] = g.interface.arg(&count);
            next += 1;
            inline for (@typeInfo(K.Params).@"struct".field_names) |field| {
                pointers[next] = g.interface.arg(&@field(params, field));
                next += 1;
            }
            assert(next == parameter_count);
            try launch.raw.launch(g.Dim3.linear(count, device.block_size), .{ .x = device.block_size }, 0, &pointers);
        }

        /// Blocks until every launch and copy queued on this device is done.
        pub fn synchronize(launch: *Self) Error!void {
            return launch.raw.synchronize();
        }
    };
}

// ---- private ----

/// The driver bindings of a GPU backend.
fn Runtime(comptime backend: Backend) type {
    return switch (backend) {
        .cuda => g.runtime.cuda,
        .hip => g.runtime.hip,
        .cpu => @compileError("a device column lives on a GPU backend; on the CPU a column is a slice"),
    };
}

fn gomputeBackend(comptime backend: Backend) g.Backend {
    return switch (backend) {
        .cuda => .cuda,
        .hip => .hip,
        .cpu => @compileError("Launch is for GPU backends; run a kernel on the CPU with map"),
    };
}

/// Fails the build unless every field of `K.Params` is a float or an integer
/// and `K.entry` takes exactly the flattening of `K`'s declaration, naming
/// the kernel and the first parameter that differs.
fn checkEntry(comptime K: type) void {
    const params = @typeInfo(K.Params).@"struct";
    const column_count = K.input_count + K.output_count;
    const expected_len = column_count + 1 + params.field_names.len;
    const actual = @typeInfo(@TypeOf(K.entry)).@"fn".param_types;
    if (actual.len != expected_len) @compileError(std.fmt.comptimePrint(
        "kernel '{s}': entry takes {d} parameters, its declaration needs {d} " ++
            "({d} input columns, {d} output columns, the count, {d} parameters)",
        .{ K.name, actual.len, expected_len, K.input_count, K.output_count, params.field_names.len },
    ));
    for (params.field_names, params.field_types) |field, Field| switch (@typeInfo(Field)) {
        .float, .int => {},
        else => @compileError("kernel '" ++ K.name ++ "': parameter '" ++ field ++ "' is " ++ @typeName(Field) ++
            ", and a kernel parameter is a float or an integer passed by value"),
    };
    for (actual, 0..) |Actual, position| {
        const Expected = if (position < column_count)
            device.Global(K.Scalar)
        else if (position == column_count)
            u64
        else
            params.field_types[position - column_count - 1];
        if (Actual != Expected) @compileError(std.fmt.comptimePrint(
            "kernel '{s}': entry parameter {d} is {s}, its declaration needs {s}",
            .{ K.name, position, @typeName(Actual orelse void), @typeName(Expected) },
        ));
    }
}
