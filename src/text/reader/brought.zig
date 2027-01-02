//! A module of Verilog-A that a deck brings (`.hdl`): the path of its source in; the model it is to the core out, and what of it the user has to
//! know. VerA makes a library of it, which is opened. All of it lies in the user's cache folder, where a second run finds it: a record a source,
//! named by the source's path and the compiler, says which files it was made of and what came of them; a library is named by its own bytes.
//! What is opened there is run, so the folder and the library have to be the user's own, and nobody else's to write. Each first use works in a
//! folder of its own and gives its library the last name at the end, so that two at once both end, and no half of one is ever seen.
//! Nothing of this is asked for by a deck without an `.hdl`.
//! Cites: docs/MODEL_COMPILER.md; docs/DECISIONS.md NL47, ML26; ESpice `docs/using/devices.md` ("Your own Verilog-A").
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
/// `notes`: what of it has no part in any run.
pub const Module = struct { kind: device.Kind, asks_ports: bool = false, notes: []const []const u8 = &.{} };

const Error = Allocator.Error || error{Failed};

const how = "a module of Verilog-A is compiled by VerA: take the commit of github.com/Scouren/VerA that this program's flake.nix names, and have 'vera' on the PATH, or VERA=<its path>";
const elsewhere = "make room or let this program write there, or name other folders by XDG_CACHE_HOME and, for what VerA puts aside, TMPDIR";

/// The processor that this program was built for, in LLVM's words, which VerA's are: a library runs wherever this program does, with the same answers.
const processor = words: {
    @setEvalBranchQuota(100_000);
    const asked: std.Target.Query = .fromTarget(&builtin.target);
    var words: []const u8 = builtin.cpu.model.llvm_name orelse "generic";
    for (builtin.cpu.arch.allFeaturesList(), 0..) |feature, index| if (feature.llvm_name) |name| {
        if (asked.cpu_features_sub.isEnabled(index)) words = words ++ ",-" ++ name;
        if (asked.cpu_features_add.isEnabled(index)) words = words ++ ",+" ++ name;
    };
    break :words words;
};

/// The first line of a record: another one is another program's, or an older one's, and is made anew.
const opening = "circuit-spice module 3";
/// The most of VerA's messages that are passed on: a file that is missing makes one of every line behind it.
const told_most = 8;
/// The largest source, include or record that is read.
const bytes_max = 64 << 20;

// Of VerA's warnings of a device that it writes (VA09..) four are no reason to refuse it: VA0909, a `$limit` without an effect, with which the answers are
// the same, VA0911, a noise that it has not, which its record names and a run without a noise does not miss, and two that are passed on: VA0912, what it
// answers by itself where the source asks the simulator, and VA0913, a `$discontinuity` that nobody hears of. What another one says is left out of every run.

/// What VerA says of a call of a task that nobody has defined: a warning, and of a function an error.
const no_task = "registered the analog system task";

/// Texts that VerA drops, and with them what they say.
const texts = [_][]const u8{ "$strobe", "$display", "$write", "$monitor", "$debug", "$warning", "$info", "$error" };

