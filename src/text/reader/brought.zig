//! A module of Verilog-A that a deck brings (`.hdl`): the path of its source in; the model it is to the core out, and what of it the user has to
//! know. VerA writes its text, Zig makes a library of that (`libraryOf`, the one step that goes once VerA writes the library itself), and the
//! library is opened. All of it lies in the user's cache folder, where a second run finds it: a record a source, named by the source's path and
//! the two programs, says which files it was made of and what came of them; a library is named by what it was made of.
//! What is opened there is run, so the folder and the library have to be the user's own, and nobody else's to write. Each first use works in a
//! folder of its own and gives its library the last name at the end, so that two at once both end, and no half of one is ever seen.
//! Nothing of this is asked for by a deck without an `.hdl`.
//! Cites: docs/MODEL_COMPILER.md; docs/DECISIONS.md NL47; ESpice `docs/using/devices.md` ("Your own Verilog-A").
//!
//! Contents:
//! - `pub const Module = struct`: what a source came to.
//! - `pub fn isSource(path: []const u8) bool`: whether an included file is one.
//! - `pub fn open(arena: Allocator, io: std.Io, path: []const u8, said: *[]const u8) (Allocator.Error || error{Failed})!Module`

const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const Dir = std.Io.Dir;
const device = @import("device");
const abi = device.abi;

/// What a source came to. `asks_ports`: it asks which of its ports an element leaves out (`$port_connected`), and VerA's answer is that none is.
/// `noiseless`: what VerA says of a noise of it that its device has not; empty where it has all. `notes`: what of it has no part in any run.
pub const Module = struct { kind: device.Kind, asks_ports: bool = false, noiseless: []const u8 = "", notes: []const []const u8 = &.{} };

const Error = Allocator.Error || error{Failed};

/// The two programs a first use needs, the environment's name for each, what they are called on the PATH, and how to get them.
const Program = struct { variable: [:0]const u8, called: []const []const u8 };
const vera: Program = .{ .variable = "VERA", .called = &.{"vera"} };
const zig: Program = .{ .variable = "ZIG", .called = &.{ "zig", "python-zig" } };
const how = "a module of Verilog-A is compiled by two programs: VerA (github.com/Scouren/VerA has it; 'vera' on the PATH, or VERA=<its path>) and Zig 0.17.1 (pip install ziglang==0.17.1; 'zig' or 'python-zig' on the PATH, or ZIG=<its path>)";

/// The first line of a record: another one is another program's, or an older one's, and is made anew.
const opening = "circuit-spice module 1";
/// The most of VerA's messages that are passed on: a file that is missing makes one of every line behind it.
const told_most = 8;
/// The largest source, include or record that is read.
const bytes_max = 64 << 20;

// Of VerA's warnings of a device that it writes (VA09..) two are no reason to refuse it: VA0909, a `$limit` without an effect, with which the answers are
// the same, and VA0911, a noise that it has not, which a run without a noise does not miss. What another one says is left out of every run.

/// What VerA says of a call of a task that nobody has defined, and the word by which it goes on.
const no_task = "registered the analog system task";
const lenient = "-Wno-unregistered-systf";

/// Texts that VerA drops, and with them what they say.
const texts = [_][]const u8{ "$strobe", "$display", "$write", "$monitor", "$debug", "$warning", "$info", "$error" };

/// What the record of a source says: the files it was made of, each behind its digest, the library and the module.
const Record = struct { module: []const u8 = "", library: []const u8 = "", files: []const [2][]const u8 = &.{}, asks_ports: bool = false, noiseless: []const u8 = "", notes: []const []const u8 = &.{} };

/// The libraries this process has opened, by their names: a deck read again has the same models.
var opened: [device.Brought.most]struct { library: []const u8, kind: device.Kind } = undefined;
var opened_count: usize = 0;
var lock: std.Io.Mutex = .init;

