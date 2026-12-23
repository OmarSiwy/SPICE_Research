import sys,re
T=sys.argv[1]+'/src/solver/linear/held/'
def sub(f,a,b,c=1):
    s=open(T+f).read(); assert s.count(a)==c,(f,a,s.count(a)); open(T+f,'w').write(s.replace(a,b))
open(T+'trace.zig','w').write('''//! Scratch trace.
pub var units: u32 = 0;
pub var vw: f64 = 3;
pub var mw: f64 = 0.5;
pub var parts_made: [3]u64 = @splat(0);
pub var inverting: u64 = 0;
pub var above_products: u64 = 0;
pub var part_products: u64 = 0;
pub var making: [2]u64 = @splat(0);
pub var clock: [64]u64 = @splat(0);
pub var set_done: [64]u64 = @splat(0);
pub var path: [8]u64 = @splat(0);
pub var sum: [8]u64 = @splat(0);
pub var phase: usize = 0;
pub var top: u64 = 0;
pub var visits: u64 = 0;
pub var meets: u64 = 0;
pub fn now() u64 {
    var lo: u32 = undefined;
    var hi: u32 = undefined;
    asm volatile ("rdtsc" : [lo] "={eax}" (lo), [hi] "={edx}" (hi));
    return (@as(u64, hi) << 32) | lo;
}
pub fn most() u64 { var m: u64 = 0; for (clock[0..units]) |c| m = @max(m, c); return m; }
pub fn meet(alone: u64, p: usize) void {
    const m = most() + alone;
    path[p] += m; sum[p] += alone; meets += 1;
    @memset(&clock, 0);
}
''')
sub('nodes.zig','Shares = try .init(memory, &structure.tree, crew.size);','Shares = try .init(memory, &structure.tree, if (@import("trace.zig").units > 0) @min(@import("trace.zig").units, structure.tree.parts) else crew.size);')
sub('root.zig','const nodes = @import("nodes.zig");','pub const nodes = @import("nodes.zig");\npub const trace = @import("trace.zig");')
# walk
s=open(T+'crew.zig').read()
a='        if (crew.size == 1) return visit(context, index);\n'
assert a in s
s=s.replace(a,'''        if (crew.size == 1) {
            if (trace.units == 0) return visit(context, index);
            const set1 = &shares.sets[index];
            var start: u64 = trace.clock[set1.owner];
            for (if (way == .up) set1.branches else set1.over) |other| start = @max(start, trace.set_done[other]);
            const t = trace.now();
            visit(context, index);
            const took = trace.now() - t;
            trace.sum[trace.phase] += took;
            if (index >= shares.units) { trace.top += took; trace.visits += 1; }
            trace.set_done[index] = start + took;
            trace.clock[set1.owner] = start + took;
            return;
        }
''')
s=s.replace('const Flag = exec.Flag;','const Flag = exec.Flag;\nconst trace = @import("trace.zig");')
s=s.replace('        if (crew.size == 1) return alone(context);\n','''        if (crew.size == 1) {
            if (trace.units == 0) return alone(context);
            const t = trace.now();
            alone(context);
            return trace.meet(trace.now() - t, 0);
        }
''')
open(T+'crew.zig','w').write(s)
s=open(T+'gcr.zig').read()
s=s.replace('const slices = @import("slices.zig");','const slices = @import("slices.zig");\nconst trace = @import("trace.zig");',1)
def tr(old,body):
    global s; assert s.count(old)==1,old; s=s.replace(old,body)
