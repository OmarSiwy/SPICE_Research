//! Suite: the bitwise oracle of every GPU entry the kernel root exports. Per
//! entry: inputs drawn from a fixed seed, the host's width-1 run of the same
//! body, and, where a CUDA device opens, the card's run of the emitted image;
//! every output element of the card must carry the host's bits. A NaN
//! matches any NaN: IEEE 754 leaves the payload and sign of a produced NaN
//! open, and the two machines produce different ones (docs/DECISIONS.md
//! G2). One test per entry, so a card's record is per entry; a card model
//! passes only when every test here passes on it. Without a CUDA device a
//! test proves only that its launch compiles: enough for `zig build test`,
//! a failure of the installed `gpu-oracle`.
//! Cites: build brief 5 (step 8, the first run on a rented card) and 4.10;
//! docs/REQUESTS.md request 11; docs/ARCHITECTURE.md section 6.1.
//!
//! Contents: tests only.

const std = @import("std");
const testing = std.testing;
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const laneIndex = core.lanes.laneIndex;
const exec = @import("exec");
const device = @import("device");
const kernel = @import("kernel");
const solver = @import("solver");
const contract = device.contract;
const Lanes = core.lanes.Lanes;
const sparse_lu = solver.linear.sparse_lu;
const dense_lu = solver.linear.dense_lu;
const newton = solver.nonlinear.newton;

/// Elements of one kernel run: three blocks and a partial one, so the guard
/// of the last block is exercised.
const length = 3 * exec.device.block_size + 7;
/// Lanes of one solver run: two blocks, the second partial.
const lane_count = exec.device.block_size + 44;

/// Every entry this suite runs on a card, one test each below.
const covered = [_][]const u8{
    "sample_exponential",
    "rt_linearize",      "rt_residual",     "lrs_linearize",   "lrs_residual",
    "sql_linearize",     "sql_residual",    "cnl_linearize",   "cnl_residual",
    "em1_linearize",     "em1_residual",    "cubic_linearize", "cubic_residual",
    "toggle_linearize",  "toggle_residual", "nand_linearize",  "nand_residual",
    "gather",            "reduce",          "em1_limit",       "em1_shift",
    "sql_limit",         "sql_shift",       "sum2",            "sum3",
    "lu_factor",         "lu_solve",        "lu_replay",       "lu_replay_solve",
    "apply_matrix",      "newton_update",
};

/// Device columns made for one test on device 0, freed together.
const Card = struct {
    gpa: Allocator,
    /// Each column is its own allocation, so a pointer handed out stays valid.
    f64_columns: std.ArrayList(*exec.DeviceColumn(.cuda, f64)) = .empty,
    u32_columns: std.ArrayList(*exec.DeviceColumn(.cuda, u32)) = .empty,
    /// What `get` downloaded, freed with the columns: each allocation's
    /// bytes at the alignment it was made with, so the free matches it.
    read: std.ArrayList([]align(read_alignment.toByteUnits()) u8) = .empty,

    const read_alignment: std.mem.Alignment = .of(f64);

    fn init(gpa: Allocator) Card {
        return .{ .gpa = gpa };
    }

    fn deinit(card: *Card) void {
        inline for (.{ &card.f64_columns, &card.u32_columns }) |list| {
            for (list.items) |column| {
                column.free();
                card.gpa.destroy(column);
            }
            list.deinit(card.gpa);
        }
        for (card.read.items) |bytes| card.gpa.free(bytes);
        card.read.deinit(card.gpa);
    }

    /// A column of `len` elements of `T`, each zero.
    fn zeros(card: *Card, comptime T: type, len: usize) !*exec.DeviceColumn(.cuda, T) {
        const values = try card.gpa.alloc(T, len);
        defer card.gpa.free(values);
        @memset(values, 0);
        return card.put(T, values);
    }

    /// A column holding `values`.
    fn put(card: *Card, comptime T: type, values: []const T) !*exec.DeviceColumn(.cuda, T) {
        const list = switch (T) {
            f64 => &card.f64_columns,
            u32 => &card.u32_columns,
            else => @compileError("no column list for " ++ @typeName(T)),
        };
        try list.ensureUnusedCapacity(card.gpa, 1);
        const column = try card.gpa.create(exec.DeviceColumn(.cuda, T));
        errdefer card.gpa.destroy(column);
        column.* = try .alloc(0, values.len);
        errdefer column.free();
        try column.upload(values);
        list.appendAssumeCapacity(column);
        return column;
    }

    /// What `column` holds once every queued launch is done.
    fn get(card: *Card, comptime T: type, column: *exec.DeviceColumn(.cuda, T)) ![]const T {
        comptime assert(@alignOf(T) <= read_alignment.toByteUnits());
        try card.read.ensureUnusedCapacity(card.gpa, 1);
        const bytes = try card.gpa.alignedAlloc(u8, read_alignment, column.len * @sizeOf(T));
        card.read.appendAssumeCapacity(bytes);
        const values = std.mem.bytesAsSlice(T, bytes);
        try column.download(values);
        return values;
    }
};

