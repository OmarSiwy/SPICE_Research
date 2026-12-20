* psp103_chain: written by tests/fixtures/models/generate.py (osdi oracle); do not edit
.model psp103_n psp103va type=1.0
.model psp103_p psp103va type=-1.0
v0 vdd 0 1.2
v1 in 0 0.55
n0 s1 in vdd vdd psp103_p w=2e-06 l=1e-07
n1 s1 in 0 0 psp103_n w=1e-06 l=1e-07
n2 s2 s1 vdd vdd psp103_p w=2e-06 l=1e-07
n3 s2 s1 0 0 psp103_n w=1e-06 l=1e-07
n4 s3 s2 vdd vdd psp103_p w=2e-06 l=1e-07
n5 s3 s2 0 0 psp103_n w=1e-06 l=1e-07
n6 s4 s3 vdd vdd psp103_p w=2e-06 l=1e-07
n7 s4 s3 0 0 psp103_n w=1e-06 l=1e-07
n8 s5 s4 vdd vdd psp103_p w=2e-06 l=1e-07
n9 s5 s4 0 0 psp103_n w=1e-06 l=1e-07
.options reltol=1e-10 vntol=1e-13 abstol=1e-16
.control
pre_osdi bsim4va.osdi
pre_osdi psp103.osdi
set numdgt=17
op
print all
.endc
.end
