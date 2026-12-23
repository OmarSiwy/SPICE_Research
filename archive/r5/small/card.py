import sys; sys.dont_write_bytecode=True
sys.path.insert(0,"/home/claude/work/circuit-core/research/vs-ngspice")
import compare as c
o=open("cards.h","w")
for n in("nch","pch"):
    p=dict(c.card(n)[1]); p.update(c.GEOMETRY[n])
    o.write(f"static const struct{{const char*n;double v;}} card_{n}[]={{"+",".join(f'{{"{k}",{v!r}}}' for k,v in p.items())+"};\n")
