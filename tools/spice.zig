//! `circuit-spice`: a netlist in; its answers out. The command line of the
//! netlist reader: it reads a deck, runs
//! every pass of it, says before a long transient how long it will take, prints
//! operating points and measurements, and writes the plots to a file. docs/frontend/ teaches the language.
//!
//! Contents:
//! - `Chosen.prepare(chosen: Chosen, session: *run.Session) void`: pins a card in a session where one was chosen, and nothing else.
//! - `pub fn main(init: std.process.Init) !void`

const std = @import("std");
const circuit_core = @import("circuit_core.zig");
const advise = @import("advise");
const core = @import("core");
const exec = @import("exec");
const frontend = @import("frontend");
const output = @import("output");
const plan = @import("plan");
const run = @import("run");

const help =
    \\circuit-spice <deck> [out=<file>] [format=<name>] [threads=<n>] [evaluate=<where>]
    \\  runs the deck's analyses and prints its operating
    \\  points and measurements; every plot goes to <file>
    \\circuit-spice check <deck>
    \\  reads the deck and builds its circuit; runs nothing
    \\
    \\format: csv (the default), raw (ngspice's binary raw
    \\  file, every plot in one), ascii, psf, citi,
    \\  touchstone, sst2, fsdb. A csv file holds one plot;
    \\  the second goes to <file>.2, the third to <file>.3.
    \\threads: how many cores to use; the library chooses
    \\  where nothing is given, and says before a run told
    \\  to last over 2 s how long it will take.
    \\evaluate: cpu, cuda or hip, as '.option evaluate=cpu'
    \\  in the deck. Where neither says it, and circuit-core
    \\  calibrate has measured a graphics card here, a long
    \\  transient runs where it is told to end first; its
    \\  last digits are that machine's.
    \\
    \\Ends with 0 when every analysis completed, 1 when one
    \\did not, 2 when the deck was refused; what was said
    \\stands on standard error, with its file and line.
    \\The language: docs/frontend/README.md.
    \\
;

/// The most threads one may ask for.
const threads_max = 1024;
/// The bytes of a deck's own file from which four workers read it and build its first circuit. To wake them costs 1 ms, a
/// third of the smallest deck's time; they save a quarter of the 95 ms of a mesh of 330 by 330, 9 MB, and nothing under
/// 1 MB (25 December 2026, the machine shared). A kit behind a `.lib` is not counted: its 7 MB gain 2 ms.
const large_deck = 2 << 20;
/// The seconds from which a deck's runs are told before they start.
const told_from = 2;
/// From this product of least steps, elements and runs on a transient may take that long: of the 115 of the coverage table one
/// over 2 s on four threads lies below it, and five under half a second above (DECISIONS KR12).
const long = 2_000_000;
/// Under this one a deck is done before other workers have started, which takes some 0.5 ms.
const short = 10_000;
/// Up to so many devices others would wait for each other longer than they work, however long the run.
const handful = 30;
/// The most columns printed of a plot of one point; of more poles and zeros the nearest to the origin are, of a noise's totals the whole's two.
const printed_max = 400;
const nearest_printed = 40;
/// Up to so many unknowns a `.pz` is solved dense, over it by windows, each of which a thread takes.
const large_pencil = 200;
/// What every pole and zero costs at most: seconds times the threads' root over the square of the unknowns, and the seconds from which it
/// is told. By research/poles nothing measured took more, up to `pencil_measured` unknowns and with four threads, which is as far as
/// they pay there; a line of 10,000 takes a tenth of it, equal cells a hundredth (29 December 2026).
const pole_price = 2e-6;
const poles_told_from = 10;
const pencil_measured = 17_788;

/// What the command line asks.
const Arguments = struct {
    deck: []const u8,
    checks: bool = false,
    out: ?[]const u8 = null,
    format: output.Format = .csv,
    threads: ?u32 = null,
    evaluate: ?exec.Backend = null,
};