/// One source on its way; `said` gets why it has none.
const Task = struct {
    arena: Allocator,
    io: std.Io,
    said: *[]const u8,

    fn module(task: Task, path: []const u8) Error!Module {
        const arena, const io = .{ task.arena, task.io };
        const compilers = [2][]const u8{ try task.find(vera), try task.find(zig) };
        const place = try task.folder();
        var cache = Dir.cwd().openDir(io, place, .{}) catch |err| return task.fail("the folder of compiled modules, '{s}', cannot be opened: {t}", .{ place, err });
        defer cache.close(io);
        if (!isOwn(cache.handle, "", 0o077)) return task.fail("compiled modules are run as a part of this program, so their folder has to be yours and closed to everybody else, and '{s}' is not (chmod 700, or remove it)", .{place});

        // What no file of it says: who makes it, and for which processor. That of this program, so that its answers are the same wherever this one runs.
        const processor = try std.Target.Query.fromTarget(&builtin.target).serializeCpuAlloc(arena);
        var makers: std.ArrayList(u8) = .empty;
        try makers.print(arena, "{s}\n{d}\n{s}\n", .{ opening, abi.version, processor });
        for (compilers) |program| {
            const status = Dir.cwd().statFile(io, program, .{}) catch |err| return task.fail("'{s}' cannot be asked for its size: {t}", .{ program, err });
            try makers.print(arena, "{s}\n{d}\n{d}\n", .{ program, status.size, status.mtime.nanoseconds });
        }
        const named = try arena.print("{s}.txt", .{try task.digest(&.{ makers.items, path })});

        const record = try task.known(cache, named) orelse made: {
            var seed: [8]u8 = undefined;
            io.random(&seed);
            const own = try arena.print("{s}/making.{x}", .{ place, seed });
            Dir.cwd().createDir(io, own, .fromMode(0o700)) catch |err| return task.fail("'{s}' cannot be made: {t}", .{ own, err });
            defer Dir.cwd().deleteTree(io, own) catch {};
            break :made try task.make(cache, own, named, path, compilers, processor, makers.items);
        };
        if (!isOwn(cache.handle, try arena.dupeSentinel(u8, record.library, 0), 0o022)) return task.fail("the library '{s}/{s}' is not yours alone to write, and it would be run: remove it", .{ place, record.library });
        return .{ .kind = try task.load(cache, record), .asks_ports = record.asks_ports, .noiseless = record.noiseless, .notes = record.notes };
    }

    /// The program `asked` as a path without a link in it: what the environment names, else the first of its names on the PATH.
    fn find(task: Task, asked: Program) Error![]const u8 {
        if (environment(asked.variable)) |written| return Dir.cwd().realPathFileAlloc(task.io, written, task.arena) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => task.fail("{s}={s} names no program ({t}); {s}", .{ asked.variable, written, err, how }),
        };
        var folders = std.mem.tokenizeScalar(u8, environment("PATH") orelse "", ':');
        while (folders.next()) |one| for (asked.called) |name| {
            const whole = try std.fs.path.join(task.arena, &.{ one, name });
            Dir.cwd().access(task.io, whole, .{ .execute = true }) catch continue;
            return Dir.cwd().realPathFileAlloc(task.io, whole, task.arena) catch continue;
        };
        return task.fail("there is no '{s}' on the PATH; {s}", .{ asked.called[0], how });
    }

    /// The folder of everything compiled, made where it is not there, for its user alone.
    fn folder(task: Task) Error![]const u8 {
        const base = environment("XDG_CACHE_HOME") orelse try std.fs.path.join(task.arena, &.{ environment("HOME") orelse return task.fail("there is no folder to keep a compiled module in: name one by HOME or XDG_CACHE_HOME", .{}), ".cache" });
        const place = try std.fs.path.resolveAlloc(task.arena, &.{ base, "circuit-spice", "hdl" });
        _ = Dir.cwd().createDirPathStatus(task.io, place, .fromMode(0o700)) catch |err| return task.fail("the folder of compiled modules, '{s}', cannot be made: {t}", .{ place, err });
        return place;
    }

    /// The record `named` in `cache`; null where there is none, or a file that it was made of is another one now.
    fn known(task: Task, cache: Dir, named: []const u8) Allocator.Error!?Record {
        const text = cache.readFileAlloc(task.io, named, task.arena, .limited(bytes_max)) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else null;
        var lines = std.mem.splitScalar(u8, text, '\n');
        if (!std.mem.eql(u8, lines.first(), opening)) return null;
        var record: Record = .{};
        var files: std.ArrayList([2][]const u8) = .empty;
        var notes: std.ArrayList([]const u8) = .empty;
        while (lines.next()) |line| {
            const key, const value = std.mem.cutScalar(u8, line, ' ') orelse .{ line, "" };
            if (std.mem.eql(u8, key, "module")) record.module = value;
            if (std.mem.eql(u8, key, "library")) record.library = value;
            if (std.mem.eql(u8, key, "noiseless")) record.noiseless = value;
            if (std.mem.eql(u8, key, "note")) try notes.append(task.arena, value);
            if (std.mem.eql(u8, key, "ports")) record.asks_ports = true;
            if (std.mem.eql(u8, key, "file")) try files.append(task.arena, std.mem.cutScalar(u8, value, ' ') orelse return null);
        }
        if (record.module.len == 0 or files.items.len == 0 or std.mem.findScalar(u8, record.library, '/') != null) return null;
        for (files.items) |file| {
            const now = Dir.cwd().readFileAlloc(task.io, file[1], task.arena, .limited(bytes_max)) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else null;
            if (!std.mem.eql(u8, file[0], try task.digest(&.{now}))) return null;
        }
        cache.access(task.io, record.library, .{}) catch return null;
        record.notes = notes.items;
        return record;
    }

    /// Compiles the source at `path` in the folder `own`, and leaves the library and the record `named` in `cache`.
    fn make(task: Task, cache: Dir, own: []const u8, named: []const u8, path: []const u8, compilers: [2][]const u8, processor: []const u8, makers: []const u8) Error!Record {
        const arena, const io = .{ task.arena, task.io };
        const began: std.Io.Timestamp = .now(io, .real);
        var paths: [5][]const u8 = undefined;
        for (&paths, [_][]const u8{ "model.ll", "values.ll", "files", "library", "record" }) |*whole, name| whole.* = try std.fs.path.join(arena, &.{ own, name });
        const first, const second, const rule, const library, const written = paths;
        const compiler = compilers[0];
        // Where the source cannot be read at all, VerA says so.
        const command = [_][]const u8{ compiler, "--error-format=short", "--color=never", "--emit=core", "--depfile", rule, "-o", first, path };
        var told = try task.run(&command, null);
        // A call of a task that nobody has defined does nothing, as in ESpice. A function that nobody has defined has no value: there VerA's word stands.
        const idle = try task.linesOf(told.errors, no_task, &.{});
        if (idle.len > 0 and (try task.linesOf(told.errors, "error[", &.{no_task})).len == 0) told = try task.run(&(command ++ .{lenient}), null);
        if (!told.succeeded) return task.fail("{s}", .{try task.complaints(told.errors, path)});
        const left_out = try task.linesOf(told.errors, "warning[VA09", &.{ "VA0909", "VA0911" });
        if (left_out.len > 0) return task.fail("this program refuses it, for VerA leaves a part of it out: {s}", .{left_out});
        const values = try task.run(&.{ compiler, "-w", lenient, "--color=never", "--emit=core", "--values", "-DINSIDE", "-o", second, path }, null);
        if (!values.succeeded) return task.fail("{s}", .{try task.complaints(values.errors, path)});

        const text = try task.read(first);
        const name = nameIn(text) orelse return task.fail("'{s}' writes another interface than version {d}, which this program reads: {s}", .{ compiler, abi.version, std.mem.sliceTo(text, '\n') });
        var record: Record = .{ .module = name, .noiseless = try task.linesOf(told.errors, "warning[VA0911]", &.{}), .files = try task.filesOf(try task.read(rule)) };
        try task.look(try task.run(&.{ compiler, "-w", "--dump=amir", path }, null), idle, &record);

        record.library = try arena.print("{s}.{s}.so", .{ name, try task.digest(&.{ makers, text, try task.read(second) }) });
        if (cache.access(io, record.library, .{})) |_| {} else |_| {
            try task.libraryOf(compilers[1], processor, own, .{ first, second }, library);
            Dir.cwd().setFilePermissions(io, library, .fromMode(0o700), .{}) catch |err| return task.fail("'{s}': {t}", .{ library, err });
            Dir.cwd().rename(library, cache, record.library, io) catch |err| return task.fail("'{s}' cannot be kept: {t}", .{ record.library, err });
        }
        var lines: std.ArrayList(u8) = .empty;
        try lines.print(arena, "{s}\nmodule {s}\nlibrary {s}\n{s}", .{ opening, name, record.library, if (record.asks_ports) "ports\n" else "" });
        if (record.noiseless.len > 0) try lines.print(arena, "noiseless {s}\n", .{record.noiseless});
        for (record.files) |file| try lines.print(arena, "file {s} {s}\n", .{ file[0], file[1] });
        for (record.notes) |note| try lines.print(arena, "note {s}\n", .{note});
        // Without a record the next run compiles again, and is right: so after a source that was written meanwhile, which VerA may have read before.
        for (record.files) |file| if ((Dir.cwd().statFile(io, file[1], .{}) catch return record).mtime.nanoseconds >= began.nanoseconds) return record;
        Dir.cwd().writeFile(io, .{ .sub_path = written, .data = lines.items }) catch return record;
        Dir.cwd().rename(written, cache, named, io) catch {};
        return record;
    }

    /// Makes the library `into` of the two `sources`, LLVM's text. The one thing that Zig is needed for: VerA has an LLVM of its own, and this goes
    /// once it writes the library itself. Its cache is the folder at hand, for two `zig cc` of one text that share one may wait for each other's
    /// locks for ever (Zig 0.17.1).
    fn libraryOf(task: Task, program: []const u8, processor: []const u8, own: []const u8, sources: [2][]const u8, into: []const u8) Error!void {
        var variables: std.process.Environ.Map = .init(task.arena);
        // From here and not by the C library's `environ`: a name more that the loader looks up at every start, and `dlerror` one more, are 1% of a small deck.
        var entries = std.mem.splitScalar(u8, try task.read("/proc/self/environ"), 0);
        while (entries.next()) |entry| {
            const name, const value = std.mem.cutScalar(u8, entry, '=') orelse continue;
            try variables.put(name, value);
        }
        try variables.put("ZIG_LOCAL_CACHE_DIR", own);
        try variables.put("ZIG_GLOBAL_CACHE_DIR", own);
        const done = try task.run(&.{ program, "cc", "-shared", "-nostdlib", "-fPIC", "-O3", try task.arena.print("-mcpu={s}", .{processor}), "-Wno-override-module", "-o", into, sources[0], sources[1] }, &variables);
        if (!done.succeeded) return task.fail("Zig, '{s}', makes no library of what VerA wrote: {s}", .{ program, std.mem.trim(u8, done.errors, " \n") });
    }

    /// Opens the library of `record`, which lies in `cache` and is the user's own; its kind, the same at a second time.
    fn load(task: Task, cache: Dir, record: Record) Error!device.Kind {
        lock.lockUncancelable(task.io);
        defer lock.unlock(task.io);
        for (opened[0..opened_count]) |one| if (std.mem.eql(u8, one.library, record.library)) return one.kind;
        // By the folder that was looked at, whatever its path leads to by now.
        var library = std.DynLib.open(try task.arena.print("/proc/self/fd/{d}/{s}", .{ cache.handle, record.library })) catch return task.fail("the library '{s}' does not open: remove it, and see whether its folder lies where nothing may be run (noexec)", .{record.library});
        // As long as the library, which is as long as the process.
        const kept = std.heap.c_allocator;
        var model: device.Brought = .{ .name = try std.fmt.allocPrintSentinel(kept, device.Brought.mark ++ "{s}", .{record.module}, 0), .evaluations = undefined, .cards = undefined, .inside = undefined };
        inline for (.{ "evaluations", "cards", "inside" }) |group| {
            const entries = &@field(model, group);
            inline for (@typeInfo(@TypeOf(entries.*)).@"struct".field_names) |field| {
                const symbol = try std.fmt.allocPrintSentinel(task.arena, "vera_v{d}_{s}__{s}", .{ abi.version, record.module, field }, 0);
                @field(entries, field) = library.lookup(@FieldType(@TypeOf(entries.*), field), symbol) orelse return task.fail("the library '{s}' has no '{s}'", .{ record.library, symbol });
            }
        }
        const kind = device.bring(model) catch |err| return switch (err) {
            error.TooMany => task.fail("decks bring {d} modules at the most", .{device.Brought.most}),
            error.LibraryMismatch => task.fail("the library '{s}' is laid out otherwise than this program reads it", .{record.library}),
        };
        opened[opened_count] = .{ .library = try kept.dupe(u8, record.library), .kind = kind };
        opened_count += 1;
        return kind;
    }

    /// Reads from VerA's intermediate form, `dumped`, what it says nowhere else: what the device leaves out of `record`'s module. `idle`: VerA's
    /// lines about the tasks that nobody has defined.
    fn look(task: Task, dumped: Done, idle: []const u8, record: *Record) Error!void {
        const form = dumped.output;
        if (!dumped.succeeded) return task.fail("VerA does not say what it calls: {s}", .{std.mem.trim(u8, dumped.errors, " \n")});
        var at: usize = 0;
        // Whether it is a noise it is told as it should be (LRM 4.6.1); of any other analysis the answer is an operating point's.
        while (std.mem.findPos(u8, form, at, "calln analysis, ")) |call| {
            at = call + "calln analysis, ".len;
            for (try task.argumentsOf(form, at)) |asked| if (!std.mem.eql(u8, asked, "const \"noise\"")) return task.fail("this program refuses it: it asks for analysis({s}), and the device that VerA writes is told of an operating point in every analysis", .{std.mem.cutPrefix(u8, asked, "const ") orelse "..."});
        }
        // An integral with a reset is its `ic` while that holds (LRM 4.5.4), and so has VerA's interpreter it; its device goes there within seconds (0.30.0).
        at = 0;
        while (std.mem.findPos(u8, form, at, "callop idt, ")) |call| {
            at = call + "callop idt, ".len;
            if ((try task.argumentsOf(form, at)).len > 2) return task.fail("this program refuses it: it resets an integral, 'idt(x, ic, reset)', and the device that VerA writes does not stand at 'ic' while the reset holds", .{});
        }
        // `$discontinuity(-1)` says that this iterate is no solution (LRM 9.17.1), and the device does not pass it on (0.30.1); version 15 of the interface
        // has a byte for it. What only a limiter of the module's own says stands not in the form, and need not: the device has no such limiter (VA0909).
        at = 0;
        while (std.mem.findPos(u8, form, at, "systask $discontinuity, ")) |call| {
            at = call + "systask $discontinuity, ".len;
            for (try task.argumentsOf(form, at)) |degree| {
                const order = std.fmt.parseFloat(f64, std.mem.cutPrefix(u8, degree, "const ") orelse "") catch -1;
                if (order < 0) return task.fail("this program refuses it: by '$discontinuity(-1)' module {s} rejects an iterate, and the device that VerA writes does not say so, which could give a wrong answer (see {s})", .{ record.module, try task.placesOf(record.files) });
            }
        }
        record.asks_ports = std.mem.find(u8, form, "calln $port_connected,") != null;
        var notes: std.ArrayList([]const u8) = .empty;
        for (texts) |name| if (calls(form, name)) try notes.append(task.arena, try task.arena.print("what '{s}' of module {s} says is not shown", .{ name, record.module }));
        if (calls(form, "$discontinuity")) try notes.append(task.arena, try task.arena.print("'$discontinuity' of module {s} makes no step smaller", .{record.module}));
        for ([_][]const u8{ "$finish", "$stop" }) |name| if (calls(form, name)) try notes.append(task.arena, try task.arena.print("'{s}' of module {s} ends no run", .{ name, record.module }));
        if (idle.len > 0) try notes.append(task.arena, try task.arena.print("no standard knows a task that module {s} calls, and nothing that would define it is loaded (VPI): the call does nothing. VerA: {s}", .{ record.module, idle }));
        record.notes = notes.items;
    }

    /// Where `files` call `$discontinuity` of anything but a plain number of 0 or more, as `file:line`: VerA's form has its calls and not their places.
    fn placesOf(task: Task, files: []const [2][]const u8) Error![]const u8 {
        const word = "$discontinuity";
        var all: std.ArrayList(u8) = .empty;
        for (files) |file| {
            const text = try task.read(file[1]);
            var at: usize = 0;
            var line: usize = 1;
            while (at < text.len) {
                const rest = text[at..];
                const length = for ([_][2][]const u8{ .{ "//", "\n" }, .{ "/*", "*/" }, .{ "\"", "\"" } }) |ends| {
                    if (std.mem.startsWith(u8, rest, ends[0])) break if (std.mem.findPos(u8, rest, ends[0].len, ends[1])) |end| end + ends[1].len else rest.len;
                } else if (std.mem.startsWith(u8, rest, word)) word.len else 1;
                const behind = std.mem.trimStart(u8, rest[length..], " \t");
                if (length == word.len and rest[0] == '$' and std.mem.startsWith(u8, behind, "(")) {
                    const order = std.fmt.parseFloat(f64, std.mem.trim(u8, std.mem.sliceTo(behind[1..], ')'), " \t")) catch -1;
                    if (order < 0) try all.print(task.arena, "{s}{s}:{d}", .{ if (all.items.len > 0) ", " else "", std.fs.path.basename(file[1]), line });
                }
                line += std.mem.countScalar(u8, rest[0..length], '\n');
                at += length;
            }
        }
        return all.items;
    }

    /// What the arguments of a call are in the intermediate form `form`, whose list begins with the value named at `first`: `%7 = arg %6, 0` is the last
    /// of one that `%8 = arg %2, %7, 0` opens, and `%2 = const 0.25` what an argument is.
    fn argumentsOf(task: Task, form: []const u8, first: usize) Allocator.Error![]const []const u8 {
        var list: std.ArrayList([]const u8) = .empty;
        var named = wordAt(form, first);
        while (try task.meaning(form, named)) |cell| {
            const held = std.mem.cutPrefix(u8, cell, "arg ") orelse break;
            const value = wordAt(held, 0);
            try list.append(task.arena, try task.meaning(form, value) orelse value);
            named = wordAt(held, value.len + ", ".len);
        }
        return list.items;
    }

    /// What `form` says the value `name` is; null for none of its values.
    fn meaning(task: Task, form: []const u8, name: []const u8) Allocator.Error!?[]const u8 {
        const opens = try task.arena.print("\n    {s} = ", .{name});
        const at = (std.mem.find(u8, form, opens) orelse return null) + opens.len;
        return std.mem.sliceTo(form[at..], '\n');
    }

    /// Each file that the rule of make `text` names behind its colon, by its digest and its path.
    fn filesOf(task: Task, text: []const u8) Error![]const [2][]const u8 {
        var list: std.ArrayList([2][]const u8) = .empty;
        var path: std.ArrayList(u8) = .empty;
        var at = (std.mem.find(u8, text, ": ") orelse return list.items) + 1;
        while (at <= text.len) : (at += 1) {
            const byte = if (at < text.len) text[at] else ' ';
            const next = if (at + 1 < text.len) text[at + 1] else ' ';
            // `\ ` and `\#` are a blank and a `#` of a name, `$$` a `$`, and a `\` at a line's end joins it with the next.
            if ((byte == '\\' and next != '\n') or (byte == '$' and next == '$')) {
                try path.append(task.arena, next);
                at += 1;
            } else if (std.ascii.isWhitespace(byte) or byte == '\\') {
                if (path.items.len == 0) continue;
                const whole = try path.toOwnedSlice(task.arena);
                try list.append(task.arena, .{ try task.digest(&.{try task.read(whole)}), whole });
            } else try path.append(task.arena, byte);
        }
        return list.items;
    }

    /// Why VerA made no device of `path`, by what it said, `errors`.
    fn complaints(task: Task, errors: []const u8, path: []const u8) Allocator.Error![]const u8 {
        const lines = try task.linesOf(errors, "error[", &.{});
        // Its advice there is a word of its own command line.
        const several = if (std.mem.find(u8, lines, "the source has more than one device") != null) "; a file that '.hdl' names holds one module: give each a file of its own" else "";
        return if (lines.len > 0) task.arena.print("VerA refuses it: {s}{s}", .{ lines, several }) else task.arena.print("VerA ends without a device for '{s}': {s}", .{ path, std.mem.trim(u8, errors, " \n") });
    }

    /// The lines of `errors`, VerA's messages, a line each, that have `mark` and none of the codes `but`, as one; of more than `told_most` how many more.
    fn linesOf(task: Task, errors: []const u8, mark: []const u8, but: []const []const u8) Allocator.Error![]const u8 {
        var all: std.ArrayList(u8) = .empty;
        var count: usize = 0;
        var lines = std.mem.splitScalar(u8, errors, '\n');
        next: while (lines.next()) |line| {
            if (std.mem.find(u8, line, mark) == null) continue;
            for (but) |code| if (std.mem.find(u8, line, code) != null) continue :next;
            count += 1;
            if (count <= told_most) try all.print(task.arena, "{s}{s}", .{ if (count > 1) "; " else "", line });
        }
        if (count > told_most) try all.print(task.arena, "; and {d} more", .{count - told_most});
        return all.items;
    }

    const Done = struct { succeeded: bool, output: []const u8, errors: []const u8 };

    fn run(task: Task, command: []const []const u8, variables: ?*const std.process.Environ.Map) Error!Done {
        const done = std.process.run(task.arena, task.io, .{ .argv = command, .environ_map = variables }) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else task.fail("'{s}' does not run: {t}; {s}", .{ command[0], err, how });
        return .{ .succeeded = done.term == .exited and done.term.exited == 0, .output = done.stdout, .errors = done.stderr };
    }

    fn read(task: Task, path: []const u8) Error![]const u8 {
        return Dir.cwd().readFileAlloc(task.io, path, task.arena, .limited(bytes_max)) catch |err| if (err == error.OutOfMemory) error.OutOfMemory else task.fail("'{s}' cannot be read: {t}", .{ path, err });
    }

    /// The digest of `parts`, in letters, each told from the next.
    fn digest(task: Task, parts: []const []const u8) Allocator.Error![]const u8 {
        var hash: std.crypto.hash.Blake3 = .init(.{});
        for (parts) |part| {
            hash.update(std.mem.asBytes(&@as(u64, part.len)));
            hash.update(part);
        }
        var bytes: [16]u8 = undefined;
        hash.final(&bytes);
        return task.arena.print("{x}", .{bytes});
    }

    fn fail(task: Task, comptime format: []const u8, arguments: anytype) Error {
        task.said.* = try task.arena.print(format, arguments);
        return error.Failed;
    }
};

