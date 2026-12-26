import re
L='/home/claude/work/r5/audit-loops/lab/src/'
def sub(f,*pairs):
    s=open(L+f).read()
    for a,b in pairs:
        assert s.count(a)==1,(f,s.count(a),a[:80]); s=s.replace(a,b)
    open(L+f,'w').write(s)
LAB='''
/// The loops audit's run-time switches (a scratch copy, never merged).
pub const lab = struct {
    /// Single-lane passes vectorised over entries.
    pub var vector: bool = false;
    /// Blocks ahead whose output lines are prefetched for writing; 0 for none.
    pub var evaluate_ahead: usize = 0;
    /// Terms ahead whose staged cell is prefetched by the pull; 0 for none.
    pub var pull_ahead: usize = 0;
    /// Entries ahead whose plane value the gather prefetches; 0 for none.
    pub var gather_ahead: usize = 0;
    /// Staging cells in tiles of `tile` instances holding every output, instead of one column per output.
    pub var tiled: bool = false;
    pub const tile = 16;
    /// The batch element the running call's element 0 is (tiled only).
    pub var base: usize = 0;
};
'''
sub('vera/abi.zig',('\ncomptime {\n    std.debug.assert(@sizeOf(Output) == 3);',LAB+'\ncomptime {\n    std.debug.assert(@sizeOf(Output) == 3);'))
s=open(L+'core/root.zig').read(); s+='\n/// The loops audit\'s switch for the solver module.\npub const lab = struct {\n    pub var vector: bool = false;\n    pub var cycles: [16]u64 = @splat(0);\n    pub inline fn now() u64 {\n        var low: u32 = undefined;\n        var high: u32 = undefined;\n        if (comptime @import("builtin").cpu.arch == .x86_64) asm volatile ("rdtsc" : [low] "={eax}" (low), [high] "={edx}" (high)) else unreachable;\n        return @as(u64, high) << 32 | low;\n    }\n    /// Charges the cycles since `mark` to `slot` and moves `mark` on.\n    pub inline fn lap(mark: *u64, slot: usize) void {\n        const t = now();\n        cycles[slot] += t - mark.*;\n        mark.* = t;\n    }\n};\n'; open(L+'core/root.zig','w').write(s)
# evaluation: tiled staging and write prefetch
sub('vera/evaluate.zig',
 ('''            while (first < chunk.end) : (first += block) {
                const count = @min(block, chunk.end - first);
''','''            var step: usize = 0;
            while (first < chunk.end) : (first += step) {
                const absolute = first + abi.lab.base;
                step = if (abi.lab.tiled and full) block - absolute % block else block;
                const count = @min(step, chunk.end - first);
                if (abi.lab.evaluate_ahead != 0) {
                    const ahead = first + abi.lab.evaluate_ahead * block;
                    if (ahead < chunk.end + 2 * block) {
                        if (abi.lab.tiled) {
                            const at = chunk.outputs[0] + (absolute / block + abi.lab.evaluate_ahead) * block * outputs.len;
                            var line: usize = 0;
                            while (line < block * outputs.len) : (line += 8) @prefetch(at + line, .{ .rw = .write, .locality = 3 });
                        } else for (chunk.outputs[0..outputs.len]) |column| {
                            @prefetch(column + ahead, .{ .rw = .write, .locality = 3 });
                            @prefetch(column + ahead + 8, .{ .rw = .write, .locality = 3 });
                        }
                    }
                }
'''),
 ('''                for (chunk.outputs[0..outputs.len], 0..) |column, index| {
                    for (column[first..][0..count], rows[0..count])''','''                for (chunk.outputs[0..outputs.len], 0..) |column, index| {
                    const at = if (abi.lab.tiled and full) absolute / block * block * outputs.len + absolute % block else first;
                    for (column[at..][0..count], rows[0..count])'''))
