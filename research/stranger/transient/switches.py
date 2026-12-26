"""Volts by their distance and currents by the charge that has flowed, for both integrators ring in a current, each in its own phase.
One card option at a time, an edge there and back at gate and drain, converged runs of both. switches.py all | <family>..., a table on standard output"""
import sys,tempfile
from circuits import *
from concurrent.futures import ThreadPoolExecutor
def opts(s): return [x for x in s.split(";")]
F={"b4":("m1 d g 0 b x w=2u l=0.1u nf=2 ad=.4p as=.4p pd=4u ps=4u","nmos level=54 version=4.8.2 toxe=2n vth0=0.4 u0=0.04 ",1.2,opts(";capmod=0;capmod=1;capmod=2;cvchargemod=1;xpart=0;xpart=0.5;xpart=1;rgatemod=1 rshg=10;rgatemod=2 rshg=10;rgatemod=3 rshg=10;rbodymod=1;rbodymod=2;gidlmod=1 agidl=1e-9;mtrlmod=1;mtrlmod=1 mtrlcompatmod=1;tempmod=1;tempmod=2;tempmod=3;permod=0;geomod=1;geomod=4;diomod=0;diomod=2;igcmod=1;igcmod=2;igbmod=1;mobmod=1;mobmod=2;mobmod=3;mobmod=4;mobmod=5;mobmod=6;rdsmod=1;wpemod=1 sca=5;ckappas=1.2 ckappad=.2;cf=1e-10;clc=1e-6 cle=.5;acde=.5;moin=5;noff=2 voffcv=.1;dlc=10n dwc=10n;cgsl=1e-10 cgdl=2e-10;cjs=1m cjd=2m mjs=.3 pbs=.6;cjsws=1n cjswgd=1n;jtss=1e-5 njts=10;ijthsrev=1m bvs=3;vfbcv=-.5;ngate=1e20;lpe0=2e-7 lpeb=1e-8;xj=1e-7 ndep=2e18;nf=4;trnqsmod=0")),
"b3":("m1 d g 0 b x w=5u l=0.25u ad=1p as=1p pd=5u ps=5u","nmos level=8 version=3.3.0 tox=5n vth0=0.5 ",1.8,opts(";capmod=0;capmod=1;capmod=2;capmod=3;xpart=0;xpart=0.5;xpart=1;mobmod=1;mobmod=2;mobmod=3;binunit=2;cgsl=1e-10 cgdl=2e-10 ckappa=1;cf=1e-10;clc=1e-6 cle=.5;acde=.5;moin=5;noff=2 voffcv=.1;dlc=10n dwc=10n;cj=1m cjsw=1n cjswg=1n;ngate=1e20;js=1e-3 nj=1.2;ijth=1m;vfbcv=-.5;tcj=1m tpb=1m;version=3.2.4;version=3.1;rsh=50;elm=2;lintnoi=1n")),
"q":("q1 d g 0 b x","npn is=1e-16 bf=100 cje=.1p cjc=.05p tf=10p tr=1n rb=50 ",1.0,opts(";cjs=.1p;cjs=.1p subs=-1;cjs=.1p mjs=.3 vjs=.6 iss=1e-17;xcjc=.4;xtf=2 vtf=2 itf=5m;ptf=20;irb=1m rbm=10;fc=.8;vje=.6 mje=.5;mjc=.5 vjc=.6;ikf=5m;nkf=.6 ikf=5m;vaf=20 var=5;rco=10 vo=5 gamma=1e-9 qco=1f;tre1=1m trc1=1m trb1=1m;tlev=1 tlevc=1;ise=1e-14 ne=1.5;quasimod=1 rco=20 vo=3 gamma=1e-10 qco=5f;tnf1=1m;ctc=1m cte=1m cts=1m cjs=.1p;re=2 rc=10;area=2")),
"d":("d1 g d x","d is=1e-14 cjo=.1p tt=1n rs=1 ",1.0,opts(";fc=.8;m=.3 vj=.6;cjsw=.1p pj=2;cjsw=.1p php=.6 mjsw=.2;bv=3 ibv=1m;bv=3 nbv=2;ikf=1m;ikr=1m;nr=2 isr=1e-10;jsw=1e-14 pj=3;tt=10n;tnom=50;level=3 lm=1u wm=1u;tm1=1m;ttt1=1m;cta=1m;tlevc=1 cta=1m;tlev=1 eg=1.2;isat=1e-13;jtun=1e-10 ntun=20;rsw=5;vp=.5 qp=1n;vp=.1;xti=4;trs1=1m;area=2")),
"j":("j1 d g 0 x","njf vto=-1 beta=1m cgs=.1p cgd=.1p ",1.0,opts(";fc=.8;pb=.6;lambda=.1;b=.5;rd=20 rs=20;nr=2 isr=1e-10;alpha=1e-5 vk=5;m=.4;level=2;level=2 acgam=.1;level=2 taud=1n delta=.1;level=2 taug=1n lfgam=.1;level=2 hfgam=.1 hfg1=.1 taug=1n;level=2 xc=.3 z=1;level=2 rg=10;level=2 mxi=.1 p=2.2;tcv=1m bex=-1;xti=2")),
"vd":("m1 d g 0 x","vdmos nchan vto=1 kp=1 cgs=10p cgdmax=20p cgdmin=2p ",4.0,opts(";a=.5;a=2;cjo=20p;cjo=20p m=.3 vj=.6;rg=10;rd=.1 rs=.1;rb=1 cjo=10p tt=1n;tt=1n is=1e-13;mtriode=.7;ksubthres=.2;theta=.1;lambda=.05;subshift=.1 ksubthres=.2;rq=.1 vq=5 rd=.1;rds=1k;bv=30 ibv=1m;pchan")),
"vbic":("q1 d g 0 b x","npn level=4 is=1e-16 ibei=1e-18 nei=1 cje=.1p cjc=.05p tf=10p rci=20 rbi=50 re=2 rcx=10 rbx=10 ",1.0,opts(";tr=1n;td=5p;qtf=.2 xtf=2 vtf=2 itf=5m;cjep=.1p;cjcp=.1p;cbeo=.05p cbco=.05p;gamm=1e-11 hrcf=2 vo=2 qco=1f;ikf=5m;vef=20 ver=5;fc=.6;pe=.6 me=.5;aje=.5 ajc=.5 ajs=.5;isp=1e-17 rbp=50;rs=20 isp=1e-17;nkf=.6 ikf=5m;avc1=2 avc2=10;wbe=.5 ibei=1e-18;xrb=1 xrc=1 tnom=50;m=2;area=2")),
"hicum":("q1 d g 0 b x","npn level=8 c10=1e-32 qp0=5e-14 cjei0=1e-13 cjci0=5e-14 t0=5p rci0=50 rbi0=50 re=5 rcx=10 rbx=10 ibeis=1e-20 ",1.0,opts(";tr=1n;tef0=1p gtfe=1;thcs=5p ahc=.1;dt0h=1p tbvl=1p;cjs0=.1p;cjep0=.05p cjcx0=.05p;cbepar=.05p cbcpar=.05p;cbepar=.05p fbepar=.5;fcrbi=.2;flnqs=1 alqf=.3 alit=.3;hjei=2 hjci=1;hf0=2;fdqr0=.3 fgeo=.7;favl=1 qavl=1f;itss=1e-18 tsf=1n;msf=1.1 itss=1e-18;vdck=.6 vptci=5;ick=1;tnom=50")),
"m1":("m1 d g 0 b x w=5u l=1u ad=5p as=5p pd=7u ps=7u","nmos level=1 vto=.7 kp=100u tox=20n ",2.5,opts(";cgso=.3n cgdo=.2n cgbo=.1n;cj=1m mj=.4 pb=.7;cjsw=1n mjsw=.2;cbd=20f cbs=20f;fc=.8 cj=1m;gamma=.5 phi=.7;lambda=.05;ld=.1u;rd=20 rs=20;rsh=50;is=1e-14;nsub=1e16;uo=500;tnom=50;js=1m cj=1m")),
"m2":("m1 d g 0 b x w=5u l=1u ad=5p as=5p pd=7u ps=7u","nmos level=2 vto=.7 kp=100u tox=20n nsub=1e16 ",2.5,opts(";cgso=.3n cgdo=.2n cgbo=.1n;cj=1m mj=.4;delta=1;nfs=1e11;xj=.3u;ucrit=1e4 uexp=.1;neff=2;ld=.1u;xqc=.4;xqc=.6;rd=20 rs=20;tpg=-1;nss=1e10;vmax=1e5 nfs=1e11")),
"m3":("m1 d g 0 b x w=5u l=1u ad=5p as=5p pd=7u ps=7u","nmos level=3 vto=.7 kp=100u tox=20n nsub=1e16 ",2.5,opts(";cgso=.3n cgdo=.2n cgbo=.1n;cj=1m mj=.4;delta=1;nfs=1e11;xj=.3u;theta=.1;eta=.1;kappa=.5;vmax=1e5;ld=.1u;xqc=.4;rd=20 rs=20;tpg=-1")),
"m6":("m1 d g 0 b x w=5u l=1u ad=5p as=5p pd=7u ps=7u","nmos level=6 vto=.7 kc=100u tox=20n nsub=1e16 ",2.5,opts(";cgso=.3n cgdo=.2n cgbo=.1n;cj=1m mj=.4;nc=1.2;nvth=1;ps=.1;lambda=.05;lambda0=.02 lambda1=.01;ld=.1u;sigma=.1;rd=20 rs=20")),
"m9":("m1 d g 0 b x w=5u l=1u ad=5p as=5p pd=7u ps=7u","nmos level=9 vto=.7 kp=100u tox=20n nsub=1e16 ",2.5,opts(";cgso=.3n cgdo=.2n cgbo=.1n;cj=1m mj=.4;delta=1;nfs=1e11;xj=.3u;theta=.1;eta=.1;kappa=.5;vmax=1e5;ld=.1u;rd=20 rs=20;xl=.1u xw=.1u")),
"b1":("m1 d g 0 b x w=5u l=1u ad=5p as=5p pd=7u ps=7u","nmos level=4 vfb=-.8 phi=.7 k1=.6 muz=500 tox=.02 vdd=5 ",2.5,opts(";xpart=0;xpart=1;xpart=.5;cgso=.3n cgdo=.2n cgbo=.1n;cj=1m mj=.4 pb=.7;cjsw=1n;dl=.1 dw=.1;eta=.05;u0=.05 u1=.05;n0=1;x2mz=10 mus=600;rsh=50")),
"b2":("m1 d g 0 b x w=5u l=1u ad=5p as=5p pd=7u ps=7u","nmos level=5 vfb=-.8 phi=.7 k1=.6 mu0=500 tox=.02 vdd=5 vgg=5 vbb=5 ",2.5,opts(";xpart=0;xpart=1;xpart=.5;cgso=.3n cgdo=.2n cgbo=.1n;cj=1m mj=.4 pb=.7;cjsw=1n;dl=.1 dw=.1;eta0=.05;ua0=.05 u10=.05;n0=1;ai0=1 bi0=10;rsh=50")),
"mesa":("z1 d g 0 x l=1u w=20u","nmf level=2 ",1.0,opts(";level=3;level=4;rd=20 rs=20;rg=20;ri=10 rf=10;eta=1.5;m=2;mc=2;gamma=2;beta=.1;delta=3;tm=.1;nd=2e23 d=.1u")),
"hfet":("z1 d g 0 x l=1u w=20u","nhfet level=5 ",1.0,opts(";level=6;rd=20 rs=20;rg=20;ri=10 rf=10;cds=20f;gatemod=1;delf=20;m=2;mc=2;di=.05u;level=6 cf=5f;level=6 p=2;level=6 eta1=2"))}
def one(job,step="0.5p"):
    dev,card,v,o=job; card=card+o if not "level=" in o else re.sub(r"level=\S+ (version=\S+ )?","",card)+o
    inst=""; 
    for k in ("nf=","geomod=","sca=","area=","pj="):
        for w in o.split():
            if w.startswith(k): card=card.replace(" "+w," ",1); inst+=" "+w
    dev2=dev if "nf=" not in inst else dev.replace("nf=2 ",""); body=f"vg s 0 pulse({-v/2} {v} 0.1n 0.05n 0.05n 0.4n 5n)\nrs s g 200\nvd t 0 pulse(0 {v} 0.3n 0.05n 0.05n 0.4n 5n)\nrd t d 500\nvb b 0 -0.1\nrb b 0 1k\n{dev2}{inst}\n.model x {card}\n"
    t=f"t\n{body}.options reltol=1e-6 vntol=1e-9 abstol=1e-14\n.tran 2p 1.2n 0 {step}\n.end\n"
    with tempfile.TemporaryDirectory(dir="/dev/shm") as d: A,s,_=run("o",t,d,"a"); N,sn,_=run("n",t,d,"n")
    say=" ".join(re.sub(r"^.*?: (warning|refused)",r"\1",l)[:170] for l in s.split("\n") if "refused" in l or "warning" in l)
    broke=[who for who,P in(("ours",A),("ngspice",N)) if P is None or P[2][-1][0]<1.19e-9]
    if broke: return o,None,say or " and ".join(broke)+(" does" if len(broke)==1 else " do")+" not come to the end"
    ta,tn=[np.array([x[0] for x in P[2]]) for P in(A,N)]; w=(0,"",0)
    for n in A[1][1:]:
        if n in N[1]:
            y,a=np.array([x[N[1].index(n)] for x in N[2]]),np.array([x[A[1].index(n)] for x in A[2]])
            if n[0]=="i": y,a=[np.concatenate([[0],np.cumsum(.5*(c[1:]+c[:-1])*np.diff(t))]) for c,t in((y,tn),(a,ta))]
            e=np.abs(a-np.interp(ta,tn,y)); swing=max(np.ptp(y),1e-18 if n[0]=="i" else 1e-3); k=e.argmax(); w=max(w,(e[k]/swing,n,ta[k]))
    return one(job,"0.1p") if w[0]>2e-3 and step=="0.5p" else (o,w,say)
