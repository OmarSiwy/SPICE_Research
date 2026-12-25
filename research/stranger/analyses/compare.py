# compare.py <decks>[:name,name]...: a file of decks parted by lines "=== name"; each through circuit-spice at 1 and 16 threads and through ngspice 47;
#   prints, plot by plot and by the names of the vectors, what differs, the points, .four and .meas too. "same" where nothing does.
#   OURS and NG name the two programs, TOL the share allowed (1e-3, five times that for a transient), V=1 prints all.
import subprocess,sys,os,re,struct,tempfile,concurrent.futures as cf
OURS=os.environ["OURS"]; NG=os.environ.get("NG","ngspice"); TOL=float(os.environ.get("TOL","1e-3"))
def raw(path):
    P=[]; b=open(path,"rb").read() if os.path.exists(path) else b""; i=0
    while i<len(b):
        ends=[(b.find(k,i),k) for k in (b"Binary:\n",b"Values:\n")]; ends=[e for e in ends if e[0]>=0]
        if not ends: break
        j,k=min(ends); h=b[i:j].decode("latin1"); g=lambda n:re.search(rf"^{n}: *(.*)$",h,re.M)
        nv,np_=int(g("No\\. Variables")[1]),int(g("No\\. Points")[1]); cx="complex" in g("Flags")[1].lower(); names=[l.split()[1].lower() for l in h[h.index("Variables:\n"):].split("\n")[1:] if len(l.split())>=3][:nv]; j+=len(k)
        if k[0]==66:
            n=nv*np_*(2 if cx else 1); D=struct.unpack(f"<{n}d",b[j:j+8*n]); i=j+8*n
        else:
            m=re.compile(rb"\n(?=Title:)").search(b,j); e=m.start()+1 if m else len(b); t=b[j:e].decode().replace(","," ").split(); i=e; D=[]; q=0; w=nv*(2 if cx else 1)
            for r in range(np_): D+=[float(x) for x in t[q+1:q+1+w]]; q+=w+1
        if cx: D=[complex(D[2*a],D[2*a+1]) for a in range(nv*np_)]
        P.append((g("Plotname")[1],names,[D[r*nv:(r+1)*nv] for r in range(np_)]))
        while i<len(b) and b[i:i+1] in b"\n": i+=1
    return P
def norm(n):
    n=n.lower(); m=re.match(r"^(.*)#branch$",n); return f"i({m[1]})" if m else re.sub(r"^v\((.*)\)$",r"v(\1)",n) if "(" in n else n
def ours(d,t,f):
    o=f"{f}/o{t}.raw"; q=subprocess.run([OURS,d,"out="+o,"format=raw",f"threads={t}"],capture_output=True,text=True,timeout=60); return q.returncode,raw(o),(q.stdout+q.stderr),(open(o,"rb").read() if os.path.exists(o) else b"")
def ng(d,f):
    o=f+"/n.raw"; q=subprocess.run([NG,"-b","-r",o,d],capture_output=True,text=True,timeout=60,cwd=f); return q.returncode,raw(o),q.stdout+q.stderr
