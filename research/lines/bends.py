"""A line's past read by the milder of two parabolas, and by the straight line where the two bend to opposite sides: both rules on 36 decks with lines.

Usage: python3 bends.py <circuit-spice, old rule> <circuit-spice, new rule> <ngspice 47> <sky130.lib.spice> <folder of the corpus' 12 decks with O and Y>     (numpy)

THE KILL LINE, the lead's, 25 December 2026, written here before the first run. The new rule goes in only if all four hold:
1. No deck's rms error is more than 1.05 times the old rule's, unless both are under a tenth of ngspice's own error on that deck.
2. No deck's worst instant is more than 1.2 times the old rule's, with the same exception.
3. The points taken, summed over the 36 decks, are at most 1.01 times the old rule's, and no deck's more than 1.05 times.
4. On the decks where a ramp has no known point in its middle the rms error falls. If none of the 36 has such a ramp, the rule stays out.
A line missed is recorded as missed.

Fixed before the first run as well:
- The truth is the mean of two runs at a twentieth of the longest step with reltol=1e-5, one by each rule. Where the two differ by more than a tenth
  of the smaller of the two errors judged (rms for 1 and 4, the worst instant for 2), the deck cannot judge that line and is left out of it by name.
- A ramp without a known point in its middle: a step of the old rule's run that holds over 5% of a node's swing, with under a tenth of that in each of
  the steps beside it, and inside of which another accepted point, less the delay of a line of the deck, falls. By nodes, not by waves: a node of a
  matched end is the wave but for a factor.
- The exception of lines 1 and 2 does not hold on the corpus' four TXL decks (`txl*`; the lead, before the first run): ngspice's error there is its
  model's and not its steps', hundreds of millivolts. On them the plain limits count.
- A deck that holds a line only by the exception is named.
- Changed for the load, 25 December 2026, 20:21, after one deck of 36 was through in six minutes (`chain40`, its row was seen; no verdict was): six decks at a time, and
  300 s for each run of ngspice in place of 100, since that limit is a clock. All 36 are run anew. Nothing else in the kill line is a clock.
Millivolts over all nodes that both runs name, on 20,001 instants of the run. ngspice runs with KLU; its fine run stands beside for comparison alone.
"""
import csv,os,random,re,subprocess,sys,tempfile
from concurrent.futures import ThreadPoolExecutor
import numpy as np
U={'t':1e12,'g':1e9,'meg':1e6,'k':1e3,'m':1e-3,'u':1e-6,'n':1e-9,'p':1e-12,'f':1e-15}
def num(t): q=re.match(r'^([-+]?[0-9.]+(?:e[-+]?\d+)?)(meg|[tgkmunpf])?',t.lower()); return float(q[1])*U.get(q[2],1)
def load(path):
    """The deck without what it prints or controls: its title, its cards, and the words of its .tran."""
    s=re.sub(r'\n\s*\+',' ',open(path,errors='ignore').read()); title,rest=s.split("\n",1); ctl=" ".join(re.findall(r'(?is)^\s*\.control(.*?)^\s*\.endc',rest,re.M)); body=re.sub(r'(?ims)^\s*\.control.*?^\s*\.endc[^\n]*\n','',rest)
    tran=re.search(r'(?im)^\s*\.?tran\s+([^\n]*)',body+"\n"+ctl)[1].split(); drop=r'(?i)^\s*(\.(tran|print|plot|end|four|save|probe|options?|width)\b(?!s)|\*|(tran|print|plot|option)\b)'
    return title,[l for l in body.split("\n") if l.strip() and not re.match(drop,l)],tran
def run(tool,title,cards,tran,fine,folder):
    uic=[w for w in tran if w.lower()=="uic"]; w=[x for x in tran if x.lower()!="uic"]; step,end=num(w[0]),num(w[1]); top=min(step,end/50,num(w[3]) if len(w)>3 else step); card=f".tran {w[0]} {w[1]} 0 {top/(20 if fine else 1):.6g} {' '.join(uic)}"
    text=[title,*cards,".options reltol=1e-5" if fine else "* as typed",card]; deck,out=folder+"/d.cir",folder+"/o"
    try:
        if "ngspice" in os.path.basename(tool):
            open(deck,"w").write("\n".join([*text[:-1],".options klu",".control","set wr_singlescale","set wr_vecnames","set numdgt=12",card[1:],f"wrdata {out} allv","quit",".endc",".end",""])); os.path.exists(out) and os.remove(out); subprocess.run([tool,*(["-D","ngbehavior=hsa"] if any(".lib" in c for c in cards) else []),"-b",deck],capture_output=True,timeout=300)
            rows=[l.split() for l in open(out)]; head=rows[0]; data=np.array([[float(x) for x in r] for r in rows[1:]])
        else:
            open(deck,"w").write("\n".join([*text,".end",""])); os.path.exists(out) and os.remove(out); subprocess.run([tool,deck,"out="+out,"format=csv","threads=1"],capture_output=True,timeout=300); rows=list(csv.reader(open(out))); head=rows[0]; data=np.array([[float(x) for x in r] for r in rows[1:]])
    except (subprocess.TimeoutExpired,OSError,ValueError): return None
    names=[h.lower() if h.lower().startswith("v(") else f"v({h.lower()})" for h in head]; keep={n:k for k,n in enumerate(names) if k and "#" not in n and not head[k].lower().startswith("i(")}
    return (data,keep) if data[-1,0]>.999*end else None
