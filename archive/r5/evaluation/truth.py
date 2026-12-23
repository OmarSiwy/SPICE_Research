"""Both arithmetics against 60 digits: is the simplified kernel as accurate as VerA's own order of operations?"""
from emit2 import *
import mpmath as mp
mp.mp.dps=60
def evalmp(g,outs,x):
    v={}
    F={'exp':mp.exp,'log':lambda a: mp.log(a) if a>0 else mp.nan,'sqrt':lambda a: mp.sqrt(a) if a>=0 else mp.nan}
    def ev(n):
        op=g.op[n]; a=g.args[n]
        if op=='v': return x[a[0]]
        if op=='const': return mp.mpf(a[0])
        if g.uni[n]: return mp.mpf(g.val[n])
        A=[v[i] if isinstance(i,int) and not isinstance(i,bool) else i for i in a]
        if op=='add': return A[0]+A[1]
        if op=='sub': return A[0]-A[1]
        if op=='mul': return A[0]*A[1]
        if op=='div': return A[0]/A[1] if A[1]!=0 else mp.nan
        if op=='rcp': return 1/A[0] if A[0]!=0 else mp.nan
        if op=='neg': return -A[0]
        if op=='strip': return A[0]
        if op in F: return F[op](A[0]) if abs(A[0])<1e6 or op!='exp' else mp.nan
        if op=='lt': return A[0]<A[1]
        if op=='le': return A[0]<=A[1]
        if op=='eq': return A[0]==A[1]
        if op=='and': return A[0] and A[1]
        if op=='not': return not A[0]
        if op=='sel': return A[1] if A[0] else A[2]
        if op=='selz': return A[1] if A[0] else mp.mpf(0)
        raise KeyError(op)
    for n in topo(g,outs): v[n]=ev(n)
    return [v[o] for o in outs]
import sys
which=sys.argv[1]; path,lo,hi={'hard':('out/ref_hard.txt',625,925),'tie':('out/ref_hard.txt',0,625),'chain':('out/ref.txt',0,200)}[which]
c=load_cards(path)['n']
# truth: the source order in shape mode (setup reals exact as given), 60 digits
g0,ad0,I0,Q0,_=build(c,'shape',0); T=I0+Q0+[x for r in forward(g0,ad0,I0)+forward(g0,ad0,Q0) for x in r]
g1,ad1,I1,Q1,_=build(c,'card',2); M=markowitz(g1,ad1,I1+Q1); S=I1+Q1+[x for r in M for x in r]
grp=[(0,3,1e-12,'current'),(3,6,1e-20,'charge'),(6,15,1e-12,'conductance'),(15,24,1e-20,'capacitance')]
wv=[0]*4; ws=[0]*4; worse=[0]*4; n=0
rows=[0,1,3]
for t,ref in c['pts'][lo:hi]:
    x=[t[0]-t[2],t[1]-t[2],t[3]-t[2]]; tr=evalmp(g0,T,[mp.mpf(a) for a in x]); s=evaluate(g1,S,*x)
    vera=[ref[i] for i in rows]+[ref[20+i] for i in rows]+[ref[4+4*i+j] for i in rows for j in rows]+[ref[24+4*i+j] for i in rows for j in rows]
    n+=1
    for k,(a,b,fl,_) in enumerate(grp):
        sc=max(abs(z) for z in tr[a:b])+fl
        ev=float(max(abs(vera[i]-tr[i]) for i in range(a,b))/sc); es=float(max(abs(s[i]-tr[i]) for i in range(a,b))/sc)
        wv[k]=max(wv[k],ev); ws[k]=max(ws[k],es); worse[k]+= es>4*ev+1e-13
for k,(_,_,_,nm) in enumerate(grp): print(f'{which:6s}{nm:12s} worst relative error: VerA {wv[k]:.1e}  kernel {ws[k]:.1e}   points where the kernel is >4x worse {worse[k]} of {n}')