/// A random sparse system of 41 unknowns, diagonally dominant in every lane
/// but lane 5, whose diagonal entry in column 3 is 1e-30: its pattern and
/// slot values.
const System = struct {
    assembly: core.pattern.Assembly,
    values: []f64,

    fn init(gpa: Allocator, seed: u64) !System {
        const n = 41;
        var prng: std.Random.DefaultPrng = .init(seed);
        const random = prng.random();
        var rows: std.ArrayList(core.UnknownId) = .empty;
        defer rows.deinit(gpa);
        var columns: std.ArrayList(core.UnknownId) = .empty;
        defer columns.deinit(gpa);
        for (0..n) |column| {
            try rows.append(gpa, .from(@intCast(column)));
            try columns.append(gpa, .from(@intCast(column)));
            for (0..3) |_| {
                const row = random.uintLessThan(u32, n);
                if (row == column) continue;
                try rows.appendSlice(gpa, &.{ .from(row), .from(@intCast(column)) });
                try columns.appendSlice(gpa, &.{ .from(@intCast(column)), .from(row) });
            }
        }
        var assembly = try core.pattern.build(gpa, n, rows.items, columns.items);
        errdefer assembly.deinit(gpa);
        const pattern = assembly.pattern;
        const values = try gpa.alloc(f64, @as(usize, pattern.slotCount()) * lane_count);
        for (0..n) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            const diagonal = pattern.row_of[slot].index() == column;
            for (0..lane_count) |lane| {
                const tiny = diagonal and lane == 5 and column == 3;
                values[laneIndex(slot, lane, lane_count)] = if (tiny) 1e-30 else if (diagonal) 8 + random.float(f64) else random.float(f64) - 0.5;
            }
        };
        return .{ .assembly = assembly, .values = values };
    }

    fn deinit(system: *System, gpa: Allocator) void {
        system.assembly.deinit(gpa);
        gpa.free(system.values);
        system.* = undefined;
    }
};

/// A dense factor of `System`'s pattern on the host, lane 5's fourth column
/// zeroed so that it is singular, with a right-hand side per lane.
const Dense = struct {
    system: System,
    symbolic: dense_lu.Symbolic,
    numeric: dense_lu.Numeric,
    rhs: []f64,
    pool: exec.Pool,

    /// The planes `lu_factor` wrote on the card.
    const Factored = struct {
        factors: *exec.DeviceColumn(.cuda, f64),
        pivots: *exec.DeviceColumn(.cuda, u32),
        estimates: *exec.DeviceColumn(.cuda, f64),
        singular: *exec.DeviceColumn(.cuda, u32),
    };

    fn init(gpa: Allocator) !Dense {
        var system = try System.init(gpa, 0xde05);
        errdefer system.deinit(gpa);
        const pattern = system.assembly.pattern;
        for (pattern.column_starts[3]..pattern.column_starts[4]) |slot| system.values[slot * lane_count + 5] = 0;
        var symbolic = try dense_lu.Symbolic.init(gpa, pattern);
        errdefer symbolic.deinit(gpa);
        var numeric = try dense_lu.Numeric.init(gpa, symbolic, lane_count);
        errdefer numeric.deinit(gpa);
        var prng: std.Random.DefaultPrng = .init(0xde06);
        const rhs = try randomColumn(gpa, prng.random(), @as(usize, symbolic.n) * lane_count);
        errdefer gpa.free(rhs);
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        errdefer pool.deinit(gpa);
        dense_lu.factor(symbolic, &numeric, system.values, 1e-13, &pool, .w1);
        return .{ .system = system, .symbolic = symbolic, .numeric = numeric, .rhs = rhs, .pool = pool };
    }

    fn deinit(dense: *Dense, gpa: Allocator) void {
        dense.pool.deinit(gpa);
        gpa.free(dense.rhs);
        dense.numeric.deinit(gpa);
        dense.symbolic.deinit(gpa);
        dense.system.deinit(gpa);
        dense.* = undefined;
    }

    /// Runs `lu_factor` on the card over the same values and returns its planes.
    fn onCard(dense: *Dense, launch: anytype, on_card: *Card) !Factored {
        const n: usize = dense.symbolic.n;
        const factored: Factored = .{
            .factors = try on_card.zeros(f64, n * n * lane_count),
            .pivots = try on_card.zeros(u32, n * lane_count),
            .estimates = try on_card.zeros(f64, 2 * lane_count),
            .singular = try on_card.zeros(u32, lane_count),
        };
        try launch.run(.{
            try on_card.put(f64, dense.system.values), try on_card.put(u32, dense.symbolic.entry_of_slot),
            factored.factors,                          factored.pivots,
            factored.estimates,                        factored.singular,
            lane_count,                                dense.symbolic.entry_of_slot.len,
            n,                                         1e-13,
        });
        return factored;
    }
};