def on(run_,grid,names): return np.array([np.interp(grid,run_[0][:,0],run_[0][:,run_[1][n]]) for n in names])
def errors(e): return 1e3*np.sqrt(np.mean(e**2)),1e3*np.abs(e).max()
def delays(cards):
    """The delays of a deck's lines, of T by td or f and nl, of O and Y by their models."""
    model={}; out=set(); pairs=lambda t:{a.lower():num(b) for a,b in re.findall(r'(\w+)\s*=\s*([-+.\w]+)',t) if re.match(r'[-+.\d]',b)}
    for c in cards:
        m=re.match(r'(?i)^\s*\.model\s+(\S+)\s+(ltra|txl)\b(.*)',c)
        if m: v=pairs(m[3]); model[m[1].lower()]=v.get("len",v.get("length",1))*np.sqrt(v.get("l",0)*v.get("c",0))
    for c in cards:
        w=c.split(); v=pairs(c) if w[0][0].lower()=="t" else {}
        if v: out.add(v["td"] if "td" in v else v.get("nl",.25)/v["f"])
        if w[0][0].lower() in "oy": out|={model[x.lower()] for x in w if x.lower() in model}
    return sorted(out)
def blind(old,cards,names):
    """Whether the old rule's run has a ramp without a known point in its middle that a line reads there."""
    t=old[0][:,0]
    for n in names:
        v=old[0][:,old[1][n]]; d=np.abs(np.diff(v)); swing=np.ptp(v)
        for k in np.nonzero(d[1:-1]>.05*swing)[0]+1:
            if max(d[k-1],d[k+1])<.1*d[k] and any(np.any((t-td>t[k]+1e-3*(t[k+1]-t[k]))&(t-td<t[k+1]-1e-3*(t[k+1]-t[k]))) for td in delays(cards)): return True
    return False
def drivers(folder,sky130):
    """Twelve inverters of BSIM4 and six of SkyWater's that drive a line into a gate, their pulses a little apart."""
    draw=random.Random(21); nch=".model nch nmos level=54 version=4.8.2 toxe=2e-9 vth0=0.4 u0=0.04 rdsw=200\n.model pch pmos level=54 version=4.8.2 toxe=2e-9 vth0=-0.4 u0=0.015 rdsw=200\n"
    gate=lambda k,i,o,w:f"mp{k} {o} {i} vdd vdd pch w={20*w}u l=0.1u\nmn{k} {o} {i} 0 0 nch w={10*w}u l=0.1u\n"
    kit=lambda i,o,m:f"xn{o} {o} {i} 0 0 sky130_fd_pr__nfet_01v8 w=5 l=0.15 m={m} ad=1.45 as=1.45 pd=10.6 ps=10.6\nxp{o} {o} {i} vdd vdd sky130_fd_pr__pfet_01v8 w=10 l=0.15 m={m} ad=2.9 as=2.9 pd=20.6 ps=20.6\n"
    made={}
    for td in ("50p","200p","1n"):
        for k in range(4): made[f"bsim4_{td}_{k}"]=f"t\nvdd vdd 0 1.2\nv1 i 0 pulse(0 1.2 {.2+.05*draw.random():.6f}n 20p 20p 1n 2.5n)\n{nch}{gate(1,'i','a',1)}t1 a 0 b 0 z0=60 td={td}\n{gate(2,'b','c',2)}c1 c 0 20f\nc2 b 0 5f\n.tran 20p 5n\n.end\n"
    for td,step in (("0.7n","20p"),("0.3n","20p"),("0.3n","5p")):
        for k in range(2): made[f"sky130_{td}_{step}_{k}"]=f"t\n.lib {sky130} tt\nvdd vdd 0 1.8\nv1 in 0 pulse(0 1.8 {.5+.05*draw.random():.6f}n 50p 50p 4n 10n)\n{kit('in','a',4)}t1 a 0 b 0 z0=50 td={td}\n{kit('b','c',1)}c1 c 0 20f\n.tran {step} 12n\n.end\n"
    for name,text in made.items(): open(f"{folder}/{name}.cir","w").write(text)
    return [f"{folder}/{name}.cir" for name in made]
