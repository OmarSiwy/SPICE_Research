#!/usr/bin/env python3
"""Every assignment of a BSIM4 source of ngspice whose right side models/bsim4va.va has nowhere, with what the file gives that name.

Usage: python3 -I research/models/assignments.py <b4temp.c or b4ld.c> <bsim4va.va>
Both are spelled alike first: no `pParam->BSIM4`, `model->BSIM4` or `BSIM4`, and `here_` for the instance's. That hides one thing: a local of the C
and a model parameter of the same name look the same (`vddeot`). Slopes (`dX_dY`) are left out. A line is a question, not a fault."""
import re
import sys
def alike(t,va):
    t=re.sub(r"/\*.*?\*/"," ",t,flags=re.S); t=re.sub(r"//[^\n]*"," ",t)
    t=re.sub(r"(pParam|model|here)->BSIM4",lambda m:"here_" if m[1]=="here" else "",t) if not va else re.sub(r"here_BSIM4","here_",t)
    t=re.sub(r"\bBSIM4","",t); t=t.replace("`","")
    for a,b in ((r"\blog\(","ln("),(r"\bfabs\(|\bABS\(","abs("),(r"\btoxel\b","toxe"),(r"\bepsroxl\b","epsrox"),(r"\bepssubl\b","epssub"),(r"\bCHARGE\b|\bCharge_q\b","q"),(r"\bM_PI\b","PI"),(r"\bNMOS\b","NMOS")): t=re.sub(a,b,t)
    return t.lower()
def rows(t):
    out=[]
    for m in re.finditer(r"(?<![=<>!+\-*/])\b(\w+)\s*([+\-*/]?)=(?!=)\s*([^;=]+);",t):
        l,op,r=m[1],m[2],re.sub(r"\s+","",m[3])
        if op: r=f"{l}{op}({r})" if op in "*/" else f"{l}{op}{r}"
        r=re.sub(r"\*\((\w+(?:[*/]\w+)*)\)$",r"*\1",r)
        out.append((l,r))
    return out
c=rows(alike(open(sys.argv[1]).read(),False)); v=rows(alike(open(sys.argv[2]).read(),True))
strip=lambda s:s.replace("here_","").replace("(","").replace(")","")
have={(strip(l),strip(r)) for l,r in v}
skip=re.compile(r"^d\w+_d|^g[a-z]+$|^\*|given|->|ckt|^0(\.0)?$|^null")
seen=set()
for l,r in c:
    k=(strip(l),strip(r))
    if k in have or k in seen or re.match(r"d\w+_d\w+$",l) or skip.search(r) : continue
    seen.add(k); other=[y for x,y in v if strip(x)==strip(l)]
    print(f"{l} = {r[:110]}\n      ours: {' | '.join(o[:90] for o in dict.fromkeys(other[:6])) if other else '-'}")