/// Whether the file at `path` is a source and not a part of a deck, by how its name ends.
pub fn isSource(path: []const u8) bool {
    return for ([_][]const u8{ ".va", ".vams", ".veriloga", ".v", ".sv" }) |ending| {
        if (std.ascii.endsWithIgnoreCase(path, ending)) break true;
    } else false;
}

/// The module of the source at `path`, compiled where no run before has. Error: `Failed`, and `said` is why, a sentence that says who
/// speaks: an error of VerA's is its own line, with the file, the line and the code.
pub fn open(arena: Allocator, io: std.Io, path: []const u8, said: *[]const u8) Error!Module {
    const task: Task = .{ .arena = arena, .io = io, .said = said };
    for ([_][]const u8{ ".v", ".sv" }) |ending| if (std.ascii.endsWithIgnoreCase(path, ending)) return task.fail("this program refuses it: a Verilog design beside a circuit is not built, a module of Verilog-A is ('.va')", .{});
    if (builtin.os.tag != .linux) return task.fail("VerA, which compiles a module of Verilog-A, is there for Linux alone", .{});
    return task.module(path);
}

// ---- private ----

/// What the environment says of `name`; null for nothing and for an empty word.
fn environment(name: [:0]const u8) ?[]const u8 {
    const value = std.mem.span(std.c.getenv(name) orelse return null);
    return if (value.len == 0) null else value;
}

