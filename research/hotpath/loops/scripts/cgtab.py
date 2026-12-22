# cgtab.py <cachegrind.out>... [top=N]: per function, share, misses and mispredictions, read straight from the output file
import sys,collections
top=25; files=[]
for a in sys.argv[1:]:
    if a.startswith('top='): top=int(a[4:])
    else: files.append(a)
for f in files:
    fn=collections.defaultdict(lambda:None); ev=[];cur=None
    for l in open(f):
        if l.startswith('events:'): ev=l.split()[1:]
        elif l.startswith('fn='): cur=l[3:].strip()
        elif l[0].isdigit():
            v=[int(x) for x in l.split()[1:]]+[0]*9; v=v[:len(ev)]
            fn[cur]=[a+b for a,b in zip(fn[cur],v)] if fn[cur] else v
    tot=[sum(x) for x in zip(*fn.values())]
    print('##',f, 'Ir %.1fM'%(tot[0]/1e6), 'mispredict %.2f%%'%(100*tot[ev.index('Bcm')]/tot[ev.index('Bc')]))
    print(f"{'Ir M':>9} {'%':>5} {'D1m%':>6} {'D1m/kI':>7} {'LLm/kI':>7} {'Bc M':>7} {'mis%':>6} {'mis/kI':>6} function")
    for name,v in sorted(fn.items(),key=lambda x:-x[1][0])[:top]:
        d=dict(zip(ev,v)); ir=d['Ir'] or 1; refs=d['Dr']+d['Dw'] or 1; m1=d['D1mr']+d['D1mw']; ml=d['DLmr']+d['DLmw']
        print(f"{ir/1e6:9.2f} {100*ir/tot[0]:5.1f} {100*m1/refs:6.2f} {1e3*m1/ir:7.2f} {1e3*ml/ir:7.2f} {d['Bc']/1e6:7.2f} {100*d['Bcm']/(d['Bc'] or 1):6.2f} {1e3*d['Bcm']/ir:6.2f} {name[:95]}")
