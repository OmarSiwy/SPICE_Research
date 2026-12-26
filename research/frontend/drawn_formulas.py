"""drawn_formulas.py <ours> <ngspice> first count: formulas in PSpice's words, drawn by a seed, over a .dc sweep and at a temperature: ours, ngspice in its PSpice mode, and Python's own arithmetic."""
import math,os,random,subprocess,sys,tempfile; sys.path.insert(0,os.path.join(os.path.dirname(os.path.abspath(__file__)),"..","stranger","analyses")); os.environ.setdefault("OURS","x"); import compare as C
from concurrent.futures import ThreadPoolExecutor
O,N=sys.argv[1],sys.argv[2]
def lim(x,a,b): return min(max(x,min(a,b)),max(a,b)) if a<=b else (a if x<a else b if x>b else x)
def draw(r,d):
    """A formula as text and as a Python function of the volts and amperes."""
    if d==0 or r.random()<.12:
        k=r.random()
        if k<.3: return "v(a)",lambda e:e["a"]
        if k<.5: return "v(b)",lambda e:e["b"]
        if k<.6: return "V(a,b)",lambda e:e["a"]-e["b"]
        if k<.7: return "v(0,a)",lambda e:-e["a"]
        if k<.8: return "(1k*i(vm))",lambda e:e["b"]
        if k<.87: return "temp",lambda e:e["t"]
        c=round(r.uniform(-3,3),2); return (f"({c})" if c<0 else f"{c}"),lambda e:c
    A,a=draw(r,d-1); k=r.choice("+ + - - * * / sin cos tanh atan exp sqrt abs min max limit if if and or pow sgn nest".split())
    if k in "+-*":
        B,b=draw(r,d-1); return f"({A}{k}{B})",(lambda e:a(e)+b(e)) if k=="+" else (lambda e:a(e)-b(e)) if k=="-" else (lambda e:a(e)*b(e))
    if k=="/": B,b=draw(r,d-1); return f"({A}/(1+({B})*({B})))",lambda e:a(e)/(1+b(e)*b(e))
    if k in("sin","cos","tanh","atan"): f=getattr(math,k); return f"{r.choice([k,k.upper()])}({A})",lambda e:f(a(e))
    if k=="exp": return f"exp(-({A})*({A}))",lambda e:math.exp(-a(e)*a(e))
    if k=="sqrt": return f"sqrt(abs({A})+0.1)",lambda e:math.sqrt(abs(a(e))+.1)
    if k=="abs": return f"abs({A})",lambda e:abs(a(e))
    if k=="sgn": return f"sgn({A}+0.013)",lambda e:(lambda x:(x>0)-(x<0))(a(e)+.013)
    if k=="pow": n=r.choice([2,3]); return f"(({A})**{n})",lambda e:a(e)**n
    B,b=draw(r,d-1)
    if k in("min","max"): f=min if k=="min" else max; return f"{k}({A},{B})",lambda e:f(a(e),b(e))
    if k=="limit": lo=round(r.uniform(-2,0),1); hi=round(r.uniform(.1,2),1); return f"{r.choice(['LIMIT','limit'])}({A},{lo},{hi})",lambda e:min(max(a(e),lo),hi)
    D,c=draw(r,d-1); op=r.choice([">","<",">=","<="]); cmp={">":lambda x,y:x>y,"<":lambda x,y:x<y,">=":lambda x,y:x>=y,"<=":lambda x,y:x<=y}[op]; t=round(r.uniform(-1,1),3)
    if k in("if","nest"): return f"{r.choice(['IF','if'])}({D}{op}{t},{A},{B})",lambda e:a(e) if cmp(c(e),t) else b(e)
    u=round(r.uniform(-1,1),3); return f"if(({D}{op}{t}) {'&' if k=='and' else '|'} ({A}>{u}),{A},{B})",(lambda e:a(e) if cmp(c(e),t) and a(e)>u else b(e)) if k=="and" else (lambda e:a(e) if cmp(c(e),t) or a(e)>u else b(e))
def one(s):
    r=random.Random(s); F=[draw(r,r.randint(2,6)) for _ in range(3)]; vb=round(r.uniform(-2,2),2); t=r.choice([27,27,-40,85,125])
    kinds=[r.choice(["b{0} o{0} 0 v={{{1}}}","e{0} o{0} 0 VALUE={{{1}}}","g{0} 0 o{0} VALUE={{{1}}}","b{0} 0 o{0} i={1}","x{0} o{0} a b u{0}\n.subckt u{0} o a b\nvm b m 0\nrm m 0 1k\nb1 o 0 v={{{1}}}\n.ends"]) for _ in F]
    text="drawn\nv1 a 0 0\nv2 b 0 %s\nvm b m 0\nrm m 0 1k\n"%vb+"".join(k.format(i,f[0])+f"\nr{i} o{i} 0 1\n" for i,(k,f) in enumerate(zip(kinds,F)))+f".temp {t}\n.dc v1 -2 2 0.37\n.end\n"
    msg=[]
    with tempfile.TemporaryDirectory(dir="/dev/shm") as d:
        open(d+"/a.cir","w").write(text)
        try: q=subprocess.run([O,d+"/a.cir","out="+d+"/o","format=raw","threads=1"],capture_output=True,text=True,timeout=60); n=subprocess.run([N,"-b","-r",d+"/n",d+"/a.cir"],capture_output=True,text=True,timeout=60,cwd=d)
        except subprocess.TimeoutExpired: return s,["TIMEOUT"],text
        A,B=C.raw(d+"/o"),C.raw(d+"/n")
    if q.returncode not in(0,1,2): return s,[f"CRASH {q.returncode}: "+(q.stderr+q.stdout)[-300:]],text
    if not A: return s,["ours: "+" ".join((q.stdout+q.stderr).split())[-200:]+(" | ngspice runs" if B else " | ngspice not either")],text
    def val(P,row,i): 
        nm=[x.lower() for x in P[1]]; return P[2][row][nm.index(f"v(o{i})")]
    for i,f in enumerate(F):
        worst=(0,)
        for k in range(len(A[0][2])):
            va=-2+.37*k; want=f[1]({"a":va,"b":vb,"t":t}); x=val(A[0],k,i); e=abs(x-want)/max(1,abs(want)); y=val(B[0],k,i) if B and k<len(B[0][2]) else None
            if e>worst[0]: worst=(e,va,x,want,y)
        if worst[0]>1e-6: msg.append(f"o{i} ({kinds[i][:2]}, {len(f[0])} letters) at {worst[1]:.2f}: {worst[2]:.8g} for {worst[3]:.8g}, ngspice {worst[4]}")
    return s,msg,text
if __name__=="__main__":
    a,n=int(sys.argv[3]),int(sys.argv[4]); held=0; os.makedirs("kept",exist_ok=True)
    with ThreadPoolExecutor(8) as p:
        for s,m,t in p.map(one,range(a,a+n)):
            if m: print(s,"; ".join(m)[:420],flush=True); open(f"kept/{s}.cir","w").write(t)
            else: held+=1
    print(f"{held} of {n} held")
