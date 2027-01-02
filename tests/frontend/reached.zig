//! Suite: a run of a Monte Carlo made of the values that its numbers reach (`src/text/netlist/reached.zig`) against its deck read
//! whole, number by number: what a draw may stand in, what cannot be made so and is read whole, and calls and cards that are one
//! in the circuit noted and two in a run; and runs of transistors that share vectors, each with its own cards.
//! Cites: docs/DECISIONS.md KR16.

const std = @import("std");
const testing = std.testing;
const core = @import("core");
const frontend = @import("frontend");
const exec = @import("exec");
const run = @import("run");
const answerBy = @import("asked.zig").answerBy;
const machine = @import("asked.zig").machine;

const cards = ".model n nmos level=54 version=4.8 toxe={4n*kt} vth0={agauss(0.45,0.02,3)} u0={350*kg} rdsw=150\n" ++
    ".model p pmos level=54 version=4.8 toxe=4n vth0=-0.45 u0=0.012\n.param kt=gauss(1,0.03,3) kg=gauss(1,0.05,3)\nvdd d 0 {gauss(1.8,0.02,3)}\n";

/// The same with a model that nothing moves.
const plain = ".model n nmos level=54 version=4.8 toxe=4n vth0=0.45 u0=350 rdsw=150\n.param kg=gauss(1,0.05,3)\nvdd d 0 1.8\n";

/// A deck, how many runs it has, and how many of them are made of the list.
const Case = struct { what: []const u8, text: []const u8, runs: usize = 4, listed: usize = 4 };