# chunks of whole blocks; shift vectorised and tiled
sub('kernel/library.zig',
 ('const per_chunk = @max(1, 8192 / outputs);','const per_chunk = std.mem.alignForward(usize, @max(1, 8192 / outputs), abi.lab.tile);'),
 ('        for (first..end) |element| f[element] = f[element] + g[element] * (x[element] - p[element]);','''        if (!abi.lab.vector and !abi.lab.tiled) {
            for (first..end) |element| f[element] = f[element] + g[element] * (x[element] - p[element]);
            continue;
        }
        const V = @Vector(8, f64);
        var element = first;
        while (element < end) {
            const absolute = element + abi.lab.base;
            const cell = if (abi.lab.tiled) absolute / abi.lab.tile * abi.lab.tile * record.linearize_count + absolute % abi.lab.tile else element;
            const room = if (abi.lab.tiled) abi.lab.tile - absolute % abi.lab.tile else end - element;
            const count = @min(room, end - element);
            var k: usize = 0;
            while (k + 8 <= count) : (k += 8) f[cell + k ..][0..8].* = @as(V, f[cell + k ..][0..8].*) + @as(V, g[cell + k ..][0..8].*) * (@as(V, x[element + k ..][0..8].*) - @as(V, p[element + k ..][0..8].*));
            while (k < count) : (k += 1) f[cell + k] = f[cell + k] + g[cell + k] * (x[element + k] - p[element + k]);
            element += count;
        }'''))
sub('device/assembly/run.zig',
 ('            pointers[first_output + output] = staging.column(f64, stage.cells, offsets.first_cell, count, @intCast(output), stage.lane_count)[first..].ptr;',
  '''            pointers[first_output + output] = if (device.abi.lab.tiled)
                stage.cells[offsets.first_cell + output * device.abi.lab.tile ..].ptr
            else
                staging.column(f64, stage.cells, offsets.first_cell, count, @intCast(output), stage.lane_count)[first..].ptr;'''),
 ('        assert(first_output + @max(output_count, record.state_count) <= stage.columns.len);','        device.abi.lab.base = first;\n        assert(first_output + @max(output_count, record.state_count) <= stage.columns.len);'))
sub('device/assembly/stage.zig',
 ('assert(@sizeOf(Offsets) == 20);','assert(@sizeOf(Offsets) == 24);'),
 ('pub const Offsets = struct { first_unknown: u32, first_field: u32, first_state: u32, first_cell: u32, instance_count: u32 };','pub const Offsets = struct { first_unknown: u32, first_field: u32, first_state: u32, first_cell: u32, instance_count: u32, output_count: u32 = 0 };'),
 ('                .instance_count = batch.instance_count,\n            };','                .instance_count = batch.instance_count,\n                .output_count = outputCount(batch),\n            };'),
 ('            cells += @as(u64, outputCount(batch)) * batch.instance_count;','            cells += @as(u64, outputCount(batch)) * (if (device.abi.lab.tiled) std.mem.alignForward(u64, batch.instance_count, device.abi.lab.tile) else batch.instance_count);'),
 ('        const result = staging.cellOf(row.first_cell, row.instance_count, output, instance);','''        const tile = device.abi.lab.tile;
        const result = if (device.abi.lab.tiled) row.first_cell + instance / tile * tile * row.output_count + output * tile + instance % tile else staging.cellOf(row.first_cell, row.instance_count, output, instance);'''))
sub('operating_point/waves.zig',('    return @as(u64, low) << 32 | (cell - offsets.first_cell) % offsets.instance_count;','''    const tile = device.abi.lab.tile;
    const inside = cell - offsets.first_cell;
    if (device.abi.lab.tiled) return @as(u64, low) << 32 | (inside / (tile * offsets.output_count) * tile + inside % tile);
    return @as(u64, low) << 32 | (cell - offsets.first_cell) % offsets.instance_count;'''))
# pull and gather prefetch
sub('kernel/pull.zig',
 ('    for (terms) |term| total += reduce','''    if (lab.pull_ahead != 0) for (terms, 0..) |_, k| {
        const ahead = terms.ptr + k + lab.pull_ahead;
        @prefetch(stage.ptr + @as(usize, ahead[0].cell) * lanes, .{ .locality = 3 });
    };
    for (terms) |term| total += reduce'''),
 ('const PullMap = staging.PullMap;','const lab = @import("device").abi.lab;\nconst PullMap = staging.PullMap;'))