/// Whether the file `name` of the open `folder`, or for no name that folder, is the user's own and has none of the permissions `barred`.
fn isOwn(folder: std.posix.fd_t, name: [:0]const u8, barred: u16) bool {
    const linux = std.os.linux;
    var status: linux.Statx = undefined;
    const answer = linux.statx(folder, name, linux.AT.EMPTY_PATH | linux.AT.SYMLINK_NOFOLLOW, .{ .MODE = true, .UID = true }, &status);
    return linux.errno(answer) == .SUCCESS and status.uid == linux.geteuid() and status.mode & barred == 0;
}

/// The module whose device `text` is, by the name of its layout; null for one of another version of the interface.
fn nameIn(text: []const u8) ?[]const u8 {
    const before = std.fmt.comptimePrint("@vera_v{d}_", .{abi.version});
    const end = std.mem.find(u8, text, "__layout = ") orelse return null;
    const start = std.mem.findLast(u8, text[0..end], before) orelse return null;
    return text[start + before.len .. end];
}

/// The word of `text` from `at` on, up to a comma or the line's end.
fn wordAt(text: []const u8, at: usize) []const u8 {
    const from = @min(at, text.len);
    return text[from .. std.mem.findAnyPos(u8, text, from, ",\n") orelse text.len];
}

