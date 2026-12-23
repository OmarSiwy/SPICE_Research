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