/// A sparse replay of `System` on the host, each lane at width 1 on the
/// symbolic step's frozen structure, with a right-hand side per lane. Lane
/// 5's row 3 holds only its diagonal of 1e-30, so that pivot stays tiny
/// under a column of order one and the lane fails its threshold.
const Sparse = struct {
    system: System,
    symbolic: sparse_lu.Symbolic,
    planes: struct { lower: []f64, upper: []f64, diagonal: []f64, work: []f64 },
    estimates: []f64,
    failed: []bool,
    rhs: []f64,

    const relative = 1e-3;
    const absolute = 0;

    /// The planes `lu_replay` wrote on the card.
    const Factored = struct {
        lower: *exec.DeviceColumn(.cuda, f64),
        upper: *exec.DeviceColumn(.cuda, f64),
        diagonal: *exec.DeviceColumn(.cuda, f64),
        work: *exec.DeviceColumn(.cuda, f64),
        estimates: *exec.DeviceColumn(.cuda, f64),
        failed: *exec.DeviceColumn(.cuda, u32),
    };

    fn init(gpa: Allocator) !Sparse {
        var system = try System.init(gpa, 0x5a12);
        errdefer system.deinit(gpa);
        const pattern = system.assembly.pattern;
        for (0..pattern.unknownCount()) |column| for (pattern.column_starts[column]..pattern.column_starts[column + 1]) |slot| {
            if (pattern.row_of[slot].index() == 3 and column != 3) system.values[slot * lane_count + 5] = 0;
        };
        var symbolic = try sparse_lu.Symbolic.init(gpa, pattern, .minimum_degree);
        errdefer symbolic.deinit(gpa);
        const n: usize = symbolic.n;
        const words = try gpa.alloc(f64, (symbolic.lower_steps.len + symbolic.upper_steps.len + 3 * n + 2) * lane_count);
        errdefer gpa.free(words);
        const failed = try gpa.alloc(bool, lane_count);
        errdefer gpa.free(failed);
        var sparse: Sparse = .{
            .system = system,
            .symbolic = symbolic,
            .planes = undefined,
            .estimates = undefined,
            .failed = failed,
            .rhs = undefined,
        };
        var rest = words;
        inline for (.{ "lower", "upper", "diagonal", "work" }, .{ symbolic.lower_steps.len, symbolic.upper_steps.len, n, n }) |name, entries| {
            @field(sparse.planes, name) = rest[0 .. entries * lane_count];
            rest = rest[entries * lane_count ..];
        }
        sparse.estimates = rest[0 .. 2 * lane_count];
        sparse.rhs = rest[2 * lane_count ..];
        assert(sparse.rhs.len == n * lane_count);
        var prng: std.Random.DefaultPrng = .init(0x5a13);
        for (sparse.rhs) |*value| value.* = prng.random().float(f64) * 2 - 1;
        @memset(sparse.planes.work, 0);
        for (failed, 0..) |*flag, lane| {
            flag.* = sparse_lu.refactorLanes(Lanes(f64, 1), &sparse.symbolic, system.values, sparse.planes, sparse.estimates[0..lane_count], sparse.estimates[lane_count..], n, lane_count, lane, relative, absolute);
        }
        return sparse;
    }

    fn deinit(sparse: *Sparse, gpa: Allocator) void {
        const n: usize = sparse.symbolic.n;
        const total = (sparse.symbolic.lower_steps.len + sparse.symbolic.upper_steps.len + 3 * n + 2) * lane_count;
        gpa.free(sparse.planes.lower.ptr[0..total]);
        gpa.free(sparse.failed);
        sparse.symbolic.deinit(gpa);
        sparse.system.deinit(gpa);
        sparse.* = undefined;
    }

    /// Runs `lu_replay` on the card over the same values and returns its planes.
    fn onCard(sparse: *Sparse, launch: anytype, on_card: *Card) !Factored {
        const symbolic = &sparse.symbolic;
        const n: usize = symbolic.n;
        const factored: Factored = .{
            .lower = try on_card.zeros(f64, sparse.planes.lower.len),
            .upper = try on_card.zeros(f64, sparse.planes.upper.len),
            .diagonal = try on_card.zeros(f64, n * lane_count),
            .work = try on_card.zeros(f64, n * lane_count),
            .estimates = try on_card.zeros(f64, 2 * lane_count),
            .failed = try on_card.zeros(u32, lane_count),
        };
        try launch.run(.{
            try on_card.put(u32, symbolic.column_starts),  try on_card.put(u32, symbolic.column_of_step),
            try on_card.put(u32, symbolic.step_of_slot),   try on_card.put(u32, symbolic.steps_by_level),
            try on_card.put(u32, symbolic.lower_starts),   try on_card.put(u32, symbolic.lower_steps),
            try on_card.put(u32, symbolic.upper_starts),   try on_card.put(u32, symbolic.upper_steps),
            try on_card.put(f64, sparse.system.values),    factored.lower,
            factored.upper,                                factored.diagonal,
            factored.work,                                 factored.estimates,
            factored.failed,                               lane_count,
            n,                                             relative,
            absolute,
        });
        return factored;
    }
};