/// What `Deck.simulate` asks of its caller.
const Chosen = struct {
    /// The most threads one run is given, where several go side by side.
    alone: u32,
    /// Where its transients run, as asked or as chosen; and, for a card that nobody asked for, that the processor stands behind it.
    evaluate: ?exec.Backend = null,
    otherwise: ?plan.Overrides = null,
    worth: ?exec.Worth = null,
    /// The disk that takes what is too much for memory.
    spool: *core.Spool,

    /// Nothing else is pinned: how many threads a run wakes is the engine's own rule.
    pub fn prepare(chosen: Chosen, session: *run.Session) void {
        session.overrides = .{ .evaluate = chosen.evaluate, .linear = if ((chosen.evaluate orelse .cpu) != .cpu) .held_factor else null };
        session.otherwise, session.worth, session.spool = .{ chosen.otherwise, chosen.worth, chosen.spool };
    }
};

/// Runs the command. It ends the process with 1 or 2 as `help` says.
pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    var buffers: [2][4096]u8 = undefined;
    var streams = [2]std.Io.File.Writer{ std.Io.File.stdout().writerStreaming(io, &buffers[0]), std.Io.File.stderr().writerStreaming(io, &buffers[1]) };
    const writer = &streams[0].interface;
    const complaints = &streams[1].interface;
    const words = try init.minimal.args.toSlice(arena);
    const arguments = parse(words[1..]) orelse {
        try writer.writeAll(help);
        try writer.flush();
        std.process.exit(if (words.len > 1 and std.mem.find(u8, words[1], "help") == null) 2 else 0);
    };
    // The allocator several workers ask at once; the deck's own tables are its arenas'. The C library's, for Zig's own maps
    // and unmaps 64 KB for each length it meets, 38 calls to the kernel for a deck of 16 lines.
    const gpa = std.heap.c_allocator;
    var notes: frontend.Notes = .init(gpa);
    const status = answer(gpa, init, arguments, &notes, writer, complaints) catch |err| status: {
        if (err != error.Refused) try complaints.print("{s}: {t}\n", .{ arguments.deck, err });
        break :status 2;
    };
    try notes.write(complaints);
    try complaints.flush();
    try writer.flush();
    std.process.exit(status);
}

// ---- private ----

/// The arguments sorted by what they set; null for none, or one nobody knows.
fn parse(words: []const [:0]const u8) ?Arguments {
    var arguments: Arguments = .{ .deck = "" };
    for (words) |word| {
        if (std.mem.eql(u8, word, "check") and arguments.deck.len == 0) {
            arguments.checks = true;
        } else if (std.mem.cutPrefix(u8, word, "out=")) |path| {
            arguments.out = path;
        } else if (std.mem.cutPrefix(u8, word, "format=")) |name| {
            arguments.format = output.parseFormat(name) orelse return null;
        } else if (std.mem.cutPrefix(u8, word, "threads=")) |count| {
            arguments.threads = std.fmt.parseInt(u32, count, 10) catch return null;
            if (arguments.threads.? == 0 or arguments.threads.? > threads_max) return null;
        } else if (std.mem.cutPrefix(u8, word, "evaluate=")) |where| {
            arguments.evaluate = std.meta.stringToEnum(exec.Backend, where) orelse return null;
        } else if (arguments.deck.len == 0 and std.mem.findScalar(u8, word, '=') == null) {
            arguments.deck = word;
        } else return null;
    }
    return if (arguments.deck.len == 0) null else arguments;
}

/// Whether the complex column `x` of `data` is smaller than `y`.
fn nearerZero(data: []const f64, x: usize, y: usize) bool {
    return std.math.hypot(data[2 * x], data[2 * x + 1]) < std.math.hypot(data[2 * y], data[2 * y + 1]);
}

fn said(seconds: f64) advise.Duration {
    return .{ .seconds = seconds };
}

fn plural(count: usize) []const u8 {
    return if (count == 1) "" else "s";
}

/// The seconds of all `passes`, which are of so many `groups`: as many at once as there are cores, each as on one thread where the
/// forecast has that. Where the first `leads`, a Monte Carlo's or a search's, and where it is all there is, it goes alone, as `pick` has
/// it. Every pass but the first builds its circuit first, which took `building` just now and is in no forecast.
fn waited(advice: *const advise.Answer, pick: *const advise.Option, io: std.Io, passes: usize, groups: u32, leads: bool, building: f64) @FieldType(advise.Option, "seconds") {
    const single = for (advice.options) |*option| {
        if (option.threads == 1 and !option.onCard() and option.unpriced().count() == 0) break option;
    } else pick;
    const each: f64 = @floatFromInt(passes / groups);
    const first = if (leads or groups == 1) pick else single;
    const beside = if (leads or groups == 1) groups - 1 else groups;
    const rounds: f64 = @floatFromInt((std.math.divCeil(u32, beside, exec.coresAllowed(io)) catch unreachable) - @intFromBool(beside == groups));
    var all = pick.seconds;
    inline for (.{ "low", "middle", "high" }) |field| @field(all, field) = each * (@field(first.seconds, field) + building + rounds * (@field(single.seconds, field) + building)) - building;
    return all;
}

