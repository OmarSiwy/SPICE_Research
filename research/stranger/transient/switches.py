"""One card option at a time, an edge there and back at gate and drain, converged runs of both. switches.py b4|b3|q|d|j|vd"""
import sys,tempfile
from circuits import *
from concurrent.futures import ThreadPoolExecutor
def opts(s): return [x for x in s.split(";")]
F={"b4":("m1 d g 0 b x w=2u l=0.1u nf=2 ad=.4p as=.4p pd=4u ps=4u","nmos level=54 version=4.8.2 toxe=2n vth0=0.4 u0=0.04 ",1.2,opts(";capmod=0;capmod=1;capmod=2;cvchargemod=1;xpart=0;xpart=0.5;xpart=1;rgatemod=1 rshg=10;rgatemod=2 rshg=10;rgatemod=3 rshg=10;rbodymod=1;rbodymod=2;gidlmod=1 agidl=1e-9;mtrlmod=1;mtrlmod=1 mtrlcompatmod=1;tempmod=1;tempmod=2;tempmod=3;permod=0;geomod=1;geomod=4;diomod=0;diomod=2;igcmod=1;igcmod=2;igbmod=1;mobmod=1;mobmod=2;mobmod=3;mobmod=4;mobmod=5;mobmod=6;rdsmod=1;wpemod=1 sca=5;ckappas=1.2 ckappad=.2;cf=1e-10;clc=1e-6 cle=.5;acde=.5;moin=5;noff=2 voffcv=.1;dlc=10n dwc=10n;cgsl=1e-10 cgdl=2e-10;cjs=1m cjd=2m mjs=.3 pbs=.6;cjsws=1n cjswgd=1n;jtss=1e-5 njts=10;ijthsrev=1m bvs=3;vfbcv=-.5;ngate=1e20;lpe0=2e-7 lpeb=1e-8;xj=1e-7 ndep=2e18;nf=4;trnqsmod=0")),
"b3":("m1 d g 0 b x w=5u l=0.25u ad=1p as=1p pd=5u ps=5u","nmos level=8 version=3.3.0 tox=5n vth0=0.5 ",1.8,opts(";capmod=0;capmod=1;capmod=2;capmod=3;xpart=0;xpart=0.5;xpart=1;mobmod=1;mobmod=2;mobmod=3;binunit=2;cgsl=1e-10 cgdl=2e-10 ckappa=1;cf=1e-10;clc=1e-6 cle=.5;acde=.5;moin=5;noff=2 voffcv=.1;dlc=10n dwc=10n;cj=1m cjsw=1n cjswg=1n;ngate=1e20;js=1e-3 nj=1.2;ijth=1m;vfbcv=-.5;tcj=1m tpb=1m;version=3.2.4;version=3.1;rsh=50;elm=2;lintnoi=1n")),
"q":("q1 d g 0 b x","npn is=1e-16 bf=100 cje=.1p cjc=.05p tf=10p tr=1n rb=50 ",1.0,opts(";cjs=.1p;cjs=.1p subs=-1;cjs=.1p mjs=.3 vjs=.6 iss=1e-17;xcjc=.4;xtf=2 vtf=2 itf=5m;ptf=20;irb=1m rbm=10;fc=.8;vje=.6 mje=.5;mjc=.5 vjc=.6;ikf=5m;nkf=.6 ikf=5m;vaf=20 var=5;rco=10 vo=5 gamma=1e-9 qco=1f;tre1=1m trc1=1m trb1=1m;tlev=1 tlevc=1;ise=1e-14 ne=1.5;quasimod=1 rco=20 vo=3 gamma=1e-10 qco=5f;tnf1=1m;ctc=1m cte=1m cts=1m cjs=.1p;re=2 rc=10;area=2")),
"d":("d1 g d x","d is=1e-14 cjo=.1p tt=1n rs=1 ",1.0,opts(";fc=.8;m=.3 vj=.6;cjsw=.1p pj=2;cjsw=.1p php=.6 mjsw=.2;bv=3 ibv=1m;bv=3 nbv=2;ikf=1m;ikr=1m;nr=2 isr=1e-10;jsw=1e-14 pj=3;tt=10n;tnom=50;level=3 lm=1u wm=1u;tm1=1m;ttt1=1m;cta=1m;tlevc=1 cta=1m;tlev=1 eg=1.2;isat=1e-13;jtun=1e-10 ntun=20;rsw=5;vp=.5 qp=1n;vp=.1;xti=4;trs1=1m;area=2")),
"j":("j1 d g 0 x","njf vto=-1 beta=1m cgs=.1p cgd=.1p ",1.0,opts(";fc=.8;pb=.6;lambda=.1;b=.5;rd=20 rs=20;nr=2 isr=1e-10;alpha=1e-5 vk=5;m=.4;level=2;level=2 acgam=.1;level=2 taud=1n delta=.1;level=2 taug=1n lfgam=.1;level=2 hfgam=.1 hfg1=.1 taug=1n;level=2 xc=.3 z=1;level=2 rg=10;level=2 mxi=.1 p=2.2;tcv=1m bex=-1;xti=2")),
"vd":("m1 d g 0 x","vdmos nchan vto=1 kp=1 cgs=10p cgdmax=20p cgdmin=2p ",4.0,opts(";a=.5;a=2;cjo=20p;cjo=20p m=.3 vj=.6;rg=10;rd=.1 rs=.1;rb=1 cjo=10p tt=1n;tt=1n is=1e-13;mtriode=.7;ksubthres=.2;theta=.1;lambda=.05;subshift=.1 ksubthres=.2;rq=.1 vq=5 rd=.1;rds=1k;bv=30 ibv=1m;pchan"))}
def one(a):
    dev,card,v,o=a; card=card+o if not "level=" in o else re.sub(r"level=\S+ version=\S+ ","",card)+o
    inst=""; 
    for k in ("nf=","geomod=","sca=","area=","pj="):
        for w in o.split():
            if w.startswith(k): card=card.replace(" "+w," ",1); inst+=" "+w
    dev2=dev if "nf=" not in inst else dev.replace("nf=2 ",""); body=f"vg s 0 pulse({-v/2} {v} 0.1n 0.05n 0.05n 0.4n 5n)\nrs s g 200\nvd t 0 pulse(0 {v} 0.3n 0.05n 0.05n 0.4n 5n)\nrd t d 500\nvb b 0 -0.1\nrb b 0 1k\n{dev2}{inst}\n.model x {card}\n"
    t=f"t\n{body}.options reltol=1e-6 vntol=1e-9 abstol=1e-14\n.tran 2p 1.2n 0 0.5p\n.end\n"
    with tempfile.TemporaryDirectory(dir="/dev/shm") as d: A,s,_=run("o",t,d,"a"); N,sn,_=run("n",t,d,"n")
    say=" ".join(re.sub(r"^.*?: (warning|refused)",r"\1",l)[:170] for l in s.split("\n") if "refused" in l or "warning" in l)
    if A is None or N is None or A[2][-1][0]<1.19e-9 or N[2][-1][0]<1.19e-9: return o,None,say or " ".join(s.split())[-120:]+" | "+" ".join(l for l in sn.split("\n") if "rror" in l)[:120]
    ta,tn=[np.array([x[0] for x in P[2]]) for P in(A,N)]; w=(0,"",0)
    for n in A[1][1:]:
        if n in N[1]:
            y=np.array([x[N[1].index(n)] for x in N[2]]); z=np.interp(ta,tn,y); e=np.abs(np.array([x[A[1].index(n)] for x in A[2]])-z); s_=max(np.ptp(y),1e-9 if n[0]=="i" else 1e-3); k=e.argmax(); w=max(w,(e[k]/s_,n,ta[k]))
    return o,w,say
if __name__=="__main__":
    dev,card,v,O=F[sys.argv[1]]; held=[]
    with ThreadPoolExecutor(6) as x:
        for o,w,say in x.map(one,[(dev,card,v,o) for o in O]):
            if w is None or w[0]>2e-3 or say: print(f"{sys.argv[1]} [{o}]","none" if w is None else f"{w[0]:.2g} at {w[1]} {w[2]:.3g}",say)
            if w is not None and w[0]<=2e-3: held.append(o or "plain")
    print("held:",", ".join(held))
