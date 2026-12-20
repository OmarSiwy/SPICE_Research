* bsim4_pair: written by tests/fixtures/models/generate.py (osdi oracle); do not edit
.model bsim4_nch bsim4va type=1.0 toxe=1.8e-09 toxp=1.5e-09 toxm=1.8e-09 vth0=0.3 k1=0.5 k2=-0.1 vsat=150000.0 u0=0.03 ua=1e-09 ub=1e-18 uc=-4.6e-11 rdsw=200.0 nfactor=1.5 voff=-0.1 cdsc=0.0 cdscd=0.0
v0 vdd 0 1.2
v1 inp 0 0.65
v2 inn 0 0.6
v3 bias 0 0.5
r0 vdd outn 10000.0
r1 vdd outp 10000.0
n0 outn inp tail 0 bsim4_nch w=4e-07 l=1e-07 ad=1e-13 as=1e-13 pd=1.3e-06 ps=1.3e-06
n1 outp inn tail 0 bsim4_nch w=4e-07 l=1e-07 ad=1e-13 as=1e-13 pd=1.3e-06 ps=1.3e-06
n2 tail bias 0 0 bsim4_nch w=4e-07 l=1e-07 ad=1e-13 as=1e-13 pd=1.3e-06 ps=1.3e-06
.options reltol=1e-10 vntol=1e-13 abstol=1e-16
.control
pre_osdi bsim4va.osdi
pre_osdi psp103.osdi
set numdgt=17
op
print all
.endc
.end