const cases = [_]Case{
    .{ .what = "sizes, elements, a model, one draw for the deck", .text = "t\n" ++ cards ++ ".option scale=1u\nm1 a g 0 0 n w={gauss(8,0.05,3)} l=0.2 ad={2*kg} pd=9\nm2 a a d d p w={6*kg} l=0.2\nm3 b b d d p w={6*kg} l=0.2\n" ++
        "r1 d g {gauss(10k,0.1,3)}\nr2 g 0 r={8k*kg} m=2\nc1 a 0 {gauss(1p,0.1,3)}\nc2 a g c={20f*kt}\nl1 a o {gauss(1n,0.1,3)}\nr3 o b 5k\ni1 d b {10u*kg}\n.op\n.mc 4\n" },
    .{ .what = "arguments, of calls that share a body and of calls inside calls", .text = "t\n" ++ cards ++
        ".subckt cell a g w=1u r=1k\nm1 a g 0 0 n w={w} l=0.2u\nr1 a x {r}\nx1 x g leaf k={2*w}\n.ends\n.subckt leaf a g k=1u\nm1 a g 0 0 n w={k*kt} l={0.2u*kg}\n.ends\n" ++
        "x1 a g cell w={gauss(4u,0.1,3)}\nx2 b g cell w={4u*kg} r={2k*kt}\nx3 c g cell w={4u*kg} r={2k*kt}\nr1 d a 5k\nr2 d b 5k\nr3 d c 5k\nvg g 0 0.7\n.op\n.mc 4\n" },
    .{ .what = "a draw that is first asked for behind a zero", .text = "t\n" ++ cards ++ "r1 d a {5k+0*kg}\nm1 a a 0 0 n w={8u*kg} l=0.2u\n.op\n.mc 4\n" },
    .{ .what = "every element strays", .text = "t\n" ++ cards ++ "r1 d a 5k\nr2 a b {2k*kg}\nc1 b 0 1p\nl1 b o 1n\nr3 o 0 1k\nv2 z 0 0\nr4 z a 1k\nm1 a a 0 0 n w=8u l=0.2u\n.op\n.mc 4 0.05\n" },
    // `k` is 1 in the circuit noted, where the two calls have one body and the two transistors one card. A call that is the first to
    // ask for a draw has a body of its own: `kg` is a resistor's before, and the model another transistor's.
    .{ .what = "calls that a step parts", .runs = 6, .listed = 3, .text = "t\n" ++ cards ++ ".param k=1\n.subckt cell a w=1u\nm1 a a 0 0 n w={w} l=0.2u\n.ends\nx1 a cell w={4u*kg}\nx2 b cell w={4u*kg*k}\n" ++
        "r1 d a {5k*kg}\nr2 d b 5k\nm9 d d 0 0 n w=8u l=0.2u\n.op\n.step param k list 1 2\n.mc 3\n" },
    .{ .what = "cards that a step parts", .runs = 6, .listed = 3, .text = "t\n" ++ cards ++ ".param k=1\nm1 a a 0 0 n w={4u*kg} l=0.2u\nm2 b b 0 0 n w={4u*kg*k} l=0.2u\nr1 d a 5k\nr2 d b 5k\n.op\n.step param k list 1 2\n.mc 3\n" },
    .{ .what = "what a body asks of two callers that a step parts", .runs = 6, .listed = 3, .text = "t\n" ++ cards ++ ".param k=1\n.subckt leaf a\nm1 a a 0 0 n w={z} l=0.2u\n.ends\n.subckt one a\n.param z={4u*kg}\nx1 a leaf\n.ends\n" ++
        ".subckt two a\n.param z={4u*kg*k}\nx1 a leaf\n.ends\nx1 a one\nx2 b two\nr1 d a {5k*kg}\nr2 d b 5k\nm9 d d 0 0 n w=8u l=0.2u\n.op\n.step param k list 1 2\n.mc 3\n" },
    .{ .what = "elements by formula, two of them one card, and a gain", .text = "t\n" ++ cards ++ "r1 d a r={5k*kg*(1+0.1*abs(v(d,a)))}\nr2 d b r={5k*kg*(1+0.1*abs(v(d,b)))}\nr3 a 0 5k\nr4 b 0 5k\n" ++
        "c1 a 0 c={gauss(1p,0.1,3)*(1+0.2*v(a))}\ne1 e 0 a 0 {2*kg}\nr5 e 0 1k\nb1 f 0 v={v(a)*kg+0.1*kt}\nr6 f 0 1k\ng1 b 0 a 0 {1m*kt} m=2\n.op\n.mc 4\n" },
    .{ .what = "formulas that a step has follow another node", .runs = 6, .listed = 3, .text = "t\n" ++ cards ++ ".param k=1\nr1 d a 5k\nr2 a b 5k\nr3 b 0 5k\nb1 f 0 v={(k>1.5 ? v(a) : v(b))*kg}\nr6 f 0 1k\n.op\n.step param k list 1 2\n.mc 3\n" },
    .{ .what = "formulas of one card that a step parts", .runs = 6, .listed = 3, .text = "t\n" ++ cards ++ ".param k=1\nr1 d a 5k\nr3 a 0 5k\nb1 f 0 v={v(a)*kg}\nr6 f 0 1k\nb2 g 0 v={v(a)*kg*k}\nr7 g 0 1k\n.op\n.step param k list 1 2\n.mc 3\n" },
    .{ .what = "a gain that moves beside one that does not and is equal", .runs = 6, .listed = 0, .text = "t\n" ++ cards ++ ".param k=1\nr1 d a {5k*kg}\nr3 a 0 5k\ne1 f 0 a 0 {k}\nr6 f 0 1k\ne2 g 0 a 0 1\nr7 g 0 1k\n.op\n.step param k list 1 2\n.mc 3\n" },
    .{ .what = "a parameter that an option asks for first", .text = "t\n.option temp={27+0*kg+tt}\n.param tt=3\n" ++ cards ++ "r1 d a {5k*kg}\nm1 a a 0 0 n w={8u*tt/3} l=0.2u\n.op\n.mc 4\n" },
    .{ .what = "a body with a condition on a draw", .listed = 0, .text = "t\n" ++ cards ++ ".subckt cell a w=1u s=1\n.if (s > 1)\nm1 a a 0 0 n w={w} l=0.2u\n.else\nm1 a a 0 0 n w={2*w} l=0.2u\n.endif\n.ends\nx1 a cell w=4u s={kg}\nr1 d a 5k\n.op\n.mc 4\n" },
    .{ .what = "a condition on what does not move", .text = "t\n" ++ cards ++ ".subckt cell a w=1u s=1\n.if (s > 1)\nm1 a a 0 0 n w={w} l=0.2u\n.else\nm1 a a 0 0 n w={2*w} l=0.2u\n.endif\n.ends\nx1 a cell w=4u s=2\nr1 d a {5k*kg}\n.op\n.mc 4\n" },
    .{ .what = "coils that a step parts", .runs = 6, .listed = 6, .text = "t\n" ++ cards ++ ".param k=1\nr1 d a {5k*kg}\nl1 a b {10n*k}\nl2 b o 10n\nr2 o 0 5k\n.op\n.step param k list 1 2\n.mc 3\n" },
    .{ .what = "a corner of a wave", .listed = 0, .text = "t\n" ++ cards ++ "vg g 0 pulse(0 {gauss(1,0.1,3)} 0 1n 1n 5n 20n)\nr1 d a 5k\nm1 a g 0 0 n w=8u l=0.2u\n.tran 1n 10n\n.mc 4\n" },
    .{ .what = "the sheet of a resistor's model", .listed = 0, .text = "t\n" ++ cards ++ ".model rr r rsh={gauss(100,0.1,3)}\nr1 d a rr w=1u l=50u\nm1 a a 0 0 n w=8u l=0.2u\n.op\n.mc 4\n" },
    .{ .what = "rows of a .variation", .text = "t\n" ++ plain ++ "r1 d a {5k*kg}\nr2 d b 5k\nc1 a 0 1p\nm1 a a 0 0 n w=8u l=0.2u\nm2 b b 0 0 n w=8u l=0.2u\nm3 b b 0 0 n w=2u l=0.2u m=2\n.param avt=4m\n" ++
        ".variation\n.local_variation\nnmos n vth0='avt*1u/sqrt(w*l*m)' u0=2% w=1%\n.end_local_variation\n.global_variation\nnmos n toxe=1 % vth0=2m w=3%\n.end_global_variation\n.element_variation\nr r=3\nc c=2%\nv dc=1%\n.end_element_variation\n.end_variation\n.op\n.mc 4\n" },
    .{ .what = "a row about a size that is drawn", .text = "t\n" ++ plain ++ "r1 d a 5k\nm1 a a 0 0 n w={8u*kg} l=0.2u\n.variation\n.local_variation\nnmos n w=2% l=1n\n.end_variation\n.op\n.mc 4\n" },
    .{ .what = "a sigma by a size that is drawn", .listed = 0, .text = "t\n" ++ plain ++ "r1 d a 5k\nm1 a a 0 0 n w={8u*kg} l=0.2u\n.variation\n.local_variation\nnmos n vth0='4n/sqrt(w*l)'\n.end_variation\n.op\n.mc 4\n" },
    .{ .what = "a row about what moves by itself", .listed = 0, .text = "t\n" ++ cards ++ "r1 d a 5k\nm1 a a 0 0 n w=8u l=0.2u\n.variation\n.local_variation\nnmos n vth0=3m\n.end_variation\n.op\n.mc 4\n" },
    .{ .what = "a sigma that a step moves", .runs = 6, .listed = 0, .text = "t\n" ++ plain ++ ".param s=1m\nr1 d a 5k\nm1 a a 0 0 n w=8u l=0.2u\n.variation\n.local_variation\nnmos n vth0={s}\n.end_variation\n.step param s list 1m 2m\n.op\n.mc 3\n" },
    .{ .what = "devices side by side", .listed = 0, .text = "t\n" ++ cards ++ "r1 d a 5k\nm1 a a 0 0 n w=8u l=0.2u m={2*kg}\n.op\n.mc 4\n" },
};

