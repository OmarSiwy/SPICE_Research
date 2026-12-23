"""Run-time specialisation without differentiating at run time: fold the 0/1 pattern into the flags-only kernel's
finished graph in one pass, and count against differentiating after folding. Phase times in Python beside."""
from jit import *
import time
cards=load_cards('out/ref.txt'); n,p=cards['n'],cards['p']
same={k for k in n['r'] if n['r'][k]==p['r'][k] and n['r'][k] in(0.0,1.0,-1.0)}
t0=time.perf_counter(); g,ad,I,Q,rd=shaped(cards,2,special=set()); t1=time.perf_counter()
M=markowitz(g,ad,I+Q); t2=time.perf_counter(); outs=I+Q+[x for r in M for x in r]
h=G('shape',2,True); m={}
def visit():
    seen=set(); st=[(o,0) for o in outs]
    while st:
        a,q=st.pop()
        if q:
            op=g.op[a]; A=[m[x] if isinstance(x,int) and not isinstance(x,bool) and op not in('v','K') else x for x in g.args[a]]
            if op=='const': m[a]=h.c(A[0]) if False else h.c(g.args[a][0])
            elif op=='K':
                k=g.args[a][0]
                if k in same: m[a]=h.c(g.val[a])
                else: i=h.mk('K',k); h.val[i]=g.val[a]; m[a]=i
            elif op=='v': m[a]=h.mk('v',A[0])
            elif op in('add','sub','mul','div','neg','rcp','selz','sel'): m[a]=getattr(h,op)(*A)
            elif op in('exp','log','sqrt'): m[a]=h.fn(op,A[0])
            elif op in('lt','le','eq'): m[a]=h.cmp(op,*A)
            elif op=='and': m[a]=h.and_(*A)
            elif op=='not': m[a]=h.not_(A[0])
            elif op=='strip': m[a]=A[0] if h.uni[A[0]] else h.mk('strip',A[0])
            continue
        if a in seen: continue
        seen.add(a); st.append((a,1))
        if g.op[a] not in('v','K','const'):
            for x in g.args[a]:
                if isinstance(x,int) and not isinstance(x,bool) and x not in seen: st.append((x,0))
visit(); t3=time.perf_counter()
o2=[m[o] for o in outs]; c=counts(h,o2); print('fold after elimination',{k:c[k] for k in('total','arith_uops','div','exp','log','sel')})
g2,ad2,I2,Q2,_=shaped(cards); M2=markowitz(g2,ad2,I2+Q2); c=counts(g2,I2+Q2+[x for r in M2 for x in r]); print('elimination after fold',{k:c[k] for k in('total','arith_uops','div','exp','log','sel')})
t4=time.perf_counter(); L,K=lower(h,o2); text,stat,sec=allocate(L,'x',K); t5=time.perf_counter()
print(f'Python seconds: read {t1-t0:.3f}, differentiate {t2-t1:.3f}, fold {t3-t2:.3f}, select and allocate {t5-t4:.3f}; nodes folded {len(m)}')
