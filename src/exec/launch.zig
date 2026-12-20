//! The typed GPU launch of a kernel: device columns and parameters in, one
//! queued launch out. The driver takes an untyped pointer array, so the
//! argument list is generated here from the entry's signature: `Launch`
//! for a kernel under the kernel contract (its entry checked against the
//! declaration at compile time), `EntryLaunch` for a hand-written entry
//! whose columns are of several element types. A column of the wrong
//! element type, a missing column or a wrong parameter is a compile error
//! at the call site.
//! Cites: build brief 4.3 ("The exec layer generates each launch's argument
//! list"); Gompute `src/host/raw.zig` at abd75e4; the round-3 spike
//! `toolchain/spike/src/exec.zig` (docs/PROVENANCE.md);
//! docs/ARCHITECTURE.md section 6.1.
//!
//! Contents:
//! - `pub fn DeviceColumn(comptime backend: Backend, comptime T: type) type`: a typed column in device memory.
//!     - `pub const Element = T`
//!     - `pub fn alloc(ordinal: u32, len: usize) Error!Self`
//!     - `pub fn upload(column: *Self, values: []const T) Error!void`
//!     - `pub fn download(column: *Self, values: []T) Error!void`
//!     - `pub fn free(column: *Self) void`
//! - `pub fn DeviceArgs(comptime K: type, comptime backend: Backend) type`: the columns and parameters of one launch.
//! - `pub fn EntryLaunch(comptime name: [:0]const u8, comptime entry: anytype, comptime backend: Backend) type`: a hand-written entry loaded on one device.
//!     - `pub const Args`
//!     - `pub fn init(ordinal: u32) Error!Self`
//!     - `pub fn deinit(launch: *Self) void`
//!     - `pub fn alloc(launch: *Self, comptime T: type, len: usize) Error!DeviceColumn(backend, T)`
//!     - `pub fn run(launch: *Self, args: Args) Error!void`
//!     - `pub fn synchronize(launch: *Self) Error!void`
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

        /// Allocates `len` elements on device `ordinal`, valid for every
        /// launch on that device. Caller owns the column and must `free` it.
        /// Errors: as `Launch.init`, and `AllocFailed` when the device is full.
        pub fn alloc(ordinal: u32, len: usize) Error!Self {
            assert(ordinal <= std.math.maxInt(c_int));
            assert(len > 0);
            var context = try Runtime(backend).Context.init(@intCast(ordinal));
            defer context.deinit();
            return .{ .buffer = try context.alloc(len * @sizeOf(T)), .len = len };
        }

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

/// The hand-written GPU entry `entry`, exported as `name`, loaded on one
/// device of `backend`: the launch of an entry whose columns are of several
/// element types (an index table beside a value plane), which `Launch`'s one
/// `Scalar` cannot describe. Its argument is a tuple in the entry's own
/// parameter order, made from the entry's signature: a
/// `*DeviceColumn(backend, T)` for each column parameter `Global(T)`, the
/// value itself for every other. The grid has one thread per unit of the
/// entry's first `u64` parameter, the count every entry of the kernel root
/// compares its thread index with. Fails to compile when `backend` is
/// `.cpu`, when the build emitted no image for `backend`, or when the entry
/// has no `u64` parameter.
pub fn EntryLaunch(comptime name: [:0]const u8, comptime entry: anytype, comptime backend: Backend) type {
    const parameters = @typeInfo(@TypeOf(entry)).@"fn".param_types;
    const count_at = comptime countPosition(name, parameters);
    const Raw = g.RawKernel(name, gomputeBackend(backend));
    return struct {
        raw: Raw,

        const Self = @This();

        /// The argument of `run`: one field per parameter of the entry.
        pub const Args = ArgsOf(backend, parameters);

        /// Loads the entry on device `ordinal`. Handles on one device share
        /// one context and one compiled image, so this is cheap after the
        /// first. Caller must `deinit` the result.
        /// Errors: as `Launch.init`.
        pub fn init(ordinal: u32) Error!Self {
            assert(ordinal <= std.math.maxInt(c_int));
            return .{ .raw = try Raw.init(@intCast(ordinal)) };
        }

        /// Drops this handle. Columns allocated through it stay valid until freed.
        pub fn deinit(launch: *Self) void {
            launch.raw.deinit();
            launch.* = undefined;
        }

        /// Allocates a column of `len` elements of `T` on this launch's
        /// device. Caller owns the column and must `free` it.
        pub fn alloc(launch: *Self, comptime T: type, len: usize) Error!DeviceColumn(backend, T) {
            return .{ .buffer = try launch.raw.alloc(len * @sizeOf(T)), .len = len };
        }

        /// Queues one launch of the entry and returns once it is queued,
        /// not once it has run: `synchronize` waits. A count of zero queues
        /// nothing. The columns must outlive the launch.
        pub fn run(launch: *Self, args: Args) Error!void {
            // The driver reads each argument through its pointer while it
            // queues the launch, so the storage must live until `launch` returns.
            var values = args;
            var pointers: [parameters.len]g.interface.Arg = undefined;
            inline for (parameters, 0..) |Parameter, position| {
                pointers[position] = if (comptime columnElement(Parameter) != null)
                    values[position].buffer.argPtr()
                else
                    g.interface.arg(&values[position]);
            }
            const count: u64 = values[count_at];
            if (count == 0) return;
            assert(pointers.len == parameters.len);
            try launch.raw.launch(g.Dim3.linear(count, device.block_size), .{ .x = device.block_size }, 0, &pointers);
        }

        /// Blocks until every launch and copy queued on this device is done.
        pub fn synchronize(launch: *Self) Error!void {
            return launch.raw.synchronize();
        }
    };
}

