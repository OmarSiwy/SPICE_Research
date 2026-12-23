"""The line for long steps, applied to the records of long_steps.py: python3 line.py logs/mx-long2.jsonl"""
import json,re,collections
T=collections.OrderedDict(); X={}
for l in open(__import__('sys').argv[1]):
    if l[0]!='{': continue
    r=json.loads(l); c=r['case']; i=r['idea']
    if 'refused' in r: print('REFUSED',r); continue
    if i=='exact': X[c]=r; continue
    f=i.replace(',ce-publish','').replace(' share=1e-5 relative=1','').replace('incomplete=1e-3','').replace('same_a=2 shelf=8','').strip()
    x=X[c]; w=r.get('whole_factors',0); df=r['factors']-w-r['fallbacks']
    ws=r.get('whole_sweeps',0)
    if f.startswith('es-stale'): cost=3*r['sweeps']+60*r['factors']
    else: cost=r['sweeps']+25*w+10*max(df,0)+60*r['fallbacks']
    p=lambda k:abs(r[k]-x[k])<=.01*max(x[k],1)
    two=all(p(k) for k in('steps','rejected','iterations'))
    if r['added']:
        lim=[max(a,.01*b) for a,b in zip(x['ngspice_added'] or [0,0],x['ngspice_error'])]; three=all(a<=b for a,b in zip(r['added'],lim))
    else: three=all(e<=xe+.005*n for e,xe,n in zip(r['error'],x['error'],x['ngspice_error']))
    T.setdefault(f,{})[c]=dict(cost=cost/r['iterations'],one=r['fallbacks']==0 and (r['worst_solve'] or 0)<=40,two=two,three=three,fb=r['fallbacks'],worst=r['worst_solve'],sw=r['sweeps']/r['iterations'],nf=r['factors'],kept=bool(r['added']))
print({c:(x['steps'],x['rejected'],x['iterations'],round(x['resolution'],4)) for c,x in X.items()})
for f,d in T.items():
    print('\n'+f, 'total', round(sum(v['cost'] for v in d.values()),1))
    for c,v in d.items(): print(f"  {c:22s} cost/it {v['cost']:6.1f} ratio {v['cost']/d.get(c.split('@')[0].split('^')[0],v)['cost']:4.1f} sweeps/it {v['sw']:5.1f} factors {v['nf']:4d} worst {v['worst']} fb {v['fb']}  (1){'ok' if v['one'] else 'NO'} (2){'ok' if v['two'] else 'NO'} (3){'ok' if v['three'] else 'NO'} {'grid kept' if v['kept'] else 'moved'}")
