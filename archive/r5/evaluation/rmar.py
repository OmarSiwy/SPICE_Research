"""Other elimination orders on the same graph: does a better one than greedy Markowitz exist cheaply?"""
import model, re
from emit2 import *
src=open('model.py').read(); src=src[src.index('def markowitz('):src.index('def forward(')]
cards=load_cards('out/ref.txt')
def variant(tag,expr):
    s=src.replace('def markowitz(',f'def mk_{tag}(').replace('return a*b-0.3*(a+b)',f'return {expr}')
    ns=dict(model.__dict__); exec(s,ns); return ns['mk_'+tag]
for tag,expr in(('plain','a*b'),('used','a*b-0.3*(a+b)'),('fill','a*b-a-b'),('fwdlast','a*b+1e-3*pos[n]'),('revlast','a*b-1e-3*pos[n]'),('nontrivial','sum(1 for w in pred[n].values() if not g.isc(w))*b*0.5+sum(1 for w in succ[n].values() if not g.isc(w))*a*0.5-0.3*(a+b)')):
    g,ad,I,Q,rd=shaped(cards); M=variant(tag,expr)(g,ad,I+Q); c=counts(g,I+Q+[x for r in M for x in r]); print(tag,expr[:40],{k:c[k] for k in('total','mul','addsub','sel','arith_uops')})
