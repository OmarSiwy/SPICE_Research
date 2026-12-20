* bsim4_chain: written by tests/fixtures/models/generate.py (builtin oracle); do not edit
.model bsim4_nch NMOS(LEVEL=54 TOXE=1.8e-9 TOXP=1.5e-9 TOXM=1.8e-9 VTH0=0.3 K1=0.5 K2=-0.1 VSAT=1.5e5 U0=300 UA=1e-9 UB=1e-18 UC=-4.6e-11 RDSW=200 NFACTOR=1.5 VOFF=-0.1 CDSC=0 CDSCD=0)
.model bsim4_pch PMOS(LEVEL=54 TOXE=1.8e-9 TOXP=1.5e-9 TOXM=1.8e-9 VTH0=-0.35 K1=0.5 K2=-0.1 VSAT=1.2e5 U0=100 RDSW=400)
v0 vdd 0 1.2
v1 in 0 0.55
m0 s1 in vdd vdd bsim4_pch w=8e-07 l=1e-07 ad=2e-13 as=2e-13 pd=2.1e-06 ps=2.1e-06
m1 s1 in 0 0 bsim4_nch w=4e-07 l=1e-07 ad=1e-13 as=1e-13 pd=1.3e-06 ps=1.3e-06
m2 s2 s1 vdd vdd bsim4_pch w=8e-07 l=1e-07 ad=2e-13 as=2e-13 pd=2.1e-06 ps=2.1e-06
m3 s2 s1 0 0 bsim4_nch w=4e-07 l=1e-07 ad=1e-13 as=1e-13 pd=1.3e-06 ps=1.3e-06
m4 s3 s2 vdd vdd bsim4_pch w=8e-07 l=1e-07 ad=2e-13 as=2e-13 pd=2.1e-06 ps=2.1e-06
m5 s3 s2 0 0 bsim4_nch w=4e-07 l=1e-07 ad=1e-13 as=1e-13 pd=1.3e-06 ps=1.3e-06
m6 s4 s3 vdd vdd bsim4_pch w=8e-07 l=1e-07 ad=2e-13 as=2e-13 pd=2.1e-06 ps=2.1e-06
m7 s4 s3 0 0 bsim4_nch w=4e-07 l=1e-07 ad=1e-13 as=1e-13 pd=1.3e-06 ps=1.3e-06
m8 s5 s4 vdd vdd bsim4_pch w=8e-07 l=1e-07 ad=2e-13 as=2e-13 pd=2.1e-06 ps=2.1e-06
m9 s5 s4 0 0 bsim4_nch w=4e-07 l=1e-07 ad=1e-13 as=1e-13 pd=1.3e-06 ps=1.3e-06
.options reltol=1e-10 vntol=1e-13 abstol=1e-16
.control
set numdgt=17
op
print all
.endc
.end
