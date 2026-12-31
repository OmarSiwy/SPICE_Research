"""What may be drawn for the cards of the large transistor models: the tables behind transistor_cards.py.

A parameter with a default of its own is drawn within 30% of it, one without within a range real cards have (the manuals' defaults and
the kits' values), a switch over all its values. The length, width and product versions of a parameter are drawn at a hundredth of it
a micrometer. What only noise reads is left out, and so are the limits that ngspice checks a device against."""


def ranges(text):
    """`name low high` for every line's triples; a range over more than two decades of one sign is drawn by its logarithm."""
    words = text.split()
    return {name: (float(low), float(high)) for name, low, high in zip(words[::3], words[1::3], words[2::3])}


def around(text):
    """`name=value` within 30% of the value."""
    pairs = (word.split("=") for word in text.split())
    return {name: tuple(sorted((0.7 * float(value), 1.3 * float(value)))) for name, value in pairs}


def switches(text):
    """`name=value,value,...`"""
    return {name: [float(value) if "." in value else int(value) for value in values.split(",")] for name, values in (word.split("=") for word in text.split())}


BSIM4 = around("""
    toxref=3e-9 epsrox=3.9 cdsc=2.4e-4 nfactor=1 xj=1.5e-7 vsat=8e4 a0=1 a2=1 at=3.3e4 keta=-0.047 nsub=6e16 ndep=1.7e17 nsd=1e20 vbm=-3 xt=1.55e-7 k1=0.53 kt1=-0.11 kt2=0.022
    k2=-0.0186 k3=80 lpe0=1.74e-7 w0=2.5e-6 dvt0=2.2 dvt1=0.53 dvt2=-0.032 dvt1w=5.3e6 dvt2w=-0.032 drout=0.56 dsub=0.56 ua=6e-10 ua1=1e-9 ub=1e-18 ub1=-1e-18 uc=4.65e-11 uc1=5.6e-11 u0=0.05 ute=-1.5
    eu=1.67 ucs=1.67 ucste=-0.004775 lp=1e-8 voff=-0.08 delta=0.01 rdsw=200 rdw=100 rsw=100 prwg=1 eta0=0.08 etab=-0.07 pclm=1.3 pdiblc1=0.39 pdiblc2=0.0086 pscbe1=4.24e8 pscbe2=1e-5 wr=1
    bgidl=2.3e9 cgidl=0.5 egidl=0.8 bgisl=2.3e9 cgisl=0.5 egisl=0.8 aigbacc=0.0136 bigbacc=0.00171 cigbacc=0.075 aigbinv=0.0111 bigbinv=9.49e-4 cigbinv=0.006 nigc=1 nigbinv=3 nigbacc=1 ntox=1 eigbinv=1.1
    aigc=0.0136 bigc=0.00171 cigc=0.075 aigs=0.0136 bigs=0.00171 cigs=0.075 aigd=0.0136 bigd=0.00171 cigd=0.075 pigcd=1 poxedge=1 xrcrg1=12 xrcrg2=1 vtl=2e5 xn=3 lc=5e-9 saref=1e-6 sbref=1e-6 lodk2=1
    lodeta0=1 scref=1e-6 ijthsfwd=0.1 ijthsrev=0.1 ijthdfwd=0.1 ijthdrev=0.1 xjbvs=1 xjbvd=1 bvs=10 bvd=10 njts=20 njtssw=20 njtsswg=20 njtsd=20 njtsswd=20 njtsswgd=20 xtss=0.02 xtssws=0.02 xtsswgs=0.02
    xtsd=0.02 xtsswd=0.02 xtsswgd=0.02 vtss=10 vtssws=10 vtsswgs=10 vtsd=10 vtsswd=10 vtsswgd=10 gbmin=1e-12 rbdb=50 rbpb=50 rbsb=50 rbps=50 rbpd=50 rbps0=50 rbpd0=50 rbpbx0=100 rbpby0=100
    rbsbx0=100 rbsby0=100 rbdbx0=100 rbdby0=100 ckappas=0.6 ckappad=0.6 clc=1e-7 cle=0.6 vfbcv=-1 acde=1 moin=15 noff=1 rshg=0.1 jss=1e-4 jsd=1e-4 pbs=0.8 pbd=0.8 mjs=0.4 mjd=0.4 pbsws=0.8 pbswd=0.8
    mjsws=0.33 mjswd=0.33 pbswgs=0.8 pbswgd=0.8 mjswgs=0.33 mjswgd=0.33 cjs=5e-4 cjd=5e-4 cjsws=5e-10 cjswd=5e-10 cjswgs=3e-10 cjswgd=3e-10 njs=1 njd=1 xtis=3 xtid=3 lln=1 lwn=1 wln=1 wwn=1
    phig=4.05 epsrgate=11.7 easub=4.05 epsrsub=11.7 ni0sub=1.45e10 bg0sub=1.16 tbgasub=7.02e-4 tbgbsub=1108 eot=1.5e-9 ados=1 bdos=1 cf=1e-10 vth0=0.5 toxe=3e-9 toxp=2.5e-9 toxm=3e-9
""") | ranges("""
    dtox 0 5e-10  cdscb -1e-4 1e-4  cdscd 0 2e-4  cit 0 1e-3  ags 0 0.4  a1 0 0.05  ngate 1e19 5e20  gamma1 0.3 0.8  gamma2 0.05 0.3  vbx -2 -0.5  kt1l -1e-8 1e-8  k3b -5 5  lpeb -5e-8 5e-8
    dvtp0 1e-8 1e-6  dvtp1 0 0.2  dvtp2 0 1e-3  dvtp3 0 1  dvtp4 0 0.5  dvtp5 0 0.05  dvt0w 0 1  ud 0 1e14  ud1 -1e13 1e13  up 0 1e-2  tvoff -1e-3 1e-3  tnfactor -1e-2 1e-2  teta0 -1e-4 1e-4  tvoffcv -1e-3 1e-3
    voffl -2e-9 2e-9  voffcv -0.1 0.1  voffcvl -2e-9 2e-9  minv -0.3 0.3  minvcv -0.3 0.3  fprout 0 100  pdits 0 0.2  pditsd 0 1  pditsl 0 1e6  rdswmin 0 50  rdwmin 0 50  rswmin 0 50  prwb -0.1 0.1
    prt 0 50  pdiblcb -0.3 0  pvag 0 2  dwg -1e-8 1e-8  dwb -1e-8 1e-8  b0 0 1e-7  b1 0 1e-8  alpha0 0 1e-7  alpha1 0 1  beta0 10 30  phin 0 0.1  agidl 1e-10 1e-8  agisl 1e-10 1e-8
    fgidl 0.5 1.5  rgidl 0.5 1.5  kgidl 0 1  lambda 0 1e-6  vfbsdoff -0.1 0.1  tvfbsdoff -1e-3 1e-3  wlod 0 1e-7  ku0 -1e-8 1e-8  kvsat -0.3 0.3  kvth0 -1e-8 1e-8  tku0 -0.1 0.1  llodku0 0.5 1.5  wlodku0 0.5 1.5
    llodvth 0.5 1.5  wlodvth 0.5 1.5  stk2 -1e-9 1e-9  steta0 -1e-10 1e-10  web -1000 1000  wec -1000 1000  kvth0we -1e-3 1e-3  k2we -1e-4 1e-4  ku0we -1e-3 1e-3  jtss 1e-8 1e-5  jtsd 1e-8 1e-5
    jtssws 1e-13 1e-9  jtsswd 1e-13 1e-9  jtsswgs 1e-13 1e-9  jtsswgd 1e-13 1e-9  jtweff 0 1e-6  tnjts 0 0.05  tnjtssw 0 0.05  tnjtsswg 0 0.05  tnjtsd 0 0.05  tnjtsswd 0 0.05  tnjtsswgd 0 0.05
    cgsl 1e-11 3e-10  cgdl 1e-11 3e-10  cgso 1e-11 3e-10  cgdo 1e-11 3e-10  cgbo 1e-12 1e-10  xl -5e-9 5e-9  xw -5e-9 5e-9  dmcg 0 5e-8  dmci 0 5e-8  dmdg 0 5e-8  dmcgt 0 5e-8  xgw 0 1e-7  xgl 0 5e-9  dwj 0 1e-8
    tcj 0 2e-3  tpb 0 2e-3  tcjsw 0 2e-3  tpbsw 0 2e-3  tcjswg 0 2e-3  tpbswg 0 2e-3  rsh 1 20  jsws 1e-13 1e-10  jswd 1e-13 1e-10  jswgs 1e-13 1e-10  jswgd 1e-13 1e-10  lint -2e-9 5e-9  wint -2e-9 5e-9
    dlc 0 5e-9  dwc 0 5e-9  dlcig 0 5e-9  dlcigd 0 5e-9  lw -1e-15 1e-15  ll -1e-15 1e-15  lwl -1e-22 1e-22  ww -1e-15 1e-15  wl -1e-15 1e-15  wwl -1e-22 1e-22  llc -1e-15 1e-15  lwc -1e-15 1e-15  lwlc -1e-22 1e-22
    wlc -1e-15 1e-15  wwc -1e-15 1e-15  wwlc -1e-22 1e-22  tnom 15 60  leffeot 0.5 1.5  weffeot 5 15  tempeot 290 330  vddeot 0.8 1.5
""") | switches("""
    mobmod=0,1,2,3,4,5,6 capmod=0,1,2 cvchargemod=0,1 diomod=0,1,2 rdsmod=0,1 rbodymod=0,1,2 rgatemod=0,1,2,3 permod=0,1 geomod=0,1,2,3,4,5,6,7,8,9,10 mtrlmod=0,1 mtrlcompatmod=0,1 gidlmod=0,1
    igcmod=0,1,2 igbmod=0,1 tempmod=0,1,2,3 wpemod=0,1 ngcon=1,2 binunit=1,2 xpart=0,1
""")
BSIM4_ELEMENT = ranges("""
    l 6e-8 1e-6  w 2e-7 1e-5  ad 1e-14 1e-12  as 1e-14 1e-12  pd 5e-7 1e-5  ps 5e-7 1e-5  nrd 0.05 5  nrs 0.05 5  sa 1e-7 2e-6  sb 1e-7 2e-6  sd 1e-7 5e-7  sca 0 10  scb 0 0.01  scc 0 0.001  sc 5e-7 5e-6  delvto -0.05 0.05  mulu0 0.8 1.2
""") | switches("nf=1,2,3,4 rgeomod=0,1,2,3,4,5,6,7,8 m=2,3")
BSIM4_BINNED = """
    cdsc cdscb cdscd cit nfactor xj vsat a0 ags a1 a2 at keta ketac nsub ndep nsd ngate gamma1 gamma2 vbx vbm xt k1 kt1 kt1l kt2 k2 k3 k3b lpe0 lpeb dvtp0 dvtp1 dvtp2 dvtp3 dvtp4 dvtp5 w0 dvt0 dvt1 dvt2
    dvt0w dvt1w dvt2w drout dsub vth0 vtho eu ucs ua ua1 ub ub1 uc uc1 u0 ute ucste ud ud1 up lp voff tvoff tnfactor teta0 tvoffcv minv minvcv fprout pdits pditsd delta rdsw rdw rsw prwg prwb prt eta0
    etab pclm pdiblc1 pdiblc2 pdiblcb pscbe1 pscbe2 pvag wr dwg dwb b0 b1 alpha0 alpha1 phin agidl bgidl cgidl egidl fgidl kgidl rgidl agisl bgisl cgisl egisl fgisl kgisl rgisl aigc bigc cigc aigsd bigsd
    cigsd aigs bigs cigs aigd bigd cigd aigbacc bigbacc cigbacc aigbinv bigbinv cigbinv nigc nigbinv nigbacc ntox eigbinv pigcd poxedge xrcrg1 xrcrg2 lambda vtl xn vfbsdoff tvfbsdoff ku0 kvth0 kvth0we
    k2we ku0we beta0 vfb cgsl cgdl ckappas ckappad cf clc cle vfbcv acde moin noff voffcv
""".split()

