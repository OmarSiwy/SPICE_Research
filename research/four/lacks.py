"""One reason a deck for the decks of the suite that SPRack refuses to write for ESpice."""
import re,os,collections,json
S="/tmp/claude-1000/-home-omare-Documents-Projects-Ongoing-SPICE-Research/ce8988e6-5bef-4531-a711-b378bf082d87/scratchpad/sprack/"
paths=collections.defaultdict(list)
for d,_,fs in os.walk(S+"suite/tests/netlist"):
    for f in fs: paths[f].append(os.path.join(d,f))
decks=[]; cur=None
for l in open(S+"suiterun44.log"):
    if l[0]!=" ":
        cur=None
        if l.startswith("refused"): cur=[l.split()[2],[]]; decks.append(cur)
    elif cur is not None: cur[1].append(l.strip())
R=[("suite wants an error","@bad"),("Verilog-A or Verilog of the deck's own",r"\.hdl|Verilog-A module 'v|Verilog-A module 'mosra'"),("S element, .appendmodel and .mosra",r"S element|MOSRA"),(".disto","'disto'"),("coupled lines, P (cpl)",r"\(cpl\)|family 'cpl'"),("W line (rlgc)","rlgc"),
 ("SOI and HiSIM models","bsimsoi|hisim|b3soipd"),("backward Euler (order one)","method = euler"),("sources: sffm, am, pattern, noise, random",r"wave = (sffm|am|pat|trnoise|trrandom)|statement 'pattern'"),
 ("Laplace, poles, table, polynomial or limits of a controlled source",r"'ctlsrc'|^error\[untranslated\].*: [egh]\w+ \S+ \S+ (value|table|delay)"),("ac= of a resistor",r"resistor: 'ac="),(".four with a count",r"\.four"),("time in a formula",r"v=time"),
 ("a measurement SPRack carries as text","measure.spec"),("no way at rest: a current with nowhere to go, or a loop","no DC path|form a loop"),("a tolerance of 0","tolerance of"),("other","")]
out=collections.defaultdict(list)
for n,e in decks:
    t="\n".join(x for x in e if x.startswith("error"))
    bad=False
    for p in paths[n]:
        try: bad|=(json.load(open(p[:-3]+".expected.json")).get("expect") or {}).get("status")=="error"
        except OSError: pass
    for name,rx in R:
        if (rx=="@bad" and bad) or (rx!="@bad" and re.search(rx,t,re.M)): out[name].append((n,t)); break
print(sum(map(len,out.values())))
for k,_ in R:
    print(len(out[k]),k,":",", ".join(sorted(n[:-3] for n,_ in out[k]))[:1500])
for n,t in out["other"]: print("  -",n,"|",re.sub(r"error\[\w+\]: ","",t.split("\n")[0])[:170])
for n,t in out["suite wants an error"]: print("  *",n,"|",re.sub(r"error\[\w+\]: ","",t.split("\n")[0])[:130])
import subprocess
print("==== the deck itself in circuit-spice")
c=collections.defaultdict(list)
for k,_ in R:
    for n,t in out[k]:
        if k=="suite wants an error": continue
        for p in paths[n][:1]:
            r=subprocess.run([S+"ma8/circuit-spice",os.path.basename(p)],cwd=os.path.dirname(p),capture_output=True,text=True,errors="replace",timeout=120,stdin=subprocess.DEVNULL)
            s=r.stdout+r.stderr; m=re.search(r"refused: (.*)",s); m2="NOT COMPLETE" in s
            c[k].append((n[:-3],"runs" if r.returncode==0 else (m[1][:110] if m else "NOT COMPLETE" if m2 else f"status {r.returncode}")))
for k,v in c.items():
    q=collections.defaultdict(list)
    for n,s in v: q[re.sub(r"'[^']*'","*",s) if s!="runs" else s].append(n)
    print("##",k,len(v))
    for s,ns in sorted(q.items(),key=lambda x:-len(x[1])): print("    ",len(ns),s,"|",", ".join(ns)[:200])
