* Two 5 V transistor cards of the SKY130 process design kit (sky130_fd_pr), typical corner, each the bin of one size with every parameter as a number:
* open_pdks 8afc8346a57fe1ab7934ba5a6056ea8b43078e71, libs.ref/sky130_fd_pr/spice/sky130_fd_pr__{nfet,pfet}_g5v0d10v5__tt.pm3.spice, stress terms from
* libs.tech/ngspice/parameters/lod.spice, mismatch at zero. Checked in ngspice 47 against the kit's own transistor, forward and reversed.
*
* Copyright 2020 The SkyWater PDK Authors
*
* Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file except in compliance with the License.
* You may obtain a copy of the License at https://www.apache.org/licenses/LICENSE-2.0
* Changed from the original: the expressions are evaluated, and one bin of each transistor is kept.

* w = 1 um, l = 0.5 um
.model sky130_nfet_g5v0d10v5 nmos level=54 version=4.5
+ tnom=30.0 toxm=1.16e-08 xj=1.5e-07 lln=1.0 lwn=1.0 wln=1.0 wwn=1.0 lint=7.6507e-08 ll=0.0 lw=0.0 lwl=0.0 wint=2.1346e-08 wl=0.0 ww=0.0 wwl=0.0
+ xl=0.0 xw=0.0 mobmod=0.0 binunit=2.0 dwg=-4.1292e-09 dwb=-1.6944e-09 igcmod=0.0 igbmod=0.0 rgatemod=0.0 rbodymod=1.0 trnqsmod=0.0 acnqsmod=0.0
+ fnoimod=1.0 tnoimod=1.0 permod=1.0 geomod=0.0 rdsmod=0.0 tempmod=0.0 lintnoi=0.0 vfbsdoff=0.0 lambda=0.0 vtl=0.0 lc=5e-09 xn=3.0 rnoia=0.794
+ rnoib=0.38 tnoia=7500000.0 tnoib=7200000.0 epsrox=3.9 toxe=1.16e-08 dtox=0.0 ndep=1.7e+17 nsd=1e+20 rshg=0.1 rsh=1.0 vth0=0.859982344799839
+ lvth0=-1.3134390744702e-08 wvth0=2.0234443817324e-08 pvth0=-9.04451310413095e-15 k1=0.88325 k2=0.0235275055354845 lk2=-1.93859774982641e-08
+ wk2=-2.96148996137889e-08 pk2=1.3237445518769e-14 k3=-0.884 dvt0=0.0 dvt1=0.53 dvt2=-0.19251 dvt0w=0.16 dvt1w=6909100.0 dvt2w=-0.036016 w0=0.0
+ k3b=0.43 phin=0.0 lpe0=2.5e-08 lpeb=-2.182e-07 vbm=-3.0 dvtp0=0.0 dvtp1=0.0 vsat=96358.1329724207 lvsat=0.00325770862698954
+ wvsat=-0.0268527528094429 pvsat=1.20028045672816e-08 ua=-1.01298124906295e-10 lua=-1.91423878102345e-17 wua=-5.63388877807578e-17
+ pua=2.51826940935698e-23 ub=-3.61931914548622e-19 lub=1.13223874307643e-24 wub=1.50402911340747e-24 pub=-6.72279957285548e-31
+ uc=-9.65165360983478e-11 luc=6.9656302938456e-17 wuc=1.92285305576992e-16 puc=-8.59488395986373e-23 rdsw=724.62 prwb=0.05626 prwg=0.048 wr=1.0
+ u0=0.038996373468258 lu0=2.32686453021719e-09 wu0=6.46824493509839e-10 pu0=-2.89121493055981e-16 a0=1.1222 keta=-0.01066 a1=0.0 a2=0.65972622
+ ags=0.16025 b0=3.2933e-08 b1=0.0 eu=1.67 rdswmin=0.0 rdw=0.0 rdwmin=0.0 rsw=0.0 rswmin=0.0 voff=-0.20613 nfactor=1.23750544093995
+ lnfactor=-1.07082398183983e-07 wnfactor=-3.96653188131988e-07 pnfactor=1.77298421950364e-13 up=0.0 ud=0.0 lp=1.0 tvfbsdoff=0.0 tvoff=0.0
+ cit=-0.0008 cdsc=0.0 cdscb=0.0 cdscd=0.0 eta0=0.032 etab=-0.01932 dsub=0.504 voffl=-4.2579486e-07 minv=0.0 pclm=3.35211025
+ lpclm=-7.17327714406501e-07 pdiblc1=0.21098 pdiblc2=0.0002 pdiblcb=-0.26831 drout=0.36075 pscbe1=937310000.0 pscbe2=1.68e-06 pvag=1.99
+ delta=0.0246 alpha0=3.774603088e-05 lalpha0=-8.0774978089277e-12 alpha1=0.0 beta0=36.96 fprout=10.125 pdits=0.0 pditsl=0.0 pditsd=0.0
+ agidl=5.06e-11 bgidl=1058000000.0 cgidl=4000.0 egidl=0.8 aigbacc=1.0 bigbacc=0.0 cigbacc=0.0 nigbacc=1.0 aigbinv=0.35 bigbinv=0.03 cigbinv=0.006
+ eigbinv=1.1 nigbinv=3.0 aigc=0.43 bigc=0.054 cigc=0.075 nigc=1.0 aigsd=0.43 bigsd=0.054 cigsd=0.075 dlcig=0.0 poxedge=1.0 pigcd=1.0 ntox=1.0
+ toxref=1.16e-08 kt1=-0.4401272 lkt1=3.10195768392003e-08 kt2=-0.019151 at=-58287.0162196074 lat=0.0432177426319374 wat=0.0842682291799074
+ pat=-3.766671868821e-08 ute=-0.265785501988187 lute=-4.61877114208307e-07 wute=-1.50838581183703e-06 pute=6.74227340489789e-13
+ ua1=-1.43283002200001e-09 lua1=1.53965669641369e-15 ub1=1.82105969641511e-17 lub1=-8.94499307781804e-24 wub1=-1.92963014221591e-23
+ pub1=8.62517658748523e-30 uc1=-5.9821e-11 kt1l=0.0 prt=0.0 xrcrg1=12.0 xrcrg2=1.0 rbpb=50.0 rbpd=50.0 rbps=50.0 rbdb=50.0 rbsb=50.0 gbmin=1e-12
+ noia=2.6e+41 noib=0.0 noic=0.0 em=41000000.0 af=1.0 ef=0.89 kf=0.0 ntnoi=1.0 dmcg=0.0 dmcgt=0.0 dmdg=0.0 xgw=0.0 xgl=0.0 ngcon=1.0 diomod=1.0
+ njs=1.0773 jss=0.000375 jsws=5.84e-11 xtis=0.76 bvs=12.636 xjbvs=1.0 ijthsrev=0.1 ijthsfwd=0.1 tpb=0.001344 tpbsw=0.00099005 tpbswg=0.0
+ tcj=0.00067434 tcjsw=0.0002493 tcjswg=0.0 cgdo=2.75467857e-10 cgso=2.75467857e-10 cgbo=0.0 capmod=2.0 xpart=0.0 cgsl=4.49025e-11 cgdl=4.49025e-11
+ cf=0.0 clc=1e-07 cle=0.6 dlc=6.5995e-08 dwc=0.0 vfbcv=-1.0 acde=0.4176 moin=15.0 noff=4.0 voffcv=-0.4104 ngate=1.0e+23 lwc=0.0 llc=0.0 lwlc=0.0
+ wlc=0.0 wwc=0.0 wwlc=0.0 ckappas=0.6 cjs=0.00084698656 mjs=0.295 pbs=0.72468 cjsws=8.64309376e-11 mjsws=0.037586 pbsws=0.29067 cjswgs=5.47776e-11
+ mjswgs=0.78692 pbswgs=0.54958 saref=1.81e-06 sbref=1.81e-06 wlod=0.0 kvth0=1.1e-08 lkvth0=0.0 wkvth0=6.5e-07 pkvth0=0.0 llodvth=0.0 wlodvth=1.0
+ stk2=0.0 lodk2=1.0 lodeta0=1.0 ku0=-4.5e-08 lku0=0.0 wku0=2e-07 pku0=0.0 llodku0=0.0 wlodku0=1.0 kvsat=0.3 steta0=0.0 tku0=0.0