short=lambda x:f"{x:.6g}" if not isinstance(x,complex) else f"{x.real:.5g}{x.imag:+.5g}j"
def deck(name,text):
    out=[f"=== {name}"]
    with tempfile.TemporaryDirectory(dir="/dev/shm") as f:
        d=f+"/d.cir"; open(d,"w").write(text)
        try: c1,A,ta,ba=ours(d,1,f)
        except subprocess.TimeoutExpired: return out+["  OURS TIMES OUT"]
        try: c16,_,tb,bb=ours(d,16,f)
        except subprocess.TimeoutExpired: c16,bb,tb="timeout",b"",""
        try: cn,B,tn=ng(d,f)
        except subprocess.TimeoutExpired: cn,B,tn="timeout",[],""
        if ba!=bb or ta.replace("o1.raw","")!=tb.replace("o16.raw",""): out.append(f"  THREADS DIFFER (exit {c1},{c16}; bytes {len(ba)},{len(bb)})")
        if c1 not in(0,1,2): out.append(f"  OURS CRASHES exit {c1}: "+ta.strip()[-300:])
        err=[l for l in tn.split("\n") if re.search(r"error|fatal|unknown|singular|abort|not |fail",l,re.I) and not re.search(r"Note|Warning: v|noise analysis|compat|No compat",l)][:4]
        out.append(f"  ours exit {c1}, plots {[(p[0][:26],len(p[2])) for p in A]}"); out.append(f"  ng   exit {cn}, plots {[(p[0][:26],len(p[2])) for p in B]}")
        msg=[l.replace(d,"") for l in ta.split("\n") if re.search(r"refused|warning|NOT COMPLETE|failed|error",l)]; out+=["  o| "+l[:230] for l in msg[:6]]; out+=["  n| "+l[:200] for l in err] if (os.environ.get("V") or cn or not B) else []
        used=set()
        for pa in A:
            m=[k for k,pb in enumerate(B) if k not in used and pb[0].split()[0].lower().strip(":")[:5]==pa[0].split()[0].lower().strip(":")[:5]]
            if not m and pa[0].startswith(("Fourier","Total H")): continue
            if not m: out.append(f"  only ours: {pa[0]}: "+", ".join(f"{n}={short(v)}" for n,v in list(zip(pa[1],pa[2][-1] if pa[2] else []))[:8])); continue
            m.sort(key=lambda k:(len(B[k][2])!=len(pa[2]),-len(set(map(norm,B[k][1]))&set(map(norm,pa[1]))))); used.add(m[0]); pb=B[m[0]]; small=pa[0].split()[0].lower() in ("transfer","pole-zero","sensitivity","integrated"); bare=lambda n:re.sub(r"^[vi]\((.*)\)$",r"\1",n) if small else n; na=[bare(norm(x)) for x in pa[1]]; nb=[bare(norm(x)) for x in pb[1]]; common=[(i,nb.index(n)) for i,n in enumerate(na) if n in nb]
            lost=[n for n in nb if n not in na]; extra=[n for n in na if n not in nb]
            if lost: out.append(f"  {pa[0][:24]}: ng alone has {lost[:9]}{'...' if len(lost)>9 else ''}")
            if os.environ.get("V") and extra: out.append(f"  {pa[0][:24]}: ours alone has {extra[:9]}")
            x,y=[list(r) for r in pa[2] if len(r)],[list(r) for r in pb[2] if len(r)]
            if pa[0].startswith("Pole") and x and y:
                def tidy(ns,r):
                    q={}
                    for kind in ("pole","zero"):
                        v=sorted((complex(r[i]) for i,n in enumerate(ns) if n.startswith(kind)),key=lambda c:(round(c.real/(abs(c) or 1),4)*abs(c),c.imag)); q.update({f"{kind}({i+1})":c for i,c in enumerate(v)})
                    return q
                qa,qb=tidy(na,x[0]),tidy(nb,y[0]); 
                if set(qa)!=set(qb): out.append(f"  POLES: ours {[(k,short(v)) for k,v in qa.items()]}, ng {[(k,short(v)) for k,v in qb.items()]}")
                ks=sorted(set(qa)&set(qb)); na=nb=ks; x,y=[[qa[k] for k in ks]],[[qb[k] for k in ks]]; common=[(i,i) for i in range(len(ks))]; lost=[]
            tran=pa[0].lower().startswith("transient a")
            if tran and x and y:
                from bisect import bisect_right
                t=[r[0] for r in y]; Y=[]
                for r in x: 
                    k=min(max(bisect_right(t,r[0])-1,0),len(t)-2); w=0 if t[k+1]==t[k] else (r[0]-t[k])/(t[k+1]-t[k]); Y.append([a*(1-w)+b*w for a,b in zip(y[k],y[k+1])])
                y=Y
            elif len(x)!=len(y): out.append(f"  {pa[0]}: {len(x)} points, ng {len(y)}; axis ours {[short(r[0]) for r in x[:3]]}..{[short(r[0]) for r in x[-2:]]}, ng {[short(r[0]) for r in y[:3]]}..{[short(r[0]) for r in y[-2:]]}"); y=y[:len(x)]; 
            bad=[]
            for i,j in common:
                big=max([abs(r[j]) for r in y if r[j]==r[j]] or [0]); d_=max([abs(r[i]-s[j]) if abs(r[i]-s[j])==abs(r[i]-s[j]) else float("inf") for r,s in zip(x,y)] or [0]); floor=1e-9 if na[i].startswith("v(") else 1e-15
                if d_>max(TOL*(5 if tran else 1)*big,floor if tran or "oper" in pa[0].lower() or pa[0].startswith("DC") else 0): 
                    k=max(range(min(len(x),len(y))),key=lambda k:abs(x[k][i]-y[k][j]) if abs(x[k][i]-y[k][j])==abs(x[k][i]-y[k][j]) else 9e99); bad.append((d_/(big or 1e-300),f"{na[i]} at {short(x[k][0])}: ours {short(x[k][i])}, ng {short(y[k][j])}"))
            for r,s in sorted(bad,reverse=True)[:6]: out.append(f"  DIFF {pa[0][:22]}: {s}  ({r:.1e})")
            if bad and len(bad)>6: out.append(f"  ... and {len(bad)-6} more vectors")
        for k,pb in enumerate(B):
            if k not in used: out.append(f"  only ng: {pb[0]}: "+", ".join(f"{n}={short(v)}" for n,v in list(zip(pb[1],pb[2][-1] if pb[2] else []))[:8]))
        four=[]
        if re.search(r"^\.(meas|four)",text,re.M|re.I):
            try: q=subprocess.run([NG,"-b",d],capture_output=True,text=True,timeout=60,cwd=f); tn=q.stdout+q.stderr
            except subprocess.TimeoutExpired: tn=""
            num=r"[-+]?(?:\d+\.?\d*(?:e[-+]?\d+)?|nan|inf)"
            for m in re.finditer(r"Fourier analysis for (\S+?):\n.*?THD: *(\S+) *%.*?\n(.*?)(?=\nFourier|\n\n\S|\Z)",tn,re.S): four.append((m[1].lower(),float(m[2]),[[float(x) for x in l.split()] for l in m[3].split("\n") if re.match(rf"^ *\d+ +{num} +{num}",l)]))
        fo=[p for p in A if p[0].startswith("Fourier")]; 
        if four or fo:
            if len(four)!=len(fo): out.append(f"  FOUR: {len(fo)} tables, ng {len(four)}")
            for pa,(n,thd,rows) in zip(fo,four):
                big=max([abs(r[2]) for r in pa[2]] or [1])
                if len(rows)!=len(pa[2]): out.append(f"  FOUR {n}: {len(pa[2])} harmonics, ng {len(rows)}")
                for r,s in zip(pa[2],rows):
                    if abs(r[2]-s[2])>2e-3*big or (abs(s[2])>1e-3*big and r[0]>0 and abs((r[3]-s[3]+180)%360-180)>0.5): out.append(f"  FOUR {n} harmonic {r[0]:g}: ours {r[1]:g} {r[2]:.6g} {r[3]:.4g} deg, ng {s[1]:g} {s[2]:.6g} {s[3]:.4g}")
                T=[p for p in A if p[0].startswith("Total H")]; own=[dict(zip(p[1],p[2][0])) for p in T if p[2]]; v=next((o[k] for o in own for k in o if k.lower()==n or k.lower()=="v("+n+")"),None)
                if v is not None and thd<1e6 and abs(v-thd)>max(5e-3*abs(thd),0.01): out.append(f"  THD {n}: ours {v:.6g}, ng {thd:.6g}")
        A=A
        mo=dict(re.findall(r"^ *([a-z_]\w*) *= *([-+\d.eE]+|failed)",ta,re.M)); mn=dict(re.findall(r"^ *([a-z_]\w*) *= *([-+\d.eE]+|failed)",tn,re.M))
        for k in sorted(set(mo)&set(mn)):
            try: a,b=float(mo[k]),float(mn[k]); 
            except ValueError: 
                if mo[k]!=mn[k]: out.append(f"  MEAS {k}: ours {mo[k]}, ng {mn[k]}")
                continue
            if abs(a-b)>max(TOL*5*max(abs(a),abs(b)),1e-18): out.append(f"  MEAS {k}: ours {a:g}, ng {b:g}")
        for k in sorted(set(mn)-set(mo)): 
            if re.search(rf"\.meas\w* +\w+ +{k}\b",text,re.I): out.append(f"  MEAS {k}: ng alone, {mn[k]}")
        if os.environ.get("V"): out+=["  O> "+l[:200] for l in ta.split("\n")[:40]]+["  N> "+l[:200] for l in tn.split("\n")[:60]]
    return out
if __name__=="__main__":
    D=[]
    for a in sys.argv[1:]:
        only=None
        if ":" in a: a,only=a.split(":")
        for part in re.split(r"^=== ",open(a).read(),flags=re.M)[1:]:
            n,t=part.split("\n",1); 
            if only is None or n.strip() in only.split(","): D.append((n.strip(),t))
    with cf.ThreadPoolExecutor(3) as e:
        for r in e.map(lambda x:deck(*x),D):
            quiet=len(r)==3 and not os.environ.get("ALL"); print(r[0][4:]+": same" if quiet and "plots [(" in r[1] else "\n".join(r))
