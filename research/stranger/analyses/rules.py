# rules.py: random circuits against rules, no ngspice: poles and zeros rebuild the .ac; .sens and .tf are differences of two typed decks; .hbac at 1 Hz that of two .hb
#   (its currents through a capacitor to ground differ by j 2 pi C, which is no fault)
import sys,os,subprocess,random,math; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__))); import compare as cmp
O=os.environ["OURS"]; K=0
def run(t):
    global K; K+=1; f=f"/dev/shm/ru{os.getpid()}.{K}"; open(f+".cir","w").write("t\n"+t+"\n.end\n"); q=subprocess.run([O,f+".cir","out="+f+".raw","format=raw","threads=1"],capture_output=True,text=True,timeout=60); P=cmp.raw(f+".raw")
    for e in (".cir",".raw"): os.path.exists(f+e) and os.remove(f+e)
    return q.returncode,P,q.stdout+q.stderr
bad=0
def say(k,what,t):
    global bad; bad+=1; 
    if bad<=12: print("---",k,what); print(t)
# 1: poles and zeros rebuild the ac
R=random.Random(4); n1=0
for k in range(150):
    N=R.randint(2,6); L=["v1 a0 0 dc 0 ac 1"]; nodes=[f"a{i}" for i in range(N)]
    for i in range(1,N): L.append(f"r{i} {nodes[R.randrange(i)]} a{i} {10**R.uniform(1,5):.4g}")
    for j in range(R.randint(1,5)):
        a,b=R.sample(nodes+["0"],2); kind=R.choice("cclrge"); 
        if {a,b}=={"a0","0"}: continue
        if kind=="c": L.append(f"c{j} {a} {b} {10**R.uniform(-12,-8):.4g}")
        if kind=="l": L.append(f"ls{j} {a} m{j} {10**R.uniform(-7,-3):.4g}\nrs{j} m{j} {b} {10**R.uniform(0,2):.4g}")
        if kind=="r": L.append(f"rx{j} {a} {b} {10**R.uniform(1,5):.4g}")
        if kind=="g": c=R.choice(nodes); L.append(f"g{j} {a} {b} {c} 0 {10**R.uniform(-6,-4):.4g}")
        if kind=="e": c=R.choice(nodes); L.append(f"e{j} ee{j} 0 {c} 0 {R.uniform(-2,2):.3g}\nre{j} ee{j} {a} 1k") if a!="0" else None
    out=nodes[-1]; t="\n".join(L)+f"\n.pz a0 0 {out} 0 vol pz\n.ac dec 3 10 1g\n.save v({out})"
    c,P,m=run(t); pz=next((p for p in P if p[0].startswith("Pole")),None); ac=next((p for p in P if p[0].startswith("AC")),None)
    if c or not pz or not ac: say(k,f"exit {c} {m[-200:]}",t); continue
    n1+=1; v=pz[2][0] if pz[2] else []; po=[complex(x) for x,n in zip(v,pz[1]) if n.startswith("pole")]; ze=[complex(x) for x,n in zip(v,pz[1]) if n.startswith("zero")]
    H=[(2j*math.pi*r[0].real,r[1]) for r in ac[2]]; big=max(abs(h) for _,h in H)
    if big<1e-12: continue
    def F(s):
        z=1
        for i in range(max(len(po),len(ze))):
            if i<len(ze): z*=(1-s/ze[i]) if ze[i]!=0 else s
            if i<len(po): z/=(1-s/po[i]) if po[i]!=0 else s
        return z
    ref=[h/F(s) for s,h in H if abs(h)>1e-6*big]; k0=ref[len(ref)//2]; e=max(abs(r/k0-1) for r in ref)
    if e>1e-3: say(k,f"rebuilt off by {e:.1e}: poles {po} zeros {ze}",t)
print("pole-zero circuits",n1,"off",bad)
# 2: sens and tf by differences
bad2=bad; n2=0; R=random.Random(9)
for k in range(80):
    N=R.randint(2,5); V={}; L=[]
    def add(name,a,b,v,extra=""): V[name]=v; L.append((name,a,b,extra))
    add("v1","a0","0",R.uniform(1,5))
    for i in range(1,N): add(f"r{i}",f"a{R.randrange(i)}",f"a{i}",10**R.uniform(2,4))
    add("rg",f"a{N-1}","0",10**R.uniform(2,4)); add("i1","0",f"a{R.randrange(1,N)}",R.uniform(-1e-3,1e-3))
    d=f"d1 a{R.randrange(1,N)} 0 dd\n.model dd d is=1e-14 rs=5\n" if k%2 else ""
    txt=lambda W:"\n".join(f"{n} {a} {b} {W[n]:.15g}" for n,a,b,_ in L)+"\n"+d+".option reltol=1e-9 vntol=1e-12 abstol=1e-16\n"
    out=f"a{N-1}"; src=R.choice(["v1","i1"]); c,P,m=run(txt(V)+f".sens v({out})\n.tf v({out}) {src}\n.op"); q={p[0].split()[0]:p for p in P}
    if c or "Sensitivity" not in q: say(k,f"exit {c} "+m[-200:],txt(V)); continue
    n2+=1; s=dict(zip(q["Sensitivity"][1],q["Sensitivity"][2][0])); tf=q["Transfer"][2][0]
    def v(W): c,P,m=run(txt(W)+".op"); return dict(zip(P[0][1],P[0][2][0]))
    for name in V:
        h=abs(V[name])*1e-4; up,dn=dict(V),dict(V); up[name]+=h; dn[name]-=h; D=(v(up)[f"v({out})"]-v(dn)[f"v({out})"])/(2*h)
        if name not in s: say(k,f"no sensitivity of {name}",txt(V)); continue
        if abs(s[name]-D)>2e-3*abs(D)+1e-9/abs(V[name]): say(k,f"sens {name}: {s[name]:.6g}, difference {D:.6g}",txt(V))
        if name==src and abs(tf[0]-D)>2e-3*abs(D)+1e-9: say(k,f"tf {src}: {tf[0]:.6g}, difference {D:.6g}",txt(V))
print("sens and tf circuits",n2,"off",bad-bad2)
# 3: hbac near dc is the difference of two hb
bad3=bad; n3=0; R=random.Random(2)
for k in range(24):
    a,b=R.uniform(0.2,1.5),R.uniform(0.1,0.8); r,c,=10**R.uniform(2,4),10**R.uniform(-11,-9); dev=R.choice(["d1 b 0 dd\n.model dd d is=1e-14 cjo=2p","q1 vc b 0 q\nvcc vc 0 3\n.model q npn bf=50 is=1e-16 cje=1p cjc=1p tf=10p","m1 vc b 0 0 m w=20u l=1u\nvcc vc 0 3\n.model m nmos level=1 vto=0.4 kp=200u"])
    T=lambda dc:f"v1 a x sin(0 {a:.6g} 1meg)\nv2 x 0 dc {dc:.12g} ac 1\nr1 a b {r:.6g}\nc1 b 0 {c:.4g}\n{dev}\n.option reltol=1e-9 vntol=1e-12 abstol=1e-15\n"
    c0,P,m=run(T(b)+".hb 1meg 10\n.hbac lin 1 1 1\n.save v(b) i(v2)"); 
    if c0: say(k,"exit "+m[-200:],T(b)); continue
    n3+=1; A=next(p for p in P if "AC" in p[0]); g=dict(zip(A[1],A[2][0])); h=1e-4; U=run(T(b+h)+".hb 1meg 10\n.save v(b) i(v2)")[1][0]; Dn=run(T(b-h)+".hb 1meg 10\n.save v(b) i(v2)")[1][0]
    for j,n in enumerate(U[1]):
        if n=="frequency": continue
        for H in (0,1,2):
            d=(U[2][H][j]-Dn[2][H][j])/(2*h); w=d if H==0 else d/2; o=g.get(f"{n}_h{H}"); scale=max(abs(x) for y,x in g.items() if y.startswith(n))
            if o is None or abs(o-w)>3e-3*scale: say(k,f"{n} harmonic {H}: hbac {o}, difference {w}",T(b))
print("mixers",n3,"off",bad-bad3)
