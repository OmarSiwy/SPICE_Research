import numpy as np
from window import *
def latches(P):
    """cross-coupled pairs written through a weak driver: positive feedback, regeneration"""
    n=2*P; C=np.eye(n)*1.5e-15; i=[];o=[]
    for p in range(P): i+= [2*p+1,2*p,-1-p]; o+=[2*p,2*p+1,2*p]
    return Ckt(i,o,n,C,lambda t:[pulse(t,(10+3*p)*1e-12,4e-12,30e-12,80e-12) for p in range(P)])
def solve_dc(c,x): return dc(c,x)
rows=[]
for name,c,hs,Tend in [("chain 50",chain(50),(1e-12,2e-12,4e-12,8e-12),400e-12),("ring 11",ring(11),(.5e-12,1e-12,2e-12,4e-12),200e-12),("20 busy paths",chains(20,10),(1e-12,2e-12,4e-12,8e-12),300e-12),("8 latches",latches(8),(.5e-12,1e-12,2e-12,4e-12),200e-12)]:
    if 'ring' in name: x=np.where(np.arange(c.n)%2==0,.9,.1)
    elif 'latch' in name: x=dc(c,np.tile([1.,0.],8))
    else:
        L=50 if 'chain' in name else 10; x=dc(c,np.array([1.0*((a%L)%2==0) for a in range(c.n)]))
    for h in hs:
        T=int(round(Tend/h)); b=run(c,x,h,T,1); s=f"{name:14s} h={h*1e12:4.1f}ps steps {T:3d} it/step {b[0]/T:4.2f} |"
        for W in (4,8,16,32):
            r,e,H=run(c,x,h,T,W); m=min(len(H),len(b[2])); s+=f" W{W}: {b[0]/r:5.1f}x ev {e/b[1]:4.2f} d {abs(H[:m]-b[2][:m]).max():.0e}{'' if len(H)>T else ' STUCK'} |"
        print(s,flush=True)
