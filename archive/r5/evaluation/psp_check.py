"""Where the PSP103 kernel and VerA differ by more than 1e-9, and which of the two is right (60 digits)."""
from psp import *
import truth_eval as te
cfg=config('/home/claude/work/vera-gen/psp103.zig','gen/core_psp.txt'); c=load_cards('out/ref_psp.txt')['n']
g,ad,I,Q,_=build(c,'card',2,cfg=cfg); M=markowitz(g,ad,I+Q)
g0,ad0,I0,Q0,_=build(c,'shape',0,cfg=cfg); F0=[x for r in forward(g0,ad0,I0)+forward(g0,ad0,Q0) for x in r]
rows=[0,1,3]; grp=[(0,3,1e-15,'current'),(3,6,1e-20,'charge'),(6,15,1e-15,'conductance'),(15,24,1e-20,'capacitance')]
S=I+Q+[x for r in M for x in r]; T=I0+Q0+F0; cnt=collections.Counter(); mx=collections.Counter(); show=0; ev=collections.Counter(); es=collections.Counter(); n=0
for t,ref in c['pts'][::4]:
    x=[t[0]-t[2],t[1]-t[2],t[3]-t[2]]; s=evaluate(g,S,*x)
    vera=[ref[i] for i in rows]+[ref[20+i] for i in rows]+[ref[4+4*i+j] for i in rows for j in rows]+[ref[24+4*i+j] for i in rows for j in rows]
    bad=False; n+=1
    for a,b,fl,nm in grp:
        sc=max(abs(z) for z in vera[a:b])+fl; e=max(abs(vera[i]-s[i]) for i in range(a,b))/sc
        if not e<1e-9: cnt[nm]+=1; mx[nm]=max(mx[nm],e); bad=True
    if bad and show<40:
        show+=1; tr=te.evalmp(g0,T,[mp.mpf(a) for a in x]) if False else te.evalmp(g0,T,[te.mp.mpf(a) for a in x])
        for a,b,fl,nm in grp:
            sc=max(abs(z) for z in tr[a:b])+fl; ev[nm]=max(ev[nm],float(max(abs(vera[i]-tr[i]) for i in range(a,b))/sc)); es[nm]=max(es[nm],float(max(abs(s[i]-tr[i]) for i in range(a,b))/sc))
print('points',n,'differ by >1e-9:',dict(cnt),'largest',{k:f'{v:.1e}' for k,v in mx.items()})
print('at',show,'of them, against 60 digits: VerA',{k:f'{v:.1e}' for k,v in ev.items()},'kernel',{k:f'{v:.1e}' for k,v in es.items()})