BSIM3 = around("""
    tox=9e-9 toxm=9e-9 cdsc=2.4e-4 nfactor=1 xj=1.5e-7 vsat=8e4 a0=1 a2=1 at=3.3e4 keta=-0.047 nsub=6e16 nch=1.7e17 vbm=-3 xt=1.55e-7 k1=0.53 kt1=-0.11 kt2=0.022 k2=-0.0186 k3=80 nlx=1.74e-7
    w0=2.5e-6 dvt0=2.2 dvt1=0.53 dvt2=-0.032 dvt1w=5.3e6 dvt2w=-0.032 drout=0.56 dsub=0.56 ua=2.25e-9 ua1=4.31e-9 ub=5.87e-19 ub1=-7.61e-18 uc=-4.65e-11 uc1=-5.6e-11 u0=400 ute=-1.5 voff=-0.08
    delta=0.01 eta0=0.08 etab=-0.07 pclm=1.3 pdiblc1=0.39 pdiblc2=0.0086 pscbe1=4.24e8 pscbe2=1e-5 wr=1 beta0=30 ijth=0.1 elm=5 ckappa=0.6 clc=1e-7 cle=0.6 vfbcv=-1 acde=1 moin=15 noff=1 js=1e-4 pb=0.8
    mj=0.5 pbsw=0.8 mjsw=0.33 pbswg=0.8 mjswg=0.33 cj=5e-4 cjsw=5e-10 cjswg=3e-10 nj=1 xti=3 lln=1 lwn=1 wln=1 wwn=1 vth0=0.6 vfb=-0.9 cf=1e-10
""") | ranges("""
    cdscb -1e-4 1e-4  cdscd 0 2e-4  cit 0 1e-3  ags 0 0.4  a1 0 0.05  ngate 1e19 5e20  gamma1 0.3 0.8  gamma2 0.05 0.3  vbx -2 -0.5  kt1l -1e-8 1e-8  k3b -5 5  dvt0w 0 1  rdsw 50 2000  prwg -0.1 0.1  prwb -0.1 0.1
    prt 0 50  pdiblcb -0.3 0  pvag 0 2  dwg -1e-8 1e-8  dwb -1e-8 1e-8  b0 0 1e-7  b1 0 1e-8  alpha0 0 1e-6  alpha1 0 1  cgsl 1e-11 3e-10  cgdl 1e-11 3e-10  cgso 1e-11 3e-10  cgdo 1e-11 3e-10  cgbo 1e-12 1e-10
    voffcv -0.1 0.1  tcj 0 2e-3  tpb 0 2e-3  tcjsw 0 2e-3  tpbsw 0 2e-3  tcjswg 0 2e-3  tpbswg 0 2e-3  rsh 1 20  jsw 1e-13 1e-10  lint -1e-8 5e-8  wint -1e-8 5e-8  xl -1e-8 1e-8  xw -1e-8 1e-8
    dlc 0 5e-8  dwc 0 5e-8  lw -1e-14 1e-14  ll -1e-14 1e-14  lwl -1e-21 1e-21  ww -1e-14 1e-14  wl -1e-14 1e-14  wwl -1e-21 1e-21  llc -1e-14 1e-14  lwc -1e-14 1e-14  lwlc -1e-21 1e-21  wlc -1e-14 1e-14
    wwc -1e-14 1e-14  wwlc -1e-21 1e-21  tnom 15 60
""") | switches("mobmod=1,2,3 capmod=0,1,2,3 binunit=1,2 xpart=0,0.5,1 paramchk=0,1")
BSIM3_ELEMENT = ranges("l 2.5e-7 1e-5  w 5e-7 2e-5  ad 1e-13 1e-11  as 1e-13 1e-11  pd 1e-6 2e-5  ps 1e-6 2e-5  nrd 0.05 5  nrs 0.05 5  delvto -0.05 0.05  mulu0 0.8 1.2") | switches("m=2,3")
# What 3.1 (`b3v1.c`) does not know; the reader leaves the same out (`since_3_2` in src/text/netlist/models.zig).
# With `capmod` 3, which it has not, and `alpha0`, whose current it takes from the source.
BSIM3_SINCE_3_2 = """capmod alpha0 acde alpha1 ijth lacde lalpha1 llc lmoin lnoff lvfb lvoffcv lwc lwlc moin noff pacde palpha1 pmoin pnoff pvfb pvoffcv tcj tcjsw tcjswg toxm tpb tpbsw tpbswg
    vfb voffcv wacde walpha1 wlc wmoin wnoff wvfb wvoffcv wwc wwlc xl xw delvto mulu0""".split()
