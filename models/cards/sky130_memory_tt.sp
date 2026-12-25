* The four transistor cards of level 49 (BSIM3 3.2) of the SKY130 process design kit (sky130_fd_pr), those of its memory cells, typical corner,
* each the bin of one size with every parameter as a number:
* open_pdks 8afc8346a57fe1ab7934ba5a6056ea8b43078e71, libs.ref/sky130_fd_pr/spice/sky130_fd_pr__special_{nfet_latch,nfet_pass,nfet_pass_flash,pfet_latch}.pm3.spice,
* libs.tech/ngspice/corners/tt/specialized_cells.spice, mismatch at zero. Checked against what ngspice 47 resolves of the kit (`showmod`).
*
* Copyright 2020 The SkyWater PDK Authors
*
* Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file except in compliance with the License.
* You may obtain a copy of the License at https://www.apache.org/licenses/LICENSE-2.0
* Changed from the original: the expressions are evaluated, and one bin of each transistor is kept.

* w = 0.21 um, l = 0.15 um
.model sky130_special_nfet_latch nmos level=49 version=3.2
+ tnom=30.0 tox=4.148e-09 toxm=4.148e-09 xj=1.2e-07 nch=1.12471e+18 lln=1.0 lwn=1.0 wln=1.0 wwn=1.0 lint=0.0 ll=0.0 lw=0.0 lwl=0.0 wint=0.0 wl=0.0
+ ww=0.0 wwl=0.0 mobmod=1.0 binunit=2.0 dwg=0.0 dwb=0.0 rsh=1.0 vth0=0.740032 k1=0.498 k2=-0.1068 k3=0.0 dvt0=0.0 dvt1=0.53 dvt2=0.0 dvt0w=0.0
+ dvt1w=0.0 dvt2w=0.0 nlx=0.0 w0=0.0 k3b=0.0 ngate=1e+23 vfb=-0.9693 vsat=82072.0 ua=-1.048e-09 ub=1.2106e-18 uc=6.2252e-11 rdsw=187.1195 prwb=0.3
+ prwg=0.2 wr=1.0 u0=0.02291968 a0=-0.1 keta=-0.019632 a1=0.0 a2=0.99 ags=0.02 b0=0.0 b1=0.0 voff=-0.139 nfactor=1.078 cit=0.0 cdsc=0.0 cdscb=0.0
+ cdscd=0.0 eta0=0.01 etab=-0.0042 dsub=0.0 pclm=0.9345125 pdiblc1=0.0 pdiblc2=0.024526 pdiblcb=0.05573667 drout=0.0 pscbe1=773840000.0 pscbe2=9.2e-21
+ pvag=0.0 delta=0.023 alpha0=4.1e-06 alpha1=0.0 beta0=17.69 kt1=-0.2357 kt2=-0.02 at=31512.0 ute=-1.25 ua1=5.5e-10 ub1=-2e-19 uc1=-3.5e-12 kt1l=0.0
+ prt=-8.0505 cj=0.001339749237 mj=0.44 pb=0.729 cjsw=3.67354204e-11 mjsw=0.0009 pbsw=0.2 cjswg=2.38232788e-10 mjswg=0.8 pbswg=0.95578 tpb=0.0012287
+ tpbsw=0.0 tpbswg=0.0 tcj=0.000792 tcjsw=1e-05 tcjswg=0.0 js=0.0027500000000000003 jsw=6e-10 nj=1.2928 xti=2.0 cgdo=3.14944e-10 cgso=3.14944e-10
+ cgbo=1e-13 capmod=3.0 elm=0.0 xpart=0.0 cgsl=0.0 cgdl=0.0 ckappa=0.6 cf=1.4067e-12 clc=1e-07 cle=0.6 dlc=1.8739e-08 dwc=0.0 vfbcv=-1.0 acde=0.4
+ moin=6.9 noff=3.621 voffcv=-0.1372 lwc=0.0 llc=0.0 lwlc=0.0 wlc=0.0 wwc=0.0 wwlc=0.0 noimod=2.0 noia=1.87794336e+20 noib=51258.753600000004
+ noic=-5.97434288e-13 em=41000000.0 ef=0.8439365

