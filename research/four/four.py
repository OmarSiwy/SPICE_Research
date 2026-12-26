"""Which decks of the suite translate without an error into each simulator of the bench, and by how many analyses they ask."""
import os,re,json,subprocess,collections
from concurrent.futures import ThreadPoolExecutor
S="/tmp/claude-1000/-home-omare-Documents-Projects-Ongoing-SPICE-Research/ce8988e6-5bef-4531-a711-b378bf082d87/scratchpad/sprack/"; B=S+"g-fourth-safe/bin/sprack"; T=("ngspice","espice","xyce","vacask")
decks=sorted(os.path.join(d,f) for d,_,fs in os.walk(S+"suite/tests/netlist") for f in fs if f.endswith(".sp"))
def one(p):
    own="ngspice"; bad=False
    try: e=json.load(open(p[:-3]+".expected.json")); own=e.get("tokenizer") or own; bad=(e.get("expect") or {}).get("status")=="error"
    except Exception: pass
    if bad: return p,own,None,0
    ok={}
    for t in T:
        r=subprocess.run([B,"translate","--from",own,"--to",t,p],capture_output=True,text=True,errors="replace",timeout=300); L=[l for l in r.stderr.splitlines() if l.startswith("error")]
        ok[t]=not L; ok[t+"1"]=bool(L) and all("one of" in l and "analyses in this netlist" in l for l in L)
    n=len(re.findall(r"(?im)^\.(op|dc|ac|tran|noise|tf|pz|sens|sp|hb|pss|four)\b",open(p,errors="replace").read()))
    return p,own,ok,n
c=collections.Counter(); n=0; all4=0; split=0; kinds=collections.Counter()
with ThreadPoolExecutor(8) as pool:
    for p,own,ok,k in pool.map(one,decks):
        if ok is None: c["bad on purpose"]+=1; continue
        n+=1; c[own]+=1
        for t in T: c["ok "+t]+=ok[t]; c["only several analyses "+t]+=ok[t+"1"]
        if all(ok[t] for t in T): all4+=1; kinds[os.path.basename(os.path.dirname(p))]+=1
        elif all(ok[t] or ok[t+"1"] for t in T): split+=1
        if ok["ngspice"] and ok["espice"] and ok["xyce"]: c["ng+es+xyce"]+=1
        if ok["ngspice"] and ok["espice"] and ok["vacask"]: c["ng+es+vacask"]+=1
print(len(decks),"decks,",n,"meant to run; all four:",all4,"; and by splitting the analyses:",split); print(dict(c)); print(kinds.most_common())
