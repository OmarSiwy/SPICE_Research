* Two transistor cards of GlobalFoundries' 180 nm process design kit (gf180mcuD), 6 V, typical corner, each the bin of one size with every
* parameter as a number: open_pdks c6d73a35f524070e85faff4a6a9eef49553ebc2b, libs.tech/ngspice/sm141064.ngspice (YI-141-SM064 revision 9), mismatch at
* zero. Checked in ngspice 47 against the kit's own transistor, forward and reversed.
*
* Copyright 2022 GlobalFoundries PDK Authors
*
* Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file except in compliance with the License.
* You may obtain a copy of the License at https://www.apache.org/licenses/LICENSE-2.0
* Changed from the original: the expressions are evaluated, and one bin of each transistor is kept.

* w = 1 um, l = 0.7 um
.model nfet_06v0 nmos level=54 version=4.5
+ binunit=1.0 paramchk=1.0 mobmod=0.0 capmod=2.0 igcmod=0.0 igbmod=0.0 geomod=0.0 diomod=1.0 rdsmod=0.0 rbodymod=0.0 rgeomod=0.0 rgatemod=0.0
+ permod=1.0 acnqsmod=0.0 trnqsmod=0.0 tempmod=0.0 wpemod=0.0 tnom=25.0 toxe=1.52e-08 toxp=1.6e-08 toxm=1.52e-08 epsrox=3.9 toxref=1.52e-08
+ wint=1.55e-08 lint=-3e-08 ll=1.93e-14 wl=0.0 lln=1.0 wln=1.0 lw=0.0 ww=-2.7e-15 lwn=1.0 wwn=1.0 lwl=0.0 wwl=0.0 llc=0.0 wlc=0.0 lwc=0.0 wwc=0.0
+ lwlc=0.0 wwlc=0.0 xl=0.0 xw=0.0 dlc=5.4e-08 dwc=0.0 dlcig=0.0 xpart=0.0 vth0=0.67314 k1=0.9 k2=-0.001 k3=-1.1369995 wk3=-0.047531062 k3b=0.86
+ w0=1e-09 dvt0=5.72 dvt1=0.299 dvt2=-0.0793 dvt0w=10.0 dvt1w=976700.0 dvt2w=0.15 dsub=0.4 minv=0.0 voffl=0.0 dvtp0=0.0 dvtp1=0.0 lambda=0.0
+ vtl=200000.0 xn=3.0 lpe0=1.63e-07 lpeb=0.0 vbm=-3.0 xj=1.5e-07 ngate=1e+20 ndep=1.7e+17 nsd=1e+20 phin=0.0 cdsc=0.00024 ud1=0.0 up=0.0 lp=1e-08
+ cdscb=0.0 cdscd=0.0 cit=0.0 voff=-0.08 nfactor=0.864 eta0=0.0 etab=-0.43 u0=0.052500014 lu0=0.019999998 wu0=-8.0300635e-09 pu0=0.0018000065
+ ua=6.8000001e-12 lua=-3.3696895e-19 wua=-8.4912706e-19 pua=1.4622721e-10 ub=2.8799997e-18 lub=1.7400001e-18 wub=-1.1655759e-26 pub=-2.3803999e-19
+ uc=7.9399996e-11 luc=9.8000018e-11 wuc=8.0000028e-12 puc=-5.6168065e-12 eu=1.67 vsat=103999.98 lvsat=-2649.9871 wvsat=0.012447116 pvsat=6308.7992
+ a0=0.72499969 la0=0.40144032 ags=0.13699995 lags=-0.068999933 wags=-4.2211594e-08 pags=0.0070910278 a1=0.0 a2=0.96 b0=0.0 b1=0.0 keta=-0.021200021
+ lketa=0.04140001 dwg=-6e-10 dwb=6e-09 pclm=0.0099999763 lpclm=0.89088024 pdiblc1=1.6 pdiblc2=0.0022 pdiblcb=0.0 drout=0.4 pvag=1.75 delta=0.01
+ pscbe1=4325000000.0 pscbe2=8.8e-06 fprout=0.0 pdits=0.0 pditsd=0.0 pditsl=0.0 rsh=7.0 rdsw=2175.0 rsw=100.0 rdw=100.0 rdswmin=0.0 rdwmin=0.0
+ rswmin=0.0 prwg=1.0 prwb=0.0 wr=1.0 alpha0=-1.88e-07 alpha1=19.0 beta0=36.6 agidl=0.0 bgidl=2300000000.0 cgidl=0.5 egidl=0.8 aigbacc=0.43
+ bigbacc=0.054 cigbacc=0.075 nigbacc=1.0 aigbinv=0.35 bigbinv=0.03 cigbinv=0.006 eigbinv=1.1 nigbinv=3.0 aigc=0.43 bigc=0.054 cigc=0.075 aigsd=0.43
+ bigsd=0.054 cigsd=0.075 nigc=1.0 poxedge=1.0 pigcd=1.0 ntox=1.0 vfbsdoff=0.0 cgso=1e-10 cgdo=1e-10 cgbo=1e-13 cgdl=1.5e-10 cgsl=1.5e-10 clc=1e-10
+ cle=0.6 ckappas=0.6 ckappad=0.6 vfbcv=-1.0 acde=0.3 moin=15.0 noff=1.5 voffcv=0.0 tvoff=0.0 tvfbsdoff=0.0 kt1=-0.412 kt1l=3.5e-08 kt2=-0.05
+ ute=-1.5000005 lute=0.030000222 wute=0.06000001 pute=-0.019999981 ua1=1e-09 ub1=-1e-18 uc1=-5.5999995e-11 luc1=-1.8816003e-11 prt=0.0 at=109000.03
+ lat=-75600.021 wat=6479.9797 pat=-6699.9857 fnoimod=1.0 tnoimod=0.0 em=41000000.0 ef=1.0 noia=1.998e+41 noib=1e+25 noic=500000000.0 ntnoi=1.0
+ lintnoi=0.0 jss=6.88e-07 jsws=4.88e-13 jswgs=0.0 njs=1.0541 ijthsfwd=0.1 ijthsrev=0.1 bvs=11.0 xjbvs=1.0 xjbvd=1.0 jtss=0.0 jtsd=0.0 jtssws=0.0
+ jtsswd=0.0 jtsswgs=0.0 jtsswgd=0.0 njts=20.0 njtssw=20.0 njtsswg=20.0 xtss=0.02 xtsd=0.02 xtssws=0.02 xtsswd=0.02 xtsswgs=0.02 xtsswgd=0.02
+ tnjts=0.0 tnjtssw=0.0 tnjtsswg=0.0 vtss=10.0 vtsd=10.0 vtssws=10.0 vtsswd=10.0 vtsswgs=10.0 vtsswgd=10.0 pbs=0.606 cjs=0.00095 mjs=0.296
+ pbsws=0.48 cjsws=1.33e-10 mjsws=0.01 pbswgs=0.861 cjswgs=3.573e-10 mjswgs=0.40313 tpb=0.00146 tcj=0.000825 tpbsw=0.00313 tcjsw=0.0018
+ tpbswg=0.0016588 tcjswg=0.001595 xtis=3.0 dmcg=0.0 dmdg=0.0 dmcgt=0.0 xgw=0.0 xgl=0.0 rshg=0.1 gbmin=1e-12 rbpb=50.0 rbpd=50.0 rbps=50.0 rbdb=50.0
+ rbsb=50.0 ngcon=1.0 xrcrg1=12.0 xrcrg2=1.0 rbps0=50.0 rbpsl=0.0 rbpsw=0.0 rbpsnf=0.0 rbpd0=50.0 rbpdl=0.0 rbpdw=0.0 rbpdnf=0.0 rbpbx0=100.0
+ rbpbxl=0.0 rbpbxw=0.0 rbpbxnf=0.0 rbpby0=100.0 rbpbyl=0.0 rbpbyw=0.0 rbpbynf=0.0 rbsbx0=100.0 rbsby0=100.0 rbdbx0=100.0 rbdby0=100.0 rbsdbxl=0.0
+ rbsdbxw=0.0 rbsdbxnf=0.0 rbsdbyl=0.0 rbsdbyw=0.0 rbsdbynf=0.0 web=0.0 wec=0.0 scref=1e-06 kvth0we=0.0 k2we=0.0 ku0we=0.0 saref=1e-06 sbref=1e-06
+ wlod=0.0 kvth0=0.0 lkvth0=0.0 wkvth0=0.0 pkvth0=0.0 llodvth=0.0 wlodvth=0.0 stk2=0.0 lodk2=1.0 lodeta0=1.0 ku0=0.0 lku0=0.0 wku0=0.0 pku0=0.0
+ llodku0=0.0 wlodku0=0.0 kvsat=0.0 steta0=0.0 tku0=0.0