* w = 0.14 um, l = 0.15 um
.model sky130_special_nfet_pass nmos level=49 version=3.2
+ tnom=30.0 tox=4.148e-09 toxm=4.148e-09 xj=1.2e-07 nch=1.12471e+18 lln=1.0 lwn=1.0 wln=1.0 wwn=1.0 lint=0.0 ll=0.0 lw=0.0 lwl=0.0 wint=0.0 wl=0.0
+ ww=0.0 wwl=0.0 mobmod=1.0 binunit=2.0 dwg=0.0 dwb=0.0 rsh=1.0 vth0=0.677612 k1=0.53066 k2=-0.12745 k3=0.0 dvt0=0.0 dvt1=0.53 dvt2=0.0 dvt0w=0.0
+ dvt1w=10100.0 dvt2w=0.0 nlx=0.0 w0=1e-06 k3b=0.0 ngate=1e+23 vfb=-0.9693 vsat=101250.0 ua=-1.9925e-09 ub=1.9307e-18 uc=4.5872e-11 rdsw=103.2113
+ prwb=0.3 prwg=0.2 wr=1.0 u0=0.0129974 a0=1.0 keta=-0.061906 a1=0.0 a2=1.0 ags=0.5115 b0=0.0 b1=0.0 voff=-0.15507 nfactor=1.7935 cit=0.0 cdsc=0.0
+ cdscb=0.0 cdscd=0.0 eta0=0.1168 etab=0.00804 dsub=0.5 pclm=0.93451 pdiblc1=0.0 pdiblc2=0.035291 pdiblcb=-0.15462 drout=0.5 pscbe1=781660000.0
+ pscbe2=1e-20 pvag=0.0 delta=0.0104 alpha0=0.00064059 alpha1=0.0 beta0=26.6 kt1=-0.245 kt2=-0.01458 at=25430.0 ute=-1.1259 ua1=3.7209e-10
+ ub1=-1.3557e-19 uc1=-2.31e-12 kt1l=0.0 prt=0.0 cj=0.001339749237 mj=0.44 pb=0.729 cjsw=3.67354204e-11 mjsw=0.0009 pbsw=0.2 cjswg=2.38232788e-10
+ mjswg=0.8 pbswg=0.95578 tpb=0.0012287 tpbsw=0.0 tpbswg=0.0 tcj=0.000792 tcjsw=1e-05 tcjswg=0.0 js=0.0027500000000000003 jsw=6e-10 nj=1.2928 xti=2.0
+ cgdo=3.14944e-10 cgso=3.14944e-10 cgbo=1e-13 capmod=3.0 elm=0.0 xpart=0.0 cgsl=0.0 cgdl=0.0 ckappa=0.6 cf=1.4067e-12 clc=1e-07 cle=0.6 dlc=1.8739e-08
+ dwc=0.0 vfbcv=-1.0 acde=0.4 moin=6.9 noff=3.621 voffcv=-0.1372 lwc=0.0 llc=0.0 lwlc=0.0 wlc=0.0 wwc=0.0 wwlc=0.0 noimod=2.0 noia=1.87794336e+20
+ noib=51258.753600000004 noic=-5.97434288e-13 em=41000000.0 ef=0.8439365

* w = 0.45 um, l = 0.15 um
.model sky130_special_nfet_pass_flash nmos level=49 version=3.2
+ tnom=30.0 tox=1.1628e-08 toxm=1.1628e-08 xj=1.2e-07 nch=1.1247e+18 lln=1.0 lwn=1.0 wln=1.0 wwn=1.0 lint=0.0 ll=0.0 lw=0.0 lwl=0.0 wint=0.0 wl=0.0
+ ww=0.0 wwl=0.0 mobmod=1.0 binunit=2.0 dwg=0.0 dwb=0.0 ldif=0.0 hdif=0.0 rd=0.0 rs=0.0 rsc=0.0 rdc=0.0 rsh=1.0 vth0=0.98997 k1=0.60764 k2=-0.12236
+ k3=0.0 dvt0=0.0 dvt1=0.53 dvt2=0.0 dvt0w=0.0 dvt1w=400000.0 dvt2w=0.0 nlx=0.0 w0=1e-09 k3b=0.0 ngate=1e+30 vfb=-0.9693 vsat=97051.4 ua=1.0846e-09
+ ub=1.2522e-18 uc=7.8332e-11 rdsw=251.69 prwb=0.0 prwg=0.0 wr=1.0 u0=0.0408024 a0=0.4436 keta=0.073859 a1=0.0 a2=0.99 ags=0.0 b0=0.0 b1=0.0
+ voff=-0.25275 nfactor=0.94875 cit=0.0 cdsc=0.0 cdscb=0.0 cdscd=0.0 eta0=0.09373 etab=-0.01485 dsub=0.176 pclm=0.080615 pdiblc1=0.025 pdiblc2=0.085152
+ pdiblcb=0.055737 drout=0.16 pscbe1=781660000.0 pscbe2=1e-20 pvag=0.0 delta=0.02553 alpha0=0.00019736 alpha1=0.0 beta0=24.801 kt1=-0.31006
+ kt2=-0.041175 at=13357.0 ute=-0.81863 ua1=2.3327e-09 ub1=-1.6577e-18 uc1=6.275e-11 kt1l=0.0 prt=0.0 cj=0.001259318493 mj=0.3608 pb=0.729
+ cjsw=7.49402168e-11 mjsw=0.13 pbsw=0.729 cjswg=7.49402168e-11 mjswg=0.13 pbswg=0.729 tpb=0.0012287 tpbsw=0.0 tpbswg=0.0 tcj=0.0 tcjsw=0.0 tcjswg=0.0
+ js=0.000375 jsw=6e-10 nj=1.3574 xti=0.13 cgdo=2.7546785700000003e-10 cgso=2.7546785700000003e-10 cgbo=0.0 capmod=3.0 nqsmod=0.0 elm=0.0 xpart=0.0
+ cgsl=4.4902500000000003e-11 cgdl=4.4902500000000003e-11 ckappa=0.6 cf=0.0 clc=1e-07 cle=0.6 dlc=1.8739e-08 dwc=0.0 vfbcv=-1.0 acde=0.4176 moin=15.0
+ noff=4.0 voffcv=-0.4104 lwc=0.0 llc=0.0 lwlc=0.0 wlc=0.0 wwc=0.0 wwlc=0.0 noimod=2.0 noia=3.472e+20 noib=5120.0 noic=-2.752e-15 em=41000000.0 ef=0.89

