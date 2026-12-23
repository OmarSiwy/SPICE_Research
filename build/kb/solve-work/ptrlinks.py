import re,glob,os
from heads import heads
V='/home/claude/work/cc-kb/docs/research/verdicts/'
H=[(os.path.basename(f),h,s) for f in sorted(glob.glob(V+'*.md')) if not re.match(r'0[1-5]',os.path.basename(f)) for lv,h,s in heads(f) if lv==3]
m={'r1-A1':'A1 Rail-torn block','r1-A2':'A2 Mesh solve','r1-A3':'A3 Delta','r2-B1':'B1 Mesh-once','r2-B2':'B2 One mesh','r2-B3':'B3 Exact-product','r2-B7':'ES-M6','br-ND':'ND Nested','br-N2':'N2 Torn','br-N3':'N3 One-way','r4-G':'G2 N3','r3-X1':'X1 Solve','r3-X2':'X2 Refresh','r3-X3':'X3 Precond','r4-Y1':'Y1a','r4-Y5c':'Y5c','r3-chol':'X7 Random','es-BTF':'ES-BTF','es-f32':'ES-LUF32','es-dense':'ES-dense','es-2gpu':'ES-2C','es-capture':'ES-GR','es-TICER':'TICER','r3-X9':'X9 Defl','r3-X10':'X10 Equ','br-K4':'R4-K4','br-T1':'R3-T1','br-T2':'R3-T2','br-H1':'R3-H1','br-lanes':'U1 ','br-plan':'ES-R1','br-cache':'core-K15','v2-adaptJ':'lin-compressed','v2-pair':'ES-DS','pl-1A':'r5-eval-K1','pl-diag':'core-SO1','pl-thin':'r5-S1 ','pl-tiles':'ES-C1b','pl-prune':'core-SO3a','pl-wide':'lin-w64','pl-tree':'r5-S2 ','pl-hbtables':'lin-hb-tables','pl-gpu':'CORE-45','pl-1B':'r5-run-R1','pl-sort':'r5-W11','pl-prefetch':'pf-stage','pl-memory':'mem-arena','br-bench':'D-B4','r5-critic':'NG-Busy'}
def find(i):
    p=m.get(i)
    if not p: return None
    for f,h,s in H:
        if h.startswith(p): return f,s
    print('NOT FOUND',i,p)
if __name__=='__main__':
    for i in m: find(i)
