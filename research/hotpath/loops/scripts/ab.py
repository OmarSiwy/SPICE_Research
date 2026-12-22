# ab.py <rounds> <case> <variant>...: interleaved timed runs of the lab binary; median ms per region and paired ratio to the first variant
import subprocess,re,statistics as st,sys
R=int(sys.argv[1]); case=sys.argv[2]; V=sys.argv[3:]
got={v:[] for v in V}
for r in range(R):
    order=V if r%2==0 else V[::-1]
    for v in order:
        t=subprocess.run(['taskset','-c','1','bin/lab/bin/loops-driver','desc/'+case,'-','workers=1','repeats=1']+([] if v=='-' else v.split('+')),capture_output=True,text=True).stderr
        d={m[0]:float(m[1]) for m in re.findall(r'^region (\w+) .*? ms ([\d.]+)',t,re.M)}; d['run']=float(re.search(r'run 0 ms ([\d.]+)',t)[1]); d['load']=float(open('/proc/loadavg').read().split()[0]); got[v].append(d)
cols=['run','evaluate','assemble','converge','step_control','commit_snapshot','load']
print(case,'rounds',R); print(f"{'variant':38}"+''.join(f'{c[:12]:>13}' for c in cols)+'   run/base (paired; min)')
for v in V:
    m=lambda c: st.median(x.get(c,0) for x in got[v])
    pr=st.median(a['run']/b['run'] for a,b in zip(got[v],got[V[0]])); mn=min(x['run'] for x in got[v])/min(x['run'] for x in got[V[0]])
    print(f"{v:38}"+''.join(f'{m(c):13.2f}' for c in cols)+f'   {pr:.3f}; {mn:.3f}',flush=True)