// ---- private ----

/// The input columns of one run of kernel `K`, drawn from a seed in [-1, 1).
fn Inputs(comptime K: type) type {
    return struct {
        columns: [K.input_count][]f64,

        const Self = @This();

        fn init(gpa: Allocator, seed: u64) !Self {
            var prng: std.Random.DefaultPrng = .init(seed);
            var inputs: Self = undefined;
            var made: usize = 0;
            errdefer for (inputs.columns[0..made]) |column| gpa.free(column);
            for (&inputs.columns) |*column| {
                column.* = try randomColumn(gpa, prng.random(), length);
                made += 1;
            }
            return inputs;
        }

        fn deinit(inputs: *Self, gpa: Allocator) void {
            for (inputs.columns) |column| gpa.free(column);
            inputs.* = undefined;
        }
    };
}

/// Whether a CUDA device is there to judge. None is an error under any
/// runner but `tests/runner.zig`, which says that it runs on any host.
fn cardOpens() error{NoCudaDevice}!bool {
    if (exec.capability(.cuda).available()) return true;
    return if (@hasDecl(@import("root"), "runs_on_any_host")) false else error.NoCudaDevice;
}

/// Expects the card's run of `K` over `inputs` to carry the bits of the
/// host's width-1 run. Returns without a CUDA device.
fn expectOnCard(comptime K: type, inputs: Inputs(K), params: K.Params) !void {
    const gpa = testing.allocator;
    const Launch = exec.EntryLaunch(K.name, K.entry, .cuda);
    const column_count = K.input_count + K.output_count;
    const expected = try gpa.alloc(f64, K.output_count * length);
    defer gpa.free(expected);
    var args: exec.HostArgs(K) = .{ .inputs = undefined, .outputs = undefined, .params = params };
    for (&args.inputs, inputs.columns) |*column, input| column.* = input;
    for (&args.outputs, 0..) |*column, output| column.* = expected[output * length ..][0..length];
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    exec.map(K, &pool, .w1, args);
    if (!try cardOpens()) return;

    var launch: Launch = try .init(0);
    defer launch.deinit();
    var columns: [column_count]exec.DeviceColumn(.cuda, K.Scalar) = undefined;
    var made: usize = 0;
    defer for (columns[0..made]) |*column| column.free();
    for (&columns) |*column| {
        column.* = try launch.alloc(K.Scalar, length);
        made += 1;
    }
    for (columns[0..K.input_count], inputs.columns) |*on_card, values| try on_card.upload(values);
    // The declaration laid flat: an entry with another list does not compile here.
    var flat: Launch.Args = undefined;
    if (flat.len != column_count + 1 + @typeInfo(K.Params).@"struct".field_names.len) @compileError("the entry of '" ++ K.name ++ "' takes another list than its declaration laid flat");
    inline for (&columns, 0..) |*on_card, position| flat[position] = on_card;
    flat[column_count] = length;
    inline for (@typeInfo(K.Params).@"struct".field_names, column_count + 1..) |field, position| flat[position] = @field(params, field);
    try launch.run(flat);
    try launch.synchronize();
    const actual = try gpa.alloc(f64, length);
    defer gpa.free(actual);
    for (columns[K.input_count..], 0..) |*on_card, output| {
        try on_card.download(actual);
        try expectSameBits(expected[output * length ..][0..length], actual);
    }
}

/// The evaluation kernel of hand-written model `kind` in `mode`: unknowns in
/// -0.4 V to 1.2 V, instance fields from half to twice their defaults,
/// committed state in [0, 1), the cards of `tests/devices.zig`.
fn expectEvaluation(comptime kind: device.HandWritten, comptime mode: contract.Mode) !void {
    @setEvalBranchQuota(1_000_000);
    const D = device.Device(kind);
    const K = kernel.evaluate.Evaluate(D, mode);
    const unknown_count = contract.unknownCount(D);
    const field_names = @typeInfo(D.Instance).@"struct".field_names;
    const defaults: D.Instance = .{};
    var inputs = try Inputs(K).init(testing.allocator, 0x9e0 + @as(u64, @backingInt(kind)));
    defer inputs.deinit(testing.allocator);
    for (inputs.columns[0..unknown_count]) |column| for (column) |*value| {
        value.* = value.* * 0.8 + 0.4;
    };
    inline for (field_names, unknown_count..) |field, input| for (inputs.columns[input]) |*value| {
        value.* = @field(defaults, field) * (1.25 + 0.75 * value.*);
    };
    for (inputs.columns[unknown_count + field_names.len ..]) |column| for (column) |*value| {
        value.* = 0.5 + 0.5 * value.*;
    };
    try expectOnCard(K, inputs, cardOf(kind));
}

