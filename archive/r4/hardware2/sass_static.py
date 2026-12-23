#!/usr/bin/env python3
"""SASS-level static counts without a GPU.
Uses NVIDIA's own assembler (ptxas, from the PyPI wheel nvidia-cuda-nvcc-cu12) to lower
PTX to machine code for a named GPU architecture, then reads the cubin ELF as data.
Volta-and-later SASS is fixed 16 bytes per instruction, so section size / 16 = instructions.
Opcodes are identified by DIFFERENTIAL ASSEMBLY (no disassembler exists on PyPI): a
calibration kernel with N copies of one PTX op is assembled for two N; the opcode whose
count moves by dN (or a multiple) is that op's lowering.
"""
import struct, subprocess, sys, os, collections, json, re
HERE = "/home/claude/work/r4/hardware2"
PTXAS = HERE + "/nv/nvidia/cuda_nvcc/bin/ptxas"
SPIKE = "/home/claude/work/r3/toolchain/spike_kernels_sm89.ptx"

def sections(path):
    b = open(path, "rb").read()
    assert b[:4] == b"\x7fELF" and b[4] == 2
    shoff = struct.unpack_from("<Q", b, 0x28)[0]
    shentsize, shnum, shstrndx = struct.unpack_from("<HHH", b, 0x3A)
    sh = []
    for i in range(shnum):
        name, typ, flags, addr, off, size, link, info, align, entsize = struct.unpack_from("<IIQQQQIIQQ", b, shoff + i*shentsize)
        sh.append((name, typ, off, size))
    stroff = sh[shstrndx][2]
    out = {}
    for name, typ, off, size in sh:
        nm = b[stroff+name: b.index(b"\0", stroff+name)].decode()
        out[nm] = b[off:off+size] if typ != 8 else b""
    return out

def ops(code):
    """histogram of the low 12 bits of word 0, per 16-byte instruction"""
    h = collections.Counter()
    for i in range(0, len(code), 16):
        w0, w1 = struct.unpack_from("<QQ", code, i)
        h[w0 & 0x1FF] += 1          # 9-bit base opcode (operand-form bits masked)
    return h

def assemble(ptx_path, arch, out):
    r = subprocess.run([PTXAS, "--gpu-name", arch, "-O3", "-v", ptx_path, "-o", out], capture_output=True, text=True)
    return r.returncode, (r.stdout + r.stderr)

HDR = ".version 7.8\n.target {arch}\n.address_size 64\n\n"
def kern(name, bodylines, nfd):
    return (f".visible .entry {name}(\n\t.param .u64 {name}_p0,\n\t.param .u64 {name}_p1,\n\t.param .u64 {name}_p2\n)\n{{\n"
            f"\t.reg .f64 %fd<{nfd+8}>;\n\t.reg .b64 %rd<12>;\n\t.reg .b32 %r<4>;\n"
            f"\tld.param.u64 %rd1, [{name}_p0];\n\tld.param.u64 %rd2, [{name}_p1];\n\tld.param.u64 %rd9, [{name}_p2];\n"
            "\tmov.u32 %r1, %tid.x;\n\tcvt.u64.u32 %rd3, %r1;\n\tshl.b64 %rd4, %rd3, 3;\n"
            "\tadd.s64 %rd5, %rd1, %rd4;\n\tadd.s64 %rd6, %rd2, %rd4;\n\tadd.s64 %rd10, %rd9, %rd4;\n"
            "\tld.global.f64 %fd1, [%rd5];\n\tld.global.f64 %fd2, [%rd6];\n\tld.global.f64 %fd3, [%rd10];\n"
            + "".join("\t"+l+"\n" for l in bodylines) + "\tret;\n}\n\n")

