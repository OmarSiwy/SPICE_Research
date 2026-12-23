#!/usr/bin/env python3
"""ESpice's binary, our drivers and ngspice on the comparison cases, one worker, interleaved.
usage: python3 -I whole.py <espice> [runs=n] [log=file] <case>...   (compare.py's own descriptions; run it under the lock)"""
import importlib.util, json, os, re, statistics, struct, subprocess, sys, tempfile, time
p="/home/claude/work/circuit-core/research/vs-ngspice/compare.py"
sys.dont_write_bytecode=True
s=importlib.util.spec_from_file_location("compare",p); m=importlib.util.module_from_spec(s); s.loader.exec_module(m)
D={"main":None,"parity":"/home/claude/work/cc-parity/research/vs-ngspice/zig-out/release/bin/vs-driver","base":"/home/claude/work/cc-base/research/vs-ngspice/zig-out/release/bin/vs-driver"}
H="/home/claude/work/r5/salvage"
D={k:f"{H}/bin/vs-{k}" for k in ("base","vera") if os.path.exists(f"{H}/bin/vs-{k}")}

def deck(d):
    """The same cards; the analysis as a dot card, since ESpice reads no control block."""
    lines=d.ngspice_deck("x").split("\n"); lines=lines[:next(i for i,l in enumerate(lines) if l.startswith(".options"))]
    k=d.analysis
    lines.append({"op":".op"}.get(k[0]) or (f".tran {k[1]!r} {k[2]!r}" if k[0]=="tran" else f".dc {k[1]} {k[2]!r} {k[3]!r} {k[4]!r}" if k[0]=="dc" else f".ac dec {k[2]} {k[3]!r} {k[4]!r}"))
    if d.watch and k[0]!="op": lines.append(".save "+" ".join(f"v({n})" for n in d.watch))
    return "\n".join(lines+[".end"])+"\n"

def raw(path):
    b=open(path,"rb").read(); i=b.index(b"Binary:\n"); h=b[:i].decode(); nv=int(re.search(r"No. Variables:\s*(\d+)",h).group(1)); np=int(re.search(r"No. Points:\s*(\d+)",h).group(1)); cx="complex" in h.split("Flags:")[1].split("\n")[0]
    names=[l.split()[1].lower() for l in h.split("Variables:\n")[1].split("\n") if len(l.split())>=3][:nv]
    w=nv*(2 if cx else 1); v=struct.unpack(f"<{w*np}d",b[i+8:i+8+8*w*np]); rows=[v[k*w:(k+1)*w] for k in range(np)]
    return names,cx,rows

def espice(binary,path,out):
    e=dict(os.environ,ESPICE_THREADS="1",ESPICE_SOLVER_THREADS="1",ESPICE_CACHE=os.path.dirname(out))
    t=time.perf_counter(); r=subprocess.run([binary,"--backend=cpu","--jobs=1","--timing-in-depth","--full-waveforms","--format=binary","-b","-r",out,path],capture_output=True,text=True,env=e,timeout=300)
    wall=time.perf_counter()-t; log=r.stdout+r.stderr
    if r.returncode: raise SystemExit("espice: "+log[-3000:])
    g={}
    for l in log.splitlines():
        q=re.match(r"timing: (\S+) newton: iterations=(\d+) factors=(\d+) eval=([\d.]+)ms load=([\d.]+)ms factor=([\d.]+)ms solve=([\d.]+)ms update=([\d.]+)ms",l)
        if q: a=g.setdefault("newton",[0]*7); vals=[float(x) for x in q.groups()[1:]]; g["newton"]=[x+y for x,y in zip(a,vals)]
        q=re.match(r"timing: (.*): ([\d.]+)ms$",l)
        if q: g[q.group(1)]=g.get(q.group(1),0)+float(q.group(2))
        q=re.match(r"timing: query (\d+) (\S+): final=([\d.]+)ms active_total=([\d.]+)ms",l)
        if q: g["active"]=g.get("active",0)+float(q.group(4))
        q=re.match(r"timing: tran step: accepted=(\d+) attempts=(\d+)",l)
        if q: g["steps"]=[int(q.group(1)),int(q.group(2))]
    return wall,g,log

