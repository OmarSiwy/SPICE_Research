import sys, os
root=sys.argv[1]
def sub(path, pairs):
    p=os.path.join(root,path); t=open(p).read()
    for a,b in pairs:
        assert t.count(a)==1,(path,a[:90],t.count(a)); t=t.replace(a,b)
    open(p,'w').write(t)
t=open(os.path.join(root,'src/core/crew_clock.zig')).read()
if 'pub fn number' not in t:
    t+='''
/// The number behind `word` in the environment.
pub fn number(word: []const u8, otherwise: u32) u32 {
    var text: [1 << 17]u8 = undefined;
    const file: i32 = @intCast(linux.open("/proc/self/environ", .{}, 0));
    var length: usize = 0;
    while (length < text.len) {
        const more = linux.read(file, text[length..].ptr, text.len - length);
        if (more == 0 or more > text.len) break;
        length += more;
    }
    _ = linux.close(file);
    const at = std.mem.find(u8, text[0..length], word) orelse return otherwise;
    var end = at + word.len;
    while (end < length and text[end] >= '0' and text[end] <= '9') end += 1;
    return std.fmt.parseInt(u32, text[at + word.len .. end], 10) catch otherwise;
}
'''
    open(os.path.join(root,'src/core/crew_clock.zig'),'w').write(t)
H='src/solver/linear/held/'
sub(H+'root.zig',[
('const core = @import("core");','const core = @import("core");\nconst clock = core.crew_clock;'),
("        return lane.space.solve(solving.gpa, solving.pool, &lane.crew, solving.symbolic.structure, layout, asked);","""        const from = clock.look();
        const ending = try lane.space.solve(solving.gpa, solving.pool, &lane.crew, solving.symbolic.structure, layout, asked);
        if (lane.shelf.using == .own) clock.add(17, "solve.behind_own", from, lane.space.used) else clock.add(16, "solve.behind_held", from, lane.space.used);
        return ending;"""),
("values, index, .failed)","values, index, if (clock.asked(\"STALL=refill\")) .tired else .failed)"),
])
sub(H+'shelf.zig',[
('const exec = @import("exec");','const exec = @import("exec");\nconst clock = @import("core").crew_clock;'),
("            if (why == .tired and old.refills < options.refills_max and try thinned.refill(gpa, structure, values.jacobian, lane, lanes, &old.sweeps)) {\n","""            const refilling = clock.look();
            if (why == .tired and old.refills < clock.number("MAX=", options.refills_max) and try thinned.refill(gpa, structure, values.jacobian, lane, lanes, &old.sweeps)) {
                clock.add(22, "make.refill", refilling, old.sweeps.entries);
"""),
(".spent = @floatFromInt(options.refill),",".spent = @floatFromInt(clock.number(\"PRICE=\", options.refill)),"),
("        var made = try thinned.whole(gpa, structure, values.jacobian, lane, lanes, options.cut) orelse return false;\n","        const from = clock.look();\n        var made = try thinned.whole(gpa, structure, values.jacobian, lane, lanes, options.cut) orelse return false;\n        clock.add(if (why == .tired) 18 else 23, if (why == .tired) \"make.own_tired\" else \"make.own_failed\", from, made.entries);\n"),
("                factor.solves += 1;\n","                factor.solves += 1;\n                shelf.ages[@min(factor.refills, 31)][0] += 1;\n                shelf.ages[@min(factor.refills, 31)][1] += used;\n"),
("    made: Made = .{},\n\n    /// Frees every factor.","    made: Made = .{},\n    ages: [32][2]u64 = @splat(@splat(0)),\n\n    /// Frees every factor."),
("    pub fn deinit(shelf: *Shelf, gpa: Allocator) void {\n","    pub fn deinit(shelf: *Shelf, gpa: Allocator) void {\n        for (shelf.ages, 0..) |age, k| if (age[0] > 0) std.debug.print(\"age {d} solves {d} directions {d} mean {d:.2}\\n\", .{ k, age[0], age[1], @as(f64, @floatFromInt(age[1])) / @as(f64, @floatFromInt(age[0])) });\n"),
])