BSIM3_BINNED = """
    cdsc cdscb cdscd cit nfactor xj vsat a0 ags a1 a2 at keta nsub nch ngate gamma1 gamma2 vbx vbm xt k1 kt1 kt1l kt2 k2 k3 k3b nlx w0 dvt0 dvt1 dvt2 dvt0w dvt1w dvt2w drout dsub vth0 vtho ua ua1 ub ub1
    uc uc1 u0 ute voff delta rdsw prwg prwb prt eta0 etab pclm pdiblc1 pdiblc2 pdiblcb pscbe1 pscbe2 pvag wr dwg dwb b0 b1 alpha0 alpha1 beta0 vfb elm cgsl cgdl ckappa cf clc cle vfbcv acde moin noff
    voffcv
""".split()

# What came after a version, which ngspice's code of it does not read.
BSIM4_LATER = {
    5: "ucs ucste bgisl cgisl egisl aigs bigs cigs aigd bigd cigd njtsd njtsswd njtsswgd phig epsrgate easub epsrsub ni0sub bg0sub tbgasub tbgbsub eot ados bdos dvtp2 dvtp3 dvtp4 dvtp5 tnfactor teta0 tvoffcv voffcvl minvcv agisl fgidl rgidl kgidl jtweff tnjtsd tnjtsswd tnjtsswgd dlcigd leffeot weffeot tempeot vddeot cvchargemod mtrlmod mtrlcompatmod gidlmod".split(),
    6: "dvtp2 dvtp3 dvtp4 dvtp5 tnfactor teta0 tvoffcv fgidl rgidl kgidl mtrlcompatmod gidlmod".split(),
    7: "".split(),
}

