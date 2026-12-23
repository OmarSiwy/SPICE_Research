import re,sys
n=sys.argv[1]
t=open(f'k_{n}.zig').read(); b=t[t.index('fn transient('):t.index('fn static(')]
defs=dict(re.findall(r'const (v\d+): L\.[VM] = (.*);',b))
log=open(f'nan_{n}.log').read().split('\nelement ')[1]
bad=set(re.findall(r'^(v\d+) = ',log,re.M))
print(log.split('\n')[0:2],len(bad))
for v,e in defs.items():
    ops=set(re.findall(r'v\d+',e))
    if v not in bad and ops&bad and '<' not in e: print(v,'=',e[:110],'reads',sorted(ops&bad))