/// Whether the intermediate form `form` calls the task `name`.
fn calls(form: []const u8, name: []const u8) bool {
    var from: usize = 0;
    while (std.mem.findPos(u8, form, from, "systask ")) |at| {
        from = at + "systask ".len;
        if (!std.mem.startsWith(u8, form[from..], name)) continue;
        const behind = form[from + name.len ..];
        if (behind.len == 0 or (!std.ascii.isAlphanumeric(behind[0]) and behind[0] != '_' and behind[0] != '$')) return true;
    }
    return false;
}

// ---- tests ----

const testing = std.testing;

test "a rule of make names its files however they are spelled" {
    // Oracle: the rules of make for a blank, a '#' and a '$', by hand, over three files made here.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    const place = try folder.dir.realPathFileAlloc(testing.io, ".", arena.allocator());
    for ([_][]const u8{ "a.va", "b c.vams", "d$e#f.va" }) |name| try folder.dir.writeFile(testing.io, .{ .sub_path = name, .data = name });
    var said: []const u8 = "";
    const task: Task = .{ .arena = arena.allocator(), .io = testing.io, .said = &said };
    const files = try task.filesOf(try arena.allocator().print("x y.ll: \\\n  {0s}/a.va \\\n  {0s}/b\\ c.vams {0s}/d$$e\\#f.va\n", .{place}));
    try testing.expectEqual(@as(usize, 3), files.len);
    for (files, [_][]const u8{ "a.va", "b c.vams", "d$e#f.va" }) |file, name| {
        try testing.expectEqualStrings(name, std.fs.path.basename(file[1]));
        try testing.expectEqualStrings(try task.digest(&.{name}), file[0]);
    }
}