* w = 1 um, l = 0.55 um
.model pfet_06v0 pmos level=54 version=4.6
+ binunit=1.0 paramchk=1.0 mobmod=0.0 capmod=2.0 rdsmod=0.0 igcmod=0.0 igbmod=0.0 rbodymod=0.0 trnqsmod=0.0 acnqsmod=0.0 fnoimod=1.0 tnoimod=0.0
+ diomod=1.0 tempmod=0.0 permod=1.0 geomod=1.0 epsrox=3.9 toxe=1.56e-08 xj=1.5e-07 ndep=1.7e+17 ngate=3.6e+19 nsd=6e+16 rsh=7.0 rshg=0.1 phin=0.0
+ lphin=0.1408 wint=4.9e-08 wl=0.0 wln=1.0 ww=-1.37e-14 wwn=1.0 wwl=3.04e-22 lint=6.7e-08 ll=-5.4e-15 lln=1.0 lw=0.0 lwn=1.0 lwl=-4.76e-21
+ dwg=-6.6e-09 dwb=-3e-09 xl=0.0 xw=0.0 vth0=-0.8978 pvth0=0.0076 k1=0.9588 k2=0.008936 vfb=-1.0 k3=-0.75 k3b=1.2104 w0=3.1e-07 lpe0=-4.4e-08
+ lpeb=-5.96e-08 dvtp0=0.0 dvtp1=0.3 dvt0=1.0 dvt1=1.0 dvt2=0.0 dvt0w=0.0 dvt1w=5300000.0 dvt2w=-0.032 u0=0.0151 ua=1.78e-09 ub=4.88e-19
+ uc=-2.7435e-11 luc=8.691408e-11 puc=-1.501336e-11 vsat=85500.0 a0=0.84 ags=0.059 b0=2.625e-08 b1=0.0 keta=-8.6016e-05 wketa=0.002772 a1=0.0 a2=1.0
+ rdsw=1426.0 wrdsw=213.9 prdsw=-120.0 rdswmin=100.0 prwb=0.569552 pprwb=-0.052 prwg=0.0432 wr=1.0 voff=-0.1284 voffl=2.19e-08 minv=0.0 nfactor=1.0
+ eta0=0.08 etab=-0.09408 petab=-0.012128 dsub=0.4824 cit=0.0 cdsc=0.00024 cdscb=0.0 cdscd=0.0 pclm=0.42 ppclm=0.071 pdiblc1=0.14 pdiblc2=1e-05
+ pdiblcb=0.0 drout=0.56 pscbe1=508800000.0 pscbe2=1e-08 pvag=1.5 delta=0.01 fprout=0.0 pdits=0.01 pditsl=0.0 pditsd=0.0 lambda=0.0 vtl=200000.0
+ lc=0.0 xn=3.0 alpha0=9.6e-07 alpha1=51.5 beta0=50.8 wbeta0=0.22 pbeta0=0.14 agidl=1.1e-15 pagidl=6.27545e-16 bgidl=157800.0 egidl=0.0119653 ef=1.1
+ noia=6e+40 noib=1.5945e+25 noic=1049900000.0 xpart=1.0 cgso=7.71e-11 cgdo=7.71e-11 cgbo=1e-13 ckappas=0.6 ckappad=0.6 dlc=7.4e-09 noff=1.0
+ voffcv=0.0 acde=0.7 moin=15.0 cgsl=5.25e-11 cgdl=5.25e-11 ijthsrev=0.1 ijthdrev=0.1 ijthsfwd=0.1 ijthdfwd=0.1 xjbvs=1.0 xjbvd=1.0 bvs=10.5
+ bvd=10.5 jss=2.0867e-07 jsd=2.0867e-07 jsws=1.6088e-13 jswd=1.6088e-13 jswgs=0.0 jswgd=0.0 cjs=0.000912 cjd=0.000912 mjs=0.32713 mjd=0.32713
+ mjsws=0.056777 mjswd=0.056777 cjsws=1.4649e-10 cjswd=1.4649e-10 cjswgs=3.3229e-10 cjswgd=3.3229e-10 mjswgs=0.50996 mjswgd=0.50996 pbs=0.76836
+ pbd=0.76836 pbsws=0.5 pbswd=0.5 pbswgs=1.2295 pbswgd=1.2295 tnom=25.0 ute=-1.2 lute=-0.152467 wute=-0.07 kt1=-0.3828 pkt1=0.0022 kt1l=-3.158e-08
+ kt2=-0.09064 ua1=1.41e-09 lua1=-6.554813e-10 wua1=-1.2e-10 pua1=-3.823641e-10 ub1=-4.31e-18 lub1=1.939773e-19 pub1=7.291324e-19 uc1=1.147552e-10
+ luc1=-1.067674e-10 puc1=1.8536e-11 at=-21800.0 pat=-6100.0 prt=454.0 njs=1.0 njd=1.0 xtis=3.0 xtid=3.0 tpb=0.0019314 tpbsw=0.0017642
+ tpbswg=0.0016588 tcj=0.001 tcjsw=0.00071888 tcjswg=0.0009411
