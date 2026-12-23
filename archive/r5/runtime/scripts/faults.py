"""Page faults, context switches and region splits of the drivers on each case.
usage: faults.py <driver path> <label> <workers> <repeats> <case>...   (writes out/<label>.<case>.<w>.json)"""
import os, sys, json, subprocess, time
R="/home/claude/work/r5/runtime"
drv,label,w,rep=sys.argv[1:5]; env=dict(os.environ)
for c in sys.argv[5:]:
    ans=f"{R}/out/ans.{label}.{c}"
    t=time.perf_counter()
    p=subprocess.Popen([drv,f"{R}/out/desc/{c}.txt",ans,f"workers={w}",f"repeats={rep}"],stdout=subprocess.DEVNULL,stderr=subprocess.PIPE,env=env)
    _,st,ru=os.wait4(p.pid,0); wall=time.perf_counter()-t
    o={"wall":wall,"utime":ru.ru_utime,"stime":ru.ru_stime,"minflt":ru.ru_minflt,"nvcsw":ru.ru_nvcsw,"nivcsw":ru.ru_nivcsw,"maxrss_kb":ru.ru_maxrss,"status":st,"regions":{}}
    for l in open(ans):
        f=l.split()
        if not f: continue
        if f[0]=="run_ns": o["run_ns"]=[int(x) for x in f[1:]]
        elif f[0]=="region": o["regions"][f[1]]=[int(x) for x in f[2:]]
        elif f[0]=="steps" or f[0]=="iterations": o[f[0]]=l.strip()[:120]
        elif f[0]=="result": break
    os.remove(ans)
    json.dump(o,open(f"{R}/out/{label}.{c}.{w}.json","w"))
    print(f"{c:15s} w{w} wall {wall*1e3:8.1f} ms user {o['utime']*1e3:8.1f} sys {o['stime']*1e3:7.1f} minflt {o['minflt']:7d} vcsw {o['nvcsw']:6d} ivcsw {o['nivcsw']:5d} rss {o['maxrss_kb']/1024:7.1f} MB run_ms {[round(x/1e6,2) for x in o.get('run_ns',[])]}")
    if o["regions"]: print("    "+", ".join(f"{k} {v[2]/1e6:.2f} ({v[0]}c/{v[1]}i)" for k,v in o["regions"].items() if v[0]))
