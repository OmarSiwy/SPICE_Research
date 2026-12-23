"""Replay's pending lists against K1's full vectors: vectors an iteration, their fill, and what static ownership leaves to threads."""
import numpy as np
for c,n in(("c100",100),("p200",200)):
    a=np.loadtxt(f"/home/claude/work/r5/small/out/awake_{c}.txt").astype(int); v=np.ceil(a/8)
    print(c,"iterations",len(a),"evaluations",a.sum(),"mean %.1f"%a.mean(),"none",int((a==0).sum()),"| W=8 vectors",int(v.sum()),"fill %.0f%%"%(100*a.sum()/v.sum()/8),"| W=4 vectors",int(np.ceil(a/4).sum()))
    for V in(.65,.72): print("   one worker, %.2f us a vector: %.2f ms"%(V,v.sum()*V/1e3))
    # owned parts: awake devices of a moving front are neighbours. best: spread evenly; worst: contiguous run
    for p in(2,4,8,16):
        even=np.ceil(np.ceil(a/p)/8); part=n/p; run=np.ceil(np.minimum(a,part)/8)
        print("   %2d owners, 2 barriers of 0.9 us: spread evenly %.2f ms, one contiguous run %.2f ms"%(p,(even*.72).sum()/1e3+2*.9e-3*(a>0).sum(),(run*.72).sum()/1e3+2*.9e-3*(a>0).sum()))
