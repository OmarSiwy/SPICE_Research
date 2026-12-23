import re,sys
t=open(sys.argv[1]).read()
print(re.findall(r'constant_count = \d+',t), len(re.findall(r'admitted and',t)),'checks')
for name in('transient','static','values','accept','limit'):
    m=re.search(r'pub noinline fn '+name+r'\(.*?\n        \}\n',t,re.S)
    if not m: continue
    b=m.group(0); L=[l for l in b.split('\n') if re.match(r'\s+const v',l)]
    c=dict(n=len(L),fma=b.count('L.fma('),div=b.count(' / '),exp=b.count('L.exp('),log=b.count('L.log('),sqrt=b.count('@sqrt('),pick=b.count('L.pick('),cmp=len(re.findall(r': L\.M = v\S+ [<=]',b)),mul=len(re.findall(r'= [^,(]*(\([^)]*\))? \* ',b)),store=b.count('L.store('))
    print(name,c)
