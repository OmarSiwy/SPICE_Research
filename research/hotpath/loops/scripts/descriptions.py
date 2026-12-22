import sys; sys.path.insert(0,'/home/claude/work/cc-audit/research/vs-ngspice')
import compare as c
for n,f in c.CASES.items(): open(f'/home/claude/work/r5/audit-loops/desc/{n}','w').write(f().core_text())
d=c.with_analysis(c.chain(5000,True),("tran",10e-12,0.2e-9)); open('/home/claude/work/r5/audit-loops/desc/tran_chain_10k_short','w').write(d.core_text())
d=c.with_analysis(c.chain(1000,True,segments=10),("tran",10e-12,0.2e-9)); open('/home/claude/work/r5/audit-loops/desc/tran_post_2k_short','w').write(d.core_text())
# a chain whose cells are wired in a shuffled order: the numbering a netlist gives an indexed gather