/// A limit or shift kernel `K` of a limiting model: every column in -0.4 to 1.2.
fn expectLimiting(comptime K: type, params: K.Params) !void {
    @setEvalBranchQuota(1_000_000);
    var inputs = try Inputs(K).init(testing.allocator, 0x11e + K.input_count);
    defer inputs.deinit(testing.allocator);
    for (inputs.columns) |column| for (column) |*value| {
        value.* = value.* * 0.8 + 0.4;
    };
    try expectOnCard(K, inputs, params);
}

/// A card per model with every temperature away from its nominal, as `tests/devices.zig` uses.
fn cardOf(comptime kind: device.HandWritten) device.Device(kind).Model {
    return switch (kind) {
        .rt => .{ .tc1 = 1e-3, .tnom = 300, .temperature = 345 },
        .cnl => .{ .a = 0.1 },
        .lrs => .{ .temperature = 310 },
        .sql => .{ .vth = 0.5, .lambda = 0.05, .gamma = 0.667, .temperature = 310 },
        .em1 => .{ .bf = 100, .br = 2, .temperature = 310 },
        .cubic => .{},
        .toggle => .{ .threshold = 0.45, .low = 0.1, .high = 1.1, .conductance = 2e-3, .capacitance = 3e-12 },
        .nand => .{ .threshold = 0.55, .low = 0.05, .high = 0.95, .conductance = 5e-4, .capacitance = 2e-12 },
    };
}

fn randomColumn(gpa: Allocator, random: std.Random, len: usize) ![]f64 {
    const column = try gpa.alloc(f64, len);
    for (column) |*value| value.* = random.float(f64) * 2 - 1;
    return column;
}

/// Bit for bit, a NaN matching any NaN; names the first element that differs.
fn expectSameBits(expected: []const f64, actual: []const f64) !void {
    try testing.expectEqual(expected.len, actual.len);
    for (expected, actual, 0..) |want, have, element| {
        if (@as(u64, @bitCast(want)) == @as(u64, @bitCast(have))) continue;
        if (std.math.isNan(want) and std.math.isNan(have)) continue;
        std.debug.print("element {d}: expected {x}, found {x}\n", .{ element, @as(u64, @bitCast(want)), @as(u64, @bitCast(have)) });
        return error.TestExpectedEqual;
    }
}

/// Whether `name` is one of `names`.
fn listed(names: []const []const u8, name: []const u8) bool {
    for (names) |candidate| if (std.mem.eql(u8, candidate, name)) return true;
    return false;
}

// ---- tests ----

test "gpu oracle: the suite covers exactly the entries the kernel root exports" {
    // Oracle: the kernel root's own list. Name lists compared both ways, not counts.
    const exported = comptime names: {
        var names: [kernel.exported.len][]const u8 = undefined;
        for (kernel.exported, &names) |K, *name| name.* = K.name;
        break :names names;
    };
    for (exported) |name| if (!listed(&covered, name)) {
        std.debug.print("entry {s} is exported and has no oracle test\n", .{name});
        return error.TestUnexpectedResult;
    };
    for (covered) |name| if (!listed(&exported, name)) {
        std.debug.print("oracle test {s} names no exported entry\n", .{name});
        return error.TestUnexpectedResult;
    };
    try testing.expectEqual(exported.len, covered.len);
}

test "gpu oracle: sample_exponential" {
    const K = kernel.exponential;
    var inputs = try Inputs(K).init(testing.allocator, 0x9d0c);
    defer inputs.deinit(testing.allocator);
    const specials = [_]f64{ std.math.nan(f64), std.math.inf(f64), -std.math.inf(f64), 0.0, -0.0, 4.9e-324, 1e300, -1e300 };
    for (inputs.columns[0], inputs.columns[1], 0..) |*voltage, *scale, element| {
        voltage.* = if (element % 7 == 3) specials[element / 7 % specials.len] else voltage.* * 1.4 + 0.4;
        scale.* = 1e-14 * (1 + @abs(scale.*));
    }
    try expectOnCard(K, inputs, .{ .thermal_voltage = 0.025852, .slope = 1e-12, .limit = 0.8 });
}