unit='''if (trace.units > 0) { for (spans, 0..) |own, u| { const t = trace.now(); %s const took = trace.now() - t; trace.clock[u] += took; trace.sum[%d] += took; } } else '''
tr("                    for (spans) |own| for (own) |span| {\n                        run.structure.matrix.fill","                    "+"for (spans, 0..) |own, u| { const t = trace.now(); defer { trace.clock[u] += trace.now() - t; trace.sum[1] += trace.now() - t; } for (own) |span| {\n                        run.structure.matrix.fill")
tr("                        sound = run.take(span) and sound;\n                    };","                        sound = run.take(span) and sound;\n                    } }")
tr("                    making.measure(spans, first);","                    if (trace.units > 0) { var w0: f64 = 0; var f0: f64 = 0; for (0..spans.len) |u| { const t = trace.now(); making.measure(spans[u..][0..1], first); const took = trace.now() - t; trace.clock[u] += took; trace.sum[2] += took; w0 = @max(w0, space.sums[first + 1]); f0 = @max(f0, space.sums[first + 2]); } space.sums[first + 1] = w0; space.sums[first + 2] = f0; } else making.measure(spans, first);")
i=s.index("                    for (spans) |own| for (own) |span| run.structure.matrix.multiply("); j=s.index("\n",i)
l=s[i:j].strip().replace("for (spans) |own| ","")
s=s[:i]+"                    "+unit%(l,3)+"{ for (spans) |own| "+l+" }"+s[j:]
tr("                    for (parts.from..parts.to) |part| making.dots(@intCast(part), k);","                    if (trace.units > 0) { for (shares.sets[0..shares.units], 0..) |set, u| { const t = trace.now(); for (set.lo..set.hi) |part| making.dots(@intCast(part), k); const took = trace.now() - t; trace.clock[u] += took; trace.sum[4] += took; } } else for (parts.from..parts.to) |part| making.dots(@intCast(part), k);")
tr("                    for (spans) |own| for (own) |span| making.subtract(span, !again);",unit%("for (own) |span| making.subtract(span, !again);",5)+"for (spans) |own| for (own) |span| making.subtract(span, !again);")
tr("                run.finish(spans, parts);","                if (trace.units > 0) { var w0: f64 = 0; for (0..spans.len) |u| { const t = trace.now(); run.finish(spans[u..][0..1], parts); const took = trace.now() - t; trace.clock[u] += took; trace.sum[6] += took; w0 = @max(w0, space.sums[first]); } space.sums[first] = w0; trace.meet(0, 0); } else run.finish(spans, parts);")
open(T+'gcr.zig','w').write(s)

sub('structure.zig','work.* = vector_work + matrix_work *','work.* = @import("trace.zig").vw + @import("trace.zig").mw *')
sub('structure.zig','const vector_work = 3;','pub const vector_work = 3;')
sub('structure.zig','const matrix_work = 0.5;','pub const matrix_work = 0.5;')
sub('nodes.zig','    if (crew.size == 1) making.work(0, 0)','    if (@import("trace.zig").units > 0) {\n        const tz = @import("trace.zig");\n        @memset(&tz.clock, 0); @memset(&tz.set_done, 0);\n        const before = tz.sum[0]; const top = tz.top;\n        making.work(0, 0);\n        tz.making[0] += tz.sum[0] - before; tz.making[1] += tz.most(); tz.sum[0] = before; tz.top = top;\n        @memset(&tz.clock, 0); @memset(&tz.set_done, 0);\n    } else if (crew.size == 1) making.work(0, 0)')

sub('nodes.zig','            const made = if (working.scratch)','            const tn = @import("trace.zig").now(); defer { const tz = @import("trace.zig"); tz.parts_made[if (node < making.structure.tree.parts) 0 else 1] += tz.now() - tn; }\n            const made = if (working.scratch)')
sub('nodes.zig','        making.sides[index] = Sides.init(','        const ts = @import("trace.zig").now(); defer { const tz = @import("trace.zig"); tz.parts_made[2] += tz.now() - ts; }\n        making.sides[index] = Sides.init(')

sub('nodes.zig','    if (node >= tree.parts) try invert(gpa, piece, lo, hi);','    const ti = @import("trace.zig").now(); if (node >= tree.parts) try invert(gpa, piece, lo, hi); if (node >= tree.parts) @import("trace.zig").parts_made[1] -= 0; if (node >= tree.parts) { const tz = @import("trace.zig"); tz.inverting += tz.now() - ti; tz.above_products += piece.products; } else { const tz = @import("trace.zig"); tz.part_products += piece.products; }')
