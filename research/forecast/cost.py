"""cost.py <old circuit-spice> <new> <folder of netlists>: whole processes of circuit-spice in pairs, turned round each time; old twice as its own control"""
import subprocess,sys,time,statistics as st
C = sys.argv[3] + "/"
def one(p,d):
    a=time.perf_counter(); r=subprocess.run([p,C+d+".cir","out=/dev/null"],capture_output=True,text=True); b=time.perf_counter()-a
    assert r.returncode==0,(p,d,r.stderr[-300:]); return b,[l for l in r.stdout.splitlines() if l.startswith("between")]
old, new = sys.argv[1:3]
for d,n in (("ring_100.tran",60),("logic_1k.tran",20),("logic_10k_long.tran",3)):
    t={k:[] for k in "abc"}; said=None
    for k in range(n):
        for name,p in ((("a",old),("b",new),("c",old)) if k%2 else (("c",old),("b",new),("a",old))):
            s,l=one(p,d); t[name].append(s); said=l if name=="b" else said
    print(f"{d}: old {st.median(t['a'])*1e3:.2f} ms, new over old {st.median(b/a for a,b in zip(t['a'],t['b'])):.4f}, old over old {st.median(c/a for a,c in zip(t['a'],t['c'])):.4f}; says {said}",flush=True)