VBIC = around("""
    fc=0.7 pe=0.75 me=0.33 aje=-0.5 pc=0.7 mc=0.33 ajc=-0.5 ps=0.7 ms=0.33 ajs=-0.5 ncnp=2 nen=2 ncn=2 ea=1.12 eaie=1.12 eaic=1.12 eais=1.12 eane=1.12
    eanc=1.12 eans=1.12 eap=1.12 xis=3 xii=3 xin=3 art=0.1 nkf=0.5 isrr=1 hrcf=1 nbbe=1
""") | ranges("""
    nf 0.98 1.1  nr 0.98 1.1  nfp 0.98 1.1  ncip 0.98 1.1  nei 0.98 1.2  nci 0.98 1.2  avc1 0 3  is 1e-18 1e-14  ibei 1e-20 1e-16  iben 1e-17 1e-13  ibci 1e-20 1e-16  ibcn 1e-17 1e-13  isp 1e-19 1e-15  ibeip 1e-21 1e-17  ibenp 1e-19 1e-15  ibcip 1e-21 1e-17  ibcnp 1e-19 1e-15  vef 10 200  ver 1 20
    ikf 1e-3 1  ikr 1e-4 0.2  ikp 1e-5 1e-2  rcx 0.5 100  rci 0.5 200  vo 0.5 10  gamm 1e-13 1e-9  rbx 0.5 100  rbi 0.5 300  re 0.1 10  rs 0.5 100  rbp 0.5 100  cbeo 1e-16 1e-13  cje 1e-15 1e-12  cbco 1e-16 1e-13
    cjc 1e-15 1e-12  qco 1e-15 1e-12  cjep 1e-15 1e-12  cjcp 1e-15 1e-12  ccso 1e-16 1e-13  avc2 15 25  tf 1e-12 1e-9  qtf 0 0.1  xtf 0.1 30  vtf 0.5 10  itf 1e-3 1  tr 1e-11 1e-8  td 1e-12 1e-10  xre -1 2  xrbi -1 2
    xrci -1 2  xrs -1 2  xvo -1 2  tnf -1e-3 1e-3  tavc -5e-3 5e-3  vrt 0 5  xikf -1 1  xrcx -1 2  xrbx -1 2  xrbp -1 2  xisr -1 1  dear -0.05 0.05  wbe 0 1  wsp 0 1  vbbe 4 7  ibbe 1e-7 1e-5  tvbbe1 -1e-3 1e-3
    tvbbe2 -1e-5 1e-5  tnbbe -1e-3 1e-3  ebbe 0 1e-3  tnom 15 60
""") | switches("qbm=0,1")
VBIC_ELEMENT = ranges("area 0.3 10") | switches("m=2,3")

