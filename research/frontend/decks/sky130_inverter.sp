sky130 inverter
.lib "/home/omare/.ciel/sky130A/libs.tech/ngspice/sky130.lib.spice" tt
xm1 out in 0 0 sky130_fd_pr__nfet_01v8 w=1 l=0.15
xm2 out in vdd vdd sky130_fd_pr__pfet_01v8 w=2 l=0.15
vdd vdd 0 1.8
vin in 0 0.9
.op
.end