test "gpu oracle: rt_linearize" {
    try expectEvaluation(.rt, .linearize);
}
test "gpu oracle: rt_residual" {
    try expectEvaluation(.rt, .residual);
}
test "gpu oracle: lrs_linearize" {
    try expectEvaluation(.lrs, .linearize);
}
test "gpu oracle: lrs_residual" {
    try expectEvaluation(.lrs, .residual);
}
test "gpu oracle: sql_linearize" {
    try expectEvaluation(.sql, .linearize);
}
test "gpu oracle: sql_residual" {
    try expectEvaluation(.sql, .residual);
}
test "gpu oracle: cnl_linearize" {
    try expectEvaluation(.cnl, .linearize);
}
test "gpu oracle: cnl_residual" {
    try expectEvaluation(.cnl, .residual);
}
test "gpu oracle: em1_linearize" {
    try expectEvaluation(.em1, .linearize);
}
test "gpu oracle: em1_residual" {
    try expectEvaluation(.em1, .residual);
}
test "gpu oracle: cubic_linearize" {
    try expectEvaluation(.cubic, .linearize);
}
test "gpu oracle: cubic_residual" {
    try expectEvaluation(.cubic, .residual);
}
test "gpu oracle: toggle_linearize" {
    try expectEvaluation(.toggle, .linearize);
}
test "gpu oracle: toggle_residual" {
    try expectEvaluation(.toggle, .residual);
}
test "gpu oracle: nand_linearize" {
    try expectEvaluation(.nand, .linearize);
}
test "gpu oracle: nand_residual" {
    try expectEvaluation(.nand, .residual);
}
test "gpu oracle: em1_limit" {
    try expectLimiting(kernel.limit.Limit(device.Device(.em1)), cardOf(.em1));
}
test "gpu oracle: em1_shift" {
    try expectLimiting(kernel.limit.Shift(device.Device(.em1)), .{});
}
test "gpu oracle: sql_limit" {
    try expectLimiting(kernel.limit.Limit(device.Device(.sql)), cardOf(.sql));
}
test "gpu oracle: sql_shift" {
    try expectLimiting(kernel.limit.Shift(device.Device(.sql)), .{});
}
test "gpu oracle: sum2" {
    const K = kernel.sum.Sum(2);
    var inputs = try Inputs(K).init(testing.allocator, 0x5302);
    defer inputs.deinit(testing.allocator);
    try expectOnCard(K, inputs, .{});
}
test "gpu oracle: sum3" {
    const K = kernel.sum.Sum(3);
    var inputs = try Inputs(K).init(testing.allocator, 0x5303);
    defer inputs.deinit(testing.allocator);
    try expectOnCard(K, inputs, .{});
}

test "gpu oracle: gather" {
    // Oracle: `gather.run` on one worker.
    const gpa = testing.allocator;
    const lanes = 3;
    const entry_count = 61;
    var prng: std.Random.DefaultPrng = .init(0x6a7f);
    const random = prng.random();
    const plane = try randomColumn(gpa, random, entry_count * lanes);
    defer gpa.free(plane);
    const entries = try gpa.alloc(u32, length);
    defer gpa.free(entries);
    for (entries) |*source| source.* = random.uintLessThan(u32, entry_count);
    const expected = try gpa.alloc(f64, length * lanes);
    defer gpa.free(expected);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    kernel.gather.run(&pool, plane, lanes, entries, expected);

    const Entry = exec.EntryLaunch(kernel.gather.name, kernel.gather.entry, .cuda);
    if (!try cardOpens()) return;
    var launch: Entry = try .init(0);
    defer launch.deinit();
    var on_card: Card = .init(gpa);
    defer on_card.deinit();
    const column = try on_card.zeros(f64, expected.len);
    try launch.run(.{ try on_card.put(u32, entries), try on_card.put(f64, plane), column, expected.len, lanes });
    try expectSameBits(expected, try on_card.get(f64, column));
}

test "gpu oracle: reduce" {
    // Oracle: `reduce.run` at width 1 on one worker.
    const gpa = testing.allocator;
    const lanes = 3;
    const cell_count = 400;
    var prng: std.Random.DefaultPrng = .init(0x7ed0);
    const random = prng.random();
    const segment_starts = try gpa.alloc(u32, length + 1);
    defer gpa.free(segment_starts);
    segment_starts[0] = 0;
    for (segment_starts[1..], 0..) |*start, slot| start.* = segment_starts[slot] + random.uintLessThan(u32, 6);
    const terms = try gpa.alloc(device.staging.Term, segment_starts[length]);
    defer gpa.free(terms);
    for (terms) |*term| term.* = .{ .cell = random.uintLessThan(u31, cell_count), .negate = random.boolean() };
    const stage = try randomColumn(gpa, random, cell_count * lanes);
    defer gpa.free(stage);
    const expected = try gpa.alloc(f64, length * lanes);
    defer gpa.free(expected);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    kernel.reduce.run(&pool, .w1, .{ .segment_starts = segment_starts, .terms = terms }, stage, expected, lanes);

    const Entry = exec.EntryLaunch(kernel.reduce.name, kernel.reduce.entry, .cuda);
    if (!try cardOpens()) return;
    var launch: Entry = try .init(0);
    defer launch.deinit();
    var on_card: Card = .init(gpa);
    defer on_card.deinit();
    const plane = try on_card.zeros(f64, expected.len);
    const words: []const u32 = @ptrCast(terms);
    try launch.run(.{ try on_card.put(u32, segment_starts), try on_card.put(u32, words), try on_card.put(f64, stage), plane, expected.len, lanes });
    try expectSameBits(expected, try on_card.get(f64, plane));
}

