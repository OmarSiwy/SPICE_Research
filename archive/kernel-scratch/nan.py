import re,sys
name=sys.argv[1];watch=set(sys.argv[2:])
s=open(f'k_{name}.zig').read()
out=[];body=None
for line in s.split('\n'):
    out.append(line)
    m=re.match(r'\s+pub noinline fn (\w+)',line)
    if m: body=m.group(1)
    m=re.match(r'\s+const v(\d+): L\.V = (.*);$',line)
    if m and body=='transient' and m.group(1) in watch: out.append(f'            if (W == 1 and @import("root").tracing) std.debug.print("W{m.group(1)} = {{e}} <- {{s}}\\n", .{{ v{m.group(1)}[0], "{m.group(2)}" }});')
    if m and body=='transient' :
        ops=sorted(set(re.findall(r'\bv\d+\b',m.group(2))))
        conds=[o for o in ops if re.search(rf'const {o}: L\.M',s)]
        args=', '.join((f'@as(f64,@floatFromInt(@intFromBool({o}[0])))' if o in conds else f'{o}[0]') for o in ops)
        out.append(f'            if (W == 1 and @import("root").tracing and !std.math.isFinite(v{m.group(1)}[0])) std.debug.print("v{m.group(1)} = {{}} <- {{s}} {{any}}\\n", .{{ v{m.group(1)}[0], "{m.group(2)}", [_]f64{{ {args} }} }});')
s='\n'.join(out).replace('const contract = @import("contract");','const contract = @import("contract");\nconst std = @import("std");',1)
open(f't_{name}.zig','w').write(s)