B3SOI = around("""
    tox=1e-08 cdsc=0.00024 nfactor=1 vsat=80000 a0=1 a2=1 at=33000 keta=-0.6 nsub=6e+16 nch=1.7e+17 vbm=-3 xt=1.55e-07 k1=0.53 kt1=-0.11 kt2=0.022 k2=-0.0186 w0=2.5e-06 dvt0=2.2 dvt1=0.53 dvt2=-0.032
    dvt1w=5.3e+06 dvt2w=-0.032 drout=0.56 ua=2.25e-09 ua1=4.31e-09 ub=5.87e-19 ub1=-7.61e-18 ute=-1.5 voff=-0.08 delta=0.01 rdsw=100 eta0=0.08 etab=-0.07 pclm=1.3 pdiblc1=0.39 pdiblc2=0.0086 wr=1 alpha1=1
    beta0=30 ckappa=0.6 clc=1e-08 tbox=3e-07 tsi=1e-07 kb1=1 kb3=1 delp=0.02 adice0=1 abp=1 mxc=-0.9 dii=-1 ngidl=1.2 ndiode=1 ntun=10 isbjt=1e-06 isrec=1e-05 xbjt=2 xdif=2 xrec=20 edl=2e-06 tt=1e-12
    asd=0.3 pbswg=0.7 mjswg=0.5 cjswg=1e-10 lln=1 lwn=1 wln=1 wwn=1
""") | ranges("""
    cdscb -0.0001 0.0001  cdscd 0 0.0002  cit 0 0.001  ags 0 0.4  a1 0 0.05  ngate 1e+19 5e+20  kt1l -1e-08 1e-08  k3 56 104  k3b -5 5  dvt0w 0 1  prwg -0.1 0.1  prwb -0.1 0.1  prt 0 50  pdiblcb -0.3 0
    pvag 0 2  dwg -1e-08 1e-08  dwb -1e-08 1e-08  b0 0 1e-07  b1 0 1e-08  alpha0 0 1e-06  cgsl 1e-11 3e-10  cgdl 1e-11 3e-10  cle 0.42 0.78  dvbd0 0 0.1  dvbd1 0 1  vbsa -0.1 0.1  rbody 0 1  rbsh 0 1  aii
    0 1  bii 0 1  cii 0 1  agidl 1e-10 1e-08  bgidl 1.61e+09 2.99e+09  isdif 1e-09 1e-06  istun 1e-09 1e-05  xtun 0 3  kbjt1 0 1e-09  cgeo 0 1e-10  rsh 1 20  csdesw 0 1e-11  lint -1e-08 5e-08  wint -1e-08
    5e-08  gamma1 0.3 0.8  gamma2 0.05 0.3  vbx -2 -0.5  dsub 0.392 0.728  vth0 0.42 0.78  uc -6.045e-11 -3.255e-11  uc1 -7.28e-11 -3.92e-11  u0 280 520  cf 7e-11 1.3e-10  dwc 0 5e-08  dlc 0 5e-08  xj
    5e-08 1.5e-07  vsdth -1 1  vsdfb -1.5 0  csdmin 1e-06 0.0001  tnom 15 60  cgso 1e-11 3e-10  cgdo 1e-11 3e-10
""") | switches("mobmod=1,2,3 binunit=1,2 capmod=2,3 xpart=0,1")
B3SOI_BINNED = """
    cdsc cdscb cdscd cit nfactor vsat a0 ags a1 a2 keta nsub nch ngate k1 k2 k3 k3b w0 dvt0 dvt1 dvt2 dvt0w dvt1w dvt2w drout dsub vth0 ua ub uc u0 voff delta rdsw prwg prwb eta0 etab pclm pdiblc1 pdiblc2
    pdiblcb pvag wr dwg dwb b0 b1 alpha0 alpha1 beta0 kb1 kb3 dvbd0 dvbd1 delp vbsa adice0 abp mxc aii bii cii dii ngidl agidl bgidl ndiode ntun isbjt isdif isrec istun edl kbjt1 vsdth vsdfb
""".split()

