#!/usr/bin/env python3
"""Why `pz` fails from three cascaded stages on: dense_eigen.finite's shift rule
(four shifts, a pivot under 1e-12 of the largest entry refuses) replayed on a
linear model of research/vs-ngspice's inverting chain, poles and zeros apart."""
import numpy as np
def pencil(k):
    # unknowns: in, a_i, o_i, branch
    n=2+2*k; G=np.zeros((n,n)); C=np.zeros((n,n)); IN=0; B=n-1
    def r(a,b,g):
        for x,y,s in((a,a,1),(b,b,1),(a,b,-1),(b,a,-1)): G[x,y]+=s*g
    def c(a,b,v):
        for x,y,s in((a,a,1),(b,b,1),(a,b,-1),(b,a,-1)): C[x,y]+=s*v
    G[IN,B]=1; G[B,IN]=1; prev=IN
    for i in range(k):
        a,o=1+2*i,2+2*i
        r(prev,a,1e-4); r(o,a,1e-4); G[o,a]+=1e-3; G[o,o]+=5e-5
        c(a,o,4e-16); C[a,a]+=1.5e-15; C[o,o]+=6.5e-15; prev=o
    return G,C,prev,B
def factor(k):
    k=k.copy(); n=len(k); big=np.abs(k).max(); worst=np.inf
    for s in range(n):
        p=s+np.argmax(np.abs(k[s:,s])); worst=min(worst,abs(k[p,s])/big)
        if not abs(k[p,s])>1e-12*big: return False,worst
        k[[s,p]]=k[[p,s]]; k[s+1:,s]/=k[s,s]; k[s+1:,s+1:]-=np.outer(k[s+1:,s],k[s,s+1:])
    return True,worst
def shift(A,B):
    s=np.abs(A).sum()/np.abs(B).sum(); w=[]
    for t in range(4):
        ok,worst=factor(A+s*B); w.append(worst)
        if ok: return f"shift {t+1} ok (least pivot {worst:.1e})"
        s*=-1.7
    return "SingularPencil: least pivots "+" ".join(f"{x:.1e}" for x in w)
for k in (1,2,3,4,6,10):
    G,C,o,b=pencil(k); n=len(G); Gz=np.zeros((n+1,n+1)); Cz=Gz.copy(); Gz[:n,:n]=G; Cz[:n,:n]=C; Gz[b,n]=-1; Gz[n,o]=1
    print(k,"poles:",shift(G,C),"| zeros:",shift(Gz,Cz))