sub('technique/charge_flux_mna.zig',
 ('        plane_terms.* = try memory.alloc(Term, plane_starts[slot_count]);','        plane_terms.* = (try memory.alloc(Term, plane_starts[slot_count] + 256))[0..plane_starts[slot_count]];\n        @memset(plane_terms.ptr[plane_starts[slot_count]..][0..256], .{ .cell = 0 });'),
 ('    const conductance_terms = try memory.alloc(Term, g_pull.terms.len);','    const conductance_terms = (try memory.alloc(Term, g_pull.terms.len + 256))[0..g_pull.terms.len];\n    @memset(conductance_terms.ptr[conductance_terms.len..][0..256], .{ .cell = 0 });'),
 ('    const capacitance_terms = try memory.alloc(Term, c_pull.terms.len);','    const capacitance_terms = (try memory.alloc(Term, c_pull.terms.len + 256))[0..c_pull.terms.len];\n    @memset(capacitance_terms.ptr[capacitance_terms.len..][0..256], .{ .cell = 0 });'))
sub('kernel/gather.zig',
 ('            if (lanes == 1) {\n','''            if (lanes == 1 and lab.gather_ahead != 0) {
                for (shared.entries[first..end], shared.column[first..end], first..) |source, *value, at| {
                    @prefetch(shared.plane.ptr + shared.entries[@min(at + lab.gather_ahead, shared.entries.len - 1)], .{ .locality = 3 });
                    value.* = shared.plane[source];
                }
                return;
            }
            if (lanes == 1) {
'''),
 ('const exec = @import("exec");','const exec = @import("exec");\nconst lab = @import("device").abi.lab;'))
# single-lane passes over entries
sub('device/assembly/root.zig',('        for (0..entries) |entry| {\n            const at = first + entry * lane_count;','''        if (lane_count == 1 and device.abi.lab.vector) {
            const iterate = stage.unknowns[first..][0..entries];
            const point = stage.limited[first..][0..entries];
            var moved: @Vector(8, bool) = @splat(false);
            var k: usize = 0;
            while (k + 8 <= entries) : (k += 8) moved = moved | (@as(@Vector(8, f64), iterate[k..][0..8].*) != @as(@Vector(8, f64), point[k..][0..8].*));
            var flag = @reduce(.Or, moved);
            while (k < entries) : (k += 1) flag = flag or iterate[k] != point[k];
            limited[0] = limited[0] or flag;
            continue;
        }
        for (0..entries) |entry| {
            const at = first + entry * lane_count;'''))
sub('solver/integrate/past.zig',
 ('        for (0..past.at[1].len) |at| {\n            const lane = at % past.lane_count;','''        if (past.lane_count == 1 and core.lab.vector) {
            if (!lanes[0]) return;
            const V = @Vector(8, f64);
            const from = if (stages[0] == 0) past.at[1] else past.stage_point[0];
            const behind = if (stages[0] == 0) past.at[2] else past.at[1];
            const factor = factors[0];
            var k: usize = 0;
            while (k + 8 <= from.len) : (k += 8) {
                const f: V = from[k..][0..8].*;
                into[k..][0..8].* = f + @as(V, @splat(factor)) * (f - @as(V, behind[k..][0..8].*));
            }
            while (k < from.len) : (k += 1) into[k] = from[k] + factor * (from[k] - behind[k]);
            return;
        }
        for (0..past.at[1].len) |at| {
            const lane = at % past.lane_count;'''),
 ('    for (0..destination.len / lane_count) |entry| for (lanes, 0..) |set, lane| {','''    if (lane_count == 1 and core.lab.vector) {
        if (lanes[0]) @memcpy(destination, source);
        return;
    }
    for (0..destination.len / lane_count) |entry| for (lanes, 0..) |set, lane| {'''))
