import sys; sys.argv=["x"]; src=open("/home/claude/work/r5/runtime/scripts/sweepcut.py").read().split("for pts,cuts")[0]; exec(src)
L=[seg(64,k*4,4) for k in range(16)]; print("16 segments of 4: ms",[round(a,2) for a,_ in L]," evaluations",[b for _,b in L])
P=[seg(64,k,2) for k in range(24,42,2)]; print("pairs from 24: ms",[round(a,2) for a,_ in P]," evals",[b for _,b in P])
L=[seg(1024,k*32,32) for k in range(32)]; print("1024/32: ms",[round(a,1) for a,_ in L]," evals",[b for _,b in L])
