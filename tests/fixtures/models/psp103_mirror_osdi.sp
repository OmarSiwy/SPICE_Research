* psp103_mirror: written by tests/fixtures/models/generate.py (osdi oracle); do not edit
.model psp103_n psp103va type=1.0
v0 vdd 0 1.2
r0 vdd ref 20000.0
r1 vdd copy 10000.0
n0 ref ref 0 0 psp103_n w=1e-06 l=1e-07
n1 copy ref 0 0 psp103_n w=1e-06 l=1e-07 m=1
.options reltol=1e-10 vntol=1e-13 abstol=1e-16
.control
pre_osdi bsim4va.osdi
pre_osdi psp103.osdi
set numdgt=17
op
print all
.endc
.end
