* psp103_pair: written by tests/fixtures/models/generate.py (osdi oracle); do not edit
.model psp103_n psp103va type=1.0
v0 vdd 0 1.2
v1 inp 0 0.65
v2 inn 0 0.6
v3 bias 0 0.5
r0 vdd outn 10000.0
r1 vdd outp 10000.0
n0 outn inp tail 0 psp103_n w=1e-06 l=1e-07
n1 outp inn tail 0 psp103_n w=1e-06 l=1e-07
n2 tail bias 0 0 psp103_n w=1e-06 l=1e-07
.options reltol=1e-10 vntol=1e-13 abstol=1e-16
.control
pre_osdi bsim4va.osdi
pre_osdi psp103.osdi
set numdgt=17
op
print all
.endc
.end