sub('solver/nonlinear/newton.zig',('    var within = F.every;\n','''    if (@TypeOf(voltage) == []const bool and F.width == 1) if (core.lab.vector and lane_count == 1) {
        const V = @Vector(8, f64);
        const n = voltage.len;
        const scale: V = @splat(options.scale);
        var all: @Vector(8, bool) = @splat(true);
        var k: usize = 0;
        while (k + 8 <= n) : (k += 8) {
            const old: V = x[k..][0..8].*;
            const new = old + scale * @as(V, step[k..][0..8].*);
            const floor = @select(f64, @as(@Vector(8, bool), voltage[k..][0..8].*), @as(V, @splat(options.vntol)), @as(V, @splat(options.abstol)));
            all = all & (@abs(new - old) <= @as(V, @splat(options.reltol)) * @max(@abs(new), @abs(old)) + floor);
        }
        var inside = @reduce(.And, all);
        while (k < n) : (k += 1) inside = inside and rowWithin(F, x[k], x[k] + options.scale * step[k], if (voltage[k]) options.vntol else options.abstol, options.reltol);
        const done = active and !refused and inside;
        if (!active or done) return done;
        k = 0;
        while (k + 8 <= n) : (k += 8) x[k..][0..8].* = @as(V, x[k..][0..8].*) + scale * @as(V, step[k..][0..8].*);
        while (k < n) : (k += 1) x[k] += options.scale * step[k];
        return done;
    };
    var within = F.every;
'''))
sub('solver/integrate/companion.zig',
 ('''            for (0..shared.out.len / lanes) |entry| {
                const at = laneIndex(entry, first, lanes);
                var sum = weight[0]''','''            var done: usize = 0;
            if (lanes == 1 and F.width == 1 and core.lab.vector) {
                const V = @Vector(8, f64);
                while (done + 8 <= shared.out.len) : (done += 8) {
                    var sum = @as(V, @splat(shared.weights[0][0])) * @as(V, shared.planes[0][done..][0..8].*);
                    for (shared.weights[1..], shared.planes[1..]) |w, plane| sum += @as(V, @splat(w[0])) * @as(V, plane[done..][0..8].*);
                    shared.out[done..][0..8].* = sum;
                }
            }
            for (done..shared.out.len / lanes) |entry| {
                const at = laneIndex(entry, first, lanes);
                var sum = weight[0]'''))
s=open(L+'solver/integrate/companion.zig').read()
i=s.index('\npub fn rate('); j=s.index('}.group);',i); body=s[i:j]
k=body.index('            for (0..shared.out.len / lanes) |entry| {')
body=body[:k]+'''            var done: usize = 0;
            if (lanes == 1 and F.width == 1 and core.lab.vector) {
                const V = @Vector(8, f64);
                while (done + 8 <= shared.out.len) : (done += 8) shared.out[done..][0..8].* = @as(V, @splat(shared.weights[0])) * @as(V, shared.charges[done..][0..8].*) + @as(V, shared.history[done..][0..8].*);
            }
            for (done..shared.out.len / lanes) |entry| {'''+body[k+len('            for (0..shared.out.len / lanes) |entry| {'):]
