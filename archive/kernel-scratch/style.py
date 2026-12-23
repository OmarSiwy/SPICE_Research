import re
def rd(p): return open(p).read()
def wr(p,s): open(p,'w').write(s)
def cut(s,start,end=None):
    i=s.index(start); 
    j=s.index(end,i) if end else len(s)
    return s[:i]+s[j:], s[i:j].rstrip()+"\n\n"
P='// ---- private ----\n\n'
R='/home/claude/work/cc-vera/'
# shapes.zig: consts before pub fn
s=rd(R+'build/shapes.zig'); s,t=cut(s,"/// The round-4 bench cards","/// `more` parameters, then")
k=s.index("/// The shape as Zig:"); s=s[:k]+t+s[k:]; wr(R+'build/shapes.zig',s)
s=rd(R+'src/kernel/library.zig'); s,t=cut(s,"/// One partial's share of a row's carry.","/// `f + g * (x - point)`")
k=s.index("/// Runs `batch` across `pool`"); s=s[:k]+t+s[k:]; wr(R+'src/kernel/library.zig',s)
s=rd(R+'tests/kernels.zig'); s=s.replace(P,"",1); k=s.index("/// Every kernel of the build.\nfn kernels"); s=s[:k]+P+s[k:]; wr(R+'tests/kernels.zig',s)
s=rd(R+'src/device/vera_map.zig')
a="/// How many production models the build has.\nconst model_count = production.names.len;\n"
s=s.replace(a,""); s=s.replace("pub const count = model_count + production.kernels.len;","pub const count = production.names.len + production.kernels.len;")
s=s.replace("for (list[0..model_count], production.names) |*into, name| into.* = name;\n    for (list[model_count..]","for (list[0..production.names.len], production.names) |*into, name| into.* = name;\n    for (list[production.names.len..]")
s=s.replace("/// Every model's and kernel's evaluation entries",a+"\n/// Every model's and kernel's evaluation entries",1); wr(R+'src/device/vera_map.zig',s)
V='/home/claude/work/vera-fork/src/codegen/device/kernel/'
s=rd(V+'trace.zig'); s=s.replace("const none_u32 = std.math.maxInt(u32);\n","",1)
s=s.replace("/// The values traced so far. Everything lives","/// The values traced so far. Everything lives",1)
i=s.index("pub const Trace = struct"); s=s.replace("none_u32","std.math.maxInt(u32)") if False else s
s=s.rstrip()+"\n\nconst none_u32 = std.math.maxInt(u32);\n"
s=s.replace("""//! - `pub const Net = struct`: which unknown of the kernel each unknown of the device is.
""","""//!   - `pub fn holding(trace: *Trace, wanted: Held) Error!Node`
//! - `pub const Net = struct`: which unknown of the kernel each unknown of the device is; `floats`.
""")
# move holding above private separator in Trace
s,t=cut(s,"    /// The leaf of a held value, known or new.","    /// A phi: the value on")
k=s.index("    // ---- private ----\n"); s=s[:k]+t+s[k:]; wr(V+'trace.zig',s)
s=rd(V+'partials.zig')
s,t=cut(s,"/// An operand of a node and the node's partial by it.","/// The local partials of `node`"); s,t2=cut(s,"/// The linearised graph under elimination")
k=s.index("/// The partial of `output` by the potential"); s=(s[:k]+t+t2+s[k:]).rstrip()+"\n"; wr(V+'partials.zig',s)
s=rd(V+'limits.zig'); s,t=cut(s,"const Ladder = struct {","/// `DEVpnjlim`"); k=s.index("/// The potential each of the kernel's `count`"); s=s[:k]+"/// The clamps applied so far.\n"+t+s[k:]; wr(V+'limits.zig',s)
s=rd(V+'kernel.zig')
s=s.replace("const none_u32 = std.math.maxInt(u32);\nconst ground = @backingInt(Lowered.ground);\n\n","\n",1)
s,t=cut(s,"/// One output of a body: what it is of","/// Whether device unknown `unknown` is a net")
k=s.index("/// Writes the kernel of `shape_text`'s cards"); s=s[:k]+"const none_u32 = std.math.maxInt(u32);\nconst ground = @backingInt(Lowered.ground);\n\n"+t.replace("\nconst Kernel = struct {","\n/// The kernel being written.\nconst Kernel = struct {")+s[k:]; wr(V+'kernel.zig',s)
s=rd(V+'emit.zig')
s=s.replace("const none_u32 = std.math.maxInt(u32);\n","",1)
s,t=cut(s,"/// An `f64` as an exact Zig literal.")
k=s.index("// ---- private ----\n\nfn operatorOf"); s=s[:k]+"const none_u32 = std.math.maxInt(u32);\n\n"+t+s[k:]
s=s.replace("""//! - `pub const Constants = struct`: `entry`, `writeSetup`
//! - `pub const Body = struct`: `write`
""","""//! - `pub const Error`
//! - `pub const Constants = struct`: `init`, `entry`, `writeSetup`
//! - `pub const Columns = struct`: where a body's inputs lie.
//! - `pub const Body = struct`: `write`
//! - members: `Number.format`
"""); s=s.rstrip()+"\n"; wr(V+'emit.zig',s)
s=rd(V+'graph.zig')
s=s.replace("""//! - `pub const Node = enum(u32)`, `pub const Op = enum(u8)`, `pub const Row = struct`
//! - `pub const Leaf = enum(u32)`: which value of a prepared card a leaf reads.
""","""//! - `pub const Node = enum(u32)`: `index`; `pub const Op = enum(u8)`: `isCondition`, `operandCount`;
//!   `pub const Row = struct`: `operands`
//! - `pub const Leaf = enum(u32)`: which value of a prepared card a leaf reads: `real`, `integer`, `flag`, `format`
""").replace("`isUniform`, `value`, `constantOf`","`isUniform`, `value`, `constantOf`, `isZero`").replace("`pick`, `decided`","`pick`, `decided`, `check`")
s=s.replace("/// `op` over numbers, for folding",P+"/// `op` over numbers, for folding",1); wr(V+'graph.zig',s)
