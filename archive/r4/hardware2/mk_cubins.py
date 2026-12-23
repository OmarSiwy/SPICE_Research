#!/usr/bin/env python3
"""Retarget this lane's PTX (spike2_kernels_sm89.ptx) to sm_80 / sm_89 / sm_90, assemble with ptxas,
and print per-entry SASS counts (NOP padding removed). Opcode ids come from sass_static.py's
differential calibration: 0x28 DMUL, 0x29 DADD/DSUB, 0x2b DFMA, 0x181 LDG, 0x186 STG; 0x118 is padding (NOP)."""
import sys, re, json
sys.path.insert(0, "/home/claude/work/r4/hardware2")
import sass_static as S
H = S.HERE
src = open(H + "/spike2_kernels_sm89.ptx").read()
out = {}
for arch in ("sm_80", "sm_89", "sm_90"):
    p = f"{H}/spike2_{arch}.ptx"
    open(p, "w").write(re.sub(r"^\.target .*$", f".target {arch}", src, count=1, flags=re.M))
    rc, log = S.assemble(p, arch, f"{H}/spike2_{arch}.cubin")
    assert rc == 0, log[:500]
    sec = S.sections(f"{H}/spike2_{arch}.cubin")
    regs = dict(re.findall(r"Function properties for (\w+)\n.*?Used (\d+) registers", log))
    out[arch] = {}
    print(f"\n{arch}: entry, SASS instructions (no NOP), FP64-pipe (DMUL+DADD+DFMA), DFMA, LDG, STG, registers")
    for nm, code in sorted(sec.items()):
        if not nm.startswith(".text."): continue
        h = S.ops(code); tot = sum(h.values()) - h[0x118]
        fp = h[0x28] + h[0x29] + h[0x2b]
        out[arch][nm[6:]] = dict(sass=tot, fp64=fp, dmul=h[0x28], dadd=h[0x29], dfma=h[0x2b], dsetp=h[0x2a], ldg=h[0x181], stg=h[0x186], bra=h[0x147], regs=int(regs.get(nm[6:], 0)))
        print(f"  {nm[6:]:24s} {tot:5d} {fp:5d} {h[0x2b]:5d} {h[0x181]:4d} {h[0x186]:4d} {regs.get(nm[6:], '?'):>4}")
json.dump(out, open(H + "/sass_counts_spike2.json", "w"), indent=1)
