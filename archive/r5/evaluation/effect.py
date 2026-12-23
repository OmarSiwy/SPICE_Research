"""The kernel pushed through the measured region split of each case (32-core host, run-2), against ngspice OpenMP at 16 threads."""
import json,sys,io,contextlib
src=open('/home/claude/work/fidelity/amdahl.py').read(); src=src[:src.index('print("| Case')]
src=src.replace('f["evaluate"] *= 0.45','f["evaluate"] *= 0.9')   # sorted batches as measured on cc-vera, not the plan's 0.45
ns={}; exec(src,ns)
D='/home/claude/work/circuit-core/research/multicore/runs/run-2/cases/'
TR,DC=100.0,75.0                       # ns a transistor for the whole device stage at full vectors: measured 86-97 and argued 51+15 here
WAVE=330.0+500.0                       # ns a P4 wave of two: a width-2 DC call plus today's cost around a call
FJ={1:0,2:10.9,4:12.2,8:13.9,16:21.5}  # today's pool, us (multicore REPORT section 6)
SPIN={1:0,2:1,4:1.2,8:1.5,16:2}        # a spinning pool, argued from A2's 0.93 us
def ev(n,calls,t,fj): return min(n*t*1e-3/k+o for k,o in fj.items())*calls/1e3   # ms
print('| Case | OMP 16t ms | core 16w today | kernel only, 1 worker | planned fixes, no kernel | planned fixes + kernel, today\'s pool | same, spinning pool |'); print('|---|---|---|---|---|---|---|')
for c in ns['CASES']:
    d=json.load(open(D+c+'.json')); p=d['probe']['1']; r={k:v[2]/1e6 for k,v in p['regions'].items()}; run=p['run_s']*1e3; r['other']=max(0,run-sum(r.values()))
    ng=d['ngspice_omp']['16']['analysis_s']['median']*1e3; now=d['core']['16']['build_run_s']['median']*1e3
    E=p['regions']['evaluate'][1]; n=ns['transistors'](c); n=1152 if c=='op_mesh_1k' else n
    t=TR if c.startswith(('tran','ac')) else DC
    if c.startswith('op_chain'): e1=E/2*WAVE/1e6*5/9+E*4/9*t/1e6            # 5 of 9 evaluations are waves of two, 4 are whole passes
    else: e1=E*t/1e6
    only=run-r['evaluate']+e1-r['assemble']*0.75*(not c.startswith('ac'))    # 24-33 staged outputs instead of 142 (argued)
    w11=ns['plan'](c,dict(r),True)
    z=dict(r); z['evaluate']=0.0; z['assemble']*=0.25 if not c.startswith('ac') else 1.0
    base=ns['plan'](c,z,True)
    f={'tran_chain':598/831,'tran_post_':485/718}.get(c[:10],1.0); 
    if c=='dc_sweep_64': f=(9+3*3.9)/4/9
    if c=='dc_sweep_1024': f=2.3/9.1+1/64
    if c=='op_mesh_1k': f=26/50
    out=[]
    for fj in(FJ,SPIN):
        if c.startswith('op_chain'): e=E/2*WAVE/1e6*5/9+ev(n,4,t,fj)
        elif c.startswith('dc'): e=E*f*t/1e6/14                              # warm segments, one a worker, as planned
        elif c.startswith('ac'): e=e1
        else: e=ev(n,E*f/n,t,fj)
        out.append(base+e)
    g=lambda x:f'{x:,.2f} ({ng/x:.1f})' if x<100 else f'{x:,.0f} ({ng/x:.1f})'
    print(f'| `{c}` | {ng:,.1f} | {g(now)} | {g(only)} | {g(w11)} | {g(out[0])} | {g(out[1])} |')
