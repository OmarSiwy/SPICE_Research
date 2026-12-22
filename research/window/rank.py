# How many directions one window step hands to the next: singular values of P_k = J_k^-1 (a C_{k-1} - G_{k-1}) and of their product over j steps.
import numpy as np,subprocess,sys
for c,at in (("logic_100",60),("sampler_100",40),("logic_1k",60),("sram_1k",30)):
    subprocess.run(["./win3",c,"W=8",f"mats={at}"],stdout=subprocess.DEVNULL)
    f=open("out/mats.txt"); N,m,nz=map(int,f.readline().split()); ij=np.array([f.readline().split() for _ in range(nz)],int); ok=(ij>=0).all(1); n=ij.max()+1; M=[]
    for k in range(m):
        a,b=map(float,f.readline().split()); v=np.array([f.readline().split() for _ in range(nz)],float); G=np.zeros((n,n));C=G.copy(); np.add.at(G,(ij[ok,0],ij[ok,1]),v[ok,0]); np.add.at(C,(ij[ok,0],ij[ok,1]),v[ok,1]); M.append((a,b,G,C))
    P=[np.linalg.solve(M[k][2]+M[k][0]*M[k][3],M[k][0]*M[k-1][3]-M[k][1]*M[k-1][2]) for k in range(1,m)]
    s=f"{c}: n {n};"; Z=np.eye(n)
    for j,p in enumerate(P,1):
        Z=p@Z
        if j in(1,2,4,7): sv=np.linalg.svd(Z,compute_uv=False); s+=f"  {j} step{'s'*(j>1)}: |P| {sv[0]:.2f}, directions over 1e-1 / 1e-2 / 1e-3: {(sv>.1).sum()} / {(sv>.01).sum()} / {(sv>.001).sum()};"
    print(s,flush=True)