WHY={**{("hfet",o):"one point at turn-off, where the capacitance jumps and the two grids of steps differ; gone a step later" for o in ("level=6","level=6 cf=5f","level=6 p=2","level=6 eta1=2","cds=20f")},("b3","version=3.1"):"ngspice's: it raises a short perimeter to the width for one transistor of each size alone",("q","area=2"):"ngspice's, mended in its head: a base-collector current by the area twice",
 ("vbic","aje=.5 ajc=.5 ajs=.5"):"ours, mended on model-charges: release 1.3's junction",("vbic","xrb=1 xrc=1 tnom=50"):"decided: ngspice's VBIC has 27 degrees whatever .options tnom says (M13)",
 ("hicum","hjei=2 hjci=1"):"ours: hjei is read under flcomp 3.0 alone",**{("hicum",o):"another release of the model: ngspice takes a card without flcomp for 2.1" for o in ("itss=1e-18 tsf=1n","msf=1.1 itss=1e-18","tnom=50")}}
def verdict(w,say):
    """The row's word, its number and its reason: over 2e-3 of the swing, at the fine step too, is apart."""
    if "refused" in say: return "refused","",say
    if w is None: return "not judged","",say
    return ("holds" if w[0]<=2e-3 else "apart"),f"{w[0]:.1e} at {w[1]}",say
if __name__=="__main__":
    families=list(F) if sys.argv[1]=="all" else sys.argv[1:]; print("family\toption\tverdict\tworst difference, a share of the swing\tsaid by ours, or why it is not judged")
    for f in families:
        dev,card,v,O=F[f]; jobs=[(dev,card,v,o) for o in O]
        with ThreadPoolExecutor(6) as x:
            for o,w,say in x.map(one,jobs): print("\t".join([f,o or "plain",*verdict(w,say or WHY.get((f,o),''))]),flush=True)
