#!/usr/bin/env python3
"""case | error over ngspice's (worst, rms) | against the trapezoid + ce-publish at the SAME error: one-core cost, waits on a card"""
import re,math,sys
rows={}; case=None
for f in sys.argv[1:]:
    for l in open(f):
        m=re.match(r'(\w+): (the fine|exact)',l)
        if m: case=m[1]; rows.setdefault(case,{})
        m=re.match(r'  (\S+)\s+(.*?)\s+(\d+) steps\s+(\d+) systems\s+(\d+) factors\s+(\d+) solves \|\s+([\d.]+) \+\s+([\d.]+) ms \|\s+([\d.]+)\s+([\d.]+) mV',l)
        if m:
            s=re.search(r'scale=([\d.]+)',m[2]); rows[case][(m[1],float(s[1]) if s else 0)]=dict(steps=int(m[3]),sys=int(m[4]),fac=int(m[5]),sol=int(m[6]),ms=float(m[7])+float(m[8]),w=float(m[9]),r=float(m[10]))
        m=re.match(r'  share=1e-4 (\d+) steps, ([\d.]+) sweeps a solve, ([\d.]+) \+ ([\d.]+) ms',l)
        if m and ('c-ros3p,Y5c',0) in rows[case]:
            o=rows[case][('c-ros3p,Y5c',0)]; o['ms']=float(m[3])+float(m[4]); o['sol']=round(float(m[2])*3*o['sys'])
def at(p,k,e,q):
    p=sorted(p,key=lambda r:-r[k])
    for a,b in zip(p,p[1:]):
        if b[k]<=e<=a[k]:
            u=(math.log(e)-math.log(a[k]))/(math.log(b[k])-math.log(a[k])); return math.exp(math.log(q(a))*(1-u)+math.log(q(b))*u),''
    return (q(p[-1]),'>') if e<p[-1][k] else (q(p[0]),'<')
cost=lambda r:r['ms']
def bought(p,time,k):
    """the rival's error for a time; the slope of the nearest two scales beyond them"""
    p=sorted(p,key=cost); i=min(max(sum(r['ms']<time for r in p),1),len(p)-1); a,b=p[i-1],p[i]
    return math.exp(math.log(a[k])+(math.log(time)-math.log(a['ms']))/(math.log(b['ms'])-math.log(a['ms']))*(math.log(b[k])-math.log(a[k])))
for c,R in rows.items():
    if ('ngspice',0) not in R: continue
    ng=R[('ngspice',0)]
    for tail in ('',',Y5c'):
        if ('c-ros3p'+tail,0) not in R: continue
        o=R[('c-ros3p'+tail,0)]; p=[v for (n,s),v in R.items() if n=='ce-publish'+tail]
        base=R[('ce-publish'+tail,1.0)]
        wait=lambda r:r['sys']+r['sol']            # an evaluation and each solve or sweep
        ours=2*o['sys']+o['sol']
        out=[]
        for q,mine in ((cost,o['ms']),(wait,ours)):
            for k in 'wr':
                v,m=at(p,k,o[k],q); out.append(f"{m}{v/mine:.2f}")
        print(f"{c:15s}{'Y5c' if tail else 'exact':6s} err/ngspice {o['w']/ng['w']:.2f} {o['r']/ng['r']:.2f} | cost against its grid {base['ms']/o['ms']:.2f}, at equal worst {out[0]}, equal rms {out[1]} | waits against its grid {wait(base)/ours:.2f}, equal worst {out[2]}, equal rms {out[3]} | at equal time its error over ours {bought(p,o['ms'],'w')/o['w']:.1f} {bought(p,o['ms'],'r')/o['r']:.1f} | {o['ms']:.0f} ms, Newton rounds a step {base['sys']/base['steps']:.2f}")
print("\neach side with its cheaper linear solver: ngspice's grid | equal worst error | equal rms error (the rival's cost over ours)")
for c,R in rows.items():
    if ('ngspice',0) not in R or ('c-ros3p,Y5c',0) not in R: continue
    ours=min((R[('c-ros3p'+t,0)] for t in ('',',Y5c')),key=cost)
    out=[f"{min(R[('ce-publish'+t,1.0)]['ms'] for t in ('',',Y5c'))/ours['ms']:.2f}"]
    for k in 'wr':
        v,m=min((at([v for (n,s),v in R.items() if n=='ce-publish'+t],k,ours[k],cost) for t in ('',',Y5c')),key=lambda q:q[0]); out.append(f"{m}{v/ours['ms']:.2f}")
    print(f"{c:17s}"+" | ".join(out)+(" | ours with "+('exact factor' if ours is R[('c-ros3p',0)] else 'Y5c')))
