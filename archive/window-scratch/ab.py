import subprocess, statistics, sys
W="/home/claude/work/window-scratch"
turns=int(sys.argv[1]); builds=sys.argv[2].split(",")
def ns(b,c,*pins):
    o=subprocess.run([f"{W}/{b}/zig-out/release/bin/window-memory",f"{W}/decks/{c}.txt","repeats=3","window=1",*pins],capture_output=True,text=True,check=True).stdout.splitlines()
    return min(int(dict(f.split("=",1) for f in l.split())["ns"]) for l in o[1:])/1e6
for c in sys.argv[3:]:
    t={b:[] for b in builds}
    for k in range(turns):
        for b in (builds if k%2==0 else builds[::-1]): t[b].append(ns(b,c,"bypass=budget"))
    r=[y/x for x,y in zip(t[builds[0]],t[builds[-1]])]
    print(c,*(f"{b} least {min(v):.1f} median {statistics.median(v):.1f}" for b,v in t.items()),"new over old %.3f (%.3f; %.3f)"%(statistics.median(r),min(r),max(r)),flush=True)
