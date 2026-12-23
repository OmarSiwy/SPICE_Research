import numpy as np, sys
exec(open('sim_pivot.py').read().split("pivtol=float")[0])
b=blocks[0]; n=54; A=np.zeros((n,n)); S=np.zeros((n,n),bool)
for r,c,v in b['J']: A[r,c]+=v; S[r,c]=True
order=b['order']; print('order', order)
np.set_printoptions(linewidth=220, precision=2)
d=np.array([A[k,k] for k in range(n)]); print('diag', d)
sub=np.array([A[k,k-1] if k>2 and k<52 else 0 for k in range(n)]); 
print('gain |sub/diag|', np.round(np.abs(sub[3:52]/d[3:52]),1))
# diagonal pivoting in the frozen order: pivots and residual
rowstep=b['rowstep']; row_of_step={s:r for r,s in rowstep.items()}
P=np.zeros((n,n)); Q=np.zeros((n,n))
for s,c in enumerate(order): Q[c,s]=1; P[s,row_of_step[s]]=1
B=P@A@Q
L=np.eye(n); U=B.copy(); ok=True; piv=[]; rel=[]
for k in range(n):
    p=U[k,k]; piv.append(abs(p)); colmax=np.abs(U[k:,k]).max(); rel.append(abs(p)/colmax if colmax>0 else 0)
    for i in range(k+1,n):
        if U[i,k]!=0:
            l=U[i,k]/p; L[i,k]=l; U[i,:]-=l*U[k,:]
print('frozen pivots min %.2e'%min(piv), 'min rel %.2e at step %d'%(min(rel), int(np.argmin(rel))), 'growth %.2e'%np.abs(U).max())
x=np.linalg.solve(A, np.ones(n))
xs=np.linalg.solve(U, np.linalg.solve(L, P@np.ones(n))); xs=Q@xs
print('frozen solve residual %.2e vs numpy %.2e'%(np.abs(A@xs-1).max(), np.abs(A@x-1).max()))
