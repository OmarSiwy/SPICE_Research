import re
t=open('/home/claude/work/r4/oracle/ngspice-src/examples/klu/Circuits/technology/45nm_HP.pm').read()
t=t[t.index('.model'):t.index('.model',t.index('.model')+10)]
prs=[(k,v) for k,v in re.findall(r'(\w+)\s*=\s*([-+\d.eE]+)',t) if k not in('version','level')]
fields=set(re.findall(r'^    (\w+): \w+ = ',open('/home/claude/work/vera-gen/bsim4va.zig').read(),re.M))
L=[];miss=[]
for k,v in prs:
    f=k if k in fields else k+'Z' if k+'Z' in fields else None
    if f: L.append((f,float(v)))
    else: miss.append(k)
print('not in the model:',miss)
geo=[('w',1e-7),('l',4.5e-8),('ad',1e-14),('as',1e-14),('pd',3e-7),('ps',3e-7)]
s=open('dump.zig').read()
i=s.index('const nch = '); j=s.index('const Bare')
s=s[:i]+'const nch = [_]Pair{ .{ "typeZ", 1 }, '+', '.join(f'.{{ "{f}", {v!r} }}' for f,v in L+geo)+' };\n'+s[j:]
s=s.replace('.merged = &V.collapse_full }','}').replace('.collapse_applied = true, }','.collapse_applied = true }')
s=s.replace('inline for (.{ "n", "p" }, .{ &nch, &pch }, .{ 0.0, 1.2 }) |tag, list, rail|','inline for (.{"n"}, .{&nch}, .{0.0}) |tag, list, rail|')
b=s.index('        for (0..4096) |i| {'); e=s.index('    try out.flush();')
s=s[:b]+open('ptm_body.txt').read()+s[e:]
open('dump_ptm.zig','w').write(s)
