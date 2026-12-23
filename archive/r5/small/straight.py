# Straight-line code against a flat tape for a thin factor + solve: the same operations, the same order.
# Patterns: the two small transients' matrices with sources eliminated (paths of 50 and 1,092 nodes), minimum degree, even-odd ties.
import subprocess,time,os
def order(n):
    adj=[set(j for j in(i-1,i+1) if 0<=j<n) for i in range(n)];left=set(range(n));o=[];fill=[]
    while left:
        blocked=set();m=min(len(adj[i]&left) for i in left)
        for i in sorted(left):
            if i in blocked or len(adj[i]&left)>max(m,2):continue
            nb=adj[i]&left-{i};o.append((i,sorted(nb)));left.discard(i);blocked|=nb
            for a in nb:adj[a]|=nb-{a}
            if len(o)>5*n:raise SystemExit
    return o
def ops(n):
    o=order(n);idx={}
    def s(i,j):return idx.setdefault((i,j),len(idx))
    for i in range(n):
        s(i,i)
        if i:s(i,i-1);s(i-1,i)
    fac=[];back=[]
    for p,nb in o:
        fac.append(("inv",s(p,p)))
        for r in nb:
            fac.append(("lp",s(r,p),s(p,p)))
            for c in nb:fac.append(("sub",s(r,c),s(r,p),s(p,c)))
            fac.append(("y",r,s(r,p),p))
    for p,nb in reversed(o):back.append((p,[(s(p,c),c) for c in nb],s(p,p)))
    return idx,fac,back
for n in(50,199,1092):
    idx,fac,back=ops(n);nz=len(idx);c=["#include <stdlib.h>","#include <stdio.h>","#include <time.h>","#include <string.h>","static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec*1e9+t.tv_nsec;}"]
    b=[]
    for f in fac:
        if f[0]=="inv":b.append(f"v[{f[1]}]=1/v[{f[1]}];")
        if f[0]=="lp":b.append(f"v[{f[1]}]*=v[{f[2]}];")
        if f[0]=="sub":b.append(f"v[{f[1]}]-=v[{f[2]}]*v[{f[3]}];")
        if f[0]=="y":b.append(f"y[{f[1]}]-=v[{f[2]}]*y[{f[3]}];")
    for p,t,d in back:b.append(f"y[{p}]=(y[{p}]"+"".join(f"-v[{a}]*y[{q}]" for a,q in t)+f")*v[{d}];")
    kern="void straight(double*restrict v,double*restrict y){\n"+"\n".join(b)+"\n}\n"
    open("/home/claude/work/r5/small/sl/k.c","w").write(kern);nops=len(b)
    tape=[]
    for f in fac:
        k={"inv":0,"lp":1,"sub":2,"y":3}[f[0]];tape+= [k]+list(f[1:])+[0]*(3-len(f[1:]))
    bt=[]
    for p,t,d in back:
        t2=t+[(nz,n)]*(2-len(t));bt+=[p,t2[0][0],t2[0][1],t2[1][0],t2[1][1],d]
    c.append(f"static const int tape[]={{{','.join(map(str,tape))}}};static const int bt[]={{{','.join(map(str,bt))}}};")
    c.append("""extern void straight(double*restrict,double*restrict);
__attribute__((noinline)) static void interp(double*restrict v,double*restrict y){for(size_t i=0;i<sizeof tape/16;i++){const int*t=tape+4*i;switch(t[0]){case 0:v[t[1]]=1/v[t[1]];break;case 1:v[t[1]]*=v[t[2]];break;case 2:v[t[1]]-=v[t[2]]*v[t[3]];break;default:y[t[1]]-=v[t[2]]*y[t[3]];}}
 for(size_t i=0;i<sizeof bt/24;i++){const int*t=bt+6*i;y[t[0]]=(y[t[0]]-v[t[1]]*y[t[2]]-v[t[3]]*y[t[4]])*v[t[5]];}}""")
    init="".join(f"a[{k}]={'2.5+0.001*'+str(i) if i==j else '-1.0'};" for (i,j),k in idx.items() if abs(i-j)<=1)
    c.append(f"int main(){{static double a[{nz+1}],v[{nz+1}],y[{n+1}],z[{n+1}];{init} double bi=1e9,bs=1e9,cp=1e9;")
    c.append(f"for(int r=0;r<3000;r++){{memcpy(v,a,sizeof v);for(int i=0;i<{n};i++)y[i]=1;y[{n}]=0;double t=now();interp(v,y);t=now()-t;if(t<bi)bi=t;memcpy(z,y,sizeof y);memcpy(v,a,sizeof v);for(int i=0;i<{n};i++)y[i]=1;t=now();straight(v,y);t=now()-t;if(t<bs)bs=t;}}")
    c.append(f'double e=0;for(int i=0;i<{n};i++)if(z[i]-y[i]>e)e=z[i]-y[i];printf("n {n}: {nops} statements; tape %.2f us, straight-line %.2f us (%.1fx), difference %g\\n",bi/1e3,bs/1e3,bi/bs,e);}}')
    open("/home/claude/work/r5/small/sl/m.c","w").write("\n".join(c))
    for O in("-O1","-O3 -march=native"):
        t=time.time();subprocess.run(f"gcc {O} -c /home/claude/work/r5/small/sl/k.c -o /home/claude/work/r5/small/sl/k.o",shell=True,check=True);t=time.time()-t
        subprocess.run("gcc -O3 -march=native /home/claude/work/r5/small/sl/m.c /home/claude/work/r5/small/sl/k.o -o /home/claude/work/r5/small/sl/m",shell=True,check=True)
        size=subprocess.run("size /home/claude/work/r5/small/sl/k.o | tail -1 | awk '{print $1}'",shell=True,capture_output=True,text=True).stdout.strip()
        print(O,f"compile {t:.2f} s, code {size} bytes;",subprocess.run("/home/claude/work/r5/small/sl/m",capture_output=True,text=True).stdout.strip(),flush=True)
