# (1) same known grid: ngspice's rule at W against the converged solution of the same step equations. (2) adaptive grids against ngspice's fine run.
import numpy as np,subprocess,sys,os
def run(c,*a):
    f=f"/tmp/win_{os.getpid()}.txt"; r=subprocess.run(["./win2",c,*a,"dump="+f],capture_output=True,text=True).stdout; return np.loadtxt(f),r
for c in sys.argv[1:]:
    T,_=run(c,"W=1","grid=known","ctol=1e-6")
    s=f"{c:16s} same grid, worst |v - converged| mV:"
    for w in (1,2,4,8,16):
        x,_=run(c,f"W={w}","grid=known"); s+=f" W{w} {abs(x[:,1:]-T[:,1:]).max()*1e3:.2f}"
    x,_=run(c,"W=8","grid=known","ctol=0.01"); s+=f" W8 tol/100 {abs(x[:,1:]-T[:,1:]).max()*1e3:.4f}"
    print(s,flush=True)
    fn=f"ref/{c}.fine"
    if os.path.exists(fn):
        h=open(fn).readline().split(); names=[l.split()[1] for l in open(f"decks/{c}.txt") if l.startswith("node ")]; col=[h.index(f"v({n})") for n in names]
        F=np.loadtxt(fn,skiprows=1); 
        s=f"{'':16s} own grid, worst error against the fine run, mV (points):"
        for g in("strict","relax"):
            for w in (1,2,4,8,16):
                x,_=run(c,f"W={w}",f"grid={g}"); e=max(abs(np.interp(x[:,0],F[:,0],F[:,k])-x[:,1+i]).max() for i,k in enumerate(col)); s+=f" {g[0]}{w} {e*1e3:.1f} ({len(x)+1})"
        print(s,flush=True)