s=s[:i]+body+s[j:]; open(L+'solver/integrate/companion.zig','w').write(s)
# the truncation bound over rows for one lane
s=open(L+'solver/integrate/policy.zig').read()
a=s.index('/// `bounds` for the lanes'); b=s.index('/// The mask with lane'); fn=s[a:b]
v=fn.replace('fn boundGroup(comptime F: type, ','fn boundRows(').replace('out: []f64, first: usize) void {','out: []f64) void {\n    const F = core.lanes.Lanes(f64, 8);\n    const first = 0;',1)
v=v.replace('    const lanes = history.lane_count;\n','')
v=re.sub(r'    var second = F.none;\n    for \(0..F.width\).*?\n    }\n','    const second = if (orders[0] == 2) F.every else F.none;\n',v,flags=re.S)
v=v.replace('F.load(history.steps[0], first)','F.splat(history.steps[0][0])').replace('F.load(history.steps[1], first)','F.splat(history.steps[1][0])').replace('F.load(history.steps[2], first)','F.splat(history.steps[2][0])')
v=v.replace('for (0..history.charges[0].len / lanes) |row| {\n        const at = laneIndex(row, first, lanes);','const length = history.charges[0].len;\n    // The last vector overlaps the one before it: the minimum and the poison take a row twice without a change.\n    for (0..@divCeil(length, 8)) |row| {\n        const at = @min(row * 8, length - 8);')
c=v.index('    const rooted =')
v=v[:c]+'''    _ = first;
    const least = @reduce(.Min, smallest);
    const clean = @reduce(.And, poison == poison);
    out[0] = if (!clean) std.math.nan(f64) else if (orders[0] == 2) @sqrt(least) else least;
}

'''
s=s[:a]+v+s[a:]
s=s.replace('''            boundGroup(F, shared.method,''','''            if (F.width == 1 and shared.history.lane_count == 1 and core.lab.vector and shared.history.charges[0].len >= 8) return boundRows(shared.method, shared.orders, shared.history, shared.accuracy, shared.out);
            boundGroup(F, shared.method,''')
open(L+'solver/integrate/policy.zig','w').write(s)

# cycle counters around the step passes no region splits
sub('device/assembly/root.zig',
 ('    accept(circuit, layout, stage, x, pool, width, site);\n    stage.state.settle(accepted);\n','    var mark = core.lab.now();\n    accept(circuit, layout, stage, x, pool, width, site);\n    core.lab.lap(&mark, 8);\n    stage.state.settle(accepted);\n    core.lab.lap(&mark, 9);\n    defer core.lab.lap(&mark, 10);\n'))
