import glob,re,statistics as st,sys,os
d=sys.argv[1]; cases="op_chain_100 op_chain_1k op_chain_10k tran_chain_100 tran_chain_1k tran_chain_10k tran_post_200 tran_post_2k dc_sweep_64 dc_sweep_1024 ac_cs_1001 ac_amp_100 op_mesh_1k".split()
reg="schedule plan symbolic stamp_linear evaluate assemble factor solve converge step_control commit_snapshot output".split()
print('| case | run ms | '+' | '.join(reg)+' | unattributed |')
for c in cases:
    runs=[]
    for f in glob.glob(f'{d}/{c}.*.out'):
        t=open(f,errors='ignore').read(4000); r=dict((a,int(b)/1e6) for a,b in re.findall(r'^region (\w+) \d+ \d+ (\d+)',t,re.M)); r['run']=int(re.search(r'run_ns (\d+)',t)[1])/1e6; runs.append(r)
    if not runs: continue
    m=lambda k: st.median(x.get(k,0) for x in runs); tot=m('run')
    print(f'| `{c}` | {tot:.2f} | '+' | '.join(f'{100*m(k)/tot:.1f}' for k in reg)+f' | {100*(tot-sum(m(k) for k in reg))/tot:.1f} |')
