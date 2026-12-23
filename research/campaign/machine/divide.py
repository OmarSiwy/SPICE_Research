#!/usr/bin/env python3
"""Fewer turns at the divider in the straight-line BSIM4: variants of VerA's kernel file by rewriting its text.

    divide.py <kernel file> <out.zig> shared <k>     up to k reciprocals from one divide: 1/a = b * (1/ab), 1/b = a * (1/ab)
    divide.py <kernel file> <out.zig> seed           1/b and sqrt(b) from the processor's 14-bit estimate and two Newton
                                                     steps, zero and infinity kept (width 8 on AVX-512 only; else as it was)
The first uses IEEE operations alone: one answer on every machine. The second's last bits are the estimate's: Intel's and
AMD's may differ. A group is a run of reciprocals none of which feeds another, made just before the first is read."""
import re, sys

text = open(sys.argv[1]).read()
i, j = text.index("pub noinline fn transient"), text.index("pub noinline fn static")
body = text[i:j].split("\n")
names = lambda e: re.findall(r"\bv\d+\b", e)
RECIPROCAL = re.compile(r"^(\s*)const (v\d+): L\.V = L\.con\(1\.0\) / (v\d+);$")

if sys.argv[3] == "shared":
    most, out, waiting, groups = int(sys.argv[4]), [], [], []
    def flush():
        """Products from the left, one divide, and back."""
        if not waiting: return
        groups.append(len(waiting))
        pad, tag = "            ", f"g{len(groups)}_"
        if len(waiting) == 1: out.append(f"{pad}const {waiting[0][0]}: L.V = L.con(1.0) / {waiting[0][1]};")
        else:
            left = [waiting[0][1]]
            for k in range(1, len(waiting)):
                out.append(f"{pad}const {tag}p{k}: L.V = {left[-1]} * {waiting[k][1]};"); left.append(f"{tag}p{k}")
            out.append(f"{pad}const {tag}r{len(waiting) - 1}: L.V = L.con(1.0) / {left[-1]};")
            for k in range(len(waiting) - 1, 0, -1):
                out.append(f"{pad}const {waiting[k][0]}: L.V = {tag}r{k} * {left[k - 1]};")
                out.append(f"{pad}const {tag if k > 1 else ''}{'r' + str(k - 1) if k > 1 else waiting[0][0]}: L.V = {tag}r{k} * {waiting[k][1]};")
        waiting.clear()
    # Postpone what reads a waiting reciprocal, as long as nothing but more postponed operations wants it: a list schedule.
    ops = body
    held = []                                                # operations postponed behind the waiting group
    blocked = set()                                          # names not yet written out
    def release():
        flush(); out.extend(held); held.clear(); blocked.clear()
    for line in ops:
        m = RECIPROCAL.match(line)
        d = re.match(r"\s*const (\w+)", line)
        if m and m[3] not in blocked:
            waiting.append((m[2], m[3])); blocked.add(m[2])
            if len(waiting) == most: release()
            continue
        if m or any(n in blocked for n in names(line)) or not d:
            if m and len(held) >= 0 and m[3] in blocked:     # a reciprocal of something postponed: the next group
                release(); waiting.append((m[2], m[3])); blocked.add(m[2]); continue
            if not d: release(); out.append(line); continue
            held.append(line); blocked.add(d[1]); continue
        out.append(line)
    release()
    made = "\n".join(out)
    print(f"{sum(groups)} reciprocals in {len(groups)} divides, groups {sorted(groups, reverse=True)}; square roots {made.count('@sqrt')}; other divides {len(re.findall(r' / ', made)) - len(groups)}")
else:
    made = "\n".join(RECIPROCAL.sub(r"\1const \2: L.V = near.over(W, \3);", l) for l in body)
    made = made.replace("@sqrt(", "near.root(W, ")
    print(f"{made.count('near.over')} reciprocals and {made.count('near.root')} roots from estimates")
    text = text.replace('const contract = @import("contract");', '''const contract = @import("contract");
const near = struct {
    const wide = @import("builtin").cpu.has(.x86, .avx512f);
    /// 1 / b: a 14-bit estimate, two Newton steps; where the estimate is zero or infinite it is the answer.
    inline fn over(comptime W: usize, b: @Vector(W, f64)) @Vector(W, f64) {
        const V = @Vector(W, f64);
        if (W != 8 or !wide) return @as(V, @splat(1)) / b;
        const x0 = asm ("vrcp14pd %[b], %[x]" : [x] "=v" (-> V) : [b] "v" (b));
        const one: V = @splat(1);
        const e0 = @mulAdd(V, -b, x0, one);
        const x1 = @mulAdd(V, x0, e0, x0);
        const e1 = @mulAdd(V, -b, x1, one);
        const x2 = @mulAdd(V, x1, e1, x1);
        return @select(f64, e0 == e0, x2, x0);
    }
    /// sqrt(b): the reciprocal root's estimate, two steps, the last one on the root's own remainder.
    inline fn root(comptime W: usize, b: @Vector(W, f64)) @Vector(W, f64) {
        const V = @Vector(W, f64);
        if (W != 8 or !wide) return @sqrt(b);
        const y = asm ("vrsqrt14pd %[b], %[x]" : [x] "=v" (-> V) : [b] "v" (b));
        const half: V = @splat(0.5);
        const g0 = b * y;
        const h0 = half * y;
        const r0 = @mulAdd(V, -g0, h0, half);
        const g1 = @mulAdd(V, g0, r0, g0);
        const h1 = @mulAdd(V, h0, r0, h0);
        const g2 = @mulAdd(V, @mulAdd(V, -g1, g1, b), h1, g1);
        return @select(f64, r0 == r0, g2, b);
    }
};''', 1)
    i, j = text.index("pub noinline fn transient"), text.index("pub noinline fn static")
open(sys.argv[2], "w").write(text[:i] + made + text[j:])
