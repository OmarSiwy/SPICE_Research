# How isomorphic real netlists are: transistors per device card/geometry and component classes, sky130 designs of round 4.
import pickle,sys,collections
sys.path.insert(0,"/home/claude/work/r4/bigdesigns"); sys.dont_write_bytecode=True
for n in("digital_pll","housekeeping","RAM128"):
    d=pickle.load(open(f"/home/claude/work/r4/bigdesigns/ckt_{n}.pkl","rb"))
    print(n,type(d)); 
    if isinstance(d,dict):
        for k,v in d.items(): print("  ",k,type(v).__name__,getattr(v,"shape",len(v) if hasattr(v,"__len__") else v))
    else:
        for k,v in vars(d).items(): print("  ",k,type(v).__name__,getattr(v,"shape",len(v) if hasattr(v,"__len__") else v), str(v)[:80] if not hasattr(v,"shape") else "")
    break
