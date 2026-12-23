#!/usr/bin/env python3
"""What build/remote.sh shows of c_judge.py runs with the one loop, as a table against the first setting of each case: c_table.py <file>."""
import re,json,sys
# table: against the first row of each case
base={}
for l in open(sys.argv[1]):
    l=l.rstrip()
    if '{"' in l and "grid" in l:
        head,js=l[:l.rindex('{"')],json.loads(l[l.rindex('{"'):])
        m=re.match(r"(\S+) (\S+) (.*?): grid (\S+) iterations (\d+) evaluations (\d+) solves (\d+) share (\S+)",l)
        c,i,o=m[1],m[2].split(",")[-1],m[3].replace("incomplete=1e-3","").strip()
        it,ev,sv=int(m[5]),int(m[6]),int(m[7])
        b=base.setdefault(c,(it,ev,sv))
        n=js; per=[(round(n.get(f"directions_{k}",0)/n.get(f"solves_{k}",1),1)) for k in range(1,8) if n.get(f"solves_{k}")]
        so=[round(n[f"solves_{k}"]) for k in range(1,8) if n.get(f"solves_{k}")]
        steps=so[0] if so else 1
        cost=(sv+2.7*it)/(b[2]+2.7*b[0])
        print(f"{c:20s} {i:9s} {o:18s} {m[4]:5s} dir/step {sv/steps:5.1f} {sv/b[2]:.3f} ref/step {it/steps:.2f} {it/b[0]:.3f} ev {ev/b[1]:.3f} cost {cost:.3f} share {float(m[8]):.3f} per {per} n {so} kept/ref {n.get('kept',0)/it:.1f} early {n.get('early',0):.0f}")
    elif l.startswith(("---","run","===")) or "ngspice's loop" in l: pass
    else: print(l[:300])
