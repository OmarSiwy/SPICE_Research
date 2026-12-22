# The gain at 16 (and 8) cores, walking sweep and phased, under changed costs. Best window each time.
import model,model2,sys
from model2 import load,win
C=sys.argv[1:] or ["logic_100","sampler_100","sram_100","ring_100","logic_1k","sram_1k","sampler_1k","ring_1k","logic_1k_t50","sram_1k_t50"]
Ws=(2,4,6,8,12,16,24,32); D={c:{w:load(c,w) for w in (1,)+Ws} for c in C}; c0=model.costs
def go(name,fb=1,fw=1,s=1,t=1,ln=1,tst=1,P=16):
    model2.LINE=.010*ln; model2.FLAG=.25*ln; model2.TEST=.010*tst; model2.ASM=.005*tst; model2.LTE=.003*tst; o=[]
    for c in C:
        def cb(f): 
            def g(c,m): b=list(c0(c,m)); b[0]*=f; b[2]*=s; b[4]*=s*t; b[5]*=s; return b
            return g
        model2.costs=cb(fb); b=model2.base(D[c][1],c,P)[0]; model2.costs=cb(fw); a=min(win(D[c][k],c,P,"",False)[0] for k in Ws); w=min(win(D[c][k],c,P)[0] for k in Ws); o.append(f"{b/a:.2f}/{b/w:.2f}")
    print(f"{name:52s}"+" ".join(f"{x:>11s}" for x in o),flush=True)
print(f"{'phased/walking, 16 cores unless said':52s}"+" ".join(f"{c[:11]:>11s}" for c in C))
go("as modelled"); go("factor half",.5,.5); go("factor and solve double",2,2,2); go("solve and carry double",1,1,2); go("solve and carry half",1,1,.5); go("the plan's factor on 16 cores at 3x, window's not",1/3,1); go("lines and flags double",ln=2); go("lines and flags triple",ln=3); go("replay test, assembly, step passes double",tst=2); go("8 cores",P=8); go("4 cores",P=4)
