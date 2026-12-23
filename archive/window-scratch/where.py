import os,subprocess,tempfile,numpy as np
D="/home/claude/work/testbed-data-card/cases/"
for c in ["logic_100_rc"]:
    f=tempfile.mkdtemp(); deck=f+"/d.txt"
    open(deck,"w").writelines(l for l in open(D+c+".txt") if not l.startswith("watch"))
    subprocess.run(["./added-bounds/bin/window-added",deck,f"points={f}","1","1u","4","8","16"],check=True,capture_output=True)
    t={}
    for r in ("1","1u","4","8","16"):
        a,b=map(int,np.fromfile(f"{f}/{r}",np.uint64,2)); t[r]=np.fromfile(f"{f}/{r}",float,offset=16).reshape(a,b+1)
    for r in ("4","8","16"):
        x,y=t[r][:,0],t["1u"][:,0]; h=np.diff(y); d=abs(np.diff(x)-h)/h
        first=np.nonzero(d>0)[0][:1]
        print(c,"W",r,"first differing step",first, "over 1e-7:",int((d>1e-7).sum()))
        for k in np.argsort(-d)[:6]:
            print("  step %d ends %.6f ps, long %.3e ps, off %.2e of it = %.2e ps; end times apart %.2e ps; before %.3e after %.3e ps"%(k+1,y[k+1]*1e12,h[k]*1e12,d[k],d[k]*h[k]*1e12,abs(x[k+1]-y[k+1])*1e12,h[k-1]*1e12,h[min(k+1,len(h)-1)]*1e12))