test "gpu oracle: apply_matrix" {
    // Oracle: `linear.apply` at width 1 on one worker.
    const gpa = testing.allocator;
    var system = try System.init(gpa, 0xa991);
    defer system.deinit(gpa);
    const pattern = system.assembly.pattern;
    const n = pattern.unknownCount();
    var prng: std.Random.DefaultPrng = .init(0xa992);
    const x = try randomColumn(gpa, prng.random(), @as(usize, n) * lane_count);
    defer gpa.free(x);
    const expected = try gpa.alloc(f64, x.len);
    defer gpa.free(expected);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    solver.linear.apply(pattern, system.values, x, expected, lane_count, &pool, .w1);

    const Entry = exec.EntryLaunch("apply_matrix", solver.linear.apply_matrix, .cuda);
    if (!try cardOpens()) return;
    var launch: Entry = try .init(0);
    defer launch.deinit();
    var on_card: Card = .init(gpa);
    defer on_card.deinit();
    const y = try on_card.zeros(f64, x.len);
    const rows: []const u32 = @ptrCast(pattern.row_of);
    try launch.run(.{
        try on_card.put(u32, pattern.column_starts), try on_card.put(u32, rows), try on_card.put(f64, system.values),
        try on_card.put(f64, x),                     y,                           lane_count,
        n,
    });
    try expectSameBits(expected, try on_card.get(f64, y));
}

test "gpu oracle: lu_factor" {
    // Oracle: `dense_lu.factor` at width 1 on one worker, lane 5 singular.
    const gpa = testing.allocator;
    var dense = try Dense.init(gpa);
    defer dense.deinit(gpa);
    try testing.expect(dense.numeric.singular[5]);
    const Entry = exec.EntryLaunch("lu_factor", dense_lu.lu_factor, .cuda);
    if (!try cardOpens()) return;
    var launch: Entry = try .init(0);
    defer launch.deinit();
    var on_card: Card = .init(gpa);
    defer on_card.deinit();
    const factored = try dense.onCard(&launch, &on_card);
    try expectSameBits(dense.numeric.factors, try on_card.get(f64, factored.factors));
    try testing.expectEqualSlices(u32, dense.numeric.pivots, try on_card.get(u32, factored.pivots));
    try expectSameBits(dense.numeric.condition.ptr[0 .. 2 * lane_count], try on_card.get(f64, factored.estimates));
    for (dense.numeric.singular, try on_card.get(u32, factored.singular)) |host, card| try testing.expectEqual(@intFromBool(host), card);
}

test "gpu oracle: lu_solve" {
    // Oracle: `dense_lu.solve` at width 1 on the host's factors, against the card's
    // solve on the card's factors (the factors themselves are `lu_factor`'s oracle).
    const gpa = testing.allocator;
    var dense = try Dense.init(gpa);
    defer dense.deinit(gpa);
    const Factor = exec.EntryLaunch("lu_factor", dense_lu.lu_factor, .cuda);
    const Entry = exec.EntryLaunch("lu_solve", dense_lu.lu_solve, .cuda);
    if (!try cardOpens()) return;
    var factor: Factor = try .init(0);
    defer factor.deinit();
    var launch: Entry = try .init(0);
    defer launch.deinit();
    var on_card: Card = .init(gpa);
    defer on_card.deinit();
    const factored = try dense.onCard(&factor, &on_card);
    const rhs = try on_card.put(f64, dense.rhs);
    try launch.run(.{ factored.factors, factored.pivots, rhs, lane_count, dense.symbolic.n });
    dense_lu.solve(&dense.numeric, dense.rhs, &dense.pool, .w1);
    try expectSameBits(dense.rhs, try on_card.get(f64, rhs));
}

test "gpu oracle: lu_replay" {
    // Oracle: `sparse_lu.refactorLanes` at width 1, lane by lane, on the host's planes;
    // lane 5's pivot falls under the threshold, so its failure flag is checked too.
    const gpa = testing.allocator;
    var sparse = try Sparse.init(gpa);
    defer sparse.deinit(gpa);
    try testing.expect(sparse.failed[5]);
    const Entry = exec.EntryLaunch("lu_replay", sparse_lu.lu_replay, .cuda);
    if (!try cardOpens()) return;
    var launch: Entry = try .init(0);
    defer launch.deinit();
    var on_card: Card = .init(gpa);
    defer on_card.deinit();
    const factored = try sparse.onCard(&launch, &on_card);
    try expectSameBits(sparse.planes.lower, try on_card.get(f64, factored.lower));
    try expectSameBits(sparse.planes.upper, try on_card.get(f64, factored.upper));
    try expectSameBits(sparse.planes.diagonal, try on_card.get(f64, factored.diagonal));
    try expectSameBits(sparse.estimates, try on_card.get(f64, factored.estimates));
    for (sparse.failed, try on_card.get(u32, factored.failed)) |host, card| try testing.expectEqual(@intFromBool(host), card);
}

