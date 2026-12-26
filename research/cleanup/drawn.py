"""drawn.py <old circuit-spice> <new circuit-spice> [group]...: decks drawn inside what the cleanup's first package changed (rule 9 of README.md):
measurements by function, operand, length and count, every file format small and large, many cards, lists of saved nodes, switches. Instructions on one
thread, what is said and what is written; a line where the new one costs over 1.001 or differs, and one a group. $PERF: perf."""
import concurrent.futures as cf, glob, hashlib, itertools, os, re, subprocess, sys, tempfile, statistics
P = dict(zip(("old", "new"), map(os.path.abspath, sys.argv[1:3])))
PERF = os.environ.get("PERF", "perf")
def run(p,deck,words):
    with tempfile.TemporaryDirectory(dir="/dev/shm") as d:
        open(d+"/deck.cir","w").write(deck)
        q=subprocess.run([PERF,"stat","-x,","-o",d+"/s","-e","instructions:u",p,"deck.cir",*words,"threads=1"],cwd=d,capture_output=True,timeout=300,env={"PATH":"/usr/bin","HOME":"/nonexistent"})
        n=int(re.search(r"(?m)^(\d+),,instr",open(d+"/s").read())[1]); h=hashlib.sha256(q.stdout+q.stderr)
        for f in sorted(glob.glob(d+"/o*")): h.update(open(f,"rb").read())
        return n,q.returncode,h.hexdigest(),(q.stdout+q.stderr)[-200:]
def wave(points,cards): return "measured\nv1 in 0 pulse(0 1 1u 0.3u 0.3u 4u 10u)\nr1 in a 1k\nc1 a 0 1n\nr2 a b 2k\nc2 b 0 0.5n\n"+cards+f".tran 10n {points*1e-8:.6g} 0 10n\n.end\n"
def G():
    ops={"plain":"v(b)","difference":"v(a,b)","expression":"par('v(a)*v(b)+0.1')","current":"i(v1)"}
    for f,(o,x),pts,n in itertools.product(("avg","min","max","pp","rms","integ","min_at","max_at","deriv"),ops.items(),(300,60000),(1,50)):
        yield "meas",f"{f} of a {o}, {pts} points, {n} cards",wave(pts,"".join(f".meas tran m{k} {f} {x}"+(" at=1.5u" if f=="deriv" else "")+"\n" for k in range(n))),[]
    ev={"when level":"when {x}={l}","when last":"when {x}={l} cross=last","find when":"find v(a) when {x}={l} rise=1","find at":"find {x} at=1.5u","trig targ":"trig {x} val={l} rise=1 targ v(b) val=0.5 fall=1","trig last":"trig {x} val={l} rise=1 targ v(b) val=0.5 rise=last"}
    for (e,t),(o,x),pts,n in itertools.product(ev.items(),ops.items(),(300,60000),(1,50)):
        l={"plain":"0.4","difference":"0.05","expression":"0.3","current":"-0.0001"}[o]
        yield "event",f"{e} of a {o}, {pts} points, {n} cards",wave(pts,"".join(f".meas tran m{k} "+t.format(x=x,l=l)+"\n" for k in range(n))),[]
    for f in ("csv","raw","ascii","print","psf","sst2","fsdb"):  # the two for ports below
        for nodes,pts in ((2,20),(2,60000),(2000,5),(300,3000)):
            d="nodes\nv1 in 0 sin(0 1 100k)\nr0 in a 50\nc0 a 0 1n\n"+"".join(f"ra{k} a x{k} {1000+7*k}\nrb{k} x{k} 0 {2000+11*k}\n" for k in range(nodes))
            yield "format",f"{f}, .tran, {nodes} nodes, {pts} points",d+f".tran 10n {pts*1e-8:.6g} 0 10n\n.end\n",["format="+f,"out=o"]
            if pts<100 or nodes==2: yield "format",f"{f}, .ac, {nodes} nodes, {pts} points",d.replace("sin(0 1 100k)","dc 0 ac 1")+f".ac lin {pts} 1k 1meg\n.end\n",["format="+f,"out=o"]
        yield "format",f"{f}, .op, 2 nodes","point\nv1 a 0 1\nr1 a b 1k\nr2 b 0 1k\n.op\n.end\n",["format="+f,"out=o"]
    for f,ports,pts,big in itertools.product(("touchstone","citi","csv","raw"),(1,2,3,4),(1,3,3000),(1,60)):
        yield "ports",f"{f}, {ports} ports, {pts} points, {big} sections","ports\n"+"".join(f"v{k} q{k} 0 portnum {k} z0 {50+25*(k%2)}\nrq{k} q{k} n{(k*big)//ports} {10*k}\n" for k in range(1,ports+1))+"".join(f"l{i} n{i} n{i+1} 1n\nc{i} n{i+1} 0 1p\n" for i in range(big))+f"rl n0 0 1k\n.sp lin {pts} 1meg 1g\n.end\n",["format="+f,"out=o"]
    for k,n in itertools.product((".ac dec 10 1 1meg",".tran 10n 2u",".dc v1 0 1 0.1",".noise v(b) v1 dec 5 1 1meg",".op",".tf v(b) v1"),(1,40)):
        for big in (3,400): yield "cards",f"{n} times {k.split()[0]}, {big} sections","many cards\nv1 n0 0 dc 0 ac 1 pulse(0 1 0 1n 1n 1u 2u)\n"+"".join(f"r{i} n{i} n{i+1} 1k\nc{i} n{i+1} 0 1p\n" for i in range(big))+"d1 n1 0 dio\n.model dio d(is=1e-14)\nrb n2 b 1k\nrc b 0 1k\n"+(k+"\n")*n+".end\n",[]
    for n,(w,c) in itertools.product((3,3000),{"all":"","one":".save v(n2)\n","half":None,"print":".print tran v(n1) v(n2)\n","probe":".probe v(n1) i(v1)\n"}.items()):
        if c is None: c=".save "+" ".join(f"v(n{i})" for i in range(1,n,2))+"\n"
        yield "save",f"{w} of {n} nodes","saved\nv1 n0 0 pulse(0 1 0 1n 1n 1u 2u)\n"+"".join(f"r{i} n{i} n{i+1} 1k\nc{i} n{i+1} 0 1p\n" for i in range(n))+c+".tran 10n 1u\n.end\n",["out=o"]
    for n,big,pts in itertools.product((1,10,200),(3,400,3000),(1,30)):
        if n*big*pts>4e6: continue
        for k in (f".noise v(b) v1 lin {pts} 1k 1meg",f".ac lin {pts} 1k 1meg"): yield "noise",f"{n} times {k.split()[0]} of {pts}, {big} sections","many cards\nv1 n0 0 dc 0 ac 1\n"+"".join(f"r{i} n{i} n{i+1} 1k\nc{i} n{i+1} 0 1p\n" for i in range(big))+"d1 n1 0 dio\n.model dio d(is=1e-14)\nrb n2 b 1k\nrc b 0 1k\n"+(k+"\n")*n+".end\n",[]
    for n,t in itertools.product((1,200),(1,30)):
        yield "switch",f"{n} switches, {t} periods","switches\nv1 a 0 dc 5\nvc c 0 sin(0.5 1 1meg)\n.model sw sw vt=0.5 vh=0.1 ron=1 roff=1meg\n"+"".join(f"r{i} a x{i} {1000+i}\ns{i} x{i} 0 c 0 sw\nc{i} x{i} 0 10p\n" for i in range(n))+f".tran 10n {t}u\n.end\n",[]
