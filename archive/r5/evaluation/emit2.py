"""Kernels of one shape (flags and the 0/+-1 setup reals n and p share): one code for both cards."""
from emit import *
import dag
def shaped(cards,S=2,special=None):
    n,p=cards['n'],cards['p']
    same={k for k in n['r'] if n['r'][k]==p['r'][k] and n['r'][k] in(0.0,1.0,-1.0)}
    if special is not None: same=special
    old=dag.G.K
    def K(g,k,v):
        if k in same: return g.c(v)
        i=g.mk('K',k); g.val[i]=v; return i
    dag.G.K=K
    r=build(n,'shape',S); dag.G.K=old
    return r
def uvals(g,card):
    """Every uniform node's value under another card."""
    v={}
    for i in range(len(g.op)):
        if not g.uni[i]: continue
        if g.op[i]=='const': v[i]=g.args[i][0]
        elif g.op[i]=='K': k=g.args[i][0]; v[i]=card['gmin'] if k==1000 else card['r'][k]
        else: v[i]=dag._ev(g.op[i],[v[j] for j in g.args[i]])
    return v
if __name__=='__main__':
    cards=load_cards('out/ref.txt')
    out=['#include "vmath.h"']
    def add(name,g,outs,lanes=None,**k):
        if lanes: vv={'n':uvals(g,cards['n']),'p':uvals(g,cards['p'])}; k['lanes']=[vv[t] for t in lanes]
        s,c=emit(g,outs,name,**k); out.append(s); print(name,'constants',c,dict(counts(g,outs)),flush=True)
    g,ad,I,Q,rd=shaped(cards)
    M=markowitz(g,ad,I+Q); Mk=[x for r in M for x in r]
    add('all_bn',g,I+Q+Mk)                                   # broadcast constants, card n
    add('all_ln',g,I+Q+Mk,lanes='n'*8)                      # constants per lane, all n
    add('all_lnp',g,I+Q+Mk,lanes='np'*4)                  # n and p alternating
    add('val_ln',g,I+Q,lanes='n'*8)
    Mi=markowitz(g,ad,I); add('dc_ln',g,I+[x for r in Mi for x in r],lanes='n'*8)
    # the Newton matrix a = G + alpha C in one sweep
    al=g.mk('alpha',0); F=[g.add(I[k],g.mul(Q[k],al)) for k in range(3)]
    Mf=markowitz(g,ad,F); add('tran_ln',g,I+Q+[x for r in Mf for x in r],lanes='n'*8)
    # ablations
    Fl=[x for r in forward(g,ad,I)+forward(g,ad,Q) for x in r]; add('fwd_ln',g,I+Q+Fl,lanes='n'*8)
    g,ad,I,Q,rd=shaped(cards,S=1); Fl=[x for r in forward(g,ad,I)+forward(g,ad,Q) for x in r]; add('src_bn',g,I+Q+Fl,fuse=False)
    g,ad,I,Q,rd=shaped(cards,S=2,special=set()); M=markowitz(g,ad,I+Q); add('flag_bn',g,I+Q+[x for r in M for x in r])
    open('gen/kernels2.c','w').write('\n'.join(out))