sub('events/state.zig',('    const entry_count = destination.len / lane_count;\n','    const entry_count = destination.len / lane_count;\n    if (lane_count == 1 and core.lab.vector) {\n        if (lanes[0]) @memcpy(destination, source);\n        return;\n    }\n'))
def lap(a,slot): return (a,a+'            core.lab.lap(&mark, %d);\n'%slot)
sub('analysis/tran.zig',
 ('            self.clock.propose(weights);\n','            var mark = core.lab.now();\n            self.clock.propose(weights);\n            core.lab.lap(&mark, 0);\n'),
 ('            for (self.flags[0], self.clock.status) |*running, status| running.* = status == .running;\n','            core.lab.lap(&mark, 1);\n            for (self.flags[0], self.clock.status) |*running, status| running.* = status == .running;\n'),
 lap('            self.unknowns.predict(self.weights[5], self.clock.stage, self.flags[0], self.x);\n',2),
 ('            const assembled = probe.begin(site.io, site.ledger);\n            const read:','            const assembled = probe.begin(site.io, site.ledger);\n            mark = core.lab.now();\n            const read:'),
 lap('            integrate.companion.history(context.pool, context.width, read, self.unknowns.reads(), self.history[1]);\n',15),
 ('            const measured = probe.begin(site.io, site.ledger);\n','            const measured = probe.begin(site.io, site.ledger);\n            var mark = core.lab.now();\n'),
 lap('            T.charges(context.system, &self.planes, self.x[0 .. n * count], self.charges.at[0], context.pool, context.width);\n',3),
 lap('            @memcpy(self.unknowns.at[0], self.x[0 .. n * count]);\n',4),
 lap('            self.unknowns.rate(self.weights[0], self.history[1], context.pool, context.width);\n',5),
 lap('            self.clock.bounds(&self.charges, context.accuracy, self.orders, self.bounds, context.pool, context.width);\n',6),
 ('            const committed = probe.begin(site.io, site.ledger);\n','            const committed = probe.begin(site.io, site.ledger);\n            var mark = core.lab.now();\n'),
 lap('            self.unknowns.discard(self.flags[1], self.x);\n',7),
 ('            const recorded = probe.begin(site.io, site.ledger);\n','            const recorded = probe.begin(site.io, site.ledger);\n            var mark = core.lab.now();\n            defer core.lab.lap(&mark, 13);\n'),
 ('                assembly.limitedLanes(','                var mark = core.lab.now();\n                assembly.limitedLanes('),
 ('                newton.accept(&self.state, unknowns, self.dx, context.system.voltage, .of(context.accuracy), context.pool, context.width);\n','                core.lab.lap(&mark, 11);\n                newton.accept(&self.state, unknowns, self.dx, context.system.voltage, .of(context.accuracy), context.pool, context.width);\n                core.lab.lap(&mark, 12);\n'),
)
sub('registry/analysis.zig',('        for (0..entries) |index| waveform.points.appendAssumeCapacity(values','        if (lane_count == 1 and core.lab.vector) return waveform.points.appendSliceAssumeCapacity(values);\n        for (0..entries) |index| waveform.points.appendAssumeCapacity(values'))
# the accept evaluation left out; the settle as a pointer swap
s=open(L+'core/root.zig').read(); s=s.replace('    pub var vector: bool = false;\n    pub var cycles','    pub var vector: bool = false;\n    pub var skip_accept: bool = false;\n    pub var swap: bool = false;\n    pub var cycles'); open(L+'core/root.zig','w').write(s)
sub('device/assembly/root.zig',('    if (std.mem.findScalar(bool, accepted, true) == null) return;\n','    if (std.mem.findScalar(bool, accepted, true) == null) return;\n    if (core.lab.skip_accept) return;\n    if (core.lab.swap and stage.lane_count == 1) {\n        accept(circuit, layout, stage, x, pool, width, site);\n        std.mem.swap([]f64, &stage.state.pending, &stage.state.committed);\n        return;\n    }\n'))
# the shift's outputs found once per model instead of once per call
s=open(L+'kernel/library.zig').read()
a=s.index('fn shift(carry: Shift, first: usize, end: usize) void {'); a2=s.index('\n',a)+1
s=s[:a2]+'''    var mark = core.lab.now();
    defer core.lab.lap(&mark, 14);
    if (core.lab.tape) return shiftTape(carry, first, end);
'''+s[a2:]
s=s.replace('const abi = @import("device").abi;','const abi = @import("device").abi;\nconst core = @import("core");')
s+='''
var tape: [512]struct { f: u16, g: u16, column: u16 } = undefined;
var tape_len: usize = 0;
var tape_of: ?*const abi.Layout = null;

fn shiftTape(carry: Shift, first: usize, end: usize) void {
    @setRuntimeSafety(false);
    if (tape_of != carry.record) {
        const record = carry.record;
        tape_len = 0;
        for (record.outputs[record.row_count..record.linearize_count], record.row_count..) |output, index| {
            if (output.plane != .g) break;
            for (record.outputs[0..record.row_count], 0..) |row, position| if (row.row == output.row) {
                tape[tape_len] = .{ .f = @intCast(position), .g = @intCast(index), .column = output.column };
                tape_len += 1;
                break;
            };
        }
        tape_of = record;
    }
    const V = @Vector(8, f64);
    for (tape[0..tape_len]) |entry| {
        const f = carry.cells[entry.f];
        const g = carry.cells[entry.g];
        const x = carry.iterate[entry.column];
        const p = carry.point[entry.column];
        var k = first;
        while (k + 8 <= end) : (k += 8) f[k..][0..8].* = @as(V, f[k..][0..8].*) + @as(V, g[k..][0..8].*) * (@as(V, x[k..][0..8].*) - @as(V, p[k..][0..8].*));
        while (k < end) : (k += 1) f[k] = f[k] + g[k] * (x[k] - p[k]);
    }
}
'''
open(L+'kernel/library.zig','w').write(s)
s=open(L+'core/root.zig').read(); s=s.replace('    pub var swap: bool = false;\n','    pub var swap: bool = false;\n    pub var tape: bool = false;\n'); open(L+'core/root.zig','w').write(s)