BSIMSOI = around("""
    tox=1e-08 leffeot=1 weffeot=10 tempeot=300.15 ados=1 bdos=1 epsrgate=11.7 phig=4.05 easub=4.05 eot=1e-08 epsrox=3.9 epsrsub=11.7 ni0sub=1.45e+10 bg0sub=1.16 tbgasub=0.000702 tbgbsub=1108 cdsc=0.00024
    nfactor=1 vsat=80000 a0=1 a2=1 at=33000 keta=-0.6 nsub=6e+16 nch=1.7e+17 nsd=1e+20 vbm=-3 xt=1.55e-07 k1=0.53 kt1=-0.11 kt2=0.022 k2=-0.0186 lpe0=1.74e-07 w0=2.5e-06 dvt0=2.2 dvt1=0.53 dvt2=-0.032
    dvt1w=5.3e+06 dvt2w=-0.032 drout=0.56 vfb=-1 ua=2.25e-09 ua1=4.31e-09 ub=5.87e-19 ub1=-7.61e-18 ute=-1.5 ucste=-0.004775 voff=-0.08 delta=0.01 rdsw=100 rsw=50 rdw=50 eta0=0.08 etab=-0.07 pclm=1.3
    pdiblc1=0.39 pdiblc2=0.0086 wr=1 ckappa=0.6 clc=1e-08 tbox=3e-07 tsi=1e-07 etsi=1e-07 egidl=1.2 bgidl=2.3e+09 cgidl=0.5 rgidl=1 ndiode=1 xbjt=1 xrec=1 tt=1e-12 asd=0.3 pbswg=0.7 mjswg=0.5 cjswg=1e-10
    lwn=1 wwn=1 vbs0fd=0.5 nofffd=1 k1b=1 moinfd=1000 rhalo=1e+15 ntox=1 toxref=2.5e-09 ebg=1.2 vevb=0.075 alphagb1=0.35 betagb1=0.03 vgb1=300 vecb=0.026 alphagb2=0.43 betagb2=0.05 vgb2=17 aigbcp2=0.043
    bigbcp2=0.0054 cigbcp2=0.0075 voxh=5 deltavox=0.005 nigc=1 pigcd=1 poxedge=1 xrcrg1=12 xrcrg2=1 rshg=0.1 gbmin=1e-12 rbdb=50 rbsb=50 frbody=1 pdits=1e-20 saref=1e-06 sbref=1e-06 lodk2=1 lodeta0=1
    beta2=0.1 vdsatii0=0.9 sii0=0.5 sii1=0.1 mbjtii=0.4 esatii=1e+07 ntun=10 nrecf0=2 nrecr0=10 isbjt=1e-06 isrec=1e-05 ln=2e-06 nbjt=1 lbjt0=2e-07 ldif0=1 vabjt=10 ndif=-1 fbody=1 acde=1 moin=15 noff=1
    kb1=1 rgisl=1 ndioded=1 xrecd=1 toxqm=1e-08 ntund=10 nrecf0d=2 nrecr0d=10
""") | ranges("""
    dtoxcv 0 1e-09  cdscb -0.0001 0.0001  cdscd 0 0.0002  cit 0 0.001  ags 0 0.4  a1 0 0.05  ngate 1e+19 5e+20  kt1l -1e-08 1e-08  k3 56 104  k3b -5 5  lpeb -5e-08 5e-08  dvt0w 0 1  ud 0 1e+14  ud1 -1e+13
    1e+13  rswmin 0 20  rdwmin 0 20  prwg -0.1 0.1  prwb -0.1 0.1  prt 0 50  pdiblcb -0.3 0  pvag 0 2  dwg -1e-08 1e-08  dwb -1e-08 1e-08  b0 0 1e-07  b1 0 1e-08  alpha0 0 1e-06  cgsl 1e-11 3e-10  cgdl
    1e-11 3e-10  cle 0.42 0.78  rbody 0 1  rbsh 0 1  agidl 1e-10 1e-08  kgidl 0 1  fgidl 0.5 1.5  vsce 0 0.1  cdsbs 0 1e-05  minvcv -0.3 0.3  voffcv -0.1 0.1  xtun 0 3  cgeo 0 1e-10  rsh 1 20  csdesw 0
    1e-11  lint -1e-08 5e-08  llc -1e-14 1e-14  lwc -1e-14 1e-14  wint -1e-08 5e-08  wlc -1e-14 1e-14  wwc -1e-14 1e-14  vbs0pd 0 0.1  vbsa -0.1 0.1  vofffd -0.1 0.1  k2b 0 0.1  dk2b 0 0.1  dvbd0 0 0.1
    dvbd1 0 1  xgw 0 1e-07  xgl 0 5e-09  dvtp0 1e-08 1e-06  dvtp1 0 0.2  dvtp2 0 0.001  dvtp3 0 1  dvtp4 0 0.5  minv -0.3 0.3  fprout 0 100  pditsd 0 1  pditsl 0 1e+06  wlod 0 1e-07  ku0 -1e-08 1e-08
    kvsat -0.3 0.3  kvth0 -1e-08 1e-08  tku0 -0.1 0.1  llodku0 0.5 1.5  wlodku0 0.5 1.5  llodvth 0.5 1.5  wlodvth 0.5 1.5  stk2 -1e-09 1e-09  steta0 -1e-10 1e-10  k1w1 0 1e-08  k1w2 0 1e-08  ketas 0 0.1
    dwbc 0 1e-08  beta0 0 0.1  beta1 0 0.1  tii -1 0  tvbci 0 0.001  lii 0 1e-08  sii2 0 0.1  siid 0 0.1  fbjtii 0 0.01  ebjtii 0 1  cbjtii 0 1  vbci 0.5 2  abjtii 0 0.5  isdif 1e-09 1e-06  istun 1e-09
    1e-05  vrec0 0 1  vtun0 0 1  aely 0 1e-07  ahli 0 1  ntrecf 0 1  ntrecr 0 1  dlcb 0 1e-08  tcjswg 0 0.002  tpbswg 0 0.002  toxp 1.75e-09 3.25e-09  vddeot 0.8 1.5  toxm 6.3e-09 1.17e-08  gamma1 0.3 0.8
    gamma2 0.05 0.3  vbx -2 -0.5  dsub 0.392 0.728  vth0 0.42 0.78  uc -6.045e-11 -3.255e-11  uc1 -7.28e-11 -3.92e-11  u0 280 520  eu 1.169 2.171  ucs 1.169 2.171  cf 7e-11 1.3e-10  dwc 0 5e-08  dlc 0
    5e-08  xj 5e-08 1.5e-07  egisl 0.56 1.04  agisl 1e-10 1e-08  bgisl 1.61e+09 2.99e+09  cgisl 0.35 0.65  kgisl 0 1  fgisl 0.5 1.5  xtund 0 3  vsdth -1 1  vsdfb -1.5 0  csdmin 1e-06 0.0001  tnom 15 60
    cgso 1e-11 3e-10  cgdo 1e-11 3e-10  pbswgd 0.56 1.04  mjswgd 0.231 0.429  cjswgd 2.1e-10 3.9e-10  aigc 0.00952 0.01768  bigc 0.001197 0.002223  cigc 0.0525 0.0975  dlcig 0 5e-09  vrec0d 0 1  vtun0d 0
    1  ahlid 0 1  tcjswgd 0 0.002  tpbswgd 0 0.002
""") | switches("mobmod=1,2,3 binunit=1,2 capmod=2,3 vgstcvmod=0,1 ngcon=1,2 gidlmod=0,1 iiimod=0,1 fdmod=0,1 xpart=0,1 soimod=0,1,2,3 igmod=0 igbmod=0,1 igcmod=0,1 rgatemod=0,1 rdsmod=0,1 rbodymod=0,1")
BSIMSOI_BINNED = """
    cdsc cdscb cdscd cit nfactor vsat a0 ags a1 a2 at keta nsub nch nsd ngate k1 kt1 kt1l kt2 k2 k3 k3b lpe0 lpeb w0 dvt0 dvt1 dvt2 dvt0w dvt1w dvt2w drout dsub vth0 vfb ua ua1 ub ub1 uc uc1 u0 ute ud ud1
    eu ucs ucste voff delta rdsw rsw rdw prwg prwb prt eta0 etab pclm pdiblc1 pdiblc2 pdiblcb pvag wr dwg dwb b0 b1 alpha0 cgsl cgdl ckappa xj egidl agidl bgidl cgidl rgidl kgidl fgidl egisl agisl bgisl
    cgisl rgisl kgisl fgisl minvcv voffcv ndiode ndioded xbjt xdif xrec xtun xdifd xrecd xtund vsdth vsdfb alphagb1 betagb1 alphagb2 betagb2 aigbcp2 bigbcp2 cigbcp2 aigc bigc cigc aigsd bigsd cigsd nigc
    pigcd poxedge xrcrg1 xrcrg2 dvtp0 dvtp1 dvtp2 dvtp3 dvtp4 minv fprout pdits pditsd ku0 kvth0 k1w1 k1w2 ketas beta0 beta1 beta2 vdsatii0 lii sii0 sii1 sii2 siid fbjtii ebjtii cbjtii vbci abjtii mbjtii
    esatii ntun ntund nrecf0 nrecf0d nrecr0 nrecr0d isbjt idbjt isdif iddif isrec idrec istun idtun vrec0 vrec0d vtun0 vtun0d nbjt lbjt0 vabjt aely ahli ahlid ndif ntrecf ntrecr acde moin noff kb1 ngidl
""".split()
SOI_ELEMENT = ranges("l 1e-7 2e-6  w 5e-7 1e-5  ad 1e-14 1e-12  as 1e-14 1e-12  pd 5e-7 1e-5  ps 5e-7 1e-5  nrd 0.05 5  nrs 0.05 5") | switches("m=2,3")