def judge(path,old,new,ng,folder):
    c=load(path); runs={k:run(tool,*c,fine,folder) for k,tool,fine in (("old",old,False),("new",new,False),("ng",ng,False),("truth old",old,True),("truth new",new,True),("ng fine",ng,True))}
    row={"deck":os.path.basename(path).rsplit(".",1)[0]}; ours=[runs[k] for k in ("old","new","truth old","truth new")]
    if any(r is None for r in ours): return row|{"gone":[k for k in ("old","new","truth old","truth new") if runs[k] is None]}
    names=[n for n in ours[0][1] if all(n in r[1] for r in ours)]; g=np.linspace(max(r[0][0,0] for r in ours),min(r[0][-1,0] for r in ours),20001); a,b,p,q=(on(r,g,names) for r in ours); truth=(p+q)/2
    row|={"points":(len(ours[0][0]),len(ours[1][0])),"old":errors(a-truth),"new":errors(b-truth),"apart":errors(p-q),"blind":blind(runs["old"],c[1],names)}
    for k in ("ng","ng fine"):
        if runs[k] is not None: both=[k2 for k2,n in enumerate(names) if n in runs[k][1]]; row[k]=(*errors(on(runs[k],g,[names[x] for x in both])-truth[both]),len(runs[k][0]))
    return row
def main():
    old,new,ng,sky130,corpus=sys.argv[1:]; here=os.path.join(os.path.dirname(os.path.abspath(__file__)),"decks")
    with tempfile.TemporaryDirectory(dir="/dev/shm") as f:
        decks=[f"{here}/{n}" for n in sorted(os.listdir(here))]+drivers(f,sky130)+[f"{corpus}/{n}" for n in sorted(os.listdir(corpus))]; R=[]
        print("deck\told: points, rms, worst\tnew\tngspice\tthe two truths apart\tngspice's fine run from the truth\ta ramp read blind",flush=True)
        def one(path):
            with tempfile.TemporaryDirectory(dir="/dev/shm") as own: return judge(path,old,new,ng,own)
        for r in ThreadPoolExecutor(6).map(one,decks):
            R.append(r)
            if "gone" in r: print(r["deck"]+"\tnot at its end: "+", ".join(r["gone"]),flush=True); continue
            pair=lambda x:"-" if x is None else f"{x[0]:.3g} / {x[1]:.3g}"; n=r.get("ng")
            print("\t".join([r["deck"],f"{r['points'][0]}; {pair(r['old'])}",f"{r['points'][1]}; {pair(r['new'])}","-" if n is None else f"{n[2]}; {pair(n)}",pair(r["apart"]),pair(r.get("ng fine")),"yes" if r["blind"] else "no"]),flush=True)
    whole=[r for r in R if "gone" not in r]; small=lambda r,k:"ng" in r and not r["deck"].startswith("txl") and max(r["old"][k],r["new"][k])<.1*r["ng"][k]
    for line,k,most in ((1,0,1.05),(2,1,1.2)):
        fit=[r for r in whole if r["apart"][k]<=.1*min(r["old"][k],r["new"][k])]; bad=[f"{r['deck']} {r['new'][k]/r['old'][k]:.2f}" for r in fit if r["new"][k]>most*r["old"][k] and not small(r,k)]
        spared=[f"{r['deck']} {r['new'][k]/r['old'][k]:.2f}" for r in fit if r["new"][k]>most*r["old"][k] and small(r,k)]
        print(f"line {line}: {'MISSED by '+', '.join(bad) if bad else 'held'}; held by the exception alone: {', '.join(spared) or 'none'}; judged by {len(fit)} decks; cannot judge: {', '.join(r['deck'] for r in whole if r not in fit) or 'none'}")
    P=[sum(r["points"][k] for r in whole) for k in (0,1)]; bad=[f"{r['deck']} {r['points'][1]/r['points'][0]:.3f}" for r in whole if r["points"][1]>1.05*r["points"][0]]
    print(f"line 3: {'MISSED' if bad or P[1]>1.01*P[0] else 'held'}; {P[0]} points by the old rule, {P[1]} by the new, {P[1]/P[0]:.4f}; over 1.05: {', '.join(bad) or 'none'}")
    seen=[r for r in whole if r["blind"]]; fit=[r for r in seen if r["apart"][0]<=.1*min(r["old"][0],r["new"][0])]; bad=[f"{r['deck']} {r['new'][0]/r['old'][0]:.3f}" for r in fit if r["new"][0]>=r["old"][0]]
    print(f"line 4: {'NO DECK HAS SUCH A RAMP, the rule stays out' if not seen else 'NO DECK CAN JUDGE IT' if not fit else 'MISSED by '+', '.join(bad) if bad else 'held'}; {len(seen)} decks have one, {len(fit)} can judge: "+", ".join(f"{r['deck']} {r['new'][0]/r['old'][0]:.3f}" for r in fit))
    print(f"{len(R)} decks, {len(R)-len(whole)} not at their end in one of ours: {', '.join(r['deck'] for r in R if 'gone' in r) or 'none'}")
if __name__=="__main__": main()
