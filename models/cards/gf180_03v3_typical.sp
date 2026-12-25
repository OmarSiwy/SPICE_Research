* Two transistor cards of GlobalFoundries' 180 nm process design kit (gf180mcuD), 3.3 V, typical corner, each the bin of one size with every
* parameter as a number: open_pdks c6d73a35f524070e85faff4a6a9eef49553ebc2b, libs.tech/ngspice/sm141064.ngspice (YI-141-SM064 revision 9), mismatch at
* zero. Checked in ngspice 47 against the kit's own transistor, forward and reversed.
*
* Copyright 2022 GlobalFoundries PDK Authors
*
* Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file except in compliance with the License.
* You may obtain a copy of the License at https://www.apache.org/licenses/LICENSE-2.0
* Changed from the original: the expressions are evaluated, and one bin of each transistor is kept.

* w = 1 um, l = 0.28 um
.model nfet_03v3 nmos level=54 version=4.5
+ binunit=2.0 paramchk=1.0 mobmod=0.0 capmod=2.0 igcmod=0.0 igbmod=0.0 geomod=0.0 diomod=1.0 rdsmod=0.0 rbodymod=0.0 rgatemod=0.0 permod=1.0
+ acnqsmod=0.0 trnqsmod=0.0 tnom=25.0 toxe=8e-09 toxp=8e-09 toxm=8e-09 epsrox=3.9 wint=1e-08 lint=0.0 ll=0.0 wl=0.0 lln=1.0 wln=1.0 lw=0.0 ww=0.0
+ lwn=1.0 wwn=1.0 lwl=0.0 wwl=0.0 xl=0.0 xw=0.0 dlc=0.0 dwc=0.0 xpart=0.0 toxref=8e-09 dlcig=1.5e-07 vth0=0.72356597 lvth0=-4.1979273e-08
+ wvth0=-2.1596758e-08 pvth0=2.0029964e-15 k1=0.95938091 lk1=-9.9985454e-08 k2=0.041255727 lk2=-3.7879164e-08 wk2=-1.2782618e-08 pk2=3.5791331e-15
+ k3=0.0 k3b=0.0 w0=5e-07 dvt0=0.0 dvt1=0.53 dvt2=0.0 dvt0w=0.0 dvt1w=0.0 dvt2w=0.0 dsub=0.5 minv=-0.25 voffl=0.0 dvtp0=0.0 dvtp1=0.0 lpe0=1.1e-07
+ lpeb=0.0 vbm=-3.0 xj=1e-07 ngate=6e+19 ndep=3e+17 nsd=1e+20 phin=0.07 cdsc=0.0 cdscb=0.0 cdscd=0.0 cit=0.0 voff=-0.079311948 lvoff=-9.2114546e-09
+ wvoff=-1.7231065e-08 pvoff=4.8246982e-15 nfactor=1.0 eta0=0.75 etab=-0.32 u0=0.033011551 lu0=4.0251818e-09 wu0=1.2335751e-10 pu0=-3.5013818e-16
+ ua=-6.3005701e-10 lua=3.9938436e-16 wua=1.8551439e-17 pua=3.8566691e-24 ub=2.2836418e-18 lub=-9.0230909e-26 wub=1.1549411e-25 pub=-2.4352626e-31
+ uc=1.5877203e-10 luc=-3.4349127e-17 wuc=-1.9125195e-20 puc=-7.5187026e-24 eu=1.67 vsat=71618.182 lvsat=0.0042909091 wvsat=0.0097832727
+ pvsat=-2.0596364e-09 a0=0.10680558 la0=-1.6983636e-09 wa0=-3.7514805e-09 pa0=1.0504145e-15 ags=0.35500309 lags=-1.1780546e-08 wags=3.3067462e-08
+ pags=-1.3815011e-14 a1=0.0 a2=1.0 b0=0.0 b1=0.0 keta=-0.12490989 lketa=3.0254945e-08 wketa=-3.3798633e-09 pketa=1.6899316e-15 dwg=0.0 dwb=0.0
+ pclm=0.45921829 lpclm=-8.0088e-08 wpclm=-1.9828414e-08 ppclm=2.4308858e-14 pdiblc1=0.39 pdiblc2=0.003171 pdiblcb=0.2 drout=0.56 pvag=0.0
+ delta=0.0036363636 ldelta=3.1818182e-09 pscbe1=664690000.0 pscbe2=1.638e-05 fprout=0.0 pdits=0.0 pditsd=0.0 pditsl=0.0 rsh=7.0 rdsw=530.0
+ rdswmin=50.0 rdwmin=0.0 rswmin=0.0 prwg=0.0 prwb=0.0 wr=1.0 alpha0=2.6500109e-06 lalpha0=-2.8170545e-13 walpha0=4.9740218e-14
+ palpha0=-2.4870109e-20 alpha1=0.0 beta0=20.982852 lbeta0=-8.9454546e-08 wbeta0=-3.786053e-07 pbeta0=1.0555636e-13 agidl=1.3268e-10
+ bgidl=1896100000.0 cgidl=0.5 egidl=0.8 cgso=1e-10 cgdo=1e-10 cgbo=1e-13 cgdl=1e-10 cgsl=1e-10 clc=1e-07 cle=0.6 cf=0.0 ckappas=0.6 ckappad=0.6
+ vfbcv=-1.0 acde=0.6 moin=15.0 noff=2.0 voffcv=0.005 tvoff=0.001 ltvoff=0.0 wtvoff=0.0 ptvoff=0.0 kt1=-0.37773746 lkt1=1.6718727e-08
+ wkt1=-7.0851491e-09 pkt1=3.5425745e-15 kt1l=0.0 kt2=-0.014603854 lkt2=-3.3230727e-09 wkt2=-3.8010589e-09 pkt2=1.9005294e-15 ute=-1.4342857
+ wute=4.0457143e-08 ua1=1.675e-09 ub1=-3.65896e-18 lub1=2.4878e-25 wub1=7.7854254e-26 pub1=-3.8927127e-32 uc1=-5.6e-11 prt=0.0 at=23000.0
+ fnoimod=1.0 tnoimod=0.0 em=41000000.0 ef=0.95 noia=3.2e+41 noib=1.2e+20 noic=600000000.0 ntnoi=1.0 jss=2.2959e-07 jsws=2.1207e-13 jswgs=0.0
+ njs=1.01 ijthsfwd=0.1 ijthsrev=0.1 pbs=0.70172 cjs=0.00096797 mjs=0.32071 pbsws=0.8062 cjsws=1.5663e-10 mjsws=0.1 pbswgs=0.74743 cjswgs=5.9903e-10
+ mjswgs=0.32059 tpb=0.0018129 tcj=0.0009438 tpbsw=5e-05 tcjsw=0.00060474 tpbswg=0.0016872 tcjswg=0.001 xtis=3.0 dmcg=1.5e-07 saref=4.4e-07
+ sbref=4.4e-07 kvth0=0.0 ku0=0.0 kvsat=0.0