* w = 1 um, l = 0.5 um
.model sky130_pfet_g5v0d10v5 pmos level=54 version=4.5
+ tnom=30.0 toxm=1.175e-08 xj=1.5e-07 lln=1.0 lwn=1.0 wln=1.0 wwn=1.0 lint=4.5375e-08 ll=0.0 lw=0.0 lwl=0.0 wint=1.2277e-08 wl=0.0 ww=0.0 wwl=0.0
+ xl=0.0 xw=0.0 mobmod=0.0 binunit=2.0 dwg=-4.7338e-09 dwb=0.0 igcmod=0.0 igbmod=0.0 rgatemod=0.0 rbodymod=1.0 trnqsmod=0.0 acnqsmod=0.0 fnoimod=1.0
+ tnoimod=1.0 permod=1.0 geomod=0.0 rdsmod=0.0 tempmod=0.0 lintnoi=0.0 vfbsdoff=0.0 lambda=0.0 vtl=0.0 lc=5e-09 xn=3.0 rnoia=0.577 rnoib=0.37
+ tnoia=1.5 tnoib=3.5 epsrox=3.9 toxe=1.175e-08 dtox=0.0 ndep=1.7e+17 nsd=1e+20 rshg=0.1 rsh=1.0 vth0=-0.840657815464368 lvth0=-3.83886830247707e-08
+ wvth0=5.41502971168777e-08 pvth0=-2.757603880677e-14 k1=0.529206660873701 lk1=4.99794954500678e-08 wk1=3.66711353386794e-07
+ pk1=-1.86747756712225e-13 k2=-0.00411231214659974 lk2=1.4434309896406e-08 wk2=-6.22977210412471e-08 pk2=3.17251144402551e-14 k3=-2.2405 dvt0=4.657
+ dvt1=0.34864 dvt2=-0.030206 dvt0w=-2.2 dvt1w=1016300.0 dvt2w=0.0 w0=0.0 k3b=-0.172 phin=0.0 lpe0=0.0 lpeb=0.0 vbm=-3.0 dvtp0=0.0 dvtp1=0.0
+ vsat=324236.512453956 lvsat=-0.128681828667177 wvsat=-0.419551714670178 pvsat=2.13656710695788e-07 ua=-5.19344031931497e-09
+ lua=3.25634897371115e-15 wua=5.90928546486223e-15 pua=-3.00930362298109e-21 ub=9.5181654609053e-18 lub=-4.41620859596602e-24
+ wub=-9.58927218109383e-24 pub=4.88333685822203e-30 uc=-1.72065167409975e-11 luc=7.35996956192797e-18 wuc=2.68541239805337e-17
+ puc=-1.36754626370868e-23 rdsw=788.47 prwb=0.053538 prwg=0.0 wr=1.0 u0=0.00694536733226694 lu0=3.99783283604309e-09 wu0=4.21500126422512e-09
+ pu0=-2.14648939380665e-15 a0=0.194539743947901 la0=3.29724227894531e-07 wa0=1.11568365818385e-06 pa0=-5.68161902930124e-13 keta=0.251095277846505
+ lketa=-1.54088497243332e-07 wketa=-4.66788330665864e-07 pketa=2.37711957391591e-13 a1=0.0 a2=0.5 ags=-5.61837645448228 lags=3.2289391094351e-06
+ wags=8.60571710911492e-06 pags=-4.38246143781678e-12 b0=0.0 b1=0.0 eu=1.67 rdswmin=0.0 rdw=0.0 rdwmin=0.0 rsw=0.0 rswmin=0.0
+ voff=-0.203861609677007 lvoff=6.30929892897659e-08 wvoff=2.53445678264156e-07 pvoff=-1.29067211656021e-13 nfactor=-0.141244938127194
+ lnfactor=9.31390209741275e-07 wnfactor=2.08176133538432e-06 pnfactor=-1.06013696004447e-12 up=0.0 ud=0.0 lp=1.0 tvfbsdoff=0.0 tvoff=0.0
+ cit=-2.992012755e-05 lcit=2.03293249548375e-11 wcit=5.88999925131373e-11 pcit=-2.99948211873152e-17 cdsc=0.0 cdscb=0.0 cdscd=0.0
+ eta0=0.62395555151589 leta0=-3.08644993109466e-07 weta0=-1.14429727454673e-06 peta0=5.82733387062922e-13 etab=0.08125553551469
+ letab=-4.13793814608559e-08 wetab=-3.55638154794323e-08 petab=1.81108730329009e-14 dsub=0.300894506263302 ldsub=-1.48064673095866e-08
+ wdsub=-5.38311769574418e-08 pdsub=2.74135268655772e-14 voffl=0.0 minv=0.0 pclm=-1.78215644629306 lpclm=1.46767318997474e-06
+ wpclm=4.64399452989518e-06 ppclm=-2.36495421434912e-12 pdiblc1=0.831833650779935 lpdiblc1=-2.20646918654682e-07 wpdiblc1=6.38200266877447e-07
+ ppdiblc1=-3.2500348590734e-13 pdiblc2=0.00966171079169956 lpdiblc2=-9.23630489222993e-10 wpdiblc2=2.12646984590136e-08
+ ppdiblc2=-1.08290476902527e-14 pdiblcb=-1.621805102 lpdiblcb=8.13172998193499e-07 wpdiblcb=2.35599970052549e-06 ppdiblcb=-1.19979284749261e-12
+ drout=-0.821654929325002 ldrout=7.45512279826257e-07 pscbe1=3992032757.91542 lpscbe1=-1860.55111225093 wpscbe1=-5406.035918431
+ ppscbe1=0.00275302379146099 pscbe2=-5.830437739442e-08 lpscbe2=3.71343319633584e-14 wpscbe2=1.06772234846028e-13 ppscbe2=-5.43737605953396e-20
+ pvag=0.0 delta=0.01 alpha0=-3.67097169415412e-05 lalpha0=3.37963359894799e-11 walpha0=1.67150301467285e-10 palpha0=-8.51212910222148e-17
+ alpha1=0.0 beta0=-5.64479187731126 lbeta0=2.74077677165207e-05 wbeta0=9.2761975168892e-05 pbeta0=-4.72390358547583e-11 fprout=0.0 pdits=0.0
+ pditsl=0.0 pditsd=0.0 agidl=2.36033469245627e-07 lagidl=-9.62652942133356e-14 wagidl=-4.62683001187699e-14 pagidl=2.35621318354836e-20
+ bgidl=3850669213.192 lbgidl=-1172.22689681802 wbgidl=-4231.37546214378 pbgidl=0.00215482795409672 cgidl=1276.299898 lcgidl=-0.000158020223056503
+ wcgidl=0.00235599970052549 pcgidl=-1.19979284749261e-09 egidl=-0.497156799849904 legidl=8.70998589223562e-07 wegidl=5.97168341013074e-06
+ pegidl=-3.04107977660908e-12 aigbacc=0.43 bigbacc=0.054 cigbacc=0.075 nigbacc=1.0 aigbinv=0.35 bigbinv=0.03 cigbinv=0.006 eigbinv=1.1 nigbinv=3.0
+ aigc=0.43 bigc=0.054 cigc=0.075 nigc=1.0 aigsd=0.43 bigsd=0.054 cigsd=0.075 dlcig=0.0 poxedge=1.0 pigcd=1.0 ntox=1.0 toxref=1.175e-08
+ kt1=-0.495809234699999 lkt1=-8.02938372290253e-08 wkt1=-3.53399955078825e-07 pkt1=1.79968927123891e-13 kt2=-0.019032 at=-1473.60203999997
+ lat=0.00584293183886997 wat=0.0471199940105098 pat=-2.39958569498521e-08 ute=-0.882306789812006 lute=-2.33691367288239e-07
+ wute=-9.28263882007044e-07 pute=4.72718381912087e-13 ua1=5.52e-10 ub1=-6.81138000000002e-19 lub1=-6.05224273500002e-25 uc1=-1.092e-10 kt1l=0.0
+ prt=0.0 xrcrg1=12.0 xrcrg2=1.0 rbpb=50.0 rbpd=50.0 rbps=50.0 rbdb=50.0 rbsb=50.0 gbmin=1e-12 noia=3e+40 noib=8.53e+24 noic=84000000.0
+ em=41000000.0 af=1.0 ef=0.88 kf=0.0 ntnoi=1.0 dmcg=0.0 dmcgt=0.0 dmdg=0.0 xgw=0.0 xgl=0.0 ngcon=1.0 diomod=1.0 njs=1.3632 jss=2.1483e-05
+ jsws=4.02e-12 xtis=10.0 bvs=12.69 xjbvs=1.0 ijthsrev=0.1 ijthsfwd=0.1 tpb=0.001671 tpbsw=0.0 tpbswg=0.0 tcj=0.00096 tcjsw=3e-05 tcjswg=0.0
+ cgdo=1.94170991e-10 cgso=1.94170991e-10 cgbo=0.0 capmod=2.0 xpart=0.0 cgsl=9.8259105e-12 cgdl=9.8259105e-12 cf=1.2e-11 clc=1e-07 cle=0.6
+ dlc=4.4983e-08 dwc=0.0 vfbcv=-0.1446893 acde=0.401 moin=15.773 noff=4.0 voffcv=0.0 ngate=1.0e+23 lwc=0.0 llc=0.0 lwlc=0.0 wlc=0.0 wwc=0.0 wwlc=0.0
+ ckappas=0.6 cjs=0.00077934735 mjs=0.33956 pbs=0.6587 cjsws=9.9605453e-11 mjsws=0.24676 pbsws=1.0 cjswgs=1.47314e-10 mjswgs=0.81 pbswgs=3.0
+ saref=1.81e-06 sbref=1.81e-06 wlod=0.0 kvth0=3.5e-08 lkvth0=0.0 wkvth0=6.5e-07 pkvth0=0.0 llodvth=0.0 wlodvth=1.0 stk2=0.0 lodk2=1.0 lodeta0=1.0
+ ku0=7e-08 lku0=0.0 wku0=0.0 pku0=0.0 llodku0=0.0 wlodku0=1.0 kvsat=0.4 steta0=0.0 tku0=0.0
