"""Emits a DAG as one straight-line C kernel over vectors of W points."""
from model import *
import struct
def emit(g,outs,name,fuse=True,lanes=None,vals=None):
    """void name(const double*K,const double*const*in,double*const*out,long i): W points at i."""
    order=topo(g,outs); use=collections.Counter()
    for n in order:
        if g.uni[n] or g.op[n]=='v': continue
        for a in g.args[n]:
            if isinstance(a,int): use[a]+=1
    for o in outs: use[o]+=1
    K={}; L=[]
    def ref(a):
        if g.uni[a]:
            v=g.val[a]; k=K.setdefault(a,len(K)); return f'LOAD(K+8*{k})' if lanes else f'SET1(K[{k}])'
        return f'v{a}'
    fused=set()
    def fus(n):
        """add/sub with a single-use product operand."""
        a,b=g.args[n]
        for (p,q,side) in((a,b,0),(b,a,1)):
            if fuse and g.op[p]=='mul' and not g.uni[p] and use[p]==1: return p,q,side
        return None
    body=[]
    pend={}
    for n in order:
        if g.op[n] in('add','sub') and not g.uni[n]:
            f=fus(n)
            if f: fused.add(f[0]); pend[n]=f
    for n in order:
        if g.uni[n] or n in fused: continue
        op=g.op[n]; a=g.args[n]
        if op=='v': body.append(f'const D v{n}=LOAD(in[{a[0]}]+i);'); continue
        if op=='alpha': body.append(f'const D v{n}=SET1(in[4][0]);'); continue
        if op in('lt','le','eq'):
            body.append(f"const M v{n}=CMP({ref(a[0])},{ref(a[1])},{dict(lt='_CMP_LT_OQ',le='_CMP_LE_OQ',eq='_CMP_EQ_OQ')[op]});"); continue
        if op=='and': body.append(f'const M v{n}=v{a[0]}&v{a[1]};'); continue
        if op=='not': body.append(f'const M v{n}=(M)~v{a[0]};'); continue
        if n in pend:
            p,q,side=pend[n]; x,y=g.args[p]; x,y,q=ref(x),ref(y),ref(q)
            e=f'FMA({x},{y},{q})' if op=='add' else (f'FMS({x},{y},{q})' if side==0 else f'FNMA({x},{y},{q})')
        elif op=='add': e=f'P(add)({ref(a[0])},{ref(a[1])})'
        elif op=='sub': e=f'P(sub)({ref(a[0])},{ref(a[1])})'
        elif op=='mul': e=f'P(mul)({ref(a[0])},{ref(a[1])})'
        elif op=='div': e=f'P(div)({ref(a[0])},{ref(a[1])})'
        elif op=='rcp': e=f'vrcp({ref(a[0])})'
        elif op=='neg': e=f'NEG({ref(a[0])})'
        elif op=='strip': e=ref(a[0])
        elif op in('exp','log','sqrt'): e=f'v{op}({ref(a[0])})'
        elif op=='sel': e=f'BLEND(v{a[0]},{ref(a[1])},{ref(a[2])})'
        elif op=='selz': e=f'SELZ(v{a[0]},{ref(a[1])})'
        else: raise KeyError(op)
        body.append(f'const D v{n}={e};')
    for k,o in enumerate(outs): body.append(f'STORE(out[{k}]+i,{ref(o)});')
    if lanes: ks=','.join(float(v[a]).hex() for a in K for v in lanes)
    else: ks=','.join(float(g.val[a]).hex() for a in K)
    return f'const double {name}_K[{max(1,len(K))*(8 if lanes else 1)}] __attribute__((aligned(64)))={{{ks or 0}}};\n__attribute__((noinline)) void {name}(const double*restrict K,const double*const*restrict in,double*const*restrict out,long i){{\n'+'\n'.join(body)+'\n}\n', len(K)
if __name__=='__main__':
    cards=load_cards('out/ref.txt')
    out=['#include "vmath.h"']
    for tag in('n','p'):
        c=cards[tag]
        g,ad,I,Q,rd=build(c,'card',2)
        Fl=[x for r in forward(g,ad,I)+forward(g,ad,Q) for x in r]
        M=markowitz(g,ad,I+Q); Mk=[x for r in M for x in r]
        for name,outs in(('val',I+Q),('fwd',I+Q+Fl),('mkw',I+Q+Mk),('ival',I),('iac',I+Mk[:9])):
            s,k=emit(g,outs,f'{name}_{tag}'); out.append(s); print(tag,name,'constants',k,dict(counts(g,outs)))
    open('gen/kernels.c','w').write('\n'.join(out))
    # reference points for the timing harness
    with open('gen/points.h','w') as f:
        for tag in('n','p'):
            pts=cards[tag]['pts']
            for j,nm in enumerate(('vds','vgs','vbs')):
                col=[(t[0]-t[2],t[1]-t[2],t[3]-t[2])[j] for t,_ in pts]
                f.write(f'static const double {nm}_{tag}[4096]={{'+','.join(x.hex() for x in col)+'};\n')
            rows=[0,1,3]
            for k in range(24):
                col=[]
                for t,r in pts:
                    if k<3: col.append(r[rows[k]])
                    elif k<6: col.append(r[20+rows[k-3]])
                    elif k<15: col.append(r[4+4*rows[(k-6)//3]+rows[(k-6)%3]])
                    else: col.append(r[24+4*rows[(k-15)//3]+rows[(k-15)%3]])
                f.write(f'static const double ref{k}_{tag}[4096]={{'+','.join(x.hex() for x in col)+'};\n')
