"""One estimate for the 13 cases: 16 real cores against stock ngspice at 16 threads, survivors combined once, a low and a high value.
Every region starts from run-2's one-worker region on the EPYC 9654. low: planned factors, today's glue, ngspice's fastest run.
high: prototype rates, ngspice's median. `off` drops replay (patent flag) from the low column."""
import json
D='/home/claude/work/circuit-core/research/multicore/runs/run-2/cases/'
BAR=.9e-3; ZEN=80.5/75.2        # ms a barrier; the kernel on EPYC against here
PEND={'tran_chain_100':(.112,1.611),'tran_chain_1k':(1.166,1.637),'tran_chain_10k':(60.16,2.756),'tran_post_200':(.236,.589),'tran_post_2k':(1.76,.684)}  # pending.log: scan, evaluation, ms
S1={'tran_chain_100':.56,'tran_chain_1k':3.33,'tran_chain_10k':35.9,'tran_post_200':5.96,'tran_post_2k':87.}
def case(c,low,replay=True):
    d=json.load(open(D+c+'.json')); p=d['probe']['1']; R=p['regions']; r={k:v[2]/1e6 for k,v in R.items()}; other=max(0,p['run_s']*1e3-sum(r.values())); build=d['core']['1']['build_s']['median']*1e3
    o=d['ngspice_omp']['16']['analysis_s']; ng=(min(o['values']) if low else o['median'])*1e3
    t={'fixed':r['plan']+r['stamp_linear']+build,'symbolic':r['symbolic']*(.33 if low else .12)}
    n={'100':100,'1k':1000,'10k':10000,'200':200,'2k':2000}.get(c.split('_')[-1],100); big=n>=1000
    def op(n): # P4 waves of an inverter at a time (or the memo), then two full Newton passes and two in P4's checks
        w=n*2.5*.83e-3 if low else .009; return w+4*n*75e-6*ZEN/(4 if big else 1)
    if c.startswith('op_chain'):
        t['evaluate']=op(n); t['schedule']=r['schedule']; t['assemble']=r['assemble']*(.4 if low else .25); t['solve']=(r['factor']+r['solve'])*(.7 if low else .3); t['rest']=r['converge']*.3+r['output']+other*(1 if low else .6)
    elif c.startswith('tran'):
        it=589 if 'chain' in c else 476; scan,ev=PEND[c]
        if replay: t['evaluate']=(scan/((3 if low else 8) if n>=10000 else 1)+ev*ZEN)*(1.5 if low else 1)
        else: t['evaluate']=it*(n*100e-6/((8 if low else 11) if big else 1))+(2*it*BAR if big else 0)
        t['op']=op(n); t['schedule']=r['schedule']
        t['assemble']=r['assemble']*.85*.25/(4 if big else 1) if low else (it*.24e-3*n/100/(8 if big else 1)); t['solve']=S1[c]*it/1e3*(1.3 if low else 1)
        t['converge']=r['converge']*(.3 if low else .1)/(1 if low or not big else 4)
        t['steps']=(r['step_control']+r['commit_snapshot']+r['output'])*(.45 if low else .15 if not big else .11)
        t['rest']=other*(.3 if low else .05); t['barriers']=3*it*BAR if big else 0
    elif c.startswith('dc'):
        E=R['evaluate'][1]; f=(9+3*3.9)/4/9 if '64' in c else 2.3/9.1+1/64
        if low: t['evaluate']=E*f*75e-6*ZEN/8+(11704*75e-6 if '64' in c else 0)   # the failing warm point left in
        else: t['evaluate']=(226*1.0e-3+.2) if '64' in c else 2150*2.2e-3/8+.3
        q=8 if not low else 5
        t['schedule']=r['schedule']/(3 if low else 8); t['assemble']=r['assemble']*f*.25/q; t['solve']=(r['factor']+r['solve'])*f/q; t['rest']=r['converge']*f*.3+r['output']+other/(2 if low else 4)
    elif c.startswith('ac'):
        t['symbolic']=r['symbolic']*(.5 if low else .15); t['evaluate']=r['evaluate']*(.9 if low else .15); t['schedule']=r['schedule']
        t['assemble']=r['assemble']/(4 if low else 8); t['solve']=(r['factor']+r['solve'])*(.5 if low else .12)/(6 if low else 10); t['rest']=(r['output']+other)*(1 if low else .6)
        if c=='ac_cs_1001': t['solve']=(r['factor']+r['solve'])*(1 if low else .1); t['assemble']=r['assemble']*(1 if low else .3)
    else: # mesh: torn start in the core (torn.log: 9.1 ms graph + pattern, 5,768 wave calls), capacitor-free pattern (nocap.log)
        it=4 if low else 3
        t['symbolic']=(11.3+9.1)*(1 if low else .3); t['waves']=5768*.83e-3 if low else .1; t['evaluate']=it*1152*75e-6*ZEN/4; t['factor']=it*(1.9 if low else .24e-3*1823); t['solve']=it*.12; t['assemble']=it*.2*(1 if low else .3); t['rest']=1.5 if low else .8
    return sum(t.values()),ng,t
if __name__=='__main__':
    import sys
    print('| Case | ngspice 16t: fastest; median, ms | Low: ms (ratio) | Low without replay | High: ms (ratio) | Largest terms at low |'); print('|---|---|---|---|---|---|')
    for c in 'op_chain_100 op_chain_1k op_chain_10k tran_chain_100 tran_chain_1k tran_chain_10k tran_post_200 tran_post_2k dc_sweep_64 dc_sweep_1024 ac_cs_1001 ac_amp_100 op_mesh_1k'.split():
        a,na,ta=case(c,True); b,nb,tb=case(c,False); w,nw,tw=case(c,True,False)
        big=', '.join(f'{k} {v:.3g}' for k,v in sorted(ta.items(),key=lambda z:-z[1])[:3])
        print(f'| `{c}` | {na:.3g}; {nb:.3g} | {a:.3g} ({na/a:.1f}) | '+(f'{w:.3g} ({nw/w:.1f})' if c.startswith('tran') else 'same')+f' | {b:.3g} ({nb/b:.1f}) | {big} |')
        if '-v' in sys.argv: print('    low',{k:round(v,3) for k,v in ta.items()},'\n    high',{k:round(v,3) for k,v in tb.items()})