def one(g):
    group,name,deck,words=g; a=run(P["old"],deck,words); b=run(P["new"],deck,words); return group,name,b[0]/a[0],a,b
if __name__=="__main__":
    want=sys.argv[3:]; L=[g for g in G() if not want or g[0] in want]; by={}
    with cf.ThreadPoolExecutor(6) as e:
        for group,name,r,a,b in e.map(one,L):
            t=by.setdefault(group,[]); t.append((r,name,a[1],a[2]==b[2]))
            if a[1]: print(f"REFUSED {group}: {name}: {a[3][-120:]!r}",flush=True)  # not drawn at all: say so
            if a[1]!=b[1] or a[2]!=b[2]: print(f"DIFFERS {group}: {name}: exit {a[1]} {b[1]}  {r:.4f}  {a[3][-90:]!r} | {b[3][-90:]!r}",flush=True)
            elif r>1.001: print(f"over    {group}: {name}: {r:.4f} ({a[0]/1e6:.1f} M), exit {a[1]}",flush=True)
    for g,t in by.items(): t.sort(); print(f"{g}: {len(t)} drawn, {sum(x[2]!=0 for x in t)} refused or failed in both, {sum(x[0]>1.001 for x in t)} over 1.001, {sum(not x[3] for x in t)} differ; least {t[0][0]:.4f} ({t[0][1]}), middle {statistics.median(x[0] for x in t):.4f}, most {t[-1][0]:.4f} ({t[-1][1]})")