/// What the record of a source says: the files it was made of, each behind its digest, the library and the module.
const Record = struct { module: []const u8 = "", library: []const u8 = "", files: []const [2][]const u8 = &.{}, asks_ports: bool = false, notes: []const []const u8 = &.{} };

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
        const compiler = try task.find();
        const place = try task.folder();
        var cache = Dir.cwd().openDir(io, place, .{}) catch |err| return task.fail("the folder of compiled modules, '{s}', cannot be opened: {t}", .{ place, err });
        defer cache.close(io);
        if (!isOwn(cache.handle, "", 0o077)) return task.fail("compiled modules are run as a part of this program, so their folder has to be yours and closed to everybody else, and '{s}' is not (chmod 700, or remove it)", .{place});

        // What no file of it says: who makes it, and for which processor.
        const status = Dir.cwd().statFile(io, compiler, .{}) catch |err| return task.fail("'{s}' cannot be asked for its size: {t}", .{ compiler, err });
        const maker = try arena.print("{s}\n{d}\n{s}\n{s}\n{d}\n{d}\n", .{ opening, abi.version, processor, compiler, status.size, status.mtime.nanoseconds });
        const named = try arena.print("{s}.txt", .{try task.digest(&.{ maker, path })});

        const record = try task.known(cache, named) orelse made: {
            var seed: [8]u8 = undefined;
            io.random(&seed);
            const own = try arena.print("{s}/making.{x}", .{ place, seed });
            Dir.cwd().createDir(io, own, .fromMode(0o700)) catch |err| return task.fail("'{s}' cannot be made ({t}): {s}", .{ own, err, elsewhere });
            defer Dir.cwd().deleteTree(io, own) catch {};
            break :made try task.make(cache, own, named, path, compiler);
        };
        if (!isOwn(cache.handle, try arena.dupeSentinel(u8, record.library, 0), 0o022)) return task.fail("the library '{s}/{s}' is not yours alone to write, and it would be run: remove it", .{ place, record.library });
        return .{ .kind = try task.load(cache, record), .asks_ports = record.asks_ports, .notes = record.notes };
    }

    /// VerA's program as a path without a link in it: what the environment names, else the one on the PATH.
    fn find(task: Task) Error![]const u8 {
        if (environment("VERA")) |written| return Dir.cwd().realPathFileAlloc(task.io, written, task.arena) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => task.fail("VERA={s} names no program ({t}); {s}", .{ written, err, how }),
        };
        var folders = std.mem.tokenizeScalar(u8, environment("PATH") orelse "", ':');
        while (folders.next()) |one| {
            const whole = try std.fs.path.join(task.arena, &.{ one, "vera" });
            Dir.cwd().access(task.io, whole, .{ .execute = true }) catch continue;
            return Dir.cwd().realPathFileAlloc(task.io, whole, task.arena) catch continue;
        }
        return task.fail("there is no 'vera' on the PATH; {s}", .{how});
    }

    /// The folder of everything compiled, made where it is not there, for its user alone.
    fn folder(task: Task) Error![]const u8 {
        const base = environment("XDG_CACHE_HOME") orelse try std.fs.path.join(task.arena, &.{ environment("HOME") orelse return task.fail("there is no folder to keep a compiled module in: name one by HOME or XDG_CACHE_HOME", .{}), ".cache" });
        const place = try std.fs.path.resolveAlloc(task.arena, &.{ base, "circuit-spice", "hdl" });
        _ = Dir.cwd().createDirPathStatus(task.io, place, .fromMode(0o700)) catch |err| return task.fail("the folder of compiled modules, '{s}', cannot be made ({t}): {s}", .{ place, err, elsewhere });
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
    fn make(task: Task, cache: Dir, own: []const u8, named: []const u8, path: []const u8, compiler: []const u8) Error!Record {
        const arena, const io = .{ task.arena, task.io };
        const began: std.Io.Timestamp = .now(io, .real);
        var paths: [3][]const u8 = undefined;
        for (&paths, [_][]const u8{ "library", "files", "record" }) |*whole, name| whole.* = try std.fs.path.join(arena, &.{ own, name });
        const library, const rule, const written = paths;
        // Where the source cannot be read at all, VerA says so.
        const told = try task.run(&.{ compiler, "--error-format=short", "--color=never", "--emit=core", "--shared", "--values", "--messages", "--target-cpu=" ++ processor, "-j3", "--depfile", rule, "-o", library, path });
        if (!told.succeeded) return task.fail("{s}", .{try task.complaints(compiler, told.errors, path)});
        const left_out = try task.linesOf(told.errors, "warning[VA09", &.{ "VA0909", "VA0911", "VA0912", "VA0913" });
        if (left_out.len > 0) return task.fail("this program refuses it, for VerA leaves a part of it out: {s}", .{left_out});

        const bytes = try task.read(library);
        const name = nameIn(bytes) orelse return task.fail("'{s}' writes no device of version {d} of the interface to models; {s}", .{ compiler, abi.version, how });
        var record: Record = .{ .module = name, .library = try arena.print("{s}.{s}.so", .{ name, try task.digest(&.{bytes}) }), .files = try task.filesOf(try task.read(rule)) };
        try task.look(try task.run(&.{ compiler, "-w", "--dump=amir", path }), told.errors, &record);

        Dir.cwd().setFilePermissions(io, library, .fromMode(0o700), .{}) catch |err| return task.fail("'{s}': {t}", .{ library, err });
        Dir.cwd().rename(library, cache, record.library, io) catch |err| return task.fail("'{s}' cannot be kept in '{s}' ({t}): {s}", .{ record.library, std.fs.path.dirname(own).?, err, elsewhere });
        var lines: std.ArrayList(u8) = .empty;
        try lines.print(arena, "{s}\nmodule {s}\nlibrary {s}\n{s}", .{ opening, name, record.library, if (record.asks_ports) "ports\n" else "" });
        for (record.files) |file| try lines.print(arena, "file {s} {s}\n", .{ file[0], file[1] });
        for (record.notes) |note| try lines.print(arena, "note {s}\n", .{note});
        // Without a record the next run compiles again, and is right: so after a source that was written meanwhile, which VerA may have read before.
        for (record.files) |file| if ((Dir.cwd().statFile(io, file[1], .{}) catch return record).mtime.nanoseconds >= began.nanoseconds) return record;
        Dir.cwd().writeFile(io, .{ .sub_path = written, .data = lines.items }) catch return record;
        Dir.cwd().rename(written, cache, named, io) catch {};
        return record;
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

    /// Reads from VerA's warnings, and from its intermediate form, `dumped`, what it says nowhere else: what the device leaves out of `record`'s module.
    fn look(task: Task, dumped: Done, warnings: []const u8, record: *Record) Error!void {
        const form = dumped.output;
        if (!dumped.succeeded) return task.fail("VerA does not say what it calls: {s}", .{std.mem.trim(u8, dumped.errors, " \n")});
        record.asks_ports = std.mem.find(u8, form, "calln $port_connected,") != null;
        var notes: std.ArrayList([]const u8) = .empty;
        for (texts) |name| if (calls(form, name)) try notes.append(task.arena, try task.arena.print("what '{s}' of module {s} says is not shown", .{ name, record.module }));
        if (std.mem.find(u8, warnings, "warning[VA0913]") != null) try notes.append(task.arena, try task.arena.print("'$discontinuity' of module {s} makes no step smaller", .{record.module}));
        for ([_][]const u8{ "$finish", "$stop" }) |name| if (calls(form, name)) try notes.append(task.arena, try task.arena.print("'{s}' of module {s} ends no run", .{ name, record.module }));
        // A call of a task that nobody has defined does nothing, as in ESpice. A function that nobody has defined has no value: there VerA's word stands.
        const idle = try task.linesOf(warnings, no_task, &.{});
        if (idle.len > 0) try notes.append(task.arena, try task.arena.print("no standard knows a task that module {s} calls, and nothing that would define it is loaded (VPI): the call does nothing. VerA: {s}", .{ record.module, idle }));
        const answered = try task.linesOf(warnings, "warning[VA0912]", &.{"$port_connected"});
        if (answered.len > 0) try notes.append(task.arena, try task.arena.print("module {s} asks this program for something that VerA answers itself: {s}", .{ record.module, answered }));
        record.notes = notes.items;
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

    /// Why VerA, `compiler`, made no library of `path`, by what it said, `errors`.
    fn complaints(task: Task, compiler: []const u8, errors: []const u8, path: []const u8) Allocator.Error![]const u8 {
        if (std.mem.find(u8, errors, "unknown option") != null) return task.arena.print("'{s}' is too old for this program, which has it write a library ('--shared'); {s}", .{ compiler, how });
        const lines = try task.linesOf(errors, "error[", &.{});
        // Its advice there is a word of its own command line.
        const several = if (std.mem.find(u8, lines, "the source has more than one device") != null) "; a file that '.hdl' names holds one module: give each a file of its own" else "";
        // Its linker ends by a signal where the disk is full.
        const room = for ([_][]const u8{ "cannot write", "cannot create", "failed with status" }) |word| {
            if (std.mem.find(u8, errors, word) != null) break "; " ++ elsewhere;
        } else "";
        if (lines.len > 0) return task.arena.print("VerA refuses it: {s}{s}{s}", .{ lines, several, room });
        return task.arena.print("VerA ends without a device for '{s}': {s}{s}", .{ path, std.mem.trim(u8, errors, " \n"), room });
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

    fn run(task: Task, command: []const []const u8) Error!Done {
        const done = std.process.run(task.arena, task.io, .{ .argv = command }) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else task.fail("'{s}' does not run: {t}; {s}", .{ command[0], err, how });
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

/// The module whose device the library `bytes` has, by the name of its layout; null for one of another version of the interface.
fn nameIn(bytes: []const u8) ?[]const u8 {
    const before = std.fmt.comptimePrint("vera_v{d}_", .{abi.version});
    const end = std.mem.find(u8, bytes, "__layout\x00") orelse return null;
    const start = std.mem.findLast(u8, bytes[0..end], before) orelse return null;
    return bytes[start + before.len .. end];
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

test "a task is called by its whole name" {
    // Oracle: by hand.
    const form = "    systask $strobe, %10\n    systask $strobe_all, %10\n    systask $stop\n";
    try testing.expect(calls(form, "$strobe") and calls(form, "$stop") and !calls(form, "$finish") and !calls("    systask $strobe_all, %1\n", "$strobe"));
}