/// Kernel `K` loaded on one device of `backend`. Fails to compile when
/// `backend` is `.cpu` (use `map`), when the build emitted no image for
/// `backend`, or when `K.entry`'s parameter list is not the flattening of
/// `K`'s declaration: `input_count` then `output_count` column pointers, a
/// `u64` count, then every field of `K.Params` in order.
pub fn Launch(comptime K: type, comptime backend: Backend) type {
    comptime checkEntry(K);
    const Entry = EntryLaunch(K.name, K.entry, backend);
    const column_count = K.input_count + K.output_count;
    return struct {
        entry: Entry,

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
            return .{ .entry = try .init(ordinal) };
        }

        /// Drops this handle. Columns allocated through it stay valid until freed.
        pub fn deinit(launch: *Self) void {
            launch.entry.deinit();
            launch.* = undefined;
        }

        /// Allocates a column of `len` elements on this launch's device.
        /// Caller owns the column and must `free` it.
        pub fn alloc(launch: *Self, len: usize) Error!Column {
            return launch.entry.alloc(K.Scalar, len);
        }

        /// Queues one launch of the kernel over every element of `args` and
        /// returns once it is queued, not once it has run: `synchronize`
        /// waits. An empty range queues nothing.
        /// Asserts that all columns have the same length.
        pub fn run(launch: *Self, args: Args) Error!void {
            const count: u64 = if (K.output_count > 0) args.outputs[0].len else args.inputs[0].len;
            for (args.inputs) |column| assert(column.len == count);
            for (args.outputs) |column| assert(column.len == count);
            var flat: Entry.Args = undefined;
            inline for (args.inputs, 0..) |column, input| flat[input] = column;
            inline for (args.outputs, 0..) |column, output| flat[K.input_count + output] = column;
            flat[column_count] = count;
            inline for (@typeInfo(K.Params).@"struct".field_names, column_count + 1..) |field, position| {
                flat[position] = @field(args.params, field);
            }
            return launch.entry.run(flat);
        }

        /// Blocks until every launch and copy queued on this device is done.
        pub fn synchronize(launch: *Self) Error!void {
            return launch.entry.synchronize();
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

/// The element type of a column parameter `Global(T)`, or null for a scalar.
fn columnElement(comptime Parameter: ?type) ?type {
    const P = Parameter orelse @compileError("an entry parameter of a generic type cannot be launched");
    return switch (@typeInfo(P)) {
        .pointer => |pointer| pointer.child,
        else => null,
    };
}

/// The tuple of one launch of an entry with `parameters`: a device column
/// for each column parameter, the parameter's own type for each other.
fn ArgsOf(comptime backend: Backend, comptime parameters: []const ?type) type {
    var fields: [parameters.len]type = undefined;
    for (&fields, parameters) |*field, Parameter| {
        field.* = if (columnElement(Parameter)) |T| *DeviceColumn(backend, T) else Parameter.?;
    }
    return @Tuple(&fields);
}

/// The position of the first `u64` parameter: the entry's thread count.
fn countPosition(comptime name: []const u8, comptime parameters: []const ?type) usize {
    for (parameters, 0..) |Parameter, position| {
        if (Parameter == u64) return position;
    }
    @compileError("entry '" ++ name ++ "' has no u64 parameter to size its grid by");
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