def main():
    binary=sys.argv[1]; runs=5; cases=[]; log=f"{H}/logs/whole.json"
    for a in sys.argv[2:]:
        if a.startswith("runs="): runs=int(a[5:])
        elif a.startswith("log="): log=a[4:]
        else: cases.append(a)
    os.makedirs(f"{H}/logs",exist_ok=True)
    for c in cases:
        d=m.CASES[c](); k=d.analysis[0]
        with tempfile.TemporaryDirectory() as w:
            m.watch_swinging(d,w,c)
            ngout=f"{w}/ng.txt"; nd=d.ngspice_deck(ngout); ed=f"{w}/{c}.sp"; open(ed,"w").write(deck(d)); text=d.core_text()
            T={"ngspice":[],"espice":[],**{n:[] for n in D}}; G=[]; cores={}; probe={}
            for _ in range(runs):
                ng=m.run_ngspice(m.NGSPICE,nd,w,c); T["ngspice"].append(m.ngspice_seconds(ng)[1]*1e3)
                wall,g,elog=espice(binary,ed,f"{w}/es.raw"); G.append(g); T["espice"].append(g.get("active",wall*1e3)+g.get("Problem creation (expansion, binding, topology)",0)); T.setdefault("espice_run",[]).append(g.get("active",0)); T.setdefault("espice_wall",[]).append(wall*1e3)
                for n,b in D.items():
                    m.DRIVER[n]=b; r=m.run_core(n,text,w,f"{c}_{n}",1); cores[n]=r; T[n].append((r["build_ns"]+r["run_ns"][0])*1e-6); T.setdefault(n+"_run",[]).append(r["run_ns"][0]*1e-6); probe[n]=r.get("probe")
            names,cx,rows=raw(f"{w}/es.raw"); ans=m.ngspice_answers(d,ng,ngout)
            if k=="op":
                val=dict(zip(names,rows[-1])); worst=max(abs(val.get(n,float("nan"))-v) for n,v in ans.items()); agree=f"{worst:.1e} V"; pts=1
            elif k=="ac":
                worst=0
                for a,b in zip(ans,rows):
                    for q,n in enumerate(d.watch):
                        i=names.index(f"v({n})"); want=complex(a[1+2*q],a[2+2*q]); worst=max(worst,abs(complex(b[2*i],b[2*i+1])-want)/abs(want))
                agree=f"{worst:.1e} rel"; pts=len(rows)
            else:
                idx=[names.index(f"v({n})") for n in d.watch]; er=[[r[0]]+[r[i] for i in idx] for r in rows]; times=[r[0] for r in er]; pts=len(er)
                same=len(ans)==len(er) and all(abs(a[0]-b[0])<=1e-6*abs(a[0])+1e-21 for a,b in zip(ans,er))
                worst=max(abs((er[j][q] if same else m.reference.value_at(er,times,a[0],q))-a[q]) for j,a in enumerate(ans) for q in range(1,1+len(idx)))
                agree=f"{'same grid' if same else f'{len(er)} pts vs {len(ans)}'} {worst:.1e} V"
        med={n:statistics.median(v) for n,v in T.items()}
        rec={"case":c,"runs":runs,"ms":T,"median":med,"phases":G[-1],"agree":agree,"points":pts,"load":open("/proc/loadavg").read().split()[:3],"core":{n:{"iterations":r["iterations"],"steps":r.get("steps")} for n,r in cores.items()}}
        open(log,"a").write(json.dumps(rec)+"\n")
        print("   core",{n:(r["iterations"],r.get("steps"),r.get("probe")) for n,r in cores.items()} if len(sys.argv)<5 else ""); nw=G[-1].get("newton"); print(f"{c:22s} "+" ".join(f"{n} {v:.4g}" for n,v in med.items())+f" | {agree} | it,fac,eval,load,factor,solve,update {nw} steps {G[-1].get('steps')}",flush=True)
main()