test "a folder or a file that others may write is not the user's own" {
    // Oracle: the permissions set here.
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    try folder.dir.writeFile(testing.io, .{ .sub_path = "library", .data = "" });
    for ([_]struct { std.posix.mode_t, bool }{ .{ 0o700, true }, .{ 0o755, true }, .{ 0o720, false }, .{ 0o702, false } }) |case| {
        try folder.dir.setFilePermissions(testing.io, "library", .fromMode(case[0]), .{});
        try testing.expectEqual(case[1], isOwn(folder.dir.handle, "library", 0o022));
    }
    try testing.expect(!isOwn(folder.dir.handle, "nothing", 0o022));
    // The system's own, whoever asks but its owner.
    var root = try Dir.cwd().openDir(testing.io, "/", .{});
    defer root.close(testing.io);
    if (std.os.linux.geteuid() != 0) try testing.expect(!isOwn(root.handle, "", 0o022));
}

test "the arguments of a call are read from VerA's intermediate form" {
    // Oracle: `vera --dump=amir` of `idt(V(i), 0.25, V(r) > 0.5)` and `analysis("tran", "ac")`, 0.30.0, and the source, by hand.
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var said: []const u8 = "";
    const task: Task = .{ .arena = arena.allocator(), .io = testing.io, .said = &said };
    const form = "  b0:\n    %1 = potential i, gnd\n    %2 = const 0.25\n    %6 = itor %5\n    %7 = arg %6, 0\n    %8 = arg %2, %7, 0\n    %9 = arg %1, %8, 0\n" ++
        "    %10 = callop idt, %9, state0\n    %12 = const \"ac\"\n    %13 = arg %12, 512\n    %14 = const \"tran\"\n    %15 = arg %14, %13, 512\n    %16 = calln analysis, %15\n";
    for ([_]struct { []const u8, []const []const u8 }{
        .{ "callop idt, ", &.{ "potential i, gnd", "const 0.25", "itor %5" } },
        .{ "calln analysis, ", &.{ "const \"tran\"", "const \"ac\"" } },
    }) |case| {
        const found = try task.argumentsOf(form, std.mem.find(u8, form, case[0]).? + case[0].len);
        try testing.expectEqual(case[1].len, found.len);
        for (case[1], found) |due, one| try testing.expectEqualStrings(due, one);
    }
}

test "a task is called by its whole name" {
    // Oracle: by hand.
    const form = "    systask $strobe, %10\n    systask $strobe_all, %10\n    systask $stop\n";
    try testing.expect(calls(form, "$strobe") and calls(form, "$stop") and !calls(form, "$finish") and !calls("    systask $strobe_all, %1\n", "$strobe"));
}