def chain(op, n, arity):
    L = []; cur = "%fd1"; k = 4
    for i in range(n):
        dst = f"%fd{k}"; k += 1
        if arity == 1:  L.append(f"{op} {dst}, {cur};")
        elif arity == 2: L.append(f"{op} {dst}, {cur}, %fd2;")
        elif arity == 3: L.append(f"{op} {dst}, {cur}, %fd2, %fd3;")
        elif arity == "muladd":      # op = (mulop, addop)
            t = f"%fd{k}"; k += 1
            L.append(f"{op[0]} {t}, {cur}, %fd2;"); L.append(f"{op[1]} {dst}, {t}, %fd3;")
        elif arity == "st":
            L.append(f"add.rn.f64 {dst}, {cur}, %fd2;"); L.append(f"st.global.f64 [%rd5+{8*(i+1)}], {dst};")
        elif arity == "ld":
            t = f"%fd{k}"; k += 1
            L.append(f"ld.global.f64 {t}, [%rd6+{8*(i+1)}];"); L.append(f"add.rn.f64 {dst}, {cur}, {t};")
        cur = dst
    L.append(f"st.global.f64 [%rd5], {cur};")
    return L, k

CAL = [("add", "add.rn.f64", 2), ("sub", "sub.rn.f64", 2), ("mul", "mul.rn.f64", 2), ("div", "div.rn.f64", 2),
       ("sqrt", "sqrt.rn.f64", 1), ("rcp", "rcp.rn.f64", 1), ("min", "min.f64", 2), ("fma", "fma.rn.f64", 3),
       ("muladd_rn", ("mul.rn.f64", "add.rn.f64"), "muladd"), ("muladd_default", ("mul.f64", "add.f64"), "muladd"),
       ("ld", None, "ld"), ("st", None, "st")]
N1, N2 = 3, 11

def calibrate(arch):
    txt = HDR.format(arch=arch)
    for nm, op, ar in CAL:
        for n in (N1, N2):
            L, k = chain(op, n, ar)
            txt += kern(f"cal_{nm}_{n}", L, k)
    p = f"{HERE}/cal_{arch}.ptx"; open(p, "w").write(txt)
    rc, log = assemble(p, arch, f"{HERE}/cal_{arch}.cubin")
    if rc: print("calibration assemble failed", arch, log[:600]); return None
    S = sections(f"{HERE}/cal_{arch}.cubin")
    res = {}
    for nm, op, ar in CAL:
        a = ops(S[f".text.cal_{nm}_{N1}"]); b = ops(S[f".text.cal_{nm}_{N2}"])
        d = {hex(k): (b[k]-a[k]) / (N2-N1) for k in set(a)|set(b) if b[k] != a[k]}
        res[nm] = dict(delta_per_op=d, total_per_op=(sum(b.values())-sum(a.values()))/(N2-N1), n_small=sum(a.values()))
    return res

if __name__ == "__main__":
    out = {}
    v = subprocess.run([PTXAS, "--version"], capture_output=True, text=True).stdout.strip().splitlines()
    print("ptxas:", v[0] if v else "?")
    for arch in ("sm_80", "sm_89", "sm_90", "sm_100"):
        cal = calibrate(arch)
        if cal is None: continue
        print(f"\n== {arch}: calibration (SASS instructions added per PTX op; opcode: count) ==")
        for k, vv in cal.items(): print(f"  {k:15s} total/op={vv['total_per_op']:.2f}  {vv['delta_per_op']}")
        # the spike PTX: retarget by rewriting the .target line into a private copy
        src = open(SPIKE).read()
        src2 = re.sub(r"^\.target .*$", f".target {arch}", src, count=1, flags=re.M)
        p = f"{HERE}/spike_{arch}.ptx"; open(p, "w").write(src2)
        rc, log = assemble(p, arch, f"{HERE}/spike_{arch}.cubin")
        if rc: print("spike assemble failed", log[:800]); continue
        S = sections(f"{HERE}/spike_{arch}.cubin")
        ent = {}
        for nm, code in S.items():
            if nm.startswith(".text."):
                h = ops(code); ent[nm[6:]] = dict(sass=len(code)//16, hist={hex(k): c for k, c in sorted(h.items(), key=lambda x: -x[1])})
        out[arch] = dict(cal=cal, spike=ent, log=[l for l in log.splitlines() if "info" in l][:40])
        for nm, e in ent.items(): print(f"  {nm:18s} SASS instr={e['sass']:4d}  top opcodes={list(e['hist'].items())[:9]}")
        for l in out[arch]["log"][:14]: print("   ", l)
    json.dump(out, open(HERE + "/sass_static.json", "w"), indent=1)
