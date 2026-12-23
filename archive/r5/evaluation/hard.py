"""Exact rails, exchanged source and drain, +-4 V: the if-converted DAG against VerA, point by point."""
from emit2 import *
cards=load_cards('out/ref_hard.txt')
for tag in('n','p'):
    c=cards[tag]
    for name,fn in(('forward',forward),('markowitz',None)):
        g,ad,I,Q,rd=build(c,'card',2)
        if fn: G_,C_=fn(g,ad,I),fn(g,ad,Q)
        else: M=markowitz(g,ad,I+Q); G_,C_=M[:3],M[3:]
        for lo,hi,nm in((0,625,'rails and ties'),(625,2048,'+-4 V')):
            bad=0; worst=[0]*4; nonfinite=0; ex=None
            for t,r in c['pts'][lo:hi]:
                e=check(g,c,I,Q,G_,C_,[(t,r)])
                if any(x!=x for x in r): nonfinite+=1; continue
                w=max(e)
                if not w<1e-9: bad+=1; ex=ex or (t,e)
                else: worst=[max(a,b) for a,b in zip(worst,e)]
            print(tag,name,nm,'points',hi-lo,'reference not finite',nonfinite,'off by more than 1e-9:',bad,'worst of the rest',[f'{w:.1e}' for w in worst],ex)