// ---- private ----

/// Bit for bit.
fn same(expected: []const f64, actual: []const f64) !void {
    try testing.expectEqualSlices(u64, @ptrCast(expected), @ptrCast(actual));
}

/// The circuit of `job` has every word that the one of `whole` has.
fn sameCircuit(rooms: *[2][core.circuit.held_words_max]f64, job: *const frontend.Job, whole: *const frontend.Job) !void {
    const one, const other = .{ &job.built.circuit, &whole.built.circuit };
    try testing.expectEqual(other.batches.len, one.batches.len);
    for (one.batches, other.batches) |a, b| {
        try same(b.card, a.card);
        try same(b.values, a.values);
        try testing.expectEqual(b.parts.len, a.parts.len);
        for (a.parts, b.parts) |x, y| try same(y.words(&rooms[0]), x.words(&rooms[1]));
        // What is said to be one class is: a fold runs one device for all of it.
        for (0..a.field_count) |index| for (a.field(@intCast(index)), a.class_of) |value, class| {
            const first = std.mem.findScalar(u32, a.class_of, class).?;
            try testing.expectEqual(a.field(@intCast(index))[first], value);
        };
    }
    for (one.parts, other.parts) |x, y| try same(y.words(&rooms[0]), x.words(&rooms[1]));
    try same(other.resistors.siemens, one.resistors.siemens);
    try same(other.grounded_capacitors.farads, one.grounded_capacitors.farads);
    try same(other.coupling_capacitors.farads, one.coupling_capacitors.farads);
    try same(other.voltage_sources.volts, one.voltage_sources.volts);
    try same(other.voltage_sources.parameters, one.voltage_sources.parameters);
    for (whole.built.signals, job.built.signals) |b, a| try testing.expectEqual(b.constant, a.constant);
}

