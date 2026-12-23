"""Standard GCR (two meetings a direction) against pipelined GCR (one), in f32, on recorded systems, behind the held matrix's thinned factor.

    one_meeting.py <record> <solves>

A record is what the held solver was given in a run: the pattern and the order, then every held matrix and every system. The
core does not write one; branch `held-dump` holds the ten lines that do. Not shipped: a record is 35 to 170 MB."""
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as sla, sys
f=open(sys.argv[1],'rb'); take=int(sys.argv[2])
def words():
    n=int(np.fromfile(f,np.uint64,1)[0]); return np.fromfile(f,np.uint32,n).astype(np.int64)
start,row,order=words(),words(),words(); n=len(start)-1; nz=len(row)
F=np.float32
passive=[]; solves=[]
while True:
    k=np.fromfile(f,np.uint64,1)
    if len(k)==0: break
    w=np.fromfile(f,np.float64,1)[0]; v=np.fromfile(f,np.float64,nz)
    if k[0]==0: passive.append((w,v))
    else: solves.append((w,v,np.fromfile(f,np.float64,n),np.fromfile(f,np.float64,n)))
P=order
def mat(v): return sp.csc_matrix((v,row,start),shape=(n,n)).tocsr()[P][:,P]
def thin(v,cut=1e-3):
    lu=sla.splu(sp.csc_matrix(mat(v)),permc_spec='NATURAL',diag_pivot_thresh=0,options=dict(SymmetricMode=True))
    L=lu.L.tocsr(); L.data[np.abs(L.data)<cut]=0; L.eliminate_zeros(); d=lu.U.diagonal()
    return L.astype(F),d.astype(F),L.T.tocsr().astype(F)
fac=[(w,thin(v)) for w,v in passive]
def apply(m,r):
    L,d,U=m; y=sla.spsolve_triangular(L,r.astype(F),lower=True,unit_diagonal=True).astype(F)/d
    return sla.spsolve_triangular(U,y,lower=False,unit_diagonal=True).astype(F)
def stop(z,x,itol):
    reach=max(1,np.max(np.abs(x)*itol)); return np.max(np.abs(z)*itol)<=max(1e-5*reach,1e-3 if reach>3 else 0)
def standard(A,s,u_,itol,m,b):
    r=(b*s).astype(F); Z=[];C=[];x=np.zeros(n)
    for k in range(60):
        z=apply(m,r*u_)
        if stop(z,x,itol): return x+z,k+1,k
        c=((A@z)*s).astype(F); zz=z.astype(np.float64).copy(); 
        for zj,cj in zip(Z,C):
            h=float(np.dot(c.astype(float),cj)); c=(c-F(h)*cj).astype(F); zz=zz-h*zj
        g=1/np.linalg.norm(c.astype(float)); c=(c*F(g)).astype(F); zz*=g
        a=float(np.dot(c.astype(float),r)); r=(r-F(a)*c).astype(F); x=x+a*zz; Z.append(zz);C.append(c)
    return x,60,60
def piped(A,s,u_,itol,m,b):
    r=(b*s).astype(F); u=apply(m,r*u_); w=((A@u)*s).astype(F); sweeps=products=1
    p,q,S,T=[],[],[],[]; x=np.zeros(n)
    for k in range(60):
        if stop(u,x,itol): return x+u,sweeps,products
        mm=apply(m,w*u_); nn=((A@mm)*s).astype(F); sweeps+=1; products+=1
        h=[float(np.dot(w.astype(float),sj)) for sj in S]; ww=float(np.dot(w.astype(float),w)); rw=float(np.dot(r.astype(float),w)); rs=[float(np.dot(r.astype(float),sj)) for sj in S]
        pi,si,qi,ti=u.astype(float),w.copy(),mm.copy(),nn.copy()
        for hj,pj,sj,qj,tj in zip(h,p,S,q,T): pi=pi-hj*pj; si=(si-F(hj)*sj).astype(F); qi=(qi-F(hj)*qj).astype(F); ti=(ti-F(hj)*tj).astype(F)
        l2=ww-sum(v*v for v in h)
        if not l2>1e-6*ww: return x+u,sweeps,-products
        g=1/np.sqrt(l2); a=(rw-sum(i*j for i,j in zip(h,rs)))*g
        pi*=g; si=(si*F(g)).astype(F); qi=(qi*F(g)).astype(F); ti=(ti*F(g)).astype(F)
        x=x+a*pi; r=(r-F(a)*si).astype(F); u=(u-F(a)*qi).astype(F); w=(w-F(a)*ti).astype(F)
        p.append(pi);S.append(si);q.append(qi);T.append(ti)
    return x,sweeps,-products
out=[]
for w,v,b,x0 in solves[::max(1,len(solves)//take)]:
    A=mat(v); d=np.abs(A.diagonal()); tol=1e-3*np.abs(x0[P])+1e-6
    s=(1/(d*tol)).astype(F); u_=(d*tol).astype(F); itol=1/tol; m=min(fac,key=lambda e:abs(np.log(e[0]/w)))[1]
    Af=A.astype(F); want=sla.spsolve(A.tocsc(),b[P]); reach=max(1,np.max(np.abs(want)*itol))
    r=[]
    for g in (standard,piped):
        x,sw,pr=g(Af,s,u_,itol,m,b[P]); r+= [sw,pr,np.max(np.abs(x-want)*itol)/reach]
    out.append(r)
o=np.array(out); print(sys.argv[1],len(o),'solves; standard sweeps %.2f products %.2f, worst error %.1e median %.1e; one meeting sweeps %.2f products %.2f broke %d, worst error %.1e median %.1e'%(o[:,0].mean(),o[:,1].mean(),o[:,2].max(),np.median(o[:,2]),o[:,3].mean(),np.abs(o[:,4]).mean(),(o[:,4]<0).sum(),o[:,5].max(),np.median(o[:,5])))
