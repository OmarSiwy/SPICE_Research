"""Simulate the core's fresh pivoted factor (pivot.zig) on a dumped Jacobian:
the column order of the symbolic step, threshold partial pivoting preferring
the row the symbolic sequence gives, pivrel 1e-3, pivtol given."""
import sys, numpy as np
lines=open('/tmp/dbg_out.txt').read().splitlines()
blocks=[]; cur=None
for l in lines:
    if l.startswith('JACDUMP'):
        cur={'J':[], 'order':[], 'rowstep':{}}; blocks.append(cur)
    elif l.startswith('J ') and cur is not None:
        _,r,c,v=l.split(); cur['J'].append((int(r),int(c),float(v)))
    elif l.startswith('ORDER'):
        _,st,c,_x=l.split(); cur['order'].append(int(c))
    elif l.startswith('ROWSTEP'):
        _,r,st=l.split(); cur['rowstep'][int(r)]=int(st)
pivtol=float(sys.argv[1]) if len(sys.argv)>1 else 1e-13
for b in blocks:
    n=54; A=np.zeros((n,n))
    for r,c,v in b['J']: A[r,c]+=v
    order=b['order']; step_of_row=b['rowstep']
    row_of_step={s:r for r,s in step_of_row.items()}
    row_wanted_by={order[s]: row_of_step[s] for s in range(n)}
    column_wanting={r:c for c,r in row_wanted_by.items()}
    W=A.copy(); pivoted=set(); pivots=[]
    for step,col in enumerate(order):
        cand=[r for r in range(n) if r not in pivoted and W[r,col]!=0]
        largest=max((abs(W[r,col]) for r in cand), default=0)
        chosen=max(cand,key=lambda r:abs(W[r,col])) if cand else None
        if chosen is None or not largest>pivtol:
            print('SINGULAR at step',step,'col',col,'largest',largest); break
        want=row_wanted_by[col]
        kept=abs(W[want,col]) if want not in pivoted else 0
        if want not in pivoted and kept>pivtol and kept>=1e-3*largest: chosen=want
        if chosen!=want:
            heir=column_wanting[chosen]; row_wanted_by[heir]=want; column_wanting[want]=heir
        p=W[chosen,col]; pivoted.add(chosen); pivots.append((step,col,chosen,p))
        for r in cand:
            if r==chosen: continue
            l=W[r,col]/p
            W[r,:]-=l*W[chosen,:]
    else:
        ps=[abs(p[3]) for p in pivots]; print('ok min pivot %.3e'%min(ps))
    print(' order head', order[:12], '... tail', order[-6:])
    print(' last pivots', [(s,c,r,'%.2e'%p) for s,c,r,p in pivots[-6:]])
    print(' growth max|W| %.2e'%np.abs(W).max())