/// Reads and runs the deck; the process's status.
fn answer(gpa: std.mem.Allocator, init: std.process.Init, arguments: Arguments, notes: *frontend.Notes, writer: *std.Io.Writer, complaints: *std.Io.Writer) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const bytes = if (std.Io.Dir.cwd().statFile(io, arguments.deck, .{})) |file| file.size else |_| 0; // no file: `read` says so
    var readers: exec.Pool = try .init(gpa, io, if (bytes < large_deck) 1 else @min(4, exec.coresAllowed(io)));
    defer readers.deinit(gpa);
    var memory: run.Memory = .init(gpa, io);
    defer memory.deinit();
    var deck = try frontend.read(gpa, io, &readers, notes, arguments.deck);
    defer deck.deinit();
    // Without a file nobody sees more of a large circuit's transient than its cards name.
    if (arguments.out == null) deck.shown_from = printed_max;
    const passes = try deck.passes(arena, notes);
    // Its faults are said before anything runs.
    _ = try deck.measures(arena, notes, passes[0]);
    if (arguments.out != null and (arguments.format == .touchstone or arguments.format == .citi)) {
        for (deck.outline.controls.items) |control| {
            if (control.kind == .sp) break;
        } else return notes.refuse(&deck.outline.files, .unsupported, .{ .at = 0, .file = 0 }, "a {t} file holds the parameters of ports, and this deck has no '.sp'", .{arguments.format});
    }
    // A search has generations of points, whose number its deck does not say.
    const groups = if (deck.searches()) @max(2, exec.coresAllowed(io)) else frontend.groupsIn(passes);
    var alone = arguments.threads orelse 1;
    var threads = alone;
    // For each number on the disk the file takes eight bytes, or some twenty as text; and what a .save names may be picked out of the rest once more.
    const picks: u64 = for (deck.outline.controls.items) |control| (if (control.kind == .save) break 1) else 0;
    var spool: core.Spool = .init(gpa, io, arguments.out, picks + @as(u64, if (arguments.out == null) 0 else if (arguments.format == .binary or arguments.format == .fsdb or arguments.format == .sst2) 1 else 3));
    defer spool.deinit();
    var chosen: Chosen = .{ .alone = alone, .evaluate = arguments.evaluate, .spool = &spool };
    // The prices the runs are planned by: this machine's own where they were read.
    var calibration = advise.borrowed;
    {
        const began: std.Io.Timestamp = .now(io, .awake);
        deck.crew = @min(4, arguments.threads orelse 4, exec.coresAllowed(io));
        defer deck.crew = 1; // the runs build side by side
        deck.ahead = try deck.build(if (arguments.checks) gpa else frontend.aheadIn(&memory, passes), &readers, notes, &advise.borrowed.machine, passes[0]);
        const building = @as(f64, @floatFromInt(began.untilNow(io, .awake).nanoseconds)) * 1e-9;
        const job = &deck.ahead.?;
        defer if (deck.searches()) {
            job.deinit();
            deck.ahead = null;
        };
        if (chosen.evaluate == null) chosen.evaluate = job.session.overrides.evaluate;
        const circuit = &job.built.circuit;
        var elements: usize = circuit.resistors.siemens.len + circuit.voltage_sources.volts.len + circuit.grounded_capacitors.farads.len + circuit.coupling_capacitors.farads.len;
        for (circuit.batches) |batch| elements += batch.instance_count;
        // The reader's own nodes and elements, behind a current source or a port or where a current is followed, are not the deck's.
        var nodes: usize = 0;
        for (0..circuit.nodeCount()) |node| nodes += @intFromBool(circuit.nodeName(.from(node))[0] != frontend.hidden);
        for (job.built.names.sources) |source| elements -= @intFromBool(source.drives);
        nodes -= job.built.ports.len;
        elements -= job.built.ports.len + job.built.shunts;
        try writer.print("{s}\n{d} node{s}, {d} element{s}, {d} run{s}\n", .{ deck.title(), nodes, plural(nodes), elements, plural(elements), passes.len, plural(passes.len) });
        if (arguments.checks) return 0;
        const warnings = notes.warnings;
        try frontend.checkRoom(&deck, gpa, &readers, notes, &advise.borrowed.machine, passes, &spool, arguments.out != null);
        // Of a run that may not fit one wants to hear before it, not behind it.
        if (notes.warnings > warnings) {
            try notes.write(complaints);
            try complaints.flush();
        }
        if (arguments.threads == null) {
            const work = try advise.leastRounds(gpa, arena, job.session) *| elements *| passes.len;
            var transistors: u64 = 0;
            for (circuit.batches) |batch| transistors += batch.instance_count;
            // As many as the engine wakes, whose own rule it is; where nobody follows the caller four of a small circuit, for free ones beat eight (DECISIONS KR8).
            // Noise followed through a transient has work for them in the smallest: a solve a source at every point. So has a large `.pz`: sixteen windows
            // a round, 30 ms on one and 12 on four at 201 unknowns, 14.6 and 4.5 s at 10,000.
            const has_windows = job.session.parameters.pz.len > 0 and circuit.unknown_count > large_pencil;
            if (has_windows or job.session.parameters.tnoise.len > 0 or work >= short and transistors > handful) alone = @min(exec.coresAllowed(io), plan.transientWorkers(if (exec.nearHere(io)) |near| near.cores else 4, transistors));
            // Steps and runs go side by side: a core each, and never fewer than one run is given.
            threads = if (groups > 1) @max(alone, @min(exec.coresAllowed(io), groups)) else alone;
            if (groups > 1 and threads > 1) try writer.print("up to {d} runs at a time\n", .{@min(threads, groups)});
            // How long it will take is worked out, at the price of a run's set-up, only where a transient may be long.
            if (work >= long and job.session.parameters.tran.len > 0) {
                var known: advise.Known = .{ .calibration = &calibration, .hardware = .{ .cpu = "not asked", .cores = exec.coresAllowed(io) }, .log = &.{} };
                if (circuit_core.calibrationIn(init, null) catch null) |own| {
                    calibration = own;
                    // What several runs take a card has not been measured.
                    if (chosen.evaluate == .cpu or passes.len > 1) calibration.card = null;
                    known.hardware = try advise.hardwareNow(gpa, arena, io);
                }
                const advice = try advise.ask(gpa, arena, io, job.session, known);
                if (advice.best(false)) |pick| {
                    const seconds = waited(&advice, pick, io, passes.len, groups, deck.searches() or passes[0].draw != null, building);
                    const beside = if (advice.best(true)) |card| card.seconds else null;
                    // No run of a deck is logged, so the middle rests on what other circuits did: the range alone is told of what runs.
                    const barred: ?advise.Standing = for (advice.options) |*option| {
                        if (option.onCard() and option.standing != .runs) break option.standing;
                    } else null;
                    const named = (chosen.evaluate orelse .cpu) != .cpu;
                    if (beside != null and (named or advice.pick().?.onCard())) {
                        if (!named) chosen.evaluate, chosen.otherwise, chosen.worth = .{ calibration.card.?.backend, .{}, advice.pick().?.worth };
                        try writer.print("on the {s}, {f} to {f}; {d} thread{s}: about {f}\n", .{ calibration.card.?.name, said(beside.?.low), said(beside.?.high), pick.threads, plural(pick.threads), said(seconds.middle) });
                    } else if (!named and (seconds.middle > told_from or barred == .in_use)) {
                        try writer.print("between {f} and {f} on {d} thread{s}{s}", .{ said(seconds.low), said(seconds.high), pick.threads, plural(pick.threads), if (known.measuredHere()) "" else "; for a closer time, and for a graphics card to be considered, run 'circuit-core calibrate' once" });
                        if (beside) |card| try writer.print("; the {s}: about {f}", .{ calibration.card.?.name, said(card.middle) });
                        if (barred) |why| try writer.print("; the {s}: {s}", .{ calibration.card.?.name, why.text() });
                        try writer.writeByte('\n');
                    }
                    try writer.flush();
                }
            }
        }
        for (job.session.parameters.pz) |asked| if (asked.nearest == null) {
            const unknowns: f64 = @floatFromInt(circuit.unknown_count);
            const most: advise.Duration = .{ .seconds = pole_price * unknowns * unknowns / @sqrt(@as(f64, @floatFromInt(@min(alone, 4)))) };
            if (most.seconds < poles_told_from) break;
            const before, const behind = if (circuit.unknown_count > pencil_measured) .{ "take some", " or more" } else .{ "may take up to", "" };
            try writer.print("every pole and zero of {d} unknowns {s} {f}{s}{s} on {d} thread{s}; 'nearest=40' on the .pz card gives the 40 nearest to zero at once\n", .{ circuit.unknown_count, before, most, behind, if (passes.len > 1) " a run" else "", alone, plural(alone) });
            try writer.flush();
            break;
        };
    }
    var pool: exec.Pool = try .init(gpa, io, threads);
    defer pool.deinit(gpa);
    chosen.alone = alone;
    const answers = try deck.simulate(&memory, arena, io, &pool, notes, &calibration.machine, chosen);
    if (answers.folded) |sizes| try writer.print("folded: {d} elements with equal parts run as {d}, and told for each ('.option fold=0' runs them all)\n", .{ sizes.whole, sizes.small });
    if (arguments.out) |path| try answers.write(gpa, io, .{ .format = arguments.format, .path = path });
    var status: u8 = 0;
    for (answers.fits) |fit| if (fit.stop == .nowhere or fit.stop == .no_change) {
        status = 1;
    };
    for (answers.results, answers.statuses) |result, ended| {
        if (ended != .complete) status = 1;
        // Its spread is printed below, not its rows.
        if (std.mem.startsWith(u8, result.plotname, frontend.Answers.scatter_plot)) continue;
        try writer.print("\n{s}: ", .{result.plotname});
        if (ended != .complete) try writer.print("NOT COMPLETE ({t}), ", .{ended});
        try writer.print("{d} point{s}\n", .{ result.npoints, plural(result.npoints) });
        // A table of harmonics is read as it is, as ngspice prints it.
        if (std.mem.startsWith(u8, result.plotname, "Fourier Analysis")) {
            for (result.varnames) |name| try writer.print("  {s:<21}", .{name});
            for (result.data, 0..) |value, at| {
                if (at % result.varnames.len == 0) try writer.writeByte('\n');
                try writer.print("  {e:<21.6}", .{value});
            }
            try writer.writeByte('\n');
        }
        if (result.npoints != 1) continue;
        const columns = try arena.alloc(usize, result.varnames.len);
        for (columns, 0..) |*column, at| column.* = at;
        var printed = columns;
        if (columns.len > printed_max) {
            printed = columns[0..0];
            try writer.print("  {d} values, which out=<file> writes", .{columns.len});
            if (std.mem.startsWith(u8, result.plotname, "Pole-Zero Analysis")) {
                std.mem.sort(usize, columns, result.data, nearerZero);
                printed = columns[0..nearest_printed];
                try writer.print("; the {d} nearest to zero:", .{nearest_printed});
            } else if (std.mem.startsWith(u8, result.plotname, "Integrated Noise")) {
                printed = columns[0..2];
                try writer.writeAll("; those of the whole:");
            }
            try writer.writeByte('\n');
        }
        for (printed) |at| {
            const name = result.varnames[at];
            if (result.is_complex) {
                try writer.print("  {s:<24} {e:.6} {e:.6}j\n", .{ name, result.data[2 * at], result.data[2 * at + 1] });
            } else try writer.print("  {s:<24} {e:.6}\n", .{ name, result.data[at] });
        }
    }
    if (answers.refusal != null) {
        try writer.writeAll("\nrefused: ");
        try advise.printRefusal(answers.refusal, writer);
        try writer.writeByte('\n');
    }
    try answers.printSpreads(writer);
    try answers.printFits(writer);
    try answers.printMeasures(writer);
    return status;
}
