"""dc_sweep_64 (and 1024) cut into m segments, each run alone by cc-parity's driver (warm inside, cold first point):
the longest segment's solve time is the makespan of m workers. KILL LINE (set before running): 16 segments must
shorten dc_sweep_64's longest segment at least 3x against cc-parity's 2 segments of 32."""
import os,subprocess,re,sys
R="/home/claude/work/r5/runtime"; D="/home/claude/work/cc-parity/research/vs-ngspice/zig-out/release-probe/bin/vs-driver"
base=open(f"{R}/out/desc/dc_sweep_64.txt").read(); row=re.search(r"^dc (\S+)",base,re.M).group(1)
def seg(pts,first,n):
    st=1.2/(pts-1); a=first*st; t=re.sub(r"^dc .*$",f"dc {row} {a!r} {(first+n-1)*st!r} {st!r}",base,flags=re.M)
    p=f"{R}/out/sw.txt"; o=f"{R}/out/sw.out"; open(p,"w").write(t); best=None
    for _ in range(3):
        subprocess.run([D,p,o,"workers=1","repeats=1"],check=True,stdout=subprocess.DEVNULL); g={}
        for l in open(o):
            f=l.split()
            if f and f[0]=="region": g[f[1]]=(int(f[3]),int(f[4]))
        ms=sum(g[k][1] for k in ("evaluate","assemble","factor","solve","converge","stamp_linear"))/1e6
        if best is None or ms<best[0]: best=(ms,g["evaluate"][0])
    os.remove(p); os.remove(o); return best
for pts,cuts in ((64,(2,8,16)),(1024,(32,))):
    for m in cuts:
        L=[seg(pts,k*pts//m,(k+1)*pts//m-k*pts//m) for k in range(m)]
        w=[0.0]*16
        for x in sorted((l[0] for l in L),reverse=True): w[w.index(min(w))]+=x
        print(f"{pts} points, {m} segments: evaluations {sum(l[1] for l in L)}, longest segment {max(l[0] for l in L):.2f} ms, 16-worker makespan {max(w):.2f} ms, sum {sum(l[0] for l in L):.1f} ms",flush=True)
