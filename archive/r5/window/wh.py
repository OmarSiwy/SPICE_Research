import numpy as np,sys
c,f=sys.argv[1:3]
h=open(f"ref/{c}.wave").readline().split()
r=np.loadtxt(f"ref/{c}.wave",skiprows=1); o=np.loadtxt(f)
names=[l.split()[1] for l in open(f"decks/{c}.txt") if l.startswith("node ")]
col=[h.index(f"v({n})") for n in names]
if len(o)+1==len(r):
    e=abs(o[:,1:]-r[1:][:,col]); k=np.argsort(-e.max(1))[:8]
    for i in sorted(k): j=e[i].argmax(); print(i,o[i,0],names[j],e[i,j],o[i,1+j],r[i+1,col[j]])
    print("first over 1e-6:",[(i,o[i,0],names[e[i].argmax()],e[i].max()) for i in range(len(e)) if e[i].max()>1e-6][:3])
