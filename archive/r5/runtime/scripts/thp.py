"""Paired fresh-process runs, malloc as built against malloc with madvise(MADV_HUGEPAGE) (glibc.malloc.hugetlb=1).
usage: thp.py <driver> <workers> <pairs> <case>...    KILL LINE (set before running): build only if the paired
median saves 3% or more on a 10k-class case and costs no case more than 1%."""
import os,sys,json,subprocess,statistics as S
R="/home/claude/work/r5/runtime"; drv,w,n=sys.argv[1],sys.argv[2],int(sys.argv[3]); res={}
def one(c,thp):
    e=dict(os.environ); 
    if thp: e["GLIBC_TUNABLES"]="glibc.malloc.hugetlb=1"
    a=f"{R}/out/ans.thp.{c}"
    p=subprocess.Popen([drv,f"{R}/out/desc/{c}.txt",a,f"workers={w}","repeats=1"],env=e,stdout=subprocess.DEVNULL); _,_,ru=os.wait4(p.pid,0)
    ns=[int(l.split()[1]) for l in open(a) if l.startswith("run_ns")][0]; os.remove(a); return ns/1e6,ru.ru_minflt,ru.ru_stime*1e3
for c in sys.argv[4:]:
    A=[];B=[]
    for k in range(n):
        for t in ((0,1) if k%2==0 else (1,0)): (B if t else A).append(one(c,t))
    r=[b[0]/a[0] for a,b in zip(A,B)]
    res[c]={"plain_ms":[a[0] for a in A],"thp_ms":[b[0] for b in B],"faults":[A[0][1],B[0][1]],"paired_ratio":r}
    print(f"{c:15s} plain {S.median(a[0] for a in A):9.2f} ms thp {S.median(b[0] for b in B):9.2f} ms paired thp/plain median {S.median(r):.3f} [{min(r):.3f},{max(r):.3f}] faults {A[0][1]} -> {B[0][1]}  sys ms {S.median(a[2] for a in A):.1f} -> {S.median(b[2] for b in B):.1f}",flush=True)
json.dump(res,open(f"{R}/out/thp.{w}.json","w"))
