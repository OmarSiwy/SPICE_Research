"""Sliding-window Newton over time. W trapezoid steps are iterated together:
device evaluation and factorisation of the W steps are independent; one forward
sweep of linear solves couples them exactly. Steps whose update passes SPICE's
test retire from the front and new ones, extrapolated, join at the back.
W=1 is ordinary SPICE Newton. Reported: rounds (sequential), evaluations."""
import numpy as np, sys
UT=0.0259; VDD=1.0
def F(x):
    s=np.logaddexp(0,x/2); return s*s, s/(1+np.exp(-x/2))
def mos(vg,vd,vs,k,vt=0.3,n=1.3,lam=0.05):
    vp=(vg-vt)/n
    a,da=F((vp-vs)/UT); b,db=F((vp-vd)/UT)
    m=1+lam*np.sqrt((vd-vs)**2+1e-4); dm=lam*(vd-vs)/np.sqrt((vd-vs)**2+1e-4)
    i=k*(a-b)
    return i*m, k*(da-db)/(n*UT)*m, k*db/UT*m+i*dm, -k*da/UT*m-i*dm
class Ckt:
    def __init__(s,inp,out,n,C,src):
        s.i=np.array(inp); s.o=np.array(out); s.n=n; s.C=C; s.src=src  # inp<0: source -1-idx
    def f(s,x,t):
        """current out of each node, its Jacobian"""
        u=np.asarray(s.src(t),float); vi=np.where(s.i>=0,x[np.maximum(s.i,0)],0.0)
        neg=s.i<0; vi[neg]=u[-1-s.i[neg]]
        vo=x[s.o]; kn,kp=40e-6*2*1.3*UT*UT*10,40e-6*2*1.3*UT*UT*10
        In,gn,dn,_=mos(vi,vo,0.0,kn)
        Ip,gp,dp,_=mos(VDD-vi,VDD-vo,0.0,kp)
        I=np.zeros(s.n); np.add.at(I,s.o,In-Ip)
        J=np.zeros((s.n,s.n)); np.add.at(J,(s.o,s.o),dn+dp)
        m=~neg; np.add.at(J,(s.o[m],s.i[m]),(gn+gp)[m])
        return I,J
def pulse(t,d,r,w,T):
    p=(t-d)%T if t>=d else -1.0
    return 0.0 if p<0 else VDD*min(1,p/r) if p<r+w else VDD*max(0,1-(p-r-w)/r)
def chain(N):
    C=np.eye(N)*1.2e-15
    for a in range(1,N):
        c=0.15e-15; C[a,a]+=c;C[a-1,a-1]+=c;C[a,a-1]-=c;C[a-1,a]-=c
    return Ckt([-1]+list(range(N-1)),range(N),N,C,lambda t:[pulse(t,20e-12,10e-12,150e-12,400e-12)])
def ring(N):
    C=np.eye(N)*1.5e-15
    return Ckt([(a-1)%N for a in range(N)],range(N),N,C,lambda t:[0])
def chains(P,L,seed=1):
    r=np.random.default_rng(seed); n=P*L; per=r.uniform(40,120,P)*1e-12; dl=r.uniform(5,40,P)*1e-12
    C=np.diag(r.uniform(0.8,2.5,n)*1e-15); i=[]
    for a in range(n): i.append(-1-(a//L) if a%L==0 else a-1)
    for _ in range(n):
        a,b=r.integers(0,n,2)
        if a!=b: c=0.1e-15; C[a,a]+=c;C[b,b]+=c;C[a,b]-=c;C[b,a]-=c
    return Ckt(i,range(n),n,C,lambda t:[pulse(t,dl[k],6e-12,per[k]/2-6e-12,per[k]) for k in range(P)])
def dc(c,x):
    for _ in range(400):
        I,J=c.f(x,0.0); dx=np.linalg.solve(J+1e-9*np.eye(c.n),-I-1e-9*x*0); dx=np.clip(dx,-.1,.1); x=x+dx
        if abs(dx).max()<1e-10: break
    return x
def run(c,x0,h,T,W,lim=0.3):
    G=c.C/h; x0=x0.copy(); I0,_=c.f(x0,0.0); hist=[x0]; X=[]; done=0; rounds=ev=0; xp=x0
    fx,fI,fJ=x0,I0,None     # last accepted
    while done<T and rounds<60*T:
        while len(X)<min(W,T-done):           # extrapolated guess for the new step
            a=X[-1] if X else fx; b=(X[-2] if len(X)>1 else (fx if X else xp)); X.append(np.clip(2*a-b,-0.2,VDD+.2))
        E=[c.f(X[k],(done+k+1)*h) for k in range(len(X))]; rounds+=1; ev+=len(X)
        dprev=np.zeros(c.n); D=[]
        for k in range(len(X)):               # exact forward sweep
            I,J=E[k]; xq,Iq,Jq=(fx,fI,None) if k==0 else (X[k-1],E[k-1][0],E[k-1][1])
            r=G@(X[k]-xq)+.5*(I+Iq)
            rhs=-r+(G@dprev-(.5*(Jq@dprev) if Jq is not None else 0))
            d=np.clip(np.linalg.solve(G+.5*J,rhs),-lim,lim); D.append(d); dprev=d
        new=[X[k]+D[k] for k in range(len(X))]
        tol=[1e-3*np.maximum(abs(new[k]),abs(X[k]))+1e-6 for k in range(len(X))]
        r=0
        while r<len(X) and np.all(abs(D[r])<=tol[r]): r+=1
        for k in range(r): xp,fx=fx,new[k]; hist.append(new[k])
        if r: fI,_=c.f(fx,(done+r)*h)
        done+=r; X=new[r:]
    return rounds,ev,np.array(hist)
if __name__=="__main__":
    cases=[("chain 50 stages",chain(50),1e-12,400),("ring 11 stages",ring(11),0.5e-12,400),("20 busy paths x 10",chains(20,10),1e-12,300)]
    for name,c,h,T in cases:
        x=dc(c,np.array([VDD*((a%2)==0) for a in range(c.n)],float)) if 'ring' not in name else np.where(np.arange(c.n)%2==0,.9,.1)
        base=None; print(name,"steps",T)
        for W in (1,2,4,8,16,32,64):
            r,e,H=run(c,x,h,T,W)
            if base is None: base=(r,e,H)
            m=min(len(H),len(base[2]))
            print(f"  W={W:3d} rounds {r:5d}  fewer rounds {base[0]/r:5.2f}x  evaluations {e/base[1]:5.2f}x  max diff {abs(H[:m]-base[2][:m]).max():.1e}  swing {np.ptp(H,axis=0).max():.2f}",flush=True)
