import glob,re,statistics as st,collections
A='/home/claude/work/r5/audit-linear/logs/shares/'
cases="op_chain_100 op_chain_1k op_chain_10k tran_chain_100 tran_chain_1k tran_chain_10k tran_post_200 tran_post_2k dc_sweep_64 dc_sweep_1024 ac_cs_1001 ac_amp_100 op_mesh_1k".split()
regs="plan schedule symbolic stamp_linear evaluate assemble factor solve converge step_control events commit_snapshot output".split()
print("case\trun_ms\t"+"\t".join(regs)+"\tunattr")
for c in cases:
    runs=[]
    for f in sorted(glob.glob(A+c+'.*.out')):
        r={}
        for l in open(f):
            w=l.split()
            if not w: continue
            if w[0]=='run_ns': r['run']=int(w[1])
            elif w[0]=='region': r[w[1]]=(int(w[2]),int(w[3]),int(w[4]))
            elif w[0]=='steps': r['steps']=l.strip()
            elif w[0]=='plan': break
        runs.append(r)
    runs.sort(key=lambda r:r['run']); r=runs[len(runs)//2]
    tot=r['run']; s=sum(r[k][2] for k in regs if k in r)
    print(c,"%.2f"%(tot/1e6),*("%.1f"%(100*r[k][2]/tot) if k in r else '-' for k in regs),"%.1f"%(100*(tot-s)/tot),sep='\t')
    print('   ',r.get('steps'),{k:r[k] for k in('symbolic','factor','solve') if k in r})
