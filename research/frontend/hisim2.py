"""HiSIM2 as `level=68` against ngspice's own, release 2.8.0 in C: random cards, n and p, silent ones first.

    python3 -I hisim2.py <ngspice> <circuit-spice> <cards>

Each card at a random size and one of three temperatures: a sweep, small signals from 1 kHz to 1 GHz, the noise of an amplifier
and a pulse. Prints per quantity the median and the worst distance and that card. Writes its decks where it stands.
circuit-spice needs `hisim2_va` in `-Dmodels`.
"""
import os
import random
import subprocess
import sys
ng,ours,count=sys.argv[1],sys.argv[2],int(sys.argv[3]); random.seed(7); W={}; rows=[]
def u(a,b): return random.uniform(a,b)
P={"tox":lambda:u(1.5e-9,6e-9),"nsubc":lambda:10**u(17,18),"nsubp":lambda:10**u(17.5,18.7),"lp":lambda:u(0,30e-9),"vfbc":lambda:u(-1.1,-.8),"muecb0":lambda:u(100,1500),"muecb1":lambda:u(10,300),
 "mueph1":lambda:u(5e3,4e4),"muesr1":lambda:10**u(14,16),"vmax":lambda:u(5e6,1.5e7),"rs":lambda:u(0,1e-4),"rd":lambda:u(0,1e-4),"xld":lambda:u(0,1e-8),"parl2":lambda:u(0,1e-7),"sc1":lambda:u(0,5),"clm1":lambda:u(.3,1),
 "coiigs":lambda:random.randint(0,1),"cogidl":lambda:random.randint(0,1),"coisub":lambda:random.randint(0,1),"coovlp":lambda:random.randint(0,1),"coflick":lambda:1,"nfalp":lambda:10**u(-20,-18),"cgso":lambda:u(0,3e-10),"cgdo":lambda:u(0,3e-10),
 "corsrd":lambda:random.choice([0,1,-1]),"cothrml":lambda:random.randint(0,1),"coign":lambda:random.randint(0,1),"wfc":lambda:u(0,1e-14),"bgtmp1":lambda:u(5e-5,1.2e-4),"js0":lambda:10**u(-7,-4),"cj":lambda:u(1e-4,2e-3)}
def run(b,an,ask,cols):
    for f in ("n.txt","o.csv"): os.path.exists(f) and os.remove(f)
    T="option reltol=1e-6 abstol=1e-15 vntol=1e-9"; plot="setplot noise1\n" if an.startswith("noise") else ""
    open("n.sp","w").write(f"h\n{b}\n.control\nset wr_singlescale\nset numdgt=11\n{T}\n{an}\n{plot}wrdata n.txt {' '.join(ask)}\n.endc\n.end\n"); q=subprocess.run([ng,"-b","n.sp"],capture_output=True,timeout=60)
    open("o.sp","w").write(f"h\n{b}\n.{T}\n.{an}\n.end\n"); r=subprocess.run([ours,"o.sp","out=o.csv","threads=1"],capture_output=True,text=True)
    if not os.path.exists("n.txt"): return None
    if not os.path.exists("o.csv"): return "ours "+(r.stdout+r.stderr).strip()[-160:]
    y=[[float(v) for v in l.split()] for l in open("n.txt")]; L=[l.split(",") for l in open("o.csv").read().split("\n") if l]; c=[L[0].index(k) for k in cols]; return [[float(l[0])]+[float(l[k]) for k in c] for l in L[1:]],y
def at(r,k,t):
    for a,b in zip(r,r[1:]):
        if b[0]>=t: return a[k]+(b[k]-a[k])*(t-a[0])/(b[0]-a[0]) if b[0]>a[0] else b[k]
    return r[-1][k]
for n in range(count):
    keys=[] if n<2 else random.sample(list(P),random.randint(3,14)); s=1 if n%2==0 else -1; card=" ".join(f"{k}={P[k]():.5g}" for k in keys); t=random.choice([27,27,85,-20]) if n>1 else 27
    el=f".temp {t}\n.model m {'nmos' if s>0 else 'pmos'} level=68 {card}\nm1 d g 0 b m w={u(.5e-6,5e-6) if n>1 else 1e-6:.4g} l={10**u(-7,-6) if n>1 else 1e-7:.4g} ad=1p as=1p pd=4u ps=4u\nvb b 0 {-s*u(0,1):.3g}\n"
    for what,(b,an,ask,cols) in {"dc":(el+f"vd d 0 {s}\nvg g 0 {s}",f"dc vd 0 {1.5*s} {.25*s} vg {.3*s} {1.5*s} {.4*s}",["i(vd)","i(vg)","i(vb)"],["i(vd)","i(vg)","i(vb)"]),
      "ac":(el+f"vd d 0 {s}\nvg g 0 {.9*s} ac 1","ac dec 1 1k 1g",[f"{p}(i({v}))" for v in ("vd","vg","vb") for p in ("real","imag")],[f"i({v}){p}" for v in ("vd","vg","vb") for p in ("_re","_im")]),
      "noise":(el+f"vd s 0 {1.5*s}\nrl s d 1k\nvg g 0 {.9*s} ac 1","noise v(d) vg dec 1 1 1g",["onoise_spectrum"],["onoise_spectrum"]),
      "tran":(el+f"vd s 0 {1.5*s}\nrl s d 1k\ncl d 0 5f\nvg i 0 pulse(0 {1.5*s} .1n 20p 20p 1n 4n)\nrg i g 50","tran 2p 4n",["v(d)"],["v(d)"])}.items():
        g=run(b,an,ask,cols)
        if g is None: rows.append((what,-1,n,card)); continue
        if isinstance(g,str): rows.append((what,9e9,n,g)); continue
        x,y=g
        if len(x)!=len(y) and what!="tran": rows.append((what,8e8,n,f"{len(x)} {len(y)}")); continue
        if what=="dc": m=[max(abs(r[k]) for r in y) for k in range(4)]; es={f"dc {nm}":max(abs(p[k]-q[k]) for p,q in zip(x,y))/max(m[k],1e-12) for k,nm in ((1,"id"),(2,"ig"),(3,"ib"))}
        elif what=="ac":
            es={}
            for k,nm in ((1,"d"),(3,"g"),(5,"b")):
                m=max(abs(q[k]) for q in y); es["ac re "+nm]=max(abs(p[k]-q[k])/max(abs(complex(q[k],q[k+1])),1e-15) for p,q in zip(x,y)); es["ac im "+nm]=max(abs(p[k+1]-q[k+1])/max(abs(q[k+1]),1e-15) for p,q in zip(x,y) if abs(q[k+1])>1e-3*abs(complex(q[k],q[k+1])) or nm!="d")
        elif what=="noise": es={"noise low":abs(x[0][1]/y[0][1]-1),"noise high":abs(x[-1][1]/y[-1][1]-1)}
        else: es={"tran":max(abs(at(x,1,i*2e-11)-at(y,1,i*2e-11)) for i in range(200))/1.5}
        for k,e in es.items(): rows.append((k,e,n,f"{'n' if s>0 else 'p'} T={t} {card}"))
for k in sorted({r[0] for r in rows}):
    v=sorted([r for r in rows if r[0]==k and r[1]>=0],key=lambda r:r[1]); none=sum(1 for r in rows if r[0]==k and r[1]<0)
    if v: print(f"{k:11} {len(v):4} median {v[len(v)//2][1]:.1e} worst {v[-1][1]:.1e} (no answer of ngspice {none}) | {v[-1][2]}: {v[-1][3][:150]}")
