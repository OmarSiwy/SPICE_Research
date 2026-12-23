# Critical path of the two small transients from the measured awake counts: ceil(awake/p) evaluations at 0.74 us (one point,
# measured here; the 32-core host's core runs 795 ns against 784 here), the measured serial rest, one sync cost per iteration.
import numpy as np
E1=.74
for c,serial,ng1,ng16,fixed in(("c100",None,52.5,28.7,.3),("p200",None,143,93.6,.5)):
    a=np.loadtxt(f"/home/claude/work/r5/small/out/awake_{c}.txt"); n=len(a); full=100 if c=="c100" else 200
    ser={"c100":.137+.187+.265+589*.35e-3,"p200":.28+.56+1.2+476*.75e-3}[c]   # assemble, solve+test, step passes, replay of the sleepers
    print(c,"iterations",n,"awake mean %.1f median %d p90 %d max %d; iterations with none %d"%(a.mean(),np.median(a),np.percentile(a,90),a.max(),(a==0).sum()),"serial rest %.2f ms, fixed %.1f ms; ngspice 16 threads %.1f ms"%(ser,fixed,ng16))
    for sl,cnt in(("every transistor",np.full(n,full)),("sleeping",a)):
        for sync in(0,.5,1,2,21.5):
            print("  %-16s sync %4.1f us:"%(sl,sync)," ".join("p=%d %.1f ms (%.1fx)"%(p,t,ng16/t) for p in(1,2,4,8,16) for t in[(np.ceil(cnt/p).sum()*E1+(sync*np.count_nonzero(cnt) if p>1 else 0))/1e3+ser+fixed]))
