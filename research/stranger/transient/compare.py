# compare.py <decks file>[:name,...]   a file of decks parted by "=== name [flags]"; each .tran by ours (1 and 16 threads, the same bytes?) and ngspice 47 as typed, and by both
#   fine (longest step a twentieth, reltol 1e-6). Told: fine runs that part (wrong), typed runs further off than three times ngspice's (inexact), and other ends.
#   flags: nofine (as typed only), quiet; `*want t node value [tol]` lines are values by hand. OURS and NG name the two programs, v=1 prints the errors.
import subprocess,sys,os,re,tempfile,concurrent.futures as cf,importlib.util,numpy as np
OURS=os.environ["OURS"]; NG=os.environ.get("NG","ngspice")
sp=importlib.util.spec_from_file_location("c",os.path.join(os.path.dirname(os.path.abspath(__file__)),"../analyses/compare.py")); c=importlib.util.module_from_spec(sp); sp.loader.exec_module(c)
U={'t':1e12,'g':1e9,'meg':1e6,'k':1e3,'m':1e-3,'u':1e-6,'n':1e-9,'p':1e-12,'f':1e-15}
def num(t): q=re.match(r'^([-+]?[0-9.]+(?:e[-+]?\d+)?)(meg|[tgkmunpf])?',t.lower()); return float(q[1])*U.get(q[2],1)
def fine(text,by=20):
    out=[]
    for l in text.split("\n"):
        if re.match(r'(?i)^\s*\.tran\b',l):
            w=l.split(); uic=[x for x in w if x.lower()=='uic']; w=[x for x in w if x.lower()!='uic']; st,en=num(w[1]),num(w[2]); s0=w[3] if len(w)>3 else "0"; top=min(num(w[4]) if len(w)>4 else st,(en-num(s0))/50,st); l=f".tran {w[1]} {w[2]} {s0} {top/by:.9g} {' '.join(uic)}"
        out.append(l)
    return out[0]+"\n.options reltol=1e-6 vntol=1e-9 abstol=1e-15\n"+"\n".join(out[1:])
def ours(text,f,tag,threads=1):
    d=f"{f}/{tag}.cir"; o=f"{f}/{tag}{threads}.raw"; open(d,"w").write(text)
    try: q=subprocess.run([OURS,d,"out="+o,"format=raw",f"threads={threads}"],capture_output=True,text=True,timeout=60)
    except subprocess.TimeoutExpired: return "over 60 s",[],"",b""
    b=open(o,"rb").read() if os.path.exists(o) else b""; return q.returncode,c.raw(o),q.stdout+q.stderr,b
def ng(text,f,tag):
    d=f"{f}/{tag}.cir"; o=f"{f}/{tag}n.raw"; open(d,"w").write(text)
    try: q=subprocess.run([NG,"-b","-r",o,d],capture_output=True,text=True,timeout=60,cwd=f)
    except subprocess.TimeoutExpired: return "over 60 s",[],""
    return q.returncode,c.raw(o),q.stdout+q.stderr
def tran(P):
    for n,v,r in P:
        if "tran" in n.lower() and "noise" not in n.lower() and len(r)>1: a=np.array(r); return {c.norm(x):a[:,k] for k,x in enumerate(v)}
    return None
def say(s): return " | ".join(l.strip()[:170] for l in s.split("\n") if re.search(r'(?i)error|warning|refus|not complete|too small|abort|singular|fail|cancel',l))[:420]
def off(a,b,names,t0,t1):
    g=np.linspace(t0,t1,8001)[1:-1]; w=(0,"")
    for n in names:
        if a["time"][-1]<t1*(1-1e-9) or b["time"][-1]<t1*(1-1e-9): return (float("nan"),"end")
        y=np.interp(g,b["time"],b[n]); x=np.interp(g,a["time"],a[n]); e=np.sqrt(np.mean((x-y)**2)); s=max(y.max()-y.min(),1e-3*np.abs(y).max(),1e-6 if n.startswith("v") or "#" not in n and "(" not in n else 1e-9)
        if e/s>w[0]: w=(e/s,n)
    return w