test "gpu oracle: lu_replay_solve" {
    // Oracle: `sparse_lu.solveLanes` at width 1 on the host's factors, against the card's
    // solve on the card's factors (the factors themselves are `lu_replay`'s oracle).
    const gpa = testing.allocator;
    var sparse = try Sparse.init(gpa);
    defer sparse.deinit(gpa);
    const Factor = exec.EntryLaunch("lu_replay", sparse_lu.lu_replay, .cuda);
    const Entry = exec.EntryLaunch("lu_replay_solve", sparse_lu.lu_replay_solve, .cuda);
    if (!try cardOpens()) return;
    var factor: Factor = try .init(0);
    defer factor.deinit();
    var launch: Entry = try .init(0);
    defer launch.deinit();
    var on_card: Card = .init(gpa);
    defer on_card.deinit();
    const factored = try sparse.onCard(&factor, &on_card);
    const symbolic = &sparse.symbolic;
    const rhs = try on_card.put(f64, sparse.rhs);
    try launch.run(.{
        try on_card.put(u32, symbolic.column_of_step), try on_card.put(u32, symbolic.step_of_row),
        try on_card.put(u32, symbolic.lower_starts),   try on_card.put(u32, symbolic.lower_steps),
        try on_card.put(u32, symbolic.upper_starts),   try on_card.put(u32, symbolic.upper_steps),
        factored.lower,                                factored.upper,
        factored.diagonal,                             factored.work,
        rhs,                                           lane_count,
        symbolic.n,
    });
    for (0..lane_count) |lane| sparse_lu.solveLanes(Lanes(f64, 1), symbolic, sparse.planes, sparse.rhs, symbolic.n, lane_count, lane);
    try expectSameBits(sparse.rhs, try on_card.get(f64, rhs));
}

test "gpu oracle: newton_update" {
    // Oracle: `newton.accept` at width 1 on one worker: the moved iterate and, per lane,
    // whether it converged.
    const gpa = testing.allocator;
    const n = 23;
    var prng: std.Random.DefaultPrng = .init(0x9e77);
    const random = prng.random();
    const x = try randomColumn(gpa, random, n * lane_count);
    defer gpa.free(x);
    const step = try gpa.alloc(f64, x.len);
    defer gpa.free(step);
    // A quarter of the lanes take steps within tolerance, so some lanes converge.
    for (step, 0..) |*value, at| value.* = if (at % lane_count % 4 == 0) 1e-9 * random.float(f64) else random.float(f64) - 0.5;
    var voltage: [n]bool = undefined;
    var voltage_flags: [n]u32 = undefined;
    for (&voltage, &voltage_flags, 0..) |*flag, *word, unknown| {
        flag.* = unknown % 3 != 0;
        word.* = @intFromBool(flag.*);
    }
    var state: newton.State = try .init(gpa, lane_count, 100);
    defer state.deinit(gpa);
    var active: [lane_count]u32 = undefined;
    var refused: [lane_count]u32 = undefined;
    for (&active, &refused, state.verdicts, state.iterations, state.limited) |*on, *off, *verdict, *iterations, *limited| {
        on.* = @intFromBool(random.uintLessThan(u8, 8) != 0);
        off.* = @intFromBool(random.uintLessThan(u8, 6) == 0);
        verdict.* = if (on.* != 0) .active else .converged;
        iterations.* = 1;
        limited.* = off.* != 0;
    }
    const options: newton.Options = .{ .reltol = 1e-3, .abstol = 1e-12, .vntol = 1e-6 };
    const moved = try gpa.dupe(f64, x);
    defer gpa.free(moved);
    var pool: exec.Pool = try .init(gpa, testing.io, 1);
    defer pool.deinit(gpa);
    newton.accept(&state, moved, step, &voltage, options, &pool, .w1);

    const Entry = exec.EntryLaunch("newton_update", newton.newton_update, .cuda);
    if (!try cardOpens()) return;
    var launch: Entry = try .init(0);
    defer launch.deinit();
    var on_card: Card = .init(gpa);
    defer on_card.deinit();
    const iterate = try on_card.put(f64, x);
    const converged = try on_card.zeros(u32, lane_count);
    try launch.run(.{
        iterate,          try on_card.put(f64, step), try on_card.put(u32, &voltage_flags), try on_card.put(u32, &active),
        try on_card.put(u32, &refused), converged,      lane_count,                         n,
        options.reltol,   options.abstol,             options.vntol,                        options.scale,
    });
    try expectSameBits(moved, try on_card.get(f64, iterate));
    var some_converged = false;
    for (state.verdicts, active, try on_card.get(u32, converged)) |verdict, on, card| {
        const host = on != 0 and verdict == .converged;
        some_converged = some_converged or host;
        try testing.expectEqual(@intFromBool(host), card);
    }
    try testing.expect(some_converged);
}
