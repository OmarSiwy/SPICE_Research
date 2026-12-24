* Two transistor cards of the SKY130 process design kit (sky130_fd_pr), typical corner, each the bin of one size with every parameter as a number:
* open_pdks 8afc8346a57fe1ab7934ba5a6056ea8b43078e71, libs.ref/sky130_fd_pr/spice/sky130_fd_pr__{nfet,pfet}_01v8__tt.pm3.spice, stress terms from
* libs.tech/ngspice/parameters/lod.spice, mismatch at zero. Checked against what ngspice 47 resolves of the kit (`showmod`, six digits).
* `ngate=1.0e+23` as the kit spells it: ngspice 47 reads `1e+23` as a hair more, takes it for a number per cubic metre and makes it 1e17.
*
* Copyright 2020 The SkyWater PDK Authors
*
* Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file except in compliance with the License.
* You may obtain a copy of the License at https://www.apache.org/licenses/LICENSE-2.0
* Changed from the original: the expressions are evaluated, and one bin of each file is kept.

* nfet_01v8__tt: w = 1 um, l = 0.15 um
.model sky130_nfet_01v8 nmos level=54 version=4.5
+ lintnoi=-1.0e-07
+ lmin=1.5e-07 lmax=1.8e-07 wmin=8.4e-07 wmax=1.0e-06 binunit=2.0 mobmod=0.0 capmod=2.0 igcmod=0.0 igbmod=0.0 geomod=0.0 diomod=1.0 rdsmod=0.0
+ rbodymod=1.0 rgatemod=0.0 permod=1.0 acnqsmod=0.0 trnqsmod=0.0 fnoimod=1.0 tnoimod=1.0 tempmod=0.0 toxe=4.148e-09 toxm=4.148e-09 dtox=0.0 epsrox=3.9
+ xj=1.5e-07 ngate=1.0e+23 ndep=1.7e+17 nsd=1.0e+20 rsh=1.0 rshg=0.1 wint=2.1859e-08 lint=1.1932e-08 vth0=0.4112311471 lvth0=1.313819688e-08
+ wvth0=1.700483939e-07 pvth0=-2.655067602e-14 k1=0.90707349 k2=-0.0920870075 lk2=-6.232401474e-09 wk2=-5.245945226e-08 pk2=8.190809038e-15 k3=2.0
+ k3b=0.54 w0=0.0 dvt0=0.0 dvt1=0.53 dvt2=-0.032 dvt0w=-3.58 dvt1w=1670600.0 dvt2w=0.068 dsub=0.4587284293 ldsub=-1.613967235e-11
+ wdsub=-9.88502213e-11 pdsub=1.543407815e-17 minv=0.0 voffl=5.8197729e-09 lpe0=1.0325e-07 lpeb=-7.082e-08 vbm=-3.0 dvtp0=0.0 dvtp1=0.0 phin=0.0
+ cdsc=0.0 cdscb=0.0 cdscd=0.002052 cit=0.0 voff=-0.20753 nfactor=-16.65995528 lnfactor=2.799967102e-06 wnfactor=1.073285287e-05
+ pnfactor=-1.675784716e-12 eta0=-0.0138306887 leta0=2.267848679e-09 weta0=1.388983239e-08 peta0=-2.16870287e-15 etab=-0.043998 u0=0.02657082505
+ lu0=-4.859343515e-11 wu0=-4.122094249e-10 pu0=6.436073076e-17 ua=-1.268375502e-09 lua=1.413288451e-17 wua=8.584361323e-17 pua=-1.34032784e-23
+ ub=8.366006974e-18 lub=-1.004350593e-24 wub=-5.776708883e-24 pub=9.019522181e-31 uc=1.487513236e-10 luc=-6.020810825e-18 wuc=8.040084801e-17
+ puc=-1.255346681e-23 ud=0.0 up=0.0 lp=1.0 eu=1.67 vtl=0.0 xn=3.0 vsat=255342.3676 lvsat=-0.01204510666 wvsat=-0.08495316084 pvsat=1.326424672e-08
+ a0=1.5 ags=1.25 a1=0.0 a2=0.42385546 b0=0.0 b1=0.0 keta=-0.7679508232 lketa=1.138154657e-07 wketa=5.402744889e-07 pketa=-8.43562976e-14 dwg=0.0
+ dwb=0.0 pclm=0.09659855716 lpclm=5.162081439e-09 wpclm=3.161606268e-08 ppclm=-4.936405563e-15 pdiblc1=0.35697215 pdiblc2=0.0084061121
+ pdiblcb=-0.10329577 drout=0.50332666 pscbe1=791419880.0 pscbe2=1.0e-12 pvag=0.0 delta=0.01 fprout=0.0 pdits=0.0 pditsl=0.0 pditsd=0.0 lambda=0.0
+ lc=5.0e-09 rdsw=65.968 rsw=0.0 rdw=0.0 rdswmin=0.0 rdwmin=0.0 rswmin=0.0 prwb=0.0 prwg=0.021507 wr=1.0 alpha0=-1.371808e-08 lalpha0=5.514423739e-15
+ alpha1=0.85 beta0=19.23203543 lbeta0=-8.044182041e-07 wbeta0=-4.002033251e-06 pbeta0=6.248614637e-13 agidl=0.0 bgidl=2300000000.0 cgidl=0.5
+ egidl=0.8 toxref=4.148e-09 dlcig=0.0 aigbacc=1.0 bigbacc=0.0 cigbacc=0.0 nigbacc=0.0 aigbinv=0.35 bigbinv=0.03 cigbinv=0.006 eigbinv=1.1 nigbinv=0.0
+ aigc=0.43 bigc=0.054 cigc=0.075 aigsd=0.43 bigsd=0.054 cigsd=0.075 nigc=0.0 poxedge=1.0 pigcd=1.0 ntox=1.0 vfbsdoff=0.0 dlc=9.87908e-09 dwc=0.0
+ xpart=0.0 cgso=2.449068e-10 cgdo=2.449068e-10 cgbo=1.0e-13 cgdl=0.0 cgsl=0.0 clc=1.0e-07 cle=0.6 cf=1.4067e-12 ckappas=0.6 vfbcv=-1.0 acde=0.4 moin=6.9
+ noff=3.4037 voffcv=-0.17287 xrcrg1=12.0 xrcrg2=1.0 rbpb=50.0 rbpd=50.0 rbps=50.0 rbdb=50.0 rbsb=50.0 gbmin=1.0e-12 ef=0.84 noia=2.5e+42 noib=0.0
+ noic=0.0 em=41000000.0 ntnoi=1.0 af=1.0 kf=0.0 tnoia=15000000.0 tnoib=9900000.0 rnoia=0.94 rnoib=0.26 xl=0.0 xw=0.0 dmcg=0.0 dmdg=0.0 dmcgt=0.0
+ xgw=0.0 xgl=0.0 ngcon=1.0 jss=0.00275 jsws=6.0e-10 ijthsfwd=0.1 ijthsrev=0.1 bvs=11.7 xjbvs=1.0 pbs=0.729 cjs=0.001339749237 mjs=0.44 pbsws=0.2
+ cjsws=3.67354204e-11 mjsws=0.0009 pbswgs=0.95578 cjswgs=2.38232788e-10 mjswgs=0.8 tnom=30.0 kt1=-0.7435506831 lkt1=7.847238336e-08
+ wkt1=4.002033251e-07 pkt1=-6.248614637e-14 kt2=-0.028878939 at=416835.6834 lat=-0.0556024023 wat=-0.2601321613 pat=4.061599514e-08 ute=-0.2727950088
+ lute=-1.633570076e-07 wute=-1.000508313e-06 pute=1.562153659e-13 ua1=-2.3847336e-11 ub1=7.0775317e-19 uc1=1.4718625e-10 kt1l=0.0 prt=0.0 tvoff=0.0
+ njs=1.2928 tpb=0.0012287 tcj=0.000792 tpbsw=0.0 tcjsw=1.0e-05 tpbswg=0.0 tcjswg=0.0 xtis=2.0 tvfbsdoff=0.0 ll=0.0 wl=0.0 lln=1.0 wln=1.0 lw=0.0 ww=0.0
+ lwn=1.0 wwn=1.0 lwl=0.0 wwl=0.0 llc=0.0 wlc=0.0 lwc=0.0 wwc=0.0 lwlc=0.0 wwlc=0.0 saref=1.04e-06 sbref=1.04e-06 kvth0=9.8e-09 lkvth0=0.0
+ wkvth0=2.0e-07 pkvth0=0.0 llodvth=0.0 wlodvth=1.0 wlod=0.0 stk2=0.0 lodk2=1.0 lodeta0=1.0 ku0=-2.7e-08 lku0=0.0 wku0=0.0 pku0=0.0 tku0=0.0 llodku0=0.0
+ wlodku0=1.0 kvsat=0.2 steta0=0.0
* pfet_01v8__tt: w = 2 um, l = 0.15 um
.model sky130_pfet_01v8 pmos level=54 version=4.5
+ lintnoi=-2.0e-07
+ lmin=1.5e-07 lmax=1.8e-07 wmin=1.68e-06 wmax=2.0e-06 tnom=30.0 toxm=4.23e-09 xj=1.5e-07 lln=1.0 lwn=1.0 wln=1.0 wwn=1.0 lint=-1.3994e-08 ll=0.0 lw=0.0
+ lwl=0.0 wint=7.3039e-09 wl=0.0 ww=0.0 wwl=0.0 xl=0.0 xw=0.0 mobmod=0.0 binunit=2.0 dwg=-5.722e-09 dwb=-1.7864e-08 igcmod=0.0 igbmod=0.0 rgatemod=0.0
+ rbodymod=1.0 trnqsmod=0.0 acnqsmod=0.0 fnoimod=1.0 tnoimod=1.0 permod=1.0 geomod=0.0 rdsmod=0.0 tempmod=0.0 vfbsdoff=0.0 lambda=0.0 vtl=0.0 lc=5.0e-09
+ xn=3.0 rnoia=0.69 rnoib=0.34 tnoia=25000000.0 tnoib=0.0 epsrox=3.9 toxe=4.23e-09 dtox=0.0 ndep=1.7e+17 nsd=1.0e+20 rshg=0.1 rsh=1.0
+ vth0=-1.05499365499774 lvth0=9.41548260727043e-09 wvth0=3.44952457091043e-07 pvth0=-7.17459716454515e-14 k1=-5.8336075143807
+ lk1=1.42914357964301e-06 wk1=8.5993882783679e-06 pk1=-1.78856956924118e-12 k2=2.57411961054937 lk2=-5.74678558389182e-07 wk2=-3.47000041420037e-06
+ pk2=7.21718446148706e-13 k3=-15.845 dvt0=4.4955 dvt1=0.294 dvt2=0.015 dvt0w=-4.9772 dvt1w=1147200.0 dvt2w=-0.00896 w0=0.0 k3b=2.0 phin=0.0 lpe0=0.0
+ lpeb=0.0 vbm=-3.0 dvtp0=0.0 dvtp1=0.0 vsat=185246.718400904 lvsat=-0.0183493707487674 wvsat=0.227306933480894 pvsat=-4.72771144808239e-08
+ ua=3.21091545248878e-09 lua=-1.13375944594503e-15 wua=-6.40090027629346e-15 pua=1.33131044666572e-21 ub=-3.40841716984992e-18
+ lub=1.13490847926194e-24 wub=6.55112348512614e-24 pub=-1.36255507142442e-30 uc=7.50245319750923e-13 luc=-1.03557618245515e-19
+ wuc=7.59078517914002e-19 puc=-1.57879222783897e-25 rdsw=547.88 prwb=-0.32348 prwg=0.1376 wr=1.0 u0=0.0145039113545784 lu0=-2.27837778929605e-09
+ wu0=-1.07206834363035e-08 pu0=2.2297735065499e-15 a0=10.1659127171841 la0=-1.92909550478169e-06 wa0=-1.46366398828265e-05 pa0=3.04424545594931e-12
+ keta=2.45759646241143 lketa=-5.06180670437721e-07 wketa=-4.09205225439605e-06 pketa=8.51097764287326e-13 a1=0.0 a2=-1.27188959606533
+ la2=4.04280091424477e-07 ags=44.9043577558987 lags=-9.07958256093386e-06 wags=-7.27016269026832e-05 pags=1.51210659762353e-11 b0=0.0 b1=0.0 eu=1.67
+ rdswmin=0.0 rdw=0.0 rdwmin=0.0 rsw=0.0 rswmin=0.0 voff=0.677644819184748 lvoff=-2.13215258240437e-07 wvoff=-1.35392521391912e-06
+ pvoff=2.8160019739261e-13 nfactor=-4.66791149869223 lnfactor=1.4043952298516e-06 wnfactor=5.17520640263463e-06 pnfactor=-1.07638082927116e-12 up=0.0
+ ud=0.0 lp=1.0 tvfbsdoff=0.0 tvoff=0.0 cit=1.0e-05 cdsc=0.00013 cdscb=0.00078 cdscd=0.0 eta0=0.211640034146233 leta0=-6.16219861044704e-09
+ weta0=-1.22519793170433e-06 peta0=2.5482646741932e-13 etab=-1.634369859887 letab=3.23632636649601e-07 wetab=2.16635500942764e-06
+ petab=-4.50575845700837e-13 dsub=0.330151342033462 ldsub=-1.21559776360958e-08 wdsub=1.83259441128108e-08 pdsub=-3.81157646413499e-15 voffl=0.0
+ minv=0.0 pclm=-0.526166193498042 lpclm=2.40653724537832e-07 wpclm=3.41794306081267e-06 ppclm=-7.10891141332306e-13 pdiblc1=1.13779011954
+ lpdiblc1=-1.99042221796686e-07 pdiblc2=0.0253659711166133 lpdiblc2=-4.43830362710378e-09 pdiblcb=0.918160911621315 lpdiblcb=-1.91006685384185e-07
+ wpdiblcb=-1.53109217886553e-06 ppdiblcb=3.18448800097883e-13 drout=1.0 pscbe1=1484545605.91082 lpscbe1=-142.377271482178 wpscbe1=-1140.03691262814
+ ppscbe1=0.000237113997383701 pscbe2=1.12801103999521e-08 lpscbe2=-3.75034643727644e-16 wpscbe2=-1.47854457643429e-15 ppscbe2=3.07519529363411e-22
+ pvag=0.0 delta=0.01 alpha0=1.0e-10 alpha1=1.0e-10 beta0=18.161524987624 lbeta0=-1.99270661094992e-06 wbeta0=-5.65064860562293e-06
+ pbeta0=1.17526710218632e-12 fprout=0.0 pdits=0.0 pditsl=0.0 pditsd=0.0 agidl=5.36463543920016e-09 lagidl=-1.0530567880122e-15
+ wagidl=-8.23977334950025e-15 pagidl=1.71377397941586e-21 bgidl=1000000000.0 cgidl=300.0 egidl=0.1 aigbacc=0.43 bigbacc=0.054 cigbacc=0.075
+ nigbacc=1.0 aigbinv=0.35 bigbinv=0.03 cigbinv=0.006 eigbinv=1.1 nigbinv=3.0 aigc=0.43 bigc=0.054 cigc=0.075 nigc=1.0 aigsd=0.43 bigsd=0.054
+ cigsd=0.075 dlcig=0.0 poxedge=1.0 pigcd=1.0 ntox=1.0 toxref=4.23e-09 kt1=0.0650646293333352 lkt1=-1.37909486125781e-07 kt2=-0.133588549333332
+ lkt2=2.41859871874132e-09 at=731816.038326358 lat=-0.137999837983423 wat=-0.817537936336597 pat=1.70038080302776e-07 ute=-0.819546972000001
+ lute=1.08059535612336e-07 ua1=1.04739583685367e-09 lua1=-1.89846420755521e-16 wua1=-1.81763645863678e-15 pua1=3.78046571758947e-22
+ ub1=-9.47109584890814e-21 lub1=8.36467618834228e-26 wub1=9.04833528818852e-25 pub1=-1.88194515991975e-31 uc1=-3.40950474866667e-11
+ luc1=7.21624713125683e-18 wuc1=1.23259516440783e-32 puc1=5.87747175411144e-39 kt1l=0.0 prt=0.0 xrcrg1=12.0 xrcrg2=1.0 rbpb=50.0 rbpd=50.0 rbps=50.0
+ rbdb=50.0 rbsb=50.0 gbmin=1.0e-12 noia=1.5e+42 noib=0.0 noic=0.0 em=41000000.0 af=1.0 ef=1.0 kf=0.0 ntnoi=1.0 dmcg=0.0 dmcgt=0.0 dmdg=0.0 xgw=0.0
+ xgl=0.0 ngcon=1.0 diomod=1.0 njs=1.3632 jss=2.1483e-05 jsws=8.04e-10 xtis=5.2 bvs=12.69 xjbvs=1.0 ijthsrev=0.1 ijthsfwd=0.1 tpb=0.0020386
+ tpbsw=0.001246 tpbswg=0.0 tcj=0.0012407 tcjsw=0.00037357 tcjswg=2.0e-12 cgdo=5.248925e-11 cgso=5.248925e-11 cgbo=0.0 capmod=2.0 xpart=0.0
+ cgsl=9.54827175e-12 cgdl=9.54827175e-12 cf=1.2e-11 clc=1.0e-07 cle=0.6 dlc=-3.0e-09 dwc=0.0 vfbcv=-0.14469 acde=0.8 moin=18.13 noff=3.9 voffcv=-0.10701
+ ngate=1.0e+23 lwc=0.0 llc=0.0 lwlc=0.0 wlc=0.0 wwc=0.0 wwlc=0.0 ckappas=0.6 cjs=0.0007380194454 mjs=0.34629 pbs=0.6587 cjsws=9.888892e-11
+ mjsws=0.29781 pbsws=0.7418 cjswgs=2.39155046e-10 mjswgs=0.9274 pbswgs=1.4338 saref=1.04e-06 sbref=1.04e-06 wlod=0.0 kvth0=3.29e-08 lkvth0=0.0
+ wkvth0=2.0e-07 pkvth0=0.0 llodvth=0.0 wlodvth=1.0 stk2=0.0 lodk2=1.0 lodeta0=1.0 ku0=4.5e-08 lku0=0.0 wku0=2.5e-07 pku0=0.0 llodku0=0.0 wlodku0=1.0
+ kvsat=0.5 steta0=0.0 tku0=0.0