* w = 1 um, l = 0.28 um
.model pfet_03v3 pmos level=54 version=4.5
+ binunit=2.0 paramchk=1.0 mobmod=0.0 capmod=2.0 igcmod=0.0 igbmod=0.0 geomod=0.0 diomod=1.0 rdsmod=0.0 rbodymod=0.0 rgatemod=0.0 permod=1.0
+ acnqsmod=0.0 trnqsmod=0.0 tnom=25.0 toxe=7.9e-09 toxp=7.9e-09 toxm=7.9e-09 epsrox=3.9 wint=-1e-08 lint=0.0 ll=0.0 wl=0.0 lln=1.0 wln=1.0 lw=0.0
+ ww=0.0 lwn=1.0 wwn=1.0 lwl=0.0 wwl=0.0 xl=0.0 xw=0.0 dlc=-8e-09 dwc=0.0 xpart=0.0 toxref=7.9e-09 dlcig=1.5e-07 vth0=-0.7710094
+ lvth0=-2.1407273e-09 wvth0=1.4897689e-08 pvth0=-5.2482182e-16 k1=0.99870273 lk1=-3.5426364e-08 k2=0.014249873 lk2=-2.0467636e-08
+ wk2=-1.3670166e-08 pk2=1.1159673e-15 k3=0.0 k3b=0.0 w0=2.5e-06 dvt0=2.8985 dvt1=0.23999 dvt2=-0.016 dvt0w=0.0 dvt1w=5300000.0 dvt2w=-0.032
+ dsub=0.3659 minv=-0.1 voffl=0.0 dvtp0=0.0 dvtp1=0.0 lpe0=3.2493e-08 lpeb=0.0 vbm=-3.0 xj=1e-07 ngate=6e+19 ndep=5.6e+17 nsd=1e+20 phin=0.0
+ cdsc=0.00024 cdscb=0.0 cdscd=0.0 cit=0.0 voff=-0.097861 nfactor=0.8 eta0=0.2541 etab=-0.15284 vfb=0.0 u0=0.0091928468 lu0=1.8372909e-09
+ wu0=-1.6362577e-10 pu0=-2.0819854e-16 ua=-8.0522078e-11 lua=7.4813818e-16 wua=4.3913662e-17 pua=-4.0716945e-23 ub=1.748897e-18 lub=-3.0903909e-25
+ wub=-5.6568377e-25 pub=8.7374182e-32 uc=8.6704408e-11 luc=1.2453182e-17 wuc=-1.3313914e-17 puc=-6.5372036e-24 eu=1.67 vsat=94000.0 a0=0.66833429
+ la0=-1.03128e-07 wa0=1.9775566e-07 pa0=-5.5371585e-14 ags=0.20459958 lags=6.9689636e-08 wags=-3.0388584e-08 pags=6.2401891e-15 a1=0.0 a2=0.99
+ b0=0.0 b1=0.0 keta=-0.10490303 lketa=2.2143527e-08 wketa=1.2696239e-08 pketa=-3.5549469e-15 dwg=0.0 dwb=0.0 pclm=0.3781492 lpclm=2.7248545e-08
+ wpclm=1.7891728e-08 ppclm=2.9199702e-14 pdiblc1=0.1484 pdiblc2=0.00073695 pdiblcb=0.0 drout=0.56 pvag=0.0 delta=0.01 pscbe1=674480000.0
+ pscbe2=1e-05 fprout=0.0 pdits=0.0 pditsd=0.0 pditsl=0.0 rsh=7.0 rdsw=466.0 rdswmin=20.0 prwg=0.0 prwb=0.0 alpha0=1.2079775e-05
+ lalpha0=-3.0255502e-12 walpha0=-4.121738e-13 palpha0=7.4403585e-20 alpha1=0.0 beta0=38.238696 lbeta0=-2.7152909e-06 wbeta0=1.0082017e-06
+ pbeta0=-3.5411055e-13 agidl=1.5908e-11 bgidl=1390200000.0 cgidl=7.5 egidl=0.1009 cgso=1.24e-10 cgdo=1.24e-10 cgbo=1e-13 cgdl=4e-11 cgsl=4e-11
+ clc=1e-07 cle=0.6 cf=0.0 ckappas=0.6 ckappad=0.6 vfbcv=-1.0 acde=1.0 moin=15.0 noff=2.4 voffcv=-0.16 tvoff=0.0032 ltvoff=0.0 wtvoff=0.0 ptvoff=0.0
+ kt1=-0.33225761 lkt1=5.3309091e-10 wkt1=1.4058139e-08 pkt1=-6.6438982e-15 kt1l=0.0 kt2=-0.013066 ute=-1.0 ua1=2.0124e-09 lua1=-2.562e-16
+ wua1=-2.66448e-16 pua1=1.33224e-22 ub1=-2.8876353e-18 lub1=-2.9730909e-26 wub1=2.6946346e-25 pub1=-1.8530247e-31 uc1=6.432e-12 luc1=-3.4608e-17
+ wuc1=-9.4675549e-17 puc1=3.4396015e-23 prt=0.0 at=12000.0 fnoimod=1.0 tnoimod=0.0 em=41000000.0 ef=1.12 noia=3.2e+41 noib=1.8e+20
+ noic=3000000000.0 ntnoi=1.0 jss=1.653e-07 jsws=2.1207e-13 jswgs=0.0 njs=1.0 ijthsfwd=0.1 ijthsrev=0.1 jtss=1e-11 jtssws=1e-11 jtsswgs=1e-11
+ njts=20.0 njtssw=20.0 njtsswg=20.0 vtss=10.0 vtssws=10.0 vtsswgs=10.0 pbs=0.69939 cjs=0.00094344 mjs=0.32084 pbsws=0.8022 cjsws=1.5078e-10
+ mjsws=0.05 pbswgs=0.65 cjswgs=4.794e-10 mjswgs=0.21964 tpb=0.0016906 tcj=0.00099187 tpbsw=0.0052 tcjsw=0.00063483 tpbswg=0.000744 tcjswg=0.000932
+ xtis=3.0 dmcg=1.5e-07 saref=4.4e-07 sbref=4.4e-07 kvth0=0.0 ku0=0.0 kvsat=0.0
