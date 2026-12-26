"""parts.py old new deck...: how far the old program, the new one and ngspice 47 are from a fine run (the old one's and ngspice's, how far apart they are), each at its own points."""
import os,sys,re,tempfile
sys.argv,rest=[sys.argv[0],*sys.argv[1:3]],sys.argv[3:]; sys.path.insert(0,os.path.dirname(os.path.abspath(__file__))); import coupled as H; K=H.K
from concurrent.futures import ThreadPoolExecutor
def one(p):
    t=open(p).read(); step,end=[float(x) for x in re.search(r"\.tran (\S+) (\S+)",t).groups()]; fine=t.replace(re.search(r"\.tran .*",t)[0],f".options reltol=1e-7 vntol=1e-10 abstol=1e-16\n.tran {step} {end} 0 {end/200000:.4g}")
    with tempfile.TemporaryDirectory(dir="/dev/shm") as d:
        a,b,g=H.go(sys.argv[1],t,d,"a")[0],H.go(sys.argv[2],t,d,"b")[0],H.go(os.environ["NG"],t,d,"g")[0]; F,G=H.go(sys.argv[1],fine,d,"f")[0],H.go(os.environ["NG"],fine,d,"h")[0]
    w=lambda x:"none" if x is None or F is None else f"{K.worst(x,F)[0]:.3g} ({len(x[2])})"
    return os.path.basename(p),"old",w(a),"new",w(b),"ngspice",w(g),"| the fine runs apart",w(G)
with ThreadPoolExecutor(5) as x:
    for r in x.map(one,rest): print(*r,flush=True)
