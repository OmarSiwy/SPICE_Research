"""Parareal on an inverter chain (same smooth model as modal/pipe.c, no wires): 16 slices of 125 ps, fine = trapezoid at
10 ps with source corners landed, coarse = backward Euler at 125/m ps. Iterations until every slice end is within ngspice's
1.2 mV; the bound on speedup is 1/((K+1)*Gcost + K/16), Gcost = coarse over fine cost (their Newton iterations)."""
import numpy as np
from scipy.linalg import solve_banded
N=30; VDD=1.2; vt=.035; Is=3e-6; CL=1e-15; CGD=.15e-15
def F(u): e=np.exp(-np.abs(u)); s=np.where(u>0,1/(1+e),e/(1+e)); l=np.log1p(e)+np.maximum(u,0); return l*l,2*l*s
def src(t):
    t-=.1e-9
    if t<0: return 0.
    t%=1e-9
    return VDD*t/50e-12 if t<50e-12 else VDD if t<.5e-9 else VDD*(1-(t-.5e-9)/50e-12) if t<.55e-9 else 0.
def dev(y,vin):
    vg=np.r_[vin,y[:-1]]; vd=y
    a,da=F((vg-.3)/vt); b,db=F((vg-.3-vd)/vt); c,dc=F((VDD-vg-.32)/vt); e,de=F((vd-vg-.32)/vt)
    i=Is*2.2*(a-b)-Is*(c-e); gm=Is*2.2*(da-db)/vt+Is*(dc-de)/vt; gd=Is*2.2*db/vt+Is*de/vt
    th=np.tanh((vg-.6)/.3); qg=.6e-15*(vg+.2*th)+CGD*(vg-vd); cg=.6e-15*(1+.2*(1-th*th)/.3)+CGD
    q=CL*y+CGD*(vd-vg); q[:-1]+=qg[1:]; c0=np.full(N,CL+CGD); c0[:-1]+=cg[1:]
    return i,gm,gd,q,c0
nit=0
def step(x,q,qd,t,h,be):
    global nit
    ag=(1 if be else 2)/h; y=x.copy(); vin=src(t+h)
    for k in range(60):
        i,gm,gd,qq,c=dev(y,vin); nit+=1
        r=i+ag*(qq-q)-(0 if be else 1)*qd; A=np.zeros((3,N)); A[1]=gd+1e-12+ag*c; A[2,:-1]=gm[1:]-ag*CGD; A[0,1:]=-ag*CGD
        dx=solve_banded((1,1),A,-r); dx=np.clip(dx,-.5,.5); y=y+dx
        if np.abs(dx).max()<1e-7: break
    i,gm,gd,qq,c=dev(y,vin); return y,qq,ag*(qq-q)-(0 if be else 1)*qd
bps=[.1e-9,.15e-9,.6e-9,.65e-9,1.1e-9,1.15e-9,1.6e-9,1.65e-9]
def run(x,t0,t1,h,trap):
    t=t0; q=dev(x,src(t0))[3]; qd=np.zeros(N); be=True; n=0
    while t<t1-1e-17:
        g=min(h,t1-t); nb=[b for b in bps if t+1e-17<b<t+g-1e-17]
        if trap and nb: g=nb[0]-t
        x,q,qd=step(x,q,qd,t,g,be or not trap); t+=g; n+=1; be=trap and any(abs(t-b)<1e-17 for b in bps)
    return x,n
x=np.array([VDD if k%2==0 else 0. for k in range(N)]); x,_=run(x,-1e-9,0,1e-10,False)
P=16; D=2e-9/P
ref=[x]; nf=0
n0=nit
for p in range(P): z,n=run(ref[-1],p*D,(p+1)*D,1e-11,True); ref.append(z); nf+=n
NF=nit-n0
for m in (1,2,4,6):
    G=lambda z,p: run(z,p*D,(p+1)*D,D/m,False)[0]
    U=[x]; g=[]
    n0=nit
    for p in range(P): z=G(U[-1],p); g.append(z); U.append(z)
    NG=nit-n0
    e=[max(np.abs(a-b).max() for a,b in zip(U,ref))]
    for K in range(1,P+1):
        f=[run(U[p],p*D,(p+1)*D,1e-11,True)[0] for p in range(P)]
        V=[x]
        for p in range(P): z=G(V[-1],p); V.append(z+f[p]-g[p]); g[p]=z
        U=V; e.append(max(np.abs(a-b).max() for a,b in zip(U,ref)))
        if e[-1]<1.2e-3: break
    gc=NG/NF
    print(f"coarse {m} BE steps a slice: errors V",["%.2g"%v for v in e][:9],f"K={K} Newton iterations G/F {NG}/{NF}, speedup bound on 16 cores {1/((K+1)*gc+K/P):.2f}")
