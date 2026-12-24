* Two radio transistor cards of the SKY130 process design kit (sky130_fd_pr), typical corner, each the bin of one size with every parameter as a number:
* open_pdks 8afc8346a57fe1ab7934ba5a6056ea8b43078e71, libs.ref/sky130_fd_pr/spice/sky130_fd_pr__rf_{nfet,pfet}_01v8_b.pm3.spice, mismatch at zero.
* Their gate has two nodes inside (`rgatemod = 3`), their ends a resistance by bias (`rdsmod = 1`), the p leaks at its drain (`agidl`).
*
* Copyright 2020 The SkyWater PDK Authors
*
* Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file except in compliance with the License.
* You may obtain a copy of the License at https://www.apache.org/licenses/LICENSE-2.0
* Changed from the original: the expressions are evaluated, and one bin of each file is kept.

* w = 1.65 um, l = 0.15 um
.model sky130_rf_nfet_01v8 nmos level=54 version=4.8.2
+ lmin=1.45e-07 lmax=1.55e-07 wmin=1.645e-06 wmax=1.655e-06 tnom=30.0 toxm=4.148e-09 xj=1.5e-07 lln=1.0 lwn=1.0 wln=1.0 wwn=1.0 lint=-2.939e-08 ll=0.0
+ lw=0.0 lwl=0.0 wint=9.181e-09 wl=0.0 ww=0.0 wwl=0.0 xl=0.0 xw=0.0 mobmod=0.0 binunit=2.0 dwg=0.0 dwb=0.0 igcmod=0.0 igbmod=0.0 rgatemod=3.0
+ rbodymod=1.0 trnqsmod=0.0 acnqsmod=0.0 fnoimod=1.0 tnoimod=0.0 permod=1.0 geomod=0.0 rdsmod=1.0 tempmod=0.0 lintnoi=-1.0e-07 vfbsdoff=0.0 lambda=0.0
+ vtl=200000.0 lc=5.0e-09 xn=3.0 rnoia=0.9 rnoib=0.36 tnoia=27000000.0 tnoib=9900000.0 epsrox=3.9 toxe=4.148e-09 dtox=0.0 ndep=3.1e+17 nsd=1.0e+20
+ rshg=49.2 rsh=1.0 vth0=0.613955 k1=0.5415 k2=-0.0643298 k3=3.0 dvt0=0.0 dvt1=0.53 dvt2=-0.032 dvt0w=-0.2864 dvt1w=1671000.0 dvt2w=-0.3571 w0=0.0
+ k3b=1.48 phin=0.0 lpe0=1.342e-07 lpeb=-7.224e-08 vbm=-3.0 dvtp0=0.0 dvtp1=0.0 vsat=165276.33 ua=-1.96e-09 ub=2.15e-18 uc=7.917e-11 rdsw=98.95
+ prwb=0.008 prwg=0.0 wr=1.0 u0=0.03678682 a0=1.471 keta=0.1378 a1=0.0 a2=0.4239 ags=0.5074 b0=-1.502e-07 b1=1.902e-09 eu=1.67 rdswmin=0.0 rdw=98.95
+ rdwmin=0.0 rsw=98.95 rswmin=0.0 voff=-0.206 nfactor=2.808 up=0.0 ud=0.0 lp=1.0 tvfbsdoff=0.0 tvoff=0.0 cit=0.0 cdsc=0.0 cdscb=0.0 cdscd=0.0
+ eta0=0.3121 etab=0.0001546 dsub=0.4657 voffl=5.82e-09 minv=0.0 pclm=0.1986 pdiblc1=0.2481 pdiblc2=0.0 pdiblcb=-1.0 drout=0.2457 pscbe1=329500000.0
+ pscbe2=2.0e-06 pvag=0.0 delta=0.03202 alpha0=1.21e-07 alpha1=0.8767 beta0=14.77 fprout=0.0 pdits=0.0 pditsl=0.0 pditsd=0.0 agidl=0.0
+ bgidl=2300000000.0 cgidl=0.5 egidl=0.8 aigbacc=1.0 bigbacc=0.0 cigbacc=0.0 nigbacc=0.0 aigbinv=0.35 bigbinv=0.03 cigbinv=0.006 eigbinv=1.1
+ nigbinv=0.0 aigc=0.43 bigc=0.054 cigc=0.075 nigc=0.0 aigsd=0.43 bigsd=0.054 cigsd=0.075 dlcig=0.0 poxedge=1.0 pigcd=1.0 ntox=1.0 toxref=4.148e-09
+ kt1=-0.29 kt2=-0.02437 at=59780.0 ute=-1.681 ua1=6.012e-10 ub1=-4.98e-19 uc1=1.09e-12 kt1l=0.0 prt=0.0 xrcrg1=10.0 xrcrg2=2.0 rbpb=900.0 rbpd=0.001
+ rbps=0.001 rbdb=100000.0 rbsb=100000.0 gbmin=1.0e-12 noia=2.5e+42 noib=0.0 noic=0.0 em=41000000.0 af=1.0 ef=0.84 kf=0.0 ntnoi=1.0 dmcg=0.0 dmcgt=0.0
+ dmdg=0.0 xgw=7.7e-07 ngcon=2.0 diomod=1.0 njs=1.293 jss=0.00275 jsws=6.0e-10 xtis=2.0 bvs=11.9 xjbvs=1.0 ijthsrev=0.1 ijthsfwd=0.1 tpb=0.001229
+ tpbsw=0.0 tpbswg=0.0 tcj=0.000792 tcjsw=1.0e-05 tcjswg=0.0 cgdo=3.5280077999999997e-10 cgso=3.702528e-10 cgbo=0.0 capmod=2.0 xpart=0.0
+ cgsl=9.642e-11 cgdl=5.7852e-11 cf=1.0e-11 clc=1.2e-08 cle=1.9 dlc=2.518508e-08 dwc=0.0 vfbcv=-1.0 acde=0.3801 moin=23.81 noff=1.0 voffcv=-0.06
+ ngate=1.0e+23 lwc=0.0 llc=0.0 lwlc=0.0 wlc=0.0 wwc=0.0 wwlc=0.0 ckappas=0.6 cjs=0.0023890319999999997 mjs=0.322 pbs=0.9877 cjsws=2.0540652e-10
+ mjsws=0.001 pbsws=0.4 cjswgs=4.2958839999999997e-10 mjswgs=0.1 pbswgs=0.9064
* w = 1.65 um, l = 0.15 um
.model sky130_rf_pfet_01v8 pmos level=54 version=4.8.2
+ lmin=1.45e-07 lmax=1.55e-07 wmin=1.645e-06 wmax=1.655e-06 tnom=30.0 toxm=4.23e-09 xj=1.5e-07 lln=1.0 lwn=1.0 wln=1.0 wwn=1.0 lint=-1.399e-08 ll=0.0
+ lw=0.0 lwl=0.0 wint=7.304e-09 wl=0.0 ww=0.0 wwl=0.0 xl=0.0 xw=0.0 mobmod=0.0 binunit=2.0 dwg=-5.722e-09 dwb=-1.786e-08 igcmod=0.0 igbmod=0.0
+ rgatemod=3.0 rbodymod=1.0 trnqsmod=0.0 acnqsmod=0.0 fnoimod=1.0 tnoimod=0.0 permod=1.0 geomod=0.0 rdsmod=1.0 tempmod=0.0 lintnoi=-2.0e-07
+ vfbsdoff=0.0 lambda=0.0 vtl=0.0 lc=5.0e-09 xn=3.0 rnoia=0.69 rnoib=0.34 tnoia=25000000.0 tnoib=0.0 epsrox=3.9 toxe=4.23e-09 dtox=0.0 ndep=1.62e+17
+ nsd=1.0e+20 rshg=49.2 rsh=1.0 vth0=-1.0165849 k1=1.038 k2=-0.197353 k3=-15.85 dvt0=4.585 dvt1=0.294 dvt2=0.015 dvt0w=-4.977 dvt1w=1147000.0
+ dvt2w=-0.00896 w0=0.0 k3b=2.0 phin=0.0 lpe0=0.0 lpeb=0.0 vbm=-3.0 dvtp0=0.0 dvtp1=0.0 vsat=66047.3 ua=-2.45e-09 ub=2.075e-18 uc=2.523e-13 rdsw=547.9
+ prwb=-0.3235 prwg=0.1376 wr=1.0 u0=0.0028139199999999997 a0=0.8909 keta=0.0239 a1=0.0 a2=0.6419 ags=1.25 b0=0.0 b1=0.0 eu=1.67 rdswmin=0.0 rdw=547.9
+ rdwmin=0.0 rsw=547.9 rswmin=0.0 voff=-0.2969 nfactor=6.23 cit=0.0 cdsc=0.0 cdscb=0.0 cdscd=0.0 eta0=0.1799 etab=-0.07835 dsub=0.2663 voffl=0.0
+ minv=0.0 pclm=0.4678 pdiblc1=0.235 pdiblc2=0.0 pdiblcb=-0.0001934 drout=0.4527 pscbe1=512000000.0 pscbe2=9.477e-08 pvag=0.0 delta=0.05627
+ alpha0=1.0e-10 alpha1=1.0e-10 beta0=8.581 fprout=0.0 pdits=0.0 pditsl=0.0 pditsd=0.0 agidl=3.016e-10 bgidl=1000000000.0 cgidl=300.0 egidl=0.1
+ aigbacc=0.43 bigbacc=0.054 cigbacc=0.075 nigbacc=1.0 aigbinv=0.35 bigbinv=0.03 cigbinv=0.006 eigbinv=1.1 nigbinv=3.0 aigc=0.43 bigc=0.054 cigc=0.075
+ nigc=1.0 aigsd=0.43 bigsd=0.054 cigsd=0.075 dlcig=0.0 poxedge=1.0 pigcd=1.0 ntox=1.0 toxref=4.23e-09 kt1=-0.556 kt2=-0.122 at=45540.0 ute=-0.39
+ ua1=1.346e-10 ub1=4.516e-19 uc1=6.005e-13 kt1l=0.0 prt=0.0 xrcrg1=10.0 xrcrg2=2.0 rbpb=800.0 rbpd=0.001 rbps=0.001 rbdb=100000.0 rbsb=100000.0
+ gbmin=1.0e-12 noia=1.5e+42 noib=0.0 noic=0.0 em=41000000.0 af=1.0 ef=1.0 kf=0.0 ntnoi=1.0 dmcg=0.0 dmcgt=0.0 dmdg=0.0 xgw=6.0e-07 xgl=0.0 ngcon=2.0
+ diomod=1.0 njs=1.363 jss=2.148e-05 jsws=8.04e-10 xtis=5.2 bvs=12.69 xjbvs=1.0 ijthsrev=0.1 ijthsfwd=0.1 tpb=0.002039 tpbsw=0.001246 tpbswg=0.0
+ tcj=0.001241 tcjsw=0.0003736 tcjswg=2.0e-12 cgdo=1.52696e-10 cgso=1.43629675e-10 cgbo=0.0 capmod=2.0 xpart=0.0 cgsl=9.5530435e-12 cgdl=2.023222e-10
+ cf=1.2e-11 clc=0.0 cle=0.6 dlc=-7.0e-09 dwc=0.0 vfbcv=-0.1447 acde=0.401 moin=15.0 noff=2.5 voffcv=0.05 ngate=1.0e+23 ckappas=0.6 cjs=0.002391024
+ mjs=0.0862 pbs=0.9587 cjsws=9.888891999999999e-11 mjsws=0.92 pbsws=0.94 cjswgs=3.2028799999999997e-10 mjswgs=0.12 pbswgs=1.0
