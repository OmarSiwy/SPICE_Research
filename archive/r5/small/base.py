import re,statistics as st
for c in ["op_chain_100","tran_chain_100","tran_post_200","dc_sweep_64","dc_sweep_1024"]:
    print("==",c)
    ng=[float(re.search(r"Total analysis time \(seconds\) = ([0-9.e+-]+)",open(f"out/{c}.ng.{r}.log").read()).group(1))*1e3 for r in range(1,6)]
    print("  ngspice serial ms",round(st.median(ng),3))
    for v in("base","parity"):
        runs=[];reg={}
        for r in range(1,6):
            b=0
            for l in open(f"out/{c}.{v}.{r}"):
                f=l.split()
                if f[0]=="build_ns": b=int(f[1])
                if f[0]=="run_ns": runs.append((int(f[1])+b)/1e6)
                if f[0]=="region": reg.setdefault(f[1],[]).append([int(x) for x in f[2:]])
                if f[0] in("iterations","steps") and r==1: print("   ",v,l.strip()[:200])
        s={k:(x[0][0],x[0][1],round(st.median(y[2] for y in x)/1e6,3)) for k,x in reg.items() if x[0][0]}
        print("  ",v,"ms",round(st.median(runs),3),s,"unattributed",round(st.median(runs)-sum(x[2] for x in s.values()),3))