def deck(head,text):
    name,*flags=head.split(); f=tempfile.mkdtemp(prefix="st"); full=name+"\n"+text; r={}; msg=[]
    r["o"]=ours(full,f,"o"); r16=ours(full,f,"o",16); again=ours(full,f,"o"); r["n"]=ng(full,f,"n")
    if r["o"][3]!=r16[3]: msg.append("BYTES differ at 16 threads")
    if r["o"][3]!=again[3]: msg.append("BYTES differ from run to run")
    a,b=tran(r["o"][1]),tran(r["n"][1])
    for n,x in (("ours",r["o"]),("ngspice",r["n"])):
        w=say(x[2]); 
        if w and "quiet" not in flags: msg.append(f"{n} says: {w}")
    if a is None or b is None: msg.append(f"ours {'none' if a is None else len(a['time'])} (exit {r['o'][0]}), ngspice {'none' if b is None else len(b['time'])}")
    if a: 
        for l in re.findall(r'(?m)^\*want (\S+) (\S+) (\S+)(?: (\S+))?',text):
            t,node,v,tol=num(l[0]),l[1].lower(),float(l[2]),float(l[3] or 1e-3); got=float(np.interp(t,a["time"],a[node])); 
            if abs(got-v)>tol: msg.append(f"WRONG by hand: {node} at {l[0]} is {got:.6g}, {v} by hand"+(f"; ngspice {float(np.interp(t,b['time'],b[node])):.6g}" if b and node in b else ""))
    if a and b:
        names=[n for n in a if n in b and n!="time"]; t0=max(a["time"][0],b["time"][0]); t1=min(a["time"][-1],b["time"][-1]); ends=(a["time"][-1],b["time"][-1])
        if abs(ends[0]-ends[1])>1e-6*max(ends): msg.append(f"ENDS ours {ends[0]:.6g}, ngspice {ends[1]:.6g}")
        miss=[n for n in b if n not in a and n!="time"]; 
        if miss: msg.append(f"not in ours: {miss[:5]}")
        if "nofine" in flags: d=off(a,b,names,t0,t1); (d[0]>5e-3) and msg.append(f"APART {d[0]:.2g} of its swing at {d[1]} ({len(a['time'])} and {len(b['time'])} points)")
        else:
            x,y=ours(fine(full),f,"of"),ng(fine(full),f,"nf"); p,q=tran(x[1]),tran(y[1])
            if p is None or q is None: d=off(a,b,names,t0,t1); msg.append(f"no fine run (ours {'none' if p is None else 'ends'}, ngspice {'none' if q is None else 'ends'}); typed runs {d[0]:.2g} apart at {d[1]}")
            else:
                ff=off(p,q,names,t0,t1); eo=off(a,q,names,t0,t1); en=off(b,q,names,t0,t1); eoo=off(a,p,names,t0,t1)
                if not ff[0]<2e-3: msg.append(f"FINE RUNS PART {ff[0]:.2g} at {ff[1]}")
                if eo[0]>5e-3 and eo[0]>3*en[0]: msg.append(f"INEXACT ours {eo[0]:.2g} at {eo[1]}, ngspice {en[0]:.2g} ({len(a['time'])} and {len(b['time'])} points)")
                if "v" in os.environ: msg.append(f"fine {ff[0]:.1e}, ours {eo[0]:.1e}, ngspice {en[0]:.1e}, points {len(a['time'])}/{len(b['time'])}")
    subprocess.run(["rm","-rf",f]); return f"{name}: "+("; ".join(msg) if msg else "held")
if __name__=="__main__":
    path,_,only=sys.argv[1].partition(":"); only=set(only.split(",")) if only else None; D=[]
    for part in re.split(r'(?m)^=== ',open(path).read())[1:]:
        h,_,t=part.partition("\n")
        if not only or h.split()[0] in only: D.append((h,t if ".end" in t else t+".end\n"))
    with cf.ThreadPoolExecutor(6) as ex: R=list(ex.map(lambda x:deck(*x),D))
    held=[r.split(":")[0] for r in R if r.endswith(": held")]
    for r in R:
        if not r.endswith(": held"): print(r)
    print(f"held {len(held)}: "+" ".join(held))