// ---- tests ----

test "a run made of the values it reaches is its deck read whole" {
    // Oracle: the elaborator, which reads the text for each run and knows nothing of the list. Which runs can be made of it is by hand.
    const gpa = testing.allocator;
    const rooms = try gpa.create([2][core.circuit.held_words_max]f64);
    defer gpa.destroy(rooms);
    for (cases) |case| {
        errdefer std.debug.print("{s}\n", .{case.what});
        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var notes: frontend.Notes = .init(gpa);
        defer notes.deinit();
        errdefer for (notes.rows.items) |note| std.debug.print("{d}: {s}\n", .{ note.line, note.text });
        var deck = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", case.text);
        defer deck.deinit();
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const passes = try deck.passes(arena.allocator(), &notes);
        try testing.expectEqual(case.runs, passes.len);
        var still = passes[0];
        still.draw.?.run, still.draw.?.is_still = .{ 0, true };
        var reached: frontend.Reached = .{ .noted = .{ .arena = .init(gpa) } };
        var names: frontend.numbers.Names = .{ .arena = arena.allocator(), .noted = &reached.noted };
        still.draw.?.names = &names;
        defer reached.noted.arena.deinit();
        var noted = try deck.buildNoting(&reached, gpa, &pool, &notes, &machine, still);
        defer noted.deinit();
        var listed: usize = 0;
        for (passes) |pass| {
            var whole = try deck.build(gpa, &pool, &notes, &machine, pass);
            defer whole.deinit();
            var job = try deck.buildFrom(&reached, &noted, gpa, &notes, &machine, pass) orelse continue;
            defer job.deinit();
            listed += 1;
            try sameCircuit(rooms, &job, &whole);
        }
        try testing.expectEqual(case.listed, listed);
        // One number moved by itself, the rest as in the circuit that was noted; and every number given, as the run draws it.
        if (case.listed < case.runs) continue;
        var given: frontend.numbers.Given = .{ .names = &names, .at = 0.5 };
        var pass = still;
        pass.draw.?.names, pass.draw.?.given = .{ null, &given };
        for (0..names.rows.count()) |row| {
            given.row = @intCast(row);
            var whole = try deck.build(gpa, &pool, &notes, &machine, pass);
            defer whole.deinit();
            var job = (try deck.buildFrom(&reached, &noted, gpa, &notes, &machine, pass)).?;
            defer job.deinit();
            try sameCircuit(rooms, &job, &whole);
        }
        // Three values a number: a card that was set up for another run or transistor, against one that is set up each time.
        for (0..2) |_| for (passes) |leveled| {
            var three = leveled;
            three.draw.?.is_leveled = true;
            const hoard = reached.hoard;
            reached.hoard = null;
            // A value that is one to the bit may have another kernel.
            var plain_job = try deck.buildFrom(&reached, &noted, gpa, &notes, &machine, three);
            reached.hoard = hoard;
            defer if (plain_job) |*job| job.deinit();
            var kept = try deck.buildFrom(&reached, &noted, gpa, &notes, &machine, three);
            defer if (kept) |*job| job.deinit();
            try testing.expectEqual(plain_job == null, kept == null);
            if (kept) |*job| try sameCircuit(rooms, job, &plain_job.?);
        };
        const all = try arena.allocator().alloc(f64, names.rows.count());
        for (all, names.rows.keys()) |*z, owner| z.* = frontend.numbers.normalOf(passes[1].draw.?.seed, 1, owner);
        given = .{ .names = &names, .all = all };
        pass = passes[1];
        pass.draw.?.given = &given;
        var drawn = try deck.build(gpa, &pool, &notes, &machine, passes[1]);
        defer drawn.deinit();
        var put = (try deck.buildFrom(&reached, &noted, gpa, &notes, &machine, pass)).?;
        defer put.deinit();
        try sameCircuit(rooms, &put, &drawn);
    }
}

