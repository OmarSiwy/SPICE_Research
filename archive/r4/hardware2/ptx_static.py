#!/usr/bin/env python3
"""Static analysis of the PTX emitted by round 3's toolchain spike.
Reads the .ptx as DATA (never executes it). For each .entry:
  - instruction count and opcode histogram
  - f64 arithmetic ops (add/sub/mul/div/sqrt/min/max/neg/abs/fma .f64), by kind
  - global loads/stores (bytes per element), param loads, table loads (exp_tab)
  - integer and conversion ops, branches, calls
  - basic-block structure, and the longest dependency chain (critical path) through
    the straight-line code in units of instructions and of Volta-latency cycles
Then a roofline per GPU from datasheet numbers.
"""
import re, sys, json, collections

PTX = sys.argv[1] if len(sys.argv) > 1 else "/home/claude/work/r3/toolchain/spike_kernels_sm89.ptx"
src = open(PTX).read().splitlines()

# --- split into entries --------------------------------------------------
entries = {}
cur = None
depth = 0
for ln in src:
    if ln.startswith(".global"):
        continue
    m = re.match(r"\.(?:visible|weak)?\s*\.?(entry|func)\s+(?:\([^)]*\)\s*)?([\w$]+)\s*\(", ln)
    if m and depth == 0:
        cur = m.group(2); entries[cur] = []
    if cur is not None:
        entries[cur].append(ln)

reg_re = re.compile(r"%[\w]+")
F64_ARITH = ("add", "sub", "mul", "div", "sqrt", "rsqrt", "rcp", "min", "max", "neg", "abs", "fma")

def analyse(name, lines):
    body = []
    labels = {}
    for ln in lines:
        s = ln.strip()
        if not s or s.startswith("//") or s.startswith(".") or s in ("{", "}", ")"):
            if re.match(r"^\$?[\w$]+:", s): pass
            else: continue
        m = re.match(r"^(\$?[\w$.]+):", s)
        if m:
            labels[m.group(1)] = len(body); continue
        if s.endswith(";"):
            body.append(s[:-1])
    hist = collections.Counter()
    f64 = collections.Counter()
    ld_global = st_global = ld_param = ld_tab = ld_other = 0
    ld_bytes = st_bytes = tab_bytes = 0
    branches = calls = 0
    int_ops = conv = sel = cmp_ = mov = 0
    # dependency depth
    depth_instr = {}   # reg -> chain length in instructions
    depth_cyc = {}     # reg -> chain length in cycles (Jia et al. Volta latencies)
    crit_i = crit_c = 0
    last_tab_addr = set()
    for ins in body:
        ins2 = re.sub(r"^@!?%\w+\s+", "", ins)          # predicated
        op = ins2.split()[0]
        hist[op] += 1
        parts = op.split(".")
        base = parts[0]
        ty = parts[-1]
        args = ins2[len(op):]
        regs = reg_re.findall(args)
        dst = regs[0] if regs else None
        srcs = regs[1:] if regs else []
        lat = 4
        if base == "ld":
            sz = {"f64":8,"u64":8,"s64":8,"b64":8,"f32":4,"u32":4,"s32":4,"b32":4,"u16":2,"s16":2,"u8":1,"s8":1,"b8":1}.get(ty,8)
            if "param" in parts:
                ld_param += 1; lat = 4
            elif "global" in parts:
                # distinguish table loads (address derived from exp_tab) by a look-behind flag
                if any(r in last_tab_addr for r in regs[1:]):
                    ld_tab += 1; tab_bytes += sz
                else:
                    ld_global += 1; ld_bytes += sz
                lat = 28
            else:
                ld_other += 1; lat = 28
                if any(r in last_tab_addr for r in regs[1:]):
                    ld_tab += 1; tab_bytes += sz; ld_other -= 1
            srcs = regs[1:]
        elif base == "st":
            sz = {"f64":8,"u64":8,"s64":8,"b64":8,"f32":4,"u32":4,"s32":4}.get(ty,8)
            st_global += 1; st_bytes += sz
            dst = None; srcs = regs
            lat = 4
        elif base in ("bra",):
            branches += 1; dst=None; srcs=regs
        elif base == "call":
            calls += 1
        elif base in F64_ARITH and ty == "f64":
            f64[base] += 1
            lat = {"div": 8*4, "sqrt": 8*4}.get(base, 8)   # div/sqrt: several dependent FP64 steps (argued)
        elif base in ("cvt","cvta"):
            conv += 1
            if "f64" in parts: lat = 8
        elif base in ("selp",):
            sel += 1
            if ty == "f64": lat = 4
        elif base in ("setp",):
            cmp_ += 1
            if ty == "f64": lat = 8
        elif base == "mov":
            mov += 1
            lat = 0 if True else 4
            if "exp_tab" in args and dst: last_tab_addr.add(dst)
        elif base in ("ret",):
            dst=None
        else:
            int_ops += 1
        # propagate table-address taint through integer adds/shifts
        if dst and any(r in last_tab_addr for r in srcs) and base in ("add","shl","and","or","mul","cvt","mov"):
            if ty in ("s64","u64","b64"): last_tab_addr.add(dst)
        di = max([depth_instr.get(r,0) for r in srcs] + [0]) + (0 if base=="mov" else 1)
        dc = max([depth_cyc.get(r,0) for r in srcs] + [0]) + lat
        if dst:
            depth_instr[dst] = di; depth_cyc[dst] = dc
        crit_i = max(crit_i, di); crit_c = max(crit_c, dc)
    n = len(body)
    f64_total = sum(f64.values())
    return dict(name=name, instr=n, f64_total=f64_total, f64=dict(f64),
                ld_global=ld_global, ld_bytes=ld_bytes, st_global=st_global, st_bytes=st_bytes,
                ld_tab=ld_tab, tab_bytes=tab_bytes, ld_param=ld_param, ld_other=ld_other,
                branches=branches, calls=calls, int_ops=int_ops, conv=conv, selp=sel, setp=cmp_, mov=mov,
                labels=len(labels), crit_instr=crit_i, crit_cycles=crit_c, hist=dict(hist))

res = [analyse(k, v) for k, v in entries.items()]
out = {"ptx": PTX, "entries": res}
json.dump(out, open("/home/claude/work/r4/hardware2/ptx_static.json","w"), indent=1)

print(f"{'entry':18s} {'ins':>4s} {'f64':>4s} {'add':>3s} {'sub':>3s} {'mul':>3s} {'div':>3s} {'sqrt':>4s} {'mnmx':>4s} {'neg':>3s} {'ldG':>3s} {'stG':>3s} {'ldTab':>5s} {'ldPar':>5s} {'int':>4s} {'cvt':>3s} {'setp':>4s} {'selp':>4s} {'bra':>3s} {'call':>4s} {'lbl':>3s} {'critI':>5s} {'critCyc':>7s}")
for r in res:
    f=r['f64']
    print(f"{r['name']:18s} {r['instr']:4d} {r['f64_total']:4d} {f.get('add',0):3d} {f.get('sub',0):3d} {f.get('mul',0):3d} {f.get('div',0):3d} {f.get('sqrt',0):4d} {f.get('min',0)+f.get('max',0):4d} {f.get('neg',0)+f.get('abs',0):3d} {r['ld_global']:3d} {r['st_global']:3d} {r['ld_tab']:5d} {r['ld_param']:5d} {r['int_ops']:4d} {r['conv']:3d} {r['setp']:4d} {r['selp']:4d} {r['branches']:3d} {r['calls']:4d} {r['labels']:3d} {r['crit_instr']:5d} {r['crit_cycles']:7d}")
