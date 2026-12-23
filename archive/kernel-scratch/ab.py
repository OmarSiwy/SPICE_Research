"""A/B of two drivers on compare.py's cases, interleaved: python3 ab.py runs case... ; A = VerA's path, B = kernels."""
import sys, os, tempfile, statistics as st, importlib.util, json
R='/home/claude/work/cc-vera/research/vs-ngspice'
sys.path.insert(0,R)
import compare as c
Z=R+'/zig-out/'
c.DRIVER={'A':Z+'vera/bin/vs-driver','B':Z+'release/bin/vs-driver','Ap':Z+'vera-probe/bin/vs-driver','Bp':Z+'release-probe/bin/vs-driver'}
runs=int(sys.argv[1])
for name in sys.argv[2:]:
    d=c.CASES[name]()
    with tempfile.TemporaryDirectory() as w:
        c.watch_swinging(d,w,name)
        text=d.core_text(); got={}
        for _ in range(runs):
            for v in 'AB':
                for k in (1,2): got.setdefault((v,k),[]).append(c.run_core(v,text,w,name,k))
        t={key:st.median([(r['build_ns']+r['run_ns'][0])*1e-6 for r in rs]) for key,rs in got.items()}
        a,b,b2=got['A',1][-1],got['B',1][-1],got['B',2][-1]
        same=len(a['rows'])==len(b['rows']) and all(x[0]==y[0] or abs(x[0]-y[0])<=1e-6*abs(x[0])+1e-21 for x,y in zip(a['rows'],b['rows']))
        def far(x,y): return max([abs(p-q) for p,q in zip(x[1:],y[1:])]+[0])
        worst=max((far(x,y) for x,y in zip(a['rows'],b['rows'])),default=0) if same else float('nan')
        pa,pb=(c.profile(v,d,w,name) for v in ('Ap','Bp'))
        def reg(p): return {k:(round(v['ns']*1e-6,2) if isinstance(v,dict) and 'ns' in v else v) for k,v in p['regions'].items()} if isinstance(p['regions'],dict) else p['regions']
        print(f"{name}: 1w {t['A',1]:.2f} -> {t['B',1]:.2f} ms ({t['A',1]/t['B',1]:.2f}x); 2w {t['A',2]:.2f} -> {t['B',2]:.2f}; same grid {same}, worst {worst:.1e} V; steps {a['steps']} -> {b['steps']}; it {a['iterations']} -> {b['iterations']}; 1=2w {b['rows']==b2['rows']}; status {b['status']}",flush=True)
        print('   A',json.dumps(reg(pa))[:700]); print('   B',json.dumps(reg(pb))[:700],flush=True)
