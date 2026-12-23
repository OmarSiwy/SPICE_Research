from psp import *
cfg=config('/home/claude/work/vera-gen/psp103.zig','gen/core_psp.txt'); cards=load_cards('out/ref_psp.txt'); out=['#include "vmath.h"']
g,ad,I,Q,rd=build(cards['n'],'card',2,cfg=cfg); M=markowitz(g,ad,I+Q)
for nm,o in(('psp_val',I+Q),('psp_all',I+Q+[x for r in M for x in r])):
    s,k=emit(g,o,nm); out.append(s); print(nm,k)
Mi=markowitz(g,ad,I); s,k=emit(g,I+[x for r in Mi for x in r],'psp_dc'); out.append(s); print(dict(counts(g,I+[x for r in Mi for x in r])))
open('gen/kpsp.c','w').write('\n'.join(out))
pts=cards['n']['pts']; rows=[0,1,3]
with open('gen/pointspsp.h','w') as f:
    for j,nm in enumerate(('vds','vgs','vbs')): f.write(f'static const double {nm}[4096]={{'+','.join((t[0]-t[2],t[1]-t[2],t[3]-t[2])[j].hex() for t,_ in pts)+'};\n')
    f.write('static const double ref[24][4096]={'+','.join('{'+','.join(([r[i] for i in rows]+[r[20+i] for i in rows]+[r[4+4*i+j] for i in rows for j in rows]+[r[24+4*i+j] for i in rows for j in rows])[k].hex() for _,r in pts)+'}' for k in range(24))+'};\n')