test "each run of transistors that are all unlike has its own cards, alone and among others, on one worker and on eight" {
    // Oracle: the same run asked for alone, to the bit; and, for a card read wrong in both would be the same twice, its deck read whole
    // and solved from nothing with no other run in sight, to 10 nV where a run moves a node by millivolts. Forty share vectors, their
    // cards kept whole; of eleven hundred each is held as the first one's (docs/DECISIONS.md UC2).
    const gpa = testing.allocator;
    for ([_][2]u32{ .{ 40, 6 }, .{ 1100, 3 } }) |size| {
        errdefer std.debug.print("{d} transistors\n", .{size[0]});
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        var notes: frontend.Notes = .init(gpa);
        defer notes.deinit();
        var text: std.Io.Writer.Allocating = .init(arena.allocator());
        try text.writer.writeAll("unlike\n.model n nmos level=54 version=4.8 toxe=4n vth0=0.45\nvdd d 0 1.8\nvin g 0 0.9\n.op\n");
        for (0..size[0]) |k| try text.writer.print("r{0d} d a{0d} 5k\nm{0d} a{0d} g 0 0 n w={1d}n l=0.2u delvto={{agauss(0,5m,1)}}\n", .{ k, 1000 + k });
        const deck = text.written();
        const many = try std.fmt.allocPrint(arena.allocator(), "{s}.mc {d}\n", .{ deck, size[1] });
        const table = (try answerBy(arena.allocator(), &notes, 1, many)).results[0];
        try testing.expectEqual(size[1], table.npoints);
        try same(table.data, (try answerBy(arena.allocator(), &notes, 8, many)).results[0].data);
        const width = table.varnames.len;

        var pool: exec.Pool = try .init(gpa, testing.io, 1);
        defer pool.deinit(gpa);
        var read = try frontend.readText(gpa, testing.io, &pool, &notes, "deck", many);
        defer read.deinit();
        for (try read.passes(arena.allocator(), &notes), 0..) |pass, row| {
            errdefer std.debug.print("run {d}\n", .{row});
            const own = table.data[row * width ..][0..width];
            const alone = (try answerBy(arena.allocator(), &notes, 1, try std.fmt.allocPrint(arena.allocator(), "{s}.mc 1 first={d}\n", .{ deck, row }))).results[0];
            try same(own, alone.data);
            var job = try read.build(gpa, &pool, &notes, &machine, pass);
            defer job.deinit();
            const point = (try run.run(gpa, arena.allocator(), testing.io, &pool, null, job.session)).results[0];
            var moved: f64 = 0;
            for (table.varnames, own, table.data[(row + 1) % size[1] * width ..][0..width]) |name, value, next| {
                const at = for (point.varnames, 0..) |known, at| {
                    if (std.mem.eql(u8, known, name)) break at;
                } else continue; // the number of the run
                try testing.expectApproxEqAbs(point.data[at], value, 1e-8);
                moved = @max(moved, @abs(value - next));
            }
            try testing.expect(moved > 1e-3);
        }
    }
}
