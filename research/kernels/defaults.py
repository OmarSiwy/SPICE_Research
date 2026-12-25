#!/usr/bin/env python3
"""What a BSIM4 card leaves out, in models/bsim4va.va beside ngspice's `b4set.c`: every default that is not the same number in both, with the file's
own rule for it (docs/DECISIONS.md M14). Two are left that change nothing: `version`, a word there, and `vtl`, read only where it is given.
Usage: defaults.py <b4set.c> [<bsim4va.va>]"""
import re
import sys
c=open(sys.argv[1]).read(); c=re.sub(r"/\*.*?\*/","",c,flags=re.S)
v=open(sys.argv[2] if len(sys.argv)>2 else "models/bsim4va.va").read()
decl={}
for m in re.finditer(r"`[MIB]P[A-Z]+[a-z]*\w*\(\s*(\w+)\s*,\s*([^,]+?)\s*,",v): decl.setdefault(m[1].lower(),m[2])
given=dict((m[1],m[2].strip()) for m in re.finditer(r"if \(!\$param_given\((\w+)\)\)\s*(?:begin\s*)?BSIM4\w+\s*=\s*([^;]+);",v))
def num(t):
    try: return float(t)
    except ValueError: return None
seen=0; miss=[]; odd=[]
for m in re.finditer(r"if \(!(?:model->|here->)BSIM4(\w+)Given\)\s*(?:\{\s*)?(?:model|here)->BSIM4(\w+)\s*=\s*([^;]+);",c):
    name=m[1].lower(); rhs=" ".join(m[3].split()); seen+=1
    if name not in decl: miss.append(name); continue
    a,b=num(rhs),num(decl[name]); g=given.get(name)
    if g is None and a is not None and b is not None and a==b: continue
    odd.append((name,rhs,decl[name],g))
print(seen,"defaults in b4set.c;",len(miss),"not declared here:"," ".join(miss)); print(len(odd),"to look at:")
for o in odd: print("  %-10s C: %-55s here: %-22s then: %s"%o)
