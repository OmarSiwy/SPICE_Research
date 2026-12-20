* bsim4_pair: written by tests/fixtures/models/generate.py (builtin oracle); do not edit
.model bsim4_nch NMOS(LEVEL=54 TOXE=1.8e-9 TOXP=1.5e-9 TOXM=1.8e-9 VTH0=0.3 K1=0.5 K2=-0.1 VSAT=1.5e5 U0=300 UA=1e-9 UB=1e-18 UC=-4.6e-11 RDSW=200 NFACTOR=1.5 VOFF=-0.1 CDSC=0 CDSCD=0)
v0 vdd 0 1.2
v1 inp 0 0.65
v2 inn 0 0.6
v3 bias 0 0.5
r0 vdd outn 10000.0
r1 vdd outp 10000.0
m0 outn inp tail 0 bsim4_nch w=4e-07 l=1e-07 ad=1e-13 as=1e-13 pd=1.3e-06 ps=1.3e-06
m1 outp inn tail 0 bsim4_nch w=4e-07 l=1e-07 ad=1e-13 as=1e-13 pd=1.3e-06 ps=1.3e-06
m2 tail bias 0 0 bsim4_nch w=4e-07 l=1e-07 ad=1e-13 as=1e-13 pd=1.3e-06 ps=1.3e-06
.options reltol=1e-10 vntol=1e-13 abstol=1e-16
.control
set numdgt=17
op
print all
.endc
.end
