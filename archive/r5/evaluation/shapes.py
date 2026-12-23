"""What specialisation buys: op counts by what the kernel knows of the card."""
from model import *
import dag
cards=load_cards('out/ref.txt')
def uniform_ops(g,outs):
    """Bias-independent operations reachable from the outputs (executed per evaluation today, if not hoisted)."""
    seen=set(); st=list(outs); c=collections.Counter()
    while st:
        n=st.pop()
        if n in seen: continue
        seen.add(n)
        if g.op[n] in('v','x','const','K','inst'): continue
        if g.uni[n]: c[g.op[n]]+=1
        for a in g.args[n]:
            if isinstance(a,int) and not isinstance(a,bool): st.append(a)
    return c
def run(card,mode,S,label,special):
    dag.G.K0=dag.G.K
    def K(g,k,v):
        if g.mode=='card' or special(k,v): return g.c(v)
        i=g.mk('K',k); g.val[i]=v; return i
    dag.G.K=K
    g,ad,I,Q,rd=build(card,mode,S)
    M=markowitz(g,ad,I+Q); o=I+Q+[x for r in M for x in r]
    dag.G.K=dag.G.K0
    show=lambda c:{k:c[k] for k in('total','arith_uops','div','sqrt','exp','log','sel')}
    print(f'{label:44s} values {show(counts(g,I+Q))}\n{"":44s} full   {show(counts(g,o))}  uniform ops in values {sum(uniform_ops(g,I+Q).values())}')
    return g,I,Q,M
n,p=cards['n'],cards['p']
same={k for k in n['r'] if n['r'][k]==p['r'][k] and n['r'][k] in(0.0,1.0,-1.0)}
print('flags that differ between n and p:',[k for k in n['b'] if n['b'][k]!=p['b'][k]],'ints',n['i'],p['i'])
print('setup reals: 0 or +-1 in n',sum(v in(0,1,-1) for v in n['r'].values()),'in p',sum(v in(0,1,-1) for v in p['r'].values()),'the same in both',len(same))
run(n,'shape',0,'flags only, source arithmetic',lambda k,v:False)
run(n,'shape',2,'flags only, simplified',lambda k,v:False)
run(n,'shape',2,'flags + 0/1 pattern common to n and p',lambda k,v:k in same)
run(n,'shape',2,'flags + 0/1 pattern of n',lambda k,v:v in(0.0,1.0,-1.0))
run(n,'card',2,'every card value of n',lambda k,v:True)
