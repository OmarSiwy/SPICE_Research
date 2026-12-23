import sys,os,subprocess,tempfile,numpy as np
D=sys.argv[1]
for c in "tran_chain_100 tran_post_200 ring_100 logic_100 sleeper latch snap crowd".split():
    f=tempfile.mkdtemp(); deck=f+"/d.txt"
    open(deck,"w").writelines(l for l in open(f"{D}/cases/{c}.txt") if not l.startswith("watch"))
    subprocess.run([sys.argv[2],deck,f"points={f}","1","1u"],check=True,capture_output=True)
    t={}
    for r in ("1","1u"):
        a,b=map(int,np.fromfile(f"{f}/{r}",np.uint64,2)); t[r]=np.fromfile(f"{f}/{r}",float,offset=16).reshape(a,b+1)
    h=[np.diff(t[r][:,0]) for r in t]
    print(c, len(h[0]),len(h[1]), "largest step difference", float((abs(h[0]-h[1])/h[0]).max()) if len(h[0])==len(h[1]) else "counts", "points apart uV", round(1e6*float(abs(t["1"][:,1:]-t["1u"][:,1:]).max()),1), flush=True)