* w = 0.14 um, l = 0.15 um
.model sky130_special_pfet_latch pmos level=49 version=3.2
+ tnom=30.0 tox=4.214e-09 toxm=4.214e-09 xj=1.15e-07 nch=7.919257e+17 lln=1.0 lwn=1.0 wln=1.0 wwn=1.0 lint=0.0 ll=0.0 lw=0.0 lwl=0.0 wint=0.0 wl=0.0
+ ww=0.0 wwl=0.0 mobmod=1.0 binunit=2.0 dwg=0.0 dwb=0.0 rsh=1.0 vth0=-0.8784057000000001 k1=0.48313 k2=-0.086211 k3=0.0 dvt0=0.0 dvt1=1e-10 dvt2=0.0
+ dvt0w=0.0 dvt1w=10001.0 dvt2w=0.0 nlx=0.0 w0=1e-10 k3b=0.0 ngate=1e+23 vfb=-0.3872688 vsat=100410.0 ua=-1.5724e-09 ub=1.0206e-18 uc=-2.1234e-11
+ rdsw=659.8838 prwb=0.0 prwg=0.0 wr=1.0 u0=0.00341192 a0=1.6572 keta=0.032965 a1=0.0 a2=0.4 ags=0.01944 b0=0.0 b1=0.0 voff=-0.17082 nfactor=2.0
+ cit=-0.002 cdsc=0.0 cdscb=0.0005 cdscd=0.0 eta0=0.001 etab=0.0 dsub=1e-10 pclm=2.4129 pdiblc1=0.0 pdiblc2=0.023805348 pdiblcb=-0.5 drout=1e-10
+ pscbe1=700540000.0 pscbe2=1e-20 pvag=0.0 delta=0.071729 alpha0=1.3735e-06 alpha1=0.0 beta0=23.765 kt1=-0.50219 kt2=-0.048934 at=3000.3 ute=-0.8
+ ua1=-4.1272e-11 ub1=4.0968e-19 uc1=1.2689e-11 kt1l=0.0 prt=0.49191 cj=0.0007380194454 mj=0.34629 pb=0.6587 cjsw=9.888891999999999e-11 mjsw=0.29781
+ pbsw=0.7418 cjswg=2.3894e-10 mjswg=0.9274 pbswg=1.4338 tpb=0.0020386 tpbsw=0.001246 tpbswg=0.0 tcj=0.0012407 tcjsw=0.00037357 tcjswg=2e-12
+ js=2.1483e-05 jsw=8.040000000000001e-10 nj=1.3632 xti=5.2 cgdo=1.340384575e-10 cgso=1.340384575e-10 cgbo=0.0 capmod=3.0 elm=0.0 xpart=0.0
+ cgsl=9.548271750000001e-12 cgdl=9.548271750000001e-12 ckappa=0.6 cf=1.2e-11 clc=1e-07 cle=0.6 dlc=5.67e-09 dwc=0.0 vfbcv=-0.14469 acde=0.401
+ moin=18.13 noff=3.9 voffcv=-0.10701 lwc=0.0 llc=0.0 lwlc=0.0 wlc=0.0 wwc=0.0 wwlc=0.0
